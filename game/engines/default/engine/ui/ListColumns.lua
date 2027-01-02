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

--- A generic UI multi columns list
-- @classmod engine.ui.ListColumns
module(..., package.seeall, class.inherit(Base, Focusable))

-- Mobile high-contrast selection colors (WCAG AA >= 4.5:1 across all ToME4 item quality colors,
-- including #8d55ff greater-ego purple, #0080FF blue, #FF4000 red, #00FF90 green, gold, white,
-- both standalone and alpha-composited over #404040 UI backings).
MOBILE_SEL_BG = { r = 4, g = 8, b = 16, a = 255 }
MOBILE_SEL_BORDER = { r = 80, g = 200, b = 245, a = 245 }
MOBILE_USEL_BG = { r = 5, g = 9, b = 18, a = 252 }
MOBILE_USEL_BORDER = { r = 90, g = 135, b = 170, a = 195 }

function _M:init(t)
	self.list = assert(t.list, "no list entires")
	self.columns = assert(t.columns, "no list columns")
	self.w = assert(t.width, "no list width")
	assert(t.height or t.nb_items, "no list height/nb_items")
	self.nb_rows = t.nb_items
	self.font = t.font or self.font
	self.hide_columns = t.hide_columns or false
	self.row_height = t.item_height or (self.font_h + 6)
	if util.isMobileUI() then
		local min_dp = t.mobile_min_row_dp
		if min_dp == nil then
			min_dp = (util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36
		end
		if min_dp and min_dp > 0 then
			self.row_height = math.max(self.row_height, self.font_h + 8, math.floor(util.dp(min_dp)))
		end
	end
	self.h = t.height or self.row_height * ( (self.nb_rows or 0) + (self.hide_columns and 0 or 1) )
	self.sortable = t.sortable
	self.scrollbar = t.scrollbar
	self.fct = t.fct
	self.on_select = t.select
	--self.on_focus_change = t.on_focus_change
	self.on_drag = t.on_drag
	self.on_drag_end = t.on_drag_end
	self.all_clicks = t.all_clicks
	self.floating_headers = t.floating_headers or true
	self.dest_area = t.dest_area and t.dest_area or { w = self.w, h = self.h }
	self.text_shadow = t.text_shadow or self.text_shadow
	self.click_select = t.click_select or false
	-- Opt in to motion previews. Shared detail panes can report whether this
	-- row is still current after another list or tab took over the preview.
	self.mobile_preview = t.mobile_preview
	self.only_display = t.only_display or false
	if t.select_delay then self:setSelectDelay(t.select_delay) end

	self.max_h = 0
	self.max_h_columns = 0
	self.prevrow = 0
	self.prev_sel = 0
	self.prevclick = 0
	self.last_input_was_keyboard = false
	self.scroll_inertia = 0

	self.mouse_pos = { x = 0, y = 0 }

	if self.scrollbar then self.scrollbar = Slider.new{size=self.h, max=1} end

	self:setColumns(t.columns)

	Base.init(self, t)
end

function _M:generate()
	-- Create the scrollbar
	if self.scrollbar then self.scrollbar.h = self.h - (self.hide_columns and 0 or self.max_h_columns) end

	self.sel = 1
	self:selectColumn(1, true)

	-- Init rows
	for i=1, #self.list do
		local row = self.list[i]
		self:generateRow(row)
		self.max_h = self.max_h + row.h
	end
	if self.scrollbar then
		self.scrollbar.max = math.max(0, self.max_h - self.h)
		self.scrollbar.pos = 0
	end

	self:setupInput()
	self:onSelect()
end

-- Sorting can replace the item at the same index. Mobile two-tap lists
-- suppress display-time callbacks, so refresh the preview from the actual row.
local function syncMobilePreview(self)
	if not self.click_select or not util.isMobileUI() then return false end
	self.prevclick, self.prevclick_item = nil, nil
	self.prev_sel = self.sel
	self:onSelect()
	return true
end

function _M:setupInput()
	self.prev_sel = 0
	self.mouse_pos = { x = 0, y = 0 }

	self.mouse:reset()
	self.key:reset()
	local colx = 0

	if not self.hide_columns then
		for i=1, #self.columns do
			local col = self.columns[i]
			local on_left = function(button, x, y, xrel, yrel, bx, by, event)
				if button == "left" and event == "button" then self:selectColumn(i) end
			end
			self.mouse:registerZone(colx, 0, col.width, self.row_height, on_left, nil, ("column header%d"):format(i))
			colx = colx + col.width
		end
	end

	local on_mouse = function(button, x, y, xrel, yrel, bx, by, event)
		if self._selecting then return end
		self.last_input_was_keyboard = false
		self._touch_scrolling = false
		if button == "wheelup" and event == "button" then self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.min(self.scroll_inertia, 0) - 5 end
		elseif button == "wheeldown" and event == "button" then self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.max(self.scroll_inertia, 0) + 5 end
		end
		if button == "middle" and self.scrollbar then
			if not self.scroll_drag then
				self.scroll_drag = true
				self.scroll_drag_x_start = x
				self.scroll_drag_y_start = y
			else
				self.scrollbar.pos = util.minBound(self.scrollbar.pos + y - self.scroll_drag_y_start, 0, self.scrollbar.max)
				self.scroll_drag_x_start = x
				self.scroll_drag_y_start = y
			end
		else
			self.scroll_drag = false
		end

		if util.isMobileUI() then
			local hit = self:rowAtY(y, self._last_display_offset_y, self._last_display_local_y)
			local preview = self.click_select and self.mobile_preview
			local row = hit and self.list[hit]
			local changed = hit and (self.sel ~= hit or
				(preview and (self._preview_row ~= row or self._preview_object ~= row.object)) or
				(type(preview) == "function" and not preview(row)))
			if self.click_select and (changed or not hit or button == "wheelup" or button == "wheeldown") then
				self.prevclick, self.prevclick_item = nil, nil
			end
			if (self.all_clicks or button == "left") and event == "button" then
				if hit then
					self.sel = hit
					if self.click_select then
						local key = row.object or row
						local confirm = self.prevclick == hit and self.prevclick_item == key
						self.prevclick, self.prevclick_item = nil, nil
						self.prev_sel = hit
						-- A synthesized tap already sent motion and button-down.
						if not preview or changed then self:onSelect() end
						-- A callback may rebuild the list or redirect selection.
						if self.sel ~= hit or self.list[hit] ~= row or (row.object or row) ~= key then return end
						if confirm then
							self:onUse(button, event)
						else
							self.prevclick, self.prevclick_item = hit, key
						end
					else
						if self.prev_sel ~= self.sel then
							self.prev_sel = self.sel
							self:onSelect()
						end
						self:onUse(button, event)
					end
				end
			elseif event == "button-down" or event == "motion" then
				if changed then
					self.sel = hit
					if preview or (not self.click_select and not self.delay) then
						self.prev_sel = self.sel
						self:onSelect()
					end
				end
			end
		elseif (self.all_clicks or button == "left") and event == "button" then
			if self.click_select then
				local clicked_entry = self.list[self.sel]
				local clicked_key = clicked_entry and (clicked_entry.object or clicked_entry)
				if self.prevclick == self.sel and self.prevclick_item ~= nil and self.prevclick_item == clicked_key then
					self.prevclick = nil
					self.prevclick_item = nil
					self:onSelect()
					self:onUse(button, event)
				else
					self:onSelect()
					self.prevclick = self.sel
					self.prevclick_item = clicked_key
				end
			else
				self:onUse(button, event)
			end
		end
		if event == "motion" and button == "left" and self.on_drag then self.on_drag(self.list[self.sel], self.sel) end
		if button == "drag-end" and self.on_drag_end then self.on_drag_end(self.list[self.sel], self.sel) end
		self.mouse_pos = { x = bx, y = by }
	end

	local list_y = self.hide_columns and 0 or self.row_height
	local list_zone = self.mouse:registerZone(0, list_y, self.w, self.h - list_y, on_mouse, nil, "list area")
	if list_zone then
		list_zone.widget = self
		list_zone.touch_scroll = function(dy) self:touchScroll(dy) end
	end

	local function navigate(row, jump)
		local prev = self.sel
		self.last_input_was_keyboard = true
		self.sel = row
		if syncMobilePreview(self) then return end
		if jump then
			self:onSelect()
		elseif row ~= prev then
			self.prev_sel = prev
		end
	end

	local function page(direction)
		local header = not self.only_display and not self.hide_columns and self.floating_headers
		local scrollby = self.h - (header and self.max_h_columns or 0)
		local preview = self.click_select and util.isMobileUI() and #self.list > 0
		local rows
		if preview then
			rows = math.max(1, math.floor(scrollby / self.row_height))
			scrollby = rows * self.row_height
		end
		if self.scrollbar then
			self.scrollbar.pos = util.minBound(self.scrollbar.pos + direction * scrollby, 0, self.scrollbar.max)
		end
		if preview then
			navigate(util.minBound(self.sel + direction * rows, 1, #self.list))
		else
			self.last_input_was_keyboard = false
		end
	end

	self.key:addBinds{
		ACCEPT = function()
			if self._selecting then return end
			self.last_input_was_keyboard = true
			local row = self.list[self.sel]
			local key = row and row.object
			if syncMobilePreview(self) and (self.list[self.sel] ~= row or (row and row.object ~= key)) then return end
			self:onUse("left", "key")
		end,
		MOVE_UP = function() navigate(util.minBound(self.sel - 1, 1, #self.list)) end,
		MOVE_DOWN = function() navigate(util.minBound(self.sel + 1, 1, #self.list)) end,
	}

	self.key:addCommands{
		[{"_UP","ctrl"}] = function() self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.min(self.scroll_inertia, 0) - 5 end end,
		[{"_DOWN","ctrl"}] = function() self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.max(self.scroll_inertia, 0) + 5 end end,
		_HOME = function()
			if self.scrollbar then self.scrollbar.pos = 0 end
			navigate(1, true)
		end,
		_END = function()
			if self.scrollbar then self.scrollbar.pos = self.scrollbar.max end
			navigate(self.list and #self.list or 1, true)
		end,
		_PAGEUP = function() page(-1) end,
		_PAGEDOWN = function() page(1) end,
	}
end

function _M:generateRow(row, force)
	local max_h = 0
	row.cells = {}
	local text
	for j=1, #self.columns do
		local col = self.columns[j]
		row.cells[j] = {}

		-- if color for each column is different
		if row.color and type(row.color[1]) == "table" then
			color = row.color[j]
			row.cells[j].color = color
		else
			row.color = row.color or {255,255,255}
		end

		if col.direct_draw then
			row.cells[j].w, row.cells[j].h = col.direct_draw(row, 0, 0, col.width, self.row_height, 0, 0, 0, 0, self.dest_area) or self.row_height, self.row_height
		else
			if type(col.display_prop) == "function" then
				text = tostring(col.display_prop(row))
			else
				text = tostring(row[col.display_prop or col.sort])
			end
			-- Fit only the rendered cell. Sorting, selection and tooltips
			-- continue to use the original row, even after a resize.
			if col.fit_text then
				text = col.fit_text(text, math.floor(col.width - 2 * col.frame_sel.b4.w) - 4, self.font)
			end
			local gen = self.font:draw(text, self.font:size(text), 255, 255, 255, true)
			row.cells[j]._tex, row.cells[j]._tex_w, row.cells[j]._tex_h, row.cells[j].w, row.cells[j].h = gen[1]._tex, gen[1]._tex_w, gen[1]._tex_h, gen[1].w, gen[1].h

			if row.cells[j].w > col.width - 2 * col.frame_sel.b4.w then
				row.cells[j].display_offset = { x = 0, x_dir = 0 }
			end
		end
		if row.cells[j].h > max_h then max_h = row.cells[j].h end
	end
	row.h = self.row_height or max_h
end

function _M:drawRow(row, row_i, nb_keyframes, x, y, total_w, total_h, loffset_x, loffset_y, dest_area)
	nb_keyframes = (nb_keyframes or 0) * 0.5
	dest_area = dest_area or self.dest_area
	local column_w_offset = x
	local clip_y_start = 0
	local clip_y_end = 0
	local clip_x_start = 0
	local clip_x_end = 0
	local clip_maxy_start = 0
	local clip_maxy_end = 0
	local clip_maxx_start = 0
	local clip_maxx_end = 0
	local frame_clip_y = 0

	local one_by_white = 1/255

	local mobile_sel_drawn = false
	if not self.only_display and util and util.isMobileUI and util.isMobileUI()
		and (self.sel == row_i or row.focus_decay)
		and type(core) == "table" and core.display and core.display.drawQuad then
		local row_w = 0
		for j = 1, #self.columns do
			row_w = row_w + (self.columns[j].width or 0)
		end
		local row_h = row.h or self.row_height or 0
		local row_clip_top = math.max(0, loffset_y - total_h)
		local row_clip_bot = math.max(0, (total_h + row_h) - (loffset_y + dest_area.h))
		local vis_h = row_h - row_clip_top - row_clip_bot
		if row_w > 0 and vis_h > 0 then
			local alpha_mul = 1
			if self.sel ~= row_i and row.focus_decay and self.one_by_focus_decay then
				alpha_mul = math.max(0, math.min(1, row.focus_decay * self.one_by_focus_decay))
			end
			local bg = self.focused and MOBILE_SEL_BG or MOBILE_USEL_BG
			local bd = self.focused and MOBILE_SEL_BORDER or MOBILE_USEL_BORDER
			local bg_a = math.floor(bg.a * alpha_mul + 0.5)
			local bd_a = math.floor(bd.a * alpha_mul + 0.5)
			core.display.drawQuad(x, y, row_w, vis_h, bg.r, bg.g, bg.b, bg_a)
			if row_clip_top == 0 and vis_h >= 1 then
				core.display.drawQuad(x, y, row_w, 1, bd.r, bd.g, bd.b, bd_a)
			end
			if row_clip_bot == 0 and vis_h >= 2 then
				core.display.drawQuad(x, y + vis_h - 1, row_w, 1, bd.r, bd.g, bd.b, bd_a)
			end
			local accent_w = math.min(2, row_w)
			core.display.drawQuad(x, y, accent_w, vis_h, bd.r, bd.g, bd.b, bd_a)
			if row_w >= 3 then
				core.display.drawQuad(x + row_w - 1, y, 1, vis_h, bd.r, bd.g, bd.b, bd_a)
			end
		end
		mobile_sel_drawn = true
	end

	local tmp_total_h = total_h
	for j = 1, #self.columns do
		total_h = tmp_total_h
		col = self.columns[j]
		clip_y_start = 0
		clip_y_end = 0

		-- if we only want to display content without being able to select etc.
		if not self.only_display then
			if not mobile_sel_drawn then
				if self.sel == row_i then
					if self.focused then
						self:drawFrame(col.frame_sel, column_w_offset, y, nil, nil, nil, nil, nil, nil, 0, total_h, 0, loffset_y, dest_area)
					else
						self:drawFrame(col.frame_usel, column_w_offset, y, nil, nil, nil, nil, nil, nil, 0, total_h, 0, loffset_y, dest_area)
					end
				else
					if row.focus_decay then
						if self.focused then self:drawFrame(col.frame_sel, column_w_offset, y, 1, 1, 1, row.focus_decay * self.one_by_focus_decay, nil, nil, 0, total_h, 0, loffset_y, dest_area)
						else self:drawFrame(col.frame_usel, column_w_offset, y, 1, 1, 1, row.focus_decay * self.one_by_focus_decay, nil, nil, 0, total_h, 0, loffset_y, dest_area) end
					else
						self:drawFrame(col.frame, column_w_offset, y, nil, nil, nil, nil, nil, nil, 0, total_h, 0, loffset_y, dest_area)
					end
				end
			end

			if row.special_bg then
				local c = row.special_bg
				if type(c) == "function" then c = c(row) end
				if c then
					self:drawFrame(col.frame_special, column_w_offset, y, c.r, c.g, c.b, c.a or 1, nil, nil, 0, total_h, 0, loffset_y, dest_area)
				end
			end
			if total_h < loffset_y then
				frame_clip_y = loffset_y - total_h
			end
		end

		if clip_y_start > clip_maxy_start then clip_maxy_start = clip_y_start end

		if col.direct_draw then
			_, _, clip_x_start, clip_x_end, clip_y_start, clip_y_end = col.direct_draw(row, column_w_offset, y, col.width, self.row_height, total_w, total_h, loffset_x, loffset_y, dest_area) or 0, 0, 0, 0, 0, 0
			frame_clip_y = 0
		elseif row.cells[j]._tex then
			local center_h = ( (self.row_height and self.row_height or row.cells[j].h) - row.cells[j].h) * 0.5

			-- if it started before visible area then compute its top clip, take centering into account
			if total_h + center_h < loffset_y then
				clip_y_start = loffset_y - total_h - center_h
				frame_clip_y = center_h
			end
			-- if it ended after visible area then compute its bottom clip
			if total_h + row.cells[j].h + center_h > loffset_y + dest_area.h then
			   clip_y_end = total_h + row.cells[j].h + center_h - loffset_y - dest_area.h
			end

			-- clip clipping to avoid texture display errors
			if clip_y_start > row.cells[j].h then clip_y_start = row.cells[j].h end

			local one_by_tex_h = 1 / row.cells[j]._tex_h -- precalculate for using it to multiply instead of division
			local one_by_tex_w = 1 / row.cells[j]._tex_w

			if row.cells[j].display_offset and not self.only_display then
				if self.sel == row_i then
					-- if we are going right
					if row.cells[j].display_offset.x_dir == 0 then
						row.cells[j].display_offset.x = row.cells[j].display_offset.x + nb_keyframes
					-- if we are going left
					else
						row.cells[j].display_offset.x = row.cells[j].display_offset.x - nb_keyframes
					end

					-- if we would see too much to right then clip it and change dir
					if row.cells[j].display_offset.x >= row.cells[j].w - col.width + 2 * col.frame_sel.b4.w then
						row.cells[j].display_offset.x_dir = 1
						row.cells[j].display_offset.x = row.cells[j].w - col.width + 2 * col.frame_sel.b4.w
					-- if we would see too much to left then clip it and change dir
					elseif row.cells[j].display_offset.x <= 0 then
						row.cells[j].display_offset.x_dir = 0
						row.cells[j].display_offset.x = 0
					end
				else
					row.cells[j].display_offset.x = 0
				end
				_, _, frame_clip_y, _ = util.clipOffset(0, center_h, total_w, total_h, loffset_x, loffset_y, dest_area)
				total_h = tmp_total_h + center_h
				if self.text_shadow then util.clipTexture(row.cells[j], column_w_offset + 1 + col.frame_sel.b4.w, y + 1 + center_h - frame_clip_y, row.cells[j].w, row.cells[j].h, 0, total_h, row.cells[j].display_offset.x, loffset_y, { w = col.width - 2 * col.frame_sel.b4.w, h = dest_area.h}, 0, 0, 0, self.text_shadow) end
				util.clipTexture(row.cells[j], column_w_offset + col.frame_sel.b4.w, y + center_h - frame_clip_y, row.cells[j].w, row.cells[j].h, 0, total_h, row.cells[j].display_offset.x, loffset_y, { w = col.width - 2 * col.frame_sel.b4.w, h = dest_area.h }, row.color[1] * one_by_white, row.color[2] * one_by_white, row.color[3] * one_by_white, 1.0)
			else
				_, _, frame_clip_y, _ = util.clipOffset(0, center_h, total_w, total_h, loffset_x, loffset_y, dest_area)
				total_h = tmp_total_h + center_h
				if self.text_shadow then util.clipTexture(row.cells[j], column_w_offset + 1 + col.frame_sel.b4.w, y + 1 + center_h - frame_clip_y, row.cells[j].w, row.cells[j].h, 0, total_h, 0, loffset_y, dest_area, 0, 0, 0, self.text_shadow) end
				util.clipTexture(row.cells[j], column_w_offset + col.frame_sel.b4.w, y + center_h - frame_clip_y, row.cells[j].w, row.cells[j].h, 0, total_h, 0, loffset_y, dest_area, row.color[1] * one_by_white, row.color[2] * one_by_white, row.color[3] * one_by_white, 1.0)
			end
		end
		clip_y_start = clip_y_start + frame_clip_y
		column_w_offset = column_w_offset + col.width
		if clip_x_start > clip_maxx_start then clip_maxx_start = clip_x_start end
		if clip_x_end > clip_maxx_end then clip_maxx_end = clip_x_end end
		if clip_y_start > clip_maxy_start then clip_maxy_start = clip_y_start end
		if clip_y_end > clip_maxy_end then clip_maxy_end = clip_y_end end
	end
	return 0, 0, clip_maxy_start, clip_maxy_end
end

function _M:setColumns(columns, force)
	local w = self.w
	local col_size = #columns
	local max_h = 0

	if self.scrollbar then w = w - self.scrollbar.w end

	for i=1, col_size do
		local col = columns[i]
		if type(col.width) == "table" then
			if col.width[2] == "fixed" then
				w = w - col.width[1]
			end
		end
	end
	local colx = 0
	for i=1, col_size do
		local col = columns[i]
		if type(col.width) == "table" then
			if col.width[2] == "fixed" then
				col.width = col.width[1]
			end
		else
			col.width = w * col.width * 0.01
		end

		col.frame = self:makeFrame(nil, col.width, self.row_height)
		col.frame_special = self:makeFrame("ui/selector", col.width, self.row_height)
		col.frame_sel = self:makeFrame("ui/selector-sel", col.width, self.row_height)
		col.frame_usel = self:makeFrame("ui/selector", col.width, self.row_height)
		col.frame_col = self:makeFrame("ui/heading", col.width, self.row_height)
		col.frame_col_sel = self:makeFrame("ui/heading-sel", col.width, self.row_height)

		self.font:setStyle("bold")
		local gen = self.font:draw(col.name:toString(), col.width, 255, 255, 255)
		self.font:setStyle("normal")

		col._tex, col._tex_w, col._tex_h, col.w, col.h = gen[1]._tex, gen[1]._tex_w, gen[1]._tex_h, gen[1].w, gen[1].h
		colx = colx + col.width
		if col.h > max_h then max_h = col.h end
	end
	self.columns = columns

	self.max_h_columns = self.hide_columns and 0 or (self.row_height or max_h)
	self.max_h = self.max_h_columns

	self.sel = 1
	self:selectColumn(1, true)
end

function _M:setList(list, force)
	if list and #list > 0 and (self.list ~= list or force) then
		self.list = list
		self.sel = util.minBound(self.sel, 1, #self.list)
		if self.custom_sort and self.sortable and not self.only_display then
			self:_sortListWith(self.custom_sort, self.sort_reverse)
		else
			local oldcol = self.cur_col
			self:selectColumn(oldcol or 1, (not oldcol) and true or false, self.sort_reverse, true)
		end

		self.max_h = self.max_h_columns
		for i=1, #self.list do
			local row = self.list[i]
			if self.focus_decay_max then row.focus_decay = 0 end
			self:generateRow(row)
			self.max_h = self.max_h + row.h
		end
	else
		self.list = {}
		self.sel = 1
		self.max_h = self.max_h_columns
	end
	if self.scrollbar then
		self.scrollbar.pos = 0
		self.scrollbar.max = math.max(0, self.max_h - self.h)
	end
	self.prevrow = 0
	self.prev_sel = 0
	self._preview_row, self._preview_object = nil, nil
	self.prevclick = nil
	self.prevclick_item = nil
	-- Dispatch only after the sorted rows and scrollbar are ready.
	if self.sortable and self.list[self.sel] then syncMobilePreview(self) end
end

function _M:changeAll(columns, list)
	self:setColumns(columns)
	self:setList(list)
	self:setupInput()
end

function _M:onSelect(force)
	if self.only_display then return end

	local row = self.list[self.sel]
	-- if not found fall back
	if not row then return end
--	self.scroll_inertia = 0
	if not self.on_select then return end
	if self.mobile_preview and self.click_select and util.isMobileUI() then
		-- A preview may refresh the sorted list, which calls onSelect again.
		if self._selecting then return end
		local index, object = self.sel, row.object
		self._selecting = true
		local ok, err = pcall(self.on_select, row, index)
		self._selecting = nil
		if not ok or self.sel ~= index or self.list[index] ~= row or row.object ~= object then
			self._preview_row, self._preview_object = nil, nil
			self.prevclick, self.prevclick_item = nil, nil
			if not ok then error(err, 0) end
			return
		end
		self._preview_row, self._preview_object = row, object
	else
		self.on_select(row, self.sel)
	end
end

function _M:removeRow(row_i)
	table.remove(self.list, row_i)
end

function _M:appendList(row)
	self.list[#self.list + 1] = row
	if (not self.sortable or self.only_display) and not force then return end
	if self.custom_sort and self.sortable and not force then
		self:_sortListWith(self.custom_sort, self.sort_reverse)
		syncMobilePreview(self)
		return
	end
	local col = self.columns[self.cur_col]
	if self.sortable and not force then
		local fct = col.sort
		if type(fct) == "string" then fct = function(a, b) return a[col.sort] < b[col.sort] end end
		if self.sort_reverse and fct then local old=fct fct = function(a, b) return old(b, a) end end
		pcall(table.sort, self.list, fct)
		syncMobilePreview(self)
	end
end

function _M:_sortListWith(fct, reverse)
	if not fct or not self.list or #self.list <= 1 then return end
	local cmp = fct
	if type(cmp) == "string" then
		local prop = cmp
		cmp = function(a, b)
			local va, vb = a[prop], b[prop]
			if va == vb then return false end
			if va == nil then return false end
			if vb == nil then return true end
			return va < vb
		end
	end
	if reverse then
		local base = cmp
		cmp = function(a, b) return base(b, a) end
	end
	pcall(table.sort, self.list, cmp)
end

function _M:setSort(sort_spec, reverse)
	self.custom_sort = sort_spec
	self.sort_reverse = reverse and true or false
	self.prevclick = nil
	self.prevclick_item = nil
	if self.sortable and not self.only_display then
		if self.custom_sort then
			self:_sortListWith(self.custom_sort, self.sort_reverse)
		else
			self:selectColumn(self.cur_col or 1, false, self.sort_reverse, true)
		end
		if self.list and #self.list > 0 then
			self.sel = util.minBound(self.sel or 1, 1, #self.list)
			self.prev_sel = 0
			self:onSelect()
		end
	end
end

function _M:onUse(...)
	if #self.list == 0 or self.only_display then return end

	local row = self.list[self.sel]
	if not row then return end
	self:sound("button")
	if row.fct then row:fct(row, self.sel, ...)
	else self.fct(row, self.sel, ...) end
end

-- setList rebuilds the rows and setSort dispatches its own selection callback.
function _M:selectColumn(i, force, reverse, defer_select)
	if (not self.sortable or self.only_display) and not force then return end
	local col = self.columns[i]
	if not col then return end

	if self.cur_col ~= i then
		self.cur_col = i
		self.sort_reverse = false
	else
		self.sort_reverse = not self.sort_reverse
	end
	self.sort_reverse = reverse

	if self.sortable and not force then
		local fct = col.sort
		if type(fct) == "string" then fct = function(a, b) return a[col.sort] < b[col.sort] end end
		if self.sort_reverse and fct then local old=fct fct = function(a, b) return old(b, a) end end
		pcall(table.sort, self.list, fct)
		if not defer_select then syncMobilePreview(self) end
	end
end

function _M:setSelectDelay(delay)
	self.delay = delay
	self.delay_start = os.clock()
end

function _M:touchScroll(dy)
	if not dy or dy == 0 then return end
	if not self.scrollbar then return end
	local max_pos = math.max(0, self.scrollbar.max or 0)
	self.scroll_inertia = 0
	self.last_input_was_keyboard = false
	self.prevclick, self.prevclick_item = nil, nil
	self._touch_scrolling = true
	self._last_display_offset_y = nil
	self._last_display_local_y = nil
	self.scrollbar.pos = util.bound((self.scrollbar.pos or 0) - dy, 0, max_pos)
	self.scroll = self.scrollbar.pos
end

--- Compute header layout offset shared by display() and rowAtY().
function _M:getHeaderLayout(loffset_y, dest_h, col_max_h)
	local current_y = 0
	local total_h = 0
	local max_h = 0
	if not self.hide_columns then
		max_h = self.row_height or col_max_h or 0
		if max_h == 0 and self.columns then
			for j = 1, #self.columns do
				local col = self.columns[j]
				if col and col.h and col.h > max_h then max_h = col.h end
			end
		end
		if self.floating_headers then
			dest_h = dest_h - max_h
			current_y = current_y + max_h
			loffset_y = loffset_y + max_h
		elseif total_h + max_h > loffset_y and total_h < loffset_y + dest_h then
			current_y = current_y + max_h
			if not self.only_display then current_y = current_y + total_h - loffset_y end
		end
		total_h = total_h + max_h
	end
	return current_y, total_h, loffset_y, dest_h, max_h
end

--- Return the 1-based row index (and row table) at widget-local coordinate y, or nil if header/out-of-bounds.
function _M:rowAtY(y, offset_y, local_y)
	if not y or not self.list or #self.list == 0 then return nil end
	offset_y = (offset_y ~= nil) and offset_y or (self.scrollbar and self.scrollbar.pos or 0)
	local_y = local_y or 0
	local loffset_y = offset_y - local_y
	local dest_h = (self.dest_area and self.dest_area.h) or self.h or 0
	local current_y, total_h, adj_loffset_y, adj_dest_h = self:getHeaderLayout(loffset_y, dest_h)
	local list_start_y = current_y
	if y < list_start_y or y >= list_start_y + adj_dest_h then return nil end
	if total_h > adj_loffset_y + adj_dest_h then return nil end
	for i = 1, #self.list do
		local row = self.list[i]
		local rh = (row and row.h) or self.row_height or 0
		if total_h + rh > adj_loffset_y and total_h < adj_loffset_y + adj_dest_h then
			local clip_y_start = 0
			if total_h < adj_loffset_y then clip_y_start = adj_loffset_y - total_h end
			local vis_h = rh - clip_y_start
			if total_h + rh > adj_loffset_y + adj_dest_h then
				vis_h = vis_h - ((total_h + rh) - (adj_loffset_y + adj_dest_h))
			end
			if vis_h > 0 and y >= current_y and y < current_y + vis_h then
				return i, row
			end
			current_y = current_y + (rh - clip_y_start)
		end
		total_h = total_h + rh
		if total_h > adj_loffset_y + adj_dest_h then break end
	end
	return nil
end

function _M:touchChoiceAt(x, y)
	if x < 0 or x >= self.w or y < 0 or y >= self.h then return end
	if not self.hide_columns and y < self.row_height then
		for i, col in ipairs(self.columns) do
			x = x - col.width
			if x < 0 then return -i, col end
		end
		return
	end
	-- The mouse handler accepts the full row width, including the scroll indicator.
	return self:rowAtY(y, self._last_display_offset_y, self._last_display_local_y)
end

function _M:display(x, y, nb_keyframes, screen_x, screen_y, offset_x, offset_y, local_x, local_y)
	self.last_display_x = screen_x
	self.last_display_y = screen_y

	nb_keyframes = nb_keyframes or 0
	offset_x = offset_x and offset_x or 0
	local row = 0

	if self.scrollbar then
		self.scrollbar.pos = util.minBound(self.scrollbar.pos + self.scroll_inertia, 0, self.scrollbar.max)
		if self.scroll_inertia > 0 then self.scroll_inertia = math.max(self.scroll_inertia - 1, 0)
		elseif self.scroll_inertia < 0 then self.scroll_inertia = math.min(self.scroll_inertia + 1, 0)
		end
		if self.scrollbar.pos == 0 or self.scrollbar.pos == self.scrollbar.max then self.scroll_inertia = 0 end
	end

	-- if we used keyboard then match display to input
	if self.scrollbar and self.last_input_was_keyboard then
		local columns_h = self.hide_columns and 0 or self.max_h_columns
		local mul = self.floating_headers and 2 or 1 -- if we have floating headers we have to take them into account while scrolling
		local pos = self.hide_columns and 0 or self.max_h_columns
		for i = 1, #self.list do
			row = self.list[i]
			pos = pos + row.h
			-- we've reached selected row
			if self.sel == i then
				-- check if it was visible if not go scroll over there
				if pos - mul * columns_h < self.scrollbar.pos then self.scrollbar.pos = util.minBound(pos - mul * columns_h, 0, self.scrollbar.max)
				elseif pos + columns_h > self.scrollbar.pos + self.h then self.scrollbar.pos = util.minBound(pos - self.h, 0, self.scrollbar.max)
				end
				break
			end
		end
	end
	offset_y = offset_y and offset_y or (self.scrollbar and self.scrollbar.pos or 0)
	local_x = local_x and local_x or 0
	local_y = local_y and local_y or 0
	self._last_display_offset_y = offset_y
	self._last_display_local_y = local_y

	local loffset_y = offset_y - local_y
	local current_y = 0
	local current_x = 0
	local total_h = 0
	local clip_x_start = 0
	local clip_x_end = 0
	local clip_y_start = 0
	local clip_y_end = 0
	local frame_clip_y = 0
	local dest_area = table.clone(self.dest_area)
	local frame_clip_y_start, frame_clip_y_end

	local max_h = 0
	if not self.hide_columns then
		for j = 1, #self.columns do
			clip_y_end = 0
			local col = self.columns[j]
			local center_h = ( (self.row_height and self.row_height or col.h) - col.h) * 0.5

			if self.floating_headers then
				if self.cur_col == j then self:drawFrame(col.frame_col, x + current_x, y + current_y)
				else self:drawFrame(col.frame_col_sel, x + current_x, y + current_y) end
				local one_by_tex_h = 1 / col._tex_h
				col._tex:toScreenPrecise(x + current_x + col.frame_sel.b4.w, y + current_y + center_h, col.w, col.h - (clip_y_start + clip_y_end), 0, col.w / col._tex_w, clip_y_start * one_by_tex_h, (col.h - clip_y_end) * one_by_tex_h )
			elseif total_h + self.max_h_columns > loffset_y and total_h < loffset_y + dest_area.h then

				if self.cur_col == j then _, _, frame_clip_y_start, frame_clip_y_end = self:drawFrame(col.frame_col, x + current_x, y + current_y, nil, nil, nil, nil, nil, nil, 0, total_h, 0, loffset_y, dest_area)
				else _, _, frame_clip_y_start, frame_clip_y_end = self:drawFrame(col.frame_col_sel, x + current_x, y + current_y, nil, nil, nil, nil, nil, nil, 0, total_h, 0, loffset_y, dest_area) end
				self.mouse:updateZone(("column header%d"):format(j), current_x, current_y, col.width, self.row_height - frame_clip_y_start - frame_clip_y_end)

				if self.only_display then frame_clip_y = center_h else frame_clip_y = loffset_y - total_h end

				-- if its visible then compute how much of it needs to be clipped, take centering into account
				if total_h + center_h < loffset_y then
					clip_y_start = loffset_y - total_h - center_h
					frame_clip_y = center_h
				end

				-- if it ended after visible area then compute its bottom clip
				if total_h + col.h  + center_h > loffset_y + dest_area.h then
				   clip_y_end = total_h + col.h + center_h - loffset_y - dest_area.h
				end
				local one_by_tex_h = 1 / col._tex_h
				if total_h + col.h > loffset_y and total_h < loffset_y + dest_area.h then
					col._tex:toScreenPrecise(x + current_x + col.frame_sel.b4.w, y + current_y + center_h - frame_clip_y, col.w, col.h - (clip_y_start + clip_y_end), 0, col.w / col._tex_w, clip_y_start * one_by_tex_h, (col.h - clip_y_end) * one_by_tex_h )
				end
			end

			if col.h > max_h then max_h = col.h end
			current_x = current_x + col.width
		end
		current_y, total_h, loffset_y, dest_area.h, max_h = self:getHeaderLayout(loffset_y, dest_area.h, max_h)
	end

	local list_start_y = current_y
	self.mouse:updateZone("list area", 0, current_y, self.w, self.h - current_y)

	-- if list is empty then display only column headers and fall back
	if  #self.list == 0 then return end

	-- refresh focus decay if any
	if self.focus_decay_max then self.list[self.sel].focus_decay = self.focus_decay_max end

	-- if we are too deep then end this
	if total_h > loffset_y + dest_area.h then return end	
	for i = 1, #self.list do
		row = self.list[i]
		-- if its visible then draw it
		if total_h + row.h > loffset_y and total_h < loffset_y + dest_area.h then
			_, _, clip_y_start, clip_y_end = self:drawRow(row, i, nb_keyframes, x, y + current_y, 0, total_h, 0, loffset_y, dest_area)

			row.last_display_x = screen_x
			row.last_display_y = screen_y + current_y

			-- use display loop to determine which row is selected
			if not self.last_input_was_keyboard and not self._touch_scrolling and not (util.isMobileUI() and self.click_select) and self.mouse_pos.y + list_start_y> current_y and self.mouse_pos.y + list_start_y< current_y + row.h - clip_y_start then self.sel = i end
			current_y = current_y + row.h - clip_y_start
		end

		-- decay focus if any
		if row.focus_decay then
			row.focus_decay = row.focus_decay - nb_keyframes
			if row.focus_decay <= 0 then row.focus_decay = nil end
		end
		-- add full size of row
		total_h = total_h + row.h
		-- if we are too deep then end this
		if total_h > loffset_y + dest_area.h then break end
	end

	-- show scrollbar only if there is one, total size of UI element is greater than visible one and only_display switch is not set
	if (self.focused or util.isMobileUI()) and self.scrollbar and self.max_h > self.h and not self.only_display then
		if self.hide_columns then
			self.scrollbar:display(x + self.w - self.scrollbar.w, y)
		else
			self.scrollbar:display(x + self.w - self.scrollbar.w, y + max_h)
		end
	end

	-- if there is delay set and its still focused
	if self.delay and self.focused == true then
		-- previously displayed selection is still the same
		if self.prevrow == self.sel then
			if os.clock() > self.delay + self.delay_start then
				if self.prev_sel ~= self.sel then
					self.prev_sel = self.sel
					if not self.click_select then self:onSelect() end
				end
				self.delay_start = os.clock()
			end
		else
			-- selection was changed
			self.delay_start = os.clock()
		end
		self.prevrow = self.sel
	-- if the rows changed
	elseif not self.delay and self.prev_sel ~= self.sel then
		self.prev_sel = self.sel
		if not self.click_select then self:onSelect() end
	end

end
