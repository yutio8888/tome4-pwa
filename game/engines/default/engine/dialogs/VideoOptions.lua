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
local TreeList = require "engine.ui.TreeList"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local GetQuantity = require "engine.dialogs.GetQuantity"
local GetQuantitySlider = require "engine.dialogs.GetQuantitySlider"

--- Video Options
-- @classmod engine.dialogs.VideoOptions
module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function tryRequireUI(name)
	if package.loaded[name] then return package.loaded[name] end
	if type(core) == "table" and type(core.display) == "table" and type(core.display.newFont) == "function" then
		local ok, mod = pcall(require, name)
		if ok and type(mod) == "table" then return mod end
	end
	return nil
end

local function extractZoneText(item)
	if type(item) ~= "table" then return (""):toTString() end
	local raw = nil
	if type(item.zone) == "table" and item.zone.text ~= nil then
		raw = item.zone.text
	elseif item.desc ~= nil then
		raw = item.desc
	end
	if type(raw) == "table" and raw.toString then
		return raw
	end
	return tostring(raw or ""):toTString()
end

local function getMaxSelectableFps()
	local detected = nil
	if type(core) == "table" and type(core.display) == "table" and type(core.display.getMaxRefreshRate) == "function" then
		local ok, val = pcall(core.display.getMaxRefreshRate)
		if ok then detected = val end
	end
	if type(detected) ~= "number" or detected ~= detected or detected == math.huge or detected == -math.huge or detected <= 0 then
		return 120
	end
	local hz = math.floor(detected + 0.5)
	return math.max(60, math.min(240, hz))
end

function _M:init()
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	self.is_mobile = mobile
	self._mobile_desc_list = false

	if not mobile then
		Dialog.init(self, _t"Video Options", game.w * 0.8, game.h * 0.8)

		self.c_desc = Textzone.new{width=math.floor(self.iw / 2 - 10), height=self.ih, text=_t""}

		self:generateList()

		self.c_list = TreeList.new{width=math.floor(self.iw / 2 - 10), height=math.max(40, self.ih - 10), scrollbar=true, columns={
			{width=60, display_prop="name"},
			{width=40, display_prop="status"},
		}, tree=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

		self:loadUI{
			{left=0, top=0, ui=self.c_list},
			{right=0, top=0, ui=self.c_desc},
			{hcenter=0, top=5, ui=Separator.new{dir="horizontal", size=math.max(20, self.ih - 10)}},
		}
		self:setFocus(self.c_list)
		self:setupUI()

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		return
	end

	-- Mobile UI layout strictly clamped to safe area with EXIT bound before resize/setupUI
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea()) or nil
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (type(safe) == "table" and type(safe.w) == "number" and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (type(safe) == "table" and type(safe.h) == "number" and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
	local max_w = math.max(1, math.floor(sw - pad_x * 2))
	local max_h = math.max(1, math.floor(sh - pad_y * 2))
	local dw = math.min(max_w, math.floor(sw * 0.94))
	local dh = math.min(max_h, math.floor(sh * 0.92))

	Dialog.init(self, _t"Video Options", dw, dh)
	if self.key and self.key.addBinds then
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
	elseif self.key and self.key.addBind then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
	end
	if self.resize then
		self:resize(dw, dh, true)
	end

	-- Build explicit Close button FIRST so realized Button.h (including font_h + 16) budgets exact body height
	local Button = tryRequireUI("engine.ui.Button")
	local close_h = 0
	if Button and type(Button.new) == "function" then
		local want_close_dp = (self.ih < math.floor(dp_fn(240))) and 38 or 42
		local close_want_h = math.max(38, math.min(math.floor(dp_fn(44)), math.floor(dp_fn(want_close_dp))))
		local close_target_w = math.min(self.iw, math.max(math.floor(dp_fn(110)), math.floor(self.iw * 0.28)))
		local close_inner_w = math.max(24, close_target_w - 16)
		self.b_close = Button.new{
			text = mtr("Close", "关闭"),
			width = close_inner_w,
			height = close_want_h,
			fct = function()
				if self.key and self.key.triggerVirtual then
					self.key:triggerVirtual("EXIT")
				elseif game and game.unregisterDialog then
					game:unregisterDialog(self)
				end
			end,
		}
		if self.b_close and type(self.b_close.w) == "number" and self.b_close.w > self.iw and self.b_close.generate then
			self.b_close.force_w = math.max(16, self.iw - 16)
			self.b_close:generate()
		end
		close_h = (self.b_close and type(self.b_close.h) == "number") and self.b_close.h or 0
	end
	self._mobile_close_h = close_h

	local gap_bottom = (close_h > 0) and ((self.ih < 220) and 4 or 6) or 0
	local body_h = self.ih - close_h - gap_bottom
	if body_h < 40 then
		gap_bottom = (close_h > 0) and 2 or 0
		body_h = self.ih - close_h - gap_bottom
	end
	if body_h < 24 then
		gap_bottom = 0
		body_h = math.max(1, self.ih - close_h)
	end
	self._mobile_body_h = body_h

	local sep_size = (body_h >= 30) and (body_h - 10) or math.max(1, body_h)
	self.vsep = Separator.new{ dir = "horizontal", size = sep_size }
	local vsep_w = (self.vsep and type(self.vsep.w) == "number") and self.vsep.w or 8
	local gap_x = (self.iw < 400) and 2 or 4
	local avail_w = math.max(60, self.iw - vsep_w - gap_x * 2)
	local list_w = math.floor(avail_w * 0.58)
	local desc_w = math.max(30, avail_w - list_w)
	local vsep_x = list_w + gap_x
	local desc_x = vsep_x + vsep_w + gap_x

	local TZL = tryRequireUI("engine.ui.TextzoneList")
	if TZL and type(TZL.new) == "function" then
		local d = TZL.new{ width = desc_w, height = body_h, scrollbar = true, focus_check = false }
		if type(d) == "table" and type(d.switchItem) == "function" then
			self.c_desc = d
			self._mobile_desc_list = true
		end
	end
	if not self.c_desc then
		self.c_desc = Textzone.new{ width = desc_w, height = body_h, scrollbar = true, text = _t"" }
	end

	self:generateList()

	if type(self.list) == "table" then
		for i = 1, #self.list do
			local z = self.list[i] and self.list[i].zone
			if type(z) == "table" then
				z.h = body_h
				if z.dest_area then z.dest_area.h = body_h end
				z.scrollbar = true
				if z.generate then z:generate() end
			end
		end
	end

	self.c_list = TreeList.new{
		width = list_w,
		height = body_h,
		scrollbar = true,
		mobile_split_col = 2,
		columns = {
			{width=62, display_prop="name"},
			{width=38, display_prop="status"},
		},
		tree = self.list,
		fct = function(item) end,
		select = function(item, sel) self:select(item) end,
	}

	local vsep_top = (body_h >= 30) and 5 or 0
	local uis = {
		{left=0, top=0, ui=self.c_list},
		{left=desc_x, top=0, ui=self.c_desc},
		{left=vsep_x, top=vsep_top, ui=self.vsep},
	}
	if self.b_close then
		uis[#uis+1] = {right=0, bottom=0, ui=self.b_close}
	end
	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI()
end

function _M:select(item)
	if not item then return end
	if self._mobile_desc_list and self.c_desc and self.c_desc.switchItem then
		self.c_desc:switchItem(item, extractZoneText(item))
		return
	end
	if self.uis and self.uis[2] then
		self.uis[2].ui = item.zone
	end
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	local i = 0
	local is_android = (util and util.isAndroid and util.isAndroid()) or false

	if not is_android then
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=_t"Display resolution."}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Resolution#WHITE##{normal}#"):toTString(), status=function(item)
			return config.settings.window.size
		end, fct=function(item)
			local menu = require("engine.dialogs.DisplayResolution").new(function()	self.c_list:drawItem(item) end)
			game:registerDialog(menu)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If you have a very high DPI screen you may want to raise this value. Requires a restart to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Screen Zoom#WHITE##{normal}#"):toTString(), status=function(item)
		if util and util.isMobileUI and util.isMobileUI() then
			local user_set, pz
			if config._pending_screen_zoom_user_set ~= nil then
				user_set = (config._pending_screen_zoom_user_set == true)
				pz = config._pending_screen_zoom
			else
				user_set = (config.settings.screen_zoom_user_set == true)
				pz = config.settings.screen_zoom
			end
			if not user_set then
				return _t"Auto"
			end
			return tostring(math.floor(((tonumber(pz) or config.settings.screen_zoom or 1) * 100) + 0.5)).."%"
		end
		return tostring(config.settings.screen_zoom * 100).."%"
	end, fct=function(item)
		local is_mobile = util and util.isMobileUI and util.isMobileUI()
		local cur_zoom = config.settings.screen_zoom
		if is_mobile and config._pending_screen_zoom_user_set and tonumber(config._pending_screen_zoom) then
			cur_zoom = tonumber(config._pending_screen_zoom)
		end
		local initial_pct = is_mobile and math.floor(cur_zoom * 100 + 0.5) or math.floor(cur_zoom * 100)
		game:registerDialog(GetQuantitySlider.new(_t"Enter Zoom %", _t"From 50 to 400", initial_pct, 50, 400, 5, function(qty)
			qty = util.bound(qty, 50, 400)
			local zoom = qty / 100
			game:saveSettings("screen_zoom", ("screen_zoom = %f\nscreen_zoom_user_set = true\n"):format(zoom))
			if is_mobile then
				config._pending_screen_zoom = zoom
				config._pending_screen_zoom_user_set = true
			else
				config.settings.screen_zoom = zoom
				config.settings.screen_zoom_user_set = true
			end
			self.c_list:drawItem(item)
		end))
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Request this display refresh rate.\nSet it lower to reduce CPU load, higher to increase interface responsiveness.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Requested FPS#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.display_fps)
	end, fct=function(item)
		local max_fps = getMaxSelectableFps()
		local cur_fps = util.bound(tonumber(config.settings.display_fps) or 30, 5, max_fps)
		game:registerDialog(GetQuantitySlider.new(_t"Enter density", (_t"From 5 to %d"):format(max_fps), cur_fps, 5, max_fps, 1, function(qty)
			qty = util.bound(qty, 5, max_fps)
			game:saveSettings("display_fps", ("display_fps = %d\n"):format(qty))
			config.settings.display_fps = qty
			core.game.setFPS(qty)
			self.c_list:drawItem(item)
		end))
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Controls the particle effects density.\nThis option allows to change the density of the many particle effects in the game.\nIf the game is slow when displaying spell effects try to lower this setting.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Particle effects density#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.particles_density).."%"
	end, fct=function(item)
		game:registerDialog(GetQuantitySlider.new(_t"Enter density", _t"From 0 to 100", config.settings.particles_density, 0, 100, 1, function(qty)
			game:saveSettings("particles_density", ("particles_density = %d\n"):format(qty))
			config.settings.particles_density = qty
			self.c_list:drawItem(item)
		end))
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates antialiased texts.\nTexts will look nicer but it can be slower on some computers.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Antialiased texts#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(core.display.getTextBlended() and _t"enabled" or _t"disabled")
	end, fct=function(item)
		local state = not core.display.getTextBlended()
		core.display.setTextBlended(state)
		game:saveSettings("aa_text", ("aa_text = %s\n"):format(tostring(state)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Apply a global scaling to all fonts.\nApplies after restarting the game"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Font Scale#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.font_scale).."%"
	end, fct=function(item)
		if util and util.isMobileUI and util.isMobileUI() then
			local cur = util.bound(tonumber(config.settings.font_scale) or 100, 50, 300)
			game:registerDialog(GetQuantitySlider.new(_t"Font Scale %", _t"From 50 to 300", cur, 50, 300, 5, function(qty)
				qty = util.bound(math.floor((tonumber(qty) or cur) + 0.5), 50, 300)
				game:saveSettings("font_scale", ("font_scale = %d\n"):format(qty))
				config.settings.font_scale = qty
				self.c_list:drawItem(item)
			end))
		else
			game:registerDialog(GetQuantity.new(_t"Font Scale %", _t"From 50 to 300", config.settings.font_scale, 300, function(qty)
				qty = util.bound(qty, 50, 300)
				game:saveSettings("font_scale", ("font_scale = %d\n"):format(qty))
				config.settings.font_scale = qty
				self.c_list:drawItem(item)
			end, 50))
		end
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates framebuffers.\nThis option allows for some special graphical effects.\nIf you encounter weird graphical glitches try to disable it.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Framebuffers#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.fbo_active and _t"enabled" or _t"disabled")
	end, fct=function(item)
		if util and util.isMobileUI and util.isMobileUI() and config.settings.fbo_active then
			Dialog:yesnoPopup(
				mtr("Disable Framebuffers?", "关闭帧缓冲（FBO）？"),
				mtr(
					"Disabling Framebuffers (FBO) disables map render clarity scaling, shader post-processing, and several visual effects on mobile, and requires a restart.\n\nAre you sure you want to disable Framebuffers?",
					"在移动端关闭帧缓冲（FBO）会导致地图高清缩放、着色器后处理与多项画面特效失效，且需重启游戏生效。\n\n确定要关闭帧缓冲吗？"
				),
				function(ret)
					if not ret then return end
					config.settings.fbo_active = false
					game:saveSettings("fbo_active", "fbo_active = false\n")
					if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
				end,
				mtr("Disable", "仍要关闭"),
				mtr("Cancel", "取消")
			)
			return
		end
		config.settings.fbo_active = not config.settings.fbo_active
		game:saveSettings("fbo_active", ("fbo_active = %s\n"):format(tostring(config.settings.fbo_active)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates OpenGL Shaders.\nThis option allows for some special graphical effects.\nIf you encounter weird graphical glitches try to disable it.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#OpenGL Shaders#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.shaders_active and _t"enabled" or _t"disabled")
	end, fct=function(item)
		if util and util.isMobileUI and util.isMobileUI() and config.settings.shaders_active then
			Dialog:yesnoPopup(
				mtr("Disable Shaders?", "关闭着色器（Shaders）？"),
				mtr(
					"Disabling Shaders removes spell, lighting, and map visual effects and may cause visual issues on mobile (requires a restart).\n\nAre you sure you want to disable Shaders?",
					"在移动端关闭着色器（Shaders）将移除法术、光照与地图特效，并可能导致画面异常（需重启游戏生效）。\n\n确定要关闭着色器吗？"
				),
				function(ret)
					if not ret then return end
					config.settings.shaders_active = false
					game:saveSettings("shaders_active", "shaders_active = false\n")
					if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
				end,
				mtr("Disable", "仍要关闭"),
				mtr("Cancel", "取消")
			)
			return
		end
		config.settings.shaders_active = not config.settings.shaders_active
		game:saveSettings("shaders_active", ("shaders_active = %s\n"):format(tostring(config.settings.shaders_active)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates advanced shaders.\nThis option allows for advanced effects (like water surfaces, ...). Disabling it can improve performance.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#OpenGL Shaders: Advanced#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.shaders_kind_adv and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.shaders_kind_adv = not config.settings.shaders_kind_adv
		game:saveSettings("shaders_kind_adv", ("shaders_kind_adv = %s\n"):format(tostring(config.settings.shaders_kind_adv)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates distorting shaders.\nThis option allows for distortion effects (like spell effects doing a visual distortion, ...). Disabling it can improve performance.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#OpenGL Shaders: Distortions#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.shaders_kind_distort and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.shaders_kind_distort = not config.settings.shaders_kind_distort
		game:saveSettings("shaders_kind_distort", ("shaders_kind_distort = %s\n"):format(tostring(config.settings.shaders_kind_distort)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Activates volumetric shaders.\nThis option allows for volumetricion effects (like deep starfields). Enabling it will severely reduce performance when shaders are displayed.\n\n#LIGHT_RED#You must restart the game for it to take effect.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#OpenGL Shaders: Volumetric#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.shaders_kind_volumetric and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.shaders_kind_volumetric = not config.settings.shaders_kind_volumetric
		game:saveSettings("shaders_kind_volumetric", ("shaders_kind_volumetric = %s\n"):format(tostring(config.settings.shaders_kind_volumetric)))
		self.c_list:drawItem(item)
	end,}

	if not is_android then
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Use the custom cursor.\nDisabling it will use your normal operating system cursor.#WHITE#"):toTString()}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Mouse cursor#WHITE##{normal}#"):toTString(), status=function(item)
			return tostring(config.settings.mouse_cursor and _t"enabled" or _t"disabled")
		end, fct=function(item)
			config.settings.mouse_cursor = not config.settings.mouse_cursor
			game:updateMouseCursor()
			game:saveSettings("mouse_cursor", ("mouse_cursor = %s\n"):format(tostring(config.settings.mouse_cursor)))
			self.c_list:drawItem(item)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Gamma correction setting.\nIncrease this to get a brighter display.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Gamma correction#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.gamma_correction)
	end, fct=function(item)
		game:registerDialog(GetQuantitySlider.new(_t"Gamma correction", _t"From 50 to 300", config.settings.gamma_correction, 50, 300, 5, function(qty)
			qty = util.bound(qty, 50, 300)
			game:saveSettings("gamma_correction", ("gamma_correction = %d\n"):format(qty))
			config.settings.gamma_correction = qty
			game:setGamma(config.settings.gamma_correction / 100)
			self.c_list:drawItem(item)
		end))
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enable/disable usage of tilesets.\nIn some rare cases on very slow machines with bad GPUs/drivers it can be detrimental."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Use tilesets#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.disable_tilesets and _t"disabled" or _t"enabled")
	end, fct=function(item)
		config.settings.disable_tilesets = not config.settings.disable_tilesets
		game:saveSettings("disable_tilesets", ("disable_tilesets = %s\n"):format(tostring(config.settings.disable_tilesets)))
		self.c_list:drawItem(item)
	end,}

	if not is_android then
		-- *Requested* Window Position
		--  SDL tends to lie about where windows are positioned in fullscreen mode,
		-- so always store the position requests, not the actual positions.
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=_t"Request a specific origin point for the game window.\nThis point corresponds to where the upper left corner of the window will be located.\nUseful when dealing with multiple monitors and borderless windows.\n\nThe default origin is (0,0).\n\nNote: This value will automatically revert after ten seconds if not confirmed by the user.#WHITE#"}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Requested Window Position#WHITE##{normal}#"):toTString(), status=function(item)
			config.settings.window.pos = config.settings.window.pos or {x=0, y=0}
			local curX, curY = config.settings.window.pos.x, config.settings.window.pos.y
			return table.concat({"(", curX, ",", curY, ")"})
		end, fct=function(item)
			local itemRef = item
			local oldX, oldY = config.settings.window.pos.x, config.settings.window.pos.y
			local newX, newY
			local function revertMove()
				core.display.setWindowPos(oldX, oldY)
				config.settings.window.pos.x = oldX
				config.settings.window.pos.y = oldY
				self.c_list:drawItem(itemRef)
			end
			-- TODO: Maybe change this to a GetText and parse?
			game:registerDialog(GetQuantity.new(_t"Window Origin: X-Coordinate", _t"Enter the x-coordinate", oldX, 99999
				, function(qty)
					newX=util.bound(qty, -99999, 99999)
					game:registerDialog(GetQuantity.new(_t"Window Origin: Y-Coordinate", _t"Enter the y-coordinate", oldY, 99999
						, function(qty)
							newY = util.bound(qty, -99999, 99999)
							core.display.setWindowPos(newX, newY)
							config.settings.window.pos.x = newX
							config.settings.window.pos.y = newY
							self.c_list:drawItem(itemRef)
							local userAnswered = false
							local confirmDialog = Dialog:yesnoPopup(_t"Position changed.", _t"Save position?"
								, function(ret)
									userAnswered = true
									if ret then
										-- Write out settings
										game:onWindowMoved(newX, newY)
									else
										-- Revert
										revertMove()
									end
								end
								,  _t"Accept", _t"Revert")
							game:registerTimer(10
								, function()
									-- Blast out changes if no response
									if not userAnswered then
										game:unregisterDialog(confirmDialog)
										revertMove()
									end
								end	)
						end, -99999))
				end, -99999))
		end,}
	end
	
	self.list = list
end
