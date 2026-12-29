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
local Base = require "engine.ui.Base"
local Focusable = require "engine.ui.Focusable"

--- A generic UI checkbox
-- @classmod engine.ui.Checkbox
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.title = assert(t.title, "no checkbox title")
	self.text = t.text or ""
	self.checked = t.default
	self.check_first = not t.check_last
	self.fct = t.fct or function() end
	self.on_change = t.on_change

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.check = self:getUITexture("ui/checkbox.png")
	self.tick = self:getUITexture("ui/checkbox-ok.png")

	-- Draw UI
	self.tex = self:drawFontLine(self.font, self.title)
	self.w, self.h = self.tex.w + self.check.w, math.max(self.font_h, self.check.h)
	if util.isMobileUI() then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())
		local safe_h = (type(safe) == "table" and type(safe.h) == "number" and safe.h > 0) and safe.h or ((type(game) == "table" and game.h) or 600)
		local min_h = math.min(math.floor(util.dp(34)), math.max(self.font_h + 6, math.floor(safe_h * 0.14)))
		self.w = math.max(self.w, self.tex.w + self.check.w + math.min(12, math.floor(util.dp(12))))
		self.h = math.max(self.h, self.font_h + 6, min_h)
	end



	-- Add UI controls
	self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		if event == "button" then
			self:select()
		end
	end)
	self.key:addBind("ACCEPT", function() self.fct(self.checked) end)
	self.key:addCommands{
		_SPACE = function() self:select() end,
	}
end

function _M:select()
	self.checked = not self.checked
	self:sound("button")
	if self.on_change then self.on_change(self.checked) end
end

function _M:display(x, y, nb_keyframes)
	local cy = util.isMobileUI() and math.floor((self.h - self.check.h) / 2) or 0
	if self.check_first then
		if self.text_shadow then self:textureToScreen(self.tex, x+1 + self.check.w, y+1 + (self.h - self.tex.h) / 2, 0, 0, 0, self.text_shadow) end
		self:textureToScreen(self.tex, x + self.check.w, y + (self.h - self.tex.h) / 2)
		if self.focused then
			self.check.t:toScreenFull(x, y + cy, self.check.w, self.check.h, self.check.tw, self.check.th)
		else
			self.check.t:toScreenFull(x, y + cy, self.check.w, self.check.h, self.check.tw, self.check.th)
		end
		if self.checked then
			self.tick.t:toScreenFull(x, y + cy, self.tick.w, self.tick.h, self.tick.tw, self.tick.th)
		end
	else
		if self.text_shadow then self:textureToScreen(self.tex, x+1, y+1 + (self.h - self.tex.h) / 2, 0, 0, 0, self.text_shadow) end
		self:textureToScreen(self.tex, x, y + (self.h - self.tex.h) / 2)
		if self.focused then
			self.check.t:toScreenFull(x + self.tex.w, y + cy, self.check.w, self.check.h, self.check.tw, self.check.th)
		else
			self.check.t:toScreenFull(x + self.tex.w, y + cy, self.check.w, self.check.h, self.check.tw, self.check.th)
		end
		if self.checked then
			self.tick.t:toScreenFull(x + self.tex.w, y + cy, self.tick.w, self.tick.h, self.tick.tw, self.tick.th)
		end
	end
end
