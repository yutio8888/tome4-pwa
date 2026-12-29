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
local ListColumns = require "engine.ui.ListColumns"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"

--- ShowPickupFloor
-- @classmod engine.dialogs.ShowPickupFloor
module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

local function getMobilePickupDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea()) or (util and util.getSafeArea and util.getSafeArea())
	local dp0 = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x = math.min(math.max(12, math.floor(dp0(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(8, math.floor(dp0(16))), math.floor(sh * 0.06))
	local dw = math.min(sw, math.max(240, math.floor(sw - pad_x * 2)))
	local dh = math.min(sh, math.max(180, math.floor(sh - pad_y * 2)))
	return dw, dh, sw, sh
end

local function clampThreeButtons(b1, b2, b3, max_total_w, gap)
	if not (b1 and b2 and b3) then return end
	local total_w = (b1.w or 0) + (b2.w or 0) + (b3.w or 0) + gap * 2
	if total_w <= max_total_w then return end
	local avail = math.max(3, max_total_w - gap * 2)
	local cur = math.max(1, (b1.w or 0) + (b2.w or 0) + (b3.w or 0))
	local w1 = math.max(1, math.floor(avail * ((b1.w or 1) / cur)))
	local w2 = math.max(1, math.floor(avail * ((b2.w or 1) / cur)))
	local w3 = math.max(1, avail - w1 - w2)
	for _, pair in ipairs({ { b1, w1 }, { b2, w2 }, { b3, w3 } }) do
		pair[1].force_w = math.max(1, pair[2] - 16)
		if pair[1].generate then pair[1]:generate() end
	end
	if (b1.w or 0) + (b2.w or 0) + (b3.w or 0) + gap * 2 > max_total_w then
		local each = math.max(1, math.floor((max_total_w - gap * 2) / 3))
		local rem = math.max(1, max_total_w - gap * 2 - each * 2)
		b1.force_w = math.max(1, each - 16)
		b2.force_w = math.max(1, each - 16)
		b3.force_w = math.max(1, rem - 16)
		if b1.generate then b1:generate() end
		if b2.generate then b2:generate() end
		if b3.generate then b3:generate() end
	end
end

local function isObjectIdentifiedSafeEngine(o)
	if type(o) ~= "table" then return false end
	if type(o.isIdentified) ~= "function" then return false end
	local ok, res = pcall(o.isIdentified, o)
	return (ok and res == true) and true or false
end

function _M:init(title, x, y, filter, action, takeall, actor)
	self.x, self.y = x, y
	self.filter = filter
	self.action = action
	self.actor = actor
	self.takeall_label = takeall
	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.selected_obj = nil
	local mobile = self.is_mobile
	if mobile then
		local dw, dh, sw, sh = getMobilePickupDims()
		Dialog.init(self, title or _t"Pickup", dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() end)
			self:resize(self.w, self.h, true, true)
			self._desired_w = self.w
			self._desired_h = self.h
		end
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout()
		self:generateList()
		self:updateMobileActionBar()
		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
	else
		Dialog.init(self, title or _t"Pickup", math.max(800, game.w * 0.8), math.max(600, game.h * 0.8))

		local takeall_btn = Button.new{text=takeall or _t"(*) Take all", width=self.iw - 40, fct=function() self:takeAll() end}
		local top_off = takeall_btn.h
		local body_h = self.ih - top_off

		self.c_desc = TextzoneList.new{width=math.floor(self.iw / 2 - 10), height=body_h, no_color_bleed=true}

		local pickup_cols = {
			{name=_t"", width={20,"fixed"}, display_prop="char"},
			{name=_t"", width={24,"fixed"}, display_prop="object", sort="sortname", direct_draw=function(item, x, y) item.object:toScreen(nil, x+4, y, 16, 16) end},
			{name=_t"Item", width=72, display_prop="sortname"},
			{name=_t"Category", width=20, display_prop="cat"},
			{name=_t"Enc.", width=8, display_prop="encumberance"},
		}

		self.c_list = ListColumns.new{width=math.floor(self.iw / 2 - 10), height=self.ih - 10 - top_off, scrollbar=true, columns=pickup_cols, list={}, fct=function(item)
			self:use(item)
		end, select=function(item, sel) self:select(item) end}

		self:generateList()

		self:loadUI{
			{left=0, top=takeall_btn.h, ui=self.c_list},
			{right=0, top=takeall_btn.h, ui=self.c_desc},
			{hcenter=0, top=0, ui=takeall_btn},
			{hcenter=0, top=takeall_btn.h + 5, ui=Separator.new{dir="horizontal", size=self.ih - takeall_btn.h - 10}},
		}
	end
	self:setFocus(self.c_list)
	self:setupUI()

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if c == '*' then self:takeAll() return end
			if self.list and self.list.chars[c] then
				local target = self.list[self.list.chars[c]]
				if self.is_mobile and target and target.object and self.filter then
					local ok_f, allowed = pcall(self.filter, target.object)
					if not ok_f or not allowed then
						self:generateList()
						return
					end
				end
				self:use(target)
			end
		end,
	}
	self.key:addBinds{
		ACCEPT = function()
			if self.is_mobile then
				self:mobilePickupSelected()
				return
			end
			self:use(self.c_list.list[self.c_list.sel])
		end,
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:_measureMobileEncWidth()
	local dp_fn = (util and util.dp) or function(v) return v end
	local enc_hdr = (_t and _t("Enc.")) or "Enc."
	local hdr_w, val_w = 28, 34
	local mfont = self.font_bold or self.font
	if mfont and type(mfont.size) == "function" then
		local ok1, w1 = pcall(mfont.size, mfont, enc_hdr)
		if ok1 and type(w1) == "number" and w1 > 0 then hdr_w = w1 end
	end
	if self.font and type(self.font.size) == "function" then
		local ok2, w2 = pcall(self.font.size, self.font, "123.45")
		if ok2 and type(w2) == "number" and w2 > 0 then val_w = w2 end
	end
	local cell_pad = 18
	local enc_min_w = math.floor(dp_fn(44))
	return math.max(enc_min_w, math.ceil(math.max(hdr_w, val_w)) + cell_pad)
end

function _M:_makeMobilePickupCols(list_w)
	local dp_fn = (util and util.dp) or function(v) return v end
	local scrollbar_w = 16
	local icon_col_w = math.min(math.max(24, math.floor(dp_fn(34))), math.max(24, math.floor(list_w * 0.20)))
	local needed_enc_w = self:_measureMobileEncWidth()
	local min_name_floor = 48
	local max_enc_w = math.max(0, list_w - scrollbar_w - min_name_floor)
	local enc_col_w = needed_enc_w
	local min_name_w = math.max(min_name_floor, math.floor(dp_fn(60)))
	local min_cat_w = math.max(44, math.floor(dp_fn(52)))

	local icon_draw = function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
		if not item.object then return 0, 0, 0, 0, 0, 0 end
		local cw = w or icon_col_w
		local ch = h or icon_col_w
		local fbo_clip = (core.display.FBOActive and core.display.FBOActive() and item.object.getEntityFinalTexture and total_h and loffset_y and dest_area) and true or false
		local row_clip_top = fbo_clip and math.max(0, loffset_y - total_h) or 0
		local row_clip_bot = fbo_clip and math.max(0, (total_h + ch) - (loffset_y + dest_area.h)) or 0
		local avail = math.min(math.floor(cw - 4), math.floor(ch - 4))
		if avail <= 0 then return 0, 0, 0, 0, row_clip_top, row_clip_bot end
		local icon_s = avail
		local pad_x = math.floor((cw - icon_s) * 0.5)
		local pad_y = math.floor((ch - icon_s) * 0.5)
		if fbo_clip then
			local icon_top = total_h + pad_y
			local icon_bot = icon_top + icon_s
			if icon_bot > loffset_y and icon_top < loffset_y + dest_area.h then
				local clip_top = math.max(0, loffset_y - icon_top)
				local clip_bot = math.max(0, icon_bot - (loffset_y + dest_area.h))
				local draw_h = icon_s - clip_top - clip_bot
				if draw_h > 0 then
					local texture = item.object:getEntityFinalTexture(nil, icon_s, icon_s)
					if texture then
						local draw_y = y + math.max(0, pad_y - row_clip_top)
						texture:toScreenPrecise(x + pad_x, draw_y, icon_s, draw_h, 0, 1, clip_top / icon_s, (icon_s - clip_bot) / icon_s)
					end
				end
			end
			return icon_s, icon_s, 0, 0, row_clip_top, row_clip_bot
		end
		item.object:toScreen(nil, x + pad_x, y + pad_y, icon_s, icon_s)
		return icon_s, icon_s, 0, 0, 0, 0
	end

	local icon_col = {name=_t"", width={icon_col_w,"fixed"}, display_prop="object", sort="sortname", direct_draw=icon_draw}
	local name_col = {name=_t"Item", width=74, display_prop="sortname"}
	local cat_col = {name=_t"Category", width=26, display_prop="cat"}
	local enc_col = {name=_t"Enc.", width={enc_col_w,"fixed"}, display_prop="encumberance"}

	local rem_w = list_w - icon_col_w - scrollbar_w - enc_col_w
	if needed_enc_w <= max_enc_w then
		if rem_w >= min_name_w + min_cat_w then
			return { icon_col, name_col, cat_col, enc_col }
		elseif rem_w >= min_name_w then
			name_col.width = 100
			return { icon_col, name_col, enc_col }
		else
			name_col.width = 100
			return { name_col, enc_col }
		end
	else
		name_col.width = 100
		return { name_col }
	end
end

function _M:_buildMobileLayout()
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = math.max(2, math.min(4, math.floor(dp_fn(4))))
	local req_btn_h = math.min(math.max(38, math.floor(dp_fn(42))), math.max(34, math.floor((self.ih or 240) * 0.25)))
	local max_per = math.max(24, math.floor((self.iw - gap * 2) / 3))
	local act_w = math.min(max_per, math.max(48, math.floor(dp_fn(110))))
	local all_w = math.min(max_per, math.max(48, math.floor(dp_fn(120))))
	local close_w = math.min(max_per, math.max(44, math.floor(dp_fn(84))))

	self.b_mobile_pickup = Button.new{text=mtr("Pick Up", "拾取"), width=math.max(1, act_w - 16), height=req_btn_h, disabled=true, fct=function() self:mobilePickupSelected() end}
	self.b_mobile_takeall = Button.new{text=self.takeall_label or mtr("Pick Up All", "全部拾取"), width=math.max(1, all_w - 16), height=req_btn_h, disabled=(not self.list or #self.list == 0), fct=function() self:takeAll() end}
	self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), width=math.max(1, close_w - 16), height=req_btn_h, fct=function()
		if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
	end}
	clampThreeButtons(self.b_mobile_pickup, self.b_mobile_takeall, self.b_mobile_close, self.iw, gap)
	local real_btn_h = math.max(self.b_mobile_pickup.h or req_btn_h, self.b_mobile_takeall.h or req_btn_h, self.b_mobile_close.h or req_btn_h)

	local body_h = math.max(1, self.ih - real_btn_h - gap)
	local vsep = Separator.new{dir="horizontal", size=math.max(1, body_h - 4)}
	local avail_w = math.max(2, self.iw - vsep.w)
	local half_w = math.max(1, math.floor(avail_w * 0.5))
	local enc_need = self:_measureMobileEncWidth()
	local min_list_for_enc = enc_need + 16 + 48
	local max_list_w = math.max(half_w, math.min(math.floor(avail_w * 0.60), math.max(half_w, avail_w - 96)))
	local list_w = (half_w < min_list_for_enc and min_list_for_enc <= max_list_w) and min_list_for_enc or half_w
	local desc_w = math.max(1, avail_w - list_w)

	self.c_desc = TextzoneList.new{width=desc_w, height=body_h, scrollbar=true, focus_check=true, dest_area={h=body_h}, no_color_bleed=true}
	local pickup_cols = self:_makeMobilePickupCols(list_w)
	self.c_list = ListColumns.new{width=list_w, height=body_h, scrollbar=true, click_select=true,
		mobile_preview=function(item) return self.cur_item == item end, columns=pickup_cols, list={}, fct=function(item)
		self:select(item)
	end, select=function(item, sel) self:select(item) end}

	self:loadUI{
		{left=0, top=0, ui=self.c_list},
		{left=list_w, top=2, ui=vsep},
		{left=list_w + vsep.w, top=0, ui=self.c_desc},
		{left=0, bottom=0, ui=self.b_mobile_pickup},
		{right=self.b_mobile_close.w + gap, bottom=0, ui=self.b_mobile_takeall},
		{right=0, bottom=0, ui=self.b_mobile_close},
	}
	self:setFocus(self.c_list)
end

function _M:_mobileReflow()
	if not self.is_mobile then return false end
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	local dw, dh, sw, sh = getMobilePickupDims()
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
		local prev_obj = self.selected_obj
		local prev_scroll = (self.c_list and self.c_list.scrollbar and self.c_list.scrollbar.pos) or 0

		self:_buildMobileLayout()
		self:setupUI(false, false)
		self.selected_obj = prev_obj
		self:generateList()
		if self.c_list and self.c_list.scrollbar then
			self.c_list.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_list.scrollbar.max or 0))
		end
		self:updateMobileActionBar()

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

function _M:buildMobileFloorEntry(o, idx, i, char, enc)
	local known = isObjectIdentifiedSafeEngine(o)
	local display_name
	if known then
		local ok_n, raw_n = pcall(o.getName, o, { no_add_name = true })
		display_name = (ok_n and type(raw_n) == "string" and raw_n ~= "") and raw_n or mtr("Item", "物品")
	else
		if type(o.getUnidentifiedName) == "function" then
			local ok_u, u = pcall(o.getUnidentifiedName, o)
			if ok_u and type(u) == "string" and u ~= "" then
				display_name = u:gsub("~", ""):gsub("&", "a")
			end
		end
		display_name = display_name or mtr("Unidentified item", "未鉴定物品")
	end
	local sortname = (type(display_name.toString) == "function" and display_name:toString() or tostring(display_name)):removeColorCodes()
	local color = { 255, 255, 255 }
	if known and type(o.getDisplayColor) == "function" then
		local ok_c, c = pcall(o.getDisplayColor, o)
		if ok_c and type(c) == "table" then color = c end
	end
	local cat = known and ((_t and _t(o.subtype, "entity subtype")) or o.subtype or "") or mtr("Unknown", "未知")
	return { char=char, name=display_name, sortname=sortname, color=color, object=o, item=idx, cat=cat, encumberance=enc, desc=nil }
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

local function findObjectOnFloor(x, y, target, hint_idx)
	if not (target and game and game.level and game.level.map and game.level.map.getObject) then return nil end
	local map = game.level.map
	if hint_idx and map:getObject(x, y, hint_idx) == target then return hint_idx end
	local idx = 1
	while true do
		local o = map:getObject(x, y, idx)
		if not o then return nil end
		if o == target then return idx end
		idx = idx + 1
	end
end

local function syncListPrevSel(lc)
	if not lc then return end
	lc.prev_sel = lc.sel
	lc.prevrow = lc.sel
end

function _M:used()
	if self.taking_all then return end
	self:generateList()
	if #self.list == 0 then
		self.selected_obj = nil
		self.cur_item = nil
		if self.is_mobile then
			syncListPrevSel(self.c_list)
			self:updateMobileActionBar()
		end
		game:unregisterDialog(self)
		return false
	end
	if self.is_mobile then
		return true
	end
	self:select(self.c_list.list[self.c_list.sel])
	return true
end

function _M:select(item)
	if self.is_mobile then
		if self._suppress_mobile_select then return end
		if self.c_desc and self.c_desc.erase then self.c_desc:erase() end
		if item and item.object then
			self.cur_item = item
			self.selected_obj = item.object
			local desc = item.desc
			if desc == nil then
				local o = item.object
				if isObjectIdentifiedSafeEngine(o) and type(o.getDesc) == "function" then
					local ok_d, d = pcall(o.getDesc, o)
					desc = (ok_d and d) or item.name
				elseif isObjectIdentifiedSafeEngine(o) then
					desc = item.name
				else
					local safe_name = (type(item.name) == "string" and item.name ~= "") and item.name or mtr("Unidentified item", "未鉴定物品")
					desc = safe_name .. "\n\n#GREY#" .. mtr("You need to identify this item to learn more about it.", "需要鉴定此物品以了解其详细属性。") .. "#LAST#"
				end
				if type(desc) == "string" and type(desc.toTString) == "function" then
					local ok_ts, ts = pcall(desc.toTString, desc)
					if ok_ts and ts then desc = ts end
				end
				item.desc = desc
			end
			if desc ~= nil then
				self.c_desc:switchItem(item, desc, true)
			end
		else
			self.cur_item = nil
			self.selected_obj = nil
		end
		self:updateMobileActionBar()
		return
	end
	if item then
		self.c_desc:switchItem(item, item.desc)
	end
end

function _M:resolveMobileSelection()
	if not self.selected_obj then
		syncListPrevSel(self.c_list)
		return nil
	end
	local target = self.selected_obj
	if self.filter then
		local ok_f, allowed = pcall(self.filter, target)
		if not ok_f or not allowed then
			self.selected_obj = nil
			self.cur_item = nil
			syncListPrevSel(self.c_list)
			return nil
		end
	end
	local hint_idx = (self.cur_item and self.cur_item.object == target) and self.cur_item.item or nil
	local live_idx = findObjectOnFloor(self.x, self.y, target, hint_idx)
	if live_idx and type(self.list) == "table" then
		for i = 1, #self.list do
			local entry = self.list[i]
			if entry and entry.object == target then
				entry.item = live_idx
				self.cur_item = entry
				if self.c_list then
					self.c_list.sel = i
					syncListPrevSel(self.c_list)
				end
				return entry
			end
		end
	end
	self.selected_obj = nil
	self.cur_item = nil
	syncListPrevSel(self.c_list)
	return nil
end

function _M:updateMobileActionBar()
	if not self.is_mobile or not self.b_mobile_pickup then return end
	local has_sel = (self.selected_obj ~= nil and self.cur_item ~= nil and self.cur_item.object == self.selected_obj)
	self.b_mobile_pickup.disabled = not has_sel
	if self.b_mobile_takeall then
		self.b_mobile_takeall.disabled = (not self.list or #self.list == 0)
	end
end

function _M:mobilePickupSelected()
	local entry = self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	self:use(entry)
	return true
end

function _M:takeAll()
	self.taking_all = true
	if self.is_mobile then
		local objs = {}
		for i = #self.list, 1, -1 do
			if self.list[i] and self.list[i].object then
				objs[#objs + 1] = self.list[i].object
			end
		end
		for i = 1, #objs do
			local allowed = true
			if self.filter then
				local ok_f, res_f = pcall(self.filter, objs[i])
				allowed = (ok_f and res_f) and true or false
			end
			if allowed then
				local live_idx = findObjectOnFloor(self.x, self.y, objs[i])
				if live_idx then
					self.action(objs[i], live_idx)
				end
			end
		end
	else
		for i = #self.list, 1, -1 do self.action(self.list[i].object, self.list[i].item) end
	end
	game:unregisterDialog(self)
end

function _M:use(item)
	if self.is_mobile then
		if not (item and item.object) then
			return self:used()
		end
		if self.filter then
			local ok_f, allowed = pcall(self.filter, item.object)
			if not ok_f or not allowed then
				self:generateList()
				return false
			end
		end
		local live_idx = findObjectOnFloor(self.x, self.y, item.object, item.item)
		if not live_idx then
			self:generateList()
			return false
		end
		self.action(item.object, live_idx)
		return self:used()
	end
	if item and item.object then
		self.action(item.object, item.item)
	end
	return self:used()
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	list.chars = {}
	local idx = 1
	local i = 1
	while true do
		local o = game.level.map:getObject(self.x, self.y, idx)
		if not o then break end
		if not self.filter or self.filter(o) then
			local char = self:makeKeyChar(i)
			list.chars[char] = i

			local enc = 0
			o:forAllStack(function(o) enc=enc+o.encumber end)

			if self.is_mobile then
				list[#list+1] = self:buildMobileFloorEntry(o, idx, i, char, enc)
			else
				list[#list+1] = { char=char, name=o:getName(), sortname=o:getName():toString():removeColorCodes(), color=o:getDisplayColor(), object=o, item=idx, cat=_t(o.subtype, "entity subtype"), encumberance=enc, desc=o:getDesc() }
			end
			i = i + 1
		end
		idx = idx + 1
	end
	self.list = list

	if self.is_mobile then
		local prev_obj = self.selected_obj
		self._suppress_mobile_select = true
		local ok, err = pcall(function()
			self.c_list:setList(self.list)
		end)
		self._suppress_mobile_select = false
		if not ok then error(err, 0) end
		self.selected_obj = prev_obj
		local entry = self:resolveMobileSelection()
		self:select(entry)
		return
	end
	self.c_list:setList(self.list)
end
