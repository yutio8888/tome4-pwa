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
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local EntityDisplay = require "engine.ui.EntityDisplay"
local Image = require "engine.ui.Image"
local Separator = require "engine.ui.Separator"

module(..., package.seeall, class.inherit(Dialog))

function _M:init(l, w, force_height, after_learn_cb, display_entity)
	self.after_learn_cb = after_learn_cb
	self.title_shadow = false
	self.ui = l.special_ui or "parchment"
	local skin = self.ui_conf[self.ui]
	local palette = skin and skin.lore_palette
	self.color = l.text_color or (palette and palette.text) or {r=0x3a, g=0x35, b=0x33}

	-- Keep the translation key and any colours supplied by the lore itself.
	local title = ("Lore found: #0080FF#%s"):tformat(l.name)
	if palette and palette.title then title = title:gsub("#0080FF#", palette.title, 1) end
	Dialog.init(self, title, 1, 1)

	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local max_iw, max_ih, btn_h
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local dp_fn = (util and util.dp) or function(v) return v end
		local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
		local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
		local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
		local max_w = math.max(160, math.floor(sw - pad_x * 2))
		local max_h = math.max(120, math.floor(sh - pad_y * 2))
		local close_inset = (self.getMobileCloseTopInset and self:getMobileCloseTopInset()) or 0
		local iy = math.max(5 + 2 + (self.font_bold_h or 16), close_inset)
		max_iw = math.max(120, max_w - 10)
		max_ih = math.max(90, max_h - iy - 5)
		btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(32, math.floor(max_ih * 0.28)))
		w = math.min(w or max_iw, math.max(100, max_iw - 16))
	end

	local text = util.getval(l.lore, true).."\n"
	if palette and palette.firebrick and not l.text_color then
		text = text:gsub("#FIREBRICK#", palette.firebrick)
	end
	local list = text:splitLines(math.max(40, w - 10), self.font)

	if l.bloodstains then
		local ovs = {}
		for i = 1, l.bloodstains do
			ovs[#ovs+1] = {image="ui/parchmentblood"..rng.range(1, 5)..".png", gen=function(self, dialog)
				self.x = rng.range(30, math.max(30, dialog.w - 60))
				self.y = rng.range(30, math.max(30, dialog.h - 60))
				self.a = rng.float(0.5, 0.8)
			end}
		end
		self.frame.overlays = ovs
	end
	if l.red_rose then
		local ovs = {}
		ovs[#ovs+1] = {image="ui/red_rose.png", gen=function(self, dialog)
			self.x = dialog.w - 80
			self.y = dialog.h - 80
			self.a = 1
		end}
		self.frame.overlays = ovs
	end

	local on_end = function()
		if game and game.tooltip then game.tooltip.inhibited = false end
		game:unregisterDialog(self)
		if fct then
			fct()
		end
	end

	local image
	if l.image then
		image = Image.new{file="lore/"..l.image, auto_width=true, auto_height=true}
		local img_lim_w = mobile and math.max(60, max_iw - 8) or (game.w * 0.85)
		local img_lim_h = mobile and math.max(40, math.floor(max_ih * 0.35)) or (game.h * 0.85)
		while image.w > img_lim_w or image.h > img_lim_h do
			image.w = math.floor(image.w * 0.90)
			image.h = math.floor(image.h * 0.90)
			if image.w < 24 or image.h < 24 then break end
		end
	end

	local required_h = self.font:height() + self.font_h * (#list - 1)
	local h = math.min(force_height and (force_height * game.h) or 999999999, required_h)
	local close_btn = nil
	if mobile then
		close_btn = require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=on_end}
		local img_h = image and (image.h + 4) or 0
		local max_text_h = math.max(40, max_ih - img_h - (close_btn.h or btn_h) - 16)
		h = math.min(h, max_text_h)
	end
	local text_w = (display_entity and (w - 90) or w) + 10
	if mobile then
		text_w = math.min(text_w, math.max(80, max_iw - (display_entity and 90 or 6)))
	end
	local c_text = require("engine.ui.Textzone").new{
		width=text_w, height=h, scrollbar=(mobile or h < required_h) and true or false, text=text, color=self.color,
	}
	c_text:setTextShadow(false)
	self.c_text = c_text

	local uis = { {left = 3, top = 3, ui=c_text} }
	if image then
		if image.w < w then
			uis = {
				{hcenter = 0, top = 3, ui=image},
				{left = 3, top = 3 + image.h, ui=c_text},
			}
		else
			uis = {
				{left = 0, top = 3, ui=image},
				{left = 3, top = 3 + image.h, ui=c_text},
			}
		end
	elseif display_entity then
		local frame = EntityDisplay.new{ui="parchment", width=64, height=64, entity=display_entity, back_image="ui/lore_frame_entity.png"}
		uis = {
			{left = 13, top = 3, ui=c_text},
			{right = 13, top = 3, ui=frame},
		}
	end
	if close_btn then
		self.b_close = close_btn
		uis[#uis + 1] = {hcenter = 0, bottom = 3, ui=close_btn}
	end

	self:loadUI(uis)
	self.key:addBind("EXIT", on_end)
	self.key:addBind("ACCEPT", on_end)
	if close_btn then self:setFocus(close_btn) end
	self:setupUI(true, true)

	-- if self.w >= game.w or self.h >= game.h then
	-- 	if l.image then
	-- 		image.w = math.floor(image.w / 2)
	-- 		image.h = math.floor(image.h / 2)
	-- 		uis = {
	-- 			{hcenter = 0, top = 3, ui=image},
	-- 			{left = 3, top = 3 + image.h, ui=c_text},
	-- 		}
	-- 	end
	-- 	self:loadUI(uis)
	-- 	self:setupUI(true, true)
	-- end

	game:registerDialog(self)
	game:playSound("actions/read")
	
	game.tooltip.inhibited = true
end

function _M:unload()
	if self.after_learn_cb then self.after_learn_cb("popup") end
end
