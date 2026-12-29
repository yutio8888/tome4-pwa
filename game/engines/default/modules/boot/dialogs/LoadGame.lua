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
local TreeList = require "engine.ui.TreeList"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local Checkbox = require "engine.ui.Checkbox"
local Savefile = require "engine.Savefile"
local Downloader = require "engine.dialogs.Downloader"

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function sanitizeDisplayName(name)
	return tostring(name or ""):gsub("#", "＃")
end

local function getMobileLoadGameDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea()) or nil
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 600)
	local pad_x = math.min(math.max(12, math.floor(dp_fn(20))), math.floor(sw * 0.06))
	local pad_y = math.min(math.max(8, math.floor(dp_fn(12))), math.floor(sh * 0.05))
	local dw = math.max(1, math.floor(sw - pad_x * 2))
	local dh = math.max(1, math.floor(sh - pad_y * 2))
	return dw, dh, sw, sh
end

local function fitFooterButtons(buttons, max_w, gap)
	local n = #buttons
	if n == 0 then return end
	local total = gap * math.max(0, n - 1)
	for _, b in ipairs(buttons) do
		if b.force_w then
			b.force_w = nil
			b:generate()
		end
		total = total + (b.w or 0)
	end
	if total <= max_w then return end
	local avail = math.max(n * 18, max_w - gap * math.max(0, n - 1))
	local fixed = {}
	local rem_w, rem_cnt = avail, n
	while rem_cnt > 0 do
		local share = math.floor(rem_w / rem_cnt)
		local changed = false
		for i, b in ipairs(buttons) do
			if not fixed[i] and (b.w or 0) <= share then
				fixed[i] = true
				rem_w = rem_w - (b.w or 0)
				rem_cnt = rem_cnt - 1
				changed = true
			end
		end
		if not changed then
			for i, b in ipairs(buttons) do
				if not fixed[i] then
					b.force_w = math.max(2, share - 16)
					if b.generate then b:generate() end
				end
			end
			break
		end
	end
end

function _M:_refreshMobileZones(right_w, desc_h)
	if not self.tree then return end
	for _, mod_node in ipairs(self.tree) do
		if mod_node._zone_text ~= nil then
			mod_node.zone = Textzone.new{width=right_w, height=desc_h, scrollbar=true, text=mod_node._zone_text}
		end
		for _, save in ipairs(mod_node.nodes or {}) do
			if save._zone_text ~= nil then
				save.zone = Textzone.new{width=right_w, height=desc_h, scrollbar=true, text=save._zone_text}
			end
		end
	end
end

local function makeMobileFittedCheckbox(opts, compact_title, max_w)
	local cb = Checkbox.new(opts)
	if (cb.w or 0) <= max_w then return cb end
	if compact_title and compact_title ~= opts.title then
		local c2 = table.clone(opts)
		c2.title = compact_title
		cb = Checkbox.new(c2)
		if (cb.w or 0) <= max_w then return cb end
	end
	local base = compact_title or opts.title or ""
	local chars = {}
	local i, n = 1, #base
	while i <= n do
		local b = base:byte(i)
		local clen = (b >= 0xF0 and 4) or (b >= 0xE0 and 3) or (b >= 0xC0 and 2) or 1
		chars[#chars + 1] = base:sub(i, math.min(n, i + clen - 1))
		i = i + clen
	end
	while #chars > 1 and (cb.w or 0) > max_w do
		chars[#chars] = nil
		cb.title = table.concat(chars) .. "..."
		cb:generate()
	end
	return cb
end

function _M:_buildMobileLayout(force_compat, is_reflow)
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = (self.iw < 380) and 4 or 8
	local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(28, math.floor(self.ih * 0.24)))
	local compat_checked = (is_reflow and self.c_compat) and self.c_compat.checked or force_compat
	local force_addons_checked = (is_reflow and self.c_force_addons) and self.c_force_addons.checked or false

	self.c_play = Button.new{text=_t"  Play!  ", height=btn_h, fct=function(text) self:playSave() end}
	self.c_delete = Button.new{text=_t"Delete", height=btn_h, fct=function(text) self:deleteSave() end}
	self.b_close = Button.new{text=mtr("Close", "关闭"), height=btn_h, fct=function()
		if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
	end}
	fitFooterButtons({ self.c_play, self.c_delete, self.b_close }, self.iw, gap)

	local m_footer_h = math.max(self.c_play.h or btn_h, self.c_delete.h or btn_h, self.b_close.h or btn_h) + gap

	local sep_probe = Separator.new{dir="horizontal", size=20}
	local sep_w = sep_probe.w or 4
	local sep_slot = math.max(sep_w + gap, 8)
	local avail_w = math.max(40, self.iw - sep_slot)
	local left_w = math.max(20, math.floor(avail_w * 0.42))
	local right_w = math.max(20, avail_w - left_w)

	self.c_compat = makeMobileFittedCheckbox(
		{default=compat_checked, width=left_w, title=_t"Show older versions", on_change=function() self:switch() end},
		mtr("Older versions", "旧版本"),
		self.iw
	)
	self.c_force_addons = makeMobileFittedCheckbox(
		{default=force_addons_checked, width=left_w, title=_t"Ignore unloadable addons"},
		mtr("Ignore bad addons", "忽略异常插件"),
		self.iw
	)
	local show_force_addons = __module_extra_info and __module_extra_info.show_ignore_addons_not_loading and true or false
	local m_cb_h = self.c_compat.h + (show_force_addons and (self.c_force_addons.h + 4) or 0) + 4
	local m_cb_w = math.max(self.c_compat.w or 0, show_force_addons and (self.c_force_addons.w or 0) or 0)
	local cb_spans_both = (m_cb_w > left_w)
	local tree_h = math.max(40, self.ih - m_footer_h - m_cb_h)
	local desc_h = math.max(40, self.ih - m_footer_h - (cb_spans_both and m_cb_h or 0))
	self._mobile_footer_h = m_footer_h
	self._mobile_desc_h = desc_h
	self.c_desc = Textzone.new{width=right_w, height=desc_h, scrollbar=true, text=""}

	if not is_reflow or not self.tree then
		self:generateList()
		self.save_sel = nil
	else
		self:_refreshMobileZones(right_w, desc_h)
	end

	self._suppress_select = true
	self.c_tree = TreeList.new{width=left_w, height=tree_h, scrollbar=true, click_select=true, columns={
		{width=100, display_prop=function(item)
			if item.nodes then return item.name end
			return sanitizeDisplayName(item.name)
		end},
	}, tree=self.tree,
		fct=function(item)
			if self.is_mobile and item and item.nodes then return end
			if not self.is_mobile and self.save_sel == item then self:playSave() end
			if self.save_sel then self.save_sel.color = nil self.c_tree:drawItem(self.save_sel) end
			item.color = function() return colors.simple(colors.LIGHT_GREEN) end
			self.save_sel = item
			self.c_tree:drawItem(item)
			self:toggleDisplay(self.c_play, item.usable and true or false)
			self:toggleDisplay(self.c_delete, (not self.is_mobile or item.base_name ~= nil) and true or false)
		end,
		select=function(item, sel)
			if self._suppress_select then return end
			self:select(item)
		end,
	}
	self._suppress_select = false

	local sep_h = math.max(20, math.min(tree_h, desc_h) - 6)
	local sep = Separator.new{dir="horizontal", size=sep_h}
	local sep_x = left_w + math.max(0, math.floor((sep_slot - (sep.w or sep_w)) / 2))
	local show_play = (self.save_sel and self.save_sel.usable) and true or false
	local show_delete = (self.save_sel and self.save_sel.base_name ~= nil) and true or false
	local uis = {
		{left=0, top=0, ui=self.c_tree},
		{right=0, top=0, ui=self.c_desc},
		{right=(self.b_close.w or 0) + gap, bottom=0, ui=self.c_delete, hidden=not show_delete},
		{left=0, bottom=0, ui=self.c_play, hidden=not show_play},
		{left=sep_x, top=3, ui=sep},
		{right=0, bottom=0, ui=self.b_close},
	}
	if show_force_addons then
		uis[#uis+1] = {left=0, bottom=m_footer_h + self.c_force_addons.h + 4, ui=self.c_compat}
		uis[#uis+1] = {left=0, bottom=m_footer_h, ui=self.c_force_addons}
	else
		uis[#uis+1] = {left=0, bottom=m_footer_h, ui=self.c_compat}
	end
	self:loadUI(uis)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileLoadGameDims()
	local dp_fn = (util and util.dp) or function(v) return v end
	local cur_dp = math.floor(dp_fn(100))
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	self:resize(dw, dh, true, false)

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
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h
		or cur_dp ~= self._last_layout_dp or overflow then
		local prev_save = self.save_sel
		local prev_cur = self.cur_sel
		local prev_sel = self.c_tree and self.c_tree.sel or nil
		local prev_scroll = self.c_tree and self.c_tree.scrollbar and self.c_tree.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(self.c_compat and self.c_compat.checked or false, true)
		self:setFocus(self.c_tree)
		self:setupUI(false, false)
		self.save_sel = prev_save
		self.cur_sel = prev_cur
		if prev_cur and prev_cur.zone and self.uis and self.uis[2] then
			self.uis[2].ui = prev_cur.zone
			self:_layoutUIs(3, true)
		end
		if self.c_tree then
			if prev_sel and self.c_tree.list and prev_sel >= 1 and prev_sel <= #self.c_tree.list then
				self.c_tree.sel = prev_sel
				self.c_tree.old_sel = prev_sel
			end
			if prev_scroll and self.c_tree.scrollbar then
				self.c_tree.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_tree.scrollbar.max or 0))
			end
		end
		self:toggleDisplay(self.c_play, (self.save_sel and self.save_sel.usable) and true or false)
		self:toggleDisplay(self.c_delete, (self.save_sel and self.save_sel.base_name ~= nil) and true or false)
		self:toggleDisplay(self.b_close, true)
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

function _M:init(force_compat)
	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.is_mobile = mobile
	self._suppress_select = false
	if mobile then
		local dw, dh, sw, sh = getMobileLoadGameDims()
		self._last_safe_w, self._last_safe_h = sw, sh
		Dialog.init(self, _t"Load Game", dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
			self:resize(self.w, self.h, true, true)
		end
		self:_buildMobileLayout(force_compat, false)
	else
		Dialog.init(self, _t"Load Game", game.w * 0.8, game.h * 0.8)

		local left_w = math.floor(self.iw / 3 - 10)
		local right_w = math.floor(self.iw / 3 * 2 - 10)

		self.c_compat = Checkbox.new{default=force_compat, width=math.floor(self.iw / 3 - 40), title=_t"Show older versions", on_change=function() self:switch() end}
		self.c_force_addons = Checkbox.new{default=false, width=math.floor(self.iw / 3 - 40), title=_t"Ignore unloadable addons"}
		self.c_play = Button.new{text=_t"  Play!  ", fct=function(text) self:playSave() end}
		self.c_delete = Button.new{text=_t"Delete", fct=function(text) self:deleteSave() end}
		local desc_h = self.ih - self.c_delete.h - 10
		local tree_h = self.ih
		self._mobile_footer_h = 0
		self._mobile_desc_h = desc_h
		self.c_desc = Textzone.new{width=right_w, height=desc_h, text=""}

		self:generateList()

		self.save_sel = nil
		self.c_tree = TreeList.new{width=left_w, height=tree_h, scrollbar=true, click_select=false, columns={
			{width=100, display_prop="name"},
		}, tree=self.tree,
			fct=function(item)
				if self.save_sel == item then self:playSave() end
				if self.save_sel then self.save_sel.color = nil self.c_tree:drawItem(self.save_sel) end
				item.color = function() return colors.simple(colors.LIGHT_GREEN) end
				self.save_sel = item
				self.c_tree:drawItem(item)
				self:toggleDisplay(self.c_play, item.usable and true or false)
				self:toggleDisplay(self.c_delete, true)
			end,
			select=function(item, sel)
				if self._suppress_select then return end
				self:select(item)
			end,
		}

		local sep = Separator.new{dir="horizontal", size=math.max(20, self.ih - 10)}
		local uis = {
			{left=0, top=0, ui=self.c_tree},
			{left=self.c_tree.w+sep.w, top=0, ui=self.c_desc},
			{right=0, bottom=0, ui=self.c_delete, hidden=true},
			{left=0, bottom=0, ui=self.c_play, hidden=true},
			{left=self.c_tree.w + 5, top=5, ui=sep},
		}
		if __module_extra_info.show_ignore_addons_not_loading then
			uis[#uis+1] = {left=self.c_tree.w - self.c_compat.w, bottom=self.c_force_addons.h, ui=self.c_compat}
			uis[#uis+1] = {left=self.c_tree.w - self.c_force_addons.w, bottom=0, ui=self.c_force_addons}
		else
			uis[#uis+1] = {left=self.c_tree.w - self.c_compat.w, bottom=0, ui=self.c_compat}
		end
		self:loadUI(uis)
	end
	self:setFocus(self.c_tree)
	self:setupUI(false, not mobile)

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M.resolveSaveCandidate(list, m, save, allow_compat, mod_addons_cache)
	if not m or m.is_boot or not save then return nil end
	local mod_string = ("%s-%d.%d.%d"):format(
		m.short_name,
		save.module_version and save.module_version[1] or -1,
		save.module_version and save.module_version[2] or -1,
		save.module_version and save.module_version[3] or -1
	)
	local mod = list and list[mod_string] or nil
	local version_same = mod ~= nil
	if not mod and save.module_version and m.versions and m.versions[1] and m.versions[1].version and engine.version_patch_same(m.versions[1].version, save.module_version) then
		mod = m.versions[1]
		version_same = true
	end
	if not mod and allow_compat and m.versions and m.versions[1] then
		mod = m.versions[1]
		version_same = false
	end
	if not mod or not save.loadable then return nil end

	mod_addons_cache = mod_addons_cache or {}
	local laddons = mod_addons_cache[mod]
	if not laddons then
		laddons = table.reversekey(Module:listAddons(mod, true), "short_name")
		mod_addons_cache[mod] = laddons
	end
	local addons_display = {}
	local usable = true
	for _, add in ipairs(save.addons or {}) do
		if laddons[add] then
			addons_display[#addons_display + 1] = "#LIGHT_GREEN#" .. add .. "#WHITE#"
		else
			addons_display[#addons_display + 1] = "#LIGHT_RED#" .. add .. "#WHITE#"
			usable = false
		end
	end

	local version_compatible = version_same
	if not version_compatible and mod.version_string and engine.version_from_string and engine.version_patch_same then
		local save_v = engine.version_from_string(mod_string)
		local save_m = engine.version_from_string(mod.version_string)
		version_compatible = engine.version_patch_same(save_m, save_v) or save_m.name ~= save_v.name
	end

	return {
		mod = mod,
		mod_short_name = m.short_name,
		module_string = mod_string,
		base_name = save.short_name or save.base_name,
		name = save.name or save.short_name or save.base_name or "",
		timestamp = tonumber(save.timestamp) or 0,
		cheat = save.cheat,
		usable = usable,
		version_compatible = version_compatible,
		addons_display = addons_display,
		save = save,
	}
end

function _M.findLiveSave(identity, allow_compat, opts)
	if type(identity) ~= "table" or not identity.base_name then return nil end
	opts = opts or {}
	local ok, list = pcall(function()
		return Module:listSavefiles(allow_compat and true or false)
	end)
	if not ok or type(list) ~= "table" then return nil end
	local want_mod = identity.mod_short_name or (identity.mod and identity.mod.short_name)
	local want_base = identity.base_name
	local want_name = identity.name
	local mod_addons_cache = {}
	for _, m in ipairs(list) do
		if m and not m.is_boot and (not want_mod or m.short_name == want_mod) and type(m.savefiles) == "table" then
			for _, save in ipairs(m.savefiles) do
				local sbase = save and (save.short_name or save.base_name)
				if sbase == want_base and (not want_name or not save.name or save.name == want_name) then
					if opts.for_delete then
						local mod_string = ("%s-%d.%d.%d"):format(
							m.short_name,
							save.module_version and save.module_version[1] or -1,
							save.module_version and save.module_version[2] or -1,
							save.module_version and save.module_version[3] or -1
						)
						local mod = list[mod_string] or (m.versions and m.versions[1])
						if mod then
							return {
								mod = mod,
								mod_short_name = m.short_name,
								base_name = sbase,
								name = save.name or sbase,
								save = save,
							}
						end
					else
						local cand = _M.resolveSaveCandidate(list, m, save, allow_compat, mod_addons_cache)
						if cand then
							if not opts.require_compatible or (cand.usable and cand.version_compatible) then
								return cand
							end
						end
					end
				end
			end
		end
	end
	return nil
end

function _M.findLatestCompatibleSave()
	local ok, list = pcall(function()
		return Module:listSavefiles(false)
	end)
	if not ok or type(list) ~= "table" then return nil end
	local best = nil
	local mod_addons_cache = {}
	for _, m in ipairs(list) do
		if m and not m.is_boot and type(m.savefiles) == "table" then
			for _, save in ipairs(m.savefiles) do
				local cand = _M.resolveSaveCandidate(list, m, save, false, mod_addons_cache)
				if cand and cand.usable and cand.version_compatible then
					if not best or cand.timestamp > best.timestamp then
						best = cand
					end
				end
			end
		end
	end
	return best
end

function _M:captureSaveIdentity(item)
	if not item then return nil end
	return {
		mod_short_name = item.mod_short_name or (item.mod and item.mod.short_name),
		base_name = item.base_name or item.short_name,
		name = item.name,
	}
end

function _M:generateList()
	local list = Module:listSavefiles(self.c_compat.checked)
	self.tree = {}
	local found = false
	for i = #list, 1, -1 do
		local m = list[i]
		if m.is_boot then table.remove(list, i) m.savefiles={} end

		local nodes = {}
		local mod_addons = {}

		for j, save in ipairs(m.savefiles) do
			local mod_string = ("%s-%d.%d.%d"):format(m.short_name, save.module_version and save.module_version[1] or -1, save.module_version and save.module_version[2] or -1, save.module_version and save.module_version[3] or -1)
			save.module_string = mod_string
			local cand = _M.resolveSaveCandidate(list, m, save, self.c_compat.checked, mod_addons)
			if cand then
				local mod = cand.mod
				local addons = cand.addons_display
				save.usable = cand.usable
				save.mod = mod
				save.mod_short_name = m.short_name
				save.base_name = save.short_name
				local display_save_name = self.is_mobile and sanitizeDisplayName(save.name) or save.name
				local zone_text = ("#{bold}##GOLD#%s: %s#WHITE##{normal}#\nGame version: %d.%d.%d\nRequires addons: %s\n\n%s"):tformat(mod.long_name, display_save_name, save.module_version and save.module_version[1] or -1, save.module_version and save.module_version[2] or -1, save.module_version and save.module_version[3] or -1, save.addons and table.concat(addons, ", ") or "none", save.description)
				save._zone_text = zone_text
				save.zone = Textzone.new{
					width=self.c_desc.w,
					height=self.c_desc.h,
					scrollbar=self.is_mobile and true or nil,
					text=zone_text
				}
				if save.screenshot then
					local w, h = save.screenshot:getSize()
					save.screenshot = { save.screenshot:glTexture() }
					save.screenshot.w, save.screenshot.h = w, h
				end
				table.insert(nodes, save)
				table.sort(nodes, function(a, b) return (a.timestamp or 0) > (b.timestamp or 0) end)
				found = true
			end
		end

		if #nodes > 0 then
			local mod = m.versions[1]
			local mod_zone_text = "#{bold}##GOLD#"..mod.long_name.."#WHITE##{normal}#\n\n"..mod.description
			table.insert(self.tree, {
				name=tstring{{"font","bold"}, {"color","GOLD"}, mod.name, {"font","normal"}},
				fct=function() end,
				shown=true,
				nodes=nodes,
				_zone_text = mod_zone_text,
				zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, scrollbar=self.is_mobile and true or nil, text=mod_zone_text}
			})
		end
	end
end

function _M:switch()
	if not self.is_mobile then
		self:generateList()
		self.c_tree.tree = self.tree
		self.c_tree:generate()
		return
	end
	self._suppress_select = true
	local ok, err = pcall(function()
		self:generateList()
		self.c_tree.tree = self.tree
		self.c_tree:generate()
	end)
	self._suppress_select = false
	if self.c_tree then self.c_tree.old_sel = self.c_tree.sel end
	self.save_sel = nil
	self:toggleDisplay(self.c_play, false)
	self:toggleDisplay(self.c_delete, false)
	if not ok then print("[LoadGame] switch error:", tostring(err)) end
end

function _M:on_focus(id, ui)
	if self.focus_ui and self.focus_ui.ui == self.c_tree then
		self:select(self.cur_sel)
	else
		self:select(self.save_sel)
	end
end

function _M:select(item)
	if item and self.uis[2] then
		self.uis[2].ui = item.zone
		self.cur_sel = item
	else
		self.cur_sel = nil
	end
end

function _M:innerDisplay(x, y, nb_keyframes)
	if not self.cur_sel or not self.cur_sel.screenshot then return end
	local s = self.cur_sel.screenshot
	local r = s.w / s.h
	local w = math.min(s.w, self.c_desc.w - 20)
	local h = w / r
	local bottom_limit = self.is_mobile and (self._mobile_desc_h or (self.ih - 52)) or self.ih
	local max_ss_h = self.is_mobile and math.min(bottom_limit / 1.7, math.max(80, bottom_limit - 160)) or (self.ih / 1.7)
	h = math.min(h, max_ss_h)
	w = h * r
	local sy = self.is_mobile and (y + (self.iy or 0) + bottom_limit - h - 8) or (y + self.ih - h - 20)
	s[1]:toScreenFull(x + self.ix + self.iw - self.c_desc.w + 10, sy, w, h, s[2] * w / s.w, s[3] * h / s.h)
end

function _M:playSave(ignore_mod_compat, captured_id)
	if self.is_mobile then
		local target_id = captured_id or self:captureSaveIdentity(self.save_sel)
		if not target_id or not target_id.base_name then return end
		local live = _M.findLiveSave(target_id, self.c_compat.checked)
		if not live or not live.mod or not live.base_name then
			self:switch()
			Dialog:simplePopup(_t"Load Game", _t"The selected savefile is no longer available.")
			return
		end
		if not live.usable and not self.c_force_addons.checked then
			self:switch()
			Dialog:simplePopup(_t"Load Game", _t"The selected savefile requires missing addons.")
			return
		end
		local save_v = engine.version_from_string(live.module_string)
		local save_m = engine.version_from_string(live.mod.version_string)
		if not ignore_mod_compat and not engine.version_patch_same(save_m, save_v) and save_m.name == save_v.name then
			local howgrabold = _t"You can simply grab an older version of the game from where you downloaded it."
			if core.steam then
				howgrabold = _t[[You can downgrade the version by selecting it in the Steam's "Beta" properties of the game.]]
			end
			Dialog:yesnoLongPopup(_t"Original game version not found", ("This savefile was created with game version %s. You can try loading it with the current version if you wish but it is recommended you play it with the old version to ensure compatibility\n%s"):tformat(live.module_string, howgrabold), 500, function(ret)
				if not ret then
					self:playSave(true, target_id)
				end
			end, _t"Cancel", _t"Run with newer version", true)
			return
		end
		local function launchLive(require_recheck)
			local cur = live
			if require_recheck then
				cur = _M.findLiveSave(target_id, self.c_compat.checked)
			end
			if not cur or not cur.mod or not cur.base_name or (not cur.usable and not self.c_force_addons.checked) then
				self:switch()
				Dialog:simplePopup(_t"Load Game", _t"The selected savefile is no longer available.")
				return
			end
			local extra_info = nil
			if self.c_force_addons.checked then extra_info = "ignore_addons_not_loading=true" end
			Module:instanciate(cur.mod, cur.base_name, false, nil, extra_info)
		end
		if config.settings.cheat and not live.cheat then
			Dialog:yesnoPopup(_t"Developer Mode", _t"#LIGHT_RED#WARNING: #LAST#Loading a savefile while in developer mode will permanently invalidate it. Proceed?", function(ret)
				if not ret then launchLive(true) end
			end, _t"Cancel", _t"Load anyway", true)
		else
			launchLive(false)
		end
		return
	end

	if not self.save_sel then return end

	local save_v = engine.version_from_string(self.save_sel.module_string)
	local save_m = engine.version_from_string(self.save_sel.mod.version_string)
	if not ignore_mod_compat and not engine.version_patch_same(save_m, save_v) and save_m.name == save_v.name then
		local howgrabold = _t"You can simply grab an older version of the game from where you downloaded it."
		if core.steam then
			howgrabold = _t[[You can downgrade the version by selecting it in the Steam's "Beta" properties of the game.]]
		end
		Dialog:yesnoLongPopup(_t"Original game version not found", ("This savefile was created with game version %s. You can try loading it with the current version if you wish but it is recommended you play it with the old version to ensure compatibility\n%s"):tformat(self.save_sel.module_string, howgrabold), 500, function(ret)
			if ret then
			else
				self:playSave(true)
			end
		end, _t"Cancel", _t"Run with newer version", true)
		return
	end

	if config.settings.cheat and not self.save_sel.cheat then
		Dialog:yesnoPopup(_t"Developer Mode", _t"#LIGHT_RED#WARNING: #LAST#Loading a savefile while in developer mode will permanently invalidate it. Proceed?", function(ret) if not ret then
			Module:instanciate(self.save_sel.mod, self.save_sel.base_name, false)
		end end, _t"Cancel", _t"Load anyway", true)
	else
		local extra_info = nil
		if self.c_force_addons.checked then extra_info = "ignore_addons_not_loading=true" end
		Module:instanciate(self.save_sel.mod, self.save_sel.base_name, false, nil, extra_info)
	end
end

function _M:deleteSave()
	if self.is_mobile then
		if not self.save_sel or not self.save_sel.base_name then return end
		local target_id = self:captureSaveIdentity(self.save_sel)
		if not target_id or not target_id.base_name then return end
		local display_name = sanitizeDisplayName(target_id.name or target_id.base_name)
		Dialog:yesnoPopup(_t"Delete savefile", ("Really delete #{bold}##GOLD#%s#WHITE##{normal}#"):tformat(display_name), function(ret)
			if not ret then return end
			local live = _M.findLiveSave(target_id, self.c_compat.checked, { for_delete = true })
			if not live or not live.mod or not live.base_name then
				self:switch()
				Dialog:simplePopup(_t"Delete savefile", _t"The selected savefile is no longer available.")
				return
			end
			local base = Module:setupWrite(live.mod)
			local save = Savefile.new(live.base_name)
			save:delete()
			save:close()
			fs.umount(base)

			game.save_list = Module:listSavefiles()

			local d = new()
			d.__showup = false
			game:replaceDialog(self, d)
		end, _t"Delete", _t"Cancel")
		return
	end

	if not self.save_sel then return end

	Dialog:yesnoPopup(_t"Delete savefile", ("Really delete #{bold}##GOLD#%s#WHITE##{normal}#"):tformat(self.cur_sel.name), function(ret)
		if ret then
			local base = Module:setupWrite(self.save_sel.mod)
			local save = Savefile.new(self.save_sel.base_name)
			save:delete()
			save:close()
			fs.umount(base)

			game.save_list = Module:listSavefiles()

			local d = new()
			d.__showup = false
			game:replaceDialog(self, d)
		end
	end, _t"Delete", _t"Cancel")
end

function _M:installOldGame(version_string)
	if not core.webview then return end
	print("[OLD MODULE] checking for install", version_string)

	local dls = {}
	-- Later on we can request the server for a list, but heh
	if version_string == "tome-1.2.5" then
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.2.5-gfx.team", name="tome-1.2.5-gfx.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.2.5-music.team", name="tome-1.2.5-music.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.2.5.team", name="tome-1.2.5.team"}
	elseif version_string == "tome-1.3.3" then
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.3.3-gfx.team", name="tome-1.3.3-gfx.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.3.3-music.team", name="tome-1.3.3-music.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.3.3.team", name="tome-1.3.3.team"}
	elseif version_string == "tome-1.4.9" then
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.4.9-gfx.team", name="tome-1.4.9-gfx.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.4.9-music.team", name="tome-1.4.9-music.team"}
		dls[#dls+1] = {url="https://te4.org/dl/modules/tome/tome-1.4.9.team", name="tome-1.4.9.team"}
	end

	if #dls == 0 then
		Dialog:simplePopup(_t"Old game data", _t"No data available for this game version.")
		return
	end

	local co co = coroutine.create(function()
	local all_ok = true
	for i, dl in ipairs(dls) do
		local modfile = "/modules/"..dl.name
		print("[OLD MODULE] download file from", dl.url, "to", modfile)
		local d = Downloader.new{title=_t"Downloading old game data: #LIGHT_GREEN#"..dl.name, co=co, dest=modfile..".tmp", url=dl.url, allow_downloads={modules=true}}
		local ok = d:start()
		if ok then
			local wdir = fs.getWritePath()
			local _, _, dir, name = modfile:find("(.+/)([^/]+)$")
			if dir then
				fs.setWritePath(fs.getRealPath(dir))
				fs.delete(name)
				fs.rename(name..".tmp", name)
				fs.setWritePath(wdir)
			end
		else all_ok = false
		end
	end
	if all_ok then Dialog:simplePopup(_t"Old game data", ("Old game data for %s correctly installed. You can now play."):tformat(version_string)) self:regen()
	else Dialog:simplePopup(_t"Old game data", _t"Failed to install.") end
	end)
	print(coroutine.resume(co))
end

function _M:regen()
	local d = new(self.c_compat.checked)
	d.__showup = false
	game:replaceDialog(self, d)
	self.next_dialog = d
end
