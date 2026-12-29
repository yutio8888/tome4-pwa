-- Batch 87 regression tests: Mobile Chat & Portrait UX (Zero-Regression Selective Preview)
-- Covers:
--   1. VariableList opt-in click_select (default false unchanged; true 2-tap; scroll/drag/setList
--      clears prevclick_item; click_select_bypass 1-tap; keyboard ACCEPT unchanged)
--   2. Mode A normal dialogues: 1-tap instant execution, resolveAuto/scripted use/textinput untouched,
--      adaptive side ChatPortraits vs inline speaker header across 640x360, 800x440,
--      1371x617@dp=1.71, 1280x800, and ultra-short 640x240
--   3. Mode B selective preview:
--      - Real data/chats/player-inscription.lua (on_select + Category Point mobile_confirm_preview + 1-tap Cancel)
--      - alchemist-derth stateful identify(true) protection (0 calls on open, 1 call on 1st tap,
--        cached on revisit/confirm, regen() Mode B -> Mode A reset & width restoration)
--      - Real data/chats/worldly-knowledge.lua (mandatory choice: single 44dp Confirm, no fake Cancel)
--      - pcall error safety: game.tooltipDisplayAtMap always restored (own field & metatable-inherited)
--      - Real d:toScreen() across all resolutions & locales (en_US ASCII-safe, zh_hans)
--      - Desktop (isMobileUI() == false) 100% untouched

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	local sub = modname:match("^mod%.(.+)$")
	if sub then
		local path = "game/modules/tome/" .. sub:gsub("%.", "/") .. ".lua"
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

-- Core Lua/T-Engine helpers
_G.ipairs_value = function(t) local i = 0 return function() i = i + 1 return t[i] end end
local orig_print = print
_G.forceprint = function() end
_G.print = function() end
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:noun_sub(pat, rep)
	local safe_rep = tostring(rep or ""):gsub("%%", "%%%%")
	return self:gsub(pat, safe_rep)
end
function string:split(sep)
	local out = {}
	for part in self:gmatch("([^" .. sep .. "]+)") do out[#out + 1] = part end
	return out
end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.merge(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do dst[k] = v end
	return dst
end
function table.keys(t)
	local r = {}
	for k in pairs(t) do r[#r + 1] = k end
	return r
end
_G.ripairs = function(t)
	local i = #t + 1
	return function()
		i = i - 1
		if i > 0 then return i, t[i] end
	end
end
function math.find_closest_lower(val, list)
	local best = nil
	for _, v in ipairs(list) do
		if v <= val and (not best or v > best) then best = v end
	end
	return best
end
_G.tstring = function(t)
	t = t or {}
	return setmetatable(t, {
		__tostring = function(self) return self:toString() end,
		__index = {
			add = function(self, ...)
				for i = 1, select("#", ...) do self[#self + 1] = select(i, ...) end
				return self
			end,
			merge = function(self, other)
				if type(other) == "table" then
					for i = 1, #other do self[#self + 1] = other[i] end
				elseif other ~= nil then
					self[#self + 1] = tostring(other)
				end
				return self
			end,
			toString = function(self)
				local parts = {}
				for i = 1, #self do
					local v = self[i]
					if type(v) == "string" then parts[#parts + 1] = v
					elseif v == true then parts[#parts + 1] = "\n" end
				end
				return table.concat(parts, "")
			end,
			maxWidth = function(self, font)
				return select(1, font:size(self:toString()))
			end,
			splitLines = function(self, max_w, font)
				local lines, _, mw = font:draw(self:toString(), max_w)
				local out = {}
				for i = 1, #lines do out[i] = tstring{ lines[i]._text or "" } end
				return out, mw
			end,
		},
	})
end
function string:toTString()
	return tstring{ self }
end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
	GREY = { r = 160, g = 160, b = 160 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

-- Dynamic display/locale/mobile test state
local mock_mobile = true
local mock_zh = false
local mock_dp_scale = 1.0
local mock_w, mock_h = 800, 440
local mock_safe = { x = 0, y = 0, w = 800, h = 440 }

_G.config = {
	settings = {
		locale = "en_US",
		font_scale = 100,
		mobile_ui = true,
		tome = { ui_theme3 = "metal" },
	},
}
package.loaded["config"] = _G.config

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isZhHans = function() return mock_zh end,
	dp = function(v) return v * mock_dp_scale end,
	sp = function(v) return v * mock_dp_scale end,
	bound = function(v, lo, hi)
		if lo and v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if hi and v > hi then v = hi end
		if lo and v < lo then v = lo end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
}

local function makeTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
		getSize = function() return w, h end,
		glTexture = function(self) return self, w, h end,
	}
end

local function makeFont(sz)
	local lh = math.max(14, math.floor((sz or 16) * 1.2))
	local cw = math.max(6, math.floor((sz or 16) * 0.55))
	return {
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		size = function(_, s)
			local clean = tostring(s or ""):gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
			return #clean * cw, lh
		end,
		draw = function(_, s, max_w)
			local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
			local per_line = math.max(6, math.floor((max_w or 240) / cw))
			local lines = {}
			local max_seen_w = 0
			for part in (clean .. "\n"):gmatch("(.-)\n") do
				if #part <= per_line then
					local lw = math.max(cw, #part * cw)
					if lw > max_seen_w then max_seen_w = lw end
					lines[#lines + 1] = { _text = part, _tex = makeTex(lw, lh), _tex_w = lw, _tex_h = lh, w = lw, h = lh }
				else
					local idx = 1
					while idx <= #part do
						local seg = part:sub(idx, idx + per_line - 1)
						local lw = math.max(cw, #seg * cw)
						if lw > max_seen_w then max_seen_w = lw end
						lines[#lines + 1] = { _text = seg, _tex = makeTex(lw, lh), _tex_w = lw, _tex_h = lh, w = lw, h = lh }
						idx = idx + per_line
					end
				end
			end
			if #lines == 0 then
				lines[1] = { _text = "", _tex = makeTex(cw, lh), _tex_w = cw, _tex_h = lh, w = cw, h = lh }
				max_seen_w = cw
			end
			return lines, #lines, max_seen_w
		end,
	}
end

local function scaledFontSize(base)
	return math.floor(base * mock_dp_scale)
end

local recorded_quads = {}
local recorded_frames = {}
_G.core = {
	display = {
		size = function() return mock_w, mock_h end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			recorded_quads[#recorded_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		newFont = function(_, sz) return makeFont(sz) end,
		loadImage = function(_, path)
			if path and path:find("portrait_frame") then return makeTex(160, 256) end
			return makeTex(32, 32)
		end,
		newSurface = function(w, h)
			return {
				w = w, h = h,
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return makeTex(w, h), w, h end,
			}
		end,
	},
	game = { getTime = function() return 1000 end },
	mouse = {
		get = function() return 0, 0, 0 end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
	},
	key = { set_current_handler = function() end, setTextInput = function() end, modState = function() return false end },
}

_G.fs = {
	exists = function(p)
		if not p then return false end
		local real = "game/modules/tome" .. p
		local f = io.open(real, "r")
		if f then f:close() return true end
		return false
	end,
}

-- Override loadfile so engine.Chat("/data/chats/...") loads real module chat scripts
local orig_loadfile = _G.loadfile
_G.loadfile = function(path, ...)
	if type(path) == "string" and path:sub(1, 6) == "/data/" then
		return orig_loadfile("game/modules/tome" .. path, ...)
	end
	return orig_loadfile(path, ...)
end

-- Minimal stubs for non-UI engine dependencies required by real UI classes
package.loaded["engine.Particles"] = { new = function() return { ps = { isAlive = function() return false end } } end }
package.loaded["engine.Map"] = { tiles = { no_moddable_tiles = false } }
package.loaded["engine.Entity"] = {
	new = function(t)
		t = t or {}
		t.toScreen = t.toScreen or function() end
		return t
	end,
}
package.loaded["engine.Birther"] = { birth_descriptor_def = {} }
package.loaded["Json2"] = {}
package.loaded["slt2"] = { loadstring = function(s) return s end, render = function(s) return s end }
package.loaded["engine.Tiles"] = {
	new = function() return {} end,
	loadImage = function(_, img)
		return makeTex(64, 64)
	end,
}
-- Load real TouchManager and engine classes
require "engine.class"
local TouchManager = require "engine.TouchManager"
local Mouse = require "engine.Mouse"
local KeyBind = require "engine.KeyBind"

-- Stub KeyBind minimal hooks if KeyBind needs engine.Key
local RealKey = {}
function RealKey.new()
	local k = { virtuals = {}, actions = {}, commands = {} }
	function k:reset() self.virtuals = {}; self.actions = {}; self.commands = {} end
	function k:addBind(name, fn) self.virtuals[name] = fn end
	function k:addBinds(t) for n, fn in pairs(t) do self.virtuals[n] = fn end end
	function k:addCommand(name, fn) self.commands[name] = fn end
	function k:addCommands(t) for n, fn in pairs(t) do self.commands[n] = fn end end
	function k:triggerVirtual(name) if self.virtuals[name] then return self.virtuals[name]() end end
	function k:receiveKey(...) return false end
	function k:unicodeInput() end
	function k:setCurrent() end
	return k
end
package.loaded["engine.KeyBind"] = RealKey

-- Load real Base with realistic chat & metal UI theme configuration
local Base = require "engine.ui.Base"
local orig_base_init = Base.init
Base.ui_conf = {
	metal = {
		frame_ox1 = -10, frame_ox2 = 10, frame_oy1 = -10, frame_oy2 = 10,
	},
	chat = {
		frame_ox1 = -14, frame_ox2 = 14, frame_oy1 = -5, frame_oy2 = 10,
		specifics = {
			["ui/textbox"] = {
				offset_w = -(64 - 30) * 2,
				offset_x = 64 - 30,
			},
		},
	},
}
Base.font = makeFont(16)
Base.font_bold = makeFont(16)
Base.font_h = Base.font:lineSkip()
Base.font_bold_h = Base.font_bold:lineSkip()
function Base:init(t, no_gen)
	self.ui = (t and t.ui) or self.ui or "metal"
	local fscale = (config and config.settings and config.settings.font_scale or 100) / 100
	self.font = (t and t.font) or makeFont(math.floor(scaledFontSize(16) * fscale))
	self.font_bold = makeFont(math.floor(scaledFontSize(16) * fscale))
	self.font_h = self.font:lineSkip()
	self.font_bold_h = self.font_bold:lineSkip()
	self.mouse = Mouse.new()
	self.key = RealKey.new()
	self.focus_decay_max = 10
	self.focus_decay_max_d = 10
	if not no_gen and self.generate then self:generate() end
end
function Base:getUITexture(path)
	if path and path:find("portrait_frame") then
		return { t = makeTex(160, 256), w = 160, h = 256, tw = 160, th = 256 }
	end
	if path and path:find("chat_ui_deco_padding") then
		local sz = tonumber(path:match("_(%d+)%.png$")) or 16
		return { t = makeTex(16, sz), w = 16, h = sz, tw = 16, th = sz }
	end
	return { t = makeTex(16, 16), w = 16, h = 16, tw = 16, th = 16 }
end
function Base:makeFrame(name, w, h, iw, ih)
	-- Mirror production chat.lua specifics["ui/textbox"] (64x8 sprites with offset_x=34, offset_w=-68 -> 30px protrusion each side)
	local conf = self.ui_conf and self.ui_conf[self.ui]
	local spec = conf and conf.specifics and name and conf.specifics[name] or nil
	local bw = (name == "ui/textbox" and self.ui == "chat") and 64 or 6
	local bh = (name == "ui/textbox" and self.ui == "chat") and 8 or 6
	local fw = w or ((iw or 100) + bw * 2)
	local fh = h or ((ih or 24) + bh * 2)
	local ox, oy = 0, 0
	if spec then
		if spec.offset_w then fw = fw + spec.offset_w end
		if spec.offset_h then fh = fh + spec.offset_h end
		if spec.offset_x then ox = spec.offset_x end
		if spec.offset_y then oy = spec.offset_y end
	end
	return {
		_name = name,
		w = fw, h = fh, ox = ox, oy = oy,
		b1 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b2 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b3 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b4 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b5 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b6 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b7 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b8 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
		b9 = { w = bw, h = bh, t = makeTex(bw, bh), tw = bw, th = bh },
	}
end
function Base:drawFrame(f, x, y)
	if f then
		recorded_frames[#recorded_frames + 1] = {
			name = f._name,
			x = (x or 0) + (f.ox or 0),
			y = (y or 0) + (f.oy or 0),
			w = f.w or 0,
			h = f.h or 0,
		}
	end
end
function Base:textureToScreen() end
function Base:drawFontLine(font, text, w)
	local tw, th = font:size(text)
	local rw = (w and w > 0) and math.min(tw, w) or tw
	return { t = makeTex(rw, th), w = rw, h = th, tw = rw, th = th }
end
function Base:sound() end
function Base:changeDefault() end

-- Load real UI widgets & Chat classes
local VariableList = require "engine.ui.VariableList"
local Textzone = require "engine.ui.Textzone"
local Button = require "engine.ui.Button"
local Dialog = require "engine.ui.Dialog"
local EngineChat = require "engine.Chat"
local EngineChatDialog = require "engine.dialogs.Chat"
local ChatPortrait = require "mod.dialogs.elements.ChatPortrait"
local ModChat = require "mod.dialogs.Chat"

EngineChat.chat_dialog = "mod.dialogs.Chat"

-- Shared game environment helper
local active_dialogs = {}
local tick_end_queue = {}
local tooltip_map_calls = {}

local function makeGame(opts)
	opts = opts or {}
	active_dialogs = {}
	tick_end_queue = {}
	tooltip_map_calls = {}
	local g
	local base_methods = {
		registerDialog = function(self, d)
			active_dialogs[#active_dialogs + 1] = d
			if d.reclampToSafeArea then d:reclampToSafeArea() end
			if d.on_register then d:on_register() end
		end,
		unregisterDialog = function(self, d)
			d._unregistered = true
			for i = #active_dialogs, 1, -1 do
				if active_dialogs[i] == d then table.remove(active_dialogs, i) end
			end
		end,
		replaceDialog = function(self, old, new)
			old._replaced_by = new
			for i = 1, #active_dialogs do
				if active_dialogs[i] == old then active_dialogs[i] = new end
			end
			if new.reclampToSafeArea then new:reclampToSafeArea() end
		end,
		onTickEnd = function(self, fn)
			tick_end_queue[#tick_end_queue + 1] = fn
		end,
		tooltipDisplayAtMap = function(self, x, y, text)
			tooltip_map_calls[#tooltip_map_calls + 1] = { x = x, y = y, text = text }
			self.tooltip_x = {}
		end,
	}
	if opts.metatable_game then
		g = setmetatable({ w = mock_w, h = mock_h, player = opts.player }, { __index = base_methods })
	else
		g = { w = mock_w, h = mock_h, player = opts.player }
		for k, v in pairs(base_methods) do g[k] = v end
	end
	_G.game = g
	return g
end

local function flushTickEnd()
	local q = tick_end_queue
	tick_end_queue = {}
	for _, fn in ipairs(q) do fn() end
end

local function setEnv(w, h, dp, mobile, zh, safe)
	mock_w, mock_h = w, h
	mock_dp_scale = dp or 1.0
	mock_mobile = (mobile ~= false)
	mock_zh = zh and true or false
	config.settings.mobile_ui = mock_mobile
	config.settings.locale = mock_zh and "zh_hans" or "en_US"
	mock_safe = safe or { x = 0, y = 0, w = w, h = h }
	if _G.game then
		_G.game.w = w
		_G.game.h = h
	end
end

local function tapListItem(d, idx)
	local vl = d.c_list
	local item = vl.list[idx]
	local ui = d.ui_by_ui[vl]
	if vl.scrollbar then
		local vis_top = vl.scroll or 0
		local vis_bot = vis_top + vl.h
		if item.start_h < vis_top then
			vl:touchScroll(vis_top - item.start_h)
		elseif item.start_h >= vis_bot or (item.start_h + item.fh > vis_bot and item.fh <= vl.h) then
			vl:touchScroll(-((item.start_h + math.min(item.fh, vl.h)) - vis_bot))
		end
	end
	local top_y = item.start_h - (vl.scroll or 0)
	local bot_y = top_y + item.fh
	local vis_top_y = math.max(0, top_y)
	local vis_bot_y = math.min(vl.h, bot_y)
	assert(vis_bot_y > vis_top_y, ("item %d not visible in c_list (top=%d, bot=%d, h=%d)"):format(idx, top_y, bot_y, vl.h))
	local rel_y = math.floor((vis_top_y + vis_bot_y) * 0.5)
	local bx = ui.x + 20
	local by = ui.y + rel_y
	d:mouseEvent("left", d.display_x + bx, d.display_y + by, 0, 0, bx, by, "button")
end

local function tapConfirmButton(d)
	local btn = d.b_mobile_confirm
	local ui = d.ui_by_ui[btn]
	local bx = ui.x + math.floor(btn.w * 0.5)
	local by = ui.y + math.floor(btn.h * 0.5)
	d:mouseEvent("left", d.display_x + bx, d.display_y + by, 0, 0, bx, by, "button")
end

local function rectsOverlap(a, b)
	return a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y
end

local function uiRect(d, w)
	local u = d.ui_by_ui[w]
	if not u then return nil end
	return { x = u.x, y = u.y, w = w.w, h = w.h }
end

local function hasNonAscii(s)
	return type(s) == "string" and s:find("[\128-\255]") ~= nil
end

--------------------------------------------------------------------------------
-- 1. VariableList opt-in click_select tests
--------------------------------------------------------------------------------
do
	setEnv(800, 440, 1.0, true, false)
	makeGame()

	-- 1a. Default click_select=false preserves 1-click select+use
	local sel_log, use_log = {}, {}
	local vl_def = VariableList.new{
		width = 260, max_height = 200, min_items_shown = 0,
		min_item_h = 44, item_gap = 6, button_style = true,
		list = { { name = "A" }, { name = "B" }, { name = "C" } },
		select = function(it, idx) sel_log[#sel_log + 1] = idx end,
		fct = function(it, idx) use_log[#use_log + 1] = idx end,
	}
	check(vl_def.click_select == false, "1a: VariableList click_select defaults to false")
	vl_def.mouse:receiveMouse("left", 30, 10, true)
	check(#sel_log == 1 and sel_log[1] == 1 and #use_log == 1 and use_log[1] == 1,
		"1a: Default VariableList executes select+use on single click")

	-- 1b. Opt-in click_select=true: 1st tap selects, 2nd tap on same item uses, scroll/setList clears, bypass 1-taps
	sel_log, use_log = {}, {}
	local items = {
		{ name = "Opt 1", gated = true },
		{ name = "Opt 2", gated = true },
		{ name = "Cancel", gated = false },
		{ name = "Opt 4", gated = true },
		{ name = "Opt 5", gated = true },
	}
	local vl = VariableList.new{
		width = 260, max_height = 140, min_items_shown = 0,
		min_item_h = 44, item_gap = 6, button_style = true,
		click_select = true,
		click_select_bypass = function(it) return not it.gated end,
		list = items,
		select = function(it, idx) sel_log[#sel_log + 1] = idx end,
		fct = function(it, idx) use_log[#use_log + 1] = idx end,
	}
	check(vl.click_select == true and vl.prevclick_item == nil, "1b: click_select enabled with nil prevclick_item")

	-- Hover/motion does not trigger onSelect or onUse
	vl.mouse:receiveMouseMotion("none", 30, 60, 0, 0)
	check(#sel_log == 0 and #use_log == 0, "1b: motion in click_select does not fire select or use")

	-- 1st tap on item 1 (even though initial sel == 1) selects only
	vl.mouse:receiveMouse("left", 30, 10, true)
	check(#sel_log == 1 and sel_log[1] == 1 and #use_log == 0 and vl.prevclick_item == items[1],
		"1b: 1st tap on item 1 calls onSelect only and records prevclick_item")

	-- 2nd tap on item 1 calls onUse once and does not re-call onSelect
	vl.mouse:receiveMouse("left", 30, 10, true)
	check(#sel_log == 1 and #use_log == 1 and use_log[1] == 1 and vl.prevclick_item == nil,
		"1b: 2nd tap on same item 1 calls onUse once and clears prevclick_item")

	-- 1st tap on item 1, then tap item 2 -> switches selection without firing onUse
	vl.mouse:receiveMouse("left", 30, 10, true)
	vl.mouse:receiveMouse("left", 30, 60, true)
	check(#use_log == 1 and vl.sel == 2 and vl.prevclick_item == items[2],
		"1b: switching from item 1 to item 2 selects item 2 without calling onUse")

	-- touchScroll clears prevclick_item so tapping item 2 again does NOT accidentally activate
	vl:touchScroll(-20)
	check(vl.prevclick_item == nil, "1b: touchScroll clears prevclick_item")
	vl:touchScroll(20)
	vl.mouse:receiveMouse("left", 30, 60, true)
	check(#use_log == 1 and vl.prevclick_item == items[2],
		"1b: tap on item 2 after touchScroll selects instead of activating")

	-- wheeldown clears prevclick_item
	vl.mouse:receiveMouse("wheeldown", 30, 60, true)
	check(vl.prevclick_item == nil, "1b: wheel scroll clears prevclick_item")

	-- click_select_bypass: item 3 (Cancel) executes in 1 single tap
	vl.mouse:receiveMouse("left", 30, 110, true)
	check(#use_log == 2 and use_log[2] == 3 and vl.prevclick_item == nil,
		"1b: click_select_bypass allows 1-tap execution for Cancel/exit items")

	-- setList / generate clears prevclick_item
	vl.mouse:receiveMouse("left", 30, 10, true)
	check(vl.prevclick_item == items[1], "1b: prevclick_item set before setList")
	vl:setList(items)
	check(vl.prevclick_item == nil, "1b: setList clears prevclick_item")

	-- Keyboard ACCEPT executes immediately
	vl.sel = 1
	vl.key:triggerVirtual("ACCEPT")
	check(#use_log == 3 and use_log[3] == 1, "1b: keyboard ACCEPT still invokes onUse immediately")

	-- R1-N1: Inertial wheel scroll change inside display() clears prevclick_item
	vl:touchScroll(9999)
	vl.mouse:receiveMouse("left", 30, 10, true)
	check(vl.prevclick_item == items[1], "R1-N1: item 1 armed before inertial scroll")
	vl.scroll_inertia = 5
	vl:display(0, 0, 1, 0, 0)
	check(vl.scroll > 0 and vl.prevclick_item == nil,
		"R1-N1: inertial scroll movement in display() clears prevclick_item")
	vl:touchScroll(9999)
	vl.mouse:receiveMouse("left", 30, 10, true)
	check(#use_log == 3 and vl.prevclick_item == items[1],
		"R1-N1: tapping item 1 after inertial scroll selects instead of activating")

	-- R1-M1 (unit): horizontal touchScroll(0, 70) clears prevclick_item immediately
	vl:touchScroll(0, 70)
	check(vl.prevclick_item == nil, "R1-M1: horizontal touchScroll(0, 70) clears prevclick_item")
end

--------------------------------------------------------------------------------
-- 2. Mode A normal dialogues: 1-tap, resolveAuto, adaptive portraits & safe area
--------------------------------------------------------------------------------
do
	local function makeNormalChat()
		local used = {}
		local chat_obj = {
			chat_dialog = "mod.dialogs.Chat",
			npc = { name = "Sun Paladin", image = "portrait/sun_paladin.png" },
			player = { name = "Hero", image = "portrait/player.png" },
			chats = {
				welcome = {
					text = "Please guide me to the recall portal across the ruins!",
					answers = {
						{ "Lead the way.", action = function() used[#used + 1] = "lead" end },
						{ "Not now.", action = function() used[#used + 1] = "decline" end },
					},
				},
			},
			get = function(self, id) return self.chats[id] end,
			replace = function(_, s) return s end,
		}
		return chat_obj, used
	end

	-- 2a. 1-tap instant execution on narrow mobile (640x360) + hidden side portraits + inline header
	setEnv(640, 360, 1.0, true, false)
	makeGame()
	local chat_a, used_a = makeNormalChat()
	local d = ModChat.new(chat_a, "welcome", 500)
	game:registerDialog(d)
	check(d._mobile_preview_mode == false, "2a: Normal dialogue stays in Mode A")
	check(d.c_preview == nil and d.b_mobile_confirm == nil, "2a: Mode A has no preview pane or Confirm button")
	check(d.c_list.click_select == false, "2a: Mode A keeps 1-tap VariableList (click_select=false)")
	check(d._mobile_show_side_portraits == false, "2a: 640x360 hides overflowing 160px x 2 side portraits")
	check(d.ui_by_ui[d._npc_frame] == nil and d.ui_by_ui[d._player_frame] == nil,
		"2a: Hidden side portraits are omitted from dialog UIs")
	check(d.c_mobile_header ~= nil and d.c_mobile_header_icon ~= nil,
		"2a: 640x360 narrow Mode A shows inline speaker header with icon")
	check(d.w >= math.floor(640 * 0.80) and d.w <= 640 - 8,
		("2a: 640x360 expands Mode A width to ~84%% safe width (w=%d)"):format(d.w))
	check(d.display_x >= 0 and d.display_x + d.w <= 640 and d.display_y >= 0 and d.display_y + d.h <= 360,
		"2a: 640x360 Mode A dialog fits strictly inside safe area")
	local ok_draw = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
	check(ok_draw, "2a: 640x360 Mode A d:toScreen() succeeds")

	-- Single tap executes immediately!
	tapListItem(d, 1)
	check(#used_a == 1 and used_a[1] == "lead" and d._unregistered == true,
		"2a: Mode A 1-tap immediately invokes action and finishes chat")

	-- 2b. Resolution matrix for Mode A portrait adaptation
	local res_cases = {
		{ name = "640x360@1.0", w = 640, h = 360, dp = 1.0, expect_portraits = false, expect_icon = true },
		{ name = "800x440@1.0", w = 800, h = 440, dp = 1.0, expect_portraits = false, expect_icon = true },
		{ name = "1371x617@1.71", w = 1371, h = 617, dp = 1.71, expect_portraits = false, expect_icon = true },
		{ name = "1280x800@1.0", w = 1280, h = 800, dp = 1.0, expect_portraits = true, expect_icon = false },
		{ name = "640x240@1.0 (ultra-short)", w = 640, h = 240, dp = 1.0, expect_portraits = false, expect_icon = false },
	}
	for _, rc in ipairs(res_cases) do
		setEnv(rc.w, rc.h, rc.dp, true, false)
		makeGame()
		local c = makeNormalChat()
		local dlg = ModChat.new(c, "welcome", 500)
		game:registerDialog(dlg)
		check(dlg._mobile_show_side_portraits == rc.expect_portraits,
			("2b [%s]: side portraits=%s (expected %s)"):format(rc.name, tostring(dlg._mobile_show_side_portraits), tostring(rc.expect_portraits)))
		check((dlg.c_mobile_header_icon ~= nil) == rc.expect_icon,
			("2b [%s]: inline icon=%s (expected %s)"):format(rc.name, tostring(dlg.c_mobile_header_icon ~= nil), tostring(rc.expect_icon)))
		check(dlg.display_x >= 0 and dlg.display_x + dlg.w <= rc.w and dlg.display_y >= 0 and dlg.display_y + dlg.h <= rc.h,
			("2b [%s]: dialog fits strictly inside %dx%d"):format(rc.name, rc.w, rc.h))
		if rc.expect_portraits then
			local left_x = dlg.display_x + dlg.ix + dlg.ui_by_ui[dlg._player_frame].left
			local right_end = dlg.display_x + dlg.ix + dlg.iw - dlg.ui_by_ui[dlg._npc_frame].right
			check(left_x >= 0 and right_end <= rc.w,
				("2b [%s]: side portraits fit inside screen (left=%d, right_end=%d)"):format(rc.name, left_x, right_end))
		end
		local ok = pcall(function() dlg:toScreen(dlg.display_x, dlg.display_y, 1) end)
		check(ok, ("2b [%s]: d:toScreen() succeeds"):format(rc.name))
	end

	-- 2c. resolveAuto() and keyboard __TEXTINPUT stay 100% untouched
	setEnv(800, 440, 1.0, true, false)
	makeGame()
	local auto_ran = false
	local auto_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Gatekeeper" },
		player = { name = "Hero" },
		chats = {
			entry = {
				text = "",
				auto = function() return "answer", 2 end,
				answers = {
					{ "First", action = function() auto_ran = "first" end },
					{ "Second", action = function() auto_ran = "second" end },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}
	local da = ModChat.new(auto_chat, "entry", 500)
	game:registerDialog(da)
	flushTickEnd()
	check(auto_ran == "second" and da._unregistered == true,
		"2c: resolveAuto() invokes self:use() cleanly without interference")

	-- Keyboard __TEXTINPUT ('b') still executes directly even in Mode B
	local key_ran = nil
	local kb_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Alchemist" },
		player = { name = "Hero" },
		chats = {
			choice = {
				text = "Pick one:",
				answers = {
					{ "Elixir 1", action = function() key_ran = 1 end, on_select = function() game:tooltipDisplayAtMap(1, 1, "Desc 1") end },
					{ "Elixir 2", action = function() key_ran = 2 end, on_select = function() game:tooltipDisplayAtMap(1, 1, "Desc 2") end },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}
	local dkb = ModChat.new(kb_chat, "choice", 500)
	game:registerDialog(dkb)
	dkb.key.commands.__TEXTINPUT("b")
	check(key_ran == 2 and dkb._unregistered == true,
		"2c: keyboard __TEXTINPUT shortcut still calls self:use() directly")
end

--------------------------------------------------------------------------------
-- 3. Mode B: Real data/chats/player-inscription.lua (on_select + Category Point + Cancel)
--------------------------------------------------------------------------------
do
	setEnv(800, 440, 1.0, true, false)

	local function buildInscriptionScenario()
		local inscribed_calls = {}
		local removed_calls = {}
		local desc_calls = 0
		local obj = { name = "Infusion: Healing" }
		local inv = { obj }
		local player = {
			name = "Hero",
			getName = function() return "Hero" end,
			max_inscriptions = 3,
			inscriptions_slots_added = 0,
			unused_talents_types = 1,
			inscriptions = { "INFUSION:_REGENERATION_1", "INFUSION:_WILD_2", "RUNE:_SHIELDING_3" },
			getInven = function(_, id) return inv end,
			getTalentFromId = function(_, tid)
				return { id = tid, name = tid:gsub("^T_", ""):gsub("_%d+$", "") }
			end,
			getTalentFullDescription = function(_, t)
				desc_calls = desc_calls + 1
				return "Full description for " .. t.name
			end,
			setInscription = function(self, slot, iname, idata)
				inscribed_calls[#inscribed_calls + 1] = { slot = slot, iname = iname }
				return true
			end,
			removeObject = function(self, inven, idx)
				removed_calls[#removed_calls + 1] = idx
			end,
		}
		makeGame{ player = player }
		local chat = EngineChat.new("player-inscription", player, player, {
			iname = "INFUSION:_HEALING",
			idata = {},
			obj = obj,
			inven = inv,
			item = 1,
			replace_same = false,
		})
		local d = ModChat.new(chat, chat.default_id, 500)
		game:registerDialog(d)
		return d, player, inscribed_calls, removed_calls, function() return desc_calls end
	end

	-- 3a. Open -> 0 on_select calls -> 1st tap slot 1 previews -> 2nd tap replaces without re-calling on_select
	local d, player, inscribed_calls, removed_calls, get_desc_calls = buildInscriptionScenario()
	check(d._mobile_preview_mode == true, "3a: player-inscription activates Mode B")
	check(get_desc_calls() == 0, "3a: opening player-inscription calls on_select 0 times")
	check(d.c_preview ~= nil and d.b_mobile_confirm ~= nil, "3a: Mode B creates c_preview and b_mobile_confirm")
	check(d.b_mobile_confirm.disabled == true, "3a: Confirm button starts disabled until an option is selected")
	check(d.b_mobile_confirm.h >= 44, ("3a: Confirm button height >= 44dp (got %d)"):format(d.b_mobile_confirm.h))
	check(not hasNonAscii(d.c_preview.text) and not hasNonAscii(d.b_mobile_confirm.text),
		"3a: en_US initial hint & Confirm button are ASCII-safe")

	-- Geometry & visual panel/frame non-overlap checks in Mode B (R2-M1)
	check(d.c_desc.has_box == false and d.c_desc.frame == nil,
		"R2-M1: Mode B c_desc omits has_box (zero 30px chat ui/textbox protrusion)")
	check(d.c_preview.has_box == false and d.c_preview.frame == nil,
		"R2-M1: Mode B c_preview omits has_box (zero 30px chat ui/textbox protrusion)")
	local r_desc = uiRect(d, d.c_desc)
	local r_list = uiRect(d, d.c_list)
	local r_prev = uiRect(d, d.c_preview)
	local r_btn = uiRect(d, d.b_mobile_confirm)
	local p_desc = d._mobile_preview_panels and d._mobile_preview_panels.desc
	local p_prev = d._mobile_preview_panels and d._mobile_preview_panels.preview
	check(p_desc ~= nil and p_prev ~= nil, "R2-M1: Mode B defines exact-bounded panel rects")
	local r_pdesc = { x = d.ix + p_desc.x, y = d.iy + p_desc.y, w = p_desc.w, h = p_desc.h }
	local r_pprev = { x = d.ix + p_prev.x, y = d.iy + p_prev.y, w = p_prev.w, h = p_prev.h }
	check(not rectsOverlap(r_desc, r_list) and not rectsOverlap(r_pdesc, r_list),
		"R2-M1: c_desc & its panel backdrop do not overlap c_list")
	check(not rectsOverlap(r_pdesc, r_pprev) and not rectsOverlap(r_list, r_pprev),
		"R2-M1: left column (including c_list scrollbar) and preview panel do not overlap")
	check(not rectsOverlap(r_list, r_btn) and not rectsOverlap(r_pprev, r_btn),
		"R2-M1: Confirm button does not overlap columns or preview panel")
	check(r_pdesc.x >= d.ix and r_pdesc.x + r_pdesc.w <= d.ix + d.iw
		and r_pprev.x >= d.ix and r_pprev.x + r_pprev.w <= d.ix + d.iw,
		"R2-M1: panel backdrops stay strictly within dialog inner bounds")
	-- Verify actual rendered drawQuad/drawFrame calls during d:toScreen() stay inside panel bounds & zero ui/textbox frames
	recorded_quads = {}
	recorded_frames = {}
	d:toScreen(d.display_x, d.display_y, 1)
	local has_textbox_frame = false
	for _, fr in ipairs(recorded_frames) do
		if fr.name == "ui/textbox" then has_textbox_frame = true end
	end
	check(not has_textbox_frame, "R2-M1: Mode B d:toScreen() draws zero ui/textbox frames")
	check(#recorded_quads >= 10, "R2-M1: Mode B innerDisplayBack draws panel backdrops + 1px borders")
	local hw, hh = math.floor(d.w / 2), math.floor(d.h / 2)
	local pdesc_gl = { x = -hw + r_pdesc.x, y = -hh + r_pdesc.y, w = r_pdesc.w, h = r_pdesc.h }
	local pprev_gl = { x = -hw + r_pprev.x, y = -hh + r_pprev.y, w = r_pprev.w, h = r_pprev.h }
	local list_gl = { x = -hw + r_list.x, y = -hh + r_list.y, w = r_list.w, h = r_list.h }
	local btn_gl = { x = -hw + r_btn.x, y = -hh + r_btn.y, w = r_btn.w, h = r_btn.h }
	local panel_quad_overlap = false
	for i = 1, 10 do
		local q = recorded_quads[i]
		if q then
			if rectsOverlap(q, list_gl) or rectsOverlap(q, btn_gl) then panel_quad_overlap = true end
			local in_desc = (q.x >= pdesc_gl.x and q.x + q.w <= pdesc_gl.x + pdesc_gl.w and q.y >= pdesc_gl.y and q.y + q.h <= pdesc_gl.y + pdesc_gl.h)
			local in_prev = (q.x >= pprev_gl.x and q.x + q.w <= pprev_gl.x + pprev_gl.w and q.y >= pprev_gl.y and q.y + q.h <= pprev_gl.y + pprev_gl.h)
			if not (in_desc or in_prev) then panel_quad_overlap = true end
		end
	end
	check(not panel_quad_overlap, "R2-M1: rendered panel quads stay strictly within panel rects with zero overlap against c_list/Confirm")
	check(d.display_x >= 0 and d.display_x + d.w <= 800 and d.display_y >= 0 and d.display_y + d.h <= 440,
		"3a: Mode B dialog fits strictly inside safe area")

	-- 1st tap on slot 1: calls on_select once, populates c_preview, does NOT call setInscription
	tapListItem(d, 1)
	check(get_desc_calls() == 1, "3a: 1st tap on inscription slot 1 calls on_select ONCE")
	check(d.c_preview.text:find("Full description for INFUSION:_REGENERATION", 1, true) ~= nil,
		"3a: c_preview captures inscription talent description")
	check(game.tooltip_x == nil and #tooltip_map_calls == 0,
		"3a: map tooltip is intercepted (not shown over screen) and tooltip_x cleared")
	check(#inscribed_calls == 0 and d._unregistered ~= true, "3a: 1st tap does NOT execute self:use()")
	check(d.b_mobile_confirm.disabled == false, "3a: 1st tap enables Confirm button")

	-- 2nd tap on slot 1: calls self:use() ONCE and does NOT re-call on_select
	tapListItem(d, 1)
	check(#inscribed_calls == 1 and inscribed_calls[1].slot == 1 and #removed_calls == 1,
		"3a: 2nd tap on same slot executes replacement ONCE")
	check(get_desc_calls() == 1, "3a: 2nd tap does NOT re-call on_select")

	-- 3b. Category Point spend option (item #4): scroll into view, 1st tap previews cost -> Confirm button spends 1 point
	local d2, player2, inscribed2, removed2 = buildInscriptionScenario()
	tapListItem(d2, 4)
	check(player2.unused_talents_types == 1 and player2.max_inscriptions == 3 and #inscribed2 == 0,
		"3b: 1st tap on Category Point option previews without spending point")
	check(d2.c_preview.text:find("3 -> 4", 1, true) ~= nil and d2.c_preview.text:find("1 -> 0", 1, true) ~= nil,
		"3b: Category Point preview displays slot & category point delta")
	check(d2.b_mobile_confirm.disabled == false, "3b: Category Point selection enables Confirm button")
	-- Scrolling clears prevclick_item so a subsequent tap does NOT accidentally spend the point
	d2.c_list:touchScroll(10)
	d2.c_list:touchScroll(-10)
	check(d2.c_list.prevclick_item == nil, "3b: touchScroll in Mode B clears prevclick_item")
	tapListItem(d2, 4)
	check(player2.unused_talents_types == 1 and #inscribed2 == 0,
		"3b: tapping Category Point again after scroll does NOT accidentally spend point")
	tapConfirmButton(d2)
	check(player2.unused_talents_types == 0 and player2.max_inscriptions == 4 and #inscribed2 == 1 and #removed2 == 1,
		"3b: tapping Confirm button spends 1 Category Point and inscribes ONCE")

	-- 3c. Cancel option (item #5): 1-tap instant exit!
	local d3, player3, inscribed3 = buildInscriptionScenario()
	tapListItem(d3, 5)
	check(d3._unregistered == true and #inscribed3 == 0 and player3.unused_talents_types == 1,
		"3c: Cancel executes in 1 single tap without needing Confirm")

	-- 3d. R1-M1: Real production TouchManager + VariableList + player-inscription horizontal drag disarm
	local d4, player4, inscribed4 = buildInscriptionScenario()
	TouchManager:cancelAll("test_reset")
	-- Scroll item #4 (Category Point spend) into view first
	local vl4 = d4.c_list
	local item4 = vl4.list[4]
	if vl4.scrollbar and item4.start_h + item4.fh > vl4.h then
		vl4:touchScroll(-((item4.start_h + item4.fh) - vl4.h))
	end
	local ui4 = d4.ui_by_ui[vl4]
	local gx4 = d4.display_x + ui4.x + 30
	local gy4 = d4.display_y + ui4.y + item4.start_h - (vl4.scroll or 0) + math.floor(item4.fh * 0.5)
	-- 1st tap via real TouchManager -> previews & arms prevclick_item
	TouchManager:onTouch(d4.mouse, 1, gx4, gy4, 0, 0, 1, false, false, 1, 1000)
	TouchManager:onTouch(d4.mouse, 1, gx4, gy4, 0, 0, 0, true, false, 1, 1060)
	check(vl4.prevclick_item == item4 and player4.unused_talents_types == 1 and #inscribed4 == 0,
		"R1-M1: TouchManager 1st tap arms Category Point option without spending")
	-- Horizontal drag 70px (dy == 0) via real TouchManager -> MUST disarm prevclick_item!
	TouchManager:onTouch(d4.mouse, 2, gx4, gy4, 0, 0, 1, false, false, 1, 1200)
	TouchManager:onTouchMotion(d4.mouse, 2, gx4 + 35, gy4, 35, 0, 1, 1, 1230)
	TouchManager:onTouchMotion(d4.mouse, 2, gx4 + 70, gy4, 35, 0, 1, 1, 1260)
	TouchManager:onTouch(d4.mouse, 2, gx4 + 70, gy4, 0, 0, 0, true, false, 1, 1290)
	check(vl4.prevclick_item == nil,
		"R1-M1: real TouchManager 70px horizontal drag (dy==0) disarms prevclick_item")
	-- Tap same Category Point option again -> MUST NOT spend Category Point!
	TouchManager:onTouch(d4.mouse, 3, gx4, gy4, 0, 0, 1, false, false, 1, 1400)
	TouchManager:onTouch(d4.mouse, 3, gx4, gy4, 0, 0, 0, true, false, 1, 1460)
	check(player4.unused_talents_types == 1 and player4.max_inscriptions == 3 and #inscribed4 == 0,
		"R1-M1: tapping Category Point option after horizontal drag does NOT spend Category Point")
	check(vl4.prevclick_item == item4,
		"R1-M1: post-drag tap cleanly re-arms selection instead of activating")
end

--------------------------------------------------------------------------------
-- 4. Mode B: alchemist-derth stateful identify(true) protection & regen() Mode B -> Mode A
--------------------------------------------------------------------------------
do
	setEnv(1280, 800, 1.0, true, false)
	makeGame{ metatable_game = true }

	local identify_counts = { 0, 0 }
	local action_counts = { 0, 0 }
	local alch_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Alchemist", image = "portrait/alchemist.png" },
		player = { name = "Hero", image = "portrait/player.png" },
		chats = {
			choice = {
				text = "Which elixir would you like to aid me with?",
				answers = {
					{
						"The elixir of the fox.",
						jump = "list",
						action = function() action_counts[1] = action_counts[1] + 1 end,
						on_select = function()
							identify_counts[1] = identify_counts[1] + 1
							game.tooltip_x, game.tooltip_y = 1, 1
							game:tooltipDisplayAtMap(game.w, game.h, "Elixir of the Fox: +3 DEX, +3 CUN")
						end,
					},
					{
						"The elixir of avoidance.",
						jump = "list",
						action = function() action_counts[2] = action_counts[2] + 1 end,
						on_select = function()
							identify_counts[2] = identify_counts[2] + 1
							game.tooltip_x, game.tooltip_y = 1, 1
							game:tooltipDisplayAtMap(game.w, game.h, "Elixir of Avoidance: +6 Defense")
						end,
					},
					{ "[leave]" },
				},
			},
			list = {
				text = "Here is the list of ingredients I am missing.",
				answers = {
					{ "I'll be off." },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}

	local d = ModChat.new(alch_chat, "choice", 500)
	game:registerDialog(d)
	check(d._mobile_preview_mode == true, "4: alchemist choice node enters Mode B")
	check(identify_counts[1] == 0 and identify_counts[2] == 0,
		"4: opening alchemist choice node calls identify(true) 0 times")

	-- Tap Elixir 1 -> calls identify(true) ONCE
	tapListItem(d, 1)
	check(identify_counts[1] == 1 and identify_counts[2] == 0 and action_counts[1] == 0,
		"4: 1st tap on Elixir 1 calls identify(true) ONCE and does not accept quest")
	check(d.c_preview.text:find("Elixir of the Fox", 1, true) ~= nil, "4: c_preview shows Elixir of the Fox")
	check(rawget(game, "tooltipDisplayAtMap") == nil,
		"4: metatable-inherited game.tooltipDisplayAtMap restored cleanly without shadowing")

	-- Switch to Elixir 2, then back to Elixir 1 -> Elixir 1 uses cache (identify_counts[1] stays 1!)
	tapListItem(d, 2)
	check(identify_counts[2] == 1 and d.c_preview.text:find("Elixir of Avoidance", 1, true) ~= nil,
		"4: tapping Elixir 2 previews Elixir 2 (identify count = 1)")
	tapListItem(d, 1)
	check(identify_counts[1] == 1 and d.c_preview.text:find("Elixir of the Fox", 1, true) ~= nil,
		"4: revisiting Elixir 1 uses cached preview without re-calling identify(true)")

	-- Confirm Elixir 1 via bottom 44dp Confirm button -> calls action ONCE, transitions via regen() to Mode A 'list'
	tapConfirmButton(d)
	check(action_counts[1] == 1 and identify_counts[1] == 1,
		"4: Confirm button executes Elixir 1 action ONCE without re-calling on_select")
	local d_next = d.next_dialog
	check(d_next ~= nil and d_next.cur_id == "list", "4: regen() created new dialog on 'list' node")
	check(d_next._mobile_preview_mode == false and d_next.c_preview == nil and d_next.b_mobile_confirm == nil,
		"4: regen() to normal 'list' node cleanly switches back to Mode A")
	check(d_next.c_list.click_select == false, "4: Mode A 'list' node restores 1-tap click_select=false")
	check(d_next._mobile_show_side_portraits == true,
		"4: 1280x800 tablet restores side ChatPortraits on Mode A after regen() (original width preserved)")
	tapListItem(d_next, 1)
	check(d_next._unregistered == true, "4: Mode A 'list' node exits on 1 single tap")

	-- [leave] inside choice node executes on 1 single tap without calling any on_select
	local d_leave = ModChat.new(alch_chat, "choice", 500)
	game:registerDialog(d_leave)
	tapListItem(d_leave, 3)
	check(d_leave._unregistered == true and identify_counts[1] == 1 and identify_counts[2] == 1,
		"4: [leave] inside Mode B executes on 1 tap without calling any on_select")

	-- R2-N4: keyboard/D-pad MOVE_DOWN onto non-gated [leave] resets c_preview to neutral hint
	local d_nav = ModChat.new(alch_chat, "choice", 500)
	game:registerDialog(d_nav)
	tapListItem(d_nav, 1)
	check(d_nav.c_preview.text:find("Elixir of the Fox", 1, true) ~= nil and d_nav.b_mobile_confirm.disabled == false,
		"R2-N4: preview shows Elixir 1 before keyboard navigation to [leave]")
	d_nav.c_list.key:triggerVirtual("MOVE_DOWN") -- Elixir 2
	d_nav.c_list.key:triggerVirtual("MOVE_DOWN") -- [leave]
	check(d_nav._mobile_selected_item == nil and d_nav.b_mobile_confirm.disabled == true,
		"R2-N4: keyboard focus on [leave] clears selection and disables Confirm")
	check(d_nav.c_preview.text:find("Tap an option to preview details", 1, true) ~= nil,
		"R2-N4: keyboard focus on [leave] resets c_preview to neutral hint")
end

--------------------------------------------------------------------------------
-- 5. Mode B: Real data/chats/worldly-knowledge.lua (mandatory choice, no fake Cancel)
--------------------------------------------------------------------------------
do
	setEnv(1371, 617, 1.71, true, false)
	local learned = {}
	local player = {
		name = "Hero",
		getName = function() return "Hero" end,
		T_WORLDLY_KNOWLEDGE = "T_WORLDLY_KNOWLEDGE",
		callTalent = function()
			return {
				all = { ["technique/conditioning"] = true, ["cunning/survival"] = true },
				antimagic = {},
				normal = {},
			}
		end,
		attr = function() return false end,
		knowTalentType = function() return nil end,
		getTalentTypeFrom = function(_, tt)
			return { type = tt, name = tt:gsub(".*/", ""), description = "Category description for " .. tt }
		end,
		setTalentTypeMastery = function() end,
		learnTalentType = function(_, tt) learned[#learned + 1] = tt end,
	}
	makeGame{ player = player }
	local chat = EngineChat.new("worldly-knowledge", player, player, {})
	local d = ModChat.new(chat, chat.default_id, 500)
	game:registerDialog(d)

	check(d._mobile_preview_mode == true, "5: worldly-knowledge enters Mode B")
	check(#d.list == 2, "5: worldly-knowledge has exact 2 mandatory choices (no fake Cancel added)")
	local btn_count = 0
	for _, u in ipairs(d.uis) do
		if u.ui == d.b_mobile_confirm or (u.ui.fct and u.ui.text and u.ui.force_h) then
			btn_count = btn_count + 1
		end
	end
	check(btn_count == 1, "5: worldly-knowledge has ONLY the single Confirm button (no fabricated Cancel button)")
	check(d.b_mobile_confirm.h >= math.floor(44 * 1.71),
		("5: 1371x617@1.71 Confirm button respects 44dp (got %d >= %d)"):format(d.b_mobile_confirm.h, math.floor(44 * 1.71)))
	check(d._mobile_show_side_portraits == false and d.c_mobile_header ~= nil and d.c_mobile_header_icon ~= nil,
		"5: 1371x617@1.71 Mode B hides side portraits and displays inline speaker header")

	local ok_draw = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
	check(ok_draw, "5: 1371x617@1.71 Mode B d:toScreen() succeeds")

	-- Clicking disabled Confirm button before selecting does nothing
	tapConfirmButton(d)
	check(#learned == 0 and d._unregistered ~= true, "5: disabled Confirm button does nothing before selection")

	-- Select option 1 -> preview -> Confirm -> learns category
	tapListItem(d, 1)
	check(#learned == 0 and d.c_preview.text:find("Category description for", 1, true) ~= nil,
		"5: 1st tap previews worldly-knowledge category without learning")
	tapConfirmButton(d)
	check(#learned == 1 and d._unregistered == true, "5: Confirm learns selected category and closes chat")
end

--------------------------------------------------------------------------------
-- 6. Error safety: game.tooltipDisplayAtMap ALWAYS restored even when on_select errors
--------------------------------------------------------------------------------
do
	for _, use_mt in ipairs({ false, true }) do
		setEnv(800, 440, 1.0, true, false)
		local g = makeGame{ metatable_game = use_mt }
		local orig_fn = g.tooltipDisplayAtMap
		local err_chat = {
			chat_dialog = "mod.dialogs.Chat",
			npc = { name = "Faulty NPC" },
			player = { name = "Hero" },
			chats = {
				welcome = {
					text = "Broken tooltip test",
					answers = {
						{
							"Buggy option",
							on_select = function()
								game.tooltip_x, game.tooltip_y = 1, 1
								error("simulated addon on_select failure")
							end,
						},
					},
				},
			},
			get = function(self, id) return self.chats[id] end,
			replace = function(_, s) return s end,
		}
		local d = ModChat.new(err_chat, "welcome", 500)
		game:registerDialog(d)
		local ok = pcall(function() tapListItem(d, 1) end)
		check(ok, ("6 [mt=%s]: failing on_select does not crash chat dialog"):format(tostring(use_mt)))
		check(game.tooltipDisplayAtMap == orig_fn,
			("6 [mt=%s]: game.tooltipDisplayAtMap unconditionally restored after on_select error"):format(tostring(use_mt)))
		if use_mt then
			check(rawget(game, "tooltipDisplayAtMap") == nil,
				"6 [mt=true]: metatable game has no leftover own tooltipDisplayAtMap field")
		end
		check(game.tooltip_x == nil and game.tooltip_y == nil,
			("6 [mt=%s]: game.tooltip_x/y cleared after on_select error"):format(tostring(use_mt)))
	end
end

--------------------------------------------------------------------------------
-- 7. Locale coverage (en_US ASCII-safe vs zh_hans) & real d:toScreen() across resolutions
--------------------------------------------------------------------------------
do
	local preview_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Master Alchemist", image = "portrait/alchemist.png" },
		player = { name = "Hero", image = "portrait/player.png" },
		chats = {
			welcome = {
				text = "Choose a reward carefully.",
				answers = {
					{
						"Option Alpha",
						on_select = function()
							game:tooltipDisplayAtMap(game.w, game.h, "Detailed description line 1.\nDetailed description line 2.")
						end,
					},
					{ "Cancel" },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}

	local locales = {
		{ zh = false, name = "en_US" },
		{ zh = true, name = "zh_hans" },
	}
	local resolutions = {
		{ w = 640, h = 360, dp = 1.0 },
		{ w = 800, h = 440, dp = 1.0 },
		{ w = 1371, h = 617, dp = 1.71 },
		{ w = 1280, h = 800, dp = 1.0 },
	}
	for _, loc in ipairs(locales) do
		for _, r in ipairs(resolutions) do
			setEnv(r.w, r.h, r.dp, true, loc.zh)
			makeGame()
			local d = ModChat.new(preview_chat, "welcome", 500)
			game:registerDialog(d)
			if not loc.zh then
				check(not hasNonAscii(d.c_preview.text) and not hasNonAscii(d.b_mobile_confirm.text),
					("7 [%s %dx%d]: en_US labels are strictly ASCII"):format(loc.name, r.w, r.h))
			else
				check(d.c_preview.text:find("预览", 1, true) ~= nil and d.b_mobile_confirm.text:find("确认", 1, true) ~= nil,
					("7 [%s %dx%d]: zh_hans renders localized preview hint & Confirm label"):format(loc.name, r.w, r.h))
			end
			check(d.display_x >= 0 and d.display_x + d.w <= r.w and d.display_y >= 0 and d.display_y + d.h <= r.h,
				("7 [%s %dx%d]: Mode B dialog within safe bounds"):format(loc.name, r.w, r.h))
			local ok1 = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
			tapListItem(d, 1)
			local ok2 = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
			check(ok1 and ok2, ("7 [%s %dx%d]: d:toScreen() succeeds before and after preview tap"):format(loc.name, r.w, r.h))
		end
	end
end

--------------------------------------------------------------------------------
-- 8. Desktop (isMobileUI() == false): 100% untouched
--------------------------------------------------------------------------------
do
	setEnv(1280, 800, 1.0, false, false)
	makeGame()
	local desktop_used = 0
	local desktop_sel = 0
	local pc_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Alchemist", image = "portrait/alchemist.png" },
		player = { name = "Hero", image = "portrait/player.png" },
		chats = {
			choice = {
				text = "Pick an elixir:",
				answers = {
					{
						"Elixir of the Fox",
						action = function() desktop_used = desktop_used + 1 end,
						on_select = function()
							desktop_sel = desktop_sel + 1
							game:tooltipDisplayAtMap(game.w, game.h, "Desktop tooltip")
						end,
					},
					{ "Leave" },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}
	local d = ModChat.new(pc_chat, "choice", 500)
	game:registerDialog(d)
	check(d._mobile_preview_mode == false, "8: Desktop never activates mobile Mode B")
	check(d.c_preview == nil and d.b_mobile_confirm == nil and d.c_mobile_header == nil,
		"8: Desktop creates no mobile preview/confirm/header widgets")
	check(d.c_list.click_select == false and d.c_list.button_style == false,
		"8: Desktop VariableList keeps click_select=false and button_style=false")
	check(d.ui_by_ui[d._npc_frame] ~= nil and d.ui_by_ui[d._player_frame] ~= nil,
		"8: Desktop keeps both side ChatPortraits")
	tapListItem(d, 1)
	check(desktop_sel == 1 and desktop_used == 1 and #tooltip_map_calls == 1 and d._unregistered == true,
		"8: Desktop single click calls native on_select (tooltipDisplayAtMap) and use immediately")
	local ok = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
	check(ok, "8: Desktop d:toScreen() succeeds")
end

--------------------------------------------------------------------------------
-- 9. Round-1 Nit Regression Checks (R2-N1, R2-N2, R2-N3)
--------------------------------------------------------------------------------
do
	-- R2-N1: narrow (640x360) -> wide (1280x800) reclampToSafeArea syncs portrait height & force_y
	setEnv(640, 360, 1.0, true, false)
	makeGame()
	local narrow_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Sun Paladin", image = "portrait/sun_paladin.png" },
		player = { name = "Hero", image = "portrait/player.png" },
		chats = {
			welcome = {
				text = "Short greeting.",
				answers = { { "Hello." } },
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}
	local d = ModChat.new(narrow_chat, "welcome", 500)
	game:registerDialog(d)
	check(d._mobile_show_side_portraits == false, "R2-N1: starts narrow without side portraits")
	-- Simulate screen widening / rotation to 1280x800
	setEnv(1280, 800, 1.0, true, false)
	d:reclampToSafeArea()
	local frameh = -d.frame.oy1 + d.frame.oy2
	check(d._mobile_show_side_portraits == true, "R2-N1: narrow->wide transition enables side portraits")
	check(d.h + frameh >= 256, ("R2-N1: narrow->wide enforces min height >= back.h (h+frameh=%d)"):format(d.h + frameh))
	local portrait_top = d.display_y + d.frame.oy1
	local portrait_bot = portrait_top + 256
	check(portrait_top >= 0 and portrait_bot <= 800,
		("R2-N1: side portraits stay strictly within safe area Y (%d..%d)"):format(portrait_top, portrait_bot))
	-- Second reclampToSafeArea() preserves synced geometry
	local prev_y, prev_h = d.display_y, d.h
	d:reclampToSafeArea()
	check(d.display_y == prev_y and d.h == prev_h,
		"R2-N1: repeated reclampToSafeArea() preserves synced force_y and height")

	-- R2-N2: ChatPortrait:displayCompactIcon scales self.back_texture tw/th proportionally
	local cp = ChatPortrait.new{ side = "right", actor = { name = "Talent", image = "talents/fire.png", chat_portrait_background = "ui/chat_talents_bg.png" } }
	local bg_call = nil
	cp.back_texture = {
		w = 96, h = 96, tw = 128, th = 128,
		t = { toScreenFull = function(_, x, y, dw, dh, tw, th)
			bg_call = { x = x, y = y, dw = dw, dh = dh, tw = tw, th = th }
		end },
	}
	cp:displayCompactIcon(10, 20, 32, 10, 20)
	local inner = 28
	check(bg_call ~= nil and bg_call.dw == inner and bg_call.dh == inner
		and math.abs(bg_call.tw - (128 * inner / 96)) < 1e-6
		and math.abs(bg_call.th - (128 * inner / 96)) < 1e-6,
		"R2-N2: displayCompactIcon scales back_texture tw/th proportionally by inner/w, inner/h")

	-- R2-N3: Mode B ih in [130..137] at font_scale=170% never overflows b_mobile_confirm past ih
	config.settings.font_scale = 170
	local tight_chat = {
		chat_dialog = "mod.dialogs.Chat",
		npc = { name = "Alchemist" },
		player = { name = "Hero" },
		chats = {
			choice = {
				text = "Pick an elixir.",
				answers = {
					{ "Elixir 1", on_select = function() game:tooltipDisplayAtMap(1, 1, "Desc 1") end },
					{ "Cancel" },
				},
			},
		},
		get = function(self, id) return self.chats[id] end,
		replace = function(_, s) return s end,
	}
	-- Probe vertical chrome overhead (iy + 5 + pad_y*2) so safe_h yields exact ih in [130..137]
	setEnv(640, 200, 1.0, true, false)
	makeGame()
	local probe_dt = ModChat.new(tight_chat, "choice", 500)
	game:registerDialog(probe_dt)
	local chrome_h = 200 - probe_dt.ih
	for test_ih = 130, 137 do
		setEnv(640, test_ih + chrome_h, 1.0, true, false)
		makeGame()
		local dt = ModChat.new(tight_chat, "choice", 500)
		game:registerDialog(dt)
		check(dt.ih == test_ih, ("R2-N3: real safe_h produced exact ih=%d (got %d)"):format(test_ih, dt.ih))
		local btn_u = dt.ui_by_ui[dt.b_mobile_confirm]
		local btn_bot = btn_u.y + dt.b_mobile_confirm.h
		check(btn_bot <= dt.iy + dt.ih,
			("R2-N3 [ih=%d, font_scale=170%%]: Confirm bottom (%d) <= iy+ih (%d)"):format(test_ih, btn_bot, dt.iy + dt.ih))
		check(dt.c_mobile_header == nil and dt.c_mobile_header_icon == nil,
			("R2-N3 [ih=%d, font_scale=170%%]: inline header cleanly omitted when space is tight"):format(test_ih))
	end
	config.settings.font_scale = 100
end

--------------------------------------------------------------------------------
-- 10. Batch 101c (P1 #16): Full Long NPC Speaker Name in Mode A & Mode B
--     across {320x240, 640x360, 800x440, 1280x800} x {50, 100, 200, 300}% font
--     x {en_US, zh_hans}, zero clipping and zero duplication across relayouts
--------------------------------------------------------------------------------
do
	local function countLiteral(haystack, needle)
		local count, pos = 0, 1
		while true do
			local i = haystack:find(needle, pos, true)
			if not i then break end
			count = count + 1
			pos = i + #needle
		end
		return count
	end

	local b101c_res = {
		{ name = "320x240",  w = 320,  h = 240, dp = 1.0 },
		{ name = "640x360",  w = 640,  h = 360, dp = 1.0 },
		{ name = "800x440",  w = 800,  h = 440, dp = 1.0 },
		{ name = "1280x800", w = 1280, h = 800, dp = 1.0 },
	}
	local b101c_scales = { 50, 100, 200, 300 }
	local b101c_locs = {
		{ name = "en_US", zh = false,
			long_npc = "Archmage Tarelion the Grand Chronomancer of the Angolwen Spire (Elder)",
			suffix = "(Elder)",
			short_npc = "Guard" },
		{ name = "zh_hans", zh = true,
			long_npc = "安格文高塔大时空法师塔雷利昂阁下（远古守护者·第三席）",
			suffix = "第三席",
			short_npc = "守卫" },
	}

	local function makeSpeakerChat(npc_name, mode_b)
		local used = {}
		local answers
		if mode_b then
			answers = {
				{
					"Accept Arcane Gift",
					on_select = function() game:tooltipDisplayAtMap(1, 1, "Grants +2 Magic and +10% spellpower.") end,
					action = function() used[#used + 1] = "gift" end,
				},
				{ "Leave", action = function() used[#used + 1] = "leave" end },
			}
		else
			answers = {
				{ "Tell me more.", action = function() used[#used + 1] = "more" end },
				{ "Farewell.", action = function() used[#used + 1] = "bye" end },
			}
		end
		return {
			chat_dialog = "mod.dialogs.Chat",
			npc = { name = npc_name, image = "portrait/alchemist.png" },
			player = { name = "Hero", image = "portrait/player.png" },
			chats = {
				welcome = {
					text = "Welcome, traveler. Listen closely to the tale of the ancient spellblaze.",
					answers = answers,
				},
			},
			get = function(self, id) return self.chats[id] end,
			replace = function(_, s) return s end,
		}, used
	end

	for _, r in ipairs(b101c_res) do
		for _, fs in ipairs(b101c_scales) do
			for _, loc in ipairs(b101c_locs) do
				for _, mode_b in ipairs({ false, true }) do
					local mname = mode_b and "ModeB" or "ModeA"
					local tag = ("10 [%s %s fs=%d %s]"):format(mname, r.name, fs, loc.name)
					config.settings.font_scale = fs
					setEnv(r.w, r.h, r.dp, true, loc.zh)
					makeGame()
					local chat_long, used_long = makeSpeakerChat(loc.long_npc, mode_b)
					local d = ModChat.new(chat_long, "welcome", 500)
					game:registerDialog(d)

					check(d._mobile_preview_mode == mode_b, tag .. ": expected chat mode")
					local orig_body = d.text

					if d._mobile_show_side_portraits then
						-- Side portrait fits full name via proportional scaling; body omits prefix (zero duplication)
						check(d.c_mobile_header == nil, tag .. ": side-portrait mode omits inline header")
						check(d.c_desc.text == orig_body, tag .. ": side-portrait mode keeps original body without duplicating speaker name")
					elseif d.c_mobile_header then
						-- Inline header only exists when the FULL name fits without clipping!
						local hdr_txt = tostring(d.c_mobile_header.text or "")
						check(hdr_txt:find(loc.long_npc, 1, true) ~= nil and hdr_txt:find(loc.suffix, 1, true) ~= nil,
							tag .. ": inline header holds complete speaker name including suffix")
						check(d.c_mobile_header.auto_height == true, tag .. ": inline header never clips via auto_height=false")
						check(countLiteral(tostring(d.c_desc.text or ""), loc.long_npc) == 0,
							tag .. ": when inline header fits, body does not duplicate speaker name")
					else
						-- Inline header exceeded budget -> omitted, and complete speaker name prepended to scrollable c_desc EXACTLY ONCE!
						check(d.c_mobile_header_icon == nil, tag .. ": omitted inline header also omits icon")
						local body_txt = tostring(d.c_desc.text or "")
						check(countLiteral(body_txt, loc.long_npc) == 1,
							tag .. ": complete speaker name appears in c_desc EXACTLY ONCE (got " .. countLiteral(body_txt, loc.long_npc) .. ")")
						check(body_txt:find(loc.suffix, 1, true) ~= nil,
							tag .. ": distinguishing suffix preserved in scrollable body")
						check(d.text == orig_body, tag .. ": self.text stays unmutated")
						-- Force repeated relayout via reclampToSafeArea & rebuild -> still EXACTLY ONCE across header+body!
						d:reclampToSafeArea()
						local rebuilt_uis = d:_buildMobileChatUIs(d.ih or 160)
						d:loadUI(rebuilt_uis)
						if d._layoutUIs then d:_layoutUIs(3, true) end
						local re_hdr = d.c_mobile_header and tostring(d.c_mobile_header.text or "") or ""
						local re_body = tostring(d.c_desc.text or "")
						local re_total = countLiteral(re_hdr, loc.long_npc) + countLiteral(re_body, loc.long_npc)
						check(re_total == 1,
							tag .. ": repeated relayout never duplicates speaker name (got " .. re_total .. ")")
						if d.c_mobile_header then
							check(d.c_mobile_header.auto_height == true and countLiteral(re_body, loc.long_npc) == 0,
								tag .. ": relayout inline header fits unclipped with zero body duplication")
						end
					end

					local ok_draw = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
					check(ok_draw, tag .. ": d:toScreen() succeeds cleanly")

					-- Verify Mode B selective 2-tap still works cleanly with long speaker name
					if mode_b then
						tapListItem(d, 1)
						check(#used_long == 0 and d._mobile_selected_item ~= nil,
							tag .. ": Mode B 1st tap previews without executing")
						tapConfirmButton(d)
						check(#used_long == 1 and used_long[1] == "gift" and d._unregistered == true,
							tag .. ": Mode B Confirm executes cleanly")
					end
				end
			end
		end
	end

	-- Explicitly assert that at 640x360 @ 100% the long NPC name exceeds inline header budget
	-- and falls back to scrollable body in BOTH Mode A and Mode B (catching the exact P1 #16 regression!)
	config.settings.font_scale = 100
	for _, mode_b in ipairs({ false, true }) do
		setEnv(640, 360, 1.0, true, false)
		makeGame()
		local long_name = "Archmage Tarelion the Grand Chronomancer of the Angolwen Spire (Elder)"
		local c_long = makeSpeakerChat(long_name, mode_b)
		local dl = ModChat.new(c_long, "welcome", 500)
		game:registerDialog(dl)
		check(dl.c_mobile_header == nil, ("10 [640x360 %s]: long name omits clipped inline header"):format(mode_b and "ModeB" or "ModeA"))
		check(countLiteral(tostring(dl.c_desc.text or ""), long_name) == 1,
			("10 [640x360 %s]: long name prepended to scrollable c_desc exactly once"):format(mode_b and "ModeB" or "ModeA"))

		-- Short name at same 640x360 @ 100% keeps inline header without body duplication
		local c_short = makeSpeakerChat("Guard", mode_b)
		local ds = ModChat.new(c_short, "welcome", 500)
		game:registerDialog(ds)
		check(ds.c_mobile_header ~= nil and countLiteral(tostring(ds.c_desc.text or ""), "Guard") == 0,
			("10 [640x360 %s]: short name keeps inline header with zero body duplication"):format(mode_b and "ModeB" or "ModeA"))
	end

	-- R1-M1: Unescaped literal '#' in NPC speaker names ("Guard #7", "Captain #1 & #2") never corrupts
	-- C sdl_font_draw() / toTString() '#' markup delimiters in inline header OR body fallback!
	local function scanHashMarkup(str)
		local s = tostring(str or "")
		local out_text = {}
		local in_tag = false
		local cur_tag = {}
		for i = 1, #s do
			local ch = s:sub(i, i)
			if ch == "#" then
				if in_tag then
					local tag = table.concat(cur_tag)
					if tag == "" or not (tag:match("^[A-Za-z0-9_]+$") or tag:match("^{[^}]+}$")) then
						return false, "invalid_tag:" .. tag, table.concat(out_text)
					end
					in_tag = false
					cur_tag = {}
				else
					in_tag = true
					cur_tag = {}
				end
			else
				if in_tag then
					cur_tag[#cur_tag + 1] = ch
				else
					out_text[#out_text + 1] = ch
				end
			end
		end
		if in_tag then
			return false, "unclosed_hash", table.concat(out_text)
		end
		return true, nil, table.concat(out_text)
	end

	local hash_cases = {
		{ raw = "#GOLD#Guard #7#LAST#", expect = "Guard 7" },
		{ raw = "Guard #7",             expect = "Guard 7" },
		{ raw = "Captain #1 & #2",      expect = "Captain 1 & 2" },
		{ raw = "#GOLD#守卫#LAST# #7",   expect = "守卫 7" },
		{ raw = "#GOLD#Archmage#LAST# #9 of Angolwen Spire — Grand Keeper of the Seventh Seal", expect = "Archmage 9 of Angolwen Spire — Grand Keeper of the Seventh Seal" },
	}
	config.settings.font_scale = 100
	for _, hc in ipairs(hash_cases) do
		for _, mode_b in ipairs({ false, true }) do
			-- Check compact (320x240, 640x360) AND wide portrait (1280x800, R1-M1a)!
			for _, vp in ipairs({ { w = 320, h = 240 }, { w = 640, h = 360 }, { w = 1280, h = 800 } }) do
				local tag = ("R1-M1 [%s %dx%d %s]"):format(hc.raw, vp.w, vp.h, mode_b and "ModeB" or "ModeA")
				setEnv(vp.w, vp.h, 1.0, true, false)
				makeGame()
				local ch = makeSpeakerChat(hc.raw, mode_b)
				ch.chats.welcome.text = "#LIGHT_GREEN#Greetings!#LAST# Follow me to the portal."
				local dlg = ModChat.new(ch, "welcome", 500)
				game:registerDialog(dlg)

				local function verifyHashFree(phase)
					-- R1-M1a: Wide portrait ChatPortrait name must also be sanitized without mutating raw npc.name!
					check(ch.npc.name == hc.raw, tag .. " [" .. phase .. "]: live npc.name stays unmutated")
					if dlg._npc_frame then
						local ok_p, err_p, plain_p = scanHashMarkup(dlg._npc_frame.name)
						check(ok_p and not tostring(dlg._npc_frame.name):find("#", 1, true),
							tag .. " [" .. phase .. "]: ChatPortrait name has zero stray '#' (" .. tostring(err_p) .. ")")
						check(plain_p == hc.expect,
							tag .. " [" .. phase .. "]: ChatPortrait name matches '" .. hc.expect .. "' (got '" .. tostring(plain_p) .. "')")
						check(not plain_p:find("LAST", 1, true),
							tag .. " [" .. phase .. "]: ChatPortrait name never leaks 'LAST'")
					end
					if dlg.c_mobile_header then
						local ok_h, err_h, plain_h = scanHashMarkup(dlg.c_mobile_header.text)
						check(ok_h, tag .. " [" .. phase .. "]: inline header valid '#' parity (" .. tostring(err_h) .. ")")
						check(plain_h:find(hc.expect, 1, true) ~= nil and not plain_h:find("LAST", 1, true),
							tag .. " [" .. phase .. "]: inline header renders sanitized name without 'LAST'")
					end
					local ok_b, err_b, plain_b = scanHashMarkup(dlg.c_desc.text)
					check(ok_b, tag .. " [" .. phase .. "]: body valid '#' parity (" .. tostring(err_b) .. ")")
					check(plain_b:find("Greetings! Follow me to the portal.", 1, true) ~= nil,
						tag .. " [" .. phase .. "]: dialogue text not swallowed by stray '#'")
					if not dlg.c_mobile_header and not dlg._mobile_show_side_portraits then
						check(plain_b:find(hc.expect, 1, true) ~= nil and not plain_b:find("LAST", 1, true),
							tag .. " [" .. phase .. "]: body fallback renders complete sanitized speaker name without 'LAST'")
					end
				end

				verifyHashFree("initial")
				dlg:reclampToSafeArea()
				local reb = dlg:_buildMobileChatUIs(120) -- force body-prefix fallback via ultra-short height
				dlg:loadUI(reb)
				if dlg._layoutUIs then dlg:_layoutUIs(3, true) end
				verifyHashFree("relayout_body_fallback")
			end
		end
	end
	config.settings.font_scale = 100
end

orig_print(string.format("mobile_chat_dialogs_87_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
