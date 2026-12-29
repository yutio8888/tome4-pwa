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
local Shader = require "engine.Shader"
local Dialog = require "engine.ui.Dialog"
local Textzone = require "engine.ui.Textzone"
local FontPackage = require "engine.FontPackage"
local Quest = require "engine.Quest"

module(..., package.seeall, class.inherit(Dialog))

local statuses = {
	[-1] = _t"#LIGHT_GREEN#New#LAST# Quest!",
	[Quest.PENDING] = _t"Quest #AQUAMARINE#Updated!",
	[Quest.COMPLETED] = _t"Quest #LIGHT_GREEN#Completed!",
	[Quest.DONE] = _t"Quest #LIGHT_GREEN#Done!",
	[Quest.FAILED] = _t"Quest #CIMSON#Failed!",
}

function _M:init(quest, status)
	local use_ui = "quest"
	if quest.use_ui then use_ui = quest.use_ui end
	if status == Quest.FAILED then use_ui = "quest-fail" end
	
	if status == Quest.DONE then
		if use_ui == "quest-escort" then
			if quest.to_zigur then self.dialog_h_middles_alter = {b8 = "ui/antimagic_complete_dialogframe_8_middle.png"}
			else self.dialog_h_middles_alter = {b8 = "ui/normal_complete_dialogframe_8_middle.png"} end
		elseif use_ui == "quest-idchallenge" then self.dialog_h_middles_alter = {b8 = "ui/complete_dialogframe_8_middle.png"}
		elseif use_ui == "quest-main" then self.dialog_h_middles_alter = {b8 = "ui/complete_dialogframe_8_middle.png"}
		elseif use_ui == "quest" then self.dialog_h_middles_alter = {b8 = "ui/complete_dialogframe_8_middle.png"}
		end
	end

	self.quest = quest
	self.ui = use_ui
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local init_w = 666
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local dp_fn = (util and util.dp) or function(v) return v end
		local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
		local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
		init_w = math.min(666, math.max(200, math.floor(sw - pad_x * 2)))
	end
	Dialog.init(self, "", init_w, 150)

	local add = ''
	if quest.popup_text and quest.popup_text[status] then add = quest.popup_text[status].."\n" end

	self.blight = self:getUITexture("ui/dialogframe_backglow.png")

	local f, fs = FontPackage:getFont("bold")
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local dp_fn = (util and util.dp) or function(v) return v end
		local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
		local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
		local max_h = math.max(120, math.floor(sh - pad_y * 2))
		local max_ih = math.max(90, max_h - (self.iy or 16) - 5)
		local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(32, math.floor(max_ih * 0.30)))
		local inner_w = math.max(100, self.iw - 12)
		local title_fs = (inner_w < 320) and math.ceil(fs * 1.25) or math.ceil(fs * 1.6)
		local q_tz = Textzone.new{width=inner_w, auto_height=true, text=("#ANTIQUE_WHITE#Quest: #AQUAMARINE#%s"):tformat(self.quest.name), font={f, title_fs}}
		q_tz:setTextShadow(3)
		q_tz:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 2)

		local status_tz = Textzone.new{ui=use_ui, width=inner_w, auto_height=true, text="#cc9f33#"..(statuses[status] or "????"), font={f, math.ceil(fs * 1.1)}}
		status_tz:setTextShadow(2)

		local info_text = add.._t'#ANTIQUE_WHITE#(See your Journal for further details)'
		local max_info_h = math.max(36, max_ih - q_tz.h - status_tz.h - btn_h - 24)
		local info = Textzone.new{width=inner_w, auto_height=true, scrollbar=true, text=info_text, font={f, math.ceil(fs)}}
		if info.h > max_info_h then
			info.h = max_info_h
			info.auto_height = false
			if info.dest_area then info.dest_area.h = max_info_h end
			info.scrollbar = true
			if info.generate then info:generate() end
		else
			info.scrollbar = nil
		end
		info:setTextShadow(3)
		info:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 2)
		self.c_info = info

		local Button = require("engine.ui.Button")
		local b_journal = Button.new{text=_t"Journal", height=btn_h, fct=function()
			game:unregisterDialog(self)
			game:registerDialog(require("engine.dialogs.ShowQuests").new(game.party:findMember{main=true}, self.quest.id))
		end}
		local b_close = Button.new{text=_t"Close", height=btn_h, fct=function() game:unregisterDialog(self) end}
		if b_journal.w + b_close.w + 12 > inner_w then
			local per = math.max(32, math.floor((inner_w - 12) / 2))
			b_journal.force_w = math.max(16, per - 16); if b_journal.generate then b_journal:generate() end
			b_close.force_w = math.max(16, per - 16); if b_close.generate then b_close:generate() end
		end
		self.b_journal = b_journal
		self.b_close = b_close

		self:loadUI{
			{left=6, top=3, ui=status_tz},
			{left=6, top=status_tz.h + 6, ui=q_tz},
			{left=6, top=status_tz.h + q_tz.h + 10, ui=info},
			{left=6, bottom=3, ui=b_journal},
			{right=6, bottom=3, ui=b_close},
		}
		self:setFocus(b_close)
		self:setupUI(false, true)
	else
		local quest = Textzone.new{auto_width=true, auto_height=true, text=("#ANTIQUE_WHITE#Quest: #AQUAMARINE#%s"):tformat(self.quest.name), font={f, math.ceil(fs * 2)}}
		quest:setTextShadow(3)
		quest:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 2)

		local info = Textzone.new{auto_width=true, auto_height=true, text=add.._t'#ANTIQUE_WHITE#(See your Journal for further details or click here)', font={f, math.ceil(fs)}}
		info:setTextShadow(3)
		info:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 2)

		local status = Textzone.new{ui=use_ui, auto_width=true, auto_height=true, text="#cc9f33#"..(statuses[status] or "????"), has_box=true, font={FontPackage:getFont("bignews")}}
		status:setTextShadow(3)
		status:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 2)

		self:loadUI{
			{hcenter=0, top=0, ui=quest},
			{hcenter=0, bottom=quest.h, ui=info},
			{hcenter=0, top=self.h * 1, ignore_size=true, ui=status},
		}
		self:setupUI(false, true)
	end

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
		ACCEPT = function() game:unregisterDialog(self) end,
	}
end

-- Any clicks inside will open the journal (desktop); on mobile delegate to buttons/scrollbar
function _M:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	if util and util.isMobileUI and util.isMobileUI() then
		return Dialog.mouseEvent(self, button, x, y, xrel, yrel, bx, by, event)
	end
	if event ~= "button" or button ~= "left" then return end
	game:unregisterDialog(self)
	game:registerDialog(require("engine.dialogs.ShowQuests").new(game.party:findMember{main=true}, self.quest.id))
end

function _M:drawFrame(x, y, r, g, b, a)
	-- Draw the glow
	if a >= 1 then
		local a = (1 + math.sin(core.game.getTime() / 500)) / 2
		local x = x + self.frame.ox1
		local y = y + self.frame.oy1
		local mw = math.floor(self.frame.w / 2)
		local blhw = math.floor(self.blight.w / 2)
		local blhh = math.floor(self.blight.h / 2)
		local b8hh = math.floor(self.b8.h / 2)
		self.blight.t:toScreenFull(x + mw - blhw, y - blhh + b8hh, self.blight.w, self.blight.h, self.blight.tw, self.blight.th, r, g, b, 0.5 + 0.5 * a)
	end
	
	Dialog.drawFrame(self, x, y, r, g, b, a)
end
