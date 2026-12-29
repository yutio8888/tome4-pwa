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
local Module = require "engine.Module"
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textbox = require "engine.ui.Textbox"

--- Generic popup for getting text
-- @classmod engine.dialogs.GetText
module(..., package.seeall, class.inherit(Dialog))

local function utf8Len(s)
	if type(s) ~= "string" then return nil end
	if #s == 0 then return 0 end
	local count = 0
	local i, n = 1, #s
	while i <= n do
		local b = string.byte(s, i)
		if b < 0x80 then
			count = count + 1
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF then
			if i + 1 > n then return nil end
			local b2 = string.byte(s, i + 1)
			if b2 < 0x80 or b2 > 0xBF then return nil end
			count = count + 1
			i = i + 2
		elseif b >= 0xE0 and b <= 0xEF then
			if i + 2 > n then return nil end
			local b2, b3 = string.byte(s, i + 1, i + 2)
			local valid_b2 = (b2 >= 0x80 and b2 <= 0xBF)
				and (b ~= 0xE0 or b2 >= 0xA0)
				and (b ~= 0xED or b2 <= 0x9F)
			if not (valid_b2 and b3 >= 0x80 and b3 <= 0xBF) then return nil end
			count = count + 1
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			if i + 3 > n then return nil end
			local b2, b3, b4 = string.byte(s, i + 1, i + 3)
			local valid_b2 = (b2 >= 0x80 and b2 <= 0xBF)
				and (b ~= 0xF0 or b2 >= 0x90)
				and (b ~= 0xF4 or b2 <= 0x8F)
			if not (valid_b2 and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF) then return nil end
			count = count + 1
			i = i + 4
		else
			return nil
		end
	end
	return count
end

function _M:init(title, text, min, max, action, cancel, absolute)
	self.action = action
	self.cancel = cancel
	self.min = min or 2
	self.max = max or 25
	self.absolute = absolute
	self._prompt_title = text or title

	Dialog.init(self, title, 320, 110)

	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	local c_box
	local btn_h = nil
	if is_mobile then
		local dp = (util and util.dp) or function(v) return v end
		local safe_w, safe_h = (game and game.w) or 800, (game and game.h) or 600
		if util and type(util.getHudSafeArea) == "function" then
			local s = util.getHudSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		elseif util and type(util.getSafeArea) == "function" then
			local s = util.getSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		end
		local pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(safe_w * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp(16))), math.floor(safe_h * 0.06))
		local max_iw = math.max(160, math.floor(safe_w - pad_x * 2 - 12))
		local max_ih = math.max(110, math.floor(safe_h - pad_y * 2 - (self.iy or 24) - 8))
		btn_h = math.min(math.max(44, math.floor(dp(44))), math.max(32, math.floor(max_ih * 0.36)))

		c_box = Textbox.new{title=text..": ", text=_t"", chars=30, max_len=self.max, auto_mobile_ime=true, mobile_ime_submit_on_done=true, fct=function(text) self:okclick() end}
		while (c_box.w or 0) > max_iw and (c_box.chars or 0) > 4 do
			c_box.chars = c_box.chars - 1
			if c_box.generate then c_box:generate() else break end
		end
		if (c_box.w or 0) > max_iw and c_box.title ~= "" then
			c_box._mobile_input_title = text or title
			c_box.title = ""
			c_box.size_title = ""
			c_box.title_w = nil
			c_box.title_tex = nil
			c_box.chars = math.max(4, math.floor((max_iw - 16) / math.max(1, c_box.font_mono_w or 8)))
			if c_box.generate then c_box:generate() end
			while (c_box.w or 0) > max_iw and (c_box.chars or 0) > 4 do
				c_box.chars = c_box.chars - 1
				if c_box.generate then c_box:generate() else break end
			end
		end
	else
		c_box = Textbox.new{title=text..": ", text=_t"", chars=30, max_len=self.max, auto_mobile_ime=true, mobile_ime_submit_on_done=true, fct=function(text) self:okclick() end}
	end
	self.c_box = c_box
	local ok = require("engine.ui.Button").new{text=_t"Accept", height=btn_h, fct=function() self:okclick() end}
	local cancel = require("engine.ui.Button").new{text=_t"Cancel", height=btn_h, fct=function() self:cancelclick() end}

	self.key:addBinds{
		EXIT = function() if self.cancel then self.cancel() end game:unregisterDialog(self) end,
	}

	self:loadUI{
		{left=0, top=0, padding_h=10, ui=c_box},
		{left=0, bottom=0, ui=ok},
		{right=0, bottom=0, ui=cancel},
	}
	self:setFocus(c_box)
	self:setupUI(true, true)
end

function _M:on_register()
	if util.isMobileUI() and not self._mobile_ime_opened and self.c_box and self.c_box.openMobileInputBar then
		self._mobile_ime_opened = true
		local open_opts = (self._prompt_title and self._prompt_title ~= "") and { title = self._prompt_title } or nil
		if type(game) == "table" and game.onTickEnd then
			game:onTickEnd(function()
				if type(game) == "table" and game.hasDialog and game:hasDialog(self)
					and type(game.dialogs) == "table" and game.dialogs[#game.dialogs] == self then
					self.c_box:openMobileInputBar(open_opts)
				end
			end)
		elseif type(game) ~= "table" or type(game.dialogs) ~= "table" or game.dialogs[#game.dialogs] == self then
			self.c_box:openMobileInputBar(open_opts)
		end
	end
end

function _M:setText(text)
	self.c_box:setText(text)
end

function _M:okclick()
	self.name = self.c_box.text
	local char_len = utf8Len(self.name)
	if char_len and char_len >= self.min and char_len <= self.max then
		game:unregisterDialog(self)
		self.action(self.name)
	else
		Dialog:simplePopup(_t"Error", ("Must be between %i and %i characters."):tformat(self.min, self.max))
	end
end

function _M:cancelclick()
	self.key:triggerVirtual("EXIT")
end
