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

--- Equipment Doll preview frame
-- @classmod engine.ui.EquipDollFrame
module(..., package.seeall, class.inherit(Base, Focusable))

_M.font = core.display.newFont("/data/font/DroidSans.ttf", 10)
_M.font_h = _M.font:lineSkip()

local function isObjectIdentifiedSafe(o)
	if type(o) ~= "table" or type(o.isIdentified) ~= "function" then
		return false
	end
	local ok, res = pcall(o.isIdentified, o)
	return ok and res == true or false
end

local function getCompactShortNameSafe(o)
	if type(o) ~= "table" then return nil end
	if isObjectIdentifiedSafe(o) then
		local fn = (type(o.getShortName) == "function" and o.getShortName)
			or (type(o.getName) == "function" and o.getName)
		if fn then
			local ok, raw = pcall(fn, o, {do_color=true, no_image=true, no_add_name=true})
			if ok and raw ~= nil then
				local s = (type(raw) == "table" and raw.toString) and raw:toString() or tostring(raw)
				if s ~= "" then return s end
			end
		end
		if type(o.name) == "string" and o.name ~= "" then
			return o.name
		end
	else
		if type(o.getUnidentifiedName) == "function" then
			local ok, raw = pcall(o.getUnidentifiedName, o)
			if ok and raw ~= nil then
				local s = (type(raw) == "table" and raw.toString) and raw:toString() or tostring(raw)
				if s ~= "" then return s end
			end
		end
	end
	local is_zh = util and util.isZhHans and util.isZhHans()
	return is_zh and "未鉴定" or "?"
end

local function tokenizeStyledUTF8(str)
	local tokens = {}
	local vis_count = 0
	local i, len = 1, #str
	while i <= len do
		local b = str:byte(i)
		if b == 35 then -- '#'
			local close = str:find("#", i + 1, true)
			if close and close > i + 1 then
				local tag = str:sub(i, close)
				if tag:match("^#[%w_:]+#$") then
					tokens[#tokens + 1] = { text = tag, is_tag = true }
					i = close + 1
				else
					tokens[#tokens + 1] = { text = "#", is_tag = false }
					vis_count = vis_count + 1
					i = i + 1
				end
			else
				tokens[#tokens + 1] = { text = "#", is_tag = false }
				vis_count = vis_count + 1
				i = i + 1
			end
		else
			local step = 1
			if b >= 240 then step = 4
			elseif b >= 224 then step = 3
			elseif b >= 192 then step = 2
			end
			local j = math.min(len, i + step - 1)
			tokens[#tokens + 1] = { text = str:sub(i, j), is_tag = false }
			vis_count = vis_count + 1
			i = j + 1
		end
	end
	return tokens, vis_count
end

local function buildTruncatedStyledString(tokens, max_vis)
	local parts = {}
	local vis = 0
	local has_color = false
	for i = 1, #tokens do
		local tok = tokens[i]
		if tok.is_tag then
			parts[#parts + 1] = tok.text
			if tok.text == "#LAST#" or tok.text == "#WHITE#" then
				has_color = false
			else
				has_color = true
			end
		else
			if vis >= max_vis then break end
			parts[#parts + 1] = tok.text
			vis = vis + 1
		end
	end
	parts[#parts + 1] = ".."
	if has_color then
		parts[#parts + 1] = "#LAST#"
	end
	return table.concat(parts)
end

function _M:init(t)
	self.actor = assert(t.actor, "no equipdollframe actor")
	self.inven = assert(t.inven, "no equipdollframe inven")
	self.item = assert(t.item, "no equipdollframe item")
	self.w = assert(t.w, "no equipdollframe w")
	self.h = assert(t.h, "no equipdollframe h")
	self.f_iw = assert(t.iw, "no equipdollframe iw")
	self.f_ih = assert(t.ih, "no equipdollframe ih")
	self.f_ix = assert(t.ix, "no equipdollframe ix")
	self.f_iy = assert(t.iy, "no equipdollframe iy")
	self.bg = assert(t.bg, "no equipdollframe bg")
	self.bg_sel = assert(t.bg_sel, "no equipdollframe bg_sel")
	self.bg_empty = t.bg_empty
	self.drag_enable = t.drag_enable
	self.fct = t.fct
	self.filter = t.filter
	self.name_pos = t.name_pos --"bottom", "abovetop", "topleft","topright", centered above by default
	self.name_justify = t.name_justify --Justification, left, right, center by default
	self.name_y_line_shift_max = t.name_y_line_shift_max or 0.85 -- allow the text to me moved up this many lines for multi-line names that may overlap the frame
	self.subobject = t.subobject
	self.no_short_names = t.no_short_names and true or false
	self.compact_short_names = (not self.no_short_names) and (t.compact_short_names and true or false) or false
	self.no_name = t.no_name or self.no_short_names or false
	self.doll_rel_x = t.doll_rel_x
	self.doll_rel_y = t.doll_rel_y
	self.doll_clip_w = t.doll_clip_w
	self.doll_clip_h = t.doll_clip_h
	if t.font then
		self.font = t.font
		self.font_h = t.font:lineSkip()
	end
	Base.init(self, t)
	if self.compact_short_names and t.compact_font then
		self.font = t.compact_font
		self.font_h = t.compact_font:lineSkip()
	end
end

function _M:generate()
	self.mouse:reset()
	self.key:reset()

	self.bg = self:getUITexture(self.bg)
	self.bg_sel = self:getUITexture(self.bg_sel)
	if self.bg_empty then self.bg_empty = self:getUITexture(self.bg_empty) end

	self.mouse:registerZone(0, 0, self.w, self.h, function(button, x, y, xrel, yrel, bx, by, event)
		if button == "left" and event == "button" then self:onUse(button, event) end
		if event == "motion" and button == "left" and self:getItem() then self:onDrag(self.inven, self.item, self:getItem())
		elseif button == "drag-end" and self.drag_enable then
			local drag = game.mouse.dragged.payload
--			print(table.serialize(drag,nil,true))
			if drag.kind == "inventory" and drag.inven and self.actor:getInven(drag.inven) and not self.actor:getInven(drag.inven).worn then
				self:actorWear(drag.inven, drag.item_idx, drag.object)
				game.mouse:usedDrag()
			end
		end
	end)
	self.key:addBinds{
		ACCEPT = function() self:onUse("left", "key") end,
	}
end

function _M:getItem()
	local o = self.inven[self.item]
	if not o then return end
	if self.subobject then
		if type(o[self.subobject]) ~= "function" then return end
		o = o[self.subobject](o)
		if not o then return end
	end
	if self.filter and not self.filter(o) then return end
	return o
end

function _M:onUse(...)
	if not self.fct then return end
	self:sound("button")
	self.fct(...)
end

-- Overload to do as you need
function _M:actorWear(inven, item, o)
end

function _M:onDrag(inven, item, o)
	if not self.drag_enable then return end
	if o then
		local s = o:getEntityFinalSurface(nil, 64, 64)
		local x, y = core.mouse.get()
		game.mouse:startDrag(x, y, s, {kind="inventory", item_idx=item, inven=inven, object=o, id=o:getName{no_add_name=true, force_id=true, no_count=true}}, function(drag, used)
			local x, y = core.mouse.get()
			game.mouse:receiveMouse("drag-end", x, y, true, nil, {drag=drag})
		end)
	end
end

-- Display a description of the object at x, y
function _M:drawItemShortName(o, x, y)
	if self.no_name or not o then return end

	if self.compact_short_names then
		local name = getCompactShortNameSafe(o)
		if not name or name == "" then return end
		local base_wrap_w = math.max(self.w, math.floor(self.w * 2.15))
		local max_doll_text_w = (self.doll_clip_w and self.doll_clip_w > 8) and (self.doll_clip_w - 4) or base_wrap_w
		local wrap_w = math.max(16, math.min(base_wrap_w, max_doll_text_w))

		local t, nlines, width
		if self.last_o == o and self.last_compact_name == name and self.last_compact_wrap_w == wrap_w and self.last_t then
			t = self.last_t
		else
			t, nlines, width = self.font:draw(name, wrap_w, 255, 255, 255, false, true)
			if (nlines or #t) > 2 then
				local tokens, total_vis = tokenizeStyledUTF8(name)
				if total_vis > 1 then
					local lo, hi = 1, total_vis - 1
					local best_t, best_n, best_w = nil, nil, nil
					while lo <= hi do
						local mid = math.floor((lo + hi) / 2)
						local cand = buildTruncatedStyledString(tokens, mid)
						local ct, cn, cw = self.font:draw(cand, wrap_w, 255, 255, 255, false, true)
						local c_lines = cn or #ct
						if c_lines <= 2 then
							best_t, best_n, best_w = ct, c_lines, cw
							lo = mid + 1
						else
							hi = mid - 1
						end
					end
					if best_t then
						t, nlines, width = best_t, best_n, best_w
					end
				end
				if #t > 2 then
					local capped = { t[1], t[2] }
					local mw = 0
					for ci = 1, #capped do
						mw = math.max(mw, capped[ci].realw or capped[ci].w or 0)
					end
					t, nlines, width = capped, #capped, mw
				end
			end
			t.nlines = math.min(2, nlines or #t)
			t.width = width or 0
			self.last_t = t
			self.last_o = o
			self.last_compact_name = name
			self.last_compact_wrap_w = wrap_w
		end

		local line_count = math.min(2, t.nlines or #t)
		local y_shift = util.bound(line_count - 1, 0, self.name_y_line_shift_max) * self.font_h
		local ax, ay = x, y
		if self.name_pos == "bottom" then
			ax = x + self.w / 2
			ay = y + self.h
		elseif self.name_pos == "abovetop" then
			ax = x + self.w / 2
			ay = y - 2 * self.font_h - y_shift
		elseif self.name_pos == "topleft" then
			ax = x - t.width + self.w
			ay = y - self.font_h - y_shift
		elseif self.name_pos == "topright" then
			ax = x + self.w
			ay = y - self.font_h - y_shift
		else
			ax = x + self.w / 2
			ay = y - self.font_h - y_shift
		end

		local clip_min_x, clip_max_x, clip_min_y, clip_max_y
		if self.doll_rel_x ~= nil and self.doll_clip_w ~= nil then
			local doll_origin_x = x - self.doll_rel_x
			clip_min_x = doll_origin_x + 2
			clip_max_x = doll_origin_x + self.doll_clip_w - 2
		end
		if self.doll_rel_y ~= nil and self.doll_clip_h ~= nil then
			local doll_origin_y = y - self.doll_rel_y
			clip_min_y = doll_origin_y + 2
			clip_max_y = doll_origin_y + self.doll_clip_h - 2
		end

		local total_h = line_count * self.font_h
		if clip_min_y and clip_max_y then
			local max_ay = math.max(clip_min_y, clip_max_y - total_h)
			ay = util.bound(ay, clip_min_y, max_ay)
		end

		for i = 1, line_count do
			local tex = t[i]
			if tex and tex._tex then
				local rw = tex.realw or tex.w or 0
				local line_w = rw + 1
				local line_h = tex.h or self.font_h
				local xpos
				if self.name_justify == "left" then
					xpos = ax - t.width / 2
				elseif self.name_justify == "right" then
					xpos = ax + t.width / 2 - rw
				else
					xpos = ax - rw / 2
				end
				local ypos = ay + (i - 1) * self.font_h
				if clip_min_x and clip_max_x then
					local avail_x = math.max(1, clip_max_x - clip_min_x)
					if line_w > avail_x then line_w = avail_x end
					xpos = util.bound(xpos, clip_min_x, math.max(clip_min_x, clip_max_x - line_w))
				end
				xpos = math.floor(xpos)
				ypos = math.floor(ypos)
				if core and core.display and core.display.drawQuad then
					local bg_x = clip_min_x and math.max(clip_min_x, xpos - 2) or (xpos - 2)
					local bg_r = clip_max_x and math.min(clip_max_x, xpos + line_w + 2) or (xpos + line_w + 2)
					core.display.drawQuad(bg_x, ypos, math.max(1, bg_r - bg_x), line_h, 0, 0, 0, 155)
				end
				tex._tex:toScreenFull(xpos, ypos, line_w, line_h, tex._tex_w, tex._tex_h)
			end
		end
		return
	end

	local t, nlines, width = {}
	if self.last_o == o then
		t = self.last_t
	else
		local name = (o.getShortName or o.getName)(o, {do_color=true, no_image=true, no_add_name=true}):toString()
		t, nlines, width = self.font:draw(name, self.w*3, 255, 255, 255, false, true)
		t.nlines, t.width = nlines, width
	end
	-- text is center justified by default with extra lines word-wrapped below (possibly overlapping the frame)
	--multi-line text will be shifted up slightly to keep it centered at the specified y-position up to self.name_y_line_shift_max lines
	local y_shift = util.bound(t.nlines-1, 0, self.name_y_line_shift_max)*self.font_h
	if self.name_pos == "bottom" then
		x = x + self.w/2
		y = y + self.h
	elseif self.name_pos == "abovetop" then
		x = x + self.w/2
		y = y - 2*self.font_h - y_shift
	elseif self.name_pos == "topleft" then
		x = x - t.width + self.w
		y = y - self.font_h - y_shift
	elseif self.name_pos == "topright" then
		x = x + self.w
		y = y - self.font_h - y_shift
	else -- top center by default
		x = x + self.w/2
		y = y - self.font_h - y_shift
	end
	local xpos, ypos
	for i, tex in ipairs(t) do
		if self.name_justify == "left" then
			xpos = x - t.width/2
		elseif self.name_justify == "right" then
			xpos = x + t.width/2 - tex.realw
		else -- default center justification
			xpos = x - tex.realw/2
		end
		ypos = y + (i-1)*self.font_h
		tex._tex:toScreenFull(xpos, ypos, tex.realw+1, tex.h, tex._tex_w, tex._tex_h)
	end
	self.last_t = t
	self.last_o = o
end

function _M:forceUpdate()
	self.last_o = nil
	self.last_t = nil
	self.last_compact_name = nil
	self.last_compact_wrap_w = nil
end

function _M:display(x, y, nb_keyframes, ox, oy)
	if self.focused then
		self.bg_sel.t:toScreenPrecise(x, y, self.w, self.h, 0, self.bg_sel.w/self.bg_sel.tw, 0, self.bg_sel.h/self.bg_sel.th)
	else
		self.bg.t:toScreenPrecise(x, y, self.w, self.h, 0, self.bg.w/self.bg.tw, 0, self.bg.h/self.bg.th)
	end

	local o = self:getItem()
	if o and o.toScreen then
		o:toScreen(nil, x + self.f_ix, y + self.f_iy, self.f_iw, self.f_ih)
	elseif self.bg_empty then
		self.bg_empty.t:toScreenPrecise(x + self.f_ix, y + self.f_iy, self.f_iw, self.f_ih, 0, self.bg_empty.w/self.bg_empty.tw, 0, self.bg_empty.h/self.bg_empty.th)
	end

	if (self.no_short_names or self.compact_short_names) and core and core.display and core.display.drawQuad then
		if o then
			local r, g, b = 160, 160, 160
			if isObjectIdentifiedSafe(o) and type(o.getDisplayColor) == "function" then
				local ok_col, col = pcall(o.getDisplayColor, o)
				if ok_col and type(col) == "table"
					and type(col[1]) == "number" and type(col[2]) == "number" and type(col[3]) == "number" then
					r, g, b = col[1], col[2], col[3]
				end
			end
			local bw = 2
			local a = self.focused and 230 or 165
			core.display.drawQuad(x, y, self.w, bw, r, g, b, a)
			core.display.drawQuad(x, y + self.h - bw, self.w, bw, r, g, b, a)
			core.display.drawQuad(x, y + bw, bw, math.max(0, self.h - bw * 2), r, g, b, a)
			core.display.drawQuad(x + self.w - bw, y + bw, bw, math.max(0, self.h - bw * 2), r, g, b, a)
			if not self.secondary and type(o.getTinker) == "function" then
				local ok_tk, tk = pcall(o.getTinker, o)
				if ok_tk and tk then
					local pip = math.max(4, math.min(8, math.floor(self.w * 0.16)))
					core.display.drawQuad(x + self.w - pip - 2, y + 2, pip, pip, 127, 255, 212, 230)
				end
			end
		elseif not self.focused then
			core.display.drawQuad(x + self.f_ix, y + self.f_iy, self.f_iw, self.f_ih, 0, 0, 0, 75)
		end
	end

	if not self.no_short_names then
		self:drawItemShortName(o, x, y)
	end

	self.last_display_x = ox
	self.last_display_y = oy
end
