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
local Module = require "engine.Module"
local Dialog = require "engine.ui.Dialog"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local Checkbox = require "engine.ui.Checkbox"
local Button = require "engine.ui.Button"

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	local tr = _t(en)
	if tr ~= en then return tr end
	if util and util.isZhHans and util.isZhHans() and zh then return zh end
	return tr
end

local function addonActiveColumnTitle()
	if util and util.isMobileUI and util.isMobileUI() and util.isZhHans and util.isZhHans() then
		return "状态"
	end
	return _t"Active"
end

local function extractAddonBasename(path)
	if type(path) ~= "string" or path == "" then return nil end
	return path:match("([^/\\]+)$")
end

local function loadUserImportedSet()
	local set = {}
	if core and core.game and core.game.listUserImportedAddons then
		local ok, list = pcall(core.game.listUserImportedAddons)
		if ok and type(list) == "table" then
			for _, name in ipairs(list) do
				if type(name) == "string" and name ~= "" then
					set[name] = true
				end
			end
		end
	end
	return set
end

local function getMobileSafeSize()
	if util and util.getHudSafeArea then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and safe.w and safe.w > 0 and safe.h and safe.h > 0 then
			return safe.w, safe.h
		end
	end
	return game.w, game.h
end

function _M:init()
	local mobile = util and util.isMobileUI and util.isMobileUI()
	if not mobile then
		Dialog.init(self, _t"Configure Addons", game.w * 0.8, game.h * 0.8)

		local webaddonload = function()
			local method, d = util.browserOpenUrl("https://te4.org/addons/tome", {steam=true})
			if method == "webview" and d then d.unload = function() self:regen() end end
		end
		local webdlcload = function()
			local method, d = util.browserOpenUrl("https://te4.org/tome/dlc", {steam=true})
			if method == "webview" and d then d.unload = function() self:regen() end end
		end

		local url1 = Textzone.new{text=_t"You can get new addons at #LIGHT_BLUE##{underline}#Te4.org Addons#{normal}#", auto_height=true, auto_width=true, fct=webaddonload}
		local url2 = Textzone.new{text=_t" and #LIGHT_BLUE##{underline}#Te4.org DLCs#{normal}#", auto_height=true, auto_width=true, fct=webdlcload}
		local url3 = Textzone.new{text=" ", auto_height=true, auto_width=true, fct=function()end}
		if core.steam then
			url1 = Textzone.new{text=_t"You can get new addons on #LIGHT_BLUE##{underline}#Steam Workshop#{normal}#", auto_height=true, auto_width=true, fct=function() util.browserOpenUrl("http://steamcommunity.com/app/"..core.steam.appid().."/workshop/", {webview=true}) end}
			url2 = Textzone.new{text=_t", #LIGHT_BLUE##{underline}#Te4.org Addons#{normal}#", auto_height=true, auto_width=true, fct=webaddonload}
			url3 = Textzone.new{text=_t" and #LIGHT_BLUE##{underline}#Te4.org DLCs#{normal}#", auto_height=true, auto_width=true, fct=webdlcload}
		end

		self.c_compat = Checkbox.new{default=false, width=math.floor(self.iw / 3 - 40), title=_t"Show incompatible", on_change=function() self:switch() end}
		self.c_auto_update = Checkbox.new{default=not config.settings.no_auto_update_addons, width=math.floor(self.iw / 3 - 40), title=_t"Auto-update on start", on_change=function() self:switchAuto() end}

		self:generateList()

		self.c_list = ListColumns.new{width=math.floor(self.iw / 3 - 10), height=self.ih - 10 - self.c_compat.h, scrollbar=true, columns={
			{name=_t"Game Module", width=75, display_prop="name"},
			{name=_t"Version", width=25, display_prop="version_txt"},
		}, list=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

		self.c_adds = ListColumns.new{width=math.floor(self.iw * 2 / 3 - 10), height=self.ih - 10 - self.c_compat.h, scrollbar=true, columns={
			{name=_t"Addon", width=50, display_prop=function(item)
				return _t(item.long_name)
			end},
			{name=_t"Active", width=20, display_prop=function(item)
				if item.cheat_only and not config.settings.cheat then
					return _t"#GREY#Developer tool"
				elseif item.dlc == "no" then
					return _t"#LIGHT_RED#Donator Status: Disabled"
				elseif config.settings.addons[item.for_module] and config.settings.addons[item.for_module][item.short_name] ~= nil then
					return (config.settings.addons[item.for_module][item.short_name] and _t"#LIGHT_GREEN#Manual: Active" or _t"#LIGHT_RED#Manual: Disabled"):toTString()
				else
					return (item.natural_compatible and _t"#LIGHT_GREEN#Auto: Active" or _t"#LIGHT_RED#Auto: Incompatible"):toTString()
				end
			end},
			{name=_t"Addon Version", width=15, display_prop="addon_version_txt"},
			{name=_t"Game Version", width=15, display_prop="version_txt"},
		}, list={}, fct=function(item) self:switchAddon(item) end, select=function(item, sel) self:select(item) end}

		local sep = Separator.new{dir="horizontal", size=self.ih - 10}
		self:loadUI{
			{left=0, top=0, ui=url1},
			{left=url1, top=0, ui=url2},
			{left=url2, top=0, ui=url3},
			{left=0, top=url1.h, ui=self.c_list},
			{left=self.c_list.w+sep.w, top=url1.h, ui=self.c_adds},
			{left=0, bottom=0, ui=self.c_compat},
			{left=self.c_list.w-self.c_auto_update.w, bottom=0, ui=self.c_auto_update},
			{left=self.c_list.w + 5, top=5+url1.h, ui=sep},
		}
		self:setFocus(self.c_list)
		self:setupUI()

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		return
	end

	-- Mobile UI layout with offline addon/DLC import & delete toolbar
	self.is_mobile = true
	local safe_w, safe_h = getMobileSafeSize()
	local dw = math.min(safe_w, math.max(1, math.floor(safe_w * 0.94)))
	local dh = math.min(safe_h, math.max(1, math.floor(safe_h * 0.92)))
	self._last_safe_w, self._last_safe_h = safe_w, safe_h
	Dialog.init(self, _t"Configure Addons", dw, dh)

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
	if self.resize then self:resize(dw, dh, true, false) end

	self._user_imported_set = loadUserImportedSet()
	self._selected_addon = nil
	self._addon_import_gen = (core and core.game and core.game.getAddonImportGeneration)
		and core.game.getAddonImportGeneration() or 0

	self:_buildMobileLayout(false)
	if self.list and self.list[1] then
		self:select(self.list[1])
	end
end

function _M:_buildMobileLayout(is_reflow)
	local dp = (util and util.dp) or function(v) return v end
	local BTN_FRAME_PAD = 16
	local gap = math.min(6, math.max(2, math.floor(self.iw * 0.02)))
	local btn_h = math.min(math.max(44, math.floor(dp(44))), math.max(1, self.ih))
	local is_mobile_offline = util and util.isMobileOffline and util.isMobileOffline()
	local compat_checked = (is_reflow and self.c_compat) and self.c_compat.checked or false
	local auto_checked = (is_reflow and self.c_auto_update) and self.c_auto_update.checked or (not config.settings.no_auto_update_addons)

	local top_uis = {}
	local top_h = 0

	if is_mobile_offline then
		local compact = self.iw < 320
		local imp_txt = compact and mtr("Import", "导入") or mtr("Import Addon / DLC", "导入插件 / DLC")
		local del_txt = compact and mtr("Delete", "删除") or mtr("Delete Imported", "删除已导入")
		local cls_txt = mtr("Close", "关闭")

		local avail_btn_w = math.max(3, self.iw - gap * 2)
		local close_slot = math.max(1, math.floor(avail_btn_w * 0.24))
		local rem_slot = math.max(2, avail_btn_w - close_slot)
		local imp_slot = math.max(1, math.floor(rem_slot * 0.56))
		local del_slot = math.max(1, rem_slot - imp_slot)

		self.b_import = Button.new{
			text = imp_txt,
			width = math.max(1, imp_slot - BTN_FRAME_PAD),
			height = btn_h,
			fct = function() self:onMobileImportAddons() end,
		}
		self.b_delete = Button.new{
			text = del_txt,
			width = math.max(1, del_slot - BTN_FRAME_PAD),
			height = btn_h,
			fct = function() self:onMobileDeleteAddon() end,
		}
		self.b_close = Button.new{
			text = cls_txt,
			width = math.max(1, close_slot - BTN_FRAME_PAD),
			height = btn_h,
			fct = function() game:unregisterDialog(self) end,
		}

		-- Lay out toolbar using actual generated button widths; wrap to extra rows if needed (M4)
		local btns = { self.b_import, self.b_delete, self.b_close }
		local cur_x, cur_y, row_h = 0, 0, 0
		for _, btn in ipairs(btns) do
			local bw = btn.w or 0
			local bh = btn.h or btn_h
			if cur_x > 0 and cur_x + bw > self.iw then
				cur_x = 0
				cur_y = cur_y + row_h + gap
				row_h = 0
			end
			top_uis[#top_uis + 1] = { left = cur_x, top = cur_y, ui = btn }
			cur_x = cur_x + bw + gap
			if bh > row_h then row_h = bh end
		end
		top_h = cur_y + row_h + gap
	else
		local webaddonload = function()
			local method, d = util.browserOpenUrl("https://te4.org/addons/tome", {steam=true})
			if method == "webview" and d then d.unload = function() self:regen() end end
		end
		local webdlcload = function()
			local method, d = util.browserOpenUrl("https://te4.org/tome/dlc", {steam=true})
			if method == "webview" and d then d.unload = function() self:regen() end end
		end
		local url1 = Textzone.new{text=_t"You can get new addons at #LIGHT_BLUE##{underline}#Te4.org Addons#{normal}#", width=self.iw, auto_height=true, fct=webaddonload}
		local url2 = Textzone.new{text=_t" and #LIGHT_BLUE##{underline}#Te4.org DLCs#{normal}#", width=self.iw, auto_height=true, fct=webdlcload}
		top_uis[#top_uis + 1] = { left = 0, top = 0, ui = url1 }
		top_uis[#top_uis + 1] = { left = 0, top = (url1.h or 20) + 2, ui = url2 }
		top_h = (url1.h or 20) + (url2.h or 20) + 2 + gap
	end

	local sep_w = math.min(10, math.max(0, math.floor(self.iw * 0.04)))
	local avail_w = math.max(0, self.iw - sep_w)
	local left_w = math.floor(avail_w * 0.34)
	local right_x = left_w + sep_w
	local right_w = math.max(0, avail_w - left_w)

	self.c_compat = Checkbox.new{default=compat_checked, width=math.max(1, left_w), title=_t"Show incompatible", on_change=function() self:switch() end}
	self.c_auto_update = Checkbox.new{default=auto_checked, width=math.max(1, right_w), title=_t"Auto-update on start", on_change=function() self:switchAuto() end}

	-- Compute actual bottom height from real Checkbox dimensions; stack vertically if needed (M4)
	local bottom_uis = {}
	local bottom_h = 0
	if is_mobile_offline then
		bottom_uis[#bottom_uis + 1] = { left = 0, bottom = 0, ui = self.c_compat }
		bottom_h = (self.c_compat.h or 24) + gap
	else
		local cw = self.c_compat.w or 0
		local aw = self.c_auto_update.w or 0
		local ch = self.c_compat.h or 24
		local ah = self.c_auto_update.h or 24
		if cw + gap + aw <= self.iw then
			bottom_uis[#bottom_uis + 1] = { left = 0, bottom = 0, ui = self.c_compat }
			bottom_uis[#bottom_uis + 1] = { left = cw + gap, bottom = 0, ui = self.c_auto_update }
			bottom_h = math.max(ch, ah) + gap
		else
			bottom_uis[#bottom_uis + 1] = { left = 0, bottom = ah + gap, ui = self.c_compat }
			bottom_uis[#bottom_uis + 1] = { left = 0, bottom = 0, ui = self.c_auto_update }
			bottom_h = ch + gap + ah + gap
		end
	end

	-- Guarantee safe vertical budget for ListColumns header + body row on short/high-DPI screens (M1)
	local density_dp = (util and util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36
	local est_row_h = math.max((self.font_h or 16) + 8, math.floor(dp(density_dp)))
	local min_list_h = est_row_h * 2
	if top_h + bottom_h + min_list_h > self.ih and not is_mobile_offline and #bottom_uis > 1 then
		bottom_uis = { { left = 0, bottom = 0, ui = self.c_compat } }
		bottom_h = (self.c_compat.h or 24) + gap
	end
	if top_h + bottom_h + min_list_h > self.ih and #bottom_uis > 0 then
		bottom_uis = {}
		bottom_h = 0
	end
	if top_h + bottom_h + min_list_h > self.ih and not is_mobile_offline and #top_uis > 0 then
		top_uis = {}
		top_h = 0
	end
	if is_mobile_offline and top_h + min_list_h > self.ih then
		local compact_h = math.max(24, math.min(btn_h, self.ih - min_list_h - gap))
		if compact_h > self.ih then compact_h = math.max(1, self.ih) end
		local avail_btn_w = math.max(3, self.iw - gap * 2)
		local c_close = math.max(1, math.floor(avail_btn_w * 0.28))
		local c_rem = math.max(2, avail_btn_w - c_close)
		local c_imp = math.max(1, math.floor(c_rem * 0.52))
		local c_del = math.max(1, c_rem - c_imp)
		self.b_import = Button.new{
			text = mtr("Imp", "导入"),
			width = math.max(1, c_imp - BTN_FRAME_PAD),
			height = compact_h,
			fct = function() self:onMobileImportAddons() end,
		}
		self.b_delete = Button.new{
			text = mtr("Del", "删"),
			width = math.max(1, c_del - BTN_FRAME_PAD),
			height = compact_h,
			fct = function() self:onMobileDeleteAddon() end,
		}
		self.b_close = Button.new{
			text = mtr("X", "关"),
			width = math.max(1, c_close - BTN_FRAME_PAD),
			height = compact_h,
			fct = function() game:unregisterDialog(self) end,
		}
		top_uis = {}
		local cur_x, cur_y, row_h = 0, 0, 0
		for _, btn in ipairs({ self.b_import, self.b_delete, self.b_close }) do
			local bw = btn.w or 0
			local bh = btn.h or compact_h
			if cur_x > 0 and cur_x + bw > self.iw then
				cur_x = 0
				cur_y = cur_y + row_h + gap
				row_h = 0
			end
			top_uis[#top_uis + 1] = { left = cur_x, top = cur_y, ui = btn }
			cur_x = cur_x + bw + gap
			if bh > row_h then row_h = bh end
		end
		top_h = cur_y + row_h + gap
	end

	local list_h = math.max(0, self.ih - top_h - bottom_h)
	local use_scrollbar = (list_h > est_row_h)
	local uis = {}
	for _, tu in ipairs(top_uis) do
		uis[#uis + 1] = tu
	end

	if not is_reflow or not self.list then
		self:generateList()
	end

	self.c_list = ListColumns.new{width=left_w, height=list_h, scrollbar=use_scrollbar, columns={
		{name=_t"Game Module", width=72, display_prop="name"},
		{name=_t"Version", width=28, display_prop="version_txt"},
	}, list=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

	local imported_tag = mtr(" [Imported]", " [已导入]")
	self.c_adds = ListColumns.new{width=right_w, height=list_h, scrollbar=use_scrollbar, columns={
		{name=_t"Addon", width=50, display_prop=function(item)
			local label = _t(item.long_name)
			local bn = extractAddonBasename(item.teaa)
			if bn and self._user_imported_set and self._user_imported_set[bn] then
				return tostring(label) .. imported_tag
			end
			return label
		end},
		{name=addonActiveColumnTitle(), width=24, display_prop=function(item)
			if item.cheat_only and not config.settings.cheat then
				return _t"#GREY#Developer tool"
			elseif item.dlc == "no" then
				return _t"#LIGHT_RED#Donator Status: Disabled"
			elseif config.settings.addons[item.for_module] and config.settings.addons[item.for_module][item.short_name] ~= nil then
				return (config.settings.addons[item.for_module][item.short_name] and _t"#LIGHT_GREEN#Manual: Active" or _t"#LIGHT_RED#Manual: Disabled"):toTString()
			else
				return (item.natural_compatible and _t"#LIGHT_GREEN#Auto: Active" or _t"#LIGHT_RED#Auto: Incompatible"):toTString()
			end
		end},
		{name=_t"Addon Version", width=13, display_prop="addon_version_txt"},
		{name=_t"Game Version", width=13, display_prop="version_txt"},
	}, list={}, fct=function(item) self:switchAddon(item) end, select=function(item, sel) self:select(item) end}

	local sep = Separator.new{dir="horizontal", size=list_h}
	uis[#uis + 1] = { left = 0, top = top_h, ui = self.c_list }
	if sep_w > 0 and (sep.w or 0) <= sep_w then
		uis[#uis + 1] = { left = left_w + math.floor((sep_w - (sep.w or 0)) / 2), top = top_h, ui = sep }
	end
	uis[#uis + 1] = { left = right_x, top = top_h, ui = self.c_adds }
	for _, bu in ipairs(bottom_uis) do
		uis[#uis + 1] = bu
	end

	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI(false, false)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp(100))
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local safe_w, safe_h = getMobileSafeSize()
	local dp = (util and util.dp) or function(v) return v end
	local cur_dp = math.floor(dp(100))
	local dw = math.min(safe_w, math.max(1, math.floor(safe_w * 0.94)))
	local dh = math.min(safe_h, math.max(1, math.floor(safe_h * 0.92)))
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	if self.resize then self:resize(dw, dh, true, false) end

	local overflow = false
	local ix, iy = self.ix or 0, self.iy or 0
	for _, u in ipairs(self.uis or {}) do
		if u and not u.hidden and u.ui and not u.ui.hide then
			local lx = (u.x ~= nil) and (u.x - ix) or (u.left or 0)
			local ly = (u.y ~= nil) and (u.y - iy) or (u.top or 0)
			if lx < -1 or ly < -1 or lx + (u.ui.w or 0) > (self.iw or 0) + 1 or ly + (u.ui.h or 0) > (self.ih or 0) + 1 then
				overflow = true
				break
			end
		end
	end

	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or safe_w ~= self._last_safe_w or safe_h ~= self._last_safe_h
		or cur_dp ~= self._last_layout_dp or overflow then
		local prev_mod = (self.c_list and self.c_list.list and self.c_list.list[self.c_list.sel]) or (self.list and self.list[1])
		local prev_addon = self:getLiveSelectedAddon() or self._selected_addon
		self._last_safe_w, self._last_safe_h = safe_w, safe_h
		self:_buildMobileLayout(true)
		if self.list and #self.list > 0 then
			local mod_idx = 1
			if prev_mod then
				for i, m in ipairs(self.list) do
					if m == prev_mod or (prev_mod.short_name and m.short_name == prev_mod.short_name) then
						mod_idx = i
						break
					end
				end
			end
			self.c_list.sel = mod_idx
			self:select(self.list[mod_idx])
			if prev_addon and self.c_adds and type(self.c_adds.list) == "table" then
				for i, a in ipairs(self.c_adds.list) do
					if a == prev_addon or (prev_addon.short_name and a.short_name == prev_addon.short_name) then
						self.c_adds.sel = i
						self._selected_addon = a
						break
					end
				end
			end
		end
		return true
	elseif self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h then
		self:generate()
		if self.uis then self:_layoutUIs(3, true) end
		return true
	end
	return true
end
_M._mobileReflow = _M._mobile_reflow

function _M:reclampToSafeArea()
	if not self.is_mobile then
		if Dialog.reclampToSafeArea then Dialog.reclampToSafeArea(self) end
		return
	end
	self:_mobile_reflow()
end

function _M:onMobileImportAddons()
	local ok = false
	if core and core.game and core.game.importAddons then
		local call_ok, res = pcall(core.game.importAddons)
		ok = call_ok and (res == true)
	end
	if not ok then
		Dialog:simplePopup(
			mtr("Import Addon / DLC", "导入插件 / DLC"),
			mtr("Unable to open the system file picker right now. Please try again.", "当前无法打开系统文件选择器（可能已有导入任务正在进行），请稍后重试。")
		)
	end
end

function _M:getLiveSelectedAddon()
	if self.c_adds and type(self.c_adds.list) == "table" then
		local idx = self.c_adds.sel
		if type(idx) == "number" and idx >= 1 and idx <= #self.c_adds.list then
			return self.c_adds.list[idx]
		end
		return nil
	end
	return nil
end

function _M:onMobileDeleteAddon()
	local item = self:getLiveSelectedAddon()
	if not item then
		Dialog:simplePopup(
			mtr("Delete Imported", "删除已导入"),
			mtr("Please select a user-imported addon or DLC from the list first.", "请先在右侧列表中选中一个手动导入的插件或 DLC。")
		)
		return
	end
	local bn = extractAddonBasename(item.teaa)
	if not bn or not (self._user_imported_set and self._user_imported_set[bn]) then
		Dialog:simplePopup(
			mtr("Delete Imported", "删除已导入"),
			mtr("Only user-imported addons/DLCs can be deleted. Built-in or bundled addons cannot be removed.", "仅支持删除您手动导入的插件或 DLC，内置/随包附带的插件不可删除。")
		)
		return
	end
	-- For .teaac collection bundles, list every sibling addon in the bundle that will be removed together
	local is_teaac = type(bn) == "string" and bn:lower():match("%.teaac$") ~= nil
	local confirm_msg
	if is_teaac then
		local siblings = {}
		local seen = {}
		if type(self.list) == "table" then
			for _, mod in ipairs(self.list) do
				if type(mod.adds) == "table" then
					for _, a in ipairs(mod.adds) do
						if a and extractAddonBasename(a.teaa) == bn then
							local label = tostring(a.long_name or a.short_name or ""):gsub("#[^#]*#", "")
							if label ~= "" and not seen[label] then
								seen[label] = true
								siblings[#siblings + 1] = "- " .. label
							end
						end
					end
				end
			end
		end
		if #siblings > 0 then
			confirm_msg = mtr(
				"Delete collection bundle \"%s\"?\n\nThe following addons inside this bundle will also be removed:\n%s\n\nRestart the game afterwards for changes to fully take effect.",
				"确定要删除合集包「%s」吗？\n\n同属该合集包的以下插件也将一并移除：\n%s\n\n删除后建议重启游戏以完全生效。"
			):format(bn, table.concat(siblings, "\n"))
		else
			confirm_msg = mtr("Delete imported file \"%s\"? Restart the game afterwards for changes to fully take effect.", "确定要删除手动导入的文件「%s」吗？删除后建议重启游戏生效。"):format(bn)
		end
	else
		confirm_msg = mtr("Delete imported file \"%s\"? Restart the game afterwards for changes to fully take effect.", "确定要删除手动导入的文件「%s」吗？删除后建议重启游戏生效。"):format(bn)
	end
	local safe_w = getMobileSafeSize()
	local popup_w = math.min(440, math.max(220, math.floor(safe_w - 40)))
	local function showYesNo(title, msg, cb, yes_t, no_t)
		if Dialog.yesnoLongPopup then
			Dialog:yesnoLongPopup(title, msg, popup_w, cb, yes_t, no_t)
		else
			Dialog:yesnoPopup(title, msg, cb, yes_t, no_t)
		end
	end
	showYesNo(
		mtr("Delete Imported Addon / DLC", "删除已导入插件 / DLC"),
		confirm_msg,
		function(ret)
			if not ret then return end
			-- Re-verify live selection matches the confirmed basename before deleting (M4).
			local live = self:getLiveSelectedAddon()
			local live_bn = live and extractAddonBasename(live.teaa) or nil
			if live_bn ~= bn or not (self._user_imported_set and self._user_imported_set[bn]) then
				Dialog:simplePopup(
					mtr("Delete Cancelled", "已取消删除"),
					mtr("Selection changed before confirmation; nothing was deleted.", "确认前所选项目已变化，未执行删除。")
				)
				return
			end
			local deleted = false
			if core and core.game and core.game.deleteUserImportedAddon then
				local call_ok, res = pcall(core.game.deleteUserImportedAddon, bn)
				deleted = call_ok and (res == true)
			end
			if deleted then
				self._user_imported_set[bn] = nil
				if core and core.game and core.game.getAddonImportGeneration then
					self._addon_import_gen = core.game.getAddonImportGeneration()
				end
				self:regen()
				showYesNo(
					mtr("Addon Deleted", "插件已删除"),
					mtr("Deleted \"%s\". Restart now so addon changes take full effect?", "已删除「%s」。是否立即重启游戏以使插件改动完全生效？"):format(bn),
					function(restart_now)
						if restart_now and util and util.showMainMenu then
							util.showMainMenu()
						end
					end,
					mtr("Restart Now", "立即重启"),
					mtr("Later", "稍后")
				)
			else
				Dialog:simplePopup(
					mtr("Delete Failed", "删除失败"),
					mtr("Unable to delete \"%s\".", "无法删除文件「%s」。"):format(bn)
				)
			end
		end
	)
end

function _M:innerDisplayBack(x, y, nb_keyframes)
	if self._addon_import_gen ~= nil and core and core.game and core.game.getAddonImportGeneration then
		local cur_gen = core.game.getAddonImportGeneration()
		if type(cur_gen) == "number" and cur_gen ~= self._addon_import_gen then
			self._addon_import_gen = cur_gen
			self:regen()
		end
	end
end

function _M:regen()
	local d = new()
	d.__showup = false
	game:replaceDialog(self, d)
	self.next_dialog = d
end

function _M:select(item)
	if item and item.adds and self.c_adds then
		local adds = item.adds or {}
		self.c_adds:setList(adds, true)
		self.c_adds.sel = 1
		if self.c_adds.scroll ~= nil then self.c_adds.scroll = 1 end
		self._selected_addon = adds[1]
	elseif item and not item.adds then
		self._selected_addon = item
	end
end

function _M:switchAddon(item)
	config.settings.addons[item.for_module] = config.settings.addons[item.for_module] or {}
	local v = config.settings.addons[item.for_module][item.short_name]
	if v == nil then config.settings.addons[item.for_module][item.short_name] = true
	elseif v == true then config.settings.addons[item.for_module][item.short_name] = false
	elseif v == false then config.settings.addons[item.for_module][item.short_name] = nil
	end
	self.c_adds:generateRow(item)

	local lines = {}
	lines[#lines+1] = ("addons = {}"):format(w)
	for mod, adds in pairs(config.settings.addons) do
		lines[#lines+1] = ("addons[%q] = {}"):format(mod)
		for k, v in pairs(adds) do
			lines[#lines+1] = ("addons[%q][%q] = %s"):format(mod, k, v and "true" or "false")
		end
	end

	game:saveSettings("addons", table.concat(lines, "\n"))
end

function _M:generateList()
	local list = Module:listModules(self.c_compat.checked)
	self.list = {}
	for i = 1, #list do
		for j, mod in ipairs(list[i].versions) do
			if j > 1 then break end
			if not mod.is_boot and (not mod.show_only_on_cheat or config.settings.cheat) then
				mod.name = tstring{{"font","bold"}, {"color","GOLD"}, mod.name, {"font","normal"}}
				mod.version_txt = ("%d.%d.%d"):format(mod.version[1], mod.version[2], mod.version[3])
				mod.adds = Module:listAddons(mod, true)

				table.insert(self.list, mod)
			end
		end
	end
end

function _M:switch()
	self:generateList()
	self.c_list:setList(self.list)
end

function _M:switchAuto()
	config.settings.no_auto_update_addons = not self.c_auto_update.checked
	game:saveSettings("no_auto_update_addons", ("no_auto_update_addons = %s"):format(config.settings.no_auto_update_addons and "true" or "false"))
end

function _M:unload()
	game:grabAddons()
end
