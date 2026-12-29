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

function _M:init()
	Dialog.init(self, _t"New Game", game.w * 0.8, game.h * 0.8)

	self.c_switch = Checkbox.new{default=false, width=math.floor(self.iw / 3 - 40), title=_t"Show all versions", on_change=function() self:switch() end}
	self.c_compat = Checkbox.new{default=true, width=math.floor(self.iw / 3 - 40), title=_t"Show incompatible", on_change=function() self:switch() end}

	self.mobile_picker = util.isMobileUI() and util.isOfflineBuild()
	if not self.mobile_picker then
		self.c_desc = Textzone.new{width=math.floor(self.iw / 3 * 2 - 10), height=self.ih, text=""}
	end
	self:generateList()
	if self.mobile_picker then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		self:resize(game.w, game.h, true)
		self:setupMobilePicker()
		return
	end

	local url = Textzone.new{text=_t"You can get new games at\n#LIGHT_BLUE##{underline}#https://te4.org/games#{normal}#", auto_height=true, auto_width=true, fct=function() util.browserOpenUrl("https://te4.org/games") end}

	self.c_list = ListColumns.new{width=math.floor(self.iw / 3 - 10), height=self.ih - 10 - self.c_switch.h - self.c_compat.h - url.h, scrollbar=true, columns={
		{name=_t"Game Module", width=80, display_prop="name"},
		{name=_t"Version", width=20, display_prop="version_txt"},
	}, list=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

	local sep = Separator.new{dir="horizontal", size=self.ih - 10}
	self:loadUI{
		{left=0, top=0, ui=self.c_list},
		{left=self.c_list.w+sep.w, top=0, ui=self.c_desc},
		{left=0, bottom=url.h+self.c_compat.h, ui=self.c_switch},
		{left=0, bottom=url.h, ui=self.c_compat},
		{left=0, bottom=0, ui=url},
		{left=self.c_list.w + 5, top=5, ui=sep},
	}
	self:setFocus(self.c_list)
	self:setupUI()

	self:select(self.list[1])

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:setupMobilePicker()
	local List = require "engine.ui.List"
	local TextzoneList = require "engine.ui.TextzoneList"
	local function start()
		local row = self.list[self.c_list.sel]
		if row and row == self.c_desc.cur_item then row.mod:fct() end
	end
	self.c_start = Button.new{text=_t"  Play!  ", fct=start}
	self.c_desc = TextzoneList.new{width=self.iw, height=self.ih, scrollbar=true}
	-- Rows have no module fct. Even a repeat tap only previews, while
	-- keyboard ACCEPT still starts the highlighted module.
	self.c_list = List.new{width=self.iw, height=self.ih, list={}, mobile_preview_select=true,
		select=function(row) self:select(row) end,
		fct=function(row, sel, button) if not button then start() end end}
	self:loadUI{
		{left=0, top=0, ui=self.c_list},
		{right=0, top=0, ui=self.c_desc},
		{left=0, bottom=self.c_compat.h+4, ui=self.c_switch},
		{left=0, bottom=0, ui=self.c_compat},
		{right=0, bottom=0, ui=self.c_start},
	}
	self._mobileLayout = function(d)
		-- Checkbox height depends on the current safe area.
		d.c_switch:generate()
		d.c_compat:generate()
		d.ui_by_ui[d.c_switch].bottom = d.c_compat.h + 4
		local left = math.max(math.floor(d.iw * 0.40), d.c_switch.w, d.c_compat.w)
		local right = d.iw - left - 10
		local list = d.c_list
		local h = d.ih - d.c_switch.h - d.c_compat.h - 12
		local button = d.c_start
		button.force_w, button.force_h = right - 16, math.floor(util.dp(44))
		button:generate()
		local desc = d.c_desc
		local old, bar = desc.cur_item, desc.scrollbar
		desc.w, desc.h = right, d.ih - button.h - 8
		desc.h = desc.h - desc.h % desc.font_h
		desc.dest_area.h = desc.h
		desc:generate()
		desc:erase()
		desc.cur_item = nil
		if list.list ~= d.list then
			list._touch_scroll_acc = 0
			list:setList(d.list)
		end
		local visible = list.sel >= list.scroll and list.sel < list.scroll + list.max_display
		list:resizeMobile(left, h, #d.list * list:mobileRowHeight() > h)
		if visible and list.scrollbar then
			list.scroll = util.scroll(list.sel, list.scroll, list.max_display)
			list.scrollbar.pos = list.scroll - 1
		end
		if not desc.cur_item then d:select(d.list[list.sel]) end
		if old == desc.cur_item and bar.max > 0 then
			desc.scrollbar.pos = bar.pos == bar.max and desc.scrollbar.max or math.min(bar.pos, desc.scrollbar.max)
			desc.scroll = desc.scrollbar.pos
		end
	end
	self:setupUI()
end

function _M:on_register()
	if #self.list == 1 and not config.settings.cheat then
		game:unregisterDialog(self)
		local item = self.list[1]
		if self.mobile_picker then item = item.mod end
		item:fct()
	end
end

function _M:select(item)
	if self.mobile_picker then
		self.c_start.disabled = not item
		self.c_desc:switchItem(item or 0, item and item.details or "")
	elseif item and self.uis[2] then
		self.uis[2].ui = item.zone
	end
end

function _M:generateList()
	local list = Module:listModules(true)
	self.list = {}
	self.has_incompatible = false
	for i = 1, #list do
		for j, mod in ipairs(list[i].versions) do
			if not self.c_switch.checked and j > 1 then break end
			if not mod.is_boot and (not mod.show_only_on_cheat or config.settings.cheat) then
				if not self.mobile_picker then mod.name = tstring{{"font","bold"}, {"color","GOLD"}, mod.name, {"font","normal"}} end
				mod.fct = function(mod)
					if mod.no_get_name then
						Module:instanciate(mod, "player", true, false)
					else
						game:registerDialog(require('engine.dialogs.GetText').new(_t"Enter your character's name", "Name", 2, 25, function(text)
							local savename = text:gsub("[^a-zA-Z0-9_-.]", "_")
							if fs.exists(("/%s/save/%s/game.teag"):format(mod.short_name, savename)) then
								Dialog:yesnoPopup(_t"Overwrite character?", _t"There is already a character with this name, do you want to overwrite it?", function(ret)
									if ret == false then Module:instanciate(mod, text, true) end
								end, _t"No", _t"Yes")
							else
								Module:instanciate(mod, text, true)
							end
						end))
					end
				end
				mod.version_txt = ("%d.%d.%d"):format(mod.version[1], mod.version[2], mod.version[3])
				local tstr = tstring{{"font","bold"}, {"color","GOLD"}, _t(mod.long_name), true, true}
				if self.mobile_picker then tstr:add(_t"Version", " ", mod.version_txt, true, true) end
				if mod.incompatible then tstr:add({"font","bold"}, {"color","LIGHT_RED"}, _t"This game is not compatible with your version of T-Engine, you can still try it but it might break.", true, true) end
				tstr:add({"font","normal"}, {"color","WHITE"})
				tstr:merge(_t(mod.description):toTString())
				local row = mod
				if self.mobile_picker then
					local prefix = self.c_switch.checked and (mod.version_txt.."  ") or ""
					row = {name=prefix..mod.name, mod=mod, details=tstr}
				else
					mod.zone = Textzone.new{width=self.c_desc.w, height=self.c_desc.h, text=tstr}
				end

				if self.c_compat.checked or not mod.incompatible then
					table.insert(self.list, row)
				end
				if mod.incompatible then self.has_incompatible = true end
			end
		end
	end
end

function _M:switch()
	self:generateList()
	if self.mobile_picker then
		self:_mobileLayout()
		return
	end
	self.c_list.list = self.list
	self.c_list:generate()
end
