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
local Base = require "engine.ui.Base"
local Focusable = require "engine.ui.Focusable"
local List = require "engine.ui.List"
local Dialog = require "engine.ui.Dialog"

--- A generic UI list dropdown box
-- @classmod engine.ui.Dropdown
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.text = t.text or ""
	self.w = assert(t.width, "no dropdown width")
	self.fct = assert(t.fct, "no dropdown fct")
	self.list = assert(t.list, "no dropdown list")
	self.nb_items = assert(t.nb_items, "no dropdown nb_items")
	if util.isMobileUI() and self.nb_items < #self.list then self._mobileRowLimit = self.nb_items end
	self.on_select = t.on_select
	self.display_prop = t.display_prop or "name"
	self.scrollbar = t.scrollbar

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.mouse:allowDownEvent(true)
	self.key:reset()

	-- Draw UI
	if util.isMobileUI() then
		self.h = math.max(self.font_h + 10, math.floor(util.dp(34)))
	else
		self.h = self.font_h + 6
	end
	self.height = self.h

	self.frame = self:makeFrame("ui/textbox", self.w, self.h)
	self.frame_sel = self:makeFrame("ui/textbox-sel", self.w, self.h)

	-- Add UI controls
	self._btn_down = false
	self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button-down" and button == "left" then
			self._btn_down = true
		elseif event == "button" and button == "left" then
			local was_down = self._btn_down
			self._btn_down = false
			if was_down then self:showSelect() end
		elseif event == "out" then
			self._btn_down = false
		end
	end, nil, nil, true)
	self.key:addBind("ACCEPT", function() self:showSelect() end)
end

function _M:on_focus_change(status)
	if not status then self._btn_down = false end
end

local function fitMobilePopup(self, reveal)
	local list, popup = self.c_list, self.popup
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	local height = safe and safe.h and safe.h > 0 and safe.h or game.h
	-- Match Dialog:resize with EXIT bound and setupUI's untitled chrome.
	local pad_y = math.min(math.max(12, math.floor(util.dp(16))), math.floor(height * 0.06))
	local budget = math.floor(height - 2 * pad_y) - 33
	local count = #list.list
	-- Display scale can change at the same time as the safe area.
	local fh = list.mobileRowHeight and list:mobileRowHeight() or list.fh
	local sel, scroll = list.sel or 1, list.scroll or 1
	local changed = self.list ~= list.list or list.max ~= count or list.w ~= self.w or list.fh ~= fh
	reveal = reveal or (sel >= scroll and sel < scroll + (list.max_display or 1))
	list.w = self.w
	self.list = list.list
	self.nb_items = math.min(self._mobileRowLimit or count, count)
	list.nb_items = self.nb_items

	local function fit(available)
		local rows = math.max(1, math.min(self.nb_items, math.floor(available / fh)))
		if changed or list.h ~= rows * fh then
			list.h = rows * fh
			-- List:generate selects row one. Layout must not notify the owner.
			local on_select = list.on_select
			list.on_select = nil
			if list.generate then list:generate() end
			list.on_select = on_select
			changed = false
		end
		popup:setupUI(true, true)
	end
	fit(budget)
	if popup.ih and list.h > popup.ih then fit(popup.ih) end

	list.sel = util.bound(sel, 1, math.max(1, count))
	local visible = list.max_display or 1
	list.scroll = util.bound(scroll, 1, math.max(1, count - visible + 1))
	if reveal and count > visible then list.scroll = util.scroll(list.sel, list.scroll, visible) end
	if list.scrollbar then list.scrollbar.pos = list.scroll - 1 end
	list._touch_scroll_acc = 0
end

function _M:positioned(x, y, sx, sy)
	local mobile = util.isMobileUI()
	-- The parent can be repositioned while this popup is still on the dialog stack.
	if mobile and self.popup and self.popup._mobileReflow then
		self.popup.force_x, self.popup.force_y = sx, sy + self.h
		self.popup._desired_force_x, self.popup._desired_force_y = sx, sy + self.h
		self.popup:_mobileReflow()
		return
	end
	local use_scrollbar = self.scrollbar or mobile
	local list_opts = {width=self.w, list=self.list, select=self.on_select, display_prop=self.display_prop, scrollbar=use_scrollbar, nb_items=self.nb_items, fct=function()
		game:unregisterDialog(self.popup)
		self:sound("button")
		self.fct(self.c_list.list[self.c_list.sel])
	end}
	self.c_list = List.new(list_opts)
	local dui = "simple"
	if self.ui_conf[self.ui] and self.ui_conf[self.ui].dropdown_ui then dui = self.ui_conf[self.ui].dropdown_ui end
	self.popup = Dialog.new(nil, self.w, self.c_list.h, sx, sy + self.h, nil, nil, false, dui)
	-- Both stock popup skins have opaque center tiles. Keep the frame
	-- opaque through setupUI/reflow, including dark's darksimple override.
	if mobile and (dui == "simple" or dui == "darksimple") then
		self.popup.frame.a = 1
	elseif dui == "simple" then
		self.popup.frame.a = 0.7
	end
	self.popup:loadUI{{left=0, top=0, ui=self.c_list}}
	if not mobile then self.popup:setupUI(true, true) end
	self.popup.key:addBind("EXIT", function()
		game:unregisterDialog(self.popup)
		self.c_list.sel = self.previous
		self:sound("button")
		self.fct(self.c_list.list[self.c_list.sel])
	end)
	if mobile then
		self.popup._mobileReflow = function()
			fitMobilePopup(self, false)
			return true
		end
		fitMobilePopup(self, true)
	end
end

function _M:showSelect()
	if util.isMobileUI() then fitMobilePopup(self, true) end
	self.previous = self.c_list.sel
	game:registerDialog(self.popup)
end

local function drawMobileArrow(self, item, x, y)
	local quad = core and core.display and core.display.drawQuad
	if type(quad) ~= "function" then return end
	local height = math.max(5, math.floor(self.h / 7))
	local gap = height
	local right = self.w - self.frame_sel.b6.w - gap
	local left = right - (2 * height - 1)
	local available = left - gap - self.frame_sel.b4.w
	if available <= 0 then return end

	-- Native line textures include transparent padding up to the list width.
	-- Cache the label width with the texture so List:drawItem invalidates it.
	local tex = item._tex
	if not tex.dropdown_width then
		local label = item[self.display_prop]
		if type(label) ~= "string" then return end
		tex.dropdown_width = self.c_list.font:size(label) or math.huge
	end
	if tex.dropdown_width > available then return end
	local top = math.floor((self.h - height) / 2)
	for i = 0, height - 1 do
		quad(x + left + i, y + top + i, right - left - 2 * i, 1, 200, 220, 228, 255)
	end
end

function _M:display(x, y, nb_keyframes)
	if self.focused then
		self:drawFrame(self.frame_sel, x, y)
	else
		self:drawFrame(self.frame, x, y)
		if self.focus_decay then
			self:drawFrame(self.frame_sel, x, y, 1, 1, 1, self.focus_decay / self.focus_decay_max_d)
			self.focus_decay = self.focus_decay - nb_keyframes
			if self.focus_decay <= 0 then self.focus_decay = nil end
		end
	end

	local item = self.c_list.list[self.c_list.sel]
	if item and item._tex then
		local mobile = util.isMobileUI()
		local cy = mobile and math.floor((self.h - item._tex.h) / 2) or ((self.c_list.fh - self.c_list.font_h) / 2)
		if self.text_shadow then self:textureToScreen(item._tex, x + 1 + self.frame_sel.b4.w, y + 1 + cy, 0, 0, 0, self.text_shadow) end
		self:textureToScreen(item._tex, x + self.frame_sel.b4.w, y + cy, 1, 1, 1, 1)
		if mobile then drawMobileArrow(self, item, x, y) end
	end
end
