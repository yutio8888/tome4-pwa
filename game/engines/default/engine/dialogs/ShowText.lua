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
local Textzone = require "engine.ui.Textzone"

--- Show Text
-- @classmod engine.dialogs.ShowText
module(..., package.seeall, class.inherit(Dialog))

function _M:init(title, file, replace, w, h, on_exit, accept_key)
	local rw, rh = w, h
	w = math.floor(w or game.w * 0.6)
	h = math.floor(h or game.h * 0.8)

	Dialog.init(self, title or _t"Text", w, h)

	self:generateList(file, replace)

	self.key:addBinds{
		ACCEPT = accept_key and "EXIT",
		EXIT = function()
			game:unregisterDialog(self)
			if on_exit then on_exit() end
		end,
	}

	local mobile = util.isMobileUI()
	local b_close = nil
	local close_reserve = 0
	if mobile then
		local Button = require "engine.ui.Button"
		local is_zh = (util and util.isZhHans and util.isZhHans())
			or (type(config) == "table" and type(config.settings) == "table" and type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh")
		local close_lbl = is_zh and "关闭" or (_t and _t"Close" or "Close")
		local btn_h = math.max(44, math.floor((util.dp and util.dp(44)) or 44))
		b_close = Button.new{
			text = close_lbl,
			height = btn_h,
			fct = function() self.key:triggerVirtual("EXIT") end,
		}
		self.b_close = b_close
		close_reserve = (b_close.h or btn_h) + 8
	end

	if mobile and self.resize then self:resize(self.w, self.h, true) end
	self.c_desc = Textzone.new{width=math.floor(self.iw - 10), height=self.ih, no_color_bleed=true, auto_height=true, scrollbar=mobile or nil, text=self.text}
	if mobile then
		local ih = self.getMobileOutsideCloseSize and select(4, self:getMobileOutsideCloseSize(rw, rh)) or self.ih
		local max_h = math.max(1, ih - close_reserve)
		if self.c_desc.h > max_h then
			self.c_desc.auto_height = false
			self.c_desc.h = max_h
			if self.c_desc.dest_area then self.c_desc.dest_area.h = max_h end
			self.c_desc.scrollbar = true
			if self.c_desc.generate then self.c_desc:generate() end
		else
			self.c_desc.scrollbar = nil
		end
	end

	if mobile and b_close then
		local natural_w = self.c_desc.w
		self._mobileLayout = function(d, reclamp)
			if not reclamp then return end
			local btn = d.b_close
			btn.force_h = math.max(44, util.dp(44))
			btn:generate()
			local fitText = require("engine.ui.MobileDialogCompat").fitText
			fitText(d.c_desc, math.min(d.iw, natural_w), d.ih - btn.h - 8, true)
			d.ui_by_ui[btn].top = d.c_desc.h + 8
		end
		self:loadUI{
			{left=0, top=0, ui=self.c_desc},
			{right=0, top=self.c_desc.h + 8, ui=b_close},
		}
	else
		self:loadUI{
			{left=0, top=0, ui=self.c_desc},
		}
	end
	self:setupUI(not rw, not rh)
end

function _M:generateList(file, replace)
	local f, err = loadfile("/data/texts/"..file..".lua")
	if not f and err then error(err) end
	local env = setmetatable({}, {__index=_G})
	setfenv(f, env)
	local str = f()

	str = str:gsub("@([^@]+)@", function(what)
		if not replace[what] then return "" end
		return util.getval(replace[what])
	end)

	self.text = str

	if env.title then
		self.title = env.title
	end

	return true
end
