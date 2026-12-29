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
--
-- Modified 2026-12-18: bounded scroll text cache adapted from
-- Faster ToME4 v0.2.13 (Yutio888, GPL-3.0-or-later).

require "engine.class"
local Dialog = require "engine.ui.Dialog"
local Tab = require "engine.ui.Tab"
local Mouse = require "engine.Mouse"
local Slider = require "engine.ui.Slider"

module(..., package.seeall, class.inherit(Dialog))

local function getMobileChatLogDims()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea()) or nil
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or ((game and game.w) or 800)
	local sh = (safe and safe.h and safe.h > 0) and safe.h or ((game and game.h) or 600)
	local pad_x = math.min(math.max(16, math.floor(dp_fn(24))), math.floor(sw * 0.08))
	local pad_y = math.min(math.max(10, math.floor(dp_fn(14))), math.floor(sh * 0.06))
	local dw = math.max(1, math.floor(sw - pad_x * 2))
	local dh = math.max(1, math.floor(sh - pad_y * 2))
	return dw, dh, sw, sh
end

function _M:_buildMobileLayout()
	local Button = require "engine.ui.Button"
	local dp_fn = (util and util.dp) or function(v) return v end
	local is_zh = (util and util.isZhHans and util.isZhHans())
		or (type(config) == "table" and type(config.settings) == "table" and type(config.settings.locale) == "string" and config.settings.locale:sub(1, 2) == "zh")
	local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(24, math.floor(self.ih * 0.26)))
	self.b_close = Button.new{
		text = is_zh and "关闭" or (_t and _t"Close" or "Close"),
		height = btn_h,
		fct = function() game:unregisterDialog(self) end,
	}
	if (self.b_close.w or 0) > self.iw then
		self.b_close.force_w = math.max(2, self.iw - 16)
		if self.b_close.generate then self.b_close:generate() end
	end
	local close_gap = (self.ih < 240) and 2 or 8
	self._mobile_close_reserve = (self.b_close.h or btn_h) + close_gap

	-- Lay out tabs cleanly within self.iw, capping wrapped tab rows strictly above b_close
	local max_tabs_bottom = math.max(0, self.ih - self._mobile_close_reserve)
	local tab_gap_x = (self.iw < 420) and 2 or 4
	local tab_gap_y = (self.ih < 260) and 0 or 2
	local uis = {}
	local tx, ty, row_h = 0, 0, 0
	local placed_bottom = 0
	for i = 1, #self.tabs do
		local tab = self.tabs[i]
		local tw = (tab.ui and tab.ui.w) or 0
		local th = (tab.ui and tab.ui.h) or 20
		local next_x, next_y = tx, ty
		local wrapped = false
		if next_x > 0 and next_x + tw > self.iw then
			next_x = 0
			next_y = ty + row_h + tab_gap_y
			wrapped = true
		end
		if i > 1 and next_y + th > max_tabs_bottom then
			tab.hidden = true
			if tab.ui then tab.ui.hide = true end
		else
			tab.hidden = nil
			if tab.ui then tab.ui.hide = nil end
			if wrapped then
				ty = next_y
				row_h = 0
			end
			tab.left = next_x
			tab.top = ty
			uis[#uis + 1] = tab
			tx = next_x + tw + tab_gap_x
			if th > row_h then row_h = th end
			if ty + row_h > placed_bottom then placed_bottom = ty + row_h end
		end
	end
	local start_gap = (self.ih < 240) and 2 or 5
	self.start_y = math.min(max_tabs_bottom, placed_bottom + start_gap)
	uis[#uis + 1] = { right = 0, bottom = 0, ui = self.b_close }
	self:loadUI(uis)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_syncMobileScrollbar()
	local sb_h = math.max(0, (self.ih or self.h) - (self.start_y or 0) - (self._mobile_close_reserve or 0))
	local old_max = (self.scrollbar and self.scrollbar.max) or 0
	local old_pos = (self.scrollbar and self.scrollbar.pos) or 0
	if sb_h > 0 then
		self.scrollbar = Slider.new{size=sb_h, max=old_max, pos=old_pos}
		self.scrollbar.size = sb_h
	else
		self.scrollbar = Slider.new{size=1, max=old_max, pos=old_pos}
		self.scrollbar.h = 0
		self.scrollbar.size = 0
	end
end

function _M:_mobile_reflow()
	if not self.is_mobile then return false end
	local dw, dh, sw, sh = getMobileChatLogDims()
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
		local prev_scroll = self.scroll
		local was_at_bottom = (prev_scroll == nil) or (not self.scrollbar) or (prev_scroll >= (self.scrollbar.max or 0))
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout()
		self:setupUI(false, false)
		self:_syncMobileScrollbar()
		self.line_size = setmetatable({}, {__mode='k'})
		self._scroll_text_cache = nil
		local cur_tab = self.last_tab or "__log"
		local restore_scroll = nil
		if not was_at_bottom then
			restore_scroll = prev_scroll
		end
		if cur_tab == "__log" then
			self:loadLog(self.log:getLog(true), restore_scroll)
		else
			self:loadLog(self.chat:getLog(cur_tab, true), restore_scroll)
		end
		if self.scrollbar then
			self.scrollbar.pos = self.scroll or 0
		end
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

function _M:init(title, shadow, log, chat)
	local mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self.is_mobile = mobile
	if mobile then
		local dw, dh, sw, sh = getMobileChatLogDims()
		self._last_safe_w, self._last_safe_h = sw, sh
		Dialog.init(self, title, dw, dh)
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
		}
		self:resize(dw, dh, true, false)
	else
		local w = math.floor(game.w * 0.9)
		local h = math.floor(game.h * 0.9)
		Dialog.init(self, title, w, h)
	end
	if shadow then self.shadow = shadow end

	self.log, self.chat = log, chat

	self.event_fct = function(e) self:onTalkEvent(e) end
	chat:registerTalkEvents(self.event_fct)

	local tabs = {}

	local order = {}
	local list = {}
	for name, data in pairs(chat.channels) do list[#list+1] = name end
	table.sort(list, function(a,b) if a == "global" then return 1 elseif b == "global" then return nil else return a < b end end)

	tabs[#tabs+1] = {top=0, left=0, ui = Tab.new{title=_t"Game Log", fct=function() end, on_change=function() local i = #tabs self:switchTo(tabs[1]) end, default=true}, tab_channel="__log", timestamp=log:getLogLast()}
	for i, name in ipairs(list) do
		local oname = name
		local nb_users = 0
		for _, _ in pairs(chat.channels[name].users) do nb_users = nb_users + 1 end
		name = name:capitalize().." ("..nb_users..")"

		local ii = i
		tabs[#tabs+1] = {top=0, left=(#tabs==0) and 0 or tabs[#tabs].ui, ui = Tab.new{title=name, fct=function() end, on_change=function() local i = ii+1 self:switchTo(tabs[i]) end, default=false}, tab_channel=oname, timestamp=chat:getLogLast(oname)}
	end

	self.tabs = tabs
	self.start_y = tabs[1].ui.h + 5

	-- Batch 58 U4: Bind EXIT before setupUI so Dialog's mobile close button & Android Back key work immediately
	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}

	self._mobile_close_reserve = 0
	if mobile then
		self:_buildMobileLayout()
		self:setupUI(false, false)
	else
		local uis = {}
		for i = 1, #tabs do uis[i] = tabs[i] end
		self:loadUI(uis)
		self:setupUI()
	end

	if mobile then
		self:_syncMobileScrollbar()
	else
		local sb_h = math.max(40, (self.ih or self.h) - self.start_y - self._mobile_close_reserve)
		self.scrollbar = Slider.new{size=sb_h, max=0}
	end
	self.line_size = setmetatable({}, {__mode='k'})

	self:switchTo(self.last_tab or "__log")
	if mobile and self.scrollbar then
		self.scrollbar.pos = self.scroll or 0
	end
end

function _M:unload()
	self.chat:unregisterTalkEvents(self.event_fct)
end

function _M:onTalkEvent(e)
	if not e.channel then return end
	if e.channel ~= self.last_tab then return end
	self:switchTo(self.last_tab)
end

function _M:generate()
	Dialog.generate(self)

	-- Add UI controls
	local tabs = self.tabs
	self.key:addBinds{
		MOVE_UP = function() self:setScroll(self.scroll - 1) end,
		MOVE_DOWN = function() self:setScroll(self.scroll + 1) end,
		ACCEPT = "EXIT",
		EXIT = function() game:unregisterDialog(self) end,
	}
	self.key:addCommands{
		_TAB = function() local sel = 1 for i=1, #tabs do if tabs[i].ui.selected then sel = i break end end self:switchTo(tabs[util.boundWrap(sel+1, 1, #tabs)]) end,
		_HOME = function() self:setScroll(0) end,
		_END = function() self:setScroll(self.scrollbar.max) end,
		_PAGEUP = function() self:setScroll(self.scroll - self.max_display) end,
		_PAGEDOWN = function() self:setScroll(self.scroll + self.max_display) end,
	}

	for i, tab in ipairs(tabs) do
		local tab = tab
		tab.ui.key:addBind("USERCHAT_TALK", function()
			local type, name = profile.chat:getCurrentTarget()
			if type == "channel" and self.last_tab ~= "__log" then profile.chat:setCurrentTarget(true, self.last_tab) end
			profile.chat:talkBox()
		end)
	end
end

function _M:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	Dialog.mouseEvent(self, button, x, y, xrel, yrel, bx, by, event)

	if button == "wheelup" and event == "button" then self.key:triggerVirtual("MOVE_UP")
	elseif button == "wheeldown" and event == "button" then self.key:triggerVirtual("MOVE_DOWN")
	else
		if not self.dlist then return end
		if self.b_close and self._mobile_close_reserve and self._mobile_close_reserve > 0 then
			local log_bottom = (self.iy or 0) + (self.ih or 0) - self._mobile_close_reserve
			if by and by >= log_bottom then return end
		end
		local citem, gitem = nil, nil
		local line_h = self.font_h or 16
		for i = #self.dlist, 1, -1 do
			local item = self.dlist[i]
			if item.dh and by and by >= item.dh and by < item.dh + line_h then citem = self.dlist[i].src gitem = self.dlist[i].d break end
		end

		if event == "motion" then
			local tooltip = nil
			if citem and citem.extra_data and citem.extra_data.mode == "tooltip" then
				tooltip = citem.extra_data.tooltip
				tooltip = tooltip:toTString()
			end

			if gitem then
				local sub_es = {}
				for e, _ in pairs(gitem.dduids) do sub_es[#sub_es+1] = e end
				if sub_es and #sub_es > 0 then
					if not tooltip then tooltip = tstring{} end
					for i, e in ipairs(sub_es) do
						if e and type(e.tooltip) == "function" then
							local ok_tt, tt = pcall(e.tooltip, e)
							if ok_tt and tt ~= nil then
								tooltip:merge(tt)
								local ok_k, kind = false, nil
								if type(e.getEntityKind) == "function" then
									ok_k, kind = pcall(e.getEntityKind, e)
								end
								if ok_k and kind == "actor" then
									if util and util.isMobileUI and util.isMobileUI() then
										tooltip:add(true, _t"Tap to inspect.", true)
									else
										tooltip:add(true, _t"Right click to inspect.", true)
									end
								end
								if i < #sub_es then tooltip:add(true, "---", true)
								else tooltip:add(true) end
							end
						end
					end
				end
			end

			if tooltip then
				game:tooltipDisplayAtMap(game.w, game.h, tooltip)
			else
				game.tooltip_x, game.tooltip_y = nil, nil
			end
		elseif event == "button" then
			if citem and citem.url and button == "left" then
				util.browserOpenUrl(citem.url, {is_external=true})
			end

			local mobile = util and util.isMobileUI and util.isMobileUI()
			local function openActorSheetSafe(actor)
				if not (actor and type(actor.getName) == "function") then return end
				local ok_cs, CS = pcall(require, "mod.dialogs.CharacterSheet")
				if not (ok_cs and CS and type(CS.new) == "function") then return end
				local ok_new, sheet = pcall(CS.new, actor)
				if ok_new and sheet then
					game:registerDialog(sheet)
				else
					print("[ShowChatLog] Failed to open CharacterSheet:", tostring(sheet))
				end
			end
			if gitem and gitem.dduids and button == "left" and mobile then
				local function safeActorName(a)
					if a and type(a.getName) == "function" then
						local ok_n, n = pcall(a.getName, a)
						if ok_n and n ~= nil then return tostring(n) end
					end
					return tostring((a and a.name) or a)
				end
				local actors = {}
				local seen = {}
				for e, _ in pairs(gitem.dduids) do
					if e and not seen[e] and type(e.getEntityKind) == "function"
						and type(e.getName) == "function" then
						local ok_k, kind = pcall(e.getEntityKind, e)
						if ok_k and kind == "actor" then
							seen[e] = true
							actors[#actors + 1] = e
						end
					end
				end
				if #actors == 1 then
					openActorSheetSafe(actors[1])
				elseif #actors > 1 then
					table.sort(actors, function(a, b)
						return safeActorName(a) < safeActorName(b)
					end)
					local list = {}
					for i = 1, #actors do
						local a = actors[i]
						list[#list + 1] = { name = safeActorName(a), actor = a }
					end
					Dialog:listPopup(_t"Inspect Creature", _t"Select a creature to inspect:", list, 320, 260, function(sel)
						if sel and sel.actor then
							openActorSheetSafe(sel.actor)
						end
					end)
				end
			elseif gitem and gitem.dduids and button == "right" then
				local sub_es = {}
				for e, _ in pairs(gitem.dduids) do sub_es[#sub_es+1] = e end
				if sub_es and #sub_es > 0 then
					if not tooltip then tooltip = tstring{} end
					for i, e in ipairs(sub_es) do
						if e and type(e.getEntityKind) == "function" then
							local ok_k, kind = pcall(e.getEntityKind, e)
							if ok_k and kind == "actor" then
								openActorSheetSafe(e)
							end
						end
					end
				end
			end

			if citem and citem.login then
				local data = profile.chat:getUserInfo(citem.login)
				if data then
					local list = {
						{name=_t"Show infos", ui="show"},
						{name=_t"Whisper", ui="whisper"},
						{name=_t"Ignore", ui="ignore"},
						{name=_t"Open profile(in browser)", ui="profile"},
						{name=_t"Report for bad behavior", ui="report"}
					}
					if data.char_link then table.insert(list, 3, {name=_t"Open charsheet(in browser)", ui="charsheet"}) end
					Dialog:listPopup(("User: "):tformat(citem.login), _t"Action", list, 300, 200, function(sel)
						if not sel or not sel.ui then return end
						if sel.ui == "show" then
							local UserInfo = require "engine.dialogs.UserInfo"
							game:registerDialog(UserInfo.new(data))
						elseif sel.ui == "profile" then
							util.browserOpenUrl(data.profile, {is_external=true})
						elseif sel.ui == "charsheet" then
							util.browserOpenUrl(data.char_link, {is_external=true})
						elseif sel.ui == "whisper" then
							profile.chat:setCurrentTarget(false, citem.login)
							profile.chat:talkBox()
						elseif sel.ui == "ignore" then
							Dialog:yesnoPopup(_t"Ignore user", ("Really ignore all messages from: %s"):tformat(citem.login), function(ret) if ret then profile.chat:ignoreUser(citem.login) end end)
						elseif sel.ui == "report" then
							game:registerDialog(require('engine.dialogs.GetText').new(("Reason to report: %s"):tformat(citem.login), _t"Reason", 4, 500, function(text)
								profile.chat:reportUser(citem.login, text)
								game.log("#VIOLET#", "Report sent.")
							end))							
						end
					end)
				end
			end
		end
	end
end

-- This might seem a little wierd all in all...
-- What's happening is, we assume all incoming lines are the one (line), until otherwise proven.
-- When otherwise proven in setScroll, we readjust.
function _M:loadLog(log, oldscroll)
	self.lines = {}
	self.max = 0
	for i = #log, 1, -1 do
		if type(log[i]) == "string" then
			self.lines[#self.lines+1] = {str=log[i]}
		else
			self.lines[#self.lines+1] = log[i]
		end
		self.max = self.max + (self.line_size[self.lines[#self.lines].str] or 1)
	end

	if self.is_mobile then
		local log_avail = math.max(0, self.ih - (self.start_y or 0) - (self._mobile_close_reserve or 0))
		self.max_h = log_avail
		self.max_display = math.floor(log_avail / math.max(1, self.font_h))
	else
		self.max_h = math.max(self.font_h, self.ih - (self.start_y or 0) - (self._mobile_close_reserve or 0))
		self.max_display = math.max(1, math.floor(self.max_h / self.font_h))
	end

	self.scrollbar.max = math.max(0, self.max - self.max_display)
	self.scroll = nil
	if self.is_mobile and self.max_display <= 0 then
		self.scroll = self.scrollbar.max
		self.dlist = {}
		self.scrollbar.pos = self.scroll
		return
	end
	self:setScroll(oldscroll or self.scrollbar.max, not oldscroll)
	if self.is_mobile and self.scrollbar then
		self.scrollbar.pos = self.scroll or 0
	end
end

function _M:switchTo(ui)
	if type(ui) == "string" then for i, tab in ipairs(self.tabs) do if tab.tab_channel == ui then ui = tab end end end
	if type(ui) == "string" then ui = self.tabs[1] end

	for i, ui in ipairs(self.tabs) do ui.ui.selected = false end
	ui.ui.selected = true
	if ui.tab_channel == "__log" then
		self:loadLog(self.log:getLog(true))
	else
		local s = nil
		if _M.last_tab == ui.tab_channel and self.max and self.max_display and self.scroll < self.scrollbar.max then
			s = self.scroll
		end
		self:loadLog(self.chat:getLog(ui.tab_channel, true), s)
	end
	-- Set it on the class to persist between invocations
	_M.last_tab = ui.tab_channel
end

local SCROLL_TEXT_CACHE_LIMIT = 128

local function hasDynamicUID(str)
	return type(str) ~= "string" or str:find("#UID:", 1, true) ~= nil
end

function _M:setScroll(i, do_shifty_thing)
	local settings = config and config.settings
	local screen_zoom = settings and settings.screen_zoom
	local font_scale = settings and settings.font_scale
	local locale = settings and settings.locale
	local font_style = self.font and self.font.getStyle and self.font:getStyle()
	local display = core and core.display
	local blended = display and display.getTextBlended and display.getTextBlended()
	local break_all = display and display.getBreakTextAllCharacter and display.getBreakTextAllCharacter()
	local width = self.iw - 10
	local cache = self._scroll_text_cache
	if not cache or cache.font ~= self.font or cache.width ~= width
		or cache.screen_zoom ~= screen_zoom or cache.font_scale ~= font_scale
		or cache.locale ~= locale or cache.font_style ~= font_style
		or cache.blended ~= blended or cache.break_all ~= break_all then
		if cache then
			self.line_size = setmetatable({}, {__mode = "k"})
			self.max = #self.lines
			self.scrollbar.max = math.max(0, self.max - self.max_display)
			self.scroll = nil
		end
		cache = {
			font = self.font,
			width = width,
			screen_zoom = screen_zoom,
			font_scale = font_scale,
			locale = locale,
			font_style = font_style,
			blended = blended,
			break_all = break_all,
			entries = {},
			order = {},
			next_slot = 1,
		}
		self._scroll_text_cache = cache
	end
	local old = self.scroll
	self.scroll = util.bound(i, 0, self.scrollbar.max)

	if self.scroll == old then return end
	self.dlist = {}
	local cur = 0
	local shift = 0
	local mobile_bottom_pin = self.is_mobile and do_shifty_thing and true or false
	for i = 1, #self.lines do
		local str = self.lines[i].str
		local size = self.line_size[str] or 1
		if cur + size > self.scroll then
			local gen
			if hasDynamicUID(str) then
				gen = self.font:draw(str, width, 255, 255, 255, false, true)
			else
				gen = cache.entries[str]
				if not gen then
					gen = self.font:draw(str, width, 255, 255, 255, false, true)
					local has_dduids = false
					for _, tex in pairs(gen) do
						if type(tex) == "table" and type(tex._dduids) == "table" and next(tex._dduids) ~= nil then
							has_dduids = true
							break
						end
					end
					if not has_dduids then
						local slot = cache.next_slot
						if cache.order[slot] ~= nil then cache.entries[cache.order[slot]] = nil end
						cache.entries[str] = gen
						cache.order[slot] = str
						cache.next_slot = slot % SCROLL_TEXT_CACHE_LIMIT + 1
					end
				end
			end
			if size ~= #gen then
				self.line_size[str] = #gen
				shift = shift + #gen - size
				if do_shifty_thing and not mobile_bottom_pin then
					-- drop lines!
					local delta = #gen - size
					if delta > 0 then
						for i = 1, #self.dlist do self.dlist[i] = self.dlist[i + delta] end -- this fills the end with nils, too
					end
				end
				size = #gen
			end
			local stop
			for _, tex in pairs(gen) do
				if mobile_bottom_pin or cur >= self.scroll then
					local dtex = {t=tex._tex, w=tex.w, h=tex.h, tw = tex._tex_w, th = tex._tex_h, dduids = tex._dduids}
					self.dlist[#self.dlist+1] = {d=dtex, src=self.lines[i].src}
					if not mobile_bottom_pin then
						if (self._mobile_close_reserve and self._mobile_close_reserve > 0) then
							if #self.dlist >= self.max_display then stop=true break end
						else
							if #self.dlist > self.max_display then stop=true break end
						end
					end
				end
				cur = cur + 1
			end
			if stop then break end
		else
			cur = cur + size
		end
	end
	self.max = self.max + shift
	self.scrollbar.max = math.max(0, self.max - self.max_display)
	if mobile_bottom_pin then
		if self.max_display > 0 and #self.dlist > self.max_display then
			local trimmed = {}
			local start_idx = #self.dlist - self.max_display + 1
			for k = start_idx, #self.dlist do
				trimmed[#trimmed + 1] = self.dlist[k]
			end
			self.dlist = trimmed
		elseif self.max_display <= 0 then
			self.dlist = {}
		end
		self.scroll = self.scrollbar.max
	elseif do_shifty_thing then
		self.scroll = self.scroll + shift
	end
end

function _M:touchScroll(dy)
	if not dy or dy == 0 or not self.scrollbar then return end
	if (self.scrollbar.max or 0) <= 0 then return end
	local lh = math.max(12, self.font_h or 16)
	self._touch_scroll_acc = (self._touch_scroll_acc or 0) - dy
	local delta = 0
	if self._touch_scroll_acc >= lh then
		delta = math.floor(self._touch_scroll_acc / lh)
	elseif self._touch_scroll_acc <= -lh then
		delta = math.ceil(self._touch_scroll_acc / lh)
	end
	if delta ~= 0 then
		self._touch_scroll_acc = self._touch_scroll_acc - delta * lh
		self:setScroll((self.scroll or 0) + delta)
	end
end

function _M:findTouchTarget(bx, by)
	local hit = Dialog.findTouchTarget(self, bx, by)
	if hit and (hit.widget or hit.is_close) then return hit end
	local log_top = (self.iy or 0) + (self.start_y or 0)
	local log_bot = (self.iy or 0) + (self.ih or 0) - (self._mobile_close_reserve or 0)
	if by and by >= log_top and by <= log_bot then
		return {
			widget = self,
			owner = self,
			capture_key = self,
			touch_scroll = function(dy) return self:touchScroll(dy) end,
		}
	end
	return hit
end

function _M:innerDisplay(x, y, nb_keyframes, tx, ty)
	local h = y + self.iy + self.start_y
	local max_y = (self.is_mobile and self._mobile_close_reserve and self._mobile_close_reserve > 0)
		and (y + self.iy + self.ih - self._mobile_close_reserve) or nil
	for i = 1, #self.dlist do
		if max_y and h + self.font_h > max_y then break end
		local item = self.dlist[i].d
		if self.shadow then self:textureToScreen(item, x+2, h+2, 0, 0, 0, self.shadow, false) end
		self:textureToScreen(item, x, h, 1, 1, 1, 1, true)

		self.dlist[i].dh = h - y
--		print("<<",i,"::",h + ty)
		h = h + self.font_h
	end

	self.scrollbar.pos = self.scroll
	if not self.is_mobile or (self.scrollbar.h or 0) > 0 then
		self.scrollbar:display(x + self.iw - self.scrollbar.w, y + self.iy + self.start_y)
	end
end
