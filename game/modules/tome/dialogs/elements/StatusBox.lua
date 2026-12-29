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
local Base = require "engine.ui.Base"

--- A talent trees display
module(..., package.seeall, class.inherit(Base))

-- A status box.
-- width : sets width
-- delay: if not nil, the text will disappear after that much seconds
-- text and color can be set, that updates frame counter
function _M:init(t)
	self.w = t.width
	self.text = ""
	self.color = t.color or {r=255,g=255,b=255}
	self.delay = t.delay
	-- Engine keyframes run at a fixed 30 keyframes/second regardless of display_fps.
	self.frame_delay = t.delay and (t.delay * 30) or nil
	self.frame_decay = 0

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()
	self.h = self.font_h

	self:setTextColor(self.text, self.color)
	self.iw, self.ih = self.w, self.h

	self.w = self.w + 6
	self.h = self.h + 6
end

function _M:setTextColor(text, color)
	self.text = text or self.text
	self.color = color or self.color

	self.text_tex = self:drawFontLine(self.font_bold, self.text)
	self.frame_decay = 0
end

function _M:display(x, y, nb_keyframes)
	local alpha = 1
	if self.frame_delay then
		self.frame_decay = self.frame_decay + nb_keyframes
		if self.frame_decay > self.frame_delay then
			-- ease out over 0.5 s (15 keyframes at 30 keyframes/sec)
			local easetime = 15
			alpha = math.max(0, 1 - (self.frame_decay - self.frame_delay) / easetime)
		end
	end
	local tex = self.text_tex
	if not tex then return end
	if not (util and util.isMobileUI and util.isMobileUI()) then
		self:textureToScreen(tex, x + 3 + (self.iw - tex.w) / 2, y + 3, self.color.r/255, self.color.g/255, self.color.b/255, alpha)
		return
	end
	local avail_w = self.iw or 0
	local avail_h = self.ih or self.font_h or 0
	if avail_w <= 0 or avail_h <= 0 then return end
	local raw_w = tex.w or 0
	local raw_h = tex.h or 0
	if raw_w <= 0 or raw_h <= 0 then return end
	local r, g, b = self.color.r / 255, self.color.g / 255, self.color.b / 255
	if (raw_w > avail_w or raw_h > avail_h) and tex.t and tex.t.toScreenFull then
		local scale = math.min(avail_w / raw_w, avail_h / raw_h)
		local dw = math.max(1, math.min(avail_w, math.floor(raw_w * scale + 0.5)))
		local dh = math.max(1, math.min(avail_h, math.floor(raw_h * scale + 0.5)))
		local tw = (tex.tw or raw_w) * (dw / raw_w)
		local th = (tex.th or raw_h) * (dh / raw_h)
		local dx = x + 3 + math.floor((avail_w - dw) / 2)
		local dy = y + 3 + math.floor((avail_h - dh) / 2)
		tex.t:toScreenFull(dx, dy, dw, dh, tw, th, r, g, b, alpha)
	else
		local dx = x + 3 + math.floor((avail_w - raw_w) / 2)
		local dy = y + 3 + math.floor((avail_h - raw_h) / 2)
		self:textureToScreen(tex, dx, dy, r, g, b, alpha)
	end
end

