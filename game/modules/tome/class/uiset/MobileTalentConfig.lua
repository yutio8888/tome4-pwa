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

--- Shared mobile talent Auto/Confirm menu and unambiguous hotkey slot-badge helpers
-- for UseTalents and MobileHotkeyPicker (Batch 88).
--
-- Invariants:
--   - Preserves 12-slot logical hotkey save storage (slots 1..12*nb_hotkey_pages).
--   - Never mutates save indices when rendering Batch 78 expanded 16/18/20/24 HUD views.
--   - Single-tap immediate-apply Auto/Confirm listPopup (zero extra [Done] tap).
--   - ASCII-safe English markers ('*', '|') and zh_hans markers ('★', '·') (zero tofu).
--   - Filters desktop-only Left/Middle mouse binds, desktop Hotkey N rows, and offline Link in chat,
--     while preserving legacy mouse-binding cleanup when present on imported desktop saves
--     and paired UseTalents:generate / UseTalents:use third-party mod hooks.
-- @module mod.class.uiset.MobileTalentConfig
local _M = {}

local function isZh()
	return (util and util.isZhHans and util.isZhHans()) and true or false
end

local function mtr(en, zh)
	if zh and isZh() then return zh end
	return (_t and _t(en)) or en
end

_M.AUTO_MODE_ENTRIES = {
	{
		mode = 1,
		compact_en = "Avail",
		compact_zh = "即用",
		short_en = "When available",
		short_zh = "冷却完毕即用",
		en = "Auto-use when available",
		zh = "自动施放：冷却完毕即用",
	},
	{
		mode = 2,
		compact_en = "NoFoe",
		compact_zh = "无敌",
		short_en = "When no enemies visible",
		short_zh = "无敌可见时",
		en = "Auto-use when no enemies are visible",
		zh = "自动施放：视野内无敌人时",
	},
	{
		mode = 3,
		compact_en = "Foe",
		compact_zh = "见敌",
		short_en = "When enemies visible",
		short_zh = "发现敌人时",
		en = "Auto-use when enemies are visible",
		zh = "自动施放：视野内有敌人时",
	},
	{
		mode = 4,
		compact_en = "Adj",
		compact_zh = "相邻",
		short_en = "When enemies visible & adjacent",
		short_zh = "敌人相邻时",
		en = "Auto-use when enemies are visible and adjacent",
		zh = "自动施放：敌人相邻时",
	},
	{
		mode = 5,
		compact_en = "OOC",
		compact_zh = "脱战",
		short_en = "When out of combat",
		short_zh = "脱战时",
		en = "Auto-use when out of combat",
		zh = "自动施放：脱战时",
	},
}

local function queryActorPartyStatus(actor)
	if not (game and game.party) then return "no_party" end
	if type(game.party.hasMember) == "function" then
		local ok, has = pcall(game.party.hasMember, game.party, actor)
		if not ok then return "error" end
		return has and "member" or "not_member"
	end
	if type(game.party.members) == "table" then
		return game.party.members[actor] and "member" or "not_member"
	end
	return "no_party"
end

--- Snapshot actor/party/player context when opening a talent dialog or menu.
function _M.captureActorContext(actor, opts)
	local ctx = {}
	if type(opts) == "table" then
		for k, v in pairs(opts) do ctx[k] = v end
	end
	if ctx.orig_game_player == nil and game and game.player ~= nil then
		ctx.orig_game_player = game.player
	end
	if ctx.was_player == nil then
		ctx.was_player = (actor ~= nil and game and game.player == actor) and true or false
	end
	local st = queryActorPartyStatus(actor)
	if ctx.was_in_party == nil then
		ctx.was_in_party = (st == "member")
	end
	if ctx.party_capture_failed == nil then
		ctx.party_capture_failed = (st == "error")
	end
	return ctx
end

--- Validate that an actor is alive and still the live target before mutating hotkey/talent config.
-- Fails closed on:
--   - nil/non-table actor or `actor.dead`
--   - `party_capture_failed` (initial Party:hasMember lookup threw)
--   - `was_player` when `game.player ~= actor` (including cleared `game.player == nil`)
--   - captured `orig_game_player ~= nil` when `game.player` changed or became `nil`
--   - live `Party:hasMember` throwing (`"error"`)
--   - `game.party` present and actor is not a member (whenever `was_in_party` or `not was_player`)
function _M.isActorLiveForMutation(actor, opts)
	if type(actor) ~= "table" or actor.dead then
		return false
	end
	opts = opts or {}
	if opts.party_capture_failed then
		return false
	end
	local cur_gp = (game and game.player) or nil
	if opts.was_player then
		if cur_gp ~= actor then return false end
	end
	if opts.orig_game_player ~= nil then
		if cur_gp ~= opts.orig_game_player then return false end
	end
	local st = queryActorPartyStatus(actor)
	if st == "error" then
		return false
	elseif st == "member" or st == "not_member" then
		if opts.was_in_party or not opts.was_player then
			if st ~= "member" then return false end
		end
	elseif cur_gp ~= nil and cur_gp ~= actor then
		if not (opts.orig_game_player ~= nil and opts.was_player == false) then
			return false
		end
	end
	return true
end

--- Query live HUD hotbar view info if available (safe fallback: per_view = 12).
function _M.getHotbarViewInfo(player)
	local uiset = game and game.uiset
	if uiset and type(uiset._getHotbarViewInfo) == "function" then
		local ok, info = pcall(uiset._getHotbarViewInfo, uiset, player)
		if ok and type(info) == "table" and type(info.per_view) == "number" and info.per_view >= 1 then
			local per_view = math.floor(info.per_view)
			local is_expanded = (per_view > 12) and (info.is_expanded ~= false)
			return per_view, is_expanded, info
		end
	end
	return 12, false, nil
end

--- Compute view index and 1-based position within that view for a 1-based logical slot.
function _M.getSlotViewCoords(slot, player)
	slot = math.max(1, math.floor(tonumber(slot) or 1))
	local per_view, is_expanded = _M.getHotbarViewInfo(player)
	if is_expanded then
		local view = math.floor((slot - 1) / per_view) + 1
		local pos = ((slot - 1) % per_view) + 1
		return view, pos, per_view, true
	end
	local page = math.floor((slot - 1) / 12) + 1
	local pos = ((slot - 1) % 12) + 1
	return page, pos, 12, false
end

--- Compact badge for grid corners & narrow list columns.
-- Standard 12-slot: "2-5" (page 2, slot 5).
-- Expanded 16/18/20/24-slot (Batch 78): "S17" (unambiguous absolute logical slot, no literal '#').
function _M.formatSlotBadge(slot, player)
	slot = math.max(1, math.floor(tonumber(slot) or 1))
	local page, pos, _, is_expanded = _M.getSlotViewCoords(slot, player)
	if is_expanded then
		return ("S%d"):format(slot)
	end
	return ("%d-%d"):format(page, pos)
end

--- Full unambiguous slot header clarifying both view/page and logical slot index.
-- Standard 12-slot: "Slot 2-5 [17]" (localized in zh_hans).
-- Expanded 16/18/20/24-slot: "View 2-1 [17]" (localized in zh_hans).
function _M.formatSlotHeader(slot, player)
	slot = math.max(1, math.floor(tonumber(slot) or 1))
	local view, pos, _, is_expanded = _M.getSlotViewCoords(slot, player)
	if is_expanded then
		return mtr("View %d-%d [%d]", "视图 %d-%d [%d]"):format(view, pos, slot)
	end
	return mtr("Slot %d-%d [%d]", "槽位 %d-%d [%d]"):format(view, pos, slot)
end

--- Format picker dialog title cleanly while keeping standard 12-slot titles intact
-- and clarifying Batch 78 expanded view+slot headers when per_view > 12.
function _M.formatPickerTitle(slot, player, explicit_title)
	slot = math.max(1, math.floor(tonumber(slot) or 1))
	local _, is_expanded = _M.getHotbarViewInfo(player)
	if not is_expanded then
		return explicit_title or (mtr("Hotkey Slot %d", "技能槽 %d"):format(slot))
	end
	local hdr = _M.formatSlotHeader(slot, player)
	if not explicit_title or explicit_title == "" then
		return hdr
	end
	local s = tostring(explicit_title)
	if s == ("Hotkey Slot %d"):format(slot) or s == ("技能槽 %d"):format(slot) then
		return hdr
	end
	if s:find(("[%d]"):format(slot), 1, true) and (s:find("View ", 1, true) or s:find("视图 ", 1, true)) then
		return s
	end
	if s == ("Bind talent or item to slot %d"):format(slot) then
		return ("Bind to %s"):format(hdr)
	end
	if s == ("绑定技能或物品到槽位 %d"):format(slot) then
		return ("绑定到 %s"):format(hdr)
	end
	return s .. " - " .. hdr
end

--- Format one-line Auto-Use & Confirm status summary for detail headers.
-- Uses ASCII '|' in English (zero tofu) and '·' in zh_hans.
function _M.formatTalentAutoConfirmLine(actor, tid, t, compact)
	if not (actor and tid and t) then return nil end
	local auto_mode = (type(actor.isTalentAuto) == "function") and actor:isTalentAuto(t) or nil
	local confirm_on = (type(actor.isTalentConfirmable) == "function") and actor:isTalentConfirmable(t) or false
	local auto_txt
	local entry = auto_mode and _M.AUTO_MODE_ENTRIES[auto_mode] or nil
	if entry then
		local mode_lbl = compact and mtr(entry.compact_en, entry.compact_zh) or mtr(entry.short_en, entry.short_zh)
		if compact then
			auto_txt = mtr("Auto:%s", "自动:%s"):format("#LIGHT_GREEN#" .. mode_lbl .. "#LAST#")
		else
			auto_txt = mtr("Auto: #LIGHT_GREEN#%s#LAST#", "自动：#LIGHT_GREEN#%s#LAST#"):format(mode_lbl)
		end
	else
		if compact then
			auto_txt = mtr("Auto:#GREY#Off#LAST#", "自动:#GREY#关#LAST#")
		else
			auto_txt = mtr("Auto: #GREY#Off#LAST#", "自动：#GREY#关#LAST#")
		end
	end
	local conf_txt
	if compact then
		conf_txt = confirm_on
			and mtr("Conf:#YELLOW#On#LAST#", "确认:#YELLOW#开#LAST#")
			or mtr("Conf:#GREY#Off#LAST#", "确认:#GREY#关#LAST#")
	else
		conf_txt = confirm_on
			and mtr("Confirm: #YELLOW#On#LAST#", "确认：#YELLOW#开#LAST#")
			or mtr("Confirm: #GREY#Off#LAST#", "确认：#GREY#关#LAST#")
	end
	local sep = compact and (isZh() and " " or " | ") or (isZh() and " · " or " | ")
	return auto_txt .. sep .. conf_txt
end

local function isDesktopOnlyMenuEntry(entry)
	if type(entry) ~= "table" then return true end
	local w = entry.what
	if type(w) == "number" then return true end
	if w == "left" or w == "middle" or w == "chat-link" then return true end
	local raw_name = tostring(entry.name or ""):gsub("#[^#]*#", "")
	if raw_name == "Link in chat" or raw_name == "在聊天中链接" then return true end
	if raw_name:find("left mouse click", 1, true) or raw_name:find("middle mouse click", 1, true) then
		return true
	end
	if raw_name:match("^Hotkey %d+$") then return true end
	return false
end

--- Build the clean mobile Auto/Confirm menu entries for a non-passive talent.
-- Exposed for direct inspection/testing as well as openTalentConfigMenu().
function _M.buildTalentConfigMenu(opts)
	opts = opts or {}
	local actor = opts.actor
	local tid = opts.tid
	local t = opts.talent or (actor and tid and type(actor.getTalentFromId) == "function" and actor:getTalentFromId(tid)) or nil
	if not (actor and tid and t) or t.mode == "passive" then
		return nil
	end

	local active_mark = isZh() and "★ " or "* "
	local list = {}

	local confirm_on = (type(actor.isTalentConfirmable) == "function") and actor:isTalentConfirmable(t) or false
	if confirm_on then
		list[#list + 1] = {
			name = "#YELLOW#" .. active_mark .. mtr("Disable talent confirmation", "关闭施放前确认") .. "#LAST#",
			what = "unset-confirm",
			is_active = true,
		}
	else
		list[#list + 1] = {
			name = mtr("Request confirmation before using this talent", "施放此技能前要求确认"),
			what = "set-confirm",
			is_active = false,
		}
	end

	local automode = (type(actor.isTalentAuto) == "function") and actor:isTalentAuto(t) or nil
	for i = 1, #_M.AUTO_MODE_ENTRIES do
		local ae = _M.AUTO_MODE_ENTRIES[i]
		local active = (automode == ae.mode)
		local label = mtr(ae.en, ae.zh)
		list[#list + 1] = {
			name = active
				and ("#YELLOW#" .. active_mark .. label .. mtr(" (Active - tap to disable)", "（当前启用，点击关闭）") .. "#LAST#")
				or label,
			what = active and "auto-dis" or ("auto-en-" .. ae.mode),
			mode = ae.mode,
			is_active = active,
		}
	end

	-- Explicit "Disable auto-use" option whenever an auto-use mode is currently enabled
	if automode and _M.AUTO_MODE_ENTRIES[automode] then
		list[#list + 1] = {
			name = mtr("#YELLOW#Disable auto-use#LAST#", "#YELLOW#关闭自动施放#LAST#"),
			what = "auto-dis",
			is_active = false,
		}
	end

	-- Legacy desktop mouse-binding cleanup ONLY when actually bound on an imported save
	local has_left = (actor.auto_shoot_talent == tid)
	local has_mid = (actor.auto_shoot_midclick_talent == tid)
	if has_left or has_mid then
		local lbl
		if has_left and has_mid then
			lbl = mtr("Clear legacy mouse bindings (Left & Middle)", "清除旧版鼠标绑定（左键与中键）")
		elseif has_left then
			lbl = mtr("Clear legacy left-click binding", "清除旧版左键绑定")
		else
			lbl = mtr("Clear legacy middle-click binding", "清除旧版中键绑定")
		end
		list[#list + 1] = {
			name = lbl,
			what = "clear-legacy-mouse",
		}
	end

	-- Allow third-party addons to extend via paired UseTalents:generate / UseTalents:use hooks,
	-- while filtering out any desktop-only entries (Hotkey N, Left/Middle mouse, offline Link in chat).
	local hook_host = opts.hook_host
	if hook_host and type(hook_host.triggerHook) == "function" then
		pcall(hook_host.triggerHook, hook_host, { "UseTalents:generate", actor = actor, talent = t, menu = list })
	end

	local clean = {}
	for i = 1, #list do
		local entry = list[i]
		if not isDesktopOnlyMenuEntry(entry) then
			clean[#clean + 1] = entry
		end
	end
	return clean
end

local function invokeGuardedCheckSetTalentAuto(actor, tid, en, mode, live_opts, choice)
	local Dialog = require "engine.ui.Dialog"
	local orig_long = Dialog.yesnoLongPopup
	local orig_short = Dialog.yesnoPopup
	local deferred_opened = false

	local function wrapCallback(fct)
		if type(fct) ~= "function" then return fct end
		return function(ret, ...)
			if ret and not _M.isActorLiveForMutation(actor, live_opts) then
				return
			end
			local res = fct(ret, ...)
			if ret and _M.isActorLiveForMutation(actor, live_opts) then
				actor.changed = true
				if type(live_opts.on_changed) == "function" then
					pcall(live_opts.on_changed, choice)
				end
			end
			return res
		end
	end

	if type(orig_long) == "function" then
		Dialog.yesnoLongPopup = function(dself, title, text, w, fct, ...)
			deferred_opened = true
			return orig_long(dself, title, text, w, wrapCallback(fct), ...)
		end
	end
	if type(orig_short) == "function" then
		Dialog.yesnoPopup = function(dself, title, text, fct, ...)
			deferred_opened = true
			return orig_short(dself, title, text, wrapCallback(fct), ...)
		end
	end

	local ok, err = pcall(actor.checkSetTalentAuto, actor, tid, en, mode)
	Dialog.yesnoLongPopup = orig_long
	Dialog.yesnoPopup = orig_short
	if not ok then
		error(err)
	end
	return deferred_opened
end

--- Apply a chosen menu entry immediately (single-tap contract).
function _M.applyTalentConfigChoice(opts, choice)
	if not (opts and choice) then return false end
	local actor = opts.actor
	local live_opts = _M.captureActorContext(actor, opts)
	if not _M.isActorLiveForMutation(actor, live_opts) then return false end
	local tid = live_opts.tid
	local t = live_opts.talent or (actor and tid and type(actor.getTalentFromId) == "function" and actor:getTalentFromId(tid)) or nil
	if not (actor and tid and t) then return false end

	local w = choice.what
	local deferred_auto = false
	if w == "set-confirm" then
		if type(actor.setTalentConfirmable) == "function" then
			actor:setTalentConfirmable(tid, true)
		end
	elseif w == "unset-confirm" then
		if type(actor.setTalentConfirmable) == "function" then
			actor:setTalentConfirmable(tid, false)
		end
	elseif w == "auto-dis" then
		if type(actor.checkSetTalentAuto) == "function" then
			deferred_auto = invokeGuardedCheckSetTalentAuto(actor, tid, false, nil, live_opts, choice)
		end
	elseif w == "auto-en-1" or w == "auto-en-2" or w == "auto-en-3" or w == "auto-en-4" or w == "auto-en-5" then
		local mode = choice.mode or tonumber(w:sub(9))
		if mode and type(actor.checkSetTalentAuto) == "function" then
			deferred_auto = invokeGuardedCheckSetTalentAuto(actor, tid, true, mode, live_opts, choice)
		end
	elseif w == "clear-legacy-mouse" then
		if actor.auto_shoot_talent == tid then actor.auto_shoot_talent = nil end
		if actor.auto_shoot_midclick_talent == tid then actor.auto_shoot_midclick_talent = nil end
	else
		local hook_host = live_opts.hook_host
		if hook_host and type(hook_host.triggerHook) == "function" then
			pcall(hook_host.triggerHook, hook_host, {
				"UseTalents:use",
				what = w,
				actor = actor,
				talent = t,
				item = live_opts.item,
			})
		end
	end

	if not deferred_auto then
		actor.changed = true
		if type(live_opts.on_changed) == "function" then
			live_opts.on_changed(choice)
		end
	end
	return true
end

--- Open the clean single-tap mobile Auto/Confirm listPopup (1 tap to apply & return).
function _M.openTalentConfigMenu(opts)
	opts = opts or {}
	local actor = opts.actor
	local call_opts = _M.captureActorContext(actor, opts)
	if not _M.isActorLiveForMutation(actor, call_opts) then
		return nil
	end
	local tid = call_opts.tid
	local t = call_opts.talent or (actor and tid and type(actor.getTalentFromId) == "function" and actor:getTalentFromId(tid)) or nil
	if not (actor and tid and t) or t.mode == "passive" then
		return nil
	end

	local list = _M.buildTalentConfigMenu(call_opts)
	if not list or #list == 0 then return nil end

	local Dialog = require "engine.ui.Dialog"
	local tname = tostring(t.name or tid):gsub("#[^#]*#", "")
	local title = mtr("Configure: %s", "技能设置：%s"):format(tname)
	local prompt = mtr("Tap an option to apply immediately:", "点击选项立即生效并返回：")
	local dp_fn = (util and util.dp) or function(v) return v end
	local pw = math.max(320, math.floor(dp_fn(360)))
	local ph = math.max(300, math.floor(dp_fn(360)))

	return Dialog:listPopup(title, prompt, list, pw, ph, function(choice)
		if not choice then return end
		_M.applyTalentConfigChoice(call_opts, choice)
	end)
end

return _M
