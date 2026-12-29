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
local Button = require "engine.ui.Button"
local Inventory = require "engine.ui.Inventory"
local Separator = require "engine.ui.Separator"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Map = require "engine.Map"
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

local function formatGoldNum(v)
	local n = tonumber(v)
	if type(n) ~= "number" or n ~= n or math.abs(n) == math.huge then
		return "0"
	end
	local rounded = math.floor(n + 0.5)
	if math.abs(n - rounded) < 0.005 then
		return ("%d"):format(rounded)
	end
	local r1 = math.floor(n * 10 + 0.5) / 10
	if math.abs(n - r1) < 0.005 then
		return ("%.1f"):format(r1)
	end
	return ("%.2f"):format(n)
end

local function stripColorTags(s)
	return (tostring(s or ""):gsub("#[^#]*#", ""))
end

local function measurePlainWidth(font, text)
	local plain = stripColorTags(text)
	if font and type(font.size) == "function" then
		local ok, w = pcall(font.size, font, plain)
		if ok and type(w) == "number" then return w end
	end
	return #plain * 8
end

local function clampButtonPairWidth(b1, b2, max_total_w, gap)
	if not b1 or not b2 then return end
	local w1 = b1.w or 0
	local w2 = b2.w or 0
	if w1 + gap + w2 <= max_total_w then return end
	local avail = math.max(2, max_total_w - gap)
	local total = math.max(1, w1 + w2)
	local nw1 = math.max(1, math.floor(avail * (w1 / total)))
	local nw2 = math.max(1, avail - nw1)
	if b1.force_w ~= nil or b1.generate then
		b1.force_w = math.max(1, nw1 - 16)
		if b1.generate then b1:generate() end
	end
	if b2.force_w ~= nil or b2.generate then
		b2.force_w = math.max(1, nw2 - 16)
		if b2.generate then b2:generate() end
	end
	-- Final guard if Button.lua's +16 chrome still pushed slightly past max_total_w
	if (b1.w or 0) + gap + (b2.w or 0) > max_total_w then
		local half = math.max(1, math.floor((max_total_w - gap) / 2))
		b1.force_w = math.max(1, half - 16)
		b2.force_w = math.max(1, (max_total_w - gap - half) - 16)
		if b1.generate then b1:generate() end
		if b2.generate then b2:generate() end
	end
end

local function getMobileDialogDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea()) or (util and util.getSafeArea and util.getSafeArea())
	local dp0 = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x = math.min(math.max(20, math.floor(dp0(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp0(16))), math.floor(sh * 0.06))
	local dw = math.min(sw, math.max(240, math.floor(sw - pad_x * 2)))
	local dh = math.min(sh, math.max(180, math.floor(sh - pad_y * 2)))
	return dw, dh, sw, sh
end

local function installInfoDisplay(tz)
	local orig_display = tz.display
	tz.display = function(self, x, y, ...)
		if not self._mobile_single_tex then return orig_display(self, x, y, ...) end
		local row_h = self._mobile_second_tex and self.h / 2 or self.h
		local function draw(tex, top)
			if not (tex and tex.t and tex.w and tex.w > 0 and tex.h and tex.h > 0) then return end
			local scale = math.min(1, self.w / tex.w, row_h / tex.h)
			local oy = math.floor((row_h - tex.h * scale) / 2)
			tex.t:toScreenFull(x, top + oy, tex.w * scale, tex.h * scale,
				(tex.tw or tex.w) * scale, (tex.th or tex.h) * scale, 1, 1, 1, 1)
		end
		draw(self._mobile_single_tex, y)
		if self._mobile_second_tex then draw(self._mobile_second_tex, y + row_h) end
	end
end

function _M:init(title, store_inven, actor_inven, store_filter, actor_filter, action, desc, descprice, allow_sell, allow_buy, on_select, store_actor, actor_actor)
	self.on_select = on_select
	self.allow_sell, self.allow_buy = allow_sell, allow_buy
	self.action = action
	self.desc = desc
	self.descprice = descprice
	self.store_inven = store_inven
	self.actor_inven = actor_inven
	self.store_filter = store_filter
	self.actor_filter = actor_filter
	self.store_actor = store_actor
	self.actor_actor = actor_actor
	self.base_title = title or "Store"
	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.selected_obj = nil
	self.selected_side = nil

	local mobile = self.is_mobile
	if mobile then
		-- Capture live actor/party/inventory ownership context for fail-closed trade validation
		self._orig_game_player = (type(game) == "table") and game.player or nil
		self._actor_was_game_player = (self._orig_game_player ~= nil and self._orig_game_player == actor_actor)
		self._orig_party = (type(game) == "table") and game.party or nil
		self._actor_was_in_party = false
		self._party_capture_failed = false
		if self._orig_party and type(self._orig_party.hasMember) == "function" and actor_actor then
			local ok_hm, has = pcall(self._orig_party.hasMember, self._orig_party, actor_actor)
			if ok_hm then
				self._actor_was_in_party = (has and true) or false
			else
				self._party_capture_failed = true
			end
		end
		self._actor_inven_is_live_ref = false
		if type(actor_actor) == "table" and type(actor_actor.getInven) == "function" then
			local ok_ai, live_ai = pcall(actor_actor.getInven, actor_actor, "INVEN")
			if ok_ai and live_ai == actor_inven then
				self._actor_inven_is_live_ref = true
			end
		end
		self._store_inven_is_live_ref = false
		if type(store_actor) == "table" and type(store_actor.getInven) == "function" then
			local ok_si, live_si = pcall(store_actor.getInven, store_actor, "INVEN")
			if ok_si and live_si == store_inven then
				self._store_inven_is_live_ref = true
			end
		end

		local dw, dh, sw, sh = getMobileDialogDims()
		Dialog.init(self, self:getStoreTitle(), dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() end)
			self:resize(self.w, self.h, true, true)
			self._desired_w = self.w
			self._desired_h = self.h
		end
		self._last_safe_w, self._last_safe_h = sw, sh
	else
		Dialog.init(self, self:getStoreTitle(), game.w * 0.8, game.h * 0.8)
	end

	if store_actor and store_actor.faction then
		local i = Map.tiles:loadImage("faction/"..store_actor.faction..".png")
		if i then  self.faction_image = {i:glTexture()} end
	end

	local dp_fn = (util and util.dp) or function(v) return v end
	if mobile then
		self.mobile_compare = true
		self._mobile_side_memory = {
			store = { obj = nil, scroll = 0 },
			inven = { obj = nil, scroll = 0 },
		}
		self:_buildMobileLayout()
		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
		self._last_dp680 = math.floor(dp_fn(680))
	else
		local body_h = self.ih - 10
		local vsep = Separator.new{dir="horizontal", size=math.max(20, body_h)}
		local store_w = math.floor(self.iw / 2 - vsep.w / 2)
		local inven_w = store_w

		local direct_draw = function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
			-- if there is object and is within visible bounds
			if core.display.FBOActive() and item.object and total_h + h > loffset_y and total_h < loffset_y + dest_area.h then
				local row_clip_top = math.max(0, loffset_y - total_h)
				local row_clip_bot = math.max(0, (total_h + h) - (loffset_y + dest_area.h))
				-- get entity texture with everything it has i.e particles
				local texture = item.object:getEntityFinalTexture(nil, h, h)
				if not texture then return 0, 0, 0, 0, 0, 0 end
				local one_by_tex_h = 1 / h
				texture:toScreenPrecise(x, y, h, h - row_clip_top - row_clip_bot, 0, 1, row_clip_top * one_by_tex_h, (h - row_clip_bot) * one_by_tex_h)
				return h, h, 0, 0, row_clip_top, row_clip_bot
			end
			return 0, 0, 0, 0, 0, 0
		end

		local inven_cols = {
			{name=_t"", width={30,"fixed"}, display_prop="char", sort="id"},
			{name=_t"", width={24,"fixed"}, display_prop="object", direct_draw=function(item, x, y) item.object:toScreen(nil, x+4, y, 16, 16) end},
			{name=_t"Inventory", width=80, display_prop="name", sort="name"},
			{name=_t"Category", width=20, display_prop="cat", sort="cat"},
			{name=_t"Price", width={70,"fixed"}, display_prop=function(item) return self.descprice("sell", item.object) end, sort=function(a, b) return descprice("sell", a.object) < descprice("sell", b.object) end},
		}
		local store_cols = {
			{name=_t"", width={30,"fixed"}, display_prop="char", sort="id"},
			{name=_t"", width={24,"fixed"}, display_prop="object", direct_draw=direct_draw},
			{name=_t"Store", width=80, display_prop="name"},
			{name=_t"Category", width=20, display_prop="cat"},
			{name=_t"Price", width={70,"fixed"}, display_prop=function(item) return self.descprice("buy", item.object) end, sort=function(a, b) return descprice("buy", a.object) < descprice("buy", b.object) end},
		}

		self.c_inven = Inventory.new{actor=actor_actor, inven=actor_inven, filter=actor_filter, width=inven_w, height=body_h,
			columns=inven_cols,
			fct=function(item, sel, button, event) self:use(item, button, event) end,
			select=function(item, sel) self:select(item) end,
			select_tab=function(item) self:select(item) end,
			on_drag=function(item) self:onDrag(item, "store-sell") end,
			on_drag_end=function() self:onDragTakeoff("store-buy") end,
		}

		self.c_store = Inventory.new{actor=store_actor, inven=store_inven, filter=store_filter, width=store_w, height=body_h, tabslist=false,
			columns=store_cols,
			fct=function(item, sel, button, event) self:use(item, button, event) end,
			select=function(item, sel) self:select(item) end,
			on_drag=function(item) self:onDrag(item, "store-buy") end,
			on_drag_end=function() self:onDragTakeoff("store-sell") end,
		}

		self:loadUI{
			{left=0, top=0, ui=self.c_store},
			{right=0, top=0, ui=self.c_inven},
			{hcenter=0, top=5, ui=vsep},
		}

		self.c_inven.c_inven.on_focus_change = function(ui_self, status)
			if status == true then self:select(ui_self.list[ui_self.sel]) end
		end
		self.c_store.c_inven.on_focus_change = function(ui_self, status)
			if status == true then self:select(ui_self.list[ui_self.sel]) end
		end

		self:setFocus(self.c_inven)
	end

	self:setupUI()

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if self.focus_ui and self.focus_ui.ui == self.c_store then
				self.c_store:keyTrigger(c)
			elseif self.focus_ui and self.focus_ui.ui == self.c_inven then
				self.c_inven:keyTrigger(c)
			end
		end,
	}
	self.key:addCommands{
		[{"_TAB","shift"}] = function() self:moveFocus(1) end,
	}
	self.key:addBinds{
		EXIT = function()
			if self.c_inven.c_inven.scrollbar then
				self.actor_actor.inv_scroll = self.c_inven.c_inven.scrollbar.pos or 0
			end
			if self.c_store.c_inven.scrollbar then
				self.actor_actor.store_scroll = self.c_store.c_inven.scrollbar.pos or 0
			end
			game:unregisterDialog(self)
		end,
	}

	-- Add tooltips
	if mobile then
		self.on_select = function(item)
			self:updateMobileDetail(item)
		end
		self:updateMobileInfoStrip()
		self:updateMobileViewTabs()
		if self.cur_item then self:updateMobileDetail(self.cur_item) end
		self:updateMobileActionBar()
	else
		self.on_select = function(item)
			if item.last_display_x and item.object then
				local x = nil
				if self.focus_ui and self.focus_ui.ui == self.c_store then
					x = self.c_store._last_ox + self.c_store.w
				elseif self.focus_ui and self.focus_ui.ui == self.c_inven then
					x = self.c_inven._last_ox - game.tooltip.max
				end

				game:tooltipDisplayAtMap(x or item.last_display_x, item.last_display_y, item.object:getDesc({do_color=true}, game.player:getInven(item.object:wornInven())))
			elseif item.last_display_x and item.data and item.data.desc then
				game:tooltipDisplayAtMap(item.last_display_x, item.last_display_y, item.data.desc, {up=true})
			end
		end
	end


	self.key.any_key = function(sym)
		-- Control resets the tooltip
		if sym == self.key._LCTRL or sym == self.key._RCTRL then 
			local ctrl = core.key.modState("ctrl")
			if self.prev_ctrl ~= ctrl then self:select(self.cur_item, true) end
			self.prev_ctrl = ctrl
		end
	end
	if self.actor_actor.inv_scroll and self.c_inven.c_inven.scrollbar then
		local pos = util.bound(self.actor_actor.inv_scroll, 0, math.max(0, self.c_inven.c_inven.scrollbar.max or 0))
		self.c_inven.c_inven.scrollbar.pos = pos
		if self._mobile_side_memory then self._mobile_side_memory.inven.scroll = pos end
	end
	if self.actor_actor.store_scroll and self.c_store.c_inven.scrollbar then
		local pos = util.bound(self.actor_actor.store_scroll, 0, math.max(0, self.c_store.c_inven.scrollbar.max or 0))
		self.c_store.c_inven.scrollbar.pos = pos
		if self._mobile_side_memory then self._mobile_side_memory.store.scroll = pos end
	end
end

function _M:_buildMobileLayout()
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = math.max(2, math.min(4, math.floor(dp_fn(4))))
	local info_gap = math.max(2, math.min(4, math.floor(dp_fn(4))))
	local tab_gap = 2

	-- 1. Construct the minimal 2-button bottom bar FIRST and measure realized Button.h (enforces font_h + 16)
	local req_btn_h = math.min(math.floor(dp_fn(44)), math.max(math.floor(dp_fn(38)), math.floor(dp_fn(42))))
	local max_close_w = math.max(40, math.floor((self.iw - gap) * 0.36))
	local close_w = math.min(max_close_w, math.max(52, math.min(math.floor(dp_fn(96)), math.floor(self.iw * 0.24))))
	local max_act_w = math.max(40, self.iw - close_w - gap)
	local act_w = math.min(max_act_w, math.max(84, math.min(math.floor(dp_fn(190)), math.floor(self.iw * 0.56))))

	self.b_mobile_trade = Button.new{text=mtr("Buy", "购买"), width=math.max(10, act_w - 16), height=req_btn_h, disabled=true, fct=function() self:mobileTradeAction() end}
	self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), width=math.max(10, close_w - 16), height=req_btn_h, fct=function() self.key:triggerVirtual("EXIT") end}
	clampButtonPairWidth(self.b_mobile_trade, self.b_mobile_close, self.iw, gap)
	local real_btn_h = math.max(self.b_mobile_trade.h or req_btn_h, self.b_mobile_close.h or req_btn_h)

	-- 2. Construct the persistent top info strip and measure realized height
	local base_font_h = math.max(self.font_h or 16, Textzone.font_h or 16)
	local req_info_h = math.max(base_font_h, math.floor(dp_fn(22)))
	local init_info_text = self:buildMobileInfoText(self.iw, Textzone.font or self.font)
	if init_info_text:find("\n", 1, true) then req_info_h = req_info_h * 2 end
	self.c_mobile_info = Textzone.new{
		width = self.iw,
		height = req_info_h,
		can_focus = false,
		text = init_info_text,
	}
	installInfoDisplay(self.c_mobile_info)
	local real_info_h = math.max(req_info_h, self.c_mobile_info.h or req_info_h)

	-- 3. Compute exact remaining vertical budget so 0 overflow & 0 overlap hold even at font_scale=170% on 320x240
	local avail_after_bars = self.ih - real_info_h - real_btn_h
	if avail_after_bars < info_gap + gap + 24 then
		info_gap = math.max(0, math.min(info_gap, math.floor((avail_after_bars - 24) / 2)))
		gap = math.max(0, math.min(gap, avail_after_bars - 24 - info_gap))
	end
	-- Leave room for a full button row and at least one pixel of content on short screens.
	info_gap = math.min(info_gap, math.max(0, avail_after_bars - real_btn_h - 1))
	local body_top = real_info_h + info_gap
	local body_h = math.max(1, self.ih - body_top - real_btn_h - gap)

	-- 4. dp-normalized adaptive layout: 3-column simultaneous >= dp(680), memory 2-column < dp(680)
	local three_pane = (self.iw >= math.floor(dp_fn(680)))
	self._mobile_three_pane = three_pane

	local vsep = Separator.new{dir="horizontal", size=math.max(1, body_h - 4)}
	local vsep2 = nil
	local store_w, inven_w, desc_w
	local store_h, inven_h
	local left_w = 0
	local left_list_top = body_top

	if three_pane then
		self.b_mobile_tab_store = nil
		self.b_mobile_tab_inven = nil
		self.mobile_store_view_mode = nil
		vsep2 = Separator.new{dir="horizontal", size=math.max(1, body_h - 4)}
		local avail_w = math.max(3, self.iw - vsep.w - vsep2.w)
		store_w = math.max(1, math.floor(avail_w * 0.34))
		inven_w = math.max(1, math.floor(avail_w * 0.34))
		desc_w = math.max(1, avail_w - store_w - inven_w)
		store_h = body_h
		inven_h = body_h
		self._mobile_panes = {
			store = { x = 0, y = body_top, w = store_w, h = body_h },
			inven = { x = store_w + vsep.w, y = body_top, w = inven_w, h = body_h },
			detail = { x = store_w + vsep.w + inven_w + vsep2.w, y = body_top, w = desc_w, h = body_h },
		}
	else
		if self.mobile_store_view_mode ~= "store" and self.mobile_store_view_mode ~= "inven" then
			self.mobile_store_view_mode = (self.selected_side == "inven") and "inven" or "store"
		end
		local avail_w = math.max(2, self.iw - vsep.w)
		left_w = math.max(1, math.floor(avail_w * 0.54))
		desc_w = math.max(1, avail_w - left_w)
		store_w = left_w
		inven_w = left_w

		local tab_req_h = math.min(math.max(30, math.floor(dp_fn(34))), math.max(28, math.floor(body_h * 0.42)))
		local tab_w_store = math.max(20, math.floor((left_w - tab_gap) / 2))
		local tab_w_inven = math.max(20, left_w - tab_gap - tab_w_store)

		self.b_mobile_tab_store = Button.new{
			text = mtr("Shop", "商店"),
			width = math.max(10, tab_w_store - 16),
			height = tab_req_h,
			fct = function() self:setMobileViewMode("store") end,
		}
		self.b_mobile_tab_inven = Button.new{
			text = mtr("Bag", "背包"),
			width = math.max(10, tab_w_inven - 16),
			height = tab_req_h,
			fct = function() self:setMobileViewMode("inven") end,
		}
		clampButtonPairWidth(self.b_mobile_tab_store, self.b_mobile_tab_inven, left_w, tab_gap)
		local real_tab_h = math.max(self.b_mobile_tab_store.h or tab_req_h, self.b_mobile_tab_inven.h or tab_req_h)
		if real_tab_h + tab_gap + 1 > body_h then
			tab_gap = math.max(0, body_h - real_tab_h - 1)
		end
		left_list_top = body_top + real_tab_h + tab_gap
		store_h = math.max(1, body_h - real_tab_h - tab_gap)
		inven_h = store_h
		self._mobile_panes = {
			store = { x = 0, y = left_list_top, w = left_w, h = store_h },
			inven = { x = 0, y = left_list_top, w = left_w, h = inven_h },
			detail = { x = left_w + vsep.w, y = body_top, w = desc_w, h = body_h },
		}
	end

	local direct_draw = function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
		if core.display.FBOActive() and item.object and total_h + h > loffset_y and total_h < loffset_y + dest_area.h then
			local row_clip_top = math.max(0, loffset_y - total_h)
			local row_clip_bot = math.max(0, (total_h + h) - (loffset_y + dest_area.h))
			local avail = math.min(math.floor((w or h) - 4), math.floor(h - 4))
			if avail <= 0 then return 0, 0, 0, 0, row_clip_top, row_clip_bot end
			local icon_s = avail
			local pad_x = math.floor(((w or icon_s) - icon_s) * 0.5)
			local pad_y = math.floor((h - icon_s) * 0.5)
			local icon_top = total_h + pad_y
			local icon_bot = icon_top + icon_s
			if icon_bot > loffset_y and icon_top < loffset_y + dest_area.h then
				local clip_top = math.max(0, loffset_y - icon_top)
				local clip_bot = math.max(0, icon_bot - (loffset_y + dest_area.h))
				local draw_h = icon_s - clip_top - clip_bot
				if draw_h > 0 then
					local texture = item.object:getEntityFinalTexture(nil, icon_s, icon_s)
					if not texture then return 0, 0, 0, 0, 0, 0 end
					local draw_y = y + math.max(0, pad_y - row_clip_top)
					texture:toScreenPrecise(x + pad_x, draw_y, icon_s, draw_h, 0, 1, clip_top / icon_s, (icon_s - clip_bot) / icon_s)
				end
			end
			return icon_s, icon_s, 0, 0, row_clip_top, row_clip_bot
		end
		return 0, 0, 0, 0, 0, 0
	end

	local function makeMobileStoreCols(col_w, name_title, price_mode, sortable_name)
		local scrollbar_w = 16
		local icon_w = math.min(math.max(24, math.floor(dp_fn(32))), math.max(24, math.floor(col_w * 0.22)))
		-- Reserve space for a full price, including both cell borders. The
		-- browser's font metrics can be wider than the dp-based estimate.
		local min_price_w, min_text_w = 46, 32
		local price_w = math.max(self.font:size("9999.99") + 16, math.min(math.floor(dp_fn(62)), math.floor(col_w * 0.30)))
		-- Keep both name and price visible even if a large font would
		-- otherwise use the whole narrow pane for a single number.
		price_w = math.max(min_price_w, math.min(price_w, col_w - scrollbar_w - min_text_w))
		local min_name_w = math.max(60, math.floor(dp_fn(56)), self.font:size(name_title) + 16)
		local min_cat_w = math.max(40, math.floor(dp_fn(48)), self.font:size(_t"Category") + 16)
		local name_col = {name=name_title, width=75, display_prop="name", sort=sortable_name and "name" or nil}
		local cat_col = {name=_t"Category", width=25, display_prop="cat", sort=sortable_name and "cat" or nil}
		local price_col = {
			name=_t"Price",
			width={price_w,"fixed"},
			display_prop=function(item)
				if not item or not item.object or type(self.descprice) ~= "function" then return "" end
				local ok, p = pcall(self.descprice, price_mode, item.object)
				if not ok or p == nil then return "" end
				if type(p) == "number" then return formatGoldNum(p) end
				return tostring(p)
			end,
			sort=function(a, b)
				local pa = (a and a.object and self:_getMobileItemPrice(price_mode, a.object)) or 0
				local pb = (b and b.object and self:_getMobileItemPrice(price_mode, b.object)) or 0
				return pa < pb
			end,
		}
		local icon_col = {name=_t"", width={icon_w,"fixed"}, display_prop="object", direct_draw=direct_draw}
		local rem_w = col_w - icon_w - scrollbar_w - price_w
		if rem_w * 0.75 >= min_name_w and rem_w * 0.25 >= min_cat_w then
			return { icon_col, name_col, cat_col, price_col }
		elseif rem_w >= min_name_w then
			name_col.width = 100
			return { icon_col, name_col, price_col }
		elseif col_w >= price_w + scrollbar_w + min_text_w then
			name_col.width = 100
			return { name_col, price_col }
		else
			name_col.width = 100
			return { name_col }
		end
	end

	local inven_cols = makeMobileStoreCols(inven_w, _t"Inventory", "sell", true)
	local store_cols = makeMobileStoreCols(store_w, _t"Store", "buy", false)

	self._suppress_mobile_select = true
	local ok_inv_init, inv_init_err = pcall(function()
		self.c_inven = MobileCompare.newMobileInventory{actor=self.actor_actor, stat_actor=self.actor_actor, inven=self.actor_inven, filter=self.actor_filter, width=inven_w, height=inven_h,
			click_select=true,
			mobile_preview=function(item) return self.selected_side == "inven" and self.cur_item == item end,
			single_row_tabs=true,
			hide_multi_btn=true,
			sort_cycle_btn=false,
			hide_columns=true,
			default_last_tabs="all",
			columns=inven_cols,
			fct=function(item, sel, button, event)
				self:mobileSelectFrom("inven", item, true)
			end,
			select=function(item, sel)
				self:mobileSelectFrom("inven", item)
			end,
			select_tab=function(item)
				self:mobileSelectFrom("inven", item)
			end,
		}

		self.c_store = MobileCompare.newMobileInventory{actor=self.store_actor, stat_actor=self.actor_actor, inven=self.store_inven, filter=self.store_filter, width=store_w, height=store_h, tabslist=false,
			click_select=true,
			mobile_preview=function(item) return self.selected_side == "store" and self.cur_item == item end,
			hide_columns=(not three_pane) and true or nil,
			columns=store_cols,
			fct=function(item, sel, button, event)
				self:mobileSelectFrom("store", item, true)
			end,
			select=function(item, sel)
				self:mobileSelectFrom("store", item)
			end,
		}
	end)
	self._suppress_mobile_select = false
	if not ok_inv_init then error(inv_init_err, 0) end

	-- Protect unidentified items & keep Bag(M) tab count + filtered selection synchronized
	if self.c_inven and type(self.c_inven.display) == "function" then
		local orig_inven_disp = self.c_inven.display
		self.c_inven.display = function(inv_self, x, y, ...)
			orig_inven_disp(inv_self, x, y, ...)
			if #(inv_self.inven_list or {}) == 0 then
				self:_drawMobileEmptyInvenHint(inv_self, x, y)
			end
		end
	end

	if self.c_inven and type(self.c_inven.generateList) == "function" then
		local orig_inven_gen = self.c_inven.generateList
		self.c_inven.generateList = function(inv_self, ...)
			local res = orig_inven_gen(inv_self, ...)
			if not self._suppress_mobile_select then
				if self.updateMobileViewTabs then
					self:updateMobileViewTabs()
				end
				if type(inv_self.inven_list) == "table" then
					local visible_objs = {}
					for i = 1, #inv_self.inven_list do
						local e = inv_self.inven_list[i]
						if e and e.object then visible_objs[e.object] = true end
					end
					if self._mobile_side_memory and self._mobile_side_memory.inven
						and self._mobile_side_memory.inven.obj and not visible_objs[self._mobile_side_memory.inven.obj] then
						self._mobile_side_memory.inven.obj = nil
					end
					if self.selected_side == "inven" and self.selected_obj and not visible_objs[self.selected_obj] then
						self.selected_obj = nil
						self.cur_item = nil
						self:updateMobileDetail(nil)
						self:updateMobileActionBar()
					end
				end
			end
			return res
		end
	end

	if self.c_store and type(self.c_store.generateList) == "function" then
		local orig_store_gen = self.c_store.generateList
		self.c_store.generateList = function(st_self, ...)
			local res = orig_store_gen(st_self, ...)
			if not self._suppress_mobile_select and self.updateMobileViewTabs then
				self:updateMobileViewTabs()
			end
			return res
		end
	end

	local detail = self._mobile_panes.detail
	local cmp_btn_w = math.min(desc_w, math.max(52, math.min(math.floor(dp_fn(90)), math.floor(desc_w * 0.5))))
	local compact = cmp_btn_w < dp_fn(78)
	local function compareText()
		if compact then return self.mobile_compare and mtr("Cmp:ON", "比:开") or mtr("Cmp:OFF", "比:关") end
		return self.mobile_compare and mtr("Compare: ON", "对比:开") or mtr("Compare: OFF", "对比:关")
	end
	self.b_mobile_compare = Button.new{
		text = compareText(), width = math.max(1, cmp_btn_w - 16), height = math.floor(dp_fn(34)),
		fct = function()
			self.mobile_compare = not self.mobile_compare
			self.b_mobile_compare.text = compareText()
			self.b_mobile_compare:generate()
			self:updateMobileDetail(self.cur_item)
		end,
	}
	local right_top_bar_h = self.b_mobile_compare.h
	local hdr_w = desc_w - self.b_mobile_compare.w - 4
	self.c_desc_header = nil
	if hdr_w >= 24 then
		local title = mtr("Item Details", "物品详情")
		local header = Textzone.new{width=hdr_w, height=right_top_bar_h, can_focus=false, text=title}
		if header.drawFontLine and header.font then
			installInfoDisplay(header)
			header._mobile_single_tex = header:drawFontLine(header.font, title, measurePlainWidth(header.font, title) + 4)
		end
		self.c_desc_header = header
	end
	local detail_gap = 2
	if right_top_bar_h + detail_gap + 1 > body_h then
		detail_gap = math.max(0, body_h - right_top_bar_h - 1)
	end
	detail.content_y = body_top + right_top_bar_h + detail_gap
	detail.content_h = math.max(1, body_h - right_top_bar_h - detail_gap)
	self.c_desc = TextzoneList.new{width=desc_w, height=detail.content_h, scrollbar=true, focus_check=true, dest_area={h=detail.content_h}}
	local uis
	if three_pane then
		uis = {
			{left=0, top=0, ui=self.c_mobile_info},
			{left=0, top=body_top, ui=self.c_store},
			{left=store_w, top=body_top + 2, ui=vsep},
			{left=store_w + vsep.w, top=body_top, ui=self.c_inven},
			{left=store_w + vsep.w + inven_w, top=body_top + 2, ui=vsep2},
			{left=0, bottom=0, ui=self.b_mobile_trade},
			{right=0, bottom=0, ui=self.b_mobile_close},
		}
	else
		local show_inven = (self.mobile_store_view_mode == "inven")
		local tab_inven_x = (self.b_mobile_tab_store.w or 0) + tab_gap
		uis = {
			{left=0, top=0, ui=self.c_mobile_info},
			{left=0, top=body_top, ui=self.b_mobile_tab_store},
			{left=tab_inven_x, top=body_top, ui=self.b_mobile_tab_inven},
			{left=0, top=left_list_top, ui=self.c_store, hidden=show_inven and true or nil},
			{left=0, top=left_list_top, ui=self.c_inven, hidden=(not show_inven) and true or nil},
			{left=left_w, top=body_top + 2, ui=vsep},
			{left=0, bottom=0, ui=self.b_mobile_trade},
			{right=0, bottom=0, ui=self.b_mobile_close},
		}
	end
	if self.c_desc_header then uis[#uis + 1] = {left=detail.x, top=body_top, ui=self.c_desc_header} end
	uis[#uis + 1] = {right=0, top=body_top, ui=self.b_mobile_compare}
	uis[#uis + 1] = {left=detail.x, top=detail.content_y, ui=self.c_desc}
	self:loadUI(uis)
	self:setFocus((three_pane or self.mobile_store_view_mode == "inven") and self.c_inven or self.c_store)
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:reclampToSafeArea()
	if not self.is_mobile then
		if Dialog.reclampToSafeArea then
			Dialog.reclampToSafeArea(self)
		end
		return
	end
	local dw, dh, sw, sh = getMobileDialogDims()
	local dp_fn = (util and util.dp) or function(v) return v end
	local cur_dp680 = math.floor(dp_fn(680))
	self._desired_w = dw
	self._desired_h = dh
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end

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
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h
		or cur_dp680 ~= self._last_dp680 or overflow then
		-- Preserve scroll offsets, active view mode, and selection across rebuild
		if self._mobile_side_memory then
			local inv_sb = self.c_inven and self.c_inven.c_inven and self.c_inven.c_inven.scrollbar
			local st_sb = self.c_store and self.c_store.c_inven and self.c_store.c_inven.scrollbar
			if inv_sb then
				self._mobile_side_memory.inven.scroll = inv_sb.pos or 0
				if self.actor_actor then self.actor_actor.inv_scroll = inv_sb.pos or 0 end
			end
			if st_sb then
				self._mobile_side_memory.store.scroll = st_sb.pos or 0
				if self.actor_actor then self.actor_actor.store_scroll = st_sb.pos or 0 end
			end
		end
		local prev_side = self.selected_side
		local prev_obj = self.selected_obj
		local prev_mode = self.mobile_store_view_mode
		if prev_mode ~= "store" and prev_mode ~= "inven" then
			self.mobile_store_view_mode = (prev_side == "inven") and "inven" or "store"
		end

		self:_buildMobileLayout()
		self:setupUI(false, false)

		if self._mobile_side_memory then
			local inv_lc = self.c_inven and self.c_inven.c_inven
			local inv_sb = inv_lc and inv_lc.scrollbar
			if inv_lc then inv_lc.last_input_was_keyboard = false; inv_lc.scroll_inertia = 0 end
			if inv_sb then
				inv_sb.pos = util.bound(self._mobile_side_memory.inven.scroll or 0, 0, math.max(0, inv_sb.max or 0))
			end
			local st_lc = self.c_store and self.c_store.c_inven
			local st_sb = st_lc and st_lc.scrollbar
			if st_lc then st_lc.last_input_was_keyboard = false; st_lc.scroll_inertia = 0 end
			if st_sb then
				st_sb.pos = util.bound(self._mobile_side_memory.store.scroll or 0, 0, math.max(0, st_sb.max or 0))
			end
		end

		self.selected_side = prev_side
		self.selected_obj = prev_obj
		self:revalidateMobileSelection()
		self:updateMobileViewTabs()
		self:updateMobileInfoStrip()
		self:updateMobileActionBar()

		self._last_layout_iw = self.iw
		self._last_layout_ih = self.ih
		self._last_safe_w, self._last_safe_h = sw, sh
		self._last_dp680 = cur_dp680
	else
		if self.updateMobileInfoStrip then self:updateMobileInfoStrip() end
		if self.updateMobileViewTabs then self:updateMobileViewTabs() end
		if self.updateMobileActionBar then self:updateMobileActionBar() end
	end
end

function _M:getStoreTitle()
	if self.is_mobile then
		return self.base_title
	end
	return self.base_title..(" (pays up to %0.2f gold, Your Gold: %0.2f)"):tformat(self.store_actor.store.purse, self.actor_actor.money)
end

function _M:buildMobileInfoText(avail_w, font)
	local money = formatGoldNum(self.actor_actor and self.actor_actor.money or 0)
	local enc, max_enc = nil, nil
	if type(self.actor_actor) == "table" then
		if type(self.actor_actor.getEncumbrance) == "function" then
			local ok_e, v = pcall(self.actor_actor.getEncumbrance, self.actor_actor)
			if ok_e and type(v) == "number" and v == v then enc = math.floor(v) end
		end
		if type(self.actor_actor.getMaxEncumbrance) == "function" then
			local ok_m, v = pcall(self.actor_actor.getMaxEncumbrance, self.actor_actor)
			if ok_m and type(v) == "number" and v == v then max_enc = math.floor(v) end
		end
	end
	local enc_col = "#WHITE#"
	if enc and max_enc and max_enc > 0 then
		if enc > max_enc then
			enc_col = "#LIGHT_RED#"
		elseif enc >= max_enc * 0.85 then
			enc_col = "#YELLOW#"
		end
	end
	local purse = nil
	if self.allow_sell ~= false and type(self.store_actor) == "table" and type(self.store_actor.store) == "table" then
		local p = tonumber(self.store_actor.store.purse)
		if p and p == p and p > 0 and p < math.huge then
			purse = formatGoldNum(p)
		end
	end

	local is_zh = util and util.isZhHans and util.isZhHans() or false
	local function assemble(gold_part, enc_part, purse_part, sep)
		local parts = { gold_part }
		if enc_part then parts[#parts + 1] = enc_part end
		if purse_part then parts[#parts + 1] = purse_part end
		return table.concat(parts, sep)
	end

	local candidates
	if is_zh then
		candidates = {
			assemble(
				("#GOLD#金币: %s#LAST#"):format(money),
				(enc and max_enc) and ("%s负重: %d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#收购上限: %s#LAST#"):format(purse) or nil,
				"  |  "
			),
			assemble(
				("#GOLD#金:%s#LAST#"):format(money),
				(enc and max_enc) and ("%s重:%d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#限:%s#LAST#"):format(purse) or nil,
				" | "
			),
			assemble(
				("#GOLD#%s金#LAST#"):format(money),
				(enc and max_enc) and ("%s%d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#限%s#LAST#"):format(purse) or nil,
				" "
			),
		}
	else
		candidates = {
			assemble(
				("#GOLD#Gold: %s#LAST#"):format(money),
				(enc and max_enc) and ("%sEnc: %d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#Purse: %s#LAST#"):format(purse) or nil,
				"  |  "
			),
			assemble(
				("#GOLD#Gold %s#LAST#"):format(money),
				(enc and max_enc) and ("%sEnc %d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#Max %s#LAST#"):format(purse) or nil,
				" | "
			),
			assemble(
				("#GOLD#%sg#LAST#"):format(money),
				(enc and max_enc) and ("%s%d/%d#LAST#"):format(enc_col, enc, max_enc) or nil,
				purse and ("#AQUAMARINE#<=%sg#LAST#"):format(purse) or nil,
				" "
			),
		}
	end

	local limit_w = math.max(1, (avail_w or self.iw or 200) - 4)
	for i = 1, 2 do
		if measurePlainWidth(font, candidates[i]) <= limit_w then
			return candidates[i]
		end
	end
	-- Keep the two shorter fields together when possible. Each row is
	-- independently scaled for exceptional balances or a live size change.
	local compact = candidates[3]
	if purse then
		local first, last = compact:match("^(.*) (#AQUAMARINE#.*)$")
		if first and measurePlainWidth(font, first) <= limit_w then
			return first .. "\n" .. last
		end
	end
	return (compact:gsub(" ", "\n", 1))
end

function _M:getMobileEmptyInvenHint()
	local has_any_sellable = false
	if type(self.actor_inven) == "table" then
		for i = 1, #self.actor_inven do
			local o = self.actor_inven[i]
			if o and (not self.actor_filter or self.actor_filter(o)) then
				has_any_sellable = true
				break
			end
		end
	end
	if has_any_sellable then
		return mtr("Inventory (no matching items)", "背包（当前分类无可售物品）")
	end
	return mtr("Inventory (no items to sell)", "背包（无可售物品）")
end

function _M:_drawMobileEmptyInvenHint(inv_ui, x, y)
	if not (self.is_mobile and inv_ui and type(x) == "number" and type(y) == "number") then return end
	local top_off = (inv_ui._tabs_bar_h and inv_ui._tabs_bar_h > 0) and inv_ui._tabs_bar_h
		or (inv_ui.c_tabs and inv_ui.c_tabs.h or 0)
	local area_w = inv_ui.w or 0
	local area_h = (inv_ui.h or 0) - top_off
	if area_w <= 8 or area_h <= 12 then return end

	local ay = y + top_off
	if type(core) == "table" and core.display and core.display.drawQuad then
		core.display.drawQuad(x + 4, ay + 2, math.max(1, area_w - 8), 1, 90, 110, 130, 120)
	end

	local hint = self:getMobileEmptyInvenHint()
	local max_w = math.max(16, area_w - 12)
	local font = self.font or (inv_ui and inv_ui.font)
	local font_lh = (font and type(font.lineSkip) == "function" and font:lineSkip()) or self.font_h or 0
	local key = hint .. ":" .. tostring(max_w) .. ":" .. tostring(font_lh)
	if self._mobile_empty_hint_key ~= key or self._mobile_empty_hint_font ~= font then
		self._mobile_empty_hint_key = key
		self._mobile_empty_hint_font = font
		self._mobile_empty_hint_tex = nil
		if font and type(self.drawFontLine) == "function" then
			local draw_w = math.max(1, measurePlainWidth(font, hint) + 4)
			self._mobile_empty_hint_tex = self:drawFontLine(font, "#LIGHT_SLATE#" .. hint .. "#LAST#", draw_w)
		end
	end
	local tex = self._mobile_empty_hint_tex
	if tex and tex.t and tex.w and tex.w > 0 and tex.h and tex.h > 0 then
		local scale = math.min(1, max_w / tex.w, math.max(1, area_h - 12) / tex.h)
		local dw = tex.w * scale
		local dh = tex.h * scale
		local dx = math.floor(x + (area_w - dw) * 0.5)
		local dy = math.floor(ay + math.min(math.max(10, math.floor(area_h * 0.2)), math.max(6, (area_h - dh) * 0.5)))
		tex.t:toScreenFull(dx, dy, dw, dh, (tex.tw or tex.w) * scale, (tex.th or tex.h) * scale, 1, 1, 1, 1)
	end
end

function _M:updateMobileInfoStrip()
	if not (self.is_mobile and self.c_mobile_info) then return end
	local tz = self.c_mobile_info
	if self.iw and self.iw > 0 then
		tz.w = self.iw
	end
	local info_w = tz.w or self.iw or 200
	local font = tz.font or self.font
	local text = self:buildMobileInfoText(info_w, font)
	tz.text = text
	if type(tz.generate) == "function" then
		tz:generate()
	end
	tz._mobile_single_tex, tz._mobile_second_tex = nil, nil
	if type(tz.drawFontLine) == "function" and font then
		local first, second = text:match("^([^\n]+)\n(.+)$")
		local function render(line)
			return tz:drawFontLine(font, line, measurePlainWidth(font, line) + 4)
		end
		if first then
			tz._mobile_single_tex = render(first)
			tz._mobile_second_tex = render(second)
		elseif (type(tz.list) == "table" and #tz.list > 1) or measurePlainWidth(font, text) > info_w then
			tz._mobile_single_tex = render(text)
		end
	end
end

function _M:updateStore()
	if self.is_mobile and self._mobile_side_memory then
		local inv_sb = self.c_inven and self.c_inven.c_inven and self.c_inven.c_inven.scrollbar
		local st_sb = self.c_store and self.c_store.c_inven and self.c_store.c_inven.scrollbar
		if inv_sb then
			self.actor_actor.inv_scroll = inv_sb.pos or 0
			self._mobile_side_memory.inven.scroll = inv_sb.pos or 0
		end
		if st_sb then
			self.actor_actor.store_scroll = st_sb.pos or 0
			self._mobile_side_memory.store.scroll = st_sb.pos or 0
		end
	end
	self:generateList()
	self:updateTitle(self:getStoreTitle())
	if self.actor_actor.inv_scroll and self.c_inven.c_inven.scrollbar then
		local pos = util.bound(self.actor_actor.inv_scroll, 0, math.max(0, self.c_inven.c_inven.scrollbar.max or 0))
		self.c_inven.c_inven.scrollbar.pos = pos
		if self._mobile_side_memory then self._mobile_side_memory.inven.scroll = pos end
	end
	if self.actor_actor.store_scroll and self.c_store.c_inven.scrollbar then
		local pos = util.bound(self.actor_actor.store_scroll, 0, math.max(0, self.c_store.c_inven.scrollbar.max or 0))
		self.c_store.c_inven.scrollbar.pos = pos
		if self._mobile_side_memory then self._mobile_side_memory.store.scroll = pos end
	end
	if self.is_mobile then
		self:updateMobileInfoStrip()
		self:updateMobileViewTabs()
		self:updateMobileActionBar()
	end
end

function _M:select(item, force)
	if self.cur_item == item and not force then return end
	if item then if self.on_select then self.on_select(item) end end
	self.cur_item = item
end

function _M:use(item, force)
	self.actor_actor.inv_scroll = self.c_inven.c_inven.scrollbar and self.c_inven.c_inven.scrollbar.pos or 0
	self.actor_actor.store_scroll = self.c_store.c_inven.scrollbar and self.c_store.c_inven.scrollbar.pos or 0
	if item and item.object then
		if self.focus_ui and self.focus_ui.ui == self.c_store then
			if util.getval(self.allow_buy, item.object, item.item) then
				self.action("buy", item.object, item.item)
			end
		else
			if util.getval(self.allow_sell, item.object, item.item) then
				self.action("sell", item.object, item.item)
			end
		end
	end
end

local function findObjectInLiveInven(inven_tbl, target, hint_idx)
	if type(inven_tbl) ~= "table" or not target then return nil end
	if hint_idx and inven_tbl[hint_idx] == target then return hint_idx end
	for i = 1, #inven_tbl do
		if inven_tbl[i] == target then return i end
	end
	return nil
end

local function syncListPrevSel(lc)
	if not lc then return end
	lc.prev_sel = lc.sel
	lc.prevrow = lc.sel
end

function _M:_getLiveInven(side)
	if side == "store" then
		if self._store_inven_is_live_ref and type(self.store_actor) == "table" and type(self.store_actor.getInven) == "function" then
			local ok, inv = pcall(self.store_actor.getInven, self.store_actor, "INVEN")
			if not ok or type(inv) ~= "table" then return nil end
			return inv
		end
		return self.store_inven
	else
		if self._actor_inven_is_live_ref and type(self.actor_actor) == "table" and type(self.actor_actor.getInven) == "function" then
			local ok, inv = pcall(self.actor_actor.getInven, self.actor_actor, "INVEN")
			if not ok or type(inv) ~= "table" then return nil end
			return inv
		end
		return self.actor_inven
	end
end

function _M:_isActorLiveForTrade()
	if type(self.actor_actor) ~= "table" or self.actor_actor.dead then return false end
	if self._party_capture_failed then return false end
	if type(self.store_actor) == "table" and self.store_actor.dead then return false end

	local cur_gp = (type(game) == "table") and game.player or nil
	if self._actor_was_game_player and cur_gp ~= self.actor_actor then
		return false
	end
	if self._orig_game_player ~= nil and cur_gp ~= self._orig_game_player then
		return false
	end
	if cur_gp ~= nil and cur_gp ~= self.actor_actor and not self._actor_was_in_party then
		return false
	end

	local cur_party = (type(game) == "table") and game.party or nil
	if self._orig_party ~= nil and cur_party ~= self._orig_party then
		return false
	end
	if cur_party and type(cur_party.hasMember) == "function" then
		local ok_hm, has = pcall(cur_party.hasMember, cur_party, self.actor_actor)
		if not ok_hm then return false end
		if not has then return false end
	end
	return true
end

local function parseFiniteNumber(v)
	local n = (type(v) == "number") and v or tonumber(v)
	if type(n) == "number" and n == n and math.abs(n) < math.huge then
		return n
	end
	return nil
end

function _M:_getMobileItemPrice(mode, obj, nb)
	if not obj then return nil, false end
	local qty = 1
	if nb ~= nil then
		local qn = parseFiniteNumber(nb)
		if not qn or qn < 1 or (qn % 1 ~= 0) then
			return nil, true
		end
		qty = math.floor(qn)
	end

	-- Primary: use live store_actor:getObjectPrice(obj, mode, qty) which handles heterogeneous stacks accurately
	if type(self.store_actor) == "table" and type(self.store_actor.getObjectPrice) == "function" then
		local ok, p = pcall(self.store_actor.getObjectPrice, self.store_actor, obj, mode, qty)
		if not ok then return nil, true end
		local num = parseFiniteNumber(p)
		if num ~= nil then return num, false end
		if p ~= nil then return nil, true end
	end

	if type(self.descprice) ~= "function" then return nil, false end

	-- Fallback for heterogeneous stacks when store_actor:getObjectPrice is absent: sum top qty stacked items
	if type(obj.stacked) == "table" and #obj.stacked > 0 and type(obj.forAllStack) == "function" then
		local stack_len = #obj.stacked
		local take_n = math.min(qty, stack_len + 1)
		local total = 0
		local counted = 0
		local failed_item = false
		local ok_iter = pcall(obj.forAllStack, obj, function(so, i)
			if failed_item then return true end
			if (i or 0) > stack_len - take_n then
				local ok_p, up = pcall(self.descprice, mode, so)
				if not ok_p then failed_item = true return true end
				local unum = parseFiniteNumber(up)
				if unum == nil then failed_item = true return true end
				if unum < 0 then
					total = unum
					counted = take_n
					return true
				end
				total = total + unum
				counted = counted + 1
			end
		end)
		if not ok_iter or failed_item then return nil, true end
		if counted > 0 then
			if total < 0 then return total, false end
			return math.floor(total * 100 + 0.5) / 100, false
		end
	end

	local ok, price = pcall(self.descprice, mode, obj)
	if not ok then return nil, true end
	local num = parseFiniteNumber(price)
	if num == nil then return nil, false end
	if num < 0 then return num, false end
	if qty > 1 then
		return math.floor((num * qty) * 100 + 0.5) / 100, false
	end
	return num, false
end

function _M:_canMobileTradeEntry(side, entry, req_qty)
	if not entry or not entry.object then return false, "empty", nil end
	if not self:_isActorLiveForTrade() then return false, "dead", nil end
	local obj = entry.object
	if side == "store" then
		local ok_al, al_val = pcall(util.getval, self.allow_buy, obj, entry.item)
		local allowed = (ok_al and al_val) and true or false
		local price, price_err = self:_getMobileItemPrice("buy", obj, req_qty)
		if not allowed or price_err then return false, "disallowed", price end
		if price ~= nil and price < 0 then return false, "disallowed", price end
		local money = parseFiniteNumber(self.actor_actor and self.actor_actor.money)
		if price ~= nil and money ~= nil and money < price then
			return false, "unaffordable", price
		end
		return true, "ok", price
	elseif side == "inven" then
		local ok_al, al_val = pcall(util.getval, self.allow_sell, obj, entry.item)
		local allowed = (ok_al and al_val) and true or false
		local price, price_err = self:_getMobileItemPrice("sell", obj, req_qty)
		if not allowed or price_err or obj.__tagged then return false, "unsellable", price end
		if price ~= nil and price <= 0 then return false, "unsellable", price end
		return true, "ok", price
	end
	return false, "empty", nil
end

function _M:_validateLiveTradeTarget(side, target_obj, hint_idx, req_qty, quoted_total, require_quote)
	if not self:_isActorLiveForTrade() then return nil end
	local live_inv = self:_getLiveInven(side)
	local live_idx = findObjectInLiveInven(live_inv, target_obj, hint_idx)
	if not live_idx then return nil end
	local cur_obj = live_inv[live_idx]
	if req_qty ~= nil then
		if type(req_qty) ~= "number" or req_qty < 1 or req_qty ~= req_qty or (req_qty % 1 ~= 0) then return nil end
		local cur_count = (cur_obj and type(cur_obj.getNumber) == "function") and cur_obj:getNumber() or (cur_obj and 1 or 0)
		if type(cur_count) ~= "number" or cur_count < req_qty then return nil end
	end
	local entry = { object = cur_obj, item = live_idx }
	local can_trade = self:_canMobileTradeEntry(side, entry, req_qty)
	if not can_trade then return nil end
	if require_quote then
		local mode = (side == "store") and "buy" or "sell"
		local live_total, live_err = self:_getMobileItemPrice(mode, cur_obj, req_qty)
		if live_err or quoted_total == nil or live_total == nil then return nil end
		if quoted_total < 0 or live_total < 0 then return nil end
		if math.abs(live_total - quoted_total) > 1e-6 then return nil end
		if side == "store" then
			local money = parseFiniteNumber(self.actor_actor and self.actor_actor.money)
			if money ~= nil and (money < quoted_total or money < live_total) then
				return nil
			end
		elseif side == "inven" then
			if quoted_total <= 0 or live_total <= 0 then return nil end
		end
	end
	return live_idx
end

function _M:_runWithTradeModalGuard(side, target_obj, target_idx, fn, req_qty)
	if type(game) ~= "table" or type(game.registerDialog) ~= "function" then
		return fn()
	end
	local orig_reg = game.registerDialog
	local dlg_self = self
	local function abortBlockedTrade(modal_dlg)
		if modal_dlg and game and type(game.unregisterDialog) == "function" then
			game:unregisterDialog(modal_dlg)
		end
		if not dlg_self:_isActorLiveForTrade() then
			if game and type(game.unregisterDialog) == "function" then
				game:unregisterDialog(dlg_self)
			end
		elseif dlg_self.updateStore then
			dlg_self:updateStore()
		end
	end
	game.registerDialog = function(g_self, modal_dlg, ...)
		if type(modal_dlg) == "table" then
			-- Guard GetQuantity callback (stacked buy/sell) while preserving GetQuantity's qty->unregister->action order
			if type(modal_dlg.action) == "function" and modal_dlg.c_box ~= nil and not modal_dlg._te4_store_guarded then
				modal_dlg._te4_store_guarded = true
				local orig_q_action = modal_dlg.action
				modal_dlg.action = function(qty, ...)
					if not dlg_self:_validateLiveTradeTarget(side, target_obj, target_idx, qty) then
						abortBlockedTrade(nil)
						return
					end
					local args = { ... }
					local n_args = select("#", ...)
					return dlg_self:_runWithTradeModalGuard(side, target_obj, target_idx, function()
						return orig_q_action(qty, unpack(args, 1, n_args))
					end, qty)
				end
			-- Guard Buy/Sell yesnoPopup confirm button (left-aligned primary button) with locked quoted total
			elseif type(modal_dlg.uis) == "table" and not modal_dlg._te4_store_guarded then
				for i = 1, #modal_dlg.uis do
					local u = modal_dlg.uis[i]
					if u and u.left ~= nil and u.bottom ~= nil and u.ui and type(u.ui.fct) == "function" then
						modal_dlg._te4_store_guarded = true
						local mode = (side == "store") and "buy" or "sell"
						local quoted_total, quote_err = dlg_self:_getMobileItemPrice(mode, target_obj, req_qty)
						local ok_btn = u.ui
						local orig_ok_fct = ok_btn.fct
						ok_btn.fct = function(...)
							if quote_err or not dlg_self:_validateLiveTradeTarget(side, target_obj, target_idx, req_qty, quoted_total, true) then
								abortBlockedTrade(modal_dlg)
								return
							end
							return orig_ok_fct(...)
						end
						break
					end
				end
			end
		end
		return orig_reg(g_self, modal_dlg, ...)
	end
	local ok, res = pcall(fn)
	game.registerDialog = orig_reg
	if not ok then error(res, 0) end
	return res
end

function _M:updateMobileViewTabs()
	if not self.is_mobile or self._mobile_three_pane then return end
	if not self.b_mobile_tab_store or not self.b_mobile_tab_inven then return end
	local store_n = (self.c_store and self.c_store.inven_list) and #self.c_store.inven_list or #(self.store_inven or {})
	local inven_n = (self.c_inven and self.c_inven.inven_list) and #self.c_inven.inven_list or #(self.actor_inven or {})
	local mode = self.mobile_store_view_mode or "store"
	local specs = {
		{ btn = self.b_mobile_tab_store, mode = "store", base = ("%s(%d)"):format(mtr("Shop", "商店"), store_n) },
		{ btn = self.b_mobile_tab_inven, mode = "inven", base = ("%s(%d)"):format(mtr("Bag", "背包"), inven_n) },
	}
	for i = 1, #specs do
		local s = specs[i]
		local b = s.btn
		local active = (mode == s.mode)
		b.selected = active
		-- Numeric glow only (Button:display performs arithmetic on self.glow)
		b.glow = active and 0.55 or nil
		local lbl = active and ("#GOLD#%s#LAST#"):format(s.base) or s.base
		if b.text ~= lbl then
			b.text = lbl
			if b.generate then b:generate() end
		end
	end
end

function _M:setMobileViewMode(mode)
	if not self.is_mobile or self._mobile_three_pane then return end
	if mode ~= "store" and mode ~= "inven" then return end
	local prev_mode = self.mobile_store_view_mode or "store"
	if prev_mode == mode then
		self:updateMobileViewTabs()
		return
	end

	-- Save current side's scroll offset before switching
	local prev_pane = (prev_mode == "store") and self.c_store or self.c_inven
	if self._mobile_side_memory and prev_pane and prev_pane.c_inven and prev_pane.c_inven.scrollbar then
		self._mobile_side_memory[prev_mode].scroll = prev_pane.c_inven.scrollbar.pos or 0
	end

	self.mobile_store_view_mode = mode
	self:toggleDisplay(self.c_store, mode == "store")
	self:toggleDisplay(self.c_inven, mode == "inven")

	local target_pane = (mode == "store") and self.c_store or self.c_inven
	if target_pane then
		self:setFocus(target_pane)
	end

	-- Restore remembered selection identity and scroll position for target side
	local mem = self._mobile_side_memory and self._mobile_side_memory[mode]
	local restored_scroll = (mem and mem.scroll) or 0
	local target_lc = target_pane and target_pane.c_inven
	local target_sb = target_lc and target_lc.scrollbar
	if target_lc then
		target_lc.last_input_was_keyboard = false
		target_lc.scroll_inertia = 0
	end
	if target_sb then
		target_sb.pos = util.bound(restored_scroll, 0, math.max(0, target_sb.max or 0))
	end

	self.selected_side = mode
	self.selected_obj = mem and mem.obj or nil
	self.cur_item = nil
	local entry = self:resolveMobileSelection()
	if not entry and mem then
		mem.obj = nil
	end
	if target_sb then
		target_sb.pos = util.bound(restored_scroll, 0, math.max(0, target_sb.max or 0))
	end
	self:updateMobileDetail(entry)
	self:updateMobileActionBar()
	self:updateMobileViewTabs()
end

function _M:generateList()
	if not self.is_mobile then
		self.c_inven:generateList()
		self.c_store:generateList()
		return
	end
	local prev_obj = self.selected_obj
	local prev_side = self.selected_side
	self._suppress_mobile_select = true
	local ok, err = pcall(function()
		self.c_inven:generateList()
		self.c_store:generateList()
	end)
	self._suppress_mobile_select = false
	if not ok then error(err, 0) end
	self.selected_obj = prev_obj
	self.selected_side = prev_side
	self:revalidateMobileSelection()
	self:updateMobileViewTabs()
	self:updateMobileInfoStrip()
end

function _M:mobileSelectFrom(side, item, force)
	if self._suppress_mobile_select then return end
	self.selected_side = side
	if item and item.object then
		self.cur_item = item
		self.selected_obj = item.object
		if self._mobile_side_memory and self._mobile_side_memory[side] then
			self._mobile_side_memory[side].obj = item.object
			local pane = (side == "store") and self.c_store or self.c_inven
			local sb = pane and pane.c_inven and pane.c_inven.scrollbar
			if sb then
				self._mobile_side_memory[side].scroll = sb.pos or 0
			end
		end
	elseif item and item.data then
		self.cur_item = item
		self.selected_obj = nil
		if self._mobile_side_memory and self._mobile_side_memory[side] then
			self._mobile_side_memory[side].obj = nil
		end
	else
		self.cur_item = nil
		self.selected_obj = nil
		if self._mobile_side_memory and self._mobile_side_memory[side] then
			self._mobile_side_memory[side].obj = nil
		end
	end
	self:updateMobileDetail(item)
	self:updateMobileActionBar()
end

function _M:updateMobileDetail(item)
	if not (self.is_mobile and self.c_desc) then return end
	self.c_desc:erase()
	if item and item.object then
		local o = item.object
		local compare_actor = (game and game.player) or self.actor_actor
		local compare = self.mobile_compare ~= false
		local identified = MobileCompare.isObjectIdentifiedSafe(o)
		local desc
		if not identified then
			desc = MobileCompare.buildUnidentifiedDesc(o)
		elseif MobileCompare.isInscriptionScroll(o) then
			desc = MobileCompare.buildStaticInscriptionDetail(compare_actor, o, compare)
		else
			local compare_with
			if compare then compare_with = MobileCompare.getCompareTargets(compare_actor, o, false) end
			local force_cmp = (compare_with ~= nil)
			desc = o:getDesc({do_color=true, force_compare=force_cmp}, compare_with)
			if desc and compare then
				local summary = MobileCompare.buildCompareSummary(compare_actor, o, false)
				if summary then
					desc = MobileCompare.prependCompareSummary(desc, summary)
				end
			end
		end
		if desc then
			local metadata = MobileCompare.mobileItemMetadata(o, identified)
			local mode = self.selected_side == "inven" and "sell" or "buy"
			local price = self:_getMobileItemPrice(mode, o)
			if price and (price < 0 or (mode == "sell" and price == 0)) then price = nil end
			metadata = mtr("Price", "价格") .. ": " .. (price and formatGoldNum(price) or "-") .. " | " .. metadata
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
	end
end

function _M:resolveMobileSelection()
	local lc_inven = self.c_inven and self.c_inven.c_inven
	local lc_store = self.c_store and self.c_store.c_inven
	if not self.selected_obj or not self.selected_side then
		syncListPrevSel(lc_inven)
		syncListPrevSel(lc_store)
		return nil
	end
	local target = self.selected_obj
	local is_store = (self.selected_side == "store")
	local pane = is_store and self.c_store or self.c_inven
	local live_inv = self:_getLiveInven(self.selected_side)
	local hint_idx = (self.cur_item and self.cur_item.object == target) and self.cur_item.item or nil
	local live_idx = findObjectInLiveInven(live_inv, target, hint_idx)
	if live_idx then
		if pane and type(pane.inven_list) == "table" then
			for i = 1, #pane.inven_list do
				local entry = pane.inven_list[i]
				if entry and entry.object == target then
					entry.item = live_idx
					self.cur_item = entry
					if pane.c_inven then
						pane.c_inven.sel = i
					end
					syncListPrevSel(lc_inven)
					syncListPrevSel(lc_store)
					return entry
				end
			end
			-- Filtered out of visible pane.inven_list: clear selection instead of resurrecting a hidden item
			self.selected_obj = nil
			self.cur_item = nil
			if self._mobile_side_memory and self._mobile_side_memory[self.selected_side] then
				self._mobile_side_memory[self.selected_side].obj = nil
			end
			syncListPrevSel(lc_inven)
			syncListPrevSel(lc_store)
			return nil
		end
		local entry = { object = target, item = live_idx }
		self.cur_item = entry
		syncListPrevSel(lc_inven)
		syncListPrevSel(lc_store)
		return entry
	end
	self.selected_obj = nil
	self.cur_item = nil
	if self._mobile_side_memory and self._mobile_side_memory[self.selected_side] then
		self._mobile_side_memory[self.selected_side].obj = nil
	end
	syncListPrevSel(lc_inven)
	syncListPrevSel(lc_store)
	return nil
end

function _M:revalidateMobileSelection()
	local entry = self:resolveMobileSelection()
	self:updateMobileDetail(entry)
	self:updateMobileActionBar()
	return entry
end

function _M:updateMobileActionBar()
	if not self.is_mobile or not self.b_mobile_trade then return end
	local entry = (self.cur_item and self.cur_item.object and self.cur_item.object == self.selected_obj) and self.cur_item or nil
	local side = self.selected_side or (not self._mobile_three_pane and self.mobile_store_view_mode) or nil
	local is_store = (side == "store")
	local label = (side == "inven") and mtr("Sell", "出售") or mtr("Buy", "购买")
	local can_trade = false
	if entry and entry.object and side then
		local ok_trade, reason, price = self:_canMobileTradeEntry(side, entry)
		can_trade = ok_trade
		local pstr = (price ~= nil) and formatGoldNum(price) or nil
		if is_store then
			if reason == "disallowed" then
				label = mtr("Cannot Buy", "无法购买")
			elseif reason == "unaffordable" and pstr then
				label = (util and util.isZhHans and util.isZhHans()) and ("金币不足 " .. pstr) or ("Need " .. pstr .. "g")
			elseif pstr then
				label = (util and util.isZhHans and util.isZhHans()) and ("购买 " .. pstr .. "金") or ("Buy " .. pstr .. "g")
			else
				label = mtr("Buy", "购买")
			end
		elseif side == "inven" then
			if reason == "unsellable" then
				label = mtr("Cannot Sell", "不可出售")
			elseif pstr then
				label = (util and util.isZhHans and util.isZhHans()) and ("出售 +" .. pstr .. "金") or ("Sell +" .. pstr .. "g")
			else
				label = mtr("Sell", "出售")
			end
		end
	end
	self.b_mobile_trade.disabled = not can_trade
	if self.b_mobile_trade.text ~= label then
		self.b_mobile_trade.text = label
		self.b_mobile_trade:generate()
	end
end

function _M:mobileTradeAction()
	if not self:_isActorLiveForTrade() then
		self:updateMobileActionBar()
		return false
	end
	local entry = self:resolveMobileSelection()
	if not entry or not entry.object then
		self:generateList()
		return false
	end
	local side = self.selected_side
	local can_trade = self:_canMobileTradeEntry(side, entry)
	if not can_trade then
		self:updateMobileActionBar()
		return false
	end
	self.actor_actor.inv_scroll = self.c_inven.c_inven.scrollbar and self.c_inven.c_inven.scrollbar.pos or 0
	self.actor_actor.store_scroll = self.c_store.c_inven.scrollbar and self.c_store.c_inven.scrollbar.pos or 0
	if self._mobile_side_memory then
		self._mobile_side_memory.inven.scroll = self.actor_actor.inv_scroll
		self._mobile_side_memory.store.scroll = self.actor_actor.store_scroll
	end
	local what = (side == "store") and "buy" or "sell"
	self:_runWithTradeModalGuard(side, entry.object, entry.item, function()
		self.action(what, entry.object, entry.item)
	end)
	return true
end

function _M:onDrag(item, what)
	if item and item.object then
		local s = item.object:getEntityFinalSurface(nil, 64, 64)
		local x, y = core.mouse.get()
		game.mouse:startDrag(x, y, s, {kind=what, item_idx=item.item, inven=item.inven, object=item.object, id=item.object:getName{no_add_name=true, force_id=true, no_count=true}}, function(drag, used)
			if not used then
				local x, y = core.mouse.get()
				game.mouse:receiveMouse("drag-end", x, y, true, nil, {drag=drag})
			end
		end)
	end
end

function _M:onDragTakeoff(what)
	local drag = game.mouse.dragged.payload
	if drag.kind == what then
		if what == "store-buy" then
			if util.getval(self.allow_buy, drag.object, drag.item_idx) then
				self.action("buy", drag.object, drag.item_idx)
			end
		else
			if util.getval(self.allow_sell, drag.object, drag.item_idx) then
				self.action("sell", drag.object, drag.item_idx)
			end
		end

		game.mouse:usedDrag()
	end
end

function _M:innerDisplayBack(x, y, nb_keyframes)
	if not self.faction_image then return end

	local w, h = self.title_tex.h + 4, self.title_tex.h + 4
	local x, y = x + (self.w - self.title_tex.w) / 2 + self.frame.title_x - 5 - w, y + self.frame.title_y
	self.faction_image[1]:toScreenFull(x, y, w, h, self.faction_image[2] * w / self.faction_image[6], self.faction_image[3] * h / self.faction_image[7])
end
