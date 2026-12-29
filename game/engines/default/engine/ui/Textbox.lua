-- TE4 - T-Engine 4
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

require "engine.class"
local WithTitle = require "engine.ui.WithTitle"
local Focusable = require "engine.ui.Focusable"

--- A generic UI textbox
-- @classmod engine.ui.Textbox
module(..., package.seeall, class.inherit(WithTitle, Focusable))

local function splitUtf8Chars(s)
	local out = {}
	if type(s) ~= "string" or #s == 0 then return out end
	local i, n = 1, #s
	while i <= n do
		local b = string.byte(s, i)
		if b < 0x80 then
			out[#out + 1] = string.sub(s, i, i)
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF and i + 1 <= n then
			local b2 = string.byte(s, i + 1)
			if b2 >= 0x80 and b2 <= 0xBF then
				out[#out + 1] = string.sub(s, i, i + 1)
				i = i + 2
			else
				i = i + 1
			end
		elseif b >= 0xE0 and b <= 0xEF and i + 2 <= n then
			local b2, b3 = string.byte(s, i + 1, i + 2)
			local valid_b2 = (b2 >= 0x80 and b2 <= 0xBF)
				and (b ~= 0xE0 or b2 >= 0xA0) -- reject overlong < U+0800
				and (b ~= 0xED or b2 <= 0x9F) -- reject UTF-16 surrogates U+D800..U+DFFF
			if valid_b2 and b3 >= 0x80 and b3 <= 0xBF then
				out[#out + 1] = string.sub(s, i, i + 2)
				i = i + 3
			else
				i = i + 1
			end
		elseif b >= 0xF0 and b <= 0xF4 and i + 3 <= n then
			local b2, b3, b4 = string.byte(s, i + 1, i + 3)
			local valid_b2 = (b2 >= 0x80 and b2 <= 0xBF)
				and (b ~= 0xF0 or b2 >= 0x90) -- reject overlong < U+10000
				and (b ~= 0xF4 or b2 <= 0x8F) -- reject > U+10FFFF
			if valid_b2 and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
				out[#out + 1] = string.sub(s, i, i + 3)
				i = i + 4
			else
				i = i + 1
			end
		else
			-- Safely discard invalid / isolated continuation / overlong lead byte
			i = i + 1
		end
	end
	return out
end

local function insertFilteredUtf8(self, str)
	if type(str) ~= "string" or #str == 0 then return end
	local chars = splitUtf8Chars(str)
	local inserted = false
	for _, ch in ipairs(chars) do
		if #self.tmp >= self.max_len then break end
		local filtered = self.filter(ch)
		if filtered and filtered ~= "" then
			local fchars = splitUtf8Chars(tostring(filtered))
			for _, fch in ipairs(fchars) do
				if #self.tmp >= self.max_len then break end
				table.insert(self.tmp, self.cursor, fch)
				self.cursor = self.cursor + 1
				inserted = true
			end
		end
	end
	if inserted then self:updateText() end
end

function _M:init(t)
	self.text = t.text or ""
	self.old_text = self.text
	self.on_mouse = t.on_mouse
	self.hide = t.hide
	self.on_change = t.on_change
	self.max_len = t.max_len or 999
	self.fct = assert(t.fct, "no textbox fct")
	self.chars = assert(t.chars, "no textbox chars")
	self.filter = t.filter or function(c) return c end
	self.input_type = t.input_type
	self.auto_mobile_ime = t.auto_mobile_ime
	self.mobile_ime_submit_on_done = t.mobile_ime_submit_on_done
	self._is_mobile_input_bar = t._is_mobile_input_bar
	self.max_height = t.max_height
	self._focus_token = 0

	self.tmp = splitUtf8Chars(self.text)
	self.cursor = #self.tmp + 1
	self.scroll = 1

	WithTitle.init(self, t)
end

function _M:on_focus(v)
	if core.browser and core.browser.textFocus then core.browser.textFocus(self, v) end
	self._focus_token = (self._focus_token or 0) + 1
	local token = self._focus_token
	if type(game) == "table" and game.onTickEnd then
		game:onTickEnd(function()
			if self._focus_token ~= token then return end
			self.key:unicodeInput(v)
		end)
	else
		self.key:unicodeInput(v)
	end
end

function _M:openMobileInputBar(opts)
	if not (util and util.isMobileUI and util.isMobileUI()) or self._is_mobile_input_bar then return nil end
	local MobileInputBar = require "engine.ui.MobileInputBar"
	local merged = {}
	if opts then for k, val in pairs(opts) do merged[k] = val end end
	if merged.input_type == nil then merged.input_type = self.input_type end
	if merged.submit_on_done == nil then merged.submit_on_done = self.mobile_ime_submit_on_done end
	if merged.title == nil and self._mobile_input_title and self._mobile_input_title ~= "" then
		merged.title = self._mobile_input_title
	end
	return MobileInputBar.open(self, merged)
end

function _M:on_dialog_cleanup()
	if core.browser and core.browser.textFocus then core.browser.textFocus(self, false) end
	if util and util.isMobileUI and util.isMobileUI() and not self._is_mobile_input_bar and self._mobile_ime_token then
		local MobileInputBar = package.loaded["engine.ui.MobileInputBar"]
		if MobileInputBar and MobileInputBar.closeIfToken then
			MobileInputBar.closeIfToken(self._mobile_ime_token, "source_cleanup")
		end
	end
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()
	-- Draw UI
	self:generateTitle()
	local title_w = self.title_w

	local font_height = self.font_mono:height()
	local fw, fh = self.chars * self.font_mono_w, font_height
	-- the following constants are to account for empty pixels on the frames
	local ew, eh = 2, 2
	local frame = self:makeFrame("ui/textbox", nil, nil, fw - 2 * ew, fh - 2 * eh)
	local extra_y = 0
	if util and util.isMobileUI and util.isMobileUI() then
		local dp_fn = util.dp or function(v) return v end
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())
		local safe_h = (type(safe) == "table" and type(safe.h) == "number" and safe.h > 0) and safe.h or ((type(game) == "table" and game.h) or 600)
		local min_h = math.min(math.max(40, math.floor(dp_fn(42))), math.max(24, math.floor(safe_h * 0.14)))
		if type(self.max_height) == "number" and self.max_height > 0 then
			min_h = math.min(min_h, math.floor(self.max_height))
		end
		if frame.h < min_h then
			extra_y = min_h - frame.h
			frame = self:makeFrame("ui/textbox", nil, nil, fw - 2 * ew, fh - 2 * eh + extra_y)
		end
	end
	self.frame = frame
	self.frame_sel = self:makeFrame("ui/textbox-sel", nil, nil, fw - 2 * ew, fh - 2 * eh + extra_y)
	self.w = title_w + frame.w
	self.h = frame.h

	self.texcursor = self:getUITexture("ui/textbox-cursor.png")

	local b2, b8, b4, b6 = frame.b2.h, frame.b8.h, frame.b4.w, frame.b6.w
	local w, h = self.w, self.h
	self.fw, self.fh = fw, fh
	self.text_x = b4 - ew + title_w
	self.text_y = b8 - eh + math.floor(extra_y * 0.5)
	self.title_y = self.text_y + self.font_mono:lineSkip() - self.font:lineSkip()  -- align baselines
	self.max_display = self.chars
	self:updateText()

	if title_w > 0 then
		self.tex = self:drawFontLine(self.font, self.title, title_w)
	end

	-- Add UI controls
	local zone_x = util.isMobileUI() and not self._is_mobile_input_bar and 0 or (title_w + 6)
	local zone_w = util.isMobileUI() and not self._is_mobile_input_bar and w or fw
	self.mouse:registerZone(zone_x, 0, zone_w, h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button" and button == "left" then
			if util.isMobileUI() and not self._is_mobile_input_bar then
				self:openMobileInputBar()
				return
			end
			local vis_end = self._visible_end or self:_visibleEndIndex()
			local best_cursor = self.scroll
			local best_dist = math.abs(bx)
			for idx = self.scroll, vis_end do
				local w_px = self:_measureSliceWidth(self.scroll, idx)
				local d = math.abs(bx - w_px)
				if d <= best_dist then
					best_dist = d
					best_cursor = idx + 1
				end
			end
			self.cursor = util.bound(best_cursor, 1, #self.tmp + 1)
			self:updateText()
		elseif event == "button" and self.on_mouse then
			self.on_mouse(button, x, y, xrel, yrel, bx, by, event)
		end
	end)
	self.key:addBind("ACCEPT", function() self.fct(self.text) end)
	self.key:addIgnore("_ESCAPE", true)
	self.key:addIgnore("_TAB", true)
	self.key:addIgnore("_UP", true)
	self.key:addIgnore("_DOWN", true)

	self.key:addCommands{
		_LEFT = function() self.cursor = util.bound(self.cursor - 1, 1, #self.tmp+1) self:updateText() end,
		_RIGHT = function() self.cursor = util.bound(self.cursor + 1, 1, #self.tmp+1) self:updateText() end,
		_BACKSPACE = function()
			if self.cursor > 1 then
				local st = core.key.modState("ctrl") and 1 or self.cursor - 1
				for i = self.cursor - 1, st, -1 do
					table.remove(self.tmp, i)
					self.cursor = self.cursor - 1
				end
				self:updateText()
			end
		end,
		_DELETE = function()
			if self.cursor <= #self.tmp then
				local num = core.key.modState("ctrl") and #self.tmp - self.cursor + 1 or 1
				for i = 1, num do
					table.remove(self.tmp, self.cursor)
				end
				self:updateText()
			end
		end,
		_HOME = function()
			self.cursor = 1
			self:updateText()
		end,
		_END = function()
			self.cursor = #self.tmp + 1
			self:updateText()
		end,
		__TEXTINPUT = function(c)
			insertFilteredUtf8(self, c)
		end,
		[{"_v", "ctrl"}] = function(c)
			local s = core.key.getClipboard()
			if s then
				insertFilteredUtf8(self, s)
			end
		end,
		[{"_c", "ctrl"}] = function(c)
			self:updateText()
			core.key.setClipboard(self.text)
		end,
	}
end

function _M:_measureSliceWidth(from_idx, to_idx)
	if not from_idx or not to_idx or to_idx < from_idx then return 0 end
	local hi = math.min(to_idx, #self.tmp)
	if hi < from_idx then return 0 end
	if self.font_mono and self.font_mono.size then
		local s = self.hide and string.rep("*", hi - from_idx + 1) or table.concat(self.tmp, "", from_idx, hi)
		local w = self.font_mono:size(s)
		return w or 0
	end
	return (hi - from_idx + 1) * (self.font_mono_w or 8)
end

function _M:_syncScrollToCursor()
	local n = #self.tmp
	self.cursor = util.bound(self.cursor or 1, 1, n + 1)
	self.scroll = util.bound(self.scroll or 1, 1, math.max(1, n + 1))
	if self.cursor < self.scroll then
		self.scroll = self.cursor
	end
	if self.fw and self.fw > 0 then
		while self.scroll < self.cursor and self:_measureSliceWidth(self.scroll, self.cursor - 1) > self.fw do
			self.scroll = self.scroll + 1
		end
		local right_anchor = math.max(self.cursor - 1, n)
		while self.scroll > 1 and self:_measureSliceWidth(self.scroll - 1, right_anchor) <= self.fw do
			self.scroll = self.scroll - 1
		end
	else
		self.scroll = util.scroll(self.cursor, self.scroll, self.max_display or self.chars or 1)
	end
end

function _M:_visibleEndIndex()
	local n = #self.tmp
	local b = self.scroll or 1
	if b > n then return b - 1 end
	if not (self.fw and self.fw > 0) then
		return math.min(b + (self.max_display or self.chars or 1) - 1, n)
	end
	local e = b - 1
	for idx = b, n do
		if self:_measureSliceWidth(b, idx) <= self.fw then
			e = idx
		else
			break
		end
	end
	if e < b then e = b end
	return e
end

function _M:setText(text)
	self._mobile_ime_draft = nil
	self._mobile_ime_draft_base = nil
	self.text = text or ""
	self.tmp = splitUtf8Chars(self.text)
	self.cursor = #self.tmp + 1
	self.scroll = 1
	self:updateText()
end

function _M:updateText()
	if not self.tmp[1] then self.tmp = {} end
	self.text = table.concat(self.tmp)
	self:_syncScrollToCursor()
	local b = self.scroll
	local e = self:_visibleEndIndex()
	self._visible_end = e
	local text = ""
	if e >= b then
		if not self.hide then text = table.concat(self.tmp, "", b, e)
		else text = string.rep("*", e - b + 1) end
	end

	self.text_tex = self:drawFontLine(self.font_mono, text, self.fw)

	if self.on_change and self.old_text ~= self.text then self.on_change(self.text) end
	self.old_text = self.text
end

function _M:display(x, y, nb_keyframes)
	local text_x, text_y = self.text_x, self.text_y
	self:displayTitle(x, y, nb_keyframes)
	if self.focused then
		self:drawFrame(self.frame_sel, x + self.title_w, y)
		local cursor_x = 0
		if self.cursor > self.scroll then
			cursor_x = self:_measureSliceWidth(self.scroll, math.min(self.cursor - 1, #self.tmp))
			if self.fw and self.fw > 0 and cursor_x > self.fw then
				cursor_x = self.fw
			end
		end
		self.texcursor.t:toScreenFull(x + self.text_x + cursor_x - (self.texcursor.w / 2) + 2, y + text_y + 5,
			self.texcursor.w, self.fh - 7, self.texcursor.tw, self.texcursor.th)
	else
		self:drawFrame(self.frame, x + self.title_w, y)
		if self.focus_decay then
			self:drawFrame(self.frame_sel, x + self.title_w, y, 1, 1, 1, self.focus_decay / self.focus_decay_max_d)
			self.focus_decay = self.focus_decay - nb_keyframes
			if self.focus_decay <= 0 then self.focus_decay = nil end
		end
	end
	if self.text_shadow then self:textureToScreen(self.text_tex, x+1 + self.text_x, y+1 + self.text_y, 0, 0, 0, self.text_shadow) end
	self:textureToScreen(self.text_tex, x+1 + self.text_x, y+1 + self.text_y)
end
