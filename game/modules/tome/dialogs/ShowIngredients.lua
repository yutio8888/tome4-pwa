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
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Image = require "engine.ui.Image"
local Text = require "mod.dialogs.MobileDialogText"

module(..., package.seeall, class.inherit(Dialog))

local function columns(mobile)
	return {
		{name=_t"Ingredient", width=mobile and 43 or 50, display_prop="name", sort=mobile and "label" or "name"},
		{name=_t"Category", width=mobile and 29 or 30, display_prop="cat", sort="cat"},
		{name=_t"Quantity", width=mobile and 28 or 20, display_prop="nb", sort=mobile and "quantity" or "nb"},
	}
end

local function paneWidths(w)
	local list = math.floor(w * 0.6)
	return list, w - list - util.dp(6)
end

-- ListColumns draws headers in bold and clips cells at both selector insets.
-- Keep the full row values for sorting and the detail pane.
local function mobileColumns(list, width, rows)
	local cols, font = columns(true), list.font
	local pad = 2 * list.columns[1].frame_sel.b4.w + 4
	local head = {}
	font:setStyle("bold")
	for i, col in ipairs(cols) do head[i] = font:size(col.name) + pad end
	local dots = font:size("...") + pad
	font:setStyle("normal")
	local name = head[1]
	local quantity, ordinary, category = head[3], head[3], head[2]
	for _, item in ipairs(rows) do
		name = math.max(name, font:size(item.name:toString()) + pad)
		local size = font:size(item.nb) + pad
		quantity = math.max(quantity, size)
		if #item.nb <= 9 then ordinary = math.max(ordinary, size) end
		category = math.max(category, font:size(item.cat) + pad)
	end

	local bar = list.scrollbar.w
	local wanted = head[1] + head[2] + quantity + bar
	-- Share spare space with the preview only when every cell still fits.
	local cells = math.max(name + category, category > head[2] and math.ceil(category / 0.36) or 0)
	local preferred = math.min(width * 0.60, cells + quantity + bar)
	local w = math.floor(math.min(width * 0.68, math.max(width * 0.50, preferred, wanted)))
	local space = w - bar
	local min_name = dots + list.font_h
	-- Protect ordinary counts first. An exceptional count that cannot fit
	-- alongside the headings gets a marker, never a plausible partial number.
	local capacity = space - math.max(head[1], min_name) - head[2]
	local count = math.min(quantity, math.max(ordinary, capacity), space - min_name - dots)
	local remaining = space - count
	category = math.min(category, math.max(head[2], math.floor(remaining * 0.36)))
	category = math.min(category, remaining - min_name, math.max(head[2], remaining - head[1]))
	local widths = {space - count - category, category, count}
	font:setStyle("bold")
	for i, col in ipairs(cols) do
		col.width = {widths[i], "fixed"}
		col.name = Text.fit(font, col.name, widths[i] - pad)
	end
	font:setStyle("normal")
	cols[1].display_prop = function(item)
		local icon = item.icon or ""
		return icon .. Text.fit(font, item.label, widths[1] - pad - font:size(icon))
	end
	cols[2].display_prop = function(item) return Text.fit(font, item.cat, category - pad) end
	cols[3].display_prop = function(item)
		return font:size(item.nb) <= count - pad and item.nb or "..."
	end
	return cols, w, width - w - util.dp(6)
end

local function layout(self)
	local list, desc = self.c_list, self.c_desc
	local cols, w, dw = mobileColumns(list, self.iw, self.list)
	local row = math.max(list.font_h + 8, util.dp(util.getMobileListDensityDp()))
	if not list._fitted or list.w ~= w or list.h ~= self.ih or list.row_height ~= row then
		local sel, col, reverse = list.sel, list.cur_col, list.sort_reverse
		local pos = list.scrollbar.pos
		list.w, list.h, list.row_height = w, self.ih, row
		list.dest_area.w, list.dest_area.h = w, self.ih
		-- Rebuild in place without re-sorting equal keys or previewing row one.
		local on_select = list.on_select
		list.on_select = nil
		list:setColumns(cols)
		list._fitted = true
		list:generate()
		list.sel, list.cur_col, list.sort_reverse = sel, col, reverse
		list.on_select = on_select
		list.prevclick, list.prevclick_item = nil, nil
		list._last_display_offset_y = nil
		local top = (list.sel - 1) * row
		list.scrollbar.pos = util.bound(pos, math.max(0, top + 2 * row - list.h), math.min(top, list.scrollbar.max))
	end
	-- Button adds 16 pixels around its forced text width.
	local close = self.b_close
	local bw = math.min(dw - 16, math.max(96, util.dp(104), close.iw))
	local bh = math.max(44, util.dp(46))
	if close.force_w ~= bw or close.force_h ~= bh then
		close.force_w, close.force_h = bw, bh
		close:generate()
	end
	local available = self.ih - close.h - math.max(6, util.dp(6))
	local dh = math.max(1, math.floor(available / desc.font_h)) * desc.font_h
	if desc.w ~= dw or desc.h ~= dh then
		local pos = desc.scrollbar.pos
		local at_end = pos > 0 and pos == desc.scrollbar.max
		desc.w, desc.h, desc.dest_area.h = dw, dh, dh
		desc.sep.size = dw
		desc.sep:generate()
		desc:generate()
		self:select(nil)
		self:select(list.list[list.sel])
		desc.scrollbar.pos = at_end and desc.scrollbar.max or math.min(pos, desc.scrollbar.max)
		desc.scroll = desc.scrollbar.pos
	end
end

function _M:init(party)
	self.party = party

	local mobile = util.isMobileUI()
	local ratio = mobile and 1 or 0.8
	Dialog.init(self, _t"Ingredients collected", game.w * ratio, game.h * ratio)
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
	if mobile then self:resize(self.w, self.h, true, true) end

	local list_w, desc_w
	if mobile then
		list_w, desc_w = paneWidths(self.iw)
	else
		desc_w = math.floor(self.iw / 2 - 10)
	end
	self.c_desc = TextzoneList.new{width=desc_w, scrollbar=true, height=self.ih}

	self:generateList()

	local vsep = not mobile and Separator.new{dir="horizontal", size=self.ih - 10}
	self.c_list = ListColumns.new{width=mobile and list_w or math.floor(self.iw / 2 - vsep.w / 2),
		height=mobile and self.ih or self.ih - 10, scrollbar=true, sortable=true, click_select=mobile, mobile_preview=mobile,
		columns=columns(mobile), list=mobile and {} or self.list, fct=function(item) end, select=function(item) self:select(item) end}

	if mobile then
		local dialog = self
		self.b_close = require("engine.ui.Button").new{text=_t"Close", fct=function() self.key:triggerVirtual("EXIT") end}
		self.b_close.no_keyboard_focus = true
		-- Preserve explicit Tab navigation while reading or hovering.
		-- Only a pointer event on the list should restore list focus.
		function self:setFocus(id, how)
			if how == "mouse" and id ~= self.c_list and self.uis[id] ~= self.ui_by_ui[self.c_list] then return end
			Dialog.setFocus(self, id, how)
		end
		-- Defer the initial row textures until the frame insets are known.
		self.c_list.list = self.list
		-- Header taps omit reverse. ListColumns expects an explicit direction.
		function self.c_list:selectColumn(i, force, reverse, defer)
			if not force and not defer and reverse == nil then
				reverse = self.cur_col == i and not self.sort_reverse
			end
			ListColumns.selectColumn(self, i, force, reverse, defer)
		end
		function self.c_list:setList(rows, force)
			-- Row identities can survive a refresh, but cached previews cannot.
			dialog:select(nil)
			self.sel, self.scroll_inertia = 1, 0
			-- Measure the incoming rows with an empty widget. Only setList
			-- should render them and dispatch the sorted selection.
			dialog.list, self.list = rows or {}, {}
			self._fitted = false
			dialog:_layoutUIs(3, true)
			ListColumns.setList(self, rows, force)
			dialog.list = self.list
		end
	end
	self:loadUI{
		{left=0, top=0, ui=self.c_list},
		{right=0, top=0, ui=self.c_desc},
		vsep and {hcenter=0, top=5, ui=vsep} or {right=0, bottom=0, ui=self.b_close},
	}
	if mobile then self._mobileLayout = layout end
	self:setFocus(self.c_list)
	self:setupUI()
	if mobile and #self.list > 0 then self.c_list:onSelect()
	else self:select(self.list[self.c_list.sel]) end
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	local mobile = util.isMobileUI()
	for id, nb in pairs(self.party.ingredients) do
		local d = self.party:getIngredient(id)
		local label = _t(d.name, "entity name")
		local display = d.display_entity:getDisplayString(true)
		local icon = mobile and display:toString() or nil
		local count = nb == -1 and "inf" or tostring(nb)
		if mobile and type(nb) == "number" and nb >= 0 and nb % 1 == 0 then
			count = ("%.0f"):format(nb)
		end
		list[#list+1] = {
			dname=d.name, label=label, icon=icon, name=display:add(label),
			desc=util.getval(d.desc), cat=_t(d.type, "entity type"),
			nb=count, quantity=nb == -1 and math.huge or nb,
		}
	end
	local key = mobile and "label" or "dname"
	table.sort(list, function(a, b) return a[key] < b[key] end)
	self.list = list
	if self.c_list and mobile then self.c_list:setList(list, true) end
end

-- Only consider short, plain Chinese paragraphs. Han and the punctuation
-- below all occupy three UTF-8 bytes. Leave other input to the native wrapper.
local function mobileBody(desc, body)
	local locale = config.settings.locale
	if locale ~= "zh_hans" and locale ~= "zh_hant" then return body end
	if type(body) ~= "string" or #body > 96 * 3 then return body end
	if not core.display.getBreakTextAllCharacter or not core.display.getBreakTextAllCharacter() then return body end

	local breaks, sentence = {}, false
	for i, ch in body:gmatch("()(.[\128-\191]*)") do
		if #ch ~= 3 then return body end
		if ch >= "一" and ch <= "鿿" then
			if sentence then breaks[#breaks+1] = i end
			sentence = false
		elseif ch == "。" or ch == "！" or ch == "？" then
			sentence = true
		elseif not ("”’」』"):find(ch, 1, true) then
			if not ("，、：；“‘「『"):find(ch, 1, true) then return body end
			sentence = false
		end
	end
	if #breaks == 0 then return body end

	-- Match TextzoneList:createItem. Reserve one pixel for zoom rounding
	-- only on the proposed lines, never on the original single line.
	local font, width = desc.font, math.floor(desc.fw - desc.scrollbar.w)
	local size = font:size(body)
	if not size or size <= width or size > 2 * width then return body end
	for _, at in ipairs(breaks) do
		local first, second = body:sub(1, at-1), body:sub(at)
		if (font:size(first) or width) < width and (font:size(second) or width) < width then
			return first .. "\n" .. second
		end
	end
	return body
end

function _M:select(item)
	if item then
		local text
		if util.isMobileUI() then
			local desc = self.c_desc
			if desc.items[item] then return desc:switchItem(item) end
			text = ("#GOLD#%s\n#LIGHT_BLUE#%s: #WHITE#%s  #LIGHT_BLUE#%s: #WHITE#%s\n\n#ANTIQUE_WHITE#%s"):format(
				item.name:toString(), _t"Quantity", item.nb, _t"Category", item.cat, tostring(mobileBody(desc, item.desc)))
			text = Text.wrapWords(desc.font, text, desc.w - desc.scrollbar.w - desc.font:size(" "))
		else
			text = ("#GOLD#Category:#AQUAMARINE# %s\n#GOLD#Ingredient:#0080FF# %s\n#GOLD#Quantity:#0080FF# %s\n#GOLD#Text:#ANTIQUE_WHITE# %s"):tformat(item.cat, item.name:toString(), item.nb, item.desc)
		end
		self.c_desc:switchItem(item, text)
	elseif util.isMobileUI() then
		local desc = self.c_desc
		desc:erase()
		desc.cur_item, desc.max_h, desc.scroll, desc.scroll_inertia = nil, 0, 0, 0
		desc.scrollbar.max, desc.scrollbar.pos = 0, 0
	end
end
