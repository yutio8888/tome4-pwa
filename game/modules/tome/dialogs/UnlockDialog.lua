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
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

function _M:closeDialog()
	if self._closed then return end
	self._closed = true
	game:unregisterDialog(self)
	if type(self.on_exit) == "function" then
		self.on_exit()
	end
end

function _M:init(what)
	self.what = what
	self._closed = false

	local f, err = loadfile("/data/texts/unlock-"..self.what..".lua")
	if not f and err then error(err) end
	setfenv(f, {_t=_t})
	self.name, self.str = f()

	game.logPlayer(game.player, "#VIOLET#Option unlocked: %s", self.name)

	local mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())
		local dp_fn = (util and util.dp) or function(v) return v end
		local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
		local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
		local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
		local max_w = math.max(160, math.floor(sw - pad_x * 2))
		local max_h = math.max(120, math.floor(sh - pad_y * 2))
		local target_w = math.min(max_w, math.max(320, math.floor(sw * 0.82)))
		local init_h = math.min(max_h, 400)

		Dialog.init(self, ("Option unlocked: %s"):tformat(self.name), target_w, init_h)
		-- Bind EXIT/ACCEPT and resize BEFORE constructing child widgets so
		-- canMobileTapOutsideClose() insets are reflected in self.iw/self.ih.
		self.key:addBinds{
			ACCEPT = "EXIT",
			EXIT = function() self:closeDialog() end,
		}
		self:resize(target_w, init_h, true)

		local chrome_h = (self.iy or (7 + (self.font_bold_h or 16))) + 5
		local max_ih = math.max(80, max_h - chrome_h)
		local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(32, math.floor(max_ih * 0.30)))
		local pad_h, pad_v, gap = 4, 4, 8
		local inner_w = math.max(80, self.iw - pad_h * 2)

		local b_ok = Button.new{
			text = mtr("OK", "知道了"),
			height = btn_h,
			fct = function() self:closeDialog() end,
		}
		local want_ok_w = math.min(inner_w, math.max(b_ok.w or 0, math.floor(dp_fn(120))))
		if (b_ok.w or 0) ~= want_ok_w then
			b_ok.force_w = math.max(16, want_ok_w - 16)
			if b_ok.generate then b_ok:generate() end
		end
		self.b_ok = b_ok

		local max_body_h = math.max(36, max_ih - pad_v * 2 - gap - b_ok.h)
		local c_desc = Textzone.new{
			width = inner_w,
			no_color_bleed = true,
			auto_height = true,
			text = self.str,
		}
		if (c_desc.h or 0) > max_body_h then
			c_desc = Textzone.new{
				width = inner_w,
				height = max_body_h,
				no_color_bleed = true,
				scrollbar = true,
				text = self.str,
			}
		end
		self.c_desc = c_desc

		local need_ih = pad_v + c_desc.h + gap + b_ok.h + pad_v
		local final_h = math.min(max_h, chrome_h + need_ih)
		self:resize(target_w, final_h, true)

		self:loadUI{
			{left=pad_h, top=pad_v, ui=self.c_desc},
			{hcenter=0, bottom=pad_v, ui=self.b_ok},
		}
		self:setFocus(self.b_ok)
		self:setupUI(false, false)
	else
		Dialog.init(self, ("Option unlocked: %s"):tformat(self.name), math.min(math.max(game.w * 0.8, 800), 1200, game.w), 400)

		self.c_desc = Textzone.new{width=math.floor(self.iw - 10), no_color_bleed=true, auto_height=true, text=self.str}

		self:loadUI{
			{left=0, top=0, ui=self.c_desc},
		}

		self.key:addBinds{
			ACCEPT = "EXIT",
			EXIT = function() self:closeDialog() end,
		}
		self:setupUI(true, true)
	end
end
