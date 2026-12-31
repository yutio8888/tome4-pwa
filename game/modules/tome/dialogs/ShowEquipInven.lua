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
local Base = require "engine.ui.Base"
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Inventory = require "engine.ui.Inventory"
local Separator = require "engine.ui.Separator"
local EquipDoll = require "engine.ui.EquipDoll"
local Tab = require "engine.ui.Tab"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local GetQuantity = require "engine.dialogs.GetQuantity"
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

local isObjectIdentifiedSafe = MobileCompare.isObjectIdentifiedSafe

-- ListColumns passes special_bg directly to drawFrame as 0..1 multipliers.
-- Tint the blue Web selector lightly enough to show selection underneath.
local web_transmo_tint = {r=1, g=0.38, b=0.08, a=0.70}
local function transmoBackground(item)
	if item.object and item.object.__transmo then
		return core.browser and web_transmo_tint or colors.GOLD
	end
end

local function getSafeObjectDisplayName(o, opts)
	return MobileCompare.getSafeObjectDisplayName(o, opts)
end

local function mobileDimensions()
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	local dp0 = (util and util.dp) or function(v) return v end
	local pad_x = (safe and safe.w and safe.w > 0) and math.min(math.floor(dp0(10)), math.floor(safe.w * 0.02)) or 8
	local pad_y = (safe and safe.h and safe.h > 0) and math.min(math.floor(dp0(8)), math.floor(safe.h * 0.025)) or 6
	local dw = (safe and safe.w and safe.w > 0) and math.min(safe.w, math.max(240, math.floor(safe.w - pad_x * 2))) or math.floor(game.w * 0.96)
	local dh = (safe and safe.h and safe.h > 0) and math.min(safe.h, math.max(180, math.floor(safe.h - pad_y * 2))) or math.floor(game.h * 0.96)
	return dw, dh
end

function _M:init(title, equip_actor, filter, action, on_select, inven_actor, force_equipdoll)
	self.force_equipdoll = force_equipdoll
	self.action = action
	self.filter = filter
	inven_actor = inven_actor or equip_actor
	self.equip_actor = equip_actor
	self.inven_actor = inven_actor
	game.tooltip.add_map_str = nil

	if not inven_actor:getInven("INVEN") then -- set up default inventory if missing
		print("[ShowEquipInven] initiating inventory INVEN_INVEN for", inven_actor.name, inven_actor.uid)
		inven_actor.inven[inven_actor.INVEN_INVEN] = {worn=false, id=inven_actor.INVEN_INVEN, name="INVEN", max = 10}
	end
	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.selected_obj = nil
	if self.is_mobile then
		local dw, dh = mobileDimensions()
		if equip_actor ~= game.player and type(equip_actor.name) == "string" then
			local original = title or _t"Inventory"
			title = function()
				local label = type(original) == "function" and original() or original
				return equip_actor.name .. " - " .. label
			end
		end
		Dialog.init(self, title or _t"Inventory", dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() end)
			self:resize(self.w, self.h, true, true)
		end
	else
		Dialog.init(self, title or _t"Inventory", math.max(800, game.w * 0.8), math.max(600, game.h * 0.8))
	end

	self.c_main_set = Tab.new{title=_t"Main Set", default=not equip_actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("main") end end}
	self.c_off_set = Tab.new{title=_t"Off Set", default=equip_actor.off_weapon_slots, fct=function() end, on_change=function(s) if s then self:switchSets("off") end end}

	self:_buildInventoryLayout()
	self:_bindInventoryKeys()
end

-- Overflow entries have no ImageList cell. Anchor Tab at the preceding
-- visible category so it advances to the next visible one in tab order.
local function restoreCategoryCursor(bag, kind)
	local tabs = bag.c_tabs
	local row = tabs and tabs.dlist[1]
	if not kind or not row or #row == 0 then return false end
	-- The single visible row retains the order of the full category list.
	local index = 0
	for _, data in ipairs(bag.tabslist) do
		if row[index + 1] and row[index + 1].data.kind == data.kind then index = index + 1 end
		if data.kind == kind then
			tabs.sel_i, tabs.sel_j = index > 0 and index or #row, 1
			return true
		end
	end
	return false
end

-- A category can move between the visible strip and the overflow menu.
local function restoreBagSettings(bag, previous)
	if previous.mobile_sort_idx and previous.mobile_sort_idx ~= bag.mobile_sort_idx then
		bag.mobile_sort_idx = previous.mobile_sort_idx
		bag:applyMobileSort(false)
	end
	bag.dont_update_last_tabs = previous.dont_update_last_tabs
	if not (previous.c_tabs and bag.c_tabs) then return end
	local function visit(inv, fn)
		for _, row in ipairs(inv.c_tabs.dlist) do
			for _, tab in ipairs(row) do fn(tab) end
		end
		for _, tab in ipairs(inv._overflow_tabs or {}) do fn(tab) end
	end
	local selected, first = {}, nil
	visit(previous, function(tab)
		if tab.selected and tab.data.kind then
			selected[tab.data.kind] = true
			first = first or tab.data.kind
		end
	end)
	local tabs = previous.c_tabs
	local cursor = tabs.dlist[tabs.sel_j] and tabs.dlist[tabs.sel_j][tabs.sel_i]
	local kind = cursor and cursor.data.kind
	if not previous._all_tabs_selected and not selected[kind] then kind = first end
	restoreCategoryCursor(bag, kind)
	local changed = false
	visit(bag, function(tab)
		local active = selected[tab.data.kind] or false
		if active ~= (tab.selected or false) then
			tab.selected = active
			changed = true
		end
	end)
	if changed then
		bag:generateList()
		bag:refreshMobileOverflowLabel()
	end
end

function _M:_buildInventoryLayout(previous)
	local equip_actor, inven_actor, filter = self.equip_actor, self.inven_actor, self.filter
	local mobile = self.is_mobile
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = mobile and 4 or 8
	local btn_h = 0
	if mobile then
		local raw_btn_h = math.max(40, math.floor(dp_fn(40)))
		local max_btn_h = math.max(40, math.floor((self.ih or 300) * 0.18))
		btn_h = math.min(raw_btn_h, max_btn_h)
		local font_min_btn_h = math.max(self.font_h or 16, Button.font_h or 16) + 16
		btn_h = math.max(btn_h, font_min_btn_h)
	end
	local body_h = mobile and math.max(80, self.ih - btn_h - gap) or (self.ih - 10)
	local vsep = Separator.new{dir="horizontal", size=math.max(20, body_h - (mobile and 4 or 0))}
	self._vsep = vsep

	local left_w, right_w, left_top_bar_h, left_content_top, left_content_h, right_top_bar_h, desc_top, desc_h
	local three_pane = false
	local vsep2 = nil
	local doll_pane_w, doll_top, doll_avail_h, mid_pane_w, mid_x, right_x
	local tab_gap = 2
	if mobile then
		self.mobile_equip_view_mode = "bag"
		self._inventory_w, self._inventory_h, self._inventory_scale = self.iw, self.ih, dp_fn(100)
		if not previous then self.mobile_compare = true end
		self.b_bag_view_tab, self.b_doll_view_tab, self.b_mobile_weapon_set = nil, nil, nil
		self._vsep2, self._mobile_doll_w, self.c_desc_header = nil, nil, nil
		three_pane = (self.iw >= math.floor(dp_fn(460))) and (body_h >= math.floor(dp_fn(150)))
		self._mobile_three_pane = three_pane

		local has_qs = self.equip_actor.quickSwitchWeapons and true or false
		local top_req_h = math.min(math.max(30, math.floor(dp_fn(32))), math.max(30, math.floor(body_h * 0.16)))

		if three_pane then
			vsep2 = Separator.new{dir="horizontal", size=math.max(20, body_h - 4)}
			self._vsep2 = vsep2
			local avail_w = math.max(3, self.iw - vsep.w - vsep2.w)
			doll_pane_w = math.max(110, math.min(math.floor(dp_fn(310)), math.floor(avail_w * 0.26)))
			doll_pane_w = math.min(doll_pane_w, math.max(1, math.floor(avail_w * 0.27)))
			local rem_w = math.max(2, avail_w - doll_pane_w)
			mid_pane_w = math.max(1, math.floor(rem_w * 0.55))
			right_w = math.max(1, rem_w - mid_pane_w)
			mid_x = doll_pane_w + vsep.w
			right_x = mid_x + mid_pane_w + vsep2.w
			left_w = mid_pane_w
			self._mobile_doll_w = doll_pane_w
			self._mobile_left_w = mid_pane_w
			self._mobile_right_w = right_w

			local left_ctrl_req_h = math.min(math.max(26, math.floor(dp_fn(28))), math.max(26, math.floor(body_h * 0.14)))
			local ws_w, eq_w
			if has_qs then
				ws_w = math.max(32, math.floor((doll_pane_w - tab_gap) * 0.48))
				eq_w = math.max(32, doll_pane_w - tab_gap - ws_w)
				self._mobile_compact_tabs = (ws_w < math.floor(dp_fn(46)))
				self._mobile_eq_btn_compact = (eq_w < math.floor(dp_fn(88)))
				self.b_mobile_weapon_set = Button.new{
					text = self:getMobileWeaponSetText(),
					width = math.max(10, ws_w - 16),
					height = left_ctrl_req_h,
					fct = function()
						if not self.equip_actor or self.equip_actor.dead then return end
						self:switchSets(self.equip_actor.off_weapon_slots and "main" or "off")
					end,
				}
			else
				ws_w = 0
				eq_w = doll_pane_w
				self._mobile_compact_tabs = false
				self._mobile_eq_btn_compact = (eq_w < math.floor(dp_fn(88)))
			end
			self.c_equip_view_tab = Button.new{
				text = self:_getMobileViewTabLabel("equipped", false),
				width = math.max(10, eq_w - 16),
				height = left_ctrl_req_h,
				fct = function()
					self:setMobileEquipViewMode(self.mobile_equip_view_mode == "equipped" and "bag" or "equipped")
				end,
			}

			left_top_bar_h = math.max(
				(self.c_equip_view_tab and self.c_equip_view_tab.h) or left_ctrl_req_h,
				(self.b_mobile_weapon_set and self.b_mobile_weapon_set.h) or 0
			)
			doll_top = left_top_bar_h + 4
			doll_avail_h = math.max(40, body_h - doll_top)
			left_content_top = 0
			left_content_h = body_h
		else
			local avail_w = math.max(2, self.iw - vsep.w)
			left_w = math.max(1, math.floor(avail_w * 0.56))
			right_w = math.max(1, avail_w - left_w)
			right_x = left_w + vsep.w
			self._mobile_left_w = left_w
			self._mobile_right_w = right_w

			local compact_tabs = (left_w < math.floor(dp_fn(210)))
			self._mobile_compact_tabs = compact_tabs
			self._mobile_eq_btn_compact = compact_tabs

			local tab_w, set_w
			if has_qs then
				set_w = math.max(34, math.min(math.floor(dp_fn(68)), math.floor(left_w * 0.25)))
				local tabs_budget = math.max(60, left_w - set_w - tab_gap * 3)
				tab_w = math.max(26, math.min(math.floor(dp_fn(78)), math.floor((tabs_budget - tab_gap * 2) / 3)))
				if tab_w * 3 + tab_gap * 3 + set_w > left_w then
					local per = math.max(22, math.floor((left_w - tab_gap * 3) / 4))
					tab_w = per
					set_w = math.max(22, left_w - tab_gap * 3 - tab_w * 3)
				end
			else
				tab_w = math.max(26, math.min(math.floor(dp_fn(84)), math.floor((left_w - tab_gap * 2) / 3)))
				set_w = 0
			end

			self.b_bag_view_tab = Button.new{
				text = self:_getMobileViewTabLabel("bag", true),
				width = math.max(10, tab_w - 16),
				height = top_req_h,
				fct = function() self:setMobileEquipViewMode("bag") end,
			}
			self.c_equip_view_tab = Button.new{
				text = self:_getMobileViewTabLabel("equipped", false),
				width = math.max(10, tab_w - 16),
				height = top_req_h,
				fct = function() self:setMobileEquipViewMode("equipped") end,
			}
			self.b_doll_view_tab = Button.new{
				text = self:_getMobileViewTabLabel("doll", false),
				width = math.max(10, tab_w - 16),
				height = top_req_h,
				fct = function() self:setMobileEquipViewMode("doll") end,
			}
			if has_qs then
				self.b_mobile_weapon_set = Button.new{
					text = self:getMobileWeaponSetText(),
					width = math.max(10, set_w - 16),
					height = top_req_h,
					fct = function()
						if not self.equip_actor or self.equip_actor.dead then return end
						self:switchSets(self.equip_actor.off_weapon_slots and "main" or "off")
					end,
				}
			end

			left_top_bar_h = math.max(
				self.b_bag_view_tab.h or top_req_h,
				self.c_equip_view_tab.h or top_req_h,
				self.b_doll_view_tab.h or top_req_h,
				(self.b_mobile_weapon_set and self.b_mobile_weapon_set.h) or 0
			)
			left_content_top = left_top_bar_h + 2
			left_content_h = math.max(40, body_h - left_content_top)
		end

		local cmp_btn_w = math.max(52, math.min(math.floor(dp_fn(90)), math.floor(right_w * 0.50)))
		self._mobile_compare_compact = (cmp_btn_w < math.floor(dp_fn(78)))
		self.b_mobile_compare = Button.new{
			text = self:getMobileCompareText(),
			width = math.max(10, cmp_btn_w - 16),
			height = top_req_h,
			fct = function() self:toggleMobileCompare() end,
		}
		right_top_bar_h = math.max(top_req_h, self.b_mobile_compare.h or top_req_h)
		local hdr_w = math.max(0, right_w - (self.b_mobile_compare.w or cmp_btn_w) - 4)
		if hdr_w >= 24 then
			self.c_desc_header = Textzone.new{
				width = hdr_w,
				height = right_top_bar_h,
				can_focus = false,
				text = self:getMobileDetailHeaderText(nil),
			}
		end
		desc_top = right_top_bar_h + 2
		desc_h = math.max(40, body_h - desc_top)
		if core.browser then
			-- Keep the initial and terminal scroll positions on full rows.
			local line = TextzoneList.font_h or self.font_h
			if line and line > 0 and desc_h >= line then desc_h = desc_h - desc_h % line end
		end

		if three_pane then
			self._mobile_panes = {
				doll = { x = 0, y = 0, w = doll_pane_w, h = body_h, content_y = doll_top, content_h = doll_avail_h },
				middle = { x = mid_x, y = 0, w = mid_pane_w, h = body_h },
				detail = { x = right_x, y = 0, w = right_w, h = body_h, content_y = desc_top, content_h = desc_h },
			}
		else
			self._mobile_panes = {
				doll = { x = 0, y = left_content_top, w = left_w, h = left_content_h, content_y = left_content_top, content_h = left_content_h },
				middle = { x = 0, y = left_content_top, w = left_w, h = left_content_h },
				detail = { x = right_x, y = 0, w = right_w, h = body_h, content_y = desc_top, content_h = desc_h },
			}
		end
	end

	-- Add tooltips
	if mobile then
		self.on_select = function(item)
			self:updateMobileDetail(item)
		end
	else
		self.on_select = function(item)
			if item.last_display_x and item.object then
				local x
				if self.focus_ui and self.focus_ui.ui == self.c_inven then x = self.c_inven._last_ox - game.tooltip.w end
				game:tooltipDisplayAtMap(x or item.last_display_x, item.last_display_y, item.object:getDesc({do_color=true}, self.equip_actor:getInven(item.object:wornInven()), nil, equip_actor))
				-- The bag can leave enough blank space to show the description
				-- without covering the paper doll. Use the measured card size.
				if core.browser and x and not game.tooltip.locked then
					local list, tip = self.c_inven.c_inven, game.tooltip
					if list.last_display_y and tip.w + 12 <= list.w then
						local top = list.last_display_y + (#list.list + 1) * list.row_height + 8
						local bottom = math.min(list.last_display_y + list.h, tip.tooltip_bound_y2())
						if top + tip.h + 4 <= bottom then
							tip.last_display_x, tip.last_display_y = list.last_display_x + 4, top
						end
					end
				end
			elseif item.last_display_x and item.data and item.data.desc then
				game:tooltipDisplayAtMap(item.last_display_x, item.last_display_y, item.data.desc, {up=true})
			end
		end
	end

	local function make_doll(sc)
		local doll_opts = {
			equipdoll = self.force_equipdoll or nil,
			scale = sc or 1,
			compact_short_names = mobile and true or nil,
			subobject=equip_actor:attr("can_tinker") and "getTinker" or nil,
			subobject_restrict_slots=equip_actor.tinker_restrict_slots,
			actor=equip_actor, drag_enable=not mobile, filter=filter,
			fct = function(item, button, event)
				if self.is_mobile then
					self:select(item, true)
					return
				end
				self:use(item, button, event)
			end,
			on_select = function(ui, inven, item, o)
				if ui and ui.ui and (ui.ui.last_display_x or self.is_mobile) then
					self:select{
						last_display_x = ui.ui.last_display_x and (ui.ui.last_display_x + ui.ui.w) or 0,
						last_display_y = ui.ui.last_display_y or 0,
						object = o,
						inven = inven,
						item = item,
						is_tinker_slot = ui.ui.secondary and true or false,
					}
				end
			end,
			actorWear = function(ui, wear_inven, wear_item, wear_o)
				if wear_o.is_tinker then
					local base_inven, base_item = ui.inven, ui.item
					-- Find appropriate slot
					if not base_inven or not base_item then
						base_inven, base_item = self:findTinkerSpot(wear_o)
					end
					if base_inven and base_item then
						local base_o = base_inven[base_item]
						self.equip_actor:doWearTinker(wear_inven, wear_item, wear_o, base_inven, base_item, base_o, true)
					end
				else
					local inven = ui.inven and self.equip_actor:getInven(ui.inven)
					if inven and self.equip_actor:canWearObject(wear_o, inven.name) then
						-- Force inventory and item
						self.equip_actor:doWear(wear_inven, wear_item, wear_o, self.inven_actor, ui.inven, ui.item)
						ui:forceUpdate()
					else
						self.equip_actor:doWear(wear_inven, wear_item, wear_o, self.inven_actor)
					end
				end
				self.c_inven:generateList()
			end
		}
		if mobile then doll_opts.title = false end
		return EquipDoll.new(doll_opts)
	end

	self.is_mobile_picker = (mobile and self.filter ~= nil) and true or false
	self._suppress_mobile_select = previous ~= nil
	local function fit_doll(max_w, max_h)
		local doll = make_doll(1)
		local nat_w = math.max(1, doll.w or 1)
		local nat_h = math.max(1, doll.h or 1)
		if nat_w <= max_w and nat_h <= max_h then
			return doll
		end
		local sc = util.bound(math.min(max_w / nat_w, max_h / nat_h), 0.15, 1.0)
		doll = make_doll(sc)
		for _ = 1, 5 do
			local dw = doll.w or 0
			local dh = doll.h or 0
			if dw <= max_w and dh <= max_h then break end
			local ratio = math.min(
				dw > max_w and (max_w / math.max(1, dw)) or 1.0,
				dh > max_h and (max_h / math.max(1, dh)) or 1.0
			)
			local next_sc = util.bound(sc * ratio * 0.98, 0.12, sc - 0.005)
			if next_sc >= sc then break end
			sc = next_sc
			doll = make_doll(sc)
		end
		return doll
	end
	local inven_w, inven_h
	if mobile then
		local max_doll_w = math.max(80, three_pane and doll_pane_w or left_w)
		local max_doll_h = math.max(40, three_pane and doll_avail_h or left_content_h)
		self.c_doll = fit_doll(max_doll_w, max_doll_h)
		inven_w = three_pane and mid_pane_w or left_w
		inven_h = three_pane and body_h or left_content_h
	else
		self.c_doll = make_doll(1)
		inven_w = self.iw - vsep.w - self.c_doll.w
		inven_h = self.ih - 10
	end
	local mobile_cols
	local mobile_direct_draw
	if mobile then
		mobile_cols, mobile_direct_draw = MobileCompare.mobileBagColumns(inven_w, dp_fn)
		self:_rebuildMobileHotkeyMap()
	end
	local newInventory = mobile and MobileCompare.newMobileInventory or Inventory.new
	local recent, recent_index = Inventory._last_tabs, Inventory._last_tabs_i
	self.c_inven = newInventory{actor=inven_actor, inven=inven_actor:getInven("INVEN") or {}, width=inven_w, height=inven_h, filter=filter,
		columns = mobile_cols, inventory_tiers = mobile, previous_bag = previous,
		click_select = mobile and true or nil,
		mobile_preview = function(item) return self.cur_item == item end,
		single_row_tabs = mobile and true or nil,
		hide_columns = mobile and true or nil,
		hide_multi_btn = mobile and true or nil,
		on_before_generate_list = mobile and function() self:_rebuildMobileHotkeyMap() end or nil,
		item_name_decorator = mobile and function(o, base_name) return self:_decorateMobileItemName(o, base_name) end or nil,
		default_last_tabs = "all",
		fct=function(item, sel, button, event)
			if self.is_mobile then
				self:select(item, true)
				return
			end
			self:use(item, button, event)
		end,
		select=function(item, sel) self:select(item) end,
		select_tab=function(item) self:select(item) end,
		on_drag=not mobile and function(item) self:onDrag(item) end or nil,
		on_drag_end=not mobile and function() self:onDragTakeoff() end or nil,
		special_bg=transmoBackground,
	}
	if previous then
		restoreBagSettings(self.c_inven, previous)
		-- Construction records default tabs. Reflow is not a user selection.
		Inventory._last_tabs, Inventory._last_tabs_i = recent, recent_index
		previous.on_replaced_category = function(kind)
			if not kind or not game:hasDialog(self) then return end
			local bag = self.c_inven
			if restoreCategoryCursor(bag, kind) then bag:switchTab{kind=kind} end
		end
	end
	if mobile and self.c_inven and type(self.c_inven.switchTab) == "function" then
		local orig_switch_tab = self.c_inven.switchTab
		self.c_inven.switchTab = function(inv_self, flt, ...)
			local res = orig_switch_tab(inv_self, flt, ...)
			if self.mobile_equip_view_mode ~= "bag" then
				self:setMobileEquipViewMode("bag")
			end
			return res
		end
	end

	if not mobile then
		self.c_inven.c_inven.on_focus_change = function(ui_self, status) if status == true then self:select(ui_self.list[ui_self.sel], true) end end
	end

	local uis
	if mobile then
		self.c_desc = TextzoneList.new{width=right_w, height=desc_h, scrollbar=true, focus_check=true, dest_area={h=desc_h}}
		self._mobile_bar_gap = gap
		self._mobile_btn_h = btn_h
		local safety_gap = math.max(gap, math.min(math.floor(dp_fn(12)), math.floor(self.iw * 0.03)))
		self._mobile_safety_gap = safety_gap

		local drop_w = math.max(52, math.min(math.floor(dp_fn(72)), math.floor(self.iw * 0.135)))
		local close_w = math.max(52, math.min(math.floor(dp_fn(72)), math.floor(self.iw * 0.135)))
		local more_w = math.max(52, math.min(math.floor(dp_fn(72)), math.floor(self.iw * 0.135)))
		local act_w = math.max(64, math.min(math.floor(dp_fn(96)), math.floor(self.iw * 0.19)))
		if act_w + more_w + drop_w + close_w + gap * 2 + safety_gap > self.iw then
			local avail_4 = math.max(100, self.iw - gap * 2 - safety_gap)
			drop_w = math.max(40, math.floor(avail_4 * 0.22))
			close_w = math.max(40, math.floor(avail_4 * 0.22))
			more_w = math.max(40, math.floor(avail_4 * 0.24))
			act_w = math.max(44, avail_4 - drop_w - close_w - more_w)
		end
		self._mobile_act_w = act_w
		self._mobile_min_act_w = math.max(52, math.min(act_w, math.floor(dp_fn(52))))
		self._mobile_drop_w = drop_w
		self._mobile_slot_actions = {}
		self.b_mobile_actions = {}
		for i = 1, 4 do
			local idx = i
			local init_lbl = (i == 1) and (self.is_mobile_picker and mtr("Select", "选择") or mtr("Use", "使用")) or ""
			local btn = Button.new{text=init_lbl, width=math.max(10, act_w - 16), height=btn_h, disabled=true, fct=function() self:mobileActionSlot(idx) end}
			if i > 1 then btn.hide = true end
			self.b_mobile_actions[i] = btn
		end
		self.b_mobile_primary = self.b_mobile_actions[1]
		self.b_mobile_more = Button.new{text=mtr("More...", "更多"), width=math.max(10, more_w - 16), height=btn_h, disabled=true, fct=function() self:mobileMoreAction() end}
		self.b_mobile_more.hide = true
		self.b_mobile_drop = Button.new{text=mtr("Drop", "丢弃"), width=math.max(10, drop_w - 16), height=btn_h, disabled=true, fct=function() self:mobileDropAction() end}
		self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), width=math.max(10, close_w - 16), height=btn_h, fct=function()
			if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
		end}

		local eq_list_w = inven_w
		local eq_icon_w = math.min(math.max(24, math.floor(dp_fn(32))), math.max(24, math.floor(eq_list_w * 0.22)))
		local eq_cols
		if eq_list_w >= math.floor(dp_fn(200)) then
			local slot_w = math.max(60, math.min(math.floor(dp_fn(86)), math.floor(eq_list_w * 0.28)))
			eq_cols = {
				{name=_t"", width={eq_icon_w,"fixed"}, display_prop="object", direct_draw=mobile_direct_draw},
				{name=_t"Slot", width={slot_w,"fixed"}, display_prop="slot_name"},
				{name=_t"Item", width=100, display_prop="name"},
			}
		else
			eq_cols = {
				{name=_t"", width={eq_icon_w,"fixed"}, display_prop="object", direct_draw=mobile_direct_draw},
				{name=_t"Equipped", width=100, display_prop="compact_name"},
			}
		end
		self.c_equipped_list = ListColumns.new{
			width = eq_list_w,
			height = inven_h,
			hide_columns = true,
			scrollbar = true,
			click_select = true,
			mobile_preview = function(row)
				if not row.object then return not self.cur_item end
				return self.selected_worn and self.selected_obj == row.object
			end,
			columns = eq_cols,
			list = self:buildMobileEquippedRows(),
			fct = function(row)
				if row and row.object then
					local live = self:resolveLiveMobileItem(row.object, row.inven, row.item, true)
					if live and live.object then
						self:select(live, true)
					else
						self:refreshMobileEquippedList()
						self:select(nil, true)
					end
				elseif row and row.inven ~= nil then
					self:select({ inven = row.inven, item = row.item, object = nil }, true)
				else
					self:select(nil, true)
				end
			end,
			select = function(row)
				if row and row.object then
					local live = self:resolveLiveMobileItem(row.object, row.inven, row.item, true)
					if live and live.object then
						self:select(live)
					else
						self:refreshMobileEquippedList()
						self:select(nil)
					end
				elseif row and row.inven ~= nil then
					self:select({ inven = row.inven, item = row.item, object = nil })
				else
					self:select(nil)
				end
			end,
		}

		if three_pane then
			local doll_off_x = math.max(0, math.floor((doll_pane_w - (self.c_doll.w or 0)) / 2))
			local doll_off_y = math.max(0, math.floor((doll_avail_h - (self.c_doll.h or 0)) / 2))
			uis = {}
			if self.b_mobile_weapon_set then
				uis[#uis + 1] = {left=0, top=0, ui=self.b_mobile_weapon_set}
				local eq_x = math.max((self.b_mobile_weapon_set.w or 0) + tab_gap, doll_pane_w - (self.c_equip_view_tab.w or 0))
				uis[#uis + 1] = {left=eq_x, top=0, ui=self.c_equip_view_tab}
			else
				local eq_x = math.max(0, math.floor((doll_pane_w - (self.c_equip_view_tab.w or 0)) / 2))
				uis[#uis + 1] = {left=eq_x, top=0, ui=self.c_equip_view_tab}
			end
			uis[#uis + 1] = {left=doll_off_x, top=doll_top + doll_off_y, ui=self.c_doll}
			uis[#uis + 1] = {left=doll_pane_w, top=2, ui=vsep}
			uis[#uis + 1] = {left=mid_x, top=0, ui=self.c_inven}
			uis[#uis + 1] = {left=mid_x, top=0, ui=self.c_equipped_list}
			uis[#uis + 1] = {left=mid_x + mid_pane_w, top=2, ui=vsep2}
			if self.c_desc_header then
				uis[#uis + 1] = {left=right_x, top=0, ui=self.c_desc_header}
			end
			uis[#uis + 1] = {right=0, top=0, ui=self.b_mobile_compare}
			uis[#uis + 1] = {right=0, top=desc_top, ui=self.c_desc}
		else
			local bag_x = 0
			local eq_x = bag_x + (self.b_bag_view_tab.w or 0) + tab_gap
			local doll_x = eq_x + (self.c_equip_view_tab.w or 0) + tab_gap
			local doll_off_x = math.max(0, math.floor((left_w - (self.c_doll.w or 0)) / 2))
			local doll_off_y = math.max(0, math.floor((left_content_h - (self.c_doll.h or 0)) / 2))

			uis = {
				{left=bag_x, top=0, ui=self.b_bag_view_tab},
				{left=eq_x, top=0, ui=self.c_equip_view_tab},
				{left=doll_x, top=0, ui=self.b_doll_view_tab},
			}
			if self.b_mobile_weapon_set then
				local ws_x = math.max(doll_x + (self.b_doll_view_tab.w or 0) + tab_gap, left_w - (self.b_mobile_weapon_set.w or 0))
				uis[#uis + 1] = {left=ws_x, top=0, ui=self.b_mobile_weapon_set}
			end
			uis[#uis + 1] = {left=0, top=left_content_top, ui=self.c_inven}
			uis[#uis + 1] = {left=0, top=left_content_top, ui=self.c_equipped_list}
			uis[#uis + 1] = {left=doll_off_x, top=left_content_top + doll_off_y, ui=self.c_doll}
			uis[#uis + 1] = {left=left_w, top=2, ui=vsep}
			if self.c_desc_header then
				uis[#uis + 1] = {left=right_x, top=0, ui=self.c_desc_header}
			end
			uis[#uis + 1] = {right=0, top=0, ui=self.b_mobile_compare}
			uis[#uis + 1] = {right=0, top=desc_top, ui=self.c_desc}
		end

		local bx = 0
		for i = 1, #self.b_mobile_actions do
			uis[#uis + 1] = {left=bx, bottom=0, ui=self.b_mobile_actions[i]}
			bx = bx + self.b_mobile_actions[i].w + gap
		end
		if not self.is_mobile_picker then
			uis[#uis + 1] = {left=bx, bottom=0, ui=self.b_mobile_more}
			uis[#uis + 1] = {right=self.b_mobile_close.w + gap, bottom=0, ui=self.b_mobile_drop}
		else
			self.b_mobile_more.hide = true
			self.b_mobile_drop.hide = true
		end
		uis[#uis + 1] = {right=0, bottom=0, ui=self.b_mobile_close}
		if self.cur_item then self:updateMobileDetail(self.cur_item) end
		self:updateMobileActionBar()
	else
		uis = {
			{left=0, top=0, ui=self.c_main_set},
			{left=self.c_main_set, top=0, ui=self.c_off_set},
			{left=0, top=self.c_main_set, ui=self.c_doll},
			{right=0, top=0, ui=self.c_inven},
			{left=self.c_doll.w, top=5, ui=vsep},
		}
	end

	self:triggerHook{"EquipInvenDialog:makeUI", uis=uis}

	self:loadUI(uis)
	self:setFocus(self.c_inven)
	self:setupUI()
	if mobile then
		self:toggleDisplay(self.c_equipped_list, false)
		self:toggleDisplay(self.c_doll, three_pane and true or false)
		self:toggleDisplay(self.c_inven, true)
		self:_refreshMobileViewTabs()
		self:updateMobileActionBar()
	end

	if not mobile and not self.equip_actor.quickSwitchWeapons then
		self:toggleDisplay(self.c_main_set, false)
		self:toggleDisplay(self.c_off_set, false)
	end
end

function _M:_bindInventoryKeys()
	local lock_tooltip = function()
		if not game.tooltip.empty then
			game.tooltip.locked = not game.tooltip.locked
			game.tooltip.container.focused = game.tooltip.locked
			game.log("Tooltip %s", game.tooltip.locked and _t"locked" or _t"unlocked")
			if game.tooltip.locked then
				self.old_areas_name = self.mouse.areas_name
				self.old_areas = self.mouse.areas
				self.mouse:reset()
				local on_mouse = function(button, x, y, xrel, yrel, bx, by, event)
					if button == "wheelup" and event == "button" then
						game.tooltip.container.scroll_inertia = math.min(game.tooltip.container.scroll_inertia, 0) - 5
					elseif button == "wheeldown" and event == "button" then 
						game.tooltip.container.scroll_inertia = math.max(game.tooltip.container.scroll_inertia, 0) + 5
					end
					if button == "middle" then
						if not self.scroll_drag then
							self.scroll_drag = true
							self.scroll_drag_x_start = x
							self.scroll_drag_y_start = y
						else
							game.tooltip.container.scrollbar.pos = util.minBound(game.tooltip.container.scrollbar.pos + y - self.scroll_drag_y_start, 0, game.tooltip.container.scrollbar.max)
							self.scroll_drag_x_start = x
							self.scroll_drag_y_start = y
						end
					else
						self.scroll_drag = false
					end
				end
				self.mouse:registerZone(0, 0, self.w, self.h, on_mouse)
			else
				self.mouse.areas_name = self.old_areas_name
				self.mouse.areas = self.old_areas
			end
		end
	end

	self.key:reset()
	engine.interface.PlayerHotkeys:bindAllHotkeys(self.key, function(i) self:defineHotkey(i) end)
	self.key.any_key = function(sym)
		-- Control resets the tooltip
		if sym == self.key._LCTRL or sym == self.key._RCTRL then 
			local ctrl = core.key.modState("ctrl")
			if self.prev_ctrl ~= ctrl then self:select(self.cur_item, true) end
			self.prev_ctrl = ctrl
		end
	end
	
	self.key:addCommands{
		[{"_TAB","shift"}] = function() self:moveFocus(1) end,
	}
	self.key:addBinds{
		ACCEPT = function()
			if self.is_mobile then
				self:mobilePrimaryAction()
				return
			end
			if self.focus_ui and self.focus_ui.ui == self.c_inven then self:use(self.c_inven.c_inven.list[self.c_inven.c_inven.sel]) end
		end,
		EXIT = function()
			if self.c_inven.c_inven.scrollbar then
				self.equip_actor.inv_scroll = self.c_inven.c_inven.scrollbar.pos or 0
			end
			game.tooltip.locked = false
			game:unregisterDialog(self)
		end,
		MOVE_UP = function() game.log("up") if game.tooltip.locked then game.tooltip.container.scroll_inertia = math.min(game.tooltip.container.scroll_inertia, 0) - 5 end end,
		MOVE_DOWN = function() if game.tooltip.locked then game.tooltip.container.scroll_inertia = math.max(game.tooltip.container.scroll_inertia, 0) + 5 end end,
		LOCK_TOOLTIP = lock_tooltip,
		LOCK_TOOLTIP_COMPARE = lock_tooltip,
		SCREENSHOT = function() if type(game) == "table" and game.key then game.key:triggerVirtual("SCREENSHOT") end end,
	}
	if self.equip_actor.inv_scroll and self.c_inven.c_inven.scrollbar then
		self.c_inven.c_inven.scrollbar.pos = util.bound(self.equip_actor.inv_scroll, 0, self.c_inven.c_inven.scrollbar.max)
	end
end

local function syncListPrevSel(lc)
	if not lc then return end
	lc.prev_sel = lc.sel
	lc.prevrow = lc.sel
end

function _M:resize(w, h, nogen, _is_reclamp)
	if self.is_mobile and Dialog.resize then
		local prev_noc = self.no_outside_close
		self.no_outside_close = true
		local ok, err = pcall(Dialog.resize, self, w, h, nogen, _is_reclamp)
		self.no_outside_close = prev_noc
		if not ok then error(err, 0) end
		return
	end
	if Dialog.resize then
		return Dialog.resize(self, w, h, nogen, _is_reclamp)
	end
end

function _M:_getMobileViewTabLabel(mode, active)
	local base
	if self._mobile_three_pane and mode == "equipped" then
		base = self._mobile_eq_btn_compact and mtr("List", "清单") or mtr("Equipped", "已装备")
	elseif self._mobile_compact_tabs then
		if mode == "equipped" then
			base = mtr("Eq", "装")
		elseif mode == "doll" then
			base = mtr("Doll", "娃")
		else
			base = mtr("Bag", "包")
		end
	else
		if mode == "equipped" then
			base = mtr("Equipped", "已装备")
		elseif mode == "doll" then
			base = mtr("Doll", "纸娃娃")
		else
			base = mtr("Bag", "背包")
		end
	end
	if active then
		return ("#GOLD#%s#LAST#"):format(base)
	end
	return base
end

function _M:_refreshMobileViewTabs()
	local mode = self.mobile_equip_view_mode or "bag"
	local specs = {
		{ btn = self.b_bag_view_tab, mode = "bag" },
		{ btn = self.c_equip_view_tab, mode = "equipped" },
		{ btn = self.b_doll_view_tab, mode = "doll" },
	}
	for _, s in ipairs(specs) do
		local b = s.btn
		if b then
			local active = (mode == s.mode)
			b.selected = active
			b.glow = active and 0.55 or nil
			local lbl = self:_getMobileViewTabLabel(s.mode, active)
			if b.text ~= lbl then
				b.text = lbl
				if b.generate then b:generate() end
			end
		end
	end
end

function _M:getMobileWeaponSetText()
	local is_off = self.equip_actor and self.equip_actor.off_weapon_slots and true or false
	if self._mobile_compact_tabs then
		return is_off and ("#GOLD#" .. mtr("O", "副") .. "#LAST#") or mtr("M", "主")
	end
	return is_off and ("#GOLD#" .. mtr("Off", "副套") .. "#LAST#") or mtr("Main", "主套")
end

function _M:_getMobileSlotDisplayName(slot_key)
	if not slot_key then return nil end
	local actor = self.equip_actor
	if actor and type(actor.inven_def) == "table" then
		for i = 1, #actor.inven_def do
			local def = actor.inven_def[i]
			if def and (def.short_name == slot_key or i == slot_key or def.name == slot_key) then
				if type(def.name) == "string" and def.name ~= "" then
					return _t(def.name)
				end
				return tostring(def.short_name or slot_key)
			end
		end
	end
	return tostring(slot_key)
end

function _M:_getMobileEmptySlotTitle(item)
	if not (item and item.inven ~= nil and self:_isItemWorn(item.inven)) then return nil end
	local slot_key = (type(item.inven) == "table" and (item.inven.name or item.inven.id)) or item.inven
	local slot_lbl = self:_getMobileSlotDisplayName(slot_key)
	if not slot_lbl or slot_lbl == "" then slot_lbl = tostring(slot_key) end
	if item.is_tinker_slot then
		return mtr("%s (Tinker)", "%s（插件）"):format(slot_lbl)
	end
	return slot_lbl
end

local function mobileWornSlot(o)
	if o and type(o.wornInven) == "function" then
		local ok, slot = pcall(o.wornInven, o)
		if ok then return slot end
	end
end

function _M:getMobileDetailHeaderText(item)
	if item and item.object then
		local slot = mobileWornSlot(item.object)
		if slot then
			local slot_lbl = self:_getMobileSlotDisplayName(slot)
			if slot_lbl and slot_lbl ~= "" then
				return ("#LIGHT_BLUE#%s#LAST#"):format(MobileCompare.sanitizePlainText(slot_lbl))
			end
		end
	elseif item and item.inven ~= nil and self:_isItemWorn(item.inven) then
		local slot_lbl = self:_getMobileEmptySlotTitle(item)
		if slot_lbl and slot_lbl ~= "" then
			return ("#LIGHT_BLUE#%s#LAST#"):format(MobileCompare.sanitizePlainText(slot_lbl))
		end
	end
	if self._mobile_right_w and self._mobile_right_w < 160 then
		return mtr("Details", "详情")
	end
	return mtr("Item Details", "物品详情")
end

function _M:_rebuildMobileHotkeyMap()
	local map = {}
	self._mobile_hotkey_map = map
	if not self.is_mobile then return map end
	if self.equip_actor ~= self.inven_actor then return map end
	local p = game and game.getPlayer and game:getPlayer() or (game and game.player)
	if not (self.equip_actor and p and self.equip_actor == p and type(self.equip_actor.hotkey) == "table") then
		return map
	end
	local hks = self.equip_actor.hotkey
	local max_slots = math.max(12, 12 * math.max(1, self.equip_actor.nb_hotkey_pages or 1))
	for i = 1, max_slots do
		local hk = hks[i]
		if type(hk) == "table" and hk[1] == "inventory" and type(hk[2]) == "string" and hk[2] ~= "" then
			if not map[hk[2]] then
				map[hk[2]] = i
			end
		end
	end
	return map
end

function _M:_getMobileHotkeyBadge(o)
	if not (o and self._mobile_hotkey_map and next(self._mobile_hotkey_map)) then return nil end
	local key = self:_getMobileHotkeyItemKey(o)
	if not key then return nil end
	local slot = self._mobile_hotkey_map[key]
	if slot then
		return (" #AQUAMARINE#[%d]#LAST#"):format(slot)
	end
	return nil
end

function _M:_decorateMobileItemName(o, base_name)
	if not o then return base_name end
	local prefix = ""
	if o.__transmo then
		prefix = "#GOLD#" .. mtr("[Box]", "[盒]") .. "#LAST# "
	elseif not isObjectIdentifiedSafe(o) then
		prefix = "#SLATE#" .. mtr("[?]", "[未]") .. "#LAST# "
	end
	local suffix = self:_getMobileHotkeyBadge(o) or ""
	if prefix == "" and suffix == "" then return base_name end
	local s = (type(base_name) == "table" and base_name.toString) and base_name:toString() or tostring(base_name or "")
	return prefix .. s .. suffix
end

function _M:switchSets(which)
	if not self.equip_actor or self.equip_actor.dead or not self.equip_actor.quickSwitchWeapons then return end
	if which == "main" and not self.equip_actor.off_weapon_slots then return end
	if which == "off" and self.equip_actor.off_weapon_slots then return end

	self.equip_actor:quickSwitchWeapons()

	self.c_main_set.selected = not self.equip_actor.off_weapon_slots
	self.c_off_set.selected = self.equip_actor.off_weapon_slots
	if self.is_mobile then
		if self.b_mobile_weapon_set then
			self.b_mobile_weapon_set.text = self:getMobileWeaponSetText()
			if self.b_mobile_weapon_set.generate then self.b_mobile_weapon_set:generate() end
		end
		self:refreshMobileEquippedList()
		self:revalidateMobileSelection()
	end
end

function _M:buildMobileEquippedRows()
	local rows = {}
	local actor = self.equip_actor
	if not (actor and type(actor.inven) == "table" and type(actor.inven_def) == "table") then
		return rows
	end
	self:_rebuildMobileHotkeyMap()
	for inven_id = 1, #actor.inven_def do
		local def = actor.inven_def[inven_id]
		local inv_tbl = actor.inven[inven_id]
		if def and inv_tbl and (inv_tbl.worn or def.is_worn) and not (type(def.short_name) == "string" and def.short_name:find("^QS_")) then
			local slot_label = MobileCompare.sanitizePlainText((type(def.name) == "string" and def.name ~= "") and _t(def.name) or tostring(def.short_name or inven_id))
			local max_slots = math.max(inv_tbl.max or 0, #inv_tbl)
			if max_slots == 0 then max_slots = 1 end
			for idx = 1, max_slots do
				local o = inv_tbl[idx]
				local slot_disp = (max_slots > 1) and ("%s %d"):format(slot_label, idx) or slot_label
				if o then
					if not self.filter or self.filter(o) then
						local oname = getSafeObjectDisplayName(o, {do_color=true})
						local badge = self:_getMobileHotkeyBadge(o)
						if badge then oname = tostring(oname) .. badge end
						rows[#rows + 1] = {
							slot_name = slot_disp,
							name = oname,
							compact_name = ("[%s] %s"):format(slot_disp, oname),
							inven = inven_id,
							item = idx,
							object = o,
						}
					end
					if o.getTinker then
						local tinker = o:getTinker()
						if tinker and (not self.filter or self.filter(tinker)) then
							local tname = getSafeObjectDisplayName(tinker, {do_color=true})
							local tbadge = self:_getMobileHotkeyBadge(tinker)
							if tbadge then tname = tostring(tname) .. tbadge end
							local tslot = ("  + %s"):format(_t"Tinker")
							rows[#rows + 1] = {
								slot_name = tslot,
								name = tname,
								compact_name = ("  + %s"):format(tname),
								inven = inv_tbl,
								item = idx,
								object = tinker,
								is_tinker_sub = true,
							}
						end
					end
				elseif not self.filter then
					local empty_lbl = ("#SLATE#(%s)#LAST#"):format(_t"Empty")
					rows[#rows + 1] = {
						slot_name = slot_disp,
						name = empty_lbl,
						compact_name = ("[%s] %s"):format(slot_disp, empty_lbl),
						inven = inven_id,
						item = idx,
						object = nil,
					}
				end
			end
		end
	end
	return rows
end

function _M:refreshMobileEquippedList()
	if not (self.is_mobile and self.c_equipped_list) then return end
	local rows = self:buildMobileEquippedRows()
	self.c_equipped_list:setList(rows, true)
	if self.selected_obj and self.selected_worn then
		for i = 1, #rows do
			if rows[i] and rows[i].object == self.selected_obj then
				self.c_equipped_list.sel = i
				syncListPrevSel(self.c_equipped_list)
				break
			end
		end
	end
end

function _M:setMobileEquipViewMode(mode)
	if not (self.is_mobile and self.c_equipped_list) then return end
	if mode ~= "equipped" and mode ~= "doll" then
		mode = "bag"
	end
	if self._mobile_three_pane then
		self:toggleDisplay(self.c_doll, true)
		if mode == "equipped" then
			self.mobile_equip_view_mode = "equipped"
			self:_refreshMobileViewTabs()
			self:refreshMobileEquippedList()
			self:toggleDisplay(self.c_inven, false)
			self:toggleDisplay(self.c_equipped_list, true)
			self:setFocus(self.c_equipped_list)
		elseif mode == "doll" then
			self.mobile_equip_view_mode = "bag"
			self:_refreshMobileViewTabs()
			self:toggleDisplay(self.c_equipped_list, false)
			self:toggleDisplay(self.c_inven, true)
			self:setFocus(self.c_doll)
		else
			self.mobile_equip_view_mode = "bag"
			self:_refreshMobileViewTabs()
			self:toggleDisplay(self.c_equipped_list, false)
			self:toggleDisplay(self.c_inven, true)
			self:setFocus(self.c_inven)
		end
		self:revalidateMobileSelection()
		return
	end
	self.mobile_equip_view_mode = mode
	self:_refreshMobileViewTabs()
	if mode == "equipped" then
		self:refreshMobileEquippedList()
		self:toggleDisplay(self.c_inven, false)
		self:toggleDisplay(self.c_doll, false)
		self:toggleDisplay(self.c_equipped_list, true)
		self:setFocus(self.c_equipped_list)
	elseif mode == "doll" then
		self:toggleDisplay(self.c_inven, false)
		self:toggleDisplay(self.c_equipped_list, false)
		self:toggleDisplay(self.c_doll, true)
		self:setFocus(self.c_doll)
	else
		self:toggleDisplay(self.c_equipped_list, false)
		self:toggleDisplay(self.c_doll, false)
		self:toggleDisplay(self.c_inven, true)
		self:setFocus(self.c_inven)
	end
	self:revalidateMobileSelection()
end

function _M:firstDisplay()
	self.cur_item = nil
	self.c_inven.c_inven:onSelect(true)
end

function _M:on_register()
	if not self.inven_actor:getInven("INVEN") then
		Dialog:simplePopup(_t"No Inventory", ("%s Has no defined main inventory"):tformat(self.inven_actor:getName():capitalize()))
		game:unregisterDialog(self)
	else
		game:onTickEnd(function() self.key:unicodeInput(true) end)
	end
end

function _M:defineHotkey(id)
	if self.equip_actor ~= self.inven_actor then return end
	if not self.equip_actor or not self.equip_actor.hotkey then return end

	local item = nil
	if self.focus_ui and self.focus_ui.ui == self.c_inven then item = self.c_inven.c_inven.list[self.c_inven.c_inven.sel]
	elseif self.focus_ui and self.focus_ui.ui == self.c_doll then item = {object=self.c_doll:getItem()}
	end
	if not item or not item.object then return end

	self.equip_actor.hotkey[id] = {"inventory", item.object:getName{no_add_name=true, no_count=true}}
	self:simplePopup(("Hotkey %s assigned"):tformat(id), item.object:getName{no_add_name=true, no_count=true}:capitalize().." assigned to hotkey "..id)
	self.equip_actor.changed = true
end

function _M:select(item, force)
	--if self.cur_item == item and not force then return end
	if self.is_mobile then
		if self._suppress_mobile_select then return end
		if item and item.object then
			self.cur_item = item
			self.selected_obj = item.object
			self.selected_inven = item.inven
			self.selected_worn = self:_isItemWorn(item.inven)
		elseif item and item.data then
			self.cur_item = item
			self.selected_obj = nil
			self.selected_inven = nil
			self.selected_worn = false
		else
			self.cur_item = nil
			self.selected_obj = nil
			self.selected_inven = nil
			self.selected_worn = false
		end
		if item then self.on_select(item) else self:updateMobileDetail(nil) end
		self:updateMobileActionBar()
		return
	end
	if item then self.on_select(item) end
	self.cur_item = item
end

function _M:use(item, button, event)
	if self.c_inven.c_inven.scrollbar then
		self.equip_actor.inv_scroll = self.c_inven.c_inven.scrollbar.pos or 0
	end
	if item then
		if self.action(item.object, item.inven, item.item, button, event) then
			game:unregisterDialog(self)
		end
	end
end

function _M:unload()
	for inven_id = 1, #self.inven_actor.inven_def do if self.inven_actor.inven[inven_id] then for item, o in ipairs(self.inven_actor.inven[inven_id]) do o:forAllStack(function(so) so.__new_pickup = nil end) end end end
end

function _M:updateTitle(title)
	Dialog.updateTitle(self, title)
	if self.is_mobile and self.equip_actor ~= game.player and self.title_tex then
		local margin = self:hasMobileCloseButton() and math.max(36, util.dp(44)) or 0
		local available = math.max(1, self.iw - margin * 2)
		local tex = self.title_tex
		if tex.w > available then
			tex.tw, tex.w = tex.tw * available / tex.w, available
		end
	end

	local green = colors.LIGHT_GREEN
	local red = colors.LIGHT_RED

	local enc, max = self.equip_actor:getEncumbrance(), self.equip_actor:getMaxEncumbrance()
	local v = math.min(enc, max) / max
	self.title_fill = self.iw * v
	self.title_fill_color = {
		r = util.lerp(green.r, red.r, v),
		g = util.lerp(green.g, red.g, v),
		b = util.lerp(green.b, red.b, v),
	}
	if self.equip_actor.inv_scroll and self.c_inven.c_inven.scrollbar then
		self.c_inven.c_inven.scrollbar.pos = util.bound(self.equip_actor.inv_scroll, 0, self.c_inven.c_inven.scrollbar.max)
	end
end

function _M:onDrag(item)
	if item and item.object then
		local s = item.object:getEntityFinalSurface(nil, 64, 64)
		local x, y = core.mouse.get()
		game.mouse:startDrag(x, y, s, {kind="inventory", item_idx=item.item, inven=item.inven, object=item.object, id=item.object:getName{no_add_name=true, force_id=true, no_count=true}}, function(drag, used)
			if not used then
				local x, y = core.mouse.get()
				game.mouse:receiveMouse("drag-end", x, y, true, nil, {drag=drag})
			end
		end)
	end
end

function _M:onDragTakeoff()
	local drag = game.mouse.dragged.payload

	if drag.kind == "inventory" and drag.inven and self.equip_actor:getInven(drag.inven) and self.equip_actor:getInven(drag.inven).worn and drag.object.is_tinker then
		self.equip_actor:doTakeoffTinker(self.equip_actor:getInven(drag.inven)[drag.item_idx], drag.object)
		self.c_inven:generateList()
		game.mouse:usedDrag()
	elseif drag.kind == "inventory" and drag.inven and self.equip_actor:getInven(drag.inven) and self.equip_actor:getInven(drag.inven).worn then
		self.equip_actor:doTakeoff(drag.inven, drag.item_idx, drag.object, nil, self.inven_actor)
		self.c_inven:generateList()
		game.mouse:usedDrag()
	end
end

function _M:drawFrame(x, y, r, g, b, a)
	Dialog.drawFrame(self, x, y, r, g, b, a)
	if r == 0 then return end -- Drawing the shadow
	if self.ui ~= "metal" then return end
	if not self.title_fill then return end

	core.display.drawQuad(x + self.frame.title_x, y + self.frame.title_y, self.title_fill, self.frame.title_h, self.title_fill_color.r, self.title_fill_color.g, self.title_fill_color.b, 60)
end

local function findObjectInLiveInven(inven_tbl, target, hint_idx)
	if type(inven_tbl) ~= "table" or not target then return nil end
	if hint_idx and inven_tbl[hint_idx] == target then return hint_idx end
	for i = 1, #inven_tbl do
		if inven_tbl[i] == target then return i end
	end
	return nil
end

function _M:generateList()
	if not self.is_mobile then
		self.c_inven:generateList()
		return
	end
	local prev_obj = self.selected_obj
	local prev_inven = self.selected_inven
	local prev_worn = self.selected_worn
	self._suppress_mobile_select = true
	local ok, err = pcall(function()
		self.c_inven:generateList()
		self:refreshMobileEquippedList()
	end)
	self._suppress_mobile_select = false
	if not ok then error(err, 0) end
	self.selected_obj = prev_obj
	self.selected_inven = prev_inven
	self.selected_worn = prev_worn
	self:revalidateMobileSelection()
end

function _M:resolveLiveMobileItem(target, orig_inven, orig_idx, is_worn_hint)
	if not target then return nil end
	local want_worn = is_worn_hint
	if want_worn == nil and orig_inven ~= nil then
		want_worn = self:_isItemWorn(orig_inven)
	end
	if want_worn then
		if not self.equip_actor or self.equip_actor.dead then return nil end
		if self.c_doll and self.c_doll.uis then
			for i = 1, #self.c_doll.uis do
				local u = self.c_doll.uis[i]
				if u and u.ui and u.ui.getItem and u.ui:getItem() == target then
					local inv_tbl = type(u.ui.inven) == "table" and u.ui.inven or (self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(u.ui.inven))
					if orig_inven == nil or u.ui.inven == orig_inven or inv_tbl == (type(orig_inven) == "table" and orig_inven or (self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(orig_inven))) then
						if inv_tbl and inv_tbl.worn then
							return { inven = u.ui.inven, item = u.ui.item, object = target }
						end
					end
				end
			end
		end
		if orig_inven ~= nil then
			local inv_tbl = type(orig_inven) == "table" and orig_inven or (self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(orig_inven))
			if inv_tbl and inv_tbl.worn then
				local live_idx = findObjectInLiveInven(inv_tbl, target, orig_idx)
				if live_idx then
					return { inven = orig_inven, item = live_idx, object = target }
				end
				if target.is_tinker then
					for i = 1, #inv_tbl do
						local base_o = inv_tbl[i]
						if base_o and base_o.getTinker and base_o:getTinker() == target then
							return { inven = inv_tbl, item = i, object = target }
						end
					end
				end
			end
		end
		return nil
	end
	if not self.inven_actor or self.inven_actor.dead then return nil end
	local bag_tbl
	if type(self.inven_actor.getInven) == "function" then
		bag_tbl = self.inven_actor:getInven("INVEN") or (self.inven_actor.INVEN_INVEN and self.inven_actor:getInven(self.inven_actor.INVEN_INVEN))
	else
		bag_tbl = self.c_inven and self.c_inven.inven
	end
	if type(bag_tbl) ~= "table" then return nil end
	local live_idx = findObjectInLiveInven(bag_tbl, target, orig_idx)
	if live_idx then
		return { inven = self.inven_actor.INVEN_INVEN, item = live_idx, object = target }
	end
	return nil
end

function _M:_isItemWorn(inven)
	if inven == nil then return false end
	if self.inven_actor and inven == self.inven_actor.INVEN_INVEN then return false end
	if type(inven) == "table" then return inven.worn == true end
	local inv_tbl = self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(inven)
	return inv_tbl and inv_tbl.worn == true or false
end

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
	self:updateMobileDetail(self.cur_item)
end

function _M:_getMobileCompareTarget(o, worn)
	if not (self.is_mobile and self.mobile_compare) then
		return nil
	end
	return MobileCompare.getCompareTargets(self.equip_actor, o, worn)
end

function _M:_buildMobileCompareSummary(o, worn)
	if not (self.is_mobile and self.mobile_compare) then
		return nil
	end
	local slot = mobileWornSlot(o)
	local slot_name = slot and self:_getMobileSlotDisplayName(slot) or nil
	return MobileCompare.buildCompareSummary(self.equip_actor, o, worn, { slot_name = slot_name })
end

function _M:updateMobileDetail(item)
	if self.c_desc_header then
		local htxt = self:getMobileDetailHeaderText(item)
		if self.c_desc_header.text ~= htxt then
			self.c_desc_header.text = htxt
			if self.c_desc_header.generate then self.c_desc_header:generate() end
		end
	end
	if not self.c_desc then return end
	self.c_desc:erase()
	if item and item.object then
		local o = item.object
		local identified = MobileCompare.isObjectIdentifiedSafe(o)
		local desc
		if not identified then
			desc = MobileCompare.buildUnidentifiedDesc(o, self.equip_actor)
		elseif MobileCompare.isInscriptionScroll(o) then
			local worn = self:_isItemWorn(item.inven)
			local include_cmp = (self.is_mobile == true) and (self.mobile_compare == true) and (not worn)
			desc = MobileCompare.buildStaticInscriptionDetail(self.equip_actor, o, include_cmp)
		else
			local worn = self:_isItemWorn(item.inven)
			local compare_with = self:_getMobileCompareTarget(o, worn)
			local force_cmp = (self.mobile_compare == true) and (compare_with ~= nil)
			desc = o:getDesc({do_color=true, force_compare=force_cmp}, compare_with, true, self.equip_actor)
			if desc then
				local summary = self:_buildMobileCompareSummary(o, worn)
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
	elseif item and item.data and item.data.desc then
		local desc = item.data.desc
		if type(desc) == "string" then
			desc = MobileCompare.sanitizeMarkup(desc)
			if desc.toTString then desc = desc:toTString() end
		end
		self.c_desc:switchItem(desc, desc, true)
	elseif item and item.inven ~= nil and self:_isItemWorn(item.inven) then
		local slot_lbl = MobileCompare.sanitizePlainText(self:_getMobileEmptySlotTitle(item) or "")
		local msg = ("#LIGHT_BLUE#%s#LAST#\n#SLATE#(%s)#LAST#"):format(slot_lbl, MobileCompare.sanitizePlainText(_t"Empty"))
		if msg.toTString then msg = msg:toTString() end
		self.c_desc:switchItem(msg, msg, true)
	end
end

function _M:resolveMobileSelection()
	local lc = self.c_inven and self.c_inven.c_inven
	if not self.selected_obj then
		syncListPrevSel(lc)
		return nil
	end
	local target = self.selected_obj
	local hint_idx = (self.cur_item and self.cur_item.object == target) and self.cur_item.item or nil
	local live = self:resolveLiveMobileItem(target, self.selected_inven, hint_idx, self.selected_worn)
	if live then
		if not self:_isItemWorn(live.inven) and self.c_inven and self.c_inven.inven_list then
			for i = 1, #self.c_inven.inven_list do
				local entry = self.c_inven.inven_list[i]
				if entry and entry.object == target then
					entry.item = live.item
					self.cur_item = entry
					if lc then
						lc.sel = i
						syncListPrevSel(lc)
					end
					return entry
				end
			end
		end
		self.cur_item = live
		syncListPrevSel(lc)
		return live
	end
	self.selected_obj = nil
	self.selected_inven = nil
	self.selected_worn = false
	self.cur_item = nil
	syncListPrevSel(lc)
	return nil
end

function _M:revalidateMobileSelection()
	local entry = self:resolveMobileSelection()
	self:updateMobileDetail(entry)
	self:updateMobileActionBar()
	return entry
end

function _M.canTransmoMobileObject(actor, o, inven, require_in_chest)
	if not (actor and o) then return false end
	if inven ~= nil then
		if type(inven) == "table" and inven.worn then return false end
		if actor.INVEN_INVEN ~= nil and inven ~= actor.INVEN_INVEN then
			local main_inven = actor.getInven and actor:getInven(actor.INVEN_INVEN)
			if inven ~= main_inven then return false end
		end
	end
	if not (actor.attr and actor:attr("has_transmo")) then return false end
	if o.__tagged or o.plot or o.no_transmo then return false end
	if not (actor.transmoFilter and actor:transmoFilter(o)) then return false end
	if require_in_chest and not o.__transmo then return false end
	return true
end

function _M:_canTransmoMobileItem(entry, require_in_chest)
	if not entry or not entry.object then return false end
	if self.equip_actor ~= self.inven_actor then return false end
	if self:_isItemWorn(entry.inven) then return false end
	return _M.canTransmoMobileObject(self.equip_actor, entry.object, entry.inven, require_in_chest)
end

function _M:getMobileActionSpecs(entry)
	if not entry or not entry.object then return {}, false end
	if self.is_mobile_picker then
		return { { action = "select", label = mtr("Select", "选择") } }, false
	end
	local o = entry.object
	local worn = self:_isItemWorn(entry.inven)
	local same_actor = (self.equip_actor == self.inven_actor)
	local actions = {}

	local slot = not worn and mobileWornSlot(o)
	local can_wear = slot
		and self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(slot) and true or false
	local can_use = same_actor and (not self.no_use_allowed) and (not o.__transmo) and o.canUseObject and o:canUseObject() and true or false
	local can_transmo_now = self:_canTransmoMobileItem(entry, true)
	local can_to_chest = (not o.__transmo) and self:_canTransmoMobileItem(entry, false)

	local function wearLabel()
		local is_weapon = (slot == "MAINHAND" or slot == "OFFHAND" or slot == "PSIONIC_FOCUS" or slot == "QUIVER" or o.type == "weapon")
		return mtr(is_weapon and "Wield" or "Wear", "装备")
	end

	if worn then
		if o.is_tinker and o.tinkered then
			actions[#actions + 1] = { action = "tinker-remove", label = mtr("Detach", "拆下") }
		else
			actions[#actions + 1] = { action = "takeoff", label = mtr("Take off", "卸下") }
		end
		if can_use then
			actions[#actions + 1] = { action = "use", label = mtr("Use", "使用") }
		end
	elseif o.__transmo then
		-- Transmo chest items: allow direct Wield/Wear without forcing To Bag first!
		if can_wear then
			actions[#actions + 1] = { action = "wear", label = wearLabel() }
		end
		if same_actor then
			actions[#actions + 1] = { action = "toinven", label = mtr("To Bag", "移入背包") }
		end
		if can_transmo_now then
			actions[#actions + 1] = { action = "transmo", label = mtr("Transmogrify", "立即转化") }
		end
	else
		if can_wear then
			actions[#actions + 1] = { action = "wear", label = wearLabel() }
		end
		if can_use then
			actions[#actions + 1] = { action = "use", label = mtr("Use", "使用") }
		end
		if can_to_chest then
			actions[#actions + 1] = { action = "transmo", label = mtr("Transmogrify", "立即转化") }
		end
	end

	-- Tag/Untag now lives in "More..." to keep the bottom bar clean (4-5 buttons),
	-- so "More..." is always enabled for any non-picker selected item.
	local has_extra_more = true

	return actions, has_extra_more
end

function _M:_canMobileBindHotkey(entry)
	if not (entry and entry.object) then return false end
	if self.equip_actor ~= self.inven_actor then return false end
	local p = game and game.getPlayer and game:getPlayer() or (game and game.player)
	if not (self.equip_actor and p and self.equip_actor == p and self.equip_actor.hotkey) then return false end
	return type(entry.object.getName) == "function"
end

local function hasUnsafeInscriptionToken(s)
	return type(s) == "string" and s:gsub("~", ""):gsub("&", "a"):find("#INSCRIPTION#", 1, true) ~= nil
end

function _M:_getMobileHotkeyItemKey(o)
	if type(o) ~= "table" or type(o.getName) ~= "function" then return nil end
	local ok_n, raw_name = pcall(function() return rawget(o, "name") or o.name end)
	if not ok_n then return nil end
	if hasUnsafeInscriptionToken(raw_name) then return nil end
	local ok_tr, tr_name = pcall(function()
		if type(raw_name) == "string" and _t then
			return _t(raw_name, "entity name") or _t("object")
		end
		return _t and _t("object") or "object"
	end)
	if not ok_tr or hasUnsafeInscriptionToken(tr_name) then return nil end
	local ok, key = pcall(o.getName, o, {no_add_name=true, force_id=true, no_count=true})
	if ok and type(key) == "string" and key ~= "" then return key end
	return nil
end

function _M:_getMobileHotkeyDisplayName(o)
	if type(o) ~= "table" then return nil end
	return MobileCompare.getSafeObjectDisplayName(o, {no_add_name=true, no_count=true, do_color=false})
end

function _M:_findItemHotkeySlots(o)
	local slots = {}
	local item_key = self:_getMobileHotkeyItemKey(o)
	local hks = self.equip_actor and self.equip_actor.hotkey
	if not (item_key and hks) then return slots end
	local max_slots = math.max(12, 12 * math.max(1, self.equip_actor.nb_hotkey_pages or 1))
	for i = 1, max_slots do
		local hk = hks[i]
		if hk and hk[1] == "inventory" and hk[2] == item_key then
			slots[#slots + 1] = i
		end
	end
	return slots
end

function _M:mobileBindHotkeyDialog(entry)
	if not self:_canMobileBindHotkey(entry) then return false end
	local target_obj = entry.object
	local target_inven = entry.inven
	local target_worn = self:_isItemWorn(entry.inven)
	local item_key = self:_getMobileHotkeyItemKey(target_obj)
	if not item_key then return false end
	local disp_name = self:_getMobileHotkeyDisplayName(target_obj) or _t"Item"
	local pages = math.max(1, self.equip_actor.nb_hotkey_pages or 1)
	local cur_page = util.bound(self.equip_actor.hotkey_page or 1, 1, pages)
	local dp_fn = (util and util.dp) or function(v) return v end
	local btn_h = math.max(44, math.floor(dp_fn(44)))
	local gap = 6
	local cols = 4
	local rows = 3
	local cell_w = math.max(84, math.floor(dp_fn(76)))
	local dw = cols * cell_w + (cols - 1) * gap + 24
	local dh = (rows + 1) * btn_h + rows * gap + math.max(96, math.floor(dp_fn(56)))
	local function bindTitle()
		if pages > 1 then
			return mtr("Bind %s (Page %d/%d)", "绑定 %s (第 %d/%d 页)"):format(disp_name, cur_page, pages)
		end
		return mtr("Bind %s", "绑定 %s"):format(disp_name)
	end
	local d = Dialog.new(bindTitle(), dw, dh)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	if d.resize then d:resize(d.w, d.h, true, true) end

	local function resolveLiveForBind()
		local live = self:resolveLiveMobileItem(target_obj, target_inven, nil, target_worn)
		if not live or not live.object or not self:_canMobileBindHotkey(live) then
			self:generateList()
			self:revalidateMobileSelection()
			return nil
		end
		return live
	end

	local function slotLabel(slot)
		local hk = self.equip_actor.hotkey and self.equip_actor.hotkey[slot]
		if hk and hk[1] == "inventory" and hk[2] == item_key then
			return ("[%d] *"):format(slot)
		end
		return (_t"Slot %d"):format(slot)
	end

	local function bindTargetSlot(target_slot)
		game:unregisterDialog(d)
		local live = resolveLiveForBind()
		if not live then return end
		local live_key = self:_getMobileHotkeyItemKey(live.object)
		if not live_key then return end
		local live_disp = self:_getMobileHotkeyDisplayName(live.object) or disp_name
		self.equip_actor.hotkey[target_slot] = {"inventory", live_key}
		self.equip_actor.changed = true
		if self.is_mobile and self.c_inven and self.c_inven.generateList then
			self:generateList()
		end
		local cap_disp = live_disp.capitalize and live_disp:capitalize() or live_disp
		self:simplePopup(("Hotkey %s assigned"):tformat(target_slot),
			("%s assigned to hotkey %s"):tformat(cap_disp, target_slot))
	end

	local avail_ih = d.ih or (dh - 24)
	local inner_w = math.max(120, (d.iw or (dw - 10)) - 12)
	local eff_gap = math.min(gap, math.max(2, math.floor(avail_ih * 0.025)))
	local eff_btn_h = math.min(btn_h, math.max(24, math.floor((avail_ih - 8 - eff_gap * rows) / (rows + 1))))

	local b_unbind = Button.new{
		text = mtr("Unbind", "解绑"),
		height = eff_btn_h,
		fct = function()
			game:unregisterDialog(d)
			local live = resolveLiveForBind()
			if live and live.object then
				self:mobileUnbindItemHotkey(live.object)
			end
		end,
	}
	local actual_btn_h = b_unbind.h or eff_btn_h
	local grid_needed_h = 4 + rows * actual_btn_h + (rows - 1) * eff_gap + eff_gap + actual_btn_h + 4
	local slot_buttons = {}
	local uis = {}

	if grid_needed_h <= avail_ih then
		local function rebuildLabels()
			if d.updateTitle then d:updateTitle(bindTitle()) end
			local base = (cur_page - 1) * 12
			for i = 1, 12 do
				local slot = base + i
				local b = slot_buttons[i]
				if b then
					b._slot = slot
					b.text = slotLabel(slot)
					if b.generate then b:generate() end
				end
			end
		end
		local actual_cell_w = math.max(28, math.floor((inner_w - eff_gap * (cols - 1)) / cols))
		local req_w = math.max(12, actual_cell_w - 16)
		local base = (cur_page - 1) * 12
		for i = 1, 12 do
			local r = math.floor((i - 1) / cols)
			local c = (i - 1) % cols
			local slot = base + i
			local b = Button.new{
				text = slotLabel(slot),
				width = req_w,
				height = eff_btn_h,
				fct = function()
					local target_slot = slot_buttons[i]._slot
					bindTargetSlot(target_slot)
				end,
			}
			b._slot = slot
			slot_buttons[i] = b
			uis[#uis + 1] = { left = 6 + c * (actual_cell_w + eff_gap), top = 4 + r * (actual_btn_h + eff_gap), ui = b }
		end
		uis[#uis + 1] = { hcenter = 0, bottom = 4, ui = b_unbind }
		if pages > 1 then
			local nav_w = math.max(16, math.min(math.floor(dp_fn(40)) - 16, math.floor((inner_w - b_unbind.w - eff_gap * 2) / 2) - 16))
			local b_pp = Button.new{text = "<", width = nav_w, height = eff_btn_h, fct = function()
				cur_page = cur_page > 1 and (cur_page - 1) or pages
				rebuildLabels()
			end}
			local b_pn = Button.new{text = ">", width = nav_w, height = eff_btn_h, fct = function()
				cur_page = cur_page < pages and (cur_page + 1) or 1
				rebuildLabels()
			end}
			uis[#uis + 1] = { left = 6, bottom = 4, ui = b_pp }
			uis[#uis + 1] = { right = 6, bottom = 4, ui = b_pn }
		end
	else
		-- Ultra-short screen fallback: scrollable VariableList containing all hotkey slots across all pages
		local list_h = math.max(40, avail_ih - actual_btn_h - 12)
		local total_slots = pages * 12
		local vitems = {}
		for s = 1, total_slots do
			local slot_num = s
			vitems[s] = {
				name = slotLabel(slot_num),
				_slot = slot_num,
				fct = function() bindTargetSlot(slot_num) end,
			}
		end
		local VariableList = require("engine.ui.VariableList")
		local vlist = VariableList.new{
			width = inner_w,
			max_height = list_h,
			min_items_shown = 0,
			list = vitems,
			button_style = true,
			min_item_h = math.min(math.max(32, math.floor(dp_fn(36))), math.max(24, math.floor(list_h * 0.45))),
			item_pad_y = 4,
			item_pad_x = 8,
			item_gap = 4,
			fct = function(it) if it and it.fct then it.fct() end end,
		}
		d.c_slots_list = vlist
		uis[#uis + 1] = { left = 6, top = 4, ui = vlist }
		uis[#uis + 1] = { hcenter = 0, bottom = 4, ui = b_unbind }
	end
	d._slot_buttons = slot_buttons
	d:loadUI(uis)
	d:setupUI(false, false)
	self._mobile_bind_dialog = d
	game:registerDialog(d)
	return true
end

function _M:mobileUnbindItemHotkey(o)
	if self.equip_actor ~= self.inven_actor then return false end
	local p = game and game.getPlayer and game:getPlayer() or (game and game.player)
	if not (o and self.equip_actor and p and self.equip_actor == p and self.equip_actor.hotkey) then return false end
	local item_key = self:_getMobileHotkeyItemKey(o)
	if not item_key then return false end
	local max_slots = math.max(12, 12 * math.max(1, self.equip_actor.nb_hotkey_pages or 1))
	local removed = false
	for i = 1, max_slots do
		local hk = self.equip_actor.hotkey[i]
		if hk and hk[1] == "inventory" and hk[2] == item_key then
			self.equip_actor.hotkey[i] = nil
			removed = true
		end
	end
	if removed then self.equip_actor.changed = true end
	return removed
end

function _M:getMobilePrimarySpec(entry)
	local actions = self:getMobileActionSpecs(entry)
	return actions[1]
end

local function setMobileBtnVisible(dlg, btn, visible)
	if not btn then return end
	btn.hide = not visible
	if dlg.toggleDisplay and dlg.ui_by_ui and dlg.ui_by_ui[btn] then
		dlg:toggleDisplay(btn, visible)
	end
end

local function positionMobileBtn(dlg, btn, x)
	if not btn then return end
	if dlg.ui_by_ui and dlg.ui_by_ui[btn] then
		local ux = (dlg.ix or 0) + x
		dlg.ui_by_ui[btn].left = x
		dlg.ui_by_ui[btn].x = ux
		if btn.mouse then
			btn.mouse.delegate_offset_x = ux
		end
	end
end

-- Dialog can reposition child widgets, but their viewports and mouse zones
-- depend on the pane sizes. Rebuild those together without rebinding keys.
function _M:_mobileReflow()
	if not self.is_mobile or not self.c_inven then return false end
	local w, h = mobileDimensions()
	local x, y = self.display_x, self.display_y
	self:resize(w, h, true)
	if self._inventory_w == self.iw and self._inventory_h == self.ih and self._inventory_scale == util.dp(100) then
		if x ~= self.display_x or y ~= self.display_y then
			local scroll = self.c_inven.c_inven.scrollbar
			local pos = scroll and scroll.pos
			self:generate()
			self:_layoutUIs(3, true)
			if pos then scroll.pos = pos end
		end
		return true
	end

	local bag, equipped, desc = self.c_inven, self.c_equipped_list, self.c_desc
	local focus, mode = self:getFocus(), self.mobile_equip_view_mode
	local frame = self.c_doll.focus_ui and self.c_doll.focus_ui.ui
	local field, slot
	for _, name in ipairs{"c_inven", "c_doll", "c_equipped_list", "c_desc", "b_mobile_compare",
		"b_mobile_drop", "b_mobile_more", "b_mobile_close", "b_mobile_weapon_set",
		"c_equip_view_tab", "b_bag_view_tab", "b_doll_view_tab"} do
		if focus and self[name] == focus then field = name break end
	end
	for i, widget in ipairs(self.b_mobile_actions) do
		if widget == focus then slot = i break end
	end
	if mode == "bag" and (focus == self.c_doll or (self._mobile_three_pane and self.selected_worn)) then mode = "doll" end
	self._last_mouse_ui, self.cur_item = nil, nil
	self:_buildInventoryLayout(bag)
	if frame then
		for i, entry in ipairs(self.c_doll.uis) do
			local ui = entry.ui
			if ui.inven == frame.inven and ui.item == frame.item and ui.subobject == frame.subobject then
				self.c_doll:setInnerFocus(i)
				break
			end
		end
	end
	-- Resolve the selected object in the new rows before enabling callbacks.
	self:setMobileEquipViewMode(mode)
	local target = slot and self.b_mobile_actions[slot] or self[field]
	local ui = self.ui_by_ui[target]
	if ui and not ui.hidden and target.can_focus and not target.disabled then self:setFocus(target) end
	self._suppress_mobile_select = false

	-- Keep a visible selection below any floating header
	-- without undoing a deliberate scroll away from it.
	local function selectedY(list)
		local row = list.list[list.sel]
		if not row or not self.selected_obj or row.object ~= self.selected_obj then return end
		local y = 0
		for i = 1, list.sel - 1 do y = y + list.list[i].h end
		return y, y + row.h
	end
	local function restoreScroll(old, new)
		local pos = old.scrollbar.pos
		local first, last = selectedY(old)
		if first and first < pos + old.h - old.max_h_columns and last > pos then
			local top, bottom = selectedY(new)
			if top then pos = math.min(top, math.max(pos, bottom - new.h + new.max_h_columns)) end
		end
		new.scrollbar.pos = util.bound(pos, 0, new.scrollbar.max)
		-- Inventory may have displayed the new rows at offset zero during setup.
		new._last_display_offset_y, new._last_display_local_y = nil, nil
	end
	restoreScroll(bag.c_inven, self.c_inven.c_inven)
	restoreScroll(equipped, self.c_equipped_list)
	self.c_desc.scrollbar.pos = util.bound(desc.scrollbar.pos, 0, self.c_desc.scrollbar.max)
	return true
end

function _M:reclampToSafeArea()
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end
	if self.is_mobile and self.updateMobileActionBar then
		self:updateMobileActionBar()
	end
end

function _M:updateMobileActionBar()
	if not self.is_mobile or not self.b_mobile_primary then return end
	local entry = (self.cur_item and self.cur_item.object and self.cur_item.object == self.selected_obj) and self.cur_item or nil
	local actions, has_extra_more = self:getMobileActionSpecs(entry)
	local gap = self._mobile_bar_gap or 4

	if self.is_mobile_picker then
		local spec = actions[1]
		local label = spec and spec.label or mtr("Select", "选择")
		self._mobile_slot_actions = { spec and spec.action or nil }
		self.b_mobile_primary.disabled = not spec
		if self.b_mobile_primary.text ~= label then
			self.b_mobile_primary.text = label
			self.b_mobile_primary:generate()
		end
		setMobileBtnVisible(self, self.b_mobile_primary, true)
		positionMobileBtn(self, self.b_mobile_primary, 0)
		for i = 2, #(self.b_mobile_actions or {}) do
			setMobileBtnVisible(self, self.b_mobile_actions[i], false)
			self.b_mobile_actions[i].disabled = true
		end
		self.b_mobile_more.disabled = true
		setMobileBtnVisible(self, self.b_mobile_more, false)
		self.b_mobile_drop.disabled = true
		setMobileBtnVisible(self, self.b_mobile_drop, false)
		return
	end

	local close_w = (self.b_mobile_close and self.b_mobile_close.w) or 76
	local drop_w = (self.b_mobile_drop and self.b_mobile_drop.w) or 76
	local more_w = (self.b_mobile_more and self.b_mobile_more.w) or 76
	local safety_gap = self._mobile_safety_gap or gap
	local avail_w = math.max(0, (self.iw or 400) - close_w - drop_w - gap - safety_gap)

	-- M11 / Batch 83: Fit as many flat action buttons as width permits (including first button).
	-- When 2-3 actions (e.g. Wield + To Bag/Use + Transmogrify) would overflow at full width,
	-- compactly size action buttons (down to >= dp(52)) so Transmogrify stays directly visible
	-- alongside More/Drop/Close; any still-truncated specs move into _mobile_overflow_actions.
	local max_slots = #(self.b_mobile_actions or {})
	local base_act_w = self._mobile_act_w or 96
	local min_act_w = self._mobile_min_act_w or math.min(base_act_w, 52)
	local target_act_w = base_act_w
	local want_n = math.min(#actions, max_slots)
	if want_n >= 2 then
		local reserve_more_all = (has_extra_more or want_n < #actions) and (more_w + gap) or 0
		local default_need = want_n * base_act_w + (want_n - 1) * gap + reserve_more_all
		if default_need > avail_w then
			local budget_acts = avail_w - reserve_more_all - (want_n - 1) * gap
			local compact_w = math.floor(budget_acts / want_n)
			if compact_w >= min_act_w then
				target_act_w = math.min(base_act_w, compact_w)
			end
		end
	end
	local want_force_w = math.max(10, target_act_w - 16)
	for i = 1, max_slots do
		local btn = self.b_mobile_actions[i]
		if btn and btn.force_w ~= want_force_w then
			btn.force_w = want_force_w
			if i <= want_n and actions[i] then
				btn.text = actions[i].label
			end
			if btn.generate then btn:generate() end
		end
	end

	local shown_n = 0
	local used_w = 0
	self._mobile_overflow_actions = {}
	self._mobile_has_extra_more = has_extra_more
	for i = 1, #actions do
		if i > max_slots then
			break
		end
		local btn = self.b_mobile_actions[i]
		local bw = btn.w or target_act_w
		local need_more_after = has_extra_more or (i < #actions)
		local reserve_more = need_more_after and (more_w + gap) or 0
		local next_w = used_w + (shown_n > 0 and gap or 0) + bw
		if next_w + reserve_more <= avail_w then
			shown_n = i
			used_w = next_w
		else
			break
		end
	end
	for i = shown_n + 1, #actions do
		self._mobile_overflow_actions[#self._mobile_overflow_actions + 1] = actions[i]
	end

	local show_more = (entry ~= nil) and (has_extra_more or #self._mobile_overflow_actions > 0)
	self._mobile_slot_actions = {}
	local cx = 0
	for i = 1, max_slots do
		local btn = self.b_mobile_actions[i]
		if i <= shown_n then
			local spec = actions[i]
			self._mobile_slot_actions[i] = spec.action
			btn.disabled = false
			if btn.text ~= spec.label then
				btn.text = spec.label
				btn:generate()
			end
			setMobileBtnVisible(self, btn, true)
			positionMobileBtn(self, btn, cx)
			cx = cx + (btn.w or 80) + gap
		elseif i == 1 and not entry then
			local idle_lbl = mtr("Use", "使用")
			btn.disabled = true
			if btn.text ~= idle_lbl then
				btn.text = idle_lbl
				btn:generate()
			end
			setMobileBtnVisible(self, btn, true)
			positionMobileBtn(self, btn, 0)
			cx = (btn.w or 80) + gap
		else
			btn.disabled = true
			setMobileBtnVisible(self, btn, false)
		end
	end

	self.b_mobile_more.disabled = not show_more
	setMobileBtnVisible(self, self.b_mobile_more, show_more)
	if show_more then
		positionMobileBtn(self, self.b_mobile_more, cx)
	end

	setMobileBtnVisible(self, self.b_mobile_drop, true)
	self.b_mobile_drop.disabled = not self:_canDropMobileItem(entry)
end

function _M:mobileActionSlot(idx)
	local act = self._mobile_slot_actions and self._mobile_slot_actions[idx]
	if not act then return false end
	return self:mobileRunAction(act)
end

function _M:_canDropMobileItem(entry)
	if self.is_mobile_picker then return false end
	if not entry or not entry.object or not self.inven_actor or self.inven_actor.dead or self.equip_actor ~= self.inven_actor then return false end
	if self:_isItemWorn(entry.inven) then return false end
	local o = entry.object
	return (not o.__tagged) and (not o.plot)
end

function _M:_mobileRefreshAfterAction(stop)
	if self.c_inven and self.c_inven.c_inven and self.c_inven.c_inven.scrollbar then
		self.equip_actor.inv_scroll = self.c_inven.c_inven.scrollbar.pos or 0
	end
	if stop then
		game:unregisterDialog(self)
		return
	end
	-- Dialog.generate resolves the live title and restores the scrollbar.
	-- Do this once, after the list has its new scroll range.
	self:generateList()
	self:generate()
end

function _M:mobileRunAction(act, explicit_entry)
	local entry = explicit_entry or self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	-- M11: Re-verify requested action is still valid for this live entry before executing
	local specs = self:getMobileActionSpecs(entry)
	local allowed = false
	for i = 1, #specs do
		if specs[i].action == act then allowed = true; break end
	end
	if not allowed and not self.is_mobile_picker then
		if act == "tag" and not entry.object.__tagged then
			allowed = true
		elseif act == "untag" and entry.object.__tagged then
			allowed = true
		end
	end
	if not allowed then
		self:generateList()
		return false
	end
	local o, inven, item = entry.object, entry.inven, entry.item
	local worn = self:_isItemWorn(inven)
	if act == "select" then
		if self.action then
			if self.action(o, inven, item, "left", "button") then
				game:unregisterDialog(self)
			end
			return true
		end
		return false
	elseif act == "wear" then
		if worn then return false end
		self.equip_actor:doWear(inven, item, o, self.inven_actor)
		self:_mobileRefreshAfterAction(false)
		return true
	elseif act == "takeoff" then
		if not worn then return false end
		self.equip_actor:doTakeoff(inven, item, o, nil, self.inven_actor)
		self:_mobileRefreshAfterAction(false)
		return true
	elseif act == "tinker-remove" then
		if not worn then return false end
		local inv_tbl = type(inven) == "table" and inven or (self.equip_actor and self.equip_actor.getInven and self.equip_actor:getInven(inven))
		if type(inv_tbl) == "table" and inv_tbl[item] then
			self.equip_actor:doTakeoffTinker(inv_tbl[item], o)
			if self.equip_actor.sortInven then self.equip_actor:sortInven() end
		end
		self:_mobileRefreshAfterAction(false)
		return true
	elseif act == "toinven" then
		if worn or not o.__transmo then return false end
		o.__transmo = false
		if self.inven_actor.checkEncumbrance then self.inven_actor:checkEncumbrance() end
		self:_mobileRefreshAfterAction(false)
		return true
	elseif act == "transmo" then
		local was_in_chest = o.__transmo and true or false
		if not self:_canTransmoMobileItem(entry, was_in_chest) then
			self:generateList()
			return false
		end
		local target_obj, target_inven = o, inven
		local word = (self.inven_actor.transmoGetWord and self.inven_actor:transmoGetWord()) or mtr("transmogrify", "转化")
		local cap_word = word.capitalize and word:capitalize() or word
		local obj_name = getSafeObjectDisplayName(o, {})
		self:yesnoPopup(cap_word, ("Really %s %s"):tformat(word, obj_name), function(ret)
			if not ret then return end
			local live = self:resolveLiveMobileItem(target_obj, target_inven, nil, false)
			if not self:_canTransmoMobileItem(live, was_in_chest) then
				self:generateList()
				return
			end
			if self.inven_actor.transmoInven then
				self.inven_actor:transmoInven(live.inven, live.item, live.object)
			end
			self:_mobileRefreshAfterAction(false)
		end)
		return true
	elseif act == "untag" then
		o.__tagged = nil
		self:_mobileRefreshAfterAction(false)
		return true
	elseif act == "tag" then
		local target_obj, target_inven, target_worn = o, inven, worn
		local d = require("engine.dialogs.GetText").new(_t"Tag object (tagged objects can not be destroyed or dropped)", _t"Tag:", 2, 25, function(tag)
			if not tag then return end
			local live = self:resolveLiveMobileItem(target_obj, target_inven, nil, target_worn)
			if not live or not live.object then
				self:generateList()
				return
			end
			live.object.__tagged = tag
			live.object.__transmo = false
			self:_mobileRefreshAfterAction(false)
		end)
		game:registerDialog(d)
		return true
	elseif act == "use" then
		if self.no_use_allowed then return false end
		if o.wornInven and o:wornInven() and not o.wielded and not o.use_no_wear then
			self:simplePopup(_t"Impossible", _t"You must wear this object to use it!")
			return false
		end
		if self.inven_actor.playerUseItem then
			local used = self.inven_actor:playerUseItem(o, item, inven)
			if used then
				self:_mobileRefreshAfterAction(true)
				return true
			end
			self:_mobileRefreshAfterAction(false)
			return false
		end
	end
	return false
end

function _M:mobilePrimaryAction()
	local entry = self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	local spec = self:getMobilePrimarySpec(entry)
	if not spec then
		self:updateMobileActionBar()
		return false
	end
	return self:mobileRunAction(spec.action)
end

function _M:mobileMoreAction()
	if self.is_mobile_picker then return false end
	local entry = self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	local overflow = self._mobile_overflow_actions or {}
	local can_bind = self:_canMobileBindHotkey(entry)
	local tag_spec = entry.object.__tagged
		and { action = "untag", label = mtr("Untag", "取消标记") }
		or { action = "tag", label = mtr("Tag", "标记") }
	local list = {}
	for i = 1, #overflow do
		local spec = overflow[i]
		list[#list + 1] = { name = spec.label, spec = spec }
	end
	list[#list + 1] = { name = tag_spec.label, spec = tag_spec }
	if can_bind then
		list[#list + 1] = { name = mtr("Bind to Hotkey", "绑定快捷键"), bind_hotkey = true }
		if #self:_findItemHotkeySlots(entry.object) > 0 then
			list[#list + 1] = { name = mtr("Unbind Hotkey", "解绑快捷键"), unbind_hotkey = true }
		end
	end
	if self.action then
		list[#list + 1] = { name = mtr("More options...", "更多原版操作..."), raw_more = true }
	end
	local obj_name = getSafeObjectDisplayName(entry.object, {})
	local target_obj, target_inven = entry.object, entry.inven
	local target_worn = self:_isItemWorn(target_inven)
	Dialog:listPopup(obj_name, mtr("Choose an action:", "选择操作："), list, 280, 320, function(choice)
		if not choice then return end
		local live = self:resolveLiveMobileItem(target_obj, target_inven, nil, target_worn)
		if not live or not live.object or self:_isItemWorn(live.inven) ~= target_worn then
			self:generateList()
			return
		end
		if choice.bind_hotkey then
			self:mobileBindHotkeyDialog(live)
		elseif choice.unbind_hotkey then
			if self:mobileUnbindItemHotkey(live.object) then
				self:generateList()
			end
		elseif choice.raw_more then
			if self.action and self.action(live.object, live.inven, live.item, "left", "button") then
				game:unregisterDialog(self)
			end
		elseif choice.spec then
			self:mobileRunAction(choice.spec.action, live)
		end
	end)
	return true
end

function _M:_resolveLiveDropTarget(orig_actor, target_obj)
	local actor = self.inven_actor
	if not actor or actor ~= orig_actor or actor.dead then return nil end
	if self.equip_actor ~= actor then return nil end
	if self.actor ~= nil and self.actor ~= actor then return nil end
	if type(actor.getInven) ~= "function" then return nil end
	local live_bag = actor:getInven("INVEN") or (actor.INVEN_INVEN and actor:getInven(actor.INVEN_INVEN))
	if type(live_bag) ~= "table" then return nil end
	local live_idx = findObjectInLiveInven(live_bag, target_obj, nil)
	if not live_idx then return nil end
	local live = { inven = actor.INVEN_INVEN, item = live_idx, object = target_obj }
	if not self:_canDropMobileItem(live) then return nil end
	return actor, live
end

function _M:mobileDropAction()
	if self.is_mobile_picker then return false end
	local drop_actor = self.inven_actor
	if not drop_actor or drop_actor.dead or self.equip_actor ~= drop_actor then
		self:updateMobileActionBar()
		return false
	end
	local entry = self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	local o = entry.object
	local init_actor, init_live = self:_resolveLiveDropTarget(drop_actor, o)
	if not init_actor or not init_live then
		self:updateMobileActionBar()
		return false
	end
	local on_done = function() self:_mobileRefreshAfterAction(false) end
	local count = o.getNumber and o:getNumber() or 1
	local function abortDrop()
		self.selected_obj = nil
		self.selected_inven = nil
		self.selected_worn = false
		self.cur_item = nil
		if self.inven_actor and not self.inven_actor.dead then
			self:generateList()
		else
			self:updateMobileActionBar()
		end
	end
	if count > 1 then
		local drop_obj = o
		game:registerDialog(GetQuantity.new(_t"Drop how many?", ("1 to %d"):tformat(count), count, count, function(qty)
			if not qty or qty < 1 then return end
			local actor, live = self:_resolveLiveDropTarget(drop_actor, drop_obj)
			local cur_count = (live and live.object and live.object.getNumber) and live.object:getNumber() or (live and live.object and 1 or 0)
			if not actor or not live or cur_count < qty then
				abortDrop()
				return
			end
			actor:doDrop(live.inven, live.item, on_done, qty)
		end, 1))
	else
		local drop_obj = o
		local obj_name = getSafeObjectDisplayName(o, {no_add_name=true})
		self:yesnoPopup(
			mtr("Drop item", "丢弃物品"),
			mtr("Really drop %s?", "确定丢弃 %s？"):format(obj_name),
			function(ret)
				if not ret then return end
				local actor, live = self:_resolveLiveDropTarget(drop_actor, drop_obj)
				if not actor or not live then
					abortDrop()
					return
				end
				actor:doDrop(live.inven, live.item, on_done)
			end
		)
	end
	return true
end

function _M:findTinkerSpot(tinker)
	return self.equip_actor:findTinkerSpot(tinker)
end
