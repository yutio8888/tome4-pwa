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
local TreeList = require "engine.ui.TreeList"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"

module(..., package.seeall, class.inherit(Dialog))
-- Could use better icons when available
--local confirmMark = require("engine.Entity").new({image="ui/chat-icon.png"})
--local autoMark = require("engine.Entity").new({image = "/ui/hotkeys/mainmenu.png"})

-- generate talent status separately to enable quicker refresh of Dialog
local function TalentStatus(who,t) 
	local status = tstring{{"color", "LIGHT_GREEN"}, "Active"} 

	return tostring(status) 
end

function _M:init(actor)
	self.actor = actor
	actor.hotkey = actor.hotkey or {}
	_M.initTalentSelector(self, _t"Contingency", _t[[
You may select a spell for Contingency to automatically use when your life falls below a percentage.  Only active spells that do not require a target may be chosen.
]])
end

-- Keep the selected icon clear of the two independently scrolling text panes.
local function displayMobileIcon(self, x, y)
	if not self.cur_item or not self.cur_item.entity then return end
	local gap = self.iw - self.b_select.w - self.b_close.w
	local size = math.min(64, gap, self.b_select.h, self.b_close.h)
	if size <= 0 then return end
	local left = self.ix + self.b_select.w + math.floor((gap - size) / 2)
	local top = self.iy + self.ih - math.floor((self.b_select.h + size) / 2)
	self.cur_item.entity:toScreen(game.uiset.hotkeys_display_icons.tiles, x + left, y + top, size, size)
end

-- The spellbinding and Arcane Combat dialogs share this layout on mobile.
-- Their own generateList, select and use methods retain the talent-specific rules.
function _M.initTalentSelector(self, title, intro)
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	Dialog.init(self, title, mobile and (game.w * 0.90) or (game.w * 0.6), mobile and (game.h * 0.90) or (game.h * 0.8))
	if mobile and self.key and self.key.addBind and self.resize then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		self:resize(self.w, self.h, true, true)
	end

	local dp_fn = (util and util.dp) or function(v) return v end
	local btn_h = mobile and math.min(math.max(44, math.floor(dp_fn(44))), math.max(30, math.floor((self.ih or 200) * 0.24))) or 0
	local function confirmSelection()
		local list = self.c_list
		local item = list.list[list.sel]
		if item and not item.nodes then self:use(item) end
	end
	local b_select, b_close
	if mobile then
		local Button = require "engine.ui.Button"
		b_select = Button.new{text=_t"Select", height=btn_h, fct=confirmSelection}
		b_close = Button.new{text=_t"Close", height=btn_h, fct=function() game:unregisterDialog(self) end}
		-- Reserve a centered 64px icon and a gutter on either side.
		local frame_w = b_select.w - b_select.iw
		local max_w = math.max(12, math.floor((self.iw - 80) / 2) - frame_w)
		local width = math.min(max_w, math.max(b_select.iw, b_close.iw, dp_fn(88)))
		b_select.force_w, b_close.force_w = width, width
		b_select:generate()
		b_close:generate()
	end
	local body_h = mobile and math.max(48, self.ih - math.max(b_select.h, b_close.h) - 6) or (self.ih - 10)
	local vsep = Separator.new{dir="horizontal", size=math.max(16, body_h - (mobile and 6 or 0))}
	local half_w = math.max(40, math.floor((self.iw - vsep.w - 4) / 2))
	self.c_tut = Textzone.new{width=half_w, height=1, auto_height=true, no_color_bleed=true, text=intro}
	if mobile then
		local max_tut_h = math.max(20, math.floor(body_h * 0.35))
		if self.c_tut.h > max_tut_h then
			self.c_tut = Textzone.new{width=half_w, height=max_tut_h, scrollbar=true, no_color_bleed=true, text=self.c_tut.text}
		end
	end
	local desc_top = self.c_tut.h + (mobile and 6 or 20)
	local desc_h = math.max(20, (mobile and body_h or self.ih) - desc_top)
	self.c_desc = TextzoneList.new{width=half_w, height=desc_h, scrollbar=true, dest_area=mobile and {h=desc_h} or nil, no_color_bleed=true}

	self:generateList()

	local cols = (mobile and half_w < 160) and {
		{name=_t"Talent", width=100, display_prop="name"},
	} or {
		{name=_t"", width={40,"fixed"}, display_prop="char"},
		{name=_t"Talent", width=80, display_prop="name"},
	}
	self.c_list = TreeList.new{width=half_w, height=body_h, all_clicks=true, scrollbar=true,
		click_select=mobile, mobile_preview_select=mobile, columns=cols, tree=self.list,
		fct=function(item, sel, button) self:use(item, button) end,
		select=function(item)
			if item then return self:select(item) end
			self.cur_item = nil
			self.c_desc:erase()
			self.c_desc.cur_item, self.c_desc.max_h = nil, 0
			self.c_desc.scrollbar.pos, self.c_desc.scrollbar.max = 0, 0
		end}
	self.c_list.cur_col = #cols

	local uis = {
		{left=0, top=0, ui=self.c_list},
		{right=0, top=desc_top, ui=self.c_desc},
		{right=0, top=0, ui=self.c_tut},
		{hcenter=0, top=mobile and 2 or 5, ui=vsep},
	}
	if mobile then
		self.innerDisplay = displayMobileIcon
		self.b_select = b_select
		self.b_close = b_close
		uis[#uis + 1] = {left=0, bottom=0, ui=b_select}
		uis[#uis + 1] = {right=0, bottom=0, ui=b_close}
	end
	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI()

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if c == '~' then
				if mobile then confirmSelection() else self:use(self.cur_item) end
			end
			local tree = mobile and self.c_list.tree or self.list
			if tree and tree.chars and tree.chars[c] then
				self:use(tree.chars[c])
			end
		end,
	}
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:select(item)
	if item then
		self.c_desc:switchItem(item, item.desc)
		self.cur_item = item
	end
end

function _M:use(item)
	if not item or not item.talent then return end
	self.actor:talentDialogReturn(item.talent)
	game:unregisterDialog(self)
end

-- Display the player tile
function _M:innerDisplay(x, y, nb_keyframes)
	if self.cur_item and self.cur_item.entity then
		self.cur_item.entity:toScreen(game.uiset.hotkeys_display_icons.tiles, x + self.iw - 64, y + self.iy + self.c_tut.h - 32 + 10, 64, 64)
	end
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	local letter = 1

	local talents = {}
	local chars = {}

	-- Generate lists of all talents by category
	for j, t in pairs(self.actor.talents_def) do
		if self.actor:knowTalent(t.id) and t.mode == "activated" and t.is_spell and not t.requires_target and not t.hide and not t.fixed_cooldown then
			local nodes = talents
			local status = tstring{{"color", "LIGHT_GREEN"}, "Talents"}
			
			-- Pregenerate icon with the Tiles instance that allows images
			if t.display_entity then t.display_entity:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1) end

			nodes[#nodes+1] = {
				name=((t.display_entity and t.display_entity:getDisplayString() or "")..t.name):toTString(),
				cname=t.name,
				status=status,
				entity=t.display_entity,
				talent=t.id,
				desc=self.actor:getTalentFullDescription(t),
				color=function() return {0xFF, 0xFF, 0xFF} end
			}
		end
	end
	table.sort(talents, function(a,b) return a.cname < b.cname end)
	for i, node in ipairs(talents) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end

	list = {
		{ char='', name=(_t'#{bold}#Choose a talent#{normal}#'):toTString(), status='', hotkey='', desc=_t"All talents that can be used with Contingency.", color=function() return colors.simple(colors.LIGHT_GREEN) end, nodes=talents, shown=true },
		chars = chars,
	}
	self.list = list
end
