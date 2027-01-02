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
require "mod.class.interface.TooltipsData"
local Dialog = require "engine.ui.Dialog"
local Birther = require "mod.dialogs.Birther"
local DamageType = require "engine.DamageType"
local Talents = require "engine.interface.ActorTalents"
local Tab = require "engine.ui.Tab"
local Button = require "engine.ui.Button"
local SurfaceZone = require "engine.ui.SurfaceZone"
local Separator = require "engine.ui.Separator"
local Stats = require "engine.interface.ActorStats"
local Textzone = require "engine.ui.Textzone"
local FontPackage = require "engine.FontPackage"
local EquipDoll = require "engine.ui.EquipDoll"
local TextzoneList = require "engine.ui.TextzoneList"
local ok_map, Map = pcall(require, "engine.Map")
if not ok_map then Map = nil end
local ok_mmi, MobileMonsterInfo = pcall(require, "mod.class.uiset.MobileMonsterInfo")
if not ok_mmi then
	MobileMonsterInfo = require "class.uiset.MobileMonsterInfo"
end

module(..., package.seeall, class.inherit(Dialog, mod.class.interface.TooltipsData))

-- This version already keeps "main"/"off" canonical (N208). Tell the bundled
-- chn-mod 0.3.24 superload not to reinstall its desktop-only tab callbacks.
if core and core.browser then _M.__chn_init = true end

local function mtr(en, zh)
	-- Untagged translations also include calendar months and hand slots.
	if zh and util and util.isZhHans and util.isZhHans() then return zh end
	return _t(en)
end

local function isSheetPartyMember(actor)
	local party = game and game.party
	if not party or type(party.hasMember) ~= "function" then return false end
	local ok, member = pcall(party.hasMember, party, actor)
	return ok and (member == true or type(member) == "table")
end

cs_player_dup = nil
local tabs_list = {general=true, attack=true, defence=true, talents=true, equipment=true}

local function fitMobileTabs(self)
	local tabs = {self.c_general, self.c_attack, self.c_defence, self.c_talents, self.c_equipment}
	self._mobile_tabs = tabs
	local width, height = 10, 0
	for _, tab in ipairs(tabs) do
		if tab.full_title then
			tab.title, tab.short_title = tab.full_title, nil
			tab:generate()
		else
			tab.full_title = tab.title
		end
		width, height = width + tab.w, math.max(height, tab.h)
	end
	if width > self.iw then
		local labels = {mtr("Gen", "常规"), mtr("Atk", "攻击"), mtr("Def", "防御"), mtr("Skills", "技能"), mtr("Gear", "装备")}
		for i, tab in ipairs(tabs) do
			tab.short_title, tab.title = labels[i], labels[i]
			tab:generate()
		end
	end
	return height
end

local function clampMobileTalentSortMode(v)
	if v == 1 or v == 2 or v == 3 then return v end
	return 1
end

local function mobileTalentSortLabel(mode)
	if mode == 2 then return mtr("Sort: Mode", "排序: 主/被动") end
	if mode == 3 then return mtr("Sort: Name", "排序: 名称") end
	return mtr("Sort: Type", "排序: 类别")
end

local function mobileSortButtonMinTextW(btn)
	local f = btn and btn.font
	if not f then return 80 end
	if f.setStyle then f:setStyle("bold") end
	local max_w = 0
	for m = 1, 3 do
		local lw = f:size(mobileTalentSortLabel(m)) or 0
		if lw > max_w then max_w = lw end
	end
	if f.setStyle then f:setStyle("normal") end
	return max_w
end

local function fmtTrimDecimal(v, decimals)
	if type(v) ~= "number" then return tostring(v or 0) end
	local s = ("%." .. tostring(decimals or 1) .. "f"):format(v)
	s = s:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
	if s == "-0" then s = "0" end
	return s
end

local function capWords(s)
	s = tostring(s or "")
	return s.bookCapitalize and s:bookCapitalize() or s
end

local function mobileTalentModeGroup(it)
	if it.mode == "activated" then
		if it.is_instant then return 1, mtr("Instant", "瞬发") end
		return 2, mtr("Activated", "主动")
	elseif it.mode == "sustained" then
		return 3, mtr("Sustained", "持续")
	else
		return 4, mtr("Passive", "被动")
	end
end

local function mobileTalentColor(it, trusted)
	if it.is_prodigy or (it.talent and it.talent.uber) then
		return "#GOLD#"
	elseif it.mode == "activated" then
		return "#00c91b#"
	elseif it.mode == "sustained" then
		return (trusted and it.is_active) and "#GOLD#" or "#C49600#"
	else
		return "#LIGHT_STEEL_BLUE#"
	end
end

local function mobileControls(self, tab_row_h)
	local tabs = self._mobile_tabs
	local tabs_w = 0
	for i = 1, #tabs do tabs_w = tabs_w + (tabs[i].w or 0) end
	local t_gap = (tabs_w + 26 <= self.iw) and 6 or 2
	local tx = 2
	local uis = {}
	for i = 1, #tabs do
		uis[#uis+1] = {left=tx, top=0, ui=tabs[i]}
		tx = tx + (tabs[i].w or 0) + t_gap
	end
	uis[#uis+1] = {left=0, top=tab_row_h, ui=self.vs}
	uis[#uis+1] = {left=0, top=self._mobile_body_top, ui=self.c_desc}
	local b_gap = self.iw < 480 and 4 or 8
	local show_lvl_mobile = self._mobile_show_level
	local sort_min_w = mobileSortButtonMinTextW(self.b_talents_sorting)
	if self._is_player_mobile then
		local bar_btns = { self.b_show_equipment }
		if show_lvl_mobile then bar_btns[#bar_btns + 1] = self.b_levelup end
		if self.b_mobile_dump then bar_btns[#bar_btns + 1] = self.b_mobile_dump end
		bar_btns[#bar_btns + 1] = self.b_talents_sorting
		bar_btns[#bar_btns + 1] = self.b_mobile_close
		local total_w = b_gap * math.max(0, #bar_btns - 1)
		for _, button in ipairs(bar_btns) do
			if button == self.b_talents_sorting then
				button.force_w = sort_min_w
				button:generate()
			elseif button.force_w then
				button.force_w = nil
				button:generate()
			end
			total_w = total_w + button.w
		end
		if total_w > self.iw and #bar_btns > 0 then
			b_gap = self.iw < 360 and 2 or math.min(b_gap, 4)
			local avail = math.max(#bar_btns * 18, self.iw - b_gap * math.max(0, #bar_btns - 1))
			local fixed = {}
			local rem_w, rem_cnt = avail, #bar_btns
			while rem_cnt > 0 do
				local share = math.floor(rem_w / rem_cnt)
				local changed = false
				for i, b in ipairs(bar_btns) do
					if not fixed[i] and (b.w or 0) <= share then
						fixed[i] = true
						rem_w = rem_w - (b.w or 0)
						rem_cnt = rem_cnt - 1
						changed = true
					end
				end
				if not changed then
					for i, b in ipairs(bar_btns) do
						if not fixed[i] then
							b.force_w = math.max(2, share - 16)
							if b.generate then b:generate() end
						end
					end
					break
				end
			end
		end
		local lx = 0
		uis[#uis+1] = {left=lx, bottom=0, ui=self.b_show_equipment}
		lx = lx + self.b_show_equipment.w + b_gap
		uis[#uis+1] = {left=lx, bottom=0, ui=self.b_levelup}
		if show_lvl_mobile then
			lx = lx + self.b_levelup.w + b_gap
		end
		if self.b_mobile_dump then
			uis[#uis+1] = {left=lx, bottom=0, ui=self.b_mobile_dump}
			lx = lx + self.b_mobile_dump.w + b_gap
		end
		uis[#uis+1] = {left=lx, bottom=0, ui=self.b_talents_sorting}
		uis[#uis+1] = {right=0, bottom=0, ui=self.b_mobile_close}
	else
		self.b_mobile_close.force_w = nil
		self.b_mobile_close:generate()
		self.b_talents_sorting.force_w = math.min(sort_min_w, math.max(8, self.iw - 16))
		self.b_talents_sorting:generate()
		local m_gap = self.iw < 360 and 2 or math.min(b_gap, 8)
		if (self.b_talents_sorting.w or 0) + m_gap + (self.b_mobile_close.w or 0) > self.iw then
			local avail = math.max(36, self.iw - m_gap)
			local close_w = self.b_mobile_close.w or 0
			local max_close = math.max(18, math.floor(avail * 0.45))
			if close_w > max_close then
				self.b_mobile_close.force_w = math.max(2, max_close - 16)
				self.b_mobile_close:generate()
				close_w = self.b_mobile_close.w or 0
			end
			local sort_avail = math.max(18, avail - close_w)
			self.b_talents_sorting.force_w = math.max(2, sort_avail - 16)
			self.b_talents_sorting:generate()
		end
		uis[#uis+1] = {left=0, bottom=0, ui=self.b_show_equipment}
		uis[#uis+1] = {left=0, bottom=0, ui=self.b_levelup}
		uis[#uis+1] = {left=0, bottom=0, ui=self.b_talents_sorting}
		uis[#uis+1] = {right=0, bottom=0, ui=self.b_mobile_close}
	end
	return uis
end

function _M:init(actor, start_tab, inspect_ctx)
	if actor.showCharacterSheet then actor = actor:showCharacterSheet() end

	self.actor = actor
	if start_tab == "defense" then start_tab = "defence" end
	start_tab = start_tab and tabs_list[start_tab] and start_tab or "general"

	self.font = core.display.newFont(FontPackage:getFont("mono_small", "mono"))
	self.font_w, self.font_h = self.font:size(' ')
	self.font_h = self.font:lineSkip()

	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.is_mobile = mobile
	if (not mobile or actor == game.player) and _M.cs_player_dup and _M.cs_player_dup.name ~= actor.name then _M.cs_player_dup = nil end
	self._mobile_tooltip_dialog = nil
	local actor_display_name = (type(self.actor.getName) == "function" and self.actor:getName()) or self.actor.name or "?"
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea()) or nil
		local dp0 = (util and util.dp) or function(v) return v end
		local pad_x = (safe and safe.w and safe.w > 0) and math.min(math.max(20, math.floor(dp0(28))), math.floor(safe.w * 0.08)) or 20
		local pad_y = (safe and safe.h and safe.h > 0) and math.min(math.max(12, math.floor(dp0(16))), math.floor(safe.h * 0.06)) or 12
		local dw = (safe and safe.w and safe.w > 0) and math.max(320, math.floor(safe.w - pad_x * 2)) or math.floor((game and game.w or 800) * 0.92)
		local dh = (safe and safe.h and safe.h > 0) and math.max(240, math.floor(safe.h - pad_y * 2)) or math.floor((game and game.h or 600) * 0.92)
		actor_display_name = MobileMonsterInfo.stripColorCodes(actor_display_name)
		Dialog.init(self, ("Character Sheet: %s"):tformat(actor_display_name), dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function()
				self:hideMobileTooltip()
				if self._is_player_mobile and game and game.player and game.player.clone then _M.cs_player_dup = game.player:clone() end
				game:unregisterDialog(self)
			end)
			self:resize(self.w, self.h, true, true)
		end
	else
		Dialog.init(self, ("Character Sheet: %s"):tformat(actor_display_name), util.bound(self.font_w*200, game.w*0.5, game.w*0.95), util.bound(self.font_h*36, game.h*.35, game.h*.85))
	end

	self.talent_sorting = config.settings.tome.charsheet_talent_sorting or 1

	self.c_general = Tab.new{title=mobile and mtr("General", "常规") or _t"[G]eneral", default=start_tab == "general", fct=function() end, on_change=function(s) if s then self:switchTo("general") end end}
	self.c_attack = Tab.new{title=mobile and mtr("Attack", "攻击") or _t"[A]ttack", default=start_tab == "attack", fct=function() end, on_change=function(s) if s then self:switchTo("attack") end end}
	self.c_defence = Tab.new{title=mobile and mtr("Defense", "防御") or _t"[D]efense", default=start_tab == "defence", fct=function() end, on_change=function(s) if s then self:switchTo("defence") end end}
	self.c_talents = Tab.new{title=mobile and mtr("Talents", "技能") or _t"[T]alents", default=start_tab == "talents", fct=function() end, on_change=function(s) if s then self:switchTo("talents") end end }

	-- Select equipment/switch sets (N208: keep self.equip_set canonical "main"/"off"; translate only for display)
	self.equip_set = self.actor.off_weapon_slots and "off" or "main"
	self.c_equipment = Tab.new{title=mobile and mtr("Equipment", "装备") or ("[E]quipment: %s set"):tformat(_t(self.equip_set)), default=start_tab == "equipment",
		fct=function()
		end,
		on_change=function(s)
			if not self.is_mobile and not self.actor.quickSwitchWeapons then return end
			if s then
				if not mobile and self.last_tab == "equipment" and self.actor.quickSwitchWeapons then
					local switch_set = self.equip_set == "off" and "main" or "off"
					if self:updateEquipDollRefs(switch_set) then
						self.equip_set = switch_set
						game.logPlayer(self.actor, "#RED#Displaying %s set for %s (equipment NOT switched)", _t(self.equip_set), self.actor:getName():capitalize())
					end
				end
				self:switchTo("equipment")
				self.c_equipment:generate() -- Force redraw
			end
		end
	}
	local generate = self.c_equipment.generate
	self.c_equipment.generate = function(tab)
		tab.title = mobile and (tab.short_title or mtr("Equipment", "装备")) or ("[E]quipment: %s set"):tformat(_t(self.equip_set))
		generate(tab)
	end
	if mobile then self.c_equipment:generate() end
	local dp_fn = (util and util.dp) or function(v) return v end
	local is_player_sheet = (game and game.getPlayer and self.actor == game:getPlayer()) or false
	local is_player_mobile = mobile and game and self.actor == game.player
	self._is_player_mobile = is_player_mobile
	self._mobile_inspect_tx = (mobile and type(inspect_ctx) == "table" and type(inspect_ctx.tx) == "number")
		and inspect_ctx.tx or (mobile and type(self.actor.x) == "number" and self.actor.x or nil)
	self._mobile_inspect_ty = (mobile and type(inspect_ctx) == "table" and type(inspect_ctx.ty) == "number")
		and inspect_ctx.ty or (mobile and type(self.actor.y) == "number" and self.actor.y or nil)
	self._mobile_inspect_origin_x = (mobile and type(self.actor.x) == "number") and self.actor.x or nil
	self._mobile_inspect_origin_y = (mobile and type(self.actor.y) == "number") and self.actor.y or nil
	self._mobile_inspect_actor_lost = false
	local m_btn_h = mobile and math.min(math.max(34, math.floor(dp_fn(36))), math.max(32, math.floor((self.ih or 240) * 0.16))) or nil
	local no_levelup = false
	if not mobile or is_player_mobile then
		if type(self.actor.attr) == "function" then
			local v = self.actor:attr("no_levelup_access")
			no_levelup = (v ~= nil and v ~= false and v ~= 0)
		else
			local v = self.actor.no_levelup_access
			no_levelup = (v ~= nil and v ~= false and v ~= 0)
		end
	end
	local has_unused_pts = (not mobile or is_player_mobile) and ((self.actor.unused_stats or 0) > 0
		or (self.actor.unused_talents or 0) > 0
		or (self.actor.unused_generics or 0) > 0
		or (self.actor.unused_talents_types or 0) > 0)
	self._mobile_talent_sort_mode = clampMobileTalentSortMode(config.settings.tome and config.settings.tome.mobile_charsheet_sort)
	local compact_bar = mobile and (self.iw < 480)
	local sort_btn_text = mobile and mobileTalentSortLabel(self._mobile_talent_sort_mode) or ("Sort: %s"):tformat(({_t"Groups", _t"Name", _t"Type"})[self.talent_sorting])
	local sort_btn_w = mobile and nil or 100
	self.b_talents_sorting = Button.new{text=sort_btn_text, hide=true, width=sort_btn_w, height=m_btn_h, fct=function()
		if self.is_mobile then
			if not self:isMobileInspectedActorValid() then self:invalidateLostMobileActor() return end
			local next_mode = clampMobileTalentSortMode(self._mobile_talent_sort_mode) + 1
			if next_mode > 3 then next_mode = 1 end
			self._mobile_talent_sort_mode = next_mode
			if config and config.settings then
				config.settings.tome = config.settings.tome or {}
				config.settings.tome.mobile_charsheet_sort = next_mode
			end
			if game and game.saveSettings then
				game:saveSettings("tome.mobile_charsheet_sort", ("tome.mobile_charsheet_sort = %d\n"):format(next_mode))
			end
			self.b_talents_sorting.text = mobileTalentSortLabel(next_mode)
			self.b_talents_sorting:generate()
			self:switchTo("talents")
			return
		end
		self.talent_sorting = self.talent_sorting + 1
		if self.talent_sorting > 3 then self.talent_sorting = 1 end

		--Save to config
		config.settings.tome.charsheet_talent_sorting = self.talent_sorting
		game:saveSettings("tome.charsheet_talent_sorting", ("tome.charsheet_talent_sorting = %d\n"):format(self.talent_sorting))

		self.b_talents_sorting.text = ("Sort:  %s"):tformat(({_t"Groups", _t"Name", _t"Type"})[self.talent_sorting])
		self.b_talents_sorting:generate()
		self:switchTo("talents") -- Force a redraw
	end}
	self.b_show_equipment = Button.new{text=mobile and mtr("Inventory", "物品栏") or _t"Manage [I]nventory", height=m_btn_h, fct=function()
		self:showInventory()
		return
	end}
	local lvl_lbl
	if mobile then
		lvl_lbl = has_unused_pts and mtr("Levelup", "升级") or (compact_bar and mtr("Talents", "技能") or mtr("Skill Tree", "技能树"))
	else
		lvl_lbl = _t"[L]evelup"
	end
	self.b_levelup = Button.new{text=lvl_lbl, height=m_btn_h, fct=function()
		game.key:triggerVirtual("LEVELUP")
		return
	end}
	if mobile then
		if is_player_mobile then
			self.b_mobile_dump = Button.new{text=mtr("Dump", "导出"), height=m_btn_h, fct=function()
				self:dump()
			end}
		end
		self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), height=m_btn_h, fct=function()
			if self.key and self.key.triggerVirtual then
				self.key:triggerVirtual("EXIT")
			else
				self:hideMobileTooltip()
				if game and game.unregisterDialog then game:unregisterDialog(self) end
			end
		end}
	end

	local tw, th = self.font_bold:size(self.title)

	self.vs = Separator.new{dir="vertical", size=self.iw}

	self.c_tut = Textzone.new{width=mobile and math.floor(self.iw * 0.44) or (self.iw * 0.6), auto_height=true, no_color_bleed=true, font = self.font, text=mobile and mtr("Tap any stat for details. Drag to scroll.\nValues #00FF00#( )#LAST# show changes since last check.", "点击任意属性查看详情，拖动可滚动。\n#00FF00#( )#LAST# 内数值为距上次查看的变化。") or _t[[
Values #00FF00#in brackets ( )#LAST# show changes made from last character sheet checking.
Keyboard: #00FF00#'u'#LAST# to save character dump. #00FF00#TAB key#LAST# to switch between tabs.
Mouse: Hover over stat for info
]]}
	local now = os.time()
	local elapsed = (game.total_playtime or 0) + (now - (game.last_update or game.real_starttime))
	if not mobile then game.total_playtime, game.last_update = elapsed, now end

	local playtime = ""
	local days = math.floor(elapsed/86400)
	local hours = math.floor(elapsed/3600) % 24
	local minutes = math.floor(elapsed/60) % 60
	local seconds = elapsed % 60

	if days > 0 then
		playtime = ("%i %s %i %s %i %s %s %s"):tformat(days, days > 1 and _t"days" or _t"day", hours, hours > 1 and _t"hours" or _t"hour", minutes, minutes > 1 and _t"minutes" or _t"minute", seconds, seconds > 1 and _t"seconds" or _t"second")
	elseif hours > 0 then
		playtime = ("%i %s %i %s %s %s"):tformat(hours, hours > 1 and _t"hours" or _t"hour", minutes, minutes > 1 and _t"minutes" or _t"minute", seconds, seconds > 1 and _t"seconds" or _t"second")
	elseif minutes > 0 then
		playtime = ("%i %s %s %s"):tformat(minutes, minutes > 1 and _t"minutes" or _t"minute", seconds, seconds > 1 and _t"seconds" or _t"second")
	else
		playtime = ("%s %s"):tformat(seconds, seconds > 1 and _t"seconds" or _t"second")
	end

	local all_kills_kind = (not mobile or is_player_mobile) and self.actor.all_kills_kind or {}
	local playtimetext = ([[#GOLD#Days adventuring / current month:#LAST# %d / %s
#GOLD#Time playing:#LAST# %s
#GOLD#Creatures killed:           #ANTIQUE_WHITE#%d
#GOLD#Elites/Rares/Bosses killed: #YELLOW#%d/#SALMON#%d/#ORANGE#%d
]]):tformat(
		game.turn / game.calendar.DAY,
		game.calendar:getMonthName(game.calendar:getDayOfYear(game.turn)),
		playtime,
		all_kills_kind.creature or 0,
		all_kills_kind.elite or 0,
		all_kills_kind.rare or 0,
		all_kills_kind.boss or 0
	)

	self.c_playtime = Textzone.new{width=mobile and math.max(120, math.floor(self.iw * 0.52 - 70)) or (self.iw * 0.4), auto_height=true, no_color_bleed=true, font = self.font, text=playtimetext}
	self._mobile_playtime_text = playtimetext
	if mobile and core.browser and util.isZhHans and util.isZhHans() then
		-- Keep the counters together even when a long run has four-digit totals.
		self._mobile_playtime_text = ("#GOLD#冒险日/月#LAST# %d/%s\n#GOLD#游戏时间#LAST# %s\n#GOLD#总击杀#ANTIQUE_WHITE# %d\n#GOLD#精英 / 稀有 / 首领#LAST#\n#YELLOW#%d #LAST#/ #SALMON#%d #LAST#/ #ORANGE#%d#LAST#"):format(
			game.turn / game.calendar.DAY, game.calendar:getMonthName(game.calendar:getDayOfYear(game.turn)), playtime,
			all_kills_kind.creature or 0, all_kills_kind.elite or 0, all_kills_kind.rare or 0, all_kills_kind.boss or 0)
	end

	local header_h = mobile and 0 or self.c_tut.h
	if mobile then fitMobileTabs(self) end
	local tab_row_h = math.max(self.c_general.h, self.c_attack.h, self.c_defence.h, self.c_talents.h, self.c_equipment.h)
	local body_top = header_h + tab_row_h + self.vs.h + (mobile and 2 or 5)
	local actual_m_btn_h = m_btn_h or 0
	if mobile then
		local footer_btns = is_player_mobile
			and { self.b_show_equipment, self.b_levelup, self.b_mobile_dump, self.b_talents_sorting, self.b_mobile_close }
			or { self.b_talents_sorting, self.b_mobile_close }
		for _, fb in ipairs(footer_btns) do
			if fb and (fb.h or 0) > actual_m_btn_h then actual_m_btn_h = fb.h end
		end
	end
	local footer_h = mobile and (actual_m_btn_h + 4) or 0
	local desc_h = math.max(mobile and 36 or 80, self.ih - body_top - footer_h)
	self._mobile_header_h = header_h
	self._mobile_footer_h = footer_h
	self._mobile_body_top = body_top
	self._mobile_desc_h = desc_h

	if mobile then
		if self:isMobileInspectedActorValid() then
			self._mobile_model = MobileMonsterInfo.buildModel(self.actor, { sheet = true, viewer = game and game.player, equip_set = self.equip_set })
		else
			self._mobile_model = nil
			self._mobile_inspect_actor_lost = true
		end
		local content_w = self.iw
		local content_h = math.max(desc_h, math.floor(self.font_h * 40))
		self.c_desc = SurfaceZone.new{width=self.iw, height=desc_h, content_w=content_w, content_h=content_h, alpha=0}
		self.c_desc._owner_dialog = self
	else
		self.c_desc = SurfaceZone.new{width=self.iw, height=self.ih - self.c_general.h - self.vs.h - self.c_tut.h,alpha=0}
	end

	-- The desktop doll reads live inventory during construction.
	self.equip_frame = {}
	if not mobile then
		self.equip_frame = { -- display equipment
			dialog = self,
			c_doll = EquipDoll.new{equipdoll = self.actor.equipdoll or "default", actor=self.actor, title=false,
				subobject=self.actor:attr("can_tinker") and "getTinker" or nil,
				subobject_restrict_slots=self.actor.tinker_restrict_slots,
				drag_enable=false, filter=nil,
				scale = math.min(self.ih/660, self.iw/1700), --scale doll to fit dialog
				fct=function(item) end,
				on_select=function(ui, inven, item, o)
--game.log("c_doll select called with item %s (ui:%s, inven:%s, item:%s)", o and o.name, tostring(ui), inven, item)
					if o and inven and item and ui and ui.x and ui.y then
--game.log("#GREY#c_doll select(local):ui = (%s,%s) to (%s,%s)", ui.x, ui.y, ui.x+ui.ui.w, ui.y+ui.ui.h)
						self.equip_frame.c_obj_desc:switchItem({item=item, object=o, ui=ui, inven=inven}, o:getDesc({do_color=true}, nil, true, self.actor))
					end
				end,
			},
			vsep = Separator.new{dir="horizontal", size = (self.ih - self.c_tut.h - self.c_general.h - 20)}
		}
		self.equip_frame.c_doll.dialog = self
		self.equip_frame.c_obj_desc = TextzoneList.new{focus_check=true, scrollbar=true, pingpong = 20, width = (self.iw - self.equip_frame.c_doll.w - self.equip_frame.vsep.w - 50), height = (self.ih - self.c_tut.h), no_color_bleed=true,
			dest_area = { h = (self.ih - self.c_tut.h - self.vs.h)},
			can_focus = true,
			on_focus = function(self, v)
			end,
			font = self.font,
			}
	end

	if mobile then
		self._mobile_show_level = is_player_sheet and not no_levelup
		self:loadUI(mobileControls(self, tab_row_h))
	else
		self:loadUI{
			{left=0, top=0, ui=self.c_tut},
			{left=self.iw * 0.5, top=0, ui=self.c_playtime},
			{left=15, top=self.c_tut.h, ui=self.c_general},
--			{right=130, top=50, ui=self.b_show_equipment}, -- misaligned mouse zone?
			{right=200, top=self.c_tut.h, ui=self.b_show_equipment},
			{right=self.b_show_equipment, top=self.c_tut.h, ui=self.b_levelup},
			{left=15+self.c_general.w, top=self.c_tut.h, ui=self.c_attack},
			{left=15+self.c_general.w+self.c_attack.w, top=self.c_tut.h, ui=self.c_defence},
			{left=15+self.c_general.w+self.c_attack.w+self.c_defence.w, top=self.c_tut.h, ui=self.c_talents},
			{left=15+self.c_general.w+self.c_attack.w+self.c_defence.w+self.c_talents.w, top=self.c_tut.h, ui=self.c_equipment},
			{left=0, top=self.c_tut.h + self.c_general.h, ui=self.vs},
			{right=0, bottom=0, ui=self.b_talents_sorting},
			{left=0, top=self.c_tut.h + self.c_general.h + 5 + self.vs.h, ui=self.c_desc},
		}
	end
--	self:setFocus(self.c_general)
	self:setupUI()

	if mobile then
		self:toggleDisplay(self.b_talents_sorting, false)
		if is_player_mobile then
			self:toggleDisplay(self.b_levelup, is_player_sheet and not no_levelup)
		else
			-- Monster inspection: keep Close visible on all tabs (Talents Sort toggles on Talents tab)
			self:toggleDisplay(self.b_show_equipment, false)
			self:toggleDisplay(self.b_levelup, false)
			if self.b_mobile_dump then self:toggleDisplay(self.b_mobile_dump, false) end
			self:toggleDisplay(self.b_mobile_close, true)
		end
	else
		self:toggleDisplay(self.b_levelup, is_player_sheet and has_unused_pts)
	end

	self:switchTo(start_tab)

	self:updateKeys()
end

--- immunity types to be displayed
_M.immune_types = table.clone(mod.class.Actor.StatusTypes)
table.merge(_M.immune_types, {negative_status_effect = "negative_status_effect_immune",
	mental_negative_status_effect = "mental_negative_status_effect_immune",
	physical_negative_status_effect = "physical_negative_status_effect_immune",
	spell_negative_status_effect = "spell_negative_status_effect_immune",
	worldport = table.NIL_MERGE,
	planechange = table.NIL_MERGE})

--- specific labels to use for certain immunity types
_M.immune_labels = {poison = _t"Poison",
	disease = _t"Disease", cut = _t"Bleed", confusion= _t"Confusion",
	blind = _t"Blindness", silence = _t"Silence", disarm = _t"Disarm",
	pin = _t"Pinning", stun = _t"Stun/Freeze", sleep = _t"Sleep",
	fear = _t"Fear", knockback = _t"Knockback", stone = _t"Stoning",
	instakill = _t"Instant death", teleport = _t"Teleportation",
	negative_status_effect 			= _t"#GOLD#All Status     ",
	mental_negative_status_effect 	= _t"#ORANGE#Mental Status  ",
	physical_negative_status_effect = _t"#ORANGE#Physical Status",
	spell_negative_status_effect 	= _t"#ORANGE#Magical Status ",
}

--- specific tooltips to use for certain immunity types
_M.immune_tooltips = {instakill_immune = "TOOLTIP_INSTAKILL_IMMUNE", stun_immune="TOOLTIP_STUN_IMMUNE", negative_status_effect_immune = "TOOLTIP_NEGATIVE_STATUS_IMMUNE", mental_negative_status_effect_immune = "TOOLTIP_NEGATIVE_MENTAL_STATUS_IMMUNE",
	physical_negative_status_effect_immune = "TOOLTIP_NEGATIVE_PHYSICAL_STATUS_IMMUNE",
	spell_negative_status_effect_immune = "TOOLTIP_NEGATIVE_SPELL_STATUS_IMMUNE",
	anomaly_immune = "TOOLTIP_ANOMALY_IMMUNE",
}

-- assign implied immunity attributes for functional immunity types and update labels
for typ, atr in pairs(_M.immune_types) do
	if type(atr) ~= "string" then _M.immune_types[typ] = typ.."_immune" end
	_M.immune_labels[typ] = ("%-15s"):format(_M.immune_labels[typ] or typ:bookCapitalize())
end

-- sets the order to display the immunity types
--local orderf = function(tb1, tb2) return tb1[2] < tb2[2] end
--_M.immune_order = table.orderedPairs2(_M.immune_types, orderf)
_M.immune_order = table.keys(_M.immune_types)
table.sort(_M.immune_order, function(a, b)
		return (_M.immune_labels[a] or "_") < (_M.immune_labels[b] or "_")
	end)
	
local function isCallableObj(v)
	local tv = type(v)
	if tv == "function" then return true end
	if tv == "table" or tv == "userdata" then
		local mt = getmetatable(v)
		return type(mt) == "table" and type(mt.__call) == "function"
	end
	return false
end

function _M:isMobileInspectedActorValid()
	if not self.is_mobile then return true end
	if self._mobile_inspect_actor_lost then return false end
	if self._is_player_mobile then return self.actor == game.player end
	if self.actor == game.player then return false end
	if self._mobile_party_access and not isSheetPartyMember(self.actor) then return false end
	if type(self.actor) ~= "table" or self.actor.dead then return false end
	-- R1-M2: Strictly require live map, live viewer, numeric coords, inspected tile occupancy, seens, and zero-RNG visibility.
	local live_map = game and game.level and game.level.map
	if not live_map or not isCallableObj(live_map) then return false end
	if not isCallableObj(live_map.seens) then return false end
	local viewer = game and game.player
	if type(viewer) ~= "table" or not isCallableObj(viewer.canSee) then return false end
	local ax, ay = self.actor.x, self.actor.y
	if type(ax) ~= "number" or type(ay) ~= "number" then return false end
	if self._mobile_inspect_origin_x ~= nil and self._mobile_inspect_origin_y ~= nil then
		if ax ~= self._mobile_inspect_origin_x or ay ~= self._mobile_inspect_origin_y then
			return false
		end
	end
	local tx = self._mobile_inspect_tx or ax
	local ty = self._mobile_inspect_ty or ay
	if not live_map.seens(ax, ay) or not live_map.seens(tx, ty) then return false end
	if not (Map and Map.ACTOR) then return false end
	if live_map(ax, ay, Map.ACTOR) ~= self.actor or live_map(tx, ty, Map.ACTOR) ~= self.actor then
		return false
	end
	if not MobileMonsterInfo.canSeeActorZeroRng(viewer, self.actor) then return false end
	return true
end

function _M:invalidateLostMobileActor()
	self:hideMobileTooltip()
	self._mobile_inspect_actor_lost = true
	self._mobile_model = nil
	local message = mtr("Target no longer visible.", "目标已不可见。")
	local fallback_title = mtr("Character Sheet", "角色面板")
	self.title = fallback_title
	if self.updateTitle then self:updateTitle(fallback_title) end
	if self.c_desc then
		self.c_desc.scroll_y = 0
		if self.c_desc.mouse then self.c_desc.mouse:reset() end
		if self.c_desc.s then
			self.c_desc.s:erase(0, 0, 0, 0)
			if self.c_desc.s.drawColorStringBlended and self.font then
				self.c_desc.s:drawColorStringBlended(self.font, "#GREY#" .. message .. "#LAST#", 8, 8, 255, 255, 255, true)
			end
			if self.c_desc.update then self.c_desc:update() end
		end
	end
	self.mobile_talent_rows = nil
	if self.b_talents_sorting then
		self.b_talents_sorting.hide = true
		self:toggleDisplay(self.b_talents_sorting, false)
	end
	self:hideMobileSubFrames()
	if self.mobile_equip_frame then
		self.mobile_equip_frame.desc.text = ""
		self.mobile_equip_frame.desc:generate()
	end
end

function _M:innerDisplay(x, y, nb_keyframes)
	if self.is_mobile then
		if not self:isMobileInspectedActorValid() then
			if not self._mobile_inspect_actor_lost then
				self:invalidateLostMobileActor()
			end
		end
		return
	end
	self.actor:toScreen(nil, x + self.iw - 128, y + 6, 128, 128)
end

function _M:hideMobileTooltip()
	local d = self._mobile_tooltip_dialog
	if d then
		self._mobile_tooltip_dialog = nil
		if game and game.unregisterDialog then game:unregisterDialog(d) end
	end
end

function _M:showMobileTooltip(text, detail_title)
	if not self:isMobileInspectedActorValid() then return self:invalidateLostMobileActor() end
	if not text then return end
	local str = MobileMonsterInfo.sanitizeMarkup(text)
	if not str or str == "" then return end
	self:hideMobileTooltip()
	local safe = util and ((util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())) or nil
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local dp_fn = (util and util.dp) or function(v) return v end
	local dw = math.min(math.floor(sw - 32), math.max(280, math.floor(dp_fn(340))))
	local dh = math.min(math.floor(sh * 0.62), math.max(160, math.floor(dp_fn(220))))
	local web_detail = detail_title and util.isBrowser()
	local title, font = mtr("Details", "详情")
	if web_detail then
		title = MobileMonsterInfo.stripColorCodes(detail_title)
		local face, size = FontPackage:getFont("default")
		font = {face, math.ceil(size * 1.1)}
		dw = Dialog.webDetailWidth(sw)
		dh = math.floor(math.min(sh * 0.86, dp_fn(560)))
	end
	local d = Dialog.new(title, dw, dh)
	d.__showup = false
	d.key:addBind("EXIT", function() self:hideMobileTooltip() end)
	if d.resize then d:resize(d.w, d.h, true, true) end
	local height = math.max(60, (d.ih or (dh - 48)) - 12)
	local tz = Textzone.new{
		width = math.max(120, (d.iw or (dw - 10)) - 12),
		height = height,
		auto_height = web_detail,
		max_height = web_detail and height or nil,
		font = font,
		scrollbar = true,
		text = str,
		no_color_bleed = true,
		can_focus = true,
	}
	-- Fit a short spill on one line without changing the font or scrollbar gutter.
	if tz.max == 2 and not str:find("[#\r\n\t]") and d.w < sw - 32 then
		local lines = tz.list
		local width = math.max(tz.font:size(str) or 0, (lines[1].realw or 0) + (lines[2].realw or 0))
		local extra = width - (tz.w - tz.scrollbar.w)
		if extra > 0 and extra <= tz.font_h and d.w + extra <= d:getMobileOutsideCloseSize(sw - 32) then
			d:resize(d.w + extra, d.h, true)
			tz.w = d.iw - 12
			tz:generate()
		end
	end
	local pad = 6
	if web_detail then
		-- Give one-line effects some breathing room without losing a row in long text.
		pad = tz.max == 1 and math.min(math.floor((d.ih - tz.h) / 2), math.ceil(tz.font_h / 2)) or 6
		d:resize(d.w, d.h - d.ih + tz.h + 2 * pad, true)
	end
	d:loadUI{{left = 6, top = pad, ui = tz}}
	d:setupUI(false, false)
	if d.mouse and d.mouse.getZone then
		local bg = d.mouse:getZone("dialog_bg")
		if bg then
			bg.fct = function(button, x, y, xrel, yrel, bx, by, event)
				if (button == "left" or button == "right") and event == "button" then
					self:hideMobileTooltip()
				end
				return true
			end
		end
	end
	d._tooltip_text = str
	self._mobile_tooltip_dialog = d
	if game and game.registerDialog then game:registerDialog(d) end
end

function _M:hideMobileSubFrames()
	if self.mobile_equip_frame then
		self:toggleDisplay(self.mobile_equip_frame.doll, false)
		self:toggleDisplay(self.mobile_equip_frame.desc, false)
	end
	if self.c_desc then
		self:toggleDisplay(self.c_desc, true)
	end
end

local function updateMobileTextzone(tz, text)
	tz.text = MobileMonsterInfo.sanitizeMarkup(text or "")
	tz.scroll_inertia = 0
	tz:generate()
end

-- The tactical summary deliberately omits basic, hidden and pool talents.
-- Supplement it only on trusted sheets.
local function appendSheetTalents(items, actor, viewer)
	if actor ~= viewer and not isSheetPartyMember(actor) then return end
	local can_cd = MobileMonsterInfo.canViewCooldowns(actor, viewer, true)
	local raw_actor = actor
	actor = MobileMonsterInfo.sheetActorView(actor, can_cd)
	local seen = {}
	for _, item in ipairs(items) do seen[item.id] = true end
	for id, t in pairs(actor.talents_def or {}) do
		if not seen[id] and t.hide ~= "always" and actor:knowTalent(id) then
			local category = t.type and t.type[1] or ""
			local group = actor.getTalentTypeFrom and actor:getTalentTypeFrom(category)
			local cd = can_cd and actor.isTalentCoolingDown and actor:isTalentCoolingDown(t)
			local raw_lvl = actor:getTalentLevelRaw(t)
			local eff_lvl = raw_lvl
			if type(actor.getTalentLevel) == "function" then
				local ok, v = pcall(actor.getTalentLevel, actor, t)
				if not ok or type(v) ~= "number" then ok, v = pcall(actor.getTalentLevel, actor, id) end
				if ok and type(v) == "number" then eff_lvl = v end
			end
			local is_instant = false
			if t.mode == "activated" then
				local no_e = t.no_energy
				if type(no_e) == "function" then
					local tc = {}
					for k, v in pairs(t) do tc[k] = v end
					local ok, res = pcall(no_e, MobileMonsterInfo.sheetActorView(raw_actor), tc)
					no_e = ok and res or false
				end
				is_instant = (no_e == true)
			end
			local is_prodigy = (t.uber == true) or (t.is_prodigy == true) or (category:find("^uber/") ~= nil)
			local is_inscription = (category:find("^inscriptions/") ~= nil) or (t.is_inscription == true)
			items[#items + 1] = {
				id = id, talent = t, name = MobileMonsterInfo.stripColorCodes(t.name or id),
				raw_level = raw_lvl, level = eff_lvl, mode = t.mode or "passive",
				is_instant = is_instant, is_prodigy = is_prodigy, is_inscription = is_inscription,
				group_label = group and (category:gsub("/.*", "") .. "/" .. group.name) or category,
				is_active = actor.isTalentActive and actor:isTalentActive(id),
				cd = type(cd) == "number" and cd or nil,
			}
		end
	end
end

local function resolveEffectiveLevel(view, it, mastery_num, no_mastery)
	local raw = type(it.raw_level) == "number" and it.raw_level or 0
	if type(view.getTalentLevel) == "function" then
		local ok, v
		if it.talent then ok, v = pcall(view.getTalentLevel, view, it.talent) end
		if (not ok or type(v) ~= "number") and it.id then
			ok, v = pcall(view.getTalentLevel, view, it.id)
		end
		if ok and type(v) == "number" then return v end
	end
	if type(it.level) == "number" and math.abs(it.level - raw) > 1e-6 then
		return it.level
	end
	if not no_mastery and type(mastery_num) == "number" then
		return raw * mastery_num
	end
	return type(it.level) == "number" and it.level or raw
end

function _M:mobileTalentRows(items, trusted)
	local view = MobileMonsterInfo.sheetActorView(self.actor)
	local mode = clampMobileTalentSortMode(self._mobile_talent_sort_mode)
	for _, it in ipairs(items) do
		local ttype = (it.talent and type(it.talent.type) == "table" and type(it.talent.type[1]) == "string" and it.talent.type[1]) or ""
		local is_inscr = (ttype:match("^inscriptions/") ~= nil) or it.is_inscription == true
		local is_prodigy = (ttype:match("^uber/") ~= nil) or it.is_prodigy == true or (it.talent and it.talent.uber == true)
		local is_item_t = (ttype:match("/objects$") ~= nil)
		local is_race = (ttype:match("^race/") ~= nil)
		local no_mastery = is_inscr or is_prodigy or is_item_t
		local mastery_num
		it.mastery = nil
		if not no_mastery and ttype ~= "" and type(view.getTalentTypeMastery) == "function" then
			local ok, m = pcall(view.getTalentTypeMastery, view, ttype)
			if ok and type(m) == "number" then
				mastery_num = m
				it.mastery = ("×%.2f"):format(m)
			end
		end
		local cat_rank, cat_label, cat_heading
		if is_inscr then
			cat_rank = 2
			cat_label = mtr("Inscriptions", "纹身和符文")
			cat_heading = cat_label
		elseif is_prodigy then
			cat_rank = 3
			cat_label = mtr("Prodigies", "觉醒")
			cat_heading = cat_label
		elseif is_item_t then
			cat_rank = 4
			cat_label = mtr("Item Talents", "物品技能")
			cat_heading = cat_label
		else
			cat_rank = is_race and 1 or 5
			local cat, sub = tostring(it.group_label or ""):match("^([^/]+)/(.+)$")
			if cat then
				cat_label = capWords(_t(cat, "talent category")) .. "/" .. capWords(sub)
			else
				cat_label = capWords(it.group_label or mtr("Other", "其他"))
			end
			cat_heading = mastery_num and ("%s (%.2f)"):format(cat_label, mastery_num) or cat_label
		end
		it.group_label = cat_label
		it._cat_rank = cat_rank
		it._cat_heading = cat_heading
		local m_rank, m_heading = mobileTalentModeGroup(it)
		it._mode_rank = m_rank
		it._mode_heading = m_heading
		it.eff_level = resolveEffectiveLevel(view, it, mastery_num, no_mastery)
		it.eff_level_text = fmtTrimDecimal(it.eff_level, 1)
		it.display_color = mobileTalentColor(it, trusted)
		it.cd_text = trusted and it.cd and it.cd > 0 and mtr("%dt", "%d回"):format(it.cd) or nil
	end
	table.sort(items, function(a, b)
		if mode == 1 then
			if a._cat_rank ~= b._cat_rank then return a._cat_rank < b._cat_rank end
			if a._cat_heading ~= b._cat_heading then return a._cat_heading < b._cat_heading end
		elseif mode == 2 then
			if a._mode_rank ~= b._mode_rank then return a._mode_rank < b._mode_rank end
		end
		if a.name ~= b.name then return a.name < b.name end
		return tostring(a.id) < tostring(b.id)
	end)
	local rows, last = {}
	for _, it in ipairs(items) do
		if mode == 1 and it._cat_heading ~= last then
			last = it._cat_heading
			rows[#rows+1] = {heading=true, text=MobileMonsterInfo.sanitizeMarkup("#KHAKI#" .. MobileMonsterInfo.stripColorCodes(last):gsub("#", "＃") .. "#LAST#")}
		elseif mode == 2 and it._mode_heading ~= last then
			last = it._mode_heading
			rows[#rows+1] = {heading=true, text=MobileMonsterInfo.sanitizeMarkup("#KHAKI#" .. MobileMonsterInfo.stripColorCodes(last):gsub("#", "＃") .. "#LAST#")}
		end
		local status = trusted and it.is_active and mtr("On", "开启") or it.cd_text
		local safe_name = MobileMonsterInfo.stripColorCodes(it.name):gsub("#", "＃")
		local row = {item=it, text=MobileMonsterInfo.sanitizeMarkup((it.display_color or "#WHITE#") .. safe_name ..
			"#LAST# " .. it.eff_level_text .. (status and " [" .. status .. "]" or ""))}
		row.action = function() self:updateMobileTalentDesc(row) end
		rows[#rows+1] = row
	end
	if #rows == 0 then rows[1] = {text=mtr("No visible talents", "无可见技能")} end
	self.mobile_talent_rows = rows
	return rows
end

function _M:updateMobileTalentDesc(row)
	if not self:isMobileInspectedActorValid() then
		self:invalidateLostMobileActor()
		return
	end
	local trusted = self._is_player_mobile or isSheetPartyMember(self.actor)
	local it = row.item
	local lvl_str = it.eff_level_text or fmtTrimDecimal(it.eff_level or it.raw_level or 0, 1)
	local header = ("%s#{bold}#%s#{normal}##LAST#  #GREY#Lv.%s#LAST#"):format(it.display_color or it.tier_color or "#GOLD#", it.name, lvl_str)
	local meta = {}
	if it.group_label and it.group_label ~= "" then meta[#meta + 1] = it.group_label end
	if it.mastery then meta[#meta + 1] = it.mastery end
	if trusted and it.is_active then meta[#meta + 1] = "#ORANGE#" .. mtr("Active Sustain", "持续激活") .. "#LAST#" end
	if trusted and it.cd_text then meta[#meta + 1] = "#AQUAMARINE#" .. it.cd_text .. "#LAST#" end
	local body = MobileMonsterInfo.sheetTalentDetails(self.actor, it, trusted)
	local full = header
	if #meta > 0 then full = full .. "\n" .. table.concat(meta, " · ") end
	self:showMobileTooltip(full .. "\n\n" .. body, mtr("Details", "详情"))
end

-- EquipDoll reserves 2.6 slot widths beyond its last anchor. Include
-- the silhouette and leave room for ScaleFrame rounding each component up.
local function mobileDollScale(layout, w, h)
	local x = (layout.doll_x or 0) + (layout.doll_w or math.ceil(layout.w * 2.6))
	local y = (layout.doll_y or 0) + (layout.doll_h or math.ceil(layout.h * 2.6))
	for _, slots in pairs(layout.list) do
		for _, spot in ipairs(slots) do
			x, y = math.max(x, spot.x), math.max(y, spot.y)
		end
	end
	return math.min((w-5)/(x + layout.w*2.6), (h-5)/(y + layout.h*2.6))
end

-- The inventory dialog can change equipment while this sheet stays open.
-- Keep the inventory tables already referenced by mounted EquipDollFrames.
local function refreshDollSlots(actor, layout, inventories)
	local slots = MobileMonsterInfo.extractEquipment(actor, actor.off_weapon_slots and "off" or "main", true)
	for _, copy in pairs(inventories) do
		for index in pairs(copy.details) do copy[index] = nil end
		copy.details = {}
	end
	for name in pairs(layout.list) do
		local id = actor["INVEN_" .. name]
		local inv = actor.inven and actor.inven[id]
		if inv then
			local copy = inventories[name] or {details={}}
			local defs = actor.inven_def or {}
			copy.name = defs[inv.name] and inv.name or defs[name] and name or id
			copy.max = defs[copy.name] and (inv.max or #layout.list[name]) or 0
			inventories[name] = copy
			for i, slot in ipairs(slots) do
				if slot.slot_id == id and not slot.is_tinker then
					local index = slot.item_idx or 1
					-- The compact frame probes getTinker during display.
					-- Restrict it to the attachment already authorized by extraction.
					local attachment = slots[i+1]
					if not (attachment and attachment.is_tinker) then attachment = nil end
					if slot.object then
						copy[index] = setmetatable({getTinker=function() return attachment and attachment.object end}, {__index=slot.object})
					end
					copy.details[index] = {slot, attachment}
				end
			end
		end
	end
end

local function stackedDoll(sheet)
	local dp = util.dp or function(v) return v end
	local safe = util.getHudSafeArea and util.getHudSafeArea() or util.getSafeArea and util.getSafeArea()
	return math.min(safe and safe.w or sheet.iw, sheet.iw + dp(56)) < dp(480)
end

local function discardStaleDoll(sheet)
	local frame = sheet.mobile_equip_frame
	if not frame or (frame.width == sheet.iw and frame.height == sheet._mobile_desc_h
		and frame.stacked == stackedDoll(sheet) and frame.font == sheet.font and frame.line == sheet.font:lineSkip()) then return end
	-- These two controls are appended last. Drop both registrations and
	-- release focus before mounting replacements with new mouse offsets.
	for i = #sheet.uis, 1, -1 do
		local ui = sheet.uis[i].ui
		if ui == frame.doll or ui == frame.desc then
			sheet:toggleDisplay(ui, false)
			sheet.ui_by_ui[ui] = nil
			table.remove(sheet.uis, i)
		end
	end
	sheet.mobile_equip_frame = nil
end

-- Dialog:reclampToSafeArea also calls resize, with generation deferred.
function _M:resize(w, h, nogen, reclamp)
	if not Dialog.resize then return end
	local iw, ih = self.iw, self.ih
	Dialog.resize(self, w, h, nogen, reclamp)
	if not self.is_mobile or not self.last_tab then return end
	local old = self.mobile_equip_frame
	if iw ~= self.iw or ih ~= self.ih then
		local tab_h = fitMobileTabs(self)
		self.vs.size = self.iw
		self.vs:generate()
		self._mobile_body_top = tab_h + self.vs.h + 2
		for _, entry in ipairs(mobileControls(self, tab_h)) do
			local mounted = self.ui_by_ui[entry.ui]
			mounted.left, mounted.right, mounted.top, mounted.bottom = entry.left, entry.right, entry.top, entry.bottom
		end
	end
	self._mobile_desc_h = math.max(1, self.ih - self._mobile_body_top - self._mobile_footer_h)
	discardStaleDoll(self)
	if iw == self.iw and ih == self.ih and old == self.mobile_equip_frame then return end
	self.c_desc.w, self.c_desc.h = self.iw, self._mobile_desc_h
	self:switchTo(self.last_tab)
	self:_layoutUIs(3, true)
end

function _M:showMobileEquipmentFrame(layout)
	self:toggleDisplay(self.c_desc, false)
	discardStaleDoll(self)
	if not self.mobile_equip_frame then
		local actor = self.actor
		local narrow = stackedDoll(self)
		local w = narrow and self.iw or math.floor(self.iw * .48)
		local h = narrow and math.floor(self._mobile_desc_h * .53) or self._mobile_desc_h
		local dx, dy = narrow and 0 or w + 4, narrow and h + 4 or 0
		local desc = Textzone.new{width=self.iw-dx, height=self._mobile_desc_h-dy,
			scrollbar=true, no_color_bleed=true, font=self.font, text="", can_focus=true}
		-- Only expose currently worn slots to the widget. Keep the real actor for
		-- silhouette rendering, and detached items for every frame callback.
		local inventories = {}
		refreshDollSlots(actor, layout, inventories)
		local proxy = setmetatable({
			toScreen=function(_, ...) return actor:toScreen(...) end,
			getInven=function(_, name) return inventories[name] end,
		}, {__index=actor})
		local selected_inv, selected_index
		local function inspect(inv, index)
			if not self:isMobileInspectedActorValid() then return self:invalidateLostMobileActor() end
			if selected_inv == inv and selected_index == index then return end
			selected_inv, selected_index = inv, index
			local lines = {}
			for _, slot in ipairs(inv.details[index] or {}) do
				lines[#lines+1] = slot.slot_name .. ": " .. slot.display_name
				if slot.object then lines[#lines+1] = MobileMonsterInfo.getSafeObjectDesc(slot.object, actor, true) end
			end
			updateMobileTextzone(desc, #lines > 0 and table.concat(lines, "\n\n") or mtr("Empty slot.", "空栏位。"))
		end
		local doll = EquipDoll.new{actor=proxy, equipdoll=table.clone(layout, true), title=false,
			scale=mobileDollScale(layout, w, h), no_short_names=true, drag_enable=false, no_object_use=true,
			on_select=function(_, inv, index) inspect(inv, index) end,
			fct=function(item) inspect(item.inven, item.item) end}
		doll.dialog = self
		self.mobile_equip_frame = {width=self.iw, height=self._mobile_desc_h, stacked=narrow,
			font=self.font, line=self.font:lineSkip(), doll=doll, desc=desc, inspect=inspect, refresh=function()
			selected_inv, selected_index = nil, nil
			refreshDollSlots(actor, layout, inventories)
		end}
		self:loadUI{no_reset=true,
			{left=math.floor((w-doll.w)/2), top=self._mobile_body_top, ui=doll},
			{left=dx, top=self._mobile_body_top+dy, ui=desc}}
		self:_layoutUIs(3, true)
	else
		self.mobile_equip_frame.refresh()
	end
	local ef = self.mobile_equip_frame
	self:toggleDisplay(ef.doll, true)
	self:toggleDisplay(ef.desc, true)
	for i, entry in ipairs(ef.doll.uis) do
		if entry.ui:getItem() then
			ef.doll:setInnerFocus(i)
			ef.inspect(entry.ui.inven, entry.ui.item)
			return
		end
	end
	updateMobileTextzone(ef.desc, mtr("Empty slot.", "空栏位。"))
end

function _M:switchTo(kind)
	if kind == "defense" then kind = "defence" end
	if self.is_mobile then
		self:hideMobileTooltip()
		self:hideMobileSubFrames()
		if not self:isMobileInspectedActorValid() then
			self:invalidateLostMobileActor()
		end
	end
	self.b_talents_sorting.hide = true
	if self.is_mobile then
		self:toggleDisplay(self.b_talents_sorting, false)
		local show_sort = (kind == "talents") and not self._mobile_inspect_actor_lost
		if show_sort and self.b_talents_sorting then
			self._mobile_talent_sort_mode = clampMobileTalentSortMode(self._mobile_talent_sort_mode)
			local want_lbl = mobileTalentSortLabel(self._mobile_talent_sort_mode)
			if self.b_talents_sorting.text ~= want_lbl then
				self.b_talents_sorting.text = want_lbl
				self.b_talents_sorting:generate()
			end
		end
		if self.c_desc then
			self._mobile_view_h = math.max(1, self._mobile_desc_h or self.c_desc.h)
			self.c_desc.h = self._mobile_view_h
		end
	end
	if self.is_mobile then self.b_show_equipment.hide = not self._is_player_mobile
	else self.b_show_equipment.hide = not self.actor.player end
	self:hideEquipmentFrame() -- turn off special frames for equipment
	if self.is_mobile and self.c_desc and self.c_desc.scrollable then
		self.c_desc.scroll_x = 0
		self.c_desc.scroll_y = 0
		self.c_desc.scroll = 0
		local orig_w, orig_dw, orig_dh = self.w, self.c_desc.w, self.c_desc.h
		self.w = self.c_desc.content_w
		self.c_desc.w = self.c_desc.content_w
		self.c_desc.h = self.c_desc.content_h
		local ok, err = pcall(self.drawDialog, self, kind, _M.cs_player_dup)
		self.w, self.c_desc.w, self.c_desc.h = orig_w, orig_dw, orig_dh
		if not ok then error(err) end
	else
		self:drawDialog(kind, _M.cs_player_dup)
	end
	if kind == "general" then self.c_attack.selected = false self.c_defence.selected = false self.c_talents.selected = false self.c_equipment.selected = false
	elseif kind == "attack" then self.c_general.selected = false self.c_defence.selected = false self.c_talents.selected = false self.c_equipment.selected = false
	elseif kind == "defence" or kind == "defense" then self.c_attack.selected = false self.c_general.selected = false self.c_talents.selected = false self.c_equipment.selected = false
	elseif kind == "talents" then
		local show_sort = (not self.is_mobile) or (not self._mobile_inspect_actor_lost)
		self.b_talents_sorting.hide = not show_sort
		if self.is_mobile then self:toggleDisplay(self.b_talents_sorting, show_sort) end
		self.c_attack.selected = false self.c_general.selected = false self.c_defence.selected = false self.c_equipment.selected = false
	elseif kind == "equipment" then self.c_attack.selected = false self.c_general.selected = false self.c_talents.selected = false self.c_defence.selected = false
	end
	self.last_tab = kind
	self:updateKeys()
end

function _M:on_register()
	if not self.is_mobile then
		game:onTickEnd(function() self.key:unicodeInput(true) end)
	end
end

function _M:updateKeys()
	self.key:addCommands{
	_TAB = function() self:tabTabs() end,
	__TEXTINPUT = function(c)
		if (c == 'u' or c == 'U') and (self._is_player_mobile or not self.is_mobile and self.actor.player) then
			self:dump()
		elseif (c == 'g' or c == 'G') then
			self.c_general:select()
		elseif (c == 'a' or c == 'A') then
			self.c_attack:select()
		elseif (c == 'd' or c == 'D') then
			self.c_defence:select()
		elseif (c == 't' or c == 'T') then
			self.c_talents:select()
		elseif (c == 'e' or c == 'E') then
			self.c_equipment:select()
		elseif (c == 'i' or c == 'I') then
			self:showInventory()
		elseif (c == 'l' or c == 'L') and (not self.is_mobile or self._is_player_mobile and not self.actor:attr('no_levelup_access')) then
			game.key:triggerVirtual("LEVELUP")
		end
	end,
	}
	if not self.is_mobile and self.c_equipment.selected then
		local OD = self.equip_frame.c_obj_desc
		self.key:addCommands{
		[{"_UP","ctrl"}] = function() OD.key:triggerVirtual("MOVE_UP") end,
		[{"_DOWN","ctrl"}] = function()	OD.key:triggerVirtual("MOVE_DOWN") end,
		_HOME = function() if OD.scrollbar then OD.scrollbar.pos = 0 end end,
		_END = function() if OD.scrollbar then OD.scrollbar.pos = OD.scrollbar.max end end,
		_PAGEUP = function() if OD.scrollbar then OD.scrollbar.pos = util.minBound(OD.scrollbar.pos - OD.h, 0, OD.scrollbar.max) end end,
		_PAGEDOWN = function() if OD.scrollbar then OD.scrollbar.pos = util.minBound(OD.scrollbar.pos + OD.h, 0, OD.scrollbar.max) end end,
	}
	end
	self.key:addBinds{
		EXIT = function() if self.is_mobile then self:hideMobileTooltip() end if not self.is_mobile or self._is_player_mobile then _M.cs_player_dup = game.player:clone() end game:unregisterDialog(self) end,
		LUA_CONSOLE = function()
			if config.settings.cheat then
				local DebugConsole = require "engine.DebugConsole"
				game:registerDialog(DebugConsole.new())
			end
		end,
		}
end

function _M:tabTabs()
	if self.c_general.selected == true then self.c_attack:select()
	elseif self.c_attack.selected == true then self.c_defence:select()
	elseif self.c_defence.selected == true then self.c_talents:select()
	elseif self.c_talents.selected == true then self.c_equipment:select()
	elseif self.c_equipment.selected == true then self.c_general:select()
	end
end

function _M:mouseZones(t, no_new)
	self.c_desc.mouse:registerZones(t)
	self.c_desc.can_focus = true
end

function _M:mouseTooltip(text, _, _, _, w, h, x, y, detail_title)
	if self.is_mobile then
		self:mouseZones({
			{ x=x, y=y, w=w, h=h, fct=function(button, _, _, _, _, _, _, event)
				if button == "left" and event == "button" then
					if not self:isMobileInspectedActorValid() then self:invalidateLostMobileActor() return end
					self:showMobileTooltip(text, detail_title)
				end
			end},
		}, true)
		return
	end
	self:mouseZones({
		{ x=x, y=y, w=w, h=h, fct=function(button) game.tooltip_x, game.tooltip_y = 1, 1; game:tooltipDisplayAtMap(game.w, game.h, text) end},
	}, true)
end

function _M:mouseLink(link, text, _, _, _, w, h, x, y)
	if self.is_mobile then
		self:mouseZones({
			{ x=x, y=y, w=w, h=h, fct=function(button, _, _, _, _, _, _, event)
				if button == "left" and event == "button" then
					util.browserOpenUrl(link, {is_external=true})
				end
			end},
		}, true)
		return
	end
	self:mouseZones({
		{ x=x, y=y, w=w, h=h, fct=function(button)
			game.tooltip_x, game.tooltip_y = 1, 1; game:tooltipDisplayAtMap(game.w, game.h, text)
			if button == "left" then
				util.browserOpenUrl(link, {is_external=true})
			end
		end},
	}, true)
end

function _M:mouseClick(fct, text, _, _, _, w, h, x, y)
	if self.is_mobile then
		self:mouseZones({
			{ x=x, y=y, w=w, h=h, fct=function(button, _, _, _, _, _, _, event)
				if button == "left" and event == "button" then
					if fct then fct() end
					if text then self:showMobileTooltip(text) end
				end
			end},
		}, true)
		return
	end
	self:mouseZones({
		{ x=x, y=y, w=w, h=h, fct=function(button)
			game.tooltip_x, game.tooltip_y = 1, 1; game:tooltipDisplayAtMap(game.w, game.h, text)
			if button == "left" then
				fct()
			end
		end},
	}, true)
end

-- Switch between equipment sets (by reference only) for the equip doll
-- This makes sure the equipment shown in the equipdoll matches the tab setting
-- Done this way to make sure the actor's equipment is never actually touched
function _M:updateEquipDollRefs(showset)
	local actor, c_doll = self.actor, self.equip_frame.c_doll
	local mh1, mh2 = actor.inven[actor.INVEN_MAINHAND], actor.inven[actor.INVEN_QS_MAINHAND]
	local oh1, oh2 = actor.inven[actor.INVEN_OFFHAND], actor.inven[actor.INVEN_QS_OFFHAND]
	local pf1, pf2 = actor.inven[actor.INVEN_PSIONIC_FOCUS], actor.inven[actor.INVEN_QS_PSIONIC_FOCUS]
	local qv1, qv2 = actor.inven[actor.INVEN_QUIVER], actor.inven[actor.INVEN_QS_QUIVER]
	if not mh1 or not mh2 or not oh1 or not oh2 then return end
	
	if self.actor.off_weapon_slots then -- make the reference match the inventory dialog
		showset = showset == "off" and "main" or "off"
	end
	
	--find ui's corresponding to displayed inventory slots and update refs to the displayed slots
	local mhui, ohui, qvui, pfui
	for i, ui in ipairs(c_doll.uis) do
		if ui.ui and ui.ui.inven then
			if not ui.ui.inven_name then -- assign inventory names the first time
				ui.ui.inven_name = ui.ui.inven.name
			end
			if ui.ui.inven_name == "MAINHAND" then
				ui.ui.inven = showset == "main" and mh1 or mh2
			elseif ui.ui.inven_name == "OFFHAND" then
				ui.ui.inven = showset == "main" and oh1 or oh2
			elseif ui.ui.inven_name == "PSIONIC_FOCUS" then
				ui.ui.inven = showset == "main" and pf1 or pf2
			elseif ui.ui.inven_name == "QUIVER" then
				ui.ui.inven = showset == "main" and qv1 or qv2
			end
		end
	end
	return true
end

-- show the equipment inspection area
function _M:showEquipmentFrame()
	local EF = self.equip_frame
	local top_y = self.is_mobile and (self._mobile_body_top or (self.c_tut.h + self.c_general.h + self.vs.h)) or (self.c_tut.h + self.c_general.h + self.vs.h)
	local uis = {no_reset=true,
		{left=EF.c_doll.w, top=top_y, ui=EF.vsep},
		{left=0, top=top_y, ui=EF.c_doll},
		{left=EF.c_doll.w + EF.vsep.w + 10, top=top_y, ui=EF.c_obj_desc},
	}
	self:loadUI(uis)
	self:setFocus(EF.c_doll)
	self:setupUI()
	-- set up mouse for this tab
	self.mouse:registerZone(self.display_x + 0, self.display_y + self.title_tex.h + self.c_tut.h + self.c_general.h + self.vs.h + 10, self.w, EF.c_doll.h,
		function(button, x, y, xrel, yrel, bx, by, event)
--game.log("#PINK#Csheet: c_doll mouse event (local) function: button: %s, (%s, %s), (%s, %s), [%s, %s], event:%s", button, x, y, xrel, yrel, bx, by, event)
			if button == "wheelup" and event == "button" then
				EF.c_obj_desc.key:triggerVirtual("MOVE_UP")
			elseif button == "wheeldown" and event == "button" then
				EF.c_obj_desc.key:triggerVirtual("MOVE_DOWN")
			end
			for i = 1, #EF.c_doll.uis do
				local ui = EF.c_doll.uis[i]
--game.log("#GREY#--ui[%d]: (%s,%s) to (%s,%s)", i, ui.x, ui.x + ui.ui.w, ui.y, ui.y + ui.ui.h)
				if ui.ui.can_focus and bx >= ui.x and bx <= ui.x + ui.ui.w and by >= ui.y and by <= ui.y + ui.ui.h then
--game.log("#YELLOW#--Setting focus for ui[%d]: (%s,%s) to (%s,%s)", i, ui.x, ui.x + ui.ui.w, ui.y, ui.y + ui.ui.h)
					EF.c_doll:setInnerFocus(i)
					-- Pass the event
					ui.ui.mouse:delegate(button, x, y, xrel, yrel, bx, by, event)
					return true
				end
			end
			EF.c_doll:no_focus()
		end,
		mode, "equip_doll")
end

-- hide the equipment inspection area
function _M:hideEquipmentFrame()
	if self.is_mobile then return end
	self.mouse:unregisterZone("equip_doll") -- disable equip doll mouse functions
	local EF = self.equip_frame
	self:toggleDisplay(EF.c_doll, false)
	self:toggleDisplay(EF.c_obj_desc, false)
	self:toggleDisplay(EF.vsep, false)
end

-- show the inventory screen
function _M:showInventory()
	if self.is_mobile and not self._is_player_mobile then return end
	if not config.settings.cheat and (self.actor.no_inventory_access or not self.actor.player) then return end
	local d
	local titleupdator = self.actor:getEncumberTitleUpdator(_t"Inventory")
	local offset = self.actor.off_weapon_slots
	d = require("mod.dialogs.ShowEquipInven").new(self.is_mobile and titleupdator or titleupdator(), self.actor, nil,
		function(o, inven, item, button, event)
			if not o then return end
			local ud = require("mod.dialogs.UseItemDialog").new(event == "button", self.actor, o, item, inven, function(_, _, _, stop)
				if d.is_mobile then
					d:_mobileRefreshAfterAction(false)
				else
					d:generate()
					d:generateList()
					d:updateTitle(titleupdator())
				end
				if stop then game:unregisterDialog(d) game:unregisterDialog(self)
				end
				if self.actor.changed then
					_M.cs_player_dup = d._actor_to_compare --update comparison info
					self:switchTo(self.last_tab) -- force refresh
				end
			end)
			game:registerDialog(ud)
		end
		)
	--overload the switchSets function in ShowEquipInven to update CharacterSheet
	d.base_switchSets = d.switchSets
	d.switchSets = function(d, which)
		d:base_switchSets(which)
		if offset ~= self.actor.off_weapon_slots then -- if the sets are switched, update displayed sets also
			if self.is_mobile then
				offset = self.actor.off_weapon_slots
				self:switchTo(self.last_tab)
			else
				self:updateEquipDollRefs(self.equip_set)
			end
			self.c_equipment:generate() -- Force redraw of equipment tab
		end
	end
	game:registerDialog(d)
	d._actor_to_compare = d._actor_to_compare or game.player:clone() -- save comparison info
end

-- Measure visible glyphs before sizing the scroll surface. Prefer whole words
-- (especially signed numbers), falling back to codepoints for unspaced text.
local function wrapSheetRows(rows, width, font)
	local lines = {}
	local function fits(text)
		return font:size(text) <= width
	end
	for _, row in ipairs(rows) do
		if fits(row.text) then
			lines[#lines + 1] = row
		else
			local line, color = "", ""
			local function flush()
				for tag in line:gmatch("#[^#]+#") do
					color = tag == "#LAST#" and "" or tag
				end
				lines[#lines + 1] = {text = line, tooltip = row.tooltip, action = row.action, detail_title = row.detail_title}
				line = color
			end
			for space, word in row.text:gmatch("(%s*)(%S+)") do
				local prefix = (line == color) and "" or space
				if fits(line .. prefix .. word) then
					line = line .. prefix .. word
				elseif fits(word) then
					if line ~= color then flush() end
					line = line .. word
				else
					if line ~= color then flush() end
					local pos = 1
					while pos <= #word do
						local token = word:match("^#[^#]+#", pos) or word:match("^.[\128-\191]*", pos)
						if line ~= color and not fits(line .. token) then flush() end
						line = line .. token
						pos = pos + #token
					end
				end
			end
			if line ~= color then flush() end
		end
	end
	return lines
end

local function sheetPlainText(value)
	return (MobileMonsterInfo.stripColorCodes(tostring(value)):gsub("#", "＃"))
end

local function sheetTalentDescription(actor, talent)
	local desc = MobileMonsterInfo.sheetTalentDescription(actor, talent)
	if desc then return sheetPlainText(type(desc) == "table" and desc.toString and desc:toString() or desc) end
end

function _M:drawMobileDialog(kind, actor_to_compare)
	if not self:isMobileInspectedActorValid() then
		self:invalidateLostMobileActor()
		return
	end
	self.equip_set = self.actor.off_weapon_slots and "off" or "main"
	if kind == "equipment" then
		local layout = self.actor.equipdoll or "default"
		local dolls = self.actor.equipdolls
		if type(layout) == "string" then layout = dolls and (dolls[layout] or dolls.default) end
		if layout and self.iw >= 32 and self._mobile_desc_h >= 32 then
			return self:showMobileEquipmentFrame(layout)
		end
	end

	self:hideMobileSubFrames()
	if not self.c_desc then return end
	self.c_desc.mouse:reset()
	self.c_desc.key:reset()

	local player = self.actor
	local iw = math.max(1, math.floor(self.iw or self.c_desc.w or 300))
	local dp = util.dp or function(v) return v end
	local fh = (self.font_h and self.font_h > 0) and self.font_h or 16
	local gap = math.floor(dp(8))
	-- SurfaceZone draws its vertical track two pixels inside the edge.
	local right_pad = math.max(math.floor(dp(6)), math.max(3, math.floor(dp(4))) + 2)
	local num_cols, col_w, col_xs
	local function layout(count)
		num_cols = count
		local usable = iw - right_pad - gap * (count - 1)
		col_w, col_xs = math.floor(usable / count), {}
		for i = 1, count do col_xs[i] = math.floor((i-1)*usable/count) + (i-1)*gap end
		self._mobile_col_count, self._mobile_col_w, self._mobile_col_xs = count, col_w, col_xs
	end
	local safe = util.getHudSafeArea and util.getHudSafeArea() or util.getSafeArea and util.getSafeArea()
	local width = (kind == "talents" or kind == "attack") and safe and safe.w or iw
	if kind == "talents" then
		layout(width >= dp(850) and 4 or width >= dp(640) and 3 or width >= dp(400) and 2 or 1)
	else
		layout(width >= dp(640) and 4 or width >= dp(kind == "attack" and 400 or 380) and 2 or 1)
	end

	local model = MobileMonsterInfo.buildModel(player, { sheet = true, viewer = game and game.player, equip_set = self.equip_set })
	self._mobile_model = model

	local authorized = self._is_player_mobile or isSheetPartyMember(player)
	self._mobile_party_access = authorized and not self._is_player_mobile
	player = MobileMonsterInfo.sheetActorView(player)
	local cols = { {}, {}, {}, {} }
	local first_weapon_end
	local function addCol(idx, text, tt, action, detail_title)
		local col = cols[idx]
		local clean = MobileMonsterInfo.sanitizeMarkup(text)
		col[#col + 1] = { text = clean, tooltip = tt, action = action, detail_title = detail_title }
	end
	local function add1(text, tt, action) addCol(1, text, tt, action) end
	local function add2(text, tt) addCol(2, text, tt) end
	local function add3(text, tt, action) addCol(3, text, tt, action) end
	local function add4(text, tt, title) addCol(4, text, tt, nil, title) end

	local function safeNum(fn, ...)
		if type(fn) ~= "function" then return nil end
		local ok, v = pcall(fn, ...)
		if ok and type(v) == "number" then return v end
		return nil
	end

	local function fmtDiff(cur, prev, fmt, dfmt, inv)
		local base = fmt:format(cur)
		if type(prev) == "number" and math.abs(cur - prev) >= 0.0005 then
			local diff = cur - prev
			local rendered = dfmt:format(diff)
			if not rendered:find("[1-9]") then return base end
			local good = (inv and diff < 0) or (not inv and diff > 0)
			local col = inv == "neutral" and "#WHITE#" or good and "#LIGHT_GREEN#" or "#RED#"
			return base .. " (" .. col .. rendered .. "#LAST#)"
		end
		return base
	end

	local cmp = self._is_player_mobile and actor_to_compare and MobileMonsterInfo.sheetActorView(actor_to_compare) or nil

	local function speedValue(cur_pct, prev_pct)
		local color = cur_pct >= 100 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		return fmtDiff(cur_pct, cmp and prev_pct, color .. "%.1f%%#LAST#", "%+.1f%%")
	end

	local function speedMethodPct(actor, method, speed_id, raw_field)
		if not actor then return nil end
		local cost = method and safeNum(actor[method], actor) or nil
		if (not cost or cost <= 0) and speed_id then
			cost = safeNum(actor.getSpeed, actor, speed_id)
		end
		if cost and cost > 0 then return 100 / cost end
		local raw = raw_field and type(actor[raw_field]) == "number" and actor[raw_field] or 1
		return (raw > 0 and raw or 1) * 100
	end

	local function speedRows(add, remaining)
		local prior = cmp and MobileMonsterInfo.extractSpeeds(cmp).all
		local function percent(actor, speed)
			if speed.id == "global" then return (actor.global_speed or 1) * 100 end
			local cost = safeNum(actor.getSpeed, actor, speed.id)
			return cost and cost > 0 and 100 / cost or speed.pct
		end
		local speed_tooltips = {
			global = self.TOOLTIP_SPEED_GLOBAL,
			movement = self.TOOLTIP_SPEED_MOVEMENT,
			weapon = self.TOOLTIP_SPEED_ATTACK,
			spell = self.TOOLTIP_SPEED_SPELL,
			mind = self.TOOLTIP_SPEED_MENTAL,
		}
		for i, speed in ipairs(model.speeds.all) do
			local current = percent(player, speed)
			local previous = prior and percent(cmp, prior[i])
			if not remaining or (speed.id ~= "spell" and speed.id ~= "mind") then
				add(speed.label .. ": " .. speedValue(current, previous), speed_tooltips[speed.id])
			end
		end
	end

	-- Use both snapshots when listing sparse bonuses so a removed bonus stays visible.
	local function statKeys(...)
		local keys, seen = {}, {}
		for i = 1, select("#", ...) do
			local values = select(i, ...)
			for key, value in pairs(values or {}) do
				if not seen[key] and value ~= 0 then
					keys[#keys+1], seen[key] = key, true
				end
			end
		end
		table.sort(keys, function(a, b)
			if a == "all" and b ~= "all" then return true end
			if b == "all" and a ~= "all" then return false end
			local ta, tb = type(a), type(b)
			if ta ~= tb then return ta < tb end
			if ta == "number" then return a < b end
			return tostring(a) < tostring(b)
		end)
		return keys
	end

	local function combatValue(cur, prev, pct, inverse, color, signed)
		if kind == "defence" or kind == "defense" then
			cur = math.floor(cur + .5)
			if prev then prev = math.floor(prev + .5) end
		end
		local unit = pct and "%%" or ""
		local fmt = math.abs(cur - math.floor(cur + 0.5)) < 0.001 and "%.0f" or "%.2f"
		if signed and cur > 0 then fmt = "+" .. fmt end
		local delta = cur - (prev or 0)
		local dfmt = math.abs(delta - math.floor(delta + 0.5)) < 0.001 and "%+.0f" or "%+.2f"
		local val_col = color or "#00ff00#"
		return fmtDiff(cur, cmp and prev, val_col .. fmt .. unit .. "#LAST#", dfmt .. unit, inverse)
	end

	local function combatStat(add, label, method, pct, tooltip, inverse, ...)
		local cur = safeNum(player[method], player, ...) or 0
		local prev = cmp and (safeNum(cmp[method], cmp, ...) or 0)
		add(label .. ": " .. combatValue(cur, prev, pct, inverse), tooltip)
	end

	local function typeLabel(key, actor_type)
		if actor_type then
			return "#ORANGE#" .. mtr("vs ", "对") .. _t(key):gsub("^%l", string.upper) .. "#LAST#"
		end
		if key == "all" then return mtr("All", "全部") end
		local ok, def = pcall(DamageType.get, DamageType, key)
		if not ok or not def then return tostring(key) end
		return (def.text_color or "#WHITE#") .. (def.name or tostring(key)):gsub("^%l", string.upper) .. "#LAST#"
	end

	if kind == "equipment" then
		-- Addon actors may not provide a paperdoll definition.
		layout(1)
		for _, slot in ipairs(model.equipment) do
			add1(slot.slot_name .. ": " .. slot.display_name,
				slot.object and MobileMonsterInfo.getSafeObjectDesc(slot.object, self.actor, true))
		end
		if #cols[1] == 0 then add1(mtr("None", "无")) end
	elseif kind == "talents" then
		local items = model.talents.list
		if authorized then appendSheetTalents(items, self.actor, game.player) end
		-- Measure wrapped rows before partitioning. Keep category/mode groups
		-- intact as atomic blocks whenever they fit in a single column height,
		-- only splitting groups that exceed a full column.
		local view_h = self._mobile_view_h or self._mobile_desc_h or fh
		local col_cap_lines = math.max(1, math.floor(view_h / fh))
		local groups, lines = {}, 0
		for _, row in ipairs(self:mobileTalentRows(items, authorized)) do
			local row_h = #wrapSheetRows({row}, col_w, self.font)
			if row.heading then
				groups[#groups+1] = { rows = {row}, row_hs = {row_h}, height = row_h, has_heading = true }
			elseif groups[#groups] and groups[#groups].has_heading then
				local g = groups[#groups]
				g.rows[#g.rows+1] = row
				g.row_hs[#g.row_hs+1] = row_h
				g.height = g.height + row_h
			else
				groups[#groups+1] = { rows = {row}, row_hs = {row_h}, height = row_h, has_heading = false }
			end
			lines = lines + row_h
		end
		local blocks = {}
		for _, g in ipairs(groups) do
			if num_cols <= 1 or not g.has_heading or g.height <= col_cap_lines then
				local blk = { height = g.height }
				for _, row in ipairs(g.rows) do blk[#blk+1] = row end
				blocks[#blocks+1] = blk
			else
				-- Huge group exceeding a full column height: keep heading with its first talent.
				for ri, row in ipairs(g.rows) do
					local rh = g.row_hs[ri]
					if ri == 2 and blocks[#blocks] and blocks[#blocks][1].heading and #blocks[#blocks] == 1 then
						local blk = blocks[#blocks]
						blk[2] = row
						blk.height = blk.height + rh
					else
						blocks[#blocks+1] = { row, height = rh }
					end
				end
			end
		end
		local index = 1
		for i = 1, num_cols do
			local target, used = math.ceil(lines / (num_cols - i + 1)), 0
			while blocks[index] do
				local block = blocks[index]
				if i < num_cols and used > 0 and (used + block.height / 2 > target or (target <= col_cap_lines and used + block.height > col_cap_lines)) then break end
				for _, row in ipairs(block) do cols[i][#cols[i]+1] = row end
				used, index = used + block.height, index + 1
			end
			lines = lines - used
		end
	elseif kind == "general" then
		if not authorized then
			-- Monster General tab: 4-column tactical dashboard (merges cleanly to 2-col / 1-col)
			-- Col 1: Shields & Protections + Active Buffs/Sustains + Active Debuffs
			add1("#AQUAMARINE#" .. mtr("Shields & Status", "护盾与状态") .. "#LAST#")
			local prot = model and model.protections
			if prot and #prot.items > 0 then
				for _, it in ipairs(prot.items) do
					add1((it.color or "#AQUAMARINE#") .. "• " .. it.label .. "#LAST#")
				end
			else
				add1("#GREY#" .. mtr("No active shields", "无生效护盾") .. "#LAST#")
			end
			-- Keep descriptions lazy and tied to the application shown on this row.
			local target = self.actor
			local tlist = model and model.talents and model.talents.list or {}
			local function statusAction(entry, sustain)
				local key = sustain and "sustain_talents" or "tmp"
				local id = entry.id
				local instance = target[key] and target[key][id]
				return function()
					if not self:isMobileInspectedActorValid() then return self:invalidateLostMobileActor() end
					if self.actor ~= target or self._mobile_model ~= model or not instance
						or not target[key] or target[key][id] ~= instance then return end
					if not sustain then return self:showMobileTooltip(entry.desc or entry.label, entry.desc and entry.label) end
					local t = entry.talent
					if not t or t.hide == true or t.hide == "always" or t.mode ~= "sustained" then return end
					if target.talents_def and target.talents_def[id] ~= t then return end
					local item = {id=id, talent=t}
					for _, it in ipairs(tlist) do
						if it.id == id and it.talent == t then
							item.raw_level, item.eff_level = it.raw_level, it.level
							break
						end
					end
					self:showMobileTooltip(MobileMonsterInfo.sheetTalentDetails(target, item, false), entry.label or entry.name)
				end
			end
			local effs = model and model.effects
			if effs and #effs.buffs > 0 then
				add1("#LIGHT_GREEN#" .. mtr("Buffs & Sustains", "增益与持续") .. "#LAST#")
				for _, b in ipairs(effs.buffs) do
					local col = b.is_sustain and "#GOLD#" or "#LIGHT_GREEN#"
					add1(col .. "• " .. b.label .. "#LAST#", nil, statusAction(b, b.is_sustain))
				end
			end
			if effs and #effs.debuffs > 0 then
				add1("#LIGHT_RED#" .. mtr("Debuffs", "负面状态") .. "#LAST#")
				for _, d in ipairs(effs.debuffs) do
					add1("#LIGHT_RED#• " .. d.label .. "#LAST#", nil, statusAction(d, false))
				end
			end

			-- Col 3: Key Threat Talents (zero enemy CD leak + authorization gate!)
			add3("#GOLD#" .. mtr("Key Talents", "核心技能") .. "#LAST#")
			if #tlist > 0 then
				local limit = math.min(8, #tlist)
				for i = 1, limit do
					local t = tlist[i]
					local mark = t.is_active and mtr(" [ON]", " [开]") or ""
					add3(("%s• %s (%d)%s#LAST#"):format(t.tier_color or "#WHITE#", t.name, t.raw_level, mark), t.name,
						t.is_active and t.mode == "sustained" and statusAction(t, true) or nil)
				end
				if #tlist > limit then
					add3(("#GREY#(+%d %s)#LAST#"):format(#tlist - limit, mtr("in Talents tab", "项见技能页")))
				end
			else
				add3("#GREY#" .. mtr("No visible talents", "无可见技能") .. "#LAST#")
			end

			-- Col 2: Resists & Vulnerabilities + Core Immunities (0 RNG!) + Speeds
			add2("#LIGHT_BLUE#" .. mtr("Resists & Immunities", "抗性与免疫") .. "#LAST#", self.TOOLTIP_RESIST_DAMAGE)
			local res = model and model.resists
			local any_res = false
			if res then
				if res.all then
					any_res = true
					local col = res.all < 0 and "#LIGHT_RED#" or "#LIGHT_BLUE#"
					add2(("%s%s: %+d%%#LAST#"):format(col, mtr("All", "全抗"), res.all), self.TOOLTIP_RESIST_ALL)
				end
				if res.absolute then
					any_res = true
					add2(("#LIGHT_BLUE#%s: %d%%#LAST#"):format(mtr("Absolute", "绝对"), res.absolute), self.TOOLTIP_RESIST_ABSOLUTE)
				end
				for _, v in ipairs(res.vulnerabilities) do
					any_res = true
					add2(("#LIGHT_RED#%s: %d%%#LAST#"):format(v.name, v.value), self.TOOLTIP_RESIST)
				end
				for _, r in ipairs(res.resistances) do
					any_res = true
					add2(("#LIGHT_GREEN#%s: %d%%#LAST#"):format(r.name, r.value), self.TOOLTIP_RESIST)
				end
			end
			if not any_res then
				add2("#GREY#" .. mtr("No notable resists", "无显著抗性") .. "#LAST#")
			end
			local imm = model and model.immunities
			if imm and #imm.all > 0 then
				add2("#AQUAMARINE#" .. mtr("Status Immunities", "状态免疫") .. "#LAST#", self.TOOLTIP_STATUS_IMMUNE)
				for i = 1, math.min(6, #imm.all) do
					local im = imm.all[i]
					local col = im.pct >= 100 and "#LIGHT_GREEN#" or "#AQUAMARINE#"
					add2(("%s%s: %d%%#LAST#"):format(col, im.label, im.pct), self.TOOLTIP_STATUS_IMMUNE)
				end
			end
			if model and model.speeds and #model.speeds.abnormal > 0 then
				local tips = {global=self.TOOLTIP_SPEED_GLOBAL, movement=self.TOOLTIP_SPEED_MOVEMENT,
					weapon=self.TOOLTIP_SPEED_ATTACK, spell=self.TOOLTIP_SPEED_SPELL, mind=self.TOOLTIP_SPEED_MENTAL}
				for _, speed in ipairs(model.speeds.abnormal) do
					local col = speed.pct > 100 and "#LIGHT_GREEN#" or (speed.pct < 100 and "#LIGHT_RED#" or "#GOLD#")
					add2(("%s%s: %d%%#LAST#"):format(col, speed.label, speed.pct), tips[speed.id])
				end
			end

			-- Col 4: Core Combat & Worn Gear (strict anti-spoiler!)
			add4("#LIGHT_BLUE#" .. mtr("Core Combat & Gear", "核心战斗与装备") .. "#LAST#")
			local c = model and model.combat or {}
			add4(mtr("Armor", "护甲") .. ": " .. combatValue(c.armor or 0), self.TOOLTIP_ARMOR)
			add4(mtr("Hardiness", "硬度") .. ": " .. combatValue(c.hardiness or 0, nil, true), self.TOOLTIP_ARMOR_HARDINESS)
			add4(mtr("Acc", "命中") .. ": " .. combatValue(c.accuracy or 0), self.TOOLTIP_COMBAT_ATTACK)
			add4(mtr("Def", "闪避") .. ": " .. combatValue(c.defense or 0), self.TOOLTIP_DEFENSE)
			add4(mtr("Phys Power", "物理强度") .. ": " .. combatValue(c.phys_power or 0), self.TOOLTIP_PHYSICAL_POWER)
			add4(mtr("Spellpower", "法术强度") .. ": " .. combatValue(c.spell_power or 0), self.TOOLTIP_SPELL_POWER)
			add4(mtr("Mindpower", "精神强度") .. ": " .. combatValue(c.mind_power or 0), self.TOOLTIP_MINDPOWER)
			add4(("%s: #00ff00#%s/%s/%s#LAST#"):format(mtr("P/S/M Sav", "物/法/精豁"), tostring(c.phys_save or 0), tostring(c.spell_save or 0), tostring(c.mind_save or 0)), self.TOOLTIP_SAVES)
			local eq = model and model.equipment or {}
			local shown_eq = 0
			for _, sl in ipairs(eq) do
				if sl.object and shown_eq < 5 then
					shown_eq = shown_eq + 1
					add4(("#GREY#%s:#LAST# %s"):format(sl.slot_name, sl.display_name), MobileMonsterInfo.getSafeObjectDesc(sl.object, player))
				end
			end
		else
			-- Share inspected stats and resources with visible party members.
			-- Identity and resource pools.
			add1("#LIGHT_BLUE#" .. mtr("Character & Resources", "角色与资源") .. "#LAST#")
			local desc = player.descriptor or {}
			local function descriptor(key, fallback)
				local value = player.descriptorDisplayName and player:descriptorDisplayName(key) or desc[key]
				return value and _t(value, "birth descriptor name") or fallback or ""
			end
			add1(mtr("Gender", "性别") .. ": " .. _t(desc.sex or (player.female and "Female" or "Male")))
			add1(mtr("Race", "种族") .. ": " .. descriptor("subrace", desc.race or player.type))
			local evolution = desc.class_evolution and (" (" .. desc.class_evolution .. ")") or ""
			if desc.class and desc.subclass and desc.class ~= desc.subclass then
				add1(mtr("Class", "职业") .. ": " .. sheetPlainText(descriptor("class")))
				add1(mtr("Subclass", "子职业") .. ": " .. sheetPlainText(descriptor("subclass") .. evolution))
			else
				add1(mtr("Class", "职业") .. ": " .. sheetPlainText(descriptor("subclass", desc.class or player.subtype) .. evolution))
			end
			if player:attr("forbid_arcane") then
				local zigur = player.faction == "zigur" or player:attr("zigur_follower")
				add1("#ORCHID#" .. (zigur and _t"Zigur follower" or _t"Antimagic adherent") .. "#LAST#", self.TOOLTIP_ANTIMAGIC_USER)
			end
			if self._is_player_mobile and player.randventurer_seed then
				local seed = tostring(player.randventurer_seed)
				add1(mtr("Wanderer Seed", "流浪者种子") .. ": #LIGHT_STEEL_BLUE#" .. sheetPlainText(seed) .. "#LAST#", nil, function()
					if self.actor == game.player and core.key and core.key.setClipboard then
						core.key.setClipboard(seed)
						self:showMobileTooltip(mtr("Copied to clipboard!", "已复制到剪贴板！"))
					end
				end)
			end
			if player.TextSizeCategory then add1(mtr("Size", "体型") .. ": " .. player:TextSizeCategory():capitalize()) end
			if self._is_player_mobile then
				local cur_exp = player.exp or 0
				local max_exp = safeNum(player.getExpChart, player, (player.level or 1) + 1) or 100
				if max_exp <= 0 then max_exp = 100 end
				add1(("%s: #00ff00#%s#LAST#  %s: #00ff00#%d%%#LAST#"):format(
					mtr("Level", "等级"), tostring(model and model.level_text or player.level or 1),
					mtr("Exp", "经验"), math.floor(100 * cur_exp / max_exp)), self.TOOLTIP_LEVEL)
				if type(player.money) == "number" then
					local gold = ("%.2f"):format(player.money):gsub("0+$", ""):gsub("%.$", "")
					add1(("%s: #00ff00#%s#LAST#"):format(util.isZhHans and util.isZhHans() and "金币" or _t("Gold", "currency"), gold), self.TOOLTIP_GOLD)
				end
			else
				add1(("%s: #00ff00#%s#LAST#"):format(mtr("Level", "等级"), tostring(model.level_text or player.level or 1)), self.TOOLTIP_LEVEL)
			end

			-- Resource status callbacks use the desktop field comparator signature.
			local function compare(a, b, field, fmt, dfmt, mult, inv, _, ...)
				local function value(actor, ...)
					local v
					if type(field) == "function" then v = safeNum(field, actor, ...)
					else v = actor[field] end
					return (v or 0) * (mult or 1)
				end
				return fmtDiff(value(a, ...), b and value(b, ...), fmt or "%d", dfmt or "%+.0f", inv)
			end

			-- Actor:equilibriumChance rolls even when only its second return is
			-- needed. Mirror its probability on a view without touching the actor.
			local function resourceView(actor, def)
				if not actor or def.short_name ~= "equilibrium" then return actor end
				return setmetatable({
					equilibriumChance = function()
						local excess = math.max(0, actor:getEquilibrium() - actor:getWil())
						return nil, 100 - util.bound(math.sqrt(excess) / 60, 0, 1) * 100
					end,
				}, {__index = actor})
			end

			local function rateSuffix(rate, inverse)
				local cur = safeNum(rate, player) or 0
				local prev = cmp and (safeNum(rate, cmp) or 0)
				if cur == 0 and (prev or 0) == 0 then return "" end
				local color = cur * (inverse and -1 or 1) >= 0 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
				local text = fmtDiff(cur, prev, color .. "%+.2f#LAST#", "%+.2f", inverse)
				return " " .. text:gsub("[+-]%d+%.%d+", function(value)
					if tonumber(value) == 0 then return "0" end
					return (value:gsub("0+$", ""):gsub("%.$", ""))
				end)
			end

			local function combinedTip(base, note)
				if not base or not note then return base or note end
				return base .. "\n\n" .. note
			end

			local max_l = compare(player, cmp, "max_life")
			local life_line = ("#c00000#%s:#LAST# #00ff00#%d/%s#LAST#"):format(mtr("Life", "生命"), math.floor((player.life or 0) + 0.5), max_l)
			if core.browser then life_line = life_line:gsub("#c00000#", "#FF8875#"):gsub("#00ff00#", "#B5E79B#") end
			life_line = life_line .. rateSuffix(function(a) return a.life_regen end)
			if (player.die_at or 0) ~= 0 or (cmp and (cmp.die_at or 0) ~= 0) then
				life_line = life_line .. (" [%s: %s]"):format(mtr("Die at", "死亡阈值"), compare(player, cmp, "die_at", "%+d", "%+.0f", 1, true))
			end
			add1(life_line, combinedTip(self.TOOLTIP_LIFE, self.TOOLTIP_LIFE_REGEN))
			local function heal(a) return util.bound(a.healing_factor or 1, 0, a.healing_factor_max or 2.5) end
			local heal_col = heal(player) >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
			add1(mtr("Heal Mod", "治疗系数") .. ": " .. compare(player, cmp, heal, heal_col .. "%.0f%%#LAST#", "%+.0f%%", 100), self.TOOLTIP_HEALING_MOD)
			for _, r in ipairs(player.resources_def or {}) do
				if not r.hidden_resource and r.talent and (player:knowTalent(r.talent) or (cmp and cmp:knowTalent(r.talent))) then
					local status = (r.CharacterSheet and r.CharacterSheet.status_text) or r.status_text
					local value
					if status then
						value = status(resourceView(player, r), resourceView(cmp, r), compare)
					else
						local min = not safeNum(player[r.getMaxFunction], player) and safeNum(player[r.getMinFunction], player) ~= nil
						local getter = min and r.getMinFunction or r.getMaxFunction
						value = ("%d"):format(safeNum(player[r.getFunction], player) or 0)
						if getter then
							local bound = compare(player, cmp, function(a) return a[getter](a) end, "%d", "%+.0f " .. (min and mtr("min", "下限") or mtr("max", "上限")), 1, min)
							value = value .. "/" .. (min and mtr("min ", "下限 ") or "") .. bound
						end
					end
					local tt = self["TOOLTIP_" .. (r.short_name or ""):upper()] or r.description
					local name = r.name or r.short_name
					local function rate(actor) return actor:knowTalent(r.talent) and actor[r.regen_prop] or 0 end
					local suffix = rateSuffix(rate, r.invert_values)
					if suffix ~= "" then
						tt = combinedTip(tt, name .. mtr(" gained or lost each turn.", "每回合回复或消耗的数值。"))
					end
					add1(("%s%s:#LAST# #00ff00#%s#LAST#"):format(r.color or "#WHITE#", name, value) .. suffix, tt)
				end
			end

			local function feedbackMax(a) return a:getMaxFeedback() end
			if (safeNum(feedbackMax, player) or 0) > 0 or (cmp and (safeNum(feedbackMax, cmp) or 0) > 0) then
				local decay = rateSuffix(function(a) return -a:getFeedbackDecay() end)
				add1(("#AQUAMARINE#%s:#LAST# #00ff00#%d/#LAST#%s"):format(mtr("Feedback", "反馈"), player:getFeedback(), compare(player, cmp, feedbackMax, "#00ff00#%d#LAST#")) .. decay, self.TOOLTIP_FEEDBACK)
				local gain = compare(player, cmp, function(a) return a:callTalent(a.T_FEEDBACK_POOL, "getFeedbackRatio") end, "#00ff00#%.1f%%#LAST#", "%+.1f%%", 100)
				add1(mtr("Gain from damage taken", "承受伤害转化率") .. ": " .. gain, self.TOOLTIP_FEEDBACK)
			end

			-- Speeds and survival.
			add2("#LIGHT_BLUE#" .. mtr("Speeds", "全部速度") .. "#LAST#")
			speedRows(add2)
			if self._is_player_mobile and player.died_times then
				add2(mtr("Deaths", "死亡次数") .. ": " .. compare(player, cmp, function(a) return #a.died_times end, "#WHITE#%d#LAST#", nil, nil, "neutral"), self.TOOLTIP_LIVES)
			end
			if self._is_player_mobile and player.attr and player:attr("blood_life") then add2("#DARK_RED#" .. _t"Blood of Life" .. "#LAST#", self.TOOLTIP_BLOOD_LIFE) end
			if self._is_player_mobile and (player.easy_mode_lifes or (cmp and cmp.easy_mode_lifes)) then
				add2(mtr("Lives left", "剩余复活次数") .. ": " .. compare(player, cmp, "easy_mode_lifes", "#00ff00#%d#LAST#"), self.TOOLTIP_LIVES)
			end


			-- Col 3: Primary Stats (Base/Current + diffs) & Inscriptions
			add3("#LIGHT_BLUE#" .. mtr("Stats (Base/Cur)", "属性 (基础/当前)") .. "#LAST#", self.TOOLTIP_STATS)
			if type(player.getStat) == "function" and Stats and Stats.stats_def then
				local stat_defs = {
					{ player.STAT_STR, self.TOOLTIP_STR },
					{ player.STAT_DEX, self.TOOLTIP_DEX },
					{ player.STAT_CON, self.TOOLTIP_CON },
					{ player.STAT_MAG, self.TOOLTIP_MAG },
					{ player.STAT_WIL, self.TOOLTIP_WIL },
					{ player.STAT_CUN, self.TOOLTIP_CUN },
				}
				for _, sd in ipairs(stat_defs) do
					local sid = sd[1]
					if sid and Stats.stats_def[sid] then
						local sname = Stats.stats_def[sid].name:capitalize()
						local base_v = safeNum(player.getStat, player, sid, nil, nil, true) or 0
						local cur_v = safeNum(player.getStat, player, sid) or 0
						local cmp_cur = cmp and safeNum(cmp.getStat, cmp, sid)
						local cur_txt = fmtDiff(cur_v, cmp_cur, "#00ff00#%d#LAST#", "%+.0f")
						local cmp_base = cmp and safeNum(cmp.getStat, cmp, sid, nil, nil, true)
						local base_txt = fmtDiff(base_v, cmp_base, "#00ff00#%d#LAST#", "%+.0f")
						add3(("%s: %s / %s"):format(sname, base_txt, cur_txt), sd[2])
					end
				end
			end

			if player.max_inscriptions then
				add3("")
				local installed = {}
				for i = 1, player.max_inscriptions do
					local inscription = player.inscriptions and player.inscriptions[i]
					if inscription then
						installed[#installed + 1] = {id = "T_" .. inscription, name = inscription}
					end
				end
				add3(("#AQUAMARINE#%s (%d/%d)#LAST#"):format(mtr("Inscriptions", "铭文"), #installed, player.max_inscriptions), self.TOOLTIP_INSCRIPTIONS)
				for _, row in ipairs(installed) do
					local talent = player:getTalentFromId(row.id)
					local label = sheetPlainText(talent and talent.name or row.name)
					add3("#LIGHT_GREEN#" .. label .. "#LAST#", sheetTalentDescription(player, talent) or label)
				end
			end

			-- Col 4: Current Effects (sustains + buffs/debuffs) & Player Adventure Stats

			local effs = model and model.effects
			if effs and (#effs.buffs > 0 or #effs.debuffs > 0) then
				add4("#LIGHT_BLUE#" .. mtr("Active Effects", "当前状态") .. "#LAST#")
				for _, d in ipairs(effs.debuffs) do
					add4("#LIGHT_RED#• " .. d.label .. "#LAST#", d.desc or d.label, d.desc and d.label)
				end
				for _, b in ipairs(effs.buffs) do
					local tip = b.is_sustain and sheetTalentDescription(player, b.talent or player:getTalentFromId(b.id))
					add4("#LIGHT_GREEN#• " .. b.label .. "#LAST#", tip or b.desc or b.label, (tip or b.desc) and b.label)
				end
			end

			local effects_end = #cols[4]
			if self._is_player_mobile and self._mobile_playtime_text then
				add4("#GOLD#" .. mtr("Adventure Stats", "冒险统计") .. "#LAST#")
				for line in (self._mobile_playtime_text .. "\n"):gmatch("([^\n]+)\n") do
					if line ~= "" then add4(line) end
				end
			end
			add4("#LIGHT_BLUE#" .. mtr("Senses & Stealth", "感知与潜行") .. "#LAST#")
			local function sense(label, field, tt, integer)
				local val = compare(player, cmp, field, "#00ff00#" .. (integer and "%d" or "%.1f") .. "#LAST#", integer and "%+.0f" or "%+.1f")
				add4(label .. ": " .. val, tt)
			end
			sense(mtr("Light radius", "光照半径"), "lite", self.TOOLTIP_VISION_LITE, true)
			sense(mtr("Sight range", "视野范围"), "sight", self.TOOLTIP_VISION_SIGHT, true)
			sense(mtr("Heightened Senses", "强化感知"), function(a)
				return math.max(a.heightened_senses or 0, a.infravision or 0)
			end, self.TOOLTIP_VISION_INFRA, true)
			sense(mtr("Detect Traps", "陷阱侦测"), "see_traps", self.TOOLTIP_SEE_TRAPS)
			sense(mtr("Stealth", "潜行"), function(a)
				return a:attr("stealth") and a.stealth + (a:attr("inc_stealth") or 0)
			end, self.TOOLTIP_VISION_STEALTH)
			sense(mtr("See stealth", "侦测潜行"), function(a) return a:combatSeeStealth() end, self.TOOLTIP_VISION_SEE_STEALTH)
			sense(mtr("Invisibility", "隐形"), "invisible", self.TOOLTIP_VISION_INVISIBLE)
			sense(mtr("See invisible", "侦测隐形"), function(a) return a:combatSeeInvisible() end, self.TOOLTIP_VISION_SEE_INVISIBLE)
			local esp = {}
			for _, actor in ipairs({player, cmp}) do
				if actor.esp_all and actor.esp_all ~= 0 then esp.all = true end
				for key, v in pairs(actor.esp or {}) do if v and v ~= 0 then esp[key] = true end end
			end
			if next(esp) then
				add4(mtr("Telepathy range", "心灵感应范围") .. ": " .. compare(player, cmp, "esp_range", "#00ff00#%d#LAST#"), self.TOOLTIP_ESP_RANGE)
				local keys = {}
				for key in pairs(esp) do keys[#keys + 1] = key end
				table.sort(keys)
				for _, key in ipairs(keys) do
					local function coverage(a)
						local v = key == "all" and a.esp_all or (a.esp and a.esp[key])
						return v and v ~= 0
					end
					local color = "#GOLD#"
					if cmp and not coverage(cmp) then color = "#LIGHT_GREEN#"
					elseif not coverage(player) then color = "#RED#" end
					local name = key == "all" and mtr("All", "全部") or (string.ttype and string.ttype(key, "entity") or key)
					add4(mtr("ESP", "感应") .. ": " .. color .. name .. "#LAST#", key == "all" and self.TOOLTIP_ESP_ALL or self.TOOLTIP_ESP)
				end
			end

			-- Give long effect lists the spare space below speeds.
			if num_cols == 4 and effects_end > 0 and #wrapSheetRows(cols[4], col_w, self.font)*fh > self._mobile_desc_h then
				for i = 1, effects_end do cols[2][#cols[2]+1] = table.remove(cols[4], 1) end
			end
		end

	elseif kind == "attack" then
		-- Match weapons by hand and slot, including the simulated offhand of a double weapon.
		local function weapons(actor)
			local slots = {main = {}, off = {}, psi = {}}
			if not actor or not actor.getInven then return slots end
			local main = actor:getInven(actor.INVEN_MAINHAND) or {}
			local off = actor:getInven(actor.INVEN_OFFHAND) or {}
			local disabled = actor:attr("disarmed")
			local dual
			local function slot(name, id, mode, index)
				-- The temporary psionic increment can leave zero on success or remain set on error.
				local psionic = mode == "psionic"
				local prior = rawget(actor, "use_psi_combat")
				local stats = MobileMonsterInfo.withZeroRngCanSee(actor, function()
					return actor:getCombatStats(mode, id, index)
				end)
				if psionic then rawset(actor, "use_psi_combat", prior) end
				if type(stats) ~= "table" then return end
				local obj = mode ~= "barehand" and (stats.obj or (actor:getInven(id) or {})[index])
				local details = {}
				if (not obj and mode == "barehand") or MobileMonsterInfo.isObjectIdentified(obj) then
					local proficiency = stats.talented or (stats.mean and stats.mean.talented)
					if obj and not disabled and obj.slot_forbid == "OFFHAND" then details[#details + 1] = mtr("Two-Handed", "双手") end
					if proficiency then details[#details + 1] = sheetPlainText(_t(proficiency, "entity combat talented")) end
				end
				if (mode == "mainhand" and #main > 1) or (mode == "offhand" and #off > 1) then
					name = name .. " " .. index
				end
				if #details > 0 then name = name .. " (" .. table.concat(details, ", ") .. ")" end
				return {name = name, stats = stats}
			end
			if #main == 0 or disabled then
				slots.main[1] = slot(mtr("Unarmed", "徒手"), actor.INVEN_MAINHAND, "barehand", 1)
			else
				for i, obj in ipairs(main) do
					if obj.double_weapon and not dual then dual = i end
					slots.main[i] = slot(mtr("Main Hand", "主手"), actor.INVEN_MAINHAND, "mainhand", i)
				end
			end
			for i = 1, #off do
				local name = mtr("Offhand", "副手") .. (disabled and mtr(" (disabled)", " (已禁用)") or "")
				slots.off[i] = slot(name, actor.INVEN_OFFHAND, "offhand", i)
			end
			if #off == 0 and dual then
				slots.off[1] = slot(mtr("Offhand-Dual Weapon", "副手双头武器"), actor.INVEN_MAINHAND, "offhand", dual)
			end
			if actor:getInven(actor.INVEN_PSIONIC_FOCUS) and actor:attr("psi_focus_combat") then
				slots.psi[1] = slot(mtr("Psionic Focus", "灵能焦点"), actor.INVEN_PSIONIC_FOCUS, "psionic", 1)
			end
			return slots
		end

		-- Col 1: Weapons (Main Hand / Offhand / Dual / Unarmed / Psionic Focus)
		local weapon_count = 0
		local function addCombatSlot(slot, old)
			local combat, prev = slot and slot.stats or {}, old and old.stats or {}
			if weapon_count == 1 then first_weapon_end = #cols[1] end
			weapon_count = weapon_count + 1
			add1("#LIGHT_BLUE#" .. (slot and slot.name or old.name .. mtr(" (removed)", " (已移除)")) .. "#LAST#")
			local function line(name, key, pct, tt, scale, speed_color)
				local cur, before = (combat[key] or 0) * (scale or 1), (prev[key] or 0) * (scale or 1)
				local col = speed_color and (cur >= 100 and "#LIGHT_GREEN#" or "#LIGHT_RED#") or nil
				add1(name .. ": " .. combatValue(cur, before, pct, false, col), tt)
			end
			line(mtr("Acc", "命中"), "atk", false, self.TOOLTIP_COMBAT_ATTACK)
			line(mtr("Dmg", "伤害"), "dmg", false, self.TOOLTIP_COMBAT_DAMAGE)
			if combat.block or prev.block then
				local block = combat.block and combat.block + (player:attr("block_bonus") or 0) or 0
				local prev_block = prev.block and prev.block + (cmp:attr("block_bonus") or 0) or 0
				add1(mtr("Block", "格挡") .. ": " .. combatValue(block, prev_block), self.TOOLTIP_COMBAT_BLOCK)
			end
			line(mtr("APR", "护甲穿透"), "apr", false, self.TOOLTIP_COMBAT_APR)
			line(mtr("Crit", "暴击"), "crit", true, self.TOOLTIP_COMBAT_CRIT)
			local mult = slot and 150 + (player.combat_critical_power or 0) + (combat.crit_power or 0) or 0
			local before = old and 150 + (cmp.combat_critical_power or 0) + (prev.crit_power or 0) or 0
			if (combat.crit_power or 0) ~= 0 or (prev.crit_power or 0) ~= 0 or (cmp and mult ~= before) then
				add1(mtr("Crit Mult", "暴击倍率") .. ": " .. combatValue(mult, before, true), self.TOOLTIP_INC_CRIT_POWER)
			end
			line(mtr("Atk Speed", "攻速"), "aspeed", true, self.TOOLTIP_COMBAT_SPEED, 100, true)
			if combat.archery or prev.archery then
				line(mtr("Range", "射程"), "range", false, self.TOOLTIP_ARCHERY_RANGE_SPEED)
				line(mtr("Projectile Speed", "弹速"), "mspeed", true, self.TOOLTIP_ARCHERY_RANGE_SPEED, 100)
			end
		end

		local slots, old = weapons(player), weapons(cmp)
		for _, hand in ipairs({"main", "off", "psi"}) do
			for _, i in ipairs(statKeys(slots[hand], old[hand])) do addCombatSlot(slots[hand][i], old[hand][i]) end
		end

		-- Keep casting speeds alongside their respective powers.
		add2("#LIGHT_BLUE#" .. mtr("Physical", "物理") .. "#LAST#")
		combatStat(add2, mtr("Phys Power", "物理强度"), "combatPhysicalpower", false, self.TOOLTIP_PHYSICAL_POWER)
		combatStat(add2, mtr("Phys Crit", "物理暴击"), "combatCrit", true, self.TOOLTIP_PHYSICAL_CRIT or self.TOOLTIP_COMBAT_CRIT)

		add2("#LIGHT_BLUE#" .. mtr("Magical", "法术") .. "#LAST#")
		combatStat(add2, mtr("Spellpower", "法术强度"), "combatSpellpower", false, self.TOOLTIP_SPELL_POWER)
		combatStat(add2, mtr("Spell Crit", "法术暴击"), "combatSpellCrit", true, self.TOOLTIP_SPELL_CRIT)
		local sp_cur = speedMethodPct(player, "combatSpellSpeed", "spell", "combat_spellspeed")
		local sp_prev = cmp and speedMethodPct(cmp, "combatSpellSpeed", "spell", "combat_spellspeed")
		add2(mtr("Spell Speed", "施法速度") .. ": " .. speedValue(sp_cur, sp_prev), self.TOOLTIP_SPELL_SPEED)
		add2(mtr("Spell Cooldown", "法术冷却") .. ": " .. combatValue((1 - (player.spell_cooldown_reduction or 0)) * 100,
			cmp and (1 - (cmp.spell_cooldown_reduction or 0)) * 100, true, true), self.TOOLTIP_SPELL_COOLDOWN)

		local mental_start = #cols[2] + 1
		add2("#LIGHT_BLUE#" .. mtr("Mental", "精神") .. "#LAST#")
		combatStat(add2, mtr("Mindpower", "精神强度"), "combatMindpower", false, self.TOOLTIP_MINDPOWER)
		combatStat(add2, mtr("Mind Crit", "精神暴击"), "combatMindCrit", true, self.TOOLTIP_MIND_CRIT)
		local mp_cur = speedMethodPct(player, "combatMindSpeed", "mind", "combat_mindspeed")
		local mp_prev = cmp and speedMethodPct(cmp, "combatMindSpeed", "mind", "combat_mindspeed")
		add2(mtr("Mind Speed", "精神速度") .. ": " .. speedValue(mp_cur, mp_prev), self.TOOLTIP_MIND_SPEED)

		if authorized and (type(player.combatSteampower) == "function" or (cmp and type(cmp.combatSteampower) == "function")) then
			add2("#LIGHT_BLUE#" .. mtr("Steam", "蒸汽") .. "#LAST#")
			combatStat(add2, mtr("Steampower", "蒸汽强度"), "combatSteampower", false, self.TOOLTIP_STEAM_POWER)
			if type(player.combatSteamCrit) == "function" or (cmp and type(cmp.combatSteamCrit) == "function") then
				combatStat(add2, mtr("Steam Crit", "蒸汽暴击"), "combatSteamCrit", true, self.TOOLTIP_STEAM_CRIT)
			end
			if type(player.combatSteamSpeed) == "function" or (cmp and type(cmp.combatSteamSpeed) == "function") then
				local st_cur = speedMethodPct(player, "combatSteamSpeed", "steam", "combat_steamspeed")
				local st_prev = cmp and speedMethodPct(cmp, "combatSteamSpeed", "steam", "combat_steamspeed")
				add2(mtr("Steam Speed", "蒸汽速度") .. ": " .. speedValue(st_cur, st_prev), self.TOOLTIP_STEAM_SPEED)
			end
		end

		-- Col 3: Damage Modifiers (Crit Mult, All damage, per-element, vs actor type)
		local function modValue(actor, tbl, key, method, project)
			local raw = tbl[key] or 0
			if project then
				if type(raw) == "table" then raw = raw.dam or 0 end
				if type(raw) ~= "number" or raw == 0 then return 0 end
				return safeNum(actor.damDesc, actor, key, raw) or raw
			end
			if not method or key == "all" then return raw end
			return safeNum(actor[method], actor, key) or (raw + (tbl.all or 0))
		end

		add3("#LIGHT_BLUE#" .. mtr("Damage Modifiers", "伤害加成") .. "#LAST#", self.TOOLTIP_INC_DAMAGE)
		add3(mtr("Crit Mult", "暴击倍率") .. ": " .. combatValue(150 + (player.combat_critical_power or 0),
			cmp and 150 + (cmp.combat_critical_power or 0), true), self.TOOLTIP_INC_CRIT_POWER)
		local function increase(cur, prev)
			return combatValue(cur, prev, true, false, nil, true)
		end
		local any_inc = false
		local inc_now, inc_prior = player.inc_damage or {}, cmp and cmp.inc_damage or {}
		for _, key in ipairs(statKeys(inc_now, inc_prior)) do
			local cur = modValue(player, inc_now, key, "combatGetDamageIncrease", false)
			local prev = cmp and modValue(cmp, inc_prior, key, "combatGetDamageIncrease", false) or 0
			if cur ~= 0 or prev ~= 0 then
				any_inc = true
				local lbl = key == "all" and mtr("All damage", "全伤害") or typeLabel(key)
				local tt = key == "all" and self.TOOLTIP_INC_DAMAGE_ALL or self.TOOLTIP_INC_DAMAGE
				add3(lbl .. ": " .. (key == "all" and combatValue(cur, prev, true) or increase(cur, prev)), tt)
			end
		end
		local act_now, act_prior = player.inc_damage_actor_type or {}, cmp and cmp.inc_damage_actor_type or {}
		for _, key in ipairs(statKeys(act_now, act_prior)) do
			local cur = act_now[key] or 0
			local prev = cmp and (act_prior[key] or 0) or 0
			if cur ~= 0 or prev ~= 0 then
				any_inc = true
				add3(typeLabel(key, true) .. ": " .. increase(cur, prev), self.TOOLTIP_INC_DAMAGE_ACTOR)
			end
		end
		if not any_inc then
			add3("#GREY#" .. mtr("No elemental bonuses", "无额外元素加成") .. "#LAST#", self.TOOLTIP_INC_DAMAGE)
		end

		-- Col 4: Penetration & On-Hit (Damage Penetration + Additional Melee/Ranged Damage)
		add4("#LIGHT_BLUE#" .. mtr("Damage Penetration", "抗性穿透") .. "#LAST#", self.TOOLTIP_RESISTS_PEN)
		local any_pen = false
		local pen_now, pen_prior = player.resists_pen or {}, cmp and cmp.resists_pen or {}
		for _, key in ipairs(statKeys(pen_now, pen_prior)) do
			local cur = modValue(player, pen_now, key, "combatGetResistPen", false)
			local prev = cmp and modValue(cmp, pen_prior, key, "combatGetResistPen", false) or 0
			if cur ~= 0 or prev ~= 0 then
				any_pen = true
				local lbl = key == "all" and mtr("All", "全穿透") or typeLabel(key)
				local tt = key == "all" and self.TOOLTIP_RESISTS_PEN_ALL or self.TOOLTIP_RESISTS_PEN
				add4(lbl .. ": " .. combatValue(cur, prev, true), tt)
			end
		end
		if not any_pen then
			add4("#GREY#" .. mtr("None", "无") .. "#LAST#", self.TOOLTIP_RESISTS_PEN)
		end

		local any_project = false
		local project_start = #cols[4] + 1
		local function addProjectSection(field, title, tt)
			local now, prior = player[field] or {}, cmp and cmp[field] or {}
			local shown = false
			for _, key in ipairs(statKeys(now, prior)) do
				local cur = modValue(player, now, key, nil, true)
				local prev = cmp and modValue(cmp, prior, key, nil, true) or 0
				if cur ~= 0 or prev ~= 0 then
					if not shown then
						add4("")
						add4("#LIGHT_BLUE#" .. title .. "#LAST#", tt)
						shown, any_project = true, true
					end
					add4(typeLabel(key) .. ": " .. combatValue(cur, prev, false), tt)
				end
			end
		end
		addProjectSection("melee_project", mtr("Additional Melee Damage", "近战附伤"), self.TOOLTIP_MELEE_PROJECT_INNATE)
		addProjectSection("ranged_project", mtr("Additional Ranged Damage", "远程附伤"), self.TOOLTIP_RANGED_PROJECT_INNATE)

		local function split(rows, start)
			local tail = {}
			for i = start, #rows do
				tail[#tail + 1], rows[i] = rows[i], nil
			end
			return tail
		end
		local speeds = add3
		if num_cols == 4 and not any_inc and not any_pen and not any_project then
			local modifiers, penetration = cols[3], cols[4]
			if weapon_count >= 2 then
				cols[2], cols[3] = split(cols[1], first_weapon_end + 1), cols[2]
				speeds = add4
			else
				cols[3] = split(cols[2], mental_start)
			end
			cols[4] = modifiers
			for _, row in ipairs(penetration) do cols[4][#cols[4]+1] = row end
			add4("#GREY#" .. mtr("No additional on-hit damage", "无额外附伤") .. "#LAST#")
		elseif num_cols == 1 and first_weapon_end then
			local tail = split(cols[1], first_weapon_end + 1)
			for _, row in ipairs(tail) do cols[2][#cols[2]+1] = row end
		end
		local speed_start = #cols[3] + 1
		speeds("#LIGHT_BLUE#" .. mtr("Speeds", "速度") .. "#LAST#")
		speedRows(speeds, true)
		-- A fifth column must relieve the right-hand sections. Weapons
		-- and powers can be tall independently of the modifier lists.
		local fifth_width = math.floor((iw - right_pad - 4 * gap) / 5)
		if num_cols == 4 and fifth_width >= math.max(138, 6 * fh) and (any_project or any_pen) then
			local mods = #wrapSheetRows(cols[3], col_w, self.font)
			local pen = #wrapSheetRows(cols[4], col_w, self.font)
			if math.max(mods, pen) * fh > self._mobile_desc_h then
				local source = pen >= mods and 4 or 3
				local count = source == 4 and #cols[4] or speed_start - 1
				if any_project or count >= 5 then
					layout(5)
					for _, row in ipairs(split(cols[3], speed_start)) do cols[2][#cols[2]+1] = row end
					if any_project then
						cols[5] = split(cols[4], project_start)
						cols[5][1] = {text="#LIGHT_BLUE#" .. mtr("On-Hit", "命中附加") .. "#LAST#"}
					else
						-- Without on-hit rows, continue the longer list under its own heading.
						cols[5] = split(cols[source], math.ceil(count / 2) + 1)
						table.insert(cols[5], 1, cols[source][1])
					end
				end
			end
		end

	elseif kind == "defence" or kind == "defense" then
		-- Col 1: Armor / Hardiness / Defense / Saves
		local armor_lbl = mtr("Light Armor", "轻甲")
		local function wears(fn)
			if type(fn) ~= "function" then return false end
			local ok, value = pcall(fn, player)
			return ok and value
		end
		if wears(player.hasMassiveArmor) then armor_lbl = mtr("Massive Armor", "板甲")
		elseif wears(player.hasHeavyArmor) then armor_lbl = mtr("Heavy Armor", "重甲") end
		add1("#LIGHT_BLUE#" .. armor_lbl .. "#LAST#")
		combatStat(add1, mtr("Armor", "护甲"), "combatArmor", false, self.TOOLTIP_ARMOR)
		combatStat(add1, mtr("Hardiness", "硬度"), "combatArmorHardiness", true, self.TOOLTIP_ARMOR_HARDINESS or self.TOOLTIP_ARMOR)
		combatStat(add1, mtr("Def", "闪避"), "combatDefense", false, self.TOOLTIP_DEFENSE, false, true)
		combatStat(add1, mtr("R.Def", "远闪"), "combatDefenseRanged", false, self.TOOLTIP_RDEFENSE or self.TOOLTIP_DEFENSE, false, true)
		combatStat(add1, mtr("Fatigue", "疲劳"), "combatFatigue", true, self.TOOLTIP_FATIGUE, true)
		combatStat(add1, mtr("Crit Reduction", "暴击减伤"), "combatCritReduction", true, self.TOOLTIP_CRIT_REDUCTION)
		combatStat(add1, mtr("Crit Shrug Off", "暴击规避"), "attr", true, self.TOOLTIP_CRIT_SHRUG, false, "ignore_direct_crits")

		local res = model.resists
		local prior = cmp and MobileMonsterInfo.extractResists(cmp) or {}
		local sparse = num_cols == 4
		for _, field in ipairs{"affinities", "flat_armor", "retaliation"} do
			if #res[field] > 0 or prior[field] and #prior[field] > 0 then sparse = false end
		end
		local general, specific, now, old = {}, {}, {}, {}
		for _, im in ipairs(model.immunities.all) do now[im.id] = im end
		if cmp then
			for _, im in ipairs(MobileMonsterInfo.extractImmunities(cmp).all) do old[im.id] = im end
		end
		for _, id in ipairs(statKeys(now, old)) do
			local im = now[id] or old[id]
			local group = im.general and general or specific
			group[#group+1] = im
		end

		-- Col 2: Damage Resistances (cur/cap)
		add2("#LIGHT_BLUE#" .. mtr("Resistances (cur/cap)", "伤害抗性 (当前/上限)") .. "#LAST#", self.TOOLTIP_RESIST_DAMAGE)
		local resistRows = add2
		local function resistance(label, cur, prev, cap, old_cap, tt, active)
			if not active and cur == 0 and prev == 0 and (not cmp or cap == old_cap) then return end
			resistRows(label .. ": " .. combatValue(cur, prev, true) .. " / " .. combatValue(cap, old_cap, true), tt)
		end

		-- Compare before rounding. The tactical overview rounds to whole percents.
		local r, old_r = player.resists or {}, cmp and cmp.resists or {}
		local caps, old_caps = player.resists_cap or {}, cmp and cmp.resists_cap or {}
		local function capped(label, key, default, tt)
			local cap, old_cap = caps[key] or default, old_caps[key] or default
			resistance(label, math.min(r[key] or 0, cap), math.min(old_r[key] or 0, old_cap), cap, old_cap, tt, key == "all")
		end
		capped(mtr("All", "全抗"), "all", 100, self.TOOLTIP_RESIST_ALL)
		capped("#SALMON#" .. mtr("Absolute", "绝对") .. "#LAST#", "absolute", 70, self.TOOLTIP_RESIST_ABSOLUTE)
		local function speedResist(a)
			if not a or not a:attr("speed_resist") then return nil end
			return 100 - 100 * util.bound((a.global_speed or 1) * (a.movement_speed or 1), 1 - (a.speed_resist_cap or 70) / 100, 1)
		end
		local speed, old_speed = speedResist(player), speedResist(cmp)
		if speed or old_speed then
			resistance("#SALMON#" .. mtr("Speed Res", "速度抗性") .. "#LAST#", speed or 0, old_speed or 0,
				player.speed_resist_cap or 70, cmp and cmp.speed_resist_cap or 70, self.TOOLTIP_RESIST_SPEED, true)
		end
		-- Move all typed and actor-type resistances as one group when there
		-- are no specific immunities or defensive extras for the fourth column.
		if sparse and #specific == 0 then
			resistRows = function(text, tt)
				if #cols[4] == 0 then add4("#LIGHT_BLUE#" .. mtr("Typed Resistances", "分类抗性") .. "#LAST#", self.TOOLTIP_RESIST_DAMAGE) end
				add4(text, tt)
			end
		end
		local function typedResist(actor, values, dt, cap)
			return safeNum(actor.combatGetResist, actor, dt) or math.min(cap, (values[dt] or 0) + (values.all or 0))
		end
		for _, dt in ipairs(statKeys(r, old_r, caps, old_caps)) do
			if dt ~= "all" and dt ~= "absolute" then
				local cap = (caps.all or 0) + (caps[dt] or 0)
				local old_cap = (old_caps.all or 0) + (old_caps[dt] or 0)
				resistance(typeLabel(dt), typedResist(player, r, dt, cap), cmp and typedResist(cmp, old_r, dt, old_cap) or 0,
					cap, old_cap, self.TOOLTIP_RESIST)
			end
		end
		local by_type, old_type = player.resists_actor_type or {}, cmp and cmp.resists_actor_type or {}
		for _, key in ipairs(statKeys(by_type, old_type)) do
			resistance(typeLabel(key, true), by_type[key] or 0, old_type[key] or 0,
				player.resists_cap_actor_type or 100, cmp and cmp.resists_cap_actor_type or 100, self.TOOLTIP_RESIST_DAMAGE_ACTOR)
		end

		-- Reflow complete groups only. With no general immunities, give saves
		-- their own column and keep specific immunities together on the right.
		local saves = sparse and #general == 0 and add3 or add1
		if sparse and #general > 0 and #specific == 0 and #cols[4] == 0 then saves = add4 end
		if saves == add1 then add1("") end
		saves("#LIGHT_BLUE#" .. mtr("Saves", "豁免") .. "#LAST#", self.TOOLTIP_SAVES)
		local function save(label, method, tt)
			local cur = safeNum(player[method], player, true)
			local prev = cmp and safeNum(cmp[method], cmp, true)
			if cur then saves(label .. ": " .. combatValue(math.floor(cur), prev and math.floor(prev)), tt) end
		end
		save(mtr("Phys", "物理"), "combatPhysicalResist", self.TOOLTIP_PHYS_SAVE)
		save(mtr("Spell", "法术"), "combatSpellResist", self.TOOLTIP_SPELL_SAVE)
		save(mtr("Mental", "精神"), "combatMentalResist", self.TOOLTIP_MENTAL_SAVE)

		local function immunities(add, rows, title)
			if title then add("#LIGHT_BLUE#" .. title .. "#LAST#", self.TOOLTIP_STATUS_IMMUNE) end
			for _, im in ipairs(rows) do
				local id = im.id
				local tt = self.immune_tooltips[id .. "_immune"] or "TOOLTIP_SPECIFIC_IMMUNE"
				local label = im.label
				if im.general then label = (id == "negative_status_effect" and "#GOLD#" or "#ORANGE#") .. label .. "#LAST#" end
				add(label .. ": " .. combatValue(now[id] and now[id].pct or 0, old[id] and old[id].pct or 0, true),
					self[tt] or self.TOOLTIP_STATUS_IMMUNE)
			end
		end
		local title = mtr("Status Immunities", "状态免疫")
		if saves ~= add3 then immunities(add3, general, title) end
		if sparse and #specific > 0 then
			immunities(add4, specific, #general > 0 and mtr("Specific Immunities", "特定免疫") or title)
		else
			immunities(add3, specific)
		end
		if #general + #specific == 0 then
			local empty = #cols[4] == 0 and sparse and add4 or add3
			empty("#GREY#" .. mtr("No status immunities", "无状态免疫") .. "#LAST#")
		end

		local function extra(field, title, tt)
			local current, previous = {}, {}
			for _, row in ipairs(res[field]) do current[row.type] = row end
			for _, row in ipairs(prior[field] or {}) do previous[row.type] = row end
			if not next(current) and not next(previous) then
				if field == "retaliation" then
					add4("#LIGHT_BLUE#" .. title .. "#LAST#", tt)
					add4(mtr("None", "无"), tt)
				end
				return
			end
			add4("#LIGHT_BLUE#" .. title .. "#LAST#", tt)
			local function effective(rows, key)
				local row = rows[key] or field ~= "retaliation" and rows.all
				return row and row.value or 0
			end
			for _, key in ipairs(statKeys(current, previous)) do
				local row = current[key] or previous[key]
				local value = combatValue(effective(current, key), effective(previous, key), field == "affinities" or row.chance)
				if row.description then value = value .. " " .. row.description end
				add4(typeLabel(key) .. ": " .. value, field == "affinities" and key == "all" and self.TOOLTIP_AFFINITY_ALL or tt)
			end
		end
		extra("affinities", mtr("Damage Affinities", "伤害吸收"), self.TOOLTIP_AFFINITY)
		extra("flat_armor", mtr("Flat Armor", "固定减伤"), self.TOOLTIP_FLAT_RESIST)
		extra("retaliation", mtr("Melee Retaliation", "近战反伤"), self.TOOLTIP_ON_HIT_DAMAGE)
	end

	local function trimTrailingBlank(rows)
		while #rows > 0 and rows[#rows].text == "" do
			rows[#rows] = nil
		end
	end
	for i = 1, 4 do trimTrailingBlank(cols[i]) end

	local function appendCol(dst, src)
		if #src == 0 then return end
		if #dst > 0 and dst[#dst].text ~= "" then
			dst[#dst + 1] = { text = "" }
		end
		for _, row in ipairs(src) do
			dst[#dst + 1] = row
		end
	end

	local display_cols = {}
	if kind == "talents" or num_cols >= 4 then
		display_cols = cols
	elseif num_cols == 2 then
		local left, right = {}, {}
		appendCol(left, cols[1])
		appendCol(left, cols[3])
		appendCol(right, cols[2])
		appendCol(right, cols[4])
		display_cols = { left, right }
	else
		local merged = {}
		local order = kind == "general" and authorized and {1,3,2,4} or {1,2,3,4}
		for _, i in ipairs(order) do appendCol(merged, cols[i]) end
		display_cols = { merged }
	end

	local max_rows = 1
	for i = 1, num_cols do
		display_cols[i] = wrapSheetRows(display_cols[i], col_w, self.font)
		if #display_cols[i] > max_rows then max_rows = #display_cols[i] end
	end

	-- Resize SurfaceZone vertically to exact rendered content height with content_w == self.iw (ZERO horizontal scroll!)
	local view_h = self._mobile_view_h or self._mobile_desc_h or fh
	local need_h = math.max(view_h, max_rows * fh)
	self.c_desc.content_w = iw
	self.c_desc.content_h = need_h
	local cur_sw, cur_sh = 0, 0
	if self.c_desc.s then
		if type(self.c_desc.s.getSize) == "function" then
			local ok_sz, sw0, sh0 = pcall(self.c_desc.s.getSize, self.c_desc.s)
			if ok_sz and type(sw0) == "number" and type(sh0) == "number" then
				cur_sw, cur_sh = sw0, sh0
			end
		else
			cur_sw = self.c_desc.s.w or 0
			cur_sh = self.c_desc.s.h or 0
		end
	end
	if cur_sw ~= iw or cur_sh < need_h then
		local surf_scale = (type(config) == "table" and config.settings and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1) and config.settings.screen_zoom or nil
		if surf_scale then
			self.c_desc.s = core.display.newSurface(iw, need_h, surf_scale)
		else
			self.c_desc.s = core.display.newSurface(iw, need_h)
		end
		self.c_desc.texture, self.c_desc.texture_w, self.c_desc.texture_h = self.c_desc.s:glTexture()
	end

	local s = self.c_desc.s
	s:erase(0, 0, 0, 0)

	local function renderCol(rows, cx, max_px)
		local cy = 0
		for _, row in ipairs(rows) do
			if row.text ~= "" then
				local r1, r2, r3, tw, th, dx, dy = s:drawColorStringBlended(self.font, row.text, cx, cy, 255, 255, 255, true)
				if row.action then
					self:mouseClick(row.action, nil, r1, r2, r3, math.min(max_px, tw or max_px), th or fh, dx or cx, dy or cy)
				elseif row.tooltip then
					local hit_w = math.min(max_px, tw or max_px)
					self:mouseTooltip(row.tooltip, r1, r2, r3, hit_w, th or fh, dx or cx, dy or cy, row.detail_title)
				end
			end
			cy = cy + fh
		end
	end

	for i = 1, num_cols do
		renderCol(display_cols[i], col_xs[i], col_w)
	end

	self.c_desc:update()
	self.changed = false
end

function _M:drawDialog(kind, actor_to_compare)
	if self.is_mobile then
		return self:drawMobileDialog(kind, actor_to_compare)
	end
--game.log("Drawing dialog for %s(%s vs %s)", self.actor.name, tostring(self.actor), actor_to_compare)
	self.c_desc.mouse:reset()
	self.c_desc.key:reset()

	local player = self.actor
	local s = self.c_desc.s

	s:erase(0,0,0,0)

	local h = 0
	local w = 0

	local text = ""
	local dur_text = ""

	if player.__te4_uuid and profile.auth and profile.auth.drupid and not config.settings.disable_all_connectivity and config.settings.tome.upload_charsheet then
		local path = "https://te4.org/characters/"..profile.auth.drupid.."/tome/"..player.__te4_uuid
		local LinkTxt = ("Online URL: #LIGHT_BLUE##{underline}#%s#{normal}#"):tformat(path)
		local Link_w, Link_h = self.font:size(LinkTxt)
		h = self.c_desc.h - Link_h
		w = (self.c_desc.w - Link_w) * 0.5
		self:mouseLink(path, _t"You can find your character sheet online", s:drawColorStringBlended(self.font, LinkTxt, w, h, 255, 255, 255, true))
	end

	local compare_fields = function(item1, item2, field, outformat, diffoutformat, mod, isinversed, nobracets, ...)
		mod = mod or 1
		isinversed = isinversed or false
		local ret = tstring{}
		local added = 0
		local add = false
		local value
		if type(field) == "function" then
			value = field(item1, ...)
		else
			value = item1[field]
		end
		ret:add(outformat:format((value or 0) * mod))

		if value then
			add = true
		end

		local value2
		if item2 then
			if type(field) == "function" then
				value2 = field(item2, ...)
			else
				value2 = item2[field]
			end
		end

		if value and value2 and value2 ~= value then
			if added == 0 and not nobracets then
				ret:add(" (")
			elseif added > 1 then
				ret:add(" / ")
			end
			added = added + 1
			add = true

			if isinversed then
				ret:add(value2 < value and {"color","RED"} or {"color","LIGHT_GREEN"}, diffoutformat:format(((value or 0) - value2) * mod), {"color", "LAST"})
			else
				ret:add(value2 > value and {"color","RED"} or {"color","LIGHT_GREEN"}, diffoutformat:format(((value or 0) - value2) * mod), {"color", "LAST"})
			end
		end
		if added > 0 and not nobracets then
			ret:add(")")
		end
		if add then
			return ret:toString()
		end
		return nil
	end

	local compare_table_fields = function(item1, item2, field, outformat, text, kfunct, mod, isinversed)
		mod = mod or 1
		isinversed = isinversed or false
		local ret = tstring{}
		local added = 0
		local add = false
		ret:add(text)
		local tab = {}
		if item1[field] then
			for k, v in pairs(item1[field]) do
				tab[k] = {}
				tab[k][1] = v
			end
		end
		if item2[field] then
			for k, v in pairs(item2[field]) do
				tab[k] = tab[k] or {}
				tab[k][2] = v
			end
		end
		local count1 = 0
		for k, v in pairs(tab) do
			local count = 0
			if isinversed then
				ret:add(("%s"):format((count1 > 0) and " / " or ""), (v[1] or 0) > 0 and {"color","RED"} or {"color","LIGHT_GREEN"}, outformat:format((v[1] or 0)), {"color","LAST"})
			else
				ret:add(("%s"):format((count1 > 0) and " / " or ""), (v[1] or 0) < 0 and {"color","RED"} or {"color","LIGHT_GREEN"}, outformat:format((v[1] or 0)), {"color","LAST"})
			end
			count1 = count1 + 1
			if v[1] then
				add = true
			end
			for kk, vv in pairs(v) do
				if kk > 1 and (v[1] or 0) ~= vv then
					if count == 0 then
						ret:add("(")
					elseif count > 0 then
						ret:add(" / ")
					end
					if isinversed then
						ret:add((v[1] or 0) > vv and {"color","RED"} or {"color","LIGHT_GREEN"}, outformat:format((v[1] or 0) - vv), {"color","LAST"})
					else
						ret:add((v[1] or 0) < vv and {"color","RED"} or {"color","LIGHT_GREEN"}, outformat:format((v[1] or 0) - vv), {"color","LAST"})
					end
					add = true
					count = count + 1
				end
			end
			if count > 0 then
				ret:add(")")
			end
			ret:add(kfunct(k))
		end

		if add then
			return ret:toString()
		end
		return nil
	end

	if kind == "general" then
		local cur_exp, max_exp = player.exp, player:getExpChart(player.level+1)
		h = 0
		w = 0
		s:drawStringBlended(self.font, _t"Sex  : "..((player.descriptor and _t(player.descriptor.sex)) or (player.female and _t"Female" or _t"Male")), w, h, 0, 200, 255, true) h = h + self.font_h
		s:drawStringBlended(self.font, (player.descriptor and _t"Race : " or _t"Type : ")..((player.descriptorDisplayName and _t(player:descriptorDisplayName("subrace") or "", "birth descriptor name")) or _t(player.type, "entity type"):capitalize()), w, h, 0, 200, 255, true) h = h + self.font_h
		local class_evo = ""
		if player.descriptor and player.descriptor.class_evolution then class_evo = " ("..player.descriptor.class_evolution..")" end
		s:drawStringBlended(self.font, (player.descriptor and _t"Class: " or _t"Stype: ")..((player.descriptorDisplayName and _t(player:descriptorDisplayName("subclass") or "", "birth descriptor name")) or _t(player.subtype, "entity subtype"):capitalize())..class_evo, w, h, 0, 200, 255, true)
		if player:attr("forbid_arcane") then
			local follow = (player.faction == "zigur" or player:attr("zigur_follower")) and _t"Zigur follower" or _t"Antimagic adherent"
			self:mouseTooltip(self.TOOLTIP_ANTIMAGIC_USER, s:drawColorStringBlended(self.font, "#ORCHID#"..follow, w+200, h, 255, 255, 255, true))
		end

		if player.randventurer_seed then
			local text = ("- Seed: #LIGHT_STEEL_BLUE#%s"):tformat(player.randventurer_seed)
			h = h + self.font_h
			self:mouseClick(function() core.key.setClipboard(player.randventurer_seed) Dialog:simplePopup("Wanderer Seed", "Copied to clipboard!") end, _t"Click to copy to clipboard. You can share the wanderer seed with your friends, this way they can play with the same set of talents.", s:drawColorStringBlended(self.font, text, w, h, 255, 255, 255, true))
		end

		h = h + self.font_h
		s:drawStringBlended(self.font, _t"Size : "..(player:TextSizeCategory():capitalize()), w, h, 0, 200, 255, true) h = h + self.font_h
		h = h + self.font_h
		self:mouseTooltip(self.TOOLTIP_LEVEL, s:drawColorStringBlended(self.font,  ("Level: #00ff00#%d"):tformat(player.level), w, h, 255, 255, 255, true)) h = h + self.font_h
		self:mouseTooltip(self.TOOLTIP_LEVEL, s:drawColorStringBlended(self.font, ("Exp  : #00ff00#%2d%%"):tformat(100 * cur_exp / max_exp), w, h, 255, 255, 255, true)) h = h + self.font_h
		self:mouseTooltip(self.TOOLTIP_GOLD, s:drawColorStringBlended(self.font, ("Gold : #00ff00#%0.2f"):tformat(player.money), w, h, 255, 255, 255, true)) h = h + self.font_h

		h = h + self.font_h

		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Resources:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, "max_life", "%d", _t"%+.0f max")
		if player.die_at ~=  0 or (actor_to_compare and actor_to_compare.die_at ~=0) then 
			text = text .. " #a08080#[" .. compare_fields(player, actor_to_compare, "die_at", _t"die:%+d","%+.0f", 1, true) .. "]"
		end
		self:mouseTooltip(self.TOOLTIP_LIFE, s:drawColorStringBlended(self.font, ("#c00000#Life    : #00ff00#%d/%s"):tformat(player.life, text), w, h, 255, 255, 255, true)) h = h + self.font_h

		-- general resources
		for res, res_def in ipairs(player.resources_def) do
			local rname = res_def.short_name
			local val_text, reg_text
			if not res_def.hidden_resource and player:knowTalent(res_def.talent) then
				local status_text = table.get(res_def.CharacterSheet, "status_text") or res_def.status_text
				if status_text then --use resource specific status text if available
					val_text = status_text(player, actor_to_compare, compare_fields)
				else -- generate std. status text
					local show_min = not player[res_def.getMaxFunction](player) and player[res_def.getMinFunction](player)
					text = compare_fields(player, actor_to_compare, function(act) return act[show_min and res_def.getMinFunction or res_def.getMaxFunction](act) or 0 end, "%d", "%+.0f "..(show_min and _t"min" or _t"max"), nil, show_min)
					val_text = ("%d/%s"):format(player[res_def.getFunction](player), text)
				end
				local tt = self["TOOLTIP_"..rname:upper()] or ([[#GOLD#%s#LAST#
%s]]):format(res_def.name, res_def.description or _t"No Description")

				-- display regen property if present
				if (player[res_def.regen_prop] and player[res_def.regen_prop] ~= 0) or (actor_to_compare and actor_to_compare[res_def.regen_prop] and actor_to_compare[res_def.regen_prop] ~= 0) then
					local _, reg_fmt = string.limit_decimals(player[res_def.regen_prop], 3, "+")

					reg_text = compare_fields(player, actor_to_compare, function(act) return act[res_def.regen_prop] or 0 end, reg_fmt, reg_fmt, nil, res_def.invert_values)
					reg_text = ((player[res_def.regen_prop] or 0)*(res_def.invert_values and -1 or 1) >= 0 and "#LIGHT_GREEN#" or "#LIGHT_RED#")..reg_text.."#LAST#"
				end
				self:mouseTooltip(tt, s:drawColorStringBlended(self.font, ("%s%-8.8s: #00ff00#%s "):tformat(res_def.color or "#WHITE#", res_def.name, val_text), w, h, 255, 255, 255, true))
				if reg_text then
					tt = ([[#GOLD#%s Recovery/Depletion#LAST#
The amount of %s automatically gained or lost each turn.]]):tformat(res_def.name, res_def.name:lower())
					self:mouseTooltip(tt, s:drawColorStringBlended(self.font, " "..reg_text, self.w*.17, h, 255, 255, 255, true))
				end
				h = h + self.font_h
			end
		
		end
		-- special resources
		if player:getMaxFeedback() > 0 then
			text = compare_fields(player, actor_to_compare, "psionic_feedback_max", "%d", "%+.0f")
			local tt = self.TOOLTIP_FEEDBACK..("Current Feedback gain is %0.1f%% of damage taken."):tformat(player:callTalent(player.T_FEEDBACK_POOL, "getFeedbackRatio")*100)
			self:mouseTooltip(tt, s:drawColorStringBlended(self.font, ("#7fffd4#Feedback: #00ff00#%d/%s"):tformat(player:getFeedback(), text), w, h, 255, 255, 255, true))
			local decay_text = compare_fields(player, actor_to_compare, function(act) return act:getFeedbackDecay() end, (player:getFeedbackDecay() > 0 and "#LIGHT_RED#" or "#LIGHT_GREEN#").."%+0.1f", "%+.1f", -1, true)
			if decay_text then
				self:mouseTooltip(tt, s:drawColorStringBlended(self.font, " "..decay_text, self.w*.17, h, 255, 255, 255, true)) 
			end
			h = h + self.font_h
		end
		-- could put a hook here for any really strange resources
		
-- Note: color codes confusing %xs format 

		h = 0
		w = self.w * 0.25
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Speeds:", w, h, 255, 255, 255, true) h = h + self.font_h
		local color = player.global_speed
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, "global_speed", color.."%.1f%%", "%+.1f%%",100)
		self:mouseTooltip(self.TOOLTIP_SPEED_GLOBAL,   s:drawColorStringBlended(self.font, ("Global speed  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = 1/player:getSpeed("movement")
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor) return (1/actor:getSpeed("movement")) end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_SPEED_MOVEMENT, s:drawColorStringBlended(self.font, ("Movement speed: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = 1/player:getSpeed("spell")
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 1/actor:getSpeed("spell") end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_SPEED_SPELL,    s:drawColorStringBlended(self.font, ("Spell speed   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		color = 1/player:getSpeed("weapon")
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 1/actor:getSpeed("weapon") end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_SPEED_ATTACK,   s:drawColorStringBlended(self.font, ("Attack speed  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = 1/player:getSpeed("mind")
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 1/actor:getSpeed("mind") end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_SPEED_MENTAL,   s:drawColorStringBlended(self.font, ("Mental speed  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		h = h + self.font_h
		if player.died_times then
			text = compare_fields(player, actor_to_compare, function(actor) return #actor.died_times end, "%3d", "%+.0f")
			self:mouseTooltip(self.TOOLTIP_LIVES, s:drawColorStringBlended(self.font, ("Times died     : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true))
			if player:attr("blood_life") then
				self:mouseTooltip(self.TOOLTIP_BLOOD_LIFE, s:drawColorStringBlended(self.font, _t"#DARK_RED#Blood of Life", w+200, h, 255, 255, 255, true))
			end
			h = h + self.font_h
		end
		if player.easy_mode_lifes then
			text = compare_fields(player, actor_to_compare, "easy_mode_lifes", "%3d", "%+.0f")
			self:mouseTooltip(self.TOOLTIP_LIVES, s:drawColorStringBlended(self.font,   ("Lives left     : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		color = player.healing_factor
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor) return util.bound((actor.healing_factor or 1), 0, actor.healing_factor_max or 2.5) end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_HEALING_MOD, s:drawColorStringBlended(self.font, ("Healing mod.   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = player.life_regen
		color = color >= 0 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, "life_regen", color.."%.1f", "%+.1f")
		self:mouseTooltip(self.TOOLTIP_LIFE_REGEN,  s:drawColorStringBlended(self.font, ("Life regen     : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor) return actor.life_regen * util.bound((actor.healing_factor or 1), 0, 2.5) end, "%.2f", "%+.2f")
		self:mouseTooltip(self.TOOLTIP_LIFE_REGEN,  s:drawColorStringBlended(self.font, ("(with heal mod): #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		h = h + self.font_h
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Vision:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, "lite", "%d", "%+.0f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_LITE,  s:drawColorStringBlended(self.font, ("Light radius   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, "sight", "%d", "%+.0f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_SIGHT,  s:drawColorStringBlended(self.font, ("Vision range   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, function(actor) return (actor:attr("infravision") or actor:attr("heightened_senses")) and math.max((actor.heightened_senses or 0), (actor.infravision or 0)) end, "%d", "%+.0f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_INFRA,  s:drawColorStringBlended(self.font, ("Heighten Senses: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, function(actor) return actor:attr("see_traps") and (actor:attr("see_traps") or 0) end, "%.1f", "%+.1f")
		if text then
			self:mouseTooltip(self.TOOLTIP_SEE_TRAPS,  s:drawColorStringBlended(self.font, ("Detect Traps   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, function(who) return who:attr("stealth") and who.stealth + (who:attr("inc_stealth") or 0) end, "%.1f", "%+.1f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_STEALTH,  s:drawColorStringBlended(self.font, ("Stealth        : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, function(actor) return actor:combatSeeStealth() end, "%.1f", "%+.1f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_SEE_STEALTH,  s:drawColorStringBlended(self.font, ("See stealth    : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, "invisible", "%.1f", "%+.1f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_INVISIBLE,  s:drawColorStringBlended(self.font, ("Invisibility   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		text = compare_fields(player, actor_to_compare, function(actor) return actor:combatSeeInvisible() end, "%.1f", "%+.1f")
		if text then
			self:mouseTooltip(self.TOOLTIP_VISION_SEE_INVISIBLE,  s:drawColorStringBlended(self.font, ("See invisible  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end

		local any_esp = false
		local esps_compare = {}
		if actor_to_compare and actor_to_compare.esp_all and actor_to_compare.esp_all ~= 0 then
			esps_compare["All"] = {}
			esps_compare["All"][1] = v
			any_esp = true
		end
		if player.esp_all and player.esp_all ~= 0 then
			esps_compare["All"] = esps_compare["All"] or {}
			esps_compare["All"][2] = v
			any_esp = true
		end
		for type, v in pairs(actor_to_compare and (actor_to_compare.esp or {}) or {}) do
			if v ~= 0 then
				esps_compare[type] = {}
				esps_compare[type][1] = v
				any_esp = true
			end
		end
		for type, v in pairs(player.esp or {}) do
			if v ~= 0 then
				esps_compare[type] = esps_compare[type] or {}
				esps_compare[type][2] = v
				any_esp = true
			end
		end
		if any_esp then
			text = compare_fields(player, actor_to_compare, "esp_range", "%d", "%+.0f")
			if text then
				self:mouseTooltip(self.TOOLTIP_ESP_RANGE,  s:drawColorStringBlended(self.font, ("Telepathy range: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		-- player.forbid_arcane
		-- player.exp_mod
		-- player.can_breath[]

		h = 0
		w = self.w * 0.5

		self:mouseTooltip(self.TOOLTIP_STATS, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Stats:        Base/Current", w, h, 255, 255, 255, true)) h = h + self.font_h
		local print_stat = function(stat, name, tooltip)
			local StatVal = player:getStat(stat, nil, nil, true)
			local StatTxt = ""
			text = compare_fields(player, actor_to_compare, function(actor) return actor:getStat(stat, nil, nil, true) end, "", "%+.0f", 1, false, true)
			local text2 = compare_fields(player, actor_to_compare, function(actor) return actor:getStat(stat) end, "", "%+.0f", 1, false, true)

			local text3 = ("(%s / %s)"):format(text~="" and text or "0", text2~="" and text2 or "0")
			if text3 == "(0 / 0)" then
				text3 = ""
			end

			StatTxt = ("%s: #00ff00#%3d / %d#LAST#%s"):format(name, player:getStat(stat, nil, nil, true), player:getStat(stat), text3)

			self:mouseTooltip(tooltip, s:drawColorStringBlended(self.font, StatTxt, w, h, 255, 255, 255, true)) h = h + self.font_h
		end

		print_stat(self.actor.STAT_STR, ("%-12s"):format(Stats.stats_def[self.actor.STAT_STR].name:capitalize()), self.TOOLTIP_STR)
		print_stat(self.actor.STAT_DEX, ("%-12s"):format(Stats.stats_def[self.actor.STAT_DEX].name:capitalize()), self.TOOLTIP_DEX)
		print_stat(self.actor.STAT_CON, ("%-12s"):format(Stats.stats_def[self.actor.STAT_CON].name:capitalize()), self.TOOLTIP_CON)
		print_stat(self.actor.STAT_MAG, ("%-12s"):format(Stats.stats_def[self.actor.STAT_MAG].name:capitalize()), self.TOOLTIP_MAG)
		print_stat(self.actor.STAT_WIL, ("%-12s"):format(Stats.stats_def[self.actor.STAT_WIL].name:capitalize()), self.TOOLTIP_WIL)
		print_stat(self.actor.STAT_CUN, ("%-12s"):format(Stats.stats_def[self.actor.STAT_CUN].name:capitalize()), self.TOOLTIP_CUN)
		h = h + self.font_h

		local nb_inscriptions = 0
		for i = 1, player.max_inscriptions do if player.inscriptions[i] then nb_inscriptions = nb_inscriptions + 1 end end
		self:mouseTooltip(self.TOOLTIP_INSCRIPTIONS, s:drawColorStringBlended(self.font, ("#AQUAMARINE#Inscriptions (%d/%d)"):tformat(nb_inscriptions, player.max_inscriptions), w, h, 255, 255, 255, true)) h = h + self.font_h
		for i = 1, player.max_inscriptions do if player.inscriptions[i] then
			local t = player:getTalentFromId("T_"..player.inscriptions[i])
			local desc = player:getTalentFullDescription(t)
			self:mouseTooltip("#GOLD##{bold}#"..t.name.."#{normal}##WHITE#\n"..tostring(desc), s:drawColorStringBlended(self.font, ("#LIGHT_GREEN#%s"):format(t.name), w, h, 255, 255, 255, true)) h = h + self.font_h
		end end

		if any_esp then
			h = h + self.font_h
			self:mouseTooltip(self.TOOLTIP_ESP,  s:drawColorStringBlended(self.font, _t("Telepathy of: "), w, h, 255, 255, 255, true)) h = h + self.font_h
			if not esps_compare["All"] or not esps_compare["All"][2] or esps_compare["All"][2] == 0 then
				for type, v in pairs(esps_compare) do
					self:mouseTooltip(self.TOOLTIP_ESP,  s:drawColorStringBlended(self.font, ("%s%s "):format(v[2] and (v[1] and "#GOLD#" or "#00ff00#") or "#ff0000#", string.ttype(type, "entity"):capitalize()), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			else
				self:mouseTooltip(self.TOOLTIP_ESP_ALL,  s:drawColorStringBlended(self.font, ("%sAll "):tformat(esps_compare["All"][2] and (esps_compare["All"][1] and "#GOLD#" or "#00ff00#") or "#ff0000#"), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		h = 0
		w = self.w * 0.77
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Current effects:", w, h, 255, 255, 255, true) h = h + self.font_h
		for tid, act in pairs(player.sustain_talents) do
			if act then
				local t = player:getTalentFromId(tid)
				local desc = "#GOLD##{bold}#"..t.name.."#{normal}##WHITE#\n"..tostring(player:getTalentFullDescription(t))
				self:mouseTooltip(desc, s:drawColorStringBlended(self.font, ("#LIGHT_GREEN#%s"):format(player:getTalentFromId(tid).name), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
		for eff_id, p in pairs(player.tmp) do
			local e = player.tempeffect_def[eff_id]
			local desc = e.long_desc(player, p)
			if e.status == "detrimental" then
				self:mouseTooltip(desc, s:drawColorStringBlended(self.font, ("#LIGHT_RED#%s"):format(e.desc), w, h, 255, 255, 255, true)) h = h + self.font_h
			else
				self:mouseTooltip(desc, s:drawColorStringBlended(self.font, ("#LIGHT_GREEN#%s"):format(e.desc), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
	elseif kind=="attack" then
		h = 0
		w = 0

		-- display the combat (comparison) stats for a combat slot
		local function display_combat_stats(text, player, actor_to_compare, inven_id, type, item)
			local combat = player:getCombatStats(type, inven_id, item)
			if not combat then return end
			local combatc = actor_to_compare and actor_to_compare:getCombatStats(type, inven_id, item) or {}
			local color
			local weap_type = combat.talented or table.get(combat.mean, "talented")
			local text2 = (combat.obj and combat.obj.slot_forbid == "OFFHAND" and _t"Two-Handed, " or "")..(weap_type and _t(weap_type, "entity combat talented") or "")
			s:drawColorStringBlended(self.font, (text or _t"Weapon")..(weap_type and " ("..text2..")" or "")..":", w, h, 255, 255, 255, true) h = h + self.font_h

			text = compare_fields(player, actor_to_compare,
				function(actor, ...)
					return actor == actor_to_compare and combatc.atk or combat.atk
				end,
				"%3d", "%+.0f", 1, false, false, mean, dam)
			self:mouseTooltip(self.TOOLTIP_COMBAT_ATTACK, s:drawColorStringBlended(self.font, ("Accuracy     : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			text = compare_fields(player, actor_to_compare,
				function(actor, ...)
					return actor == actor_to_compare and combatc.dmg or combat.dmg
				end,
				"%3d", "%+.0f", 1, false, false, dam)
			self:mouseTooltip(self.TOOLTIP_COMBAT_DAMAGE, s:drawColorStringBlended(self.font, ("Damage       : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true))
			if combat.block then -- or combatc and combatc.block then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and ((combatc.block or 0) + (actor:attr("block_bonus") or 0)) or ((combat.block or 0) + (actor:attr("block_bonus") or 0)) end, "%3d", "%+.0f", 1, false, false, dam)
				self:mouseTooltip(self.TOOLTIP_COMBAT_BLOCK, s:drawColorStringBlended(self.font, ("Block : #00ff00#%s"):tformat(text), self.w*.14, h, 255, 255, 255, true))-- h = h + self.font_h
			end
			h = h + self.font_h

			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and combatc.apr or combat.apr end, "%3d", "%+.0f", 1, false, false, dam)
			self:mouseTooltip(self.TOOLTIP_COMBAT_APR,    s:drawColorStringBlended(self.font, ("APR          : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and combatc.crit or combat.crit end, "%3d%%", "%+.0f%%", 1, false, false, dam)
			self:mouseTooltip(self.TOOLTIP_COMBAT_CRIT,   s:drawColorStringBlended(self.font, ("Crit. chance : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			if combat.crit_power and combat.crit_power ~= 0 or combatc.crit_power and combatc.crit_power ~= 0 then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return 150 + (actor.combat_critical_power or 0) + (actor == actor_to_compare and combatc.crit_power or combat.crit_power) end, "%3d%%", "%+.0f%%", 1, false, false, dam)
				self:mouseTooltip(self.TOOLTIP_INC_CRIT_POWER,   s:drawColorStringBlended(self.font, ("Crit. power  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
			color = combat.aspeed
			color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and combatc.aspeed or combat.aspeed end, color.."%.1f%%", "%+.1f%%", 100, false, false, mean)
			self:mouseTooltip(self.TOOLTIP_COMBAT_SPEED,  s:drawColorStringBlended(self.font, ("Attack Speed : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			if combat.archery then -- display range and projectile speed
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and combatc.range or combat.range end, _t"range %2d", "%+d", 1, false, false, mean)
				local text2 = compare_fields(player, actor_to_compare, function(actor, ...) return actor == actor_to_compare and combatc.mspeed or combat.mspeed end, _t"speed %3d%%", "%+.0f%%", 100, false, false, dam)
				self:mouseTooltip(self.TOOLTIP_ARCHERY_RANGE_SPEED, s:drawColorStringBlended(self.font, ("Archery      : #00ff00#%s, %s"):tformat(text, text2), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		local color
		local mainhand = player:getInven(player.INVEN_MAINHAND)
		local double_weapon
		if mainhand and (#mainhand > 0) and not player:attr("disarmed") then
			for i, o in ipairs(player:getInven(player.INVEN_MAINHAND)) do
				if not double_weapon and o.double_weapon then double_weapon = i end
				display_combat_stats(_t"#LIGHT_BLUE#Main Hand", player, actor_to_compare, player.INVEN_MAINHAND, "mainhand", i) h = h + self.font_h
			end
		else -- Handle bare-handed combat
			display_combat_stats(_t"#LIGHT_BLUE#Unarmed", player, actor_to_compare, player.INVEN_MAINHAND, "barehand", 1) h = h + self.font_h
		end
		-- All weapons in off hands
		-- Most offhand attacks are with a damage penalty, that can be reduced by talents
		local count = 0
		if player:getInven(player.INVEN_OFFHAND) then
			for i, o in ipairs(player:getInven(player.INVEN_OFFHAND)) do
				count = count + 1
				display_combat_stats(("#LIGHT_BLUE#Offhand%s"):tformat(player:attr("disarmed") and _t" (disabled)" or ""), player, actor_to_compare, player.INVEN_OFFHAND, "offhand", i) h = h + self.font_h
			end
		end
		-- special case: double weapon in mainhand
		if double_weapon and count == 0 then
			display_combat_stats(("#LIGHT_BLUE#Offhand-Dual Weapon%s"):tformat(player:attr("disarmed") and _t" (disabled)" or ""), player, actor_to_compare, player.INVEN_MAINHAND, "offhand", double_weapon) h = h + self.font_h
		end
		-- Psionic Focus weapon if present (only 1 slot)
		if player:getInven(player.INVEN_PSIONIC_FOCUS) and player:attr("psi_focus_combat") then
			display_combat_stats(_t"#LIGHT_BLUE#Psionic Focus", player, actor_to_compare, player.INVEN_PSIONIC_FOCUS, "psionic", 1) h = h + self.font_h
		end

		h = 0
		w = self.w * 0.25
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Physical:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatPhysicalpower() end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_PHYSICAL_POWER, s:drawColorStringBlended(self.font, ("Phys. Power: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatCrit() end, "%d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_PHYSICAL_CRIT, s:drawColorStringBlended(self.font,  ("Crit. chance: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		h = h + self.font_h
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Magical:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatSpellpower() end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_SPELL_POWER, s:drawColorStringBlended(self.font, ("Spellpower  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatSpellCrit() end, "%d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_SPELL_CRIT, s:drawColorStringBlended(self.font,  ("Crit. chance: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = 1/player:combatSpellSpeed()
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 1/actor:combatSpellSpeed() end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_SPELL_SPEED, s:drawColorStringBlended(self.font, ("Spell speed : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return (1 - (actor.spell_cooldown_reduction or 0)) * 100 end, "%3d%%", "%+.0f%%", nil, true)
		self:mouseTooltip(self.TOOLTIP_SPELL_COOLDOWN  , s:drawColorStringBlended(self.font,   ("Spell cooldown: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		h = h + self.font_h
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Mental:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatMindpower() end, "%3d", "%+.0f")
		dur_text = ("%d"):format(math.floor(player:combatMindpower()/5))
		self:mouseTooltip(self.TOOLTIP_MINDPOWER, s:drawColorStringBlended(self.font, ("Mindpower: #00ff00#%s"):tformat(text, dur_text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatMindCrit() end, "%d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_MIND_CRIT, s:drawColorStringBlended(self.font,  ("Crit. chance: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		color = 1/player:combatMindSpeed()
		color = color >= 1 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 1/actor:combatMindSpeed() end, color.."%.1f%%", "%+.1f%%", 100)
		self:mouseTooltip(self.TOOLTIP_MIND_SPEED, s:drawColorStringBlended(self.font, ("Mind speed : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		-- Hook to display additional types of attack power
		local hd = {"CharacterSheet:Attack:power", player=player, actor_to_compare=actor_to_compare, h=h, w=w, s=s, compare_fields = compare_fields}
		if self:triggerHook(hd) then 
			w, h = hd.w, hd.h
		end
		
		h = 0
		w = self.w * 0.5

		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Damage Modifiers:", w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return 150 + (actor.combat_critical_power or 0) end, "%3d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_INC_CRIT_POWER  , s:drawColorStringBlended(self.font,   ("Critical mult.: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		if player.inc_damage.all and player.inc_damage.all ~= 0 or (actor_to_compare and actor_to_compare.inc_damage.all and actor_to_compare.inc_damage.all ~= 0) then
			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor.inc_damage and actor.inc_damage.all or 0 end, "%3d%%", "%+.0f%%")
			self:mouseTooltip(self.TOOLTIP_INC_DAMAGE_ALL, s:drawColorStringBlended(self.font, ("All damage    : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end

		-- Specific Damage type increases
		local all_damage = player.inc_damage.all and player.inc_damage.all or 0
		for i, t in pairs(DamageType.dam_def) do
			local valn = player.inc_damage[DamageType[t.type]] or 0
			local valo = actor_to_compare and actor_to_compare.inc_damage[DamageType[t.type]] or valn
			if valn~=0 or valo~=0 then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatGetDamageIncrease(DamageType[t.type]) end, "%+3d%%", "%+.0f%%")
				self:mouseTooltip(self.TOOLTIP_INC_DAMAGE, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		--Damage vs actor types
		if player.inc_damage_actor_type or actor_to_compare and actor_to_compare.inc_damage_actor_type then
			local types = {}
			if player.inc_damage_actor_type then table.merge(types, player.inc_damage_actor_type) end
			if actor_to_compare and actor_to_compare.inc_damage_actor_type then table.merge(types, actor_to_compare.inc_damage_actor_type) end
			for t, v in pairs(types) do
				local valn = player.inc_damage_actor_type and player.inc_damage_actor_type[t] or 0
				local valo = actor_to_compare and actor_to_compare.inc_damage_actor_type and actor_to_compare.inc_damage_actor_type[t] or 0
				if valn~=0 or valo~=0 then
					text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == player and valn or actor == actor_to_compare and valo or 0 end, "%+3d%%", "%+.0f%%")
					self:mouseTooltip(self.TOOLTIP_INC_DAMAGE_ACTOR, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format("#ORANGE#", _t"vs ".._t(t):capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			end
		end
		
		h = 0
		w = self.w * 0.75
		--Resist penetration
		text=_t[[#GOLD#Restance Penetration#LAST#
Ability to reduce opponent resistances to your damage]]
		self:mouseTooltip(text, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Damage penetration:", w, h, 255, 255, 255, true)) h = h + self.font_h
		
		if player.resists_pen.all then
			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor.resists_pen and actor.resists_pen.all or 0 end, "%3d%%", "%+.0f%%")
			
			self:mouseTooltip(self.TOOLTIP_RESISTS_PEN_ALL, s:drawColorStringBlended(self.font, ("All damage    : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		end

		for i, t in pairs(DamageType.dam_def) do
			local valn = player.resists_pen[DamageType[t.type]] or 0
			local valo = actor_to_compare and actor_to_compare.resists_pen[DamageType[t.type]] or 0
			if valn~=0 or valo~=0 then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatGetResistPen(DamageType[t.type]) end, "%3d%%", "%+.0f%%")
				self:mouseTooltip(self.TOOLTIP_RESISTS_PEN, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
		
		-- melee project
		if next(player.melee_project) or (actor_to_compare and next(actor_to_compare.melee_project)) then
			h = h + self.font_h
			self:mouseTooltip(self.TOOLTIP_MELEE_PROJECT_INNATE, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Additional Melee Damage:", w, h, 255, 255, 255, true)) h = h + self.font_h
			for i, t in pairs(DamageType.dam_def) do
				local valn = player.melee_project[DamageType[t.type]] and player:damDesc(t.type, player.melee_project[DamageType[t.type]]) or 0
				local valo = actor_to_compare and actor_to_compare.melee_project[DamageType[t.type]] and actor_to_compare:damDesc(t, actor_to_compare.melee_project[DamageType[t.type]]) or 0
				if valn~=0 or valo~=0 then
					text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == player and valn or actor == actor_to_compare and valo or 0 end, "%3d", "%+d")
					self:mouseTooltip(self.TOOLTIP_MELEE_PROJECT_INNATE, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			end
		end
		
		-- ranged project
		if next(player.ranged_project) or (actor_to_compare and next(actor_to_compare.ranged_project)) then
			h = h + self.font_h
			self:mouseTooltip(self.TOOLTIP_RANGED_PROJECT_INNATE, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Additional Ranged Damage:", w, h, 255, 255, 255, true)) h = h + self.font_h
			for i, t in pairs(DamageType.dam_def) do
				local valn = player.ranged_project[DamageType[t.type]] and player:damDesc(t.type, player.ranged_project[DamageType[t.type]]) or 0
				local valo = actor_to_compare and actor_to_compare.ranged_project[DamageType[t.type]] and actor_to_compare:damDesc(t, actor_to_compare.ranged_project[DamageType[t.type]]) or 0
				if valn~=0 or valo~=0 then
					text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == player and valn or actor == actor_to_compare and valo or 0 end, "%3d", "%+d")
					self:mouseTooltip(self.TOOLTIP_RANGED_PROJECT_INNATE, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			end
		end
		
	elseif kind=="defence" then
		h = 0
		w = 0

		local ArmorTxt = "#LIGHT_BLUE#"
		if player:hasHeavyArmor() then
			ArmorTxt = ArmorTxt.._t"Heavy armor"
		elseif player:hasMassiveArmor() then
			ArmorTxt = ArmorTxt.._t"Massive armor"
		else
			ArmorTxt = ArmorTxt.._t"Light armor"
		end

		ArmorTxt = ArmorTxt..":"

		s:drawColorStringBlended(self.font, ArmorTxt, w, h, 255, 255, 255, true) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatFatigue() end, "%3d%%", "%+.0f%%", 1, true)
		self:mouseTooltip(self.TOOLTIP_FATIGUE, s:drawColorStringBlended(self.font,           ("Fatigue         : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatArmorHardiness() end, "%3d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_ARMOR_HARDINESS,   s:drawColorStringBlended(self.font, ("Armor Hardiness : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatArmor() end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_ARMOR,   s:drawColorStringBlended(self.font,           ("Armor           : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatDefense(true) end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_DEFENSE, s:drawColorStringBlended(self.font,           ("Defense         : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatDefenseRanged(true) end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_RDEFENSE,s:drawColorStringBlended(self.font,           ("Ranged Defense  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatCritReduction()  end, "%d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_CRIT_REDUCTION,s:drawColorStringBlended(self.font,           ("Crit. Reduction : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:attr("ignore_direct_crits") or 0 end, "%d%%", "%+.0f%%")
		self:mouseTooltip(self.TOOLTIP_CRIT_SHRUG,s:drawColorStringBlended(self.font,           ("Crit. Shrug Off : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		h = h + self.font_h
		self:mouseTooltip(self.TOOLTIP_SAVES, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Saves:", w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return math.floor(actor:combatPhysicalResist(true)) end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_PHYS_SAVE,   s:drawColorStringBlended(self.font, ("Physical: #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return math.floor(actor:combatSpellResist(true)) end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_SPELL_SAVE,  s:drawColorStringBlended(self.font, ("Spell   : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
		text = compare_fields(player, actor_to_compare, function(actor, ...) return math.floor(actor:combatMentalResist(true)) end, "%3d", "%+.0f")
		self:mouseTooltip(self.TOOLTIP_MENTAL_SAVE, s:drawColorStringBlended(self.font, ("Mental  : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h

		-- Hook to display additional types of saves
		local hd = {"CharacterSheet:Defence:saves", player=player, actor_to_compare=actor_to_compare, h=h, w=w, s=s, compare_fields = compare_fields}
		if self:triggerHook(hd) then 
			w, h = hd.w, hd.h
		end
		
		h = 0
		w = self.w * 0.25
		-- Damage Resistance
		self:mouseTooltip(self.TOOLTIP_RESIST_DAMAGE, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Resistances   : base / cap:", w, h, 255, 255, 255, true)) h = h + self.font_h
		if player.resists.all or actor_to_compare and actor_to_compare.resists.all then
			local res = player.resists.all or 0
			local reso = actor_to_compare and actor_to_compare.resists.all or res
			if res ~= 0 or reso ~= 0 then
				local change = ""
				local cap = player.resists_cap.all or 100
				local capo = actor_to_compare and (actor_to_compare.resists_cap.all or 100) or cap
				res, reso = math.min(res, cap), math.min(reso, capo)
				if res ~= reso or cap ~= capo then
					local rdiff, capdiff = res-reso, cap-capo
					change = ("(%s%+3.0f%%#LAST#/%s%+3.0f%%#LAST#)"):format(rdiff>0 and "#LIGHT_GREEN#" or rdiff<0 and "#RED#" or "#GREY#", rdiff, capdiff>0 and "#LIGHT_GREEN#" or capdiff<0 and "#RED#" or "#GREY#", capdiff)
				end
				self:mouseTooltip(self.TOOLTIP_RESIST_ALL, s:drawColorStringBlended(self.font, ("%-14s: #00ff00#%3d%% / %3.0f%% %s"):format(_t"All", res, cap, change), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
		if player.resists.absolute or actor_to_compare and actor_to_compare.resists.absolute then
			local res = player.resists.absolute or 0
			local reso = actor_to_compare and actor_to_compare.resists.absolute or res
			if res ~= 0 or reso ~= 0 then
				local change = ""
				local cap = player.resists_cap.absolute or 70
				local capo = actor_to_compare and (actor_to_compare.resists_cap.absolute or 70) or cap
				res, reso = math.min(res, cap), math.min(reso, capo)
				if res ~= reso or cap ~= capo then
					local rdiff, capdiff = res-reso, cap-capo
					change = ("(%s%+3.0f%%#LAST#/%s%+3.0f%%#LAST#)"):format(rdiff>0 and "#LIGHT_GREEN#" or rdiff<0 and "#RED#" or "#GREY#", rdiff, capdiff>0 and "#LIGHT_GREEN#" or capdiff<0 and "#RED#" or "#GREY#", capdiff)
				end
				self:mouseTooltip(self.TOOLTIP_RESIST_ABSOLUTE, s:drawColorStringBlended(self.font, ("#SALMON#%-14s: #00ff00#%3d%% / %3.0f%% %s"):format(_t"Absolute", res, cap, change), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
		if player:attr("speed_resist") or actor_to_compare and actor_to_compare:attr("speed_resist") then
			local resfunc = function(actor, ...)
				if not (actor and actor:attr("speed_resist")) then return end
				return 100 - (util.bound(actor.global_speed * actor.movement_speed, 1-(actor.speed_resist_cap or 70)/100, 1)) * 100 
			end
			local res = resfunc(player)
			local reso = resfunc(actor_to_compare) or res
			local change = ""
			local cap = player.speed_resist_cap or 70
			local capo = actor_to_compare and (actor_to_compare.speed_resist_cap or 70) or cap
			if res ~= reso or cap ~= capo then
				local rdiff, capdiff = res-reso, cap-capo
				change = ("(%s%+3.0f%%#LAST#/%s%+3.0f%%#LAST#)"):format(rdiff>0 and "#LIGHT_GREEN#" or rdiff<0 and "#RED#" or "#GREY#", rdiff, capdiff>0 and "#LIGHT_GREEN#" or capdiff<0 and "#RED#" or "#GREY#", capdiff)
			end
			self:mouseTooltip(self.TOOLTIP_RESIST_SPEED, s:drawColorStringBlended(self.font, ("#SALMON#%-14s: #00ff00#%3d%% / %3.0f%% %s"):format(_t"Speed Res", res, cap, change), w, h, 255, 255, 255, true)) h = h + self.font_h
		end
		-- Resists vs specific damage types
		for i, t in pairs(DamageType.dam_def) do
			local res = player.resists[DamageType[t.type]] or 0
			local reso = actor_to_compare and actor_to_compare.resists[DamageType[t.type]] or res
			if res ~= 0 or reso ~= 0 then -- report restance type
				local res = player:combatGetResist(DamageType[t.type])
				local reso = actor_to_compare and actor_to_compare:combatGetResist(DamageType[t.type]) or res
				local cap = (player.resists_cap[DamageType[t.type]] or 0) + (player.resists_cap.all or 0)
				local capo = actor_to_compare and (actor_to_compare.resists_cap[DamageType[t.type]] or 0) + (actor_to_compare.resists_cap.all or 0) or cap
				local vals = ("%3.0f%% / %3.0f%%"):format(res, cap)
				local change = ""
				if res ~= reso or cap ~= capo then
					local rdiff = res-reso
					local capdiff = cap-capo
					change = ("(%s%+3.0f%%#LAST#/%s%+3.0f%%#LAST#)"):format(rdiff>0 and "#LIGHT_GREEN#" or rdiff<0 and "#RED#" or "#GREY#", rdiff, capdiff>0 and "#LIGHT_GREEN#" or capdiff<0 and "#RED#" or "#GREY#", capdiff)
				
				end
				self:mouseTooltip(self.TOOLTIP_RESIST, s:drawColorStringBlended(self.font, ("%s%-14s#LAST#: #00ff00#%3s %s"):format((t.text_color or "#WHITE#"), t.name:capitalize(), vals, change), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		--Resists vs actor types
		if player.resists_actor_type or actor_to_compare and actor_to_compare.resists_actor_type then
			local types = {}
			if player.resists_actor_type then table.merge(types, player.resists_actor_type) end
			if actor_to_compare and actor_to_compare.resists_actor_type then table.merge(types, actor_to_compare.resists_actor_type) end
			for t, v in pairs(types) do
				local res = table.get(player, "resists_actor_type", t) or 0
				local reso = table.get(actor_to_compare, "resists_actor_type", t) or res
				local cap = player.resists_cap_actor_type or 100
				local capo = actor_to_compare and actor_to_compare.resists_cap_actor_type or cap
				
				if res ~= 0 or reso ~= 0 then -- report resistances
					local vals = ("%3.0f%% /%3.0f%%"):format(res, cap)
					local change = ""
					if res ~= reso or cap ~= capo then
						local rdiff = res-reso
						local capdiff = cap-capo
						change = ("(%s%+.0f%%#LAST#/%s%+.0f%%#LAST#)"):format(rdiff>0 and "#LIGHT_GREEN#" or rdiff<0 and "#RED#" or "#GREY#", rdiff, capdiff>0 and "#LIGHT_GREEN#" or capdiff<0 and "#RED#" or "#GREY#", capdiff)
					end
					self:mouseTooltip(self.TOOLTIP_RESIST_DAMAGE_ACTOR, s:drawColorStringBlended(self.font, ("#ORANGE#vs %-11s#LAST#: #00ff00#%3s %s"):tformat(_t(t):capitalize(), vals, change), w, h, 255, 255, 255, true)) h = h + self.font_h

				end
			end
		end
		
		h = h + self.font_h
		--Damage Affinities
		s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Damage affinities:", w, h, 255, 255, 255, true) h = h + self.font_h

		if player.damage_affinity.all or (actor_to_compare and actor_to_compare.damage_affinity.all) then
			text = compare_fields(player, actor_to_compare, function(actor, ...) return actor.damage_affinity and actor.damage_affinity.all or 0 end, "%3d%%", "%+.0f%%")
			if text ~= "  0%" then
				self:mouseTooltip(self.TOOLTIP_AFFINITY_ALL, s:drawColorStringBlended(self.font, ("All damage    : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end

		for i, t in pairs(DamageType.dam_def) do
			local alln = player.damage_affinity.all or 0
			local allo = actor_to_compare and actor_to_compare.damage_affinity.all or 0
			local valn = player.damage_affinity[DamageType[t.type]] or 0
			local valo = actor_to_compare and actor_to_compare.damage_affinity[DamageType[t.type]] or 0
			if valn~=0 or valo~=0 then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == player and valn+alln or actor == actor_to_compare and valo+allo or 0 end, "%3d%%", "%+.0f%%")
				self:mouseTooltip(self.TOOLTIP_AFFINITY, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
			end
		end
		
		--Flat resists
		if player.flat_damage_armor and next(player.flat_damage_armor) then
			h = h + self.font_h
			s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Flat resistances:", w, h, 255, 255, 255, true) h = h + self.font_h

			if player.flat_damage_armor.all or (actor_to_compare and actor_to_compare.flat_damage_armor.all) then
				text = compare_fields(player, actor_to_compare, function(actor, ...) return actor:combatGetFlatResist("none") end, "%3d", "%+.0f")
				if text ~= "  0%" then
					self:mouseTooltip(self.TOOLTIP_FLAT_RESIST, s:drawColorStringBlended(self.font, ("All damage    : #00ff00#%s"):tformat(text), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			end

			for i, t in pairs(DamageType.dam_def) do if player.flat_damage_armor[DamageType[t.type]] and player.flat_damage_armor[DamageType[t.type]] ~= 0 then
				local valn = player:combatGetFlatResist(DamageType[t.type]) or 0
				local valo = actor_to_compare and actor_to_compare:combatGetFlatResist(DamageType[t.type]) or 0
				if valn~=0 or valo~=0 then
					text = compare_fields(player, actor_to_compare, function(actor, ...) return actor == player and valn or actor == actor_to_compare and valo or 0 end, "%3d", "%+.0f")
					self:mouseTooltip(self.TOOLTIP_FLAT_RESIST, s:drawColorStringBlended(self.font, ("%s%-20s: #00ff00#%s"):format((t.text_color or "#WHITE#"), t.name:capitalize().."#LAST#", text), w, h, 255, 255, 255, true)) h = h + self.font_h
				end
			end end
		end

		-- Status Immunities
		h = 0
		w = self.w * 0.52
		self:mouseTooltip(self.TOOLTIP_STATUS_IMMUNE, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Effect resistances:", w, h, 255, 255, 255, true)) h = h + self.font_h

		-- list the status immunities in pre-sorted order
		for i, immune_type in ipairs(self.immune_order) do
			local immune_attr = self.immune_types[immune_type]
			-- print("character sheet checking immune_type", immune_type, immune_attr)
			if player:attr(immune_attr) or actor_to_compare and actor_to_compare:attr(immune_attr) then
				local std = mod.class.Actor.StatusTypes[immune_type]
				text = compare_fields(player, actor_to_compare, function(actor, ...)
					local ok, chance
					if std then
						local ok, chance = actor:canBe(immune_type)
						return util.bound(100-(chance or 100), 0, 100)
					else
						return util.bound((actor:attr(immune_attr) or 0) * 100, 0, 100)
					end
				end,
				"%3d%%", "%+.0f%%", 1, false, false, self.immune_labels[immune_type] or immune_type:bookCapitalize())
				self:mouseTooltip(self[self.immune_tooltips[immune_attr] or "TOOLTIP_SPECIFIC_IMMUNE"], s:drawColorStringBlended(self.font, ("%-14s: #00ff00#%s"):format(self.immune_labels[immune_type] or immune_type:bookCapitalize(), text), w, h, 255, 255, 255, true))
				h = h + self.font_h
			end
		end
		
--[[ -- debugging previous immunity display
		for immune_type, immune_name in pairs(self.status_immunities) do
			text = compare_fields(player, actor_to_compare, function(actor, ...) return util.bound((actor:attr(...) or 0) * 100, 0, 100) end, "%3d%%", "%+.0f%%", 1, false, false, immune_type)
			if text ~= "  0%" then
				self:mouseTooltip(self[self.immune_tooltips[immune_type] or "TOOLTIP_SPECIFIC_IMMUNE"], s:drawColorStringBlended(self.font, ("%s: #00ff00#%s"):format(immune_name, text), w, h, 255, 255, 255, true))
				h = h + self.font_h
			end
		end
--]] -- end debugging

		h = 0
		w = self.w * 0.75

		self:mouseTooltip(self.TOOLTIP_ON_HIT_DAMAGE, s:drawColorStringBlended(self.font, _t"#LIGHT_BLUE#Damage when hit:", w, h, 255, 255, 255, true)) h = h + self.font_h

		for i, t in pairs(DamageType.dam_def) do
			if player.on_melee_hit[DamageType[t.type]] and player.on_melee_hit[DamageType[t.type]] ~= 0 then
				local dval = player.on_melee_hit[DamageType[t.type]]
				if t.tdesc then
					dval = t.tdesc(dval, nil, player)
					self:mouseTooltip(self.TOOLTIP_ON_HIT_DAMAGE, s:drawColorStringBlended(self.font, ("%s"):format(dval), w, h, 255, 255, 255, true)) h = h + self.font_h
				else
					dval = Talents.damDesc(player, DamageType[t.type] ,type(dval) == "number" and dval or dval.dam)
					self:mouseTooltip(self.TOOLTIP_ON_HIT_DAMAGE, s:drawColorStringBlended(self.font, ("%s%-10s#LAST#: #00ff00#%.1f"):format((t.text_color or "#WHITE#"), t.name:capitalize(), dval), w, h, 255, 255, 255, true)) h = h + self.font_h

				end
			end
		end

	elseif kind=="equipment" then
		self:showEquipmentFrame()

	-- allow scrolling for large numbers of talents?
	elseif kind=="talents" then
		h = 0
		w = 0
		local function sort_talents()
			local talents = {}
			local get_group
			local sort_rank, sort_rank_keys
			-- set up talent sorting data and functions
			if self.talent_sorting == 1 then -- Grouped by talent type, Racial/infusions first, then alphabetical order
				sort_rank = {_t"race/.*", _t"Inscriptions", _t"Prodigies", _t"Item_Talents"}
				get_group = function(t, tt)
					if tt.type:match("inscriptions/.*") then
						return _t"Inscriptions"
					elseif tt.type:match("uber/.*") then
						return _t"Prodigies"
					elseif tt.type:match(".*/objects") then
						return _t"Item_Talents"
					end
					local mastery = player:getTalentTypeMastery(tt.type)
					local cat = _t(tt.type:gsub("/.*", ""), "talent category"):bookCapitalize()
					return cat.."/"..(tt.name or ""):bookCapitalize().." ("..mastery..")"
				end
			elseif self.talent_sorting == 2 then -- Alphabetically, so no groups at all.
				get_group = function(t, tt)
					return _t"Talents"
				end
			else --Group by usage type/speed:  instant > activated > sustained > passive > alphabetically
				sort_rank = {_t"Instant", _t"Activated", _t"Sustained", _t"Passive" }
				get_group = function(t, tt)
					if t.mode == "activated" then
						local no_energy = util.getval(t.no_energy, player, t)
						return no_energy and _t"Instant" or _t"Activated"
					else
						return _t(t.mode:bookCapitalize())
					end
				end
			end
			sort_rank_keys = sort_rank and table.keys_to_values(sort_rank)

			-- Process the talents
			for j, t in pairs(player.talents_def) do
				if player:knowTalent(t.id) and (not t.hide or t.hide ~= "always") then
					local lvl = player:getTalentLevelRaw(t)
					local tt = player:getTalentTypeFrom(t.type[1])

					local data = {type_name = tt,
						talent = t,
						name = ("%s (%d)"):format(t.name, lvl),
						desc = player:getTalentFullDescription(t):toString(),
					}

					if self.talent_sorting == 2 then
						if not talents["All"] then
							talents["All"] = {type_name = "All", talent_type=nil, talents={} }
						end
						table.insert(talents["All"]["talents"], data)
					else
						local group_name = get_group(t, tt)

						if not talents[group_name] then
							talents[group_name] = {type_name = group_name, talents={}}
							
							if sort_rank_keys and sort_rank_keys[group_name] then -- use special tooltips for group names
								talents[group_name].talent_type = {description = self["TOOLTIP_"..group_name:upper()]}
							else -- use the talent type tooltip
								talents[group_name].talent_type = tt
							end
						end
						table.insert(talents[group_name]["talents"], data)
					end
				end
			end

			local sort_tt

			-- Decide what sorting method to use
			if self.talent_sorting == 1 then -- by groups
				sort_tt = function(a, b)
					a, b = a["type_name"], b["type_name"]
					for i, v in ipairs(sort_rank) do
						local rank_a = a:match(v)
						local rank_b = b:match(v)
						if rank_a and not rank_b then return true end
						if rank_b and not rank_a then return false end
						if rank_a and rank_b then break end
					end
					return a < b
				end
			elseif self.talent_sorting == 2 then -- alphabetically
				sort_tt = function(a, b)
					return a.name < b.name end
			else -- Sort by usage type/speed
				sort_tt = function(a, b)
					a, b = a["type_name"], b["type_name"]
					for i, v in ipairs(sort_rank) do
						local rank_a = a:match(v)
						local rank_b = b:match(v)
						if rank_a and not rank_b then return true end
						if rank_b and not rank_a then return false end
						if rank_a and rank_b then break end
					end
					return a < b
				end
			end
			-- Sort the talent type stuff
			local sorted = {}
			if self.talent_sorting == 2 then
				if not talents["All"] or not talents["All"]["talents"] then talents["All"] = {type_name = "All", talent_type=nil, talents={} } end
				table.sort(talents["All"]["talents"], sort_tt)
				return talents
			end
			for k, v in pairs(talents) do
				sorted[#sorted+1] = v
			end

			if self.talent_sorting == 2 then
				table.sort(sorted[1], sort_tt)
				return sorted
			else
				table.sort(sorted, sort_tt)
			end

			return sorted

		end

		local sorted = sort_talents()

		-- The color used to display it
		local function get_talent_color(t)
			if t.uber then
				return "#GOLD#"
			elseif t.mode == "activated" then
				local no_energy = util.getval(t.no_energy, player, t)
				if no_energy == true then
					return "#00c91b##{italic}#"--return "#E56F48#"
				else
					return "#00c91b#"
				end
			elseif t.mode == "passive" then
				return "#LIGHT_STEEL_BLUE#"--return "#486FE5#"
			else --Sustains
				return "#C49600#"--return "#E5D848#"
			end
		end

		-- Now display it!
		for ts, tt in pairs(sorted) do
			-- Display talent type
			local tt_name = tt["type_name"]
			local talent_type_name = tt["talent_type"] and tt["talent_type"].description or tt_name or ""
			local talents = tt["talents"]
			if tt_name then
				if h + self.font_h*2 >= self.c_desc.h then h = 0 w = w + self.c_desc.w / 6 end
				self:mouseTooltip(talent_type_name, s:drawColorStringBlended(self.font, ("#{bold}##KHAKI#%s#{normal}#"):format(tt_name), w, h, 255, 255, 255, true)) h = h + self.font_h
			end

			-- Display the talents in the talent type
			for _, t in ipairs(talents) do
				if h + self.font_h >= self.c_desc.h then h = 0 w = w + self.c_desc.w / 6 end
				self:mouseTooltip(t.desc, s:drawColorStringBlended(self.font, (get_talent_color(t.talent).."%s".."#{normal}#"):format(t.name), w, h, 255, 255, 255, true)) h = h + self.font_h

			end
			-- Add extra space to separate categories
			h = h + self.font_h
		end
	end

	--put a hook here to allow adding more info to the display?  (Steampower, etc.)
	
	self.c_desc:update()
	self.changed = false
end

function _M:dump()
	local player = self.actor

	fs.mkdir("/character-dumps")
	local file = "/character-dumps/"..(player.name:gsub("[^a-zA-Z0-9_-.]", "_")).."-"..os.date("%Y%m%d-%H%M%S")..".txt"
	local fff = fs.open(file, "w")
	if not fff then
		Dialog:simplePopup(_t"Character dump error", ("Failed to write character dump to %s."):tformat(file))
		return
	end
	local labelwidth = 17
	local nl = function(s) s = s or "" fff:write(s:removeColorCodes()) fff:write("\n") end
	local nnl = function(s) s = s or "" fff:write(s:removeColorCodes()) end
	--prepare label and value
	local makelabel = function(s,r) while s:len() < labelwidth do s = s.." " end return ("%s: %s"):format(s, r) end

	local cur_exp, max_exp = player.exp, player:getExpChart(player.level+1)
	nl("  [ToME4 @ www.te4.org Character Dump]")
	nl()

	nnl(("%-32s"):format(makelabel("Sex", (player.descriptor and player.descriptor.sex) or (player.female and "Female" or "Male"))))
	nl(("STR:  %d"):format(player:getStr()))

	nnl(("%-32s"):format(makelabel("Race", (player.descriptor and player.descriptor.subrace) or player.type:capitalize())))
	nl(("DEX:  %d"):format(player:getDex()))

	nnl(("%-32s"):format(makelabel("Class", (player.descriptor and player.descriptor.subclass) or player.subtype:capitalize())))
	nl(("MAG:  %d"):format(player:getMag()))

	nnl(("%-32s"):format(makelabel("Level", ("%d"):format(player.level))))
	nl(("WIL:  %d"):format(player:getWil()))

	nnl(("%-32s"):format(makelabel("Exp", ("%d%%"):format(100 * cur_exp / max_exp))))
	nl(("CUN:  %d"):format(player:getCun()))

	nnl(("%-32s"):format(makelabel("Gold", ("%.2f"):format(player.money))))
	nl(("CON:  %d"):format(player:getCon()))

	if player.died_times then
		nl(("Times died       : %d"):format(#player.died_times))
	end
	if player.easy_mode_lifes then
		nl(("Lifes left       : %d"):format(player.easy_mode_lifes))
	end

	 -- All weapons in main hands
	local strings = {}
	for i = 1, 6 do strings[i]="" end
	if player:getInven(player.INVEN_MAINHAND) then
		for i, o in ipairs(player:getInven(player.INVEN_MAINHAND)) do
			local mean, dam = o.combat, o.combat
			if o.archery and mean then
				dam = (player:getInven("QUIVER")[1] and player:getInven("QUIVER")[1].combat)
			end
			if mean and dam then
				strings[1] = ("Accuracy(Main Hand): %3d"):format(player:combatAttack(mean))
				strings[2] = ("Damage  (Main Hand): %3d"):format(player:combatDamage(dam))
				strings[3] = ("APR     (Main Hand): %3d"):format(player:combatAPR(dam))
				strings[4] = ("Crit    (Main Hand): %3d%%"):format(player:combatCrit(dam))
				strings[5] = ("Speed   (Main Hand): %0.2f"):format(player:combatSpeed(mean))
			end
			if mean and mean.range then strings[6] = ("Range (Main Hand): %3d"):format(mean.range) end
		end
	end
	--Unarmed??
	if player:isUnarmed() then
		local mean, dam = player.combat, player.combat
		if mean and dam then
			strings[1] = ("Accuracy(Unarmed): %3d"):format(player:combatAttack(mean))
			strings[2] = ("Damage  (Unarmed): %3d"):format(player:combatDamage(dam))
			strings[3] = ("APR     (Unarmed): %3d"):format(player:combatAPR(dam))
			strings[4] = ("Crit    (Unarmed): %3d%%"):format(player:combatCrit(dam))
			strings[5] = ("Speed   (Unarmed): %0.2f"):format(player:combatSpeed(mean))
		end
		if mean and mean.range then strings[6] = ("Range (Unarmed): %3d"):format(mean.range) end
	end

	local enc, max = player:getEncumbrance(), player:getMaxEncumbrance()

	nl()
	nnl(("%-32s"):format(strings[1]))
	nnl(("%-32s"):format(makelabel("Life", ("    %d/%d"):format(player.life, player.max_life))))
	nl(makelabel("Encumbrance", enc .. "/" .. max))

	nnl(("%-32s"):format(strings[2]))
	if player:knowTalent(player.T_STAMINA_POOL) then
		nnl(("%-32s"):format(makelabel("Stamina", ("    %d/%d"):format(player:getStamina(), player.max_stamina))))
	else
		 nnl(("%-32s"):format(" "))
	end
	nl(makelabel("Difficulty", (player.descriptor and player.descriptor.difficulty) or "???"))
	nl(makelabel("Permadeath", (player.descriptor and player.descriptor.permadeath) or "???"))

	nnl(("%-32s"):format(strings[3]))
	if player:knowTalent(player.T_MANA_POOL) then
		nl(makelabel("Mana", ("    %d/%d"):format(player:getMana(), player.max_mana)))
	else
		nl()
	end
	nnl(("%-32s"):format(strings[4]))
	if player:knowTalent(player.T_POSITIVE_POOL) then
		nl(makelabel("Positive", ("    %d/%d"):format(player:getPositive(), player.max_positive)))
	else
		nl()
	end
	nnl(("%-32s"):format(strings[5]))
	if player:knowTalent(player.T_NEGATIVE_POOL) then
		nl(makelabel("Negative", ("    %d/%d"):format(player:getNegative(), player.max_negative)))
	else
		nl()
	end
	nnl(("%-32s"):format(strings[6]))
	if player:knowTalent(player.T_VIM_POOL) then
		nl(makelabel("Vim", ("    %d/%d"):format(player:getVim(), player.max_vim)))
	else
		nl()
	end
	nnl(("%-32s"):format(""))
	if player:knowTalent(player.T_EQUILIBRIUM_POOL) then
		nl((makelabel("Equilibrium", ("    %d"):format(player:getEquilibrium()))))
	else
		nl()
	end
	nnl(("%-32s"):format(""))
	if player:knowTalent(player.T_PARADOX_POOL) then
		nl((makelabel("Paradox", ("    %d"):format(player:getParadox()))))
	else
		nl()
	end

	-- All weapons in off hands
	-- Offhand attacks are with a damage penalty, that can be reduced by talents
	if player:getInven(player.INVEN_OFFHAND) then
		for i, o in ipairs(player:getInven(player.INVEN_OFFHAND)) do
			local offmult = player:getOffHandMult(o.combat)
			local mean, dam = o.combat, o.combat
			if o.archery and mean then
				dam = (player:getInven("QUIVER")[1] and player:getInven("QUIVER")[1].combat)
			end
			if mean and dam then
				nl()
				nl(("Accuracy(Off Hand): %3d"):format(player:combatAttack(mean)))
				nl(("Damage  (Off Hand): %3d"):format(player:combatDamage(dam) * offmult))
				nl(("APR     (Off Hand): %3d"):format(player:combatAPR(dam)))
				nl(("Crit    (Off Hand): %3d%%"):format(player:combatCrit(dam)))
				nl(("Speed   (Off Hand): %0.2f"):format(player:combatSpeed(mean)))
			end
			if mean and mean.range then strings[6] = ("Range (Off Hand): %3d"):format(mean.range) end
		end
	end

	nl()
	nnl(("%-32s"):format(makelabel("Fatigue", player:combatFatigue() .. "%")))
	nl(makelabel("Spellpower", player:combatSpellpower() ..""))
	nnl(("%-32s"):format(makelabel("Armor", player:combatArmor() .. "")))
	nl(makelabel("Spell Crit", player:combatSpellCrit() .."%"))
	nnl(("%-32s"):format(makelabel("Armor Hardiness", player:combatArmorHardiness() .. "%")))
	nl(makelabel("Spell Speed", player:combatSpellSpeed() ..""))
	nnl(("%-32s"):format(makelabel("Defense", player:combatDefense(true) .. "")))
	nl()
	nnl(("%-32s"):format(makelabel("Ranged Defense", player:combatDefenseRanged(true) .. "")))

	nl()
	if player.inc_damage.all then nl(makelabel("All damage", player.inc_damage.all.."%")) end
	for i, t in ipairs(DamageType.dam_def) do
		if player.inc_damage[DamageType[t.type]] and player.inc_damage[DamageType[t.type]] ~= 0 then
			nl(makelabel(t.name:capitalize().." damage", (player.inc_damage[DamageType[t.type]] + (player.inc_damage.all or 0)).."%"))
		end
	end

	nl()
	nl(makelabel("Physical Save",player:combatPhysicalResist(true) ..""))
	nl(makelabel("Spell Save",player:combatSpellResist(true) ..""))
	nl(makelabel("Mental Save",player:combatMentalResist(true) ..""))

	nl()
	if player.resists.all then nl(("All Resists: %3d%%"):format(player.resists.all, player.resists_cap.all or 0)) end
	for i, t in ipairs(DamageType.dam_def) do
		if player.resists[DamageType[t.type]] and player.resists[DamageType[t.type]] ~= 0 then
			nl(("%s Resist(cap): %3d%%(%3d%%)"):format(t.name:capitalize(), player:combatGetResist(DamageType[t.type]), (player.resists_cap[DamageType[t.type]] or 0) + (player.resists_cap.all or 0)))
		end
	end

	immune_type = "poison_immune" immune_name = "Poison Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "disease_immune" immune_name = "Disease Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "cut_immune" immune_name = "Bleed Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "confusion_immune" immune_name = "Confusion Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "blind_immune" immune_name = "Blind Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "silence_immune" immune_name = "Silence Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "disarm_immune" immune_name = "Disarm Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "pin_immune" immune_name = "Pinning Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "stun_immune" immune_name = "Stun Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "sleep_immune" immune_name = "Sleep Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "fear_immune" immune_name = "Fear Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "knockback_immune" immune_name = "Knockback Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "stone_immune" immune_name = "Stoning Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "instakill_immune" immune_name = "Instadeath Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end
	immune_type = "teleport_immune" immune_name = "Teleport Resistance" if player:attr(immune_type) then nl(("%s: %3d%%"):format(immune_name, util.bound(player:attr(immune_type) * 100, 0, 100))) end

	nl()
	local most_kill, most_kill_max = "none", 0
	local total_kill = 0
	for name, nb in pairs(player.all_kills or {}) do
		if nb > most_kill_max then most_kill_max = nb most_kill = name end
		total_kill = total_kill + nb
	end
	nl(("Number of NPC killed: %s"):format(total_kill))
	nl(("Most killed NPC: %s (%d)"):format(most_kill, most_kill_max))

	if player.winner then
		nl()
		nl("  [Winner!]")
		nl()
		for i, line in ipairs(player.winner_text) do
			nl(("%s"):format(line:removeColorCodes()))
		end
	end

	-- Talents
	nl()
	nl("  [Talents Chart]")
	nl()
	for i, tt in ipairs(player.talents_types_def) do
		 local ttknown = player:knowTalentType(tt.type)
		if not (player.talents_types[tt.type] == nil) and ttknown then
			local cat = tt.type:gsub("/.*", "")
			local catname = ("%s / %s"):format(_t(cat, "talent category"):capitalize(), tt.name:capitalize())
			nl((" - %-35s(mastery %.02f)"):format(catname, player:getTalentTypeMastery(tt.type)))

			-- Find all talents of this school
			if (ttknown) then
				for j, t in ipairs(tt.talents) do
					if not t.hide then
						local typename = "class"
						if t.generic then typename = "generic" end
						local skillname = ("    %s (%s)"):format(t.name, typename)
						nl(("%-37s %d/%d"):format(skillname, player:getTalentLevelRaw(t.id), t.points))
					end
				end
			end
		end
	end

	-- Inscriptions
	local nb_inscriptions = 0
	for i = 1, player.max_inscriptions do if player.inscriptions[i] then nb_inscriptions = nb_inscriptions + 1 end end
	nl()
	nl(("  [Inscriptions (%d/%d)]"):format(nb_inscriptions, player.max_inscriptions))
	nl()
	for i = 1, player.max_inscriptions do if player.inscriptions[i] then
		local t = player:getTalentFromId("T_"..player.inscriptions[i])
		local desc = player:getTalentFullDescription(t)
		nl(("%s"):format(t.name))
	end end

	 -- Current Effects

	 nl()
	 nl("  [Current Effects]")
	 nl()

	for tid, act in pairs(player.sustain_talents) do
		if act then nl("- "..player:getTalentFromId(tid).name)	end
	end
	for eff_id, p in pairs(player.tmp) do
		local e = player.tempeffect_def[eff_id]
		if e.status == "detrimental" then
			 nl("+ "..e.desc)
		else
			 nl("- "..e.desc)
		end
	end

	-- Quests, Active and Completed

	local first = true
	for id, q in pairs(game.party.quests or {}) do
		if q:isEnded() then
			if first then
					nl()
					nl("  [Completed Quests]")
					nl()
					first=false
			end
			nl(" -- ".. q.name)
			nl(q:desc(game.party):gsub("#.-#", "   "))
		end
	end

	 first=true
	for id, q in pairs(game.party.quests or {}) do
		if not q:isEnded() then
			if first then
					first=false
					nl()
					nl("  [Active Quests]")
					nl()
				end
			nl(" -- ".. q.name)
			nl(q:desc(game.party):gsub("#.-#", "   "))
		end
	end


	--All Equipment
	nl()
	nl("  [Character Equipment]")
	nl()
	local index = 0
	for inven_id =  1, #player.inven_def do
		if player.inven[inven_id] and player.inven_def[inven_id].is_worn then
			nl((" %s"):format(player.inven_def[inven_id].name))

			for item, o in ipairs(player.inven[inven_id]) do
				if not self.filter or self.filter(o) then
					local char = string.char(string.byte('a') + index)
					nl(("%s) %s"):format(char, o:getName{force_id=true}))
					nl(("   %s"):format(tostring(o:getTextualDesc())))
					if o.droppedBy then
						nl(("   Dropped by %s"):format(o.droppedBy))
					end
					index = index + 1
				end
			end
		end
	end

	nl()
	nl("  [Player Achievements]")
	nl()
	local achs = {}
	for id, data in pairs(player.achievements or {}) do
		local a = world:getAchievementFromId(id)
		achs[#achs+1] = {id=id, data=data, name=a.name}
	end
	table.sort(achs, function(a, b) return a.name < b.name end)
	for i, d in ipairs(achs) do
		local a = world:getAchievementFromId(d.id)
		nl(("'%s' was achieved for %s At %s"):format(a.name, a.desc, d.data.when))
	end

	nl()
	nl("  [Character Inventory]")
	nl()
	for item, o in ipairs(player:getInven("INVEN")) do
		if not self.filter or self.filter(o) then
			local char = " "
			if item < 26 then string.char(string.byte('a') + item - 1) end
			nl(("%s) %s"):format(char, o:getName{force_id=true}))
			nl(("   %s"):format(tostring(o:getTextualDesc())))
			if o.droppedBy then
				nl(("   Dropped by %s"):format(o.droppedBy))
			end
		end
	end

	nl()
	nl("  [Last Messages]")
	nl()

	nl(table.concat(game.uiset.logdisplay:getLines(40), "\n"):removeColorCodes())

	fff:close()

	Dialog:simplePopup(_t"Character dump complete", ("File: %s"):tformat(fs.getRealPath(file)))
end
