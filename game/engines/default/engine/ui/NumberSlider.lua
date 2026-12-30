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

local class= require "engine.class"
local Numberbox = require "engine.ui.Numberbox"
local Focusable = require "engine.ui.Focusable"
local WithTitle = require "engine.ui.WithTitle"

-- a slider with an integrated numberbox
-- @classmod engine.ui.NumberSlider
module(..., class.inherit(WithTitle, Focusable))

function _M:init(t)
	self.min = t.min or 0
	self.max = t.max or 9999
	self.value = t.value or self.min
	self.step = t.step or 10
	self.on_change = t.on_change
	self.fct = t.fct
	assert(t.size or t.w, "no numberspinner size")
	self.size = t.size
	self.w = t.w
	self.max_w = t.max_w
	self.max_h = t.max_h
	self.max_step_h = t.max_step_h

	WithTitle.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self:generateTitle()
	self.left = self:getUITexture("ui/border_hor_left.png")
	self.middle = self:getUITexture("ui/border_hor_middle.png")
	self.right = self:getUITexture("ui/border_hor_right.png")
	self._is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self._in_slider_update = false
	self.nbox = Numberbox.new{
		min=self.min,
		max=self.max,
		step=self.step,
		input_type="number",
		title="",
		chars = #tostring(self.max) + 1,
		number = self.value,
		max_height = (self._is_mobile and self.max_h) and math.max(20, math.floor(self.max_h - (self.font_h or 16) - 6)) or nil,
		on_change = self._is_mobile and function()
			if not self._in_slider_update then
				self:onChange()
			end
		end or nil,
		fct = function(v) self:onChange() if self.fct then self.fct() end end,
	}

	local track_x, track_y, track_h, left_w, right_w
	if self._is_mobile then
		local dp = (util and util.dp) or function(v) return v end
		local safe_w = (game and game.w) or 800
		local safe_h = (game and game.h) or 600
		if util and type(util.getHudSafeArea) == "function" then
			local s = util.getHudSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		elseif util and type(util.getSafeArea) == "function" then
			local s = util.getSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		end
		-- Match Dialog:reclampToSafeArea() outer padding (pad_x / pad_y) and inner frame inset (10px + margin)
		local pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(safe_w * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp(16))), math.floor(safe_h * 0.06))
		local max_dialog_iw = math.max(160, math.floor(safe_w - pad_x * 2 - 12))
		local max_dialog_ih = math.max(110, math.floor(safe_h - pad_y * 2 - (self.font_h or 16) - 18))
		local max_w = self.max_w and math.min(self.max_w, max_dialog_iw) or max_dialog_iw
		local want_w = self.w or (self.size + self.title_w)
		self.w = math.min(want_w, max_w)

		local min_track = math.max((self.nbox.w or 40) + 12, 48)
		local desired_btn_w = math.max(44, math.floor(dp(44)))
		local max_btn_w = math.max(28, math.floor((self.w - min_track) / 2))
		local step_btn_w = math.min(desired_btn_w, max_btn_w)

		local title_line_h = self.title_h or self.font_h or 16
		if self.title_w > 0 and (self.w - self.title_w) < (step_btn_w * 2 + min_track) then
			self._mobile_stacked_title = true
			self.title_y = 0
			if self.title and self.title_w > self.w then
				self.title_w = self.w
				self.title_tex = self:drawFontLine(self.font, self.title, self.w)
			end
			track_x = 0
			track_y = title_line_h + 4
			self.size = self.w
		else
			self._mobile_stacked_title = false
			self.title_y = nil
			track_x = self.title_w
			track_y = 0
			self.size = self.w - self.title_w
		end
		-- Re-check step_btn_w against final self.size so track always fits nbox
		step_btn_w = math.min(step_btn_w, math.max(28, math.floor((self.size - min_track) / 2)))

		local desired_btn_h = math.max(44, math.floor(dp(44)))
		local max_btn_h = self.max_step_h
		if not max_btn_h then
			if self.max_h then
				max_btn_h = math.max(28, math.floor(self.max_h - track_y))
			else
				max_btn_h = math.max(28, math.floor(max_dialog_ih * 0.30))
			end
		end
		local step_btn_h = math.min(desired_btn_h, max_btn_h)

		left_w = step_btn_w
		right_w = step_btn_w
		track_h = math.max(step_btn_h, self.nbox.h, self.middle.h)
		if self.max_h and (track_y + track_h) > self.max_h then
			track_h = math.max(self.nbox.h, self.middle.h, math.floor(self.max_h - track_y))
		end
		self.h = track_y + track_h
		self._mobile_step_frame = self:makeFrame("ui/button", math.max(12, left_w - 4), math.max(12, track_h - 4))
		self.font:setStyle("bold")
		self._mobile_minus_tex = self:drawFontLine(self.font, "-", math.max(8, left_w - 8))
		self._mobile_plus_tex = self:drawFontLine(self.font, "+", math.max(8, right_w - 8))
		self.font:setStyle("normal")
		self._mobile_dec_rect = { x = track_x, y = track_y, w = left_w, h = track_h }
		self._mobile_inc_rect = { x = track_x + self.size - right_w, y = track_y, w = right_w, h = track_h }
	else
		self._mobile_stacked_title = false
		self.title_y = nil
		self.h = math.max(self.nbox.h, self.middle.h)
		self.w = self.w or self.size + self.title_w
		self.size = self.w - self.title_w
		track_x = self.title_w
		track_y = 0
		track_h = self.h
		left_w = self.left.w
		right_w = self.right.w
	end
	self._track_x = track_x
	self._track_y = track_y
	self._track_h = track_h
	self._left_w = left_w
	self._right_w = right_w

	local function updateNboxDelta(delta)
		self._in_slider_update = true
		self.nbox:updateText(delta)
		self._in_slider_update = false
		self:onChange()
	end

	self.key:addBind("ACCEPT", function() self:onChange() if self.fct then self.fct() end end)
	self.key:addCommands{
		_LEFT = function(sym, ctrl, shift, alt, meta, unicode, key) self.nbox.key:receiveKey(sym, ctrl, shift, alt, meta, unicode, false, key) end,
		_RIGHT = function(sym, ctrl, shift, alt, meta, unicode, key) self.nbox.key:receiveKey(sym, ctrl, shift, alt, meta, unicode, false, key) end,
		_UP = function() updateNboxDelta(self.step) end,
		_DOWN = function() updateNboxDelta(-self.step) end,
		_PAGEUP = function() updateNboxDelta(self.step) end,
		_PAGEDOWN = function() updateNboxDelta(-self.step) end,
	}
	self.key.atLast = function(sym, ctrl, shift, alt, meta, unicode, isup, key) self.nbox.key:receiveKey(sym, ctrl, shift, alt, meta, unicode, isup, key) end

	-- precise click
	self._current_button = "none"
	self.mouse:allowDownEvent(true)
	local precise_zone = self.mouse:registerZone(track_x + left_w, track_y, math.max(1, self.size - left_w - right_w), track_h, function(button, x, y, xrel, yrel, bx, by, event)
		if 
			((event == "button" or event == "button-down") and button == "left") or
			(event == "motion" and self._current_button == "left")
		then
			x = x - track_x - left_w
			local full = self.size - left_w - right_w
			local point = util.bound(x, 0, full)
			local delta = self.max - self.min
			if full > 0 then
				local value = point / full * delta
				value = math.floor((value / self.step) + 0.5) * self.step
				updateNboxDelta(value + self.min - self.value)
			end
		end
		if event == "button-down" then self._current_button = button
		elseif event == "button" then self._current_button = "none" end
	end, {button=true, move=true}, "precise")
	if precise_zone then
		precise_zone.widget = self
		precise_zone.touch_cancel = function() self:onTouchCancel() end
	end
	-- the box
	local box_zone = self.mouse:registerZone(track_x + left_w, track_y, math.max(1, self.size - left_w - right_w), track_h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button-down" then self._current_button = button
		elseif event == "button" then self._current_button = "none" end
		if not self.range or x < self.range[1] or x > self.range[2] then return false end
		local dy = y
		if self._is_mobile then
			local ny = self.nbox.mouse.delegate_offset_y or 0
			dy = util.bound(y, ny, ny + math.max(0, (self.nbox.h or 1) - 1))
		end
		self.nbox.mouse:delegate(button, x, dy, xrel, yrel, bx, by, event)
	end, nil, "box")
	if box_zone then
		box_zone.widget = self
		box_zone.touch_cancel = function() self:onTouchCancel() end
	end
	self.nbox.mouse.delegate_offset_y = track_y + (track_h - self.nbox.h) / 2
	-- wheeeeeeee
	local wheelTable = {wheelup = 1 * self.step, wheeldown = -1 * self.step}
	self.mouse:registerZone(track_x, track_y, self.size, track_h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button-down" then return false end
		if event ~= "button" or not wheelTable[button] then return false end
		updateNboxDelta(wheelTable[button])
	end, {button=true})
	-- clicking on arrows (or mobile >=44dp - / + step buttons)
	local fine_step = (self.step and self.step > 0 and self.step < 1) and self.step or 1
	local stepTable = self._is_mobile and {left = fine_step, right = fine_step} or {left = self.step, right = 1}
	local left_zone = self.mouse:registerZone(track_x, track_y, left_w, track_h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button-down" then return false end
		if event ~= "button" or not stepTable[button] then return false end
		updateNboxDelta(-stepTable[button])
	end, {button=true}, "left")
	local right_zone = self.mouse:registerZone(track_x + self.size - right_w, track_y, right_w, track_h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button-down" then return false end
		if event ~= "button" or not stepTable[button] then return false end
		updateNboxDelta(stepTable[button])
	end, {button=true}, "right")
	if left_zone then left_zone.widget = self end
	if right_zone then right_zone.widget = self end

	self:onChange()
end

function _M:onTouchCancel()
	self._current_button = "none"
	if self.mouse and self.mouse.status then
		self.mouse.status["left"] = false
	end
end

function _M:on_focus(v)
	game:onTickEnd(function() self.key:unicodeInput(v) end)
	self.nbox:setFocus(v)
	self:onChange()
end

function _M:on_dialog_cleanup()
	-- Dialog cleans up top-level widgets only. Accepting with Enter can
	-- leave the nested number box owning the browser's text input.
	if core and core.browser and self.nbox then self.nbox:on_dialog_cleanup() end
end

function _M:onChange()
	self.value = util.bound(self.nbox.number, self.min, self.max)
	if self.on_change then self.on_change(self.value) end

	local track_x = self._track_x or self.title_w
	local track_y = self._track_y or 0
	local track_h = self._track_h or self.h
	local left_w = self._left_w or self.left.w
	local right_w = self._right_w or self.right.w
	local halfw = self.nbox.w / 2
	local delta = self.max - self.min
	local shift = self.value - self.min
	local prop = delta > 0 and shift / delta or 0.5
	local xmin, xmax = left_w + halfw, math.max(left_w + halfw, self.size - right_w - halfw)
	local nbx = xmin + (xmax - xmin) * prop
	self.range = {track_x + nbx - halfw, track_x + nbx + halfw}
	local offsety = track_y + (track_h - self.nbox.h) / 2

	self.nbox.mouse.delegate_offset_x = self.range[1]
	self.nbox.mouse.delegate_offset_y = offsety
	if self._is_mobile then
		self.mouse:updateZone("box", self.range[1], track_y, self.range[2] - self.range[1], track_h)
	else
		self.mouse:updateZone("box", self.range[1], offsety, self.range[2] - self.range[1], self.h - 2 * offsety)
	end
end

function _M:display(x, y, nb_keyframes)
	self:displayTitle(x, y, nb_keyframes)
	local track_x = self._track_x or self.title_w
	local track_y = self._track_y or 0
	local track_h = self._track_h or self.h
	local left_w = self._left_w or self.left.w
	local right_w = self._right_w or self.right.w
	if self._is_mobile then
		local bx_l = x + track_x
		local bx_r = x + track_x + self.size - right_w
		local by = y + track_y
		if self._mobile_step_frame then
			self:drawFrame(self._mobile_step_frame, bx_l + 2, by + 2)
			self:drawFrame(self._mobile_step_frame, bx_r + 2, by + 2)
		end
		if self._mobile_minus_tex then
			self:textureToScreen(self._mobile_minus_tex, bx_l + math.floor((left_w - self._mobile_minus_tex.w) / 2), by + math.floor((track_h - self._mobile_minus_tex.h) / 2))
		end
		if self._mobile_plus_tex then
			self:textureToScreen(self._mobile_plus_tex, bx_r + math.floor((right_w - self._mobile_plus_tex.w) / 2), by + math.floor((track_h - self._mobile_plus_tex.h) / 2))
		end
		local mid_w = math.max(0, self.size - left_w - right_w)
		if mid_w > 0 then
			self.middle.t:toScreenFull(bx_l + left_w, by + math.floor((track_h - self.middle.h) / 2), mid_w, self.middle.h, self.middle.tw, self.middle.th)
		end
		self.nbox:display(x + self.range[1], by + (track_h - self.nbox.h) / 2, nb_keyframes)
	else
		self:textureToScreen(self.left, x + self.title_w, y + (self.h - self.left.h) / 2)
		self:textureToScreen(self.right, x + self.title_w + self.size - self.right.w, y + (self.h - self.right.h) / 2)
		self.middle.t:toScreenFull(x + self.title_w + self.left.w, y, self.size - self.left.w - self.right.w, self.middle.h, self.middle.tw, self.middle.th)
		self.nbox:display(x + self.range[1], y + (self.h - self.nbox.h) / 2, nb_keyframes)
	end
end

