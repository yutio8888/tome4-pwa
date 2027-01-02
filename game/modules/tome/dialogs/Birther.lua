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
local Birther = require "engine.Birther"
local List = require "engine.ui.List"
local TreeList = require "engine.ui.TreeList"
local ListColumns = require "engine.ui.ListColumns"
local Button = require "engine.ui.Button"
local Dropdown = require "engine.ui.Dropdown"
local Textbox = require "engine.ui.Textbox"
local Checkbox = require "engine.ui.Checkbox"
local Textzone = require "engine.ui.Textzone"
local ImageList = require "engine.ui.ImageList"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local NameGenerator = require "engine.NameGenerator"
local NameGenerator2 = require "engine.NameGenerator2"
local Savefile = require "engine.Savefile"
local Module = require "engine.Module"
local Tiles = require "engine.Tiles"
local Particles = require "engine.Particles"
local CharacterVaultSave = require "engine.CharacterVaultSave"
local Object = require "mod.class.Object"
local OptionTree = require "mod.dialogs.OptionTree"
local Entity = require "engine.Entity"

module(..., package.seeall, class.inherit(Birther))

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

_M.cosmetic_options_config = {
	hairs = "single",
	skin = "single",
	facial_features = "multiple",
	tatoos = "single",
	horns = "single",
	tail = "single",
	behinds = "multiple",
	special = "multiple",
	golem = "single",
}

function _M:setSubclassIcon(t)
	t.image32 = "class-icons/"..(t.name:lower():gsub("[^a-z0-9]", "_")).."_32_bg.png"
	t.image128 = "class-icons/"..(t.name:lower():gsub("[^a-z0-9]", "_")).."_128_bg.png"
	if not Tiles:hasImage(t.image32) then
		t.image32 = "class-icons/unknown_32_bg.png"
		t.image128 = "class-icons/unknown_128_bg.png"
	end
	t.display_entity32 = Entity.new{image=t.image32}
	t.display_entity128 = Entity.new{image=t.image128}
end
for _, t in pairs(_M.birth_descriptor_def.subclass) do _M:setSubclassIcon(t) end

function _M:getMobileCloseTopInset()
	if self.is_mobile then return 0 end
	return Dialog.getMobileCloseTopInset(self)
end

local function sanitizeDisplayName(name)
	return tostring(name or ""):gsub("#", "＃")
end

local function mtrZh(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function getMobileBirtherDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea()) or nil
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 600)
	local pad = 12
	local dw = math.max(1, math.floor(sw - pad))
	local dh = math.max(1, math.floor(sh - pad))
	return dw, dh, sw, sh
end

local function fitRowButtons(buttons, max_w, gap, keep_tighter)
	local n = #buttons
	if n == 0 then return end
	local prev_caps = {}
	local total = gap * math.max(0, n - 1)
	for i, b in ipairs(buttons) do
		if keep_tighter then
			prev_caps[i] = b.force_w
		elseif b.force_w then
			b.force_w = nil
			if b.generate then b:generate() end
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
					local want_fw = math.max(2, share - 16)
					if keep_tighter and prev_caps[i] then
						want_fw = math.min(prev_caps[i], want_fw)
					end
					b.force_w = want_fw
					if b.generate then b:generate() end
				end
			end
			break
		end
	end
end

local function clampDropdownHeight(dd, max_h)
	if not dd or not max_h or max_h <= 0 or (dd.h or 0) <= max_h then return end
	dd.h = math.max(16, math.floor(max_h))
	dd.height = dd.h
	if dd.makeFrame then
		dd.frame = dd:makeFrame("ui/textbox", dd.w, dd.h)
		dd.frame_sel = dd:makeFrame("ui/textbox-sel", dd.w, dd.h)
	end
	if dd.mouse then
		dd.mouse:reset()
		dd.mouse:allowDownEvent(true)
		dd._btn_down = false
		dd.mouse:registerZone(0, 0, dd.w, dd.h, function(button, x, y, xrel, yrel, bx, by, event)
			if event == "button-down" and button == "left" then
				dd._btn_down = true
			elseif event == "button" and button == "left" then
				local was_down = dd._btn_down
				dd._btn_down = false
				if was_down then dd:showSelect() end
			elseif event == "out" then
				dd._btn_down = false
			end
		end, nil, nil, true)
	end
end

local function clampCheckboxHeight(cb, max_h)
	if not cb or not max_h or max_h <= 0 or (cb.h or 0) <= max_h then return end
	cb.h = math.max(16, math.floor(max_h))
	if cb.mouse then
		cb.mouse:reset()
		cb.mouse:registerZone(0, 0, cb.w, cb.h, function(button, x, y, xrel, yrel, bx, by, event)
			if event == "button" then cb:select() end
		end)
	end
end

local function setButtonHeight(btn, h)
	if not btn then return end
	btn.force_h = h
	if btn.generate then btn:generate() end
end

local function fitTextboxToWidth(tb, max_w, fallback_title)
	if not tb then return end
	while (tb.w or 0) > max_w and (tb.chars or 0) > 4 do
		tb.chars = tb.chars - 1
		if tb.generate then tb:generate() else break end
	end
	if (tb.w or 0) > max_w and tb.title and tb.title ~= "" then
		tb._mobile_orig_title = tb._mobile_orig_title or tb.title
		tb._mobile_input_title = fallback_title or tb.title
		tb.title = ""
		tb.size_title = ""
		tb.title_w = nil
		tb.title_tex = nil
		tb.chars = math.max(4, math.floor((max_w - 16) / math.max(1, tb.font_mono_w or 8)))
		if tb.generate then tb:generate() end
	end
	while (tb.w or 0) > max_w and (tb.chars or 0) > 2 do
		tb.chars = tb.chars - 1
		if tb.generate then tb:generate() else break end
	end
end

-- Resolve against the live list: campaign changes replace the row objects.
local function showBasicChoice(self, field)
	if self.mobile_tab ~= 1 then return end
	field = field or self._mobile_basic_field or self.c_permadeath
	if not field then return end
	self._mobile_basic_field = field
	if field.c_list then
		self:updateDesc(field.c_list.list[field.c_list.sel])
	elseif field == self.c_female or field == self.c_male then
		self.c_desc:switchItem(field, self.birth_descriptor_def.sex[field == self.c_female and "Female" or "Male"].desc)
	end
end

local function popupOpen(field)
	return field and field.popup and game.hasDialog and game:hasDialog(field.popup)
end

local function basicDropdown(self, width, list, use)
	local field
	field = Dropdown.new{width=width, list=list, nb_items=#list,
		on_select=function()
			-- List:generate also selects row one while the popup is closed.
			if popupOpen(field) then showBasicChoice(self, field) end
		end,
		fct=function(item)
			-- Dropdown also invokes fct on EXIT after restoring the original row.
			if item and (item.locked or field.c_list.sel ~= field.previous) then use(self, item) end
			-- EXIT and locked choices restore the previous selection silently.
			showBasicChoice(self, field)
		end}
	return field
end

function _M:_restoreMobileDropdownSels()
	local d = self.descriptors_by_type or {}
	local function restore(dd, want_id)
		if popupOpen(dd) then return end
		if not (dd and dd.c_list and dd.c_list.list and want_id) then return end
		for i, item in ipairs(dd.c_list.list) do
			if item and item.id == want_id then
				dd.c_list.sel = i
				break
			end
		end
	end
	restore(self.c_campaign, d.world or self.default_campaign)
	restore(self.c_difficulty, d.difficulty or self.default_difficulty)
	restore(self.c_permadeath, d.permadeath or self.default_permadeath)
end

local function birthChoiceAt(tree, x, y)
	if tree:_hasMobileListScroll() and x >= tree.w - tree.scrollbar.w then return end
	local index = tree.scroll + math.floor(y / tree.fh)
	return index, tree.list[index]
end

function _M:_buildMobileLayout(is_reflow)
	local dp_fn = (util and util.dp) or function(v) return v end
	local target_h = math.max(40, math.floor(dp_fn(40)))
	local m_gap = (self.ih < 260 or self.iw < 360) and 2 or math.max(4, math.floor(dp_fn(4)))
	-- Keep >= 40dp touch targets on normal screens; clamp cleanly on ultra-short viewports (e.g. 320x240)
	local min_body_need = (self.ih < 260) and math.min(146, math.floor(self.ih * 0.74)) or 146
	local max_bar_h = math.max(20, math.floor((self.ih - min_body_need - m_gap * 2) / 2))
	local m_tab_h = math.min(target_h, max_bar_h)
	local m_nav_h = math.min(target_h, max_bar_h)
	local m_btn_h = math.min(target_h, (self.ih < 260) and math.max(20, math.floor((self.ih - m_tab_h - m_nav_h - m_gap * 4) / 4)) or max_bar_h)

	local m_close_reserve = 0
	if self.hasMobileCloseButton and self:hasMobileCloseButton() and self.getMobileCloseRect then
		local _, _, cbw = self:getMobileCloseRect()
		m_close_reserve = (cbw or 0) + m_gap
	end
	local m_tab_bar_w = math.max(1, self.iw - m_close_reserve)
	local m_three_col = (self.iw >= math.max(560, math.floor(dp_fn(560))))
	local sep_probe = Separator.new{dir="horizontal", size=20}
	local sep_w = sep_probe.w or 8
	local sep_slot = math.max(sep_w + m_gap, 8)
	local m_avail_body_w = math.max(1, self.iw - sep_slot)
	local m_right_w = math.min(math.max(80, math.floor(m_avail_body_w * 0.45)), math.max(1, m_avail_body_w - math.min(80, math.floor(m_avail_body_w * 0.5))))
	local m_left_w = math.max(1, m_avail_body_w - m_right_w)

	if not is_reflow then
		self.c_female = Checkbox.new{title=_t"Female", default=true,
			fct=function() end,
			on_change=function(s) self.c_male.checked = not s self:setDescriptor("sex", s and "Female" or "Male") end
		}
		self.c_male = Checkbox.new{title=_t"Male", default=false,
			fct=function() end,
			on_change=function(s) self.c_female.checked = not s self:setDescriptor("sex", s and "Male" or "Female") end
		}
	else
		if self.c_female.generate then self.c_female:generate() end
		if self.c_male.generate then self.c_male:generate() end
	end
	local sex_pair_w = (self.c_female.w or 0) + m_gap + (self.c_male.w or 0)
	if sex_pair_w > m_left_w and m_avail_body_w - sex_pair_w >= 72 then
		m_left_w = sex_pair_w
		m_right_w = math.max(72, m_avail_body_w - m_left_w)
	end

	local m_race_w = m_three_col and math.max(1, math.floor((m_left_w - m_gap) * 0.48)) or m_left_w
	local m_class_w = m_three_col and math.max(1, m_left_w - m_race_w - m_gap) or m_left_w
	self._mobile_left_w = m_left_w
	self._mobile_right_w = m_right_w
	self.mobile_three_col = m_three_col

	local tab_outer_w = math.max(18, math.floor((m_tab_bar_w - m_gap * 2) / 3))
	local tab_req_w = math.max(2, tab_outer_w - 16)
	local seg_outer_w = math.max(18, math.floor((m_left_w - m_gap) / 2))
	local seg_req_w = math.max(2, seg_outer_w - 16)

	if not is_reflow then
		self.c_ok = Button.new{text=_t"     Play!     ", height=m_nav_h, fct=function() self:atEnd("created") end}
		self.c_random = Button.new{text=mtr("Random!", "随机全部"), height=m_nav_h, fct=function()
			if self.is_mobile then self:mobileRandomBirth() else self:randomBirth() end
		end}
		self.c_premade = Button.new{text=_t"Load premade", height=m_btn_h, fct=function() self:loadPremadeUI() end}
		self.c_tile = Button.new{text=_t"Custom tile", height=m_btn_h, fct=function() self:selectTile() end}
		-- The browser cannot read the native custom tile directory.
		self._mobile_custom_tile = not util.isBrowser()
		self.c_cancel = Button.new{text=_t"Cancel", height=m_nav_h, fct=function() self:atEnd("quit") end}
		self.c_tut = Button.new{text=_t"Tutorial", height=m_btn_h, fct=function() self:tutorial() end}
		self.c_options = Button.new{text=_t"Customize", height=m_btn_h, fct=function() self:customizeOptions() end}
		self.c_options.hide = true
		self._has_cosmetic_options = false
		self.c_extra_options = Button.new{text=_t"Extra Options", height=m_btn_h, fct=function() self:extraOptions() end}
		self._has_extra_options = (game.extra_birth_option_defs and #game.extra_birth_option_defs > 0) and true or false
		self.c_extra_options.hide = not self._has_extra_options

		local m_name_chars = math.max(6, math.min(18, math.floor((m_left_w - 64) / 10)))
		self.c_name = Textbox.new{title=mtrZh("Name: ", "姓名："), text=(not config.settings.cheat and game.player_name == "player") and "" or game.player_name, chars=m_name_chars, max_len=util.isBrowser() and 25 or 50, input_type="name", fct=function()
			if config.settings.cheat then self:makeDefault() end
		end, on_change=function() self:setDescriptor() end, on_mouse = function(button) if button == "right" then self:randomName() end end}
		self.c_random_name = Button.new{text=mtr("Random Name", "随机姓名"), height=m_btn_h, fct=function() self:randomName() end}

		self.b_tab_basics = Button.new{text=mtr("1. Basics", "1. 基础"), width=tab_req_w, height=m_tab_h, fct=function() self:setMobileTab(1) end}
		self.b_tab_raceclass = Button.new{text=mtr("2. Race & Class", "2. 种族与职业"), width=tab_req_w, height=m_tab_h, fct=function() self:setMobileTab(2) end}
		self.b_tab_confirm = Button.new{text=mtr("3. Confirm", "3. 确认"), width=tab_req_w, height=m_tab_h, fct=function() self:setMobileTab(3) end}
		self.b_seg_race = Button.new{text=mtr("Race", "种族"), width=seg_req_w, height=m_tab_h, fct=function() self:setMobileRaceClassMode("race") end}
		self.b_seg_class = Button.new{text=mtr("Class", "职业"), width=seg_req_w, height=m_tab_h, fct=function() self:setMobileRaceClassMode("class") end}
		self.b_prev = Button.new{text=mtr("< Prev", "上一步"), height=m_nav_h, fct=function() self:setMobileTab((self.mobile_tab or 1) - 1) end}
		self.b_next = Button.new{text=mtr("Next >", "下一步"), height=m_nav_h, fct=function() self:setMobileTab((self.mobile_tab or 1) + 1) end}
	else
		self.c_ok.force_w, self.c_random.force_w = nil, nil
		setButtonHeight(self.c_ok, m_nav_h)
		setButtonHeight(self.c_random, m_nav_h)
		setButtonHeight(self.c_cancel, m_nav_h)
		setButtonHeight(self.b_prev, m_nav_h)
		setButtonHeight(self.b_next, m_nav_h)
		setButtonHeight(self.c_premade, m_btn_h)
		setButtonHeight(self.c_tile, m_btn_h)
		setButtonHeight(self.c_tut, m_btn_h)
		setButtonHeight(self.c_options, m_btn_h)
		setButtonHeight(self.c_extra_options, m_btn_h)
		setButtonHeight(self.c_random_name, m_btn_h)

		for _, tb in ipairs({ self.b_tab_basics, self.b_tab_raceclass, self.b_tab_confirm }) do
			tb.force_w = tab_req_w
			tb.force_h = m_tab_h
			tb:generate()
		end
		for _, sb in ipairs({ self.b_seg_race, self.b_seg_class }) do
			sb.force_w = seg_req_w
			sb.force_h = m_tab_h
			sb:generate()
		end

		-- Restore title & height on c_name when expanding back to wider viewports, preserving text & cursor
		if self.c_name then
			local saved_text = self.c_name.text
			self.c_name.max_height = nil
			if self.c_name._mobile_orig_title and self.c_name.title == "" then
				self.c_name.title = self.c_name._mobile_orig_title
				self.c_name.size_title = self.c_name._mobile_orig_title
				self.c_name.title_w = nil
				self.c_name.title_tex = nil
			end
			self.c_name.chars = math.max(6, math.min(18, math.floor((m_left_w - 64) / 10)))
			if saved_text ~= nil and self.c_name.setText then
				self.c_name:setText(saved_text)
			end
			self.c_name:generate()
		end
	end

	local actual_tab_h = math.max(m_tab_h, self.b_tab_basics.h or m_tab_h, self.b_tab_raceclass.h or m_tab_h, self.b_tab_confirm.h or m_tab_h)
	local actual_nav_h = math.max(m_nav_h, self.c_cancel.h or m_nav_h, self.b_prev.h or m_nav_h, self.b_next.h or m_nav_h, self.c_ok.h or m_nav_h)
	local m_body_top = actual_tab_h + m_gap
	local m_body_h = math.max(24, self.ih - m_body_top - actual_nav_h - m_gap)
	self._mobile_body_top = m_body_top
	self._mobile_body_h = m_body_h

	fitTextboxToWidth(self.c_name, m_left_w, mtrZh("Name", "姓名"))
	fitRowButtons({ self.c_random_name }, m_left_w, m_gap)
	if self._has_cosmetic_options and self._mobile_custom_tile then
		fitRowButtons({ self.c_tile, self.c_options }, m_left_w, m_gap)
	else
		fitRowButtons({ self.c_tile }, m_left_w, m_gap)
		fitRowButtons({ self.c_options }, m_left_w, m_gap)
	end
	if self._has_extra_options then
		fitRowButtons({ self.c_premade, self.c_extra_options }, m_left_w, m_gap)
	else
		fitRowButtons({ self.c_premade }, m_left_w, m_gap)
		fitRowButtons({ self.c_extra_options }, m_left_w, m_gap)
	end

	if m_three_col then
		self.c_race_hdr = Textzone.new{auto_width=true, auto_height=true, text="#{bold}##GOLD#"..mtr("Race", "种族").."#LAST##{normal}#"}
		self.c_class_hdr = Textzone.new{auto_width=true, auto_height=true, text="#{bold}##GOLD#"..mtr("Class", "职业").."#LAST##{normal}#"}
	else
		self.c_race_hdr = nil
		self.c_class_hdr = nil
	end

	local dd_w = math.max(40, m_left_w)
	local dd_half_w = math.max(24, math.floor((m_left_w - m_gap) / 2))
	local camp_lbl = _t"Campaign: "
	local diff_lbl = _t"Difficulty: "
	local perma_lbl = mtrZh("Permadeath: ", "永久死亡：")
	if not is_reflow then
		self:generateCampaigns()
		self.c_campaign_text = Textzone.new{auto_width=true, auto_height=true, text=camp_lbl}
		self.c_campaign = basicDropdown(self, dd_w, self.all_campaigns, self.campaignUse)

		-- Apply remembered choices before filtering the next dependent list.
		self:setDescriptor("base", "base")
		self:setDescriptor("world", self.default_campaign)
		self:generateDifficulties()
		self.c_difficulty_text = Textzone.new{auto_width=true, auto_height=true, text=diff_lbl}
		self.c_difficulty = basicDropdown(self, dd_half_w, self.all_difficulties, self.difficultyUse)

		self:setDescriptor("difficulty", self.default_difficulty)
		self:generatePermadeaths()
		self.c_permadeath_text = Textzone.new{auto_width=true, auto_height=true, text=perma_lbl}
		self.c_permadeath = basicDropdown(self, dd_half_w, self.all_permadeaths, self.permadeathUse)
	else
		self.c_campaign_text = Textzone.new{auto_width=true, auto_height=true, text=camp_lbl}
		self.c_campaign.w = dd_w
		if self.c_campaign.generate then self.c_campaign:generate() end
		self.c_difficulty.w = dd_half_w
		if self.c_difficulty.generate then self.c_difficulty:generate() end
		self.c_permadeath.w = dd_half_w
		if self.c_permadeath.generate then self.c_permadeath:generate() end
	end
	-- Measure natural label widths (never previously clamped widths!) so consecutive narrow reflows never widen labels
	local diff_nat_w = (self.font and select(1, self.font:size(diff_lbl))) or 0
	if diff_nat_w + 4 > dd_half_w then
		self.c_difficulty_text = Textzone.new{width=dd_half_w, height=self.font_h + 2, text=diff_lbl}
	else
		self.c_difficulty_text = Textzone.new{auto_width=true, auto_height=true, text=diff_lbl}
	end
	local perma_nat_w = (self.font and select(1, self.font:size(perma_lbl))) or 0
	if perma_nat_w + 4 > dd_half_w then
		self.c_permadeath_text = Textzone.new{width=dd_half_w, height=self.font_h + 2, text=perma_lbl}
	else
		self.c_permadeath_text = Textzone.new{auto_width=true, auto_height=true, text=perma_lbl}
	end

	local m_rc_hdr_h = (m_three_col and self.c_race_hdr and self.c_class_hdr) and (math.max(self.c_race_hdr.h, self.c_class_hdr.h) + 2) or 0
	local actual_seg_h = math.max(m_tab_h, (self.b_seg_race and self.b_seg_race.h) or m_tab_h, (self.b_seg_class and self.b_seg_class.h) or m_tab_h)
	local m_rc_list_h = math.max(24, m_three_col and (m_body_h - m_rc_hdr_h) or (m_body_h - actual_seg_h - m_gap))

	self.c_desc = TextzoneList.new{
		width=m_right_w,
		height=m_body_h,
		dest_area={h=m_body_h},
		scrollbar=true,
		no_color_bleed=true,
	}

	if not is_reflow then
		self:setDescriptor("permadeath", self.default_permadeath)
		self:setDescriptor("sex", "Female")
		self:generateRaces()
	end
	self.c_race = TreeList.new{width=m_race_w, height=m_rc_list_h, scrollbar=true, click_select=true, columns={
		{width=100, display_prop="name"},
	}, tree=self.all_races,
		fct=function(item, sel, v) self:raceUse(item, sel, v) end,
		select=function(item, sel) self:updateDesc(item) end,
		on_expand=function(item) end,
	}

	if not is_reflow then
		self:generateClasses()
	end
	self.c_class = TreeList.new{width=m_class_w, height=m_rc_list_h, scrollbar=true, click_select=true, columns={
		{width=100, display_prop="name"},
	}, tree=self.all_classes,
		fct=function(item, sel, v) self:classUse(item, sel, v) end,
		select=function(item, sel) self:updateDesc(item) end,
		on_expand=function(item) end,
		on_drawitem=function(item, s, startx, h)
			if not item.def or not item.def.display_entity32 then return startx end
			local sc = item.def.display_entity32:getEntityFinalSurface(self.tiles, h, h)
			if sc then s:merge(sc, startx, 0) end
			return startx + h
		end,
	}

	self.c_race.touchChoiceAt = birthChoiceAt
	self.c_class.touchChoiceAt = birthChoiceAt

	local tab_step = tab_outer_w + m_gap
	local seg_step = seg_outer_w + m_gap
	local rc_list_top = m_three_col and (m_body_top + m_rc_hdr_h) or (m_body_top + actual_seg_h + m_gap)
	local m_class_x = m_three_col and (m_race_w + m_gap) or 0

	-- Tab 1 (Basics) compact 2-column stack inside left column (with progressive short-viewport fallback)
	local function vmid(ry, rh, ch) return ry + math.max(0, math.floor((rh - ch) / 2)) end
	local col2_x = dd_half_w + m_gap
	local lbl_gap = (self.ih < 260) and 0 or 2
	local b_y = m_body_top
	local body_bottom = m_body_top + m_body_h
	local camp_lbl_x, camp_x = 0, 0
	local camp_lbl_y = b_y
	local camp_y = camp_lbl_y + self.c_campaign_text.h + lbl_gap
	local diff_lbl_y = camp_y + self.c_campaign.h + m_gap
	local diff_y = diff_lbl_y + math.max(self.c_difficulty_text.h, self.c_permadeath_text.h) + lbl_gap
	local sex_row_y = diff_y + math.max(self.c_difficulty.h, self.c_permadeath.h) + m_gap
	local sex_only_h = math.max(self.c_female.h, self.c_male.h)
	self._mobile_tab1_hide_labels = false

	-- Stage 1: tighten inter-row gaps if 5-row stack overflows body_bottom
	if sex_row_y + sex_only_h > body_bottom then
		camp_y = camp_lbl_y + self.c_campaign_text.h
		diff_lbl_y = camp_y + self.c_campaign.h
		diff_y = diff_lbl_y + math.max(self.c_difficulty_text.h, self.c_permadeath_text.h)
		sex_row_y = diff_y + math.max(self.c_difficulty.h, self.c_permadeath.h)
	end
	-- Stage 2: inline c_campaign_text to the left of c_campaign to save a full label row
	if sex_row_y + sex_only_h > body_bottom then
		local inline_lbl_w = self.c_campaign_text.w or 0
		if inline_lbl_w + m_gap + 40 <= m_left_w then
			camp_x = inline_lbl_w + m_gap
			self.c_campaign.w = math.max(40, m_left_w - camp_x)
			if self.c_campaign.generate then self.c_campaign:generate() end
			camp_y = b_y
			camp_lbl_y = vmid(b_y, self.c_campaign.h, self.c_campaign_text.h)
			diff_lbl_y = camp_y + self.c_campaign.h + 1
			diff_y = diff_lbl_y + math.max(self.c_difficulty_text.h, self.c_permadeath_text.h)
			sex_row_y = diff_y + math.max(self.c_difficulty.h, self.c_permadeath.h) + 1
		end
	end
	-- Stage 3: ultra-short viewport (e.g. 360x240 @ 1.714dp or 640x320 @ 170%): hide static labels & clamp 3 control rows strictly into m_body_h
	if sex_row_y + sex_only_h > body_bottom then
		self._mobile_tab1_hide_labels = true
		camp_x = 0
		self.c_campaign.w = dd_w
		if self.c_campaign.generate then self.c_campaign:generate() end
		local r_gap = (m_body_h >= 72) and 2 or 0
		local avail_3 = math.max(24, m_body_h - r_gap * 2)
		local dd_max_h = math.max(16, math.floor(avail_3 * 0.35))
		local cb_max_h = math.max(16, avail_3 - dd_max_h * 2)
		clampDropdownHeight(self.c_campaign, dd_max_h)
		clampDropdownHeight(self.c_difficulty, dd_max_h)
		clampDropdownHeight(self.c_permadeath, dd_max_h)
		clampCheckboxHeight(self.c_female, cb_max_h)
		clampCheckboxHeight(self.c_male, cb_max_h)
		camp_y = b_y
		diff_y = camp_y + self.c_campaign.h + r_gap
		sex_row_y = diff_y + math.max(self.c_difficulty.h, self.c_permadeath.h) + r_gap
		sex_only_h = math.max(self.c_female.h, self.c_male.h)
	end

	-- Budget outer widths before deciding whether Tutorial fits beside the checkboxes.
	local nav_gap = math.min(math.max(m_gap, math.floor(dp_fn(12))), math.floor(self.iw / 10))
	for _, button in ipairs{self.c_cancel, self.c_tut, self.b_next, self.b_prev} do
		button.force_w = math.max(math.floor(dp_fn(88)) - 16, (button.iw or 0) + math.floor(dp_fn(16)))
		button:generate()
	end
	local tut_x = self.c_female.w + self.c_male.w + m_gap * 4
	local tut_same_row = (tut_x + self.c_tut.w <= m_left_w) and (sex_row_y + math.max(sex_only_h, self.c_tut.h) <= body_bottom)
	local tut_below_y = sex_row_y + sex_only_h + m_gap
	local tut_in_nav = (not tut_same_row) and (tut_below_y + (self.c_tut.h or m_btn_h) > body_bottom)
	local sex_row_h = tut_same_row and math.max(sex_only_h, self.c_tut.h) or sex_only_h

	-- Fit bottom navigation rows cleanly without widening a button past another tab's tighter cap
	if tut_in_nav then
		setButtonHeight(self.c_tut, m_nav_h)
		fitRowButtons({ self.c_cancel, self.c_tut, self.b_next }, self.iw, nav_gap, true)
	else
		fitRowButtons({ self.c_tut }, m_left_w, nav_gap, true)
		fitRowButtons({ self.c_cancel, self.b_next }, self.iw, nav_gap, true)
	end
	fitRowButtons({ self.b_prev, self.c_random, self.c_ok }, self.iw, nav_gap, true)
	if (self.b_prev.w or 0) + nav_gap + (self.b_next.w or 0) > self.iw then
		fitRowButtons({ self.b_prev, self.b_next }, self.iw, nav_gap, true)
	end

	-- Tab 3 (Confirm) compact stack inside left column (handles both cosmetic & extra options dynamically)
	local c_y = m_body_top
	local name_same_row = (self.c_name.w + m_gap + self.c_random_name.w <= m_left_w)
	local name_row_h = name_same_row and math.max(self.c_name.h, self.c_random_name.h) or (self.c_name.h + m_gap + self.c_random_name.h)
	local appear_y = c_y + name_row_h + m_gap
	local appear_h = math.max(self.c_tile.h, self._has_cosmetic_options and self.c_options.h or 0)
	local appear_space = (self._mobile_custom_tile or self._has_cosmetic_options) and (appear_h + m_gap) or 0
	local premade_y = appear_y + appear_space
	local premade_h = math.max(self.c_premade.h, self._has_extra_options and self.c_extra_options.h or 0)
	local tile_premade_same_row = false
	local tab3_single_action_row = false
	local tab3_action_positions = nil
	if premade_y + premade_h > body_bottom then
		-- Ultra-short viewport: pair c_name + c_random_name on 1 row first
		if not name_same_row then
			local rand_w = math.max(36, math.floor(m_left_w * 0.42))
			self.c_random_name.force_w = math.max(2, rand_w - 16)
			self.c_random_name:generate()
			local name_budget = math.max(36, m_left_w - (self.c_random_name.w or rand_w) - m_gap)
			fitTextboxToWidth(self.c_name, name_budget, mtrZh("Name", "姓名"))
			name_same_row = ((self.c_name.w or 0) + m_gap + (self.c_random_name.w or 0) <= m_left_w)
			name_row_h = name_same_row and math.max(self.c_name.h, self.c_random_name.h) or (self.c_name.h + m_gap + self.c_random_name.h)
			appear_y = c_y + name_row_h + m_gap
			premade_y = appear_y + appear_space
		end
		if premade_y + premade_h > body_bottom then
			-- Clamp c_name height if textbox exceeds half the body height
			local name_max_h = math.max(22, math.floor((m_body_h - m_gap) * 0.46))
			if (self.c_name.h or 0) > name_max_h then
				self.c_name.max_height = name_max_h
				self.c_name:generate()
				name_row_h = name_same_row and math.max(self.c_name.h, self.c_random_name.h) or (self.c_name.h + m_gap + self.c_random_name.h)
				appear_y = c_y + name_row_h + m_gap
				premade_y = appear_y + appear_space
			end
		end
		if premade_y + premade_h > body_bottom then
			if self._mobile_custom_tile and not self._has_cosmetic_options and not self._has_extra_options then
				fitRowButtons({ self.c_tile, self.c_premade }, m_left_w, m_gap)
				tile_premade_same_row = true
			else
				-- Place all visible Tab 3 action buttons cleanly on a single fitted row
				local vis_btns = self._mobile_custom_tile and { self.c_tile } or {}
				if self._has_cosmetic_options then vis_btns[#vis_btns + 1] = self.c_options end
				vis_btns[#vis_btns + 1] = self.c_premade
				if self._has_extra_options then vis_btns[#vis_btns + 1] = self.c_extra_options end
				fitRowButtons(vis_btns, m_left_w, m_gap)
				tab3_single_action_row = true
				tab3_action_positions = {}
				local ax = 0
				for _, vb in ipairs(vis_btns) do
					tab3_action_positions[vb] = ax
					ax = ax + (vb.w or 0) + m_gap
				end
			end
		end
	end

	local uis = {
		-- Shared top 3-tab bar (right side reserves space for mobile close '×')
		{left=0, top=0, ui=self.b_tab_basics},
		{left=tab_step, top=0, ui=self.b_tab_raceclass},
		{left=tab_step * 2, top=0, ui=self.b_tab_confirm},

		-- Shared right description panel
		{right=0, top=m_body_top, ui=self.c_desc},
		{left=m_left_w + math.max(0, math.floor((sep_slot - sep_w) / 2)), top=m_body_top, ui=Separator.new{dir="horizontal", size=math.max(20, m_body_h - 4)}},

		-- Tab 1: Basics
		{left=camp_lbl_x, top=camp_lbl_y, ui=self.c_campaign_text, hidden=self._mobile_tab1_hide_labels},
		{left=camp_x, top=camp_y, ui=self.c_campaign},
		{left=0, top=diff_lbl_y, ui=self.c_difficulty_text, hidden=self._mobile_tab1_hide_labels},
		{left=0, top=diff_y, ui=self.c_difficulty},
		{left=col2_x, top=diff_lbl_y, ui=self.c_permadeath_text, hidden=self._mobile_tab1_hide_labels},
		{left=col2_x, top=diff_y, ui=self.c_permadeath},
		{left=0, top=tut_same_row and vmid(sex_row_y, sex_row_h, self.c_female.h) or sex_row_y, ui=self.c_female},
		{left=self.c_female.w + m_gap, top=tut_same_row and vmid(sex_row_y, sex_row_h, self.c_male.h) or sex_row_y, ui=self.c_male},
		tut_in_nav
			and {left=(self.c_cancel.w or 0) + nav_gap, bottom=0, ui=self.c_tut}
			or {left=tut_same_row and (m_left_w - self.c_tut.w) or 0, top=tut_same_row and vmid(sex_row_y, sex_row_h, self.c_tut.h) or tut_below_y, ui=self.c_tut},

		-- Tab 2: Race & Class (3-column side-by-side on wide landscape, segmented fallback on narrow)
		{left=0, top=m_body_top, ui=self.b_seg_race, hidden=true},
		{left=seg_step, top=m_body_top, ui=self.b_seg_class, hidden=true},
		{left=0, top=rc_list_top, ui=self.c_race, hidden=true},
		{left=m_class_x, top=rc_list_top, ui=self.c_class, hidden=true},

		-- Tab 3: Confirm
		{left=0, top=name_same_row and vmid(c_y, name_row_h, self.c_name.h) or c_y, ui=self.c_name, hidden=true},
		{left=name_same_row and (self.c_name.w + m_gap) or 0, top=name_same_row and vmid(c_y, name_row_h, self.c_random_name.h) or (c_y + self.c_name.h + m_gap), ui=self.c_random_name, hidden=true},
		{left=tab3_single_action_row and (tab3_action_positions[self.c_tile] or 0) or 0, top=appear_y, ui=self.c_tile, hidden=true},
		{left=tab3_single_action_row and (tab3_action_positions[self.c_options] or 0) or (self._mobile_custom_tile and self.c_tile.w + m_gap or 0), top=appear_y, ui=self.c_options, hidden=true},
		{left=tab3_single_action_row and (tab3_action_positions[self.c_premade] or 0) or (tile_premade_same_row and (self.c_tile.w + m_gap) or 0), top=(tab3_single_action_row or tile_premade_same_row) and appear_y or premade_y, ui=self.c_premade, hidden=true},
		{left=tab3_single_action_row and (tab3_action_positions[self.c_extra_options] or 0) or (self.c_premade.w + m_gap), top=tab3_single_action_row and appear_y or premade_y, ui=self.c_extra_options, hidden=true},

		-- Bottom navigation & actions (Random! left of Play!, Play! far right)
		{left=0, bottom=0, ui=self.c_cancel},
		{left=0, bottom=0, ui=self.b_prev, hidden=true},
		{left=self.b_prev.w + nav_gap, bottom=0, ui=self.c_random, hidden=true},
		{right=0, bottom=0, ui=self.b_next},
		{right=0, bottom=0, ui=self.c_ok, hidden=true},
	}
	if m_three_col and self.c_race_hdr and self.c_class_hdr then
		uis[#uis + 1] = {left=0, top=m_body_top, ui=self.c_race_hdr, hidden=true}
		uis[#uis + 1] = {left=m_class_x, top=m_body_top, ui=self.c_class_hdr, hidden=true}
	end
	self:loadUI(uis)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_mobile_reflow(force_rebuild)
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileBirtherDims()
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

	if force_rebuild or self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h
		or cur_dp ~= self._last_layout_dp or overflow then
		local prev_race_sel = self.c_race and self.c_race.sel or nil
		local prev_class_sel = self.c_class and self.c_class.sel or nil
		local prev_race_scroll = self.c_race and self.c_race.scrollbar and self.c_race.scrollbar.pos or nil
		local prev_class_scroll = self.c_class and self.c_class.scrollbar and self.c_class.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(true)
		self:setupUI(false, false)
		self:_restoreMobileDropdownSels()
		if self.c_race and self.c_race.list and prev_race_sel then
			self.c_race.sel = util.bound(prev_race_sel, 1, math.max(1, #self.c_race.list))
			self.c_race.old_sel = self.c_race.sel
			if prev_race_scroll and self.c_race.scrollbar then
				self.c_race.scrollbar.pos = util.bound(prev_race_scroll, 0, math.max(0, self.c_race.scrollbar.max or 0))
			end
		end
		if self.c_class and self.c_class.list and prev_class_sel then
			self.c_class.sel = util.bound(prev_class_sel, 1, math.max(1, #self.c_class.list))
			self.c_class.old_sel = self.c_class.sel
			if prev_class_scroll and self.c_class.scrollbar then
				self.c_class.scrollbar.pos = util.bound(prev_class_scroll, 0, math.max(0, self.c_class.scrollbar.max or 0))
			end
		end
		self:updateMobileTabVisibility()
		if self.mobile_tab == 3 then
			self:updateMobileConfirmSummary()
		elseif self.mobile_tab == 2 then
			local list = (self.mobile_rc_mode == "race") and self.c_race or self.c_class
			if list then self:setFocus(list) end
			local item = self._last_desc_item or (list and list.list and list.list[list.sel])
			if item then self:updateDesc(item) end
		else
			showBasicChoice(self)
		end
		return true
	elseif self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h then
		self:generate()
		if self.uis then self:_layoutUIs(3, true) end
		self:_restoreMobileDropdownSels()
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

--- Instanciates a birther for the given actor
function _M:init(title, actor, order, at_end, quickbirth, w, h)
	self.quickbirth = quickbirth
	self.actor = actor:cloneFull()
	self.actor_base = actor
	self.order = order
	self.at_end = at_end
	self.selected_cosmetic_options = nil
	self.tiles = Tiles.new(64, 64, nil, nil, true, nil)

	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.is_mobile = mobile
	if mobile then
		local dw, dh, sw, sh = getMobileBirtherDims()
		self._last_safe_w, self._last_safe_h = sw, sh
		-- Omit separate title bar on mobile so tabs share the top row with the close '×' button
		Dialog.init(self, nil, dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() self:atEnd("quit") end)
			self:resize(self.w, self.h, true, true)
		end
	else
		Dialog.init(self, title and title or _t"Character Creation", w or 600, h or 400)
	end

	self.obj_list = Object:loadList("/data/general/objects/objects.lua")
	self.obj_list_by_name = {}
	for i, e in ipairs(self.obj_list) do if e.name and (e.rarity or e.define_as) then self.obj_list_by_name[e.name] = e end end

	self.descriptors = {}
	self.descriptors_by_type = {}

	self.to_reset_cosmetic = {}

	self._can_play = false
	self.mobile_tab = 1
	self.mobile_rc_mode = "race"

	if mobile then
		self.cur_order = 1
		self.sel = 1
		self:_buildMobileLayout(false)
	else
		self.c_ok = Button.new{text=_t"     Play!     ", fct=function() self:atEnd("created") end}
		self.c_random = Button.new{text=_t"Random!", fct=function() self:randomBirth() end}
		self.c_premade = Button.new{text=_t"Load premade", fct=function() self:loadPremadeUI() end}
		self.c_tile = Button.new{text=_t"Custom tile", fct=function() self:selectTile() end}
		self.c_cancel = Button.new{text=_t"Cancel", fct=function() self:atEnd("quit") end}
		self.c_tut = Button.new{text=_t"Tutorial", fct=function() self:tutorial() end}
		self.c_options = Button.new{text=_t"Customize", fct=function() self:customizeOptions() end}
		self.c_options.hide = true
		self._has_cosmetic_options = false
		self.c_extra_options = Button.new{text=_t"Extra Options", fct=function() self:extraOptions() end}
		self._has_extra_options = (game.extra_birth_option_defs and #game.extra_birth_option_defs > 0) and true or false
		self.c_extra_options.hide = not self._has_extra_options

		self.c_name = Textbox.new{title=_t"Name: ", text=(not config.settings.cheat and game.player_name == "player") and "" or game.player_name, chars=30, max_len=util.isBrowser() and 25 or 50, input_type="name", fct=function()
			if config.settings.cheat then self:makeDefault() end
		end, on_change=function() self:setDescriptor() end, on_mouse = function(button) if button == "right" then self:randomName() end end}

		self.c_female = Checkbox.new{title=_t"Female", default=true,
			fct=function() end,
			on_change=function(s) self.c_male.checked = not s self:setDescriptor("sex", s and "Female" or "Male") end
		}
		self.c_male = Checkbox.new{title=_t"Male", default=false,
			fct=function() end,
			on_change=function(s) self.c_female.checked = not s self:setDescriptor("sex", s and "Male" or "Female") end
		}

		self:generateCampaigns()
		self.c_campaign_text = Textzone.new{auto_width=true, auto_height=true, text=_t"Campaign: "}
		self.c_campaign = Dropdown.new{width=400, fct=function(item) self:campaignUse(item) end, on_select=function(item) self:updateDesc(item) end, list=self.all_campaigns, nb_items=#self.all_campaigns}

		self:generateDifficulties()
		self.c_difficulty_text = Textzone.new{auto_width=true, auto_height=true, text=_t"Difficulty: "}
		self.c_difficulty = Dropdown.new{width=100, fct=function(item) self:difficultyUse(item) end, on_select=function(item) self:updateDesc(item) end, list=self.all_difficulties, nb_items=#self.all_difficulties}

		self:generatePermadeaths()
		self.c_permadeath_text = Textzone.new{auto_width=true, auto_height=true, text=_t"Permadeath: "}
		self.c_permadeath = Dropdown.new{width=150, fct=function(item) self:permadeathUse(item) end, on_select=function(item) self:updateDesc(item) end, list=self.all_permadeaths, nb_items=#self.all_permadeaths}

		local raceclass_w = math.min(262, math.floor(self.iw / 3 - 10))
		local list_h_desc = self.ih - self.c_female.h - self.c_ok.h - self.c_difficulty.h - self.c_campaign.h - 10
		local list_h_race = self.ih - self.c_female.h - self.c_ok.h - (self.c_extra_options.hide and 0 or self.c_extra_options.h) - self.c_difficulty.h - self.c_campaign.h - 10
		local list_h_class = list_h_desc

		self.c_desc = TextzoneList.new{
			width=self.iw - 2 * raceclass_w,
			height=list_h_desc,
			scrollbar=true,
			pingpong=20,
			no_color_bleed=true,
		}

		self:setDescriptor("base", "base")
		self:setDescriptor("world", self.default_campaign)
		self:setDescriptor("difficulty", self.default_difficulty)
		self:setDescriptor("permadeath", self.default_permadeath)
		self:setDescriptor("sex", "Female")

		self:generateRaces()
		self.c_race = TreeList.new{width=raceclass_w, height=list_h_race, scrollbar=true, click_select=false, columns={
			{width=100, display_prop="name"},
		}, tree=self.all_races,
			fct=function(item, sel, v) self:raceUse(item, sel, v) end,
			select=function(item, sel) self:updateDesc(item) end,
			on_expand=function(item) end,
		}

		self:generateClasses()
		self.c_class = TreeList.new{width=raceclass_w, height=list_h_class, scrollbar=true, click_select=false, columns={
			{width=100, display_prop="name"},
		}, tree=self.all_classes,
			fct=function(item, sel, v) self:classUse(item, sel, v) end,
			select=function(item, sel) self:updateDesc(item) end,
			on_expand=function(item) end,
			on_drawitem=function(item, s, startx, h)
				if not item.def or not item.def.display_entity32 then return startx end
				local sc = item.def.display_entity32:getEntityFinalSurface(self.tiles, h, h)
				if sc then s:merge(sc, startx, 0) end
				return startx + h
			end,
		}

		self.cur_order = 1
		self.sel = 1

		self:loadUI{
			-- First line
			{left=0, top=0, ui=self.c_name},
			{left=self.c_name, top=0, ui=self.c_female},
			{left=self.c_female, top=0, ui=self.c_male},

			-- Second line
			{left=0, top=self.c_name, ui=self.c_campaign_text},
			{left=self.c_campaign_text, top=self.c_name, ui=self.c_campaign},

			-- Third line
			{left=0, top=self.c_campaign, ui=self.c_difficulty_text},
			{left=self.c_difficulty_text, top=self.c_campaign, ui=self.c_difficulty},
			{left=self.c_difficulty, top=self.c_campaign, ui=self.c_permadeath_text},
			{left=self.c_permadeath_text, top=self.c_campaign, ui=self.c_permadeath},
			{right=0, top=self.c_name, ui=self.c_tut},

			-- Lists
			{left=0, top=self.c_permadeath, ui=self.c_race},
			{left=self.c_race, top=self.c_permadeath, ui=self.c_class},
			{right=0, top=self.c_permadeath, ui=self.c_desc},

			-- Buttons
			{left=0, bottom=0, ui=self.c_ok, hidden=true},
			{left=self.c_ok, bottom=0, ui=self.c_random},
			{left=self.c_random, bottom=0, ui=self.c_premade},
			{left=self.c_premade, bottom=0, ui=self.c_tile},
			{left=self.c_tile, bottom=0, ui=self.c_options},
			{right=0, bottom=0, ui=self.c_cancel},

			{left=0, bottom=self.c_ok, ui=self.c_extra_options},
		}
	end
	self:setupUI()

	if self.descriptors_by_type.difficulty == "Tutorial" then
		self:permadeathUse(self.all_permadeaths[1], 1)
		self:raceUse(self.all_races[1], 1)
		self:raceUse(self.all_races[1].nodes[1], 2)
		self:classUse(self.all_classes[1], 1)
		self:classUse(self.all_classes[1].nodes[1], 2)
	end
	for i, item in ipairs(self.c_campaign.c_list.list) do if self.default_campaign == item.id then self.c_campaign.c_list.sel = i break end end
	for i, item in ipairs(self.c_difficulty.c_list.list) do if self.default_difficulty == item.id then self.c_difficulty.c_list.sel = i break end end
	for i, item in ipairs(self.c_permadeath.c_list.list) do if self.default_permadeath == item.id then self.c_permadeath.c_list.sel = i break end end
	if config.settings.tome.default_birth and config.settings.tome.default_birth.sex then
		self.c_female.checked = config.settings.tome.default_birth.sex == "Female"
		self.c_male.checked = config.settings.tome.default_birth.sex ~= "Female"
		self:setDescriptor("sex", self.c_female.checked and "Female" or "Male")
	end
	if mobile then
		self:setFocus(self.b_next or self.c_desc)
	else
		self:setFocus(self.c_campaign)
		self:setFocus(self.c_name)
	end

	if not profile.mod.allow_build.tutorial_done then
		self:setFocus(self.c_tut)
		self.c_tut.glow = 0.70
	end

	if mobile then
		self._initial_defaults = {
			world = self.descriptors_by_type.world,
			difficulty = self.descriptors_by_type.difficulty,
			permadeath = self.descriptors_by_type.permadeath,
			sex = self.descriptors_by_type.sex,
		}
		self._can_play = self:computeCanPlay()
		self:setMobileTab(1)
	end
end

function _M:computeCanPlay()
	local ok = self.c_name and self.c_name.text:len() >= 2
	for i, o in ipairs(self.order or {}) do
		if not self.descriptors_by_type[o] then
			ok = false
			break
		end
	end
	return ok and true or false
end

function _M:hasCustomBirthSelection()
	local d = self.descriptors_by_type or {}
	local init_d = self._initial_defaults or {}
	if d.race or d.subrace or d.class or d.subclass then return true end
	if init_d.world and d.world ~= init_d.world then return true end
	if init_d.difficulty and d.difficulty ~= init_d.difficulty then return true end
	if init_d.permadeath and d.permadeath ~= init_d.permadeath then return true end
	if init_d.sex and d.sex ~= init_d.sex then return true end
	if self.c_name and type(self.c_name.text) == "string" and self.c_name.text ~= "" then return true end
	return false
end

function _M:mobileRandomBirth()
	Dialog:yesnoPopup(
		mtr("Randomize Character", "随机角色"),
		mtr("Randomize race, class, and name into a new random character?", "确定要生成随机角色吗？这将同时随机替换种族、职业与姓名。"),
		function(ret)
			if ret then
				self:randomBirth()
				if self.is_mobile and self.mobile_tab == 3 then self:updateMobileConfirmSummary() end
			end
		end,
		mtr("Randomize", "随机生成"),
		mtr("Cancel", "取消"),
		true
	)
end

function _M:updateMobileConfirmSummary()
	if not (self.is_mobile and self.c_desc) then return end
	local d = self.descriptors_by_type or {}
	local function descDisplayName(kind, id)
		if not id or id == "" then return "" end
		local def = self.birth_descriptor_def and self.birth_descriptor_def[kind] and self.birth_descriptor_def[kind][id]
		if def and def.display_name ~= nil then
			if type(def.display_name) == "table" and def.display_name.toString then
				return def.display_name:toString()
			end
			return tostring(def.display_name)
		end
		if type(_t) == "function" then
			local tr = _t(id, "birth descriptor name")
			if tr and tr ~= "" then return tostring(tr) end
		end
		return tostring(id)
	end
	local raw_name = (self.c_name and type(self.c_name.text) == "string" and self.c_name.text ~= "") and self.c_name.text or nil
	local name = raw_name and sanitizeDisplayName(raw_name) or mtr("#GREY#(enter a name)#LAST#", "#GREY#（请输入姓名）#LAST#")
	local not_sel = mtr("#LIGHT_RED#(not selected)#LAST#", "#LIGHT_RED#（未选择）#LAST#")
	local race = d.subrace and descDisplayName("subrace", d.subrace) or (d.race and descDisplayName("race", d.race)) or not_sel
	local cls = d.subclass and descDisplayName("subclass", d.subclass) or (d.class and descDisplayName("class", d.class)) or not_sel
	local lines = {
		("#{bold}##GOLD#%s#LAST##{normal}#"):format(mtr("Character Summary", "角色摘要")),
		"",
		("#GOLD#%s#LAST# %s"):format(mtr("Name:", "姓名："), name),
		("#GOLD#%s#LAST# %s"):format(mtr("Campaign:", "战役："), descDisplayName("world", d.world)),
		("#GOLD#%s#LAST# %s"):format(mtr("Difficulty:", "难度："), descDisplayName("difficulty", d.difficulty)),
		("#GOLD#%s#LAST# %s"):format(mtr("Permadeath:", "永久死亡："), descDisplayName("permadeath", d.permadeath)),
		("#GOLD#%s#LAST# %s"):format(mtr("Sex:", "性别："), descDisplayName("sex", d.sex)),
		("#GOLD#%s#LAST# %s"):format(mtr("Race:", "种族："), tostring(race)),
		("#GOLD#%s#LAST# %s"):format(mtr("Class:", "职业："), tostring(cls)),
	}
	if not self._can_play then
		lines[#lines + 1] = ""
		lines[#lines + 1] = mtr(
			"#YELLOW#Complete all choices and enter a name (2+ chars) to start.#LAST#",
			"#YELLOW#请完成全部选择并输入至少 2 个字符的角色名后开始游戏。#LAST#"
		)
	end
	self.c_desc:switchItem("__mobile_summary_" .. table.concat(lines, "|"), table.concat(lines, "\n"))
end

function _M:updateMobileTabVisibility()
	if not self.is_mobile or not self.ui_by_ui then return end
	local tab = self.mobile_tab or 1
	local is_race = (self.mobile_rc_mode or "race") == "race"
	local function setVis(ctrl, show)
		if not ctrl then return end
		ctrl.hide = not show
		self:toggleDisplay(ctrl, show)
	end

	-- Tab 1: Basics
	local show_tab1_labels = (tab == 1) and not self._mobile_tab1_hide_labels
	setVis(self.c_campaign_text, show_tab1_labels)
	setVis(self.c_campaign, tab == 1)
	setVis(self.c_difficulty_text, show_tab1_labels)
	setVis(self.c_difficulty, tab == 1)
	setVis(self.c_permadeath_text, show_tab1_labels)
	setVis(self.c_permadeath, tab == 1)
	setVis(self.c_female, tab == 1)
	setVis(self.c_male, tab == 1)
	setVis(self.c_tut, tab == 1)

	-- Tab 2: Race & Class
	if self.mobile_three_col then
		setVis(self.b_seg_race, false)
		setVis(self.b_seg_class, false)
		setVis(self.c_race_hdr, tab == 2)
		setVis(self.c_class_hdr, tab == 2)
		setVis(self.c_race, tab == 2)
		setVis(self.c_class, tab == 2)
	else
		setVis(self.b_seg_race, tab == 2)
		setVis(self.b_seg_class, tab == 2)
		setVis(self.c_race, tab == 2 and is_race)
		setVis(self.c_class, tab == 2 and not is_race)
	end

	-- Tab 3: Confirm
	setVis(self.c_name, tab == 3)
	setVis(self.c_random_name, tab == 3)
	setVis(self.c_tile, tab == 3 and self._mobile_custom_tile)
	setVis(self.c_options, tab == 3 and self._has_cosmetic_options)
	setVis(self.c_premade, tab == 3)
	setVis(self.c_extra_options, tab == 3 and self._has_extra_options)

	-- Bottom navigation
	setVis(self.c_cancel, tab == 1)
	setVis(self.b_prev, tab == 2 or tab == 3)
	setVis(self.c_random, tab == 3)
	setVis(self.b_next, tab == 1 or tab == 2)
	setVis(self.c_ok, tab == 3 and self._can_play)

	-- Highlight active top tab & Race/Class segment
	local function styleTab(btn, active)
		if not btn then return end
		btn.glow = active and 0.55 or nil
		btn.alpha_unfocus = active and 1 or 0.72
	end
	styleTab(self.b_tab_basics, tab == 1)
	styleTab(self.b_tab_raceclass, tab == 2)
	styleTab(self.b_tab_confirm, tab == 3)
	styleTab(self.b_seg_race, is_race)
	styleTab(self.b_seg_class, not is_race)
end

function _M:setMobileRaceClassMode(mode)
	if not self.is_mobile then return end
	self.mobile_rc_mode = (mode == "class") and "class" or "race"
	self:updateMobileTabVisibility()
	if self.mobile_tab == 2 then
		local list = (self.mobile_rc_mode == "race") and self.c_race or self.c_class
		if list then
			self:setFocus(list)
			local item = list.list and list.list[list.sel]
			if item then self:updateDesc(item) end
		end
	end
end

function _M:setMobileTab(tab)
	if not self.is_mobile then return end
	self.mobile_tab = util.bound(math.floor(tab or 1), 1, 3)
	self:updateMobileTabVisibility()
	if self.mobile_tab == 1 then
		showBasicChoice(self)
		if not profile.mod.allow_build.tutorial_done and self.c_tut then
			self:setFocus(self.c_tut)
		else
			self:setFocus(self.b_next or self.c_desc)
		end
	elseif self.mobile_tab == 2 then
		local list = (self.mobile_rc_mode == "race") and self.c_race or self.c_class
		if list then
			self:setFocus(list)
			local item = list.list and list.list[list.sel]
			if item then self:updateDesc(item) end
		end
	elseif self.mobile_tab == 3 then
		-- Do not auto-focus c_name on mobile to avoid popping up the soft keyboard
		if self.focus_ui and self.focus_ui.ui and self.focus_ui.ui.can_focus then
			self.focus_ui.ui:setFocus(false)
		end
		self.focus_ui = nil
		self.focus_ui_id = 0
		self:no_focus()
		self:updateMobileConfirmSummary()
	end
end

function _M:checkNew(fct, on_cancel)
	local function checkfct()
		local savename = self.c_name.text:gsub("[^a-zA-Z0-9_-.]", "_")
		if util.isBrowser() then savename = Savefile.shortName(game:formatPlayerName(self.c_name.text)) end
		if fs.exists(("/save/%s/game.teag"):format(savename)) then
			Dialog:yesnoPopup(_t"Overwrite character?", _t"There is already a character with this name, do you want to overwrite it?", function(ret)
				if ret == false then fct() elseif on_cancel then on_cancel() end
			end, _t"No", _t"Yes")
		else
			fct()
		end
	end

	local is_antimagic, is_magic = false, false
	for i, d in ipairs(self.descriptors) do
		if d.copy then
			if d.copy.forbid_arcane then is_antimagic = true end
		end
		if d.talents_types then
			local tt = d.talents_types
			if type(tt) == "function" then tt = tt(self) end
			for t, v in pairs(tt) do
				local ttdef = self.actor:getTalentTypeFrom(t)
				if ttdef and ttdef.is_spell then is_magic = true break end
			end
		end
	end

	if is_magic and is_antimagic then
		Dialog:yesnoPopup(_t"Antimagic Magic combo", _t"The selected race/class has both magic and antimagic, this is unlikely to work. Continue?", function(ret)
			if ret == false then checkfct() elseif on_cancel then on_cancel() end
		end, _t"No", _t"Yes I'm sure")
	else
		checkfct()
	end
end

function _M:applyingDescriptor(i, d, self_contained)
	if d.unlockable_talents_types then
		for t, v in pairs(d.unlockable_talents_types) do
			if profile.mod.allow_build[v[3]] then
				local mastery
				if type(v) == "table" then
					v, mastery = v[1], v[2]
				else
					v, mastery = v, 0
				end
				self.actor:learnTalentType(t, v)
				self.actor.talents_types_mastery[t] = (self.actor.talents_types_mastery[t] or 0) + mastery
			end
		end
	end
	if not self_contained then
		if d.party_copy then
			local copy = table.clone(d.party_copy, true)
			-- Append array part
			while #copy > 0 do
				local f = table.remove(copy)
				table.insert(game.party, f)
			end
			-- Copy normal data
			table.merge(game.party, copy, true)
		end
		self:applyGameState(d)
	end
end

function _M:applyGameState(d)
	if d.game_state then
		local copy = table.clone(d.game_state, true)
		-- Append array part
		while #copy > 0 do
			local f = table.remove(copy)
			table.insert(game.state.birth, f)
		end
		-- Copy normal data
		table.merge(game.state.birth, copy, true)
	end
	if d.game_state_execute then
		d.game_state_execute()
	end
end

-- These stock class starts respect Doomling's _forbid_start_override.
-- Never run startup callbacks against the preview or guess what custom ones do.
local stockClassStarts = {
	Archmage = "@/data/birth/classes/mage.lua",
	Chronomancer = "@/data/birth/classes/chronomancer.lua",
	Celestial = "@/data/birth/classes/celestial.lua",
}

local function missingDoomlingStart(self)
	local choice = self.descriptors_by_type
	if choice.world ~= "Maj'Eyal" or choice.difficulty == "Tutorial"
		or choice.race ~= "Halfling" or choice.subrace ~= "Doomling" then return false end
	local addons = game.__mod_info and game.__mod_info.addons
	local addon = addons and addons["race-doomling"]
	local version = type(addon) == "table" and addon.addon_version
	if type(version) ~= "table" or version[1] ~= 1 or version[2] ~= 1 or version[3] ~= 1 then return false end

	-- Birther:apply copies descriptors in order onto actor_base. Game then
	-- checks before_starting_zone and class_start_check before changing level.
	if self.actor_base.before_starting_zone or self.actor_base.class_start_check then return false end
	local target = false
	for _, d in ipairs(self.descriptors) do
		local c, extra = d.copy or {}, d.copy_add or {}
		if d.game_state and d.game_state.campaign_name and d.game_state.campaign_name ~= "maj-eyal" then return false end
		if c.before_starting_zone or extra.before_starting_zone or extra.class_start_check
			or extra.starting_zone or extra._forbid_start_override ~= nil then return false end
		if c.class_start_check then
			local source = stockClassStarts[d.name]
			if not source or type(c.class_start_check) ~= "function" or not debug or not debug.getinfo then return false end
			local info = debug.getinfo(c.class_start_check, "S")
			if not info or info.source ~= source then return false end
		end
		if d.type == "subrace" then
			target = d.name == "Doomling" and c.starting_zone == "ashes-urhrok+searing-halls"
				and c._forbid_start_override == true
		elseif target and (c.starting_zone ~= nil or c._forbid_start_override ~= nil) then
			return false
		end
	end
	return target and fs.exists("/data-ashes-urhrok/zones/searing-halls/zone.lua") == false
end

function _M:atEnd(v, on_cancel)
	local can_create = (self.is_mobile and self._can_play) or (not self.is_mobile and self.ui_by_ui and self.ui_by_ui[self.c_ok] and not self.ui_by_ui[self.c_ok].hidden)
	if v == "created" and can_create then
		if self.is_mobile and missingDoomlingStart(self) then
			if on_cancel then on_cancel() end
			Dialog:simplePopup(mtr("Doomling requires DLC", "Doomling 需要 DLC"),
				mtr("Doomlings start in the Searing Halls. Please install and enable Ashes of Urh'Rok or choose another race.",
					"在 Maj'Eyal 战役中使用 Doomling 需要安装并启用 Ashes of Urh'Rok，或改选其他种族。"))
			return
		end
		self:checkNew(function()
			local ps = self.actor:getParticlesList()
			for i, p in ipairs(ps) do self.actor:removeParticles(p) end
			self.actor:defineDisplayCallback()
			self.actor:removeAllMOs()

			game:unregisterDialog(self)
			self.actor = self.actor_base
			if self.has_custom_tile then
				self:setTile(self.has_custom_tile.f, self.has_custom_tile.w, self.has_custom_tile.h, true)
				self.actor.has_custom_tile = self.has_custom_tile.f
			end
			self:resetAttachementSpots()
			-- Prevent the game from auto-assigning talents if necessary.
			if (not config.settings.tome.autoassign_talents_on_birth) and not game.state.birth.always_learn_birth_talents then
				for _, d in pairs(self.descriptors) do
					local unlearned_talents = { }

					if (d.talents ~= nil and (d.type == "race" or d.type == "subrace" or d.type == "class" or d.type == "subclass")) then
						for t_id, t_level in pairs(d.talents) do
							local talent = self.actor:getTalentFromId(t_id)
							if (talent ~= nil and not talent.no_unlearn_last) then
								--[[ Award talent points based on the highest available level of the talent
								     This is in the potential case of a player selecting a race with two points in phase door
								     and Archmage as his class. Archmage starts with one point in phase door. Cases like this may
									 result in a conflict of what the player might expect to get back in points. The highest
									 amount of points is always awarded to the player (two, in this case).
								  ]]
								if (unlearned_talents[talent] == nil) then
									unlearned_talents[talent] = t_level
								elseif (unlearned_talents[talent] < t_level) then
									unlearned_talents[talent] = t_level
								end

								self.actor:learnPool(talent)
								print("[BIRTHER] Ignoring auto-assign for " .. t_id .. " (from " .. d.type .. " descriptor \"" .. d.name .. "\")")
								d.talents[t_id] = nil
							end
						end

						-- Give the player the appropriate amount of talent points
						for talent, t_level in pairs(unlearned_talents) do
							if (talent.generic == true) then
								self.actor.unused_generics = self.actor.unused_generics + t_level
							else
								self.actor.unused_talents = self.actor.unused_talents + t_level
							end
						end
					end
				end
			end
			self:apply()
			if self.has_custom_tile then
				self.actor.make_tile = nil
				self.actor.moddable_tile = nil
			elseif engine.Map.tiles.no_moddable_tiles then
				local class_img = self:resolveNoModdableClassImage()
				if class_img then
					self.actor.image = class_img
					self.actor.make_tile = nil
				end
				self.actor.moddable_tile = nil
			end
			self:applyCosmeticActor(true)
			game:setPlayerName(self.c_name.text)

			local save = Savefile.new(game.save_name)
			save:delete()
			save:close()

			if self.actor.descriptor.difficulty ~= "Tutorial" then game:saveSettings("tome.default_birth", ("tome.default_birth = {permadeath=%q, difficulty=%q, sex=%q, campaign=%q}\n"):format(self.actor.descriptor.permadeath, self.actor.descriptor.difficulty, self.actor.descriptor.sex, self.actor.descriptor.world)) end

			self.at_end(false)
		end, on_cancel)
	elseif v == "created" and on_cancel then
		on_cancel()
	elseif v == "loaded" then
		self:checkNew(function()
			game:unregisterDialog(self)
			game:setPlayerName(self.c_name.text)

			for type, kind in pairs(game.player.descriptor) do
				local d = self:getBirthDescriptor(type, kind)
				if d then self:applyGameState(d) end
			end

			self.at_end(true)
		end)
	elseif v == "quit" then
		util.showMainMenu()
	end
end

--- Make a default character when using cheat mode, for easier testing
function _M:makeDefault()
	self:setDescriptor("sex", "Female")
	self:setDescriptor("world", "Maj'Eyal")
	-- self:setDescriptor("world", "Infinite")
	self:setDescriptor("difficulty", "Normal")
	self:setDescriptor("permadeath", "Adventure")
	self:setDescriptor("race", "Human")
	self:setDescriptor("subrace", "Cornac")
	-- self:setDescriptor("class", "Adventurer")
	-- self:setDescriptor("subclass", "Wanderer")
	self:setDescriptor("class", "Warrior")
	self:setDescriptor("subclass", "Berserker")
	__module_extra_info.no_birth_popup = true
	self:atEnd("created")
end

--- Run one of the tutorials
function _M:tutorial()
	local run = function(t)
		local restore
		if self.is_mobile then
			-- Run both creation checks against the tutorial character. Keep the
			-- original choices intact until the player accepts the last prompt.
			local choices = self.descriptors_by_type
			local cosmetics = self.selected_cosmetic_options
			local name, cursor, scroll = self.c_name.text, self.c_name.cursor, self.c_name.scroll
			self.descriptors_by_type = table.clone(choices, false)
			restore = function()
				self.descriptors_by_type = choices
				-- Changing race or sex clears cosmetics during updateDescriptors.
				self:updateDescriptors()
				self.selected_cosmetic_options = cosmetics
				-- Textbox only calls on_change (and thus setDescriptor) for a new name.
				if self.c_name.text == name then self:setDescriptor()
				else self.c_name:setText(name) end
				self.c_name.cursor, self.c_name.scroll = cursor, scroll
				self.c_name:updateText()
				-- A resize behind the prompt may have selected the tutorial campaign.
				self:_restoreMobileDropdownSels()
				showBasicChoice(self)
			end
		end
		self:setDescriptor("sex", "Female")
		self:setDescriptor("world", "Maj'Eyal")
		self:setDescriptor("difficulty", "Tutorial")
		self:setDescriptor("permadeath", "Adventure")
		self:setDescriptor("race", "Tutorial Human")
		self:setDescriptor("subrace", "Tutorial "..t)
		self:setDescriptor("class", "Tutorial Adventurer")
		self:setDescriptor("subclass", "Tutorial Adventurer")
		self:randomName()
		self:atEnd("created", restore)
	end

	local d
	local basic = Button.new{text=_t"Basic Gameplay (recommended)", fct=function() run("Basic") d.key:triggerVirtual("EXIT") end}
--	local stats = Button.new{text=_t"Stats and effects (advanced players)", fct=function() run("Stats") d.key:triggerVirtual("EXIT") end}
	local cancel = Button.new{text=_t"Cancel", fct=function() d.key:triggerVirtual("EXIT") end}
	if util.isMobileUI() then
		d = Dialog.new(_t"Tutorials", math.max(util.dp(310), basic.w + 36), util.dp(164))
		d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
		d:loadUI{
			{left=0, top=0, ui=basic},
			{left=0, bottom=0, ui=cancel},
		}
		d._mobileLayout = function()
			for _, button in ipairs{basic, cancel} do
				button.force_w = d.iw - 16
				button.force_h = math.floor((d.ih - 10) / 2)
				button:generate()
			end
		end
		d:setupUI(false, false)
		game:registerDialog(d)
		return
	end
	local tut_w = 280
	d = Dialog.new(_t"Tutorials", tut_w, 100)
	local sep = Separator.new{dir="vertical", size=tut_w - 50}

	d:loadUI{
		{hcenter=0, top=0, ui=basic},
--		{hcenter=0, top=basic.h, ui=stats},
		{hcenter=0, bottom=cancel.h, ui=sep},
		{hcenter=0, bottom=0, ui=cancel},
	}
	d:setupUI(false, true)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	game:registerDialog(d)
end

function _M:randomBirth()
	-- Random sex
	local sex = rng.percent(50)
	self.c_male.checked = sex
	self.c_female.checked = not sex
	self:setDescriptor("sex", sex and "Male" or "Female")

	self.descriptors_by_type.race = nil
	self.descriptors_by_type.subrace = nil
	self.descriptors_by_type.class = nil
	self.descriptors_by_type.subclass = nil
--[[
	-- Random campaign
	local camp, camp_id = nil
	repeat camp, camp_id = rng.table(self.c_campaign.c_list.list)
	until not camp.locked
	self.c_campaign.c_list.sel = camp_id
	self:campaignUse(camp)

	-- Random difficulty
	local diff, diff_id = nil
	repeat diff, diff_id = rng.table(self.c_difficulty.c_list.list)
	until diff.name ~= "Tutorial" and not diff.locked
	self.c_difficulty.c_list.sel = diff_id
	self:difficultyUse(diff)
--]]
	-- Random race
	local race, race_id = nil
	repeat race, race_id = rng.table(self.all_races)
	until not race.locked
	self:raceUse(race)

	-- Random subrace
	local subrace, subrace_id = nil
	repeat subrace, subrace_id = rng.table(self.all_races[race_id].nodes)
	until not subrace.locked
	self:raceUse(subrace)

	-- Random class
	local class, class_id = nil
	repeat class, class_id = rng.table(self.all_classes)
	until not class or not class.locked
	self:classUse(class)

	-- Random subclass
	if class then
		local subclass, subclass_id = nil
		repeat subclass, subclass_id = rng.table(self.all_classes[class_id].nodes)
		until not subclass.locked
		self:classUse(subclass)
	end

	self:randomName()
end

function _M:randomName()
	if self.is_mobile then
		local defs = self.birth_descriptor_def or {}
		local sex_def = self.descriptors_by_type.sex and defs.sex and defs.sex[self.descriptors_by_type.sex] or nil
		local race_def = self.descriptors_by_type.race and defs.race and defs.race[self.descriptors_by_type.race] or nil
		local subrace_def = self.descriptors_by_type.subrace and defs.subrace and defs.subrace[self.descriptors_by_type.subrace] or nil
		local is_female = false
		if sex_def and sex_def.copy then
			is_female = sex_def.copy.female and true or false
		elseif self.c_female then
			is_female = self.c_female.checked and true or false
		end
		local name_def = nil
		if subrace_def and subrace_def.copy and subrace_def.copy.random_name_def then name_def = subrace_def
		elseif race_def and race_def.copy and race_def.copy.random_name_def then name_def = race_def end

		local generated = nil
		if name_def then
			local ok, res = pcall(function()
				local namegen = NameGenerator2.new("/data/languages/names/"..name_def.copy.random_name_def:gsub("#sex#", is_female and "female" or "male")..".txt")
				return namegen:generate(nil, name_def.copy.random_name_min_syllables, name_def.copy.random_name_max_syllables)
			end)
			if ok and type(res) == "string" and res ~= "" then
				generated = res
			end
		end
		if not generated then
			local namegen = NameGenerator.new((not is_female) and {
				phonemesVocals = "a, e, i, o, u, y",
				phonemesConsonants = "b, c, ch, ck, cz, d, dh, f, g, gh, h, j, k, kh, l, m, n, p, ph, q, r, rh, s, sh, t, th, ts, tz, v, w, x, z, zh",
				syllablesStart = "Aer, Al, Am, An, Ar, Arm, Arth, B, Bal, Bar, Be, Bel, Ber, Bok, Bor, Bran, Breg, Bren, Brod, Cam, Chal, Cham, Ch, Cuth, Dag, Daim, Dair, Del, Dr, Dur, Duv, Ear, Elen, Er, Erel, Erem, Fal, Ful, Gal, G, Get, Gil, Gor, Grin, Gun, H, Hal, Han, Har, Hath, Hett, Hur, Iss, Khel, K, Kor, Lel, Lor, M, Mal, Man, Mard, N, Ol, Radh, Rag, Relg, Rh, Run, Sam, Tarr, T, Tor, Tul, Tur, Ul, Ulf, Unr, Ur, Urth, Yar, Z, Zan, Zer",
				syllablesMiddle = "de, do, dra, du, duna, ga, go, hara, kaltho, la, latha, le, ma, nari, ra, re, rego, ro, rodda, romi, rui, sa, to, ya, zila",
				syllablesEnd = "bar, bers, blek, chak, chik, dan, dar, das, dig, dil, din, dir, dor, dur, fang, fast, gar, gas, gen, gorn, grim, gund, had, hek, hell, hir, hor, kan, kath, khad, kor, lach, lar, ldil, ldir, leg, len, lin, mas, mnir, ndil, ndur, neg, nik, ntir, rab, rach, rain, rak, ran, rand, rath, rek, rig, rim, rin, rion, sin, sta, stir, sus, tar, thad, thel, tir, von, vor, yon, zor",
				rules = "$s$v$35m$10m$e",
			} or {
				phonemesVocals = "a, e, i, o, u, y",
				syllablesStart = "Ad, Aer, Ar, Bel, Bet, Beth, Ce'N, Cyr, Eilin, El, Em, Emel, G, Gl, Glor, Is, Isl, Iv, Lay, Lis, May, Ner, Pol, Por, Sal, Sil, Vel, Vor, X, Xan, Xer, Yv, Zub",
				syllablesMiddle = "bre, da, dhe, ga, lda, le, lra, mi, ra, ri, ria, re, se, ya",
				syllablesEnd = "ba, beth, da, kira, laith, lle, ma, mina, mira, na, nn, nne, nor, ra, rin, ssra, ta, th, tha, thra, tira, tta, vea, vena, we, wen, wyn",
				rules = "$s$v$35m$10m$e",
			})
			generated = namegen:generate()
		end
		if generated and self.c_name then
			self.c_name:setText(generated)
		end
		if self.mobile_tab == 3 then
			self:updateMobileConfirmSummary()
		end
		return
	end

	if not self.descriptors_by_type.sex or not self.descriptors_by_type.subrace then return end
	local sex_def = self.birth_descriptor_def.sex[self.descriptors_by_type.sex]
	local race_def = self.birth_descriptor_def.race[self.descriptors_by_type.race]
	local subrace_def = self.birth_descriptor_def.subrace[self.descriptors_by_type.subrace]
	local name_def = nil
	if subrace_def.copy and subrace_def.copy.random_name_def then name_def = subrace_def
	elseif race_def.copy and race_def.copy.random_name_def then name_def = race_def end

	if name_def then
		local namegen = NameGenerator2.new("/data/languages/names/"..name_def.copy.random_name_def:gsub("#sex#", sex_def.copy.female and "female" or "male")..".txt")
		self.c_name:setText(namegen:generate(nil, name_def.copy.random_name_min_syllables, name_def.copy.random_name_max_syllables))
	else
		local namegen = NameGenerator.new((not sex_def.copy.female) and {
			phonemesVocals = "a, e, i, o, u, y",
			phonemesConsonants = "b, c, ch, ck, cz, d, dh, f, g, gh, h, j, k, kh, l, m, n, p, ph, q, r, rh, s, sh, t, th, ts, tz, v, w, x, z, zh",
			syllablesStart = "Aer, Al, Am, An, Ar, Arm, Arth, B, Bal, Bar, Be, Bel, Ber, Bok, Bor, Bran, Breg, Bren, Brod, Cam, Chal, Cham, Ch, Cuth, Dag, Daim, Dair, Del, Dr, Dur, Duv, Ear, Elen, Er, Erel, Erem, Fal, Ful, Gal, G, Get, Gil, Gor, Grin, Gun, H, Hal, Han, Har, Hath, Hett, Hur, Iss, Khel, K, Kor, Lel, Lor, M, Mal, Man, Mard, N, Ol, Radh, Rag, Relg, Rh, Run, Sam, Tarr, T, Tor, Tul, Tur, Ul, Ulf, Unr, Ur, Urth, Yar, Z, Zan, Zer",
			syllablesMiddle = "de, do, dra, du, duna, ga, go, hara, kaltho, la, latha, le, ma, nari, ra, re, rego, ro, rodda, romi, rui, sa, to, ya, zila",
			syllablesEnd = "bar, bers, blek, chak, chik, dan, dar, das, dig, dil, din, dir, dor, dur, fang, fast, gar, gas, gen, gorn, grim, gund, had, hek, hell, hir, hor, kan, kath, khad, kor, lach, lar, ldil, ldir, leg, len, lin, mas, mnir, ndil, ndur, neg, nik, ntir, rab, rach, rain, rak, ran, rand, rath, rek, rig, rim, rin, rion, sin, sta, stir, sus, tar, thad, thel, tir, von, vor, yon, zor",
			rules = "$s$v$35m$10m$e",
		} or {
			phonemesVocals = "a, e, i, o, u, y",
			syllablesStart = "Ad, Aer, Ar, Bel, Bet, Beth, Ce'N, Cyr, Eilin, El, Em, Emel, G, Gl, Glor, Is, Isl, Iv, Lay, Lis, May, Ner, Pol, Por, Sal, Sil, Vel, Vor, X, Xan, Xer, Yv, Zub",
			syllablesMiddle = "bre, da, dhe, ga, lda, le, lra, mi, ra, ri, ria, re, se, ya",
			syllablesEnd = "ba, beth, da, kira, laith, lle, ma, mina, mira, na, nn, nne, nor, ra, rin, ssra, ta, th, tha, thra, tira, tta, vea, vena, we, wen, wyn",
			rules = "$s$v$35m$10m$e",
		})
		self.c_name:setText(namegen:generate())
	end
end

function _M:on_focus(id, ui)
	local field = self.focus_ui and self.focus_ui.ui
	if self.is_mobile and field and (field == self.c_campaign or field == self.c_difficulty or field == self.c_permadeath
		or field == self.c_female or field == self.c_male) then
		return showBasicChoice(self, field)
	end
	if self.focus_ui and self.focus_ui.ui == self.c_name then
		if self.is_mobile and self.mobile_tab == 3 then
			self:updateMobileConfirmSummary()
		else
			self.c_desc:switchItem(self.c_name, _t"This is the name of your character.\nRight mouse click to generate a random name based on race and sex.")
		end
	elseif self.focus_ui and self.focus_ui.ui == self.c_female then self.c_desc:switchItem(self.c_female, self.birth_descriptor_def.sex.Female.desc)
	elseif self.focus_ui and self.focus_ui.ui == self.c_male then self.c_desc:switchItem(self.c_male, self.birth_descriptor_def.sex.Male.desc)
	elseif self.focus_ui and self.focus_ui.ui == self.c_campaign then
		local item = self.c_campaign.c_list.list[self.c_campaign.c_list.sel]
		self.c_desc:switchItem(item, item.desc)
	elseif self.focus_ui and self.focus_ui.ui == self.c_difficulty then
		local item = self.c_difficulty.c_list.list[self.c_difficulty.c_list.sel]
		self.c_desc:switchItem(item, item.desc)
	elseif self.focus_ui and self.focus_ui.ui == self.c_permadeath then
		local item = self.c_permadeath.c_list.list[self.c_permadeath.c_list.sel]
		self.c_desc:switchItem(item, item.desc)
	end
end

function _M:updateDesc(item)
	if item and item.desc then
		self._last_desc_item = item
		if self.is_mobile and item.nodes then
			local is_race_node = false
			local is_class_node = false
			for _, n in ipairs(self.all_races or {}) do
				if n == item then is_race_node = true break end
			end
			if not is_race_node then
				for _, n in ipairs(self.all_classes or {}) do
					if n == item then is_class_node = true break end
				end
			end
			local hint = nil
			if is_race_node and not (self.descriptors_by_type and self.descriptors_by_type.subrace) then
				hint = mtr("#GOLD#Tip: expand and tap a subrace below to select it.#LAST#", "#GOLD#提示：请展开并点选下方具体亚种族。#LAST#")
			elseif is_class_node and not (self.descriptors_by_type and self.descriptors_by_type.subclass) then
				hint = mtr("#GOLD#Tip: expand and tap a subclass below to select it.#LAST#", "#GOLD#提示：请展开并点选下方具体职业。#LAST#")
			end
			if hint then
				local base = type(item.desc) == "table" and item.desc.toString and item.desc:toString() or tostring(item.desc)
				self.c_desc:switchItem({ _mobile_parent_hint = item, hint = hint }, hint .. "\n\n" .. base)
				return
			end
		end
		self.c_desc:switchItem(item, item.desc)
	end
end

function _M:campaignUse(item)
	if not item then return end
	if item.locked then
		self.c_campaign.c_list.sel = self.c_campaign.previous
	else
		self:setDescriptor("world", item.id)

		self:generateDifficulties()
		self:generatePermadeaths()
		self:generateRaces()
		self:generateClasses()
	end
end

function _M:difficultyUse(item)
	if not item then return end
	if item.locked then
		self.c_difficulty.c_list.sel = self.c_difficulty.previous
	else
		self:setDescriptor("difficulty", item.id)

		self:generatePermadeaths()
		self:generateRaces()
		self:generateRaces()
		self:generateClasses()
	end
end

function _M:permadeathUse(item)
	if not item then return end
	if item.locked then
		self.c_permadeath.c_list.sel = self.c_permadeath.previous
		if item.locked_select then item.locked_select(self) end
	else
		self:setDescriptor("permadeath", item.id)

		self:generateRaces()
		self:generateClasses()
	end
end

function _M:raceUse(item, sel, v)
	if not item then return end
	if item.nodes then
		for i, item in ipairs(self.c_race.tree) do if item.shown then self.c_race:treeExpand(false, item) end end
		self.c_race:treeExpand(nil, item)
	elseif not item.locked and item.basename then
		if self.sel_race then
			self.sel_race.name = self.sel_race.basename
			self.c_race:drawItem(self.sel_race)
		end
		self:setDescriptor("race", item.pid)
		self:setDescriptor("subrace", item.id)
		self.sel_race = item
		self.sel_race.name = tstring{{"font","bold"}, {"color","LIGHT_GREEN"}, self.sel_race.basename:toString(), {"font","normal"}}
		self.c_race:drawItem(item)

		self:generateClasses()
	end
end

function _M:classUse(item, sel, v)
	if not item then return end
	if item.nodes then
		for i, item in ipairs(self.c_class.tree) do if item.shown then self.c_class:treeExpand(false, item) end end
		self.c_class:treeExpand(nil, item)
	elseif not item.locked and item.basename then
		if self.sel_class then
			self.sel_class.name = self.sel_class.basename
			self.c_class:drawItem(self.sel_class)
		end
		self:setDescriptor("class", item.pid)
		self:setDescriptor("subclass", item.id)
		self.sel_class = item
		self.sel_class.name = tstring{{"font","bold"}, {"color","LIGHT_GREEN"}, self.sel_class.basename:toString(), {"font","normal"}}
		self.c_class:drawItem(item)
	end
end

function _M:updateDescriptors()
	self.descriptors = {}
	table.insert(self.descriptors, self.birth_descriptor_def.base[self.descriptors_by_type.base])
	table.insert(self.descriptors, self.birth_descriptor_def.world[self.descriptors_by_type.world])
	table.insert(self.descriptors, self.birth_descriptor_def.difficulty[self.descriptors_by_type.difficulty])
	table.insert(self.descriptors, self.birth_descriptor_def.permadeath[self.descriptors_by_type.permadeath])
	table.insert(self.descriptors, self.birth_descriptor_def.sex[self.descriptors_by_type.sex])
	if self.descriptors_by_type.subrace then
		table.insert(self.descriptors, self.birth_descriptor_def.race[self.descriptors_by_type.race])
		table.insert(self.descriptors, self.birth_descriptor_def.subrace[self.descriptors_by_type.subrace])
	end
	if self.descriptors_by_type.subclass then
		table.insert(self.descriptors, self.birth_descriptor_def.class[self.descriptors_by_type.class])
		table.insert(self.descriptors, self.birth_descriptor_def.subclass[self.descriptors_by_type.subclass])
	end

	self.cosmetic_options = {}
	self.cosmetic_options_flat = {}
	-- Some options change gameplay and have a complete Open Art sprite.
	-- Keep layer-only choices hidden when the tileset has no paper dolls.
	local map_tiles = engine and engine.Map and engine.Map.tiles
	local layered = not (map_tiles and map_tiles.no_moddable_tiles)
	for _, d in ipairs(self.descriptors) do if d.cosmetic_options then
		for kind, list in pairs(d.cosmetic_options) do
			local clist = {}
			local sublists = {}
			for _, data in ipairs(list) do
				if (layered or (core.browser and data.allow_static_tiles))
					and (not data.unlock or profile.mod.allow_build[data.unlock]) and (not data.check or data.check(self)) then
					local ok = true
					if data.addons then for i, v in ipairs(data.addons) do
						if not game:isAddonActive(v) then ok = false break end
					end end
					if data.only_for then for k, v in pairs(data.only_for) do
						if self.descriptors_by_type[k] ~= v then ok = false break end
					end end
					if data.birth_only and self.not_birthing then ok = false end
					if ok then
						data.kind = kind
						data.color = function(item)
							if item.selected then return colors.simple(colors.LIGHT_GREEN)
							else return colors.simple(colors.WHITE) end
						end
						if data.subkind then
							sublists[data.subkind] = sublists[data.subkind] or {}
							table.insert(sublists[data.subkind], data)
						else
							table.insert(clist, data)
						end
						table.insert(self.cosmetic_options_flat, data)
					end
				end
			end

			for name, list in pairs(sublists) do
				table.sort(list, function(a, b) return a.name < b.name end)
				table.insert(clist, {name=name, subkind=name, color=function() return colors.simple(colors.ROYAL_BLUE) end, nodes=list})
			end

			if #clist > 0 then
				table.sort(clist, function(a, b) return a.name < b.name end)
				table.insert(self.cosmetic_options, {name=_t(kind:gsub("_", " "):capitalize(), "birth facial category"), kind=kind, color=function() return colors.simple(colors.GOLD) end, nodes=clist})
			end
		end
	end end
	table.sort(self.cosmetic_options, function(a, b) return a.name < b.name end)
	local prev_has_cosmetic = self._has_cosmetic_options
	self._has_cosmetic_options = #self.cosmetic_options > 0
	self.c_options.hide = not self._has_cosmetic_options
	if self.is_mobile and self.setuped and prev_has_cosmetic ~= self._has_cosmetic_options then
		self:_mobile_reflow(true)
	end
	
	if self.old_cosmetic_sex ~= self.descriptors_by_type.sex or self.old_cosmetic_race ~= self.descriptors_by_type.race or self.old_cosmetic_subrace ~= self.descriptors_by_type.subrace then
		self.selected_cosmetic_options = nil
	end

	self.old_cosmetic_sex = self.descriptors_by_type.sex
	self.old_cosmetic_race = self.descriptors_by_type.race
	self.old_cosmetic_subrace = self.descriptors_by_type.subrace
end

function _M:selectRandomCosmetics(filters)
	self.selected_cosmetic_options = {}
	local function select(items)
		local item = rng.table(items)
		if item then
			if self.cosmetic_options_config[item.kind] == "single" then
				self.selected_cosmetic_options[item.kind] = item
			elseif self.cosmetic_options_config[item.kind] == "multiple" then
				self.selected_cosmetic_options[item.kind] = self.selected_cosmetic_options[item.kind] or {}
				table.insert(self.selected_cosmetic_options[item.kind], item)
			end
		end
	end

	for _, e in ipairs(filters) do
		if not e.percent or rng.percent(e.percent) then
			local items = {}

			if e.filter[1] == "all" then
				for _, item in ipairs(self.cosmetic_options_flat) do
					if (e.allow_mtx_pack or not item.mtx_pack) and item.kind == e.kind then items[#items+1] = item end
				end
			elseif e.filter[1] == "oneof" then
				local list = table.reverse(e.filter[2])
				for _, item in ipairs(self.cosmetic_options_flat) do
					if (e.allow_mtx_pack or not item.mtx_pack) and item.kind == e.kind and list[item.name] then items[#items+1] = item end
				end
			elseif e.filter[1] == "findname" then
				for _, item in ipairs(self.cosmetic_options_flat) do
					if (e.allow_mtx_pack or not item.mtx_pack) and item.kind == e.kind and item.name:find(e.filter[2]) then items[#items+1] = item end
				end
			end

			select(items)
		end
	end
end

function _M:isDescriptorSet(key, val)
	return self.descriptors_by_type[key] == val
end

function _M:setDescriptor(key, val)
	if key then
		self.descriptors_by_type[key] = val
		print("[BIRTHER] set descriptor", key, val)
	end
	self:updateDescriptors()
	self:setTile()

	local ok = self.c_name.text:len() >= 2
	for i, o in ipairs(self.order) do
		if not self.descriptors_by_type[o] then
			ok = false
			print("Missing ", o)
			break
		end
	end
	self._can_play = ok and true or false
	if self.is_mobile then
		self:updateMobileTabVisibility()
		if self.mobile_tab == 3 then self:updateMobileConfirmSummary() end
	else
		self:toggleDisplay(self.c_ok, ok)
	end
end

function _M:isDescriptorAllowed(d, ignore_type)
	self:updateDescriptors()

	if type(ignore_type) == "string" then
		ignore_type = {[ignore_type] = true}
	end
	ignore_type = ignore_type or {}

	local allowed = true
	local type = d.type
	print("[BIRTHER] checking allowance for ", d.name, d.type, "::", table.serialize(ignore_type, nil, true))
	for j, od in ipairs(self.descriptors) do
		if od.descriptor_choices and od.descriptor_choices[type] and not ignore_type[type] then
			local what = util.getval(od.descriptor_choices[type][d.name], self) or util.getval(od.descriptor_choices[type].__ALL__, self)
			if what and what == "allow" then
				allowed = true
			elseif what and what == "nolore" then
				allowed = "nolore"
			elseif what and what == "allow-nochange" then
				if not allowed then allowed = true end
			elseif what and (what == "never" or what == "disallow") then
				allowed = false
			elseif what and what == "forbid" then
				allowed = nil
			end
			print("[BIRTHER] test against ", od.name, "=>", what, allowed)
			if allowed == nil then break end
		end
	end

	if d.special_check and not d.special_check(self) then return nil end

	-- Check it is allowed
	return allowed and not d.never_show
end

function _M:getLock(d)
	if not d.locked then return false end
	local ret = d.locked(self)
	if ret == "hide" then return "hide" end
	return not ret
end

function _M:generateCampaigns()
	local locktext = _t"\n\n#GOLD#This is a locked birth option. Performing certain actions and completing certain quests will make locked campaigns, races and classes permanently available."
	local list = {}

	for i, d in ipairs(self.birth_descriptor_def.world) do
		if self:isDescriptorAllowed(d, {difficulty=true, permadeath=true, race=true, subrace=true, class=true, subclass=true}) then
			local locked = self:getLock(d)
			if locked == true then
				list[#list+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}:toString(), id=d.name, locked=true, desc=util.getval(d.locked_desc, self)..locktext }
			elseif locked == false then
				local desc = d.desc
				if type(desc) == "table" then desc = table.concat(d.desc, "\n") end
				list[#list+1] = { name = tstring{d.display_name}:toString(), id=d.name, desc=desc }
				if util.getval(d.selection_default) then self.default_campaign = d.name end
			end
		end
	end

	self.all_campaigns = list
	if not self.default_campaign then self.default_campaign = list[1].id end
end

-- Rebuilt rows may move or disappear. Prefer the committed ID over any preview,
-- then the available default, then the first unlocked row.
local function mobileBirthChoice(list, current, default)
	local fallback
	for i, row in ipairs(list) do
		if not row.locked then
			if row.id == current then return i, row.id end
			if not fallback or row.id == default then fallback = i end
		end
	end
	return fallback, fallback and list[fallback].id
end

local function rebuildMobileChoices(self, field, list, key)
	local current = self.descriptors_by_type[key]
	local index, id = mobileBirthChoice(list, current, self["default_"..key])
	if not field then
		self["default_"..key] = id
		return
	end
	field.list, field.nb_items = list, #list
	field.c_list.list = list
	field.c_list:generate()
	field.c_list.sel = index or 1
	if id ~= current then self:setDescriptor(key, id) end
end

function _M:generateDifficulties()
	local locktext = _t"\n\n#GOLD#This is a locked birth option. Performing certain actions and completing certain quests will make locked campaigns, races and classes permanently available."
	local list = {}

	local oldsel = nil
	if not self.is_mobile and self.c_difficulty then
		oldsel = self.c_difficulty.c_list.list[self.c_difficulty.c_list.sel].id
	end

	for i, d in ipairs(self.birth_descriptor_def.difficulty) do
		if self:isDescriptorAllowed(d, {permadeath=true, race=true, subrace=true, class=true, subclass=true}) then
			local locked = self:getLock(d)
			if locked == true then
				list[#list+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}:toString(), id=d.name, locked=true, desc=util.getval(d.locked_desc, self)..locktext }
			elseif locked == false then
				local desc = d.desc
				if type(desc) == "table" then desc = table.concat(d.desc, "\n") end
				list[#list+1] = { name = tstring{d.display_name}:toString(), id=d.name, desc=desc }
				if oldsel == d.name then oldsel = #list end
				if util.getval(d.selection_default) then self.default_difficulty = d.name end
			end
		end
	end

	self.all_difficulties = list
	if self.is_mobile then
		rebuildMobileChoices(self, self.c_difficulty, list, "difficulty")
	elseif self.c_difficulty then
		self.c_difficulty.c_list.list = self.all_difficulties
		self.c_difficulty.c_list:generate()
		if type(oldsel) == "number" then self.c_difficulty.c_list.sel = oldsel end
	end
end

function _M:generatePermadeaths()
	local locktext = _t"\n\n#GOLD#This is a locked birth option. Performing certain actions and completing certain quests will make locked campaigns, races and classes permanently available."
	local list = {}

	local oldsel = nil
	if not self.is_mobile and self.c_permadeath then
		oldsel = self.c_permadeath.c_list.list[self.c_permadeath.c_list.sel].id
	end

	for i, d in ipairs(self.birth_descriptor_def.permadeath) do
		if self:isDescriptorAllowed(d, {race=true, subrace=true, class=true, subclass=true}) then
			local locked = self:getLock(d)
			if locked == true then
				list[#list+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}:toString(), id=d.name, locked=true, desc=util.getval(d.locked_desc, self)..locktext, locked_select=d.locked_select }
			elseif locked == false then
				local desc = d.desc
				if type(desc) == "table" then desc = table.concat(d.desc, "\n") end
				list[#list+1] = { name = tstring{d.display_name}:toString(), id=d.name, desc=desc }
				if oldsel == d.name then oldsel = #list end
				if util.getval(d.selection_default) then self.default_permadeath = d.name end
			end
		end
	end

	self.all_permadeaths = list
	if self.is_mobile then
		rebuildMobileChoices(self, self.c_permadeath, list, "permadeath")
	elseif self.c_permadeath then
		self.c_permadeath.c_list.list = self.all_permadeaths
		self.c_permadeath.c_list:generate()
		if type(oldsel) == "number" then self.c_permadeath.c_list.sel = oldsel end
	end
end

function _M:generateRaces()
	local locktext = _t"\n\n#GOLD#This is a locked birth option. Performing certain actions and completing certain quests will make locked campaigns, races and classes permanently available."

	local oldtree = {}
	for i, t in ipairs(self.all_races or {}) do oldtree[t.id] = t.shown end

	local tree = {}
	local newsel = nil
	for i, d in ipairs(self.birth_descriptor_def.race) do
		if self:isDescriptorAllowed(d, {class=true, subclass=true}) then
			local nodes = {}

			for si, sd in ipairs(self.birth_descriptor_def.subrace) do
				if d.descriptor_choices.subrace[sd.name] == "allow" then
					local locked = self:getLock(sd)
					if locked == true then
						nodes[#nodes+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}, id=sd.name, pid=d.name, locked=true, desc=util.getval(sd.locked_desc, self)..locktext }
					elseif locked == false then
						local desc = sd.desc
						if type(desc) == "table" then desc = table.concat(sd.desc, "\n") end
						nodes[#nodes+1] = { name = sd.display_name, basename = sd.display_name, id=sd.name, pid=d.name, desc=desc }
						if self.sel_race and self.sel_race.id == sd.name then newsel = nodes[#nodes] end
					end
				end
			end

			local locked = self:getLock(d)
			if locked == true then
				tree[#tree+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}, id=d.name, shown = oldtree[d.name], nodes = nodes, locked=true, desc=util.getval(d.locked_desc, self)..locktext }
			elseif locked == false then
				local desc = d.desc
				if type(desc) == "table" then desc = table.concat(d.desc, "\n") end
				tree[#tree+1] = { name = tstring{{"font", "italic"}, {"color", "LIGHT_SLATE"}, d.display_name, {"font", "normal"}}, id=d.name, shown = oldtree[d.name], nodes = nodes, desc=desc }
			end
		end
	end

	self.all_races = tree
	if self.c_race then
		self.c_race.tree = self.all_races
		self.c_race:generate()
		if newsel then self:raceUse(newsel)
		else
			self.sel_race = nil
			self:setDescriptor("race", nil)
			self:setDescriptor("subrace", nil)
		end
		if self.descriptors_by_type.difficulty == "Tutorial" then
			self:raceUse(tree[1], 1)
			self:raceUse(tree[1].nodes[1], 2)
		end
	end
end

function _M:generateClasses()
	local locktext = _t"\n\n#GOLD#This is a locked birth option. Performing certain actions and completing certain quests will make locked campaigns, races and classes permanently available."

	local oldtree = {}
	for i, t in ipairs(self.all_classes or {}) do oldtree[t.id] = t.shown end

	local tree = {}
	local newsel = nil
	for i, d in ipairs(self.birth_descriptor_def.class) do
		if self:isDescriptorAllowed(d, {subclass=true}) then
			local nodes = {}
			for si, sd in ipairs(self.birth_descriptor_def.subclass) do
				if (d.descriptor_choices.subclass[sd.name] == "allow" or d.descriptor_choices.subclass[sd.name] == "allow-nochange" or d.descriptor_choices.subclass[sd.name] == "nolore") and self:isDescriptorAllowed(sd, {subclass=true, class=true}) then
					local locked = self:getLock(sd)
					if locked == true then
						nodes[#nodes+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}, id=sd.name, pid=d.name, locked=true, desc=util.getval(sd.locked_desc, self)..locktext }
					elseif locked == false then
						local old = self.descriptors_by_type.subclass
						self.descriptors_by_type.subclass = nil
						local how = self:isDescriptorAllowed(sd, {class=true})
						self.descriptors_by_type.subclass = old
						local desc = sd.desc
						if type(desc) == "table" then desc = table.concat(sd.desc, "\n") end
						if how == "nolore" and self.descriptors_by_type.subrace then
							desc = _t"#CRIMSON#Playing this class with the race you selected does not make much sense lore-wise. You can still do it but might miss on some special quests/...#WHITE#\n" .. desc
						end
						nodes[#nodes+1] = { name = sd.display_name, basename=sd.display_name, id=sd.name, pid=d.name, desc=desc, def=sd }
						if self.sel_class and self.sel_class.id == sd.name then newsel = nodes[#nodes] end
					end
				end
			end

			local locked = self:getLock(d)
			if locked == true then
				tree[#tree+1] = { name = tstring{{"font", "italic"}, {"color", "GREY"}, _t"-- locked --", {"font", "normal"}}, id=d.name, shown=oldtree[d.name], nodes = nodes, locked=true, desc=util.getval(d.locked_desc, self)..locktext }
			elseif locked == false then
				local desc = d.desc
				if type(desc) == "table" then desc = table.concat(d.desc, "\n") end
				tree[#tree+1] = { name = tstring{{"font", "italic"}, {"color", "LIGHT_SLATE"}, d.display_name, {"font", "normal"}}, id=d.name, shown=oldtree[d.name], nodes = nodes, desc=desc }
			end
		end
	end

	self.all_classes = tree
	if self.c_class then
		self.c_class.tree = self.all_classes
		self.c_class:generate()
		if newsel then self:classUse(newsel)
		else
			self.sel_class = nil
			self:setDescriptor("class", nil)
			self:setDescriptor("subclass", nil)
		end
		if self.descriptors_by_type.difficulty == "Tutorial" then
			self:classUse(tree[1], 1)
			self:classUse(tree[1].nodes[1], 2)
		elseif tree[1].id == "None" then
			self:classUse(tree[1], 1)
			self:classUse(tree[1].nodes[1], 2)
		end
	end
end

function _M:loadPremade(pm)
	local fallback = pm.force_fallback

	-- Load the entities directly
	if not fallback and pm.module_version and pm.module_version[1] == game.__mod_info.version[1] and pm.module_version[2] == game.__mod_info.version[2] and pm.module_version[3] == game.__mod_info.version[3] then
		savefile_pipe:ignoreSaveToken(true)
		local qb = savefile_pipe:doLoad(pm.short_name, "entity", "engine.CharacterVaultSave", "character")
		savefile_pipe:ignoreSaveToken(false)

		-- Load the player directly
		if qb then
			game.party = qb
			game.player = nil
			game.party:setPlayer(1, true)
			self.c_name:setText(game.player.name)
			self:atEnd("loaded")
		else
			fallback = true
		end
	else
		fallback = true
	end

	-- Fill in the descriptors and validate
	if fallback then
		local ok = 0

		-- Name
		self.c_name:setText(pm.character_name or pm.short_name)

		-- Sex
		self.c_male.checked = pm.descriptors.sex == "Male"
		self.c_female.checked = pm.descriptors.sex == "Female"
		self:setDescriptor("sex", pm.descriptors.sex and "Male" or "Female")

		-- Campaign
		for i, item in ipairs(self.all_campaigns) do if not item.locked and item.id == pm.descriptors.world then
			self:campaignUse(item)
			self.c_campaign.c_list.sel = i
			ok = ok + 1
			break
		end end

		-- Difficulty
		for i, item in ipairs(self.all_difficulties) do if not item.locked and item.id == pm.descriptors.difficulty then
			self:difficultyUse(item)
			self.c_difficulty.c_list.sel = i
			ok = ok + 1
			break
		end end

		-- Permadeath
		for i, item in ipairs(self.all_permadeaths) do if not item.locked and item.id == pm.descriptors.permadeath then
			self:permadeathUse(item)
			self.c_permadeath.c_list.sel = i
			ok = ok + 1
			break
		end end

		-- Race
		for i, pitem in ipairs(self.all_races) do
			for j, item in ipairs(pitem.nodes) do
				if not item.locked and item.id == pm.descriptors.subrace and pitem.id == pm.descriptors.race then
					self:raceUse(pitem)
					self:raceUse(item)
					ok = ok + 1
					break
				end
			end
		end

		-- Class
		for i, pitem in ipairs(self.all_classes) do
			for j, item in ipairs(pitem.nodes) do
				if not item.locked and item.id == pm.descriptors.subclass and pitem.id == pm.descriptors.class then
					self:classUse(pitem)
					self:classUse(item)
					ok = ok + 1
					break
				end
			end
		end

		if ok == 4 then self:atEnd("created") end
	end
end

function _M:loadPremadeUI()
	local lss = Module:listVaultSavesForCurrent()
	local d = Dialog.new(_t"Characters Vault", 600, 550)

	local sel = nil
	local sep = Separator.new{dir="horizontal", size=400}
	local desc = TextzoneList.new{width=220, height=400}
	local list list = List.new{width=350, list=lss, height=400,
		fct=function(item)
			local oldsel, oldscroll = list.sel, list.scroll
			if sel == item then self:loadPremade(sel) game:unregisterDialog(d) end
			if sel then sel.color = nil end
			item.color = colors.simple(colors.LIGHT_GREEN)
			sel = item
			list:generate()
			list.sel, list.scroll = oldsel, oldscroll
		end,
		select=function(item) desc:switchItem(item, item.description) end
	}

	local load = Button.new{text=_t" Load ", fct=function() if sel then self:loadPremade(sel) game:unregisterDialog(d) end end}
	local del = Button.new{text=_t"Delete", fct=function() if sel then
		self:yesnoPopup(sel.name, ("Really delete premade: %s"):tformat(sel.name), function(ret) if ret then
			local vault = CharacterVaultSave.new(sel.short_name)
			vault:delete()
			vault:close()
			lss = Module:listVaultSavesForCurrent()
			list.list = lss
			list:generate()
			sel = nil
		end end)
	end end}

	d:loadUI{
		{left=0, top=0, ui=list},
		{left=list, top=0, ui=sep},
		{right=0, top=0, ui=desc},

		{left=0, bottom=0, ui=load},
		{right=0, bottom=0, ui=del},
	}
	d:setupUI(true, true)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	game:registerDialog(d)
end

-- Disable stuff from the base Birther
function _M:updateList() end
function _M:selectType(type) end

function _M:on_register()
	if __module_extra_info.auto_quickbirth then
		local qb_short_name = Savefile.shortName(__module_extra_info.auto_quickbirth, true)
		local lss = Module:listVaultSavesForCurrent()
		for i, pm in ipairs(lss) do
			if pm.short_name == qb_short_name then
				self:loadPremade(pm)
				break
			end
		end
	end
end

-- Display the player tile
function _M:innerDisplay(x, y, nb_keyframes)
	if self.is_mobile then
		if self.mobile_tab ~= 3 then return end
		local ty = y + (self.iy or 0) + (self._mobile_body_top or 0) + 4
		if core.browser and self.tiles and self.tiles.prefix == Tiles.OPEN_ART_PREFIX and self.actor.image then
			local left = x + self.iw - 68
			-- Keep the print within the same 64px area as the class badge.
			core.display.drawQuad(left, ty, 64, 64, 176, 132, 78, 255)
			core.display.drawQuad(left+2, ty+2, 60, 60, 47, 39, 32, 255)
		end
		if self.actor.image then
			self.actor:toScreen(self.tiles, x + self.iw - 68, ty, 64, 64)
		end
		if self.descriptors_by_type.subclass then
			local sc = self.birth_descriptor_def.subclass[self.descriptors_by_type.subclass]
			if sc and sc.display_entity128 then
				sc.display_entity128:toScreen(self.tiles, x + self.iw - 136, ty, 64, 64)
			end
		end
		return
	end
	if self.actor.image then
		self.actor:toScreen(self.tiles, x + self.iw - 64, y, 64, 64)
	elseif self.actor.image and self.actor.add_mos then
		self.actor:toScreen(self.tiles, x + self.iw - 64, y - 64, 128, 64)
	end

	if self.descriptors_by_type.subclass then
		local sc = self.birth_descriptor_def.subclass[self.descriptors_by_type.subclass]
		if sc.display_entity128 then
			sc.display_entity128:toScreen(self.tiles, x + self.iw - self.c_desc.w, y + 16, 64, 64)
		end
	end
end

--- Fake a body & starting equipment
function _M:fakeEquip(v)
	-- if not v then
	-- 	self.actor.body = nil
	-- 	self.actor.inven = {}
	-- else
		self.actor.inven = {}
		local fake_body = { INVEN = 1000, QS_MAINHAND = 1, QS_OFFHAND = 1, MAINHAND = 1, OFFHAND = 1, FINGER = 2, NECK = 1, LITE = 1, BODY = 1, HEAD = 1, CLOAK = 1, HANDS = 1, BELT = 1, FEET = 1, TOOL = 1, QUIVER = 1 }
		self.actor.body = fake_body
		self.actor:initBody()

		local c = self.birth_descriptor_def.class[self.descriptors_by_type.class or "Warrior"]
		local sc = self.birth_descriptor_def.subclass[self.descriptors_by_type.subclass or "Berserker"]
		local function apply_equip(r)
			for i, f in ipairs(r[1]) do
				local o = self.obj_list_by_name[f.name]
				if o and o.slot then
					o = o:clone()
					o:resolve()
					o:resolve(nil, true)
					local inven = self.actor:getInven(o.slot)
					if inven[1] and o.offslot then inven = self.actor:getInven(o.offslot) end
					if not inven[1] then inven[1] = o end
				end
			end
		end

		if v then
			for _, r in pairs(c.copy or {}) do if type(r) == "table" and r.__resolver == "equip" then apply_equip(r) end end
			for _, r in pairs(sc.copy or {}) do if type(r) == "table" and r.__resolver == "equip" then apply_equip(r) end end
		end
	-- end
end

function _M:resetAttachementSpots()
	self.actor.attachement_spots = nil
	if self.has_custom_tile then
		self.actor.attachement_spots = self.has_custom_tile.f
		return
	end

	local dbr = self.birth_descriptor_def.race[self.descriptors_by_type.race or "Human"]
	local dr = self.birth_descriptor_def.subrace[self.descriptors_by_type.subrace or "Cornac"]
	local ds = self.birth_descriptor_def.sex[self.descriptors_by_type.sex or "Female"]

	local moddable_attachement_spots = dr.moddable_attachement_spots or dbr.moddable_attachement_spots
	local moddable_attachement_spots_sexless = dr.moddable_attachement_spots_sexless or dbr.moddable_attachement_spots_sexless
	if moddable_attachement_spots then
		if moddable_attachement_spots_sexless then self.actor.attachement_spots = "dolls_"..moddable_attachement_spots.."_all"
		elseif self.descriptors_by_type.sex == "Female" then self.actor.attachement_spots = "dolls_"..moddable_attachement_spots.."_female"
		else self.actor.attachement_spots = "dolls_"..moddable_attachement_spots.."_male"
		end
	end
end

local NO_MODDABLE_CLASS_IMAGES = {
	["Bulwark"]             = "player/class_bulwark.png",
	["Berserker"]           = "player/class_berserker.png",
	["Archer"]              = "player/class_archer.png",
	["Arcane Blade"]        = "player/class_arcane_blade.png",
	["Brawler"]             = "player/class_brawler.png",
	["Rogue"]               = "player/class_rogue.png",
	["Shadowblade"]         = "player/class_shadowblade.png",
	["Marauder"]            = "player/class_marauder.png",
	["Skirmisher"]          = "player/class_skirmisher.png",
	["Archmage"]            = "player/class_archmage.png",
	["Alchemist"]           = "player/class_alchemist.png",
	["Necromancer"]         = "player/class_necromancer.png",
	["Sun Paladin"]         = "player/class_paladin.png",
	["Anorithil"]           = "player/class_anorithil.png",
	["Summoner"]            = "player/class_wilder.png",
	["Wyrmic"]              = "player/class_wyrmic.png",
	["Oozemancer"]          = "player/class_oozemancer.png",
	["Stone Warden"]        = "player/class_stone_warden.png",
	["Reaver"]              = "player/class_reaver.png",
	["Corruptor"]           = "player/class_reaver.png",
	["Cursed"]              = "player/class_cursed.png",
	["Doomed"]              = "player/class_cursed.png",
	["Paradox Mage"]        = "player/class_chrono.png",
	["Temporal Warden"]     = "player/class_chrono.png",
	["Mindslayer"]          = "player/class_psionic.png",
	["Solipsist"]           = "player/class_psionic.png",
	["Adventurer"]          = "player/class_adventurer.png",
	["Wanderer"]            = "player/class_adventurer.png",
	["Tutorial Adventurer"] = "player/class_bulwark.png",
}

local NO_MODDABLE_CASTER_SUBCLASSES = {
	["Archmage"] = true, ["Alchemist"] = true, ["Necromancer"] = true,
	["Anorithil"] = true, ["Corruptor"] = true, ["Doomed"] = true,
	["Paradox Mage"] = true, ["Mindslayer"] = true, ["Solipsist"] = true,
	["Summoner"] = true, ["Oozemancer"] = true,
}

function _M:resolveNoModdableClassImage()
	local prefix = engine.Map.tiles and engine.Map.tiles.prefix
	if not prefix then return nil end
	local subrace = self.descriptors_by_type.subrace or "Cornac"
	local subclass = self.descriptors_by_type.subclass
	if subrace == "Runic Golem" or subrace == "Ghoul" then return nil end

	local candidates = {}
	if subrace == "Dwarf" then
		if subclass == "Stone Warden" then
			candidates[#candidates + 1] = "player/class_stone_warden.png"
		elseif subclass and NO_MODDABLE_CASTER_SUBCLASSES[subclass] then
			candidates[#candidates + 1] = "player/class_dwarf_caster.png"
		else
			candidates[#candidates + 1] = "player/class_dwarf_warrior.png"
		end
	elseif subrace == "Skeleton" or subrace == "Lich" then
		if subclass and NO_MODDABLE_CASTER_SUBCLASSES[subclass] then
			candidates[#candidates + 1] = "player/class_skeleton_caster.png"
		else
			return nil
		end
	elseif subrace == "Yeek" then
		candidates[#candidates + 1] = "player/class_yeek.png"
	elseif subrace == "Shalore" or subrace == "Thalore" then
		if subclass == "Archer" or subclass == "Skirmisher" then
			candidates[#candidates + 1] = "player/class_elf_archer.png"
		elseif subclass == "Archmage" or subclass == "Anorithil" or subclass == "Paradox Mage" or subclass == "Mindslayer" or subclass == "Solipsist" then
			candidates[#candidates + 1] = "player/class_elf_caster.png"
		end
	end

	if subclass and NO_MODDABLE_CLASS_IMAGES[subclass] then
		candidates[#candidates + 1] = NO_MODDABLE_CLASS_IMAGES[subclass]
	end

	for i = 1, #candidates do
		local cand = candidates[i]
		if fs.exists(prefix .. cand) then
			return cand
		end
	end
	return nil
end

function _M:setTile(f, w, h, last, nude)
	self.actor:removeAllMOs()
	if not f then
		if not self.has_custom_tile then
			local dbr = self.birth_descriptor_def.race[self.descriptors_by_type.race or "Human"]
			local dr = self.birth_descriptor_def.subrace[self.descriptors_by_type.subrace or "Cornac"]
			local ds = self.birth_descriptor_def.sex[self.descriptors_by_type.sex or "Female"]
			local drc = dr.copy or {}
			local dbrc = dbr.copy or {}
			self.actor.image = "player/"..(self.descriptors_by_type.subrace or "Cornac"):lower():gsub("[^a-z0-9_]", "_").."_"..(self.descriptors_by_type.sex or "Female"):lower():gsub("[^a-z0-9_]", "_")..".png"
			self.actor.add_mos = nil
			self.actor.female = ds.copy.female
			self.actor.male = ds.copy.male
			if engine.Map.tiles.no_moddable_tiles then
				self.actor.moddable_tile = nil
				local class_img = self:resolveNoModdableClassImage()
				if class_img then
					self.actor.image = class_img
				end
				-- The preview clone has no birth descriptor until apply(). Resolve
				-- the current choice here without changing the saved actor's image.
				if self.tiles and self.tiles.actorImage and self.actor ~= self.actor_base and not last then
					local preview = self.tiles.actorImage{image=self.actor.image, descriptor=self.descriptors_by_type}
					if preview then self.actor.image = preview end
				end
			else
				self.actor.moddable_tile = drc.moddable_tile
				self.actor.moddable_tile_base = drc.moddable_tile_base
				self.actor.moddable_tile_ornament = drc.moddable_tile_ornament
				self.actor.moddable_tile_ornament2 = drc.moddable_tile_ornament2
				self.actor.moddable_tile_nude = drc.moddable_tile_nude or dbrc.moddable_tile_nude
			end
		end
	else
		self.actor.make_tile = nil
		self.actor.moddable_tile = nil
		if h > w then
			self.actor.image = "invis.png"
			self.actor.add_mos = {{image=f, display_h=2, display_y=-1}}
		else
			self.actor.add_mos = nil
			self.actor.image = f
		end
		self.has_custom_tile = {f=f,w=w,h=h}
	end
	self:resetAttachementSpots()

	if not last then
		-- Add an example particles if any
		local ps = self.actor:getParticlesList("all")
		for i, p in ipairs(ps) do self.actor:removeParticles(p) end
		if self.actor.shader_auras then self.actor.shader_auras = {} end
		self.replace_display = nil
		-- Open Art only has the flat portrait here. A stock example aura
		-- can spill across the tabs when its shader texture is unavailable.
		if not nude and not (core.browser and self.tiles and self.tiles.prefix == Tiles.OPEN_ART_PREFIX) then
			if self.descriptors_by_type.subclass then
				local d = self.birth_descriptor_def.subclass[self.descriptors_by_type.subclass]
				if d and d.birth_example_particles then
					local p = d.birth_example_particles
					if type(p) == "table" then p = rng.table(p) end
					p = util.getval(p, self.actor, self)
					if type(p) == "string" then self.actor:addParticles(Particles.new(p, 1)) end
				end
			end
		end

		self:fakeEquip(not nude and true or false)
		self:applyCosmeticActor(false)
		self.actor:updateModdableTile()
		self:fakeEquip(false)
	else
		self:applyCosmeticActor(true)
	end
end


function _M:applyCosmeticActor(last)
	for i, d in ipairs(self.to_reset_cosmetic) do
		d(self.actor)
	end
	self.to_reset_cosmetic = {}

	self.actor.moddable_tile_hair = nil
	self.actor.moddable_tile_facial_features = nil
	self.actor.moddable_tile_tatoo = nil
	self.actor.moddable_tile_horn = nil
	self.actor.moddable_tile_tail = nil
	self.actor.moddable_tile_behinds = nil

	-- Grab defaults if we have no custom selection
	local cosmetics = self.selected_cosmetic_options
	if not cosmetics then
		cosmetics = {}
		local function finder(kind, name, only_for)
			if only_for then for k, v in pairs(only_for) do
				if self.descriptors_by_type[k] ~= v then return end
			end end

			for i, d in ipairs(self.cosmetic_options_flat) do
				if d.kind == kind and d.name == name then return d end
			end
		end

		local dbr = self.birth_descriptor_def.race[self.descriptors_by_type.race or "Human"]
		local dr = self.birth_descriptor_def.subrace[self.descriptors_by_type.subrace or "Cornac"]
		local default_cosmetics = nil
		if dr.default_cosmetics then default_cosmetics = dr.default_cosmetics
		elseif dbr.default_cosmetics then default_cosmetics = dbr.default_cosmetics
		end

		if default_cosmetics then for _, d in ipairs(default_cosmetics) do
			if self.cosmetic_options_config[d[1]] == "single" then
				local c = finder(d[1], d[2], d[3] or d.only_for)
				if c then cosmetics[d[1]] = c end
			elseif self.cosmetic_options_config[d[1]] == "multiple" then
				cosmetics[d[1]] = cosmetics[d[1]] or {}
				local c = finder(d[1], d[2], d[3] or d.only_for)
				if c then table.insert(cosmetics[d[1]], c) end
			end
		end end
	end

	-- Apply!
	for kind, d in pairs(cosmetics) do
		if kind == "hairs" then
			self.actor.moddable_tile_hair = d.file
		elseif kind == "tail" then
			self.actor.moddable_tile_tail = d.file
		elseif kind == "tatoos" then
			self.actor.moddable_tile_tatoo = d.file
		elseif kind == "horns" then
			self.actor.moddable_tile_horn = d.file
		elseif kind == "skin" then
			self.actor.moddable_tile_base = d.file..".png"
		elseif kind == "facial_features" then
			for _, dd in ipairs(d) do
				self.actor.moddable_tile_facial_features = self.actor.moddable_tile_facial_features or {}
				table.insert(self.actor.moddable_tile_facial_features, dd.file)
			end
		elseif kind == "behinds" then
			for _, dd in ipairs(d) do
				self.actor.moddable_tile_behinds = self.actor.moddable_tile_behinds or {}
				table.insert(self.actor.moddable_tile_behinds, dd.file)
			end
		end

		if self.cosmetic_options_config[kind] == "multiple" then
			for _, dd in ipairs(d) do if dd.on_actor then
				dd.on_actor(self.actor, self, last)
				if not last and dd.reset then
					self.to_reset_cosmetic[#self.to_reset_cosmetic+1] = dd.reset
				end
			end end
		elseif self.cosmetic_options_config[kind] == "single" then
			if d.on_actor then
				d.on_actor(self.actor, self, last)
				if not last and d.reset then
					self.to_reset_cosmetic[#self.to_reset_cosmetic+1] = d.reset
				end
			end
		end
	end
end

function _M:selectExplorationNoDonations()
	Dialog:yesnoLongPopup(_t"Exploration mode",
	_t[[Exploration mode provides the characters using it with infinite lives.
Tales of Maj'Eyal is meant to be a very replayable game in which you get better by learning from mistakes (and thus from dying too).
I realize this can not please everybody and after multiple requests I have decided to grant exploration mode to donators, because it will allow player that like the game to see it all if they wish.
Beware though, infinite lives does not mean the difficulty is reduced, only that you can try as much as you want without restarting.

If you'd like to use this feature and find this game good you should consider donating. It will help ensure its survival.
While this is a free game that I am doing for fun, if it can help feed my family a bit I certainly will not complain as real life can be harsh sometimes.
You will need an online profile active and connected for the tile selector to enable. If you choose to donate now you will need to restart the game to be granted access.

Donators will also gain access to the custom tiles for their characters.]], 400, function(ret)
		if not ret then
			game:registerDialog(require("mod.dialogs.Donation").new("exploration-mode"))
		end
	end, _t"Later", _t"Donate!")
end

function _M:selectTileNoDonations()
	Dialog:yesnoLongPopup(_t"Custom tiles",
	_t[[Custom Tiles have been added as a thank you to everyone that has donated to ToME.
They are a fun cosmetic feature that allows you to choose a tile for your character from a list of nearly 180 (with more to be added over time), ranging from special humanoid tiles to downright wonky ones!

If you'd like to use this feature and find this game good you should consider donating. It will help ensure its survival.
While this is a free game that I am doing for fun, if it can help feed my family a bit I certainly will not complain as real life can be harsh sometimes.
You will need an online profile active and connected for the tile selector to enable. If you choose to donate now you will need to restart the game to be granted access.

Donators will also gain access to the Exploration Mode featuring infinite lives.]], 400, function(ret)
		if not ret then
			game:registerDialog(require("mod.dialogs.Donation").new("custom-tiles"))
		end
	end, _t"Later", _t"Donate!")
end

function _M:selectTile()
	local d = Dialog.new(_t"Select a Tile", 600, 550)
	local mobile = util.isMobileUI()
	if mobile then
		d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
		d:resize(600, 550, true)
	end

	local list = {
		"npc/alchemist_golem.png",
		"npc/armored_skeleton_warrior.png",
		"npc/barrow_wight.png",
		"npc/construct_golem_alchemist_golem.png",
		"npc/degenerated_skeleton_warrior.png",
		"npc/elder_vampire.png",
		"npc/emperor_wight.png",
		"npc/forest_wight.png",
		"npc/golem.png",
		"npc/grave_wight.png",
		"npc/horror_corrupted_dremling.png",
		"npc/horror_corrupted_drem_master.png",
		"npc/horror_eldritch_headless_horror.png",
		"npc/horror_eldritch_luminous_horror.png",
		"npc/horror_eldritch_worm_that_walks.png",
		"npc/horror_temporal_cronolith_clone.png",
		"npc/humanoid_dwarf_dwarven_earthwarden.png",
		"npc/humanoid_dwarf_dwarven_guard.png",
		"npc/humanoid_dwarf_dwarven_paddlestriker.png",
		"npc/humanoid_dwarf_dwarven_summoner.png",
		"npc/humanoid_dwarf_lumberjack.png",
		"npc/humanoid_dwarf_norgan.png",
		"npc/humanoid_dwarf_ziguranth_warrior.png",
		"npc/humanoid_elenulach_thief.png",
		"npc/humanoid_elf_anorithil.png",
		"npc/humanoid_elf_elven_archer.png",
		"npc/humanoid_elf_elven_sun_mage.png",
		"npc/humanoid_elf_fillarel_aldaren.png",
		"npc/humanoid_elf_limmir_the_jeweler.png",
		"npc/humanoid_elf_star_crusader.png",
		"npc/humanoid_halfling_derth_guard.png",
		"npc/humanoid_halfling_halfling_citizen.png",
		"npc/humanoid_halfling_halfling_gardener.png",
		"npc/humanoid_halfling_halfling_guard.png",
		"npc/humanoid_halfling_halfling_slinger.png",
		"npc/humanoid_halfling_master_slinger.png",
		"npc/humanoid_halfling_protector_myssil.png",
		"npc/humanoid_halfling_sm_halfling.png",
		"npc/humanoid_human_alchemist.png",
		"npc/humanoid_human_aluin_the_fallen.png",
		"npc/humanoid_human_apprentice_mage.png",
		"npc/humanoid_human_arcane_blade.png",
		"npc/humanoid_human_argoniel.png",
		"npc/humanoid_human_assassin.png",
		"npc/humanoid_human_bandit_lord.png",
		"npc/humanoid_human_bandit.png",
		"npc/humanoid_human_ben_cruthdar__the_cursed.png",
		"npc/humanoid_human_blood_mage.png",
		"npc/humanoid_human_celia.png",
		"npc/humanoid_human_cryomancer.png",
		"npc/humanoid_human_cutpurse.png",
		"npc/humanoid_human_derth_guard.png",
		"npc/humanoid_human_enthralled_slave.png",
		"npc/humanoid_human_fallen_sun_paladin_aeryn.png",
		"npc/humanoid_human_fire_wyrmic.png",
		"npc/humanoid_human_fryjia_loren.png",
		"npc/humanoid_human_geomancer.png",
		"npc/humanoid_human_gladiator.png",
		"npc/humanoid_human_great_gladiator.png",
		"npc/humanoid_human_harno__herald_of_last_hope.png",
		"npc/humanoid_human_hexer.png",
		"npc/humanoid_human_high_gladiator.png",
		"npc/humanoid_human_high_slinger.png",
		"npc/humanoid_human_high_sun_paladin_aeryn.png",
		"npc/humanoid_human_high_sun_paladin_rodmour.png",
		"npc/humanoid_human_human_citizen.png",
		"npc/humanoid_human_human_farmer.png",
		"npc/humanoid_human_human_guard.png",
		"npc/humanoid_human_human_sun_paladin.png",
		"npc/humanoid_human_ice_wyrmic.png",
		"npc/humanoid_human_last_hope_guard.png",
		"npc/humanoid_human_linaniil_supreme_archmage.png",
		"npc/humanoid_human_lumberjack.png",
		"npc/humanoid_human_martyr.png",
		"npc/humanoid_human_master_alchemist.png",
		"npc/humanoid_human_multihued_wyrmic.png",
		"npc/humanoid_human_necromancer.png",
		"npc/humanoid_human_pyromancer.png",
		"npc/humanoid_human_reaver.png",
		"npc/humanoid_human_rej_arkatis.png",
		"npc/humanoid_human_riala_shalarak.png",
		"npc/humanoid_human_rogue.png",
		"npc/humanoid_human_sand_wyrmic.png",
		"npc/humanoid_human_shadowblade.png",
		"npc/humanoid_human_shady_cornac_man.png",
		"npc/humanoid_human_slave_combatant.png",
		"npc/humanoid_human_slinger.png",
		"npc/humanoid_human_spectator02.png",
		"npc/humanoid_human_spectator03.png",
		"npc/humanoid_human_spectator.png",
		"npc/humanoid_human_storm_wyrmic.png",
		"npc/humanoid_human_subject_z.png",
		"npc/humanoid_human_sun_paladin_guren.png",
		"npc/humanoid_human_tannen.png",
		"npc/humanoid_human_tempest.png",
		"npc/humanoid_human_thief.png",
		"npc/humanoid_human_trickster.png",
		"npc/humanoid_human_urkis__the_high_tempest.png",
		"npc/humanoid_human_valfred_loren.png",
		"npc/humanoid_human_ziguranth_wyrmic.png",
		"npc/humanoid_orc_brotoq_the_reaver.png",
		"npc/humanoid_orc_fiery_orc_wyrmic.png",
		"npc/humanoid_orc_golbug_the_destroyer.png",
		"npc/humanoid_orc_gorbat__supreme_wyrmic_of_the_pride.png",
		"npc/humanoid_orc_grushnak__battlemaster_of_the_pride.png",
		"npc/humanoid_orc_icy_orc_wyrmic.png",
		"npc/humanoid_orc_krogar.png",
		"npc/humanoid_orc_massok_the_dragonslayer.png",
		"npc/humanoid_orc_orc_archer.png",
		"npc/humanoid_orc_orc_assassin.png",
		"npc/humanoid_orc_orc_berserker.png",
		"npc/humanoid_orc_orc_blood_mage.png",
		"npc/humanoid_orc_orc_corruptor.png",
		"npc/humanoid_orc_orc_cryomancer.png",
		"npc/humanoid_orc_orc_elite_berserker.png",
		"npc/humanoid_orc_orc_elite_fighter.png",
		"npc/humanoid_orc_orc_fighter.png",
		"npc/humanoid_orc_orc_grand_master_assassin.png",
		"npc/humanoid_orc_orc_grand_summoner.png",
		"npc/humanoid_orc_orc_high_cryomancer.png",
		"npc/humanoid_orc_orc_high_pyromancer.png",
		"npc/humanoid_orc_orc_mage_hunter.png",
		"npc/humanoid_orc_orc_master_assassin.png",
		"npc/humanoid_orc_orc_master_wyrmic.png",
		"npc/humanoid_orc_orc_necromancer.png",
		"npc/humanoid_orc_orc_pyromancer.png",
		"npc/humanoid_orc_orc_soldier.png",
		"npc/humanoid_orc_orc_summoner.png",
		"npc/humanoid_orc_orc_warrior.png",
		"npc/humanoid_orc_rak_shor_cultist.png",
		"npc/humanoid_orc_rak_shor__grand_necromancer_of_the_pride.png",
		"npc/humanoid_orc_ukruk_the_fierce.png",
		"npc/humanoid_orc_vor__grand_geomancer_of_the_pride.png",
		"npc/humanoid_orc_warmaster_gnarg.png",
		"npc/humanoid_shalore_archmage_tarelion.png",
		"npc/humanoid_shalore_elandar.png",
		"npc/humanoid_shalore_elvala_guard.png",
		"npc/humanoid_shalore_elven_blood_mage.png",
		"npc/humanoid_shalore_elven_corruptor.png",
		"npc/humanoid_shalore_elven_cultist.png",
		"npc/humanoid_shalore_elven_elite_warrior.png",
		"npc/humanoid_shalore_elven_guard.png",
		"npc/humanoid_shalore_elven_mage.png",
		"npc/humanoid_shalore_elven_tempest.png",
		"npc/humanoid_shalore_elven_warrior.png",
		"npc/humanoid_shalore_grand_corruptor.png",
		"npc/humanoid_shalore_mean_looking_elven_guard.png",
		"npc/humanoid_shalore_rhaloren_inquisitor.png",
		"npc/humanoid_shalore_shalore_rune_master.png",
		"npc/humanoid_thalore_thalore_hunter.png",
		"npc/humanoid_thalore_thalore_wilder.png",
		"npc/humanoid_thalore_ziguranth_summoner.png",
		"npc/humanoid_yaech_blood_master.png",
		"npc/humanoid_yaech_murgol__the_yaech_lord.png",
		"npc/humanoid_yaech_slaver.png",
		"npc/humanoid_yaech_yaech_diver.png",
		"npc/humanoid_yaech_yaech_hunter.png",
		"npc/humanoid_yaech_yaech_mindslayer.png",
		"npc/humanoid_yaech_yaech_psion.png",
		"npc/humanoid_yeek_yeek_wayist.png",
		"npc/humanoid_yeek_yeek_summoner.png",
		"npc/humanoid_yeek_yeek_psionic.png",
		"npc/humanoid_yeek_yeek_mindslayer.png",
		"npc/humanoid_yeek_yeek_commoner_01.png",
		"npc/humanoid_yeek_yeek_commoner_02.png",
		"npc/humanoid_yeek_yeek_commoner_03.png",
		"npc/humanoid_yeek_yeek_commoner_04.png",
		"npc/humanoid_yeek_yeek_commoner_05.png",
		"npc/humanoid_yeek_yeek_commoner_06.png",
		"npc/humanoid_yeek_yeek_commoner_07.png",
		"npc/humanoid_yeek_yeek_commoner_08.png",
		"npc/jawa_01.png",
		"npc/lesser_vampire.png",
		"npc/master_skeleton_archer.png",
		"npc/master_skeleton_warrior.png",
		"npc/master_vampire.png",
		"npc/skeleton_archer.png",
		"npc/skeleton_mage.png",
		"npc/skeleton_warrior.png",
		"npc/undead_skeleton_cowboy.png",
		"npc/the_master.png",
		"npc/vampire_lord.png",
		"npc/vampire.png",
		"npc/undead_skeleton_filio_flightfond.png",
		"npc/undead_ghoul_borfast_the_broken.png",
		"npc/horror_eldritch_umbral_horror.png",
		"npc/demon_major_general_of_urh_rok.png",
		"npc/demon_major_shasshhiy_kaish.png",
		"npc/undead_vampire_arch_zephyr.png",
		"npc/undead_ghoul_rotting_titan.png",
		"npc/humanoid_human_townsfolk_aimless_looking_merchant01_64.png",
		"npc/humanoid_human_townsfolk_battlescarred_veteran01_64.png",
		"npc/humanoid_human_townsfolk_blubbering_idiot01_64.png",
		"npc/humanoid_human_townsfolk_boilcovered_wretch01_64.png",
		"npc/humanoid_human_townsfolk_farmer_maggot01_64.png",
		"npc/humanoid_human_townsfolk_filthy_street_urchin01_64.png",
		"npc/humanoid_human_townsfolk_mangy_looking_leper01_64.png",
		"npc/humanoid_human_townsfolk_meanlooking_mercenary01_64.png",
		"npc/humanoid_human_townsfolk_pitiful_looking_beggar01_64.png",
		"npc/humanoid_human_townsfolk_singing_happy_drunk01_64.png",
		"npc/humanoid_human_townsfolk_squinteyed_rogue01_64.png",
		"npc/humanoid_human_townsfolk_village_idiot01_64.png",
		"npc/humanoid_naga_lady_zoisla_the_tidebringer.png",
		"npc/humanoid_naga_naga_nereid.png",
		"npc/humanoid_naga_naga_tidecaller.png",
		"npc/humanoid_naga_naga_tidewarden.png",
		"npc/humanoid_naga_slasul.png",
		"npc/naga_myrmidon_2.png",
		"npc/naga_myrmidon_no_armor.png",
		"npc/naga_myrmidon.png",
		"npc/naga_psyren2_2.png",
		"npc/naga_psyren2.png",
		"npc/naga_psyren.png",
		"npc/naga_tide_huntress_2.png",
		"npc/naga_tide_huntress.png",
		"npc/snowman01.png",
		"npc/snaproot_pimp.png",
		"npc/R2D2_01.png",
		"npc/humanoid_female_sluttymaid.png",
		"npc/humanoid_male_sluttymaid.png",
		"player/ascii_player_dorfhelmet_01_64.png",
		"player/ascii_player_fedora_feather_04_64.png",
		"player/ascii_player_helmet_02_64.png",
		"player/ascii_player_mario_01_64.png",
		"player/ascii_player_rogue_cloak_01_64.png",
		"player/ascii_player_wizardhat_01_64.png",
		"player/ascii_player_gentleman_01_64.png",
		"player/ascii_player_red_hood_01.png",
		"player/ascii_player_pink_amazone_01.png",
		"player/ascii_player_bunny_01.png",
		"player/ascii_player_exotic_01.png",
		"player/ascii_player_shopper_01.png",
		"player/original_handdrawn_player.png",
	}

	fs.mkdir("/data/gfx/custom-tiles/")
	for file in fs.iterate("/data/gfx/custom-tiles/", function(file) return file:find("%.png") end) do
		list[#list+1] = "custom-tiles/"..file
	end

	self:triggerHook{"Birther:donatorTiles", list=list}
	local remove = Button.new{text=_t"Use default tile", width=240, fct=function()
		game:unregisterDialog(d)
		self.has_custom_tile = nil
		self:setTile()
	end}
	local custom = Button.new{text=_t"Use custom-made tile", width=240, fct=function()
		self:simpleLongPopup(_t"Howto: Custom-made tiles", ([[You can use your own custom tiles if you are a donator.
For the game to use them you must simply respect a few rules:
- they must be 64x64 or 64x128 tiles
- they must be saved as PNG files
- you must place them in folder #LIGHT_BLUE#%s#WHITE#

Once you have done so, simply restart the game and the tiles will be listed at the bottom of the list.]]):tformat(fs.getRealPath("/data/gfx/custom-tiles/")), 500)
	end}
	local function gridHeight()
		return math.max(74, math.floor((d.ih - math.max(remove.h, custom.h) - 8) / 74) * 74)
	end
	local grid_h = mobile and gridHeight() or 500
	local list = ImageList.new{width=500, height=grid_h, tile_w=64, tile_h=64, padding=10, scrollbar=true, list=list, fct=function(item)
		game:unregisterDialog(d)
		if not self:isDonator() then
			self:selectTileNoDonations()
		else
			self:setTile(item.f, item.w, item.h)
		end
	end}
	d:loadUI{
		{left=0, top=0, ui=list},
		{left=0, bottom=0, ui=remove},
		{left=250, bottom=0, ui=custom},
	}
	if mobile then
		d._mobileLayout = function()
			local gap = 8
			local width = math.min(500, d.iw)
			local button_w = math.min(240, math.max(1, math.floor((d.iw - gap) / 2) - 16))
			for _, btn in ipairs{remove, custom} do
				if btn.force_w ~= button_w then
					btn.force_w = button_w
					btn:generate()
				end
			end
			local left = math.floor((d.iw - remove.w - gap - custom.w) / 2)
			d.ui_by_ui[remove].left = left
			d.ui_by_ui[custom].left = left + remove.w + gap

			local height = gridHeight()
			local first = (list.scroll - 1) * list.nb_w
			if list.w ~= width or list.h ~= height then
				local selected = (list.sel_j - 1) * list.nb_w + list.sel_i - 1
				list.w, list.h = width, height
				list.nb_w = math.max(1, math.floor(width / 74))
				list:generate()
				list.sel_j = math.min(list.max, math.floor(selected / list.nb_w) + 1)
				list.sel_i = selected % list.nb_w + 1
			end
			-- ImageList draws through scroll + nb_h inclusive.
			list.nb_h = math.max(0, height / 74 - 1)
			list.scrollbar.max = math.max(1, #list.dlist - list.nb_h)
			list.scroll = math.min(list.scrollbar.max, math.floor(first / list.nb_w) + 1)
			list.scrollbar.pos = list.scroll
		end
	else
		d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	end
	d:setupUI(not mobile, not mobile)
	game:registerDialog(d)
end

function _M:isDonator()
	return profile:isDonator(1)
end

-- Entity:makeMapObject adds the tall offset to base displays but replaces
-- the vertical bounds of chained images. Measure in tile units before drawing.
local function cosmeticBounds(actor, tiles)
	local left, top, right, bottom = 0, 0, 1, 1
	local function include(x, y, w, h)
		left, top = math.min(left, x), math.min(top, y)
		right, bottom = math.max(right, x + w), math.max(bottom, y + h)
	end
	local function measure(base)
		local y, h = base:check("display_y") or 0, base:check("display_h") or 1
		if base.auto_tall then
			local ok, _, _, _, iw, ih = pcall(tiles.get, tiles, base.display, base.color_r, base.color_g, base.color_b,
				base.color_br, base.color_bg, base.color_bb, base.image, base._noalpha and 255, base.ascii_outline, true)
			if ok and ih > iw then y, h = y - 1, h + 1 end
		end
		include(base:check("display_x") or 0, y, base:check("display_w") or 1, h)
		if not tiles.use_images then return end
		for _, layer in ipairs(base.add_mos or {}) do
			local dy, dh = layer.display_y or 0, layer.display_h or 1
			if layer.auto_tall and layer.image and layer.image_alter ~= "sdm" then
				local _, _, _, iw, ih = tiles:get("", 0, 0, 0, 0, 0, 0, layer.image, false, false, true)
				if ih > iw then dy, dh = -1, 2 end
			end
			include(layer.display_x or 0, dy, layer.display_w or 1, dh)
		end
	end
	local target = actor.replace_display or actor
	measure(target)
	if tiles.use_images then
		for _, extra in ipairs(target.add_displays or {}) do measure(extra) end
	end
	return {x=left, y=top, w=right-left, h=bottom-top}
end

function _M:customizeOptions(cosmetic_actor, on_exit, title)
	if not cosmetic_actor then
		cosmetic_actor = self.actor:cloneFull()
	end

	local bounds
	local function cosmeticSetTile(...)
		local oldactor = self.actor
		self.actor = cosmetic_actor
		self:setTile(...)
		bounds = nil
		self.actor = oldactor
	end

	local mobile = util.isMobileUI()
	local d = Dialog.new(title or _t"Cosmetic Options", mobile and util.dp(520) or 600, mobile and util.dp(370) or 550)

	local sel = nil
	local list list = TreeList.new{width=450, tree=self.cosmetic_options, height=400, scrollbar=true, all_clicks=true,
		columns={
			{name=_t"Name", width=100, display_prop="name"},
		},
		fct=function(item, sel, button)
			if item.nodes then
				list:treeExpand(nil, item)
				return
			end
			if button == "right" then
				local function recurs(list)
					for _, ii in ipairs(list.nodes or list) do
						if ii == item then return list end
						if ii.nodes then local r = recurs(ii) if r then return r end end
					end
				end
				local ii = recurs(self.cosmetic_options)
				if ii then
					list:treeExpand(false, ii)
				end
				return
			end

			if not self:isDonator() then
				self:yesnoPopup(_t"Donator Feature", _t"Cosmetic customization is a donator-only feature.", function(ret) if ret then
					game:registerDialog(require("mod.dialogs.Donation").new())
				end end, _t"I want to help!", _t"Dismiss")
			end

			local selected = false

			self.selected_cosmetic_options = self.selected_cosmetic_options or {}
			if self.cosmetic_options_config[item.kind] == "single" then
				if self.selected_cosmetic_options[item.kind] == item then selected = false self.selected_cosmetic_options[item.kind] = nil
				else selected = true self.selected_cosmetic_options[item.kind] = item end
			elseif self.cosmetic_options_config[item.kind] == "multiple" then
				self.selected_cosmetic_options[item.kind] = self.selected_cosmetic_options[item.kind] or {}
				if table.hasInList(self.selected_cosmetic_options[item.kind], item) then selected = false table.removeFromList(self.selected_cosmetic_options[item.kind], item)
				else selected = true table.insert(self.selected_cosmetic_options[item.kind], item) end
				if #self.selected_cosmetic_options[item.kind] == 0 then self.selected_cosmetic_options[item.kind] = nil end
			end

			item.selected = selected

			if self.cosmetic_options_config[item.kind] == "single" and selected then
				for _, ii in ipairs(self.cosmetic_options_flat) do
					if ii.kind == item.kind and item.name ~= ii.name and ii.selected then
						ii.selected = false
						list:drawItem(ii, 0)
					end
				end
			end

			list:drawItem(item, 0)
			cosmeticSetTile(nil, nil, nil, false, true)
		end,
	}
	d.key:addBind("EXIT", function() self:setTile() if on_exit then on_exit(cosmetic_actor) end game:unregisterDialog(d) end)
	if mobile then
		local close = Button.new{text=_t"Close", fct=function() d.key:triggerVirtual("EXIT") end}
		local name = Textzone.new{width=160, height=100, text="", scrollbar=true}
		local function showName(item)
			name.text = item and tostring(item.name) or ""
			name:generate()
			name.scrollbar.max = math.max(0, name.scrollbar.max)
		end
		-- Collapsing a parent by right-click can remove the entire visible page.
		function list:treeExpand(value, item)
			TreeList.treeExpand(self, value, item)
			self.scroll = math.min(self.scroll, math.max(1, self.max - self.max_display + 1))
			self:onSelect(true)
		end
		function list:mobileHitTest(x, y)
			local row = math.floor(y / self.fh)
			return x < self.w - self.scrollbar.w and row < self.max_display and self.list[self.scroll + row] ~= nil
		end
		d:loadUI{
			{left=0, top=0, ui=list},
			{right=0, bottom=0, ui=close},
			{right=0, top=0, ui=name},
		}
		d:setFocus(list)
		local size
		d._mobileLayout = function()
			local side = math.floor(d.iw * 0.32)
			close.force_w, close.force_h = side - 16, util.dp(44) + 6
			close:generate()
			size = math.min(128, side, math.floor((d.ih - close.h) / 2))
			d.ui_by_ui[name].top = size + 8
			name.w, name.h = side, d.ih - size - close.h - 16
			name.dest_area.h = name.h

			-- TreeList resolves column percentages and allocates row surfaces in init.
			local scroll = list.scroll
			local visible = list.sel >= scroll and list.sel < scroll + list.max_display
			list:init{width=d.iw - side - 10, height=d.ih, tree=list.tree, scrollbar=true,
				columns={{name=_t"Name", width=100, display_prop="name"}},
				click_select=true, all_clicks=true, fct=list.fct, select=showName}
			list._touch_scroll_acc = 0
			list.scroll = math.min(scroll, math.max(1, list.max - list.max_display + 1))
			if visible and list.max > 0 then list.scroll = util.scroll(list.sel, list.scroll, list.max_display) end
			showName(list.list[list.sel])
		end
		function d.innerDisplay(this, x, y)
			if cosmetic_actor.image then
				bounds = bounds or cosmeticBounds(cosmetic_actor, self.tiles)
				local tile = math.floor(math.min(size, name.w / bounds.w, size / bounds.h))
				local px = math.floor((name.w - bounds.w * tile) / 2 - bounds.x * tile)
				local py = math.floor((size - bounds.h * tile) / 2 - bounds.y * tile)
				cosmetic_actor:toScreen(self.tiles, x + this.ix + this.iw - name.w + px, y + this.iy + py, tile, tile)
			end
		end
		d:setupUI(false, false)
	else
		function d.innerDisplay(this, x, y, nb_keyframes)
			if cosmetic_actor.image then
				cosmetic_actor:toScreen(self.tiles, x + this.iw - 90, y + 64, 128, 128)
			elseif cosmetic_actor.image and cosmetic_actor.add_mos then
				cosmetic_actor:toScreen(self.tiles, x + this.iw - 90, y + 64, 256, 128)
			end
		end

		d:loadUI{
			{left=0, top=0, ui=list},
		}
		d:setupUI(false, true)
	end
	game:registerDialog(d)
	cosmeticSetTile(nil, nil, nil, false, true)
end

function _M:extraOptions()
	local options = OptionTree.new(game.extra_birth_option_defs, _t'Birth Options', 600, 550)
	options:initialize()
	game:registerDialog(options)
end

--------------------------------------------------
-- Statics
--------------------------------------------------

function _M:showCosmeticCustomizer(actor, title, on_end, force_sex, force_race, force_subrace)
	if not actor.descriptor or not actor.descriptor.sex or not actor.descriptor.race or not actor.descriptor.subrace then
		return nil, "no actor descriptor infos"
	end

	local clone_dummy = actor:cloneFull()
	local clone = actor:cloneFull()
	local birther = _M.new("", clone_dummy, {}, function() end, nil, nil, nil)
	birther.not_birthing = true

	birther:setDescriptor("sex", force_sex or actor.descriptor.sex)
	birther:setDescriptor("race", force_race or actor.descriptor.race)
	birther:setDescriptor("subrace", force_subrace or actor.descriptor.subrace)

	birther:customizeOptions(clone, function()
		self:yesnoPopup(_t"Confirm", ("Apply the selected cosmetics to %s?"):tformat(actor:getName()), function(ret) if ret then
			local oldactor = birther.actor
			birther.actor = actor
			birther:applyCosmeticActor(true)
			birther.actor = oldactor
			actor:removeAllMOs()
			actor:updateModdableTile()
			if on_end then on_end() end
		end end)
	end, title)

	return true
end
