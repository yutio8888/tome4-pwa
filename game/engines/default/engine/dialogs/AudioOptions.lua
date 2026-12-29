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
local Dialog = require "engine.ui.Dialog"
local Textzone = require "engine.ui.Textzone"
local Checkbox = require "engine.ui.Checkbox"
local Numberbox = require "engine.ui.Numberbox"
local NumberSlider = require "engine.ui.NumberSlider"
local Separator = require "engine.ui.Separator"

--- Shows audio options
-- @classmod engine.dialogs.AudioOptions
module(..., package.seeall, class.inherit(Dialog))

function _M:init()
	Dialog.init(self, _t"Audio Options", 400, 300)

	self.c_enable = Checkbox.new{title=_t"Enable audio", default=config.settings.audio.enable, fct=function() end, on_change=function(s) self:sfxEnable(s) end}

	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	local slider_max_w, slider_max_h = nil, nil
	local row_gap = 0
	if is_mobile then
		local dp = (util and util.dp) or function(v) return v end
		local safe_w, safe_h = (game and game.w) or 800, (game and game.h) or 600
		if util and type(util.getHudSafeArea) == "function" then
			local s = util.getHudSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		elseif util and type(util.getSafeArea) == "function" then
			local s = util.getSafeArea()
			if type(s) == "table" and type(s.w) == "number" and s.w > 0 then safe_w = s.w end
			if type(s) == "table" and type(s.h) == "number" and s.h > 0 then safe_h = s.h end
		end
		local pad_x = math.min(math.max(20, math.floor(dp(28))), math.floor(safe_w * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp(16))), math.floor(safe_h * 0.06))
		local avail_iw = math.max(160, math.floor(safe_w - pad_x * 2 - 12))
		local avail_ih = math.max(110, math.floor(safe_h - pad_y * 2 - (self.iy or 24) - 8))
		row_gap = (avail_ih < 190) and 4 or 8
		slider_max_w = avail_iw
		slider_max_h = math.max(36, math.floor((avail_ih - (self.c_enable.h or 24) - 10 - row_gap) / 2))
	end

	self.c_music_vol = NumberSlider.new{title=_t"Music: ", size_title=_t"Effects: ", w=400, max_w=slider_max_w, max_h=slider_max_h, max=100, min=0, value=config.settings.audio.music_volume, on_change = function(v) self:sfxVolume("music", v) end}
	self.c_effects_vol = NumberSlider.new{title=_t"Effects: ", w=400, max_w=slider_max_w, max_h=slider_max_h, max=100, min=0, value=config.settings.audio.effects_volume, on_change = function(v) self:sfxVolume("effects", v) end}

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}

	self:loadUI{
		{left=0, top=0, ui=self.c_enable},
		{left=0, top=self.c_enable.h + 10, ui=self.c_music_vol},
		{left=0, top=self.c_enable.h + 10 + self.c_music_vol.h + row_gap, ui=self.c_effects_vol},
	}
	self:setupUI(true, true)
end

function _M:sfxEnable(s)
	config.settings.audio.enable = s and true or false
	core.sound.enable(s)
	game:audioSaveSettings()
end

function _M:sfxVolume(what, s)
	if what == "music" and game.volumeMusic then game:volumeMusic(s)
	elseif what == "effects" and game.volumeSoundEffects then game:volumeSoundEffects(s) end
end
