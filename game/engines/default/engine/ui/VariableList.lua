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

--- A generic UI variable list
-- @classmod engine.ui.VariableList
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.list = assert(t.list, "no list list")
	self.w = assert(t.width, "no list width")
	self.max_h = t.max_height
	self.fct = t.fct
	self.select = t.select
	self.direct_draw = t.direct_draw
	self.scrollbar = t.scrollbar
	self.all_clicks = t.all_clicks
	self.min_items_shown = t.min_items_shown or 3
	self.display_prop = t.display_prop or "name"
	self.min_item_h = tonumber(t.min_item_h) or 0
	self.item_pad_y = tonumber(t.item_pad_y) or 0
	self.item_pad_x = tonumber(t.item_pad_x) or 0
	self.item_gap = tonumber(t.item_gap) or 0
	self.button_style = t.button_style and true or false
	self.click_select = t.click_select and true or false
	self.click_select_bypass = t.click_select_bypass
	self.prevclick_item = nil

	Base.init(self, t)
end

function _M:touchChoiceAt(x, y)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	-- The mouse handler accepts the full row width, including the scroll indicator.
	return self:rowAtY(y)
end

function _M:rowAtY(y)
	y = y + self.scroll
	for i, item in ipairs(self.list) do
		if y >= item.start_h and y < item.start_h + item.fh then return i, item end
	end
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.sel = 1
	self.scroll = 1
	self.max = #self.list
	self.prevclick_item = nil

	local fw, fh = self.w, self.font_h
	self.fw = fw, fh

	self.frame = self:makeFrame(nil, fw, fh)
	self.frame_sel = self:makeFrame("ui/selector-sel", fw, fh)
	self.frame_usel = self:makeFrame("ui/selector", fw, fh)

	-- Draw the list items
	local base_w = fw - self.frame_sel.b4.w - self.frame_sel.b6.w
	local eff_pad_x = self.item_pad_x
	local text_w = base_w
	if self.button_style then
		local scrollbar_reserve = 16
		if base_w - eff_pad_x * 2 - scrollbar_reserve < 32 then
			eff_pad_x = math.max(0, math.min(eff_pad_x, math.floor((base_w - 32) * 0.5)))
			text_w = math.max(1, base_w - eff_pad_x * 2)
		else
			text_w = base_w - eff_pad_x * 2 - scrollbar_reserve
		end
	elseif eff_pad_x > 0 then
		eff_pad_x = math.max(0, math.min(eff_pad_x, math.floor((base_w - 1) * 0.5)))
		text_w = math.max(1, base_w - eff_pad_x * 2)
	end
	self._effective_item_pad_x = eff_pad_x

	local sh = 0
	local minh = 0
	for i, item in ipairs(self.list) do
		local ifh = 0
		if not self.direct_draw then
			local color = item.color or {255,255,255}
			local width = text_w

			local font, fh = self.font, fh
			if item.font then
				font = item.font
				fh = font:lineSkip()
			end

			local text = font:draw(item[self.display_prop], width, color[1], color[2], color[3])
			local text_block_h = fh * #text
			local top_y
			if self.min_item_h > 0 or self.item_pad_y > 0 then
				ifh = math.max(self.min_item_h, text_block_h + self.item_pad_y * 2)
				top_y = math.max(0, math.floor((ifh - text_block_h) * 0.5))
			else
				ifh = text_block_h + self.frame_sel.b8.w / 3 * 2
				top_y = self.frame_sel.b8.w / 3
			end

			local texs = {}
			for z, tex in ipairs(text) do
				texs[z] = {t=tex._tex, tw=tex._tex_w, th = tex._tex_h, w=tex.w, h=tex.h, y = (z - 1) * fh + top_y}
			end
			item.start_h = sh
			item.fh = ifh
			item._texs = texs
		else
			ifh = self.direct_draw(item, 0, sh, true)
			item.start_h = sh
			item.fh = ifh
		end

		sh = sh + ifh
		if i <= self.min_items_shown then minh = item.start_h + item.fh end
		if i < #self.list and self.item_gap > 0 then
			sh = sh + self.item_gap
		end
	end
	self._total_h = sh
	self.h = math.max(minh, math.min(self.max_h or 1000000, sh))
	if sh > self.h then self.scrollbar = true end

	self.scroll_inertia = 0
	self.scroll = 0
	local sb_max = (util and util.isMobileUI and util.isMobileUI()) and math.max(0, sh - self.h) or sh
	if self.scrollbar then self.scrollbar = Slider.new{size=self.h, max=sb_max, ui=self.ui} end

	local zone = self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		self.last_input_was_keyboard = false

		if event == "button" and button == "wheelup" then
			self.prevclick_item = nil
			if self.scrollbar then self.scroll_inertia = math.min(self.scroll_inertia, 0) - 5 end
			if self.click_select then return end
		elseif event == "button" and button == "wheeldown" then
			self.prevclick_item = nil
			if self.scrollbar then self.scroll_inertia = math.max(self.scroll_inertia, 0) + 5 end
			if self.click_select then return end
		end

		if self.click_select then
			if button == "drag-end" or (event == "motion" and button == "left") then
				self.prevclick_item = nil
				return
			end
			if not ((self.all_clicks or button == "left") and event == "button") then
				return
			end
			local hit_i, hit_item = self:rowAtY(by)
			if not hit_item then
				self.prevclick_item = nil
				return
			end
			local bypass = (type(self.click_select_bypass) == "function") and (self.click_select_bypass(hit_item, hit_i) == true)
			if bypass then
				if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
				self.sel = hit_i
				self.prevclick_item = nil
				self:onSelect()
				self:onUse(button, event)
			elseif self.sel == hit_i and self.prevclick_item ~= nil and self.prevclick_item == hit_item then
				self.prevclick_item = nil
				self:onUse(button, event)
			else
				if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
				self.sel = hit_i
				self.prevclick_item = hit_item
				self.scroll_inertia = 0
				self:onSelect()
			end
			return
		end

		local hit = self:rowAtY(by)
		if hit then
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = hit
			self:onSelect()
			if (self.all_clicks or button == "left") and event == "button" then self:onUse(button, event) end
		end
	end)
	if zone and util and util.isMobileUI and util.isMobileUI() then
		zone.choice_list = self
		zone.touch_scroll = function(dy, dx) self:touchScroll(dy, dx) end
	end

	-- Add UI controls
	self.key:addBinds{
		ACCEPT = function() self:onUse("left", "key") end,
		MOVE_UP = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.prevclick_item = nil
			self.sel = util.boundWrap(self.sel - 1, 1, self.max) self:onSelect()
		end,
		MOVE_DOWN = function()
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.prevclick_item = nil
			self.sel = util.boundWrap(self.sel + 1, 1, self.max) self:onSelect()
		end,
	}
end

function _M:setList(list)
	self.prevclick_item = nil
	self.list = list
	self:generate()
end

function _M:onUse(button, event)
	local item = self.list[self.sel]
	if not item then return end
	self:sound("button")
	if item.fct then item:fct(button, event)
	else self.fct(item, self.sel, button, event) end
end

function _M:onSelect()
	local item = self.list[self.sel]
	if not item then return end

	if self.scrollbar then
		local top = item.start_h or 0
		local bot = top + (item.fh or 0)
		if top < self.scrollbar.pos then
			self.scrollbar.pos = util.minBound(top, 0, self.scrollbar.max)
		elseif bot > self.scrollbar.pos + self.h then
			self.scrollbar.pos = util.minBound(bot - self.h, 0, self.scrollbar.max)
		end
		self.scroll = self.scrollbar.pos
	end

	if rawget(self, "select") then self.select(item, self.sel) end
end

function _M:touchScroll(dy, dx)
	if (dy and dy ~= 0) or (dx and dx ~= 0) then
		self.prevclick_item = nil
	end
	if not dy or dy == 0 or not self.scrollbar then return end
	local max_pos = math.max(0, (self._total_h or self.scrollbar.max or 0) - (self.h or 0))
	if max_pos <= 0 then return end
	self.scroll_inertia = 0
	local cur = self.scrollbar.pos or self.scroll or 0
	local next_pos = util.bound(cur - dy, 0, max_pos)
	self.scrollbar.pos = next_pos
	self.scroll = next_pos
end

function _M:display(x, y, nb_keyframes, screen_x, screen_y)
	local by = y
	local display_y = 0
	core.display.glScissor(true, screen_x, screen_y, self.w, self.h)

	if self.scrollbar then
		local tmp_pos = self.scrollbar.pos
		self.scrollbar.pos = util.minBound(self.scrollbar.pos + self.scroll_inertia, 0, self.scrollbar.max)
		if self.scrollbar.pos ~= tmp_pos then
			self.prevclick_item = nil
		end
		if self.scroll_inertia > 0 then self.scroll_inertia = math.max(self.scroll_inertia - 1, 0)
		elseif self.scroll_inertia < 0 then self.scroll_inertia = math.min(self.scroll_inertia + 1, 0)
		end
		if self.scrollbar.pos == 0 or self.scrollbar.pos == self.scrollbar.max then self.scroll_inertia = 0 end

		y = y + (self.scrollbar and -self.scrollbar.pos or 0)
		self.scroll = self.scrollbar.pos
	end

	local dq = (self.button_style and type(core) == "table" and core.display and core.display.drawQuad) or nil
	local draw_w = (self.scrollbar and self.scrollbar.w) and math.max(20, self.w - self.scrollbar.w - 2) or self.w
	local text_x = x + self.frame_sel.b4.w + (self._effective_item_pad_x or self.item_pad_x)

	local function drawButtonBox(bx, by_item, bw, bh, fr, fg, fb, fa, br, bg, bb, ba, ar, ag, ab, aa)
		dq(bx, by_item, bw, bh, fr, fg, fb, fa)
		dq(bx, by_item, bw, 1, br, bg, bb, ba)
		dq(bx, by_item + bh - 1, bw, 1, br, bg, bb, ba)
		dq(bx, by_item, 1, bh, br, bg, bb, ba)
		dq(bx + bw - 1, by_item, 1, bh, br, bg, bb, ba)
		if bw > 4 and bh > 2 then
			dq(bx + 1, by_item + 1, 3, bh - 2, ar, ag, ab, aa)
		end
	end

	for i = 1, self.max do
		local item = self.list[i]
		if not item then break end

		self.frame.h = item.fh
		self.frame_sel.h = item.fh
		self.frame_usel.h = item.fh

		if self.button_style and dq then
			if self.sel == i then
				if self.focused then
					drawButtonBox(x, y, draw_w, item.fh, 44, 62, 88, 235, 235, 195, 95, 240, 245, 205, 100, 245)
				else
					drawButtonBox(x, y, draw_w, item.fh, 34, 48, 68, 225, 175, 155, 105, 220, 185, 165, 110, 220)
				end
			else
				drawButtonBox(x, y, draw_w, item.fh, 22, 30, 44, 215, 100, 125, 160, 200, 110, 145, 195, 165)
				if item.focus_decay then
					local decay = math.max(0, math.min(1, item.focus_decay / (self.focus_decay_max_d or 1)))
					if self.focused then
						drawButtonBox(x, y, draw_w, item.fh, 44, 62, 88, math.floor(140 * decay), 235, 195, 95, math.floor(200 * decay), 245, 205, 100, math.floor(210 * decay))
					else
						drawButtonBox(x, y, draw_w, item.fh, 34, 48, 68, math.floor(120 * decay), 175, 155, 105, math.floor(170 * decay), 185, 165, 110, math.floor(180 * decay))
					end
					item.focus_decay = item.focus_decay - nb_keyframes
					if item.focus_decay <= 0 then item.focus_decay = nil end
				end
			end
		else
			if self.sel == i then
				if self.focused then self:drawFrame(self.frame_sel, x, y)
				else self:drawFrame(self.frame_usel, x, y) end
			else
				self:drawFrame(self.frame, x, y)
				if item.focus_decay then
					if self.focused then self:drawFrame(self.frame_sel, x, y, 1, 1, 1, item.focus_decay / self.focus_decay_max_d)
					else self:drawFrame(self.frame_usel, x, y, 1, 1, 1, item.focus_decay / self.focus_decay_max_d) end
					item.focus_decay = item.focus_decay - nb_keyframes
					if item.focus_decay <= 0 then item.focus_decay = nil end
				end
			end
		end
		if not self.direct_draw then
			for z, tex in pairs(item._texs) do
				if self.text_shadow then self:textureToScreen(tex, text_x + 1, y + 1 + tex.y, 0, 0, 0, self.text_shadow) end
				self:textureToScreen(tex, text_x, y + tex.y)
			end
		else
			self.direct_draw(item, text_x, y)
		end
		item.last_display_x = screen_x
		item.last_display_y = screen_y + display_y
		local step_h = item.fh + self.item_gap
		y = y + step_h
		display_y = display_y + step_h
	end

	core.display.glScissor(false)

	if (self.focused or (util.isMobileUI() and (self._total_h or 0) > (self.h or 0))) and self.scrollbar then
		self.scrollbar:display(x + self.w - self.scrollbar.w, by)

		self.last_scroll = self.scrollbar.pos
	end
end
