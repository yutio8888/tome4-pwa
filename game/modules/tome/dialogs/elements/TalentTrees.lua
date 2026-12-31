-- ToME - Tales of Maj'Eyal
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
local Tiles = require "engine.Tiles"

--- A talent trees display
module(..., package.seeall, class.inherit(Base, Focusable))

local function getItemIdentity(item)
	if type(item) ~= "table" then return nil, nil end
	if item.stat ~= nil then return "stat", item.stat end
	if item.talent ~= nil then return "talent", item.talent end
	if item.type ~= nil then return "type", item.type end
	if item.__id ~= nil then return "id", item.__id end
	return "ref", item
end

local function truncateToPixelWidth(font, str, max_w)
	if not str or str == "" then return "" end
	if not max_w or max_w <= 0 then return "" end
	local w = font:size(str)
	if w <= max_w then return str end
	local chars = {}
	local i, n = 1, #str
	while i <= n do
		local b = str:byte(i)
		local len = (b < 0x80) and 1 or (b < 0xE0) and 2 or (b < 0xF0) and 3 or 4
		chars[#chars + 1] = str:sub(i, math.min(n, i + len - 1))
		i = i + len
	end
	local ell = "..."
	local ell_w = font:size(ell)
	if ell_w < max_w then
		local lo, hi, best = 0, #chars, 0
		while lo <= hi do
			local mid = math.floor((lo + hi) / 2)
			local cand = table.concat(chars, "", 1, mid) .. ell
			if font:size(cand) <= max_w then
				best = mid
				lo = mid + 1
			else
				hi = mid - 1
			end
		end
		if best > 0 then
			return table.concat(chars, "", 1, best) .. ell
		end
	end
	-- Ultra-narrow fallback (e.g. 320x240 @ font_scale >= 140%): keep a short non-empty
	-- UTF-8 prefix so drawScaledTex downscales it cleanly instead of drawing an empty title.
	local keep = math.min(#chars, 3)
	if #chars <= keep then return str end
	return table.concat(chars, "", 1, keep) .. ".."
end

_M.truncateToPixelWidth = truncateToPixelWidth

local function drawScaledTex(tex, x, y, max_w, max_h, r, g, b, a)
	if not tex or not tex._tex then return 0, 0 end
	local rw = tex.w or 0
	local rh = tex.h or 0
	if rw <= 0 or rh <= 0 then return 0, 0 end
	if (max_w and rw > max_w) or (max_h and rh > max_h) then
		local sx = max_w and (max_w / rw) or 1
		local sy = max_h and (max_h / rh) or 1
		local scale = math.min(sx, sy)
		local dw = math.max(1, math.floor(rw * scale + 0.5))
		if max_w and dw > max_w then dw = max_w end
		local dh = math.max(1, math.floor(rh * scale + 0.5))
		if max_h and dh > max_h then dh = max_h end
		local tw = (tex._tex_w or rw) * (dw / rw)
		local th = (tex._tex_h or rh) * (dh / rh)
		local oy = math.floor((rh - dh) / 2)
		tex._tex:toScreenFull(x, y + oy, dw, dh, tw, th, r, g, b, a)
		return dw, dh
	end
	tex._tex:toScreenFull(x, y, rw, rh, tex._tex_w, tex._tex_h, r, g, b, a)
	return rw, rh
end

function _M:init(t)
	self.tiles = assert(t.tiles, "no Tiles class")
	self.tree = t.tree or {}
	self.w = assert(t.width, "no width")
	self.h = assert(t.height, "no height")
	self.tooltip = assert(t.tooltip, "no tooltip")
	self.on_use = assert(t.on_use, "no on_use")
	self.on_expand = t.on_expand
	self.on_select_cb = t.on_select
	self.select_only = t.select_only and true or false
	self.center_single = t.center_single and true or false
	
	self.no_cross = t.no_cross
	self.dont_select_top = t.dont_select_top
	self.no_tooltip = t.no_tooltip
	self.clip_area = t.clip_area or { w = self.w, h = self.h }

	self.icon_size = t.icon_size or 48
	self.frame_size = t.frame_size or (self.icon_size + 2)
	self.icon_offset = math.max(1, math.floor((self.frame_size - self.icon_size) / 2))
	self.frame_offset = t.frame_offset or 5
	self.row_gap = t.row_gap or 12
	self.header_min_h = t.header_min_h or 0
	_, self.fh = self.font:size("")
	self.fh = self.fh - 2
	
	self.scrollbar = t.scrollbar
	self.scroll_inertia = 0
	
	self.shadow = 0.7
	self.last_input_was_keyboard = false

	self.frame_sel = self:makeFrame("ui/selector-sel", self.frame_size, self.frame_size)
	self.frame_usel = self:makeFrame("ui/selector", self.frame_size, self.frame_size)
	self.talent_frame = self:makeFrame("ui/icon-frame/frame", self.frame_size, self.frame_size)
	self.plus = _M:getUITexture("ui/plus.png")
	self.minus = _M:getUITexture("ui/minus.png")
	self.tiles = Tiles.new(iw, ih, self.fontname or "/data/font/DroidSansMono.ttf", self.fontsize or 10, true, true)
	self.tiles.use_images = true
	self.tiles.force_back_color = {r=0, g=0, b=0}

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()
	
	-- generate the scrollbar
	self.scroll_inertia = 0
	self.scroll = 0
	if self.scrollbar then self.scrollbar = Slider.new{size=self.h, max=10000} end
	
	self.sel_i = 1
	self.sel_j = 1
	self.max_h = 0
	self.selected_kind = nil
	self.selected_id = nil
	self.selected_item = nil
	self._selection_dirty = false
	self._selection_offscreen = false
	
	self.mousezones = {}
	self:redrawAllItems()
	
	-- Add UI controls
	local zone = self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		self.last_input_was_keyboard = false

		if event == "button" and button == "wheelup" then if self.scrollbar then self.scroll_inertia = math.min(self.scroll_inertia, 0) - 5 end
		elseif event == "button" and button == "wheeldown" then if self.scrollbar then self.scroll_inertia = math.max(self.scroll_inertia, 0) + 5 end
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

		-- Scrolling and pointer motion never commit a mobile action target.
		if self.select_only and not (event == "button" and (button == "left" or button == "right")) then return end
		y = y - (self.scrollbar and -self.scrollbar.pos or 0)

		local done = false
		for i = 1, #self.mousezones do
			local mz = self.mousezones[i]
			if x >= mz.x1 and x <= mz.x2 and y >= mz.y1 and y <= mz.y2 then
				local clicked_item = mz.item
				local prev_item = self.last_mz and self.last_mz.item
				self:_setSelectionFromMousezone(mz)
				if not self.select_only and (not prev_item or clicked_item ~= prev_item) then
					self:updateTooltip()
				end

				if event == "button" and (button == "left" or button == "right") then
					if self.select_only then
						self:commitSelection(clicked_item)
						if clicked_item.type and not self.no_cross then
							local expand_w = math.max((self.plus and self.plus.w or 16) + 8, (util and util.dp) and math.floor(util.dp(44)) or 44)
							if x - mz.x1 < expand_w then self:onExpand(clicked_item, true) end
						end
					elseif clicked_item.type then
						if x - mz.x1 >= self.plus.w then self:onUse(clicked_item, button == "left")
						else self:onExpand(clicked_item, button == "left") end
					else
						self:onUse(clicked_item, button == "left")
					end
				end

				-- Rebind to the freshest mousezone if callbacks/onExpand rebuilt self.mousezones,
				-- avoiding stale pre-expand `mz` drift.
				if self._selection_dirty or self.last_mz ~= mz then
					self:rebindLastMousezone()
				end
				done = true
				break
			end
		end
		if not done then
			game.tooltip_x = nil
			if not self.select_only then self:clearSelection() end
		end

--[[
		if self.last_mz and event == "button" and (button == "left" or button == "right") then
			if self.last_mz.item.type then
				if x - self.last_mz.x1 >= self.plus.w then self:onUse(self.last_mz.item, button == "left")
				elseif not self.no_cross then self:onExpand(self.last_mz.item, button == "left") end
			else
				self:onUse(self.last_mz.item, button == "left")
			end
		end
]]
	end)
	if zone then
		zone.widget = self
		if self.scrollbar then
			zone.touch_scroll = function(dy) self:touchScroll(dy) end
		end
	end
	self.key:addBinds{
		ACCEPT = function() if self.last_mz then self:onUse(self.last_mz.item, true) end end,
		MOVE_UP = function() self.last_input_was_keyboard = true self:moveSel(-1, 0) end,
		MOVE_DOWN = function() self.last_input_was_keyboard = true self:moveSel(1, 0) end,
		MOVE_LEFT = function() self.last_input_was_keyboard = true self:moveSel(0, -1) end,
		MOVE_RIGHT = function() self.last_input_was_keyboard = true self:moveSel(0, 1) end,
	}
	self.key:addCommands{
		[{"_RETURN","ctrl"}] = function() if self.last_mz then self:onUse(self.last_mz.item, false) end end,
		[{"_UP","ctrl"}] = function() self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.min(self.scroll_inertia, 0) - 5 end end,
		[{"_DOWN","ctrl"}] = function() self.last_input_was_keyboard = false if self.scrollbar then self.scroll_inertia = math.max(self.scroll_inertia, 0) + 5 end end,
		_HOME = function() if self.scrollbar then self.scrollbar.pos = 0 self.last_input_was_keyboard = true self:moveSel(0, 0) end end,
		_END = function() if self.scrollbar then self.scrollbar.pos = self.scrollbar.max self.last_input_was_keyboard = true self:moveSel(0, 0) end end,
		_PAGEUP = function() if self.scrollbar then self.scrollbar.pos = util.minBound(self.scrollbar.pos - self.h, 0, self.scrollbar.max) self.last_input_was_keyboard = true self:moveSel(0, 0) end end,
		_PAGEDOWN = function() if self.scrollbar then self.scrollbar.pos = util.minBound(self.scrollbar.pos + self.h, 0, self.scrollbar.max) self.last_input_was_keyboard = true self:moveSel(0, 0) end end,
		_SPACE = function() if self.last_mz and self.last_mz.item.type then self:onExpand(self.last_mz.item) end end
	}
end

function _M:touchScroll(dy)
	if not dy or dy == 0 or not self.scrollbar then return end
	local max_pos = math.max(0, (self.max_h or self.scrollbar.max or 0) - self.h)
	self.scroll_inertia = 0
	self.scrollbar.pos = util.bound((self.scrollbar.pos or 0) - dy, 0, max_pos)
	self.scroll = self.scrollbar.pos
end

function _M:cancelMobileInput(discard)
	self.scroll_drag, self.scroll_inertia = false, 0
	self.mouse.last_m, self.mouse.status.left, self.mouse.status.right = nil, false, false
	if discard then self.mouse:reset() end
end

function _M:getScrollPos()
	if not self.scrollbar then return 0 end
	return self.scrollbar.pos or 0
end

function _M:setScrollPos(pos)
	if not self.scrollbar then return end
	local max_pos = math.max(0, self.scrollbar.max or 0)
	self.scroll_inertia = 0
	self.scrollbar.pos = util.bound(pos or 0, 0, max_pos)
	self.scroll = self.scrollbar.pos
	self.last_scroll = nil
end

function _M:_setSelectionFromMousezone(mz)
	if not mz then return self:clearSelection() end
	self.last_mz = mz
	self.sel_i = mz.i
	self.sel_j = mz.j
	self.selected_item = mz.item
	self.selected_kind, self.selected_id = getItemIdentity(mz.item)
	self._selection_dirty = false
	self._selection_offscreen = false
end

function _M:clearSelection()
	self.last_mz = nil
	self.selected_item = nil
	self.selected_kind = nil
	self.selected_id = nil
	self._selection_dirty = false
	self._selection_offscreen = false
end

function _M:getSelectedIdentity()
	if self.selected_kind ~= nil and self.selected_id ~= nil then
		return self.selected_kind, self.selected_id, self.selected_item
	end
	if self.last_mz and self.last_mz.item then
		local k, id = getItemIdentity(self.last_mz.item)
		return k, id, self.last_mz.item
	end
	return nil, nil, nil
end

function _M:_matchesSelection(item)
	if not item then return false end
	if self.selected_item and item == self.selected_item then return true end
	if self.selected_kind ~= nil and self.selected_id ~= nil then
		local k, id = getItemIdentity(item)
		return k == self.selected_kind and id == self.selected_id
	end
	return false
end

function _M:rebindLastMousezone()
	if self.selected_kind == nil and self.selected_item == nil then
		self.last_mz = nil
		self._selection_offscreen = false
		return nil
	end
	for i = 1, #(self.mousezones or {}) do
		local mz = self.mousezones[i]
		if self:_matchesSelection(mz.item) then
			self.last_mz = mz
			self.sel_i = mz.i
			self.sel_j = mz.j
			self.selected_item = mz.item
			self._selection_offscreen = false
			return mz
		end
	end
	-- Selected item is either collapsed or scrolled outside current viewport:
	-- do not keep a stale highlight rectangle, but remember identity for rebind.
	self.last_mz = nil
	self._selection_offscreen = true
	return nil
end

function _M:selectByIdentity(kind, id)
	if not kind or id == nil then
		self:clearSelection()
		return nil
	end
	self.selected_kind = kind
	self.selected_id = id
	self.selected_item = nil
	for i = 1, #(self.tree or {}) do
		local tree = self.tree[i]
		local tk, tid = getItemIdentity(tree)
		if tk == kind and tid == id then
			self.selected_item = tree
			self.sel_i, self.sel_j = i, 1
			break
		end
		if tree.nodes then
			for j = 1, #tree.nodes do
				local node = tree.nodes[j]
				local nk, nid = getItemIdentity(node)
				if nk == kind and nid == id then
					self.selected_item = node
					self.sel_i, self.sel_j = i, j
					break
				end
			end
			if self.selected_item then break end
		end
	end
	if not self.selected_item then
		self:clearSelection()
		return nil
	end
	local mz = self:rebindLastMousezone()
	if not mz then
		self._selection_dirty = true
	end
	return self.selected_item
end

function _M:_mobileRowMetrics(tree)
	local sb_w = (self.scrollbar and self.scrollbar.w) or 0
	local avail_w = math.max(self.frame_size, self.w - sb_w)
	local start_dx = 0
	if self.center_single and tree.shown and #tree.nodes == 1 then
		start_dx = math.max(0, math.floor((self.w - sb_w - self.frame_size) / 2))
	elseif tree.text_status and not self.no_cross then
		local cross = not tree.shown and self.plus or self.minus
		local cross_indent = (cross and cross.w or 0) + 3
		-- On compact 4-col mobile columns where 4 icons fit without cross indent, use a tight 4px left margin
		local nodes_n = (tree.nodes and #tree.nodes) or 0
		local row_fit_n = math.min(4, math.max(1, nodes_n))
		local row_w = row_fit_n * self.frame_size + math.max(0, row_fit_n - 1) * self.frame_offset
		if cross_indent + row_w > avail_w and (4 + row_w <= avail_w) then
			start_dx = 4
		else
			start_dx = cross_indent
		end
	end
	if start_dx + self.frame_size > avail_w then
		start_dx = math.max(0, avail_w - self.frame_size)
	end
	return start_dx, avail_w
end

function _M:recalcHeights()
	local mobile = util and util.isMobileUI and util.isMobileUI()
	self.max_h = 0
	-- Mousezones only cover rendered categories. Keep the same content-space
	-- bounds for keyboard targets beyond the current viewport.
	self.item_bounds = mobile and self.select_only and {} or nil
	for i = 1, #self.tree do
		local dy = 0
		local tree = self.tree[i]

		if tree.text_status then
			local key = tree.text_status
			if self.item_bounds then
				local cross = tree.shown and self.minus or self.plus
				self.item_bounds[tree] = {self.max_h, self.max_h + math.max(cross.h, key.h, self.header_min_h)}
			end
			dy = dy + math.max(key.h + 4, self.header_min_h)
		end
		if mobile then
			local startdx, avail_w = self:_mobileRowMetrics(tree)
			local dx = startdx
			local row_addh = 0
			local row_has_node = false
			if tree.shown then for j = 1, #tree.nodes do
				local tal = tree.nodes[j]
				if row_has_node and (dx + self.frame_size > avail_w) then
					dx = startdx
					dy = dy + self.frame_size + row_addh + 4
					row_addh = 0
					row_has_node = false
				end
				row_has_node = true
				local th = (tal.text_status and tal.text_status.h) or 0
				if self.item_bounds then
					local top = self.max_h + dy
					self.item_bounds[tal] = {top, top + self.frame_size + (th > 0 and th + 2 or 0)}
				end
				if th > row_addh then row_addh = th end
				if tal.break_line then
					dx = startdx
					dy = dy + self.frame_size + row_addh + 4
					row_addh = 0
					row_has_node = false
				else
					dx = dx + self.frame_size + self.frame_offset
				end
			end end
			if row_has_node then
				dy = dy + self.frame_size + row_addh
			end
		else
			local addh = 0
			if tree.shown then for j = 1, #tree.nodes do
				local tal = tree.nodes[j]
				if tal.text_status then
					local key = tal.text_status
					addh = key.h
				end
				addh = addh + self.frame_size
			end end
			dy = dy + addh
		end
		dy = dy + self.row_gap
		tree.h = dy
		self.max_h = self.max_h + dy
	end
	if mobile then
		local bot_pad = (util and util.dp) and math.floor(util.dp(4)) or 4
		self.max_h = self.max_h + bot_pad
	end
	if self.scrollbar then
		if mobile then
			self.scrollbar.max = math.max(0, self.max_h - self.h)
		else
			self.scrollbar.max = self.max_h
		end
		self.scrollbar.pos = util.minBound(self.scrollbar.pos or 0, 0, self.scrollbar.max)
	end
end

function _M:selectItem(item)
	if not item then
		self:clearSelection()
		return false
	end
	local k, id = getItemIdentity(item)
	self.selected_kind, self.selected_id, self.selected_item = k, id, item
	for i = 1, #self.mousezones do
		if self.mousezones[i].item == item or self:_matchesSelection(self.mousezones[i].item) then
			self:_setSelectionFromMousezone(self.mousezones[i])
			return true
		end
	end
	for i = 1, #self.tree do
		local tree = self.tree[i]
		if tree == item or self:_matchesSelection(tree) then
			self.sel_i, self.sel_j = i, 1
			self.selected_item = tree
			self._selection_dirty = true
			return true
		end
		if tree.nodes then
			for j = 1, #tree.nodes do
				if tree.nodes[j] == item or self:_matchesSelection(tree.nodes[j]) then
					self.sel_i, self.sel_j = i, j
					self.selected_item = tree.nodes[j]
					self._selection_dirty = true
					return true
				end
			end
		end
	end
	return false
end

function _M:commitSelection(item)
	if self.on_select_cb then self.on_select_cb(item, self) end
	if not self.no_tooltip then self:updateTooltip() end
end

function _M:onUse(item, inc)
	if self.select_only then return self:commitSelection(item) end
	self.on_use(item, inc)
end

function _M:onExpand(item, inc)
	if self.last_mz and self.last_mz.item and self.selected_kind == nil then
		self.selected_item = self.last_mz.item
		self.selected_kind, self.selected_id = getItemIdentity(self.last_mz.item)
	end
	item.shown = not item.shown
	if (util and util.isMobileUI and util.isMobileUI()) or self.header_min_h > 0 or self.row_gap ~= 12 then
		self:recalcHeights()
	else
		local current_h = item.shown and (self.frame_size + 2 * self.fh + 16) or self.fh
		self.max_h = self.max_h + (item.shown and 1 or -1 ) * (self.frame_size + self.fh + 16)
		if self.scrollbar then
			self.scrollbar.max = self.max_h
			self.scrollbar.pos = util.minBound(self.scrollbar.pos, 0, self.scrollbar.max)
		end
		item.h = current_h
	end
	if self.last_mz ~= nil or self.selected_kind ~= nil then
		self._selection_dirty = true
	end
	self.last_scroll = nil
	if self.on_expand then self.on_expand(item) end
end

function _M:updateTooltip()
	if not self.last_mz then
		game.tooltip_x = nil
		return
	end
	local mz = self.last_mz
	local str = self.tooltip(mz.item)
	if not self.no_tooltip then game:tooltipDisplayAtMap(mz.tx or (self.last_display_x + mz.x2), mz.ty or (self.last_display_y + mz.y1), str) end
end

function _M:moveSel(i, j)
	local match = nil

	if self.select_only then
		local row = self.tree[self.selected_item and self.sel_i or 1]
		if not row then return end
		-- Header and first node both use mousezone column 1.
		local col = (not self.selected_item or self.selected_item == row) and 0 or self.sel_j
		if not self.selected_item and i ~= 0 then
			for _, first in ipairs(self.tree) do
				if not self.dont_select_top and first.text_status then match = first
				elseif first.shown then match = first.nodes[1] end
				if match then break end
			end
		elseif self.dont_select_top then
			row = self.tree[util.bound(self.sel_i + i, 1, #self.tree)]
			match = row.nodes[1]
		elseif i == 0 then
			if row.shown then match = row.nodes[util.bound(col + j, 1, #row.nodes)] end
		elseif i > 0 and col == 0 and row.shown and #row.nodes > 0 then
			match = row.nodes[1]
		elseif i < 0 and col > 0 then
			match = row
		else
			local next_row = self.tree[self.sel_i + i]
			if next_row then match = i < 0 and next_row.shown and next_row.nodes[1] or next_row end
		end
		if not match then return end
		self:selectByIdentity(getItemIdentity(match))
	elseif i == 0 then
		local t = self.tree[self.sel_i]
		if t.nodes then
			self.sel_j = util.bound(self.sel_j + j, 1, #t.nodes)
			match = t.nodes[self.sel_j]
		end
	elseif i == 1 then
		local t = self.tree[self.sel_i]
		if t.shown and self.sel_j == 0 and t.nodes and #t.nodes > 0 then
			self.sel_j = 1
			match = t.nodes[1]
		else
			self.sel_i = util.bound(self.sel_i + i, 1, #self.tree)
			self.sel_j = 0
			local t = self.tree[self.sel_i]
			match = t
		end
	elseif i == -1 then
		local t = self.tree[self.sel_i]
		if t.shown and self.sel_j > 0 and t.nodes and #t.nodes > 0 then
			self.sel_j = 0
			match = t
		else
			self.sel_i = util.bound(self.sel_i + i, 1, #self.tree)
			local t = self.tree[self.sel_i]
			if t.shown and t.nodes and #t.nodes > 0 then
				self.sel_j = 1
				match = t.nodes[1]
			else
				self.sel_j = 0
				match = t
			end
		end
	end

	for i = 1, #self.mousezones do
		local mz = self.mousezones[i]
		if mz.item == match then self:_setSelectionFromMousezone(mz) break end
	end

	local bounds = self.item_bounds and self.item_bounds[match]
	if self.scrollbar and self.last_input_was_keyboard and bounds then
		local item_top, item_bottom = bounds[1], bounds[2]
		local pos = self.scrollbar.pos
		if item_top < pos then pos = item_top
		elseif item_bottom > pos + self.h then pos = math.min(item_top, item_bottom - self.h) end
		self:setScrollPos(pos)
	elseif self.scrollbar and self.last_input_was_keyboard then
		local pos = 0
		for i = 1, #self.tree do
			local tree = self.tree[i]
			pos = pos + tree.h
			-- we've reached selected row
			if self.sel_i == i then
				-- check if it was visible if not go scroll over there
				if pos - tree.h < self.scrollbar.pos then self.scrollbar.pos = util.minBound(pos - tree.h, 0, self.scrollbar.max)
				elseif pos > self.scrollbar.pos + self.h then self.scrollbar.pos = util.minBound(pos - self.h, 0, self.scrollbar.max)
				end
				break
			end
		end
	end

	if self.select_only then self:commitSelection(match) else self:updateTooltip() end
end

function _M:drawItem(item)
	if item.stat then
		local str = item:status():toString()
		local d = self.font:draw(str, self.font:size(str), 255, 255, 255, true)[1]
		item.text_status = d
	elseif item.type_stat then
		local str = item.name:toString()
		self.font:setStyle("bold")
		local d = self.font:draw(str, self.font:size(str), 255, 255, 255, true)[1]
		self.font:setStyle("normal")
		item.text_status = d
	elseif item.talent then
		local str = item:status():toString()
		local d = self.font:draw(str, self.font:size(str), 255, 255, 255, true)[1]
		item.text_status = d
	elseif item.type then
		local str = item:rawname():toString()
		local c = item:color()
		local mobile = util and util.isMobileUI and util.isMobileUI()
		if mobile then
			local title_str = item.mobile_title and util.getval(item.mobile_title, item) or str
			if type(title_str) == "table" and title_str.toString then title_str = title_str:toString() end
			title_str = tostring(title_str or "")
			local badge_str = item.mobile_badge and util.getval(item.mobile_badge, item) or nil
			if badge_str == nil then
				local base, mult = title_str:match("^(.-)%s*%((x[%d%.]+)%)$")
				if base and mult then
					title_str = base
					badge_str = mult
				end
			elseif type(badge_str) == "table" and badge_str.toString then
				badge_str = badge_str:toString()
			end
			local bc = item.mobile_badge_color and util.getval(item.mobile_badge_color, item) or c
			local sb_w = (self.scrollbar and self.scrollbar.w) or 0
			local cross_w = ((not self.no_cross) and self.plus) and (self.plus.w + 3) or 0
			local hdr_avail_w = math.max(16, self.w - sb_w - 2)
			local badge_d = nil
			local badge_w = 0
			if badge_str and badge_str ~= "" then
				self.font:setStyle("bold")
				local bw = self.font:size(badge_str)
				badge_d = self.font:draw(badge_str, math.max(1, bw), bc[1], bc[2], bc[3], true)[1]
				self.font:setStyle("normal")
				badge_w = (badge_d and badge_d.w) or 0
			end
			local badge_gap = (badge_w > 0) and 4 or 0
			local max_badge_w = math.max(16, math.floor((hdr_avail_w - cross_w) * 0.45))
			local eff_badge_w = math.min(badge_w, max_badge_w)
			local avail_name_w = math.max(12, hdr_avail_w - cross_w - eff_badge_w - badge_gap)
			self.font:setStyle("bold")
			local trunc_title = truncateToPixelWidth(self.font, title_str, avail_name_w)
			local tw = math.max(1, self.font:size(trunc_title))
			local d = self.font:draw(trunc_title, tw, c[1], c[2], c[3], true)[1]
			self.font:setStyle("normal")
			item.text_status = d
			item.badge_status = badge_d
			item._mobile_hdr_avail_w = hdr_avail_w
			item._mobile_avail_name_w = avail_name_w
			item._mobile_max_badge_w = max_badge_w
		else
			self.font:setStyle("bold")
			local d = self.font:draw(str, self.font:size(str), c[1], c[2], c[3], true)[1]
			self.font:setStyle("normal")
			item.text_status = d
			item.badge_status = nil
			if ((not self.no_cross) and self.plus.w + 3 or 0) + item.text_status.w > self.w - (self.scrollbar and self.scrollbar.sel.w * 0.8 or 0) + 10 then
				item.text_status.display_offset = { x_dir = 0, x = 0 }
			end
		end
	end
end

function _M:on_focus_change(status)
	--remember scrollbar
	local old_pos
	if self.scrollbar then old_pos = self.scrollbar.pos end
	self.last_input_was_keyboard = true
	if status then
		self.prev_item = nil
		self.focus_decay = focus_decay_max * 32
		if not self.select_only and not self.last_mz then
			for i = 1, #self.tree do
				local tree = self.tree[i]
				if tree.text_status then
					self.sel_i = i
					self.sel_j = 0
					self:moveSel(0, 0)
					break
				end
				if tree.shown then
					for j = 1, #tree.nodes do
						self.sel_i = i
						self.sel_j = j
						self:moveSel(0, 0)
						break
					end
				end
			end
		end
	end
	if self.scrollbar then self.scrollbar.pos = old_pos end
end


function _M:redrawAllItems()
	for i = 1, #self.tree do
		local tree = self.tree[i]
		self:drawItem(tree)
		for j = 1, #tree.nodes do
			local tal = tree.nodes[j]
			if not tal.texture then tal.texture = self.tiles:loadImage(tal.entity.image):glTexture() end
			self:drawItem(tal)
		end
	end

	-- calculate each tree items height
	self:recalcHeights()
	if self.last_mz ~= nil or self.selected_kind ~= nil then
		self._selection_dirty = true
	end
	self.last_scroll = nil
end

function _M:on_select(item, force)
	if self.prev_item == item and not force then return end
	local str, fx, fy = self.tooltip(item)
	local tx,ty = fx or (self.last_display_x + self.last_mz.x2), fy or (self.last_display_y + self.last_mz.y1)
	if not self.no_tooltip then game:tooltipDisplayAtMap(tx, ty, str) end
	self.prev_item = item
end

function _M:display(x, y, nb_keyframes, screen_x, screen_y)
	self.last_display_bx = x
	self.last_display_by = y
	self.last_display_x = screen_x
	self.last_display_y = screen_y

	if self.focus_decay then
		core.display.drawQuad(x, y, self.w, self.h, 255, 255, 255, self.focus_decay * self.one_by_focus_decay)
		self.focus_decay = self.focus_decay - nb_keyframes * 64
		if self.focus_decay <= 0 then self.focus_decay = nil end
	end

	if self.scrollbar then
		local tmp_pos = self.scrollbar.pos
		self.scrollbar.pos = util.minBound(self.scrollbar.pos + self.scroll_inertia, 0, self.scrollbar.max)
		if self.scroll_inertia > 0 then self.scroll_inertia = math.max(self.scroll_inertia - 1, 0)
		elseif self.scroll_inertia < 0 then self.scroll_inertia = math.min(self.scroll_inertia + 1, 0)
		end
		if self.scrollbar.pos == 0 or self.scrollbar.pos == self.scrollbar.max then self.scroll_inertia = 0 end
	end

	local mz = {}
	local rebuilding_mz = (not self.scrollbar or self.last_scroll ~= self.scrollbar.pos or #self.mousezones == 0 or self._selection_dirty)
	if rebuilding_mz then self.mousezones = mz end

	local dx, dy = 0, self.scrollbar and -self.scrollbar.pos or 0
	local bdx, bdy = dx, dy
	local sb_w = (self.scrollbar and self.scrollbar.w) or 0
	local mobile = util and util.isMobileUI and util.isMobileUI()

	core.display.glScissor(true, screen_x, screen_y, self.w, self.h)

	local drew_sel_before = false
	if self.last_mz and not self._selection_dirty then
		self:drawFrame(self.focused and self.frame_sel or self.frame_usel, dx+x+self.last_mz.x1-2, dy+y+self.last_mz.y1-2, 1, 1, 1, 1, self.last_mz.x2-self.last_mz.x1+4, self.last_mz.y2-self.last_mz.y1+4)
		drew_sel_before = true
	end

	self.max_display = 1
	for i = 1, #self.tree do
		local tree = self.tree[i]
 	
		if tree.text_status then
			local key = tree.text_status
			local cross = not tree.shown and self.plus or self.minus
			local hdr_h = math.max(key.h + 4, self.header_min_h)
			local hdr_hit_w
			if mobile then
				hdr_hit_w = math.max(1, self.w - sb_w)
			else
				hdr_hit_w = self.select_only and math.max(cross.w + 3 + key.w, self.w - sb_w) or (cross.w + 3 + key.w)
			end
			local hdr_hit_h = math.max(cross.h, key.h, self.header_min_h)
			local text_oy = math.floor(math.max(0, hdr_h - 4 - key.h) / 2)
			local row_left_x = dx + x

			mz[#mz+1] = {i=i,j=1, name=tree.name, item=tree, x1=dx-bdx, y1=dy-bdy, x2=dx-bdx+hdr_hit_w, y2=dy-bdy+hdr_hit_h}

			if not self.no_cross then
				cross.t:toScreenFull(dx+x, dy+y + text_oy + (-cross.h + key.h) / 2, cross.w, cross.h, cross.tw, cross.th)
				dx = dx + cross.w + 3
			end

			if mobile then
				local hdr_avail_w = tree._mobile_hdr_avail_w or math.max(16, self.w - sb_w - 2)
				local avail_name_w = tree._mobile_avail_name_w or math.max(12, hdr_avail_w - (dx - bdx))
				local name_x = dx + x
				if self.shadow then drawScaledTex(key, name_x + 2, dy+y + text_oy + 2, avail_name_w, hdr_h, 0, 0, 0, self.shadow) end
				local drawn_name_w = drawScaledTex(key, name_x, dy+y + text_oy, avail_name_w, hdr_h)
				local badge_x, badge_w = nil, 0
				if tree.badge_status then
					local bkey = tree.badge_status
					local min_badge_x = name_x + drawn_name_w + 4
					local rem_badge_w = (row_left_x + hdr_avail_w) - min_badge_x
					if rem_badge_w >= 8 then
						local max_bw = math.min(tree._mobile_max_badge_w or bkey.w, rem_badge_w)
						local eff_bw = math.min(bkey.w or 0, max_bw)
						badge_x = math.max(min_badge_x, row_left_x + hdr_avail_w - eff_bw)
						local max_fit_bw = math.max(1, (row_left_x + hdr_avail_w) - badge_x)
						local badge_oy = math.floor(math.max(0, hdr_h - 4 - (bkey.h or key.h)) / 2)
						if self.shadow then drawScaledTex(bkey, badge_x + 2, dy+y + badge_oy + 2, max_fit_bw, hdr_h, 0, 0, 0, self.shadow) end
						badge_w = drawScaledTex(bkey, badge_x, dy+y + badge_oy, max_fit_bw, hdr_h)
					end
				end
				tree._last_header_layout = {
					row_x = row_left_x,
					avail_w = hdr_avail_w,
					name_x = name_x,
					name_w = drawn_name_w,
					badge_x = badge_x,
					badge_w = badge_w,
				}
			else
				if self.shadow then key._tex:toScreenFull(dx+x + 2, dy+y + text_oy + 2, key.w, key.h, key._tex_w, key._tex_h, 0, 0, 0, self.shadow) end
				key._tex:toScreenFull(dx+x, dy+y + text_oy, key.w, key.h, key._tex_w, key._tex_h)
			end
			dy = dy + hdr_h
		end

		local addh = 0
		local row_addh = 0
		local row_has_node = false
		local avail_w = nil
		if mobile then
			dx, avail_w = self:_mobileRowMetrics(tree)
		elseif self.center_single and tree.shown and #tree.nodes == 1 then
			dx = math.max(0, math.floor((self.w - sb_w - self.frame_size) / 2))
		end
		local startdx = dx
		if tree.shown then for j = 1, #tree.nodes do
			local tal = tree.nodes[j]
			if mobile and row_has_node and (dx + self.frame_size > avail_w) then
				dx = startdx
				dy = dy + self.frame_size + row_addh + 4
				row_addh = 0
				row_has_node = false
			end
			row_has_node = true

			tal.entity:toScreen(self.tiles, dx+x + self.icon_offset, dy+y + self.icon_offset, self.icon_size, self.icon_size)
			local shadow = util.getval(tal.do_shadow, tal)
			local do_shadow = shadow and (core.browser and 2 or 3) or 1
			if shadow then
				core.display.drawQuad(dx+x + self.icon_offset, dy+y + self.icon_offset, self.icon_size, self.icon_size,
					0, 0, 0, type(shadow) == "number" and shadow or 200)
			end

			local rgb = tal:color()
			self:drawFrame(self.talent_frame, dx+x, dy+y, rgb[1]/255 / do_shadow, rgb[2]/255 / do_shadow, rgb[3]/255 / do_shadow, 1)

			local th = 0
			if tal.text_status then
				local key = tal.text_status
				if mobile then
					local cell_max_w = (self.center_single and #tree.nodes == 1) and math.max(self.frame_size, avail_w - 2) or (self.frame_size + math.max(0, self.frame_offset - 2))
					local eff_w = math.min(key.w, cell_max_w)
					local tx = dx + x + math.floor((self.frame_size - eff_w) / 2)
					if tx < x then tx = x end
					if tx + eff_w > x + avail_w then tx = math.max(x, x + avail_w - eff_w) end
					if self.shadow then drawScaledTex(key, tx + 2, dy+y + self.frame_size + 4, cell_max_w, nil, 0, 0, 0, self.shadow) end
					drawScaledTex(key, tx, dy+y + self.frame_size + 2, cell_max_w, nil)
				else
					if self.shadow then key._tex:toScreenFull(dx+x + (self.frame_size - key.w)/2 + 2, dy+y + self.frame_size + 4, key.w, key.h, key._tex_w, key._tex_h, 0, 0, 0, self.shadow) end
					key._tex:toScreenFull(dx+x + (self.frame_size - key.w)/2, dy+y + self.frame_size + 2, key.w, key.h, key._tex_w, key._tex_h)
				end
				th = key.h
				addh = key.h
				if th > row_addh then row_addh = th end
			end

			if mobile then
				local hit_text_h = th > 0 and (th + 2) or 0
				mz[#mz+1] = {i=i, j=j, name=tal.name, item=tal, x1=dx-bdx, y1=dy-bdy, x2=dx+self.frame_size-bdx, y2=dy-bdy+self.frame_size+hit_text_h}
				if tal.break_line then
					dx = startdx
					dy = dy + self.frame_size + row_addh + 4
					row_addh = 0
					row_has_node = false
				else
					dx = dx + self.frame_size + self.frame_offset
				end
			else
				mz[#mz+1] = {i=i, j=j, name=tal.name, item=tal, x1=dx-bdx, y1=dy-bdy, x2=dx+self.frame_size-bdx, y2=dy-bdy+self.frame_size+addh}
				if tal.break_line then
					dx = startdx
					dy = dy + self.frame_size + addh + 8
				else
					dx = dx + self.frame_size + self.frame_offset
					addh = addh + self.frame_size
				end
			end
		end end
		--self.max_display = i - self.scroll + 1
		dx = 0
		if mobile then
			if row_has_node then
				dy = dy + self.frame_size + row_addh
			end
		else
			dy = dy + addh
		end
		dy = dy + self.row_gap
		if dy >= self.h then break end
	end

	if rebuilding_mz then
		if self.last_mz ~= nil or self._selection_dirty or self._selection_offscreen then
			self:rebindLastMousezone()
		end
		self._selection_dirty = false
		if not drew_sel_before and self.last_mz then
			self:drawFrame(self.focused and self.frame_sel or self.frame_usel, bdx+x+self.last_mz.x1-2, bdy+y+self.last_mz.y1-2, 1, 1, 1, 1, self.last_mz.x2-self.last_mz.x1+4, self.last_mz.y2-self.last_mz.y1+4)
		end
	end

	core.display.glScissor(false)

	if self.scrollbar then
		local mobile = util and util.isMobileUI and util.isMobileUI()
		if (self.focused or mobile) and (not mobile or self.max_h > self.h) then
			self.scrollbar:display(x + self.w - self.scrollbar.w, y)
		end
		if self.focused or mobile then
			self.last_scroll = self.scrollbar.pos
		end
	end
end
