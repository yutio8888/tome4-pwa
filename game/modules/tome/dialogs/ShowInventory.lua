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
local Inventory = require "engine.ui.Inventory"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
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

local function getMobileInvenDims()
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

function _M:init(title, inven, filter, action, actor)
	self.inven = inven
	self.filter = filter
	self.action = action
	self.actor = actor
	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	if self.is_mobile then
		self.mobile_compare = true
		local dw, dh, sw, sh = getMobileInvenDims()
		Dialog.init(self, title or _t"Inventory", dw, dh)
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
		if self.c_inven and self.c_inven.c_inven then
			self.c_inven.c_inven.prevclick = nil
			self.c_inven.c_inven.prevclick_item = nil
		end
		if self.c_inven.c_inven and self.c_inven.c_inven.list and self.c_inven.c_inven.list[self.c_inven.c_inven.sel] then
			self:select(self.c_inven.c_inven.list[self.c_inven.c_inven.sel], true)
		end
	else
		Dialog.init(self, title or _t"Inventory", math.max(800, game.w * 0.8), math.max(600, game.h * 0.8))

		local vsep = Separator.new{dir="horizontal", size=self.ih - 10}
		self.c_desc = TextzoneList.new{scrollbar = true, width=math.floor(self.iw / 2 - vsep.w / 2), height=self.ih}

		self.c_inven = Inventory.new{actor=actor, inven=inven, filter=filter, width=math.floor(self.iw / 2 - vsep.w / 2), height=self.ih - 10,
			fct=function(item, sel, button, event) self:use(item, button, event) end,
			select=function(item, force) self:select(item, force) end,
			select_tab=function(item) self:select(item) end,
		}

		self.c_inven.c_inven.on_focus_change = function(ui_self, status) if status == true then game.tooltip:erase() end end

		self.key.any_key = function(sym)
			-- Control resets the tooltip
			if sym == self.key._LCTRL or sym == self.key._RCTRL then
				local ctrl = core.key.modState("ctrl")
				if self.prev_ctrl ~= ctrl then self:select(self.cur_item, true) end
				self.prev_ctrl = ctrl
			end
		end

		self:loadUI{
			{left=0, top=0, ui=self.c_inven},
			{right=0, top=0, ui=self.c_desc},
			{hcenter=0, top=5, ui=vsep},
		}
		self:setFocus(self.c_inven)
		self:setupUI()
	end

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if self.focus_ui and self.focus_ui.ui == self.c_inven then
				self.c_inven:keyTrigger(c)
			end
		end,
	}
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:_buildMobileLayout()
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = math.max(2, math.min(6, math.floor(dp_fn(6))))
	local req_btn_h = math.min(math.max(38, math.floor(dp_fn(44))), math.max(34, math.floor((self.ih or 240) * 0.25)))
	local act_w = math.min(math.floor(dp_fn(108)), math.floor((self.iw - gap * 2) / 3))
	act_w = math.max(24, act_w)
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
	local avail_w = math.max(2, self.iw - vsep.w)
	local half_w = math.max(1, math.floor(avail_w / 2))
	local desc_w = math.max(1, avail_w - half_w)

	self.c_desc = TextzoneList.new{scrollbar = true, focus_check = true, width=desc_w, height=body_h, dest_area={h=body_h}}
	self.c_inven = MobileCompare.newMobileInventory{actor=self.actor, stat_actor=self.actor, inven=self.inven, filter=self.filter, width=half_w, height=body_h,
		inventory_tiers = true, previous_bag = self.c_inven,
		click_select = true,
		mobile_preview = function(item) return self.cur_item == item end,
		default_last_tabs = "all",
		fct=function(item, sel, button, event)
			if item == self.cur_item then self:use(item, button, event) end
		end,
		select=function(item) self:select(item) end,
		select_tab=function(item) self:select(item) end,
	}

	self:loadUI{
		{left=0, top=0, ui=self.c_inven},
		{left=half_w, top=3, ui=vsep},
		{left=half_w + vsep.w, top=0, ui=self.c_desc},
		{left=0, bottom=0, ui=self.b_mobile_compare},
		{right=self.b_mobile_cancel.w + gap, bottom=0, ui=self.b_mobile_select},
		{right=0, bottom=0, ui=self.b_mobile_cancel},
	}
	self:setFocus(self.c_inven)
end

function _M:_mobileReflow()
	if not self.is_mobile then return false end
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	local dw, dh, sw, sh = getMobileInvenDims()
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
		local prev_obj = self.cur_item and self.cur_item.object
		local prev_scroll = (self.c_inven and self.c_inven.c_inven and self.c_inven.c_inven.scrollbar and self.c_inven.c_inven.scrollbar.pos) or 0

		self:_buildMobileLayout()
		self:setupUI(false, false)

		local restored = nil
		local lc = self.c_inven and self.c_inven.c_inven
		if lc and lc.list then
			if prev_obj then
				for i = 1, #lc.list do
					if lc.list[i] and lc.list[i].object == prev_obj then
						lc.sel = i
						restored = lc.list[i]
						break
					end
				end
			end
			if not restored and lc.list[lc.sel] then
				restored = lc.list[lc.sel]
			end
			if lc.scrollbar then
				lc.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, lc.scrollbar.max or 0))
			end
			lc.prevclick = nil
			lc.prevclick_item = nil
		end
		self:select(restored, true)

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
	if self.c_inven and self.c_inven.inven_list then
		for i = 1, #self.c_inven.inven_list do
			local it = self.c_inven.inven_list[i]
			if it then it.desc = nil end
		end
	end
	if self.cur_item then self.cur_item.desc = nil end
	self:select(self.cur_item, true)
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:select(item, force)
	if self.is_mobile then
		local force_refresh = (force == true)
		if self.cur_item == item and not force_refresh then return end
		-- Detail generation can throw. Retire the previous selection before
		-- starting and publish the new action only after the preview succeeds.
		self.cur_item = nil
		self.b_mobile_select.disabled = true
		local pane = self.c_desc
		pane:erase()
		pane.cur_item, pane.max_h, pane.scroll_inertia = nil, 0, 0
		if pane.scrollbar then pane.scrollbar.max, pane.scrollbar.pos = 0, 0 end
		if not item then return end
		if item.object then
			local o = item.object
			local cmp_flag = self.mobile_compare and true or false
			local identified = MobileCompare.isObjectIdentifiedSafe(o)
			local desc
			if not identified then
				desc = MobileCompare.buildUnidentifiedDesc(o, self.actor)
			elseif MobileCompare.isInscriptionScroll(o) then
				desc = MobileCompare.buildStaticInscriptionDetail(self.actor, o, cmp_flag)
			else
				local compare_with = cmp_flag and MobileCompare.getCompareTargets(self.actor, o, false) or nil
				desc = o:getDesc(
					{do_color=true, force_compare=cmp_flag and (compare_with ~= nil)},
					compare_with,
					true,
					self.actor
				)
				if desc and cmp_flag then
					local summary = MobileCompare.buildCompareSummary(self.actor, o, false)
					if summary then
						desc = MobileCompare.prependCompareSummary(desc, summary)
					end
				end
			end
			if not desc then return end
			local metadata = MobileCompare.mobileItemMetadata(o, identified)
			desc = MobileCompare.prependCompareSummary(desc, metadata)
			if pane:switchItem(desc, desc, true) == false then return end
			item.desc = desc
			item._mobile_desc_cmp = cmp_flag
		elseif item.data and item.data.desc then
			local desc = item.data.desc
			if type(desc) == "string" then
				desc = MobileCompare.sanitizeMarkup(desc)
				if desc.toTString then desc = desc:toTString() end
			end
			if pane:switchItem(desc, desc, true) == false then return end
		end
		self.cur_item = item
		self.b_mobile_select.disabled = not item.object
		return
	end
	if self.cur_item == item and not force then return end
	if not item then return end
	if item.last_display_x and item.object then
		if not item.desc or force then item.desc = item.object:getDesc({do_color=true}, self.actor:getInven(item.object:wornInven())) end
		self.c_desc:switchItem(item, item.desc, true)
	elseif item.last_display_x and item.data and item.data.desc then
		game:tooltipDisplayAtMap(item.last_display_x, item.last_display_y, item.data.desc, {up=true}, force)
	end
	self.cur_item = item
end

function _M:use(item)
	local dont_end = false
	if item and item.object then
		dont_end = self.action(item.object, item.item)
	end
	self:updateList()
	if not dont_end then game:unregisterDialog(self) end
end

function _M:updateList()
	self.c_inven:generateList()
	self:select(self.c_inven.c_inven.list[self.c_inven.c_inven.sel])
end

function _M:updateTitle(title)
	Dialog.updateTitle(self, title)

	local green = colors.LIGHT_GREEN
	local red = colors.LIGHT_RED

	local enc, max = self.actor:getEncumbrance(), self.actor:getMaxEncumbrance()
	local v = math.min(enc, max) / max
	self.title_fill = self.iw * v
	self.title_fill_color = {
		r = util.lerp(green.r, red.r, v),
		g = util.lerp(green.g, red.g, v),
		b = util.lerp(green.b, red.b, v),
	}
end

function _M:drawFrame(x, y, r, g, b, a)
	Dialog.drawFrame(self, x, y, r, g, b, a)
	if r == 0 then return end -- Drawing the shadow
	if self.ui ~= "metal" then return end
	if not self.title_fill then return end

	core.display.drawQuad(x + self.frame.title_x, y + self.frame.title_y, self.title_fill, self.frame.title_h, self.title_fill_color.r, self.title_fill_color.g, self.title_fill_color.b, 60)
end
