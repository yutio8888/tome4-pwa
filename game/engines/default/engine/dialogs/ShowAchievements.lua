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
local Tiles = require "engine.Tiles"
local Dialog = require "engine.ui.Dialog"
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Image = require "engine.ui.Image"
local Checkbox = require "engine.ui.Checkbox"

--- Dialog for showing achievements
--
-- See also: @{Achievement}
-- @classmod engine.dialogs.ShowAchievements
module(..., package.seeall, class.inherit(Dialog))

function _M:init(title, player)
	self.player = player
	local total = #world.achiev_defs
	local nb = 0
	for id, data in pairs(world.achieved) do nb = nb + 1 end

	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	Dialog.init(self, title or ("Achievements(%s/%s)"):tformat(nb, total), game.w * 0.8, game.h * 0.8)
	if mobile and self.key and self.key.addBind and self.resize then
		self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
		self:resize(self.w, self.h, true, true)
	end

	local dp_fn = (util and util.dp) or function(v) return v end
	local btn_h = mobile and math.min(math.max(44, math.floor(dp_fn(44))), math.max(28, math.floor((self.ih or 180) * 0.22))) or 0
	local close_btn = mobile and require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=function() game:unregisterDialog(self) end} or nil
	if close_btn and close_btn.w > self.iw then
		close_btn.force_w = math.max(16, self.iw - 16)
		if close_btn.generate then close_btn:generate() end
	end
	local bottom_reserve = close_btn and ((close_btn.h or btn_h) + 4) or 0

	self.c_self = Checkbox.new{title=_t"Yours only", default=false, fct=function() end, on_change=function(s) if s then self:switchTo("self") end end}
	self.c_main = Checkbox.new{title=_t"All achieved", default=true, fct=function() end, on_change=function(s) if s then self:switchTo("main") end end}
	self.c_all = Checkbox.new{title=_t"Everything", default=false, fct=function() end, on_change=function(s) if s then self:switchTo("all") end end}

	local cb_uis = {}
	local top_h
	if mobile then
		local cur_x, cur_y, row_h = 0, 0, 0
		for _, cb in ipairs({ self.c_self, self.c_main, self.c_all }) do
			local cw, ch = cb.w or 0, cb.h or 0
			if cur_x > 0 and cur_x + cw > self.iw then
				cur_x = 0
				cur_y = cur_y + row_h + 2
				row_h = 0
			end
			cb_uis[#cb_uis + 1] = { left = cur_x, top = cur_y, ui = cb }
			cur_x = cur_x + cw + 2
			if ch > row_h then row_h = ch end
		end
		top_h = cur_y + row_h + 2
	else
		cb_uis = {
			{left=0, top=0, ui=self.c_self},
			{left=self.c_self.w, top=0, ui=self.c_main},
			{left=self.c_self.w+self.c_main.w, top=0, ui=self.c_all},
		}
		top_h = self.c_self.h
	end
	local avail_body_h = self.ih - top_h - bottom_reserve
	local body_h = math.max(16, avail_body_h)
	local show_img = (not mobile) or (body_h >= 68)
	local img_sz = mobile and (show_img and math.min(64, math.max(24, math.floor(body_h * 0.28))) or 0) or 128

	self.c_image = Image.new{file="trophy_gold.png", width=math.max(1, img_sz), height=math.max(1, img_sz), shadow=true}
	local sep = Separator.new{dir="horizontal", size=math.max(8, (mobile and body_h or (self.ih - 10 - self.c_self.h)) - 4)}
	local list_w = math.max(60, math.floor((self.iw - sep.w) * 0.58))
	local desc_w = math.max(40, self.iw - list_w - sep.w - 2)
	local img_h_used = show_img and (self.c_image.h + 2) or 0
	local desc_h = mobile and math.max(16, body_h - img_h_used) or (self.ih - self.c_self.h)
	self.c_desc = TextzoneList.new{scrollbar=true, width=desc_w, height=desc_h, dest_area=mobile and {h=desc_h} or nil}

	self:generateList("main")
	
	local direct_draw= function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
		-- if there is object and is withing visible bounds
		if item.tex and total_h + h > loffset_y and total_h < loffset_y + dest_area.h then 
			local clip_y_start, clip_y_end = 0, 0
			-- if it started before visible area then compute its top clip
			if total_h < loffset_y then 
				clip_y_start = loffset_y - total_h
			end
			-- if it ended after visible area then compute its bottom clip
			if total_h + h > loffset_y + dest_area.h then 
			   clip_y_end = total_h + h - loffset_y - dest_area.h 
			end

			local one_by_tex_h = 1 / h
			item.tex[1]:toScreenPrecise(x, y, h, h - clip_y_start - clip_y_end, 0, 1, clip_y_start * one_by_tex_h, (h - clip_y_end) * one_by_tex_h)
			return h, h, 0, 0, clip_y_start, clip_y_end
		end 
		return 0, 0, 0, 0, 0, 0
	end

	local cols = (mobile and list_w < 260) and {
		{name=_t"", width={24,"fixed"}, display_prop="--", direct_draw=direct_draw},
		{name=_t"Achievement", width=100, display_prop="name", sort="name"},
	} or {
		{name=_t"", width={24,"fixed"}, display_prop="--", direct_draw=direct_draw},
		{name=_t"Achievement", width=50, display_prop="name", sort="name"},
		{name=_t"Category", width=20, display_prop="category", sort="category"},
		{name=_t"When", width=15, display_prop="when", sort="when"},
		{name=_t"Who", width=15, display_prop="who", sort="who"},
	}

	self.c_list = ListColumns.new{width=list_w, height=mobile and body_h or (self.ih - 10 - self.c_self.h), floating_headers = true, scrollbar=true, sortable=true, columns=cols, list=self.list, fct=function(item) end, select=function(item, sel) self:select(item) end}

	local uis = {}
	for i = 1, #cb_uis do uis[#uis + 1] = cb_uis[i] end
	uis[#uis + 1] = {left=0, top=top_h, ui=self.c_list}
	uis[#uis + 1] = {left=list_w, top=top_h + 2, ui=sep}
	if show_img then
		uis[#uis + 1] = {left=list_w + sep.w + math.max(0, math.floor((desc_w - self.c_image.w) / 2)), top=top_h, ui=self.c_image}
		uis[#uis + 1] = {left=list_w + sep.w, top=top_h + img_h_used, ui=self.c_desc}
	else
		uis[#uis + 1] = {left=list_w + sep.w, top=top_h, ui=self.c_desc}
	end
	if close_btn then
		self.b_close = close_btn
		uis[#uis + 1] = {right=0, bottom=0, ui=close_btn}
	end
	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI()

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:switchTo(kind)
	self:generateList(kind)
	if kind == "self" then self.c_main.checked = false self.c_all.checked = false
	elseif kind == "main" then self.c_self.checked = false self.c_all.checked = false
	elseif kind == "all" then self.c_main.checked = false self.c_self.checked = false
	end

	self.c_list:setList(self.list)
	self.c_desc.items = {}
	self.c_desc:switchItem(nil)
end

function _M:select(item)
	if item then
		local also = ""
		if self.player and self.player.achievements and self.player.achievements[item.id] then
			also = _t"#GOLD#Also achieved by your current character#LAST#\n"
		end
		self.c_image.item = item.tex
		self.c_image.iw = item.tex[6]
		self.c_image.ih = item.tex[7]
		local track = self:getTrack(item.a)
		local desc = ("#GOLD#Achieved on:#LAST# %s\n#GOLD#Achieved by:#LAST# %s\n%s\n#GOLD#Description:#LAST# %s"):tformat(item.when, item.who, also, item.desc):toTString()
		if track then
			desc:add(true, true, {"color","GOLD"}, _t"Progress: ", {"color","LAST"})
			desc:merge(track)
		end
		self.c_desc:switchItem(item, desc)
	end
end

function _M:getTrack(a)
	if a.track then
		local src = self.player
		local id = a.id
		local data = nil
		if a.mode == "world" then
			world.achievement_data = world.achievement_data or {}
			world.achievement_data[id] = world.achievement_data[id] or {}
			data = world.achievement_data[id]
		elseif a.mode == "game" then
			game.achievement_data = game.achievement_data or {}
			game.achievement_data[id] = game.achievement_data[id] or {}
			data = game.achievement_data[id]
		elseif a.mode == "player" then
			src.achievement_data = src.achievement_data or {}
			src.achievement_data[id] = src.achievement_data[id] or {}
			data = src.achievement_data[id]
		end
		return a.track(data, src)
	end
	return nil
end

function _M:generateList(kind)
	local tiles = Tiles.new(16, 16, nil, nil, true)
	local cache = {}

	-- Makes up the list
	local list = {}
	local i = 0
	local function handle(id, data)
		local a = world:getAchievementFromId(id)
		local color = nil
		if self.player and self.player.achievements and self.player.achievements[id] then
			color = colors.simple(colors.LIGHT_GREEN)
		end
		local img = a.image or "trophy_gold.png"
		local tex = cache[img]
		if not tex then
			local image = tiles:loadImage(img)
			if image then
				tex = {image:glTexture()}
				cache[img] = tex
			end
		end
		if not data.notdone or a.show then
			if a.show == "full" or not data.notdone then
				list[#list+1] = { name=a.name, color=color, desc=a.desc, category=a.category or "--", when=data.when, who=data.who, order=a.order, id=id, tex=tex, a=a }
			elseif a.show == "none" then
				list[#list+1] = { name=_t"???", color=color, desc=_t"-- Unknown --", category=a.category or "--", when=data.when, who=data.who, order=a.order, id=id, tex=tex, a=a }
			elseif a.show == "name" then
				list[#list+1] = { name=a.name, color=color, desc=_t"-- Unknown --", category=a.category or "--", when=data.when, who=data.who, order=a.order, id=id, tex=tex, a=a }
			else
				list[#list+1] = { name=a.name, color=color, desc=a.desc, category=a.category or "--", when=data.when, who=data.who, order=a.order, id=id, tex=tex, a=a }
			end
			i = i + 1
		end
	end
	if kind == "self" and self.player and self.player.achievements then
		for id, data in pairs(self.player.achievements) do handle(id, world.achieved[id] or {notdone=true, when="--", who="--"}) end
	elseif kind == "main" then
		for id, data in pairs(world.achieved) do handle(id, data or {notdone=true, when="--", who="--"}) end
	elseif kind == "all" then
		for _, a in ipairs(world.achiev_defs) do handle(a.id, world.achieved[a.id] or {notdone=true, when="--", who="--"}) end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	self.list = list
end
