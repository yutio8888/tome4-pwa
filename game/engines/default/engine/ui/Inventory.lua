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
local Button = require "engine.ui.Button"
local Focusable = require "engine.ui.Focusable"
local ImageList = require "engine.ui.ImageList"
local ListColumns = require "engine.ui.ListColumns"
local KeyBind = require "engine.KeyBind"
local UIGroup = require "engine.ui.UIGroup"

--- A generic inventory, with possible tabs
-- @classmod engine.ui.Inventory
module(..., package.seeall, class.inherit(Base, Focusable, UIGroup))

function _M:init(t)
	self.inven = assert(t.inven, "no inventory inven")
	self.actor = assert(t.actor, "no inventory actor")
	self.w = assert(t.width, "no inventory width")
	self.h = assert(t.height, "no inventory height")
	self.tabslist = t.tabslist
	self.columns = t.columns
	self.filter = t.filter
	self.fct = t.fct
	self.on_select = t.select
	self.on_select_tab = t.select_tab
	self.on_drag = t.on_drag
	self.on_drag_end = t.on_drag_end
	self.on_focus_change = t.on_focus_change
	self.special_bg = t.special_bg
	self.default_last_tabs = t.default_last_tabs
	self.click_select = t.click_select
	self.mobile_preview = t.mobile_preview
	self.single_row_tabs = t.single_row_tabs and true or false
	self.hide_columns = t.hide_columns and true or false
	self.item_height = t.item_height
	self.mobile_min_row_dp = t.mobile_min_row_dp
	self.sort_cycle_btn = t.sort_cycle_btn and true or false
	self.hide_multi_btn = t.hide_multi_btn and true or false
	self.item_name_decorator = t.item_name_decorator
	self.on_before_generate_list = t.on_before_generate_list

	self._last_x, _last_y, self._last_ox, self._last_oy = 0, 0, 0, 0

	if self.tabslist == nil and self.default_tabslist then
		if type(self.default_tabslist) == "function" then self.tabslist = self.default_tabslist(self)
		else self.tabslist = self.default_tabslist
		end
	end

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.uis = {}

	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	local dp_fn = (util and util.dp) or function(v) return v end
	self.b_mobile_multi = nil
	self.b_mobile_sort = nil
	self.b_mobile_tabs_overflow = nil
	self.b_mobile_tabs_prev = nil
	self.b_mobile_tabs_next = nil
	self._overflow_tabs = nil
	self._all_tabs_selected = false
	self._tabs_bar_h = 0
	if self.tabslist then
		if mobile and self.single_row_tabs then
			self.mobile_multi_select = self.mobile_multi_select and true or false
			self._mobile_multi_compact = true
			self.mobile_sort_idx = self.mobile_sort_idx or 1

			local tab_tile = math.max(22, math.min(math.floor(dp_fn(26)), math.max(22, math.floor(self.h * 0.22))))
			local tab_pad = math.max(2, math.min(math.floor(dp_fn(3)), 4))
			local tab_row_step = tab_tile + tab_pad
			local ctrl_gap = 2
			local multi_w = (not self.hide_multi_btn and self.w >= 110) and math.max(28, math.min(math.floor(dp_fn(34)), math.floor(self.w * 0.18))) or 0
			local sort_w = (self.sort_cycle_btn and self.w >= 140) and math.max(28, math.min(math.floor(dp_fn(38)), math.floor(self.w * 0.20))) or 0
			local right_ctrls_w = (multi_w > 0 and (multi_w + ctrl_gap) or 0) + (sort_w > 0 and (sort_w + ctrl_gap) or 0)
			local avail_tabs_w = math.max(0, self.w - right_ctrls_w)
			local fit_all = math.floor(avail_tabs_w / tab_row_step)

			-- Before overflowing into [...+N], try slightly shrinking tab_tile (down to a clean floor)
			-- so all vanilla category tabs fit cleanly on one single row with zero overflow.
			if #self.tabslist > 0 and fit_all < #self.tabslist then
				local min_tile = math.max(20, math.min(tab_tile, math.floor(dp_fn(21))))
				local shrink_pad = 2
				local shrink_tile = math.min(tab_tile, math.floor(avail_tabs_w / #self.tabslist) - shrink_pad)
				if shrink_tile >= min_tile and #self.tabslist * (shrink_tile + shrink_pad) <= avail_tabs_w then
					tab_tile = shrink_tile
					tab_pad = shrink_pad
					tab_row_step = tab_tile + tab_pad
					fit_all = math.floor(avail_tabs_w / tab_row_step)
				end
			end

			local visible_tabs = self.tabslist
			local ov_w = 0
			if #self.tabslist > 1 and fit_all < #self.tabslist then
				ov_w = math.max(28, math.min(math.floor(dp_fn(38)), math.floor(self.w * 0.18)))
				local direct_tabs_w = math.max(tab_row_step, avail_tabs_w - ov_w - ctrl_gap)
				local vis_n = math.max(1, math.min(#self.tabslist - 1, math.floor(direct_tabs_w / tab_row_step)))
				local transmo_idx, all_idx = nil, nil
				for i = 1, #self.tabslist do
					local td = self.tabslist[i]
					if not all_idx and (td.filter == "all" or td.kind == "all") then
						all_idx = i
					elseif not transmo_idx and td.kind == "transmo" then
						transmo_idx = i
					end
				end
				-- Always pin both transmo and all directly on the visible row (or all when vis_n == 1),
				-- preserving natural relative order and overflowing only lower-priority tabs.
				local pinned = {}
				local is_pinned = {}
				if vis_n == 1 then
					if all_idx then
						is_pinned[all_idx] = true
						pinned[#pinned + 1] = all_idx
					elseif transmo_idx then
						is_pinned[transmo_idx] = true
						pinned[#pinned + 1] = transmo_idx
					end
				else
					if transmo_idx then
						is_pinned[transmo_idx] = true
						pinned[#pinned + 1] = transmo_idx
					end
					if all_idx then
						is_pinned[all_idx] = true
						pinned[#pinned + 1] = all_idx
					end
				end
				local chosen = {}
				local need_fill = math.max(0, vis_n - #pinned)
				for i = 1, #self.tabslist do
					if need_fill <= 0 then break end
					if not is_pinned[i] then
						chosen[i] = true
						need_fill = need_fill - 1
					end
				end
				for i = 1, #pinned do
					chosen[pinned[i]] = true
				end
				visible_tabs = {}
				self._overflow_tabs = {}
				for i = 1, #self.tabslist do
					if chosen[i] then
						visible_tabs[#visible_tabs + 1] = self.tabslist[i]
					else
						self._overflow_tabs[#self._overflow_tabs + 1] = { idx = i, data = self.tabslist[i], selected = false }
					end
				end
			end

			local tabs_w = math.max(tab_row_step, #visible_tabs * tab_row_step)
			if #visible_tabs > 0 and self.h >= tab_row_step + 40 then
				self.c_tabs = ImageList.new{width=tabs_w, height=tab_row_step, tile_w=tab_tile, tile_h=tab_tile, padding=tab_pad, force_size=true, selection="ctrl-multiple", scrollbar=nil, list=visible_tabs,
					fct=function(item, button)
						local is_all = item and item.data and item.data.filter == "all"
						local multi_active = (self.mobile_multi_select == true) or (core and core.key and core.key.modState and core.key.modState("ctrl"))
						if not is_all then
							if multi_active and self._all_tabs_selected then
								if self.c_tabs then self.c_tabs:clearSelection() end
								if self._overflow_tabs then
									for _, ov in ipairs(self._overflow_tabs) do ov.selected = false end
								end
								if item then item.selected = true end
							elseif not multi_active and self._overflow_tabs then
								for _, ov in ipairs(self._overflow_tabs) do ov.selected = false end
							end
						end
						self:generateList()
						self:refreshMobileOverflowLabel()
					end,
					on_select=function(item, how) self:selectTab(item, how) end
				}
				self.c_tabs.mobile_multi_select = self.mobile_multi_select
				if self.c_tabs.dlist and #self.c_tabs.dlist > 1 and #(self.c_tabs.dlist[#self.c_tabs.dlist] or {}) == 0 then
					table.remove(self.c_tabs.dlist)
					self.c_tabs.max = #self.c_tabs.dlist
				end
				self.c_tabs.nb_h = 0
				self.c_tabs.h = tab_row_step
			else
				self.c_tabs = nil
			end

			if self.c_tabs then
				if self.default_last_tabs and not _M._last_tabs then
					self:updateTabFilterList({{data={filter=self.default_last_tabs}}})
					for i = 1, #self.tabslist do if self.tabslist[i].kind == self.default_last_tabs then _M._last_tabs_i = i end end
				end

				self.c_tabs.no_keyboard_focus = true

				local found_tab = false
				if _M._last_tabs then
					local sel_all = _M._last_tabs.all
					local last_kinds = {}
					for _, lt in ipairs(_M._last_tabs) do if lt.kind then last_kinds[lt.kind] = true end end
					for j, row in ipairs(self.c_tabs.dlist) do for i, item in ipairs(row) do
						if (sel_all and item.data.filter ~= "all") or (not sel_all and last_kinds[item.data.kind]) then
							item.selected = true
							found_tab = true
							self.c_tabs.sel_i, self.c_tabs.sel_j = i, j
						elseif sel_all and item.data.filter == "all" then
							item.selected = false
							_M._last_tabs_i = i
						end
					end end
					if self._overflow_tabs then
						for _, ov in ipairs(self._overflow_tabs) do
							if (sel_all and ov.data.filter ~= "all") or (not sel_all and last_kinds[ov.data.kind]) then
								ov.selected = true
								found_tab = true
							end
						end
					end
					if sel_all then self._all_tabs_selected = true end
				end
				if not found_tab and self.c_tabs.dlist and self.c_tabs.dlist[1] and self.c_tabs.dlist[1][1] then
					self.c_tabs.sel_i, self.c_tabs.sel_j = 1, 1
					self.c_tabs.dlist[1][1].selected = true
				end

				local bar_h = tab_row_step
				local pending = {}
				local rx = self.w
				if sort_w > 0 then
					self.b_mobile_sort = Button.new{
						text = self:getMobileSortLabel(),
						width = math.max(10, sort_w - 16),
						height = tab_row_step,
						fct = function() self:cycleMobileSort() end,
					}
					local bw = self.b_mobile_sort.w or sort_w
					rx = math.max(0, rx - bw)
					if self.b_mobile_sort.mouse then
						self.b_mobile_sort.mouse.delegate_offset_x = rx
						self.b_mobile_sort.mouse.delegate_offset_y = 0
					end
					bar_h = math.max(bar_h, self.b_mobile_sort.h or tab_row_step)
					pending[#pending + 1] = { x = rx, y = 0, ui = self.b_mobile_sort }
					rx = math.max(0, rx - ctrl_gap)
				end
				if multi_w > 0 then
					self.b_mobile_multi = Button.new{
						text = self:getMobileMultiLabel(),
						width = math.max(10, multi_w - 16),
						height = tab_row_step,
						fct = function() self:toggleMobileMultiSelect() end,
					}
					local bw = self.b_mobile_multi.w or multi_w
					rx = math.max(0, rx - bw)
					if self.b_mobile_multi.mouse then
						self.b_mobile_multi.mouse.delegate_offset_x = rx
						self.b_mobile_multi.mouse.delegate_offset_y = 0
					end
					bar_h = math.max(bar_h, self.b_mobile_multi.h or tab_row_step)
					pending[#pending + 1] = { x = rx, y = 0, ui = self.b_mobile_multi }
					rx = math.max(0, rx - ctrl_gap)
				end
				if self._overflow_tabs and ov_w > 0 then
					self.b_mobile_tabs_overflow = Button.new{
						text = self:getMobileOverflowLabel(),
						width = math.max(10, ov_w - 16),
						height = tab_row_step,
						fct = function() self:openMobileOverflowTabsPopup() end,
					}
					local bw = self.b_mobile_tabs_overflow.w or ov_w
					rx = math.max(0, rx - bw)
					if self.b_mobile_tabs_overflow.mouse then
						self.b_mobile_tabs_overflow.mouse.delegate_offset_x = rx
						self.b_mobile_tabs_overflow.mouse.delegate_offset_y = 0
					end
					bar_h = math.max(bar_h, self.b_mobile_tabs_overflow.h or tab_row_step)
					pending[#pending + 1] = { x = rx, y = 0, ui = self.b_mobile_tabs_overflow }
					rx = math.max(0, rx - ctrl_gap)
				end
				-- Clamp c_tabs width if right buttons grew wider than estimated
				if self.c_tabs.w > rx and rx >= tab_row_step then
					self.c_tabs.w = rx
				end
				local tabs_y = math.max(0, math.floor((bar_h - self.c_tabs.h) / 2))
				if self.c_tabs.mouse then
					self.c_tabs.mouse.delegate_offset_x = 0
					self.c_tabs.mouse.delegate_offset_y = tabs_y
				end
				self._tabs_bar_h = bar_h
				self.uis[#self.uis+1] = {x=0, y=tabs_y, ui=self.c_tabs}
				self._pending_tab_ctrls = (#pending > 0) and pending or nil
				self.c_tabs.on_focus_change = function(ui_self, status)
					if status == true then
						local item = ui_self.dlist[ui_self.sel_j] and ui_self.dlist[ui_self.sel_j][ui_self.sel_i]
						if self.on_select then self.on_select(item, true) end
					end
				end
			end
		else
			local tab_tile = mobile and math.max(28, math.min(36, math.floor(dp_fn(30)))) or 32
			local tab_pad = mobile and math.max(6, math.floor(dp_fn(6))) or 5
			local tab_row_step = tab_tile + tab_pad
			local tab_h = 36
			local mobile_rows = 1
			local max_tab_rows = nil
			local tabs_need_scroll = false
			local tabs_w = self.w
			local multi_w = 0
			local page_btn_w = 0
			if mobile then
				self.mobile_multi_select = self.mobile_multi_select and true or false
				-- Reserve compact Multi toggle on the right of the tab strip when width permits
				-- (preserve full tab width on ultra-narrow < 220px panes so tab columns aren't starved).
				if self.w >= 220 then
					multi_w = (self.w >= 280) and math.max(60, math.floor(dp_fn(64))) or math.max(44, math.floor(dp_fn(48)))
					self._mobile_multi_compact = (multi_w < 58)
					tabs_w = math.max(tab_row_step, self.w - multi_w - 4)
				end
				local nb_w = math.max(1, math.floor(tabs_w / tab_row_step))
				mobile_rows = math.max(1, math.ceil(#self.tabslist / nb_w))
				-- N203: Always reserve at least min_list_h for c_inven header + 1 row so c_inven height > 0
				local min_list_h = math.max(1, math.min(self.h - 1, math.max(64, (self.font_h or 16) * 3)))
				local max_tabs_h = math.max(0, self.h - min_list_h)
				max_tab_rows = math.floor(max_tabs_h / tab_row_step)
				local visible_rows = math.min(mobile_rows, max_tab_rows)
				tabs_need_scroll = (visible_rows < mobile_rows)
				if tabs_need_scroll and multi_w > 0 and (tabs_w - 58) >= tab_row_step then
					page_btn_w = 26
					tabs_w = math.max(tab_row_step, self.w - multi_w - page_btn_w * 2 - 8)
					nb_w = math.max(1, math.floor(tabs_w / tab_row_step))
					mobile_rows = math.max(1, math.ceil(#self.tabslist / nb_w))
					visible_rows = math.min(mobile_rows, max_tab_rows)
					tabs_need_scroll = (visible_rows < mobile_rows)
				end
				tab_h = visible_rows * tab_row_step
			end
			if not mobile or tab_h > 0 then
				self.c_tabs = ImageList.new{width=tabs_w, height=tab_h, tile_w=tab_tile, tile_h=tab_tile, padding=tab_pad, force_size=true, selection="ctrl-multiple", scrollbar=(mobile and tabs_need_scroll) or nil, list=self.tabslist,
					fct=function() self:generateList() end,
					on_select=function(item, how) self:selectTab(item, how) end
				}
				if mobile then
					self.c_tabs.mobile_multi_select = self.mobile_multi_select
					-- M12/N203: ImageList:display() iterates scroll..(scroll + nb_h) inclusive;
					-- clamp to max_tab_rows and reserve exact height so wrapped tabs never overlap c_inven header.
					local actual_rows = (self.c_tabs.dlist and #self.c_tabs.dlist > 0) and #self.c_tabs.dlist or mobile_rows
					if self.c_tabs.dlist and actual_rows > 1 and #(self.c_tabs.dlist[actual_rows] or {}) == 0 then
						actual_rows = actual_rows - 1
					end
					local visible_rows = math.min(actual_rows, max_tab_rows or actual_rows)
					self.c_tabs.nb_h = math.max(0, visible_rows - 1)
					self.c_tabs.h = visible_rows * tab_row_step
					if self.c_tabs.scrollbar then
						self.c_tabs.scrollbar.max = math.max(1, actual_rows - visible_rows + 1)
					end
				end
			else
				self.c_tabs = nil
			end

			if self.c_tabs then
				if self.default_last_tabs and not _M._last_tabs then
					self:updateTabFilterList({{data={filter=self.default_last_tabs}}})
					for i = 1, #self.tabslist do if self.tabslist[i].kind == self.default_last_tabs then _M._last_tabs_i = i end end
				end

				self.c_tabs.no_keyboard_focus = true

				local found_tab = false
				if _M._last_tabs then -- reselect previously selected tabs if possible
					local sel_all = _M._last_tabs.all
					local last_kinds = {}
					for _, lt in ipairs(_M._last_tabs) do if lt.kind then last_kinds[lt.kind] = true end end
					for j, row in ipairs(self.c_tabs.dlist) do for i, item in ipairs(row) do
						if sel_all or last_kinds[item.data.kind] then
							item.selected = true
							found_tab = true
							self.c_tabs.sel_i, self.c_tabs.sel_j = i, j
							if sel_all and item.data.filter=="all" then _M._last_tabs_i = i end
						end
					end end
				end
				if not found_tab then
					self.c_tabs.sel_i, self.c_tabs.sel_j = 1, 1
					self.c_tabs.dlist[1][1].selected = true
				end

				self._tabs_bar_h = self.c_tabs.h or 0
				self.uis[#self.uis+1] = {x=0, y=0, ui=self.c_tabs}
				if mobile and multi_w > 0 then
					local ctrl_h = math.min(self.c_tabs.h, math.max(28, tab_tile))
					local cx = tabs_w + 4
					self.b_mobile_multi = Button.new{
						text = self:getMobileMultiLabel(),
						width = math.max(16, multi_w - 16),
						height = ctrl_h,
						fct = function() self:toggleMobileMultiSelect() end,
					}
					if self.b_mobile_multi.mouse then
						self.b_mobile_multi.mouse.delegate_offset_x = cx
						self.b_mobile_multi.mouse.delegate_offset_y = 0
					end
					self._pending_tab_ctrls = { {x=cx, y=0, ui=self.b_mobile_multi} }
					cx = cx + (self.b_mobile_multi.w or multi_w) + 2
					if tabs_need_scroll and page_btn_w > 0 then
						self.b_mobile_tabs_prev = Button.new{
							text = "<",
							width = math.max(10, page_btn_w - 16),
							height = ctrl_h,
							fct = function() if self.c_tabs and self.c_tabs.pageScroll then self.c_tabs:pageScroll(-1) end end,
						}
						if self.b_mobile_tabs_prev.mouse then
							self.b_mobile_tabs_prev.mouse.delegate_offset_x = cx
							self.b_mobile_tabs_prev.mouse.delegate_offset_y = 0
						end
						self._pending_tab_ctrls[#self._pending_tab_ctrls + 1] = {x=cx, y=0, ui=self.b_mobile_tabs_prev}
						cx = cx + (self.b_mobile_tabs_prev.w or page_btn_w) + 2
						self.b_mobile_tabs_next = Button.new{
							text = ">",
							width = math.max(10, page_btn_w - 16),
							height = ctrl_h,
							fct = function() if self.c_tabs and self.c_tabs.pageScroll then self.c_tabs:pageScroll(1) end end,
						}
						if self.b_mobile_tabs_next.mouse then
							self.b_mobile_tabs_next.mouse.delegate_offset_x = cx
							self.b_mobile_tabs_next.mouse.delegate_offset_y = 0
						end
						self._pending_tab_ctrls[#self._pending_tab_ctrls + 1] = {x=cx, y=0, ui=self.b_mobile_tabs_next}
					end
				else
					self._pending_tab_ctrls = nil
				end
				self.c_tabs.on_focus_change = function(ui_self, status)
					if status == true then
						local item = ui_self.dlist[ui_self.sel_j] and ui_self.dlist[ui_self.sel_j][ui_self.sel_i]
						self.on_select(item, true)
					end
				end
			end
		end
	end

	local direct_draw = function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
		-- if there is object and is within visible bounds
		if core.display.FBOActive() and item.object and total_h + h > loffset_y and total_h < loffset_y + dest_area.h then
			local row_clip_top = math.max(0, loffset_y - total_h)
			local row_clip_bot = math.max(0, (total_h + h) - (loffset_y + dest_area.h))
			if mobile then
				local avail = math.min(math.floor((w or h) - 4), math.floor(h - 4))
				if avail <= 0 then return 0, 0, 0, 0, row_clip_top, row_clip_bot end
				local icon_s = avail
				local pad_x = math.floor(((w or icon_s) - icon_s) * 0.5)
				local pad_y = math.floor((h - icon_s) * 0.5)
				local icon_top = total_h + pad_y
				local icon_bot = icon_top + icon_s
				if icon_bot > loffset_y and icon_top < loffset_y + dest_area.h then
					local clip_top = math.max(0, loffset_y - icon_top)
					local clip_bot = math.max(0, icon_bot - (loffset_y + dest_area.h))
					local draw_h = icon_s - clip_top - clip_bot
					if draw_h > 0 then
						local texture = item.object:getEntityFinalTexture(nil, icon_s, icon_s)
						if not texture then return 0, 0, 0, 0, 0, 0 end
						local draw_y = y + math.max(0, pad_y - row_clip_top)
						texture:toScreenPrecise(x + pad_x, draw_y, icon_s, draw_h, 0, 1, clip_top / icon_s, (icon_s - clip_bot) / icon_s)
					end
				end
				return icon_s, icon_s, 0, 0, row_clip_top, row_clip_bot
			end
			-- get entity texture with everything it has i.e particles
			local texture = item.object:getEntityFinalTexture(nil, h, h)
			if not texture then return 0, 0, 0, 0, 0, 0 end
			local one_by_tex_h = 1 / h
			texture:toScreenPrecise(x, y, h, h - row_clip_top - row_clip_bot, 0, 1, row_clip_top * one_by_tex_h, (h - row_clip_bot) * one_by_tex_h)
			return h, h, 0, 0, row_clip_top, row_clip_bot
		end
		return 0, 0, 0, 0, 0, 0
	end

	local default_cols
	if mobile then
		local icon_col_w = math.max(36, math.floor((util.dp and util.dp(36)) or 36))
		default_cols = {
			{name=_t"", width={icon_col_w,"fixed"}, display_prop="object", sort="sortname", direct_draw=direct_draw},
			{name=_t"Inventory", width=72, display_prop="name", sort="sortname"},
			{name=_t"Category", width=20, display_prop="cat", sort="cat"},
			{name=_t"Enc.", width=8, display_prop="encumberance", sort="encumberance"},
		}
	else
		default_cols = {
			{name=_t"", width={33,"fixed"}, display_prop="char", sort="id"},
			{name=_t"", width={24,"fixed"}, display_prop="object", sort="sortname", direct_draw=direct_draw},
			{name=_t"Inventory", width=72, display_prop="name", sort="sortname"},
			{name=_t"Category", width=20, display_prop="cat", sort="cat"},
			{name=_t"Enc.", width=8, display_prop="encumberance", sort="encumberance"},
		}
		if core.browser and not self.columns then
			-- A percentage alone can wrap the last glyph of the translated
			-- heading under the scrollbar. Preserve padding on both sides.
			local enc = math.ceil(self.font_bold:size(_t"Enc.")) + 14
			default_cols[5].width = {math.max(enc, math.floor((self.w-57)*0.08)), "fixed"}
			default_cols[3].width, default_cols[4].width = 78, 22
		end
	end

	local list_top_y = (self._tabs_bar_h and self._tabs_bar_h > 0) and self._tabs_bar_h or (self.c_tabs and self.c_tabs.h or 0)
	self.c_inven = ListColumns.new{width=self.w, height=math.max(1, self.h - list_top_y), sortable=true, scrollbar=true, click_select=self.click_select, mobile_preview=self.mobile_preview, hide_columns=self.hide_columns, item_height=self.item_height, mobile_min_row_dp=self.mobile_min_row_dp, columns=self.columns or default_cols, list={},
		fct=function(item, sel, button, event) if self.fct then self.fct(item, button, event) end end,
		select=self.on_select,
		on_drag=function(item) if self.on_drag then self.on_drag(item) end end,
		on_drag_end=function() if self.on_drag_end then self.on_drag_end() end end,
	}

	self.c_inven.mouse.delegate_offset_x = 0
	self.c_inven.mouse.delegate_offset_y = list_top_y

	self.uis[#self.uis+1] = {x=0, y=list_top_y, ui=self.c_inven}
	if self._pending_tab_ctrls then
		for i = 1, #self._pending_tab_ctrls do
			self.uis[#self.uis+1] = self._pending_tab_ctrls[i]
		end
		self._pending_tab_ctrls = nil
	end

	if mobile and self.single_row_tabs and self.sort_cycle_btn then
		self:applyMobileSort(true)
	end
	self:generateList()
	if mobile and self.single_row_tabs then
		self:refreshMobileOverflowLabel()
	end

	self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		self:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	end)
	if util and util.isMobileUI and util.isMobileUI() then
		self.touch_scroll = function(dy)
			if self.c_inven and self.c_inven.touchScroll then self.c_inven:touchScroll(dy) end
		end
	else
		self.touch_scroll = nil
	end
	local tab_wrap_max = (self.tabslist and #self.tabslist) or 1
	if self.single_row_tabs and self.c_tabs and self.c_tabs.dlist and self.c_tabs.dlist[1] and #self.c_tabs.dlist[1] > 0 then
		tab_wrap_max = #self.c_tabs.dlist[1]
	end
	self.key = self.c_inven.key
	self.key:addCommands{
		_TAB = function() if not self.c_tabs then return end self.c_tabs.sel_j = 1 self.c_tabs.sel_i = util.boundWrap(self.c_tabs.sel_i+1, 1, tab_wrap_max) self.c_tabs:onUse("left") self.c_tabs:onSelect("key") end,
	}
	self.key:addCommands{
		[{"_TAB","ctrl"}] = function() if not self.c_tabs then return end self.c_tabs.sel_j = 1 self.c_tabs.sel_i = util.boundWrap(self.c_tabs.sel_i-1, 1, tab_wrap_max) self.c_tabs:onUse("left", false) self.c_tabs:onSelect("key") end,
	}
	if self.tabslist and self.c_tabs then
		for i = 1, tab_wrap_max do
			self.key:addCommands{
				['_F'..i] = function() if not self.c_tabs then return end self.c_tabs.sel_j = 1 self.c_tabs.sel_i = i self.c_tabs:onUse("left") self.c_tabs:onSelect("key") end,
				[{'_F'..i,"ctrl"}] = function() if not self.c_tabs then return end self.c_tabs.sel_j = 1 self.c_tabs.sel_i = i self.c_tabs:onUse("left", true) self.c_tabs:onSelect("key") end,
			}
		end
	end

	self.c_inven:onSelect()
end

function _M:keyTrigger(c)
	if not self.focus_ui or not self.focus_ui.ui == self.c_inven then return end

	if self.inven_list.chars[c] then
		self.c_inven.sel = self.inven_list.chars[c]
		self.c_inven.key:triggerVirtual("ACCEPT")
	end
end

function _M:switchTab(filter)
	if not self.c_tabs then return end

	if self._overflow_tabs then
		for j, row in ipairs(self.c_tabs.dlist or {}) do
			for i, item in ipairs(row) do
				local d = item and item.data
				if d then
					for k, e in pairs(filter) do if d[k] == e then
						for _, ov in ipairs(self._overflow_tabs) do ov.selected = false end
						self.c_tabs.sel_j = j self.c_tabs.sel_i = i
						self.c_tabs:onUse("left", false)
						self.c_tabs:onSelect("key")
						self:refreshMobileOverflowLabel()
						return
					end end
				end
			end
		end
		for _, ov in ipairs(self._overflow_tabs) do
			local d = ov and ov.data
			if d then
				for k, e in pairs(filter) do if d[k] == e then
					self.c_tabs:clearSelection()
					for _, other in ipairs(self._overflow_tabs) do other.selected = false end
					ov.selected = true
					self._all_tabs_selected = (d.filter == "all")
					self:generateList()
					self:selectTab(ov, "key")
					self:refreshMobileOverflowLabel()
					return
				end end
			end
		end
		return
	end

	for i, d in ipairs(self.tabslist) do
		for k, e in pairs(filter) do if d[k] == e then
			self.c_tabs.sel_j = 1 self.c_tabs.sel_i = i
			self.c_tabs:onUse("left", false)
			self.c_tabs:onSelect("key")
			return
		end end
	end
end

function _M:selectTab(item, how)
	if self.on_select_tab then self.on_select_tab(item) end
	if how == "key" then self.c_inven:onSelect() end
end

function _M:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	-- Look for focus
	for i = 1, #self.uis do
		local ui = self.uis[i]
		if ui.ui.can_focus and bx >= ui.x and bx <= ui.x + ui.ui.w and by >= ui.y and by <= ui.y + ui.ui.h then
			self:setInnerFocus(i)

			-- Pass the event
			ui.ui.mouse:delegate(button, bx, by, xrel, yrel, bx, by, event)
			return
		end
	end
	self:no_focus()
end

function _M:keyEvent(...)
	if not self.focus_ui or not self.focus_ui.ui.key:receiveKey(...) then
		return KeyBind.receiveKey(self.key, ...)
	end
end

function _M:updateTabFilter()
	if not self.c_tabs then return end

	local list = self.c_tabs:getAllSelected()
	if self._overflow_tabs then
		for _, ov in ipairs(self._overflow_tabs) do
			if ov.selected then list[#list + 1] = ov end
		end
	end
	self:updateTabFilterList(list)
end

local MOBILE_SORT_MODES = {
	{
		id = "name_asc",
		en = "A-Z",
		zh = "A-Z",
		sort = "sortname",
		reverse = false,
	},
	{
		id = "name_desc",
		en = "Z-A",
		zh = "Z-A",
		sort = "sortname",
		reverse = true,
	},
	{
		id = "weight_asc",
		en = "Wt",
		zh = "重",
		sort = function(a, b)
			local ea, eb = a.encumberance or 0, b.encumberance or 0
			if ea ~= eb then return ea < eb end
			return tostring(a.sortname or "") < tostring(b.sortname or "")
		end,
		reverse = false,
	},
	{
		id = "category",
		en = "Cat",
		zh = "类",
		sort = function(a, b)
			local ca, cb = tostring(a.cat or ""), tostring(b.cat or "")
			if ca ~= cb then return ca < cb end
			return tostring(a.sortname or "") < tostring(b.sortname or "")
		end,
		reverse = false,
	},
}

function _M:getMobileSortMode()
	local idx = self.mobile_sort_idx or 1
	return MOBILE_SORT_MODES[idx] or MOBILE_SORT_MODES[1]
end

function _M:getMobileSortLabel()
	local mode = self:getMobileSortMode()
	local is_zh = util and util.isZhHans and util.isZhHans()
	return is_zh and mode.zh or mode.en
end

function _M:applyMobileSort(no_resort)
	local mode = self:getMobileSortMode()
	if self.c_inven then
		if self.c_inven.setSort then
			if no_resort then
				self.c_inven.custom_sort = mode.sort
				self.c_inven.sort_reverse = mode.reverse
			else
				self.c_inven:setSort(mode.sort, mode.reverse)
			end
		elseif not no_resort and self.c_inven.selectColumn then
			self.c_inven:selectColumn(1, false, mode.reverse)
		end
	end
	if self.b_mobile_sort then
		self.b_mobile_sort.text = self:getMobileSortLabel()
		if self.b_mobile_sort.generate then self.b_mobile_sort:generate() end
	end
end

function _M:cycleMobileSort()
	self.mobile_sort_idx = ((self.mobile_sort_idx or 1) % #MOBILE_SORT_MODES) + 1
	self:applyMobileSort(false)
end

function _M:getMobileOverflowActiveCount()
	if not self._overflow_tabs or self._all_tabs_selected then return 0 end
	local n = 0
	for _, ov in ipairs(self._overflow_tabs) do
		if ov.selected then n = n + 1 end
	end
	return n
end

function _M:getMobileOverflowLabel()
	local n = self:getMobileOverflowActiveCount()
	if n > 0 then
		return ("...+%d"):format(n)
	end
	return "..."
end

function _M:refreshMobileOverflowLabel()
	if not self.b_mobile_tabs_overflow then return end
	local lbl = self:getMobileOverflowLabel()
	if self.b_mobile_tabs_overflow.text ~= lbl then
		self.b_mobile_tabs_overflow.text = lbl
		if self.b_mobile_tabs_overflow.generate then self.b_mobile_tabs_overflow:generate() end
	end
end

function _M:openMobileOverflowTabsPopup()
	if not self._overflow_tabs or #self._overflow_tabs == 0 then return false end
	local Dialog = require "engine.ui.Dialog"
	local is_zh = util and util.isZhHans and util.isZhHans()
	local items = {}
	for _, ov in ipairs(self._overflow_tabs) do
		local d = ov.data or {}
		local base_lbl = tostring(d.desc or d.kind or "?")
		local active = ov.selected and not self._all_tabs_selected
		items[#items + 1] = {
			name = active and ("[*] " .. base_lbl) or base_lbl,
			ov = ov,
		}
	end
	local title = is_zh and "更多分类" or (_t and _t("Categories") or "Categories")
	local prompt = is_zh and "选择物品分类：" or (_t and _t("Choose a category:") or "Choose a category:")
	Dialog:listPopup(title, prompt, items, 260, 260, function(choice)
		if not choice or not choice.ov then return end
		local ov = choice.ov
		-- A parent may have rebuilt this inventory while the popup was open.
		if self.on_replaced_category then return self.on_replaced_category(ov.data and ov.data.kind) end
		if ov.data and ov.data.filter == "all" then
			if self.c_tabs and self.c_tabs.dlist then
				for _, row in ipairs(self.c_tabs.dlist) do
					for _, sub in ipairs(row) do sub.selected = sub.data and sub.data.filter ~= "all" end
				end
			end
			for _, other in ipairs(self._overflow_tabs) do
				other.selected = other.data and other.data.filter ~= "all"
			end
			if self.mobile_multi_select then self:toggleMobileMultiSelect(false) end
		elseif self.mobile_multi_select then
			if self._all_tabs_selected then
				if self.c_tabs then self.c_tabs:clearSelection() end
				for _, other in ipairs(self._overflow_tabs) do other.selected = false end
				ov.selected = true
			else
				ov.selected = not ov.selected
			end
		else
			if self.c_tabs then self.c_tabs:clearSelection() end
			for _, other in ipairs(self._overflow_tabs) do other.selected = false end
			ov.selected = true
		end
		self:generateList()
		self:selectTab(ov, "key")
		self:refreshMobileOverflowLabel()
	end)
	return true
end

function _M:getMobileMultiLabel()
	local is_zh = util and util.isZhHans and util.isZhHans()
	if self._mobile_multi_compact then
		if self.mobile_multi_select then
			return is_zh and "多*" or "M*"
		end
		return is_zh and "多" or "M"
	end
	if self.mobile_multi_select then
		local s = _t and _t("Multi: ON") or "Multi: ON"
		if s == "Multi: ON" and is_zh then return "多选:开" end
		return s
	end
	local s = _t and _t("Multi") or "Multi"
	if s == "Multi" and is_zh then return "多选" end
	return s
end

function _M:toggleMobileMultiSelect(force_state)
	if force_state ~= nil then
		self.mobile_multi_select = force_state and true or false
	else
		self.mobile_multi_select = not self.mobile_multi_select
	end
	if self.c_tabs then
		self.c_tabs.mobile_multi_select = self.mobile_multi_select
	end
	if self.b_mobile_multi then
		self.b_mobile_multi.text = self:getMobileMultiLabel()
		if self.b_mobile_multi.generate then self.b_mobile_multi:generate() end
	end
end

-- A reflow can move the bag before display refreshes its cached origin.
function _M:findTouchTarget(lx, ly, screen_x, screen_y)
	if not self.uis then return nil end
	for i = 1, #self.uis do
		local entry = self.uis[i]
		local w = entry and entry.ui
		if w and not entry.hidden and w.w and w.h then
			local ex, ey = entry.x or 0, entry.y or 0
			if lx >= ex and lx <= ex + w.w and ly >= ey and ly <= ey + w.h then
				local ts = nil
				if type(w.touch_scroll) == "function" then
					ts = w.touch_scroll
				elseif type(w.touchScroll) == "function" and (w.scrollbar or w.scroll ~= nil or w.fh ~= nil) then
					ts = function(dy, dx) return w:touchScroll(dy, dx) end
				end
				return {
					widget = w,
					ui_entry = entry,
					owner = self,
					mouse = w.mouse,
					to_local = function(gx, gy)
						local ox = (screen_x or self._last_ox or 0) + ex
						local oy = (screen_y or self._last_oy or 0) + ey
						return gx - ox, gy - oy
					end,
					capture_key = w,
					touch_scroll = ts,
					allow_down = w.mouse and w.mouse.allow_down or false,
				}
			end
		end
	end
	return nil
end

function _M:updateTabFilterList(list)
	local checks = {}
	local is_all = false

	local function selectAllNonAll()
		if self.c_tabs and self.c_tabs.dlist then
			for _, row in ipairs(self.c_tabs.dlist) do
				for _, sub in ipairs(row) do
					sub.selected = sub.data and sub.data.filter ~= "all"
				end
			end
		end
		if self._overflow_tabs then
			for _, ov in ipairs(self._overflow_tabs) do
				ov.selected = ov.data and ov.data.filter ~= "all"
			end
		end
		local out = (self.c_tabs and self.c_tabs:getAllSelected()) or {}
		if self._overflow_tabs then
			for _, ov in ipairs(self._overflow_tabs) do
				if ov.selected then out[#out + 1] = ov end
			end
		end
		return out
	end

	-- Check if we selected all tabs (or cleared the last tab in multi-select mode)
	if #list == 0 and self.c_tabs and self.c_tabs.dlist then
		is_all = true
		list = selectAllNonAll()
	else
		for i, item in ipairs(list) do
			if item.data.filter == "all" then
				is_all = true
				list = selectAllNonAll()
				if self.mobile_multi_select then
					self:toggleMobileMultiSelect(false)
				end
				break
			end
		end
	end
	if not is_all and self.single_row_tabs and self.c_tabs and self.c_tabs.dlist then
		local total_non_all, sel_non_all = 0, 0
		for _, row in ipairs(self.c_tabs.dlist) do
			for _, sub in ipairs(row) do
				if sub.data and sub.data.filter ~= "all" then
					total_non_all = total_non_all + 1
					if sub.selected then sel_non_all = sel_non_all + 1 end
				end
			end
		end
		if self._overflow_tabs then
			for _, ov in ipairs(self._overflow_tabs) do
				if ov.data and ov.data.filter ~= "all" then
					total_non_all = total_non_all + 1
					if ov.selected then sel_non_all = sel_non_all + 1 end
				end
			end
		end
		if total_non_all > 0 and sel_non_all == total_non_all then
			is_all = true
		end
	end
	self._all_tabs_selected = is_all

	for i, item in ipairs(list) do
		if item.data.filter == "others" then
			local misc
			misc = function(o)
				-- Anything else
				for i, item in ipairs(self.tabslist) do
					if type(item.filter) == "function" and item.filter(o) then return false end
				end
				return true
			end
			checks[#checks+1] = misc
		elseif type(item.data.filter) == "function" then
			checks[#checks+1] = item.data.filter
		end
	end

	self.tab_filter = function(o)
		for i = 1, #checks do if checks[i](o) then return true end end
		return false
	end

	-- Save for next dialog
	if not self.dont_update_last_tabs then
		_M._last_tabs = self.c_tabs:getAllSelectedKeys()
		if not is_all then
			local i = 1
			for _, d in ipairs(_M._last_tabs) do
				i = math.max(i, d[2]) d.kind = self.c_tabs.dlist[d[1]][d[2]].data.kind
			end
			if self._overflow_tabs then
				for _, ov in ipairs(self._overflow_tabs) do
					if ov.selected and ov.data and ov.data.kind then
						_M._last_tabs[#_M._last_tabs + 1] = { kind = ov.data.kind }
					end
				end
			end
			_M._last_tabs_i = i
		else
			_M._last_tabs.all = true
			_M._last_tabs_i = #self.tabslist
		end
	end
end

function _M:generateList(no_update)
	if self.on_before_generate_list then self.on_before_generate_list(self) end
	self:updateTabFilter()

	-- Makes up the list
	self.inven_list = {}
	local list = self.inven_list
	local chars = {}
	local i = 1
	for item, o in ipairs(self.inven) do
		if (not self.filter or self.filter(o)) and (not self.tab_filter or self.tab_filter(o)) then
			local char = self:makeKeyChar(i)

			local enc = 0
			o:forAllStack(function(o) enc=enc+o.encumber end)

			local base_name = o:getName()
			local sortname = base_name:toString():removeColorCodes()
			local disp_name = self.item_name_decorator and self.item_name_decorator(o, base_name) or base_name

			list[#list+1] = { id=#list+1, char=char, name=disp_name, sortname=sortname, color=o:getDisplayColor(), object=o, inven=self.actor.INVEN_INVEN, item=item, cat=_t(o.subtype, "entity subtype"), encumberance=enc, special_bg=self.special_bg }
			chars[char] = #list
			i = i + 1
		end
	end
	list.chars = chars

	if not no_update then
		self.c_inven:setList(self.inven_list)
		if self._last_x then self:display(self._last_x, _last_y, 0, self._last_ox, self._last_oy) end
	end
end

function _M:display(x, y, nb_keyframes, ox, oy)
	self._last_x, _last_y, self._last_ox, self._last_oy = x, y, ox, oy

	-- UI elements
	for i = 1, #self.uis do
		local ui = self.uis[i]
		if not ui.hidden and ui.ui and ui.ui.display then ui.ui:display(x + ui.x, y + ui.y, nb_keyframes, ox + ui.x, oy + ui.y) end
	end
end
