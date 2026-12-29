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
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"

--- Show Quests
-- @classmod engine.dialogs.ShowQuests
module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function sanitizeDisplayName(name)
	return tostring(name or ""):gsub("#", "＃")
end

local function getMobileShowQuestsDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea())
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
	local max_w = math.max(160, math.floor(sw - pad_x * 2))
	local max_h = math.max(120, math.floor(sh - pad_y * 2))
	local dw = math.min(max_w, math.max(1, math.floor(sw * 0.94)))
	local dh = math.min(max_h, math.max(1, math.floor(sh * 0.92)))
	return dw, dh, sw, sh
end

function _M:_wrapSelectColumn()
	local base_selectColumn = self.c_list.selectColumn
	self.c_list.selectColumn = function(lc, col_i, force, reverse)
		local target = self.selected_item or (lc.list and lc.list[lc.sel])
		base_selectColumn(lc, col_i, force, reverse)
		self:syncListIds()
		if not force and lc.list and #lc.list > 0 then
			local idx = self:findQuestIndex(target) or 1
			lc.mouse_pos = { x = 0, y = 0 }
			self:select(lc.list[idx], true)
		end
	end
end

function _M:_buildMobileLayout(is_reflow)
	local dp_fn = (util and util.dp) or function(v) return v end
	local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(28, math.floor(self.ih * 0.28)))
	local gap = (self.iw < 380) and 4 or 6
	local close_btn = Button.new{
		text = mtr("Close", "关闭"),
		height = btn_h,
		fct = function() self.key:triggerVirtual("EXIT") end,
	}
	local min_close_w = math.min(math.max(60, self.iw - 8), math.max(close_btn.w or 0, math.floor(dp_fn(120))))
	if (close_btn.w or 0) > self.iw or (close_btn.w or 0) < min_close_w then
		close_btn.force_w = math.max(2, math.min(self.iw, min_close_w) - 16)
		if close_btn.generate then close_btn:generate() end
	end
	self.b_close = close_btn

	local body_h = math.max(48, self.ih - close_btn.h - gap)
	local sep = Separator.new{dir="horizontal", size=math.max(20, body_h - 4)}
	local sep_slot = math.max((sep.w or 4) + 4, 8)
	local avail_w = math.max(40, self.iw - sep_slot)
	local left_w = math.max(20, math.floor(avail_w * 0.44))
	local right_w = math.max(20, avail_w - left_w)

	self.c_desc = TextzoneList.new{scrollbar=true, width=right_w, height=body_h, dest_area={h=body_h}}

	if not is_reflow or not self.list then
		self:generateList()
	end

	self.c_list = ListColumns.new{width=left_w, height=body_h, scrollbar=true, sortable=true, columns={
		{name=_t"Quest", width=68, display_prop="name", sort="name"},
		{name=_t"Status", width=32, display_prop="status", sort="status_order"},
	}, list=self.list, fct=function(item) self:select(item) end, select=function(item, sel) self:select(item) end}

	local sep_x = left_w + math.max(0, math.floor((sep_slot - (sep.w or 2)) / 2))
	self:loadUI{
		{left=0, top=0, ui=self.c_list},
		{left=sep_x, top=2, ui=sep},
		{right=0, top=0, ui=self.c_desc},
		{hcenter=0, bottom=0, ui=self.b_close},
	}
	self:setFocus(self.c_list)
	self:setupUI(false, false)
	self:_wrapSelectColumn()
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileShowQuestsDims()
	local dp_fn = (util and util.dp) or function(v) return v end
	local cur_dp = math.floor(dp_fn(100))
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	self:resize(dw, dh, true, false)

	local overflow = false
	local ix, iy = self.ix or 0, self.iy or 0
	for _, u in ipairs(self.uis or {}) do
		if u and not u.hidden and u.ui and not u.ui.hide then
			local lx = (u.x ~= nil) and (u.x - ix) or (u.left or 0)
			local ly = (u.y ~= nil) and (u.y - iy) or (u.top or 0)
			if lx < -1 or ly < -1 or lx + (u.ui.w or 0) > (self.iw or 0) + 1 or ly + (u.ui.h or 0) > (self.ih or 0) + 1 then
				overflow = true
				break
			end
		end
	end

	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h
		or cur_dp ~= self._last_layout_dp or overflow then
		local prev_item = self.selected_item or (self.c_list and self.c_list.list and self.c_list.list[self.c_list.sel])
		local prev_scroll = self.c_list and self.c_list.scrollbar and self.c_list.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(true)
		self:syncListIds()
		local idx = self:findQuestIndex(prev_item) or (self.list and self.list[1] and 1 or nil)
		if idx and self.c_list and self.c_list.list and self.c_list.list[idx] then
			self:select(self.c_list.list[idx], true)
			if prev_scroll and self.c_list.scrollbar then
				self.c_list.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_list.scrollbar.max or 0))
				self.c_list.scroll = self.c_list.scrollbar.pos
			end
		elseif self.c_desc then
			self.c_desc:switchItem("__empty__", mtr("You have no active or completed quests yet.", "当前还没有进行中或已完成的任务。"))
		end
		return true
	elseif self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h then
		self:generate()
		if self.uis then self:_layoutUIs(3, true) end
		return true
	end
	return true
end
_M._mobileReflow = _M._mobile_reflow

function _M:reclampToSafeArea()
	if not self.is_mobile then
		if Dialog.reclampToSafeArea then Dialog.reclampToSafeArea(self) end
		return
	end
	self:_mobile_reflow()
end

function _M:init(actor, select_id)
	self.actor = actor
	self.is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	local mobile = self.is_mobile

	if mobile then
		local dw, dh, sw, sh = getMobileShowQuestsDims()
		self._last_safe_w, self._last_safe_h = sw, sh

		Dialog.init(self, ("Quest Log for %s"):tformat(sanitizeDisplayName(actor:getName())), dw, dh)
		-- Bind EXIT and re-apply Dialog:resize BEFORE constructing child widgets
		-- so canMobileTapOutsideClose() inset padding is accounted for in self.iw/self.ih.
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		self:resize(dw, dh, true)
		self:_buildMobileLayout(false)
	else
		Dialog.init(self, ("Quest Log for %s"):tformat(actor:getName()), game.w * 0.8, game.h * 0.8)

		self.c_desc = TextzoneList.new{scrollbar=true, width=math.floor(self.iw / 2 - 10), height=self.ih}

		self:generateList()

		self.c_list = ListColumns.new{width=math.floor(self.iw / 2 - 10), height=self.ih - 10, scrollbar=true, sortable=true, columns={
			{name=_t"Quest", width=70, display_prop="name", sort="name"},
			{name=_t"Status", width=30, display_prop="status", sort="status_order"},
		}, list=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

		self:loadUI{
			{left=0, top=0, ui=self.c_list},
			{right=0, top=0, ui=self.c_desc},
			{hcenter=0, top=5, ui=Separator.new{dir="horizontal", size=self.ih - 10}},
		}
		self:setFocus(self.c_list)
		self:setupUI()

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		self:_wrapSelectColumn()
	end

	self.c_list:selectColumn(2)

	local none_selected = true

	if select_id then
		for i, q in ipairs(self.list) do
			if (q.quest and q.quest.id == select_id) or q.id == select_id then
				none_selected = false
				self:select(q, true)
				break
			end
		end
	end

	if none_selected then
		if self.list[1] then
			self:select(self.list[1], true)
		elseif mobile and self.c_desc then
			self.c_desc:switchItem("__empty__", mtr("You have no active or completed quests yet.", "当前还没有进行中或已完成的任务。"))
		end
	end
end

function _M:syncListIds()
	local list = (self.c_list and self.c_list.list) or self.list
	if not list then return end
	for i = 1, #list do
		if list[i] then list[i].list_id = i end
	end
end

function _M:findQuestIndex(item)
	local list = (self.c_list and self.c_list.list) or self.list
	if not item or not list then return nil end
	for i = 1, #list do
		if list[i] == item then return i end
	end
	for i = 1, #list do
		local entry = list[i]
		if entry then
			if item.quest and entry.quest == item.quest then return i end
			if item.id ~= nil and entry.id == item.id then return i end
			if item.quest and item.quest.id ~= nil and entry.quest and entry.quest.id == item.quest.id then return i end
		end
	end
	return nil
end

function _M:ensureRowVisible(idx)
	local lc = self.c_list
	if not lc or not lc.scrollbar or not lc.list or not idx or idx < 1 or idx > #lc.list then return end
	local header_h = lc.hide_columns and 0 or (lc.max_h_columns or lc.row_height or 0)
	local dest_h = (lc.dest_area and lc.dest_area.h) or lc.h or 0
	local vis_h = math.max(1, dest_h - (lc.floating_headers and header_h or 0))
	local row_top = 0
	for i = 1, idx - 1 do
		local r = lc.list[i]
		row_top = row_top + ((r and r.h) or lc.row_height or 0)
	end
	local cur_row = lc.list[idx]
	local row_h = (cur_row and cur_row.h) or lc.row_height or 0
	local row_bot = row_top + row_h
	local max_pos = math.max(0, lc.scrollbar.max or 0)
	local pos = lc.scrollbar.pos or 0
	if row_top < pos then
		pos = row_top
	elseif row_bot > pos + vis_h then
		pos = row_bot - vis_h
	end
	lc.scrollbar.pos = util.bound(pos, 0, max_pos)
	lc.scroll = lc.scrollbar.pos
	lc.scroll_inertia = 0
end

function _M:select(item, force)
	if item then
		self.selected_item = item
		self.c_desc:switchItem(item, item.desc)
		if self.c_list and force then
			local idx = self:findQuestIndex(item)
			if idx then
				item.list_id = idx
				self.c_list.sel = idx
				self.c_list.prev_sel = idx
				self.c_list.prevrow = idx
				self.c_list.mouse_pos = { x = 0, y = 0 }
				self:ensureRowVisible(idx)
			end
		end
	end
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	for id, q in pairs(self.actor.quests or {}) do
		if true then
			local color = nil
			if q:isStatus(q.COMPLETED) then color = colors.simple(colors.LIGHT_GREEN)
			elseif q:isStatus(q.DONE) then color = colors.simple(colors.GREEN)
			elseif q:isStatus(q.FAILED) then color = colors.simple(colors.RED)
			end

			list[#list+1] = { id=q.id or id, name=q.name, quest=q, color = color, status=q.status_text[q.status], status_order=q.status, desc=q:desc(self.actor), list_id=#list+1 }
		end
	end
	if game.turn then
		table.sort(list, function(a, b) return (a.quest.gained_turn or 0) < (b.quest.gained_turn or 0) end)
	else
		table.sort(list, function(a, b) return (a.quest.name or "") < (b.quest.name or "") end)
	end
	for i = 1, #list do
		list[i].list_id = i
	end
	self.list = list
end
