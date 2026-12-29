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
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local ListColumns = require "engine.ui.ListColumns"
local Textbox = require "engine.ui.Textbox"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Image = require "engine.ui.Image"
local LorePopup = require "mod.dialogs.LorePopup"

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function getMobileShowLoreDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea()) or nil
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 600)
	local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
	local dw = math.max(1, math.floor(sw - pad_x * 2))
	local dh = math.max(1, math.floor(sh - pad_y * 2))
	return dw, dh, sw, sh
end

function _M:_buildMobileLayout(is_reflow, prev_search)
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = (self.iw < 380) and 4 or 6
	local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(28, math.floor(self.ih * 0.28)))
	local close_btn = Button.new{
		text = mtr("Close", "关闭"),
		height = btn_h,
		fct = function()
			if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
		end,
	}
	local min_close_w = math.min(math.max(60, self.iw - 8), math.max(close_btn.w or 0, math.floor(dp_fn(110))))
	if (close_btn.w or 0) > self.iw or (close_btn.w or 0) < min_close_w then
		close_btn.force_w = math.max(2, math.min(self.iw, min_close_w) - 16)
		if close_btn.generate then close_btn:generate() end
	end
	self.b_close = close_btn

	local footer_h = (close_btn.h or btn_h) + gap
	local body_h = math.max(48, self.ih - footer_h)
	self._mobile_body_h = body_h
	self._mobile_footer_h = footer_h

	local vsep = Separator.new{dir="horizontal", size=math.max(20, body_h - 6)}
	local sep_slot = math.max((vsep.w or 4) + gap, 8)
	local avail_w = math.max(40, self.iw - sep_slot)
	local left_w = math.max(20, math.floor(avail_w * 0.48))
	local right_w = math.max(20, avail_w - left_w)
	self._mobile_right_w = right_w

	self.c_desc = TextzoneList.new{width=right_w, scrollbar=true, height=body_h, dest_area={h=body_h}}

	if not is_reflow or not self.list then
		self:generateList()
	end

	local search_text = prev_search or ""
	self.c_search = Textbox.new{title=_t"Search: ", text=search_text, chars=20, max_len=60, fct=function() end, on_change=function(text) self:search(text) end}
	while (self.c_search.w or 0) > left_w and (self.c_search.chars or 0) > 4 do
		self.c_search.chars = self.c_search.chars - 1
		if self.c_search.generate then self.c_search:generate() else break end
	end
	if (self.c_search.w or 0) > left_w and self.c_search.title ~= "" then
		self.c_search._mobile_input_title = _t"Search"
		self.c_search.title = ""
		self.c_search.size_title = ""
		self.c_search.title_w = nil
		self.c_search.title_tex = nil
		self.c_search.chars = math.max(4, math.floor((left_w - 16) / math.max(1, self.c_search.font_mono_w or 8)))
		if self.c_search.generate then self.c_search:generate() end
		while (self.c_search.w or 0) > left_w and (self.c_search.chars or 0) > 2 do
			self.c_search.chars = self.c_search.chars - 1
			if self.c_search.generate then self.c_search:generate() else break end
		end
	end

	local lore_cols = left_w < 200 and {
		{name=_t"Lore", width=100, display_prop="name", sort="name"},
	} or {
		{name=_t"", width={40,"fixed"}, display_prop="order", sort="order"},
		{name=_t"Lore", width=60, display_prop="name", sort="name"},
		{name=_t"Category", width=40, display_prop="cat", sort="cat"},
	}

	local search_gap = 4
	local list_top = (self.c_search.h or 24) + search_gap
	local list_h = math.max(24, body_h - list_top)
	self.c_list = ListColumns.new{width=left_w, height=list_h, scrollbar=true, sortable=true, click_select=true, mobile_preview=function(item) return self.selected_item == item end, columns=lore_cols, list=self.list, fct=function(item) self:popup(item) end, select=function(item, sel) self:select(item) end}

	local sep_x = left_w + math.max(0, math.floor((sep_slot - (vsep.w or 2)) / 2))
	self:loadUI{
		{left=0, top=0, ui=self.c_search},
		{left=0, top=list_top, ui=self.c_list},
		{left=sep_x, top=3, ui=vsep},
		{right=0, top=0, ui=self.c_desc},
		{right=0, bottom=0, ui=self.b_close},
	}
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_findLoreIndex(target)
	if not target or not self.list then return nil end
	for i, item in ipairs(self.list) do
		if item == target then return i end
	end
	for i, item in ipairs(self.list) do
		if (target.lore and item.lore == target.lore) or (target.order ~= nil and item.order == target.order and item.name == target.name) then
			return i
		end
	end
	return nil
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileShowLoreDims()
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
		local prev_search = self.c_search and self.c_search.text or ""
		local prev_item = self.selected_item or (self.c_list and self.c_list.list and self.c_list.list[self.c_list.sel])
		local prev_scroll = self.c_list and self.c_list.scrollbar and self.c_list.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(true, prev_search)
		self:setFocus(self.c_list)
		self:setupUI(false, false)
		local idx = self:_findLoreIndex(prev_item) or (self.list and self.list[1] and 1 or nil)
		if idx and self.list and self.list[idx] then
			if self.c_list then
				self.c_list.sel = idx
				self.c_list.prev_sel = idx
				if prev_scroll and self.c_list.scrollbar then
					self.c_list.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_list.scrollbar.max or 0))
				end
			end
			self:select(self.list[idx])
		end
		self:_fitMobileLoreImage()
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

function _M:init(title, actor)
	self.actor = actor
	local total = #actor.lore_defs + actor.additional_lore_nb
	local nb = 0
	for id, data in pairs(actor.lore_known) do nb = nb + 1 end

	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	self.is_mobile = mobile

	if mobile then
		local dw, dh, sw, sh = getMobileShowLoreDims()
		self._last_safe_w, self._last_safe_h = sw, sh
		Dialog.init(self, (title or _t"Lore").." ("..nb.."/"..total..")", dw, dh)
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		self:resize(dw, dh, true, false)
		self:_buildMobileLayout(false, "")
		self:setFocus(self.c_list)
		self:setupUI(false, false)
		self:select(self.list[1])
		return
	end

	Dialog.init(self, (title or _t"Lore").." ("..nb.."/"..total..")", game.w * 0.8, game.h * 0.8)

	local vsep = Separator.new{dir="horizontal", size=math.max(20, self.ih - 10)}
	local half_w = math.max(60, math.floor(self.iw / 2 - vsep.w / 2))
	self.c_desc = TextzoneList.new{width=half_w, scrollbar=true, height=self.ih}

	self:generateList()

	self.c_search = Textbox.new{title=_t"Search: ", text="", chars=20, max_len=60, fct=function() end, on_change=function(text) self:search(text) end}

	local lore_cols = {
		{name=_t"", width={40,"fixed"}, display_prop="order", sort="order"},
		{name=_t"Lore", width=60, display_prop="name", sort="name"},
		{name=_t"Category", width=40, display_prop="cat", sort="cat"},
	}

	self.c_list = ListColumns.new{width=half_w, height=math.max(40, self.ih - 10 - self.c_search.h), scrollbar=true, sortable=true, columns=lore_cols, list=self.list, fct=function(item) self:popup(item) end, select=function(item, sel) self:select(item) end}

	self:loadUI{
		{left=0, top=0, ui=self.c_search},
		{left=0, top=self.c_search, ui=self.c_list},
		{right=0, top=0, ui=self.c_desc},
		{hcenter=0, top=5, ui=vsep},
	}
	self:setFocus(self.c_list)
	self:setupUI()
	self:select(self.list[1])

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:search(text)
	if text == "" then self.search_filter = nil
	else self.search_filter = text end

	self:generateList()
end

function _M:matchSearch(name)
	if not self.search_filter then return true end
	return name:lower():find(self.search_filter:lower(), 1, 1)
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	for id, _ in pairs(self.actor.lore_known) do
		local l = self.actor:getLore(id)
		if self:matchSearch(tostring(l.order)) or self:matchSearch(l.name) or self:matchSearch(l.category) then
			list[#list+1] = { name=l.name, desc=util.getval(l.lore), cat=_t(l.category, "newLore category"), order=l.order, image=l.image, lore=l }
		end
	end
	-- Add known artifacts
	table.sort(list, function(a, b) return a.order < b.order end)
	self.list = list
	if self.c_list then self.c_list:setList(list) end
	if self.is_mobile and #list == 0 and self.c_desc then
		self.selected_item, self.image = nil, nil
		local desc = self.c_desc
		desc:erase()
		desc.cur_item, desc.max_h, desc.scroll_inertia = nil, 0, 0
		desc.scrollbar.max, desc.scrollbar.pos = 0, 0
	end
end

function _M:popup(item)
	if item then
		LorePopup.new(item.lore, game.w * 0.6, 0.8)
	end
end

function _M:_fitMobileLoreImage()
	if not (self.is_mobile and self.image) then return end
	local orig_w = self.image._orig_w or self.image.w or 1
	local orig_h = self.image._orig_h or self.image.h or 1
	local r = (orig_h > 0) and (orig_w / orig_h) or 1
	local max_w = math.max(16, (self._mobile_right_w or math.floor(self.iw / 2)) - 16)
	local max_h = math.max(16, (self._mobile_body_h or self.ih) - 16)
	local dw = math.min(orig_w, max_w)
	local dh = dw / r
	if dh > max_h then
		dh = max_h
		dw = dh * r
	end
	self.image.w = math.max(1, math.floor(dw))
	self.image.h = math.max(1, math.floor(dh))
end

function _M:select(item)
	if item then
		self.selected_item = item
		self.c_desc:switchItem(item, ("#GOLD#Category:#AQUAMARINE# %s\n#GOLD#Found as:#0080FF# %s\n#GOLD#Text:#ANTIQUE_WHITE# %s"):tformat(item.cat, item.name, item.desc))
		if item.image then
			if type(item.image) == "string" then
				self.image = Image.new{file="lore/"..item.image, auto_width=true, auto_height=true}
				self.image._orig_w = self.image.w
				self.image._orig_h = self.image.h
				if not self.is_mobile then
					local r = self.image.w / self.image.h
					self.image.w = self.iw / 2 - 20
					self.image.h = self.image.w / r
				end
				item.image = self.image
			else
				self.image = item.image
				if not self.image._orig_w then
					self.image._orig_w = self.image.w
					self.image._orig_h = self.image.h
				end
			end
			if self.is_mobile then
				self:_fitMobileLoreImage()
			end
		else
			self.image = nil
		end
	end
end

function _M:innerDisplay(x, y, nb_keyframes)
	if self.image then
		if self.is_mobile and self._mobile_body_h then
			self:_fitMobileLoreImage()
			self.image:display(x + (self.ix or 0) + self.iw - self.image.w, y + (self.iy or 0) + self._mobile_body_h - self.image.h)
		else
			self.image:display(x + self.iw - self.image.w, y + self.ih - self.image.h)
		end
	end
end
