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
--
-- Modified 2026-12-18: bounded hotkey text texture cache adapted from
-- Faster ToME4 v0.2.13 (Yutio888, GPL-3.0-or-later).

require "engine.class"
local Shader = require "engine.Shader"
local Entity = require "engine.Entity"
local Tiles = require "engine.Tiles"
local UI = require "engine.ui.Base"

--- Display of hotkeys with icons
-- @classmod engine.HotkeysIconsDisplay
module(..., package.seeall, class.make)

--- Init
-- @param[type=Actor] actor
-- @number x x coordinate
-- @number y y coordinate
-- @number w width
-- @number h height
-- @param[type=table] bgcolor background color
-- @string[opt="DroidSansMono"] fontname
-- @number[opt=10] fontsize
-- @number icon_w icon width
-- @number icon_h icon height
function _M:init(actor, x, y, w, h, bgcolor, fontname, fontsize, icon_w, icon_h)
	self.actor = actor
	if type(bgcolor) ~= "string" then
		self.bgcolor = bgcolor or {0,0,0}
	else
		self.bgcolor = {0,0,0}
		self.bg_image = bgcolor
	end
	self.font = core.display.newFont(fontname or "/data/font/DroidSansMono.ttf", fontsize or 10)
	self.fontbig = core.display.newFont(fontname or "/data/font/DroidSansMono.ttf", (fontsize or 10) * 2)
	self.font_h = self.font:lineSkip()
	self.dragclics = {}
	self.clics = {}
	self.items = {}
	self.fontname = fontname
	self.fontsize = fontsize

	--local fw, fh = core.display.loadImage("/data/gfx/ui/talent_frame_ok.png"):getSize()
	--self.frames = {w=math.floor(fw * icon_w / 64), h=math.floor(fh * icon_h / 64), rw=icon_w / 64, rh=icon_h / 64}
	self.frames = {}
--	self.frames.ok = { core.display.loadImage("/data/gfx/ui/talent_frame_ok.png"):glTexture() }
--	self.frames.disabled = { core.display.loadImage("/data/gfx/ui/talent_frame_disabled.png"):glTexture() }
--	self.frames.cooldown = { core.display.loadImage("/data/gfx/ui/talent_frame_cooldown.png"):glTexture() }
--	self.frames.sustain = { core.display.loadImage("/data/gfx/ui/talent_frame_sustain.png"):glTexture() }
	self.frames.base = UI:makeFrame("ui/icon-frame/frame", icon_w + 8, icon_h + 8)  --doesn't really matter since we pass a different size


	self.default_entity = Entity.new{display='?', color=colors.WHITE}

	self:resize(x, y, w, h, icon_w, icon_h)
end

--- Sets the display into nb columns
function _M:setColumns(nb)
end

--- Enable our shadows
function _M:enableShadow(v)
	self.shadow = v
end

local text_caches = setmetatable({}, {__mode = "k"})
local TEXT_CACHE_LIMIT = 512

local function copyLine(line)
	local out = {}
	for k, v in pairs(line) do out[k] = v end
	return out
end

local function clearTextCacheFor(self)
	text_caches[self] = nil
end

local function getTextCache(self)
	local settings = config and config.settings
	local screen_zoom = settings and settings.screen_zoom
	local font_scale = settings and settings.font_scale
	local locale = settings and settings.locale
	local display = core and core.display
	local blended = display and display.getTextBlended and display.getTextBlended()
	local break_all = display and display.getBreakTextAllCharacter and display.getBreakTextAllCharacter()
	local cache = text_caches[self]
	if cache then
		local prev = cache.sig
		if prev[1] ~= self.font or prev[2] ~= self.fontbig or prev[3] ~= self.w or prev[4] ~= self.h
			or prev[5] ~= self.icon_w or prev[6] ~= self.icon_h or prev[7] ~= self.fontsize
			or prev[8] ~= self.fontname or prev[9] ~= screen_zoom or prev[10] ~= font_scale
			or prev[11] ~= locale or prev[12] ~= blended or prev[13] ~= break_all then
			cache = nil
		end
	end
	if not cache then
		cache = {
			sig = {
				self.font, self.fontbig, self.w, self.h, self.icon_w, self.icon_h,
				self.fontsize, self.fontname, screen_zoom, font_scale, locale,
				blended, break_all,
			},
			entries = {},
			order = {},
			next_slot = 1,
		}
		text_caches[self] = cache
	end
	return cache
end

local function cachedTextDraw(self, font, fallback_style, text, width, r, g, b)
	if type(text) ~= "string" or #text > 256 or text:find("[#%c]") then
		return font:draw(text, width, r, g, b, true)[1]
	end
	local style = (font.getStyle and font:getStyle()) or fallback_style or "normal"
	local cache = getTextCache(self)
	local font_tag = (font == self.fontbig) and "B" or ((font == self.font) and "N" or tostring(font))
	local key = font_tag .. "\0" .. tostring(style) .. "\0" .. tostring(width) .. ":" .. tostring(r) .. ":" .. tostring(g) .. ":" .. tostring(b) .. "\0" .. text
	local entry = cache.entries[key]
	if entry then
		return copyLine(entry)
	end
	local res = font:draw(text, width, r, g, b, true)
	local line = res and res[1]
	if type(line) == "table" then
		local slot = cache.next_slot
		local old_key = cache.order[slot]
		if old_key ~= nil then cache.entries[old_key] = nil end
		cache.entries[key] = copyLine(line)
		cache.order[slot] = key
		cache.next_slot = slot % TEXT_CACHE_LIMIT + 1
	end
	return line
end

--- Clear cached hotkey text textures for this display instance
function _M:clearTextCache()
	clearTextCacheFor(self)
end

--- Resize the display area
-- @number x x coordinate
-- @number y y coordinate
-- @number w width
-- @number h height
-- @number iw icon width
-- @number ih icon height
function _M:resize(x, y, w, h, iw, ih)
	clearTextCacheFor(self)
	self._last_disp_actor = nil
	self.display_x, self.display_y = math.floor(x), math.floor(y)
	self.w, self.h = math.floor(w), math.floor(h)
	self.surface = core.display.newSurface(w, h)
	self.texture, self.texture_w, self.texture_h = self.surface:glTexture()
	if self.actor then self.actor.changed = true end

	if iw and ih and (self.icon_w ~= iw or self.icon_h ~= ih) then
		self.icon_w = iw
		self.icon_h = ih
		self.frames.w = iw + 8
		self.frames.fx = 4
		self.frames.h = ih + 8
		self.frames.fy = 4
		self.tiles = Tiles.new(iw, ih, self.fontname or "/data/font/DroidSansMono.ttf", self.fontsize or 10, true, true)
		self.tiles.use_images = true
		self.tiles.force_back_color = {r=0, g=0, b=0}
	end

	self.max_cols = math.floor(self.w / self.frames.w)
	self.max_rows = math.floor(self.h / self.frames.h)

	if self.bg_image then
		local fill = core.display.loadImage(self.bg_image)
		local fw, fh = fill:getSize()
		self.bg_surface = core.display.newSurface(w, h)
		self.bg_surface:erase(0, 0, 0)
		for i = 0, w, fw do for j = 0, h, fh do
			self.bg_surface:merge(fill, i, j)
		end end
		self.bg_texture, self.bg_texture_w, self.bg_texture_h = self.bg_surface:glTexture()
	end
end

local page_to_hotkey = {"", "SECOND_", "THIRD_", "FOURTH_", "FIFTH_", "SIX_", "SEVEN_"}

local frames_colors = {
	ok = {0.3, 0.6, 0.3},
	sustain = {0.6, 0.6, 0},
	cooldown = {0.6, 0, 0},
	disabled = {0.65, 0.65, 0.65},
	item = {0.82, 0.58, 0.18},
}

local function isObjectIdentifiedSafe(o)
	if type(o) ~= "table" or type(o.isIdentified) ~= "function" then return false end
	local ok, res = pcall(o.isIdentified, o)
	return ok and res == true
end

-- Displays the hotkeys, keybinds & cooldowns
function _M:display()
	local a = self.actor
	if not a or not a.changed then return self.surface end
	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	local bpage = a.hotkey_page
	if not is_mobile then
		if type(bpage) ~= "number" or bpage < 1 or bpage > #page_to_hotkey then
			bpage = 1
		end
	end
	local orient = self.orient or "down"
	if type(game) == "table" and game._tick_time_sliced and self.items and #self.items > 0
		and self._last_disp_actor == a and self._last_disp_page == bpage
		and self._last_disp_offset == self.mobile_slot_offset
		and self._last_disp_max_slot == self.mobile_max_slot
		and self._last_disp_is_mobile == is_mobile
		and self._last_disp_orient == orient then
		return self.surface
	end
	self._last_disp_actor = a
	self._last_disp_page = bpage
	self._last_disp_offset = self.mobile_slot_offset
	self._last_disp_max_slot = self.mobile_max_slot
	self._last_disp_is_mobile = is_mobile
	self._last_disp_orient = orient

	local max_page = is_mobile and math.max(#page_to_hotkey, a.nb_hotkey_pages or #page_to_hotkey) or #page_to_hotkey
	local spage = bpage
--	if bpage == 1 and core.key.modState("ctrl") then spage = 2 if self.max_cols < 24 then bpage = 2 end
--	elseif bpage == 1 and core.key.modState("shift") then spage = 3 if self.max_cols < 36 then bpage = 3 end
--	end

	-- Mobile draws the slots directly in toScreen.
	if not is_mobile then
		self.surface:erase(self.bgcolor[1], self.bgcolor[2], self.bgcolor[3])
		if self.bg_surface then self.surface:merge(self.bg_surface, 0, 0) end
	end

	local x = 0
	local y = 0
	local col, row = 0, 0
	self.dragclics = {}
	self.clics = {}
	self.items = {}
	local w, h = self.frames.w, self.frames.h

	local start_offset = (self.mobile_slot_offset and self.mobile_slot_offset > 0) and self.mobile_slot_offset or 0
	local max_slot = (is_mobile and type(self.mobile_max_slot) == "number" and self.mobile_max_slot > 0) and self.mobile_max_slot or (max_page * 12)
	for page = bpage, max_page do
		local start_i = (page == bpage and start_offset > 0) and (start_offset + 1) or 1
		for i = start_i, 12 do
		local ts = nil
		local bi = i
		local j = i + (12 * (page - 1))
		if is_mobile and j > max_slot then return end
		if a.hotkey[j] and a.hotkey[j][1] == "talent" then
			ts = {a.hotkey[j][2], j, "talent", i, page, i + (12 * (page - bpage))}
		elseif a.hotkey[j] and a.hotkey[j][1] == "inventory" then
			ts = {a.hotkey[j][2], j, "inventory", i, page, i + (12 * (page - bpage))}
		end

		x = self.frames.w * col
		y = self.frames.h * row
		self.dragclics[j] = {x,y,w,h}

		if ts then
			local s
			local i = ts[2]
			local lpage = ts[5]
			local color, angle, txt = nil, 0, nil
			local display_entity = nil
			local sub_entity = nil
			local is_inventory = false
			local frame = "ok"
			local mobile_auto, mobile_confirm, mobile_br_txt = false, false, nil
			if ts[3] == "talent" then
				local tid = ts[1]
				local t = a:getTalentFromId(tid)
				if t then
					display_entity = t.display_entity
					if is_mobile then
						if a.isTalentAuto and a:isTalentAuto(tid) then mobile_auto = true end
						if a.isTalentConfirmable and a:isTalentConfirmable(tid) then mobile_confirm = true end
						if t.iconOverlay then
							local act = a.sustain_talents and a.sustain_talents[tid]
							local ok_ov, ov_s = pcall(t.iconOverlay, a, t, act)
							if ok_ov and ov_s ~= nil then
								local clean = tostring(ov_s):gsub("#[^#]*#", ""):gsub("%c+", " ")
								if clean ~= "" then
									mobile_br_txt = clean
								end
							end
						end
					end
					if a:isTalentCoolingDown(t) then
						if not a:preUseTalent(t, true, true) then
							color = {190,190,190}
							frame = "disabled"
						else
							frame = "cooldown"
							color = {255,0,0}
							angle = 360 * (1 - (a.talents_cd[t.id] / a:getTalentCooldown(t)))
						end
						txt = tostring(math.ceil(a:isTalentCoolingDown(t)))
					elseif a:isTalentActive(t.id) then
						color = {255,255,0}
						frame = "sustain"
					elseif not a:preUseTalent(t, true, true) then
						color = {190,190,190}
						frame = "disabled"
					end
				end
			elseif ts[3] == "inventory" then
				is_inventory = true
				local o = a:findInAllInventories(ts[1], {no_add_name=true, force_id=true, no_count=true})
				local cnt = 0
				if o then cnt = o:getNumber() end
				if cnt == 0 then
					color = {190,190,190}
					frame = "disabled"
				elseif is_mobile and cnt > 1 then
					mobile_br_txt = "x" .. tostring(cnt)
				end
				display_entity = o
				local obj_identified = false
				if is_mobile then
					obj_identified = o and isObjectIdentifiedSafe(o) or false
					if obj_identified and o.use_talent and o.use_talent.id then
						local t = a:getTalentFromId(o.use_talent.id)
						if t and t.display_entity then
							display_entity = t.display_entity
						end
					end
					if o and display_entity ~= o and type(o.toScreen) == "function" then
						sub_entity = o
					end
				elseif o and o.use_talent and o.use_talent.id then
					local t = a:getTalentFromId(o.use_talent.id)
					display_entity = t and t.display_entity
				end
				if not (is_mobile and cnt == 0) then
					if o and o.talent_cooldown then
						local t = a:getTalentFromId(o.talent_cooldown)
						angle = 360
						if t and a:isTalentCoolingDown(t) then
							color = {255,0,0}
							angle = 360 * (1 - (a.talents_cd[t.id] / a:getTalentCooldown(t)))
							frame = "cooldown"
							txt = tostring(math.ceil(a:isTalentCoolingDown(t)))
						end
					elseif o and (o.use_talent or o.use_power) then
						angle = 360 * ((o.power / o.max_power))
						color = {255,0,0}
						local cd = o:getObjectCooldown(a)
						if cd and cd > 0 then
							frame = "cooldown"
							txt = tostring(cd)
						elseif not cd then
							frame = "disabled"
						end
					end
					if is_mobile then
						if frame == "ok" then
							frame = "item"
						elseif o and o.wielded and frame ~= "cooldown" and frame ~= "disabled" then
							frame = "item"
						end
					elseif o and o.wielded then
						frame = "sustain"
					end
					if o and o.wielded and o.use_talent and o.use_talent.id then
						if not is_mobile or obj_identified then
							local t = a:getTalentFromId(o.use_talent.id)
							if t then
								if not a:preUseTalent(t, true, true, true) then
									angle = 0
									color = {190,190,190}
									frame = "disabled"
								end
							elseif is_mobile then
								angle = 0
								color = {190,190,190}
								frame = "disabled"
							end
						end
					end
				end
			end

			local key = nil
			local badge_auto, badge_confirm, badge_br = nil, nil, nil
			if is_mobile then
				self.font:setStyle("bold")
				if mobile_auto then
					badge_auto = cachedTextDraw(self, self.font, "bold", "A", self.font:size("A"), 115, 240, 255)
				end
				if mobile_confirm then
					badge_confirm = cachedTextDraw(self, self.font, "bold", "?", self.font:size("?"), 255, 210, 80)
				end
				if mobile_br_txt then
					badge_br = cachedTextDraw(self, self.font, "bold", mobile_br_txt, math.max(12, self.font:size(mobile_br_txt)), 255, 248, 220)
				end
				self.font:setStyle("normal")
			else
				self.font:setStyle("bold")
				local pfx = page_to_hotkey[page]
				local ks = pfx and game.key:formatKeyString(game.key:findBoundKeys("HOTKEY_"..pfx..bi)) or ""
				key = cachedTextDraw(self, self.font, "bold", ks, self.font:size(ks), colors.ANTIQUE_WHITE.r, colors.ANTIQUE_WHITE.g, colors.ANTIQUE_WHITE.b)
				self.font:setStyle("normal")
			end

			local gtxt = nil
			if txt then
				-- A mobile line is clipped at rasterization, before the destination fit.
				local tw, th = self.fontbig:size(txt)
				gtxt = cachedTextDraw(self, self.fontbig, "normal", txt, is_mobile and tw or w, colors.WHITE.r, colors.WHITE.g, colors.WHITE.b)
				gtxt.fw, gtxt.fh = tw, th
				if is_mobile and #txt <= 3 and txt:match("^%d+$") then gtxt.digits = txt end
			end

			self.items[#self.items+1] = {
				i=i, x=x, y=y, e=display_entity or self.default_entity,
				tid=(ts[3] == "talent") and ts[1] or nil,
				color=color, angle=angle, key=key, gtxt=gtxt,
				-- The borrowed-slot number is carved into the brow of this
				-- Open Art mask. Recognise only those eight placeholder faces.
				numbered_mask=(gtxt or badge_auto or badge_confirm) and core.browser and Tiles.prefix == Tiles.OPEN_ART_PREFIX
					and display_entity and type(display_entity.image) == "string"
					and display_entity.image:match("^talents/possession_talent_[1-8]%.png$"),
				badge_auto=badge_auto, badge_confirm=badge_confirm, badge_br=badge_br,
				badge_br_txt=mobile_br_txt,
				badge_digits=mobile_br_txt and mobile_br_txt:match(is_inventory and "^x(%d+)$" or "^%d+$"),
				is_inventory=is_inventory, sub_entity=sub_entity,
				frame=frame, pagesel=lpage==spage,
			}
			self.clics[i] = {x,y,w,h}
		else
			local i = i + (12 * (page - 1))
			local angle = 0
			local color = {190,190,190}
			local frame = "disabled"

			local key = nil
			if not is_mobile then
				self.font:setStyle("bold")
				local pfx = page_to_hotkey[page]
				local ks = pfx and game.key:formatKeyString(game.key:findBoundKeys("HOTKEY_"..pfx..bi)) or ""
				key = cachedTextDraw(self, self.font, "bold", ks, self.font:size(ks), colors.ANTIQUE_WHITE.r, colors.ANTIQUE_WHITE.g, colors.ANTIQUE_WHITE.b)
				self.font:setStyle("normal")
			end

			self.items[#self.items+1] = {show_on_drag=true, i=i, x=x, y=y, e=nil, color=color, angle=angle, key=key, gtxt=nil, frame=frame}
			self.clics[i] = {x,y,w,h, fake=true}
		end

		if orient == "down" or orient == "up" then
			col = col + 1
			if col >= self.max_cols then
				col = 0
				row = row + 1
				if row >= self.max_rows then return end
			end
		elseif orient == "left" or orient == "right" then
			row = row + 1
			if row >= self.max_rows then
				row = 0
				col = col + 1
				if col >= self.max_cols then return end
			end
		end
	end end
end

-- Tiny labels use whole 3x5 strokes instead of undersampling a font.
local strokes = {
	[48] = {0,0,3,1, 0,1,1,3, 2,1,1,3, 0,4,3,1}, -- 0
	[49] = {1,0,1,4, 0,1,1,1, 0,4,3,1}, -- 1
	[50] = {0,0,3,1, 2,1,1,1, 0,2,3,1, 0,3,1,1, 0,4,3,1}, -- 2
	[51] = {0,0,2,1, 2,0,1,5, 0,2,2,1, 0,4,2,1}, -- 3
	[52] = {0,0,1,2, 0,2,2,1, 2,0,1,5}, -- 4
	[53] = {0,0,3,1, 0,1,1,1, 0,2,3,1, 2,3,1,1, 0,4,3,1}, -- 5
	[54] = {0,0,1,5, 1,0,2,1, 1,2,2,1, 2,3,1,1, 1,4,2,1}, -- 6
	[55] = {0,0,2,1, 2,0,1,2, 1,2,1,3}, -- 7
	[56] = {0,0,1,5, 2,0,1,5, 1,0,1,1, 1,2,1,1, 1,4,1,1}, -- 8
	[57] = {0,0,2,1, 2,0,1,5, 0,1,1,1, 0,2,2,1, 0,4,2,1}, -- 9
	[65] = {1,0,1,1, 0,1,1,4, 2,1,1,4, 1,2,1,1}, -- A
	[63] = {0,0,3,1, 2,1,1,1, 1,2,2,1, 1,4,1,1}, -- ?
}

local function drawStrokes(quad, x, y, digits, r, g, b)
	for i = 1, #digits do
		local glyph = strokes[digits:byte(i)]
		for j = 1, #glyph, 4 do
			quad(x + glyph[j], y + glyph[j+1],
				glyph[j+2], glyph[j+3], r, g, b, 255)
		end
		x = x + 4
	end
end

local function fitText(tex, w, h)
	local scale = math.min(1, w / tex.w, h / tex.h)
	return math.max(1, math.floor(tex.w * scale + 0.5)), math.max(1, math.floor(tex.h * scale + 0.5))
end

local function drawText(shadow, tex, x, y, w, h)
	-- Native toScreenFull truncates the destination before computing UVs.
	local tw, th = tex._tex_w * w / tex.w, tex._tex_h * h / tex.h
	if shadow then tex._tex:toScreenFull(x+1, y+1, w, h, tw, th, 0, 0, 0, shadow) end
	tex._tex:toScreenFull(x, y, w, h, tw, th)
end

-- Anchor the plate at its outer edge and return its occupied height.
local function drawMark(shadow, tex, label, x, y, right, bottom, mw, mh, r, g, b)
	if not tex._tex then return 0 end
	local quad = core.display.drawQuad
	local w, h = fitText(tex, mw-2, mh-2)
	local tiny = quad and label and (h < 9 or w < 5 * #label) and #label*4-1 <= mw and mh >= 5
	if tiny then w, h = #label*4-1, 5 end
	local pw, ph = math.min(mw,w+2), math.min(mh,h+2)
	if right then x = x - pw end
	if bottom then y = y - ph end
	if quad then quad(x, y, pw, ph, r, g, b, tiny and 230 or 190) end
	x, y = x + math.floor((pw-w)/2), y + math.floor((ph-h)/2)
	if tiny then
		if label == "A" then drawStrokes(quad, x, y, label, 115, 240, 255)
		elseif label == "?" then drawStrokes(quad, x, y, label, 255, 210, 80)
		else drawStrokes(quad, x, y, label, 255, 248, 220) end
	else
		drawText(shadow, tex, x, y, w, h)
	end
	return ph
end

local function drawCooldown(self, tex, x, y, top, bottom)
	if not tex._tex then return end
	local quad, digits = core.display.drawQuad, tex.digits
	local width, height = self.frames.w-4, bottom-top
	local shadow = self.shadow and 1 or 0
	local w, h = fitText(tex, math.min(width-shadow, math.max(10,self.icon_w-4)),
		math.min(height-shadow, math.max(10,self.icon_h-4)))
	if quad and digits and (h < 12 or w < #digits*6) and width >= #digits*4-1 and height >= 5 then
		local dw = #digits*4-1
		local pw, ph = math.min(width,dw+2), math.min(height,7)
		local bx, by = x + math.floor((self.frames.w-pw)/2), top + math.floor((height-ph)/2)
		quad(bx, by, pw, ph, 6, 24, 38, 200)
		drawStrokes(quad, bx+math.floor((pw-dw)/2), by+math.floor((ph-5)/2), digits, 103, 232, 255)
	else
		local cx = x + math.floor((self.frames.w-w)/2)
		local cy = math.max(top, math.min(y + math.floor((self.frames.h-h)/2), bottom-h-shadow))
		drawText(self.shadow, tex, cx, cy, w, h)
	end
end

--- Our toScreen override
function _M:toScreen()
	self:display()
	local shader = Shader.default.textoutline and Shader.default.textoutline.shad
	if self.bg_texture then self.bg_texture:toScreenFull(self.display_x, self.display_y, self.w, self.h, self.bg_texture_w, self.bg_texture_h) end
	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	local is_browser = (util and util.isBrowser and util.isBrowser()) and true or false
	local show_drag = (game.mouse and game.mouse.drag) and self.cur_sel
	local batch_frames = is_browser and UI.drawFrameBatch ~= nil and #self.items >= 2
	local fbatch = self._frame_batch
	local fn = 0
	if batch_frames then
		if not fbatch then
			fbatch = {}
			self._frame_batch = fbatch
		end
		-- Pass 1: draw slot icons, cooldown overlays, and selection tint on disjoint slots
		for i = 1, #self.items do
			local item = self.items[i]
			if not item.show_on_drag or show_drag then
				local frame = frames_colors[item.frame]
				local ix0 = self.display_x + item.x + self.frames.fx
				local iy0 = self.display_y + item.y + self.frames.fy
				if item.e then item.e:toScreen(self.tiles, ix0, iy0, self.icon_w, self.icon_h) end
				if item.color then core.display.drawQuadPart(ix0, iy0, self.icon_w, self.icon_h, item.angle, item.color[1], item.color[2], item.color[3], 100) end
				if self.cur_sel == item.i and core.display and core.display.drawQuad then core.display.drawQuad(ix0, iy0, self.icon_w, self.icon_h, 128, 128, 255, 80) end
				fn = fn + 1
				local sp = fbatch[fn]
				if not sp then sp = {}; fbatch[fn] = sp end
				sp.x, sp.y, sp.w, sp.h = self.display_x + item.x, self.display_y + item.y, self.frames.w, self.frames.h
				sp.r, sp.g, sp.b, sp.a = frame[1], frame[2], frame[3], 1
			end
		end
		-- Pass 2: draw all nine-slice slot frames slice-by-slice in 9 batches instead of N*9
		if fn > 0 then
			UI:drawFrameBatch(self.frames.base, fbatch, fn)
		end
	end
	for i = 1, #self.items do
		local item = self.items[i]
		if not item.show_on_drag or show_drag then
			local key = item.key
			local gtxt = item.gtxt
			local frame = frames_colors[item.frame]
			local pagesel = item.pagesel and 1 or 0.5
			local fx, fy = self.display_x + item.x, self.display_y + item.y
			local ix0, iy0 = fx + self.frames.fx, fy + self.frames.fy

			if not batch_frames then
				if item.e then item.e:toScreen(self.tiles, ix0, iy0, self.icon_w, self.icon_h) end

				if item.color then core.display.drawQuadPart(ix0, iy0, self.icon_w, self.icon_h, item.angle, item.color[1], item.color[2], item.color[3], 100) end

				if self.cur_sel == item.i and core.display and core.display.drawQuad then core.display.drawQuad(ix0, iy0, self.icon_w, self.icon_h, 128, 128, 255, 80) end

				-- Entity and badge callbacks may draw outside their cells. Keep their
				-- ordering and only skip clipping on the individual square frame.
				if not (is_mobile and UI.tryDrawFrameGrid and self.frames.w == self.frames.h
					and not self.cur_sel and not (game.mouse and game.mouse.drag)
					and UI:tryDrawFrameGrid(self.frames.base, fx, fy, self.frames.w, 1, 1, 0, frame, 1)) then
					UI:drawFrame(self.frames.base, fx, fy, frame[1], frame[2], frame[3], 1, self.frames.w, self.frames.h)
				end
			end

			if not is_mobile and gtxt and item.numbered_mask then
				-- The B 1.7 number ends at row 27/64. Leave the upper 45%
				-- clear, including at fractional scales. Keep the key at right.
				local scale = math.min(1, self.icon_w * 0.56 / math.max(1, gtxt.fw), self.icon_h * 0.40 / math.max(1, gtxt.fh))
				local fw, fh = gtxt.fw * scale, gtxt.fh * scale
				local x = ix0 + math.floor((self.icon_w - fw) * 0.5)
				local y = iy0 + math.max(math.ceil(self.icon_h * 0.45), math.floor(self.icon_h * 0.67 - fh * 0.5))
				core.display.drawQuad(x-1, y, math.ceil(fw)+2, math.ceil(fh), 19, 17, 21, 220)
				gtxt._tex:toScreenFull(x, y, gtxt.w * scale, gtxt.h * scale, gtxt._tex_w * scale, gtxt._tex_h * scale)
				gtxt = nil
			end
			if is_mobile then
				local dropped = self.mobile_dropped_sustains
				local drop_until = (item.tid and type(dropped) == "table") and dropped[item.tid] or nil
				if type(drop_until) == "number" and core.display and core.display.drawQuad then
					local now_t = (core.game and core.game.getTime and core.game.getTime()) or 0
					local still_active = self.actor and type(self.actor.sustain_talents) == "table" and self.actor.sustain_talents[item.tid]
					if not still_active and now_t < drop_until then
						local pulse = 0.5 + 0.5 * math.sin(now_t * 0.014)
						local alpha = math.floor(170 + 85 * pulse + 0.5)
						local fx0 = self.display_x + item.x
						local fy0 = self.display_y + item.y
						local fw0 = self.frames.w
						local fh0 = self.frames.h
						local bw = 2
						core.display.drawQuad(fx0, fy0, fw0, bw, 245, 145, 38, alpha)
						core.display.drawQuad(fx0, fy0 + fh0 - bw, fw0, bw, 245, 145, 38, alpha)
						core.display.drawQuad(fx0, fy0, bw, fh0, 245, 145, 38, alpha)
						core.display.drawQuad(fx0 + fw0 - bw, fy0, bw, fh0, 245, 145, 38, alpha)
					end
				end
				local fw, fh = self.frames.w, self.frames.h
				local pad = math.max(0, math.min(4, math.floor((math.min(fw,fh)-16)/4)))
				local top, bottom = fy+pad, fy+fh-pad
				local left, right = fx+pad+1, fx+fw-pad-1
				local corner_w = math.min(math.floor((right-left)/2), math.max(8, math.floor(self.icon_w*0.44))+2)
				local corner_h = math.max(8, math.floor(self.icon_h*0.36))+2
				-- Keep the carved number between the two top badges, including the shadow.
				if item.numbered_mask then
					local margin = math.floor(self.icon_w * 0.25)
					corner_w = math.min(corner_w, math.max(3, math.min(ix0-left, right-ix0-self.icon_w)+margin-1))
				end
				local marks = item.badge_auto or item.badge_confirm
				-- On tiny cells share the available height between the top
				-- and bottom plates, leaving five rows for a cooling talent.
				local rows = marks and item.badge_br and 2 or 1
				corner_h = math.min(corner_h, math.floor((bottom-top-(gtxt and 5 or 0))/rows))
				if item.sub_entity and type(item.sub_entity.toScreen) == "function" and self.icon_w >= 24 and self.icon_h >= 24 then
					local scale_ratio = (self.icon_w < 30 or self.icon_h < 30) and 0.40 or 0.44
					local min_sub = (self.icon_w < 30 or self.icon_h < 30) and 10 or 12
					local sub_s = math.max(min_sub, math.min(math.floor(self.icon_w * scale_ratio), math.floor(self.icon_h * scale_ratio)))
					sub_s = math.min(sub_s, math.max(1, self.icon_w - 2), math.max(1, self.icon_h - 2))
					local bx = ix0 + 1
					local by = iy0 + self.icon_h - sub_s - 1
					if core.display and core.display.drawQuad then
						core.display.drawQuad(bx, by, sub_s, sub_s, 12, 16, 24, 225)
						core.display.drawQuad(bx, by, sub_s, 1, 235, 185, 70, 235)
						core.display.drawQuad(bx, by + sub_s - 1, sub_s, 1, 235, 185, 70, 235)
						core.display.drawQuad(bx, by, 1, sub_s, 235, 185, 70, 235)
						core.display.drawQuad(bx + sub_s - 1, by, 1, sub_s, 235, 185, 70, 235)
					end
					local inner_s = math.max(8, sub_s - 2)
					pcall(item.sub_entity.toScreen, item.sub_entity, self.tiles, bx + 1, by + 1, inner_s, inner_s)
					left, bottom = bx+sub_s, by
				elseif item.is_inventory then
					local dot = math.max(4, math.floor(self.icon_w * 0.14))
					if fw < 24 then dot = 2 end
					local dx, dy = left+1, bottom-dot-2
					if core.display.drawQuad then
						core.display.drawQuad(dx-1, dy-1, dot+2, dot+2, 12, 16, 24, 225)
						core.display.drawQuad(dx, dy, dot, dot, 235, 185, 70, 240)
					end
					left, bottom = dx+dot+1, dy-1
				end
				if marks then
					local ah, ch = 0, 0
					if item.badge_auto then
						ah = drawMark(self.shadow, item.badge_auto, "A", left, top, false, false, corner_w, corner_h, 10, 42, 54)
					end
					if item.badge_confirm then
						ch = drawMark(self.shadow, item.badge_confirm, "?", right, top, true, false, corner_w, corner_h, 62, 44, 10)
					end
					top = top + math.max(ah,ch)
				end
				if item.badge_br then
					local edge = fy+fh-pad
					local occupied = drawMark(self.shadow, item.badge_br, item.badge_digits, right, edge, true, true,
						right-left, corner_h, 14, 18, 28)
					bottom = math.min(bottom, edge-occupied)
				end
				if gtxt then
					-- Keep the same clear brow as on desktop, using the tiny digit
					-- strokes if a dense slot has only five rows left.
					if item.numbered_mask then top = math.max(top, math.min(bottom-5, iy0+math.ceil(self.icon_h*0.45))) end
					drawCooldown(self, gtxt, fx, fy, top, bottom)
				end
			else
				if self.shadow then
					if shader then
						shader:use(true)
						shader:uniOutlineSize(0.7, 0.7)
						if key then shader:uniTextSize(key._tex_w, key._tex_h) end
					else
						if key then key._tex:toScreenFull(self.display_x + item.x + 1 + self.frames.fx + self.icon_w - key.w, self.display_y + item.y + 1 + self.icon_h - key.h, key.w, key.h, key._tex_w, key._tex_h, 0, 0, 0, self.shadow) end
						if gtxt then gtxt._tex:toScreenFull(self.display_x + item.x + self.frames.fy + 2 + (self.icon_w - gtxt.fw) / 2, self.display_y + item.y + self.frames.fy + 2 + (self.icon_h - gtxt.fh) / 2, gtxt.w, gtxt.h, gtxt._tex_w, gtxt._tex_h, 0, 0, 0, self.shadow) end
					end
				end

				if key then key._tex:toScreenFull(self.display_x + item.x + self.frames.fx + self.icon_w - key.w, self.display_y + item.y + self.icon_h - key.h, key.w, key.h, key._tex_w, key._tex_h) end
				if gtxt then
					gtxt._tex:toScreenFull(self.display_x + item.x + self.frames.fx + (self.icon_w - gtxt.fw) / 2, self.display_y + item.y + self.frames.fy + (self.icon_h - gtxt.fh) / 2, gtxt.w, gtxt.h, gtxt._tex_w, gtxt._tex_h)
				end

				if self.shadow and shader then shader:use(false) end
			end
		end
	end
end

--- Call when a mouse event arrives in this zone  
-- This is optional, only if you need mouse support
-- @string button
-- @number mx mouse x
-- @number my mouse y
-- @param[type=boolean] click did they click
-- @param[type=function] on_over callback for hover
-- @param[type=function] on_click callback for click
function _M:onMouse(button, mx, my, click, on_over, on_click)
	local orient = self.orient or "down"
	mx, my = mx - self.display_x, my - self.display_y
	local a = self.actor

	if button == "wheelup" and click then
		if util and util.isMobileUI and util.isMobileUI()
			and type(game) == "table" and type(game.uiset) == "table"
			and type(game.uiset.prevHotkeyPage) == "function" then
			game.uiset:prevHotkeyPage(a)
		else
			a:prevHotkeyPage()
		end
		return
	elseif button == "wheeldown" and click then
		if util and util.isMobileUI and util.isMobileUI()
			and type(game) == "table" and type(game.uiset) == "table"
			and type(game.uiset.nextHotkeyPage) == "function" then
			game.uiset:nextHotkeyPage(a)
		else
			a:nextHotkeyPage()
		end
		return
	elseif button == "drag-end" then
		local drag = game.mouse.dragged.payload
--		print(table.serialize(drag,nil,true))
		if drag.kind == "talent" or drag.kind == "inventory" then
			for i, zone in pairs(self.dragclics) do
				if mx >= zone[1] and mx < zone[1] + zone[3] and my >= zone[2] and my < zone[2] + zone[4] then
					local old = self.actor.hotkey[i]

					local drag_max_slot = (util and util.isMobileUI and util.isMobileUI())
						and ((type(self.mobile_max_slot) == "number" and self.mobile_max_slot > 0) and self.mobile_max_slot or (math.max(#page_to_hotkey, (self.actor.nb_hotkey_pages or #page_to_hotkey)) * 12))
						or (#page_to_hotkey * 12)
					if i <= drag_max_slot then -- Only add this hotkey if we support a valid page for it.
						self.actor.hotkey[i] = {drag.kind, drag.id}

						if drag.source_hotkey_slot then
							self.actor.hotkey[drag.source_hotkey_slot] = old
						end

						-- Update the quickhotkeys table immediately rather than waiting for a save.
						if self.actor.save_hotkeys then
							engine.interface.PlayerHotkeys:updateQuickHotkey(self.actor, i)
							engine.interface.PlayerHotkeys:updateQuickHotkey(self.actor, drag.source_hotkey_slot)
						end
					end
					game.mouse:usedDrag()
					self.actor.changed = true
					break
				end
			end
		end
	end

	for i, zone in pairs(self.clics) do
		if mx >= zone[1] and mx < zone[1] + zone[3] and my >= zone[2] and my < zone[2] + zone[4] then
			if on_click and click and not zone.fake then
				if on_click(i, a.hotkey[i]) then click = false end
			end
			local oldsel = self.cur_sel
			self.cur_sel = i
			if button == "left" and not zone.fake then
				if click then
					a:activateHotkey(i)
				else
					if a.hotkey[i][1] == "talent" then
						local t = self.actor:getTalentFromId(a.hotkey[i][2])
						local s = nil
						if t then s = t.display_entity:getEntityFinalSurface(nil, 64, 64) end
						game.mouse:startDrag(mx, my, s, {kind=a.hotkey[i][1], id=a.hotkey[i][2], source_hotkey_slot=i}, function(drag, used) if not used then self.actor.hotkey[i] = nil self.actor.changed = true end end)
					elseif a.hotkey[i][1] == "inventory" then
						local o = a:findInAllInventories(a.hotkey[i][2], {no_add_name=true, force_id=true, no_count=true})
						local s = nil
						if o then s = o:getEntityFinalSurface(nil, 64, 64) end
						game.mouse:startDrag(mx, my, s, {kind=a.hotkey[i][1], id=a.hotkey[i][2], source_hotkey_slot=i}, function(drag, used) if not used then self.actor.hotkey[i] = nil self.actor.changed = true end end)
					end
				end
			elseif button == "right" and click and not zone.fake then
				a.hotkey[i] = nil
				a.changed = true
			else
				a.changed = true
				if on_over and self.cur_sel ~= oldsel and not zone.fake then
					local text = ""
					if a.hotkey[i] and a.hotkey[i][1] == "talent" then
						local t = self.actor:getTalentFromId(a.hotkey[i][2])
						if t then
							text = tstring{{"color","GOLD"}, {"font", "bold"}, t.name .. (config.settings.cheat and " ("..t.id..")" or ""), {"font", "normal"}, {"color", "LAST"}, true}
							text:merge(self.actor:getTalentFullDescription(t))
						else text = _t"Unknown!" end
					elseif a.hotkey[i] and a.hotkey[i][1] == "inventory" then
						local o = a:findInAllInventories(a.hotkey[i][2], {no_add_name=true, force_id=true, no_count=true})
						if o then
							text = o:getDesc()
						else text = _t"Missing!" end
					end
					on_over(text)
				end
			end
			return
		end
	end
	self.cur_sel = nil
end
