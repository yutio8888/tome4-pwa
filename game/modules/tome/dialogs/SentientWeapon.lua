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

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"

--local LevelupTalentsDialog = require "mod.dialogs.LevelupTalentsDialog"

module(..., package.seeall, class.inherit(Dialog))

local _points_text = _t"Points left: #00FF00#%d#WHITE#"

local function statColumns()
	return {
		{name=_t"Stat", width=70, display_prop="name"},
		{name=_t"Value", width=30, display_prop="val"},
	}
end

local function layout(self)
	local gap = util.dp(6)
	local width = math.floor((self.iw - 3 * gap) / 3)
	local footer = 0
	for _, button in ipairs{self.b_dec, self.b_inc, self.b_done} do
		button.force_w = width - (button.w - button.force_w)
		button.force_h = util.dp(44) + 6
		button:generate()
		footer = math.max(footer, button.h)
	end
	self.ui_by_ui[self.b_inc].left = self.b_dec.w + gap

	local points, help, list = self.c_points, self.c_tut, self.c_list
	points.w, help.w = self.iw, self.iw
	points:generate()
	help.auto_height, help.scrollbar = true, nil
	help:generate()
	local available = self.ih - points.h - footer - gap * 3
	local row = math.max(list.font_h + 8, util.dp(44))
	local limit = math.max(help.font_h, available - 2 * row)
	if help.h > limit then
		help.h, help.dest_area.h = limit, limit
		help.auto_height, help.scrollbar = false, true
		help:generate()
	end
	self.ui_by_ui[help].top = points.h + gap
	self.ui_by_ui[list].top = points.h + help.h + 2 * gap
	local h = available - help.h
	local sel = self.sel
	list.w, list.h = self.iw, h
	list.dest_area.w, list.dest_area.h = self.iw, h
	list.row_height = math.min(row, math.floor(h / 2))
	list:setColumns(statColumns())
	list.sel = sel
	list:setList(list.list, true)
	list:setupInput()
	list:onSelect()
	self:update()
end

-- This stuff is quite the mess.  I preserved Sus' Voice of Telos dialogues as much as possible but some of his stats we're simply not using
-- I'm also not sure about some of this code and someone else with more understanding should go over it at some point and clean it up 
-- (Or I'll go over it at some point when I have more understanding of it)
-- For now though it's working, Voice of Telos can swap spellpower for spellcrit
function _M:init(actor, on_finish)
	self.actor = actor.actor

	self.o = actor.o
	self.actor_dup = actor.actor:clone()
	self.unused_stats = self.o.unused_stats

	local mobile = util and util.isMobileUI and util.isMobileUI()
	self.is_mobile = mobile and true or false
	if mobile then
		local dp = (util and util.dp) or function(v) return v end
		local sw, sh = (game and game.w) or 800, (game and game.h) or 600
		if util and type(util.getHudSafeArea) == "function" then
			local safe = util.getHudSafeArea()
			if type(safe) == "table" and safe.w and safe.w > 0 and safe.h and safe.h > 0 then
				sw, sh = safe.w, safe.h
			end
		end
		local dw = math.min(math.max(280, math.floor(dp(360))), math.max(240, sw - 40))
		local dh = math.min(math.max(240, math.floor(dp(300))), math.max(200, sh - 40))
		Dialog.init(self, _t(self.o.name), dw, dh)
	else
		Dialog.init(self, _t(self.o.name), 300, 200)
	end

	self.sel = 1
	local stat_rows = {
		{name=_t"Spellpower", val=self.o.wielder.combat_spellpower, stat_id = "combat_spellpower", delta = 3},
		{name=_t"Spellcrit", val=self.o.wielder.combat_spellcrit, stat_id = "combat_spellcrit", delta = 1},
	}
	self.id = stat_rows[1].stat_id
	self.delta = stat_rows[1].delta

	if mobile then
		local dp = (util and util.dp) or function(v) return v end
		self.c_tut = Textzone.new{width=self.iw, auto_height=true, no_color_bleed=true,
			text=_t"Tap a stat row to select it, then use - / + below to adjust."}
		self.c_points = Textzone.new{width=self.iw, auto_height=true, no_color_bleed=true, text=_points_text:format(self.unused_stats)}
		local min_btn_h = math.max(44, math.floor(dp(44))) + 6
		local btn_w = math.floor(self.iw / 4)
		self.b_dec = Button.new{text="-", width=btn_w, height=min_btn_h, fct=function() self:incStat(-1) end}
		self.b_inc = Button.new{text="+", width=btn_w, height=min_btn_h, fct=function() self:incStat(1) end}
		self.b_done = Button.new{text=_t"Done", width=btn_w, height=min_btn_h, fct=function() self.key:triggerVirtual("EXIT") end}

		local function selectStat(item, sel)
			if not item then return end
			self.sel = sel or self.c_list.sel
			if self.c_list then self.c_list.sel = self.sel end
			self.id, self.delta = item.stat_id, item.delta
			local text = _points_text:format(self.o.unused_stats) .. "    #GOLD#" .. item.name .. "#LAST#"
			if self.c_points.text ~= text then
				self.c_points.text = text
				self.c_points:generate()
			end
		end
		self.c_list = ListColumns.new{width=self.iw, height=self.ih, click_select=true, mobile_preview=true, hide_columns=true,
			columns=statColumns(), list=stat_rows, fct=selectStat, select=selectStat}
		self:loadUI{
			{left=0, top=0, ui=self.c_points},
			{left=0, top=0, ui=self.c_tut},
			{left=0, top=0, ui=self.c_list},
			{left=0, bottom=0, ui=self.b_dec},
			{left=0, bottom=0, ui=self.b_inc},
			{right=0, bottom=0, ui=self.b_done},
		}
		self._mobileLayout = layout
	else
		self.c_tut = Textzone.new{width=math.floor(self.iw / 2 - 10), auto_height=true, no_color_bleed=true, text=_t[[
Keyboard: #00FF00#up key/down key#FFFFFF# to select a stat; #00FF00#right key#FFFFFF# to increase stat; #00FF00#left key#FFFFFF# to decrease a stat.
Mouse: #00FF00#Left click#FFFFFF# to increase a stat; #00FF00#right click#FFFFFF# to decrease a stat.
]]}
		self.c_desc = TextzoneList.new{width=math.floor(self.iw - 10), height=self.ih - self.c_tut.h - 20, no_color_bleed=true}
		self.c_points = Textzone.new{width=math.floor(self.iw - 10), auto_height=true, no_color_bleed=true, text=_points_text:format(self.unused_stats)}

		self.c_list = ListColumns.new{width=math.floor(self.iw - 10), height=self.ih - 10, all_clicks=true, columns=statColumns(), list=stat_rows, fct=function(item, _, v)
			self:incStat(v == "left" and 1 or -1, item.stat_id)
		end, select=function(item, sel) self.sel = sel self.id = item.stat_id self.delta = item.delta end}
		self:loadUI{
			{left=0, top=0, ui=self.c_points},
			{left=0, top=self.c_points.h+15, ui=self.c_list},
		}
	end
	self.key:addBinds{
		EXIT = function()
			game:unregisterDialog(self)
			self:finish()
		end,
	}
	self:setFocus(self.c_list)
	self:setupUI()
	if not mobile then self:update() end
end

function _M:finish()
	local inven = game.player:getInven("MAINHAND")
	local o = game.player:takeoffObject(inven, 1)
	game.player:addObject(inven, o)

	--if self.actor.unused_stats == self.unused_stats then return end
--[=[	local reset = {}
	for tid, act in pairs(self.actor.sustain_talents) do
		if act then
			local t = self.actor:getTalentFromId(tid)
			if t.no_sustain_autoreset then
				game.logPlayer(self.actor, "#LIGHT_BLUE#Warning: You have increased some of your statistics. Talent %s is actually sustained; if it is dependent on one of the stats you changed, you need to re-use it for the changes to take effect.", t.name)
			else
				reset[#reset+1] = tid
			end
		end
	end
	for i, tid in ipairs(reset) do
		self.actor:forceUseTalent(tid, {ignore_energy=true, ignore_cd=true})
		self.actor:forceUseTalent(tid, {ignore_energy=true, ignore_cd=true})
	end
	]=]
end

function _M:incStat(v, id)
	print("inside incStat. self.sel is", self.sel)
	print("inside incStat. id is", self.id)
	local id = self.id
	local delta = self.delta * v
	if v == 1 then
		if self.o.unused_stats <= 0 then
			self:simplePopup(_t"Not enough stat points", _t"You have no stat points left!")
			return
		end
		print(self.o.wielder[id] or "false", self.o.factory_settings.maxes[id] or "false")
		if self.o.wielder[id] >= self.o.factory_settings.maxes[id] then
			self:simplePopup(_t"Stat is at the maximum", _t"You can not increase this stat further!")
			return
		end
	else
		print(self.o.wielder[id] or "false", self.o.factory_settings.mins[id] or "false")
		if self.o.wielder[id] <= self.o.factory_settings.mins[id] then
			self:simplePopup(_t"Impossible", _t"You cannot take out more points!")
			return
		end
		if self.o.wielder[id] + delta <= 0 then
			self:simplePopup(_t"Impossible", _t"You cannot take out more points!")
			return
		end
	end

	local sel = self.sel
	self.o.wielder[id] = self.o.wielder[id] + delta
	if id == "dam" then 
		for k, v in pairs(self.o.wielder["inc_damage"]) do
			self.o.wielder["inc_damage"][k] = v + delta
		end
		if self.o.combat.of_breaching then
			for k, v in pairs(self.o.wielder["resists_pen"]) do
				self.o.wielder["resists_pen"][k] = v + (delta/2)
			end
		end
		--update_secondary(self.o, delta/2, "resists_pen") 
	end
	--self.actor:incStat(sel, v)
	self.o.unused_stats = self.o.unused_stats - v
	self.c_list.list[sel].val = self.o.wielder[id]
	if self.is_mobile and self.c_list.generateRow then
		-- Regenerating the entire list selects row one and resets its key bindings.
		self.c_list:generateRow(self.c_list.list[sel])
		self.c_list:onSelect()
		return
	end
	self.c_list:generate()
	self.c_list.sel = sel
	self.c_list:onSelect()
	self.c_points.text = _points_text:format(self.o.unused_stats)
	self.c_points:generate()
	self:update()
end

--local function update_secondary(o, d, tab)
--	for k, v in pairs(o.wielder[tab]) do
--		o.wielder[tab][k] = v + d
--	end
--end

function _M:update()
	self.c_list.key:addBinds{
		ACCEPT = function() self.key:triggerVirtual("EXIT") end,
		MOVE_LEFT = function() self:incStat(-1) end,
		MOVE_RIGHT = function() self:incStat(1) end,
	}
end

function _M:drawDialog(s)
	-- Description part
	self:drawHBorder(s, self.iw / 2, 2, self.ih - 4)
	local statshelp = (_t[[Keyboard: #00FF00#up key/down key#FFFFFF# to select a stat; #00FF00#right key#FFFFFF# to increase stat; #00FF00#left key#FFFFFF# to decrease a stat.
Mouse: #00FF00#Left click#FFFFFF# to increase a stat; #00FF00#right click#FFFFFF# to decrease a stat.
]]):splitLines(self.iw / 2 - 10, self.font)
	local lines = self.actor.stats_def[self.sel].description:splitLines(self.iw / 2 - 10, self.font)
	for i = 1, #statshelp do
		s:drawColorStringBlended(self.font, statshelp[i], self.iw / 2 + 5, 2 + (i-1) * self.font:lineSkip())
	end
	for i = 1, #lines do
		s:drawColorStringBlended(self.font, lines[i], self.iw / 2 + 5, 2 + (i + #statshelp + 1) * self.font:lineSkip())
	end

	-- Stats
	s:drawColorStringBlended(self.font, ("Stats points left: #00FF00#%s"):tformat(self.actor.unused_stats), 2, 2)
	self:drawWBorder(s, 2, 20, 200)

	self:drawSelectionList(s, 2, 25, self.font_h, {
		_t"Strength", _t"Dexterity", _t"Magic", _t"Willpower", _t"Cunning", _t"Constitution"
	}, self.sel)
	self:drawSelectionList(s, 100, 25, self.font_h, {
		self.actor:getStr(), self.actor:getDex(), self.actor:getMag(), self.actor:getWil(), self.actor:getCun(), self.actor:getCon(),
	}, self.sel)
	self.changed = false
end
