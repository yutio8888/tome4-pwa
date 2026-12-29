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
local Dialog = require "engine.ui.Dialog"
local List = require "engine.ui.List"
local Button = require "engine.ui.Button"
local Checkbox = require "engine.ui.Checkbox"
local Textzone = require "engine.ui.Textzone"
local Textbox = require "engine.ui.Textbox"
local GetQuantity = require "engine.dialogs.GetQuantity"
local Map = require "engine.Map"
local Text = require "mod.dialogs.MobileDialogText"

module(..., package.seeall, class.inherit(Dialog))

tiles_packs = {
	shockbolt = {name= _t"Modern", order=1},
	ascii = {name= _t"ASCII", order=5},
	ascii_full = {name= _t"ASCII with background", order=6},
	customtiles = {name= _t"Custom Tileset", order=7},
}
if fs.exists("/data/gfx/open_art") then tiles_packs.open_art = {name= _t"ToME Open Art Pack", order=2} end
if util.isBrowser and util.isBrowser() then
	-- The web manager switches packs on restart. Only offer the active
	-- graphical pack and the two text modes in the in-game dialog.
	tiles_packs.customtiles = nil
	if core.browser.gfx then tiles_packs.open_art = nil else tiles_packs.shockbolt = nil end
end
if fs.exists("/data/gfx/cc0_poc") then tiles_packs.cc0_poc = {name= _t"CC0 + AI (Old PoC)", order=3} end
if fs.exists("/data/gfx/altefcat") then tiles_packs.altefcat = {name= _t"Altefcat/Gervais", order=4} end
if fs.exists("/data/gfx/oldrpg") then tiles_packs.oldrpg = {name= _t"Old RPG", order=5} end


local function fitActions(d, first, second)
	local width = math.floor((d.iw - 12) / 2) - 16
	for _, button in ipairs{first, second} do
		button.force_w, button.force_h = width, math.min(util.dp(46), math.floor(d.ih * 0.23))
		button:generate()
	end
	return d.ih - math.max(first.h, second.h) - 10
end

local function fitText(zone, width, height, text)
	local pos = zone.text == text and zone.scrollbar and zone.scrollbar.pos or 0
	zone.text, zone.w, zone.h, zone.dest_area.h = text, width, height, height
	zone.auto_height, zone.scrollbar = false, true
	zone:generate()
	zone.scrollbar.max = math.max(0, zone.scrollbar.max)
	zone.scrollbar.pos = math.min(pos, zone.scrollbar.max)
end

local function mobileMenu(d)
	local label = Textzone.new{width=d.iw, height=80, scrollbar=true, text=""}
	local list = List.new{width=d.iw, nb_items=#d.list, list=d.list, mobile_preview_select=true,
		fct=function(item) d:use(item) end}
	function list:mobileHitTest(x, y, event)
		return (not self.scrollbar or x < self.w - self.scrollbar.w) and List.mobileHitTest(self, x, y, event)
	end
	d.c_list = list
	local choose = Button.new{text=_t"Select", fct=function() list:onUse() end}
	local back = Button.new{text=_t"Back", fct=function()
		if d.cur_sel == "main" then d.key:triggerVirtual("EXIT")
		else d:use{change_sel="main"} end
	end}
	d:loadUI{
		{left=0, top=0, ui=list},
		{left=0, bottom=0, ui=choose},
		{right=0, bottom=0, ui=back},
		{left=0, top=0, ui=label},
	}
	local function preview(item)
		if not item.clipped and d:getFocus() == label then d:setFocus(list) end
		d:toggleDisplay(label, item.clipped)
		if item.clipped then
			local width = d.iw - label.scrollbar.w - label.font:size(" ")
			local text = Text.wrapWords(label.font, item.name, width)
			if label.text ~= text then label.scroll_inertia = 0 end
			fitText(label, d.iw, label.h, text)
		else
			label.text = item.name
		end
	end
	d._mobileLayout = function()
		-- Recompute from the safe-area budget, even after a shorter menu.
		d:resize(util.dp(440), util.dp(360), true)
		local height = fitActions(d, choose, back)
		list.item_height = math.max(44, math.floor(util.dp(d.cur_sel == "main" and 64 or 48)))
		local visible = list.sel >= list.scroll and list.sel < list.scroll + list.max_display
		local function layout(reserve)
			if d.cur_sel == "main" then
				list.item_height = math.min(list.item_height, math.floor((height - reserve) / #d.list))
			end
			local row = list:mobileRowHeight()
			local rows = math.max(1, math.min(#d.list, math.floor((height - reserve) / row)))
			list:resizeMobile(d.iw, rows * row, rows < #d.list)
			local width = d.iw - list.frame_sel.b4.w - list.frame_sel.b6.w - (list.scrollbar and list.scrollbar.w or 0)
			local overflow = false
			for _, item in ipairs(d.list) do
				item.clipped = list.font:size(item.name) > width
				overflow = overflow or item.clipped
			end
			return overflow
		end
		local overflow = layout(0)
		if overflow then layout(2 * label.font_h + 10) end
		if visible then list.scroll = util.scroll(list.sel, list.scroll, list.max_display) end
		d.ui_by_ui[label].top = list.h + 5
		local lines = math.min(3, math.floor((height - list.h - 10) / label.font_h))
		label.w, label.h = d.iw, overflow and math.max(1, lines) * label.font_h or 1
		preview(list.list[list.sel])
		d:resize(util.dp(440), d.h - height + list.h + (overflow and label.h + 10 or 0))
	end
	list.on_select = preview
	d:setFocus(list)
	d:setupUI(false, false)
end

function _M:init()
	self.cur_sel = "main"
	self:generateList()
	self.changed = false

	local mobile = util.isMobileUI()
	Dialog.init(self, _t"Change graphic mode", mobile and util.dp(440) or 300, mobile and util.dp(360) or 20)

	self.key:addBinds{
		EXIT = function()
			if self.changed then
				if self:isTome() then
					game:setupDisplayMode(true)
				else
					local gfx = config.settings.tome.gfx
					game:saveSettings("tome.gfx", ('tome.gfx = {tiles=%q, size=%q, tiles_custom_dir=%q, tiles_custom_moddable=%s, tiles_custom_adv=%s}\n'):format(gfx.tiles, gfx.size, gfx.tiles_custom_dir or "", gfx.tiles_custom_moddable and "true" or "false", gfx.tiles_custom_adv and "true" or "false"))
				end
			end
			game:unregisterDialog(self)
		end,
	}
	if mobile then return mobileMenu(self) end

	self.c_list = List.new{width=self.iw, nb_items=7, list=self.list, fct=function(item) self:use(item) end}

	self:loadUI{
		{left=0, top=0, ui=self.c_list},
	}
	self:setFocus(self.c_list)
	self:setupUI(false, true)
end

function _M:isTome()
	return game.__mod_info.short_name == "tome"
end

function _M:doCustomTiles()
	local mobile = util.isMobileUI()
	local d = Dialog.new(_t"Custom Tileset", mobile and util.dp(520) or 100, mobile and util.dp(370) or 100)

	local help = Textzone.new{width=500, auto_height=true, text=_t[[You can configure the game to use a custom tileset.
You must place all files of your tileset in a subfolder of the modules's data/gfx/ folder, just like the existing tilesets.
Each tile must be correctly named according to the existing tilesets.]]}
	local dir = Textbox.new{title=_t"Folder: ", text="", chars=30, max_len=50, fct=function() end}
	local moddable_tiles = Checkbox.new{title=_t"Use moddable tiles (equipment showing on player)", default=false, fct=function() end }
	local adv_tiles = Checkbox.new{title=_t"Use advanced tiles (transitions, wide tiles, ...)", default=false, fct=function() end }
	local ok = Button.new{text=_t"Use custom tileset", fct=function()
		config.settings.tome.gfx.tiles = "customtiles"
		config.settings.tome.gfx.tiles_custom_dir = dir.text
		config.settings.tome.gfx.tiles_custom_moddable = moddable_tiles.checked
		config.settings.tome.gfx.tiles_custom_adv = adv_tiles.checked
		self.changed = true
		self:use{change_sel = "main"}
		game:unregisterDialog(d)
	end}
	local cancel = Button.new{text=_t"Cancel", fct=function() game:unregisterDialog(d) end}

	d:loadUI{
		{left=0, top=0, ui=help},
		{left=0, top=help.h, ui=dir},
		{left=0, top=help.h+dir.h, ui=moddable_tiles},
		{left=0, top=help.h+dir.h+moddable_tiles.h, ui=adv_tiles},
		{left=0, bottom=0, ui=ok},
		{right=0, bottom=0, ui=cancel},
	}
	d:setFocus(dir)
	if mobile then
		d.key:addBind("EXIT", cancel.fct)
		local instructions = help.text
		d._mobileLayout = function()
			local bottom = fitActions(d, ok, cancel)
			-- Preserve the live edit buffer, cursor and check states across rotation.
			local extra = dir.w - dir.chars * dir.font_mono_w
			dir.chars = util.bound(math.floor((d.iw - extra) / dir.font_mono_w), 1, dir.max_len)
			dir.max_height = math.floor(d.ih * 0.18)
			dir:generate()
			local text = instructions
			for _, box in ipairs{adv_tiles, moddable_tiles} do
				box:generate()
				if box.w > d.iw then
					-- Also expose the unscaled translation in the scrollable instructions.
					text = text .. "\n" .. box.title
					local width = box.tex.w - (box.w - d.iw)
					box.tex.tw = box.tex.tw * width / box.tex.w
					box.tex.w = width
					box.w = d.iw
				end
				bottom = bottom - box.h
				d.ui_by_ui[box].top = bottom
				bottom = bottom - 8
			end
			d.ui_by_ui[dir].top = bottom - dir.h
			fitText(help, d.iw, bottom - dir.h - 8, text)
		end
	end
	d:setupUI(not mobile, not mobile)

	game:registerDialog(d)
end

function _M:use(item)
	if not item then return end

	if item.sub and item.val then
		if item.val == "customsize" then
			game:registerDialog(GetQuantity.new(_t"Tile size", _t"From 10 to 128", Map.tile_w or 64, 128, function(qty)
				qty = math.floor(util.bound(qty, 10, 128))
				self:use{name=qty.."x"..qty, sub=item.sub, val=qty.."x"..qty}
			end, 10))
		elseif item.val == "customtiles" then
			self:doCustomTiles()
		else
			config.settings.tome.gfx[item.sub] = item.val
			self.changed = true
			item.change_sel = "main"
		end
	end

	if item.change_sel then
		self.cur_sel = item.change_sel
		self:generateList()
		self.c_list:setList(self.list)
		if self._mobileLayout then
			self.c_list._touch_scroll_acc = 0
			self:setupUI(false, false)
			self:setFocus(self.c_list)
		end
	end
end

function _M:generateList()
	local list

	if self.cur_sel == "main" then
		local cur = tiles_packs[config.settings.tome.gfx.tiles]
		list = {
			{name=("Select style [current: %s]"):tformat(cur and cur.name or "???"), change_sel="tiles"},
			{name=("Select tiles size [current: %s]"):tformat(config.settings.tome.gfx.size), change_sel="size"},
		}
	elseif self.cur_sel == "tiles" then
		list = {}
		for s, n in pairs(tiles_packs) do
			list[#list+1] = {name=n.name, order=n.order, sub="tiles", val=s}
		end
		table.sort(list, function(a, b) return a.order < b.order end)
	elseif self.cur_sel == "size" then
		list = {
			{name=_t"64x64", sub="size", val="64x64"},
			{name=_t"48x48", sub="size", val="48x48"},
			{name=_t"32x32", sub="size", val="32x32"},
			{name=_t"16x16", sub="size", val="16x16"},
			{name=_t"Custom", sub="size", val="customsize"},
		}
	end

	self.list = list
end
