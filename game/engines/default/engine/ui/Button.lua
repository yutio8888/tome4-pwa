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

--- A generic UI button
-- @classmod engine.ui.Button
module(..., package.seeall, class.inherit(Base, Focusable))

frame_ox1 = -5
frame_ox2 = 5
frame_oy1 = -5
frame_oy2 = 5

function _M:init(t)
	self.text = assert(t.text, "no button text")
	self.fct = assert(t.fct, "no button fct")
	self.on_select = t.on_select
	self.force_w = t.width
	self.force_h = t.height
	self.disabled = t.disabled and true or false
	if t.can_focus ~= nil then self.can_focus = t.can_focus end
	if t.can_focus_mouse ~= nil then self.can_focus_mouse = t.can_focus_mouse end
	self.alpha_unfocus = t.alpha_unfocus or 1

	Base.init(self, t)
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	-- Draw UI
	self.font:setStyle("bold")
	local w, h = self.font:size(self.text)
	self.iw, self.ih = w, h
	if self.force_w then w = self.force_w end
	self.w, self.h = w - frame_ox1 + frame_ox2, h - frame_oy1 + frame_oy2
	if self.force_h then
		local want_h = math.max(self.h, math.floor(self.force_h) - 6)
		self._text_oy = math.floor((want_h - self.h) / 2)
		self.h = want_h
	else
		self._text_oy = 0
	end
	local mobile = util and util.isMobileUI and util.isMobileUI()
	self._text_ox = (self.force_w and mobile) and math.max(0, math.floor((w - self.iw) / 2)) or 0

	local draw_w = w
	local vis_w = self.iw
	if mobile then
		if type(self.text) == "string" and self.text:find("#", 1, true) then
			local clean = self.text:gsub("#[^#]*#", "")
			local cw = self.font:size(clean)
			if type(cw) == "number" and cw > 0 then vis_w = cw end
		end
		if self.force_w and type(vis_w) == "number" and vis_w > w then
			-- Request full unclipped single-line texture width so C font:draw() does not crop before scaling
			draw_w = vis_w
		end
	end

	self.tex = self:drawFontLine(self.font, self.text, draw_w)
	if mobile then
		local tex_w = (self.tex and self.tex.w and self.tex.w > 0) and math.min(vis_w or self.tex.w, self.tex.w) or (vis_w or 0)
		local tex_h = (self.tex and self.tex.h) or self.ih
		if self.force_w then
			self._text_ox = (self.tex and self.tex.w and self.tex.w > w) and 0 or math.max(0, math.floor((w - tex_w) / 2))
		end
		if self.force_h then
			local inner_h = self.h + frame_oy1 - frame_oy2
			self._text_oy = math.floor((inner_h - tex_h) / 2)
		end
	end
	self.font:setStyle("normal")

	-- Add UI controls
	self.mouse:registerZone(0, 0, self.w+6, self.h+6, function(button, x, y, xrel, yrel, bx, by, event)
		if self.hide or self.disabled then return end
		if self.on_select then self.on_select() end
		if button == "left" and event == "button" then self:sound("button") self.fct() end
	end)
	self.key:addBind("ACCEPT", function() if self.disabled then return end self:sound("button") self.fct() end)

	self.rw, self.rh = w, h
	self.frame = self:makeFrame("ui/button", self.w, self.h)
	self.frame_sel = self:makeFrame("ui/button_sel", self.w, self.h)

	-- Add a bit of padding
	self.w = self.w + 6
	self.h = self.h + 6
end

local function drawButtonTex(self, tex, tx, ty, r, g, b, a)
	if util and util.isMobileUI and util.isMobileUI() and self.force_w and self.rw then
		if self.rw <= 0 then return end
		if tex and tex.w and tex.w > self.rw then
			local s = self.rw / tex.w
			local dw = self.rw
			local dh = tex.h * s
			local tw = (tex.tw or tex.w) * s
			local th = (tex.th or tex.h) * s
			local oy = math.floor((tex.h - dh) * 0.5)
			return tex.t:toScreenFull(tx, ty + oy, dw, dh, tw, th, r, g, b, a)
		end
	end
	return self:textureToScreen(tex, tx, ty, r, g, b, a)
end

function _M:display(x, y, nb_keyframes, ox, oy)
	self.last_display_x = ox
	self.last_display_y = oy

	if self.hide then return end

	x = x + 3
	y = y + 3
	ox = ox + 3
	oy = oy + 3
	local tx = x - frame_ox1 + (self._text_ox or 0)
	local ty = y - frame_oy1 + (self._text_oy or 0)
	if self.disabled then
		local da = 0.38
		self:drawFrame(self.frame, x, y, 0.75, 0.75, 0.75, da)
		drawButtonTex(self, self.tex, tx, ty, 0.8, 0.8, 0.8, da)
		return
	end
	local mx, my, button = core.mouse.get()
	if self.focused then
		if button == 1 and mx > ox and mx < ox+self.w and my > oy and my < oy+self.h then
			self:drawFrame(self.frame, x, y, 0, 1, 0, 1)
		elseif self.glow then
			local v = self.glow + (1 - self.glow) * (1 + math.cos(core.game.getTime() / 300)) / 2
			self:drawFrame(self.frame, x, y, v*0.8, v, 0, 1)
		else
			self:drawFrame(self.frame_sel, x, y)
		end
		if self.text_shadow then drawButtonTex(self, self.tex, tx+1, ty+1, 0, 0, 0, self.text_shadow) end
		drawButtonTex(self, self.tex, tx, ty)
	else
		if self.glow then
			local v = self.glow + (1 - self.glow) * (1 + math.cos(core.game.getTime() / 300)) / 2
			self:drawFrame(self.frame, x, y, v*0.8, v, 0, self.alpha_unfocus)
		else
			self:drawFrame(self.frame, x, y, 1, 1, 1, self.alpha_unfocus)
		end

		if self.focus_decay and not self.glow then
			self:drawFrame(self.frame_sel, x, y, 1, 1, 1, self.alpha_unfocus * self.focus_decay / self.focus_decay_max_d)
			self.focus_decay = self.focus_decay - nb_keyframes
			if self.focus_decay <= 0 then self.focus_decay = nil end
		end
		if self.text_shadow then drawButtonTex(self, self.tex, tx+1, ty+1, 0, 0, 0, self.alpha_unfocus * self.text_shadow) end
		drawButtonTex(self, self.tex, tx, ty, 1, 1, 1, self.alpha_unfocus)
	end
end
