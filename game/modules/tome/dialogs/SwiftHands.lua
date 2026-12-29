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
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"

--- Show Inventory
-- @classmod engine.dialogs.ShowInventory
module(..., package.seeall, class.inherit(Dialog))

function _M:init(actor)
	self.actor = actor
	self.inven_tools = actor:getInven(actor.INVEN_SWIFT_HANDS)
	self.inven = actor:getInven(actor.INVEN_INVEN)
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	Dialog.init(self, _t"Managed readied tools", mobile and (game.w * 0.92) or math.max(800, game.w * 0.8), mobile and (game.h * 0.90) or math.max(600, game.h * 0.8))
	if mobile and self.key and self.key.addBind and self.resize then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		self:resize(self.w, self.h, true, true)
	end

	local dp_fn = (util and util.dp) or function(v) return v end
	local pad = self.padding or 5
	local btn_h = mobile and math.min(math.max(44, math.floor(dp_fn(44))), math.max(30, math.floor((self.ih or 200) * 0.24))) or 0
	local close_btn = mobile and require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=function() game:unregisterDialog(self) end} or nil
	local body_h = mobile and math.max(60, self.ih - (close_btn.h or btn_h) - 6) or (self.ih - 10)
	local vsep = Separator.new{dir="horizontal", size=math.max(16, body_h - 6)}
	local half_w = math.max(48, math.floor((self.iw - (vsep.w or 8) - 4) / 2))
	local hsep = Separator.new{dir="vertical", size=half_w}
	local row_h_est = mobile and math.max((self.font_h or 16) + 8, math.floor(dp_fn((util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36))) or (self.font_h + 6)
	local tools_h
	if mobile then
		local max_tools_h = math.max(24, body_h - (hsep.h or 4) - pad * 2 - 24)
		tools_h = math.min(max_tools_h, math.min(math.floor(body_h * 0.45), row_h_est * ((self.inven_tools and self.inven_tools.max or 2) + 1)))
	else
		tools_h = (self.font_h + 6) * (self.inven_tools.max + 1)
	end

	local tool_cols = (mobile and half_w < 180) and {
		{name=_t"Readied tools", width=100, display_prop="name", sort="sortname"},
	} or {
		{name=_t"", width={26,"fixed"}, display_prop="char", sort="id"},
		{name=_t"", width={24,"fixed"}, display_prop="object", sort="sortname", direct_draw=function(item, x, y) item.object:toScreen(nil, x+4, y, 16, 16) end},
		{name=_t"Readied tools", width=100, display_prop="name", sort="sortname"},
	}
	local inv_cols = (mobile and half_w < 180) and {
		{name=_t"Inventory", width=100, display_prop="name", sort="sortname"},
	} or {
		{name=_t"", width={26,"fixed"}, display_prop="char", sort="id"},
		{name=_t"", width={24,"fixed"}, display_prop="object", sort="sortname", direct_draw=function(item, x, y) item.object:toScreen(nil, x+4, y, 16, 16) end},
		{name=_t"Inventory", width=100, display_prop="name", sort="sortname"},
	}

	local function current(item) return self.c_desc.cur_item == item end
	self.c_tools = ListColumns.new{width=half_w, height=tools_h, scrollbar=true, click_select=mobile and true or nil, mobile_preview=current, columns=tool_cols, list={}, fct=function(item) self:unreadyItem(item) end, select=function(item, sel) self:select(item) end}

	self.c_list = ListColumns.new{width=half_w, height=body_h, sortable=true, scrollbar=true, click_select=mobile and true or nil, mobile_preview=current, columns=inv_cols, list={}, fct=function(item) self:readyItem(item) end, select=function(item, sel) self:select(item) end}

	local desc_h = mobile and math.max(20, body_h - self.c_tools.h - (hsep.h or 4) - pad * 2) or math.max(32, self.ih - self.c_tools.h)
	self.c_desc = TextzoneList.new{width=half_w, height=desc_h, scrollbar=mobile and true or nil, dest_area=mobile and {h=desc_h} or nil, no_color_bleed=true}

	self:generateList()

	local uis = {
		{left=0, top=0, ui=self.c_list},
		{right=0, top=0, ui=self.c_tools},
		{right=0, top=self.c_tools, ui=hsep},
		{right=0, top=hsep, ui=self.c_desc},
		{hcenter=0, top=2, ui=vsep},
	}
	if close_btn then
		self.b_close = close_btn
		uis[#uis + 1] = {right=0, bottom=0, ui=close_btn}
	end
	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI()

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if self.list and self.list.chars[c] then
				self:readyItem(self.list[self.list.chars[c]])
			end
		end,
	}
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

-- Keyboard navigation bypasses the pointer preview shared by the two lists.
function _M:moveFocus(direction)
	local previous = self:getFocus()
	Dialog.moveFocus(self, direction)
	local current = self:getFocus()
	if not self.c_list.click_select or current == previous then return end
	self.c_list.prevclick, self.c_list.prevclick_item = nil, nil
	self.c_tools.prevclick, self.c_tools.prevclick_item = nil, nil
	if current == self.c_list or current == self.c_tools then
		current.last_input_was_keyboard = true
		current:onSelect()
	end
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:select(item)
	if item then
		self.c_desc:switchItem(item, item.desc)
	end
end

function _M:unreadyItem(item)
	if item and item.object then
		if self.actor:addObject(self.inven, item.object) then
			self.actor:removeObject(self.inven_tools, item.item)
			item.object.__transmo = nil
			self.actor:sortInven()
			self.actor:sortInven(self.actor.INVEN_SWIFT_HANDS)
		end
	end
	self:generateList()
	self:select(self.c_list.list[self.c_list.sel])
	self:select(self.c_tools.list[self.c_tools.sel])
	self.actor:talentDialogReturn(true)
end

function _M:readyItem(item)
	if item and item.object then
		if self.actor:addObject(self.inven_tools, item.object) then
			self.actor:removeObject(self.inven, item.item)
			item.object.__transmo = nil
			self.actor:sortInven()
			self.actor:sortInven(self.actor.INVEN_SWIFT_HANDS)
		end
	end
	self:generateList()
	self:select(self.c_list.list[self.c_list.sel])
	self:select(self.c_tools.list[self.c_tools.sel])
	self.actor:talentDialogReturn(true)
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	list.chars = {}
	local i = 1
	for item, o in ipairs(self.inven or {}) do
		if (o.use_power or o.use_talent) and -- We exclude use_simple
		   not o.plot and not o.quest and not o.use_no_wear and not o.use_force_worn and
		   self.actor:canWearObject(o)
		then
			local char = self:makeKeyChar(i)

			local enc = 0
			o:forAllStack(function(o) enc=enc+o.encumber end)

			list[#list+1] = { id=i, char=char, name=o:getName(), sortname=o:getName():toString():removeColorCodes(), color=o:getDisplayColor(), object=o, item=item, cat=_t(o.subtype, "entity subtype"), encumberance=enc, desc=o:getDesc() }
			list.chars[char] = #list
			i = i + 1
		end
	end
	self.list = list
	self.c_list:setList(list)

	-- Makes up the list
	local list = {}
	list.chars = {}
	local i = 1
	for item, o in ipairs(self.inven_tools or {}) do
		local char = self:makeKeyChar(i)

		local enc = 0
		o:forAllStack(function(o) enc=enc+o.encumber end)

		list[#list+1] = { id=i, char=char, name=o:getName(), sortname=o:getName():toString():removeColorCodes(), color=o:getDisplayColor(), object=o, item=item, cat=_t(o.subtype, "entity subtype"), encumberance=enc, desc=o:getDesc() }
		list.chars[char] = #list
		i = i + 1
	end
	self.list = list
	self.c_tools:setList(list)
end
