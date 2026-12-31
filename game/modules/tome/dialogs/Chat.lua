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
local Chat = require "engine.dialogs.Chat"
local VariableList = require "engine.ui.VariableList"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local ChatPortrait = require "mod.dialogs.elements.ChatPortrait"
local Map = require "engine.Map"
local Entity = require "engine.Entity"

module(..., package.seeall, class.inherit(Chat))

local function mobileDp(v)
	if util and util.dp then return util.dp(v) end
	return v
end

local function mtr(en, zh)
	local tr = (_t and _t(en)) or en
	if tr ~= en then return tr end
	if util and util.isZhHans and util.isZhHans() and zh then return zh end
	return tr
end

local function getMobileSafeArea()
	local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
		or (util and util.getSafeArea and util.getSafeArea())
		or nil
	local sx = (safe and type(safe.x) == "number") and safe.x or 0
	local sy = (safe and type(safe.y) == "number") and safe.y or 0
	local sw = (safe and type(safe.w) == "number" and safe.w > 0) and safe.w or (game and game.w) or 800
	local sh = (safe and type(safe.h) == "number" and safe.h > 0) and safe.h or (game and game.h) or 600
	return sx, sy, sw, sh
end

local function toPreviewString(v)
	if v == nil then return "" end
	if type(v) == "table" and type(v.toString) == "function" then
		return tostring(v:toString())
	end
	return tostring(v)
end

local function stripChoiceLabel(raw)
	local s = toPreviewString(raw)
	s = s:gsub("^[a-zA-Z]%)%s*", "")
	s = s:gsub("#{[^}]*}#", "")
	s = s:gsub("#[^#]*#", "")
	s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return s
end

local function truncateUtf8(s, max_chars)
	if type(s) ~= "string" or not max_chars or max_chars <= 0 then return s or "" end
	local count = 0
	local i = 1
	local len = #s
	while i <= len do
		local b = s:byte(i)
		local step = 1
		if b >= 240 then step = 4
		elseif b >= 224 then step = 3
		elseif b >= 192 then step = 2
		end
		count = count + 1
		if count > max_chars then
			return s:sub(1, i - 1) .. "..."
		end
		i = i + step
	end
	return s
end

local function getAnswerDef(self, item)
	if not (item and item.answer and self.chat and self.chat.get and self.cur_id) then return nil end
	local node = self.chat:get(self.cur_id)
	if not (node and node.answers) then return nil end
	return node.answers[item.answer]
end

local function isAnswerPreviewGated(a)
	if type(a) ~= "table" then return false end
	if type(a.on_select) == "function" then return true end
	if a.mobile_confirm_preview ~= nil and a.mobile_confirm_preview ~= false then return true end
	return false
end

function _M:init(chat, id, width)
	self.ui = "chat"
	self.force_title = ""
	self.force_min_h = 256
	self._orig_chat_width = width

	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	local w = math.max(width, game.w * 0.4)
	if mobile and game.w >= 1000 then
		local _, _, sw = getMobileSafeArea()
		local max_w = math.max(120, math.floor(sw - 40))
		w = math.min(max_w, math.max(width, math.floor(game.w * 0.45)))
	end
	Chat.init(self, chat, id, w)
	if mobile then
		self.force_width = width
	end
end

function _M:_hasMobilePreviewAnswers()
	if not (self.list and self.chat and self.chat.get and self.cur_id) then return false end
	local node = self.chat:get(self.cur_id)
	if not (node and node.answers) then return false end
	for _, item in ipairs(self.list) do
		local a = item and item.answer and node.answers[item.answer]
		if isAnswerPreviewGated(a) then
			return true
		end
	end
	return false
end

function _M:_computeMobileDialogGeometry(sw, sh)
	local pad_x = math.max(4, math.floor(mobileDp(4)))
	local max_safe_w = math.max(120, math.floor(sw - pad_x * 2))
	local left_pw = (self._player_frame and self._player_frame.w) or 160
	local right_pw = (self._npc_frame and self._npc_frame.w) or 160
	local frame_overhang = math.max(0, -(self.frame and self.frame.ox1 or 0))
		+ math.max(0, (self.frame and self.frame.ox2 or 0))
	local gap = math.max(24, math.floor(mobileDp(24)))
	local min_portrait_h = math.max(256, (self._npc_frame and self._npc_frame.h) or 0)

	if self._mobile_preview_mode then
		local target_w = math.min(max_safe_w, math.max(280, math.floor(sw * 0.88)))
		local fits = (sw >= target_w + left_pw + right_pw + frame_overhang + gap) and (sh >= min_portrait_h)
		return target_w, fits
	end

	local orig_w = self._orig_chat_width or self.force_width or 500
	local base_w = math.max(orig_w, math.floor(((game and game.w) or sw) * 0.45))
	local min_body_for_portraits = math.max(base_w, math.floor(mobileDp(600)))
	local fits = (sw >= min_body_for_portraits + left_pw + right_pw + frame_overhang + gap) and (sh >= min_portrait_h)
	if fits then
		local max_with_portraits = math.max(120, math.floor(sw - left_pw - right_pw - frame_overhang - 10))
		local target_w = math.min(max_safe_w, max_with_portraits, base_w)
		return target_w, true
	end
	local expanded_w = math.min(max_safe_w, math.max(220, math.floor(sw * 0.84)))
	return expanded_w, false
end

function _M:_applyMobileDialogWidth(target_w, sync_frame)
	if not target_w or target_w == self.w then return end
	if self.resize then
		self:resize(target_w, self.h, not sync_frame)
	else
		local border_w = math.max(0, (self.w or target_w) - (self.iw or target_w))
		self.w = target_w
		self.iw = math.max(1, target_w - border_w)
	end
end

local STANDARD_COLORS = {
	LAST = true, BLACK = true, WHITE = true, SLATE = true, ORANGE = true, RED = true,
	GREEN = true, BLUE = true, UMBER = true, LIGHT_DARK = true, LIGHT_SLATE = true,
	VIOLET = true, YELLOW = true, LIGHT_RED = true, LIGHT_GREEN = true, LIGHT_BLUE = true,
	LIGHT_UMBER = true, DARK_UMBER = true, DARK_GREY = true, GREY = true, AQUAMARINE = true,
	CADET_BLUE = true, STEEL_BLUE = true, TEAL = true, LIGHT_STEEL_BLUE = true,
	DARK_BLUE = true, ROYAL_BLUE = true, PINK = true, GOLD = true, FIREBRICK = true,
	DARK_RED = true, VERY_DARK_RED = true, CRIMSON = true, MOCCASIN = true, KHAKI = true,
	SANDY_BROWN = true, SALMON = true, DARK_ORCHID = true, ORCHID = true, PURPLE = true,
	CHOCOLATE = true, DARK_KHAKI = true, TAN = true, DARK_TAN = true, HONEYDEW = true,
	ANTIQUE_WHITE = true, OLD_LACE = true, DARK_SLATE_GRAY = true, OLIVE_DRAB = true,
	DARK_SEA_GREEN = true, YELLOW_GREEN = true, DARK_GREEN = true,
}

local function isKnownColorName(body)
	if not body:match("^[A-Z_][A-Z_][A-Z_]+$") then return false end
	if STANDARD_COLORS[body] then return true end
	if type(colors) == "table" and type(colors[body]) == "table" then return true end
	return false
end

local function isValidTagBody(body)
	if body == "{bold}" or body == "{italic}" or body == "{underline}" or body == "{normal}" then
		return true
	end
	if isKnownColorName(body) then return true end
	if body:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then
		return true
	end
	if body:match("^UID:%d+:%d$") then return true end
	local bg = body:match("^&linebg:(.+)$")
	if bg and (bg:match("^%d+$") or isKnownColorName(bg)) then return true end
	return false
end

local function sanitizeSpeakerName(s)
	if type(s) == "table" and type(s.toString) == "function" then
		s = s:toString()
	elseif type(s) ~= "string" then
		s = tostring(s or "")
	end
	if s:find("#", 1, true) then
		local ok_mc, MobileCompare = pcall(require, "mod.class.uiset.MobileCompare")
		if ok_mc and type(MobileCompare) == "table" and type(MobileCompare.sanitizePlainText) == "function" then
			s = MobileCompare.sanitizePlainText(s)
		else
			local out = {}
			local i, len = 1, #s
			while i <= len do
				local pos = s:find("#", i, true)
				if not pos then
					out[#out + 1] = s:sub(i)
					break
				end
				if pos > i then out[#out + 1] = s:sub(i, pos - 1) end
				local close = s:find("#", pos + 1, true)
				if close and isValidTagBody(s:sub(pos + 1, close - 1)) then
					i = close + 1
				else
					local prev_c = pos > 1 and s:sub(pos - 1, pos - 1) or ""
					local next_c = pos < len and s:sub(pos + 1, pos + 1) or ""
					if prev_c ~= "" and next_c ~= "" and not prev_c:match("[%s#]") and not next_c:match("[%s#]") then
						out[#out + 1] = " "
					end
					i = pos + 1
				end
			end
			s = table.concat(out)
		end
	end
	s = s:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	return s
end

local function makeSanitizedPortraitActor(actor, fallback_name)
	if type(actor) ~= "table" then return actor end
	local raw_name = (type(actor.getName) == "function" and actor:getName())
		or (actor.name and ((_t and _t(actor.name)) or actor.name))
		or fallback_name
	local clean = sanitizeSpeakerName(raw_name)
	if clean == "" then clean = fallback_name or mtr("Speaker", "对话") end
	if clean == raw_name then return actor end
	return setmetatable({
		name = clean,
		getName = function() return clean end,
	}, { __index = actor })
end

function _M:_getMobileSpeakerName()
	local npc = self._npc_portrait_actor or self.npc
	if npc then
		if type(npc.getName) == "function" then
			local n = npc:getName()
			if n and n ~= "" then
				local clean = sanitizeSpeakerName(n)
				if clean ~= "" then return clean end
			end
		end
		if npc.name and npc.name ~= "" then
			local clean = sanitizeSpeakerName((_t and _t(npc.name)) or npc.name)
			if clean ~= "" then return clean end
		end
	end
	if self._npc_frame and self._npc_frame.name and self._npc_frame.name ~= "" then
		local clean = sanitizeSpeakerName(self._npc_frame.name)
		if clean ~= "" then return clean end
	end
	return mtr("Speaker", "对话")
end

function _M:_buildMobileInlineHeader(avail_h)
	self.c_mobile_header = nil
	self.c_mobile_header_icon = nil
	if self._mobile_show_side_portraits then
		return {}, 0
	end
	-- Omit header completely on ultra-constrained heights (e.g., ih < 130)
	if avail_h < 130 then
		return {}, 0
	end
	local npc_name = self:_getMobileSpeakerName()
	local show_icon = (avail_h >= math.max(220, math.floor(mobileDp(240))))
	local header_uis = {}
	local left_x = 4
	local header_h = 0
	if show_icon then
		local icon_sz = math.min(math.floor(avail_h * 0.14), math.max(24, math.floor(mobileDp(32))))
		icon_sz = math.max(20, icon_sz)
		local npc_frame = self._npc_frame
		local icon_w = {
			w = icon_sz,
			h = icon_sz,
			can_focus = false,
			display = function(_, x, y, nb, sx, sy)
				if npc_frame and npc_frame.displayCompactIcon then
					npc_frame:displayCompactIcon(x, y, icon_sz, sx, sy)
				end
			end,
		}
		self.c_mobile_header_icon = icon_w
		header_uis[#header_uis + 1] = { left = left_x, top = 0, ui = icon_w }
		left_x = left_x + icon_sz + 8
		header_h = icon_sz
	end
	local name_w = math.max(60, (self.iw or 200) - left_x - 4)
	local name_tz = Textzone.new{
		width = name_w, height = 1, auto_height = true, can_focus = false,
		text = "#GOLD##{bold}#" .. npc_name .. "#{normal}##LAST#",
	}
	local max_name_h = show_icon and math.max(header_h, (self.font_h or 18) + 4) or math.max(18, (self.font_h or 18) + 4)
	local measured_w = (self.font and self.font.size) and (select(1, self.font:size(npc_name)) or 0) or 0
	local exceeds_budget = ((name_tz.h or 0) > max_name_h)
		or ((name_tz.max_display or 0) > max_name_h)
		or ((name_tz.max or 1) <= 1 and measured_w > name_w)
	if exceeds_budget then
		self.c_mobile_header = nil
		self.c_mobile_header_icon = nil
		return {}, 0
	end
	self.c_mobile_header = name_tz
	local name_top = show_icon and math.max(0, math.floor((header_h - (name_tz.h or 0)) * 0.5)) or 0
	header_uis[#header_uis + 1] = { left = left_x, top = name_top, ui = name_tz }
	header_h = math.max(header_h, name_top + (name_tz.h or 0))
	return header_uis, header_h + 6
end

function _M:_getMobilePreviewHint()
	return "#GREY#" .. mtr("Tap an option to preview details.", "点击左侧选项预览详情。") .. "#LAST#"
end

function _M:_getMobileConfirmLabel()
	if self._mobile_selected_item then
		local choice = truncateUtf8(stripChoiceLabel(self._mobile_selected_item.name), 24)
		if choice ~= "" then
			return mtr("Confirm: ", "确认：") .. choice
		end
	end
	return mtr("Confirm", "确认选择")
end

function _M:_syncMobileConfirmButton()
	local btn = self.b_mobile_confirm
	if not btn then return end
	local enabled = (self._mobile_selected_item ~= nil)
	btn.disabled = not enabled
	btn.text = self:_getMobileConfirmLabel()
	if btn.generate then
		btn:generate()
	end
end

function _M:_confirmMobileSelection()
	if not (self._mobile_preview_mode and self._mobile_selected_item) then return end
	local item = self._mobile_selected_item
	self._mobile_selected_item = nil
	if self.c_list then self.c_list.prevclick_item = nil end
	self:use(item)
end

function _M:_captureMobileAnswerPreview(a, item)
	local parts = {}
	if a.mobile_confirm_preview ~= nil and a.mobile_confirm_preview ~= false then
		local ptext = nil
		if type(a.mobile_confirm_preview) == "function" then
			local ok, res = pcall(a.mobile_confirm_preview, self.npc, self.player, self)
			if ok and res ~= nil then ptext = toPreviewString(res) end
		elseif type(a.mobile_confirm_preview) == "string" or type(a.mobile_confirm_preview) == "table" then
			ptext = toPreviewString(a.mobile_confirm_preview)
		end
		if ptext and ptext ~= "" then
			parts[#parts + 1] = ptext
		end
	end

	if type(a.on_select) == "function" then
		local captured = {}
		local has_game = (type(game) == "table")
		local orig_raw = has_game and rawget(game, "tooltipDisplayAtMap") or nil
		local had_orig_raw = has_game and (orig_raw ~= nil)
		if has_game then
			game.tooltipDisplayAtMap = function(g, x, y, text, ...)
				if text ~= nil then
					local s = toPreviewString(text)
					if s ~= "" then captured[#captured + 1] = s end
				end
			end
		end
		local ok = pcall(a.on_select, self.npc, self.player, self)
		if has_game then
			if had_orig_raw then
				game.tooltipDisplayAtMap = orig_raw
			else
				rawset(game, "tooltipDisplayAtMap", nil)
			end
			game.tooltip_x = nil
			game.tooltip_y = nil
		end
		if #captured > 0 then
			parts[#parts + 1] = table.concat(captured, "\n\n")
		end
	end

	if #parts > 0 then
		return table.concat(parts, "\n\n")
	end
	local label = stripChoiceLabel((item and item.name) or a[1] or "")
	if label ~= "" then
		return label
	end
	return mtr("Tap again or press Confirm to choose.", "再次点击该项或点击下方确认按钮以选择。")
end

-- Build from the original dialogue on every relayout to avoid duplicate names.
local function mobileBodyText(self)
	if self._mobile_show_side_portraits or self.c_mobile_header then return self.text end
	return self:_getMobileSpeakerName() .. "\n" .. self.text
end

function _M:_buildMobilePreviewUIs(avail_h)
	local Button = require "engine.ui.Button"
	local iw = math.max(200, self.iw or 400)

	local btn_h = math.min(math.max(44, math.floor(mobileDp(44))), math.max(32, math.floor(avail_h * 0.25)))
	local confirm_gap = (avail_h >= 120) and 8 or 4
	local confirm_target_w = math.max(120, math.min(iw - 8, math.floor(iw * 0.62)))
	self.b_mobile_confirm = Button.new{
		text = self:_getMobileConfirmLabel(),
		width = math.max(60, confirm_target_w - 16),
		height = btn_h,
		disabled = (self._mobile_selected_item == nil),
		fct = function() self:_confirmMobileSelection() end,
	}
	local confirm_actual_h = self.b_mobile_confirm.h or btn_h

	local header_uis, top_y = {}, 0
	if avail_h - confirm_actual_h - confirm_gap - 48 >= 40 then
		header_uis, top_y = self:_buildMobileInlineHeader(avail_h)
		if avail_h - top_y - confirm_gap - confirm_actual_h < 48 then
			header_uis, top_y = {}, 0
			self.c_mobile_header = nil
			self.c_mobile_header_icon = nil
		end
	else
		self.c_mobile_header = nil
		self.c_mobile_header_icon = nil
	end

	local body_h = math.max(1, avail_h - top_y - confirm_gap - confirm_actual_h)
	local col_gap = (iw >= 600) and 12 or 8
	local left_w = math.max(100, math.floor((iw - col_gap) * 0.54))
	local right_w = math.max(80, iw - col_gap - left_w)

	local desc_pad_x = math.min(8, math.floor(left_w * 0.06))
	local desc_pad_y = (body_h >= 40) and 6 or 2
	local desc_w = math.max(40, left_w - desc_pad_x * 2)
	local prev_sel = self.c_list and self.c_list.sel or 1
	local prev_click = self.c_list and self.c_list.prevclick_item or nil
	local btn_min_h = math.max(44, math.floor(mobileDp(44)))
	local btn_pad_y = math.max(8, math.floor(mobileDp(8)))
	local btn_pad_x = math.max(10, math.floor(mobileDp(10)))
	local btn_gap = math.max(6, math.floor(mobileDp(6)))
	local bypass_fn = function(item)
		return not isAnswerPreviewGated(getAnswerDef(self, item))
	end

	local probe_list = VariableList.new{
		font=self.chat.dialog_answer_font, width=left_w, max_height=body_h, min_items_shown=0,
		min_item_h=btn_min_h, item_pad_y=btn_pad_y, item_pad_x=btn_pad_x, item_gap=btn_gap, button_style=true,
		click_select=true, click_select_bypass=bypass_fn,
		list=self.list, fct=function(item) self:use(item) end, select=function(item) self:select(item) end,
	}
	local natural_list_h = probe_list.h or 0
	local gap_h = (body_h >= 40) and 8 or 2
	local content_budget = math.max(1, body_h - desc_pad_y * 2 - gap_h)
	local reserve_list_h = math.min(natural_list_h, math.max(math.min(btn_min_h, content_budget), math.floor(content_budget * 0.58)))
	local max_desc_h = math.max(1, content_budget - reserve_list_h)
	local body_text = mobileBodyText(self)
	self.c_desc = Textzone.new{has_box=false, ui="chat", font=self.chat.dialog_text_font, width=desc_w, height=1, auto_height=true, text=body_text, can_focus=false}
	if (self.c_desc.h or 0) > max_desc_h then
		self.c_desc = Textzone.new{has_box=false, ui="chat", font=self.chat.dialog_text_font, width=desc_w, height=max_desc_h, auto_height=false, scrollbar=true, text=body_text, can_focus=false}
	end
	local desc_h = math.min(self.c_desc.h or 0, content_budget)
	local desc_panel_h = math.min(body_h, desc_h + desc_pad_y * 2)
	local list_max_h = math.max(1, body_h - desc_panel_h - gap_h)
	if natural_list_h <= list_max_h and not probe_list.scrollbar then
		self.c_list = probe_list
		self.c_list.max_h = list_max_h
	else
		self.c_list = VariableList.new{
			font=self.chat.dialog_answer_font, width=left_w, max_height=list_max_h, min_items_shown=0,
			min_item_h=math.min(btn_min_h, list_max_h), item_pad_y=math.min(btn_pad_y, math.floor(list_max_h * 0.2)), item_pad_x=btn_pad_x, item_gap=btn_gap, button_style=true,
			click_select=true, click_select_bypass=bypass_fn,
			list=self.list, fct=function(item) self:use(item) end, select=function(item) self:select(item) end,
		}
	end
	if self.c_list.list and #self.c_list.list > 0 then
		self.c_list.sel = util.bound(prev_sel, 1, #self.c_list.list)
		if prev_click and self._mobile_selected_item == prev_click and self.c_list.list[self.c_list.sel] == prev_click then
			self.c_list.prevclick_item = prev_click
		end
	end
	self._mobile_list_max_h = list_max_h

	local preview_pad_x = math.min(8, math.floor(right_w * 0.06))
	local preview_pad_y = (body_h >= 40) and 6 or 2
	local preview_w = math.max(40, right_w - preview_pad_x * 2)
	local preview_h = math.max(1, body_h - preview_pad_y * 2)
	local preview_text = self._mobile_preview_text or self:_getMobilePreviewHint()
	self.c_preview = Textzone.new{
		has_box=false, ui="chat", font=self.chat.dialog_text_font,
		width=preview_w, height=preview_h, auto_height=false, scrollbar=true,
		text=preview_text,
	}

	self._mobile_preview_panels = {
		desc = { x = 0, y = top_y, w = left_w, h = desc_panel_h },
		preview = { x = left_w + col_gap, y = top_y, w = right_w, h = body_h },
	}

	local uis = {}
	for i = 1, #header_uis do
		uis[#uis + 1] = header_uis[i]
	end
	local desc_top = top_y + desc_pad_y
	local list_top = top_y + desc_panel_h + gap_h
	uis[#uis + 1] = { left = desc_pad_x, top = desc_top, ui = self.c_desc }
	uis[#uis + 1] = { left = 0, top = list_top, ui = self.c_list }
	uis[#uis + 1] = { left = left_w + col_gap + preview_pad_x, top = top_y + preview_pad_y, ui = self.c_preview }
	uis[#uis + 1] = { hcenter = 0, top = top_y + body_h + confirm_gap, ui = self.b_mobile_confirm }

	if self._mobile_show_side_portraits and self._npc_frame and self._player_frame then
		uis[#uis + 1] = { left = -self._player_frame.w + self.frame.ox1 - 5, top = self.frame.oy1 - self.iy, ui = self._player_frame, ignore_size = true }
		uis[#uis + 1] = { right = -self._npc_frame.w - self.frame.ox2 - 5, top = self.frame.oy1 - self.iy, ui = self._npc_frame, ignore_size = true }
	end
	self._mobile_content_h = top_y + body_h + confirm_gap + confirm_actual_h
	return uis
end

function _M:innerDisplayBack(x, y, nb_keyframes)
	if Chat.innerDisplayBack then
		Chat.innerDisplayBack(self, x, y, nb_keyframes)
	end
	local panels = self._mobile_preview_panels
	if not (panels and self._mobile_preview_mode and util and util.isMobileUI and util.isMobileUI()) then
		return
	end
	local dq = type(core) == "table" and core.display and core.display.drawQuad
	if not dq then return end
	local ix, iy = (self.ix or 0), (self.iy or 0)
	local function drawPanel(p, br, bg, bb, ba)
		if not p or p.w <= 0 or p.h <= 0 then return end
		local rx, ry, rw, rh = x + ix + p.x, y + iy + p.y, p.w, p.h
		dq(rx, ry, rw, rh, 16, 22, 32, 210)
		dq(rx, ry, rw, 1, br, bg, bb, ba)
		dq(rx, ry + rh - 1, rw, 1, br, bg, bb, ba)
		dq(rx, ry, 1, rh, br, bg, bb, ba)
		dq(rx + rw - 1, ry, 1, rh, br, bg, bb, ba)
	end
	drawPanel(panels.desc, 120, 140, 170, 210)
	drawPanel(panels.preview, 170, 150, 100, 220)
end

function _M:_buildMobileChatUIs(avail_h)
	if self._mobile_preview_mode then
		return self:_buildMobilePreviewUIs(avail_h)
	end
	self.c_preview = nil
	self.b_mobile_confirm = nil
	self._mobile_preview_panels = nil

	local header_uis, top_y = self:_buildMobileInlineHeader(avail_h)
	local body_avail_h = math.max(1, avail_h - top_y)

	local desc_w = math.max(80, (self.iw or 200) - 30)
	local list_w = math.max(80, self.iw or 200)
	local prev_sel = self.c_list and self.c_list.sel or 1
	local btn_min_h = math.max(44, math.floor(mobileDp(44)))
	local btn_pad_y = math.max(8, math.floor(mobileDp(8)))
	local btn_pad_x = math.max(10, math.floor(mobileDp(10)))
	local btn_gap = math.max(6, math.floor(mobileDp(6)))
	-- Probe natural answer list height first so short 2-choice dialogs (e.g. escort) do not starve c_desc
	local probe_list = VariableList.new{
		font=self.chat.dialog_answer_font, width=list_w, max_height=body_avail_h, min_items_shown=0,
		min_item_h=btn_min_h, item_pad_y=btn_pad_y, item_pad_x=btn_pad_x, item_gap=btn_gap, button_style=true,
		list=self.list, fct=function(item) self:use(item) end, select=function(item) self:select(item) end,
	}
	local natural_list_h = probe_list.h or 0
	local gap_h = (body_avail_h >= 24) and 8 or 0
	local content_budget = math.max(1, body_avail_h - gap_h)
	local reserve_list_h = math.min(natural_list_h, math.max(1, math.floor(content_budget * 0.52)))
	local max_desc_h = math.max(1, content_budget - reserve_list_h)
	local body_text = mobileBodyText(self)
	self.c_desc = Textzone.new{has_box=true, ui="chat", font=self.chat.dialog_text_font, width=desc_w, height=1, auto_height=true, text=body_text, can_focus=false}
	if (self.c_desc.h or 0) > max_desc_h then
		self.c_desc = Textzone.new{has_box=true, ui="chat", font=self.chat.dialog_text_font, width=desc_w, height=max_desc_h, auto_height=false, scrollbar=true, text=body_text, can_focus=false}
	end
	local list_max_h = math.max(1, content_budget - math.min(self.c_desc.h or 0, content_budget))
	if natural_list_h <= list_max_h and not probe_list.scrollbar then
		self.c_list = probe_list
		self.c_list.max_h = list_max_h
	else
		self.c_list = VariableList.new{
			font=self.chat.dialog_answer_font, width=list_w, max_height=list_max_h, min_items_shown=0,
			min_item_h=math.min(btn_min_h, list_max_h), item_pad_y=math.min(btn_pad_y, math.floor(list_max_h * 0.2)), item_pad_x=btn_pad_x, item_gap=btn_gap, button_style=true,
			list=self.list, fct=function(item) self:use(item) end, select=function(item) self:select(item) end,
		}
	end
	if self.c_list.list and #self.c_list.list > 0 then
		self.c_list.sel = util.bound(prev_sel, 1, #self.c_list.list)
	end
	self._mobile_list_max_h = list_max_h
	self._mobile_content_h = top_y + (self.c_desc.h or 0) + gap_h + (self.c_list.h or 0)

	local uis = {}
	for i = 1, #header_uis do
		uis[#uis + 1] = header_uis[i]
	end
	uis[#uis + 1] = { hcenter = 0, top = top_y, ui = self.c_desc }
	uis[#uis + 1] = { right = 0, top = top_y + (self.c_desc.h or 0) + gap_h, ui = self.c_list }
	if self._mobile_show_side_portraits and self._npc_frame and self._player_frame then
		uis[#uis + 1] = { left = -self._player_frame.w + self.frame.ox1 - 5, top = self.frame.oy1 - self.iy, ui = self._player_frame, ignore_size = true }
		uis[#uis + 1] = { right = -self._npc_frame.w - self.frame.ox2 - 5, top = self.frame.oy1 - self.iy, ui = self._npc_frame, ignore_size = true }
	end
	return uis
end

function _M:select(item)
	if not (util and util.isMobileUI and util.isMobileUI()) or not self._mobile_preview_mode then
		return Chat.select(self, item)
	end
	if not item then return end
	local a = getAnswerDef(self, item)
	if not a or not isAnswerPreviewGated(a) then
		self._mobile_selected_item = nil
		self._mobile_preview_text = nil
		if self.c_preview then
			self.c_preview.text = self:_getMobilePreviewHint()
			self.c_preview.scroll_inertia = 0
			if self.c_preview.generate then
				self.c_preview:generate()
			end
		end
		self:_syncMobileConfirmButton()
		return
	end
	self._mobile_selected_item = item
	self._mobile_preview_cache = self._mobile_preview_cache or {}
	local preview = self._mobile_preview_cache[a]
	if preview == nil then
		preview = self:_captureMobileAnswerPreview(a, item)
		self._mobile_preview_cache[a] = preview
	end
	self._mobile_preview_text = preview
	if self.c_preview then
		self.c_preview.text = tostring(preview)
		self.c_preview.scroll_inertia = 0
		if self.c_preview.generate then
			self.c_preview:generate()
		end
	end
	self:_syncMobileConfirmButton()
end

function _M:regen()
	self._mobile_preview_cache = nil
	self._mobile_selected_item = nil
	self._mobile_preview_text = nil
	if self.c_list then self.c_list.prevclick_item = nil end
	return Chat.regen(self)
end

function _M:reclampToSafeArea()
	if Chat.reclampToSafeArea then
		Chat.reclampToSafeArea(self)
	end
	if util and util.isMobileUI and util.isMobileUI() and self._npc_frame and self._player_frame then
		local sx, sy, sw, sh = getMobileSafeArea()
		local target_w, fits_portraits = self:_computeMobileDialogGeometry(sw, sh)
		local portraits_changed = (fits_portraits ~= self._mobile_show_side_portraits)
		local width_changed = (target_w ~= self.w and sw ~= self._last_mobile_sw)
		if portraits_changed or width_changed then
			self._mobile_show_side_portraits = fits_portraits
			local target_h = self.h or 256
			if fits_portraits then
				local back = self.getUITexture and self:getUITexture("ui/portrait_frame_back.png") or nil
				local back_h = (back and back.h) or (self._npc_frame and self._npc_frame.h) or 256
				local frameh = -((self.frame and self.frame.oy1) or 0) + ((self.frame and self.frame.oy2) or 0)
				if target_h + frameh < back_h then
					target_h = back_h - frameh
				elseif target_h + frameh > back_h then
					if target_h + frameh < back_h + 16 then target_h = back_h - frameh + 16
					elseif target_h + frameh < back_h + 32 then target_h = back_h - frameh + 32
					elseif target_h + frameh < back_h + 48 then target_h = back_h - frameh + 48
					elseif target_h + frameh < back_h + 64 then target_h = back_h - frameh + 64
					elseif target_h + frameh < back_h + 80 then target_h = back_h - frameh + 80
					end
				end
				local pad_y = math.max(4, math.floor(mobileDp(4)))
				target_h = math.min(target_h, math.max(1, math.floor(sh - pad_y * 2)))
				self.force_y = sy + math.max(0, sh - target_h - 20)
			else
				self.force_y = sy + math.floor((sh - target_h) / 2)
			end
			self.force_x = sx + math.floor((sw - target_w) / 2)
			self._desired_force_x = self.force_x
			self._desired_force_y = self.force_y
			if self._auto_resize_y and self._base_desired_h then
				self._base_desired_h = math.max(self._base_desired_h, math.floor(target_h))
			end
			if self.resize then
				self:resize(target_w, target_h, false)
			else
				local border_w = math.max(0, (self.w or target_w) - (self.iw or target_w))
				local border_h = math.max(0, (self.h or target_h) - (self.ih or target_h))
				self.w, self.h = target_w, target_h
				self.iw = math.max(1, target_w - border_w)
				self.ih = math.max(1, target_h - border_h)
			end
		end
		local content_h = self._mobile_content_h or (((self.c_desc and self.c_desc.h) or 0) + 8 + ((self.c_list and self.c_list.h) or 0))
		local needs_rebuild = portraits_changed
			or width_changed
			or (self.iw ~= self._last_mobile_iw)
			or (sh ~= self._last_mobile_sh)
			or (self.ih and content_h > self.ih)
		if needs_rebuild then
			local avail_h = math.max(1, math.min(self.ih or sh, math.floor(sh * 0.85)))
			self._last_mobile_iw = self.iw
			self._last_mobile_ih = self.ih
			self._last_mobile_sw = sw
			self._last_mobile_sh = sh
			local uis = self:_buildMobileChatUIs(avail_h)
			self:loadUI(uis)
			self:setFocus(self.c_list)
			if self._layoutUIs then self:_layoutUIs(3, true) end
			if self._mobile_show_side_portraits then
				self._npc_frame:adjustHeight(self.h)
				self._player_frame:adjustHeight(self.h)
			end
		end
	end
end

function _M:makeUI()
	local mobile = util and util.isMobileUI and util.isMobileUI() or false
	local uis
	local npc_actor = self:getActorPortraitFull(self.chat.npc_force_display_entity or self.npc.chat_display_entity or self.npc)
	local player_actor = self:getActorPortraitFull(self.chat.player_force_display_entity or self.player.chat_display_entity or self.player)
	self._npc_portrait_actor = npc_actor
	local portrait_npc = mobile and makeSanitizedPortraitActor(npc_actor, mtr("Speaker", "对话")) or npc_actor
	local portrait_player = mobile and makeSanitizedPortraitActor(player_actor, mtr("Player", "玩家")) or player_actor
	local npc_frame = ChatPortrait.new{ui="chat", side="right", actor=portrait_npc}
	local player_frame = ChatPortrait.new{ui="chat", side="left", actor=portrait_player}
	self._npc_frame = npc_frame
	self._player_frame = player_frame
	local mobile_sw, mobile_sh, mobile_sx, mobile_sy = nil, nil, 0, 0
	if mobile then
		self._mobile_preview_mode = self:_hasMobilePreviewAnswers()
		self._mobile_preview_cache = {}
		self._mobile_selected_item = nil
		self._mobile_preview_text = nil
		mobile_sx, mobile_sy, mobile_sw, mobile_sh = getMobileSafeArea()
		local target_w, fits_portraits = self:_computeMobileDialogGeometry(mobile_sw, mobile_sh)
		self._mobile_show_side_portraits = fits_portraits
		self:_applyMobileDialogWidth(target_w)
		local avail_h = math.min(math.max(1, mobile_sh - 24), math.max(160, math.floor(mobile_sh * 0.82)))
		uis = self:_buildMobileChatUIs(avail_h)
	else
		self._mobile_preview_mode = false
		self._mobile_show_side_portraits = true
		self._mobile_preview_panels = nil
		self.c_desc = Textzone.new{has_box=true, ui="chat", font=self.chat.dialog_text_font, width=self.iw - 30, height=1, auto_height=true, text=self.text, can_focus=false}
		self.c_list = VariableList.new{font=self.chat.dialog_answer_font, width=self.iw, max_height=game.h * 0.70 - self.c_desc.h, list=self.list, fct=function(item) self:use(item) end, select=function(item) self:select(item) end}
		uis = {
			{hcenter=0, top=-12, ui=self.c_desc},
			{right=0, bottom=0, ui=self.c_list},
			{left=-player_frame.w+self.frame.ox1-5, top=self.frame.oy1-self.iy, ui=player_frame, ignore_size=true},
			{right=-npc_frame.w-self.frame.ox2-5, top=self.frame.oy1-self.iy, ui=npc_frame, ignore_size=true},
		}
	end

	-- Only for size info
	local back = self:getUITexture("ui/portrait_frame_back.png")

	self:loadUI(uis)
	self:setFocus(self.c_list)
	self:setupUI(false, true, function(w, h)
		local frameh = -self.frame.oy1 + self.frame.oy2
		if not mobile or self._mobile_show_side_portraits then
			-- Ensure minimal height
			if h + frameh < back.h then h = back.h - frameh end
			-- Ensure if it's too big but too small to not have the down deco, to increase it a it
			if h + frameh > back.h then
				if h + frameh < back.h + 16 then h = back.h - frameh + 16
				elseif h + frameh < back.h + 32 then h = back.h - frameh + 32
				elseif h + frameh < back.h + 48 then h = back.h - frameh + 48
				elseif h + frameh < back.h + 64 then h = back.h - frameh + 64
				elseif h + frameh < back.h + 80 then h = back.h - frameh + 80
				end
			end
		end

		if mobile then
			self.force_x = mobile_sx + math.floor((mobile_sw - w) / 2)
			if self._mobile_show_side_portraits then
				self.force_y = mobile_sy + mobile_sh - h - 20
			else
				self.force_y = mobile_sy + math.floor((mobile_sh - h) / 2)
			end
		else
			self.force_x = game.w / 2 - w / 2
			self.force_y = game.h - h - 20
		end
		return w, h
	end)
	if mobile then
		self._last_mobile_iw = self.iw
		self._last_mobile_ih = self.ih
		self._last_mobile_sw = mobile_sw
		self._last_mobile_sh = mobile_sh
		if self.ih and self._mobile_content_h and self._mobile_content_h > self.ih then
			local rebuild_uis = self:_buildMobileChatUIs(self.ih)
			self:loadUI(rebuild_uis)
			self:setFocus(self.c_list)
			if self._layoutUIs then self:_layoutUIs(3, false) end
		end
	end
	if not mobile or self._mobile_show_side_portraits then
		npc_frame:adjustHeight(self.h)
		player_frame:adjustHeight(self.h)
	end
end

function _M:getActorPortraitFull(actor)
	local e = self:getActorPortrait(actor)
	if e.image and (e.image:find("talents/") or e.image:find("effects/")) then
		e = Entity.new{name=e.name, image=e.image, chat_portrait_background="ui/chat_talents_bg.png", chat_portrait_size=0.75}
	end
	return e
end

function _M:getActorPortrait(actor)
	local actor = actor.replace_display or actor
	
	-- Moddable tiles are already portrait sized
	if actor.moddable_tile and Map.tiles.no_moddable_tiles then return actor end

	-- No image at all ?
	if not actor.image then
		-- By any chance are we running a talent ?
		if self.player.getCurrentTalent and self.player:getCurrentTalent() then
			local t = self.player:getTalentFromId(self.player:getCurrentTalent())
			if t then
				local image = t.image or "portrait/unknown.png"
				if image:find("^talents/") and fs.exists("/data/gfx/shockbolt/"..image:gsub("^talents/", "portrait/")) then
					image = image:gsub("^talents/", "portrait/")
				end
				return Entity.new{name=t.name, image=image, chat_ignore_margins=true}
			else
				return Entity.new{name=actor.name, image="portrait/unknown.png", chat_ignore_margins=true}
			end
		else
			return Entity.new{name=actor.name, image="portrait/unknown.png", chat_ignore_margins=true}
		end
	end

	-- No need for anything special
	if actor.image:find("^portrait/") then return actor end

	-- A class sprite can represent many ancestries. Prefer the player's
	-- matching dialogue portrait when the active pack supplies one.
	if actor == self.player and Map.tiles and Map.tiles.actorImage then
		local image = Map.tiles.actorImage(actor, true)
		if image then return Entity.new{name=actor.name, image=image} end
	end

	-- Find the portrait
	local pfx = (Map.tiles and Map.tiles.prefix) or "/data/gfx/shockbolt/"
	local function has_portrait(rel)
		return fs.exists(pfx..rel) or fs.exists("/data/gfx/shockbolt/"..rel)
	end
	if actor.isClassName and actor:isClassName("engine.Grid") and (actor.add_mos or actor.add_displays) then
		-- First one to have a portrait
		for i, mo in ripairs(actor.add_displays or {}) do
			if mo.image:find("^terrain/") and has_portrait(mo.image:gsub("^terrain/", "portrait/")) then
				return Entity.new{name=actor.name, image=mo.image:gsub("^terrain/", "portrait/")}
			end
		end
		for i, mo in ripairs(actor.add_mos or {}) do
			if mo.image:find("^terrain/") and has_portrait(mo.image:gsub("^terrain/", "portrait/")) then
				return Entity.new{name=actor.name, image=mo.image:gsub("^terrain/", "portrait/")}
			end
		end
		-- If not, first one
		if actor.add_displays then local mo = actor.add_displays[#actor.add_displays]
			if mo then return Entity.new{name=actor.name, image=mo.image} end
		end
		if actor.add_mos then local mo = actor.add_mos[#actor.add_mos]
			if mo then return Entity.new{name=actor.name, image=mo.image} end
		end
		-- If not, the terrain itself (how? we checked for one of add_mos & add_displays but heh)
		if actor.image:find("^terrain/") and has_portrait(actor.image:gsub("^terrain/", "portrait/")) then
			return Entity.new{name=actor.name, image=actor.image:gsub("^terrain/", "portrait/")}
		end
	elseif actor.image == "invis.png" and actor.add_mos and actor.add_mos[1] and actor.add_mos[1].image and actor.add_mos[1].image:find("^npc/") and has_portrait(actor.add_mos[1].image:gsub("^npc/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.add_mos[1].image:gsub("^npc/", "portrait/")}
	elseif actor.image:find("^npc/") and has_portrait(actor.image:gsub("^npc/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^npc/", "portrait/")}
	elseif actor.image:find("^player/") and has_portrait(actor.image:gsub("^player/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^player/", "portrait/")}
	elseif actor.image:find("^object/") and has_portrait(actor.image:gsub("^object/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^object/", "portrait/")}
	elseif actor.image:find("^object/artifact/") and has_portrait(actor.image:gsub("^object/artifact/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^object/artifact/", "portrait/")}
	elseif actor.image:find("^talents/") and has_portrait(actor.image:gsub("^talents/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^talents/", "portrait/")}
	elseif actor.image:find("^faction/") and has_portrait(actor.image:gsub("^faction/", "portrait/")) then
		return Entity.new{name=actor.name, image=actor.image:gsub("^faction/", "portrait/")}
	end

	-- Last resort, use it as it is
	return actor
end
