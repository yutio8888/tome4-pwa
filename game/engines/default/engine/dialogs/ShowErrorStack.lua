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
local Textzone = require "engine.ui.Textzone"
local Textbox = require "engine.ui.Textbox"

--- Show Error Stack
-- @classmod engine.dialogs.ShowErrorStack
module(..., package.seeall, class.inherit(Dialog))

function _M:init(errs)
	local display_errs = table.concat(errs, "\n")

	local beta = engine.version_hasbeta()
	if game.getPlayer and game:getPlayer(true) and game:getPlayer(true).__created_in_version then
		table.insert(errs, 1, "Game version (character creation): "..game:getPlayer(true).__created_in_version)
	end
	table.insert(errs, 1, "Game version: "..game.__mod_info.version_name..(beta and "-"..beta or ""))
	local addons = {}
	for name, data in pairs(game.__mod_info.addons or {}) do
		local extra = ""
		-- So ugly!!! :<
		if data.for_module == "tome" then
			local official = type(data.author) == "table" and data.author[1] == "DarkGod"
			extra = "["..(official and "O" or "X")..(engine.version_patch_same(game.__mod_info.version, data.version) and "" or "!").."]"
		end
		addons[#addons+1] = name.."-"..data.version_txt..extra
	end
	table.insert(errs, 2, "Addons: "..table.concat(addons, ", ").."\n")
	self.errs_t = errs
	errs = table.concat(errs, "\n")
	self.errs = errs
	local is_android = (util and util.isAndroid and util.isAndroid()) and true or false
	local is_mobile = ((util and util.isMobileUI and util.isMobileUI()) or is_android) and true or false
	self._is_android = is_android
	self._is_mobile = is_mobile
	self._is_mobile_browser = is_mobile and util.isBrowser and util.isBrowser()
	local dw, dh = 700, 500
	if is_mobile then
		local sw, sh = (game and game.w) or 700, (game and game.h) or 500
		if util and util.getHudSafeArea then
			local safe = util.getHudSafeArea()
			if type(safe) == "table" and safe.w and safe.w > 0 and safe.h and safe.h > 0 then
				sw, sh = safe.w, safe.h
			end
		elseif core and core.display and core.display.getSafeArea then
			local _, _, saw, sah = core.display.getSafeArea()
			if saw and saw > 0 and sah and sah > 0 then
				sw, sh = saw, sah
			end
		end
		dw = math.min(sw, math.max(240, math.min(math.floor(sw * 0.90), sw - 16)))
		dh = math.min(sh, math.max(200, math.min(math.floor(sh * 0.88), sh - 16)))
	end
	Dialog.init(self, _t"Lua Error", dw, dh)

	if is_mobile then
		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
			LUA_CONSOLE = function()
				if config.settings.cheat then
					local DebugConsole = require "engine.DebugConsole"
					game:registerDialog(DebugConsole.new())
				end
			end,
		}
		if Dialog.reclampToSafeArea then
			Dialog.reclampToSafeArea(self)
		end
	end

	local md5 = require "md5"
	local errmd5 = md5.sumhexa(errs)
	self.errmd5 = errmd5

	fs.mkdir("/error-reports")
	local errdir = "/error-reports/"..game.__mod_info.version_name
	self.errdir = errdir
	fs.mkdir(errdir)
	local infos = {}
	local f, err = loadfile(errdir.."/"..errmd5)
	if f then
		setfenv(f, infos)
		if pcall(f) then infos.loaded = true end
	end

	local realpath_errfile = nil

	local reason = _t"If you already reported that error, you do not have to do it again (unless you feel the situation is different)."
	if infos.loaded then
		if infos.reported then reason = _t"You #LIGHT_GREEN#already reported#WHITE# that error, you do not have to do it again (unless you feel the situation is different)."
		else reason = _t"You have already got this error but #LIGHT_RED#never reported#WHITE# it, please do."
		end
	else
		reason = _t"You have #LIGHT_RED#never seen#WHITE# that error, please report it."

		print(pcall(function()
			fs.mkdir("/error-logs")
			local errlogdir = "/error-logs/"..game.__mod_info.version_name
			fs.mkdir(errlogdir)
			local errfile = errlogdir.."/"..os.date("%Y-%m-%d_%H-%M-%S")..".txt"
			local f = fs.open(errfile, "w")
			truncate_printlog(5000)
			local log = get_printlog()
			for _, line in ipairs(log) do
				local max = 1
				for k, _ in pairs(line) do max = math.max(max, k) end
				local list = {}
				for i = 1, max do list[i] = tostring(line[i]) end
				f:write(table.concat(list, "\t").."\n")
			end
			f:write("\n\nERROR:\n"..errs.."\n")
			f:close()
			realpath_errfile = fs.getRealPath(errfile)
		end))
	end

	self:saveError(true, infos.reported)

	local errmsg_text
	if self._is_mobile_browser then
		errmsg_text = util.isZhHans() and "游戏运行出错。请截图保留下方信息，关闭窗口后可尝试继续游戏。"
			or "Something went wrong. Take a screenshot of the details below before closing this window to try to continue."
	elseif is_android then
		errmsg_text = _t[[#{bold}#Oh my! It seems there was an error!
The game might still work, or you can export a diagnostic log or copy the stack trace below to share when reporting the bug.#{normal}#]]
	else
		errmsg_text = _t[[#{bold}#Oh my! It seems there was an error!
The game might still work but this is suspect, please type in your current situation and click on "Send" to send an error report to the game creator.
If you are not currently connected to the internet, please report this bug when you can on the forums at http://forums.te4.org/

]]..reason..[[#{normal}#]]
	end

	local many_errs = false
	for i = #game.dialogs, 1, -1 do local d = game.dialogs[i] if d.__CLASSNAME == "engine.dialogs.ShowErrorStack" then many_errs = true break end end

	if is_mobile then
		self._errmsg_text = errmsg_text
		self._display_errs = display_errs
		self._realpath_errfile = realpath_errfile
		self._many_errs = many_errs
		self:_buildMobileLayout()
	else
		local ok = require("engine.ui.Button").new{text=_t"Send", fct=function() self:send() end}
		local cancel = require("engine.ui.Button").new{text=_t"Close", fct=function() game:unregisterDialog(self) end}
		local cancel_all = require("engine.ui.Button").new{text=_t"Close All", fct=function()
			for i = #game.dialogs, 1, -1 do
				local d = game.dialogs[i]
				if d.__CLASSNAME == "engine.dialogs.ShowErrorStack" then
					game:unregisterDialog(d)
				end
			end
		end}

		local errmsg = Textzone.new{text=errmsg_text, width=690, auto_height=true}
		local errzone = Textzone.new{text=display_errs, width=690, height=300}
		self.what = Textbox.new{title=_t"What happened?: ", text=_t"", chars=60, max_len=1000, fct=function(text) self:send() end}

		local uis = {
			{left=0, top=0, padding_h=10, ui=errmsg},
			{left=0, top=errmsg.h + 10, padding_h=10, ui=errzone},
			{left=0, bottom=ok.h, ui=self.what},
			{left=0, bottom=0, ui=ok},
			{right=0, bottom=0, ui=cancel},
		}
		if many_errs then
			table.insert(uis, #uis, {right=cancel.w, bottom=0, ui=cancel_all})
		end

		if realpath_errfile then
			local realpath_errfile_t = Textzone.new{text=("Log saved to file (click to copy to clipboard):#LIGHT_BLUE#%s"):tformat(realpath_errfile), width=self.iw, auto_height=true, fct=function() core.key.setClipboard(realpath_errfile) game.log("File location copied to clipboard.") end}
			for i, ui in ipairs(uis) do if ui.bottom then ui.bottom = ui.bottom + realpath_errfile_t.h end end
			table.insert(uis, 1, {left=0, bottom=0, ui=realpath_errfile_t})
		end

		self:loadUI(uis)
		self:setFocus(self.what)
		self:setupUI(false, true)

		self.key:addBinds{
			EXIT = function() game:unregisterDialog(self) end,
			LUA_CONSOLE = function()
				if config.settings.cheat then
					local DebugConsole = require "engine.DebugConsole"
					game:registerDialog(DebugConsole.new())
				end
			end,
		}
	end
end

function _M:exportDiagnosticLog()
	local ok = core and core.game and core.game.exportDiagnosticLog and core.game.exportDiagnosticLog()
	if not ok then
		Dialog:simplePopup(
			_t"Diagnostic Log",
			_t"Log export is already in progress or unavailable in this environment."
		)
	end
	return ok and true or false
end

function _M:copyStack()
	if core and core.key and core.key.setClipboard then
		core.key.setClipboard(self.errs or "")
	end
	if game and game.log then
		game.log(_t"Error stack copied to clipboard.")
	end
	if self.b_copy_stack then
		local prev_w = self.b_copy_stack.w
		self.b_copy_stack.text = _t"Copied!"
		if prev_w and not self.b_copy_stack.force_w then
			self.b_copy_stack.force_w = math.max(24, prev_w - 16)
		end
		if self.b_copy_stack.generate then
			self.b_copy_stack:generate()
		end
	end
end

function _M:_buildMobileLayout()
	local content_w = math.max(1, self.iw)
	local btn_gap = 6
	local section_gap = 6
	local dp = (util and util.dp) or function(v) return v end
	local min_btn_h = self._is_android and math.max(44, math.floor(dp(44))) or nil

	local function makeBtn(text, fct)
		local b = require("engine.ui.Button").new{text=text, height=min_btn_h, fct=fct}
		if self._is_android and (b.w or 0) > content_w then
			b = require("engine.ui.Button").new{text=text, width=math.max(24, content_w - 16), height=min_btn_h, fct=fct}
		end
		return b
	end

	local ok = nil
	local b_export = nil
	local b_copy = nil
	if self._is_mobile_browser then
		-- No online report endpoint or native file chooser in the browser.
		self.what = nil
	elseif self._is_android then
		b_export = makeBtn(_t"Export / Share Diagnostic Log", function() self:exportDiagnosticLog() end)
		b_copy = makeBtn(_t"Copy Stack", function() self:copyStack() end)
		self.b_export_log = b_export
		self.b_copy_stack = b_copy
		self.what = nil
	else
		ok = require("engine.ui.Button").new{text=_t"Send", fct=function() self:send() end}
	end
	local cancel = makeBtn(_t"Close", function() game:unregisterDialog(self) end)
	self.b_close = cancel
	local cancel_all = nil
	if self._many_errs then
		cancel_all = makeBtn(_t"Close All", function()
			for i = #game.dialogs, 1, -1 do
				local d = game.dialogs[i]
				if d.__CLASSNAME == "engine.dialogs.ShowErrorStack" then
					game:unregisterDialog(d)
				end
			end
		end)
	end
	self.b_close_all = cancel_all

	local function layoutButtons(btns)
		local single_row_w = 0
		for i, b in ipairs(btns) do
			single_row_w = single_row_w + (b.w or 0) + (i > 1 and btn_gap or 0)
		end
		local btn_rows = {}
		local row_heights = {}
		local footer_btn_h = 0
		if single_row_w <= content_w then
			btn_rows[1] = btns
			local rh = 0
			for _, b in ipairs(btns) do rh = math.max(rh, b.h or 0) end
			row_heights[1] = rh
			footer_btn_h = rh
		else
			local cur_row = {}
			local cur_w = 0
			for _, b in ipairs(btns) do
				local bw = b.w or 0
				if #cur_row > 0 and (cur_w + btn_gap + bw > content_w) then
					btn_rows[#btn_rows + 1] = cur_row
					cur_row = { b }
					cur_w = bw
				else
					if #cur_row > 0 then cur_w = cur_w + btn_gap end
					cur_row[#cur_row + 1] = b
					cur_w = cur_w + bw
				end
			end
			if #cur_row > 0 then btn_rows[#btn_rows + 1] = cur_row end
			for r, row in ipairs(btn_rows) do
				local rh = 0
				for _, b in ipairs(row) do rh = math.max(rh, b.h or 0) end
				row_heights[r] = rh
				footer_btn_h = footer_btn_h + rh + (r > 1 and btn_gap or 0)
			end
		end
		return btn_rows, row_heights, footer_btn_h
	end

	local function applyTextboxParams(tb, title_text, chars)
		tb.title = title_text
		tb.size_title = title_text
		tb.title_w = nil
		tb.title_tex = nil
		tb.chars = chars
		if tb.generate then
			tb:generate()
		else
			local cw = math.max(1, tb.font_mono_w or 10)
			local tw = (title_text and #title_text > 0) and (#title_text * 8) or 0
			tb.w = tw + chars * cw + 16
		end
	end

	local function fitTextboxInPlace(max_w, orig_title)
		local est_chars = math.max(4, math.min(60, math.floor(max_w / 10)))
		if not self.what then
			self.what = Textbox.new{title=orig_title, text=_t"", chars=est_chars, max_len=1000, fct=function(text) self:send() end}
		else
			applyTextboxParams(self.what, orig_title, est_chars)
		end
		local tb = self.what
		if tb.w and tb.w > max_w then
			local char_w = math.max(1, tb.font_mono_w or 10)
			local overhead = tb.w - tb.chars * char_w
			local fit_chars = math.floor((max_w - overhead) / char_w)
			if fit_chars < 4 and orig_title ~= "" then
				applyTextboxParams(tb, "", est_chars)
				char_w = math.max(1, tb.font_mono_w or 10)
				overhead = tb.w - tb.chars * char_w
				fit_chars = math.floor((max_w - overhead) / char_w)
			end
			fit_chars = math.max(1, fit_chars)
			if fit_chars ~= tb.chars then
				applyTextboxParams(tb, tb.title or "", fit_chars)
			end
			while tb.w and tb.w > max_w and tb.chars and tb.chars > 1 do
				applyTextboxParams(tb, tb.title or "", tb.chars - 1)
			end
		end
		return tb
	end

	if not self._is_android and not self._is_mobile_browser then
		fitTextboxInPlace(content_w, _t"What happened?: ")
	end
	local errmsg = Textzone.new{text=self._errmsg_text, width=content_w, auto_height=true}

	local realpath_errfile = (not self._is_android and not self._is_mobile_browser) and self._realpath_errfile or nil
	local realpath_errfile_t = nil
	if realpath_errfile then
		realpath_errfile_t = Textzone.new{text=("Log saved to file (click to copy to clipboard):#LIGHT_BLUE#%s"):tformat(realpath_errfile), width=content_w, auto_height=true, fct=function() core.key.setClipboard(realpath_errfile) game.log("File location copied to clipboard.") end}
	end

	local show_cancel_all = (cancel_all ~= nil)
	local show_what = (not self._is_android) and (self.what ~= nil) and ((self.what.w or 0) <= content_w)
	local show_send = (not self._is_android) and (ok ~= nil)
	local show_export = self._is_android and (b_export ~= nil)
	local show_copy = self._is_android and (b_copy ~= nil)

	local btns, btn_rows, row_heights, footer_btn_h, path_h, what_bottom, bottom_reserved
	local function recomputeBottom()
		btns = {}
		if show_export and b_export then btns[#btns + 1] = b_export end
		if show_copy and b_copy then btns[#btns + 1] = b_copy end
		if show_send and ok then btns[#btns + 1] = ok end
		if show_cancel_all and cancel_all then btns[#btns + 1] = cancel_all end
		btns[#btns + 1] = cancel
		btn_rows, row_heights, footer_btn_h = layoutButtons(btns)
		path_h = realpath_errfile_t and ((realpath_errfile_t.h or 0) + 4) or 0
		what_bottom = path_h + footer_btn_h + 4
		bottom_reserved = path_h + footer_btn_h + (show_what and (4 + (self.what.h or 0)) or 0)
	end

	recomputeBottom()

	if realpath_errfile_t and ((errmsg.h or 0) + section_gap + 40 + bottom_reserved + section_gap > self.ih) then
		local max_path_h = math.max(16, math.min(realpath_errfile_t.h or 16, math.floor(self.ih * 0.16)))
		realpath_errfile_t = Textzone.new{text=("Log saved to file (click to copy to clipboard):#LIGHT_BLUE#%s"):tformat(realpath_errfile), width=content_w, height=max_path_h, scrollbar=true, fct=function() core.key.setClipboard(realpath_errfile) game.log("File location copied to clipboard.") end}
		recomputeBottom()
	end

	local min_text_budget = 24
	while (bottom_reserved > self.ih) or (bottom_reserved + section_gap + min_text_budget > self.ih) do
		if realpath_errfile_t then
			realpath_errfile_t = nil
			recomputeBottom()
		elseif show_cancel_all then
			show_cancel_all = false
			recomputeBottom()
		elseif show_what then
			show_what = false
			recomputeBottom()
		elseif show_copy then
			show_copy = false
			recomputeBottom()
		elseif show_send then
			show_send = false
			recomputeBottom()
		elseif show_export then
			show_export = false
			recomputeBottom()
		else
			break
		end
	end

	local top_avail = self.ih - bottom_reserved - (bottom_reserved > 0 and section_gap or 0)
	local errzone = nil
	local uis = {}

	if top_avail >= 30 then
		if (errmsg.h or 0) + section_gap + 16 > top_avail then
			local max_msg_h = math.max(12, math.min(errmsg.h or 12, math.floor(math.max(0, top_avail - section_gap) * 0.35)))
			errmsg = Textzone.new{text=self._errmsg_text, width=content_w, height=max_msg_h, scrollbar=true}
		end
		local err_top = (errmsg.h or 0) + section_gap
		local err_h = math.max(1, top_avail - err_top)
		errzone = Textzone.new{text=self._display_errs, width=content_w, height=err_h, scrollbar=true}
		uis[#uis + 1] = {left=0, top=0, ui=errmsg}
		uis[#uis + 1] = {left=0, top=err_top, ui=errzone}
	elseif top_avail > 0 then
		errmsg = nil
		local merged_text = (self._errmsg_text or "") .. "\n\n" .. (self._display_errs or "")
		errzone = Textzone.new{text=merged_text, width=content_w, height=top_avail, scrollbar=true}
		uis[#uis + 1] = {left=0, top=0, ui=errzone}
	else
		errmsg = nil
	end

	if show_what then
		uis[#uis + 1] = {left=0, bottom=what_bottom, ui=self.what}
	end

	self._errmsg = errmsg
	self._errzone = errzone
	self._path_zone = realpath_errfile_t
	self._mobile_buttons = btns
	self._mobile_button_rows = #btn_rows

	if #btn_rows == 1 then
		if #btns == 1 then
			uis[#uis + 1] = {right=0, bottom=path_h, ui=btns[1]}
		elseif #btns == 2 then
			uis[#uis + 1] = {left=0, bottom=path_h, ui=btns[1]}
			uis[#uis + 1] = {right=0, bottom=path_h, ui=btns[2]}
		elseif #btns == 3 then
			uis[#uis + 1] = {left=0, bottom=path_h, ui=btns[1]}
			uis[#uis + 1] = {right=(btns[3].w or 0) + btn_gap, bottom=path_h, ui=btns[2]}
			uis[#uis + 1] = {right=0, bottom=path_h, ui=btns[3]}
		else
			local bx = 0
			for idx = 1, #btns - 1 do
				uis[#uis + 1] = {left=bx, bottom=path_h, ui=btns[idx]}
				bx = bx + (btns[idx].w or 0) + btn_gap
			end
			uis[#uis + 1] = {right=0, bottom=path_h, ui=btns[#btns]}
		end
	else
		local y_from_bottom = path_h
		for r = #btn_rows, 1, -1 do
			local row = btn_rows[r]
			local bx = 0
			for idx, b in ipairs(row) do
				if #row == 2 and idx == 2 then
					uis[#uis + 1] = {right=0, bottom=y_from_bottom, ui=b}
				else
					uis[#uis + 1] = {left=bx, bottom=y_from_bottom, ui=b}
					bx = bx + (b.w or 0) + btn_gap
				end
			end
			y_from_bottom = y_from_bottom + row_heights[r] + btn_gap
		end
	end

	if realpath_errfile_t then
		table.insert(uis, 1, {left=0, bottom=0, ui=realpath_errfile_t})
	end

	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self:loadUI(uis)
	self:setFocus(show_what and self.what or cancel)
	self:setupUI(false, false)
end

function _M:reclampToSafeArea()
	local prev_iw, prev_ih = self.iw, self.ih
	if Dialog.reclampToSafeArea then
		Dialog.reclampToSafeArea(self)
	end
	if self._is_mobile and (self.iw ~= prev_iw or self.ih ~= prev_ih or self._last_layout_iw ~= self.iw or self._last_layout_ih ~= self.ih) then
		self:_buildMobileLayout()
	end
end

function _M:saveError(seen, reported)
	local f = fs.open(self.errdir.."/"..self.errmd5, "w")
	f:write(("error = %q\n"):format(self.errs))
	f:write(("seen = %s\n"):format(seen and "true" or "false"))
	f:write(("reported = %s\n"):format(reported and "true" or "false"))
	f:close()
end

function _M:send()
	local errs = self.errs_t
	for i, line in ripairs(errs) do pcall(function()
		local _, _, file = line:find("(/.*.lua):%d+")
		if file then
			local sep = fs.getPathSeparator()
			local rpath = fs.getRealPath(file)
			table.insert(errs, i+1, "      =from= "..(rpath:gsub("^.*"..sep.."game"..sep, "")))
		end
	end) end
	errs = table.concat(errs, "\n")
	print(errs)

	game:unregisterDialog(self)
	profile:sendError(self.what.text, errs)
	game.log("#YELLOW#Error report sent, thank you.")
	self:saveError(true, true)
end
