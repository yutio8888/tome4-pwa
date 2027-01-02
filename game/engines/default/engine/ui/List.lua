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
local Slider = require "engine.ui.Slider"

--- A generic UI list
-- @classmod engine.ui.List
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.list = assert(t.list, "no list list")
	self.w = assert(t.width, "no list width")
	self.h = t.height
	self.nb_items = t.nb_items
	assert(self.h or self.nb_items, "no list height/nb_items")
	self.fct = t.fct
	self.on_select = t.select
	self.on_drag = t.on_drag
	self.display_prop = t.display_prop or "name"
	self.scrollbar = t.scrollbar
	self.all_clicks = t.all_clicks
	self.mobile_preview_select = t.mobile_preview_select == true
	self.item_height = t.item_height

	Base.init(self, t)
end

function _M:mobileRowHeight()
	local min_dp = (util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36
	return math.max(self.item_height or 0, self.font_h + 8, math.floor(util.dp(min_dp)))
end

-- The unpainted tail must not intercept controls layered underneath.
function _M:mobileHitTest(x, y, event)
	if self:_hasMobileListScroll() and x >= self.w - self.scrollbar.w then return true end
	local row = math.floor(y / self.fh)
	if row >= 0 and row < self.max_display and self.list[self.scroll + row] then return true end
	if event == "button" then self.prevclick, self.prevclick_item = nil, nil end
	return false
end

function _M:touchChoiceAt(x, y)
	if x < 0 or x >= self.w or y < 0 or y >= self.h or not self:mobileHitTest(x, y) then return end
	if self:_hasMobileListScroll() and x >= self.w - self.scrollbar.w then return end
	local i = self.scroll + math.floor(y / self.fh)
	return i, self.list[i]
end

-- Regeneration during layout must not notify the owner or change selection.
function _M:resizeMobile(w, h, scrollbar)
	if self.w == w and self.h == h and self.fh == self:mobileRowHeight()
		and (not not self.scrollbar) == (not not scrollbar) then return end
	local sel, scroll, on_select = self.sel, self.scroll, self.on_select
	self.w, self.h, self.scrollbar, self.on_select = w, h, scrollbar, nil
	self:generate()
	self.on_select, self.sel = on_select, sel
	self.scroll = math.min(scroll, math.max(1, self.max - self.max_display + 1))
	self._touch_scroll_acc = 0
	if self.scrollbar then self.scrollbar.pos = self.scroll - 1 end
end

function _M:setList(list)
	self.list = list
	self:generate()
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.sel = 1
	self.scroll = 1
	self.max = #self.list

	local fw, fh = self.w, self.item_height or (self.font_h + 6)
	if util.isMobileUI() then fh = self:mobileRowHeight() end
	self.fw, self.fh = fw, fh

	self.frame = self:makeFrame(nil, fw, fh)
	self.frame_sel = self:makeFrame("ui/selector-sel", fw, fh)
	self.frame_usel = self:makeFrame("ui/selector", fw, fh)

	if not self.h then self.h = self.nb_items * fh end

	self.max_display = math.min(self.max, math.floor(self.h / fh))
	if util.isMobileUI() and self.max > 0 then
		self.max_display = math.max(1, self.max_display)
		-- A scrolling viewport ends at the last complete row.
		if self.scrollbar and self.max > self.max_display then
			self.h = math.min(self.h, self.max_display * fh)
		end
	end

	-- Draw the scrollbar
	if self.scrollbar then
		local sb_max = util.isMobileUI() and math.max(1, self.max - self.max_display) or (self.max - 1)
		self.scrollbar = Slider.new{size=util.isMobileUI() and math.max(1, self.h) or (self.h - fh), max=sb_max}
	end

	-- Draw the list items
	for i, item in ipairs(self.list) do
		self:drawItem(item)
	end

	-- Add UI controls
	local zone = self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		if button == "wheelup" and event == "button" then self.scroll = util.bound(self.scroll - 1, 1, self.max - self.max_display + 1)
		elseif button == "wheeldown" and event == "button" then self.scroll = util.bound(self.scroll + 1, 1, self.max - self.max_display + 1) end

		local hit = self.scroll + math.floor(by / self.fh)
		local mobile = util.isMobileUI()
		if mobile and ((self:_hasMobileListScroll() and bx >= self.w - self.scrollbar.w)
			or hit < self.scroll or hit >= self.scroll + self.max_display or not self.list[hit]) then
			self.prevclick, self.prevclick_item = nil, nil
			return
		end
		if mobile and self.mobile_preview_select == true then
			if event == "motion" and self.prevclick and self.prevclick ~= hit then
				local touch = package.loaded["engine.TouchManager"]
				if not (touch and touch:isSynthesizing()) then
					self.prevclick, self.prevclick_item = nil, nil
				end
			end
			-- TouchManager also synthesizes motion before the click.
			if event ~= "button" or button ~= "left" then return end
			if self.sel == hit and self.prevclick == hit and self.prevclick_item == self.list[hit] then
				self:onUse(button)
				return
			end
			self.prevclick, self.prevclick_item = hit, self.list[hit]
			self.sel = hit
			self:onSelect(true)
			return
		end
		if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
		self.sel = util.bound(hit, 1, self.max)
		if (self.all_clicks or button == "left") and event == "button" then self:onUse(button) end
		if event == "motion" and button == "left" and self.on_drag then self.on_drag(self.list[self.sel], self.sel) end
		self:onSelect()
	end)
	if zone then
		zone.widget = self
		zone.touch_scroll = function(dy) self:touchScroll(dy) end
	end
	self.key:addBinds{
		ACCEPT = function() self:onUse() end,
		MOVE_UP = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.boundWrap(self.sel - 1, 1, self.max) self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		MOVE_DOWN = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.boundWrap(self.sel + 1, 1, self.max) self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
	}
	self.key:addCommands{
		[{"_UP","ctrl"}] = function() self.key:triggerVirtual("MOVE_UP") end,
		[{"_DOWN","ctrl"}] = function() self.key:triggerVirtual("MOVE_DOWN") end,
		_HOME = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = 1
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_END = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = self.max
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_PAGEUP = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.bound(self.sel - self.max_display, 1, self.max)
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_PAGEDOWN = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.bound(self.sel + self.max_display, 1, self.max)
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
	}
	self:onSelect()
end

function _M:drawItem(item)
	local color = item.color or {255,255,255}
	local text = item[self.display_prop]

	item._tex = self:drawFontLine(self.font, text, self.fw, color[1], color[2], color[3])
	if util.isMobileUI() then item._tex.dark_ink = Base._listDarkInk(color, text) end
end

function _M:select(i)
	if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
	self.sel = util.bound(i, 1, #self.list)
	self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
	self:onSelect()
end

function _M:onSelect(from_tap)
	if not from_tap then self.prevclick, self.prevclick_item = nil, nil end
	local item = self.list[self.sel]
	if not item then return end

	if rawget(self, "on_select") then self.on_select(item, self.sel) end
end

function _M:onUse(...)
	self.prevclick, self.prevclick_item = nil, nil
	local item = self.list[self.sel]
	if not item then return end
	self:sound("button")
	if item.fct then item:fct(item, self.sel, ...)
	else self.fct(item, self.sel, ...) end
end

function _M:touchScroll(dy)
	self.prevclick, self.prevclick_item = nil, nil
	if not dy or dy == 0 then return end
	local fh = self.fh or 1
	local max_scroll = math.max(1, (self.max or #self.list) - (self.max_display or 1) + 1)
	if max_scroll <= 1 then
		if util.isMobileUI() then self._touch_scroll_acc = 0 end
		return
	end
	self._touch_scroll_acc = (self._touch_scroll_acc or 0) - dy
	local delta = 0
	if self._touch_scroll_acc >= fh then
		delta = math.floor(self._touch_scroll_acc / fh)
	elseif self._touch_scroll_acc <= -fh then
		delta = math.ceil(self._touch_scroll_acc / fh)
	end
	if delta ~= 0 then
		self._touch_scroll_acc = self._touch_scroll_acc - delta * fh
		self.scroll = util.bound((self.scroll or 1) + delta, 1, max_scroll)
		if self.scrollbar then
			self.scrollbar.pos = self.scroll - 1
		end
	end
	-- Discard only the unused motion pointing out of the list.
	if util.isMobileUI() and ((self.scroll <= 1 and self._touch_scroll_acc < 0)
		or (self.scroll >= max_scroll and self._touch_scroll_acc > 0)) then
		self._touch_scroll_acc = 0
	end
end

function _M:display(x, y, nb_keyframes)
	local mobile = util.isMobileUI()
	local height = math.min(self.h, self.fh)
	local bx, by = x, y

	local max = math.min(self.scroll + self.max_display - 1, self.max)
	local cy = (self.fh - self.font_h) / 2
	for i = self.scroll, max do
		local item = self.list[i]
		if not item then break end
		local selected = self.sel == i
		-- An owner can keep a keyboard cursor without previewing that row.
		-- Discard its fade too, so it cannot reappear after the next input.
		if (selected or item.focus_decay) and self.canDrawSelection and not self:canDrawSelection(i) then
			selected = false
			if item.focus_decay then item.focus_decay = nil end
		end
		if not selected then self:drawFrame(self.frame, x, y) end
		if selected or item.focus_decay then
			local decay = not selected and item.focus_decay
			if not mobile or not self:_drawListSelection(x, y, self.w, height, item._tex.dark_ink, decay, true, true) then
				local frame = self.focused and self.frame_sel or self.frame_usel
				if decay then self:drawFrame(frame, x, y, 1, 1, 1, decay / self.focus_decay_max_d)
				else self:drawFrame(frame, x, y) end
			end
			if decay then
				item.focus_decay = decay - nb_keyframes
				if item.focus_decay <= 0 then item.focus_decay = nil end
			end
		end
		if self.text_shadow then self:textureToScreen(item._tex, x + 1 + self.frame_sel.b4.w, y + 1 + cy, 0, 0, 0, self.text_shadow) end
		self:textureToScreen(item._tex, x + self.frame_sel.b4.w, y + cy, 1, 1, 1, 1)
		y = y + self.fh
	end

	if mobile then
		self:_drawMobileListScroll(bx, by)
	elseif self.focused and self.scrollbar then
		self.scrollbar.pos = self.sel - 1
		self.scrollbar:display(bx + self.w - self.scrollbar.w, by, by + self.fh)
	end
end
