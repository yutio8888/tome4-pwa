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
local Module = require "engine.Module"
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Numberbox = require "engine.ui.Numberbox"
local Textzone = require "engine.ui.Textzone"

--- Generic popup for getting quantity
-- @classmod engine.dialogs.GetQuantity
module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function parseValidatedMobileQuantity(self)
	if not self.c_box then return nil, "empty" end
	local raw
	if type(self.c_box.text) == "string" then
		raw = self.c_box.text
	elseif self.c_box.number ~= nil then
		raw = tostring(self.c_box.number)
	else
		return nil, "empty"
	end
	local trimmed = raw:match("^%s*(.-)%s*$")
	if trimmed == "" then return nil, "empty" end
	if not trimmed:match("^%-?%d+$") then return nil, "not_int" end
	local val = tonumber(trimmed)
	if type(val) ~= "number" or val ~= val or val == math.huge or val == -math.huge or (val % 1 ~= 0) then
		return nil, "not_int"
	end
	if val == 0 then val = 0 end
	local lo = (self._min_bound ~= nil) and self._min_bound or 0
	if val < lo then return nil, "below_min" end
	if self._has_max and self._max_bound ~= nil and val > self._max_bound then
		return nil, "above_max"
	end
	return val, nil
end

local function formatValidationFeedback(self, reason)
	local lo = (self._min_bound ~= nil) and self._min_bound or 0
	if self._has_max and self._max_bound ~= nil then
		local hi = self._max_bound
		if reason == "empty" then
			return mtr("Enter a whole number (%d to %d).", "请输入整数（%d 至 %d）。"):format(lo, hi)
		elseif reason == "below_min" then
			return mtr("Minimum is %d (%d to %d).", "不能小于 %d（范围 %d 至 %d）。"):format(lo, lo, hi)
		elseif reason == "above_max" then
			return mtr("Maximum is %d (%d to %d).", "不能大于 %d（范围 %d 至 %d）。"):format(hi, lo, hi)
		else
			return mtr("Whole numbers only (%d to %d).", "仅支持整数（%d 至 %d）。"):format(lo, hi)
		end
	else
		if reason == "empty" then
			return mtr("Enter a whole number (>= %d).", "请输入不小于 %d 的整数。"):format(lo)
		elseif reason == "below_min" then
			return mtr("Minimum is %d.", "数值不能小于 %d。"):format(lo)
		else
			return mtr("Whole numbers only (>= %d).", "仅支持不小于 %d 的整数。"):format(lo)
		end
	end
end

function _M:init(title, prompt, default, max, action, min)
	self.action = action
	self.no_outside_close = true
	self._submitted = false

	local mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self._is_mobile = mobile
	if not mobile then
		Dialog.init(self, title or _t"Quantity", 320, 110)

		local c_box = Numberbox.new{title=prompt and (prompt..": ") or "", number=default or 0, max=max, min=min, chars=10, input_type="number", auto_mobile_ime=true, mobile_ime_submit_on_done=true, fct=function(text) self:okclick() end}
		self.c_box = c_box
		local ok = require("engine.ui.Button").new{text=_t"Accept", fct=function() self:okclick() end}
		local cancel = require("engine.ui.Button").new{text=_t"Cancel", fct=function() self:cancelclick() end}

		self:loadUI{
			{left=0, top=0, padding_h=10, ui=c_box},
			{left=0, bottom=0, ui=ok},
			{right=0, bottom=0, ui=cancel},
		}
		self:setFocus(c_box)
		self:setupUI(true, true)

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		return
	end

	self._mobileScrim = true
	self._mobileReflow = function(dialog)
		return dialog:_layoutMobile(title, prompt, default, min, max)
	end
	self:_mobileReflow()
end

function _M:_layoutMobile(title, prompt, default, min, max)
	-- Mobile touch layout
	local has_max = (max ~= nil)
	local min_bound = (min ~= nil) and min or 0
	self._has_max = has_max
	self._min_bound = min_bound
	self._max_bound = has_max and max or nil

	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad = math.max(4, math.floor(dp_fn(4)))
	local max_dialog_w = math.max(200, math.floor(sw - pad * 2))
	local max_dialog_h = math.max(140, math.floor(sh - pad * 2))
	local target_w = math.min(max_dialog_w, math.max(320, math.min(math.floor(dp_fn(440)), math.floor(sw * 0.86))))
	if self._layoutW == max_dialog_w and self._layoutH == max_dialog_h then return false end
	self._layoutW, self._layoutH = max_dialog_w, max_dialog_h
	local focus = self.c_box and self:getFocus()
	local cancel_focused = focus and focus == self.b_cancel
	local ok_focused = focus and focus == self.b_ok
	local title_str = title or _t"Quantity"

	local validation = self._validation_error
	if self.c_box then
		self.title = title_str
	else
		Dialog.init(self, title_str, target_w, math.min(max_dialog_h, 200))
		self.key:addBinds{EXIT = function() game:unregisterDialog(self) end}
	end
	if self.font_bold and self.font_bold.size then
		local tw = select(1, self.font_bold:size(title_str)) or 0
		if tw + 24 > target_w then
			target_w = math.min(max_dialog_w, math.floor(tw + 24))
		end
	end

	-- Measure the title inset at the top safe edge, where the skin offset is clamped.
	self:resize(target_w, max_dialog_h, true)
	local chrome_h = (self.iy or (7 + (self.font_bold_h or 16))) + 5
	local max_ih = math.max(100, max_dialog_h - chrome_h)
	local pad_x = 4
	local pad_v = 4
	local inner_w = math.max(140, self.iw - pad_x * 2)
	local gap_x = math.max(4, math.floor(dp_fn(6)))
	local row_gap = math.max(6, math.floor(dp_fn(6)))

	-- Determine deduplicated presets (ONLY when bounded with a real business max)
	local presets = {}
	if has_max and max > min_bound and not (max <= 1 and min_bound >= 0) then
		local min_preset
		if min ~= nil then
			min_preset = min
		elseif default and default > 0 and max >= 2 then
			min_preset = 1
		else
			min_preset = 0
		end
		min_preset = util.bound(min_preset, min_bound, max)
		local half_preset = math.floor((min_preset + max) / 2)
		local max_preset = max
		local candidates = {
			{ kind = "min", val = min_preset, label = mtr("Min (%d)", "最小(%d)"):format(min_preset) },
			{ kind = "half", val = half_preset, label = mtr("Half (%d)", "一半(%d)"):format(half_preset) },
			{ kind = "max", val = max_preset, label = mtr("Max (%d)", "最大(%d)"):format(max_preset) },
		}
		local seen = {}
		for i = 1, #candidates do
			local c = candidates[i]
			if not seen[c.val] then
				seen[c.val] = true
				presets[#presets + 1] = c
			end
		end
		if #presets < 2 then presets = {} end
	end

	local has_prompt = (prompt ~= nil and tostring(prompt) ~= "")
	local has_presets = (#presets >= 2)
	local num_ctrl_rows = 2 + (has_presets and 1 or 0)

	local want_action_h = math.max(44, math.floor(dp_fn(44)))
	local want_ctrl_h = math.max(42, math.floor(dp_fn(42)))
	local min_prompt_h = has_prompt and math.max(24, self.font_h or 16) or 0
	local init_gaps = (num_ctrl_rows - 1) + (has_prompt and 1 or 0)
	local budget_for_rows = max_ih - pad_v * 2 - row_gap * init_gaps - min_prompt_h
	local action_h = want_action_h
	local ctrl_h = want_ctrl_h
	local needed_rows_h = action_h + ctrl_h * (num_ctrl_rows - 1)
	if needed_rows_h > budget_for_rows and budget_for_rows > 0 then
		local scale_h = budget_for_rows / needed_rows_h
		action_h = math.max(32, math.floor(action_h * scale_h))
		ctrl_h = math.max(30, math.floor(ctrl_h * scale_h))
	end

	-- Construct interactive rows BEFORE c_prompt so realized Button/Numberbox heights
	-- (including Button's intrinsic font_h + 16 minimum) determine exact vertical budget.
	local left_deltas, right_deltas
	if not has_max or (max - min_bound) >= 20 then
		left_deltas = {-10, -1}
		right_deltas = {1, 10}
	elseif (max - min_bound) >= 5 then
		left_deltas = {-5, -1}
		right_deltas = {1, 5}
	else
		left_deltas = {-1}
		right_deltas = {1}
	end
	local num_steps = #left_deltas + #right_deltas
	local want_step_w = math.max(44, math.floor(dp_fn(52)))
	local min_box_w = math.min(math.max(64, math.floor(dp_fn(80))), math.floor(inner_w * 0.36))
	local avail_step_w = math.max(num_steps * 32, inner_w - gap_x * num_steps - min_box_w)
	local step_w = math.min(want_step_w, math.max(32, math.floor(avail_step_w / num_steps)))
	local box_avail_w = math.max(48, inner_w - gap_x * num_steps - step_w * num_steps)

	local mono_w = math.max(6, self.font_mono_w or 10)
	local box_chars = math.max(3, math.min(10, math.floor((box_avail_w - 16) / mono_w)))
	local function makeBox(chars)
		-- The IME owns a reference to this exact box. Regenerate only its
		-- visual state, bypassing Numberbox's edit-time numeric coercion.
		if self.c_box then
			local box = self.c_box
			box.chars, box.max_height = chars, ctrl_h
			local update = box.updateText
			box.updateText = require("engine.ui.Textbox").updateText
			box:generate()
			box.updateText = update
			box.key:addBind("ACCEPT", function() self:okclick() end)
			return box
		end
		local box = Numberbox.new{
			title = "",
			number = (default ~= nil) and default or 0,
			max = max,
			min = min,
			chars = chars,
			max_height = ctrl_h,
			input_type = "number",
			auto_mobile_ime = not has_max,
			mobile_ime_submit_on_done = true,
			on_change = function() self:updateMobileStepperStates() end,
			fct = function(text) self:okclick() end,
		}
		box._mobile_input_title = has_prompt and tostring(prompt) or title_str
		-- Route keyboard ACCEPT directly through strict okclick() validation so
		-- empty/punctuation strings ("", ".") are never silently converted to min.
		if box.key and box.key.addBind then
			box.key:addBind("ACCEPT", function() self:okclick() end)
		end
		if type(box.updateText) == "function" then
			local orig_update = box.updateText
			box.updateText = function(bself, ...)
				self:clearValidationFeedback()
				return orig_update(bself, ...)
			end
		end
		return box
	end
	local c_box = makeBox(box_chars)
	while (c_box.w or 0) > box_avail_w and box_chars > 2 do
		box_chars = box_chars - 1
		c_box = makeBox(box_chars)
	end
	self.c_box = c_box

	local function makeStepBtn(delta)
		local lbl = (delta > 0) and ("+" .. tostring(delta)) or tostring(delta)
		local btn = Button.new{
			text = lbl,
			width = math.max(16, step_w - 16),
			height = ctrl_h,
			fct = function() self:stepQuantity(delta) end,
		}
		btn._step_delta = delta
		return btn
	end

	local stepper_row = {}
	self.b_steppers = {}
	for i = 1, #left_deltas do
		local b = makeStepBtn(left_deltas[i])
		stepper_row[#stepper_row + 1] = b
		self.b_steppers[#self.b_steppers + 1] = b
	end
	stepper_row[#stepper_row + 1] = c_box
	for i = 1, #right_deltas do
		local b = makeStepBtn(right_deltas[i])
		stepper_row[#stepper_row + 1] = b
		self.b_steppers[#self.b_steppers + 1] = b
	end

	-- Optional deduplicated preset row (never auto-submits!)
	local preset_btns = {}
	if has_presets then
		local preset_btn_w = math.max(44, math.floor((inner_w - gap_x * (#presets - 1)) / #presets))
		for i = 1, #presets do
			local p = presets[i]
			local b = Button.new{
				text = p.label,
				width = math.max(16, preset_btn_w - 16),
				height = ctrl_h,
				fct = function() self:setQuantity(p.val) end,
			}
			b._preset_kind = p.kind
			b._preset_val = p.val
			preset_btns[#preset_btns + 1] = b
		end
	end

	-- Bottom Accept / Cancel buttons
	local act_btn_w = math.max(48, math.floor((inner_w - gap_x) / 2))
	local ok = Button.new{
		text = mtr("Accept", "确定"),
		width = math.max(16, act_btn_w - 16),
		height = action_h,
		fct = function() self:okclick() end,
	}
	local cancel = Button.new{
		text = mtr("Cancel", "取消"),
		width = math.max(16, act_btn_w - 16),
		height = action_h,
		fct = function() self:cancelclick() end,
	}
	self.b_ok = ok
	self.b_cancel = cancel

	-- Measure realized row heights and guarantee stepper + Accept/Cancel + prompt fit inside max_ih
	local step_row_h = c_box.h or 0
	for i = 1, #stepper_row do
		step_row_h = math.max(step_row_h, stepper_row[i].h or 0)
	end
	local preset_row_h = 0
	for i = 1, #preset_btns do
		preset_row_h = math.max(preset_row_h, preset_btns[i].h or 0)
	end
	local act_row_h = math.max(ok.h or 0, cancel.h or 0)

	local function calcNeeded(use_presets, g, pv)
		local gaps = 1 + (use_presets and 1 or 0) + (has_prompt and 1 or 0)
		return pv * 2 + step_row_h + (use_presets and preset_row_h or 0) + act_row_h + g * gaps + min_prompt_h
	end

	local use_presets = (#preset_btns >= 2)
	local eff_row_gap = row_gap
	local eff_pad_v = pad_v
	if calcNeeded(use_presets, eff_row_gap, eff_pad_v) > max_ih then
		if use_presets then
			-- Drop optional preset row first when realized heights overflow max_ih
			use_presets = false
			preset_btns = {}
		end
		if calcNeeded(false, eff_row_gap, eff_pad_v) > max_ih then
			eff_row_gap = 2
			eff_pad_v = 2
		end
		if calcNeeded(false, eff_row_gap, eff_pad_v) > max_ih then
			eff_row_gap = 1
			eff_pad_v = 0
		end
	end
	self.b_presets = preset_btns

	-- Construct c_prompt LAST from exact realized remaining vertical budget
	local bounds_label = has_max and ("[%s..%s]"):format(min_bound, max) or ("[>=%s]"):format(min_bound)
	self._orig_title = title_str
	self._bounds_label = bounds_label
	self._base_prompt_text = has_prompt and tostring(prompt) or ""
	self._full_prompt_text = has_prompt
		and (title_str .. "\n" .. tostring(prompt) .. "\n" .. bounds_label)
		or (title_str .. "\n" .. bounds_label)
	self._validation_error = nil

	local num_gaps = 1 + (use_presets and 1 or 0) + (has_prompt and 1 or 0)
	local fixed_h = eff_pad_v * 2 + step_row_h + (use_presets and preset_row_h or 0) + act_row_h + eff_row_gap * num_gaps
	local c_prompt = nil
	if has_prompt then
		local max_prompt_h = max_ih - fixed_h
		if max_prompt_h >= math.max(16, self.font_h or 16) then
			local open_prompt = function() self:openPromptPopup() end
			c_prompt = Textzone.new{ width = inner_w, auto_height = true, text = tostring(prompt), fct = open_prompt }
			if (c_prompt.h or 0) > max_prompt_h then
				c_prompt = Textzone.new{
					width = inner_w,
					height = max_prompt_h,
					scrollbar = true,
					text = tostring(prompt),
					fct = open_prompt,
				}
			end
		end
	end
	self.c_prompt = c_prompt
	self._prompt_allocated_h = c_prompt and (c_prompt.h or 0) or 0
	self._prompt_had_scrollbar = (c_prompt and c_prompt.scrollbar ~= nil) and true or false
	if not c_prompt then
		local combined = title_str .. " " .. bounds_label
		if self.font_bold and self.font_bold.size and (select(1, self.font_bold:size(combined)) or 0) <= self.iw then
			self.title = combined
		else
			self.title = bounds_label
		end
	end
	-- Always scale overwide titles to fit inside the frame at large font scales.
	function self:updateTitle(text)
		Dialog.updateTitle(self, text)
		local tex = self.title_tex
		if tex and self.iw and tex.w > self.iw then
			tex.tw, tex.w = tex.tw * self.iw / tex.w, self.iw
		end
	end
	self._base_title = self.title

	-- Assemble rows vertically with explicit top coordinates (zero overlap, guaranteed <= max_ih)
	local uis = {}
	local cur_y = eff_pad_v

	if c_prompt then
		uis[#uis + 1] = { left = pad_x, top = cur_y, ui = c_prompt }
		cur_y = cur_y + (c_prompt.h or 0) + eff_row_gap
	end

	local total_step_w = 0
	for i = 1, #stepper_row do
		total_step_w = total_step_w + (stepper_row[i].w or 0)
	end
	total_step_w = total_step_w + gap_x * math.max(0, #stepper_row - 1)
	local sx = math.max(pad_x, math.floor((self.iw - total_step_w) / 2))
	for i = 1, #stepper_row do
		local w = stepper_row[i]
		local wy = cur_y + math.floor((step_row_h - (w.h or 0)) / 2)
		uis[#uis + 1] = { left = sx, top = wy, ui = w }
		sx = sx + (w.w or 0) + gap_x
	end
	cur_y = cur_y + step_row_h + eff_row_gap

	if use_presets and #preset_btns >= 2 then
		local total_preset_w = 0
		for i = 1, #preset_btns do
			total_preset_w = total_preset_w + (preset_btns[i].w or 0)
		end
		total_preset_w = total_preset_w + gap_x * (#preset_btns - 1)
		local px = math.max(pad_x, math.floor((self.iw - total_preset_w) / 2))
		for i = 1, #preset_btns do
			local b = preset_btns[i]
			local by = cur_y + math.floor((preset_row_h - (b.h or 0)) / 2)
			uis[#uis + 1] = { left = px, top = by, ui = b }
			px = px + (b.w or 0) + gap_x
		end
		cur_y = cur_y + preset_row_h + eff_row_gap
	end

	uis[#uis + 1] = { left = pad_x, top = cur_y, ui = ok }
	uis[#uis + 1] = { right = pad_x, top = cur_y, ui = cancel }
	cur_y = cur_y + act_row_h + eff_pad_v

	local final_h = math.min(max_dialog_h, chrome_h + cur_y)
	self:resize(self.w, final_h, true)
	self:loadUI(uis)
	local target = cancel_focused and cancel or ok_focused and ok or c_box
	for _, entry in ipairs(uis) do
		if focus and ((focus._step_delta and focus._step_delta == entry.ui._step_delta)
			or (focus._preset_kind and focus._preset_kind == entry.ui._preset_kind)) then target = entry.ui end
	end
	self:setFocus(target)
	self:setupUI(false, false)
	if validation then self:setValidationFeedback(validation) end
	self:updateMobileStepperStates()
	return true
end

function _M:openPromptPopup()
	if not self._full_prompt_text then return nil end
	return Dialog:simpleLongPopup(self._orig_title or _t"Quantity", self._full_prompt_text, math.max(200, (self.iw or 240) - 10))
end

function _M:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	if self._is_mobile and self._full_prompt_text and event == "button" and button == "left"
		and by and self.iy and by >= 0 and by < self.iy then
		self:openPromptPopup()
		return
	end
	return Dialog.mouseEvent(self, button, x, y, xrel, yrel, bx, by, event)
end

function _M:setValidationFeedback(msg)
	if not self._is_mobile or not msg or msg == "" then return end
	self._validation_error = msg
	if self.c_prompt then
		local alloc_h = self._prompt_allocated_h or self.c_prompt.h or 24
		self.c_prompt.auto_height = false
		self.c_prompt.h = alloc_h
		if self.c_prompt.dest_area then self.c_prompt.dest_area.h = alloc_h end
		self.c_prompt.scrollbar = true
		if self._base_prompt_text and self._base_prompt_text ~= "" then
			self.c_prompt.text = "#LIGHT_RED#" .. msg .. "#LAST#\n" .. self._base_prompt_text
		else
			self.c_prompt.text = "#LIGHT_RED#" .. msg .. "#LAST#"
		end
		if self.c_prompt.generate then self.c_prompt:generate() end
		if self.c_prompt.scrollbar then self.c_prompt.scrollbar.pos = 0 end
	else
		local err_title = (self._bounds_label and (self._bounds_label .. " ") or "") .. msg
		self.title = err_title
		self:updateTitle(err_title)
	end
end

function _M:clearValidationFeedback()
	if not self._is_mobile or self._validation_error == nil then return end
	self._validation_error = nil
	if self.c_prompt then
		local alloc_h = self._prompt_allocated_h or self.c_prompt.h or 24
		self.c_prompt.auto_height = false
		self.c_prompt.h = alloc_h
		if self.c_prompt.dest_area then self.c_prompt.dest_area.h = alloc_h end
		self.c_prompt.scrollbar = self._prompt_had_scrollbar and true or false
		self.c_prompt.text = self._base_prompt_text or ""
		if self.c_prompt.generate then self.c_prompt:generate() end
		if self.c_prompt.scrollbar then self.c_prompt.scrollbar.pos = 0 end
	elseif self._base_title then
		self.title = self._base_title
		self:updateTitle(self._base_title)
	end
end

function _M:setQuantity(val)
	if not self.c_box then return end
	self:clearValidationFeedback()
	local n = tonumber(val)
	if not n then n = self._min_bound or 0 end
	local lo = (self._min_bound ~= nil) and self._min_bound or (self.c_box.min or 0)
	local hi = self._has_max and self._max_bound or (self.c_box.max or 9999999)
	n = util.bound(n, lo, hi)
	self.c_box.first = false
	if self.c_box.setText then
		self.c_box:setText(tostring(n))
	else
		self.c_box.text = tostring(n)
	end
	self.c_box.number = n
	self:updateMobileStepperStates()
end

function _M:stepQuantity(delta)
	if not self.c_box then return end
	local cur = tonumber(self.c_box.number)
	if cur == nil then cur = tonumber(self.c_box.text) or self._min_bound or 0 end
	self:setQuantity(cur + delta)
end

function _M:updateMobileStepperStates()
	if not self.b_steppers or not self.c_box then return end
	local cur = tonumber(self.c_box.number)
	local lo = (self._min_bound ~= nil) and self._min_bound or (self.c_box.min or 0)
	local hi = self._has_max and self._max_bound or nil
	for i = 1, #self.b_steppers do
		local b = self.b_steppers[i]
		local d = b._step_delta or 0
		if d < 0 then
			b.disabled = (cur ~= nil and cur <= lo)
		elseif d > 0 then
			b.disabled = (hi ~= nil and cur ~= nil and cur >= hi)
		end
	end
end

function _M:on_register()
	if util.isMobileUI() and not self._has_max and not self._mobile_ime_opened and self.c_box and self.c_box.openMobileInputBar then
		self._mobile_ime_opened = true
		if type(game) == "table" and game.onTickEnd then
			game:onTickEnd(function()
				if type(game) == "table" and game.hasDialog and game:hasDialog(self)
					and type(game.dialogs) == "table" and game.dialogs[#game.dialogs] == self then
					self.c_box:openMobileInputBar()
				end
			end)
		elseif type(game) ~= "table" or type(game.dialogs) ~= "table" or game.dialogs[#game.dialogs] == self then
			self.c_box:openMobileInputBar()
		end
	end
end

function _M:okclick()
	if self._submitted then return end
	if self._is_mobile then
		local val, reason = parseValidatedMobileQuantity(self)
		if val == nil then
			self:setValidationFeedback(formatValidationFeedback(self, reason))
			return false
		end
		self:clearValidationFeedback()
		self._submitted = true
		if self.c_box then self.c_box.number = val end
		self.qty = val
		game:unregisterDialog(self)
		if self.action then self.action(self.qty) end
		return true
	end
	self.qty = self.c_box.number
	if self.qty then
		self._submitted = true
		game:unregisterDialog(self)
		self.action(self.qty)
	else
		Dialog:simplePopup(_t"Error", _t"Enter a quantity.")
	end
end

function _M:cancelclick()
	self.key:triggerVirtual("EXIT")
end
