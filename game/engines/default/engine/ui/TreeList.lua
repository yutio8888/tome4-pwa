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

--- A generic UI tree list
-- @classmod engine.ui.TreeList
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.tree = assert(t.tree, "no tree tree")
	self.columns = assert(t.columns, "no list columns")
	self.w = assert(t.width, "no tree width")
	self.h = t.height
	self.nb_items = t.nb_items
	assert(self.h or self.nb_items, "no tree height/nb_items")
	self.fct = t.fct
	self.on_drag = t.on_drag
	self.on_expand = t.on_expand
	self.on_drawitem = t.on_drawitem
	self.select = t.select
	self.scrollbar = t.scrollbar
	self.all_clicks = t.all_clicks
	self.click_select = t.click_select or false
	self.level_offset = t.level_offset or 12
	self.key_prop = t.key_prop or "__id"
	self.sel_by_col = t.sel_by_col and {} or nil
	self.mobile_split_col = t.mobile_split_col or nil
	self.mobile_preview_select = t.mobile_preview_select == true
	self._mobile_split_armed_item = nil

	self.fh = t.item_height or (self.font_h + 6)
	if util.isMobileUI() then
		local min_dp = (util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36
		self.fh = math.max(self.fh, self.font_h + 8, math.floor(util.dp(min_dp)))
	end

	self.plus = _M:getUITexture("ui/plus.png")
	self.minus = _M:getUITexture("ui/minus.png")

	-- Draw the scrollbar
	if self.scrollbar then
		if util.isMobileUI() and not self.h then self.h = self.nb_items * self.fh end
		self.scrollbar = Slider.new{size=self.h, max=1}
	end

	local w = self.w
	if self.scrollbar then w = w - self.scrollbar.w end
	local colw = 0
	for j, col in ipairs(self.columns) do
		if type(col.width) == "table" then
			if col.width[2] == "fixed" then
				w = w - col.width[1]
			end
		end
	end
	for j, col in ipairs(self.columns) do
		col.id = j
		if type(col.width) == "table" then
			if col.width[2] == "fixed" then
				col.width = col.width[1]
			end
		else
			col.width = w * col.width / 100
		end
		if self.sel_by_col then
			colw = colw + col.width
			self.sel_by_col[j] = colw
		end

		local surf_scale = (type(config) == "table" and config.settings and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1) and config.settings.screen_zoom or nil
		if surf_scale then
			col.surface = core.display.newSurface(col.width, self.fh, surf_scale)
		else
			col.surface = core.display.newSurface(col.width, self.fh)
		end
		col.frame = self:makeFrame(nil, col.width, self.fh)
		col.frame_sel = self:makeFrame("ui/selector-sel", col.width, self.fh)
		col.frame_usel = self:makeFrame("ui/selector", col.width, self.fh)
		col.frame_col = self:makeFrame("ui/selector", col.width, self.fh)
		col.frame_col_sel = self:makeFrame("ui/selector-sel", col.width, self.fh)

		col._backs = {}
	end

	self.items_by_key = {}

	Base.init(self, t)
end

function _M:drawItem(item, nb_keyframes)
	nb_keyframes = (nb_keyframes or 0) / 2
	item.cols = {}
	for i, col in ipairs(self.columns) do
		if not col.direct_draw then
			local fw = col.width
			local level = item.level
			local color = util.getval(item.color, item) or {255,255,255}
			local text
			if type(col.display_prop) == "function" then
				text = col.display_prop(item):toTString()
			else
				text = item[col.display_prop or col.sort]
				if type(text) ~= "table" or not text.is_tstring then
					text = util.getval(text, item)
					if type(text) ~= "table" then text = tstring.from(tostring(text)) end
				end
			end
			local s = col.surface

			local offset = 0
			item.offset_x = 0
			if i == 1 then
				offset = level * self.level_offset
				item.offset_x = level * self.level_offset
				if item.nodes then offset = offset + self.plus.w end
			end
			local startx = col.frame_sel.b4.w + offset

			item.cols[i] = {}
			if util.isMobileUI() then item.cols[i].dark_ink = Base._listDarkInk(color, text) end

			s:erase(0, 0, 0, 0)

			if self.on_drawitem then startx = self.on_drawitem(item, s, startx, self.fh) end

			local test_text = text:toString()
			local font_w, _ = self.font:size(test_text)
			font_w = font_w + startx

			if font_w > fw then
				item.displayx_offset = item.displayx_offset or {}
				item.displayx_offset[i] = item.displayx_offset[i] or 0
				item.dir = item.dir or {}
				item.dir[i] = item.dir[i] or 0

				if item.dir[i] == 0 then
					item.displayx_offset[i] = item.displayx_offset[i] - nb_keyframes
					if -item.displayx_offset[i] >= font_w - fw + 15 then
						item.dir[i] = 1
					end
				elseif item.dir[i] == 1 then
					item.displayx_offset[i] = item.displayx_offset[i] + nb_keyframes
					if item.displayx_offset[i] >= 0 then
						item.dir[i] = 0
					end
				end

				-- We use 1000 and do not cut lines to make sure it draws as much as possible
				text:drawOnSurface(s, 10000, nil, self.font, startx + item.displayx_offset[i], (self.fh - self.font_h) / 2, color[1], color[2], color[3])
				item.autoscroll = true
			else
				text:drawOnSurface(s, 10000, nil, self.font, startx, (self.fh - self.font_h) / 2, color[1], color[2], color[3])
			end

			--text:drawOnSurface(s, col.width - startx - col.frame_sel.b6.w, 1, self.font, startx, (self.fh - self.font_h) / 2, color[1], color[2], color[3])
			item.cols[i]._tex, item.cols[i]._tex_w, item.cols[i]._tex_h = s:glTexture()
		end
	end
end

-- Check at input time so callers can opt in after the tree has been generated.
local function isMobilePreviewActive(self)
	return self.mobile_preview_select == true and not self.mobile_split_col
		and util and util.isMobileUI and util.isMobileUI()
end

local function isMobileSplitActive(self)
	return self.mobile_split_col
		and type(self.mobile_split_col) == "number"
		and self.mobile_split_col >= 2
		and self.columns
		and self.mobile_split_col <= #self.columns
		and util and util.isMobileUI and util.isMobileUI()
		and true or false
end

function _M:getMobileSplitX()
	if not isMobileSplitActive(self) then return nil end
	local split_x = 0
	for i = 1, self.mobile_split_col - 1 do
		split_x = split_x + (self.columns[i] and self.columns[i].width or 0)
	end
	return split_x
end

function _M:drawTree()
	self._mobile_split_armed_item = nil
	if isMobilePreviewActive(self) then self.items_by_key = {} end
	local recurs recurs = function(list, level)
		for i, item in ipairs(list) do
			item.level = level
			if item[self.key_prop] then self.items_by_key[item[self.key_prop]] = item end
			self:drawItem(item)
			if item.nodes then recurs(item.nodes, level+1) end
		end
	end
	recurs(self.tree, 0)
end

function _M:setList(tree)
	self._mobile_split_armed_item = nil
	self.old_sel = nil
	self.tree = tree or {}
	self:drawTree()
	self:outputList()
	local max_scroll = math.max(1, (self.max or 1) - (self.max_display or 1) + 1)
	self.scroll = util.bound(self.scroll or 1, 1, max_scroll)
	if self.scrollbar then
		if util.isMobileUI() then
			self.scrollbar.max = math.max(1, (self.max or 0) - (self.max_display or 0))
			self.scrollbar.pos = math.max(0, self.scroll - 1)
		else
			self.scrollbar.max = math.max(1, (self.max or 1) - 1)
			self.scrollbar.pos = math.max(0, (self.sel or 1) - 1)
		end
	end
	self:onSelect()
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	local fw, fh = self.w, self.fh
	self.fw, self.fh = fw, fh

	if not self.h then self.h = self.nb_items * fh end

	self.max_display = math.floor(self.h / fh)
	if util.isMobileUI() then
		self.max_display = math.max(1, self.max_display)
	end

	-- Draw the tree items
	self._mobile_split_armed_item = nil
	self:drawTree()

	-- Add UI controls
	local zone = self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		local preview = isMobilePreviewActive(self)
		local track = util.isMobileUI() and self:_hasMobileListScroll() and bx >= self.w - self.scrollbar.w
		if preview or isMobileSplitActive(self) then
			if button == "wheelup" and event == "button" then
				self._mobile_split_armed_item = nil
				self.scroll = util.bound(self.scroll - 1, 1, math.max(1, self.max - self.max_display + 1))
				if self.scrollbar then self.scrollbar.pos = self.scroll - 1 end
				return
			elseif button == "wheeldown" and event == "button" then
				self._mobile_split_armed_item = nil
				self.scroll = util.bound(self.scroll + 1, 1, math.max(1, self.max - self.max_display + 1))
				if self.scrollbar then self.scrollbar.pos = self.scroll - 1 end
				return
			end
			if track or button == "drag-end" then
				self._mobile_split_armed_item = nil
				return
			end
			if event == "motion" then
				if button == "left" then
					self._mobile_split_armed_item = nil
					if self.on_drag and self.list[self.sel] then self.on_drag(self.list[self.sel], self.sel) end
				end
				return
			end
			if event ~= "button" or not (self.all_clicks or button == "left") then
				return
			end

			if bx < 0 or by < 0 then
				self._mobile_split_armed_item = nil
				return
			end

			local vis_row = math.floor(by / self.fh)
			local row_idx = self.scroll + vis_row
			if vis_row < 0 or vis_row >= (self.max_display or 0) or row_idx < 1 or row_idx > self.max then
				self._mobile_split_armed_item = nil
				return
			end
			local hit_item = self.list[row_idx]
			if not hit_item then
				self._mobile_split_armed_item = nil
				return
			end

			local function selectHitRow()
				if self.sel and self.sel ~= row_idx and self.list[self.sel] then
					self.list[self.sel].focus_decay = self.focus_decay_max
				end
				self.sel = row_idx
				if self.sel_by_col then
					for i = 1, #self.sel_by_col do
						if bx > (self.sel_by_col[i-1] or 0) and bx <= self.sel_by_col[i] then
							self.cur_col = i
							break
						end
					end
				end
			end

			if hit_item.nodes then
				selectHitRow()
				self._mobile_split_armed_item = nil
				self:onSelect()
				self:treeExpand(nil)
				return
			end

			-- Only explicit confirmation may use a leaf, even on repeated taps.
			if preview then
				selectHitRow()
				self:onSelect(true)
				return
			end

			local split_x = self:getMobileSplitX()
			if split_x and bx >= split_x then
				selectHitRow()
				self._mobile_split_armed_item = nil
				self:onSelect(true)
				self:onUse(button)
			elseif self.sel == row_idx and self._mobile_split_armed_item ~= nil and self._mobile_split_armed_item == hit_item then
				self._mobile_split_armed_item = nil
				self:onSelect()
				self:onUse(button)
			else
				selectHitRow()
				self._mobile_split_armed_item = hit_item
				self:onSelect()
			end
			return
		end

		if button == "wheelup" and event == "button" then self.scroll = util.bound(self.scroll - 1, 1, self.max - self.max_display + 1)
		elseif button == "wheeldown" and event == "button" then self.scroll = util.bound(self.scroll + 1, 1, self.max - self.max_display + 1) end

		if track then return end

		if self.click_select and util and util.isMobileUI and util.isMobileUI() then
			if event == "motion" then
				if button == "left" and self.on_drag and self.list[self.sel] then self.on_drag(self.list[self.sel], self.sel) end
				return
			end
			if button == "wheelup" or button == "wheeldown" or event ~= "button" then return end
		end

			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
		self.sel = util.bound(self.scroll + math.floor(by / self.fh), 1, self.max)
		if self.sel_by_col then
			for i = 1, #self.sel_by_col do if bx > (self.sel_by_col[i-1] or 0) and bx <= self.sel_by_col[i] then
				self.cur_col = i
				break
			end end
		end
		self:onSelect()
		local expand_hit = self.plus.w
		if util.isMobileUI() and self.list[self.sel] then
			expand_hit = (self.list[self.sel].offset_x or 0) + math.max(expand_hit, math.floor(util.dp(48)))
		end
		if self.list[self.sel] and self.list[self.sel].nodes and bx <= expand_hit and button ~= "wheelup" and button ~= "wheeldown" and event == "button" then
			self:treeExpand(nil)
		else
			if (self.all_clicks or button == "left") and button ~= "wheelup" and button ~= "wheeldown" and event == "button" then self:onUse(button) end
		end
		if event == "motion" and button == "left" and self.on_drag then self.on_drag(self.list[self.sel], self.sel) end
	end)
	if zone then
		zone.widget = self
		zone.touch_scroll = function(dy, dx) self:touchScroll(dy, dx) end
	end
	self.key:addBinds{
		ACCEPT = function()
			self._mobile_split_armed_item = nil
			if isMobilePreviewActive(self) and self.list[self.sel] and self.list[self.sel].nodes then
				self:treeExpand(nil)
				return
			end
			self:onUse("left")
		end,
		MOVE_UP = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.boundWrap(self.sel - 1, 1, self.max) self.scroll = util.scroll(self.sel, self.scroll, self.max_display) self:onSelect()
		end,
		MOVE_DOWN = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.boundWrap(self.sel + 1, 1, self.max) self.scroll = util.scroll(self.sel, self.scroll, self.max_display) self:onSelect()
		end,
	}
	if self.sel_by_col then
		self.key:addBinds{
			MOVE_LEFT = function() self._mobile_split_armed_item = nil self.cur_col = util.boundWrap(self.cur_col - 1, 1, #self.sel_by_col) self:onSelect() end,
			MOVE_RIGHT = function() self._mobile_split_armed_item = nil self.cur_col = util.boundWrap(self.cur_col + 1, 1, #self.sel_by_col) self:onSelect() end,
		}
	end
	self.key:addCommands{
		[{"_UP","ctrl"}] = function() self.key:triggerVirtual("MOVE_UP") end,
		[{"_DOWN","ctrl"}] = function() self.key:triggerVirtual("MOVE_DOWN") end,
		_HOME = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = 1
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_END = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = self.max
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_PAGEUP = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.bound(self.sel - self.max_display, 1, self.max)
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
		_PAGEDOWN = function()
			self._mobile_split_armed_item = nil
			if self.sel and self.list[self.sel] then self.list[self.sel].focus_decay = self.focus_decay_max end
			self.sel = util.bound(self.sel + self.max_display, 1, self.max)
			self.scroll = util.scroll(self.sel, self.scroll, self.max_display)
			self:onSelect()
		end,
	}

	self:outputList()
	self:onSelect()
end

function _M:outputList()
	self._mobile_split_armed_item = nil
	local flist = {}
	self.list = flist

	local recurs recurs = function(list)
		for i, item in ipairs(list) do
			flist[#flist+1] = item
			if item.nodes and item.shown then recurs(item.nodes) end
		end
	end
	recurs(self.tree)

	self.max = #self.list
	self.sel = util.bound(self.sel or 1, 1, self.max)
	self.max_display = math.min(math.floor(self.h/self.fh), self.max)
	if util.isMobileUI() and self.max > 0 then
		self.max_display = math.max(1, self.max_display)
	end
	self.scroll = self.scroll or 1
	if util.isMobileUI() then
		self.scroll = util.bound(self.scroll, 1, math.max(1, self.max - self.max_display + 1))
	end
	self.cur_col = self.cur_col or 1
end

function _M:treeExpand(v, item)
	self._mobile_split_armed_item = nil
	local item = item or self.list[self.sel]
	if not item then return end
	if v == nil then
		item.shown = not item.shown
	else
		item.shown = v
	end
	if self.on_expand then self.on_expand(item) end
	self:drawItem(item)
	self:outputList()
end

function _M:onSelect(force)
	local item = self.list[self.sel]
	if isMobilePreviewActive(self) then
		-- A rebuild can replace the row without changing its index.
		if not item then
			self.cur_item, self.old_sel = nil, nil
			if rawget(self, "select") then self.select(nil, nil) end
			return
		end
		force = force or self.cur_item ~= item
		self.cur_item = item
	elseif not item then return end
	if not force and self.old_sel and self.sel == self.old_sel then return end

	if rawget(self, "select") then self.select(item, self.sel) end

	self.old_sel = self.sel
end

function _M:onUse(...)
	local item = self.list[self.sel]
	if not item then return end
	self:sound("button")
	if item.fct then item.fct(item, self.sel, ...)
	else self.fct(item, self.sel, ...) end
end

function _M:touchScroll(dy, dx)
	if (dy and dy ~= 0) or (dx and dx ~= 0) then
		self._mobile_split_armed_item = nil
	end
	if not dy or dy == 0 then return end
	local fh = self.fh or 1
	local max_scroll = math.max(1, (self.max or #self.list) - (self.max_display or 1) + 1)
	if max_scroll <= 1 then return end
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
end

function _M:display(x, y, nb_keyframes)
	local mobile = util.isMobileUI()
	local height = math.min(self.h, self.fh)
	local bx, by = x, y
	if self.sel then
		local item = self.list[self.sel]
		if self.previtem and self.previtem~=item then
			self.previtem.displayx_offset = {}
			self:drawItem(self.previtem)
			self.previtem = nil
		end
		if item and item.autoscroll then
			self:drawItem(item, nb_keyframes)
			self.previtem = item
		end
	end

	local split_x = self:getMobileSplitX()
	local dq = (split_x and type(core) == "table" and core.display and core.display.drawQuad) or nil
	local max = math.min(self.scroll + self.max_display - 1, self.max)
	for i = self.scroll, max do
		local x = x
		local row_item = self.list[i]
		for j = 1, #self.columns do
			local col = self.columns[j]
			local item = row_item
			if not item then break end
			if not self.sel_by_col or self.cur_col == j then
				local selected = self.sel == i
				if not selected then self:drawFrame(col.frame, x, y) end
				if selected or item.focus_decay then
					local decay = not selected and item.focus_decay
					local drawn = mobile and not col.direct_draw and self:_drawListSelection(
						x, y, col.width, height, item.cols[j].dark_ink, decay,
						self.sel_by_col or j == 1, self.sel_by_col or j == #self.columns)
					if not drawn then
						local frame = self.focused and col.frame_sel or col.frame_usel
						if decay then self:drawFrame(frame, x, y, 1, 1, 1, decay / self.focus_decay_max_d)
						else self:drawFrame(frame, x, y) end
					end
					if decay and not mobile then
						item.focus_decay = decay - nb_keyframes
						if item.focus_decay <= 0 then item.focus_decay = nil end
					end
				end
			end

			if dq and j == self.mobile_split_col and not item.nodes and col.width >= 3 and height >= 5 then
				local rx, ry, rw, rh = x + 1, y + 2, math.max(1, col.width - 2), height - 4
				if self.sel == i then
					dq(rx, ry, rw, rh, 210, 185, 110, 42)
				else
					dq(rx, ry, rw, rh, 180, 175, 160, 22)
				end
				dq(x, y + 2, 1, height - 4, 200, 185, 140, 70)
			end

			if col.direct_draw then
				col.direct_draw(item, x, y, col.width, self.fh)
			else
				if self.text_shadow then item.cols[j]._tex:toScreenFull(x+1, y+1, col.width, self.fh, item.cols[j]._tex_w, item.cols[j]._tex_h, 0, 0, 0, self.text_shadow) end
				item.cols[j]._tex:toScreenFull(x, y, col.width, self.fh, item.cols[j]._tex_w, item.cols[j]._tex_h)
			end

			if item.nodes and j == 1 then
				local s = item.shown and self.minus or self.plus
				s.t:toScreenFull(x + item.offset_x, y + (self.fh - s.h) / 2, s.w, s.h, s.th, s.th)
			end

			x = x + col.width
		end
		if mobile and row_item and self.sel ~= i and row_item.focus_decay then
			row_item.focus_decay = row_item.focus_decay - nb_keyframes
			if row_item.focus_decay <= 0 then row_item.focus_decay = nil end
		end
		y = y + self.fh
	end

	if mobile then
		self:_drawMobileListScroll(bx, by)
	elseif self.focused and self.scrollbar then
		self.scrollbar.pos = self.sel - 1
		self.scrollbar.max = self.max - 1
		self.scrollbar:display(bx + self.w - self.scrollbar.w, by, by + self.fh)
	end
end
