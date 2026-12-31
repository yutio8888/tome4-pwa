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
local GenericContainer = require "engine.ui.GenericContainer"
local Button = require "engine.ui.Button"

local function mtr(en, zh)
	local tr = _t and _t(en) or en
	if tr ~= en then return tr end
	if util and util.isZhHans and util.isZhHans() and zh then return zh end
	return tr
end

local function getMobileSafeSize()
	local sw = (game and game.w) or 800
	local sh = (game and game.h) or 600
	if util and type(util.getHudSafeArea) == "function" then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			return safe.w, safe.h
		end
	end
	if type(core) == "table" and core.display and type(core.display.getSafeArea) == "function" then
		local _, _, saw, sah = core.display.getSafeArea()
		if type(saw) == "number" and saw > 0 and type(sah) == "number" and sah > 0 then
			return saw, sah
		end
	end
	return sw, sh
end

local function getWhitelistedMapTapMode()
	local mode = nil
	if game and game.uiset and type(game.uiset.getMapTapMode) == "function" then
		mode = game.uiset:getMapTapMode()
	elseif type(config) == "table" and type(config.settings) == "table" then
		mode = config.settings.mobile_map_tap_mode
	end
	if mode == "smart" or mode == "direct" or mode == "disabled" or mode == "confirm" then
		return mode
	end
	return "confirm"
end

local function isTouchSynthesized()
	local ok, tm = pcall(require, "engine.TouchManager")
	if ok and type(tm) == "table" and type(tm.isSynthesizing) == "function" then
		return tm:isSynthesizing() and true or false
	end
	return false
end

module(..., package.seeall, class.inherit(Dialog))

function _M:_computeMobileMetrics(map, b_close, b_go)
	local dp = (util and util.dp) or function(v) return v end
	local sw, sh = getMobileSafeSize()
	local pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp(16))), math.floor(sh * 0.06))
	local btn_h = math.max(44, math.floor(dp(44)))
	local footer_h = math.max(
		(b_close and b_close.h) or btn_h,
		(b_go and b_go.h) or 0
	) + 8
	local avail_w = math.max(96, sw - pad_x * 2 - 48)
	local avail_h = math.max(72, sh - pad_y * 2 - 76 - footer_h)

	local bsize = 10
	while (map.w * bsize > avail_w or map.h * bsize > avail_h) and bsize > 3 do
		bsize = bsize - 1
	end
	local t_per_w = math.max(1, math.min(map.w, math.floor(avail_w / bsize)))
	local t_per_h = math.max(1, math.min(map.h, math.floor(avail_h / bsize)))
	local mw = t_per_w * bsize
	local mh = t_per_h * bsize
	return bsize, mw, mh, t_per_w, t_per_h, sw, sh
end

function _M:_setMobilePreview(pt)
	self._mobile_preview = pt
	if self.b_mobile_go then
		self.b_mobile_go.disabled = (pt == nil)
	end
end

function _M:_confirmMobilePreview()
	if not self._mobile_preview then return false end
	local tx, ty = self._mobile_preview.x, self._mobile_preview.y
	self:_setMobilePreview(nil)
	game.player:mouseMove(tx, ty)
	game:unregisterDialog(self)
	return true
end

function _M:_buildMapContainer(map, mw, mh, t_per_w, t_per_h, b_close, b_go)
	local mobile = self.is_mobile
	local mc = GenericContainer.new{ width = mw, height = mh }
	local uis = { { left = 0, top = 0, ui = mc } }
	if mobile then
		self.b_mobile_close = b_close
		self.b_mobile_go = b_go
		if b_go then
			b_go.disabled = (self._mobile_preview == nil)
			uis[#uis + 1] = { left = 0, top = mh + 6, ui = b_go }
		end
		if b_close then
			local min_footer_w = (b_go and (b_go.w or 80) or 0) + (b_close.w or 60) + (b_go and 8 or 0)
			if b_go and mw < min_footer_w then
				uis[#uis + 1] = { left = (b_go.w or 80) + 8, top = mh + 6, ui = b_close }
			else
				uis[#uis + 1] = { right = 0, top = mh + 6, ui = b_close }
			end
		end
	end

	game.minimap_scroll_x = util.bound(game.minimap_scroll_x or 0, 0, math.max(0, map.w - t_per_w))
	game.minimap_scroll_y = util.bound(game.minimap_scroll_y or 0, 0, math.max(0, map.h - t_per_h))

	local zone = mc.mouse:registerZone(0, 0, mc.w, mc.h, function(button, mx, my, xrel, yrel, bx, by, event)
		if event == "out" then game.tooltip_x, game.tooltip_y = 1, 1 return end

		game.tooltip_x, game.tooltip_y = 1, 1
		local basex, basey = math.floor(bx / self.bsize), math.floor(by / self.bsize)
		local dx, dy = (game.minimap_scroll_x or 0) + basex, (game.minimap_scroll_y or 0) + basey
		-- M22: reject out-of-bounds trailing/outside coordinates before tooltip, preview, or mouseMove
		if basex < 0 or basex >= t_per_w or basey < 0 or basey >= t_per_h
			or dx < 0 or dx >= map.w or dy < 0 or dy >= map.h then
			return
		end
		if game.tooltip then
			local ts = game.tooltip:getTooltipAtMap(dx, dy, dx, dy)
			if ts then game.tooltip:set(ts) game.tooltip:display() else game.tooltip:erase() end
		end

		if button == "right" then
			game.minimap_scroll_x = dx - math.floor(t_per_w / 2)
			game.minimap_scroll_y = dy - math.floor(t_per_h / 2)

			game.minimap_scroll_x = util.bound(game.minimap_scroll_x, 0, math.max(0, map.w - t_per_w))
			game.minimap_scroll_y = util.bound(game.minimap_scroll_y, 0, math.max(0, map.h - t_per_h))
		elseif button == "left" and not xrel and not yrel and event == "button" then
			if mobile and isTouchSynthesized() then
				local mode = getWhitelistedMapTapMode()
				if mode == "disabled" then
					if map.moveViewSurround then map:moveViewSurround(dx, dy, 1000, 1000) end
					return
				elseif mode == "confirm" or mode == "smart" then
					local confirmed = false
					if self._mobile_preview then
						if self._mobile_preview.x == dx and self._mobile_preview.y == dy then
							confirmed = true
						else
							local dp_fn = (util and util.dp) or function(v) return v end
							local tol = math.max(1, dp_fn(18))
							local px = (self._mobile_preview.x - (game.minimap_scroll_x or 0) + 0.5) * self.bsize
							local py = (self._mobile_preview.y - (game.minimap_scroll_y or 0) + 0.5) * self.bsize
							local ddx = bx - px
							local ddy = by - py
							if (ddx * ddx + ddy * ddy) <= (tol * tol) then
								confirmed = true
							end
						end
					end
					if confirmed then
						self:_confirmMobilePreview()
					else
						self:_setMobilePreview({ x = dx, y = dy })
						if map.moveViewSurround then map:moveViewSurround(dx, dy, 1000, 1000) end
					end
					return
				else
					game.player:mouseMove(dx, dy)
					game:unregisterDialog(self)
					return
				end
			end
			game.player:mouseMove(dx, dy)
			if mobile then game:unregisterDialog(self) end
		elseif xrel or yrel then
			game.level.map:moveViewSurround(dx, dy, 1000, 1000)
		elseif event == "button" and button == "middle" then
			self.key:triggerVirtual("SHOW_MAP")
		end
	end, nil, nil, true)

	if mobile and zone and (map.w > t_per_w or map.h > t_per_h) then
		self._drag_acc_x = 0
		self._drag_acc_y = 0
		local max_sx = math.max(0, map.w - t_per_w)
		local max_sy = math.max(0, map.h - t_per_h)
		local drag_handler = function(gx, gy, dx, dy, phase, start_x, start_y, key)
			if phase == "end" or phase == "cancel" then
				self._drag_acc_x = 0
				self._drag_acc_y = 0
				return
			end
			if phase == "start" then
				self._drag_acc_x = 0
				self._drag_acc_y = 0
			end
			self:_setMobilePreview(nil)
			local bsize = math.max(1, self.bsize or 1)
			self._drag_acc_x = (self._drag_acc_x or 0) + (dx or 0)
			self._drag_acc_y = (self._drag_acc_y or 0) + (dy or 0)
			local step_x = math.modf(self._drag_acc_x / bsize)
			local step_y = math.modf(self._drag_acc_y / bsize)
			if step_x ~= 0 then
				self._drag_acc_x = self._drag_acc_x - step_x * bsize
				game.minimap_scroll_x = util.bound((game.minimap_scroll_x or 0) - step_x, 0, max_sx)
			end
			if step_y ~= 0 then
				self._drag_acc_y = self._drag_acc_y - step_y * bsize
				game.minimap_scroll_y = util.bound((game.minimap_scroll_y or 0) - step_y, 0, max_sy)
			end
		end
		mc.on_touch_drag = drag_handler
		zone.on_touch_drag = drag_handler
	end
	self.c_map = mc
	self._map_zone = zone

	self:loadUI(uis)
end

function _M:init(mm_mode)
	self.mm_mode = mm_mode
	self.title_shadow = false
	self.color = {r=0x3a, g=0x35, b=0x33}

	self.ui = "parchment"

	local mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self.is_mobile = mobile
	self.bsize = 10
	local map = game.level.map
	local mw, mh, t_per_w, t_per_h
	local b_close = nil
	local b_go = nil

	if mobile then
		local dp = (util and util.dp) or function(v) return v end
		local btn_h = math.max(44, math.floor(dp(44)))
		b_close = Button.new{ text = mtr("Close", "关闭"), height = btn_h, fct = function() game:unregisterDialog(self) end }
		local mode = getWhitelistedMapTapMode()
		if mode == "smart" or mode == "confirm" then
			b_go = Button.new{ text = mtr("Go Here", "前往此处"), height = btn_h, disabled = true, fct = function() self:_confirmMobilePreview() end }
		end
		local sw, sh
		self.bsize, mw, mh, t_per_w, t_per_h, sw, sh = self:_computeMobileMetrics(map, b_close, b_go)
		self._last_safe_w, self._last_safe_h = sw, sh
	else
		mw, mh = map.w * self.bsize, map.h * self.bsize
		local Mw, Mh = math.floor(game.w * 0.9), math.floor(game.h * 0.9)
		while mw > Mw or mh > Mh do
			if self.bsize <= 22 then break end
			self.bsize = self.bsize - 1
			mw, mh = map.w * self.bsize, map.h * self.bsize
		end
		mw = math.min(mw, Mw)
		mh = math.min(mh, Mh)
		t_per_w, t_per_h = math.max(1, math.floor(mw / self.bsize)), math.max(1, math.floor(mh / self.bsize))
	end

	self._mobile_mw = mw
	self._mobile_mh = mh
	self._mobile_preview = nil

	local title = ("Map: #0080FF#%s"):tformat(game.old_zone_name)
	if mobile and core.browser then title = title:gsub("#0080FF#", "#FFE2A4#", 1) end
	Dialog.init(self, title, 1, 1)

	self:_buildMapContainer(map, mw, mh, t_per_w, t_per_h, b_close, b_go)
	self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
	self.key:addBind("ACCEPT", function() game:unregisterDialog(self) end)
	self.key:addBind("SHOW_MAP", function() game:unregisterDialog(self) end)
	self:setupUI(true, true)
	self:setFocus(1)

	if game.playSound then game:playSound("actions/read") end

	if game.uiset then
		self._prev_no_minimap = game.uiset.no_minimap
		game.uiset.no_minimap = true
	end
	if game.level.map._map and game.level.map._map.setupMiniMapGridSize then
		game.level.map._map:setupMiniMapGridSize(self.bsize)
	end
end

function _M:reclampToSafeArea()
	if self.is_mobile and game and game.level and game.level.map then
		local sw, sh = getMobileSafeSize()
		local safe_changed = (sw ~= self._last_safe_w or sh ~= self._last_safe_h)
		if safe_changed then
			-- N239: Compute fresh desired map & dialog size from new safe area so re-expanding restores full size
			local map = game.level.map
			local dp = (util and util.dp) or function(v) return v end
			local btn_h = math.max(44, math.floor(dp(44)))
			local b_close = self.b_mobile_close or Button.new{ text = mtr("Close", "关闭"), height = btn_h, fct = function() game:unregisterDialog(self) end }
			local mode = getWhitelistedMapTapMode()
			local b_go = self.b_mobile_go
			if (mode == "smart" or mode == "confirm") and not b_go then
				b_go = Button.new{ text = mtr("Go Here", "前往此处"), height = btn_h, disabled = true, fct = function() self:_confirmMobilePreview() end }
			end
			local mw, mh, t_per_w, t_per_h
			self.bsize, mw, mh, t_per_w, t_per_h, sw, sh = self:_computeMobileMetrics(map, b_close, b_go)
			self._last_safe_w, self._last_safe_h = sw, sh
			self._mobile_mw, self._mobile_mh = mw, mh
			self:_setMobilePreview(nil)
			self:_buildMapContainer(map, mw, mh, t_per_w, t_per_h, b_close, b_go)
			self:setupUI(true, true)
			if map._map and map._map.setupMiniMapGridSize then
				map._map:setupMiniMapGridSize(self.bsize)
			end
		end
	end
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end
	if self.is_mobile and game and game.level and game.level.map then
		local dp = (util and util.dp) or function(v) return v end
		local btn_h = math.max(44, math.floor(dp(44)))
		local b_close = self.b_mobile_close or Button.new{ text = mtr("Close", "关闭"), height = btn_h, fct = function() game:unregisterDialog(self) end }
		local b_go = self.b_mobile_go
		local close_h = math.max((b_close and b_close.h) or btn_h, (b_go and b_go.h) or 0)
		local overflow = ((self._mobile_mw or 0) > self.iw) or (((self._mobile_mh or 0) + 6 + close_h) > self.ih)
		if overflow or self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih then
			if overflow then
				local map = game.level.map
				local max_w = math.max(3, math.min(self._mobile_mw or self.iw, self.iw))
				local max_h = math.max(3, math.min(self._mobile_mh or self.ih, math.max(3, self.ih - close_h - 6)))
				while (map.w * self.bsize > max_w or map.h * self.bsize > max_h) and self.bsize > 3 do
					self.bsize = self.bsize - 1
				end
				local t_per_w = math.max(1, math.min(map.w, math.floor(max_w / self.bsize)))
				local t_per_h = math.max(1, math.min(map.h, math.floor(max_h / self.bsize)))
				local mw, mh = t_per_w * self.bsize, t_per_h * self.bsize
				self._mobile_mw, self._mobile_mh = mw, mh
				self:_setMobilePreview(nil)
				self:_buildMapContainer(map, mw, mh, t_per_w, t_per_h, b_close, b_go)
				self:setupUI(true, true)
				if map._map and map._map.setupMiniMapGridSize then
					map._map:setupMiniMapGridSize(self.bsize)
				end
			end
			self._last_layout_iw, self._last_layout_ih = self.iw, self.ih
		end
	end
end

function _M:unload()
	if game and game.uiset then
		if self.is_mobile then
			game.uiset.no_minimap = self._prev_no_minimap
		else
			game.uiset.no_minimap = nil
		end
		if game.uiset.setupMinimap and game.level then
			game.uiset:setupMinimap(game.level)
		end
	end

	if self.mm_mode then self.mm_mode() end
end

function _M:innerDisplay(x, y, nb_keyframes)
	if not game.level then return end
	local map = game.level.map

	local disp_w = (self.is_mobile and self._mobile_mw) or self.iw
	local disp_h = (self.is_mobile and self._mobile_mh) or self.ih
	local w = math.floor(disp_w / self.bsize)
	local h = math.floor(disp_h / self.bsize)

	-- Preserve the minimap's explored tiles and markers. A lighter backing
	-- separates the black corridors from the unexplored area.
	if self.is_mobile and core.browser then
		core.display.drawQuad(x + self.ix, y + self.iy, w*self.bsize, h*self.bsize, 46, 56, 59, 255)
	end
	map:minimapDisplay(x + self.ix, y + self.iy, game.minimap_scroll_x, game.minimap_scroll_y, w, h, 0.85)
	if self.is_mobile and self._mobile_preview and type(core) == "table" and core.display and core.display.drawQuad then
		local px = self._mobile_preview.x - (game.minimap_scroll_x or 0)
		local py = self._mobile_preview.y - (game.minimap_scroll_y or 0)
		if px >= 0 and py >= 0 and px < w and py < h then
			local sx0 = x + self.ix + px * self.bsize
			local sy0 = y + self.iy + py * self.bsize
			local bs = self.bsize
			local dq = core.display.drawQuad
			dq(sx0, sy0, bs, bs, 255, 215, 70, 90)
			dq(sx0, sy0, bs, 1, 255, 225, 90, 245)
			dq(sx0, sy0 + bs - 1, bs, 1, 255, 225, 90, 245)
			dq(sx0, sy0, 1, bs, 255, 225, 90, 245)
			dq(sx0 + bs - 1, sy0, 1, bs, 255, 225, 90, 245)
		end
	end
end
