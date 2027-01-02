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
local KeyBind = require "engine.KeyBind"
local Base = require "engine.ui.Base"
local Particles = require "engine.Particles"

--- A generic UI Dialog
-- @classmod engine.ui.Dialog
module(..., package.seeall, class.inherit(Base))

local layoutMobileWaiter

local function startWaiter(d, wait, count, single_frame)
	d.done = function(self) game:unregisterDialog(self) end
	d.timeout = function(self, secs, cb) wait:setTimeout(secs, function() cb() local done = self.done self.done = function()end done(self) end) end
	d.manual = function(self, ...) wait:manual(...) end
	d.manualStep = function(self, ...) wait:manualStep(...) end

	game:registerDialog(d)

	-- Synchronous browser level changes force one redraw immediately
	-- after registration. Until that JS callback returns the browser
	-- cannot present intermediate frames. Avoid capturing the whole
	-- window and installing a Lua instruction hook for that one frame.
	if single_frame and core.browser and not core.wait.isWaiting() then
		d.__showup = false
	else
		core.wait.enable(count, wait:getWaitDisplay(d))
	end

	return d
end

--- Requests a simple waiter dialog
function _M:simpleWaiter(title, text, width, count, max, single_frame)
	width = width or 400

	local _, th = self.font:size(title)
	local d = new(title, 1, 1)
	d.no_outside_close = true
	local wait
	if util.isMobileUI() then
		wait = require("engine.ui.Waiter").new{size=width, known_max=max}
		layoutMobileWaiter(d, wait, text, nil)
	else
		local max_h = 9999
		local textzone = require("engine.ui.Textzone").new{width=width+10, auto_height=true, scrollbar=true, text=text}
		if textzone.h > max_h then textzone.h = max_h
		else textzone.scrollbar = nil
		end
		wait = require("engine.ui.Waiter").new{size=width, known_max=max}
		d:loadUI{
			{left = 3, top = 3, ui=textzone},
			{left = 3, bottom = 3, ui=wait},
		}
		d:setupUI(true, true)
	end

	return startWaiter(d, wait, count, single_frame)
end

--- Requests a simple waiter dialog
function _M:simpleWaiterTip(title, text, tip, width, count, max, single_frame)
	if not tip then return self:simpleWaiter(title, text, width, count, max, single_frame) end

	width = width or 400

	local _, th = self.font:size(title)
	local d = new(title, 1, 1)
	d.no_outside_close = true
	local wait = require("engine.ui.Waiter").new{size=width, known_max=max}
	if util.isMobileUI() then
		layoutMobileWaiter(d, wait, text, tip)
	else
		local textzone = require("engine.ui.Textzone").new{width=wait.w, auto_height=true, scrollbar=false, text=text}
		local tipzone = require("engine.ui.Textzone").new{width=wait.w, auto_height=true, scrollbar=false, text=tip}
		local split = require("engine.ui.Separator").new{dir="vertical", size=wait.w - 12}
		d:loadUI{
			{left = 3, top = 3, ui=textzone},
			{left = 3+6, top = 3+textzone.h, ui=split},
			{left = 3, top = 3+textzone.h+split.h, ui=tipzone},
			{left = 3, bottom = 3, ui=wait},
		}
		d:setupUI(true, true)
	end

	return startWaiter(d, wait, count, single_frame)
end

local function mobileTitleInset(d, title_h, title_y)
	if not d.title then return 5 end
	-- Some skins draw most of the title above the content frame.
	local inside = math.max(0, (title_y or (d.frame and d.frame.title_y) or 0) + (d.font_bold_h or title_h or 0))
	return 5 + (inside > 0 and inside + 2 or 0)
end

-- Web touch descriptions need room for the stat block and effect text.
-- Keep an outside tap target on phones and cap line length on tablets.
function _M.webDetailWidth(sw)
	return math.floor(math.min(sw - 32, math.max(util.dp(480), sw * 0.74), util.dp(740)))
end

local function getMobilePopupBounds(d, title_h)
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	local dp_fn = (util and util.dp) or function(v) return v end
	local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
	local pad_x, pad_y
	if d:canMobileTapOutsideClose() then
		pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
		pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
	else
		local pad = math.max(4, math.floor(dp_fn(4)))
		pad_x, pad_y = pad, pad
	end
	local max_w = math.max(120, math.floor(sw - pad_x * 2))
	local max_h = math.max(100, math.floor(sh - pad_y * 2))
	-- A full-height popup has only its outer padding above the frame.
	local title_y = math.max(d._mobileTitleY or 0, -pad_y)
	local base_iy = mobileTitleInset(d, title_h, title_y)
	local iy = math.max(base_iy, d:getMobileCloseTopInset())
	local max_iw = math.max(100, max_w - 10)
	local max_ih = math.max(80, max_h - iy - 5)
	local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(32, math.floor(max_ih * 0.30)))
	return max_iw, max_ih, btn_h, max_h
end

local function fitMobilePopupTitle(d)
	-- A long localized title must fit even at increased UI font scales.
	local update = d.updateTitle
	d.updateTitle = function(self, title)
		update(self, title)
		local tex = self.title_tex
		if tex and tex.w > self.iw then
			-- toScreenFull samples w/tw and h/th. Preserve both after pixel rounding.
			local h = math.max(1, math.floor(tex.h * self.iw / tex.w))
			tex.tw, tex.th = tex.tw * self.iw / tex.w, tex.th * h / tex.h
			tex.w, tex.h = self.iw, h
		end
	end
end

-- The wait thread redraws a captured frame. Fit complete strings before capture.
layoutMobileWaiter = function(d, wait, text, tip)
	local Textzone = require "engine.ui.Textzone"
	local middle_h = select(2, core.display.loadImage(wait.base_gfx.."/waiter/middle.png"):getSize())
	local bar_h = select(2, core.display.loadImage(wait.base_gfx.."/waiter/bar.png"):getSize())
	-- Waiter centers its caps on the middle strip and its percentage on the bar.
	local label_h = wait.known_max and math.max(wait.font_h, wait.font:height()) or 0
	local above = math.ceil(math.max(0, wait.h - middle_h, label_h - bar_h) / 2)
	local below = math.ceil(math.max(wait.h, middle_h, bar_h, (label_h + bar_h) / 2 + 2))
	fitMobilePopupTitle(d)
	local preferred = wait.w
	local last_w, last_h
	local function layout()
		local iw, ih, _, max_h = getMobilePopupBounds(d)
		if iw == last_w and ih == last_h then return false end
		last_w, last_h = iw, ih
		local title = type(d.title) == "function" and d.title() or d.title
		local w = math.min(iw - 6, math.max(preferred, d.font_bold:size(title) + 20,
			util.dp(tip and 640 or 360), d.font_h * (tip and 44 or 24)))
		wait.w, wait.size = w, w - 2 * wait.dx
		local room = ih - 10 - above - below
		local function fit(str, height)
			local zone = Textzone.new{width=w, auto_height=true, text=str}
			if zone.h <= height then return zone end
			local file, size = require("engine.FontPackage"):getFont("default")
			while size > 14 do
				size = math.max(14, math.floor(size * 0.88))
				zone = Textzone.new{width=w, auto_height=true, text=str, font={file, size}}
				if zone.h <= height then return zone end
			end
			return nil, zone
		end
		local body, overflow = fit(text, room)
		if not body then
			body = overflow
			-- Keep only complete visible lines for an oversized custom message.
			body.h = math.max(1, math.floor(room / body.font_h) * body.font_h)
			body.dest_area.h = body.h
		end
		local rows = {{left=3, top=3, ui=body}}
		local y = 3 + body.h
		if tip and room > body.h then
			local split = require("engine.ui.Separator").new{dir="vertical", size=w-12}
			local hint = fit(tip, room - body.h - split.h)
			-- Omit an unfit optional tip as a unit, including its formatting.
			if hint then
				rows[2] = {left=9, top=y, ui=split}
				rows[3] = {left=3, top=y+split.h, ui=hint}
				y = y + split.h + hint.h
			end
		end
		rows[#rows+1] = {left=3, top=y+4+above, ui=wait}
		d:resize(w+16, max_h-ih+y+7+above+below, true)
		d:loadUI(rows)
		d:setupUI(false, false)
		return true
	end
	d._mobileReflow = layout
	layout()
end

local function makeMobilePopupTextzone(text, tz_w, max_tz_h, whole_lines)
	local Textzone = require("engine.ui.Textzone")
	local tz = Textzone.new{width=tz_w, auto_height=true, scrollbar=false, text=text}
	if whole_lines and max_tz_h >= tz.font_h then
		max_tz_h = math.floor(max_tz_h / tz.font_h) * tz.font_h
	end
	if tz.h > max_tz_h then
		if tz.generate then
			tz.auto_height, tz.h, tz.scrollbar = false, max_tz_h, true
			if tz.dest_area then tz.dest_area.h = max_tz_h end
			tz:generate()
		else
			tz = Textzone.new{width=tz_w, height=max_tz_h, scrollbar=true, text=text}
		end
	end
	return tz
end

function _M:listPopup(title, text, list, w, h, fct, select_fct)
	local mobile = util and util.isMobileUI and util.isMobileUI()
	if not mobile then
		local d = new(title, 1, 1)
		local desc = require("engine.ui.Textzone").new{width=w, auto_height=true, text=text, scrollbar=true}
		local l = require("engine.ui.List").new{width=w, height=h-16 - desc.h, list=list, fct=function() d.key:triggerVirtual("ACCEPT") end, select=function(item) if select_fct then select_fct(item) end end}
		d:loadUI{
			{left = 3, top = 3, ui=desc},
			{left = 3, top = 3 + desc.h + 3, ui=require("engine.ui.Separator").new{dir="vertical", size=w - 12}},
			{left = 3, bottom = 3, ui=l},
		}
		d.key:addBind("EXIT", function() if fct then fct() end game:unregisterDialog(d) end)
		d.key:addBind("ACCEPT", function() if list[l.sel].fct then list[l.sel].fct(list[l.sel]) return end if fct then fct(list[l.sel]) end game:unregisterDialog(d) end)
		d:setFocus(l)
		d:setupUI(true, true)
		game:registerDialog(d)
		return d
	end

	list = list or {}
	local dp = (util and util.dp) or function(v) return v end
	local d = new(title, 1, 1)
	d._mobileScrim = true
	local l, busy, using_item
	local function finish(...)
		if busy then return end
		local stack = game.dialogs
		if stack and stack[#stack] ~= d then
			-- Some hosts track registration separately from an empty public stack.
			if #stack > 0 or not game.hasDialog or not game:hasDialog(d) then return end
		end
		local it = ...
		if it and it.fct then
			-- Block recursive ACCEPT but let the item dismiss itself via EXIT.
			using_item = true
			local ok, err = pcall(it.fct, it)
			using_item = false
			if not ok then error(err, 0) end
			return
		end
		busy = true
		local talents = package.loaded["engine.interface.ActorTalents"]
		if fct and talents and talents.talentDialogGet and talents:talentDialogGet() == d then
			-- Unload resumes the waiting talent synchronously. Even a callback
			-- that closes its own popup must finish publishing to this wait first.
			local unload, closed = d.unload, false
			d.unload = function() closed = true end
			local ok, err = pcall(fct, ...)
			d.unload = unload
			if closed then d:unload() else game:unregisterDialog(d) end
			if not ok then error(err, 0) end
		else
			game:unregisterDialog(d)
			if fct then fct(...) end
		end
	end
	d.key:addBind("EXIT", function() finish() end)
	d.key:addBind("ACCEPT", function()
		if using_item then return end
		local it = l.sel and list[l.sel] or nil
		if it then finish(it) end
	end)
	local cancel = require("engine.ui.Button").new{text=_t"Cancel", height=math.max(44, dp(44)), fct=function() d.key:triggerVirtual("EXIT") end}
	local natural = cancel.w
	local prev_w, prev_h
	local function layout()
		local iw, ih = getMobilePopupBounds(d)
		if iw == prev_w and ih == prev_h then return false end
		prev_w, prev_h = iw, ih
		local selected = l and l.sel
		local focus_cancel = l and d:getFocus() == cancel
		local mw = math.min(iw - 6, math.max(w or 300, math.floor(dp(360))))
		cancel.force_w = math.min(mw, math.max(natural, math.floor(dp(88)))) - 16
		cancel:generate()
		local room = ih - cancel.h - 14
		local top, uis = 3, {}
		if text and tostring(text) ~= "" then
			d.c_desc = makeMobilePopupTextzone(text, mw, math.max(1, math.floor(room * 0.38)))
			uis[1] = {left=3, top=top, ui=d.c_desc}
			top = top + d.c_desc.h + 6
		end
		l = require("engine.ui.VariableList").new{
			width=mw, max_height=math.max(1, room - top + 3), min_items_shown=0,
			list=list, button_style=true, min_item_h=math.max(44, math.floor(dp(44))),
			item_pad_y=math.max(8, math.floor(dp(8))), item_pad_x=math.max(10, math.floor(dp(10))),
			item_gap=math.max(6, math.floor(dp(6))),
			fct=function() d.key:triggerVirtual("ACCEPT") end,
		}
		if selected and list[selected] then l.sel = selected l:onSelect() end
		l.select = function(item) if type(select_fct) == "function" then select_fct(item) end end
		d.c_list = l
		uis[#uis+1] = {left=3, top=top, ui=l}
		d:loadUI(uis)
		d:loadUI{no_reset=true, {hcenter=0, bottom=3, ui=cancel}}
		d:setFocus(focus_cancel and cancel or l)
		d:setupUI(true, true)
		return true
	end
	d._mobileReflow = layout
	layout()
	game:registerDialog(d)
	return d
end

-- Keep the same controls (and their callbacks) while rewrapping the message.
local function loadMobileMessage(d, text, width, first, second, force_height, explicit_choice)
	local natural = math.max(first and first.w or 0, second and second.w or 0)
	local prev_w, prev_h
	local function layout(self)
		local iw, ih = getMobilePopupBounds(self)
		if iw == prev_w and ih == prev_h then return false end
		local focus = prev_w and self:getFocus()
		prev_w, prev_h = iw, ih
		local dp = util.dp or function(v) return v end
		local gap = math.max(16, math.floor(dp(20)))
		local available = iw - 6
		local min_w = math.floor(dp(88))
		local bh = math.max(44, math.floor(dp(44)))
		local vertical_gap = 8
		local preferred_w = math.max(natural, min_w)
		local stack = second and 2 * preferred_w + gap > available
			and ih >= 2 * math.max(bh, first.h, second.h) + vertical_gap + 10 + (self.font_h or 16)
		local bw = math.min(preferred_w, second and not stack and math.floor((available-gap)/2) or available)
		for _, b in ipairs{first, second} do
			b.force_w, b.force_h = bw - 16, bh
			if b.generate then b:generate() end
		end
		-- Button regeneration restores ACCEPT on every reflow.
		if explicit_choice then second.key:removeBind("ACCEPT") end
		local row_w = second and not stack and 2 * bw + gap or first and bw or 0
		local height = ih - (first and math.max(first.h, second and second.h or 0) + 14 or 6)
		if stack then height = ih - first.h - second.h - vertical_gap - 10 end
		if force_height then height = math.min(height, math.floor(force_height * game.h)) end
		local tz = makeMobilePopupTextzone(text, math.min(available, math.max(width, row_w)), math.max(1, height), explicit_choice)
		local uis = {{left=3, top=3, ui=tz}}
		if stack then
			uis[2] = {hcenter=0, bottom=3 + second.h + vertical_gap, ui=first}
			uis[3] = {hcenter=0, bottom=3, ui=second}
		elseif second then
			uis[2] = {left=3, bottom=3, ui=first}
			uis[3] = {right=3, bottom=3, ui=second, ignore_size=true}
		elseif first then
			uis[2] = {hcenter=0, bottom=3, ui=first}
		end
		self:loadUI(uis)
		if focus and focus ~= first and focus ~= second and tz.can_focus then
			self:setFocus(tz)
		elseif first then
			self:setFocus(focus == second and second or first)
		end
		return true
	end
	layout(d)
	d._mobileScrim = true
	d._mobileReflow = function(self)
		if not layout(self) then return false end
		self:setupUI(true, true)
		return true
	end
end

--- Requests a simple, press any key, dialog
function _M:simplePopup(title, text, fct, no_leave, any_leave)
	local _, w = tostring(text):toTString():splitLines(game.w * 0.7, self.font)
	local d = new(title, 1, 1)
	local mobile = util.isMobileUI()
	if mobile then
		if not no_leave then
			d.key:addBind("EXIT", function() game:unregisterDialog(d) if fct then fct() end end)
			if any_leave then d.key:addCommand("__DEFAULT", function() game:unregisterDialog(d) if fct then fct() end end) end
		end
		local max_iw, max_ih, btn_h = getMobilePopupBounds(d)
		local close
		if not no_leave then
			close = require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=function() d.key:triggerVirtual("EXIT") end}
		end
		loadMobileMessage(d, text, w + 10, close)
	else
		d:loadUI{{left = 3, top = 3, ui=require("engine.ui.Textzone").new{width=w+10, auto_height=true, text=text}}}
		if not no_leave then
			d.key:addBind("EXIT", function() game:unregisterDialog(d) if fct then fct() end end)
			if any_leave then d.key:addCommand("__DEFAULT", function() game:unregisterDialog(d) if fct then fct() end end) end
			local close = require("engine.ui.Button").new{text=_t"Close", fct=function() d.key:triggerVirtual("EXIT") end}
			d:loadUI{no_reset=true, {hcenter = 0, bottom = 3, ui=close}}
			d:setFocus(close)
		end
	end
	d:setupUI(true, true)
	game:registerDialog(d)
	return d
end

--- Requests a simple, press any key, dialog
function _M:simpleLongPopup(title, text, w, fct, no_leave, force_height)
	local _, th = self.font:size(title)
	local d = new(title, 1, 1)
	local max_h = force_height and force_height * game.h or 9999
	local tz_w = w + 10
	local mobile = util.isMobileUI()
	local close_btn
	local btn_h = nil
	local max_iw, max_ih
	if not no_leave then
		d.key:addBind("EXIT", function() game:unregisterDialog(d) if fct then fct() end end)
	end
	if mobile then
		max_iw, max_ih, btn_h = getMobilePopupBounds(d, th)
	end
	if not no_leave then
		close_btn = require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=function() d.key:triggerVirtual("EXIT") end}
	end
	if mobile then
		loadMobileMessage(d, text, tz_w, close_btn, nil, force_height)
		d:setupUI(true, true)
		game:registerDialog(d)
		return d
	end
	local textzone = require("engine.ui.Textzone").new{width=tz_w, auto_height=true, scrollbar=true, text=text}
	if textzone.h > max_h then
		textzone.h = max_h
	else
		textzone.scrollbar = nil
	end
	d:loadUI{{left = 3, top = 3, ui=textzone}}
	if close_btn then
		d:loadUI{no_reset=true, {hcenter = 0, bottom = 3, ui=close_btn}}
		d:setFocus(close_btn)
	end
	d:setupUI(true, true)
	game:registerDialog(d)
	return d
end

--- Requests a simple yes-no dialog
function _M:yesnoPopup(title, text, fct, yes_text, no_text, no_leave, escape, preexit_fct, explicit_choice)
	local w, h = self.font:size(text)
	local d = new(title, 1, 1)
	d.no_outside_close = true
	local mobile = util.isMobileUI()

	if mobile and explicit_choice then
		fitMobilePopupTitle(d)
		local Button = require "engine.ui.Button"
		local closed = false
		local function finish(result)
			if closed or game.dialogs[#game.dialogs] ~= d then return end
			closed = true
			game:unregisterDialog(d)
			fct(result)
		end
		local function cancel() finish(false) end
		d.key:addBind("EXIT", cancel)
		local back = Button.new{text=no_text, fct=cancel}
		local choose = Button.new{text=yes_text, fct=function() finish(true) end}
		-- Only keyboard navigation can arm Enter. Pointer clicks still go
		-- directly to the button, without moving focus on hover.
		local keyboard_choice = false
		local setFocus, moveFocus = d.setFocus, d.moveFocus
		function d:setFocus(id, how)
			if how == "mouse" then
				if id == choose or self.uis[id] == self.ui_by_ui[choose] then return end
				keyboard_choice = false
			end
			setFocus(self, id, how)
		end
		function d:moveFocus(step)
			moveFocus(self, step)
			keyboard_choice = self:getFocus() == choose
		end
		d.key:addBind("ACCEPT", function() finish(keyboard_choice and d:getFocus() == choose) end)
		loadMobileMessage(d, text, math.min(w + 20, util.dp(640)), back, choose, nil, true)
		d:setupUI(true, true)
		game:registerDialog(d)
		return d
	end

--	d.key:addBind("EXIT", function() game:unregisterDialog(d) fct(false) end)
	if not no_leave then d.key:addBind("EXIT", function() if preexit_fct then preexit_fct(escape) end game:unregisterDialog(d) fct(escape) end) end
	local max_iw, max_ih, btn_h
	if mobile then max_iw, max_ih, btn_h = getMobilePopupBounds(d) end
	local ok = require("engine.ui.Button").new{text=yes_text or _t"Yes", height=btn_h, fct=function() if preexit_fct then preexit_fct(true) end game:unregisterDialog(d) fct(true) end}
	local cancel = require("engine.ui.Button").new{text=no_text or _t"No", height=btn_h, fct=function() if preexit_fct then preexit_fct(false) end game:unregisterDialog(d) fct(false) end}
	if mobile then
		d._mobileYesButton = ok
		loadMobileMessage(d, text, w + 20, ok, cancel)
	else
		d:loadUI{
			{left = 3, top = 3, ui=require("engine.ui.Textzone").new{width=w+20, height=h+5, text=text}},
			{left = 3, bottom = 3, ui=ok},
			{right = 3, bottom = 3, ui=cancel},
		}
	end
	d:setFocus(ok)
	d:setupUI(true, true)

	game:registerDialog(d)
	return d
end

--- Requests a long yes-no dialog
function _M:yesnoLongPopup(title, text, w, fct, yes_text, no_text, no_leave, escape, preexit_fct)
	local d
	local mobile = util.isMobileUI()
	if mobile then
		d = new(title, 1, 1)
		d.no_outside_close = true
		if not no_leave then d.key:addBind("EXIT", function() if preexit_fct then preexit_fct(escape) end game:unregisterDialog(d) fct(escape) end) end
		local max_iw, max_ih, btn_h = getMobilePopupBounds(d)
		local ok = require("engine.ui.Button").new{text=yes_text or _t"Yes", height=btn_h, fct=function() if preexit_fct then preexit_fct(true) end game:unregisterDialog(d) fct(true) end}
		local cancel = require("engine.ui.Button").new{text=no_text or _t"No", height=btn_h, fct=function() if preexit_fct then preexit_fct(false) end game:unregisterDialog(d) fct(false) end}
		loadMobileMessage(d, text, (w or 200) + 20, ok, cancel)
		d:setFocus(ok)
		d:setupUI(true, true)
		game:registerDialog(d)
		return d
	end
	local ok = require("engine.ui.Button").new{text=yes_text or _t"Yes", fct=function() if preexit_fct then preexit_fct(true) end game:unregisterDialog(d) fct(true) end}
	local cancel = require("engine.ui.Button").new{text=no_text or _t"No", fct=function() if preexit_fct then preexit_fct(false) end game:unregisterDialog(d) fct(false) end}

	w = math.max(w + 20, ok.w + cancel.w + 10)

	d = new(title, w + 6, 1)
	d.no_outside_close = true

--	d.key:addBind("EXIT", function() game:unregisterDialog(d) fct(false) end)
	if not no_leave then d.key:addBind("EXIT", function() if preexit_fct then preexit_fct(escape) end game:unregisterDialog(d) fct(escape) end) end
	d:loadUI{
		{left = 3, top = 3, ui=require("engine.ui.Textzone").new{width=w, auto_height = true, text=text}},
		{left = 3, bottom = 3, ui=ok},
		{right = 3, bottom = 3, ui=cancel},
	}
	d:setFocus(ok)
	d:setupUI(false, true)

	game:registerDialog(d)
	return d
end

local function loadMobileChoicePopup(d, text, w, max_iw, max_ih, ok, no, cancel)
	d._mobileScrim = true
	local natural_w = math.max(ok.w, no.w, cancel.w)
	local function layout()
		local dp = util.dp or function(v) return v end
		local available = max_iw - 6
		local gap = math.min(math.max(16, math.floor(dp(20))), math.floor(available / 8))
		local target = math.max(84, math.floor(dp(88)), natural_w)
		local width = math.min(target, math.floor((available - 2 * gap) / 3))
		for _, button in ipairs{ok, no, cancel} do
			-- Button adds ten pixels of frame and six of padding to force_w.
			button.force_w = width - 16
			button.force_h = math.max(44, math.floor(dp(44)))
			button:generate()
		end
		local tz_w = math.min(available, math.max(w + 24, 3 * width + 2 * gap + 16))
		local tz = makeMobilePopupTextzone(text, tz_w, math.max(1, max_ih - math.max(ok.h, no.h, cancel.h) - 14))
		d:loadUI{
			{left = 3, top = 3, ui=tz},
			{left = 3, bottom = 3, ui=ok},
			{hcenter = 0, bottom = 3, ui=no},
			{right = 3, bottom = 3, ui=cancel, ignore_size=true},
		}
	end
	layout()
	-- Rebuild from the original message and label widths in either direction.
	d._mobileReflow = function(self)
		local iw, ih = getMobilePopupBounds(self)
		if iw == max_iw and ih == max_ih then return false end
		max_iw, max_ih = iw, ih
		local focus = self:getFocus()
		layout()
		self:setFocus((focus == no or focus == cancel) and focus or ok)
		self:setupUI(true, true)
		return true
	end
end

--- Requests a simple yes-no dialog
function _M:yesnocancelPopup(title, text, fct, yes_text, no_text, cancel_text, no_leave, escape, preexit_fct)
	local w, h = self.font:size(text)
	local d = new(title, 1, 1)
	d.no_outside_close = true
	local mobile = util.isMobileUI()

--	d.key:addBind("EXIT", function() game:unregisterDialog(d) fct(false) end)
	if not no_leave then d.key:addBind("EXIT", function() if preexit_fct then preexit_fct(false, not escape) end game:unregisterDialog(d) fct(false, not escape) end) end
	local max_iw, max_ih, btn_h
	if mobile then max_iw, max_ih, btn_h = getMobilePopupBounds(d) end
	local ok = require("engine.ui.Button").new{text=yes_text or _t"Yes", height=btn_h, fct=function() if preexit_fct then preexit_fct(true, false) end game:unregisterDialog(d) fct(true, false) end}
	local no = require("engine.ui.Button").new{text=no_text or _t"No", height=btn_h, fct=function() if preexit_fct then preexit_fct(false, false) end game:unregisterDialog(d) fct(false, false) end}
	local cancel = require("engine.ui.Button").new{text=cancel_text or _t"Cancel", height=btn_h, fct=function() if preexit_fct then preexit_fct(false, true) end game:unregisterDialog(d) fct(false, true) end}
	if mobile then
		loadMobileChoicePopup(d, text, w, max_iw, max_ih, ok, no, cancel)
	else
		d:loadUI{
			{left = 3, top = 3, ui=require("engine.ui.Textzone").new{width=w+20, height=h + 5, text=text}},
			{left = 3, bottom = 3, ui=ok},
			{left = 3 + ok.w, bottom = 3, ui=no},
			{right = 3, bottom = 3, ui=cancel},
		}
	end
	d:setFocus(ok)
	d:setupUI(true, true)

	game:registerDialog(d)
	return d
end

--- Requests a simple yes-no dialog
function _M:yesnocancelLongPopup(title, text, w, fct, yes_text, no_text, cancel_text, no_leave, escape, preexit_fct)
	local d = new(title, 1, 1)
	d.no_outside_close = true
	local mobile = util.isMobileUI()

--	d.key:addBind("EXIT", function() game:unregisterDialog(d) fct(false) end)
	if not no_leave then d.key:addBind("EXIT", function() game:unregisterDialog(d) if preexit_fct then preexit_fct(false, not escape) end game:unregisterDialog(d) fct(false, not escape) end) end
	local max_iw, max_ih, btn_h
	if mobile then max_iw, max_ih, btn_h = getMobilePopupBounds(d) end
	local ok = require("engine.ui.Button").new{text=yes_text or _t"Yes", height=btn_h, fct=function() if preexit_fct then preexit_fct(true, false) end game:unregisterDialog(d) fct(true, false) end}
	local no = require("engine.ui.Button").new{text=no_text or _t"No", height=btn_h, fct=function() if preexit_fct then preexit_fct(false, false) end game:unregisterDialog(d) fct(false, false) end}
	local cancel = require("engine.ui.Button").new{text=cancel_text or _t"Cancel", height=btn_h, fct=function() if preexit_fct then preexit_fct(false, true) end game:unregisterDialog(d) fct(false, true) end}
	if mobile then
		loadMobileChoicePopup(d, text, w or 200, max_iw, max_ih, ok, no, cancel)
	else
		d:loadUI{
			{left = 3, top = 3, ui=require("engine.ui.Textzone").new{width=w+20, auto_height=true, text=text}},
			{left = 3, bottom = 3, ui=ok},
			{left = 3 + ok.w, bottom = 3, ui=no},
			{right = 3, bottom = 3, ui=cancel},
		}
	end
	d:setFocus(ok)
	d:setupUI(true, true)

	game:registerDialog(d)
	return d
end

--- Requests a multiple-choice dialog, with a button for each choice
-- @param title = text at top of dialog box
-- @param text = message to display inside the box
-- @param button_list = ordered table of button choices {choice1=, choice2=, ....}
-- 		each choice: {name=<button text>, fct=<optional function(choice) to run on selection>, more vars...}
-- @param choice_fct = function(choice) to handle the button pressed (if choice.fct is not defined)
-- @param w, h = width and height of the dialog (in pixels, optional: dialog sized to its elements by default)
-- @param no_leave set true to force a selection
-- @param escape = the default choice (number) to select if escape is pressed
-- @param default = the default choice (number) to select (highlight) when the dialog opens, default 1
function _M:multiButtonPopup(title, text, button_list, w, h, choice_fct, no_leave, escape, default)
	escape = escape or 1
	default = default or 1
	local mobile = util.isMobileUI()
	local d = new(title, w or 1, h or 1)
	if not no_leave then d.key:addBind("EXIT", function() game:unregisterDialog(d)
			if choice_fct then choice_fct(button_list[escape]) end
		end)
	end
	-- compute display limits
	local max_w, max_h = w or game.w*.75, h or game.h*.75
	local btn_h = nil
	if mobile then
		local max_iw, max_ih, mb_h = getMobilePopupBounds(d)
		max_w = math.min(max_w, max_iw)
		max_h = math.min(max_h, max_ih)
		btn_h = mb_h
	end

	-- use tex params to place text
	local text_w, text_h = self.font:size(text)
	local tex, text_lines, text_width = self.font:draw(text, (mobile and math.max(80, max_w - 12)) or ((w or max_w)*.9), 255, 255, 255, false, true)
	local text_height = text_lines*text_h+5
	local button_spacing = mobile and 6 or 10

--print(("[multiButtonPopup] initialized: (w:%s,h:%s), (maxw:%s,maxh:%s) "):format(w, h, max_w, max_h))

	local num_buttons = math.min(#button_list, 50)
	local buttons, buttons_width, button_height = {}, 0, 0

	-- build list of buttons
	local function makeButtons(req_btn_h)
		local out, total_w, max_bh = {}, 0, 0
		for i = 1, num_buttons do
			local b = require("engine.ui.Button").new{text=button_list[i].name, height=req_btn_h,
				fct=function()
					print("[multiButtonPopup] button pressed:", i, button_list[i].name) table.print(button_list[i])
					game:unregisterDialog(d)
					if button_list[i].fct then button_list[i].fct(button_list[i])
					elseif choice_fct then choice_fct(button_list[i])
					end
				end}
			if mobile and b.w > max_w - 12 then
				b.force_w = math.max(16, max_w - 28)
				if b.generate then b:generate() end
			end
			out[i] = b
			total_w = total_w + b.w
			max_bh = math.max(max_bh, b.h)
		end
		return out, total_w, max_bh
	end
	local function packButtonRows(btns, total_w)
		local rows_threshold = (total_w + (num_buttons - 1)*button_spacing)*1.1/math.max(1, math.ceil((total_w + (num_buttons - 1)*button_spacing)/math.max(1, max_w)))
		local out_rows = {{buttons_width=0}}
		local left, nr = 5, 1
		local max_bw = 0
		for i = 1, num_buttons do
			left = left + btns[i].w + button_spacing
			if #out_rows[nr] > 0 and (left >= max_w or left > rows_threshold) then
				out_rows[nr].left = left
				left = 5 + btns[i].w + button_spacing
				table.insert(out_rows, {buttons_width=0})
				nr = #out_rows
			end
			table.insert(out_rows[nr], btns[i])
			out_rows[nr].buttons_width = out_rows[nr].buttons_width + btns[i].w
			max_bw = math.max(max_bw, out_rows[nr].buttons_width + button_spacing * (#out_rows[nr] - 1))
		end
		return out_rows, nr, max_bw
	end

	local use_scroll_list = mobile and (#button_list > 50) or false
	local rows, nrow, max_buttons_width
	if not use_scroll_list then
		buttons, buttons_width, button_height = makeButtons(btn_h)
		rows, nrow, max_buttons_width = packButtonRows(buttons, buttons_width)
	end

	-- On mobile, never silently drop buttons when rows overflow max_h or exceed 50 items:
	-- first compact button height; if still too tall, switch to a scrollable button-styled VariableList.
	if mobile and not use_scroll_list then
		local min_tz_h = 32
		if nrow * (button_height + 4) + min_tz_h + 14 > max_h then
			local compact_bh = math.max(28, math.floor((max_h - min_tz_h - 14) / math.max(1, nrow)) - 4)
			if compact_bh < (btn_h or 44) then
				buttons, buttons_width, button_height = makeButtons(compact_bh)
				rows, nrow, max_buttons_width = packButtonRows(buttons, buttons_width)
			end
		end
		if nrow * (button_height + 4) + min_tz_h + 14 > max_h then
			use_scroll_list = true
		end
	end

	-- if needed, compute the actual dialog size
	local width = (mobile and math.min(max_w, math.max(text_width + 12, (max_buttons_width or 0) + 12))) or (w or math.min(max_w, math.max(text_width + 20, max_buttons_width + 20)))
	if mobile and use_scroll_list then
		width = math.max(100, math.min(max_w, math.max(text_width + 12, max_w - 6)))
		local tz_w = math.max(80, width - 6)
		local max_tz_h = math.max(28, math.floor(max_h * 0.34))
		local tz_ui = makeMobilePopupTextzone(text, tz_w, max_tz_h)
		local list_h = math.max(44, max_h - tz_ui.h - 12)
		local vitems = {}
		for i = 1, #button_list do
			local choice = button_list[i]
			vitems[i] = {
				name = choice.name,
				choice = choice,
				fct = function()
					game:unregisterDialog(d)
					if choice.fct then choice.fct(choice)
					elseif choice_fct then choice_fct(choice)
					end
				end,
			}
		end
		local VariableList = require("engine.ui.VariableList")
		local dp_fn = (util and util.dp) or function(v) return v end
		local item_h = math.min(math.max(36, math.floor(dp_fn(40))), math.max(28, math.floor(list_h * 0.45)))
		local vlist = VariableList.new{
			width = tz_w,
			max_height = list_h,
			min_items_shown = 0,
			list = vitems,
			button_style = true,
			min_item_h = item_h,
			item_pad_y = 6,
			item_pad_x = 8,
			item_gap = 4,
			fct = function(it) if it and it.fct then it.fct() end end,
		}
		if default and default >= 1 and default <= #vitems then vlist.sel = default end
		d.c_choices_list = vlist
		d:loadUI{
			{left = 3, top = 3, ui = tz_ui},
			{left = 3, top = tz_ui.h + 7, ui = vlist},
		}
		d:setFocus(vlist)
		d:setupUI(true, true)
		game:registerDialog(d)
		return d
	end
	local tz_ui
	if mobile then
		local btn_rows_h = nrow * (button_height + 4)
		local max_tz_h = math.max(28, max_h - btn_rows_h - 14)
		local tz_w = math.min(math.max(80, width - 6), math.max(80, max_w - 6))
		tz_ui = makeMobilePopupTextzone(text, tz_w, max_tz_h)
		text_width = tz_ui.w
		text_height = tz_ui.h
	else
		tz_ui = require("engine.ui.Textzone").new{width=text_width, height=text_height, text=text, can_focus=false}
	end
	local height = (mobile and math.min(max_h, text_height + 10 + nrow*(button_height + 4))) or (h or math.min(max_h, text_height + 10 + nrow*button_height))
	local uis = {
		{left = math.max(3, math.floor((width - text_width)/2)), top = 3, ui=tz_ui}
	}
	-- actually place the buttons in the dialog
	if mobile then
		local top = text_height + 8
		for i, row in ipairs(rows) do
			local left = math.max(3, math.floor((width - row.buttons_width - (#row - 1)*button_spacing)/2))
			for j, button in ipairs(row) do
				uis[#uis+1] = {left=left, top=top, ui=button}
				left = left + button.w + button_spacing
			end
			top = top + button_height + 4
		end
	else
		local top = math.max(text_height, text_height + (height - text_height - nrow*button_height - 5)/2)
		for i, row in ipairs(rows) do
			local left = (width - row.buttons_width - (#row - 1)*button_spacing)/2
			top = top + button_height
			if top > max_h - button_height - d.iy then break end -- cut off buttons that trail out of bounds
			for j, button in ipairs(row) do
				uis[#uis+1] = {left=left, top=top, ui=button}
				left = left + button.w + button_spacing
			end
		end
	end
	d:loadUI(uis)
	-- set default focus if possible
	if uis[default + 1] then d:setFocus(uis[default + 1])
	elseif uis[escape + 1] then d:setFocus(uis[escape + 1])
	end
	d:setupUI(mobile or not w, mobile or not h)
	game:registerDialog(d)
	return d
end

function _M:webPopup(url)
	local d = new(url, game.w * 0.9, game.h * 0.9)
	local w = require("engine.ui.WebView").new{width=d.iw, height=d.ih, url=url, allow_downloads={addons=true, modules=true}}
	if w.unusable then return nil end
	local b = require("engine.ui.ButtonImage").new{no_decoration=true, alpha_unfocus=0.5, file="copy-icon.png", fct=function()
		if w.cur_url then
			local url = w.cur_url:gsub("%?_te4.*", ""):gsub("%&_te4.*", "")
			core.key.setClipboard(url)
			print("[WEBVIEW] url copy", url)
			self:simplePopup(_t"Copy URL", _t"URL copied to your clipboard.")
		end
	end}
	w.on_title = function(title) d:updateTitle(title) end
	d:loadUI{
		{left=0, top=-b.h / 2, ui=b},
		{left=0, top=0, ui=w},
	}
	d:setupUI()
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	game:registerDialog(d)
	return d
end

function _M:forceNextDialogUI(ui)
	_M.force_ui_inside = ui
	_M.force_ui_inside_once = true
end

title_shadow = true

local function mobileDialogBounds(self, tap_outside)
	if tap_outside == nil then tap_outside = self:canMobileTapOutsideClose() end
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or (util.getSafeArea and util.getSafeArea())
	if not safe then
		local w, h = core.display.size()
		safe = {x=0, y=0, w=w, h=h}
	end
	local dp_fn = (util and util.dp) or function(v) return v end
	local pad_x, pad_y
	if tap_outside then
		pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor((safe.w or 0) * 0.08))
		pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor((safe.h or 0) * 0.06))
	else
		local pad = math.max(4, math.floor(dp_fn(4)))
		pad_x, pad_y = pad, pad
	end
	local sx = math.floor(safe.x + pad_x)
	local sy = math.floor(safe.y + pad_y)
	local sw = math.max(1, math.floor(safe.w - pad_x * 2))
	local sh = math.max(1, math.floor(safe.h - pad_y * 2))
	return sx, sy, sw, sh, safe
end

local function mobileFrameY(self, sy, sh, h)
	if self.force_y then return math.floor(util.bound(self.force_y, sy, math.max(sy, sy + sh - h))) end
	return math.floor(sy + (sh - h) / 2)
end

-- Budget the final frame before a late EXIT binding enables outside dismissal.
-- Omit a dimension to request the full available extent on that axis.
function _M:getMobileOutsideCloseSize(w, h)
	local _, sy, sw, sh, safe = mobileDialogBounds(self, true)
	w, h = math.floor(math.min(w or sw, sw)), math.floor(math.min(h or sh, sh))
	local title_y = math.max(self._mobileTitleY or self.frame.title_y or 0, safe.y - mobileFrameY(self, sy, sh, h))
	local iy = math.max(mobileTitleInset(self, nil, title_y), self:getMobileCloseTopInset())
	return w, h, math.max(1, w - 10), math.max(1, h - iy - 5)
end

-- These dialogs size their children from iw and ih immediately after init.
local function resolveMobileCompactDialogSize(self, w, h)
	local parent_class = "mod.dialogs.FontSacrifice"
	local width_ratio, height_ratio
	-- The parent binds EXIT after setupUI, just before registration reclamps the frame.
	local is_parent = self.__CLASSNAME == parent_class
	if is_parent then
		width_ratio, height_ratio = 0.92, 0.90
	else
		-- Exclude auto-sized messages and confirmations, which start at 1 x 1.
		if self.__CLASSNAME ~= "engine.ui.Dialog" or self.force_x ~= nil or self.force_y ~= nil
			or type(w) ~= "number" or type(h) ~= "number" or w <= 1 or h <= 1 then return w, h end
		local stack = type(game) == "table" and game.dialogs
		local parent = type(stack) == "table" and #stack > 0 and stack[#stack]
		if not parent or parent.__CLASSNAME ~= parent_class then return w, h end
		-- Larger overlays such as the touch controls guide keep their own layout.
		if not game.w or not game.h or w > game.w * 0.55 or h > game.h * 0.45 then return w, h end
		width_ratio, height_ratio = 0.86, 0.84
		self._mobile_click_select_lists = true
	end
	local _, _, sw, sh = mobileDialogBounds(self, is_parent)
	return math.min(sw, math.max(w, math.floor(sw * width_ratio))),
		math.min(sh, math.max(h, math.floor(sh * height_ratio)))
end

function _M:init(title, w, h, x, y, alpha, font, showup, skin)
	if self.force_ui_inside then
		self._lastui = self.ui
		Base:changeDefault(self.force_ui_inside)
		if _M.force_ui_inside_once then
			_M.force_ui_inside_once = nil
			_M.force_ui_inside = nil
		end
	end

	self.title = title
	self.alpha = self.alpha or 255
	if showup ~= nil then
		self.__showup = showup
	else
		self.__showup = 2
	end
	self.color = self.color or {r=255, g=255, b=255}
	if skin then self.ui = skin end
	if not self.ui_conf[self.ui] then self.ui = "metal" end

	local conf = self.ui_conf[self.ui]
	self.frame = self.frame or {
		b7 = "ui/dialogframe_7.png",
		b8 = "ui/dialogframe_8.png",
		b9 = "ui/dialogframe_9.png",
		b1 = "ui/dialogframe_1.png",
		b2 = "ui/dialogframe_2.png",
		b3 = "ui/dialogframe_3.png",
		b4 = "ui/dialogframe_4.png",
		b6 = "ui/dialogframe_6.png",
		b5 = "ui/dialogframe_5.png",
		shadow = conf.frame_shadow,
		a = conf.frame_alpha or 1,
		darkness = conf.frame_darkness or 1,
		dialog_h_middles = conf.dialog_h_middles,
		dialog_v_middles = conf.dialog_v_middles,
		particles = table.clone(conf.particles, true),
	}
	self.frame.ox1 = self.frame.ox1 or conf.frame_ox1
	self.frame.ox2 = self.frame.ox2 or conf.frame_ox2
	self.frame.oy1 = self.frame.oy1 or conf.frame_oy1
	self.frame.oy2 = self.frame.oy2 or conf.frame_oy2
	if not self.force_min_w and conf.force_min_w then self.force_min_w = conf.force_min_w end
	if not self.force_min_h and conf.force_min_h then self.force_min_h = conf.force_min_h end

	if self.frame.dialog_h_middles then
		local t = type(self.frame.dialog_h_middles) == "table" and table.clone(self.frame.dialog_h_middles) or {}
		table.merge(t, self.dialog_h_middles_alter or {})
		self.frame.b8 = t.b8 or "ui/dialogframe_8_middle.png"
		self.frame.b8l = t.b8l or "ui/dialogframe_8_left.png"
		self.frame.b8r = t.b8r or "ui/dialogframe_8_right.png"
		self.frame.b2 = t.b2 or "ui/dialogframe_2_middle.png"
		self.frame.b2l = t.b2l or "ui/dialogframe_2_left.png"
		self.frame.b2r = t.b2r or "ui/dialogframe_2_right.png"
	end

	self.particles = {}

	self.frame.title_x = 0
	self.frame.title_y = 0
	if conf.title_bar then
		self.frame.title_x = conf.title_bar.x
		self.frame.title_y = conf.title_bar.y
		self.frame.title_w = conf.title_bar.w
		self.frame.title_h = conf.title_bar.h
		if not conf.title_bar.no_gfx then
			self.frame.b7 = self.frame.b7:gsub("dialogframe", "title_dialogframe")
			self.frame.b8 = self.frame.b8:gsub("dialogframe", "title_dialogframe")
			self.frame.b9 = self.frame.b9:gsub("dialogframe", "title_dialogframe")
		end
	end

	self.uis = {}
	self.ui_by_ui = {}
	self.focus_ui = nil
	self.focus_ui_id = 0

	self.force_x = x
	self.force_y = y
	self._desired_force_x = x
	self._desired_force_y = y

	self.first_display = true

	Base.init(self, {}, true)

	if util and util.isMobileUI and util.isMobileUI() then
		w, h = resolveMobileCompactDialogSize(self, w, h)
		local compat = require "engine.ui.MobileDialogCompat"
		w, h = compat.prepare(self, w, h)
	end
	self:resize(w, h, true)
end

function _M:resize(w, h, nogen, _is_reclamp)
	local gamew, gameh = core.display.size()
	local mobile = util.isMobileUI()
	if not _is_reclamp then
		self._desired_w = math.floor(w)
		self._desired_h = math.floor(h)
	end
	self.w, self.h = math.floor(w), math.floor(h)
	if mobile then
		local sx, sy, sw, sh, safe = mobileDialogBounds(self, self._mobileAdaptUI and true or nil)
		if self.title and self:hasMobileCloseButton() and self.font_bold then
			local close_size = math.max(36, util.dp(44))
			local title_str = type(self.title) == "function" and self.title() or self.title
			local tw = (type(title_str) == "string" and self.font_bold.size) and (select(1, self.font_bold:size(title_str)) or 0) or 0
			local min_w = math.floor(tw + close_size * 2 + 16)
			if self.w < min_w then self.w = min_w end
		end
		if self.w > sw then self.w = sw end
		if self._fitMobileTitle then self:_fitMobileTitle() end
		if self.h > sh then self.h = sh end
		if self.force_x then
			self.display_x = math.floor(util.bound(self.force_x, sx, math.max(sx, sx + sw - self.w)))
		else
			self.display_x = math.floor(sx + (sw - self.w) / 2)
		end
		self.display_y = mobileFrameY(self, sy, sh, self.h)
		-- Preserve the skin offset for expansion, but keep the title on screen.
		if self.title and self.frame then
			self._mobileTitleY = self._mobileTitleY or self.frame.title_y or 0
			self.frame.title_y = math.max(self._mobileTitleY, safe.y - self.display_y)
		end
		local base_iy = mobileTitleInset(self)
		local close_iy = self:getMobileCloseTopInset()
		self.ix, self.iy = 5, math.max(base_iy, close_iy)
		self.iw, self.ih = math.max(1, self.w - 2 * 5), math.max(1, self.h - self.iy - 5)
	else
		self.display_x = math.floor(self.force_x or (gamew - self.w) / 2)
		self.display_y = math.floor(self.force_y or (gameh - self.h) / 2)
		if self.title then
			self.ix, self.iy = 5, 8 + 3 + self.font_bold_h
			self.iw, self.ih = w - 2 * 5, h - 8 - 8 - 3 - self.font_bold_h
		else
			self.ix, self.iy = 5, 8
			self.iw, self.ih = w - 2 * 5, h - 8 - 8
		end
	end

--	self.display_x = util.bound(self.display_x, 0, game.w - (self.w+self.frame.ox2))
--	self.display_y = util.bound(self.display_y, 0, game.h - (self.h+self.frame.oy2))

	if not nogen then self:generate() end
end

function _M:reclampToSafeArea()
	if not util.isMobileUI() then return end
	local old_x, old_y, old_w, old_h = self.display_x, self.display_y, self.w, self.h
	local old_iy, old_ih = self.iy, self.ih
	if self._desired_force_x ~= nil and self.no_offscreen then
		self.force_x = self._desired_force_x
	end
	if self._desired_force_y ~= nil and self.no_offscreen then
		self.force_y = self._desired_force_y
	end
	if self._mobileReflow and self:_mobileReflow() then return end
	local target_w = self._desired_w or self._base_desired_w or self.w
	local target_h = self._desired_h or self.h
	if self._auto_resize_y and self._base_desired_h then
		local base_iy = mobileTitleInset(self)
		local min_h = self._min_setup_h or 0
		local extra = math.max(0, self:getMobileCloseTopInset() - base_iy)
		target_h = math.max(min_h, self._base_desired_h + extra)
		self:resize(target_w, target_h, true, true)
		local extra2 = math.max(0, self:getMobileCloseTopInset() - base_iy)
		if extra2 ~= extra then
			target_h = math.max(min_h, self._base_desired_h + extra2)
			self:resize(target_w, target_h, true, true)
		end
	else
		self:resize(target_w, target_h, true, true)
	end
	if (self._mobileLayout and self._mobileLayoutScale ~= util.dp(100))
		or self.display_x ~= old_x or self.display_y ~= old_y or self.w ~= old_w or self.h ~= old_h or self.iy ~= old_iy or self.ih ~= old_ih then
		self:generate()
		if self.uis then
			self:_layoutUIs(3, true)
		end
	end
end

function _M:hasMobileCloseButton()
	-- Batch 36: floating top-right close 'X' removed on mobile; dismiss via tap-outside or Back key.
	return false
end

function _M:canMobileTapOutsideClose()
	if not util.isMobileUI() then return false end
	if self.no_exit or self.no_outside_close or self.__hidden then return false end
	if type(self.on_mobile_tap_stop) == "function" then return false end
	if type(self.requestClose) == "function" then return true end
	if not self.key then return false end
	if self.key.virtuals and self.key.virtuals["EXIT"] then return true end
	if self.key.actions and self.key.actions["EXIT"] then return true end
	return false
end

function _M:getMobileCloseRect()
	local size = math.max(36, util.dp(44))
	local top_off = -math.floor(size * 0.25)
	if self.display_y then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		if self.display_y + top_off < safe.y then
			top_off = math.floor(safe.y - self.display_y)
		end
	end
	return self.w - size, top_off, size, size
end

function _M:getMobileCloseTopInset()
	if not self:hasMobileCloseButton() then return 0 end
	local _, cby, _, cbh = self:getMobileCloseRect()
	return math.max(0, math.floor(cby + cbh + 2))
end

local function hitsWidget(ui, bx, by, mobile, event)
	local widget = ui.ui
	local x, y = bx - ui.x, by - ui.y
	if x < 0 or y < 0 or x > widget.w or y > widget.h then return false end
	return not mobile or not widget.mobileHitTest or widget:mobileHitTest(x, y, event)
end

function _M:findTouchTarget(bx, by)
	if self:hasMobileCloseButton() then
		local cbx, cby, cbw, cbh = self:getMobileCloseRect()
		if bx >= cbx and bx < cbx + cbw and by >= cby and by < cby + cbh then
			self._mobile_close_key = self._mobile_close_key or {}
			return { owner = self, capture_key = self._mobile_close_key, is_close = true }
		end
	end
	if self.uis then
		local fallback_hit = nil
		for i = 1, #self.uis do
			local ui = self.uis[i]
			if ui and not ui.hidden and ui.ui and ui.x and ui.y and ui.ui.w and ui.ui.h then
				if hitsWidget(ui, bx, by, util.isMobileUI()) then
					local w = ui.ui
					if w.findTouchTarget then
						local sub = w:findTouchTarget(bx - ui.x, by - ui.y,
							(self.display_x or 0) + ui.x, (self.display_y or 0) + ui.y)
						if sub then return sub end
					end
					local ts = nil
					if type(w.touch_scroll) == "function" then
						ts = w.touch_scroll
					elseif type(w.touchScroll) == "function" and (w.scrollbar or w.scroll ~= nil or w.fh ~= nil) then
						ts = function(dy, dx) return w:touchScroll(dy, dx) end
					end
					local hit = {
						widget = w,
						ui_entry = ui,
						ui_index = i,
						owner = self,
						mouse = w.mouse,
						to_local = function(gx, gy)
							return gx - (self.display_x or 0) - (ui.x or 0), gy - (self.display_y or 0) - (ui.y or 0)
						end,
						capture_key = w,
						touch_scroll = ts,
						on_long_press = w.on_long_press,
						hold_no_long_press = (w.hold_no_long_press == true) or (ui.hold_no_long_press == true),
						pinchable = w.pinchable,
						on_pinch = w.on_pinch,
						touch_drag = w.touch_drag,
						allow_down = w.mouse and w.mouse.allow_down or false,
					}
					if type(w.on_touch_drag) == "function" then
						hit.on_touch_drag = w.on_touch_drag
						hit.no_wheel_fallback = true
					end
					if w.can_focus or w.can_focus_mouse or ts ~= nil or type(w.on_touch_drag) == "function" then
						return hit
					elseif not fallback_hit then
						fallback_hit = hit
					end
				end
			end
		end
		if fallback_hit then return fallback_hit end
	end
	return { owner = self, capture_key = self }
end

function _M:setMobileTapStop(fn)
	self.on_mobile_tap_stop = fn
	if not (util and util.isMobileUI and util.isMobileUI()) then return end
	if not self.mouse then return end
	self.mouse:unregisterZone("dialog_mobile_tap_stop")
	if type(fn) ~= "function" then return end
	local gamew, gameh = core.display.size()
	local sz = self.mouse:registerZone(0, 0, gamew, gameh, function(button, x, y, xrel, yrel, bx, by, event)
		if type(self.on_mobile_tap_stop) ~= "function" then return false end
		if button == "left" and event == "button" then
			self.on_mobile_tap_stop()
			require("engine.TouchManager"):cancelAll("mobile_tap_stop")
		end
		return true
	end, nil, "dialog_mobile_tap_stop")
	if sz then
		sz.capture_key = "dialog_mobile_tap_stop"
		sz.pinchable = false
		sz.allow_down = false
		sz.touch_drag = false
		sz.on_long_press = function()
			if type(self.on_mobile_tap_stop) == "function" then
				self.on_mobile_tap_stop()
				require("engine.TouchManager"):cancelAll("mobile_tap_stop")
			end
		end
	end
end

function _M:generate()
	local gamew, gameh = core.display.size()

	self.frame.w = self.w - self.frame.ox1 + self.frame.ox2
	self.frame.h = self.h - self.frame.oy1 + self.frame.oy2

	self.b7 = self:getUITexture(self.frame.b7)
	self.b9 = self:getUITexture(self.frame.b9)
	self.b1 = self:getUITexture(self.frame.b1)
	self.b3 = self:getUITexture(self.frame.b3)
	self.b8 = self:getUITexture(self.frame.b8)
	self.b4 = self:getUITexture(self.frame.b4)
	self.b2 = self:getUITexture(self.frame.b2)
	self.b6 = self:getUITexture(self.frame.b6)
	self.b5 = self:getUITexture(self.frame.b5)

	if self.frame.dialog_h_middles then
		self.b8l = self:getUITexture(self.frame.b8l)
		self.b8r = self:getUITexture(self.frame.b8r)
		self.b2l = self:getUITexture(self.frame.b2l)
		self.b2r = self:getUITexture(self.frame.b2r)
	end

	self.overs = {}
	for i, o in ipairs(self.frame.overlays or {}) do
		local ov = self:getUITexture(o.image)
		if o.gen then
			o.gen(ov, self)
		else
			ov.x = o.x
			ov.y = o.y
			ov.a = o.a
		end
		self.overs[#self.overs+1] = ov
	end

	self:updateTitle(self.title)

	self.mouse:allowDownEvent(true)
	if util.isMobileUI() then
		self.mouse:unregisterZone("dialog_close")
		self.mouse:unregisterZone("dialog_body")
		self.mouse:unregisterZone("dialog_frame")
		self.mouse:unregisterZone("dialog_bg")
		local resolver = function(gx, gy) return self:findTouchTarget(gx - self.display_x, gy - self.display_y) end
		if self.absolute then
			local z = self.mouse:registerZone(0, 0, gamew, gameh, function(button, x, y, xrel, yrel, bx, by, event) self:mouseEvent(button, x, y, xrel, yrel, bx - self.display_x, by - self.display_y, event) end, nil, "dialog_body")
			if z then z.touch_resolver = resolver end
		else
			-- Batch 36 / N195: tap outside dialog to dismiss eligible dialogs on mobile, always consuming event (no fallthrough).
			-- For physical mouse, require press ("button-down") on dialog_bg without entering dialog_frame/dialog_body;
			-- for TouchManager synthesized taps (allow_down = false), allow direct "button" release.
			self._mobile_bg_down = false
			local bgz = self.mouse:registerZone(0, 0, gamew, gameh, function(button, x, y, xrel, yrel, bx, by, event)
				if event == "button-down" then
					self._mobile_bg_down = (button == "left")
					return true
				elseif event == "out" then
					self._mobile_bg_down = false
					return true
				elseif button == "left" and event == "button" then
					local tm = package.loaded["engine.TouchManager"]
					local is_touch_click = (tm and tm.isSynthesizing and tm:isSynthesizing()) or false
					local was_bg_down = self._mobile_bg_down == true
					self._mobile_bg_down = false
					if (is_touch_click or was_bg_down) and self:canMobileTapOutsideClose() then
						if type(self.requestClose) == "function" then
							self:requestClose()
						elseif self.key and self.key.triggerVirtual then
							self.key:triggerVirtual("EXIT")
						elseif game and game.unregisterDialog then
							game:unregisterDialog(self)
						end
					end
				end
				return true
			end, nil, "dialog_bg", true)
			if bgz then
				bgz.capture_key = "dialog_bg"
				bgz.pinchable = false
				bgz.allow_down = false
				bgz.touch_drag = false
				bgz.on_long_press = function() end
			end
			self.mouse:registerZone(self.display_x + self.frame.ox1, self.display_y + self.frame.ox2, self.frame.w, self.frame.h, function(...)
				self._mobile_bg_down = false
				self:no_focus()
			end, nil, "dialog_frame")
			local z = self.mouse:registerZone(self.display_x, self.display_y, self.w, self.h, function(...)
				self._mobile_bg_down = false
				self:mouseEvent(...)
			end, nil, "dialog_body")
			if z then z.touch_resolver = resolver end
		end
		self:setMobileTapStop(self.on_mobile_tap_stop)
	elseif self.absolute then
		self.mouse:registerZone(0, 0, gamew, gameh, function(button, x, y, xrel, yrel, bx, by, event) self:mouseEvent(button, x, y, xrel, yrel, bx - self.display_x, by - self.display_y, event) end, nil, core.browser and "web_body")
	else
		self.mouse:registerZone(0, 0, gamew, gameh, function(button, x, y, xrel, yrel, bx, by, event) if button == "left" and event == "button" then  self.key:triggerVirtual("EXIT") end end, nil, core.browser and "web_bg")
		self.mouse:registerZone(self.display_x + self.frame.ox1, self.display_y + self.frame.ox2, self.frame.w, self.frame.h, function(...) self:no_focus() end, nil, core.browser and "web_frame")
		self.mouse:registerZone(self.display_x, self.display_y, self.w, self.h, function(...) self:mouseEvent(...) end, nil, core.browser and "web_body")
	end
	self.key.receiveKey = function(_, ...) self:keyEvent(...) end
	self.key:addCommands{
		_TAB = function() self:moveFocus(1) end,
		_UP = function() self:moveFocus(-1) end,
		_DOWN = function() self:moveFocus(1) end,
		_LEFT = function() self:moveFocus(-1) end,
		_RIGHT = function() self:moveFocus(1) end,
	}
	self.key:addBind("SCREENSHOT", function() if type(game) == "table" and game.key then game.key:triggerVirtual("SCREENSHOT") end end)

	if self._lastui then
		Base:changeDefault(self._lastui)
		self._lastui = nil
	end
end

-- Keep focus, edits, list positions and key handlers. Regenerating a desktop
-- dialog here would append another set of mouse zones on every resize.
function _M:canFitBrowserWindow(w, h)
	if not self.uis or not self.mouse or not self.mouse.getZone or not self.mouse:getZone("web_body") then return false end
	if self.w > w or self.h > h then return false end
	if self.absolute then return self.__main_menu and (self.force_y or 0) + self.h <= h end
	return not self.force_x and not self.force_y and #self.mouse.areas == 3
		and self.mouse:getZone("web_frame") and self.mouse:getZone("web_bg")
end

function _M:fitBrowserWindow(w, h, zoomChanged)
	self.display_x = math.floor((w - self.w) / 2)
	self.display_y = math.floor(self.force_y or (h - self.h) / 2)
	if self.absolute then
		self.mouse:updateZone("web_body", 0, 0, w, h)
	else
		self.mouse:updateZone("web_bg", 0, 0, w, h)
		self.mouse:updateZone("web_frame", self.display_x + self.frame.ox1, self.display_y + self.frame.ox2, self.frame.w, self.frame.h)
		self.mouse:updateZone("web_body", self.display_x, self.display_y, self.w, self.h)
	end
	if zoomChanged then
		self:updateTitle(self.title)
		-- Redraw menu labels without resetting the selection or invoking
		-- onSelect. Leave custom widgets and editable fields intact.
		local list = self.c_list
		if list and list.__CLASSNAME == "engine.ui.List" and not list.scrollbar then
			for _, item in ipairs(list.list) do list:drawItem(item) end
		end
		if self.refreshBrowserText then self:refreshBrowserText() end
	end
	self:_layoutUIs(3, true)
end

function _M:updateTitle(title)
	if not title then return end
	local title = title
	if type(title)=="function" then title = title() end
	self.font_bold:setStyle("bold")
	self.title_tex = self:drawFontLine(self.font_bold, title)
	self.font_bold:setStyle("normal")
end

function _M:loadUI(t)
	if self._mobileAdaptUI and not t.no_reset then
		self._mobileLayout = self:_mobileAdaptUI(t)
	end
	local preview = self._mobile_click_select_lists and util and util.isMobileUI and util.isMobileUI()
	if not t.no_reset then
		self.uis = {}
		self.ui_by_ui = {}
		self.focus_ui = nil
		self.focus_ui_id = 0
	end
	for i, ui in ipairs(t) do
		self.uis[#self.uis+1] = ui
		self.ui_by_ui[ui.ui] = ui

		local widget = ui.ui
		if preview and widget.__CLASSNAME == "engine.ui.ListColumns" then
			widget.click_select = true
			widget.mobile_preview = true
			widget.prevclick, widget.prevclick_item = nil, nil
		end

		if not self.focus_ui and ui.ui.can_focus and not (util and util.isMobileUI and util.isMobileUI() and ui.hidden) then
			self:setFocus(i)
		elseif ui.ui.can_focus then
			ui.ui:setFocus(false)
		end
	end
end

function _M:setupUI(resizex, resizey, on_resize, addmw, addmh)
	local gamew, gameh = core.display.size()
	local mw, mh = nil, nil

	local padding = 3 -- to not glue stuff to each other

--	resizex, resizey = true, true
	local nw, nh
	if resizex or resizey then
		mw, mh = 0, 0
		local addw, addh = 0, 0

		for i, ui in ipairs(self.uis) do
			if not ui.absolute then
				if ui.top and type(ui.top) == "table" then ui.top = self.ui_by_ui[ui.top].top + self.ui_by_ui[ui.top].ui.h + padding end
				if ui.bottom and type(ui.bottom) == "table" then ui.bottom = self.ui_by_ui[ui.bottom].bottom + self.ui_by_ui[ui.bottom].ui.h + padding end
				if ui.left and type(ui.left) == "table" then ui.left = self.ui_by_ui[ui.left].left + self.ui_by_ui[ui.left].ui.w + padding end
				if ui.right and type(ui.right) == "table" then ui.right = self.ui_by_ui[ui.right].right + self.ui_by_ui[ui.right].ui.w + padding end
				
				if not ui.ignore_size then
					if ui.top then mh = math.max(mh, ui.top + ui.ui.h + (ui.padding_h or 0))
					elseif ui.bottom then addh = math.max(addh, ui.bottom + ui.ui.h + (ui.padding_h or 0))
					end

					if ui.left then mw = math.max(mw, ui.left + ui.ui.w + (ui.padding_w or 0))
					elseif ui.right then addw = math.max(addw, ui.right + ui.ui.w + (ui.padding_w or 0))
					end
				end
			end
		end
		mw = mw + addw + 5 * 2 + (addmw or 0) + padding

		local tw, th = 0, 0
		if self.title then tw, th = self.font_bold:size(self.title) end
		mw = math.max(tw + 6, mw)

		mh = mh + addh + 5 + 22 + 3 + (addmh or 0) + th + padding

		local applied_close_extra = 0
		if util.isMobileUI() and self:hasMobileCloseButton() then
			local base_iy = self.title and (8 + 3 + self.font_bold_h) or 8
			applied_close_extra = math.max(0, self:getMobileCloseTopInset() - base_iy)
			mh = mh + applied_close_extra
		end

		if self.force_min_h then
			mh = mh - self.frame.oy1 + self.frame.oy2
			mh = math.max(mh, self.force_min_h)
			mh = mh + self.frame.oy1 - self.frame.oy2
		end
		if self.force_min_w then
			mw = mw - self.frame.ox1 + self.frame.ox2
			mw = math.max(mw, self.force_min_w)
			mw = mw + self.frame.ox1 - self.frame.ox2
		end

		if on_resize then
			local rw, rh = on_resize(resizex and mw or self.w, resizey and mh or self.h)
			if rw and rh then resizex, resizey = true, true mw, mh = rw, rh end
		end
		nw, nh = resizex and mw or (self._desired_w or self.w), resizey and mh or (self._desired_h or self.h)
		self._auto_resize_x = resizex and true or false
		self._auto_resize_y = resizey and true or false
		self._base_desired_w = math.floor(nw)
		self._min_setup_h = math.floor(nh)
		self._base_desired_h = math.floor(math.max(1, nh - (resizey and applied_close_extra or 0)))
	else
		if on_resize then
			local rw, rh = on_resize(self._desired_w or self.w, self._desired_h or self.h)
			if rw and rh then self.w, self.h = rw, rh self._desired_w, self._desired_h = rw, rh end
		end
		nw, nh = self._desired_w or self.w, self._desired_h or self.h
		self._auto_resize_x = false
		self._auto_resize_y = false
		self._base_desired_w = math.floor(nw)
		self._min_setup_h = math.floor(nh)
		self._base_desired_h = math.floor(nh)
	end

	if not util.isMobileUI() then
		local disx = math.floor(self.force_x or (gamew - nw) / 2)
		local disy = math.floor(self.force_y or (gameh - nh) / 2)
		if self.no_offscreen == "bottom" then if disy + nh >= gameh then self.force_y = gameh - nh end
		elseif self.no_offscreen == "top" then if disy + nh < 0 then self.force_y = 0 end
		elseif self.no_offscreen == "right" then if disx + nw >= gamew then self.force_x = gamew - nw end
		elseif self.no_offscreen == "left" then if disx + nw < 0 then self.force_x = 0 end
		end
	end
	self:resize(nw, nh)
	self:_layoutUIs(padding, false)
	self.setuped = true
end

function _M:_layoutUIs(padding, is_reclamp)
	if self._mobileLayout then
		self._mobileLayoutScale = util.dp(100)
		self:_mobileLayout(is_reclamp)
	end
	local gamew, gameh = core.display.size()
	local gw = (type(game) == "table" and game.w) or gamew
	local gh = (type(game) == "table" and game.h) or gameh
	for i, ui in ipairs(self.uis) do
		local ux, uy

		if not ui.absolute then
			ux, uy = self.ix, self.iy

			-- At first, calculate ALL dependencies
			if ui.top and type(ui.top) == "table" then
				-- These lists already use the full height below the explanation.
				-- An extra gap pushes the ego list into the Reroll button.
				local gap = padding
				if self.__CLASSNAME == "mod.dialogs.FontSacrifice" and util.isMobileUI() and ui.top == self.c_explain then
					gap = 0
				end
				ui.top = self.ui_by_ui[ui.top].y - self.iy + ui.top.h + gap
			end
			if ui.bottom and type(ui.bottom) == "table" then
				local top = self.ui_by_ui[ui.bottom].y - self.iy  -- top of ui.bottom
				ui.bottom = self.ih - top + padding
			end
			if ui.vcenter and type(ui.vcenter) == "table" then
				local vcenter = self.ui_by_ui[ui.vcenter].y + ui.vcenter.h
				ui.vcenter = math.floor(vcenter - self.ih / 2)
			end

			if ui.left and type(ui.left) == "table" then ui.left = self.ui_by_ui[ui.left].x - self.ix + ui.left.w + padding end
			if ui.right and type(ui.right)== "table" then
				local left = self.ui_by_ui[ui.right].x - self.ix -- left of ui.right
				ui.right = self.iw - left + padding
			end
			if ui.hcenter and type(ui.hcenter) == "table" then
				local hcenter = self.ui_by_ui[ui.hcenter].x - self.ix + ui.hcenter.w / 2
				ui.hcenter = math.floor(hcenter - self.iw / 2)
			end
			if ui.hcenter_left and type(ui.hcenter_left) == "table" then  -- I still have no idea what that does
				ui.hcenter_left = self.ui_by_ui[ui.hcenter_left].x + ui.hcenter_left.w
			end

			local old_w, old_h = ui.ui.w, ui.ui.h
			local regenerate = false
			if ui.calc_width then
				if ui.left and ui.right then
					ui.ui.w = math.max(1, self.iw - (ui.right + ui.left))
				elseif ui.left and ui.hcenter then
					ui.ui.w = math.max(1, self.iw + 2 * (ui.hcenter - ui.left))
				elseif ui.hcenter and ui.right then
					ui.ui.w = math.max(1, self.iw + 2 * (-ui.hcenter - ui.right))
				end
				regenerate = true
			end
			if ui.calc_height then
				if ui.top and ui.bottom then
					ui.ui.h = math.max(1, self.ih - (ui.bottom + ui.top))
				elseif ui.top and ui.vcenter then
					ui.ui.h = math.max(1, self.ih + 2 * (ui.vcenter - ui.top))
				elseif ui.vcenter and ui.bottom then
					ui.ui.h = math.max(1, self.ih + 2 * (-ui.vcenter - ui.bottom))
				end
				regenerate = true
			end
			if regenerate and (not is_reclamp or ui.ui.w ~= old_w or ui.ui.h ~= old_h) then
				if ui.ui.generate then ui.ui:generate() end
			end


			if ui.top then
				uy = uy + ui.top
			elseif ui.bottom then
				uy = uy + self.ih - ui.bottom - ui.ui.h
			elseif ui.vcenter then
				uy = uy + math.floor(self.ih / 2) + ui.vcenter - ui.ui.h / 2
			end

			if ui.left then 
				ux = ux + ui.left
			elseif ui.right then
				ux = ux + self.iw - ui.right - ui.ui.w
			elseif ui.hcenter then
				ux = ux + math.floor(self.iw / 2) + ui.hcenter - ui.ui.w / 2
			elseif ui.hcenter_left then
				ux = ux + math.floor(self.iw / 2) + ui.hcenter_left
			end
		else
			ux, uy = 0, 0

			if ui.top then uy = uy + ui.top
			elseif ui.bottom then uy = uy + gh - ui.bottom - ui.ui.h
			elseif ui.vcenter then uy = uy + math.floor(gh / 2) + ui.vcenter - ui.ui.h / 2 end

			if ui.left then ux = ux + ui.left
			elseif ui.right then ux = ux + gw - ui.right - ui.ui.w
			elseif ui.hcenter then ux = ux + math.floor(gw / 2) + ui.hcenter - ui.ui.w / 2 end

			ux = ux - self.display_x
			uy = uy - self.display_y
		end

		ui.x = ux
		ui.y = uy
		if ui.ui.mouse then
			ui.ui.mouse.delegate_offset_x = ux
			ui.ui.mouse.delegate_offset_y = uy
		end
		if ui.ui.positioned then
			ui.ui:positioned(ux, uy, self.display_x + ux, self.display_y + uy)
		end
	end
end

function _M:replaceUI(oldui, newui)
	for i, ui in ipairs(self.uis) do
		if ui.ui == oldui then
			ui.ui = newui
			ui.ui.mouse.delegate_offset_x = ui.x
			ui.ui.mouse.delegate_offset_y = ui.y
			ui.ui:positioned(ui.x, ui.y, self.display_x + ui.x, self.display_y + ui.y)
		end
	end
end

function _M:setFocus(id, how)
	if type(id) == "table" then
		for i = 1, #self.uis do
			if self.uis[i].ui == id then id = i break end
		end
		if type(id) == "table" then self:no_focus() return end
	end

	local ui = self.uis[id]
	if self.focus_ui == ui then return end
	if self.focus_ui and (self.focus_ui.ui.can_focus or (self.focus_ui.ui.can_focus_mouse and how=="mouse")) then self.focus_ui.ui:setFocus(false) end
	if not ui.ui.can_focus then self:no_focus() return end
	self.focus_ui = ui
	self.focus_ui_id = id
	ui.ui:setFocus(true)
	self:on_focus(id, ui)
end

function _M:getFocus()
	if not self.focus_ui then return nil end
	return self.focus_ui.ui, self.focus_ui
end

function _M:moveUIElement(id, left, right, top, bottom)
	if type(id) == "table" then
		for i = 1, #self.uis do
			if self.uis[i].ui == id then id = i break end
		end
		if type(id) == "table" then return end
	end

	self.uis[id].left = left or self.uis[id].left
	self.uis[id].right = right or self.uis[id].right
	self.uis[id].top = top or self.uis[id].top
	self.uis[id].bottom = bottom or self.uis[id].bottom
end

function _M:getUIElement(id)
	if type(id) == "table" then
		for i = 1, #self.uis do
			if self.uis[i].ui == id then id = i break end
		end
		if type(id) == "table" then return end
	end

	return self.uis[id]
end

function _M:toggleDisplay(ui, show)
	if not self.ui_by_ui[ui] then return end
	self.ui_by_ui[ui].hidden = not show
	if not show and util and util.isMobileUI and util.isMobileUI() and self.focus_ui == self.ui_by_ui[ui] then
		if ui.can_focus or ui.can_focus_mouse then ui:setFocus(false) end
		self.focus_ui = nil
		self.focus_ui_id = 0
		self:no_focus()
	end
end

function _M:moveFocus(v)
	local id = self.focus_ui_id
	local start = id or 1
	local cnt = 0
	id = util.boundWrap((id or 1) + v, 1, #self.uis)
	while start ~= id and cnt <= #self.uis do
		if self.uis[id] and self.uis[id].ui and self.uis[id].ui.can_focus and not self.uis[id].ui.no_keyboard_focus and not (util and util.isMobileUI and util.isMobileUI() and self.uis[id].hidden) then
			self:setFocus(id)
			break
		end
		id = util.boundWrap(id + v, 1, #self.uis)
		cnt = cnt + 1
	end
end

function _M:on_focus(id, ui)
end
function _M:no_focus()
end

function _M:mouseEvent(button, x, y, xrel, yrel, bx, by, event)
	local mobile = util and util.isMobileUI and util.isMobileUI()
	-- Look for focus
	for i = 1, #self.uis do
		local ui = self.uis[i]
		if (not mobile or not ui.hidden) and (ui.ui.can_focus or ui.ui.can_focus_mouse) and hitsWidget(ui, bx, by, mobile, event) then
			if self._last_mouse_ui and self._last_mouse_ui ~= ui then
				local prev = self._last_mouse_ui
				self._last_mouse_ui = ui
				if prev.ui and prev.ui.mouse and prev.ui.mouse.receiveMouseMotion then
					prev.ui.mouse:receiveMouseMotion(button, -10000, -10000, 0, 0)
				end
			else
				self._last_mouse_ui = ui
			end
			self:setFocus(i, "mouse")

			-- Pass the event
			ui.ui.mouse:delegate(button, bx, by, xrel, yrel, bx, by, event)
			return
		end
	end
	if self._last_mouse_ui then
		local prev = self._last_mouse_ui
		self._last_mouse_ui = nil
		if prev.ui and prev.ui.mouse and prev.ui.mouse.receiveMouseMotion then
			prev.ui.mouse:receiveMouseMotion(button, -10000, -10000, 0, 0)
		end
	end
	self:no_focus()
end

function _M:keyEvent(...)
	if not self.focus_ui or not self.focus_ui.ui.key:receiveKey(...) then
		KeyBind.receiveKey(self.key, ...)
	end
end
function _M:display() end

--- This does nothing and can be changed by other classes
function _M:unload()
end

--- This provides required cleanups, do not touch
function _M:cleanup()
	self._last_mouse_ui = nil
	for p, _ in pairs(self.particles) do p:dieDisplay() end

	for i = 1, #self.uis do
		if self.uis[i].ui and self.uis[i].ui.on_dialog_cleanup then self.uis[i].ui:on_dialog_cleanup() end
	end
end

local function draw_frame_slice(tex, x, y, w, h, r, g, b, a, zoomed)
	if zoomed and tex.t and tex.t.toScreenPrecise and tex.tw and tex.th and tex.tw > 0 and tex.th > 0 then
		local clamp_u = tex.tw > 1 and w >= 1 and w <= tex.tw
		local clamp_v = tex.th > 1 and h >= 1 and h <= tex.th
		if clamp_u or clamp_v then
			local u1, u2 = clamp_u and (0.5 / tex.tw) or 0, clamp_u and ((w - 0.5) / tex.tw) or (w / tex.tw)
			local v1, v2 = clamp_v and (0.5 / tex.th) or 0, clamp_v and ((h - 0.5) / tex.th) or (h / tex.th)
			return tex.t:toScreenPrecise(x, y, w, h, u1, u2, v1, v2, r, g, b, a)
		end
	end
	return tex.t:toScreenFull(x, y, w, h, tex.tw, tex.th, r, g, b, a)
end

function _M:drawFrame(x, y, r, g, b, a)
	x = x + self.frame.ox1
	y = y + self.frame.oy1
	local zoomed = type(config) == "table" and config.settings and type(config.settings.screen_zoom) == "number" and config.settings.screen_zoom > 1

	-- Sides
	if self.frame.dialog_h_middles then
		local mw = math.floor(self.frame.w / 2)
		local b8hw = math.floor(self.b8.w / 2)
		draw_frame_slice(self.b8l, x + self.b7.w, y, mw - self.b7.w - b8hw, self.b8l.h, r, g, b, a, zoomed)
		draw_frame_slice(self.b8r, x + mw + b8hw, y, mw - self.b9.w - b8hw, self.b8r.h, r, g, b, a, zoomed)
		draw_frame_slice(self.b8, x + mw - b8hw, y, self.b8.w, self.b8.h, r, g, b, a, zoomed)

		local b2hw = math.floor(self.b2.w / 2)
		draw_frame_slice(self.b2l, x + self.b1.w, y + self.frame.h - self.b3.h, mw - self.b1.w - b2hw, self.b2l.h, r, g, b, a, zoomed)
		draw_frame_slice(self.b2r, x + mw + b2hw, y + self.frame.h - self.b3.h, mw - self.b3.w - b2hw, self.b2r.h, r, g, b, a, zoomed)
		draw_frame_slice(self.b2, x + mw - b2hw, y + self.frame.h - self.b3.h, self.b2.w, self.b2.h, r, g, b, a, zoomed)
	else
		draw_frame_slice(self.b8, x + self.b7.w, y, self.frame.w - self.b7.w - self.b9.w, self.b8.h, r, g, b, a, zoomed)
		draw_frame_slice(self.b2, x + self.b7.w, y + self.frame.h - self.b3.h, self.frame.w - self.b7.w - self.b9.w, self.b2.h, r, g, b, a, zoomed)
	end
	draw_frame_slice(self.b4, x, y + self.b7.h, self.b4.w, self.frame.h - self.b7.h - self.b1.h, r, g, b, a, zoomed)
	draw_frame_slice(self.b6, x + self.frame.w - self.b9.w, y + self.b7.h, self.b6.w, self.frame.h - self.b7.h - self.b1.h, r, g, b, a, zoomed)

	-- Corners
	draw_frame_slice(self.b1, x, y + self.frame.h - self.b1.h, self.b1.w, self.b1.h, r, g, b, a, zoomed)
	draw_frame_slice(self.b7, x, y, self.b7.w, self.b7.h, r, g, b, a, zoomed)
	draw_frame_slice(self.b9, x + self.frame.w - self.b9.w, y, self.b9.w, self.b9.h, r, g, b, a, zoomed)
	draw_frame_slice(self.b3, x + self.frame.w - self.b3.w, y + self.frame.h - self.b3.h, self.b3.w, self.b3.h, r, g, b, a, zoomed)

	-- Body
	self.b5.t:toScreenFull(x + self.b7.w, y + self.b7.h, self.frame.w - self.b7.w - self.b3.w , self.frame.h - self.b7.h - self.b3.h, self.b5.tw, self.b5.th, r, g, b, a)

	-- Overlays
	for i = 1, #self.overs do
		local ov = self.overs[i]
		ov.t:toScreenFull(x + ov.x, y + ov.y, ov.w , ov.h, ov.tw, ov.th, r, g, b, a * ov.a)
	end

	if self.frame.particles then
		for i, pdef in ipairs(self.frame.particles) do
			if rng.chance(pdef.chance) then
				local p = Particles.new(pdef.name, 1, pdef.args)
				local pos = {x=0, y=0}
				if pdef.position.base == 7 then
					pos.x = pdef.position.ox
					pos.y = pdef.position.oy
				elseif pdef.position.base == 9 then
					pos.x = self.w + pdef.position.ox + self.b9.w
					pos.y = pdef.position.oy
				elseif pdef.position.base == 1 then
					pos.x = pdef.position.ox
					pos.y = self.h + pdef.position.oy + self.b1.h
				elseif pdef.position.base == 3 then
					pos.x = self.w + pdef.position.ox + self.b3.w
					pos.y = self.h + pdef.position.oy + self.b3.h
				end
				self.particles[p] = pos
			end
		end
	end

	if next(self.particles) then
		for p, pos in pairs(self.particles) do
			if p.ps:isAlive() then
				p.ps:toScreen(x + pos.x, y + pos.y, true, 1)
			else
				self.particles[p] = nil
			end
		end
	end
end

function _M:innerDisplayBack(x, y, nb_keyframes)
end
function _M:innerDisplay(x, y, nb_keyframes)
end

function _M:firstDisplay()
end

function _M:setTitleShadowShader(shader, power)
	self.shadow_shader = shader
	self.shadow_power = power
end

function _M:toScreen(x, y, nb_keyframes)
	if self.__hidden then return end

	if self._mobileScrim and util.isMobileUI() and game.dialogs and #game.dialogs > 1
		and game.dialogs[#game.dialogs] == self and not self.__show_only then
		core.display.drawQuad(0, 0, game.w, game.h, 0, 0, 0, 92)
	end
	local shader = self.shadow_shader

	local zoom = 1
	if self.__showup then
		local eff = self.__showup_effect or "pop"
		if eff == "overpop" then
			zoom = self.__showup / 7
			if self.__showup >= 9 then
				zoom = (9 - (self.__showup - 9)) / 7 - 1
				zoom = 1 + zoom * 0.5
			end
			self.__showup = self.__showup + nb_keyframes
			if self.__showup >= 11 then self.__showup = nil end
		else
			zoom = self.__showup / 7
			self.__showup = self.__showup + nb_keyframes
			if self.__showup >= 7 then self.__showup = nil end
		end
	end

	-- We translate and scale opengl matrix to make the popup effect easily
	local ox, oy = x, y
	local hw, hh = math.floor(self.w / 2), math.floor(self.h / 2)
	local tx, ty = x + hw, y + hh
	x, y = -hw, -hh
	core.display.glTranslate(tx, ty, 0)
	if zoom < 1 then core.display.glScale(zoom, zoom, zoom) end

	-- Draw the frame and shadow
	if self.frame.shadow then self:drawFrame(x + self.frame.shadow.x, y + self.frame.shadow.y, 0, 0, 0, self.frame.shadow.a) end
	self:drawFrame(x, y, self.frame.darkness, self.frame.darkness, self.frame.darkness, self.frame.a)

	-- Title
	if self.title then
		if self.title_shadow then
			if shader then
				shader:use(true)
				shader:uniOutlineSize(self.shadow_power, self.shadow_power)
				shader:uniTextSize(self.title_tex.tw, self.title_tex.th)
			else
				self:textureToScreen(self.title_tex, x + (self.w - self.title_tex.w) / 2 + 3 + self.frame.title_x, y + 3 + self.frame.title_y, 0, 0, 0, 0.5)
			end
		end
		self:textureToScreen(self.title_tex, x + (self.w - self.title_tex.w) / 2 + self.frame.title_x, y + self.frame.title_y)
		if self.title_shadow and shader then shader:use(false) end
	end

	self:innerDisplayBack(x, y, nb_keyframes, tx, ty)

	-- UI elements
	for i = 1, #self.uis do
		local ui = self.uis[i]
		if not ui.hidden then ui.ui:display(x + ui.x, y + ui.y, nb_keyframes, ox + ui.x, oy + ui.y) end
	end

	self:innerDisplay(x, y, nb_keyframes, tx, ty)

	if self:hasMobileCloseButton() then
		local cbx, cby, cbw, cbh = self:getMobileCloseRect()
		local vis = math.min(cbw, math.max(28, util.dp(34)))
		local vx = x + cbx + math.floor((cbw - vis) / 2)
		local vy = y + cby + math.floor((cbh - vis) / 2)
		if not self._mobile_close_frame or self._mobile_close_frame_vis ~= vis then
			self._mobile_close_frame = Base.makeFrame(self, "ui/button", vis, vis)
			self._mobile_close_frame_vis = vis
		end
		if self._mobile_close_frame then
			Base.drawFrame(self, self._mobile_close_frame, vx, vy, 1, 0.72, 0.72, 0.96)
		end
		if not self._mobile_close_tex then
			self.font_bold:setStyle("bold")
			self._mobile_close_tex = self:drawFontLine(self.font_bold, "×")
			self.font_bold:setStyle("normal")
		end
		if self._mobile_close_tex then
			local tex = self._mobile_close_tex
			local scale = math.max(1, math.floor((vis * 0.55) / math.max(1, tex.h) + 0.5))
			local dw, dh = tex.w * scale, tex.h * scale
			tex.t:toScreenFull(vx + math.floor((vis - dw) / 2), vy + math.floor((vis - dh) / 2), dw, dh, tex.tw * scale, tex.th * scale, 1, 1, 1, 1)
		end
	end

	if self.first_display then self:firstDisplay() self.first_display = false end

	-- Restore normal opengl matrix
	if zoom < 1 then core.display.glScale() end
	core.display.glTranslate(-tx, -ty, 0)
end
