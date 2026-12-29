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

--- Flying Text
-- @classmod engine.FlyingText
module(..., package.seeall, class.make)

local FLYING_TEXT_CACHE_LIMIT = 96
local FLYING_TEXT_CACHE_MAX_LEN = 128

local function getFlyingTextCacheEntry(self, str, color)
	if type(str) ~= "string" or #str > FLYING_TEXT_CACHE_MAX_LEN then
		return nil
	end
	local fscale = (type(config) == "table" and type(config.settings) == "table" and config.settings.font_scale) or 100
	local locale = (type(config) == "table" and type(config.settings) == "table" and config.settings.locale) or ""
	if self._tex_cache_font ~= self.font or self._tex_cache_scale ~= fscale or self._tex_cache_locale ~= locale then
		self._tex_cache = {}
		self._tex_cache_order = {}
		self._tex_cache_slot = 1
		self._tex_cache_font = self.font
		self._tex_cache_scale = fscale
		self._tex_cache_locale = locale
	end
	local key = tostring(color[1] or 255) .. ":" .. tostring(color[2] or 255) .. ":" .. tostring(color[3] or 255) .. "\0" .. str
	local cached = self._tex_cache[key]
	if cached then return cached end

	local gen = self.font:draw(str, str:toTString():maxWidth(self.font), color[1], color[2], color[3])
	if not gen or not gen[1] then return nil end
	local item = gen[1]
	local slot = self._tex_cache_slot
	local old_key = self._tex_cache_order[slot]
	if old_key then
		self._tex_cache[old_key] = nil
	end
	self._tex_cache[key] = item
	self._tex_cache_order[slot] = key
	self._tex_cache_slot = (slot % FLYING_TEXT_CACHE_LIMIT) + 1
	return item
end

local function drawFlyersBody(self, nb_keyframes, mobile_clip, mobile_card, safe_bottom, dels, state)
	local del_n = 0
	for fl, _ in pairs(self.flyers) do
		local zoom = nil
		local x, y = -fl.w / 2, -fl.h / 2
		local tx, ty = fl.x, fl.y
		if mobile_clip then
			local half_w = math.min((fl.w or 0) * 0.5, mobile_clip.w * 0.5)
			local half_h = math.min((fl.h or 0) * 0.5, mobile_clip.h * 0.5)
			tx = util.bound(tx, mobile_clip.x + half_w, mobile_clip.x + mobile_clip.w - half_w)
			ty = util.bound(ty, mobile_clip.y + half_h, mobile_clip.y + mobile_clip.h - half_h)
		elseif mobile_card then
			local half_w = (fl.w or 0) * 0.5
			local half_h = (fl.h or 0) * 0.5
			if tx - half_w < mobile_card.x + mobile_card.w and ty - half_h < mobile_card.y + mobile_card.h then
				ty = mobile_card.y + mobile_card.h + half_h + 2
			end
			if safe_bottom then
				local max_ty = safe_bottom - half_h
				if ty > max_ty then
					ty = math.max(half_h, max_ty)
				end
			end
		end
		core.display.glTranslate(tx, ty, 0)
		state.tx, state.ty = tx, ty

		if fl.duration <= fl.popout_dur then
			zoom = (fl.duration / fl.popout_dur)
			core.display.glScale(zoom, zoom, zoom)
			state.scaled = true
		end

		if self.shadow then fl.item._tex:toScreenFull(x+1, y+1, fl.item.w, fl.item.h, fl.item._tex_w, fl.item._tex_h, 0, 0, 0, self.shadow) end
		fl.item._tex:toScreenFull(x, y, fl.item.w, fl.item.h, fl.item._tex_w, fl.item._tex_h)

		fl.x = fl.x + fl.xvel * nb_keyframes
		fl.y = fl.y + fl.yvel * nb_keyframes
		fl.duration = fl.duration - nb_keyframes

		if zoom then
			core.display.glScale()
			state.scaled = false
		end
		core.display.glTranslate(-tx, -ty, 0)
		state.tx, state.ty = nil, nil

		-- Delete the flyer
		if fl.duration <= 0 then
			del_n = del_n + 1
			dels[del_n] = fl
		end
	end
	return del_n
end

--- Init
-- @string[opt="DroidSans"] fontname
-- @int[opt=12] fontsize
-- @string[opt="DroidSans-Bold"] bigfontname
-- @int[opt=14] bigfontsize
function _M:init(fontname, fontsize, bigfontname, bigfontsize)
	self.font = core.display.newFont(fontname or "/data/font/DroidSans.ttf", fontsize or 12)
	self.bigfont = core.display.newFont(bigfontname or "/data/font/DroidSans-Bold.ttf", bigfontsize or 14)
	self.font_h = self.font:lineSkip()
	self.flyers = {}
	self._dels = {}
	self._draw_state = {}
end

--- @param[type=boolean] v enable the shadowssss
function _M:enableShadow(v)
	self.shadow = v
end

--- Add a new flying text
-- @int x x position
-- @int y y position
-- @int[opt=10] duration
-- @param[type=?number] xvel horizontal velocity
-- @param[type=?number] yvel vertical velocity
-- @string str what the text says
-- @param[type=?table] color color of the text, defaults to colors.White
-- @param[type=?boolean] bigfont use the big font?
-- @return `FlyingText`
function _M:add(x, y, duration, xvel, yvel, str, color, bigfont)
	if not x or not y or not str then return end
	color = color or {255,255,255}
	local item = getFlyingTextCacheEntry(self, str, color)
	if not item then
		local gen = self.font:draw(str, str:toTString():maxWidth(self.font), color[1], color[2], color[3])
		if not gen or not gen[1] then return end
		item = gen[1]
	end
	local f = {
		item = item,
		x=x,
		y=y,
		w=item.w, h=item.h,
		duration=duration or 10,
		xvel = xvel or 0,
		yvel = yvel or 0,
		t = t,
	}
	f.popout_dur = math.max(3, math.floor(f.duration / 4))
	self.flyers[f] = true
	return f
end

--- Removes all FlyingText
function _M:empty()
	self.flyers = {}
end

--- Display loop function
-- @int nb_keyframes
function _M:display(nb_keyframes)
	if not next(self.flyers) then return end

	local dels = self._dels
	if not dels then
		dels = {}
		self._dels = dels
	end
	local state = self._draw_state
	if not state then
		state = {}
		self._draw_state = state
	end
	state.tx, state.ty, state.scaled = nil, nil, false

	local mobile_clip = nil
	local mobile_card = nil
	local mobile_safe = nil
	if util and util.isMobileUI and util.isMobileUI() and game and game.uiset and game.uiset.layout then
		local L = game.uiset.layout
		if L.is_sidebar and L.map_rect and L.map_rect.w and L.map_rect.w > 0 and L.map_rect.h and L.map_rect.h > 0 then
			mobile_clip = L.map_rect
		elseif L.player_card and L.player_card.w and L.player_card.w > 0 and L.player_card.h and L.player_card.h > 0 then
			mobile_card = L.player_card
			mobile_safe = L.safe
		end
	end
	local scissor_on = false
	local prev_on, px, py, pw, ph = false, 0, 0, 0, 0
	if mobile_clip and core and core.display and core.display.glScissor then
		prev_on, px, py, pw, ph = core.display.glScissor(true, mobile_clip.x, mobile_clip.y, mobile_clip.w, mobile_clip.h)
		scissor_on = true
	end

	local safe_bottom = nil
	if mobile_card then
		local safe = mobile_safe or ((util and util.getSafeArea) and util.getSafeArea() or nil)
		if type(safe) == "table" and safe.y and safe.h and safe.h > 0 then
			safe_bottom = safe.y + safe.h
		elseif game and game.h and game.h > 0 then
			safe_bottom = game.h
		end
	end

	local ok, res = pcall(drawFlyersBody, self, nb_keyframes, mobile_clip, mobile_card, safe_bottom, dels, state)

	if not ok then
		if state.scaled then
			core.display.glScale()
			state.scaled = false
		end
		if state.tx then
			core.display.glTranslate(-state.tx, -state.ty, 0)
			state.tx, state.ty = nil, nil
		end
	end

	if scissor_on then
		if prev_on then
			core.display.glScissor(true, px, py, pw, ph)
		else
			core.display.glScissor(false)
		end
	end

	if not ok then
		for i = #dels, 1, -1 do dels[i] = nil end
		error(res, 0)
	end

	local del_n = res or 0
	for i = del_n, 1, -1 do
		self.flyers[dels[i]] = nil
		dels[i] = nil
	end
end
