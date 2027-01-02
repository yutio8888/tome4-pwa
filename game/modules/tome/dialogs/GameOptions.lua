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
local TreeList = require "engine.ui.TreeList"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local GetQuantity = require "engine.dialogs.GetQuantity"
local GetQuantitySlider = require "engine.dialogs.GetQuantitySlider"
local Tabs = require "engine.ui.Tabs"
local GraphicMode = require("mod.dialogs.GraphicMode")
local FontPackage = require "engine.FontPackage"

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

local function openBoundedNumeric(title, prompt, default_val, min_v, max_v, step_v, cb, desktop_min_v)
	if util and util.isMobileUI and util.isMobileUI() then
		local init_v = util.bound(tonumber(default_val) or min_v, min_v, max_v)
		game:registerDialog(GetQuantitySlider.new(title, prompt, init_v, min_v, max_v, step_v or 1, function(qty)
			qty = util.bound(math.floor((tonumber(qty) or init_v) + 0.5), min_v, max_v)
			cb(qty)
		end))
	else
		game:registerDialog(GetQuantity.new(title, prompt, default_val, max_v, cb, desktop_min_v))
	end
end

local function openMobileChoicePicker(title, prompt, choices, current_val, on_pick)
	local items = {}
	for i = 1, #choices do
		local c = choices[i]
		local is_cur = (c.value == current_val)
		if not is_cur and type(c.value) == "number" and type(current_val) == "number" then
			is_cur = math.abs(c.value - current_val) < 0.005
		end
		local label = tostring(c.label or c.name or c.value)
		if is_cur then
			label = "#LIGHT_GREEN#" .. label .. " " .. mtr("(Current)", "（当前）") .. "#WHITE#"
		end
		items[#items + 1] = { name = label, value = c.value }
	end
	Dialog:listPopup(title, prompt, items, 320, 260, function(sel)
		if not sel or sel.value == nil then return end
		on_pick(sel.value)
	end)
end

local function extractZoneText(item)
	if type(item) ~= "table" then return ("" ):toTString() end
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

local function isTabletDefault()
	local function tabletCanvas()
		local getSafe = util and (util.getHudSafeArea or util.getSafeArea)
		local safe = getSafe and getSafe()
		local dp = util and util.dp or function(v) return v end
		return safe and safe.w >= dp(900) and safe.h >= dp(600) or false
	end
	if not (type(core) == "table" and type(core.display) == "table" and core.display.size) then
		return tabletCanvas()
	end
	local lw, lh, _, _, rw, rh, physical_w, physical_h = core.display.size()
	-- Window pixels can differ from the renderer resolution.
	if physical_w and physical_h and physical_w > 0 and physical_h > 0 then
		rw, rh = physical_w, physical_h
	end
	local scale = (util and util.getDisplayScale) and util.getDisplayScale() or 1
	if type(scale) ~= "number" or scale <= 0 then scale = 1 end
	local zoom = 1
	if type(config) == "table" and type(config.settings) == "table" and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 0 then
		zoom = config.settings.screen_zoom
	end
	local pw = (rw and rw > 0) and rw or ((lw and lw > 0) and (lw * zoom) or 0)
	local ph = (rh and rh > 0) and rh or ((lh and lh > 0) and (lh * zoom) or 0)
	if pw <= 0 or ph <= 0 then return tabletCanvas() end
	return (math.min(pw, ph) / scale) >= 600
end

local function joystickRepeatMs()
	local ms = config and config.settings and config.settings.mobile_joystick_repeat_ms
	return (ms == 110 or ms == 95) and ms or 145
end

local HOTBAR_LAYOUT_STEPS = { "standard", "large", "xlarge", "max", "compact", "dense" }
local function hotbarLayoutIndex(value)
	for i, key in ipairs(HOTBAR_LAYOUT_STEPS) do
		if key == value then return i end
	end
	return 1
end

local function saveMobileSettings()
	local s = config.settings
	local hud_scale = (type(s.mobile_hud_scale) == "number" and math.abs(s.mobile_hud_scale) < math.huge) and s.mobile_hud_scale or 1.0
	local dpad_str = (s.mobile_dpad_visible == nil) and "nil" or tostring(s.mobile_dpad_visible == true)
	local minimap_str = (s.mobile_show_minimap == nil) and "nil" or tostring(s.mobile_show_minimap == true)
	local lp_ms = (type(s.mobile_long_press_ms) == "number" and math.abs(s.mobile_long_press_ms) < math.huge) and math.floor(s.mobile_long_press_ms + 0.5) or 380
	local edge_mode = (s.mobile_edge_mode == "safe") and "safe" or "cutout"
	local hud_layout = (s.mobile_hud_layout == "floating" or s.mobile_hud_layout == "sidebar") and s.mobile_hud_layout or "auto"
	local zra, context = s.mobile_hud_zra_anchor, s.mobile_hud_context_anchor
	if zra ~= "top_left" and zra ~= "top_right" and zra ~= "bottom_left" and zra ~= "bottom_right" then zra = "auto" end
	if context ~= "map_bottom_left" and context ~= "map_bottom_center" and context ~= "map_bottom_right" then context = "auto" end
	local map_tap_mode = (s.mobile_map_tap_mode == "confirm" or s.mobile_map_tap_mode == "direct" or s.mobile_map_tap_mode == "disabled") and s.mobile_map_tap_mode or "smart"
	local map_tap_migrated_v2 = (s.mobile_map_tap_mode_migrated_v2 == true)
	local move_control = (s.mobile_move_control == "joystick") and "joystick" or "dpad"
	local raw_af_hp = tonumber(s.mobile_autofight_hp)
	local autofight_hp = 60
	if raw_af_hp == 0 or raw_af_hp == 40 or raw_af_hp == 50 or raw_af_hp == 60 or raw_af_hp == 75 then
		autofight_hp = raw_af_hp
	end
	local density = (s.mobile_list_density == "compact" or s.mobile_list_density == "comfortable") and s.mobile_list_density or "standard"
	local haptics = (s.mobile_haptics == true)
	local hotbar_layout = HOTBAR_LAYOUT_STEPS[hotbarLayoutIndex(s.mobile_hotbar_layout)]
	local raw_hk_pages = tonumber(s.mobile_hotkey_pages)
	local hotkey_pages = (raw_hk_pages == 8 or raw_hk_pages == 10) and raw_hk_pages or 7
	local raw_mq = (type(s.tome) == "table" and s.tome.mobile_map_quality) or s.mobile_map_quality
	local map_quality = (raw_mq == "balanced" or raw_mq == "performance" or raw_mq == "compat") and raw_mq or "native"
	local raw_is = nil
	if type(s.tome) == "table" and s.tome.mobile_inspect_style ~= nil then
		raw_is = s.tome.mobile_inspect_style
	elseif s.mobile_inspect_style ~= nil then
		raw_is = s.mobile_inspect_style
	end
	local inspect_style = (raw_is == "classic") and "classic" or "tactical"
	local data = table.concat({
		("mobile_hud_scale = %.2f"):format(hud_scale),
		("mobile_dpad_visible = %s"):format(dpad_str),
		("mobile_show_minimap = %s"):format(minimap_str),
		("mobile_long_press_ms = %d"):format(lp_ms),
		("mobile_edge_mode = %q"):format(edge_mode),
		("mobile_hud_layout = %q"):format(hud_layout),
		("mobile_hud_handedness = %q"):format(s.mobile_hud_handedness == "left" and "left" or "right"),
		("mobile_hud_zra_anchor = %q"):format(zra),
		("mobile_hud_context_anchor = %q"):format(context),
		("mobile_map_tap_mode = %q"):format(map_tap_mode),
		("mobile_map_tap_mode_migrated_v2 = %s"):format(tostring(map_tap_migrated_v2)),
		("mobile_move_control = %q"):format(move_control),
		("mobile_joystick_repeat_ms = %d"):format(joystickRepeatMs()),
		("mobile_autofight_hp = %d"):format(autofight_hp),
		("mobile_list_density = %q"):format(density),
		("mobile_haptics = %s"):format(tostring(haptics)),
		("mobile_hotbar_layout = %q"):format(hotbar_layout),
		("mobile_hotkey_pages = %d"):format(hotkey_pages),
		("mobile_map_quality = %q"):format(map_quality),
		("mobile_inspect_style = %q"):format(inspect_style),
		"",
	}, "\n")
	if game and game.saveSettings then
		game:saveSettings("mobile_settings", data)
		game:saveSettings("tome.mobile_map_quality", ("tome.mobile_map_quality = %q\n"):format(map_quality))
		game:saveSettings("tome.mobile_inspect_style", ("tome.mobile_inspect_style = %q\n"):format(inspect_style))
	end
end

local nativeSwitchTo, installOptionsList

local function setOptionsTab(self, kind)
	self._refreshSaveImport = nil
	self.current_tab = kind
	self:_syncMobileTabSelection(kind)
end

-- A legacy superload may translate hook rows and build a desktop tree
-- instead of delegating to switchTo. Keep those rows and run only the
-- platform layout step. Tabs.new selects its first page synchronously.
local function adaptLegacyTabs(self, switch)
	local function finish(dialog, kind, previous, ...)
		local list = dialog.c_list
		if list and list ~= previous and list.tree == dialog.list and not list.mobile_split_col
			and list.getClass and list:getClass() == TreeList then
			setOptionsTab(dialog, kind)
			-- Desktop options can keep the translated tree. The Web tab
			-- needs its live preference refresh even with a legacy superload.
			if not dialog.is_mobile and kind ~= "web" then return ... end
			-- The old column widths may have armed horizontal scrolling.
			for _, item in ipairs(list.list) do
				item.displayx_offset, item.dir, item.autoscroll = nil, nil, nil
			end
			installOptionsList(dialog, kind)
		end
		return ...
	end
	function self:switchTo(kind, ...)
		if kind == "online" then kind = "ui" end
		local previous = self.c_list
		return finish(self, kind, previous, switch(self, kind, ...))
	end
end

local function optionTabs(self, mobile, offline)
	-- The boot module has not loaded the ToME translation catalog yet.
	local web = core and core.browser and core.browser.webSetting
	local tabs = {
		{title=web and mtr("UI", "界面") or _t"UI", kind="ui"},
		{title=web and mtr("Gameplay", "游戏玩法") or _t"Gameplay", kind="gameplay"},
	}
	if not offline then tabs[#tabs+1] = {title=_t"Online", kind="online"} end
	tabs[#tabs+1] = {title=web and mtr("Misc", "其他") or _t"Misc", kind="misc"}
	if mobile then tabs[#tabs+1] = {title=mtr("Mobile", "移动端"), kind="mobile", id="mobile"} end
	if web then
		self.__web_tools = true
		tabs[#tabs+1] = {title=mtr("Web Settings", "网页设置"), kind="web"}
	end
	self:triggerHook{"GameOptions:tabs", tab=function(title, fct)
		local id = #tabs+1
		tabs[id] = {title=title, kind="hooktab"..id}
		self['generateListHooktab'..id] = fct
	end}
	return tabs
end

function _M:init(initial_tab)
	-- we can be called from the boot menu, so make sure to load initial settings in this case
	dofile("/mod/settings.lua")

	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local offline = (util and util.isOfflineBuild and util.isOfflineBuild()) or false
	self.is_mobile = mobile
	self._mobile_list_picker_enabled = mobile
	self._mobile_desc_list = false
	if offline and self.switchTo ~= nativeSwitchTo and
		((core and core.browser) or (mobile and util.isAndroid and util.isAndroid())) then
		adaptLegacyTabs(self, self.switchTo)
	end

	if not mobile then
		Dialog.init(self, _t"Game Options", game.w * 0.8, game.h * 0.8)

		self.vsep = Separator.new{dir="horizontal", size=math.max(20, self.ih - 10)}
		self.c_desc = Textzone.new{width=math.floor((self.iw - self.vsep.w)/2), height=self.ih, text=""}

		local tabs = optionTabs(self, false, offline)

		self.c_tabs = Tabs.new{width=self.iw - 5, tabs=tabs, on_change=function(kind) self:switchTo(kind) end}
		if initial_tab then
			for i = 1, #tabs do
				if tabs[i].kind == initial_tab then
					if self.c_tabs and self.c_tabs.select then
						self.c_tabs:select(initial_tab)
					else
						self:switchTo(initial_tab)
					end
					break
				end
			end
		end

		self:loadUI{
			{left=0, top=0, ui=self.c_tabs},
			{left=0, top=self.c_tabs.h, ui=self.c_list},
			{right=0, top=self.c_tabs.h, ui=self.c_desc},
			{hcenter=0, top=5+self.c_tabs.h, ui=self.vsep},
		}
		self:setFocus(self.c_list)
		self:setupUI()
		if self.current_tab == "web" then self:select(self.list[1]) end

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		return
	end

	self:_mobile_reflow(initial_tab, true)
	-- Dialog:reclampToSafeArea invokes the camel-case hook on live resize.
	self._mobileReflow = self._mobile_reflow
end

function _M:_mobile_reflow(initial_tab, initializing)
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

	local selected
	if initializing then
		Dialog.init(self, _t"Game Options", dw, dh)
		if self.key and self.key.addBinds then
			self.key:addBinds{
				EXIT = function() game:unregisterDialog(self) end,
			}
		elseif self.key and self.key.addBind then
			self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		end
	else
		if self._desired_w == dw and self._desired_h == dh then return false end
		initial_tab = self.current_tab
		selected = self.c_list and self.c_list.sel
		-- Tabs.new selects its first tab synchronously. Detach the obsolete
		-- layout before switchTo can replace widgets in its old mouse zones.
		self:loadUI{}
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

	local function computeBodyBudget(tabs_h, eff_close_h)
		local ch = (eff_close_h ~= nil) and eff_close_h or close_h
		local g_top = (self.ih < 220) and 2 or 4
		local g_bot = (ch > 0) and ((self.ih < 220) and 4 or 6) or 0
		local body_h = self.ih - tabs_h - g_top - ch - g_bot
		if body_h < 40 then
			g_top = math.min(g_top, 2)
			g_bot = (ch > 0) and 2 or 0
			body_h = self.ih - tabs_h - g_top - ch - g_bot
		end
		if body_h < 24 then
			g_top = 0
			g_bot = 0
			body_h = math.max(1, self.ih - tabs_h - ch)
		end
		return body_h, g_top, g_bot
	end

	local function makeMobileDesc(w, h)
		local TZL = tryRequireUI("engine.ui.TextzoneList")
		if TZL and type(TZL.new) == "function" then
			local d = TZL.new{ width = w, height = h, scrollbar = true, focus_check = false }
			if type(d) == "table" and type(d.switchItem) == "function" then
				self._mobile_desc_list = true
				return d
			end
		end
		self._mobile_desc_list = false
		return Textzone.new{ width = w, height = h, scrollbar = true, text = "" }
	end

	local est_tabs_h = math.max(36, math.floor(dp_fn(40)))
	local body_h, gap_top, gap_bot = computeBodyBudget(est_tabs_h)
	self._mobile_body_h = body_h
	self._mobile_gap_top = gap_top
	self._mobile_gap_bottom = gap_bot

	local sep_size = (body_h >= 30) and (body_h - 10) or math.max(1, body_h)
	self.vsep = Separator.new{ dir = "horizontal", size = sep_size }
	local vsep_w = (self.vsep and type(self.vsep.w) == "number") and self.vsep.w or 8
	local gap_x = (self.iw < 400) and 2 or 4
	local avail_w = math.max(60, self.iw - vsep_w - gap_x * 2)
	self._mobile_list_w = math.floor(avail_w * 0.58)
	self._mobile_desc_w = math.max(30, avail_w - self._mobile_list_w)
	self._mobile_vsep_x = self._mobile_list_w + gap_x
	self._mobile_desc_x = self._mobile_vsep_x + vsep_w + gap_x
	self.c_desc = makeMobileDesc(self._mobile_desc_w, self._mobile_body_h)

	local tabs = self._all_tabs
	if not tabs then
		local offline = util.isOfflineBuild and util.isOfflineBuild()
		tabs = optionTabs(self, true, offline)
		self._all_tabs = tabs
	end
	self._tabs_overflow_mode = false
	self._tabs_full_switcher = false
	self._mobile_inline_close = false
	self.b_tabs_overflow = nil

	-- Measure realized Tab widths so overflowing tabs never lose touch reachability
	local Tab = tryRequireUI("engine.ui.Tab")
	local tab_widths = {}
	local total_tabs_w = 0
	local max_tab_h = est_tabs_h
	local measured_ok = (Tab and type(Tab.new) == "function") and true or false
	if measured_ok then
		for i = 1, #tabs do
			local ok_t, probe_tab = pcall(Tab.new, { title = tabs[i].title, on_change = function() end })
			if not (ok_t and type(probe_tab) == "table" and type(probe_tab.w) == "number") then
				measured_ok = false
				break
			end
			local tw = probe_tab.w
			local th = (type(probe_tab.h) == "number") and probe_tab.h or est_tabs_h
			tab_widths[i] = tw
			total_tabs_w = total_tabs_w + tw
			if th > max_tab_h then max_tab_h = th end
		end
	end

	local tab_gap = 4
	local function buildTopRow(row_w)
		self._tabs_overflow_mode = false
		self._tabs_full_switcher = false
		self._tabs_overflow_force_w = nil
		self.b_tabs_overflow = nil
		self.c_tabs = nil

		if not measured_ok or total_tabs_w <= row_w or not (Button and type(Button.new) == "function") then
			self.c_tabs = Tabs.new{width=row_w, tabs=tabs, on_change=function(kind) self:switchTo(kind) end}
			return
		end

		self._tabs_overflow_mode = true
		local more_lbl = mtr("More...", "更多...")
		local more_btn = Button.new{
			text = more_lbl,
			height = max_tab_h,
			fct = function() self:openTabOverflowPicker() end,
		}
		-- Lock force_w and regenerate BEFORE computing avail_tabs_w so narrow 50% fonts never expand into c_tabs
		local locked_more_w = math.max(16, math.min(more_btn.w or 32, row_w) - 16)
		more_btn.force_w = locked_more_w
		if more_btn.generate then more_btn:generate() end
		local avail_tabs_w = row_w - (more_btn.w or 0) - tab_gap
		local visible_tabs = {}
		local used_w = 0
		for i = 1, #tabs do
			if used_w + tab_widths[i] <= avail_tabs_w then
				visible_tabs[#visible_tabs + 1] = tabs[i]
				used_w = used_w + tab_widths[i]
			else
				break
			end
		end
		if #visible_tabs >= 1 then
			self._tabs_full_switcher = false
			self._tabs_overflow_force_w = locked_more_w
			self.b_tabs_overflow = more_btn
			self.c_tabs = Tabs.new{width=avail_tabs_w, tabs=visible_tabs, on_change=function(kind) self:switchTo(kind) end}
		else
			self._tabs_full_switcher = true
			self.c_tabs = nil
			local full_inner_w = math.max(16, row_w - 16)
			local full_btn = Button.new{
				text = self:_formatFullTabSwitcherLabel(self.current_tab or tabs[1].kind),
				width = full_inner_w,
				height = max_tab_h,
				fct = function() self:openTabOverflowPicker() end,
			}
			if (full_btn.w or 0) > row_w and full_btn.generate then
				full_btn.force_w = math.max(16, row_w - 16)
				full_btn:generate()
			end
			self._tabs_overflow_force_w = full_btn.force_w or full_inner_w
			self.b_tabs_overflow = full_btn
			self:switchTo(self.current_tab or tabs[1].kind)
		end
	end

	buildTopRow(self.iw)

	local real_tabs_h = math.max(
		(self.c_tabs and type(self.c_tabs.h) == "number") and self.c_tabs.h or 0,
		(self.b_tabs_overflow and type(self.b_tabs_overflow.h) == "number") and self.b_tabs_overflow.h or 0
	)
	if real_tabs_h <= 0 then real_tabs_h = est_tabs_h end

	-- When stacked footer Close would starve the body below 36px (e.g. 320x240 @ 300% TTF),
	-- move Close inline onto the top row beside the tab switcher to reclaim the footer height.
	local eff_close_h = close_h
	if self.b_close and (self.ih - real_tabs_h - close_h) < 36 then
		self._mobile_inline_close = true
		eff_close_h = 0
		local max_close_w = math.max(36, math.floor(self.iw * 0.34))
		if (self.b_close.w or 0) > max_close_w and self.b_close.generate then
			self.b_close.force_w = math.max(16, max_close_w - 16)
			self.b_close:generate()
		end
		local left_top_w = math.max(32, self.iw - (self.b_close.w or 0) - tab_gap)
		buildTopRow(left_top_w)
		-- Ensure switcher never shares the right=0 anchor with inline Close: collapse to single switcher on left=0
		if self.c_tabs and self.b_tabs_overflow then
			self._tabs_full_switcher = true
			self.c_tabs = nil
			local full_inner_w = math.max(16, left_top_w - 16)
			local full_btn = Button.new{
				text = self:_formatFullTabSwitcherLabel(self.current_tab or tabs[1].kind),
				width = full_inner_w,
				height = max_tab_h,
				fct = function() self:openTabOverflowPicker() end,
			}
			if (full_btn.w or 0) > left_top_w and full_btn.generate then
				full_btn.force_w = math.max(16, left_top_w - 16)
				full_btn:generate()
			end
			self._tabs_overflow_force_w = full_btn.force_w or full_inner_w
			self.b_tabs_overflow = full_btn
		end
		real_tabs_h = math.max(
			(self.c_tabs and type(self.c_tabs.h) == "number") and self.c_tabs.h or 0,
			(self.b_tabs_overflow and type(self.b_tabs_overflow.h) == "number") and self.b_tabs_overflow.h or 0,
			(self.b_close and type(self.b_close.h) == "number") and self.b_close.h or 0
		)
	end

	local real_body_h, real_gap_top, real_gap_bot = computeBodyBudget(real_tabs_h, eff_close_h)
	self._mobile_gap_top = real_gap_top
	self._mobile_gap_bottom = real_gap_bot
	if real_body_h ~= self._mobile_body_h or (self._tabs_full_switcher and not self.c_list) then
		self._mobile_body_h = real_body_h
		local r_sep_size = (real_body_h >= 30) and (real_body_h - 10) or math.max(1, real_body_h)
		self.vsep = Separator.new{ dir = "horizontal", size = r_sep_size }
		self.c_desc = makeMobileDesc(self._mobile_desc_w, real_body_h)
		if self.current_tab or self._tabs_full_switcher then
			self:switchTo(self.current_tab or tabs[1].kind)
		end
	end

	if initial_tab then
		for i = 1, #tabs do
			if tabs[i].kind == initial_tab then
				self:selectTab(initial_tab)
				break
			end
		end
	end

	if selected and self.c_list.list and self.c_list.list[selected] then
		self.c_list.sel = selected
		self.c_list.scroll = util.scroll(selected, self.c_list.scroll, self.c_list.max_display)
		self.c_list:onSelect(true)
	end
	local body_top = real_tabs_h + self._mobile_gap_top
	local vsep_top = (self._mobile_body_h >= 30) and (body_top + 5) or body_top
	local uis = {
		{left=0, top=0, ui=self.c_tabs or self.b_tabs_overflow},
		{left=0, top=body_top, ui=self.c_list},
		{left=self._mobile_desc_x, top=body_top, ui=self.c_desc},
		{left=self._mobile_vsep_x, top=vsep_top, ui=self.vsep},
	}
	if self.b_close then
		if self._mobile_inline_close then
			uis[#uis+1] = {right=0, top=0, ui=self.b_close}
		else
			uis[#uis+1] = {right=0, bottom=0, ui=self.b_close}
		end
	end
	if self.c_tabs and self.b_tabs_overflow then
		uis[#uis+1] = {right=0, top=0, ui=self.b_tabs_overflow}
	end
	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI()
	return true
end

function _M:_formatFullTabSwitcherLabel(kind)
	local tabs = self._all_tabs or {}
	local idx, title = 1, ""
	for i = 1, #tabs do
		if tabs[i].kind == kind then
			idx = i
			title = tostring(tabs[i].title or kind):gsub("#[^#]*#", "")
			break
		end
	end
	if title == "" and tabs[1] then
		title = tostring(tabs[1].title or tabs[1].kind):gsub("#[^#]*#", "")
	end
	return mtr("Tab: %s (%d/%d)", "分页：%s (%d/%d)"):format(title, idx, math.max(1, #tabs))
end

function _M:_syncMobileTabSelection(kind)
	if not self.is_mobile then return end
	local in_visible = false
	if self.c_tabs and self.c_tabs.uis and self.c_tabs.tabs then
		for i, ui in ipairs(self.c_tabs.uis) do
			local match = (self.c_tabs.tabs[i] and self.c_tabs.tabs[i].kind == kind)
			if ui and ui.ui then ui.ui.selected = match and true or false end
			if match then in_visible = true end
		end
	end
	if self.b_tabs_overflow then
		local new_txt
		if self._tabs_full_switcher then
			new_txt = self:_formatFullTabSwitcherLabel(kind)
		elseif not in_visible then
			new_txt = "#GOLD#" .. mtr("More...", "更多...") .. "#LAST#"
		else
			new_txt = mtr("More...", "更多...")
		end
		if self.b_tabs_overflow.text ~= new_txt then
			self.b_tabs_overflow.text = new_txt
			if self._tabs_overflow_force_w then
				self.b_tabs_overflow.force_w = self._tabs_overflow_force_w
			end
			if self.b_tabs_overflow.generate then
				self.b_tabs_overflow:generate()
			end
		end
	end
end

function _M:selectTab(kind)
	if not kind then return false end
	if kind == "online" and util and util.isOfflineBuild and util.isOfflineBuild() then
		kind = "ui"
	end
	if kind == "mobile" and not (util and util.isMobileUI and util.isMobileUI()) then
		kind = "ui"
	end
	if self.c_tabs and self.c_tabs.tabs then
		for i = 1, #self.c_tabs.tabs do
			if self.c_tabs.tabs[i].kind == kind then
				if self.c_tabs.select then
					self.c_tabs:select(kind)
				else
					self:switchTo(kind)
				end
				return true
			end
		end
	end
	if type(self['generateList'..kind:capitalize()]) ~= "function" then
		return false
	end
	self:switchTo(kind)
	return true
end

function _M:openTabOverflowPicker()
	local tabs = self._all_tabs
	if not tabs or #tabs == 0 then return nil end
	local items = {}
	for i = 1, #tabs do
		local tdef = tabs[i]
		local label = tostring(tdef.title or tdef.kind):gsub("#[^#]*#", "")
		if tdef.kind == self.current_tab then
			label = "#LIGHT_GREEN#" .. label .. " " .. mtr("(Current)", "（当前）") .. "#WHITE#"
		end
		items[#items + 1] = { name = label, kind = tdef.kind }
	end
	return Dialog:listPopup(
		mtr("Option Tabs", "选项分类"),
		mtr("Select an options tab:", "选择要切换的选项分类："),
		items, 320, 260,
		function(sel)
			if not sel or not sel.kind then return end
			self:selectTab(sel.kind)
		end
	)
end

function _M:select(item)
	if not item then return end
	if self._mobile_desc_list and self.c_desc and self.c_desc.switchItem then
		self.c_desc:switchItem(item, extractZoneText(item))
		return
	end
	if self.uis and self.uis[3] then
		self:replaceUI(self.uis[3].ui, item.zone)
	end
end

function _M:isTome()
	return game.__mod_info.short_name == "tome"
end

-- TreeList normally animates an overflowing selected cell by redrawing it
-- each frame. Rasterize this status row once at its natural width instead.
local function drawImportStatus(list, item)
	local scale = 1
	for i, text in ipairs{item.name:toString(), item.status()} do
		local col = list.columns[i]
		local width = list.font:size(text) + col.frame_sel.b4.w + 2
		scale = math.max(scale, width / math.max(1, col.width))
	end
	if scale == 1 then return list:drawItem(item) end
	local row = setmetatable({columns={}, fh=math.ceil(list.fh * scale)}, {__index=list})
	for i, col in ipairs(list.columns) do
		local w = math.ceil(col.width * scale)
		row.columns[i] = setmetatable({width=w, surface=core.display.newSurface(w, row.fh)}, {__index=col})
	end
	row:drawItem(item)
	for i, cell in ipairs(item.cols) do
		cell._tex_w = cell._tex_w * list.columns[i].width / row.columns[i].width
		cell._tex_h = cell._tex_h * list.fh / row.fh
	end
end

local function updateImport(d, item, original, state, label)
	local name = state == "import" and _t"Import" or state == "rollback" and _t"Rollback" or _t"Preview"
	local status = state == "preview" and _t"Review" or _t"On restart"
	item.name = state and ("#LIGHT_BLUE##{bold}#"..name.."#WHITE##{normal}#"):toTString() or original.name
	item.status = state and function() return status end or original.status
	item.zone.text = label and label:toTString() or original.text
	item.displayx_offset, item.dir, item.autoscroll = nil, nil, nil
	if d.c_list.previtem == item then d.c_list.previtem = nil end
	if state then drawImportStatus(d.c_list, item) else d.c_list:drawItem(item) end
	if d._mobile_desc_list then
		d.c_desc.items[item] = nil
		if d.c_desc.cur_item == item then d.c_desc:switchItem(item, item.zone.text, true) end
	else
		item.zone:generate()
	end
end

function _M:switchTo(kind)
	if kind == "online" and util.isOfflineBuild and util.isOfflineBuild() then
		kind = "ui"
	end
	if kind == "mobile" and not (util and util.isMobileUI and util.isMobileUI()) then
		kind = "ui"
	end
	setOptionsTab(self, kind)
	self['generateList'..kind:capitalize()](self)
	self:triggerHook{"GameOptions:generateList", list=self.list, kind=kind}
	installOptionsList(self, kind)
end
nativeSwitchTo = _M.switchTo

installOptionsList = function(self, kind)
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local list_h = mobile and (self._mobile_body_h or math.max(40, self.ih - ((self.c_tabs and self.c_tabs.h) or 0) - 6)) or (self.ih - 10)
	if mobile and type(self.list) == "table" then
		local desc_h = list_h
		for i = 1, #self.list do
			local z = self.list[i] and self.list[i].zone
			if type(z) == "table" then
				z.h = desc_h
				if z.dest_area then z.dest_area.h = desc_h end
				z.scrollbar = true
				if z.generate then z:generate() end
			end
		end
	end
	if self._mobile_desc_list and self.c_desc and self.c_desc.erase then
		self.c_desc:erase()
		self.c_desc.cur_item = 0
	end

	if mobile then
		local list_w = self._mobile_list_w or math.floor((self.iw - ((self.vsep and self.vsep.w) or 8)) / 2)
		self.c_list = TreeList.new{
			width = list_w,
			height = list_h,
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
	else
		self.c_list = TreeList.new{width=math.floor((self.iw - self.vsep.w)/2), height=list_h, scrollbar=true, columns={
			{width=60, display_prop="name"},
			{width=40, display_prop="status"},
		}, tree=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}
	end
	if kind == "web" then
		-- Only the visible browser tab needs to track changes made with F11
		-- or the quick tools. TreeList caches each row as a texture.
		local display, revision = self.c_list.display, core.browser.webSetting("revision")
		function self.c_list:display(...)
			local current = core.browser.webSetting("revision")
			if current ~= revision then
				revision = current
				for _, item in ipairs(self.list) do self:drawItem(item) end
			end
			return display(self, ...)
		end
	end
	if kind == "mobile" then require("engine.dialogs.SaveImport").watch(self, true, updateImport) end
	if self.uis and self.uis[2] then
		self:replaceUI(self.uis[2].ui, self.c_list)
		if mobile and self.focus_ui == self.uis[2] and self.c_list and self.c_list.setFocus then
			self.c_list:setFocus(true)
		end
	end
end

function _M:generateListWeb()
	self.list = require("mod.dialogs.WebOptions")(self, mtr, openMobileChoicePicker)
end

function _M:generateListUi()
	-- Makes up the list
	local list = {}
	local i = 0

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Select the graphical mode to display the world.\nDefault is 'Modern'.\nWhen you change it, make a new character or it may look strange."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Graphic Mode#WHITE##{normal}#"):toTString(), status=function(item)
		local ts = GraphicMode.tiles_packs[config.settings.tome.gfx.tiles]
		local size = config.settings.tome.gfx.size or "???x???"
		return (ts and ts.name or "???").." <"..size..">"
	end, fct=function(item)
		game:registerDialog(GraphicMode.new())
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Make the movement of creatures and projectiles 'smooth'. When set to 0 movement will be instantaneous.\nThe higher this value the slower the movements will appear.\n\nNote: This does not affect the turn-based idea of the game. You can move again while your character is still moving, and it will correctly update and compute a new animation."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Smooth creatures movement#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.smooth_move)
	end, fct=function(item)
		openBoundedNumeric(_t"Enter movement speed(lower is faster)", _t"From 0 to 60", config.settings.tome.smooth_move, 0, 60, 1, function(qty)
			game:saveSettings("tome.smooth_move", ("tome.smooth_move = %d\n"):format(qty))
			config.settings.tome.smooth_move = qty
			if self:isTome() then engine.Map.smooth_scroll = qty end
			self.c_list:drawItem(item)
		end, nil)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables or disables 'twitch' movement.\nWhen enabled creatures will do small bumps when moving and attacking.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Twitch creatures movement and attack#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.twitch_move and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.twitch_move = not config.settings.tome.twitch_move
		game:saveSettings("tome.twitch_move", ("tome.twitch_move = %s\n"):format(tostring(config.settings.tome.twitch_move)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables smooth fog-of-war.\nDisabling it will make the fog of war look 'blocky' but might gain a slight performance increase.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Smooth fog of war#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.smooth_fov and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.smooth_fov = not config.settings.tome.smooth_fov
		game:saveSettings("tome.smooth_fov", ("tome.smooth_fov = %s\n"):format(tostring(config.settings.tome.smooth_fov)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Select the interface look. Metal is the default one. Simple is basic but takes less screen space.\nYou must restart the game for the change to take effect."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Interface Style#WHITE##{normal}#"):toTString(), status=function(item)
		local theme = tostring(config.settings.tome.ui_theme3):capitalize()
		if self.is_mobile and theme == "Stone" then return mtr("Stone", "石质") end
		return _t(theme)
	end, fct=function(item)
		local uis = {{name=_t"Dark", ui="dark"}, {name=_t"Metal", ui="metal"}, {name=self.is_mobile and mtr("Stone", "石质") or _t"Stone", ui="stone"}, {name=_t"Simple", ui="simple"}}
		self:triggerHook{"GameOptions:UIs", uis=uis}
		Dialog:listPopup(_t"Interface style", _t"Select style", uis, 300, 200, function(sel)
			if not sel or not sel.ui then return end
			game:saveSettings("tome.ui_theme3", ("tome.ui_theme3 = %q\n"):format(sel.ui))
			config.settings.tome.ui_theme3 = sel.ui
			self.c_list:drawItem(item)
		end)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Select the HUD look. 'Minimalist' is the default one.\n#LIGHT_RED#This will take effect on next restart."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#HUD Style#WHITE##{normal}#"):toTString(), status=function(item)
		return _t(tostring(config.settings.tome.uiset_mode):capitalize())
	end, fct=function(item)
		local huds = {{name=_t"Minimalist", ui="Minimalist"}, {name=_t"Classic", ui="Classic"}}
		if (util and util.isMobileUI and util.isMobileUI()) or config.settings.tome.uiset_mode == "Mobile" then
			huds[#huds+1] = {name=_t"Mobile", ui="Mobile"}
		end
		self:triggerHook{"GameOptions:HUDs", huds=huds}
		Dialog:listPopup(_t"HUD style", _t"Select style", huds, 300, 200, function(sel)
			if not sel or not sel.ui then return end
			game:saveSettings("tome.uiset_mode", ("tome.uiset_mode = %q\n"):format(sel.ui))
			config.settings.tome.uiset_mode = sel.ui
			self.c_list:drawItem(item)
		end)
	end,}

	if self:isTome() and game.uiset:checkGameOption("log_lines") then	
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"The number of lines to display in the combat log (for the Classic HUD)."):toTString()}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Log lines#WHITE##{normal}#"):toTString(), status=function(item)
			return tostring(config.settings.tome.log_lines)
		end, fct=function(item)
			openBoundedNumeric(_t"Log lines", _t"From 5 to 50", config.settings.tome.log_lines, 5, 50, 1, function(qty)
				qty = util.bound(qty, 5, 50)
				game:saveSettings("tome.log_lines", ("tome.log_lines = %d\n"):format(qty))
				config.settings.tome.log_lines = qty
				if self:isTome() then
					game.uiset.logdisplay.resizeToLines()
				end
				self.c_list:drawItem(item)
			end, 0)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Draw faint lines to separate each grid, making visual positioning easier to see.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Display map grid lines#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.show_grid_lines and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.show_grid_lines = not config.settings.tome.show_grid_lines
		game:saveSettings("tome.show_grid_lines", ("tome.show_grid_lines = %s\n"):format(tostring(config.settings.tome.show_grid_lines)))
		self.c_list:drawItem(item)
		if self:isTome() then game:createMapGridLines() end
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Select the fonts look. Fantasy is the default one. Basic is simplified and smaller.\nYou must restart the game for the change to take effect."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Font Style#WHITE##{normal}#"):toTString(), status=function(item)
		return _t(tostring(config.settings.tome.fonts.type):capitalize())
	end, fct=function(item)
		local list = FontPackage:list()
		if util.isBrowser and util.isBrowser() then
			for i = #list, 1, -1 do
				if not fs.exists(list[i].default.font) then table.remove(list, i) end
			end
		end
		Dialog:listPopup(_t"Font style", _t"Select font", list, 300, 200, function(sel)
			if not sel or not sel.id then return end
			game:saveSettings("tome.fonts", ("tome.fonts = { type = %q, size = %q }\n"):format(sel.id, config.settings.tome.fonts.size))
			config.settings.tome.fonts.type = sel.id
			self.c_list:drawItem(item)
		end)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Select the fonts size.\nYou must restart the game for the change to take effect."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Font Size#WHITE##{normal}#"):toTString(), status=function(item)
		return _t(tostring(config.settings.tome.fonts.size):capitalize())
	end, fct=function(item)
		Dialog:listPopup(_t"Font size", _t"Select font", {{name=_t"Normal", size="normal"},{name=_t"Small", size="small"},{name=_t"Big", size="big"},}, 300, 200, function(sel)
			if not sel or not sel.size then return end
			game:saveSettings("tome.fonts", ("tome.fonts = { type = %q, size = %q }\n"):format(config.settings.tome.fonts.type, sel.size))
			config.settings.tome.fonts.size = sel.size
			self.c_list:drawItem(item)
		end)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"How many seconds before log and chat lines begin to fade away.\nIf set to 0 the logs will never fade away."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Log fade time#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.log_fade)
	end, fct=function(item)
		openBoundedNumeric(_t"Fade time (in seconds)", _t"From 0 to 20", config.settings.tome.log_fade, 0, 20, 1, function(qty)
			qty = util.bound(qty, 0, 20)
			game:saveSettings("tome.log_fade", ("tome.log_fade = %d\n"):format(qty))
			config.settings.tome.log_fade = qty
			if self:isTome() then
				game.uiset.logdisplay:enableFading(config.settings.tome.log_fade)
				profile.chat:enableFading(config.settings.tome.log_fade)
			end
			self.c_list:drawItem(item)
		end, 0)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"How long will flying text messages be visible on screen.\nThe range is 1 (very short) to 100 (10x slower) than the normal duration, which varies with each individual message."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Duration of flying text#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring((config.settings.tome.flyers_fade_time or 10) )
	end, fct=function(item)
		openBoundedNumeric(_t"Relative duration", _t"From 1 to 100", (config.settings.tome.flyers_fade_time or 10), 1, 100, 1, function(qty)
			qty = util.bound(qty, 1, 100)
			config.settings.tome.flyers_fade_time = qty
			game:saveSettings("tome.flyers_fade_time", ("tome.flyers_fade_time = %d\n"):format(qty))
			self.c_list:drawItem(item)
		end, 1)
	end,}

	if self:isTome() then
		if game.uiset:checkGameOption("icons_temp_effects") then
			local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Uses the icons for status effects instead of text.#WHITE#"):toTString()}
			list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Icons status effects#WHITE##{normal}#"):toTString(), status=function(item)
				return tostring(config.settings.tome.effects_icons and _t"enabled" or _t"disabled")
			end, fct=function(item)
				config.settings.tome.effects_icons = not config.settings.tome.effects_icons
				game:saveSettings("tome.effects_icons", ("tome.effects_icons = %s\n"):format(tostring(config.settings.tome.effects_icons)))
				if self:isTome() then game.player.changed = true end
				self.c_list:drawItem(item)
			end,}
		end

		if game.uiset:checkGameOption("icons_hotkeys") then
			local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Uses the icons hotkeys toolbar or the textual one.#WHITE#"):toTString()}
			list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Icons hotkey toolbar#WHITE##{normal}#"):toTString(), status=function(item)
				return tostring(config.settings.tome.hotkey_icons and _t"enabled" or _t"disabled")
			end, fct=function(item)
				config.settings.tome.hotkey_icons = not config.settings.tome.hotkey_icons
				game:saveSettings("tome.hotkey_icons", ("tome.hotkey_icons = %s\n"):format(tostring(config.settings.tome.hotkey_icons)))
				if self:isTome() then game.player.changed = true game:resizeIconsHotkeysToolbar() end
				self.c_list:drawItem(item)
			end,}
		end

		if game.uiset:checkGameOption("hotkeys_rows") then
			local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Number of rows to show in the icons hotkeys toolbar.#WHITE#"):toTString()}
			list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Icons hotkey toolbar rows#WHITE##{normal}#"):toTString(), status=function(item)
				return tostring(config.settings.tome.hotkey_icons_rows)
			end, fct=function(item)
				openBoundedNumeric(_t"Number of icons rows", _t"From 1 to 4", config.settings.tome.hotkey_icons_rows, 1, 4, 1, function(qty)
					qty = util.bound(qty, 1, 4)
					game:saveSettings("tome.hotkey_icons_rows", ("tome.hotkey_icons_rows = %d\n"):format(qty))
					config.settings.tome.hotkey_icons_rows = qty
					if self:isTome() then game:resizeIconsHotkeysToolbar() end
					self.c_list:drawItem(item)
				end, 1)
			end,}
		end
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"When you activate a hotkey, either by keyboard or click a visual feedback will appear over it in the hotkeys bar.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Visual hotkeys feedback#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.visual_hotkeys and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.visual_hotkeys = not config.settings.tome.visual_hotkeys
		game:saveSettings("tome.visual_hotkeys", ("tome.visual_hotkeys = %s\n"):format(tostring(config.settings.tome.visual_hotkeys)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"When the player or an NPC uses a talent shows a quick popup with the talent's icon and name over its head.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Talents activations map display#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.talents_flyers and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.talents_flyers = not config.settings.tome.talents_flyers
		game:saveSettings("tome.talents_flyers", ("tome.talents_flyers = %s\n"):format(tostring(config.settings.tome.talents_flyers)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Size of the icons in the hotkeys toolbar.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Icons hotkey toolbar icon size#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.hotkey_icons_size)
	end, fct=function(item)
		openBoundedNumeric(_t"Icons size", _t"From 32 to 64", config.settings.tome.hotkey_icons_size, 32, 64, 1, function(qty)
			qty = util.bound(qty, 32, 64)
			game:saveSettings("tome.hotkey_icons_size", ("tome.hotkey_icons_size = %d\n"):format(qty))
			config.settings.tome.hotkey_icons_size = qty
			if self:isTome() then game:resizeIconsHotkeysToolbar() end
			self.c_list:drawItem(item)
		end, 32)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If disabled lore popups will only appear the first time you see the lore on your profile.\nIf enabled it will appear the first time you see it with each character.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Always show lore popup#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.lore_popup and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.lore_popup = not config.settings.tome.lore_popup
		game:saveSettings("tome.lore_popup", ("tome.lore_popup = %s\n"):format(tostring(config.settings.tome.lore_popup)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If disabled items with activations will not be auto-added to your hotkeys, you will need to manually drag them from the inventory screen.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Always add objects to hotkeys#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.auto_hotkey_object and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.auto_hotkey_object = not config.settings.tome.auto_hotkey_object
		game:saveSettings("tome.auto_hotkey_object", ("tome.auto_hotkey_object = %s\n"):format(tostring(config.settings.tome.auto_hotkey_object)))
		self.c_list:drawItem(item)
	end,}

	if self:isTome() then
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t[[Toggles between various tactical information display:
- Combined healthbar and small tactical frame
- Combined healthbar and big tactical frame
- Only healthbar
- No tactical information at all

#{italic}#You can also change this directly ingame by pressing shift+T.#{normal}##WHITE#]]):toString()}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Tactical overlay#WHITE##{normal}#"):toTString(), status=function(item)
			local vs = _t"Combined Small"
			if game.always_target == "old" then
				vs = _t"Combined Big"
			elseif game.always_target == "health" then
				vs = _t"Only Healthbars"
			elseif game.always_target == nil then
				vs = _t"Nothing"
			elseif game.always_target == true then
				vs = _t"Combined Small"
			end
			return vs
		end, fct=function(item)
			Dialog:listPopup(_t"Tactical overlay", _t"Select overlay mode", {
				{name=_t"Combined Small", mode=true},
				{name=_t"Combined Big", mode="old"},
				{name=_t"Only Healthbars", mode="health"},
				{name=_t"Nothing", mode=nil},
			}, 300, 200, function(sel)
				if not sel then return end
				game:setTacticalMode(sel.mode)
				self.c_list:drawItem(item)
			end)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Toggles between a normal or flagpost tactical bars.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Flagpost tactical bars#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.flagpost_tactical and _t"Enabled" or _t"Disabled")
	end, fct=function(item)
		config.settings.tome.flagpost_tactical = not config.settings.tome.flagpost_tactical
		game:saveSettings("tome.flagpost_tactical", ("tome.flagpost_tactical = %s\n"):format(tostring(config.settings.tome.flagpost_tactical)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Toggles between a bottom or side display for tactial healthbars.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Healthbars position#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.small_frame_side and _t"Sides" or _t"Bottom")
	end, fct=function(item)
		config.settings.tome.small_frame_side = not config.settings.tome.small_frame_side
		game:saveSettings("tome.small_frame_side", ("tome.small_frame_side = %s\n"):format(tostring(config.settings.tome.small_frame_side)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If disabled you will not get a fullscreen notification of stun/daze effects. Beware.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Fullscreen stun/daze notification#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.fullscreen_stun and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.fullscreen_stun = not config.settings.tome.fullscreen_stun
		game:saveSettings("tome.fullscreen_stun", ("tome.fullscreen_stun = %s\n"):format(tostring(config.settings.tome.fullscreen_stun)))
		self.c_list:drawItem(item)
		if self:isTome() then if game.player.updateMainShader then game.player:updateMainShader() end end
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If disabled you will not get a fullscreen notification of confusion effects. Beware.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Fullscreen confusion notification#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.fullscreen_confusion and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.fullscreen_confusion = not config.settings.tome.fullscreen_confusion
		game:saveSettings("tome.fullscreen_confusion", ("tome.fullscreen_confusion = %s\n"):format(tostring(config.settings.tome.fullscreen_confusion)))
		self.c_list:drawItem(item)
		if self:isTome() then if game.player.updateMainShader then game.player:updateMainShader() end end
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Toggles advanced weapon statistics display.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Advanced Weapon Statistics#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.advanced_weapon_stats and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.advanced_weapon_stats = not config.settings.tome.advanced_weapon_stats
		game:saveSettings("tome.advanced_weapon_stats", ("tome.advanced_weapon_stats = %s\n"):format(tostring(config.settings.tome.advanced_weapon_stats)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Always display the combat properties of gloves even if you don't know unarmed attack talents.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Always show glove combat properties#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.display_glove_stats and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.display_glove_stats = not config.settings.tome.display_glove_stats
		game:saveSettings("tome.display_glove_stats", ("tome.display_glove_stats = %s\n"):format(tostring(config.settings.tome.display_glove_stats)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Always display combat properties of shields even if you don't know shield attack talents.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Always show shield combat properties#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.display_shield_stats and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.display_shield_stats = not config.settings.tome.display_shield_stats
		game:saveSettings("tome.display_shield_stats", ("tome.display_shield_stats = %s\n"):format(tostring(config.settings.tome.display_shield_stats)))
		self.c_list:drawItem(item)
	end,}

	if not (util and util.isMobileUI and util.isMobileUI()) then
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"When you do a mouse gesture (right click + drag) a color coded trail is displayed.#WHITE#"):toTString()}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Display mouse gesture trails#WHITE##{normal}#"):toTString(), status=function(item)
			return tostring(config.settings.hide_gestures and _t"disabled" or _t"enabled")
		end, fct=function(item)
			config.settings.hide_gestures = not config.settings.hide_gestures
			game:saveSettings("hide_gestures", ("hide_gestures = %s\n"):format(tostring(config.settings.hide_gestures)))
			self.c_list:drawItem(item)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If enabled new quests and quests updates will display a big popup, if not a simple line of text will fly on the screen.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Big Quest Popups#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.quest_popup and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.quest_popup = not config.settings.tome.quest_popup
		game:saveSettings("tome.quest_popup", ("tome.quest_popup = %s\n"):format(tostring(config.settings.tome.quest_popup)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=_t"Enable the WASD movement keys. Can be used to move diagonaly by pressing two directions at once.#WHITE#":toTString()}
	list[#list+1] = { zone=zone, name=_t"#GOLD##{bold}#Enable WASD movement keys#WHITE##{normal}#":toTString(), status=function(item)
		return tostring(config.settings.tome.use_wasd and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.use_wasd = not config.settings.tome.use_wasd
		game:saveSettings("tome.use_wasd", ("tome.use_wasd = %s\n"):format(tostring(config.settings.tome.use_wasd)))
		self.c_list:drawItem(item)
		if self:isTome() then game:setupWASD() end
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Sharpen Visuals, set to 0 to disable.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Sharpen Visuals#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring((config.settings.tome.sharpen_display or 0))
	end, fct=function(item)
		game:registerDialog(GetQuantitySlider.new(_t"Enter Sharpen Power", _t"From 0(disable) to 10", math.floor(config.settings.tome.sharpen_display or 0), 0, 10, 1, function(qty)
			qty = util.bound(qty, 0, 10)
			game:saveSettings("tome.sharpen_display", ("tome.sharpen_display = %f\n"):format(qty))
			config.settings.tome.sharpen_display = qty
			self.c_list:drawItem(item)
			if self:isTome() and game.player then game.player:updateMainShader() end
		end))
	end,}

	self.list = list
end

function _M:generateListGameplay()
	-- Makes up the list
	local list = {}
	local i = 0

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Defines the distance from the screen edge at which scrolling will start. If set high enough the game will always center on the player.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Scroll distance#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.scroll_dist)
	end, fct=function(item)
		openBoundedNumeric(_t"Scroll distance", _t"From 1 to 50", config.settings.tome.scroll_dist, 1, 50, 1, function(qty)
			qty = util.bound(qty, 1, 50)
			game:saveSettings("tome.scroll_dist", ("tome.scroll_dist = %d\n"):format(qty))
			config.settings.tome.scroll_dist = qty
			self.c_list:drawItem(item)
		end, 1)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"If you lose more than this percentage of life in a turn, a warning will display and all key/mouse input will be ignored for 2 seconds to prevent mistakes.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Life Lost Warning#WHITE##{normal}#"):toTString(), status=function(item)
		return (not config.settings.tome.life_lost_warning or config.settings.tome.life_lost_warning == 100) and _t"disabled" or tostring(config.settings.tome.life_lost_warning).."%"
	end, fct=function(item)
		openBoundedNumeric(_t"Life lost percentage (out of max life)", _t"From 1 to 99 (100 to disable)", config.settings.tome.life_lost_warning or 100, 1, 100, 1, function(qty)
			qty = util.bound(qty, 1, 100)
			game:saveSettings("tome.life_lost_warning", ("tome.life_lost_warning = %d\n"):format(qty))
			config.settings.tome.life_lost_warning = qty
			self.c_list:drawItem(item)
		end, 1)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables or disables weather effects in some zones.\nDisabling it can gain some performance. It will not affect previously visited zones.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Weather effects#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.weather_effects and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.weather_effects = not config.settings.tome.weather_effects
		game:saveSettings("tome.weather_effects", ("tome.weather_effects = %s\n"):format(tostring(config.settings.tome.weather_effects)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables or disables day/night light variations effects..#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Day/night light cycle#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.daynight and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.daynight = not config.settings.tome.daynight
		game:saveSettings("tome.daynight", ("tome.daynight = %s\n"):format(tostring(config.settings.tome.daynight)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables easy movement using the mouse by left-clicking on the map.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Use mouse to move#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.mouse_move and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.mouse_move = not config.settings.mouse_move
		game:saveSettings("mouse_move", ("mouse_move = %s\n"):format(tostring(config.settings.mouse_move)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables quick melee targeting.\nTalents that require a melee target will automatically target when pressing a direction key instead of requiring a confirmation.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Quick melee targeting#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.immediate_melee_keys and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.immediate_melee_keys = not config.settings.tome.immediate_melee_keys
		game:saveSettings("tome.immediate_melee_keys", ("tome.immediate_melee_keys = %s\n"):format(tostring(config.settings.tome.immediate_melee_keys)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables quick melee targeting auto attacking.\nTalents that require a melee target will automatically target and confirm if there is only one hostile creature around.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Quick melee targeting auto attack#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.immediate_melee_keys_auto and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.immediate_melee_keys_auto = not config.settings.tome.immediate_melee_keys_auto
		game:saveSettings("tome.immediate_melee_keys_auto", ("tome.immediate_melee_keys_auto = %s\n"):format(tostring(config.settings.tome.immediate_melee_keys_auto)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enables mouse targeting. If disabled mouse movements will not change the target when casting a spell or using a talent.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Mouse targeting#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.disable_mouse_targeting and _t"disabled" or _t"enabled")
	end, fct=function(item)
		config.settings.tome.disable_mouse_targeting = not config.settings.tome.disable_mouse_targeting
		game:saveSettings("tome.disable_mouse_targeting", ("tome.disable_mouse_targeting = %s\n"):format(tostring(config.settings.tome.disable_mouse_targeting)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Auto-validate targets. If you fire an arrow/talent/... it will automatically use the default target without asking\n#LIGHT_RED#This is dangerous. Do not enable unless you know exactly what you are doing.#WHITE#\n\nDefault target is always either one of:\n - The last creature hovered by the mouse\n - The last attacked creature\n - The closest creature"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Auto-accept target#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.auto_accept_target and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.auto_accept_target = not config.settings.auto_accept_target
		game:saveSettings("auto_accept_target", ("auto_accept_target = %s\n"):format(tostring(config.settings.auto_accept_target)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"New games begin with some talent points auto-assigned.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Auto-assign talent points at birth#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.autoassign_talents_on_birth and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.autoassign_talents_on_birth = not config.settings.tome.autoassign_talents_on_birth
		game:saveSettings("tome.autoassign_talents_on_birth", ("tome.autoassign_talents_on_birth = %s\n"):format(tostring(config.settings.tome.autoassign_talents_on_birth)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Always rest to full before auto-exploring.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Rest before auto-explore#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.rest_before_explore and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.rest_before_explore = not config.settings.tome.rest_before_explore
		game:saveSettings("tome.rest_before_explore", ("tome.rest_before_explore = %s\n"):format(tostring(config.settings.tome.rest_before_explore)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"When swapping an item with a tinker attached, swap the tinker to the newly worn item automatically.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Swap tinkers#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.tinker_auto_switch and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.tinker_auto_switch = not config.settings.tome.tinker_auto_switch
		game:saveSettings("tome.tinker_auto_switch", ("tome.tinker_auto_switch = %s\n"):format(tostring(config.settings.tome.tinker_auto_switch)))
		self.c_list:drawItem(item)
	end,}

	self.list = list
end

function _M:generateListOnline()
	-- Makes up the list
	local list = {}
	local i = 0

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Configure the chat filters to select what kind of messages to see.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Chat message filters#WHITE##{normal}#"):toTString(), status=function(item)
		return _t"select to configure"
	end, fct=function(item)
		game:registerDialog(require("engine.dialogs.ChatFilter").new({
			{name=_t"Deaths", kind="death"},
			{name=_t"Object & Creatures links", kind="link"},
		}))
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Configure the chat ignore filter.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Chat ignore list#WHITE##{normal}#"):toTString(), status=function(item)
		return _t"select to configure"
	end, fct=function(item)	game:registerDialog(require("engine.dialogs.ChatIgnores").new()) end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Configure the chat channels to listen to.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Chat channels#WHITE##{normal}#"):toTString(), status=function(item)
		return _t"select to configure"
	end, fct=function(item)	game:registerDialog(require("engine.dialogs.ChatChannels").new()) end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Open links in external browser instead of the embedded one.\nThis does not affect addons browse and installation which always stays ingame."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Open links in external browser#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.open_links_external and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.open_links_external = not config.settings.open_links_external
		game:saveSettings("open_links_external", ("open_links_external = %s\n"):format(tostring(config.settings.open_links_external)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Enable Discord's Rich Presence integration to show your current character on your currently playing profile on Discord (restart the game to apply).\n#ANTIQUE_WHITE#If you do not use Discord this option doesn't do anything in either state."):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Discord's Rich Presence#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(not config.settings.disable_discord and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.disable_discord = not config.settings.disable_discord
		game:saveSettings("disable_discord", ("disable_discord = %s\n"):format(tostring(config.settings.disable_discord)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Keep a copy of your character sheets (not the whole savefile) on the online vault at te4.org.\nFor each character you will be given a link to this online character sheet so that you can brag about your heroic deeds or sad deaths to your friends or the whole community.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Upload characters sheets to the online vault#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.upload_charsheet and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.upload_charsheet = not config.settings.upload_charsheet
		game:saveSettings("tome.upload_charsheet", ("tome.upload_charsheet = %s\n"):format(tostring(config.settings.upload_charsheet)))
		self.c_list:drawItem(item)

	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Allow various events that are pushed by the server when playing online\n#{bold}#All#{normal}#: Allow all server events (bonus zones, random events, ...)\n#{bold}#Technical help only#{normal}#: Allow administrator to help in case of bugs or weirdness and allows website services (data reset, steam achievements push, ...) to work.\n#{bold}#Disabled#{normal}#: Disallow all.\n#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Allow online events#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.allow_online_events == true and _t"all" or (config.settings.allow_online_events == "limited" and _t"technical help only" or _t"disabled"))
	end, fct=function(item)
		if config.settings.allow_online_events == true then config.settings.allow_online_events = "limited"
		elseif config.settings.allow_online_events == "limited" then config.settings.allow_online_events = false
		else config.settings.allow_online_events = true end
		game:saveSettings("allow_online_events", ("allow_online_events = %s\n"):format(config.settings.allow_online_events == "limited" and "'limited'" or tostring(config.settings.allow_online_events)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, scrollbar=true, text=(_t[[Disables all connectivity to the network.
This includes, but is not limited to:
- Player profiles: You will not be able to login, register
- Characters vault: You will not be able to upload any character to the online vault to show your glory
- Item's Vault: You will not be able to access the online item's vault, this includes both storing and retrieving items.
- Ingame chat: The ingame chat requires to connect to the server to talk to other players, this will not be possible.
- Purchaser / Donator benefits: The base game being free, the only way to give donators their bonuses fairly is to check their online profile. This will thus be disabled.
- Easy addons downloading & installation: You will not be able to see ingame the list of available addons, nor to one-click install them. You may still do so manually.
- Version checks: Addons will not be checked for new versions.
- Discord: If you use Discord Rich Presence integration this will also be disabled by this setting.
- Ingame game news: The main menu will stop showing you info about new updates to the game.

Note that this setting only affects the game itself. If you use the game launcher, whose sole purpose is to make sure the game is up to date, it will still do so.
If you do not want that, simply run the game directly: the #{bold}#only#{normal}# use of the launcher is to update the game.

#{bold}##CRIMSON#This is an extremely restrictive setting. It is recommended you only activate it if you have no other choice as it will remove many fun and acclaimed features.
A full exit and restart of the game is neccessary to apply this setting.#{normal}#]]):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Disable all connectivity#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.disable_all_connectivity and _t"yes" or _t"no")
	end, fct=function(item)
		config.settings.disable_all_connectivity = not config.settings.disable_all_connectivity
		game:saveSettings("disable_all_connectivity", ("disable_all_connectivity = %s\n"):format(tostring(config.settings.disable_all_connectivity)))
		self.c_list:drawItem(item)
	end,}

	self.list = list
end

function _M:generateListMisc()
	-- Makes up the list
	local list = {}
	local i = 0

	if not (util.isBrowser and util.isBrowser()) then
		local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Saves in the background, allowing you to continue playing.\n#LIGHT_RED#Disabling it is not recommended.#WHITE#"):toTString()}
		list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Save in the background#WHITE##{normal}#"):toTString(), status=function(item)
			return tostring(config.settings.background_saves and _t"enabled" or _t"disabled")
		end, fct=function(item)
			config.settings.background_saves = not config.settings.background_saves
			game:saveSettings("background_saves", ("background_saves = %s\n"):format(tostring(config.settings.background_saves)))
			self.c_list:drawItem(item)
		end,}
	end

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Forces the game to save each level instead of each zone.\nThis makes it save more often but the game will use less memory when deep in a dungeon.\n\n#LIGHT_RED#Changing this option will not affect already visited zones.\n*THIS DOES NOT MAKE A FULL SAVE EACH LEVEL*.\n#LIGHT_RED#Disabling it is not recommended#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Zone save per level#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.save_zone_levels and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.save_zone_levels = not config.settings.tome.save_zone_levels
		game:saveSettings("tome.save_zone_levels", ("tome.save_zone_levels = %s\n"):format(tostring(config.settings.tome.save_zone_levels)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Disallow boot images that could be found 'offensive'.#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Censor boot#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.censor_boot and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.censor_boot = not config.settings.censor_boot
		game:saveSettings("censor_boot", ("censor_boot = %s\n"):format(tostring(config.settings.censor_boot)))
		self.c_list:drawItem(item)
	end,}

	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Replace headwear images by cloak hoods if a cloak is worn#WHITE#"):toTString()}
	list[#list+1] = { zone=zone, name=(_t"#GOLD##{bold}#Show cloak hoods#WHITE##{normal}#"):toTString(), status=function(item)
		return tostring(config.settings.tome.show_cloak_hoods and _t"enabled" or _t"disabled")
	end, fct=function(item)
		config.settings.tome.show_cloak_hoods = not config.settings.tome.show_cloak_hoods
		game:saveSettings("tome.show_cloak_hoods", ("tome.show_cloak_hoods = %s\n"):format(tostring(config.settings.tome.show_cloak_hoods)))
		self.c_list:drawItem(item)
		if self:isTome() and game.level then
			for uid, e in pairs(game.level.entities) do
				if e.updateModdableTile then e:updateModdableTile() end
			end
		end
	end,}

	self.list = list
end

local HUD_SCALE_STEPS = { 0.88, 1.0, 1.12 }
local LONG_PRESS_STEPS = { 300, 380, 500 }
local LIST_DENSITY_STEPS = { "compact", "standard", "comfortable" }
local SCREEN_ZOOM_STEPS = { "auto", 1.20, 1.30, 1.40, 1.50, 1.60, 1.80, 2.00 }

local function effectiveDpadVisible()
	if game and game.uiset and game.uiset.dpad_visible ~= nil then
		return game.uiset.dpad_visible == true
	end
	if config.settings.mobile_dpad_visible ~= nil then
		return config.settings.mobile_dpad_visible == true
	end
	return not isTabletDefault()
end

local function effectiveShowMinimap()
	if game and game.uiset and game.uiset.no_minimap ~= nil then
		return game.uiset.no_minimap ~= true
	end
	if config.settings.mobile_show_minimap ~= nil then
		return config.settings.mobile_show_minimap == true
	end
	return isTabletDefault()
end

local function getPendingScreenZoom()
	if config._pending_screen_zoom_user_set ~= nil then
		return config._pending_screen_zoom_user_set == true, config._pending_screen_zoom
	end
	return config.settings.screen_zoom_user_set == true, config.settings.screen_zoom
end

local function setPendingScreenZoom(user_set, zoom)
	config._pending_screen_zoom_user_set = user_set and true or false
	config._pending_screen_zoom = user_set and zoom or nil
	if game and game.saveSettings then
		if user_set then
			game:saveSettings("screen_zoom", ("screen_zoom = %f\nscreen_zoom_user_set = true\n"):format(zoom))
		else
			-- Omit screen_zoom completely so next startup recomputes auto zoom without leaving a stale value
			-- (and keeps default screen_zoom = 1 from engine/init.lua if loaded on non-mobile).
			game:saveSettings("screen_zoom", "screen_zoom_user_set = false\n")
		end
	end
end

local function layoutModeLabel(mode)
	if mode == "floating" then
		return mtr("Floating", "悬浮全屏")
	end
	return mtr("Sidebar", "侧边栏")
end

-- N4: Build dp(val) at a target screen_zoom matching engine/utils.lua:3341-3349
local function makeDpForZoom(target_zoom, display_scale)
	local dscale = (type(display_scale) == "number" and display_scale > 0 and display_scale == display_scale) and display_scale
		or ((util and type(util.getDisplayScale) == "function" and util.getDisplayScale()) or 1.0)
	local z = (type(target_zoom) == "number" and target_zoom > 0 and target_zoom == target_zoom) and target_zoom or 1.0
	local ratio = dscale / z
	return function(val)
		if not val or val == 0 then return 0 end
		return math.max(1, math.floor(val * ratio + 0.5))
	end
end

local function predictLayoutMode(safe_w, safe_h, target_zoom, display_scale)
	local ok_m, Mobile = pcall(require, "mod.class.uiset.Mobile")
	if ok_m and Mobile and type(Mobile.computeLayout) == "function" then
		local opts = {
			hud_layout = config.settings.mobile_hud_layout,
			hud_scale = config.settings.mobile_hud_scale,
		}
		if type(target_zoom) == "number" and target_zoom > 0 then
			opts.dp = makeDpForZoom(target_zoom, display_scale)
		end
		local ok_l, L = pcall(Mobile.computeLayout, { x = 0, y = 0, w = safe_w, h = safe_h }, opts)
		if ok_l and type(L) == "table" and L.layout_mode then
			return L.layout_mode
		end
	end
	if config.settings.mobile_hud_layout == "floating" then
		return "floating"
	end
	if type(safe_w) == "number" and type(safe_h) == "number" and safe_h > 0 then
		return (safe_w / safe_h >= 1.75) and "sidebar" or "floating"
	end
	return "floating"
end

function _M.formatScreenZoomDescription()
	local base = mtr(
		"Adjust overall UI interface scale (Auto / 1.20 - 2.00). #LIGHT_RED#Requires a restart to take effect.#WHITE#",
		"调整整体 UI 界面缩放比例（自动 / 1.20 - 2.00）。#LIGHT_RED#重启生效。#WHITE#"
	)
	local lw, lh, rw, rh
	if type(core) == "table" and type(core.display) == "table" and type(core.display.size) == "function" then
		local ok, a, b, _, _, e, f = pcall(core.display.size)
		if ok then lw, lh, rw, rh = a, b, e, f end
	end
	lw = (type(lw) == "number" and lw > 0) and lw or (game and game.w) or 0
	lh = (type(lh) == "number" and lh > 0) and lh or (game and game.h) or 0
	if lw <= 0 or lh <= 0 then return base end

	local cur_z = tonumber(config.settings.screen_zoom)
	if not cur_z or cur_z <= 0 or cur_z ~= cur_z then cur_z = 1.0 end
	local pw = (type(rw) == "number" and rw > 0) and math.floor(rw + 0.5) or math.floor(lw * cur_z + 0.5)
	local ph = (type(rh) == "number" and rh > 0) and math.floor(rh + 0.5) or math.floor(lh * cur_z + 0.5)
	local cur_lw = math.floor(lw + 0.5)
	local cur_lh = math.floor(lh + 0.5)
	local dscale = (util and type(util.getDisplayScale) == "function" and util.getDisplayScale()) or 1.0

	local safe_lw, safe_lh = cur_lw, cur_lh
	if util and type(util.getHudSafeArea) == "function" then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			safe_lw, safe_lh = safe.w, safe.h
		end
	elseif type(core) == "table" and type(core.display) == "table" and type(core.display.getSafeArea) == "function" then
		local ok, _, _, sw, sh = pcall(core.display.getSafeArea)
		if ok and type(sw) == "number" and sw > 0 and type(sh) == "number" and sh > 0 then
			safe_lw, safe_lh = sw, sh
		end
	end
	local safe_pw = math.max(1, math.min(pw, math.floor(safe_lw * cur_z + 0.5)))
	local safe_ph = math.max(1, math.min(ph, math.floor(safe_lh * cur_z + 0.5)))

	local cur_layout = (game and game.uiset and game.uiset.layout and game.uiset.layout.layout_mode)
		or predictLayoutMode(safe_lw, safe_lh, cur_z, dscale)

	local user_set, pending_z = getPendingScreenZoom()
	local next_z
	if user_set and tonumber(pending_z) and tonumber(pending_z) > 0 then
		next_z = tonumber(pending_z)
	else
		if util and type(util.computeMobileZoom) == "function" then
			next_z = util.computeMobileZoom(pw, ph, safe_pw, safe_ph, dscale)
		else
			next_z = cur_z
		end
	end
	local next_lw = math.max(1, math.floor(pw / next_z + 0.5))
	local next_lh = math.max(1, math.floor(ph / next_z + 0.5))
	local next_safe_w = math.max(1, math.floor(safe_pw / next_z + 0.5))
	local next_safe_h = math.max(1, math.floor(safe_ph / next_z + 0.5))
	local next_layout = predictLayoutMode(next_safe_w, next_safe_h, next_z, dscale)

	local cur_line = mtr(
		"\n\n#AQUAMARINE#Current Canvas: #WHITE#%d×%d → %d×%d (Scale %.2f, Layout: %s)",
		"\n\n#AQUAMARINE#当前画布：#WHITE#%d×%d → %d×%d（缩放 %.2f，布局：%s）"
	):format(pw, ph, cur_lw, cur_lh, cur_z, layoutModeLabel(cur_layout))

	local next_tag = user_set and ("%.2f"):format(next_z) or (mtr("Auto %.2f", "自动 %.2f"):format(next_z))
	local next_line = mtr(
		"\n#GOLD#After Restart: #WHITE#%s → %d×%d (Expected: %s)",
		"\n#GOLD#重启后生效：#WHITE#%s → %d×%d（预计布局：%s）"
	):format(next_tag, next_lw, next_lh, layoutModeLabel(next_layout))

	return base .. cur_line .. next_line
end

function _M:generateListMobile()
	local list = {}
	local zra_item, hotbar_layout_item
	local function refreshMobileLayout()
		if game and game.uiset and type(game.uiset.applyMobileLayout) == "function" then
			local previous = game.uiset.effective_zra_anchor
			game.uiset:applyMobileLayout(true)
			if zra_item and previous ~= game.uiset.effective_zra_anchor and self.c_list and self.c_list.drawItem then
				self.c_list:drawItem(zra_item)
			end
		end
		if hotbar_layout_item and self.c_list and self.c_list.drawItem then
			self.c_list:drawItem(hotbar_layout_item)
		end
	end
	local function refreshScreenZoomDesc()
		for i = 1, #list do
			local it = list[i]
			if it and it.id == "screen_zoom" and it.zone then
				it.zone.text = _M.formatScreenZoomDescription():toTString()
				if it.zone.generate then pcall(it.zone.generate, it.zone) end
				if self._mobile_desc_list and self.c_desc then
					if type(self.c_desc.items) == "table" then
						self.c_desc.items[it] = nil
					end
					if self.c_desc.switchItem and self.c_desc.cur_item == it then
						self.c_desc:switchItem(it, extractZoneText(it), true)
					end
				end
				break
			end
		end
	end

	-- 1. HUD scale
	local zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Scale mobile HUD controls (hotbar slots, D-pad, system buttons, and minimap). Takes effect immediately.",
		"调整移动端 HUD 控件大小（技能格、方向键、系统按钮与小地图）。切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_hud_scale", zone=zone, name=("#GOLD##{bold}#"..mtr("HUD Scale", "HUD 缩放").."#WHITE##{normal}#"):toTString(), status=function()
		local v = tonumber(config.settings.mobile_hud_scale) or 1.0
		if math.abs(v - 0.88) < 0.01 then return mtr("Compact (0.88)", "紧凑 (0.88)") end
		if math.abs(v - 1.12) < 0.01 then return mtr("Large (1.12)", "偏大 (1.12)") end
		return mtr("Standard (1.0)", "标准 (1.0)")
	end, fct=function(item)
		local cur = tonumber(config.settings.mobile_hud_scale) or 1.0
		local idx = 2
		for i = 1, #HUD_SCALE_STEPS do
			if math.abs(cur - HUD_SCALE_STEPS[i]) < 0.01 then idx = i break end
		end
		config.settings.mobile_hud_scale = HUD_SCALE_STEPS[(idx % #HUD_SCALE_STEPS) + 1]
		saveMobileSettings()
		refreshMobileLayout()
		refreshScreenZoomDesc()
		self.c_list:drawItem(item)
	end}

	-- 2. Show D-pad
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Show or hide the bottom-left 3x3 directional pad (defaults to on for phones, off for tablets). Takes effect immediately.",
		"显示或隐藏左下角 3x3 方向键（手机默认开启，平板默认关闭）。切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_dpad_visible", zone=zone, name=("#GOLD##{bold}#"..mtr("Show D-Pad", "显示方向键").."#WHITE##{normal}#"):toTString(), status=function()
		return effectiveDpadVisible() and mtr("enabled", "开启") or mtr("disabled", "关闭")
	end, fct=function(item)
		local v = not effectiveDpadVisible()
		config.settings.mobile_dpad_visible = v
		saveMobileSettings()
		if game and game.uiset then
			game.uiset.dpad_visible = v
		end
		refreshMobileLayout()
		self.c_list:drawItem(item)
	end}

	-- 2a. Persistent Minimap
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Show or hide the persistent top-right minimap (off by default on phones, on for tablets). Takes effect immediately.",
		"显示或隐藏右上角常驻小地图（手机默认关闭，平板默认开启）。切换后立即生效。"
	):toTString()}
	local minimap_item = { id="mobile_show_minimap", zone=zone, name=("#GOLD##{bold}#"..mtr("Persistent Minimap", "常驻小地图").."#WHITE##{normal}#"):toTString(), status=function()
		return effectiveShowMinimap() and mtr("enabled", "开启") or mtr("disabled", "关闭")
	end, fct=function(item)
		local v = not effectiveShowMinimap()
		config.settings.mobile_show_minimap = v
		saveMobileSettings()
		if game and game.uiset then
			game.uiset.no_minimap = not v
		end
		refreshMobileLayout()
		self.c_list:drawItem(item)
	end}
	list[#list+1] = minimap_item

	-- 2a2. Hotbar Grid Size (Batch 78)
	local function formatHotbarLayoutLabel(key)
		local is_sb = false
		if game and game.uiset and game.uiset.layout and game.uiset.layout.is_sidebar ~= nil then
			is_sb = (game.uiset.layout.is_sidebar == true)
		elseif config.settings.mobile_hud_layout == "sidebar" then
			is_sb = true
		end
		if key == "large" then
			return is_sb and mtr("Large 4x4 (16)", "大格数 4x4 (16)") or mtr("Large 2x8 (16)", "大格数 2x8 (16)")
		elseif key == "xlarge" then
			return is_sb and mtr("XL 4x5 (20)", "超大 4x5 (20)") or mtr("XL 3x6 (18)", "超大 3x6 (18)")
		elseif key == "max" then
			return is_sb and mtr("Grid 24 (4x6)", "24 格 (4x6)") or mtr("Grid 24 (3x8)", "24 格 (3x8)")
		elseif key == "compact" then
			return is_sb and mtr("Compact 30 (5x6)", "紧凑 30 (5x6)") or mtr("Compact 30 (3x10)", "紧凑 30 (3x10)")
		elseif key == "dense" then
			return is_sb and mtr("Dense 36 (6x6)", "密集 36 (6x6)") or mtr("Dense 36 (3x12)", "密集 36 (3x12)")
		end
		return is_sb and mtr("Standard 3x4 (12)", "标准 3x4 (12)") or mtr("Standard 2x6 (12)", "标准 2x6 (12)")
	end
	local function formatHotbarLayoutStatus()
		local key = HOTBAR_LAYOUT_STEPS[hotbarLayoutIndex(config.settings.mobile_hotbar_layout)]
		if key ~= "compact" and key ~= "dense" then return formatHotbarLayoutLabel(key) end
		local count = key == "compact" and 30 or 36
		local layout = game and game.uiset and game.uiset.layout
		local hk = layout and layout.hotkeys
		-- Avoid reporting an old layout while the HUD is being rebuilt.
		if hk and hk.preset == key and hk.cols and hk.rows then
			local visible = hk.cols * hk.rows
			if visible > 0 and visible < count then return ("%d→%d"):format(count, visible) end
		end
		return key == "compact" and mtr("Compact 30", "紧凑 30") or mtr("Dense 36", "密集 36")
	end
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose how many skills to show at once. Compact (30) and Dense (36) use smaller icons and touch targets. If space is limited, fewer slots fit (target → visible). Total slots stay the same.",
		"选择同屏显示的技能格数。紧凑（30 格）和密集（36 格）的图标和触控区域更小。空间不足时自动退档（目标格数→实际格数），总槽位不变。"
	):toTString()}
	hotbar_layout_item = { id="mobile_hotbar_layout", zone=zone, name=("#GOLD##{bold}#"..mtr("Hotbar Grid Size", "快捷栏格数").."#WHITE##{normal}#"):toTString(), status=formatHotbarLayoutStatus, fct=function(item, sel, button)
		local function applyHotbarLayout(val)
			config.settings.mobile_hotbar_layout = val
			saveMobileSettings()
			refreshMobileLayout()
			if game and game.uiset and type(game.uiset.resizeIconsHotkeysToolbar) == "function" then
				game.uiset:resizeIconsHotkeysToolbar()
			end
		end
		local idx = hotbarLayoutIndex(config.settings.mobile_hotbar_layout)
		local cur = HOTBAR_LAYOUT_STEPS[idx]
		if self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
			local choices = {}
			for i = 1, #HOTBAR_LAYOUT_STEPS do
				local k = HOTBAR_LAYOUT_STEPS[i]
				choices[#choices + 1] = { value = k, label = formatHotbarLayoutLabel(k) }
			end
			openMobileChoicePicker(
				mtr("Hotbar Grid Size", "快捷栏格数"),
				mtr("Select hotbar grid size", "选择快捷栏格数"),
				choices,
				cur,
				applyHotbarLayout
			)
			return
		end
		applyHotbarLayout(HOTBAR_LAYOUT_STEPS[(idx % #HOTBAR_LAYOUT_STEPS) + 1])
	end}
	list[#list+1] = hotbar_layout_item

	-- 2a3. Max Hotkey Pages (Batch 78)
	local HOTKEY_PAGE_STEPS = { 7, 8, 10 }
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose total hotkey pages on mobile: 7 pages (84 slots, default), 8 pages (96 slots), or 10 pages (120 slots). Fully compatible with desktop saves; reducing pages never deletes bindings in higher slots.",
		"选择移动端快捷栏总页数：7 页（84 格，默认）、8 页（96 格）或 10 页（120 格）。与桌面版存档完全兼容，调小页数不会删除高位槽位已绑定的技能。"
	):toTString()}
	list[#list+1] = { id="mobile_hotkey_pages", zone=zone, name=("#GOLD##{bold}#"..mtr("Hotkey Pages", "快捷栏总页数").."#WHITE##{normal}#"):toTString(), status=function()
		local raw = tonumber(config.settings.mobile_hotkey_pages)
		local p = (raw == 8 or raw == 10) and raw or 7
		if p == 7 then return mtr("7 (84, Default)", "7 页（84 格，默认）") end
		return mtr("%d (%d)", "%d 页（%d 格）"):format(p, p * 12)
	end, fct=function(item)
		local cur = tonumber(config.settings.mobile_hotkey_pages) or 7
		local idx = 1
		for i = 1, #HOTKEY_PAGE_STEPS do
			if cur == HOTKEY_PAGE_STEPS[i] then idx = i break end
		end
		config.settings.mobile_hotkey_pages = HOTKEY_PAGE_STEPS[(idx % #HOTKEY_PAGE_STEPS) + 1]
		saveMobileSettings()
		if game and game.uiset and type(game.uiset.applyMobileHotkeyPages) == "function" and game.player then
			game.uiset.applyMobileHotkeyPages(game.player, game.uiset)
		end
		refreshMobileLayout()
		self.c_list:drawItem(item)
	end}

	local repeat_item
	-- 2b. Move control (D-Pad vs Virtual 8-way Joystick)
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose between the 3x3 directional pad and a virtual 8-way joystick in the bottom-left movement area. Takes effect immediately.",
		"选择左下角移动区使用九宫格方向键还是虚拟 8 向摇杆（支持死区轻点原地等待与按住连步）。切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_move_control", zone=zone, name=("#GOLD##{bold}#"..mtr("Move Control", "移动方式").."#WHITE##{normal}#"):toTString(), status=function()
		if config.settings.mobile_move_control == "joystick" then
			return mtr("Virtual Joystick", "虚拟摇杆")
		end
		return mtr("D-Pad (Default)", "方向键（默认）")
	end, fct=function(item)
		config.settings.mobile_move_control = (config.settings.mobile_move_control == "joystick") and "dpad" or "joystick"
		saveMobileSettings()
		if game and game.uiset and game.uiset.resetJoystickState then
			game.uiset:resetJoystickState()
		end
		refreshMobileLayout()
		-- Keep the selection and scroll position when showing or hiding the speed row.
		for i, entry in ipairs(list) do
			if entry == item then
				local joystick = config.settings.mobile_move_control == "joystick"
				if joystick and list[i + 1] ~= repeat_item then
					table.insert(list, i + 1, repeat_item)
				elseif not joystick and list[i + 1] == repeat_item then
					table.remove(list, i + 1)
				end
				break
			end
		end
		if self.c_list.setList then self.c_list:setList(list) else self.c_list:drawItem(item) end
	end}

	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, scrollbar=true, text=mtr(
		"Choose how quickly the virtual joystick repeats steps when held. The first repeat still waits 260 ms. Faster speeds can make it easier to overshoot.",
		"设置按住虚拟摇杆时的连步速度。首次连步仍需等待 260 毫秒。速度越快，越容易多走一步。"
	):toTString()}
	repeat_item = { id="mobile_joystick_repeat_ms", zone=zone, name=("#GOLD##{bold}#"..mtr("Joystick Repeat Speed", "摇杆连步速度").."#WHITE##{normal}#"):toTString(), status=function()
		local ms = joystickRepeatMs()
		if ms == 110 then return mtr("Fast (110 ms)", "快速（110 毫秒）") end
		if ms == 95 then return mtr("Turbo (95 ms)", "极速（95 毫秒）") end
		return mtr("Normal (145 ms)", "标准（145 毫秒）")
	end, fct=function(item)
		local ms = joystickRepeatMs()
		config.settings.mobile_joystick_repeat_ms = ms == 145 and 110 or ms == 110 and 95 or 145
		saveMobileSettings()
		self.c_list:drawItem(item)
	end}

	if config.settings.mobile_move_control == "joystick" then list[#list+1] = repeat_item end

	-- 2c. Autofight low-HP stop guard (DCSS-style [攻] button)
	local AUTOFIGHT_HP_STEPS = { 60, 75, 0, 40, 50 }
	local AUTOFIGHT_HP_PICKER_ORDER = { 0, 40, 50, 60, 75 }
	local function formatAutofightHpLabel(v)
		if v == 0 then return mtr("Off", "关闭") end
		if v == 60 then return mtr("60% (Default)", "60%（默认）") end
		return ("%d%%"):format(v)
	end
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"When HP is at or below this percentage, pause the [Atk] auto-approach/auto-attack button and show a warning (does not affect manual controls or healing; complements the built-in single-turn damage warning).",
		"当生命值 ≤ 该百分比时，暂停 [攻] 自动近身/攻击并提示（不影响手动操作与回血），与原版单回合掉血警告互补。"
	):toTString()}
	list[#list+1] = { id="mobile_autofight_hp", zone=zone, name=("#GOLD##{bold}#"..mtr("Autofight Low-HP Stop", "自动战斗低血保护").."#WHITE##{normal}#"):toTString(), status=function()
		local raw = tonumber(config.settings.mobile_autofight_hp)
		local v = (raw == 0 or raw == 40 or raw == 50 or raw == 60 or raw == 75) and raw or 60
		return formatAutofightHpLabel(v)
	end, fct=function(item, sel, button)
		local function applyAutofightHp(val)
			config.settings.mobile_autofight_hp = val
			saveMobileSettings()
			if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
		end
		local raw = tonumber(config.settings.mobile_autofight_hp)
		local cur = (raw == 0 or raw == 40 or raw == 50 or raw == 60 or raw == 75) and raw or 60
		if self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
			local choices = {}
			for i = 1, #AUTOFIGHT_HP_PICKER_ORDER do
				local v = AUTOFIGHT_HP_PICKER_ORDER[i]
				choices[#choices + 1] = { value = v, label = formatAutofightHpLabel(v) }
			end
			openMobileChoicePicker(
				mtr("Autofight Low-HP Stop", "自动战斗低血保护"),
				mtr("Select low-HP threshold", "选择低血量暂停阈值"),
				choices,
				cur,
				applyAutofightHp
			)
			return
		end
		local idx = 1
		for i = 1, #AUTOFIGHT_HP_STEPS do
			if cur == AUTOFIGHT_HP_STEPS[i] then idx = i break end
		end
		applyAutofightHp(AUTOFIGHT_HP_STEPS[(idx % #AUTOFIGHT_HP_STEPS) + 1])
	end}

	-- 3. Long-press delay
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Hold duration before triggering long-press actions (tile inspect card, hotkey slot binding). Takes effect immediately.",
		"触发长按操作（查看卡片、技能槽绑定菜单）所需的按住时长。切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_long_press_ms", zone=zone, name=("#GOLD##{bold}#"..mtr("Long-Press Duration", "长按触发时长").."#WHITE##{normal}#"):toTString(), status=function()
		local v = tonumber(config.settings.mobile_long_press_ms) or 380
		return ("%d ms"):format(math.floor(v + 0.5))
	end, fct=function(item)
		local cur = tonumber(config.settings.mobile_long_press_ms) or 380
		local idx = 2
		for i = 1, #LONG_PRESS_STEPS do
			if math.abs(cur - LONG_PRESS_STEPS[i]) < 1 then idx = i break end
		end
		local nv = LONG_PRESS_STEPS[(idx % #LONG_PRESS_STEPS) + 1]
		config.settings.mobile_long_press_ms = nv
		saveMobileSettings()
		local ok, tm = pcall(require, "engine.TouchManager")
		if ok and type(tm) == "table" then tm.long_press_ms = nv end
		self.c_list:drawItem(item)
	end}

	-- 4. Edge margin mode
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose whether HUD edges avoid only the display cutout (wider layout) or the full system safe area. Takes effect immediately.",
		"选择 HUD 边距仅避让屏幕打孔（视野更宽），还是避让完整系统安全区。切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_edge_mode", zone=zone, name=("#GOLD##{bold}#"..mtr("Edge Margin Mode", "贴边边距模式").."#WHITE##{normal}#"):toTString(), status=function()
		if config.settings.mobile_edge_mode == "safe" then
			return mtr("Standard safe area", "标准安全区")
		end
		return mtr("Edge (cutout only)", "贴边（仅避打孔）")
	end, fct=function(item)
		config.settings.mobile_edge_mode = (config.settings.mobile_edge_mode == "safe") and "cutout" or "safe"
		saveMobileSettings()
		refreshMobileLayout()
		refreshScreenZoomDesc()
		self.c_list:drawItem(item)
	end}

	-- 4b. HUD layout mode (Auto / Sidebar / Floating)
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose HUD layout mode. Auto (Default): uses Sidebar on wide screens (>= 16:9, including wide phones and 16:9 tablets) and Floating on 16:10 / 7:5 / 4:3 tablets and compact screens. Sidebar: fixed left/right side rails with a clean center map viewport (supports 16:10 / 3:2 tablets too). Floating: full-screen map with floating HUD panels.",
		"选择 HUD 布局模式。自动（默认）：宽屏设备（≥ 16:9，含宽屏手机与 16:9 平板）使用侧边栏，16:10 / 7:5 / 4:3 平板与紧凑屏幕使用悬浮全屏。侧边栏：左右固定侧边栏 + 中间独立地图视口（也支持 16:10 / 3:2 平板）。悬浮全屏：全屏地图搭配悬浮控件。"
	):toTString()}
	list[#list+1] = { id="mobile_hud_layout", zone=zone, name=("#GOLD##{bold}#"..mtr("HUD Layout", "HUD 布局").."#WHITE##{normal}#"):toTString(), status=function()
		local m = config.settings.mobile_hud_layout
		if m == "floating" then
			return mtr("Floating", "悬浮全屏")
		elseif m == "sidebar" then
			return mtr("Sidebar", "侧边栏")
		end
		return mtr("Auto (Default)", "自动（默认）")
	end, fct=function(item)
		local cur = config.settings.mobile_hud_layout
		if cur == "sidebar" then
			config.settings.mobile_hud_layout = "floating"
		elseif cur == "floating" then
			config.settings.mobile_hud_layout = "auto"
		else
			config.settings.mobile_hud_layout = "sidebar"
		end
		saveMobileSettings()
		if config.settings.mobile_show_minimap == nil and game and game.uiset then
			game.uiset.no_minimap = nil
		end
		refreshMobileLayout()
		if config.settings.mobile_show_minimap == nil and game and game.uiset and game.uiset.layout then
			game.uiset.no_minimap = (game.uiset.layout.no_minimap == true)
		end
		if config.settings.mobile_show_minimap == nil and minimap_item and self.c_list and self.c_list.drawItem then
			self.c_list:drawItem(minimap_item)
		end
		refreshScreenZoomDesc()
		self.c_list:drawItem(item)
	end}

	local corners = {
		auto = mtr("Auto", "自动"),
		top_left = mtr("Top-Left", "左上"), top_right = mtr("Top-Right", "右上"),
		bottom_left = mtr("Bottom-Left", "左下"), bottom_right = mtr("Bottom-Right", "右下"),
	}
	local function addHudChoice(id, title, description, values, labels)
		local function currentIndex()
			for i, value in ipairs(values) do
				if config.settings[id] == value then return i end
			end
			return 1
		end
		list[#list+1] = {
			id = id, name = ("#GOLD##{bold}#"..title.."#WHITE##{normal}#"):toTString(),
			zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=description:toTString()},
			status = function()
				local value = values[currentIndex()]
				local active = game.uiset and game.uiset.effective_zra_anchor
				if id == "mobile_hud_zra_anchor" and value ~= "auto" and active ~= value and corners[active] then
					return mtr("%s (active: %s)", "%s (当前回退: %s)"):format(labels[value], corners[active])
				end
				return labels[value]
			end,
			fct = function(item, sel, button)
				local function apply(value)
					config.settings[id] = value
					saveMobileSettings()
					refreshMobileLayout()
					self.c_list:drawItem(item)
				end
				local index = currentIndex()
				if #values > 3 and self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
					local choices = {}
					for i, value in ipairs(values) do choices[i] = {value=value, label=labels[value]} end
					openMobileChoicePicker(title, description, choices, values[index], apply)
				else
					apply(values[index % #values + 1])
				end
			end,
		}
	end
	addHudChoice("mobile_hud_handedness", mtr("HUD Handedness", "HUD 惯用手"),
		mtr("Choose the hand you use for skills. Movement controls go on the opposite side.", "选择操作技能的惯用手，移动控件会放在另一侧。"),
		{"right", "left"}, {right=mtr("Right", "右手"), left=mtr("Left", "左手")})
	addHudChoice("mobile_hud_zra_anchor", mtr("Z / R / ATK Position", "探索 / 休息 / 攻击位置"),
		mtr("Choose a screen corner for explore, rest and attack. Auto applies when space is limited.", "选择自动探索、休息和攻击按钮所在的屏幕角落。空间不足时自动调整。"),
		{"auto", "top_left", "bottom_left", "top_right", "bottom_right"}, corners)
	zra_item = list[#list]
	addHudChoice("mobile_hud_context_anchor", mtr("Context Actions", "情境操作位置"),
		mtr("Place actions such as pickup along the bottom of the map. Auto follows the skill controls.", "选择拾取等操作在地图底部的位置。自动模式跟随技能栏。"),
		{"auto", "map_bottom_right", "map_bottom_center", "map_bottom_left"},
		{auto=corners.auto, map_bottom_right=corners.bottom_right, map_bottom_center=mtr("Bottom-Center", "底部居中"), map_bottom_left=corners.bottom_left})

	-- 4c. Map tap move mode (Smart / Always confirm / Single tap / Disabled)
	local MAP_TAP_MODES = { "smart", "confirm", "direct", "disabled" }
	local function formatMapTapModeLabel(m)
		if m == "confirm" then return mtr("Always confirm", "始终二次确认") end
		if m == "direct" then return mtr("Single tap", "单击移动") end
		if m == "disabled" then return mtr("Disabled", "禁用点击移动") end
		return mtr("Smart (Rec.)", "智能（推荐）")
	end
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Control map tap movement. Smart (Rec.): single tap to move when safe, automatically switches to tap-to-confirm when enemies appear or you take damage (with a 2-action cooldown). Known traps require D-pad/joystick to enter (adjacent enemies on traps can still be attacked); hazardous floors always require confirmation.",
		"控制点击地图的移动方式。智能（推荐）：安全时单击直走，遇敌或受伤时自动切为二次确认（脱战 2 步后恢复）；已知陷阱需方向键进入（相邻格敌人可直接攻击），岩浆等危险地形在所有模式下均需二次确认。"
	):toTString()}
	list[#list+1] = { id="mobile_map_tap_mode", zone=zone, name=("#GOLD##{bold}#"..mtr("Map Tap Move", "地图点击移动").."#WHITE##{normal}#"):toTString(), status=function()
		return formatMapTapModeLabel(config.settings.mobile_map_tap_mode)
	end, fct=function(item, sel, button)
		local function applyMapTapMode(val)
			config.settings.mobile_map_tap_mode = val
			config.settings.mobile_map_tap_mode_migrated_v2 = true
			if game and game.uiset and game.uiset.clearMapTapPreview then
				game.uiset:clearMapTapPreview()
			end
			saveMobileSettings()
			if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
		end
		local raw = config.settings.mobile_map_tap_mode
		local cur = (raw == "confirm" or raw == "direct" or raw == "disabled") and raw or "smart"
		if self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
			local choices = {}
			for i = 1, #MAP_TAP_MODES do
				local m = MAP_TAP_MODES[i]
				choices[#choices + 1] = { value = m, label = formatMapTapModeLabel(m) }
			end
			openMobileChoicePicker(
				mtr("Map Tap Move", "地图点击移动"),
				mtr("Select map tap move mode", "选择地图点击移动方式"),
				choices,
				cur,
				applyMapTapMode
			)
			return
		end
		local idx = 1
		for i = 1, #MAP_TAP_MODES do
			if cur == MAP_TAP_MODES[i] then idx = i break end
		end
		applyMapTapMode(MAP_TAP_MODES[(idx % #MAP_TAP_MODES) + 1])
	end}

	-- 5. List row density
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Minimum touch row height for lists and menus (Compact 32dp / Standard 36dp / Comfortable 42dp). Applies when opening the next dialog.",
		"调整列表与菜单的最小触控行高（紧凑 32dp / 标准 36dp / 宽松 42dp）。下次打开弹窗时生效。"
	):toTString()}
	list[#list+1] = { id="mobile_list_density", zone=zone, name=("#GOLD##{bold}#"..mtr("List Row Density", "列表行密度").."#WHITE##{normal}#"):toTString(), status=function()
		local d = config.settings.mobile_list_density
		if d == "compact" then return mtr("Compact", "紧凑") end
		if d == "comfortable" then return mtr("Comfortable", "宽松") end
		return mtr("Standard", "标准")
	end, fct=function(item)
		local cur = config.settings.mobile_list_density or "standard"
		local idx = 2
		for i = 1, #LIST_DENSITY_STEPS do
			if cur == LIST_DENSITY_STEPS[i] then idx = i break end
		end
		config.settings.mobile_list_density = LIST_DENSITY_STEPS[(idx % #LIST_DENSITY_STEPS) + 1]
		saveMobileSettings()
		self.c_list:drawItem(item)
	end}

	-- 5b. Monster inspect style (Tactical Card / Classic)
	local function getInspectStyle()
		local raw = nil
		if type(config.settings.tome) == "table" and config.settings.tome.mobile_inspect_style ~= nil then
			raw = config.settings.tome.mobile_inspect_style
		elseif config.settings.mobile_inspect_style ~= nil then
			raw = config.settings.mobile_inspect_style
		end
		return (raw == "classic") and "classic" or "tactical"
	end
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Choose how the mobile monster inspect popup is displayed. Tactical Card (default) shows 2-column grouped stats and talents with Tactics/Talents/Details tabs; Classic shows the traditional single-column full monster tooltip.",
		"选择移动端查看怪物时的弹窗样式。战术卡片（默认）使用双列分组属性与技能的战术/技能/详情标签页；原版显示切换回传统的单列完整怪物信息视图。"
	):toTString()}
	list[#list+1] = { id="mobile_inspect_style", zone=zone, name=("#GOLD##{bold}#"..mtr("Monster Inspect Style", "怪物查看样式").."#WHITE##{normal}#"):toTString(), status=function()
		return (getInspectStyle() == "classic") and mtr("Classic", "原版显示") or mtr("Tactical Card", "战术卡片")
	end, fct=function(item)
		local nv = (getInspectStyle() == "classic") and "tactical" or "classic"
		config.settings.tome = config.settings.tome or {}
		config.settings.tome.mobile_inspect_style = nv
		config.settings.mobile_inspect_style = nv
		saveMobileSettings()
		if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
	end}

	-- 6. Haptic feedback is implemented by the Android input backend.
	if not (util.isBrowser and util.isBrowser()) then
		zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
			"Enable subtle vibration feedback on CAST confirm, long-press inspect/bind menus, and level-up point changes (Android only, off by default).",
			"在施放确认、长按查看/绑定菜单以及升级加减点时提供轻度震动反馈（仅 Android，默认关闭）。"
		):toTString()}
		list[#list+1] = { id="mobile_haptics", zone=zone, name=("#GOLD##{bold}#"..mtr("Haptic Feedback", "触觉反馈 / 震动").."#WHITE##{normal}#"):toTString(), status=function()
			return (config.settings.mobile_haptics == true) and mtr("enabled", "开启") or mtr("disabled", "关闭")
		end, fct=function(item)
			config.settings.mobile_haptics = not (config.settings.mobile_haptics == true)
			saveMobileSettings()
			if config.settings.mobile_haptics and util and util.haptic then
				util.haptic(0)
			end
			self.c_list:drawItem(item)
		end}
	end

	-- 7. UI Screen Zoom (restart required)
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=_M.formatScreenZoomDescription():toTString()}
	list[#list+1] = { id="screen_zoom", zone=zone, name=("#GOLD##{bold}#"..mtr("UI Scale", "UI 界面缩放").."#WHITE##{normal}#"):toTString(), status=function()
		local user_set, zoom = getPendingScreenZoom()
		if not user_set then
			return mtr("Auto", "自动")
		end
		local z = tonumber(zoom) or 1.0
		return ("%.2f"):format(z)
	end, fct=function(item, sel, button)
		local function applyScreenZoom(nv)
			if nv == "auto" then
				setPendingScreenZoom(false, nil)
			else
				setPendingScreenZoom(true, nv)
			end
			if item and item.zone then
				item.zone.text = _M.formatScreenZoomDescription():toTString()
				if item.zone.generate then pcall(item.zone.generate, item.zone) end
				if self._mobile_desc_list and self.c_desc then
					if type(self.c_desc.items) == "table" then
						self.c_desc.items[item] = nil
					end
					if self.c_desc.switchItem and self.c_desc.cur_item == item then
						self.c_desc:switchItem(item, extractZoneText(item), true)
					end
				end
			end
			if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
		end
		local user_set, zoom = getPendingScreenZoom()
		if self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
			local cur_val = user_set and (tonumber(zoom) or 1.0) or "auto"
			local choices = {}
			for i = 1, #SCREEN_ZOOM_STEPS do
				local v = SCREEN_ZOOM_STEPS[i]
				local lbl = (v == "auto") and mtr("Auto", "自动") or ("%.2f"):format(v)
				choices[#choices + 1] = { value = v, label = lbl }
			end
			openMobileChoicePicker(
				mtr("UI Scale", "UI 界面缩放"),
				mtr("Select UI scale (restart required)", "选择 UI 界面缩放比例（重启生效）"),
				choices,
				cur_val,
				applyScreenZoom
			)
			return
		end
		local idx = 1
		if user_set then
			local cur = tonumber(zoom) or 1.0
			local best_i, best_d = 2, math.huge
			for i = 2, #SCREEN_ZOOM_STEPS do
				local d = math.abs(cur - SCREEN_ZOOM_STEPS[i])
				if d < best_d then best_d = d best_i = i end
			end
			idx = best_i
		end
		applyScreenZoom(SCREEN_ZOOM_STEPS[(idx % #SCREEN_ZOOM_STEPS) + 1])
	end}

	-- 7b. Map Render Clarity (mobile_map_quality)
	local MAP_QUALITY_ORDER = { "native", "balanced", "performance", "compat" }
	local function getMapQuality()
		local q = (type(config.settings.tome) == "table" and config.settings.tome.mobile_map_quality) or config.settings.mobile_map_quality
		if q == "balanced" or q == "performance" or q == "compat" then return q end
		return "native"
	end
	local function formatMapQualityLabel(q)
		if q == "balanced" then return mtr("Balanced (85%)", "均衡（85%）") end
		if q == "performance" then return mtr("Performance (70%)", "流畅（70%）") end
		if q == "compat" then return mtr("Compat (Logical)", "兼容（逻辑分辨率）") end
		return mtr("Native (100%, Default)", "原生清晰（100%，默认）")
	end
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Controls the internal render resolution of the game map on high-DPI screens (UI always stays at native sharpness). Takes effect immediately.",
		"控制高分屏上游戏地图画面的内部渲染分辨率（界面文字与 UI 始终保持原生清晰），切换后立即生效。"
	):toTString()}
	list[#list+1] = { id="mobile_map_quality", zone=zone, name=("#GOLD##{bold}#"..mtr("Map Render Clarity", "地图渲染清晰度").."#WHITE##{normal}#"):toTString(), status=function()
		return formatMapQualityLabel(getMapQuality())
	end, fct=function(item, sel, button)
		local function applyMapQuality(nv)
			config.settings.tome = config.settings.tome or {}
			config.settings.tome.mobile_map_quality = nv
			config.settings.mobile_map_quality = nv
			saveMobileSettings()
			if game and game.createFBOs then
				game:createFBOs()
			end
			if self.c_list and self.c_list.drawItem then self.c_list:drawItem(item) end
		end
		local cur = getMapQuality()
		if self._mobile_list_picker_enabled and (sel ~= nil or button ~= nil) then
			local choices = {}
			for i = 1, #MAP_QUALITY_ORDER do
				local q = MAP_QUALITY_ORDER[i]
				choices[#choices + 1] = { value = q, label = formatMapQualityLabel(q) }
			end
			openMobileChoicePicker(
				mtr("Map Render Clarity", "地图渲染清晰度"),
				mtr("Select map render clarity", "选择地图渲染清晰度"),
				choices,
				cur,
				applyMapQuality
			)
			return
		end
		local idx = 1
		for i, v in ipairs(MAP_QUALITY_ORDER) do
			if v == cur then idx = i break end
		end
		applyMapQuality(MAP_QUALITY_ORDER[(idx % #MAP_QUALITY_ORDER) + 1])
	end}

	-- 8. Export / Share diagnostic log (Android only)
	if util and util.isAndroid and util.isAndroid() then
		zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
			"Review the most recent abnormal exit, if available. Choose whether to save or share the latest diagnostic log.",
			"如有最近一次异常记录，可在此回看。你可以选择保存或分享最新诊断日志。"
		):toTString()}
		list[#list+1] = { id="mobile_export_log", zone=zone, name=("#LIGHT_GREEN##{bold}#"..mtr("Export / Share Diagnostic Log", "导出 / 分享诊断日志").."#WHITE##{normal}#"):toTString(), status=function()
			return mtr("View", "查看")
		end, fct=function()
			local ok = core and core.game and core.game.exportDiagnosticLog and core.game.exportDiagnosticLog()
			if not ok then
				Dialog:simplePopup(
					mtr("Diagnostic Log", "诊断日志"),
					mtr("Log export is already in progress or unavailable in this environment.", "日志正在导出，或当前环境暂不支持导出日志。")
				)
			end
		end}

		-- 9. Export / Share saves archive (Android only)
		zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
			"Pack your ToME4 saves, profiles, and settings into a single ZIP backup and open the Android system share sheet.",
			"将角色存档、本地成就解锁与设置打包为单个 ZIP 压缩包，直接调用系统分享面板备份或迁移到其他设备。"
		):toTString()}
		list[#list+1] = { id="mobile_export_saves", zone=zone, name=("#LIGHT_BLUE##{bold}#"..mtr("Export / Share Saves", "打包导出存档").."#WHITE##{normal}#"):toTString(), status=function()
			return mtr("Export", "导出")
		end, fct=function()
			local GameMenu = require("engine.dialogs.GameMenu")
			if not GameMenu.waitForSavefilePipeIdle() then
				Dialog:simplePopup(
					mtr("Export Saves", "导出存档"),
					mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。")
				)
				return
			end
			local ok = core and core.game and core.game.exportSavesArchive and core.game.exportSavesArchive()
			if not ok then
				Dialog:simplePopup(
					mtr("Export Saves", "导出存档"),
					mtr("Save archive export is already in progress or unavailable in this environment.", "存档正在导出，或当前环境暂不支持导出存档。")
				)
			end
		end}

		-- 10. Import saves archive (.zip) via Android SAF (Android only)
		zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=(_t"Choose a trusted ZIP. On restart, only the included folders are replaced. Characters never merge."):toTString()}
		list[#list+1] = { id="mobile_import_saves", zone=zone, name=("#LIGHT_BLUE##{bold}#".._t"Import Saves (.zip)".."#WHITE##{normal}#"):toTString(), status=function()
			return _t"Import"
		end, fct=function()
			require("engine.dialogs.GameMenu").confirmSaveImport()
		end}

		-- 11. Rollback previous save import (Android only, shown only when pre-import backup exists)
		if core and core.game and core.game.hasImportBackup and core.game.hasImportBackup() then
			zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
				"Restore the automatic backup taken right before your last save import. Takes effect after restarting the app.",
				"恢复上次导入存档前自动创建的备份。确认并重启游戏后生效，原备份文件不会被覆盖。"
			):toTString()}
			list[#list+1] = { id="mobile_rollback_saves", zone=zone, name=("#YELLOW##{bold}#"..mtr("Rollback Last Save Import", "回滚上次导入的存档").."#WHITE##{normal}#"):toTString(), status=function()
				return mtr("Rollback", "回滚")
			end, fct=function()
				local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
					or (util and util.getSafeArea and util.getSafeArea())
				local sw = (type(safe) == "table" and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
				local pw = math.min(400, math.max(220, math.floor(sw) - 48))
				local popup_fn = Dialog.simpleLongPopup and function(t, m) Dialog:simpleLongPopup(t, m, pw) end
					or function(t, m) Dialog:simplePopup(t, m) end
				local do_rollback = function(ret)
					if not ret then return end
					local GameMenu = require("engine.dialogs.GameMenu")
					if not GameMenu.waitForSavefilePipeIdle() then
						popup_fn(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。")
						)
						return
					end
					local ok = core and core.game and core.game.rollbackSavesImport and core.game.rollbackSavesImport()
					if not ok then
						popup_fn(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save rollback is already in progress or unavailable in this environment.", "存档回滚正在进行，或当前环境暂不支持回滚。")
						)
					end
				end
				if require("engine.dialogs.SaveImport").available() then return do_rollback(true) end
				if Dialog.yesnoLongPopup then
					Dialog:yesnoLongPopup(
						mtr("Rollback Saves", "回滚存档"),
						mtr("Restore the automatic pre-import backup on next restart?", "确定要恢复导入前自动备份的存档吗？（将在重启游戏后生效）"),
						pw,
						do_rollback
					)
				else
					Dialog:yesnoPopup(
						mtr("Rollback Saves", "回滚存档"),
						mtr("Restore the automatic pre-import backup on next restart?", "确定要恢复导入前自动备份的存档吗？（将在重启游戏后生效）"),
						do_rollback
					)
				end
			end}
		end

		-- 12. LuaJIT Safe Mode (No-JIT) toggle (Android only)
		if core and core.game and core.game.getAndroidNoJitSafeMode and core.game.setAndroidNoJitSafeMode then
			zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
				"Disable LuaJIT compilation (interpreter-only safe mode) to work around device-specific crashes, or turn it off to restore full JIT performance. Takes effect after restarting the app.",
				"禁用 LuaJIT 即时编译（纯解释器安全模式）以规避特定设备闪退，或关闭以恢复完整 JIT 性能。更改后需重启应用生效。"
			):toTString()}
			list[#list+1] = { id="mobile_no_jit_safe_mode", zone=zone, name=("#GOLD##{bold}#"..mtr("LuaJIT Safe Mode (No-JIT)", "LuaJIT 安全模式（禁用 JIT）").."#WHITE##{normal}#"):toTString(), status=function()
				local enabled = core.game.getAndroidNoJitSafeMode()
				return enabled and mtr("Enabled", "已启用") or mtr("Disabled", "已关闭")
			end, fct=function(item)
				local cur = core.game.getAndroidNoJitSafeMode() and true or false
				local next_val = not cur
				local ok = core.game.setAndroidNoJitSafeMode(next_val)
				if self.c_list and self.c_list.drawItem and item then
					self.c_list:drawItem(item)
				end
				local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
					or (util and util.getSafeArea and util.getSafeArea())
				local sw = (type(safe) == "table" and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
				local pw = math.min(400, math.max(220, math.floor(sw) - 48))
				local popup_fn = Dialog.simpleLongPopup and function(t, m) Dialog:simpleLongPopup(t, m, pw) end
					or function(t, m) Dialog:simplePopup(t, m) end
				if ok then
					popup_fn(
						mtr("LuaJIT Safe Mode", "LuaJIT 安全模式"),
						next_val
							and mtr("No-JIT safe mode enabled. Please restart the app for this change to take effect.", "已启用无 JIT 安全模式，请重启应用后生效。")
							or mtr("LuaJIT restored to normal mode. Please restart the app for full JIT performance.", "已关闭安全模式并恢复默认 LuaJIT，请重启应用后生效。")
					)
				else
					popup_fn(
						mtr("LuaJIT Safe Mode", "LuaJIT 安全模式"),
						mtr("Failed to update LuaJIT safe mode setting.", "更新 LuaJIT 安全模式设置失败。")
					)
				end
			end}
		end
	end

	-- 9. Reset mobile defaults
	zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=mtr(
		"Reset all mobile-specific settings and restore automatic UI scaling (requires restart for UI scale).",
		"将上述所有移动端设置恢复为默认值，并将 UI 界面缩放重置为自动（UI 缩放需重启生效）。"
	):toTString()}
	list[#list+1] = { id="mobile_reset_defaults", zone=zone, name=("#LIGHT_RED##{bold}#"..mtr("Reset Mobile Defaults", "恢复移动端默认设置").."#WHITE##{normal}#"):toTString(), status=function()
		return ""
	end, fct=function()
		Dialog:yesnoPopup(
			mtr("Reset Mobile Defaults", "恢复移动端默认设置"),
			mtr("Reset all mobile settings to their default values?", "确定将所有移动端设置恢复为默认值吗？"),
			function(ret)
				if not ret then return end
				config.settings.mobile_hud_scale = 1.0
				config.settings.mobile_dpad_visible = nil
				config.settings.mobile_show_minimap = nil
				config.settings.mobile_long_press_ms = 380
				config.settings.mobile_edge_mode = "cutout"
				config.settings.mobile_hud_layout = "auto"
				config.settings.mobile_hud_handedness = "right"
				config.settings.mobile_hud_zra_anchor = "auto"
				config.settings.mobile_hud_context_anchor = "auto"
				config.settings.mobile_map_tap_mode = "smart"
				config.settings.mobile_map_tap_mode_migrated_v2 = true
				config.settings.mobile_move_control = "dpad"
				config.settings.mobile_joystick_repeat_ms = 145
				config.settings.mobile_autofight_hp = 60
				config.settings.mobile_list_density = "standard"
				config.settings.mobile_haptics = false
				config.settings.mobile_hotbar_layout = "standard"
				config.settings.mobile_hotkey_pages = 7
				config.settings.tome = config.settings.tome or {}
				config.settings.tome.mobile_map_quality = "native"
				config.settings.mobile_map_quality = "native"
				config.settings.tome.mobile_inspect_style = "tactical"
				config.settings.mobile_inspect_style = "tactical"
				saveMobileSettings()
				if game and game.createFBOs then game:createFBOs() end
				setPendingScreenZoom(false, nil)
				local ok, tm = pcall(require, "engine.TouchManager")
				if ok and type(tm) == "table" then tm.long_press_ms = 380 end
				if game and game.uiset then
					if game.uiset.resetJoystickState then game.uiset:resetJoystickState() end
					local is_tab = (type(game.uiset.isTabletScreen) == "function") and game.uiset.isTabletScreen() or isTabletDefault()
					game.uiset.dpad_visible = not is_tab
					game.uiset.no_minimap = nil
					if type(game.uiset.applyMobileHotkeyPages) == "function" and game.player then
						game.uiset.applyMobileHotkeyPages(game.player, game.uiset)
					end
				end
				refreshMobileLayout()
				if game and game.uiset and game.uiset.layout then
					game.uiset.no_minimap = (game.uiset.layout.no_minimap == true)
				end
				self:switchTo("mobile")
			end
		)
	end}

	self.list = list
end
