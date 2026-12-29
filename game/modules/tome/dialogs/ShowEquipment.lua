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
local Button = require "engine.ui.Button"
local EquipDoll = require "engine.ui.EquipDoll"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Tab = require "engine.ui.Tab"
local ok_mc, MobileCompare = pcall(require, "mod.class.uiset.MobileCompare")
if not ok_mc then MobileCompare = require "class.uiset.MobileCompare" end

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

local function getMobileEquipDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea()) or (util and util.getSafeArea and util.getSafeArea())
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x = math.min(math.max(12, math.floor(dp_fn(18))), math.floor(sw * 0.06))
	local pad_y = math.min(math.max(8, math.floor(dp_fn(12))), math.floor(sh * 0.05))
	local dw = math.min(sw, math.max(240, math.floor(sw - pad_x * 2)))
	local dh = math.min(sh, math.max(180, math.floor(sh - pad_y * 2)))
	return dw, dh, sw, sh
end

local function clampThreeButtons(b1, b2, b3, max_total_w, gap)
	if not (b1 and b2 and b3) then return end
	if (b1.w or 0) + (b2.w or 0) + (b3.w or 0) + gap * 2 <= max_total_w then return end
	local each = math.max(1, math.floor((max_total_w - gap * 2) / 3))
	local rem = math.max(1, max_total_w - gap * 2 - each * 2)
	b1.force_w = math.max(1, each - 16)
	b2.force_w = math.max(1, each - 16)
	b3.force_w = math.max(1, rem - 16)
	if b1.generate then b1:generate() end
	if b2.generate then b2:generate() end
	if b3.generate then b3:generate() end
end

function _M:init(title, actor, filter, action)
	self.actor = actor
	self.filter = filter
	self.action = action
	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	if self.is_mobile then
		self.mobile_compare = true
		local dw, dh, sw, sh = getMobileEquipDims()
		Dialog.init(self, title or _t"Equipment", dw, dh)
		if self.resize then
			self:resize(self.w, self.h, true, true)
			self._desired_w = self.w
			self._desired_h = self.h
		end
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout()
		self:setupUI()
		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
		if self.c_doll and self.c_doll.getItem then
			local o, inven, idx = self.c_doll:getItem()
			local candidate = { item = idx, inven = inven, object = o }
			if self:_isMobileEquipItemAllowed(candidate) then
				self:select(candidate, true)
			else
				self:select(self:_findFirstAllowedMobileEquipItem(), true)
			end
		end
	else
		Dialog.init(self, title or _t"Equipment", math.max(800, game.w * 0.8), math.max(600, game.h * 0.8))

		self.c_main_set = Tab.new{title=_t"Main Set", default=not actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("main") end end}
		self.c_off_set = Tab.new{title=_t"Off Set", default=actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("off") end end}

		self.c_doll = EquipDoll.new{actor=actor, drag_enable=true, filter=filter,
			fct=function(item) self:use(item) end,
			on_select=function(ui, inven, item, o) self:select{item=item, object=o} end
		}

		local vsep = Separator.new{dir="horizontal", size=self.ih - 10}
		self.c_desc = TextzoneList.new{width=self.iw - self.c_doll.w - vsep.w, height=self.ih, no_color_bleed=true}

		self:loadUI{
			{left=0, top=0, ui=self.c_main_set},
			{left=self.c_main_set, top=0, ui=self.c_off_set},
			{left=0, top=self.c_main_set, ui=self.c_doll},
			{left=self.c_doll, top=5, ui=vsep},
			{left=vsep, right=0, top=0, ui=self.c_desc},
		}
		self:setFocus(self.c_doll)
		self:setupUI()
		if self.c_doll and self.c_doll.getItem then
			local o, inven, idx = self.c_doll:getItem()
			if o and inven and idx and inven[idx] == o then
				self:select({ item = idx, inven = inven, object = o }, true)
			end
		end
	end

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if self.list and self.list.chars[c] then
				self:use(self.list[self.list.chars[c]])
			end
		end,
	}
	self.key:addBinds{
		ACCEPT = function()
--			self:use(self.c_list.list[self.c_list.sel])
		end,
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:_buildMobileLayout()
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = math.max(2, math.min(6, math.floor(dp_fn(6))))
	local req_btn_h = math.min(math.max(38, math.floor(dp_fn(44))), math.max(34, math.floor((self.ih or 240) * 0.25)))
	local act_w = math.max(24, math.min(math.floor(dp_fn(108)), math.floor((self.iw - gap * 2) / 3)))
	self._mobile_compare_compact = (act_w < 84)

	self.b_mobile_compare = Button.new{text=self:getMobileCompareText(), width=math.max(1, act_w - 16), height=req_btn_h, fct=function() self:toggleMobileCompare() end}
	self.b_mobile_select = Button.new{text=mtr("Select", "选择"), width=math.max(1, act_w - 16), height=req_btn_h, disabled=not (self.cur_item and self.cur_item.object), fct=function()
		if self.cur_item and self.cur_item.object then self:use(self.cur_item) end
	end}
	self.b_mobile_cancel = Button.new{text=mtr("Cancel", "取消"), width=math.max(1, act_w - 16), height=req_btn_h, fct=function() game:unregisterDialog(self) end}
	clampThreeButtons(self.b_mobile_compare, self.b_mobile_select, self.b_mobile_cancel, self.iw, gap)
	local real_btn_h = math.max(self.b_mobile_compare.h or req_btn_h, self.b_mobile_select.h or req_btn_h, self.b_mobile_cancel.h or req_btn_h)

	local body_h = math.max(1, self.ih - real_btn_h - gap)
	local vsep = Separator.new{dir="horizontal", size=math.max(1, body_h - 6)}
	local max_left_w = math.max(40, math.floor((self.iw - vsep.w) * 0.52))

	local tab_gap = 3
	self.c_main_set = Tab.new{title=_t"Main Set", default=not self.actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("main") end end}
	self.c_off_set = Tab.new{title=_t"Off Set", default=self.actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("off") end end}
	if (self.c_main_set.w or 0) + tab_gap + (self.c_off_set.w or 0) > max_left_w then
		self.c_main_set = Tab.new{title=mtr("Main", "主套"), default=not self.actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("main") end end}
		self.c_off_set = Tab.new{title=mtr("Off", "副套"), default=self.actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("off") end end}
	end

	local tab_h = math.max(self.c_main_set.h or 0, self.c_off_set.h or 0)
	local tab_row_w = (self.c_main_set.w or 0) + tab_gap + (self.c_off_set.w or 0)
	local doll_avail_h = math.max(20, body_h - tab_h - 3)
	local doll_max_w = math.max(40, math.min(max_left_w, math.floor(self.iw * 0.48)))

	local function makeDoll(sc)
		return EquipDoll.new{actor=self.actor, drag_enable=false, filter=self.filter, scale=sc, title=false, no_short_names=true,
			fct=function(item)
				if item and item.object and self._mobile_tapped_item == item.object then
					self:use(item)
				else
					self._mobile_tapped_item = item and item.object or nil
					self:select(item, true)
				end
			end,
			on_select=function(ui, inven, item, o) self:select{item=item, inven=inven, object=o} end,
		}
	end

	local doll_scale = math.max(0.18, math.min(1.0, math.min(doll_avail_h / 620, doll_max_w / 500)))
	self.c_doll = makeDoll(doll_scale)
	if (self.c_doll.w or 0) > doll_max_w or (self.c_doll.h or 0) > doll_avail_h then
		local rw = (self.c_doll.w and self.c_doll.w > 0) and (doll_max_w / self.c_doll.w) or 1
		local rh = (self.c_doll.h and self.c_doll.h > 0) and (doll_avail_h / self.c_doll.h) or 1
		local fit_scale = math.max(0.12, math.min(1.0, doll_scale * math.min(rw, rh) * 0.98))
		if fit_scale < doll_scale - 1e-3 then
			self.c_doll = makeDoll(fit_scale)
		end
	end

	local left_col_w = math.max(self.c_doll.w or 0, tab_row_w)
	left_col_w = math.min(left_col_w, math.max(1, self.iw - vsep.w - 40))
	local desc_w = math.max(1, self.iw - left_col_w - vsep.w)
	self.c_desc = TextzoneList.new{scrollbar=true, focus_check=true, width=desc_w, height=body_h, dest_area={h=body_h}, no_color_bleed=true}

	self:loadUI{
		{left=0, top=0, ui=self.c_main_set},
		{left=(self.c_main_set.w or 0) + tab_gap, top=0, ui=self.c_off_set},
		{left=0, top=tab_h + 3, ui=self.c_doll},
		{left=left_col_w, top=3, ui=vsep},
		{left=left_col_w + vsep.w, top=0, ui=self.c_desc},
		{left=0, bottom=0, ui=self.b_mobile_compare},
		{right=self.b_mobile_cancel.w + gap, bottom=0, ui=self.b_mobile_select},
		{right=0, bottom=0, ui=self.b_mobile_cancel},
	}
	self:setFocus(self.c_doll)
end

function _M:_isMobileEquipItemAllowed(item)
	if not (item and item.object and item.inven and item.item and item.inven[item.item] == item.object) then
		return false
	end
	if self.filter then
		local ok, keep = pcall(self.filter, item.object)
		if not ok or not keep then return false end
	end
	if self.c_doll and type(self.c_doll.uis) == "table" then
		local found = false
		for i = 1, #self.c_doll.uis do
			local f = self.c_doll.uis[i] and self.c_doll.uis[i].ui
			if f and f.inven == item.inven and f.item == item.item then
				found = true
				break
			end
		end
		if not found then return false end
	end
	return true
end

function _M:_findFirstAllowedMobileEquipItem()
	if not (self.c_doll and type(self.c_doll.uis) == "table") then return nil end
	for i = 1, #self.c_doll.uis do
		local f = self.c_doll.uis[i] and self.c_doll.uis[i].ui
		if f and f.inven and f.item then
			local o = f.inven[f.item]
			local cand = { item = f.item, inven = f.inven, object = o }
			if self:_isMobileEquipItemAllowed(cand) then
				return cand
			end
		end
	end
	return nil
end

function _M:_mobileReflow()
	if not self.is_mobile then return false end
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	local dw, dh, sw, sh = getMobileEquipDims()
	self._desired_w = dw
	self._desired_h = dh
	self:resize(dw, dh, true, true)

	local ix, iy = self.ix or 0, self.iy or 0
	local overflow = false
	for _, u in ipairs(self.uis or {}) do
		if u and not u.hidden and u.ui and not u.ui.hide then
			local lx = (u.x ~= nil) and (u.x - ix) or (u.left or 0)
			local ly = (u.y ~= nil) and (u.y - iy) or (u.top or 0)
			local uw, uh = u.ui.w or 0, u.ui.h or 0
			if lx < -1 or ly < -1 or lx + uw > (self.iw or 0) + 1 or ly + uh > (self.ih or 0) + 1 then
				overflow = true
				break
			end
		end
	end

	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h or overflow then
		local prev_item = self.cur_item

		self:_buildMobileLayout()
		self:setupUI(false, false)

		if self:_isMobileEquipItemAllowed(prev_item) then
			self:select(prev_item, true)
		else
			local fallback = nil
			if self.c_doll and self.c_doll.getItem then
				local o, inven, idx = self.c_doll:getItem()
				local cand = { item = idx, inven = inven, object = o }
				if self:_isMobileEquipItemAllowed(cand) then fallback = cand end
			end
			if not fallback then
				fallback = self:_findFirstAllowedMobileEquipItem()
			end
			self:select(fallback, true)
		end

		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
		self._last_safe_w, self._last_safe_h = sw, sh
		return true
	end

	if self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h then
		self:generate()
		if self.uis then self:_layoutUIs(3, true) end
	end
	return true
end
_M._mobile_reflow = _M._mobileReflow

function _M:getMobileCompareText()
	if self._mobile_compare_compact then
		return self.mobile_compare and mtr("Cmp:ON", "比:开") or mtr("Cmp:OFF", "比:关")
	end
	return self.mobile_compare and mtr("Compare: ON", "对比:开") or mtr("Compare: OFF", "对比:关")
end

function _M:toggleMobileCompare()
	if not self.is_mobile then return end
	self.mobile_compare = not self.mobile_compare
	if self.b_mobile_compare then
		self.b_mobile_compare.text = self:getMobileCompareText()
		if self.b_mobile_compare.generate then self.b_mobile_compare:generate() end
	end
	self:select(self.cur_item, true)
end

function _M:switchSets(which)
	if which == "main" and not self.actor.off_weapon_slots then return end
	if which == "off" and self.actor.off_weapon_slots then return end

	self.actor:quickSwitchWeapons()

	self.c_main_set.selected = not self.actor.off_weapon_slots
	self.c_off_set.selected = self.actor.off_weapon_slots

	if self.is_mobile then
		self.cur_item = nil
		self._mobile_tapped_item = nil
		if self.b_mobile_select then self.b_mobile_select.disabled = true end
		if self.c_desc and self.c_desc.erase then self.c_desc:erase() end
		if self.c_doll and self.c_doll.getItem then
			local o, inven, idx = self.c_doll:getItem()
			local cand = { item = idx, inven = inven, object = o }
			if self:_isMobileEquipItemAllowed(cand) then
				self:select(cand, true)
			else
				self:select(self:_findFirstAllowedMobileEquipItem(), true)
			end
		end
	end
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:select(item, force)
	if self.is_mobile then
		if item and item.object and not self:_isMobileEquipItemAllowed(item) then
			item = nil
		end
		self.cur_item = item
		if self.b_mobile_select then
			self.b_mobile_select.disabled = not (item and item.object)
		end
		if not self.c_desc then return end
		if self.c_desc.erase then self.c_desc:erase() end
		if item and item.object then
			local o = item.object
			local cmp_flag = self.mobile_compare and true or false
			local identified = MobileCompare.isObjectIdentifiedSafe(o)
			local desc
			if not identified then
				desc = MobileCompare.buildUnidentifiedDesc(o, self.actor)
			else
				local compare_with = cmp_flag and MobileCompare.getCompareTargets(self.actor, o, true) or nil
				desc = o:getDesc(
					{do_color=true, force_compare=cmp_flag and (compare_with ~= nil)},
					compare_with,
					true,
					self.actor
				)
				if desc and cmp_flag then
					local summary = MobileCompare.buildCompareSummary(self.actor, o, true)
					if summary then
						desc = MobileCompare.prependCompareSummary(desc, summary)
					end
				end
			end
			if desc then
				local metadata = MobileCompare.mobileItemMetadata(o, identified)
				desc = MobileCompare.prependCompareSummary(desc, metadata)
				self.c_desc:switchItem(desc, desc, true)
			end
		end
		return
	end
	if item and self.uis[2] then
		if item.object then
			self.c_desc:switchItem(item, item.object:getDesc({do_color=true}, self.actor:getInven(item.object:wornInven())))
		end
	end
end
function _M:use(item)
	if self.is_mobile then
		if not self:_isMobileEquipItemAllowed(item) then
			self.cur_item = nil
			self._mobile_tapped_item = nil
			if self.b_mobile_select then self.b_mobile_select.disabled = true end
			if self.c_desc and self.c_desc.erase then self.c_desc:erase() end
			return
		end
		self.action(item.object, item.inven, item.item)
		game:unregisterDialog(self)
		return
	end
	if item and item.object then
		self.action(item.object, item.inven, item.item)
	end
	game:unregisterDialog(self)
end
