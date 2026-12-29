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
local NumberSlider = require "engine.ui.NumberSlider"
local Textzone = require "engine.ui.Textzone"

--- Generic popup for getting quantity
-- @classmod engine.dialogs.GetQuantity
module(..., package.seeall, class.inherit(Dialog))

function _M:init(title, prompt, default, min, max, step, action)
	self.action = action

	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self._is_mobile = is_mobile
	if not is_mobile then
		Dialog.init(self, title or _t"Quantity", 320, 110)

		local c_box = NumberSlider.new{title=prompt and (prompt..": ") or "", value=default or 0, max=max, min=min, step=step, size=400, fct=function() self:okclick() end}
		self.c_box = c_box
		local ok = require("engine.ui.Button").new{text=_t"Accept", fct=function() self:okclick() end}
		local cancel = require("engine.ui.Button").new{text=_t"Cancel", fct=function() self:cancelclick() end}

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}

		self:loadUI{
			{left=0, top=0, padding_h=10, ui=c_box},
			{left=0, bottom=0, ui=ok},
			{right=0, bottom=0, ui=cancel},
		}
		self:setFocus(c_box)
		self:setupUI(true, true)
		return
	end

	self._mobileScrim = true
	self._mobileReflow = function(dialog)
		return dialog:_layoutMobile(title, prompt, default, min, max, step)
	end
	self:_mobileReflow()
end

function _M:_layoutMobile(title, prompt, default, min, max, step)
	-- Mobile layout strictly bounded to safe area across font_scale 50-300%
	self.no_outside_close = true
	local dp = (util and util.dp) or function(v) return v end
	local safe_w, safe_h = (game and game.w) or 800, (game and game.h) or 600
	if util and type(util.getHudSafeArea) == "function" then
		local s = util.getHudSafeArea()
		if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
		if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
	elseif util and type(util.getSafeArea) == "function" then
		local s = util.getSafeArea()
		if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
		if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
	end
	local pad = math.max(4, math.floor(dp(4)))
	local max_w = math.max(120, math.floor(safe_w - pad * 2))
	local max_h = math.max(100, math.floor(safe_h - pad * 2))
	if self._layoutW == max_w and self._layoutH == max_h then return false end
	self._layoutW, self._layoutH = max_w, max_h
	local focus = self.c_box and self:getFocus()
	local cancel_focused = focus and focus == self.b_cancel
	local ok_focused = focus and focus == self.b_ok
	local title_str = title or _t"Quantity"

	if not self.c_box then
		Dialog.init(self, title_str, math.min(max_w, 320), math.min(max_h, 110))
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
	else
		default = self.c_box.value
	end
	self:resize(math.min(max_w, 320), max_h, true)

	local max_iw = math.max(100, max_w - 10)
	local max_ih = math.max(80, max_h - (self.iy or 24) - 5)
	local btn_h = math.min(math.max(44, math.floor(dp(44))), math.max(32, math.floor(max_ih * 0.34)))
	local btn_gap = math.max(6, math.floor(dp(8)))

	-- Construct buttons FIRST so realized Button.w and Button.h (including font_h + 16) budget layout
	local ButtonCls = require("engine.ui.Button")
	local ok = ButtonCls.new{text=_t"Accept", height=btn_h, fct=function() self:okclick() end}
	local cancel = ButtonCls.new{text=_t"Cancel", height=btn_h, fct=function() self:cancelclick() end}
	local function clampButtonWidth(btn, limit_w)
		if (btn.w or 0) > limit_w then
			btn.force_w = math.max(12, limit_w - 16)
			if btn.generate then btn:generate() end
		end
	end
	if (ok.w or 0) + (cancel.w or 0) + btn_gap > max_iw then
		local half_w = math.max(28, math.floor((max_iw - btn_gap) / 2))
		clampButtonWidth(ok, half_w)
		clampButtonWidth(cancel, half_w)
	end
	local real_btn_h = math.max(ok.h or 0, cancel.h or 0)
	local prompt_str = (prompt ~= nil and tostring(prompt) ~= "") and tostring(prompt) or nil
	local range = ("[%s..%s]"):format(min or 0, max or 9999)

	local min_slider_h = math.min(math.max(36, math.floor(dp(44))), math.max(24, max_ih - real_btn_h))
	local prompt_reserve = math.max(16, self.font_h or 16)
	local slider_budget_h = math.max(min_slider_h, max_ih - real_btn_h - prompt_reserve - 8)
	local c_box = NumberSlider.new{
		title = "", value = default or 0, max = max, min = min,
		step = step, size = 400, max_w = max_iw, max_h = slider_budget_h,
		fct = function() self:okclick() end,
	}
	-- Under extreme 300% TTF metrics (e.g. font_h >= 64 on 320x240), compact button font so
	-- c_box + Accept/Cancel NEVER overlap vertically.
	if (c_box.h or 0) + real_btn_h > max_ih and type(core) == "table" and core.display and type(core.display.newFont) == "function" then
		local target_btn_h = math.max(24, max_ih - (c_box.h or 0) - 2)
		local font_path = "/data/font/DroidSans.ttf"
		local ok_fp, FontPackage = pcall(require, "engine.FontPackage")
		if ok_fp and FontPackage and type(FontPackage.getFont) == "function" then
			local ok_gf, fp = pcall(FontPackage.getFont, FontPackage, "default")
			if ok_gf and type(fp) == "string" and fp ~= "" then font_path = fp end
		end
		local compact_sz = math.max(10, math.floor(math.max(12, target_btn_h - 16) * 0.72))
		local ok_cf, cfont = pcall(core.display.newFont, font_path, compact_sz)
		if ok_cf and cfont then
			ok = ButtonCls.new{text=_t"Accept", font=cfont, height=target_btn_h, fct=function() self:okclick() end}
			cancel = ButtonCls.new{text=_t"Cancel", font=cfont, height=target_btn_h, fct=function() self:cancelclick() end}
			if (ok.w or 0) + (cancel.w or 0) + btn_gap > max_iw then
				local half_w = math.max(28, math.floor((max_iw - btn_gap) / 2))
				clampButtonWidth(ok, half_w)
				clampButtonWidth(cancel, half_w)
			end
			real_btn_h = math.max(ok.h or 0, cancel.h or 0)
		end
	end
	-- The bar may still be editing the old slider when both dialogs resize.
	local old = self.c_box and self.c_box.nbox
	if old then
		local bar = require("engine.ui.MobileInputBar").getActive()
		if bar and bar.source == old then
			bar.source = c_box.nbox
			c_box.nbox._mobile_ime_token, old._mobile_ime_token = old._mobile_ime_token, nil
		end
		c_box.nbox._mobile_ime_draft = old._mobile_ime_draft
		c_box.nbox._mobile_ime_draft_base = old._mobile_ime_draft_base
	end
	self.c_box = c_box
	self.b_ok = ok
	self.b_cancel = cancel

	local min_prompt_h = math.max(16, self.font_h or 16)
	local rem_h = max_ih - (c_box.h or 0) - real_btn_h
	local can_show_prompt = (rem_h >= min_prompt_h)

	local title_with_range = title_str .. " " .. range
	local title_in_bar = true
	if self.font_bold and self.font_bold.size then
		if (select(1, self.font_bold:size(title_with_range)) or 0) <= max_iw then
			self.title = title_with_range
		elseif can_show_prompt and (select(1, self.font_bold:size(title_str)) or 0) <= max_iw then
			self.title = title_str
		else
			self.title = range
			title_in_bar = false
		end
	else
		self.title = title_with_range
	end
	function self:updateTitle(text)
		Dialog.updateTitle(self, text)
		local tex = self.title_tex
		if tex and self.iw and tex.w > self.iw then
			tex.tw, tex.w = tex.tw * self.iw / tex.w, self.iw
		end
	end

	local prompt_body
	if not title_in_bar then
		prompt_body = prompt_str and ("#GOLD##{bold}#" .. title_str .. "#{normal}##LAST#\n" .. prompt_str)
			or ("#GOLD##{bold}#" .. title_str .. "#{normal}##LAST#")
	else
		prompt_body = prompt_str or range
	end
	self._orig_title = title_str
	self._full_prompt_text = prompt_str and (title_str .. "\n" .. prompt_str .. "\n" .. range) or (title_str .. "\n" .. range)

	local need_iw = math.max(c_box.w or 0, (ok.w or 0) + (cancel.w or 0) + btn_gap)
	if self.title and self.font_bold and self.font_bold.size then
		local tw = select(1, self.font_bold:size(self.title)) or 0
		need_iw = math.max(need_iw, tw + 6)
	end
	if can_show_prompt and prompt_str and self.font and self.font.size then
		local pw = select(1, self.font:size(prompt_str)) or 0
		need_iw = math.max(need_iw, math.min(max_iw, pw + 12))
	end
	local final_iw = math.min(max_iw, math.max(120, need_iw))
	if (ok.w or 0) + (cancel.w or 0) + btn_gap > final_iw then
		local half_w = math.max(28, math.floor((final_iw - btn_gap) / 2))
		clampButtonWidth(ok, half_w)
		clampButtonWidth(cancel, half_w)
		real_btn_h = math.max(ok.h or 0, cancel.h or 0)
	end

	rem_h = max_ih - (c_box.h or 0) - real_btn_h
	local c_prompt = nil
	local gap1, gap2 = 0, 0
	if rem_h >= min_prompt_h then
		local open_prompt = function() self:openPromptPopup() end
		local probe = Textzone.new{ width = final_iw, auto_height = true, scrollbar = false, text = prompt_body, fct = open_prompt }
		local probe_h = probe.h or 0
		if probe_h + 12 <= rem_h then
			gap1, gap2 = 6, 6
			c_prompt = probe
		elseif probe_h + 4 <= rem_h then
			gap1, gap2 = 2, 2
			c_prompt = probe
		elseif probe_h <= rem_h then
			gap1, gap2 = 0, 0
			c_prompt = probe
		else
			gap1 = (rem_h >= min_prompt_h + 8) and 4 or 0
			gap2 = gap1
			local ph = math.max(min_prompt_h, rem_h - gap1 - gap2)
			c_prompt = Textzone.new{
				width = final_iw,
				height = ph,
				scrollbar = true,
				text = prompt_body,
				fct = open_prompt,
			}
		end
	elseif rem_h >= 4 then
		gap2 = math.min(6, rem_h)
	end
	self.c_prompt = c_prompt

	local prompt_h = c_prompt and (c_prompt.h or 0) or 0
	local slider_top = prompt_h + (c_prompt and gap1 or 0)
	local final_ih = math.min(max_ih, slider_top + (c_box.h or 0) + gap2 + real_btn_h)
	local final_w = math.min(max_w, final_iw + 10)
	local final_h = math.min(max_h, (self.iy or 24) + final_ih + 5)

	if self.resize then
		self:resize(final_w, final_h, true)
	end
	local uis = {
		{left=0, top=slider_top, ui=c_box},
		{left=0, bottom=0, ui=ok},
		{right=0, bottom=0, ui=cancel},
	}
	if c_prompt then
		uis[#uis + 1] = {left=0, top=0, ui=c_prompt}
	end
	self:loadUI(uis)
	self:setFocus(cancel_focused and cancel or ok_focused and ok or c_box)
	self:setupUI(false, false)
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

function _M:okclick()
	self.qty = self.c_box.value
	if self.qty then
		game:unregisterDialog(self)
		self.action(self.qty)
	else
		Dialog:simplePopup(_t"Error", _t"Enter a quantity.")
	end
end

function _M:cancelclick()
	self.key:triggerVirtual("EXIT")
end
