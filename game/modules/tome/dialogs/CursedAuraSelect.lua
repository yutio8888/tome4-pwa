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
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local List = require "engine.ui.List"
local Savefile = require "engine.Savefile"
local Map = require "engine.Map"

module(..., package.seeall, class.inherit(Dialog))

function _M:init(actor)
	self.actor = actor
	local mobile = util.isMobileUI()
	Dialog.init(self, _t"Cursed Aura Selection", mobile and util.dp(320) or 1, mobile and game.h * 0.90 or 1)
	self.key:addBinds{ EXIT = function() game:unregisterDialog(self) end }
	if mobile then self:resize(self.w, self.h, true, true) end

	self:generateList()

	local width = mobile and self.iw or 350
	local c_desc = Textzone.new{width=width, auto_height=true, text=_t"A malevolent aura begins to form around you. Choose your curse:"}
	local list_h = 400
	if mobile then
		local cap = math.floor(self.ih / 3)
		if c_desc.h > cap then
			c_desc = Textzone.new{width=width, height=cap, scrollbar=true, text=c_desc.text}
		end
		-- List maps taps in a partial row to the last visible curse.
		local row_h = List:mobileRowHeight()
		local rows = math.floor((self.ih - c_desc.h - 4) / row_h)
		list_h = math.max(1, math.min(rows, #self.list)) * row_h
	end
	local c_list = List.new{width=width, height=list_h, scrollbar=mobile or nil, nb_items=#self.list, list=self.list, fct=function(item) self:use(item) end}
	if mobile then self.c_desc, self.c_list = c_desc, c_list end
	self:loadUI{
		{left=0, top=0, ui=c_desc},
		{left=0, bottom=0, ui=c_list},
	}
	self:setFocus(c_list)
	self:setupUI(not mobile, true)

	self.key:addCommands{ __TEXTINPUT = function(c) if self.list and self.list.chars[c] then self:use(self.list[self.list.chars[c]]) end end}
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:use(item)
	if not item then return end
	
	game:unregisterDialog(self)
	
	local t = self.actor:getTalentFromId(self.actor.T_DEFILING_TOUCH)
	t.setCursedAura(self.actor, t, item.curse)
end

function _M:generateList()
	local list = {}
	
	local t = self.actor:getTalentFromId(self.actor.T_DEFILING_TOUCH)
	local curses = t.getCurses(self.actor, t)
	for i, curse in pairs(curses) do
		list[#list+1] = {name=self.actor.tempeffect_def[curse].desc, curse=curse}
	end
	-- print("* CAS", #list, list[1].name, list[5].name)
	
	local chars = {}
	for i, v in ipairs(list) do
		v.name = self:makeKeyChar(i)..") "..v.name
		chars[self:makeKeyChar(i)] = i
	end
	list.chars = chars
	
	self.list = list
end
