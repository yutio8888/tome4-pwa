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

local Dialog = require "engine.ui.Dialog"
local List = require "engine.ui.List"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local Text = require "mod.dialogs.MobileDialogText"
local PartyList = {}

function PartyList.valid(d, item)
	if d.done or not item or not d.list or not game:hasDialog(d) then return false end
	for _, entry in ipairs(d.list) do
		if entry == item then return true end
	end
	return false
end

local function rowLabel(dialog, i, item, width)
	local font = dialog.c_list.font
	if not item.blocked or font:size(item.name) <= width then
		return Text.fit(font, item.name, width)
	end
	-- Never split a warning tag or hide the recipient behind two warnings.
	local prefix = dialog:makeKeyChar(i) .. ") #YELLOW#!#LAST# "
	return prefix .. Text.fit(font, item.actor.name, width - font:size(prefix))
end

function PartyList.setup(d, title, action, mandatory)
	local mobile = util.isMobileUI()
	Dialog.init(d, title, mobile and util.dp(600) or 1, mobile and util.dp(360) or 1)
	if not mandatory then
		d.key:addBinds{EXIT=function() d.done = true game:unregisterDialog(d) end}
	end
	d.key:addCommands{__TEXTINPUT=function(c)
		local i = d.list.chars[c]
		if not i then return end
		if mobile and action then
			d:setFocus(d.c_list)
			d.c_list:select(i)
		else d:use(d.list[i]) end
	end}
	if not mobile then
		local list = List.new{width=400, nb_items=#d.list, list=d.list, fct=function(item) d:use(item) end}
		d:loadUI{{left=0, top=0, ui=list}}
		d:setupUI(true, true)
		return
	end

	d._fitMobileTitle = function(self)
		self.font_bold:setStyle("bold")
		self.title = Text.fit(self.font_bold, title, self.w - 16)
		self.font_bold:setStyle("normal")
	end
	local list = List.new{width=d.iw, height=d.ih, list=d.list, scrollbar=true,
		mobile_preview_select=action ~= nil}
	local desc = Textzone.new{width=d.iw, height=d.ih, scrollbar=true, text=""}
	local selected, target, index
	-- Keep the identities that generated the labels. A replaced row must
	-- never authorize another recipient under the old preview.
	local recipients = {}
	if action then
		for i, item in ipairs(d.list) do recipients[i] = {item=item, actor=item.actor} end
	end
	local function current(i, item)
		local original = recipients[i]
		return item and d.list[i] == item and list.list[i] == item and
			(not action or original and original.item == item and original.actor == item.actor)
	end
	local function commit()
		local i = list.sel
		local item = list.list[i]
		if not current(i, item) then return end
		if not selected then list:select(i) return end
		if index == i and selected == item and target == (item.actor or item.order) and not item.blocked then
			d:use(item)
		end
	end
	list.fct = function(item, _, button)
		if action then
			-- Repeated taps also call onUse. Only keyboard ACCEPT commits here.
			if not button then commit() end
		elseif not button or not item.clipped then d:use(item) end
	end
	local confirm = Button.new{text=d.o and _t"Transfer" or action or _t"Select", disabled=true, fct=commit}
	d.c_list, d.c_desc, d.c_confirm = list, desc, confirm
	-- Keep the keyboard cursor at row one without painting a recipient
	-- selection before the first tap, shortcut or ACCEPT.
	if action then
		function list:canDrawSelection(i)
			return not d.done and i == index and self.sel == index and current(i, selected)
		end
	end
	local function field(label, value)
		return "#LIGHT_BLUE#"..label.."#LAST#\n"..value
	end
	local function preview(item)
		local text = ""
		if not item then
			selected, target, index = nil, nil, nil
			list.prevclick, list.prevclick_item = nil, nil
		end
		if action and not item then
			text = "#GOLD#".._t"Tap a recipient, then confirm.".."#LAST#"
		elseif item then
			local label = action and _t"Recipient" or item.order and _t"Order" or _t"Party member"
			text = field(label, item.actor and item.actor.name or item.name:gsub("^.-%) ", "", 1))
			if item.blocked then text = text .. "\n" .. item.warning end
		end
		if d.o then text = text .. "\n\n" .. field(_t"Item", d.o:getName{}) end
		if d.title ~= title then text = text .. "\n\n" .. title end
		desc.text = Text.wrapWords(desc.font, text, desc.w - desc.scrollbar.w - desc.font:size(" "))
		desc.scroll_inertia = 0
		desc:generate()
		desc.scrollbar.max = math.max(0, desc.scrollbar.max)
		confirm.disabled = not selected or selected.blocked == true
	end
	local function refreshPreview(layout)
		if action and selected and not current(index, selected) then
			preview(nil)
		elseif layout then
			preview(selected)
		end
	end
	if action then
		-- The list is drawn before the details and confirm button, even
		-- when the selected row has scrolled out of view.
		function list:display(...)
			refreshPreview(false)
			return List.display(self, ...)
		end
	end
	list.on_select = function(item, i)
		if not current(i, item) then return preview(nil) end
		if selected == item and index == i and target == (item.actor or item.order) then return end
		selected, target, index = item, item.actor or item.order, i
		preview(item)
	end
	if not action and list.list[1] then list:onSelect() end
	d:loadUI{
		{left=0, top=0, ui=list},
		{right=0, top=0, ui=desc},
		{right=0, bottom=0, ui=confirm},
	}
	d._mobileLayout = function(self)
		local gap = math.max(14, math.floor(util.dp(12)))
		local width = math.floor(self.iw * 0.50)
		local side = self.iw - width - gap
		list.item_height = math.max(40, math.floor(util.dp(42)))
		local row = list:mobileRowHeight()
		local rows = math.max(1, math.min(#self.list, math.floor(self.ih / row)))
		list:resizeMobile(width, rows * row, #self.list > rows)
		if selected and list.list[list.sel] == selected then
			list.scroll = util.scroll(list.sel, list.scroll, rows)
		end
		local budget = width - list.frame_sel.b4.w - list.frame_sel.b6.w - (list.scrollbar and list.scrollbar.w or 0)
		list.display_prop = "label"
		for i, item in ipairs(self.list) do
			item.label = rowLabel(self, i, item, budget)
			item.clipped = item.label ~= item.name
			list:drawItem(item)
		end
		confirm.force_w, confirm.force_h = side - 16, math.max(44, util.dp(48))
		confirm:generate()
		desc.w, desc.h = side, self.ih - confirm.h - gap
		desc.h = desc.h - desc.h % desc.font_h
		desc.dest_area.h = desc.h
		refreshPreview(true)
	end
	d:setFocus(list)
	d:setupUI()
end

return PartyList
