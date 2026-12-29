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
local TreeList = require "engine.ui.TreeList"
local ListColumns = require "engine.ui.ListColumns"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Button = require "engine.ui.Button"
local MobileTalentConfig = require "mod.class.uiset.MobileTalentConfig"

module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	if zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return (_t and _t(en)) or en
end

local function mobileBindTitle(tname, cur_page, pages)
	local tpl = mtr("Bind: %s (Page %d/%d)", "绑定：%s（第 %d/%d 页）")
	if tpl ~= "Bind: %s (Page %d/%d)" then
		return tpl:format(tostring(tname), cur_page, pages)
	end
	return ("Bind: %s (Page %d/%d)"):tformat(tostring(tname), cur_page, pages)
end
-- Could use better icons when available
local confirmMark = require("engine.Entity").new({image="ui/chat-icon.png"})
local autoMark = require("engine.Entity").new({image = "ui/hotkeys/mainmenu.png"})

-- generate talent status separately to enable quicker refresh of Dialog
local function TalentStatus(who,t) 
	local status = tstring{{"color", "LIGHT_GREEN"}, _t"Active"} 
	if who:isTalentCoolingDown(t) then
		status = tstring{{"color", "LIGHT_RED"}, ("%s turns"):tformat(who:isTalentCoolingDown(t))}
	elseif not who:preUseTalent(t, true, true) then
		status = tstring{{"color", "GREY"}, _t"Unavailable"}
	elseif t.is_object_use then
		status = tstring{{"color", "SALMON"}, _t"Object"}
	elseif t.mode == "sustained" then
		status = who:isTalentActive(t.id) and tstring{{"color", "YELLOW"}, _t"Sustaining"} or tstring{{"color", "LIGHT_GREEN"}, _t"Sustain"}
	elseif t.mode == "passive" then
		status = tstring{{"color", "LIGHT_BLUE"}, _t"Passive"}
	end
	if who:isTalentAuto(t.id) then 
		status:add(autoMark:getDisplayString())
	end
	if who:isTalentConfirmable(t.id) then 
		status:add(confirmMark:getDisplayString())
	end
	return tostring(status) 
end

local function getMobileUseTalentsDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea()) or (util and util.getSafeArea and util.getSafeArea()) or nil
	local dp0 = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 600)
	local pad_x = math.min(math.max(20, math.floor(dp0(28))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(12, math.floor(dp0(16))), math.floor(sh * 0.06))
	local dw = math.max(1, math.floor(sw - pad_x * 2))
	local dh = math.max(1, math.floor(sh - pad_y * 2))
	return dw, dh, sw, sh
end

local function sanitizeDisplayName(name)
	return tostring(name or ""):gsub("#", "＃")
end

function _M:_buildMobileLayout(is_reflow)
	local actor = self.actor
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = (self.iw < 420) and 4 or 8
	local btn_h = math.max(44, math.floor(dp_fn(44)))
	local m_slot_w = math.floor((self.iw - gap * 4) / 5)
	local m_two_rows = (m_slot_w < 56)
	if m_two_rows and self.ih < 260 then
		btn_h = math.min(btn_h, math.max(28, math.floor((self.ih - 60) / 3)))
	elseif not m_two_rows and self.ih < 240 then
		btn_h = math.min(btn_h, math.max(32, math.floor(self.ih * 0.30)))
	end
	local probe_btn = Button.new{ text = "x", width = 16, height = btn_h, fct = function() end }
	local actual_btn_h = probe_btn.h or btn_h
	local btn_chrome_w = math.max(0, (probe_btn.w or 32) - 16)
	local bar_h = m_two_rows and (actual_btn_h * 2 + gap) or actual_btn_h
	local body_h = math.max(40, self.ih - bar_h - gap)
	local vsep = Separator.new{dir="horizontal", size=math.max(20, body_h - 10)}
	local sep_w = vsep.w or 4
	local avail_w = math.max(40, self.iw - sep_w - gap)
	local left_w = math.max(20, math.floor(avail_w * 0.56))
	local right_w = math.max(20, avail_w - left_w)

	local mobile_icon_sz = 0
	local mobile_hdr_h = 0
	local mobile_desc_top = 0
	local mobile_desc_h = body_h
	local desired_icon = math.min(64, math.max(32, math.floor(dp_fn(40))))
	local max_icon = math.min(64, math.floor(body_h * 0.22), math.floor(right_w * 0.28))
	if body_h >= 150 and right_w >= 110 and max_icon >= 28 then
		mobile_icon_sz = math.min(desired_icon, max_icon)
		local hdr_fh = (self.font and type(self.font.lineSkip) == "function" and self.font:lineSkip()) or self.font_h or 16
		local want_hdr_h = math.max(mobile_icon_sz + 8, hdr_fh * 3 + 8)
		local cap_frac = (want_hdr_h > math.floor(body_h * 0.38) and (body_h - want_hdr_h - 4) >= 60) and 0.46 or 0.38
		local max_hdr_h = math.min(math.floor(body_h * cap_frac), math.max(0, body_h - 64))
		mobile_hdr_h = math.max(mobile_icon_sz + 8, math.min(max_hdr_h, want_hdr_h))
		if mobile_hdr_h > body_h - 64 then
			mobile_hdr_h = math.max(mobile_icon_sz + 4, body_h - 64)
		end
		mobile_desc_top = mobile_hdr_h + 4
		mobile_desc_h = math.max(60, body_h - mobile_desc_top)
	end
	self._mobile_hdr_h = mobile_hdr_h
	self._mobile_desc_top = mobile_desc_top
	self._mobile_two_rows = m_two_rows
	self._mobile_icon_rect = (mobile_icon_sz > 0) and {
		x = self.iw - mobile_icon_sz - 2,
		y = math.max(0, math.floor((mobile_hdr_h - mobile_icon_sz) / 2)),
		w = mobile_icon_sz,
		h = mobile_icon_sz,
	} or nil
	if mobile_hdr_h > 0 and (right_w - mobile_icon_sz - 8) >= 48 then
		self.c_mobile_hdr = Textzone.new{
			width = right_w - mobile_icon_sz - 8,
			height = mobile_hdr_h,
			no_color_bleed = true,
			text = "",
		}
	else
		self.c_mobile_hdr = nil
	end

	self.c_tut = Textzone.new{width=right_w, height=1, auto_height=true, no_color_bleed=true, text=_t[[
You can bind a non-passive talent to a hotkey by pressing the corresponding hotkey while selecting a talent or by right-clicking on the talent.
Check out the keybinding screen in the game menu to bind hotkeys to a key (default is 1-0 plus control, shift, or alt).
Right click or press '~' to configure talent confirmation and automatic use.
]]}
	self.c_desc = TextzoneList.new{
		width=right_w,
		height=mobile_desc_h,
		dest_area={h=mobile_desc_h},
		scrollbar=true,
		no_color_bleed=true,
	}

	if not is_reflow or not self.list then
		self:generateList()
	end

	local key_col_w = math.min(math.max(58, math.floor(dp_fn(54))), math.max(36, math.floor(left_w * 0.34)))
	local cols = {
		{name=_t"Talent", width=66, display_prop="name"},
		{name=_t"Status", width=34, display_prop=function(item)
			if item.talent then return TalentStatus(actor, actor:getTalentFromId(item.talent)) else return "" end
		end},
		{name=mtr("Key", "键位"), width={key_col_w, "fixed"}, display_prop="hotkey"},
	}
	self._suppress_select = true
	self.c_list = TreeList.new{
		width=left_w,
		height=body_h,
		all_clicks=true,
		click_select=true,
		scrollbar=true,
		columns=cols,
		tree=self.list,
		fct=function(item, sel, button)
			if self.is_mobile then
				self:select(item)
				return
			end
			self:use(item, button)
		end,
		select=function(item, sel)
			if self._suppress_select then return end
			self:select(item)
		end,
		on_drag=function(item, sel) self:onDrag(item) end,
	}
	self._suppress_select = false
	self.c_list.cur_col = 1

	local uis
	if m_two_rows then
		local r1_w = math.max(18, math.floor((self.iw - gap * 2) / 3))
		local r2_w = math.max(18, math.floor((self.iw - gap) / 2))
		local r1_req = math.max(2, r1_w - btn_chrome_w)
		local r2_req = math.max(2, r2_w - btn_chrome_w)
		self.b_mobile_use = Button.new{text=mtr("Use", "使用"), width=r1_req, height=btn_h, disabled=true, fct=function() self:mobileUseSelected() end}
		self.b_mobile_bind = Button.new{text=mtr("Bind", "绑定"), width=r1_req, height=btn_h, disabled=true, fct=function() self:mobileBindSelected() end}
		self.b_mobile_auto = Button.new{text=mtr("Auto / Confirm", "自动/确认"), width=r1_req, height=btn_h, disabled=true, fct=function() self:mobileAutoSelected() end}
		self.b_mobile_levelup = Button.new{text=mtr("Levelup", "升级"), width=r2_req, height=btn_h, fct=function() self:mobileOpenLevelup() end}
		self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), width=r2_req, height=btn_h, fct=function()
			if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
		end}
		local row2_h = math.max(self.b_mobile_levelup.h or actual_btn_h, self.b_mobile_close.h or actual_btn_h)
		local row1_bot = row2_h + gap
		uis = {
			{left=0, top=0, ui=self.c_list},
			{left=left_w + math.floor(gap / 2), top=5, ui=vsep},
			{right=0, top=mobile_desc_top, ui=self.c_desc},
			{left=0, bottom=row1_bot, ui=self.b_mobile_use},
			{left=self.b_mobile_use.w + gap, bottom=row1_bot, ui=self.b_mobile_bind},
			{right=0, bottom=row1_bot, ui=self.b_mobile_auto},
			{left=0, bottom=0, ui=self.b_mobile_levelup},
			{right=0, bottom=0, ui=self.b_mobile_close},
		}
	else
		local slot_w = m_slot_w
		local req_w = math.max(2, slot_w - btn_chrome_w)
		self.b_mobile_use = Button.new{text=mtr("Use", "使用"), width=req_w, height=btn_h, disabled=true, fct=function() self:mobileUseSelected() end}
		self.b_mobile_bind = Button.new{text=mtr("Bind", "绑定"), width=req_w, height=btn_h, disabled=true, fct=function() self:mobileBindSelected() end}
		self.b_mobile_auto = Button.new{text=mtr("Auto / Confirm", "自动/确认"), width=req_w, height=btn_h, disabled=true, fct=function() self:mobileAutoSelected() end}
		self.b_mobile_levelup = Button.new{text=mtr("Levelup", "升级"), width=req_w, height=btn_h, fct=function() self:mobileOpenLevelup() end}
		self.b_mobile_close = Button.new{text=mtr("Close", "关闭"), width=req_w, height=btn_h, fct=function()
			if self.key and self.key.triggerVirtual then self.key:triggerVirtual("EXIT") else game:unregisterDialog(self) end
		end}
		uis = {
			{left=0, top=0, ui=self.c_list},
			{left=left_w + math.floor(gap / 2), top=5, ui=vsep},
			{right=0, top=mobile_desc_top, ui=self.c_desc},
			{left=0, bottom=0, ui=self.b_mobile_use},
			{left=slot_w + gap, bottom=0, ui=self.b_mobile_bind},
			{left=(slot_w + gap) * 2, bottom=0, ui=self.b_mobile_auto},
			{left=(slot_w + gap) * 3, bottom=0, ui=self.b_mobile_levelup},
			{right=0, bottom=0, ui=self.b_mobile_close},
		}
	end
	if self.c_mobile_hdr then
		uis[#uis + 1] = {left=self.iw - right_w, top=0, ui=self.c_mobile_hdr}
	end
	self:loadUI(uis)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
	self:updateMobileActionBar()
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileUseTalentsDims()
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

	if self.iw ~= self._last_layout_iw or self.ih ~= self._last_layout_ih
		or sw ~= self._last_safe_w or sh ~= self._last_safe_h
		or cur_dp ~= self._last_layout_dp or overflow then
		local want_id = self.selected_talent_id or (self.cur_item and self.cur_item.talent)
		local prev_scroll = self.c_list and self.c_list.scrollbar and self.c_list.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(true)
		self:setFocus(self.c_list)
		self:setupUI(false, false)
		local item, idx = self:findItemByTalentId(want_id)
		if item and idx and self.c_list then
			self.c_list.sel = idx
			self.c_list.old_sel = idx
			self.cur_item = item
			self.selected_talent_id = item.talent
			if self.c_desc then self.c_desc:switchItem(item, item.desc, true) end
		else
			self.cur_item = nil
			self.selected_talent_id = nil
		end
		if prev_scroll and self.c_list and self.c_list.scrollbar then
			self.c_list.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_list.scrollbar.max or 0))
		end
		self:updateMobileHeader(self.cur_item)
		self:updateMobileActionBar()
		return true
	elseif self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h then
		self:generate()
		if self.uis then self:_layoutUIs(3, true) end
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

function _M:init(actor)
	self.actor = actor
	local act_ctx = MobileTalentConfig.captureActorContext(actor)
	self._orig_game_player = act_ctx.orig_game_player
	self._actor_was_player = act_ctx.was_player
	self._actor_was_in_party = act_ctx.was_in_party
	self._party_capture_failed = act_ctx.party_capture_failed
	actor.hotkey = actor.hotkey or {}
	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	self.is_mobile = mobile
	self.selected_talent_id = nil
	self._suppress_select = false

	if mobile then
		local dw, dh, sw, sh = getMobileUseTalentsDims()
		self._last_safe_w, self._last_safe_h = sw, sh
		Dialog.init(self, ("Use Talents: %s"):tformat(sanitizeDisplayName(actor:getName())), dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
			self:resize(self.w, self.h, true, true)
		end
		self:_buildMobileLayout(false)
	else
		Dialog.init(self, ("Use Talents: %s"):tformat(actor:getName()), game.w * 0.8, game.h * 0.8)

		local vsep = Separator.new{dir="horizontal", size=math.max(20, self.ih - 10)}
		local left_w = math.floor(self.iw / 2 - vsep.w / 2)
		local right_w = math.floor(self.iw / 2 - vsep.w / 2)

		self.c_tut = Textzone.new{width=right_w, height=1, auto_height=true, no_color_bleed=true, text=_t[[
You can bind a non-passive talent to a hotkey by pressing the corresponding hotkey while selecting a talent or by right-clicking on the talent.
Check out the keybinding screen in the game menu to bind hotkeys to a key (default is 1-0 plus control, shift, or alt).
Right click or press '~' to configure talent confirmation and automatic use.
]]}
		self.c_desc = TextzoneList.new{
			width=right_w,
			height=self.ih - self.c_tut.h - 20,
			scrollbar=true,
			no_color_bleed=true,
		}

		self:generateList()

		local cols = {
			{name=_t"", width={40,"fixed"}, display_prop="char"},
			{name=_t"Talent", width=80, display_prop="name"},
			{name=_t"Status", width=20, display_prop=function(item)
				if item.talent then return TalentStatus(actor, actor:getTalentFromId(item.talent)) else return "" end
			end},
			{name=_t"Hotkey", width={75,"fixed"}, display_prop="hotkey"},
			{name=_t"Mouse Click", width={60,"fixed"}, display_prop=function(item)
				if item.talent and item.talent == self.actor.auto_shoot_talent then return "LeftClick"
				elseif item.talent and item.talent == self.actor.auto_shoot_midclick_talent then return "MiddleClick"
				else return "" end
			end},
		}
		self.c_list = TreeList.new{
			width=left_w,
			height=self.ih - 10,
			all_clicks=true,
			click_select=false,
			scrollbar=true,
			columns=cols,
			tree=self.list,
			fct=function(item, sel, button)
				self:use(item, button)
			end,
			select=function(item, sel)
				if self._suppress_select then return end
				self:select(item)
			end,
			on_drag=function(item, sel) self:onDrag(item) end,
		}
		self.c_list.cur_col = 2

		self:loadUI{
			{left=0, top=0, ui=self.c_list},
			{right=0, top=self.c_tut.h + 20, ui=self.c_desc},
			{right=0, top=0, ui=self.c_tut},
			{hcenter=0, top=5, ui=vsep},
		}
	end
	self:setFocus(self.c_list)
	self:setupUI()

	self.key:addCommands{
		__TEXTINPUT = function(c)
			if c == '~' then
				self:use(self.cur_item, "right")
			end
			if self.list and self.list.chars[c] then
				self:use(self.list.chars[c])
			end
		end,
	}
	engine.interface.PlayerHotkeys:bindAllHotkeys(self.key, function(i) self:defineHotkey(i) end)
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
end

function _M:on_register()
	if not self.is_mobile then
		game:onTickEnd(function() self.key:unicodeInput(true) end)
	end
end

function _M:_isActorLiveForMutation()
	return MobileTalentConfig.isActorLiveForMutation(self.actor, {
		was_player = self._actor_was_player,
		orig_game_player = self._orig_game_player,
		was_in_party = self._actor_was_in_party,
		party_capture_failed = self._party_capture_failed,
	})
end

function _M:on_recover_focus()
	if Dialog.on_recover_focus then
		Dialog.on_recover_focus(self)
	end
	if self.is_mobile then
		if self.c_list and self.c_list.drawTree then
			pcall(self.c_list.drawTree, self.c_list)
		end
		if self.cur_item and self.c_desc and self.c_desc.switchItem then
			local item = self:findItemByTalentId(self.selected_talent_id or self.cur_item.talent)
			if item then
				if item.talent and self.actor and type(self.actor.getTalentFromId) == "function"
					and type(self.actor.getTalentFullDescription) == "function" then
					local t = self.actor:getTalentFromId(item.talent)
					if t then
						local ok_d, fresh_desc = pcall(self.actor.getTalentFullDescription, self.actor, t)
						if ok_d and fresh_desc ~= nil then
							item.desc = fresh_desc
						end
					end
				end
				self.cur_item = item
				-- R1-N2: Pass force=true so TextzoneList:switchItem regenerates via createItem() even when cur_item is unchanged
				self.c_desc:switchItem(item, item.desc, true)
			end
		end
		self:updateMobileHeader(self.cur_item)
		self:updateMobileActionBar()
	end
end

function _M:defineHotkey(id)
	if not self.actor or not self.actor.hotkey then return end
	if not self:_isActorLiveForMutation() then return end
	local item = self.cur_item
	if not item or not item.talent then return end

	local t = self.actor:getTalentFromId(item.talent)
	if t.mode == "passive" then return end

	local pages = self.actor.nb_hotkey_pages or 1
	for i = 1, 12 * pages do
		if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == item.talent then self.actor.hotkey[i] = nil end
	end

	self.actor.hotkey[id] = {"talent", item.talent}
	self:simplePopup(("Hotkey %s assigned"):tformat(id), ("%s assigned to hotkey %s"):tformat(t.name:capitalize(), id))
	self.c_list:drawTree()
	self.actor.changed = true
	if self.is_mobile then self:updateMobileHeader(self.cur_item) end
end

function _M:onDrag(item)
	if item and item.talent then
		local t = self.actor:getTalentFromId(item.talent)
--		if t.mode == "passive" then return end
		local s = t.display_entity:getEntityFinalSurface(nil, 64, 64)
		local x, y = core.mouse.get()
		game.mouse:startDrag(x, y, s, {kind="talent", id=t.id}, function(drag, used)
			local x, y = core.mouse.get()
			game.mouse:receiveMouse("drag-end", x, y, true, nil, {drag=drag})
			if drag.used then self.c_list:drawTree() end
		end)
	end
end

function _M:updateMobileHeader(item)
	if not self.c_mobile_hdr then return end
	local txt = ""
	local compact_txt = nil
	local status_only_txt = nil
	if item and item.talent then
		local t = self.actor and self.actor.getTalentFromId and self.actor:getTalentFromId(item.talent) or nil
		local title = tostring(item.cname or (t and t.name) or item.talent):gsub("#[^#]*#", "")
		if t and t.mode ~= "passive" then
			local status = MobileTalentConfig.formatTalentAutoConfirmLine(self.actor, item.talent, t, false)
			if status and status ~= "" then
				txt = ("#GOLD##{bold}#%s#{normal}##LAST#\n%s"):format(title, status)
				local cstatus = MobileTalentConfig.formatTalentAutoConfirmLine(self.actor, item.talent, t, true)
				if cstatus and cstatus ~= "" then
					compact_txt = ("#GOLD##{bold}#%s#{normal}##LAST#\n%s"):format(title, cstatus)
					status_only_txt = cstatus
				end
			else
				txt = ("#GOLD##{bold}#%s#{normal}##LAST#"):format(title)
			end
		else
			txt = ("#GOLD##{bold}#%s#{normal}##LAST#"):format(title)
		end
	elseif item and item.name then
		txt = tostring(item.name)
	end
	self.c_mobile_hdr.text = txt
	if self.c_mobile_hdr.generate then
		pcall(self.c_mobile_hdr.generate, self.c_mobile_hdr)
		if compact_txt and (self.c_mobile_hdr.max_display or 0) > (self.c_mobile_hdr.h or 0) then
			self.c_mobile_hdr.text = compact_txt
			pcall(self.c_mobile_hdr.generate, self.c_mobile_hdr)
		end
		if status_only_txt and (self.c_mobile_hdr.max_display or 0) > (self.c_mobile_hdr.h or 0) then
			self.c_mobile_hdr.text = status_only_txt
			pcall(self.c_mobile_hdr.generate, self.c_mobile_hdr)
		end
	end
end

function _M:select(item)
	if item then
		self.c_desc:switchItem(item, item.desc)
		self.cur_item = item
		self.selected_talent_id = item.talent
	elseif self.is_mobile then
		self.cur_item = nil
		self.selected_talent_id = nil
	end
	if self.is_mobile then
		self:updateMobileHeader(self.cur_item)
		self:updateMobileActionBar()
	end
end

function _M:findItemByTalentId(tid)
	if not tid or not self.c_list or not self.c_list.list then return nil, nil end
	for i, item in ipairs(self.c_list.list) do
		if item and item.talent == tid then return item, i end
	end
	return nil, nil
end

function _M:getSelectedTalent()
	local tid = self.selected_talent_id
	if not tid and self.cur_item then tid = self.cur_item.talent end
	if not tid then return nil, nil end
	local item = self:findItemByTalentId(tid)
	if not item then return nil, nil end
	if self.actor.knowTalent and not self.actor:knowTalent(tid) then return nil, nil end
	local t = self.actor.getTalentFromId and self.actor:getTalentFromId(tid) or nil
	if not t then return nil, nil end
	return item, t
end

function _M:canBindSelectedTalent()
	if not self:_isActorLiveForMutation() then return false end
	local _, t = self:getSelectedTalent()
	return t ~= nil and t.mode ~= "passive"
end

function _M:canUseSelectedTalent()
	if not self:_isActorLiveForMutation() then return false end
	local _, t = self:getSelectedTalent()
	if not t or t.mode == "passive" then return false end
	if self.actor.isTalentCoolingDown and self.actor:isTalentCoolingDown(t) then return false end
	if t.mode == "sustained" and self.actor.isTalentActive and self.actor:isTalentActive(t.id) then return true end
	if self.actor.preUseTalent and not self.actor:preUseTalent(t, true, true) then return false end
	return true
end

function _M:canOpenLevelup()
	if not self.actor then return false end
	if game and game.player and self.actor ~= game.player then return false end
	if self.actor.attr and self.actor:attr("no_levelup_access") then return false end
	if type(self.actor.playerLevelup) ~= "function" then return false end
	return true
end

function _M:updateMobileActionBar()
	if not self.is_mobile then return end
	local can_use = self:canUseSelectedTalent()
	local can_bind = self:canBindSelectedTalent()
	if self.b_mobile_use then self.b_mobile_use.disabled = not can_use end
	if self.b_mobile_bind then self.b_mobile_bind.disabled = not can_bind end
	if self.b_mobile_auto then self.b_mobile_auto.disabled = not can_bind end
	if self.b_mobile_levelup then self.b_mobile_levelup.disabled = not self:canOpenLevelup() end
end

function _M:refreshList()
	local want_id = self.selected_talent_id or (self.cur_item and self.cur_item.talent)
	self._suppress_select = true
	local ok, err = pcall(function()
		self:generateList()
		if self.c_list then
			self.c_list.tree = self.list
			self.c_list:generate()
		end
	end)
	self._suppress_select = false
	if not ok then
		print("[UseTalents] refreshList error:", tostring(err))
		return false
	end
	local item, idx = self:findItemByTalentId(want_id)
	if item and idx and self.c_list then
		self.c_list.sel = idx
		self.c_list.old_sel = idx
		self.cur_item = item
		self.selected_talent_id = item.talent
		if self.c_desc then self.c_desc:switchItem(item, item.desc) end
	else
		self.cur_item = nil
		self.selected_talent_id = nil
		if self.c_list then
			self.c_list.old_sel = self.c_list.sel
		end
	end
	if self.is_mobile then
		self:updateMobileHeader(self.cur_item)
		self:updateMobileActionBar()
	end
	return true
end

function _M:mobileUseSelected()
	if not self:canUseSelectedTalent() then
		self:updateMobileActionBar()
		return
	end
	local item = self:getSelectedTalent()
	if not item then return end
	self:use(item, "left")
end

function _M:mobileAutoSelected()
	if not self:canBindSelectedTalent() then
		self:updateMobileActionBar()
		return
	end
	local item = self:getSelectedTalent()
	if not item then return end
	self:use(item, "right")
end

function _M:mobileBindSelected()
	if not self:_isActorLiveForMutation() or not self:canBindSelectedTalent() then
		self:updateMobileActionBar()
		return
	end
	local item, t = self:getSelectedTalent()
	if not item or not t then return end
	local tid = item.talent
	local pages = math.max(1, math.floor(tonumber(self.actor.nb_hotkey_pages) or 1))
	local cur_page = util.bound(math.floor(tonumber(self.actor.hotkey_page) or 1), 1, pages)
	local _, is_expanded = MobileTalentConfig.getHotbarViewInfo(self.actor)
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	local active_mark = is_zh and "★" or "*"

	local function buildBindTitle()
		if is_expanded then
			local base_slot = (cur_page - 1) * 12
			if is_zh then
				return ("绑定：%s（槽位 %d-%d，第 %d/%d 页）"):format(tostring(t.name), base_slot + 1, base_slot + 12, cur_page, pages)
			end
			return ("Bind: %s (Slot %d-%d, %d/%d)"):format(tostring(t.name), base_slot + 1, base_slot + 12, cur_page, pages)
		end
		return mobileBindTitle(t.name, cur_page, pages)
	end

	local safe = (util and util.getHudSafeArea and util.getHudSafeArea()) or nil
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h or 600)
	local dp_fn = (util and util.dp) or function(v) return v end
	local gap = (sw < 420 or sh < 300) and 4 or math.max(4, math.floor(dp_fn(6)))
	local desired_btn_h = math.max(38, math.floor(dp_fn(42) + 0.5))
	local probe_min = Button.new{ text = "x", width = 10, height = 24, fct = function() end }
	local natural_btn_h = probe_min.h or 24
	local chrome_w = math.max(0, (probe_min.w or 26) - 10)
	local eff_desired_h = math.max(desired_btn_h, natural_btn_h)

	local max_dw = (sw <= 360) and math.max(240, math.floor(sw * 0.96)) or math.max(240, math.floor(sw * 0.92))
	local max_dh = (sh <= 260) and math.max(200, math.floor(sh * 0.96)) or math.max(200, math.floor(sh * 0.90))
	local chrome_h_est = math.max(56, (self.font_h or 16) + 32, math.floor(dp_fn(56)))

	local cols, rows = 4, 3
	if 4 * natural_btn_h + 14 > (max_dh - chrome_h_est) then
		cols, rows = 6, 2
	end
	local total_rows = rows + 1
	local cell_w = (cols == 6) and math.max(44, math.floor(dp_fn(48))) or math.max(76, math.floor(dp_fn(76)))
	local dw = math.min(max_dw, cols * cell_w + (cols - 1) * gap + 32)
	local dh = math.min(max_dh, total_rows * eff_desired_h + (total_rows + 1) * gap + chrome_h_est)
	local d = Dialog.new(buildBindTitle(), dw, dh)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	if d.resize then d:resize(d.w, d.h, true, true) end

	local pad_x = ((d.iw or dw) < 300) and 4 or 6
	local pad_y = ((d.ih or dh) < 180) and 2 or 4
	local inner_w = math.max(160, (d.iw or (dw - 10)) - pad_x * 2)
	local inner_h = math.max(80, (d.ih or (dh - 40)) - pad_y * 2)
	if cols == 4 and (4 * natural_btn_h + 6 > inner_h) then
		cols, rows = 6, 2
	end
	total_rows = rows + 1
	local eff_gap = gap
	if total_rows * natural_btn_h + (total_rows - 1) * eff_gap > inner_h then
		eff_gap = math.max(1, math.floor((inner_h - total_rows * natural_btn_h) / math.max(1, total_rows - 1)))
	end
	local max_row_h = math.floor((inner_h - eff_gap * (total_rows - 1)) / total_rows)
	local btn_h = math.max(natural_btn_h, math.min(eff_desired_h, max_row_h))

	local actual_cell_w = math.max(28, math.floor((inner_w - gap * (cols - 1)) / cols))
	local req_w = math.max(8, actual_cell_w - chrome_w)

	local slot_buttons = {}
	local function slotLabel(slot)
		local hk = self.actor.hotkey and self.actor.hotkey[slot]
		if hk and hk[1] == "talent" and hk[2] == tid then
			return ("[%d] %s"):format(slot, active_mark)
		end
		if cols == 6 then
			return ("[%d]"):format(slot)
		end
		if is_expanded then
			if actual_cell_w >= 86 then
				local v, p = MobileTalentConfig.getSlotViewCoords(slot, self.actor)
				return ("[%d] (%d-%d)"):format(slot, v, p)
			end
			return ("[%d]"):format(slot)
		end
		return (_t"Slot %d"):format(slot)
	end
	local function rebuildLabels()
		if d.updateTitle then
			d:updateTitle(buildBindTitle())
		end
		local base = (cur_page - 1) * 12
		for i = 1, 12 do
			local slot = base + i
			local b = slot_buttons[i]
			if b then
				b._slot = slot
				b.text = slotLabel(slot)
				if b.generate then b:generate() end
			end
		end
	end

	local uis = {}
	local base = (cur_page - 1) * 12
	local measured_row_h = btn_h
	for i = 1, 12 do
		local slot = base + i
		local b = Button.new{
			text = slotLabel(slot),
			width = req_w,
			height = btn_h,
			fct = function()
				local target_slot = slot_buttons[i]._slot
				game:unregisterDialog(d)
				if not self:_isActorLiveForMutation() then return end
				local cur = self:findItemByTalentId(tid)
				if cur then
					self.cur_item = cur
					self.selected_talent_id = tid
					if self:canBindSelectedTalent() then
						self:defineHotkey(target_slot)
					end
					self:updateMobileActionBar()
				end
			end,
		}
		b._slot = slot
		slot_buttons[i] = b
		if (b.h or btn_h) > measured_row_h then measured_row_h = b.h end
	end

	local row_step = measured_row_h + eff_gap
	local d_ih = d.ih or (inner_h + pad_y * 2)
	if pad_y * 2 + total_rows * measured_row_h + (total_rows - 1) * eff_gap > d_ih then
		local tight_gap = math.max(0, math.floor((d_ih - pad_y * 2 - total_rows * measured_row_h) / math.max(1, total_rows - 1)))
		row_step = measured_row_h + tight_gap
	end

	for i = 1, 12 do
		local r = math.floor((i - 1) / cols)
		local c = (i - 1) % cols
		uis[#uis + 1] = { left = pad_x + c * (actual_cell_w + gap), top = pad_y + r * row_step, ui = slot_buttons[i] }
	end

	local nav_outer_w = (pages > 1) and math.min(math.max(36, math.floor(dp_fn(44))), math.floor(inner_w * 0.22)) or 0
	local nav_req_w = math.max(8, nav_outer_w - chrome_w)
	local unbind_max_w = (pages > 1) and math.max(48, inner_w - nav_outer_w * 2 - gap * 2) or inner_w
	local unbind_fn = function()
		game:unregisterDialog(d)
		if not self:_isActorLiveForMutation() then return end
		if self.actor.auto_shoot_talent == tid then self.actor.auto_shoot_talent = nil end
		if self.actor.auto_shoot_midclick_talent == tid then self.actor.auto_shoot_midclick_talent = nil end
		for i = 1, 12 * pages do
			if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == tid then
				self.actor.hotkey[i] = nil
			end
		end
		if self.c_list and self.c_list.drawTree then self.c_list:drawTree() end
		self.actor.changed = true
		self:updateMobileHeader(self.cur_item)
		self:updateMobileActionBar()
	end
	local b_unbind = Button.new{ text = mtr("Unbind", "解除绑定"), height = btn_h, fct = unbind_fn }
	if (b_unbind.w or 0) > unbind_max_w then
		b_unbind = Button.new{ text = mtr("Unbind", "解除绑定"), width = math.max(12, unbind_max_w - chrome_w), height = btn_h, fct = unbind_fn }
	end
	local ctrl_h = b_unbind.h or measured_row_h
	local ctrl_top = pad_y + rows * row_step
	local ctrl_y = math.max(ctrl_top, d_ih - ctrl_h - pad_y)
	if ctrl_y + ctrl_h > d_ih then
		ctrl_y = math.max(ctrl_top, d_ih - ctrl_h)
	end
	uis[#uis + 1] = { hcenter = 0, top = ctrl_y, ui = b_unbind }
	d._unbind_button = b_unbind

	if pages > 1 then
		local b_pp = Button.new{text = "<", width = nav_req_w, height = btn_h, fct = function()
			cur_page = cur_page > 1 and (cur_page - 1) or pages
			rebuildLabels()
		end}
		local b_pn = Button.new{text = ">", width = nav_req_w, height = btn_h, fct = function()
			cur_page = cur_page < pages and (cur_page + 1) or 1
			rebuildLabels()
		end}
		uis[#uis + 1] = { left = pad_x, top = ctrl_y, ui = b_pp }
		uis[#uis + 1] = { right = pad_x, top = ctrl_y, ui = b_pn }
		d._prev_button = b_pp
		d._next_button = b_pn
	end
	d._slot_buttons = slot_buttons
	d._pages = pages
	d._cols = cols
	d._rows = rows
	d:loadUI(uis)
	d:setupUI(false, false)
	self._mobile_bind_dialog = d
	game:registerDialog(d)
end

function _M:mobileOpenLevelup()
	if self.actor and self.actor.attr and self.actor:attr("no_levelup_access") then
		if type(self.actor.no_levelup_access_log) == "string" and game and game.log then
			game.log(self.actor.no_levelup_access_log)
		end
		self:updateMobileActionBar()
		return
	end
	if not self:canOpenLevelup() then
		self:updateMobileActionBar()
		return
	end
	if game and game.unregisterDialog then game:unregisterDialog(self) end
	self.actor:playerLevelup(nil, false)
end

function _M:use(item, button)
	if not item or not item.talent then return end
	local t = self.actor:getTalentFromId(item.talent)
	if t.mode == "passive" then return end
	if button == "right" then
		if self.is_mobile then
			if not self:_isActorLiveForMutation() then
				self:updateMobileActionBar()
				return
			end
			MobileTalentConfig.openTalentConfigMenu{
				actor = self.actor,
				talent = t,
				tid = item.talent,
				item = item,
				hook_host = self,
				was_player = self._actor_was_player,
				orig_game_player = self._orig_game_player,
				was_in_party = self._actor_was_in_party,
				party_capture_failed = self._party_capture_failed,
				on_changed = function()
					if self.c_list and self.c_list.drawTree then self.c_list:drawTree() end
					self:updateMobileHeader(self.cur_item)
					self:updateMobileActionBar()
				end,
			}
			return
		end
		local list = {
			{name=_t"Unbind", what="unbind"},
			{name=_t"Bind to left mouse click (on a target)", what="left"},
			{name=_t"Bind to middle mouse click (on a target)", what="middle"},
		}
		if profile.auth and profile.hash_valid then table.insert(list, {name=_t"Link in chat", what="chat-link"}) end

		if self.actor:isTalentConfirmable(t) then
			table.insert(list, 1, {name=_t"#YELLOW#Disable talent confirmation", what="unset-confirm"})
		else
			table.insert(list, 1, {name=("%sRequest confirmation before using this talent"):tformat(confirmMark:getDisplayString()), what="set-confirm"})
		end
		local automode = self.actor:isTalentAuto(t)
		local ds = _t"#YELLOW#Disable "
		table.insert(list, 2, {name=autoMark:getDisplayString()..(automode==1 and ds or "").._t"Auto-use when available", what=(automode==1 and "auto-dis" or "auto-en-1")})
		table.insert(list, 2, {name=autoMark:getDisplayString()..(automode==2 and ds or "").._t"Auto-use when no enemies are visible", what=(automode==2 and "auto-dis" or "auto-en-2")})
		table.insert(list, 2, {name=autoMark:getDisplayString()..(automode==3 and ds or "").._t"Auto-use when enemies are visible", what=(automode==3 and "auto-dis" or "auto-en-3")})
		table.insert(list, 2, {name=autoMark:getDisplayString()..(automode==4 and ds or "").._t"Auto-use when enemies are visible and adjacent", what=(automode==4 and "auto-dis" or "auto-en-4")})
		table.insert(list, 2, {name=autoMark:getDisplayString()..(automode==5 and ds or "").._t"Auto-use when out of combat", what=(automode==5 and "auto-dis" or "auto-en-5")})				
		self:triggerHook{"UseTalents:generate", actor=self.actor, talent=t, menu=list}

		for i = 1, 12 * self.actor.nb_hotkey_pages do list[#list+1] = {name=_t"Hotkey "..i, what=i} end
		Dialog:listPopup(("Bind talent: %s"):tformat(item.name:toString()), _t"How do you want to bind this talent?", list, 400, 500, function(b)
			if not b then return end
			if type(b.what) == "number" then
				for i = 1, 12 * self.actor.nb_hotkey_pages do
					if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == item.talent then self.actor.hotkey[i] = nil end
				end
				self.actor.hotkey[b.what] = {"talent", item.talent}
				self:simplePopup(("Hotkey %s assigned"):tformat(b.what), ("%s assigned to hotkey %s"):tformat(self.actor:getTalentFromId(item.talent).name:capitalize(), b.what))
			elseif b.what == "middle" then
				self.actor.auto_shoot_midclick_talent = item.talent
				self:simplePopup(_t"Middle mouse click assigned", ("%s assigned to middle mouse click on an hostile target."):tformat(self.actor:getTalentFromId(item.talent).name:capitalize()))
			elseif b.what == "left" then
				self.actor.auto_shoot_talent = item.talent
				self:simplePopup(_t"Left mouse click assigned", ("%s assigned to left mouse click on an hostile target."):tformat(self.actor:getTalentFromId(item.talent).name:capitalize()))
			elseif b.what == "unbind" then
				if self.actor.auto_shoot_talent == item.talent then self.actor.auto_shoot_talent = nil end
				if self.actor.auto_shoot_midclick_talent == item.talent then self.actor.auto_shoot_midclick_talent = nil end
				for i = 1, 12 * self.actor.nb_hotkey_pages do
					if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == item.talent then self.actor.hotkey[i] = nil end
				end
			elseif b.what == "set-confirm" then
				self.actor:setTalentConfirmable(item.talent, true)
			elseif b.what == "unset-confirm" then
				self.actor:setTalentConfirmable(item.talent, false)
			elseif b.what == "auto-en-1" then
				self.actor:checkSetTalentAuto(item.talent, true, 1)
			elseif b.what == "auto-en-2" then
				self.actor:checkSetTalentAuto(item.talent, true, 2)
			elseif b.what == "auto-en-3" then
				self.actor:checkSetTalentAuto(item.talent, true, 3)
			elseif b.what == "auto-en-4" then
				self.actor:checkSetTalentAuto(item.talent, true, 4)
			elseif b.what == "auto-en-5" then
				self.actor:checkSetTalentAuto(item.talent, true, 5)
			elseif b.what == "auto-dis" then
				self.actor:checkSetTalentAuto(item.talent, false)
			elseif b.what == "chat-link" then
				if profile and profile.chat and profile.chat.uc_ext then
					profile.chat.uc_ext:sendTalentLink(item.talent)
				end
			else
				self:triggerHook{"UseTalents:use", what=b.what, actor=self.actor, talent=t, item=item}
			end
			self.c_list:drawTree()
			self.actor.changed = true
			if self.is_mobile then self:updateMobileActionBar() end
		end)
		self.c_list:drawTree()
		return
	end

	game:unregisterDialog(self)
	local was_sustain = self.actor and type(self.actor.sustain_talents) == "table" and self.actor.sustain_talents[item.talent] and true or false
	self.actor:useTalent(item.talent)
	if was_sustain and not (self.actor and type(self.actor.sustain_talents) == "table" and self.actor.sustain_talents[item.talent])
		and util and util.isMobileUI and util.isMobileUI()
		and game and game.uiset and game.uiset.recordCompletedIntentionalSustainOff then
		game.uiset:recordCompletedIntentionalSustainOff(self.actor, item.talent)
	end
end

-- Display the player tile
function _M:innerDisplay(x, y, nb_keyframes)
	if self.cur_item and self.cur_item.entity and game and game.uiset and game.uiset.hotkeys_display_icons and game.uiset.hotkeys_display_icons.tiles then
		if self.is_mobile then
			local r = self._mobile_icon_rect
			if r and r.w > 0 and r.h > 0 then
				self.cur_item.entity:toScreen(game.uiset.hotkeys_display_icons.tiles, x + self.ix + r.x, y + self.iy + r.y, r.w, r.h)
			end
		else
			local ty = y + self.iy + self.c_tut.h - 32 + 10
			self.cur_item.entity:toScreen(game.uiset.hotkeys_display_icons.tiles, x + self.iw - 64, ty, 64, 64)
		end
	end
end

function _M:generateList()
	-- Makes up the list
	local list = {}
	local letter = 1

--[[
	for i, tt in ipairs(self.actor.talents_types_def) do
		local cat = tt.type:gsub("/.*", "")
		local where = #list
		local added = false
		local nodes = {}

		-- Find all talents of this school
		for j, t in ipairs(tt.talents) do
			if self.actor:knowTalent(t.id) and t.mode ~= "passive" then
				local typename = "talent"
				local status = tstring{{"color", "LIGHT_GREEN"}, "Active"}
				if self.actor:isTalentCoolingDown(t) then status = tstring{{"color", "LIGHT_RED"}, self.actor:isTalentCoolingDown(t).." turns"}
				elseif t.mode == "sustained" then status = self.actor:isTalentActive(t.id) and tstring{{"color", "YELLOW"}, "Sustaining"} or tstring{{"color", "LIGHT_GREEN"}, "Sustain"} end
				nodes[#nodes+1] = {
					char=self:makeKeyChar(letter),
					name=t.name.." ("..typename..")",
					status=status,
					talent=t.id,
					desc=self.actor:getTalentFullDescription(t),
					color=function() return {0xFF, 0xFF, 0xFF} end,
					hotkey=function(item)
						for i = 1, 12 * self.actor.nb_hotkey_pages do if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == item.talent then
							return "H.Key "..i..""
						end end
						return ""
					end,
				}
				list.chars[self:makeKeyChar(letter)] = nodes[#nodes]
				added = true
				letter = letter + 1
			end
		end

		if added then
			table.insert(list, where+1, {
				char="",
				name=tstring{{"font","bold"}, _t(cat, "talent category"):capitalize().." / "..tt.name:capitalize(), {"font","normal"}},
				type=tt.type,
				color=function() return {0x80, 0x80, 0x80} end,
				status="",
				desc=tt.description,
				nodes=nodes,
				hotkey="",
				shown=true,
			})
		end
	end
]]

	local actives, sustains, sustained, objects, unavailables, cooldowns, passives = {}, {}, {}, {}, {}, {}, {}
	local chars = {}

	-- Generate lists of all talents by category
	for j, t in pairs(self.actor.talents_def) do
		if self.actor:knowTalent(t.id) and not (t.hide and t.mode == "passive") then
			local nodes = (t.mode == "sustained" and sustains) or (t.mode =="passive" and passives) or (t.is_object_use and objects) or actives
			if self.actor:isTalentCoolingDown(t) then
				nodes = cooldowns
			elseif not self.actor:preUseTalent(t, true, true) then
				nodes = unavailables
			elseif t.mode == "sustained" then
				if self.actor:isTalentActive(t.id) then nodes = sustained end
			elseif t.mode == "passive" then
				nodes = passives
			end
			local status = TalentStatus(self.actor,t)
			
			-- Pregenerate icon with the Tiles instance that allows images
			if t.display_entity then t.display_entity:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1) end
			local tname = t.is_object_use and tostring(self.actor:getTalentDisplayName(t)) or t.name
			nodes[#nodes+1] = {
				name=((t.display_entity and t.display_entity:getDisplayString() or "")..tname):toTString(),
				cname=tname,
				status=status,
				entity=t.display_entity,
				talent=t.id,
				desc=self.actor:getTalentFullDescription(t),
				color=function() return {0xFF, 0xFF, 0xFF} end,
				hotkey=function(item)
					if t.mode == "passive" then return "" end
					local pages = math.max(1, self.actor.nb_hotkey_pages or 1)
					for i = 1, 12 * pages do if self.actor.hotkey[i] and self.actor.hotkey[i][1] == "talent" and self.actor.hotkey[i][2] == item.talent then
						if self.is_mobile then
							return MobileTalentConfig.formatSlotBadge(i, self.actor)
						end
						return "H.Key "..i..""
					end end
					return ""
				end,
			}
		end
	end
	table.sort(actives, function(a,b) return a.cname < b.cname end)
	table.sort(sustains, function(a,b) return a.cname < b.cname end)
	table.sort(sustained, function(a,b) return a.cname < b.cname end)
	table.sort(objects, function(a,b) return a.cname < b.cname end)
	table.sort(cooldowns, function(a,b) return a.cname < b.cname end)
	table.sort(unavailables, function(a,b) return a.cname < b.cname end)
	table.sort(passives, function(a,b) return a.cname < b.cname end)
	for i, node in ipairs(actives) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(sustains) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(sustained) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(objects) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(cooldowns) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(unavailables) do node.char = self:makeKeyChar(letter) chars[node.char] = node letter = letter + 1 end
	for i, node in ipairs(passives) do node.char = "" end

	list = {
		{ char='', name=(_t'#{bold}#Activable talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All activable talents you can currently use.", color=function() return colors.simple(colors.LIGHT_GREEN) end, nodes=actives, shown=true },
		{ char='', name=(_t'#{bold}#Object powers#{normal}#'):toTString(), status='', hotkey='', desc=_t"Object powers that can be activated automatically.  Most usable objects will appear here unless they are on cooldown or have ai restrictions.", color=function() return colors.simple(colors.SALMON) end, nodes=objects, shown=true },
		{ char='', name=(_t'#{bold}#Sustainable talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All sustainable talents you can currently use.", color=function() return colors.simple(colors.LIGHT_GREEN) end, nodes=sustains, shown=true },
		{ char='', name=(_t'#{bold}#Sustained talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All sustainable talents you currently sustain, using them will de-activate them.", color=function() return colors.simple(colors.YELLOW) end, nodes=sustained, shown=true },
		{ char='', name=(_t'#{bold}#Cooling down talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All talents you have used that are still cooling down.", color=function() return colors.simple(colors.LIGHT_RED) end, nodes=cooldowns, shown=true },
		{ char='', name=(_t'#{bold}#Unavailable talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All talents you have that do not have enough resources, or satisfy other dependencies.", color=function() return colors.simple(colors.GREY) end, nodes=unavailables, shown=true },
		{ char='', name=(_t'#{bold}#Passive talents#{normal}#'):toTString(), status='', hotkey='', desc=_t"All your passive talents, they are always active.", color=function() return colors.simple(colors.WHITE) end, nodes=passives, shown=true },
		chars = chars,
	}
	self.list = list
end
