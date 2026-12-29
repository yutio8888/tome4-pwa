-- ToME - Tales of Maj'Eyal
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even th+e implied warranty of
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
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local TalentGrid = require "mod.dialogs.elements.TalentGrid"
local Separator = require "engine.ui.Separator"
local DamageType = require "engine.DamageType"
local FontPackage = require "engine.FontPackage"

module(..., package.seeall, class.inherit(Dialog, mod.class.interface.TooltipsData))

local function dp(v)
	if util and util.dp then return util.dp(v) end
	return v
end

local function getMobileSafeSize()
	local sw = (game and game.w) or 800
	local sh = (game and game.h) or 600
	if util and type(util.getHudSafeArea) == "function" then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			return safe.w, safe.h
		end
	end
	if type(core) == "table" and core.display and type(core.display.getSafeArea) == "function" then
		local _, _, saw, sah = core.display.getSafeArea()
		if type(saw) == "number" and saw > 0 and type(sah) == "number" and sah > 0 then
			return saw, sah
		end
	end
	return sw, sh
end

function _M:init(actor, levelup_end_prodigies)
	self.actor = actor
	self.levelup_end_prodigies = levelup_end_prodigies
	self.is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false

	self.font = core.display.newFont(FontPackage:getFont("mono_small", "mono"))
	self.font_h = self.font:lineSkip()

	self.actor_dup = actor:clone()
	self.actor_dup.uid = actor.uid -- Yes ...

	if self.is_mobile then
		local sw, sh = getMobileSafeSize()
		local dw = math.min(sw, math.max(240, math.min(math.floor(sw * 0.94), sw - 16)))
		local dh = math.min(sh, math.max(180, math.min(math.floor(sh * 0.92), sh - 16)))
		self._last_safe_w, self._last_safe_h = sw, sh
		local name = tostring(actor:getName()):gsub("#", "＃")
		local title = ("Prodigies: %s"):tformat(name)
		self._fitMobileTitle = function(d)
			local font, budget = d.font_bold, d.w - 16
			font:setStyle("bold")
			d.title = title
			if font:size(title) > budget then
				d.title = name
				if font:size(name) > budget then
					local part = ""
					d.title = ""
					for glyph in name:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
						part = part .. glyph
						if font:size(part .. "..") > budget then break end
						d.title = part .. ".."
					end
				end
			end
			font:setStyle("normal")
		end
		Dialog.init(self, title, dw, dh)
	else
		Dialog.init(self, ("Prodigies: %s"):tformat(actor:getName()), math.min(math.max(game.w * 0.8, 800), 1200, game.w), game.h * 0.9)
	end

	self:generateList()

	self:loadUI(self:createDisplay())
	self:setupUI()

	self.key:addCommands{
	}
	self.key:addBinds{
		EXIT = function()
			game:unregisterDialog(self)
		end,
	}

	self.actor:learnTalentType("uber/strength", true)
	self.actor:learnTalentType("uber/dexterity", true)
	self.actor:learnTalentType("uber/constitution", true)
	self.actor:learnTalentType("uber/magic", true)
	self.actor:learnTalentType("uber/willpower", true)
	self.actor:learnTalentType("uber/cunning", true)

	self.fake_evol_attr = 0
	for tid, v in pairs(self.levelup_end_prodigies) do if v then
		local t = self.actor:getTalentFromId(tid)
		if t.is_class_evolution or t.is_race_evolution then
			self.fake_evol_attr = self.fake_evol_attr + 1
			self.actor:attr("has_evolution", 1)
		end
	end end
	self.actor.is_in_uber_dialog = self

	if self.is_mobile then
		self:_refreshMobileActions()
	end
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:unload()
	if self.fake_evol_attr > 0 then self.actor:attr("has_evolution", -self.fake_evol_attr) end
	self.actor.is_in_uber_dialog = nil
end

function _M:ignoreUnlocks()
	return false
end

function _M:generateList()
	-- Makes up the list
	local max = 0
	local cols, evocols = {}, {}
	local list, evolist = {}, {}
	for tid, t in pairs(self.actor.talents_def) do
		if t.uber and not t.not_listed then
			if 
			    (
			    	not t.is_class_evolution or
			    	((type(t.is_class_evolution) == "string" and self.actor:hasDescriptor("subclass", t.is_class_evolution))) or
			    	((type(t.is_class_evolution) == "function" and t.is_class_evolution(self.actor, t)))
			    ) and
			    (
			    	not t.is_race_evolution or
			    	((type(t.is_race_evolution) == "string" and self.actor:hasDescriptor("subrace", t.is_race_evolution))) or
			    	((type(t.is_race_evolution) == "function" and t.is_race_evolution(self.actor, t)))
			    ) and
			    (not t.requires_unlock or profile.mod.allow_build[t.requires_unlock] or self:ignoreUnlocks())
			    then
			    	if not t.is_race_evolution and not t.is_class_evolution then
					cols[t.type[1]] = cols[t.type[1]] or {}
					local c = cols[t.type[1]]
					c[#c+1] = t
				else
					evocols[#evocols+1] = t
				end
			end
		end
	end

	-- Handle prodigies
	max = math.max(#cols["uber/strength"], #cols["uber/dexterity"], #cols["uber/constitution"], #cols["uber/magic"], #cols["uber/willpower"], #cols["uber/cunning"])
	for _, s in ipairs{"uber/strength", "uber/dexterity", "uber/constitution", "uber/magic", "uber/willpower", "uber/cunning"} do
		local n = {}
		table.sort(cols[s], function(a,b) return a.name < b.name end)

		for i = 1, max do
			if not cols[s][i] then

			else
				local t = cols[s][i]
				if t.display_entity then t.display_entity:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1) end

				n[#n+1] = {
					rawname = t.name,
					talent = t.id,
					entity=t.display_entity,
					do_shadow = function(item) if not self.actor:canLearnTalent(t) then return true else return false end end,
					color=function(item)
						if self.actor:knowTalent(t) or self.levelup_end_prodigies[t.id] then return {0,255,0} 
						elseif not self.actor:canLearnTalent(t) then return {75,75,75} 
						else return {175,175,175} 
						end
					end,
					status = function(item)
						return tstring{}
					end,
				}
			end
		end

		list[#list+1] = n
	end
	list.max = max

	-- Hande evos
	table.sort(evocols, function(a,b) return a.name < b.name end)
	evolist = {{}, {}, {}, {}, {}, {}}
	evolist.max = 1
	self.has_evos = false
	for i, t in ipairs(evocols) do
		if t.display_entity then t.display_entity:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1) end

		self.has_evos = true
		local n = evolist[(i-1) % 6 + 1]
		n[#n+1] = {
			rawname = t.name,
			talent = t.id,
			entity=t.display_entity,
			do_shadow = function(item) if not self.actor:canLearnTalent(t) then return true else return false end end,
			color=function(item)
				if self.actor:knowTalent(t) or self.levelup_end_prodigies[t.id] then return {0,255,0} 
				elseif not self.actor:canLearnTalent(t) then return {75,75,75} 
				else return {175,175,175} 
				end
			end,
			status = function(item)
				return tstring{}
			end,
		}
		evolist.max = math.max(evolist.max, #n)
	end

	self.list = list
	self.evolist = evolist
end

-----------------------------------------------------------------
-- UI Stuff
-----------------------------------------------------------------

_M.tuttext = _t[[#LIGHT_GREEN#Number available: %d#LAST#
Prodigies are special talents that only the most powerful of characters can attain.%s
All of them require at least 50 in a core stat and many also have more special demands. You can learn a new prodigy at level 25 and 42.]]
_M.evotext = _t"\nEvolutions are special prodigies specific to a class or race. Only one evolution can be choosen, if any are available at all."

function _M:_canLearnItem(item)
	if not item or not item.talent then return false end
	if self.actor:knowTalent(item.talent) then return false end
	if self.levelup_end_prodigies[item.talent] then return false end
	local t = self.actor:getTalentFromId(item.talent)
	if not t then return false end
	return (self.actor:canLearnTalent(t) and (self.actor.unused_prodigies or 0) > 0) or (config.settings.cheat and true or false)
end

function _M:_canUnlearnItem(item)
	if not item or not item.talent then return false end
	if self.actor:knowTalent(item.talent) then return false end
	return self.levelup_end_prodigies[item.talent] and true or false
end

function _M:_refreshMobileActions()
	if not self.is_mobile then return end
	if self.b_learn then
		self.b_learn.disabled = not self:_canLearnItem(self.selected_item)
	end
	if self.b_unlearn then
		self.b_unlearn.disabled = not self:_canUnlearnItem(self.selected_item)
	end
end

function _M:_selectMobileItem(item, source_grid)
	self.selected_item = item
	if source_grid == self.c_list and self.c_evo then
		if self.c_evo.clearClickSelect then self.c_evo:clearClickSelect() end
		self.c_evo.last_mz = nil
	elseif source_grid == self.c_evo and self.c_list then
		if self.c_list.clearClickSelect then self.c_list:clearClickSelect() end
		self.c_list.last_mz = nil
	end
	if item and self.c_desc then
		local ret = self:getTalentDesc(item)
		self.c_desc:erase()
		self.c_desc:switchItem(ret, ret)
	end
	self:_refreshMobileActions()
end

function _M:createDisplay()
	self.regentuttext = function() return self.tuttext:format(self.actor.unused_prodigies or 0, self.has_evos and self.evotext or "") end
	if not self.is_mobile then
		self.c_tut = Textzone.new{ width=self.iw, auto_height = true, text=self.regentuttext()}

		local vsep = Separator.new{dir="horizontal", size=self.ih - 20 - self.c_tut.h}
		local listsep = Separator.new{dir="vertical", size=370, text=_t"#{bold}##GOLD#Prodigies#{normal}#", text_shadow=1}
		local evosep

		self.c_desc = TextzoneList.new{ focus_check = true, scrollbar = true, pingpong = 20, width=self.iw - 370 - vsep.w - 20, height = self.ih - self.c_tut.h, dest_area = { h = self.ih - self.c_tut.h } }

		if self.has_evos then
			evosep = Separator.new{dir="vertical", size=370, text=_t"#{bold}##LIGHT_STEEL_BLUE#Evolutions#{normal}#", text_shadow=1}
			self.c_evo = TalentGrid.new{
				font = core.display.newFont("/data/font/DroidSans.ttf", 14),
				tiles=game.uiset.hotkeys_display_icons,
				grid=self.evolist,
				width=370, height="auto",
				tooltip=function(item)
					local x = self.display_x + self.uis[2].x + self.uis[2].ui.w
					if self.display_x + self.w + game.tooltip.max <= game.w then x = self.display_x + self.w end
					local ret = self:getTalentDesc(item), x, nil
					self.c_desc:erase()
					self.c_desc:switchItem(ret, ret)
					return ret
				end,
				on_use = function(item, inc) self:use(item) end,
				no_tooltip = true,
			}
		end
		self.c_list = TalentGrid.new{
			font = core.display.newFont("/data/font/DroidSans.ttf", 14),
			tiles=game.uiset.hotkeys_display_icons,
			grid=self.list,
			width=370, height=self.ih - self.c_tut.h - (self.has_evos and (self.c_evo.h + evosep.h) or 0),
			auto_shrink = true,
			scrollbar = true,
			tooltip=function(item)
				local x = self.display_x + self.uis[2].x + self.uis[2].ui.w
				if self.display_x + self.w + game.tooltip.max <= game.w then x = self.display_x + self.w end
				local ret = self:getTalentDesc(item), x, nil
				self.c_desc:erase()
				self.c_desc:switchItem(ret, ret)
				return ret
			end,
			on_use = function(item, inc) self:use(item) end,
			no_tooltip = true,
		}

		local ret = {
			{left=0, top=0, ui=self.c_tut},
			{left=0, top=self.c_tut.h, ui=listsep},
			{left=0, top=self.c_tut.h+listsep.h, ui=self.c_list},
			{left=self.c_list, top=self.c_tut.h, ui=vsep},
			{right=0, top=self.c_tut.h, ui=self.c_desc},
		}
		if self.has_evos then
			table.insert(ret, 3, {left=0, top=self.c_tut.h+listsep.h+self.c_list.h, ui=evosep})
			table.insert(ret, 4, {left=0, top=self.c_tut.h+listsep.h+self.c_list.h+evosep.h, ui=self.c_evo})
		end

		return ret
	end

	-- Mobile responsive layout: safe-area clamped, zero overlap down to 320x240 / 800x360 / 1280x800
	local gap = 6
	local min_btn_h = math.max(44, math.floor(dp(44)))
	local btn_overhead = 16
	local max_btn_slot = math.max(44, math.floor((self.iw - gap * 2) / 3))
	local req_btn_w = math.max(24, max_btn_slot - btn_overhead)

	local b_learn = Button.new{
		text = _t"Learn",
		height = min_btn_h,
		disabled = true,
		fct = function()
			if self.selected_item and self:_canLearnItem(self.selected_item) then
				self:use(self.selected_item)
			end
		end,
	}
	local b_unlearn = Button.new{
		text = _t"Unlearn",
		height = min_btn_h,
		disabled = true,
		fct = function()
			if self.selected_item and self:_canUnlearnItem(self.selected_item) then
				self:use(self.selected_item)
			end
		end,
	}
	local b_close = Button.new{
		text = _t"Close",
		height = min_btn_h,
		fct = function() game:unregisterDialog(self) end,
	}
	if (b_learn.w + b_unlearn.w + b_close.w + gap * 2) > self.iw then
		b_learn = Button.new{
			text = _t"Learn",
			width = req_btn_w,
			height = min_btn_h,
			disabled = true,
			fct = b_learn.fct,
		}
		b_unlearn = Button.new{
			text = _t"Unlearn",
			width = req_btn_w,
			height = min_btn_h,
			disabled = true,
			fct = b_unlearn.fct,
		}
		b_close = Button.new{
			text = _t"Close",
			width = req_btn_w,
			height = min_btn_h,
			fct = b_close.fct,
		}
	end
	self.b_learn = b_learn
	self.b_unlearn = b_unlearn
	self.b_close = b_close
	local footer_h = math.max(b_learn.h or min_btn_h, b_unlearn.h or min_btn_h, b_close.h or min_btn_h)
	local footer_reserve = footer_h + gap

	self.c_tut = Textzone.new{ width=self.iw, auto_height = true, text=self.regentuttext()}
	local max_tut_h = math.max(20, math.floor((self.ih - footer_reserve) * 0.28))
	if (self.c_tut.h or 0) > max_tut_h then
		self.c_tut = Textzone.new{ width=self.iw, height=max_tut_h, scrollbar=true, text=self.regentuttext() }
	end
	local tut_h = self.c_tut.h or 0
	local body_h = math.max(40, self.ih - tut_h - footer_reserve)

	local vsep = Separator.new{dir="horizontal", size=math.max(10, body_h - 4)}
	local vsep_w = vsep.w or 6
	local left_w = math.min(370, math.max(120, math.floor(self.iw * 0.52)))
	local desc_w = math.max(80, self.iw - left_w - vsep_w - gap * 2)
	if left_w + vsep_w + gap * 2 + desc_w > self.iw then
		left_w = math.max(96, self.iw - vsep_w - gap * 2 - desc_w)
	end

	local sb_reserve = 18
	local usable_grid_w = math.max(66, left_w - sb_reserve - 6)
	local frame_size, icon_size, col_gap, frame_offset = 50, 48, 12, 5
	if (6 * frame_size + 5 * col_gap) > usable_grid_w then
		col_gap = math.max(1, math.floor(usable_grid_w * 0.03))
		frame_size = math.max(10, math.floor((usable_grid_w - 5 * col_gap) / 6))
		icon_size = math.max(8, frame_size - 2)
		frame_offset = math.max(2, math.floor(frame_size * 0.1))
	end

	local listsep = Separator.new{dir="vertical", size=left_w, text=_t"#{bold}##GOLD#Prodigies#{normal}#", text_shadow=1}
	local evosep = nil
	local evo_h = 0
	local listsep_h = listsep.h or 0

	self.c_desc = TextzoneList.new{ focus_check = true, scrollbar = true, pingpong = 20, width=desc_w, height = body_h, dest_area = { h = body_h } }

	local grid_font = core.display.newFont(FontPackage:getFont("default"))

	if self.has_evos then
		evosep = Separator.new{dir="vertical", size=left_w, text=_t"#{bold}##LIGHT_STEEL_BLUE#Evolutions#{normal}#", text_shadow=1}
		local evosep_h = evosep.h or 0
		local natural_evo_h = math.max(frame_size + frame_offset, (self.evolist.max or 1) * (frame_size + frame_offset))
		local max_evo_h = math.max(frame_size + frame_offset, math.floor(math.max(0, body_h - listsep_h - evosep_h) * 0.35))
		evo_h = math.min(natural_evo_h, max_evo_h)
		local remaining_for_list = body_h - listsep_h - evosep_h - evo_h
		if remaining_for_list < frame_size + frame_offset then
			local avail_grids = math.max(24, body_h - listsep_h - evosep_h)
			evo_h = math.max(12, math.floor(avail_grids * 0.35))
		end
		self.c_evo = TalentGrid.new{
			font = grid_font,
			tiles=game.uiset.hotkeys_display_icons,
			grid=self.evolist,
			width=left_w, height=evo_h,
			scrollbar = true,
			click_select = true,
			frame_size = frame_size,
			icon_size = icon_size,
			frame_offset = frame_offset,
			col_gap = col_gap,
			tooltip=function(item)
				local ret = self:getTalentDesc(item)
				self.c_desc:erase()
				self.c_desc:switchItem(ret, ret)
				return ret
			end,
			on_select = function(item) self:_selectMobileItem(item, self.c_evo) end,
			on_use = function(item, inc) self:use(item) end,
			no_tooltip = true,
		}
		evo_h = self.c_evo.h or evo_h
	end

	local list_h = math.max(12, body_h - listsep_h - (self.has_evos and ((evosep.h or 0) + evo_h) or 0))
	self.c_list = TalentGrid.new{
		font = grid_font,
		tiles=game.uiset.hotkeys_display_icons,
		grid=self.list,
		width=left_w, height=list_h,
		auto_shrink = true,
		scrollbar = true,
		click_select = true,
		frame_size = frame_size,
		icon_size = icon_size,
		frame_offset = frame_offset,
		col_gap = col_gap,
		tooltip=function(item)
			local ret = self:getTalentDesc(item)
			self.c_desc:erase()
			self.c_desc:switchItem(ret, ret)
			return ret
		end,
		on_select = function(item) self:_selectMobileItem(item, self.c_list) end,
		on_use = function(item, inc) self:use(item) end,
		no_tooltip = true,
	}

	local ret = {
		{left=0, top=0, ui=self.c_tut},
		{left=0, top=tut_h, ui=listsep},
		{left=0, top=tut_h + listsep_h, ui=self.c_list},
		{left=left_w + math.floor(gap * 0.5), top=tut_h, ui=vsep},
		{right=0, top=tut_h, ui=self.c_desc},
		{left=0, bottom=0, ui=self.b_learn},
		{left=(self.b_learn.w or 0) + gap, bottom=0, ui=self.b_unlearn},
		{right=0, bottom=0, ui=self.b_close},
	}
	if self.has_evos then
		local evo_top = tut_h + listsep_h + (self.c_list.h or list_h)
		table.insert(ret, 4, {left=0, top=evo_top, ui=evosep})
		table.insert(ret, 5, {left=0, top=evo_top + (evosep.h or 0), ui=self.c_evo})
	end

	self._mobile_listsep = listsep
	self._mobile_evosep = evosep
	self._mobile_footer_h = footer_h
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	return ret
end

function _M:reclampToSafeArea()
	if not self.is_mobile then
		if Dialog.reclampToSafeArea then Dialog.reclampToSafeArea(self) end
		return
	end
	local sw, sh = getMobileSafeSize()
	local dw = math.min(sw, math.max(240, math.min(math.floor(sw * 0.94), sw - 16)))
	local dh = math.min(sh, math.max(180, math.min(math.floor(sh * 0.92), sh - 16)))
	if sw ~= self._last_safe_w or sh ~= self._last_safe_h then
		self._last_safe_w, self._last_safe_h = sw, sh
		self:resize(dw, dh, true, false)
	end
	if Dialog.reclampToSafeArea then Dialog.reclampToSafeArea(self) end
	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih then
		local prev_sel = self.selected_item
		self:loadUI(self:createDisplay())
		self:setupUI(false, false)
		if prev_sel then
			self.selected_item = prev_sel
			if self.c_desc then
				local ret = self:getTalentDesc(prev_sel)
				self.c_desc:erase()
				self.c_desc:switchItem(ret, ret)
			end
		end
		self:_refreshMobileActions()
	end
end

function _M:use(item)
	local t = self.actor:getTalentFromId(item.talent)
	if self.actor:knowTalent(item.talent) then
	elseif self.levelup_end_prodigies[item.talent] then
		self.levelup_end_prodigies[item.talent] = false
		self.actor.unused_prodigies = self.actor.unused_prodigies + 1
		if t.is_class_evolution or t.is_race_evolution then
			self.actor:attr("has_evolution", -1)
			self.fake_evol_attr = self.fake_evol_attr - 1
		end
		self.c_tut.text = self.regentuttext()
		self.c_tut:generate()
	elseif (self.actor:canLearnTalent(self.actor:getTalentFromId(item.talent)) and self.actor.unused_prodigies > 0) or config.settings.cheat then
		if not self.levelup_end_prodigies[item.talent] then
			self.levelup_end_prodigies[item.talent] = true
			self.actor.unused_prodigies = math.max(0, self.actor.unused_prodigies - 1)
			if t.is_class_evolution or t.is_race_evolution then
				self.actor:attr("has_evolution", 1)
				self.fake_evol_attr = self.fake_evol_attr + 1
			end
		end
		self.c_tut.text = self.regentuttext()
		self.c_tut:generate()
	else
	end
	if self.is_mobile then
		if self.c_list and self.c_list.clearClickSelect then self.c_list:clearClickSelect() end
		if self.c_evo and self.c_evo.clearClickSelect then self.c_evo:clearClickSelect() end
		self:_refreshMobileActions()
		if self.selected_item and self.c_desc then
			local ret = self:getTalentDesc(self.selected_item)
			self.c_desc:erase()
			self.c_desc:switchItem(ret, ret)
		end
	end
end

function _M:getTalentDesc(item)
	if not item.talent then return end
	local text = tstring{}

 	text:add({"color", "GOLD"}, {"font", "bold"}, util.getval(item.rawname, item), {"color", "LAST"}, {"font", "normal"})
	text:add(true, true)

	if item.talent then
		local t = self.actor:getTalentFromId(item.talent)
		local req = self.actor:getTalentReqDesc(item.talent)
		text:merge(req)
		if self.actor:knowTalent(t) then
			text:merge(self.actor:getTalentFullDescription(t))
		else
			text:merge(self.actor:getTalentFullDescription(t, 1))
		end
	end

	return text
end
