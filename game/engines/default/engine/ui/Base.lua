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
local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"

--- A generic UI element
-- @classmod engine.ui.base
module(..., package.seeall, class.make)

local gfx_prefix = "/data/gfx/"
local cache = {}
local tcache = {}

-- Default font
_M.font = core.display.newFont("/data/font/DroidSans.ttf", 12)
_M.font_h = _M.font:lineSkip()
_M.font_mono = core.display.newFont("/data/font/DroidSansMono.ttf", 12)
_M.font_mono_w = _M.font_mono:size("  ") - _M.font_mono:size(" ")  -- account for inter-letter interval
_M.font_mono_h = _M.font_mono:lineSkip()
_M.font_bold = core.display.newFont("/data/font/DroidSans-Bold.ttf", 12)
_M.font_bold_h = _M.font_bold:lineSkip()

-- Default UI
_M.ui = "dark"
_M.defaultui = "dark"

sounds = {
	button = "ui/subtle_button_sound",
}

_M.ui_conf = {}

function _M:loadUIDefinitions(file)
	local f, err = loadfile(file)
	if not f then error("Error while loading UI definition from", file, ":", err) return end
	self.ui_conf.def = self.ui_conf
	setfenv(f, self.ui_conf)
	local ok, err = pcall(f)
	self.ui_conf.def = nil
	if not f then error("Error while loading UI definition from", file, ":", err) return end
end

function _M:uiExists(ui)
	return self.ui_conf[ui]
end

function _M:changeDefault(ui)
	if not self:uiExists(ui) then return end
	self.ui = ui
	for name, c in pairs(package.loaded) do
		if type(c) == "table" and c.isClassName and c:isClassName(self._NAME) then
			c.ui = ui
		end
	end
end

function _M:inherited(base)
	if base._NAME == "engine.ui.Base" then
		self.font = base.font
		self.font_h = base.font_h
		self.font_mono = base.font_mono
		self.font_mono_w = base.font_mono_w
		self.font_mono_h = base.font_mono_h
		self.font_bold = base.font_bold
		self.font_bold_h = base.font_bold_h
	end
end

function _M:init(t, no_gen)
	self.mouse = Mouse.new()
	self.key = KeyBind.new()

	if not rawget(self, "ui") then self.ui = self.ui end

	if t.font then
		if type(t.font) == "table" then
			self.font = core.display.newFont(t.font[1], t.font[2])
			self.font_h = self.font:lineSkip()
		else
			self.font = t.font
			self.font_h = self.font:lineSkip()
		end
	end
	
	if t.ui then self.ui = t.ui end

	if not self.ui_conf[self.ui] then self.ui = "dark" end

	if not no_gen then self:generate() end
end

function _M:clearCache()
	cache = {}
	tcache = {}
end

function _M:getImage(file, noerror)
	if cache[file] then return unpack(cache[file]) end
	local s = core.display.loadImage(gfx_prefix..file)
	if noerror and not s then return end
	assert(s, "bad UI image: "..file)
	s:alpha(true)
	cache[file] = {s, s:getSize()}
	return unpack(cache[file])
end

function _M:getUITexture(file)
	local uifile = (self.ui ~= "" and self.ui.."-" or "")..file
	if tcache[uifile] then return tcache[uifile] end
	local i, w, h = self:getImage(uifile, true)
	if not i then i, w, h = self:getImage(self.defaultui.."-"..file) end
	if not i then error("bad UI texture: "..uifile) return end
	local t, tw, th = i:glTexture()
	local r = {t=t, w=w, h=h, tw=tw, th=th}
	tcache[uifile] = r
	return r
end

function _M:drawFontLine(font, text, width, r, g, b, direct_draw)
	width = width or font:size(text)
	local tex = font:draw(text, width, r or 255, g or 255, b or 255, true, direct_draw)[1]
	local r = {t = tex._tex, w=tex.w, h=tex.h, tw=tex._tex_w, th=tex._tex_h, dduids = tex._dduids}
	return r
end

function _M:textureToScreen(tex, x, y, r, g, b, a, allow_uid)
	local res = tex.t:toScreenFull(x, y, tex.w, tex.h, tex.tw, tex.th, r, g, b, a)
	if tex.dduids and allow_uid then
		for e, dduid in pairs(tex.dduids) do
			e:toScreen(nil, x + dduid.x, y, dduid.w, dduid.w, 1, false, false)
		end
	end
	return res
end

function _M:makeFrame(base, w, h, iw, ih)
	local f = {}
	if base then
		f.b7 = self:getUITexture(base.."7.png")
		f.b9 = self:getUITexture(base.."9.png")
		f.b1 = self:getUITexture(base.."1.png")
		f.b3 = self:getUITexture(base.."3.png")
		f.b8 = self:getUITexture(base.."8.png")
		f.b4 = self:getUITexture(base.."4.png")
		f.b2 = self:getUITexture(base.."2.png")
		f.b6 = self:getUITexture(base.."6.png")
		f.b5 = self:getUITexture(base.."5.png")
		if not w then w = iw + f.b4.w + f.b6.w end
		if not h then h = ih + f.b8.h + f.b2.h end
		if self.ui_conf[self.ui].specifics and self.ui_conf[self.ui].specifics[base] then
			local conf = self.ui_conf[self.ui].specifics[base]
			w = w + (conf.offset_w or 0)
			h = h + (conf.offset_h or 0)
			f.ox = conf.offset_x or 0
			f.oy = conf.offset_y or 0
		end
	end
	f.w = math.floor(w)
	f.h = math.floor(h)
	return f
end

-- List and TreeList share the mobile selector without depending on ListColumns.
-- Resolve explicit dark ink when rasterizing, including functional tree colors.
function _M._listDarkInk(color, text)
	if type(text) == "string" then
		if text:find("^#BLACK#") or text:find("^#000000#") then return true end
	elseif type(text) == "table" and type(text[1]) == "table" and text[1][1] == "color" then
		local ink = text[1]
		if ink[2] == "BLACK" then return true end
		if type(ink[2]) == "number" then return math.max(ink[2], ink[3], ink[4]) < 96 end
	end
	return math.max(color[1] or 255, color[2] or 255, color[3] or 255) < 96
end

function _M:_drawListSelection(x, y, w, h, dark_ink, decay, left, right)
	local quad = core and core.display and core.display.drawQuad
	if type(quad) ~= "function" then return false end
	if self.ui ~= "dark" and self.ui ~= "metal" and self.ui ~= "stone" and self.ui ~= "simple" then return false end
	-- Native quads truncate coordinates. Snap shared column endpoints together.
	w = math.floor(x + w) - math.floor(x)
	if w < 1 or h < 1 then return true end
	if decay then
		-- Only the current row gets an outline, even on the first fade frame.
		quad(x, y, w, h, 80, 160, 190, math.floor(24 * math.min(1, decay / self.focus_decay_max_d)))
		return true
	end
	if dark_ink then
		quad(x, y, w, h, 222, 232, 240, 255)
	else
		quad(x, y, w, h, 4, 8, 16, 255)
	end
	local r, g, b, a = 90, 135, 170, 170
	if self.focused then r, g, b, a = 80, 200, 245, 245 end
	if h >= 3 then
		quad(x, y, w, 1, r, g, b, a)
		quad(x, y + h - 1, w, 1, r, g, b, a)
	end
	if left and w >= 3 then quad(x, y, self.focused and 2 or 1, h, r, g, b, a) end
	if right and w >= 4 then quad(x + w - 1, y, 1, h, r, g, b, a) end
	return true
end

-- Keep the visual track and the non-activating part of the row identical.
function _M:_hasMobileListScroll()
	return self.scrollbar and self.max > self.max_display and self.w >= self.scrollbar.w and self.h >= 1
end

function _M:_drawMobileListScroll(x, y)
	if not self:_hasMobileListScroll() then return end
	local bar = self.scrollbar
	bar.max = self.max - self.max_display
	bar.pos = math.max(0, math.min(bar.max, self.scroll - 1))
	local top, bottom, middle, thumb = bar.top, bar.bottom, bar.middle, bar.sel
	local left, height = x + self.w - bar.w, math.floor(self.h)
	local scale = math.min(1, bar.w / thumb.w)
	if height > top.h + bottom.h + thumb.h then
		-- Keep the skin's caps and repeating track. Only the thumb is scaled.
		top.t:toScreenFull(left, y, top.w, top.h, top.tw, top.th)
		bottom.t:toScreenFull(left, y + height - bottom.h, bottom.w, bottom.h, bottom.tw, bottom.th)
		y, height = y + top.h, height - top.h - bottom.h
		middle.t:toScreenFull(left, y, middle.w, height, middle.tw, middle.th)
	else
		-- Leave travel room without drawing overlapping caps.
		scale = math.min(scale, height / (3 * thumb.h))
	end
	local w = math.max(1, math.floor(thumb.w * scale + 0.5))
	local h = math.max(1, math.floor(thumb.h * scale + 0.5))
	local offset = math.floor((height - h) * bar.pos / bar.max)
	-- toScreenFull samples w/rw and h/rh. Use the rounded destination
	-- dimensions for both denominators to preserve the source UV rectangle.
	thumb.t:toScreenFull(left + math.floor((bar.w - w) / 2), y + offset, w, h,
		thumb.tw * w / thumb.w, thumb.th * h / thumb.h)
end

local math_floor = math.floor
local _type = type
local stockClipTexture = util and util.clipTexture
local _clip_tex = {}
local _default_clip_area = { h = 0, w = 0 }

local function drawUnclippedSlice(s, x, y, w, h, r, g, b, a, zoom_gt_1)
	local tw, th = s.tw, s.th
	local inv_w, inv_h = 1 / tw, 1 / th
	local u1, u2 = 0, w * inv_w
	local v1, v2 = 0, h * inv_h
	if zoom_gt_1 then
		if tw > 1 and w >= 1 and w <= tw then
			u1 = 0.5 * inv_w
			u2 = (w - 0.5) * inv_w
		end
		if th > 1 and h >= 1 and h <= th then
			v1 = 0.5 * inv_h
			v2 = (h - 0.5) * inv_h
		end
	end
	s.t:toScreenPrecise(x, y, w, h, u1, u2, v1, v2, r, g, b, a)
end

local function drawClippedSlice(s, x, y, w, h, total_h, loffset_y, clip_area, r, g, b, a)
	_clip_tex._tex, _clip_tex._tex_w, _clip_tex._tex_h = s.t, s.tw, s.th
	return util.clipTexture(_clip_tex, x, y, w, h, 0, total_h, 0, loffset_y, clip_area, r, g, b, a)
end

function _M:drawFrame(f, x, y, r, g, b, a, w, h, total_w, total_h, loffset_x, loffset_y, clip_area)
	local b7 = f.b7
	if not b7 then return 0, 0, 0, 0 end

	loffset_y = loffset_y or 0
	total_h = total_h or 0

	x = math_floor(x) + (f.ox or 0)
	y = math_floor(y) + (f.oy or 0)

	local fw = math_floor(w or f.w)
	local fh = math_floor(h or f.h)
	f.w = fw
	f.h = fh

	local b8, b9 = f.b8, f.b9
	local b4, b5, b6 = f.b4, f.b5, f.b6
	local b1, b2, b3 = f.b1, f.b2, f.b3

	-- Fast zero-allocation path when drawing the full frame unclipped with stock util.clipTexture
	if stockClipTexture and util.clipTexture == stockClipTexture then
		local dw = clip_area and math_floor(clip_area.w) or fw
		local dh = clip_area and math_floor(clip_area.h) or fh
		local th0 = math_floor(total_h)
		local ly0 = math_floor(loffset_y)
		if th0 >= ly0 and th0 + fh <= ly0 + dh and fh > 0 and dw > 0 then
			local b7w, b7h = math_floor(b7.w), math_floor(b7.h)
			local b8h = math_floor(b8.h)
			local b9w, b9h = math_floor(b9.w), math_floor(b9.h)
			local b4w = math_floor(b4.w)
			local b6w = math_floor(b6.w)
			local b1w, b1h = math_floor(b1.w), math_floor(b1.h)
			local b2h = math_floor(b2.h)
			local b3w, b3h = math_floor(b3.w), math_floor(b3.h)
			local top_mid_w = fw - b7w - b9w
			local mid_w = fw - b7w - b3w
			local mid_h = fh - b2h - b8h
			if b7h <= b8h and b9h <= b8h and b1h <= b2h and b3h <= b2h
				and b8h >= 0 and mid_h > 0 and b2h >= 0
				and b7w <= dw and top_mid_w <= dw and b9w <= dw
				and b4w <= dw and b6w <= dw and mid_w <= dw
				and b1w <= dw and b3w <= dw then
				if clip_area then clip_area.w, clip_area.h = dw, dh end
				local zoom_gt_1 = _type(config) == "table" and config.settings
					and _type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1
				if b8h > 0 then
					drawUnclippedSlice(b7, x, y, b7w, b7h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b8, x + b7w, y, top_mid_w, b8h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b9, x + fw - b9w, y, b9w, b9h, r, g, b, a, zoom_gt_1)
				end
				if mid_h > 0 then
					local my = y + b7h
					drawUnclippedSlice(b4, x, my, b4w, mid_h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b6, x + fw - b9w, my, b6w, mid_h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b5, x + b7w, my, mid_w, mid_h, r, g, b, a, zoom_gt_1)
				end
				if b2h > 0 then
					drawUnclippedSlice(b1, x, y + fh - b1h, b1w, b1h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b2, x + b7w, y + fh - b2h, top_mid_w, b2h, r, g, b, a, zoom_gt_1)
					drawUnclippedSlice(b3, x + fw - b3w, y + fh - b3h, b3w, b3h, r, g, b, a, zoom_gt_1)
				end
				return 0, 0, 0, 0
			end
		end
	end

	if not clip_area then
		_default_clip_area.h = fh
		_default_clip_area.w = fw
		clip_area = _default_clip_area
	end

	-- first of all check if anything is visible
	if total_h + fh > loffset_y and total_h < loffset_y + clip_area.h then
		local clip_y_start = 0
		local clip_y_end = 0
		local total_clip_y_start = 0
		local total_clip_y_end = 0

		-- check if top (top right, top and top left) is visible
		if total_h + b8.h > loffset_y and total_h < loffset_y + clip_area.h then
			drawClippedSlice(b7, x, y, b7.w, b7.h, total_h, loffset_y, clip_area, r, g, b, a) --left top
			_, _, clip_y_start, clip_y_end = drawClippedSlice(b8, x + b7.w, y, fw - b7.w - b9.w, b8.h, total_h, loffset_y, clip_area, r, g, b, a) -- top
			drawClippedSlice(b9, x + fw - b9.w, y, b9.w, b9.h, total_h, loffset_y, clip_area, r, g, b, a) -- right top

			total_clip_y_start = clip_y_start
			total_clip_y_end = clip_y_end
		else
			total_clip_y_start = b8.h
		end
		total_h = total_h + b8.h
		local mid_h = math_floor(fh - b2.h - b8.h)

		-- check if mid (right, center and left) is visible
		if total_h + mid_h > loffset_y and total_h < loffset_y + clip_area.h then
			drawClippedSlice(b4, x, y + b7.h - total_clip_y_start, b4.w, mid_h, total_h, loffset_y, clip_area, r, g, b, a) -- left
			_, _, clip_y_start, clip_y_end = drawClippedSlice(b6, x + fw - b9.w, y + b7.h - total_clip_y_start, b6.w, mid_h, total_h, loffset_y, clip_area, r, g, b, a) -- center
			drawClippedSlice(b5, x + b7.w, y + b7.h - total_clip_y_start, fw - b7.w - b3.w, mid_h, total_h, loffset_y, clip_area, r, g, b, a) -- right

			total_clip_y_start = total_clip_y_start + clip_y_start
			total_clip_y_end = total_clip_y_end + clip_y_end
		else
			total_clip_y_start = total_clip_y_start + mid_h
		end
		total_h = total_h + mid_h

		-- check if bottom (bottom right, bottom and bottom left) is visible
		if total_h + b2.h > loffset_y and total_h < loffset_y + clip_area.h then
			drawClippedSlice(b1, x, y + fh - b1.h - total_clip_y_start, b1.w, b1.h, total_h, loffset_y, clip_area, r, g, b, a) -- left bottom
			_, _, clip_y_start, clip_y_end = drawClippedSlice(b2, x + b7.w, y + fh - b2.h - total_clip_y_start, fw - b7.w - b9.w, b2.h, total_h, loffset_y, clip_area, r, g, b, a) -- bottom
			drawClippedSlice(b3, x + fw - b3.w, y + fh - b3.h - total_clip_y_start, b3.w, b3.h, total_h, loffset_y, clip_area, r, g, b, a) -- right bottom

			total_clip_y_start = total_clip_y_start + clip_y_start
			total_clip_y_end = total_clip_y_end + clip_y_end
		else
			total_clip_y_start = total_clip_y_start + b2.h
		end

		return 0, 0, total_clip_y_start, total_clip_y_end
	end
	return 0, 0, 0, 0
end

local stockDrawFrame = _M.drawFrame

--- Draw multiple non-overlapping, unclipped frames sharing the same nine-slice
-- definition `f`, batched slice-by-slice so all instances of each border texture
-- share one GPU batch instead of 9 texture binds per frame.
-- Each entry in `specs[1..count]` has `{ x, y, w, h, r, g, b, a }`; note that
-- scratch layout fields (`_fx`, `_fy`, `_fw`, `_fh`, `_tmw`, `_mw`, `_mh`) are
-- written onto each spec table in place to avoid per-frame allocations.
function _M:drawFrameBatch(f, specs, count)
	if not (f and f.b7 and specs and count and count > 0) then return end
	if count == 1 or self.drawFrame ~= stockDrawFrame or not (stockClipTexture and util.clipTexture == stockClipTexture) then
		for i = 1, count do
			local sp = specs[i]
			self:drawFrame(f, sp.x, sp.y, sp.r, sp.g, sp.b, sp.a, sp.w, sp.h)
		end
		return
	end

	local b7, b8, b9 = f.b7, f.b8, f.b9
	local b4, b5, b6 = f.b4, f.b5, f.b6
	local b1, b2, b3 = f.b1, f.b2, f.b3
	local b7w, b7h = math_floor(b7.w), math_floor(b7.h)
	local b8h = math_floor(b8.h)
	local b9w, b9h = math_floor(b9.w), math_floor(b9.h)
	local b4w, b6w = math_floor(b4.w), math_floor(b6.w)
	local b1w, b1h = math_floor(b1.w), math_floor(b1.h)
	local b2h = math_floor(b2.h)
	local b3w, b3h = math_floor(b3.w), math_floor(b3.h)
	local ox, oy = f.ox or 0, f.oy or 0

	if not (b7h <= b8h and b9h <= b8h and b1h <= b2h and b3h <= b2h and b8h >= 0 and b2h >= 0) then
		for i = 1, count do
			local sp = specs[i]
			self:drawFrame(f, sp.x, sp.y, sp.r, sp.g, sp.b, sp.a, sp.w, sp.h)
		end
		return
	end

	local any_mid = false
	for i = 1, count do
		local sp = specs[i]
		if sp.w == nil or sp.h == nil then
			for j = 1, count do
				local s = specs[j]
				self:drawFrame(f, s.x, s.y, s.r, s.g, s.b, s.a, s.w, s.h)
			end
			return
		end
		local fw = math_floor(sp.w)
		local fh = math_floor(sp.h)
		local top_mid_w = fw - b7w - b9w
		local mid_w = fw - b7w - b3w
		local mid_h = fh - b2h - b8h
		if fh <= 0 or fw <= 0 or mid_h < 0
			or b7w > fw or top_mid_w > fw or b9w > fw
			or b4w > fw or b6w > fw or mid_w > fw
			or b1w > fw or b3w > fw then
			for j = 1, count do
				local s = specs[j]
				self:drawFrame(f, s.x, s.y, s.r, s.g, s.b, s.a, s.w, s.h)
			end
			return
		end
		sp._fx = math_floor(sp.x) + ox
		sp._fy = math_floor(sp.y) + oy
		sp._fw = fw
		sp._fh = fh
		sp._tmw = top_mid_w
		sp._mw = mid_w
		sp._mh = mid_h
		if mid_h > 0 then any_mid = true end
	end
	f.w = specs[count]._fw
	f.h = specs[count]._fh

	local zoom_gt_1 = _type(config) == "table" and config.settings
		and _type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1

	if b8h > 0 then
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b7, s._fx, s._fy, b7w, b7h, s.r, s.g, s.b, s.a, zoom_gt_1) end
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b8, s._fx + b7w, s._fy, s._tmw, b8h, s.r, s.g, s.b, s.a, zoom_gt_1) end
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b9, s._fx + s._fw - b9w, s._fy, b9w, b9h, s.r, s.g, s.b, s.a, zoom_gt_1) end
	end
	if any_mid then
		for i = 1, count do local s = specs[i]; if s._mh > 0 then drawUnclippedSlice(b4, s._fx, s._fy + b7h, b4w, s._mh, s.r, s.g, s.b, s.a, zoom_gt_1) end end
		for i = 1, count do local s = specs[i]; if s._mh > 0 then drawUnclippedSlice(b6, s._fx + s._fw - b9w, s._fy + b7h, b6w, s._mh, s.r, s.g, s.b, s.a, zoom_gt_1) end end
		for i = 1, count do local s = specs[i]; if s._mh > 0 then drawUnclippedSlice(b5, s._fx + b7w, s._fy + b7h, s._mw, s._mh, s.r, s.g, s.b, s.a, zoom_gt_1) end end
	end
	if b2h > 0 then
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b1, s._fx, s._fy + s._fh - b1h, b1w, b1h, s.r, s.g, s.b, s.a, zoom_gt_1) end
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b2, s._fx + b7w, s._fy + s._fh - b2h, s._tmw, b2h, s.r, s.g, s.b, s.a, zoom_gt_1) end
		for i = 1, count do local s = specs[i]; drawUnclippedSlice(b3, s._fx + s._fw - b3w, s._fy + s._fh - b3h, b3w, b3h, s.r, s.g, s.b, s.a, zoom_gt_1) end
	end
end

local originalFrame, originalClip = _M.drawFrame, util and util.clipTexture
-- Preserve drawFrame's left, right, center order in the middle row.
local gridSlices = {
	{"b7", 0, 0}, {"b8", 1, 0}, {"b9", 2, 0},
	{"b4", 0, 1}, {"b6", 2, 1}, {"b5", 1, 1},
	{"b1", 0, 2}, {"b2", 1, 2}, {"b3", 2, 2},
}

-- Only the mobile HUD opts in. The caller owns any text overlays and must
-- keep them inside their cells. Reject the whole grid before the first draw
-- if a skin, clip hook or layout needs the ordinary interleaved path.
function _M:tryDrawFrameGrid(f, x, y, size, cols, count, gap, tint, alpha, tints)
	if self.drawFrame ~= originalFrame or not originalClip or util.clipTexture ~= originalClip
		or self.ui ~= "dark" or not f or not f.b7 or (f.ox or 0) ~= 0 or (f.oy or 0) ~= 0
		or count < 1 or cols < 1 or count % 1 ~= 0 or cols % 1 ~= 0
		or gap < 0 or gap % 1 ~= 0 or not size or size % 1 ~= 0 then return false end
	local side = f.b7.w
	if not side or side <= 0 or side % 1 ~= 0 or size <= 2 * side then return false end
	for i = 1, 9 do
		local part = f[gridSlices[i][1]]
		if not part or part.w ~= side or part.h ~= side or not part.t
			or not part.tw or not part.th or part.tw <= 0 or part.th <= 0 then return false end
	end

	local zoom = config and config.settings and config.settings.screen_zoom
	local inset = type(zoom) == "number" and zoom > 1
	local step, mid = size + gap, size - 2 * side
	x, y = math.floor(x), math.floor(y)
	f.w, f.h = size, size
	for i = 1, 9 do
		local slice = gridSlices[i]
		local part, col, row = f[slice[1]], slice[2], slice[3]
		local dx = col == 0 and 0 or col == 1 and side or size - side
		local dy = row == 0 and 0 or row == 1 and side or size - side
		local w, h = col == 1 and mid or side, row == 1 and mid or side
		-- Match util.clipTexture's unclipped half-texel adjustment and UV extent.
		local iw, ih = 1 / part.tw, 1 / part.th
		local u = inset and part.tw > 1 and w <= part.tw and 0.5 or 0
		local v = inset and part.th > 1 and h <= part.th and 0.5 or 0
		local u1, u2, v1, v2 = u * iw, (w - u) * iw, v * ih, (h - v) * ih
		local sx, sy = x + dx, y + dy
		for j = 1, count do
			local c = tints and tints[j] or tint
			part.t:toScreenPrecise(sx, sy, w, h, u1, u2, v1, v2, c[1], c[2], c[3], alpha)
			if j % cols == 0 then sx, sy = x + dx, sy + step else sx = sx + step end
		end
	end
	return true
end

function _M:setTextShadow(v)
	self.text_shadow = v
end

function _M:positioned(x, y)
end

function _M:sound(name)
	if game.playSound and sounds[name] then
		game:playSound(sounds[name])
	end
end

function _M:makeKeyChar(i)
	i = i - 1
	if i < 26 then
		return string.char(string.byte('a') + i)
	elseif i < 52 then
		return string.char(string.byte('A') + i - 26)
	elseif i < 62 then
		return string.char(string.byte('0') + i - 52)
	else
		-- Invalid
		return "  "
	end
end
