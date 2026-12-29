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
local Shader = require "engine.Shader"
local Dialog = require "engine.ui.Dialog"
local Image = require "engine.ui.Image"
local Textzone = require "engine.ui.Textzone"
local FontPackage = require "engine.FontPackage"
--- A sub dialog for defining an achievement
--
-- See also: @{ShowAchievements}
-- @classmod engine.dialogs.Achievement
module(..., package.seeall, class.inherit(Dialog))

local function bindClose(self)
	self.key:addBinds{
		ACCEPT = "EXIT",
		EXIT = function()
			game:unregisterDialog(self)
			if on_exit then on_exit() end
		end,
	}
end

local function mobileAchievement(self, title, a, frame, image, color)
	local outline = Shader.default.textoutline and Shader.default.textoutline.shad
	self:setTitleShadowShader(outline, 1.5)
	self.ui = "achievement"
	Dialog.init(self, title, 10, 10)
	bindClose(self)
	local text = "#{bold}#"..color..a.name.."#LAST##{normal}#\n"..a.desc
	local last_w, last_h, last_scale, previous
	local function layout()
		local w, h, iw, ih = self:getMobileOutsideCloseSize(math.max(680, util.dp(480)))
		local scale = util.dp(100)
		if w == last_w and h == last_h and scale == last_scale then return false end
		last_w, last_h, last_scale = w, h, scale
		local close = require("engine.ui.Button").new{text=_t"Close", width=math.min(iw-24, util.dp(96)),
			height=math.min(math.max(44, util.dp(44)), math.floor(ih/3)),
			fct=function() self.key:triggerVirtual("EXIT") end}
		local room = ih - close.h - 16
		local side = math.min(154, math.floor(iw * 0.24), room)
		frame.w, frame.h = side, side
		local inset = math.floor(side * 13 / 154)
		image.w, image.h = side - inset*2, side - inset*2
		local desc = Textzone.new{width=iw-side-24, auto_height=true, text=text,
			font={FontPackage:getFont("default"), math.max(20, math.min(30, self.font_h))}}
		if desc.h > room then
			room = room - room % desc.font_h
			desc.auto_height, desc.h, desc.dest_area.h, desc.scrollbar = false, room, room, true
			desc:generate()
			if previous and previous.scrollbar then
				local bar = previous.scrollbar
				desc.scrollbar.pos = bar.pos == bar.max and desc.scrollbar.max or math.min(bar.pos, desc.scrollbar.max)
			end
		end
		previous = desc
		desc:setTextShadow(1)
		desc:setShadowShader(outline, 1.2)
		local row = math.max(side, desc.h)
		local top = 4 + math.floor((row-side)/2)
		self:resize(w, h-ih+row+close.h+16, true)
		self:loadUI{
			{left=6, top=top, ui=frame},
			{left=6+inset, top=top+inset, ui=image},
			{left=side+18, top=4+math.floor((row-desc.h)/2), ui=desc},
			{hcenter=0, bottom=4, ui=close},
		}
		self:setFocus(desc.scrollbar and desc or close)
		self:setupUI(false, false)
		return true
	end
	self._mobileReflow = layout
	layout()
end

function _M:init(title, a)
	local c_frame = Image.new{file="achievement-ui/runes_inner.png", width=154, height=154}
	local c_image = Image.new{file=a.image or "trophy_gold.png", width=128, height=128}
	local color = a.huge and "#GOLD#" or "#LIGHT_GREEN#"
	if util.isMobileUI() then return mobileAchievement(self, title, a, c_frame, c_image, color) end
	local c_desc = Textzone.new{width=500, auto_height=true, text=color..a.name.."#LAST#\n"..a.desc, font={FontPackage:getFont("bold"), 26}}
	c_desc:setTextShadow(1)
	c_desc:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.2)
	self:setTitleShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.5)
	self.ui = "achievement"

	Dialog.init(self, title, 10, 10)

	self:loadUI{
		{left=10, vcenter=0, ui=c_frame},
		{left=10 + (154-128)/2, vcenter=0, ui=c_image},
		{left=c_frame.w+20, vcenter=0, ui=c_desc},
	}
	self:setupUI(true, true, nil, nil, math.max(c_image.h, c_desc.h))

	bindClose(self)
end
