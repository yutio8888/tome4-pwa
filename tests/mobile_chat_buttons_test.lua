-- Tests for mobile button-style Chat / VariableList options
local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G.class = require("engine.class")

local draw_quads = {}
local draw_tex_calls = {}
_G.core = {
	display = {
		glScissor = function() end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
	},
}

local is_mobile = true
_G.util = {
	isMobileUI = function() return is_mobile end,
	dp = function(v) return v end,
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if hi and hi < lo then return lo end
		if v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 1280, h = 720 } end,
}

local mock_font = {
	lineSkip = function() return 18 end,
	draw = function(_, text, max_w)
		-- Simulate wrapping: 1 line per 24 chars (or forced multi-line when text contains "\n")
		local lines = {}
		local chunks = {}
		for part in (tostring(text) .. "\n"):gmatch("(.-)\n") do
			chunks[#chunks + 1] = part
		end
		for _, ch in ipairs(chunks) do
			local per_line = math.max(8, math.floor((max_w or 200) / 10))
			if #ch <= per_line then
				lines[#lines + 1] = { _tex = {}, _tex_w = #ch * 10, _tex_h = 18, w = #ch * 10, h = 18 }
			else
				local idx = 1
				while idx <= #ch do
					local seg = ch:sub(idx, idx + per_line - 1)
					lines[#lines + 1] = { _tex = {}, _tex_w = #seg * 10, _tex_h = 18, w = #seg * 10, h = 18 }
					idx = idx + per_line
				end
			end
		end
		if #lines == 0 then
			lines[1] = { _tex = {}, _tex_w = 10, _tex_h = 18, w = 10, h = 18 }
		end
		return lines
	end,
}

local BaseStub = {
	init = function(self, t)
		self.font = t.font or mock_font
		self.font_h = 18
		self.ui = t.ui or "chat"
		self.focus_decay_max = 10
		self.focus_decay_max_d = 10
		self.mouse = {
			reset = function() end,
			registerZone = function(m, x, y, w, h, cb)
				local z = { x = x, y = y, w = w, h = h, cb = cb }
				m._zone = z
				return z
			end,
		}
		self.key = {
			reset = function() end,
			addBinds = function(k, b) k._binds = b end,
			addCommands = function(k, c) k._cmds = c end,
		}
		if self.generate then self:generate() end
	end,
	makeFrame = function(_, _, fw, fh)
		return { w = fw or 200, h = fh or 18, b4 = { w = 4 }, b6 = { w = 4 }, b8 = { w = 6, h = 4 }, b2 = { h = 4 } }
	end,
	drawFrame = function() end,
	textureToScreen = function(_, tex, x, y)
		draw_tex_calls[#draw_tex_calls + 1] = { tex = tex, x = x, y = y }
	end,
	sound = function() end,
}

local FocusableStub = {}
local SliderStub = {
	new = function(t)
		return {
			size = t.size,
			max = math.max(0, t.max or 0),
			pos = 0,
			w = 12,
			display = function() end,
		}
	end,
}

package.loaded["engine.ui.Base"] = BaseStub
package.loaded["engine.ui.Focusable"] = FocusableStub
package.loaded["engine.ui.Slider"] = SliderStub

local VariableList = require("engine.ui.VariableList")

--------------------------------------------------------------------------------
-- 1. Mobile button-style VariableList: heights, vertical centering, gap hit-test, display
--------------------------------------------------------------------------------
local used_items = {}
local vl = VariableList.new{
	width = 300,
	max_height = 400,
	min_items_shown = 0,
	min_item_h = 44,
	item_pad_y = 8,
	item_pad_x = 10,
	item_gap = 6,
	button_style = true,
	list = {
		{ name = "a) Lead the way" },
		{ name = "b) This is a very long escort dialogue option that wraps onto multiple lines cleanly in narrow boxes" },
		{ name = "c) Leave" },
	},
	fct = function(item, idx)
		used_items[#used_items + 1] = idx
	end,
}

check(vl.button_style == true, "button_style enabled")
check(vl.list[1].fh == 44, "Single-line option respects min_item_h=44 (got " .. tostring(vl.list[1].fh) .. ")")
check(vl.list[1]._texs[1].y == math.floor((44 - 18) * 0.5), "Single-line text vertically centered in 44px button")
check(vl.list[2].fh > 44, "Multi-line wrapped option expands height above min_item_h (got " .. tostring(vl.list[2].fh) .. ")")
check(vl.list[2].start_h == vl.list[1].fh + 6, "item_gap=6 separates item 1 and item 2")
check(vl.list[3].start_h == vl.list[2].start_h + vl.list[2].fh + 6, "item_gap=6 separates item 2 and item 3")
check(vl._total_h == vl.list[3].start_h + vl.list[3].fh, "No trailing gap after last item")

-- Hit-test top and bottom edges of item 1
used_items = {}
vl.mouse._zone.cb("left", 50, 0, 0, 0, 50, 0, "button")
check(used_items[#used_items] == 1, "Top edge (y=0) hits item 1")
vl.mouse._zone.cb("left", 50, 43, 0, 0, 50, 43, "button")
check(used_items[#used_items] == 1, "Bottom edge (y=43) hits item 1")

-- Hit-test inside item_gap seam (y=44..49) -> MUST NOT trigger any item!
local prev_count = #used_items
vl.mouse._zone.cb("left", 50, 46, 0, 0, 50, 46, "button")
check(#used_items == prev_count, "Tapping inside item_gap seam does not mis-trigger any option")

-- Hit-test top of item 2 (y=50)
vl.mouse._zone.cb("left", 50, 50, 0, 0, 50, 50, "button")
check(used_items[#used_items] == 2, "Top edge of item 2 (y=50) hits item 2")

-- Display draws quads and applies item_pad_x offset to text
draw_quads = {}
draw_tex_calls = {}
vl.focused = true
vl:display(10, 20, 1, 10, 20)
check(#draw_quads >= 18, "button_style display draws background + borders + accent for 3 items")
check(draw_tex_calls[1].x == 10 + 4 + 10, "Text X includes frame_sel.b4.w + item_pad_x")

--------------------------------------------------------------------------------
-- 2. 6-option scrolling: _total_h includes gaps, onSelect(6), touchScroll + hit-test
--------------------------------------------------------------------------------
local six_items = {}
for i = 1, 6 do
	six_items[i] = { name = string.char(96 + i) .. ") Escort #" .. i }
end
used_items = {}
local vl6 = VariableList.new{
	width = 300,
	max_height = 160,
	min_items_shown = 0,
	min_item_h = 44,
	item_pad_y = 8,
	item_pad_x = 10,
	item_gap = 6,
	button_style = true,
	list = six_items,
	fct = function(item, idx)
		used_items[#used_items + 1] = idx
	end,
}
check(vl6.scrollbar ~= nil, "6 big buttons in 160px creates scrollbar")
check(vl6._total_h == 6 * 44 + 5 * 6, "6-item _total_h includes 5 inter-item gaps (" .. tostring(vl6._total_h) .. ")")

-- onSelect to last item (6) scrolls bottom of item 6 into view
vl6.sel = 6
vl6:onSelect()
local last_item = vl6.list[6]
check(last_item.start_h + last_item.fh <= vl6.scrollbar.pos + vl6.h,
	"onSelect(6) scrolls so bottom of last item is completely visible")

-- touchScroll back to top, then scroll down 100px and tap y=20 -> should hit item 3 (start_h=100..144)
vl6:touchScroll(9999)
check(vl6.scroll == 0, "touchScroll(+9999) clamps to top (0)")
vl6:touchScroll(-100)
check(vl6.scroll == 100, "touchScroll(-100) scrolls down 100px")
used_items = {}
vl6.mouse._zone.cb("left", 40, 20, 0, 0, 40, 20, "button")
check(used_items[1] == 3, "After scrolling 100px, tapping y=20 hits item 3 (start_h=100)")

--------------------------------------------------------------------------------
-- 3. tome/dialogs/Chat.lua mobile vs desktop integration
--------------------------------------------------------------------------------
local captured_vl_opts = {}
local orig_vl_new = VariableList.new
local WrappedVL = {
	new = function(t)
		captured_vl_opts[#captured_vl_opts + 1] = t
		return orig_vl_new(t)
	end,
}
package.loaded["engine.ui.VariableList"] = WrappedVL
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		return { w = t.width or 200, h = t.auto_height and 90 or (t.height or 90) }
	end,
}
package.loaded["engine.ui.Separator"] = { new = function() return { w = 10, h = 4 } end }
package.loaded["engine.ui.ActorFrame"] = { new = function() return { w = 64, h = 64 } end }
package.loaded["engine.ui.Dialog"] = {
	init = function(self, title, w, h)
		self.w = w; self.h = h; self.iw = w - 20; self.ih = h - 20; self.ix = 10; self.iy = 10
		self.frame = { ox1 = -4, ox2 = 4, oy1 = -4, oy2 = 4 }
		self.key = { addCommands = function() end, unicodeInput = function() end }
	end,
	getUITexture = function() return { h = 100 } end,
	loadUI = function(self, uis) self._uis = uis end,
	setFocus = function() end,
	setupUI = function(self, _, _, cb)
		if cb then cb(self.w, self.h) end
	end,
}
package.loaded["mod.dialogs.elements.ChatPortrait"] = {
	new = function() return { w = 64, h = 64, adjustHeight = function() end } end,
}
package.loaded["engine.Map"] = { tiles = {} }
package.loaded["engine.Entity"] = { new = function(t) return t end }
_G.game = { w = 1280, h = 720, onTickEnd = function(_, f) f() end }

local TomeChat = require("dialogs.Chat")

local function make_chat_mock(n_answers)
	local answers = {}
	for i = 1, n_answers do
		answers[i] = { "Escort answer #" .. i }
	end
	return {
		npc = { name = "Sun Paladin" },
		player = { name = "Hero" },
		dialog_text_font = mock_font,
		dialog_answer_font = mock_font,
		get = function() return { text = "Please escort me to the portal!", answers = answers } end,
		replace = function(_, s) return s end,
	}
end

-- 3a. Mobile 2-option escort chat
is_mobile = true
captured_vl_opts = {}
local d2 = TomeChat.new(make_chat_mock(2), "welcome", 500)
check(#captured_vl_opts >= 1, "Mobile 2-option chat created VariableList")
for _, opts in ipairs(captured_vl_opts) do
	check(opts.button_style == true, "Mobile Chat enables button_style")
	check((opts.min_item_h or 0) >= 44, "Mobile Chat sets min_item_h >= 44")
	check((opts.item_gap or 0) >= 6, "Mobile Chat sets item_gap >= 6")
end
check(d2.c_list.scrollbar == nil, "Mobile 2-option escort chat fits completely without scrollbar")
check(d2.c_list.h == 44 * 2 + 6, "Mobile 2-option escort list height = 2*44 + 6 = 94px")

-- 3b. Mobile 6-option escort reward chat
captured_vl_opts = {}
local d6 = TomeChat.new(make_chat_mock(6), "reward", 500)
check(d6.c_list.button_style == true and d6.c_list.min_item_h >= 44, "Mobile 6-option chat uses large buttons")
local total_used_h = (d6.c_desc.h or 0) + 8 + (d6.c_list.h or 0)
check(total_used_h <= math.floor(720 * 0.82), "Mobile 6-option chat stays strictly within safe avail_h")

-- 3c. Desktop Chat keeps original non-button style
is_mobile = false
captured_vl_opts = {}
local d_pc = TomeChat.new(make_chat_mock(2), "welcome", 500)
check(d_pc.c_list.button_style == false, "Desktop Chat keeps button_style == false")
check(d_pc.c_list.item_gap == 0, "Desktop Chat keeps item_gap == 0")
check(d_pc.c_list.min_item_h == 0, "Desktop Chat keeps min_item_h == 0")

-- N311: Desktop narrow VariableList (width=28) preserves original fw - b4.w - b6.w without clamping up to 32
local drawn_max_w = nil
local narrow_font = {
	lineSkip = function() return 18 end,
	draw = function(_, text, max_w)
		drawn_max_w = max_w
		return { { _tex = {}, _tex_w = 10, _tex_h = 18, w = 10, h = 18 } }
	end,
}
local vl_pc_narrow = orig_vl_new{ width = 28, font = narrow_font, list = { { name = "x" } }, fct = function() end }
check(drawn_max_w == 20, "N311: non-button_style narrow VariableList keeps exact original width=fw-b4-b6 (20)")

-- N319: Ultra-narrow button_style VariableList shrinks _effective_item_pad_x and uses it consistently in display()
drawn_max_w = nil
draw_tex_calls = {}
local vl_btn_narrow = orig_vl_new{
	width = 48, font = narrow_font, button_style = true, item_pad_x = 10, min_item_h = 44,
	list = { { name = "x" } }, fct = function() end,
}
-- base_w = 48 - 4 - 4 = 40 -> eff_pad_x = floor((40 - 32)/2) = 4, text_w = 40 - 8 = 32
check(vl_btn_narrow._effective_item_pad_x == 4 and drawn_max_w == 32,
	"N319: narrow button_style shrinks _effective_item_pad_x to 4 and wraps at 32")
vl_btn_narrow:display(10, 20, 1, 10, 20)
check(draw_tex_calls[1].x == 10 + 4 + 4,
	"N319: display() text_x uses _effective_item_pad_x (4), matching wrap width")

-- N312: Ultra-short mobile Chat (ih=90) keeps c_desc + gap + c_list strictly <= ih
is_mobile = true
local d_short = TomeChat.new(make_chat_mock(4), "short", 500)
d_short.ih = 90
d_short._last_mobile_iw = -1 -- force reclamp rebuild
d_short:reclampToSafeArea()
local short_total_h = (d_short.c_desc.h or 0) + 8 + (d_short.c_list.h or 0)
check(short_total_h <= 90, "N312: ultra-short Chat (ih=90) fits strictly within ih (got " .. tostring(short_total_h) .. ")")

print(string.format("mobile_chat_buttons_test: ALL %d CHECKS PASSED", passed))
