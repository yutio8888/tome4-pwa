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

--- A generic UI surface zone
-- @classmod engine.ui.SurfaceZone
module(..., package.seeall, class.inherit(Base, Focusable))

function _M:init(t)
	self.w = assert(t.width, "no surface zone width")
	self.h = assert(t.height, "no surface zone height")
	self.alpha = t.alpha or 200
	self.content_w = t.content_w
	self.content_h = t.content_h
	self.scrollable = (t.content_w ~= nil or t.content_h ~= nil) and true or false
	self.scroll_x = 0
	self.scroll_y = 0

	local sw = math.max(1, math.floor(self.content_w or self.w))
	local sh = math.max(1, math.floor(self.content_h or self.h))
	local surf_scale = (type(config) == "table" and config.settings and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1) and config.settings.screen_zoom or nil
	if surf_scale then
		self.s = core.display.newSurface(sw, sh, surf_scale)
	else
		self.s = core.display.newSurface(sw, sh)
	end

	self.texture, self.texture_w, self.texture_h = self.s:glTexture()

	self.color = t.color or {r=255, g=255, b=255}

	Base.init(self, t)

	if self.scrollable and self.mouse and not self.mouse._sz_scroll_wrapped then
		local orig_delegate = self.mouse.delegate
		self.mouse._sz_scroll_wrapped = true
		self.mouse.delegate = function(m, button, mx, my, xrel, yrel, bx, by, event, name, extra)
			local sx = self.scroll_x or 0
			local sy = self.scroll_y or 0
			if sx ~= 0 or sy ~= 0 then
				mx = mx + sx
				my = my + sy
				if bx then bx = bx + sx end
				if by then by = by + sy end
			end
			return orig_delegate(m, button, mx, my, xrel, yrel, bx, by, event, name, extra)
		end
	end
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.s:updateTexture(self.texture)

	self.can_focus = false
end

function _M:update()
	self.s:updateTexture(self.texture)
end

function _M:positioned(x, y, sx, sy)
	self._last_screen_x = sx or x
	self._last_screen_y = sy or y
end

function _M:touchScroll(dy, dx)
	if not self.scrollable then return end
	local cw = self.content_w or self.w
	local ch = self.content_h or self.h
	local max_x = math.max(0, cw - self.w)
	local max_y = math.max(0, ch - self.h)
	if dx and dx ~= 0 then
		self.scroll_x = util.bound((self.scroll_x or 0) - dx, 0, max_x)
	end
	if dy and dy ~= 0 then
		self.scroll_y = util.bound((self.scroll_y or 0) - dy, 0, max_y)
	end
	self.scroll = self.scroll_y
end

function _M:findTouchTarget(bx, by)
	if not self.scrollable then return nil end
	return {
		widget = self,
		owner = self._owner_dialog,
		mouse = self.mouse,
		to_local = function(gx, gy)
			local ox = self._last_screen_x or 0
			local oy = self._last_screen_y or 0
			return (gx - ox) + (self.scroll_x or 0), (gy - oy) + (self.scroll_y or 0)
		end,
		capture_key = self,
		touch_scroll = function(dy, dx) return self:touchScroll(dy, dx) end,
	}
end

function _M:display(x, y, nb_keyframes, screen_x, screen_y)
	if screen_x then self._last_screen_x = screen_x end
	if screen_y then self._last_screen_y = screen_y end
	if self.scrollable and self.texture and self.texture.toScreenPrecise and self.texture_w and self.texture_w > 0 and self.texture_h and self.texture_h > 0 then
		local cw = self.content_w or self.w
		local ch = self.content_h or self.h
		local draw_w = math.min(self.w, cw)
		local draw_h = math.min(self.h, ch)
		local sx = util.bound(self.scroll_x or 0, 0, math.max(0, cw - draw_w))
		local sy = util.bound(self.scroll_y or 0, 0, math.max(0, ch - draw_h))
		local u0, u1 = sx / self.texture_w, (sx + draw_w) / self.texture_w
		local v0, v1 = sy / self.texture_h, (sy + draw_h) / self.texture_h
		if self.text_shadow then
			self.texture:toScreenPrecise(x+2, y+2, draw_w, draw_h, u0, u1, v0, v1, 0, 0, 0, self.text_shadow)
		end
		self.texture:toScreenPrecise(x, y, draw_w, draw_h, u0, u1, v0, v1)
		-- On mobile, draw subtle edge scroll indicators when content overflows the viewport
		if util and util.isMobileUI and util.isMobileUI() and type(core) == "table" and core.display and core.display.drawQuad then
			local dq = core.display.drawQuad
			local dp_fn = util.dp or function(v) return v end
			local bar_t = math.max(3, math.floor(dp_fn(4)))
			if ch > draw_h and draw_h > 12 then
				local track_x = x + draw_w - bar_t - 2
				local track_y = y + 2
				local track_h = math.max(8, draw_h - 4)
				local max_sy = math.max(1, ch - draw_h)
				local thumb_h = math.max(math.min(track_h, math.max(16, math.floor(dp_fn(20)))), math.floor(track_h * (draw_h / ch)))
				local thumb_y = track_y + math.floor((sy / max_sy) * math.max(0, track_h - thumb_h))
				dq(track_x, track_y, bar_t, track_h, 255, 255, 255, 36)
				dq(track_x, thumb_y, bar_t, thumb_h, 220, 232, 248, 150)
			end
			if cw > draw_w and draw_w > 12 then
				local track_x = x + 2
				local track_y = y + draw_h - bar_t - 2
				local track_w = math.max(8, draw_w - 4 - (ch > draw_h and (bar_t + 4) or 0))
				local max_sx = math.max(1, cw - draw_w)
				local thumb_w = math.max(math.min(track_w, math.max(16, math.floor(dp_fn(20)))), math.floor(track_w * (draw_w / cw)))
				local thumb_x = track_x + math.floor((sx / max_sx) * math.max(0, track_w - thumb_w))
				dq(track_x, track_y, track_w, bar_t, 255, 255, 255, 36)
				dq(thumb_x, track_y, thumb_w, bar_t, 220, 232, 248, 150)
			end
		end
		return
	end
	if self.text_shadow then self.texture:toScreenFull(x+2, y+2, self.w, self.h, self.texture_w, self.texture_h, 0, 0, 0, self.text_shadow) end
	self.texture:toScreenFull(x, y, self.w, self.h, self.texture_w, self.texture_h)
end
