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
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textbox = require "engine.ui.Textbox"
local Textzone = require "engine.ui.Textzone"

--- Top-docked fixed IME input bar for mobile (avoids soft keyboard overlap)
-- @classmod engine.ui.MobileInputBar
module(..., package.seeall, class.inherit(Dialog))

local active_bar = nil
local active_token = 0
local pending_hide_ignores = 0
local last_stop_ms = -10000
local HIDE_GRACE_MS = 150

local function mtr(en, zh)
	if util and util.isZhHans and util.isZhHans() and zh then return zh end
	if type(config) == "table" and type(config.settings) == "table"
		and type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh" and zh then
		return zh
	end
	return (_t and _t(en)) or en
end

local function now_ms()
	if type(core) == "table" and type(core.game) == "table" and core.game.getTime then
		local t = core.game.getTime()
		if type(t) == "number" and t == t then return t end
	end
	return 0
end

local function stop_text_input_for(bar)
	if util and util.isMobileUI and util.isMobileUI() and core and core.key and core.key.setTextInput then
		if bar and bar.ime_active then
			local t = now_ms()
			if t - last_stop_ms > HIDE_GRACE_MS or t < last_stop_ms then
				pending_hide_ignores = 0
			end
			pending_hide_ignores = pending_hide_ignores + 1
			last_stop_ms = t
			bar.ime_active = false
		end
		core.key.setTextInput(false)
	elseif bar then
		bar.ime_active = false
	end
end

function _M.getActive()
	return active_bar
end

function _M.getActiveToken()
	return active_token
end

function _M.closeIfToken(token, reason)
	if not token then return false end
	if active_bar and active_bar._token == token then
		active_bar:close(false, reason or "token_close")
		return true
	end
	return false
end

function _M.closeActive(reason)
	if active_bar then
		active_bar:close(false, reason or "close_active")
		return true
	end
	return false
end

function _M.onScreenKeyboardHidden()
	local elapsed = now_ms() - last_stop_ms
	if active_bar then
		if pending_hide_ignores > 0 and elapsed >= 0 and elapsed <= HIDE_GRACE_MS then
			pending_hide_ignores = pending_hide_ignores - 1
			return false
		end
		pending_hide_ignores = 0
		active_bar.ime_active = false
		active_bar:close(false, "keyboard_hidden")
		return true
	end
	if pending_hide_ignores > 0 then
		pending_hide_ignores = pending_hide_ignores - 1
		return false
	end
	if util and util.isMobileUI and util.isMobileUI() and core and core.key and core.key.setTextInput then
		core.key.setTextInput(false)
	end
	return false
end

function _M.open(source_textbox, opts)
	if not (util and util.isMobileUI and util.isMobileUI()) then return nil, false end
	if not source_textbox or source_textbox._is_mobile_input_bar then return nil, false end
	if active_bar and not active_bar._closed then
		if active_bar.source == source_textbox then
			return active_bar, active_bar.ime_active and true or false
		end
		active_bar:close(false, "replaced")
	end

	active_token = active_token + 1
	local token = active_token
	local bar = _M.new(source_textbox, opts, token)
	bar._opened_at = now_ms()
	active_bar = bar
	source_textbox._mobile_ime_token = token

	if type(game) == "table" and game.registerDialog then
		game:registerDialog(bar)
	end
	if bar.c_input and bar.c_input.key and bar.c_input.key.unicodeInput then
		bar.c_input.key:unicodeInput(true)
	end
	bar.ime_active = false
	if core and core.key and core.key.setTextInput then
		local input_type = (opts and opts.input_type) or source_textbox.input_type
		if not input_type and source_textbox.hide then input_type = "password" end
		local ok = core.key.setTextInput(true, bar.display_x, bar.display_y, bar.w, bar.h, input_type)
		if ok then
			bar.ime_active = true
		else
			print("[IME] WARNING: core.key.setTextInput(true) returned false")
		end
	end
	return bar, bar.ime_active
end

function _M:init(source_textbox, opts, token)
	self.source = source_textbox
	self.opts = opts or {}
	self._token = token or 0
	self._closed = false
	self._is_mobile_input_bar = true
	self.no_close_button = true
	self.__showup = false

	self.no_outside_close = true
	self._label_text = self.opts.title or source_textbox.title or ""
	self._mobileReflow = self._fitBar
	self:_fitBar()
	self.key:addBinds{
		EXIT = function() self:cancel() end,
	}
end

function _M:_fitBar()
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	if self._safe_w == safe.w and self._safe_h == safe.h and self._safe_x == safe.x and self._safe_y == safe.y then return false end
	self._safe_w, self._safe_h, self._safe_x, self._safe_y = safe.w, safe.h, safe.x, safe.y
	local pad = 8
	local avail_w = (safe.w and safe.w > 0) and safe.w or 800
	local bar_w = math.min(avail_w, math.max(240, math.floor(avail_w - pad * 2)))
	local bar_h = math.max(56, math.floor(util.dp(72)))
	local bar_x = math.floor((safe.x or 0) + math.max(0, math.floor((avail_w - bar_w) / 2)))
	local bar_y = math.floor((safe.y or 0) + pad)

	self._bar_w = bar_w
	self._base_min_h = bar_h
	if self.c_input then
		self.force_x, self.force_y = bar_x, bar_y
		self:resize(bar_w, bar_h, true)
	else
		Dialog.init(self, nil, bar_w, bar_h, bar_x, bar_y)
	end
	self._chrome_h = math.max(12, (self.h or bar_h) - (self.ih or (bar_h - 12)))

	local gap = 8
	self._gap = gap
	-- On a very short keyboard viewport leave the field beside compact actions.
	local room = safe.h - 2 * math.max(4, util.dp(4)) - self._chrome_h
	local height = math.min(math.max(40, math.floor(util.dp(40))), math.max(24, room - 4))
	local realized_btn_h = math.max(height, (self.font_h or 16) + 16)
	local realized_box_h = math.max(44, (self.font_mono_h or 16) + 12)
	local compact = room < realized_btn_h + realized_box_h + 18
	local limit = math.floor((self.iw - 4 * gap - (compact and 80 or 0)) / 3)
	local function action(label, callback)
		local b = Button.new{text=label, height=height, fct=callback}
		if b.w > limit then
			b.force_w = math.max(1, limit - 16)
			b:generate()
		end
		return b
	end
	self.c_clear = action(mtr("Clear", "清空"), function() self:clearInput() end)
	self.c_cancel = action(mtr("Cancel", "取消"), function() self:cancel() end)
	self.c_done = action(mtr("Done", "完成"), function() self:commit() end)

	local buttons_w = (self.c_clear.w or 0) + (self.c_cancel.w or 0) + (self.c_done.w or 0) + gap * 3
	local min_input_w = compact and 60 or 100

	local label = self._label_text
	self._label_stacked = false
	self._label_full_h = 0
	if label ~= "" then
		local probe_label = Textzone.new{auto_width=true, auto_height=true, text=label}
		local max_inline_label_w = self.iw - buttons_w - min_input_w - gap * 4
		if max_inline_label_w >= 80 and (probe_label.w or 0) <= max_inline_label_w then
			self.c_label = probe_label
			self._label_stacked = false
			self._label_full_h = probe_label.h or 0
		else
			self.c_label = Textzone.new{width=math.max(80, self.iw - gap * 2), auto_height=true, text=label}
			self._label_stacked = true
			self._label_full_h = self.c_label.h or 0
		end
	end

	local inline_label_w = (self.c_label and not self._label_stacked) and ((self.c_label.w or 0) + gap) or 0
	local avail_inline_input_w = self.iw - inline_label_w - buttons_w - gap * 3
	local input_max_w
	if avail_inline_input_w >= min_input_w then
		self._buttons_stacked = false
		input_max_w = avail_inline_input_w
	else
		self._buttons_stacked = true
		input_max_w = math.max(80, self.iw - inline_label_w - gap * 2)
	end

	local mono_w = math.max(1, (self.font_mono_w and self.font_mono_w > 0) and self.font_mono_w or 8)
	local chars = math.max(1, math.floor((input_max_w - 20) / mono_w))

	if self.c_input then
		self.c_input.chars = chars
		self.c_input:generate()
	else
		local source_textbox = self.source
		local cur_src_text = source_textbox.text or ""
		local initial_text = cur_src_text
		if source_textbox._mobile_ime_draft ~= nil then
			if source_textbox._mobile_ime_draft_base == nil or source_textbox._mobile_ime_draft_base == cur_src_text then
				initial_text = source_textbox._mobile_ime_draft
			else
				source_textbox._mobile_ime_draft = nil
				source_textbox._mobile_ime_draft_base = nil
			end
		end
		self.c_input = Textbox.new{
			text = initial_text,
			chars = chars,
			max_len = source_textbox.max_len or 999,
			hide = source_textbox.hide,
			filter = source_textbox.filter,
			_is_mobile_input_bar = true,
			on_change = function() self:setError(nil) end,
			fct = function() self:commit() end,
		}
	end
	while (self.c_input.w or 0) > input_max_w and (self.c_input.chars or 0) > 1 do
		self.c_input.chars = self.c_input.chars - 1
		if self.c_input.generate then self.c_input:generate() else break end
	end

	self.c_error = Textzone.new{width=math.max(80, self.iw - gap * 2), auto_height=true, text=""}

	self:_layoutBar()
	return true
end

function _M:_layoutBar()
	local gap = self._gap or 8
	local row_gap = 6
	local pad_v = 6

	-- Compute strict post-clamp safe-area inner height budget (no_outside_close = true -> pad_y = max(4, dp(4)))
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	local dp_fn = (util and util.dp) or function(v) return v end
	local pad_y = math.max(4, math.floor(dp_fn(4)))
	local max_bar_h = math.max(64, math.floor((((safe and safe.h) or 240)) - pad_y * 2))
	local max_ih = math.max(40, max_bar_h - (self._chrome_h or 16))

	-- Priority 1: reserve height for input field + action buttons
	local controls_h
	if self._buttons_stacked then
		local row1_h = math.max(
			(self.c_label and not self._label_stacked) and (self.c_label.h or 0) or 0,
			self.c_input and self.c_input.h or 0
		)
		local btn_row_h = math.max(self.c_clear.h or 0, self.c_cancel.h or 0, self.c_done.h or 0)
		controls_h = row1_h + row_gap + btn_row_h
	else
		controls_h = math.max(
			(self.c_label and not self._label_stacked) and (self.c_label.h or 0) or 0,
			self.c_input and self.c_input.h or 0,
			self.c_clear.h or 0,
			self.c_cancel.h or 0,
			self.c_done.h or 0
		)
	end

	pad_v = math.max(0, math.min(pad_v, math.floor((max_ih - controls_h) / 2)))
	-- Priority 2: reserve height for error banner when visible (making it scrollable only if it alone overflows)
	local has_err = self.error_text and self.error_text ~= "" and max_ih - pad_v * 2 - controls_h >= row_gap + 16
	local err_h = 0
	if has_err and self.c_error then
		local err_w = math.max(80, self.iw - gap * 2)
		local err_full = Textzone.new{width=err_w, auto_height=true, text="#LIGHT_RED#" .. tostring(self.error_text)}
		local max_err_h = math.max(16, max_ih - pad_v * 2 - controls_h - row_gap)
		if (err_full.h or 16) > max_err_h then
			self.c_error = Textzone.new{width=err_w, height=max_err_h, scrollbar=true, text="#LIGHT_RED#" .. tostring(self.error_text)}
		else
			self.c_error = err_full
		end
		err_h = math.max(16, self.c_error.h or 16)
	end

	-- Priority 3: cap stacked prompt label height to remaining safe-area budget (scrollable if needed, hidden if no room)
	local show_stacked_label = false
	if self._label_stacked and self._label_text and self._label_text ~= "" then
		local avail_label_h = max_ih - pad_v * 2 - controls_h - (has_err and (row_gap + err_h) or 0) - row_gap
		local min_line_h = math.max(12, self.font_h or 16)
		if avail_label_h >= min_line_h then
			show_stacked_label = true
			local label_w = math.max(80, self.iw - gap * 2)
			if (self._label_full_h or 0) > avail_label_h then
				self.c_label = Textzone.new{width=label_w, height=avail_label_h, scrollbar=true, text=self._label_text}
			elseif not self.c_label or self.c_label.scrollbar then
				self.c_label = Textzone.new{width=label_w, auto_height=true, text=self._label_text}
				self._label_full_h = self.c_label.h or self._label_full_h
			end
		end
	end

	local uis = {}
	local cur_y = pad_v

	if self.c_label and self._label_stacked and show_stacked_label then
		uis[#uis + 1] = {left=gap, top=cur_y, ui=self.c_label}
		cur_y = cur_y + (self.c_label.h or 0) + row_gap
	end

	local left_x = gap
	if self._buttons_stacked then
		local row1_h = math.max(
			(self.c_label and not self._label_stacked) and (self.c_label.h or 0) or 0,
			self.c_input and self.c_input.h or 0
		)
		if self.c_label and not self._label_stacked then
			local ly = cur_y + math.floor((row1_h - (self.c_label.h or 0)) / 2)
			uis[#uis + 1] = {left=left_x, top=ly, ui=self.c_label}
			left_x = left_x + (self.c_label.w or 0) + gap
		end
		local iy = cur_y + math.floor((row1_h - (self.c_input.h or 0)) / 2)
		uis[#uis + 1] = {left=left_x, top=iy, ui=self.c_input}
		cur_y = cur_y + row1_h + row_gap

		local btn_row_h = math.max(self.c_clear.h or 0, self.c_cancel.h or 0, self.c_done.h or 0)
		local by_clear = cur_y + math.floor((btn_row_h - (self.c_clear.h or 0)) / 2)
		local by_cancel = cur_y + math.floor((btn_row_h - (self.c_cancel.h or 0)) / 2)
		local by_done = cur_y + math.floor((btn_row_h - (self.c_done.h or 0)) / 2)
		uis[#uis + 1] = {right=gap + (self.c_done.w or 0) + gap + (self.c_cancel.w or 0) + gap, top=by_clear, ui=self.c_clear}
		uis[#uis + 1] = {right=gap + (self.c_done.w or 0) + gap, top=by_cancel, ui=self.c_cancel}
		uis[#uis + 1] = {right=gap, top=by_done, ui=self.c_done}
		cur_y = cur_y + btn_row_h
	else
		local main_row_h = controls_h
		if self.c_label and not self._label_stacked then
			local ly = cur_y + math.floor((main_row_h - (self.c_label.h or 0)) / 2)
			uis[#uis + 1] = {left=left_x, top=ly, ui=self.c_label}
			left_x = left_x + (self.c_label.w or 0) + gap
		end
		local iy = cur_y + math.floor((main_row_h - (self.c_input.h or 0)) / 2)
		local by_clear = cur_y + math.floor((main_row_h - (self.c_clear.h or 0)) / 2)
		local by_cancel = cur_y + math.floor((main_row_h - (self.c_cancel.h or 0)) / 2)
		local by_done = cur_y + math.floor((main_row_h - (self.c_done.h or 0)) / 2)
		uis[#uis + 1] = {left=left_x, top=iy, ui=self.c_input}
		uis[#uis + 1] = {right=gap + (self.c_done.w or 0) + gap + (self.c_cancel.w or 0) + gap, top=by_clear, ui=self.c_clear}
		uis[#uis + 1] = {right=gap + (self.c_done.w or 0) + gap, top=by_cancel, ui=self.c_cancel}
		uis[#uis + 1] = {right=gap, top=by_done, ui=self.c_done}
		cur_y = cur_y + main_row_h
	end

	if has_err and self.c_error then
		cur_y = cur_y + row_gap
		uis[#uis + 1] = {left=gap, top=cur_y, ui=self.c_error}
		cur_y = cur_y + err_h
	elseif self.c_error then
		uis[#uis + 1] = {left=gap, top=cur_y, ui=self.c_error, hidden=true}
	end

	local need_ih = cur_y + pad_v
	local need_h = math.min(max_bar_h, math.max(self._base_min_h or 56, need_ih + (self._chrome_h or 16)))
	if self.resize and need_h ~= self.h then
		self:resize(self._bar_w or self.w, need_h)
	end
	self:loadUI(uis)
	self:setFocus(self.c_input)
	self:setupUI(false, false)
end

function _M:setError(msg)
	if self.error_text == msg then return end
	self.error_text = msg
	if not self.c_error then return end
	if msg and msg ~= "" then
		self.c_error.text = "#LIGHT_RED#" .. tostring(msg)
		if self.c_error.generate then self.c_error:generate() end
	else
		self.c_error.text = ""
		if self.c_error.generate then self.c_error:generate() end
	end
	self:_layoutBar()
end

function _M:isNumericSource()
	local src = self.source
	local itype = (self.opts and self.opts.input_type) or (src and src.input_type)
	if itype == "number" then return true end
	if src and (src.number ~= nil or src.min ~= nil or src.max ~= nil) then return true end
	return false
end

local function is_non_integer_number(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and (v % 1 ~= 0)
end

function _M:validateInput(text)
	if not self:isNumericSource() then
		return true, tostring(text or ""), nil
	end
	local src = self.source
	local min_v = (self.opts and self.opts.min ~= nil) and self.opts.min or (src and src.min)
	local max_v = (self.opts and self.opts.max ~= nil) and self.opts.max or (src and src.max)
	local step_v = (self.opts and self.opts.step ~= nil) and self.opts.step or (src and src.step)
	local allow_decimal = is_non_integer_number(step_v) or is_non_integer_number(min_v) or is_non_integer_number(max_v)
	local function range_err()
		if min_v ~= nil and max_v ~= nil then
			return mtr("Invalid number (%s..%s)", "无效数字（%s..%s）"):format(tostring(min_v), tostring(max_v))
		elseif min_v ~= nil then
			return mtr("Invalid number (>= %s)", "无效数字（>= %s）"):format(tostring(min_v))
		elseif max_v ~= nil then
			return mtr("Invalid number (<= %s)", "无效数字（<= %s）"):format(tostring(max_v))
		end
		return mtr("Invalid number", "无效数字")
	end
	local trimmed = tostring(text or ""):match("^%s*(.-)%s*$")
	if trimmed == "" then return false, nil, range_err() end
	local allow_neg = not (type(min_v) == "number" and min_v >= 0)
	if allow_decimal then
		if allow_neg then
			if not (trimmed:match("^[-+]?%d+%.?%d*$") or trimmed:match("^[-+]?%.%d+$")) then
				return false, nil, range_err()
			end
		else
			if not (trimmed:match("^%+?%d+%.?%d*$") or trimmed:match("^%+?%.%d+$")) then
				return false, nil, range_err()
			end
		end
	else
		local pat = allow_neg and "^[-+]?%d+$" or "^%+?%d+$"
		if not trimmed:match(pat) then return false, nil, range_err() end
	end
	local num = tonumber(trimmed)
	if not num or num ~= num or num == math.huge or num == -math.huge then
		return false, nil, range_err()
	end
	if not allow_decimal and math.floor(num) ~= num then
		return false, nil, range_err()
	end
	if type(min_v) == "number" and num < min_v then return false, nil, range_err() end
	if type(max_v) == "number" and num > max_v then return false, nil, range_err() end
	return true, tostring(num), nil
end

function _M:clearInput()
	self:setError(nil)
	if self.source then
		self.source._mobile_ime_draft = nil
		self.source._mobile_ime_draft_base = nil
	end
	if self.c_input and self.c_input.setText then
		self.c_input:setText("")
	end
	if self.c_input then
		self:setFocus(self.c_input)
	end
end

function _M:commit()
	local raw = self.c_input and self.c_input.text or ""
	local ok, normalized, err_msg = self:validateInput(raw)
	if not ok then
		self:setError(err_msg or mtr("Invalid input", "输入无效"))
		if self.c_input then self:setFocus(self.c_input) end
		return false
	end
	self:setError(nil)
	if normalized ~= raw and self.c_input and self.c_input.setText then
		self.c_input:setText(normalized)
	end
	self:close(true, "done")
	return true
end

function _M:cancel()
	self:close(false, "cancel")
end

function _M:close(apply, reason)
	if self._closed then return end
	self._closed = true
	if active_bar == self then
		active_bar = nil
	end
	if self.source and self.source._mobile_ime_token == self._token then
		self.source._mobile_ime_token = nil
	end

	stop_text_input_for(self)
	if self.c_input and self.c_input.key and self.c_input.key.unicodeInput then
		self.c_input.key:unicodeInput(false)
	end

	local new_text = self.c_input and self.c_input.text or ""
	local src = self.source

	if type(game) == "table" and game.unregisterDialog then
		local has = false
		if game.hasDialog then
			has = game:hasDialog(self)
		elseif type(game.dialogs) == "table" then
			has = game.dialogs[self] ~= nil
		end
		if has then
			local prev = game._closing_mobile_input_bar
			game._closing_mobile_input_bar = true
			local ok, err = pcall(game.unregisterDialog, game, self)
			game._closing_mobile_input_bar = prev
			if not ok then error(err) end
		end
	end

	if apply and src then
		src._mobile_ime_draft = nil
		src._mobile_ime_draft_base = nil
		if src.setText then
			src:setText(new_text)
		else
			src.text = new_text
			src.tmp = {}
			for i = 1, #new_text do src.tmp[i] = new_text:sub(i, i) end
			src.cursor = #src.tmp + 1
			if src.updateText then src:updateText() end
		end
		if self.opts.submit_on_done and src.fct then
			src.fct(src.number ~= nil and src.number or src.text)
		end
	elseif src then
		if reason == "cancel" or reason == "source_cleanup" then
			src._mobile_ime_draft = nil
			src._mobile_ime_draft_base = nil
		else
			-- Preserve in-progress draft alongside base source text when keyboard hides or app backgrounds
			src._mobile_ime_draft = new_text
			src._mobile_ime_draft_base = src.text or ""
		end
	end
end

function _M:unload()
	if not self._closed then
		self._closed = true
		if active_bar == self then active_bar = nil end
		if self.source and self.source._mobile_ime_token == self._token then
			self.source._mobile_ime_token = nil
		end
		stop_text_input_for(self)
	end
end
