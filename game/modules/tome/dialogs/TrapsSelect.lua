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
--local Base = require "engine.ui.Base"
local Dialog = require "engine.ui.Dialog"
local Textzone = require "engine.ui.Textzone"
local List = require "engine.ui.List"
local Talents = require"engine.interface.ActorTalents"

module(..., package.seeall, class.inherit(Dialog))

--- Dialog to pick traps to prepare
-- @param title -- dialog title
-- @param text -- text to display in dialog
-- @param actor -- talent user (player)
-- @param dialog_talent -- talent invoking this dialog
-- @param max_traps -- maximum number of traps to select
-- @param trap_tids -- list {tid=level,...} of tids and level required to choose from
-- returns traps_selected (table), starting_traps (table) when called with :talentDialog(<this dialog>)
function _M:init(title, actor, text, dialog_talent, max_traps, trap_tids)
	self.actor = actor
	self.text = text
	self.talent = dialog_talent
	self.mastery_level = actor:getTalentLevelRaw(dialog_talent)
	self.max_traps = max_traps or 1
	self.trap_tids = {}
	for tid, level in pairs(trap_tids or Talents.trap_mastery_tids) do
		if game.state:unlockTalentCheck(tid, actor) or actor:knowTalent(tid) then self.trap_tids[tid] = level end
	end
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	Dialog.init(self, title or _t"Select Traps", mobile and (game.w * 0.92) or math.max(900, game.w * 0.8), mobile and (game.h * 0.90) or math.max(700, game.h * 0.8))
	if mobile and self.key and self.key.addBind and self.resize then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		self:resize(self.w, self.h, true, true)
	end
	
	-- keep track of traps selected
	self.traps_selected = {}
	self.num_sel = 0
	for tid, level in pairs(self.trap_tids) do
		if actor:knowTalent(tid) and tid ~= actor.trap_primed then self.traps_selected[tid] = true self.num_sel = self.num_sel + 1 end
	end
	self.starting_traps = table.clone(self.traps_selected)
--table.set(game, "debug", "TrapsSelect", self) -- debugging
	self:generateList()
	local text_w, text_h = self.font:size(text)
	if mobile then
		local dp_fn = (util and util.dp) or function(v) return v end
		local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(30, math.floor((self.ih or 200) * 0.24)))
		local btn_w = math.max(12, math.min(dp_fn(104), math.floor((self.iw - 16) / 3) - 16))
		local Button = require "engine.ui.Button"
		local TextzoneList = require "engine.ui.TextzoneList"
		local b_confirm = Button.new{text=_t"Confirm", width=btn_w, height=btn_h, fct=function()
			if self.list and self.list[1] and self.list[1].action then
				self.list[1].action(self)
			end
		end}
		local b_close = Button.new{text=_t"Close", width=btn_w, height=btn_h, fct=function() game:unregisterDialog(self) end}
		self.b_toggle = Button.new{text=_t"Toggle", width=btn_w, height=btn_h, fct=function()
			local item = self.list[self.c_list.sel]
			if item and item.talent then self:use(item) end
		end}
		local eff_btn_h = math.max(b_confirm.h, b_close.h, self.b_toggle.h)
		local c_desc = Textzone.new{width=self.iw, auto_height=true, text=self.text or _t"Select traps to prepare:"}
		local max_desc_h = math.max(20, math.min(math.floor(self.ih * 0.25), math.max(20, self.ih - eff_btn_h - 48)))
		if c_desc.h > max_desc_h then
			c_desc = Textzone.new{width=self.iw, height=max_desc_h, scrollbar=true, text=self.text or _t"Select traps to prepare:"}
		end
		local list_h = math.max(24, self.ih - c_desc.h - eff_btn_h - 8)
		local half_w = math.floor((self.iw - 8) / 2)
		self.c_desc = TextzoneList.new{width=half_w, height=list_h, scrollbar=true, no_color_bleed=true}
		local c_list = List.new{width=half_w, height=list_h, list=self.list, scrollbar=true, fct=function(item, sel, button)
			-- List passes a button for taps, but no button for keyboard ACCEPT.
			if not button or item.action then self:use(item) end
		end, select=function(item)
			self.b_toggle.disabled = not item.talent
			if not item.talent then
				self.c_desc:switchItem(item, item.label)
				return
			end
			-- The single-line list may clip the preparation status. Only the
			-- heading changes when toggling, so reuse the talent description.
			if item.preview_name == item.name and self.c_desc:switchItem(item) then return end
			if not item.desc then
				local previous = actor.turn_procs.trap_mastery_tid
				actor.turn_procs.trap_mastery_tid = dialog_talent.id
				local ok, desc = pcall(actor.getTalentFullDescription, actor, item.talent, 1, {force_level=1})
				actor.turn_procs.trap_mastery_tid = previous
				if not ok then error(desc, 0) end
				item.desc = tostring(desc)
			end
			item.preview_name = item.name
			self.c_desc:switchItem(item, ("#GOLD#%s#LAST#\n%s"):tformat(item.name, item.desc), true)
		end}
		self.c_list = c_list
		self.b_confirm = b_confirm
		self.b_close = b_close
		self:loadUI{
			{left=0, top=0, ui=c_desc},
			{left=0, top=c_desc.h + 4, ui=c_list},
			{right=0, top=c_desc.h + 4, ui=self.c_desc},
			{left=0, bottom=0, ui=b_confirm},
			{hcenter=0, bottom=0, ui=self.b_toggle},
			{right=0, bottom=0, ui=b_close},
		}
		self:setFocus(c_list)
		self:setupUI(false, false)
	else
		local c_desc = Textzone.new{width=400, auto_height=true, text=self.text or _t"Select traps to prepare:"}
		local c_list = List.new{width=400, height=math.min(game.h*.75, (text_h+5)*(#self.list+1)), nb_items=#self.list, list=self.list, scrollbar=true, fct=function(item) self:use(item) end}
		-- tooltips
		c_list.on_select = function(item)
			if item.talent then
				actor.turn_procs.trap_mastery_tid = dialog_talent.id
				game:tooltipDisplayAtMap(game.w, game.h, ("#GOLD#%s#LAST#\n%s"):tformat(item.talent.name, tostring(actor:getTalentFullDescription(item.talent, 1, {force_level=1}))))
				actor.turn_procs.trap_mastery_tid = nil
			end
		end
		self.c_list = c_list

		self:loadUI{
			{left=0, top=0, ui=c_desc},
			{left=0, bottom=0, ui=c_list},
		}
		self:setFocus(c_list)
		self:setupUI(true, true)
	end

	self.key:addCommands{ __TEXTINPUT = function(c) if self.list and self.list.chars[c] then self:use(self.list[self.list.chars[c]]) end end}
	self.key:addBinds{ EXIT = function()
			game:unregisterDialog(self)
		end,
		LUA_CONSOLE = function()
			if config.settings.cheat then
				local DebugConsole = require "engine.DebugConsole"
				game:registerDialog(DebugConsole.new())
			end
		end,}
end

function _M:on_register()
game.log("starting trap selection dialog")
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

-- generate text and select color to display item
function _M:formatItem(item)
	if item.label then
		item.name = ("%s) %s"):format(item.char or "  ", item.label)
	elseif item.tid and item.tier then
		local add_text = ""
		item.color = nil
		if self.actor.trap_primed == item.tid then
			if self.traps_selected[item.tid] then
				item.color = colors_simple.AQUAMARINE
				add_text = _t" (replacing instant trigger)"
			else
				item.color = colors_simple.SALMON
				add_text = _t" (primed trigger)"
			end
		elseif self.traps_selected[item.tid] then
			if self.starting_traps[item.tid] then
				item.color = colors_simple.LIGHT_BLUE
				add_text = _t" (prepared)"
			else
				item.color = colors_simple.LIGHT_GREEN
				add_text = _t" (preparing)"
			end
		else
			if self.starting_traps[item.tid] then
				item.color = colors_simple.LIGHT_RED
				add_text = _t" (dismantling)"
			elseif item.tier > self.mastery_level then
				item.color = colors_simple.GREY
				add_text = _t" (need more skill)"
			elseif item.unlearnable then
				item.color = colors_simple.GREY
				add_text = (" (%s)"):tformat(item.unlearnable)
			end
		end
		item.name = ("%s) Tier %d: %s%s"):tformat(item.char or "  ", item.tier, item.talent.name, add_text)
	end
end

-- item selected
function _M:use(item)
	if not item then return end
	if item.action then item.action(self) end
	if item.tid and item.tier then -- toggle trap selection
		local tid = item.tid
		if item.unlearnable and not self.traps_selected[tid] then
			game.logPlayer(self.actor, "#LIGHT_BLUE#You cannot prepare this trap: %s.", item.unlearnable)
		elseif item.tier > self.mastery_level and not self.traps_selected[tid] then
			game.logPlayer(self.actor, "#LIGHT_BLUE#You need more skill to prepare this trap.")
		else
			if tid == self.actor.trap_primed then
				game.logPlayer(self.actor, "#LIGHT_BLUE#Preparing trap with normal trigger.")
			end
			self.traps_selected[tid] = not self.traps_selected[tid]
			self.num_sel = self.num_sel + (self.traps_selected[tid] and 1 or -1)
			item.color = self.traps_selected[tid] and colors_simple.LIGHT_GREEN or colors_simple.LIGHT_RED
			self:formatItem(item)
			self.c_list:drawItem(item)
			if self.c_desc and self.c_desc.cur_item == item then self.c_list:onSelect() end
		end
	end
end

function _M:generateList()
	local list = {{label=_t"Accept these selections", tier=0, color = colors_simple.GOLD,
		action=function()
			if self.num_sel <= self.max_traps then
				self.actor:talentDialogReturn(self.traps_selected, self.starting_traps)
				game:unregisterDialog(self)
			else
				game.logPlayer(self.actor, "#LIGHT_BLUE#You cannot prepare more than %d traps.", self.max_traps)
			end
		end}}
	for tid, tier in pairs(self.trap_tids) do
		local t = self.actor:getTalentFromId(tid)
		local canlearn, unlearnable = self.actor:canLearnTalent(t)
		list[#list+1] = {talent=t, tid=tid, tier=tier, unlearnable=unlearnable}
	end
	table.sort(list, function(a, b) return a.tier < b.tier end)

	local chars = {}
	for i, item in ipairs(list) do
		local char = self:makeKeyChar(i)
		item.char = char
		self:formatItem(item)
		chars[char] = i
	end
	list.chars = chars
	
	self.list = list
end
