-- ToME - Tales of Maj'Eyal
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even th+e implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

require "engine.class"
require "mod.class.interface.TooltipsData"

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local UIContainer = require "engine.ui.UIContainer"
local TalentTrees = require "mod.dialogs.elements.TalentTrees"
local StatusBox = require "mod.dialogs.elements.StatusBox"
local Separator = require "engine.ui.Separator"
local Checkbox = require "engine.ui.Checkbox"
local Empty = require "engine.ui.Empty"
local DamageType = require "engine.DamageType"
local FontPackage = require "engine.FontPackage"

module(..., package.seeall, class.inherit(Dialog, mod.class.interface.TooltipsData))

local function backup(original)
	local bak = original:clone()
	bak.uid = original.uid -- Yes ...
	return bak
end

local function restore(dest, backup)
	local bx, by = dest.x, dest.y
	backup.replacedWith = false
	dest:replaceWith(backup)
	dest.replacedWith = nil
	dest.x, dest.y = bx, by
	dest.changed = true
	dest:removeAllMOs()
	if game.level and dest.x then game.level.map:updateMap(dest.x, dest.y) end
end

local function safeRollbackActor(live_actor, dup_snapshot, stale)
	if type(live_actor) ~= "table" or type(dup_snapshot) ~= "table" or next(dup_snapshot) == nil then return end
	local bx, by = live_actor.x, live_actor.y
	local bdead = live_actor.dead
	local blife = live_actor.life
	local bold_life = live_actor.old_life
	local bdie_at = live_actor.die_at
	local bchanged = live_actor.changed
	dup_snapshot.replacedWith = false
	live_actor:replaceWith(dup_snapshot)
	live_actor.replacedWith = nil
	live_actor.x, live_actor.y = bx, by
	if bdead ~= nil then live_actor.dead = bdead end
	if blife ~= nil then live_actor.life = blife end
	if bold_life ~= nil then live_actor.old_life = bold_life end
	-- A live preview can change the death threshold through talent passives.
	if (stale or bdead) and bdie_at ~= nil then live_actor.die_at = bdie_at end
	live_actor.changed = (bchanged ~= nil) and bchanged or true
	if live_actor.removeAllMOs then live_actor:removeAllMOs() end
	if game and game.level and game.level.map and live_actor.x then game.level.map:updateMap(live_actor.x, live_actor.y) end
end

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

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

local function clearTreeSelection(tree)
	if not tree then return end
	if type(tree.clearSelection) == "function" then
		tree:clearSelection()
	else
		tree.last_mz = nil
	end
end

local function syncReplaceUI(dlg, oldui, newui)
	dlg:replaceUI(oldui, newui)
	if dlg.ui_by_ui then
		local entry = dlg.ui_by_ui[oldui]
		if entry then
			dlg.ui_by_ui[oldui] = nil
			dlg.ui_by_ui[newui] = entry
		end
	end
end

function _M:isActorLiveForMutation()
	local actor = self.actor
	if type(actor) ~= "table" or actor.dead then return false end
	if self._party_capture_failed then return false end
	local cur_gp = (game and game.player) or nil
	if self._actor_was_game_player and cur_gp ~= actor then return false end
	if self._orig_game_player ~= nil and cur_gp ~= self._orig_game_player then return false end
	local st = queryActorPartyStatus(actor)
	local plan = self._mobile_plan
	if plan then
		local source = plan.source
		return actor == plan.clone and actor.planning and actor ~= cur_gp and st == "not_member"
			and self.actor_dup == plan.baseline and self.restart_actor == source
			and source == cur_gp and not source.dead and queryActorPartyStatus(source) == "member"
	end
	if st == "error" then
		return false
	elseif st == "no_party" then
		if self._actor_was_in_party then
			return false
		end
		if cur_gp ~= nil and cur_gp ~= actor then
			if not (self._orig_game_player ~= nil and self._actor_was_game_player == false) then
				return false
			end
		end
	else
		if self._actor_was_in_party or not self._actor_was_game_player then
			if st ~= "member" then return false end
		end
	end
	return true
end
_M._isActorLiveForMutation = _M.isActorLiveForMutation

local function fitMobileTitle(font, budget, prefix, name, suffix)
	local function fits(text) return font:size(text) <= budget end
	if fits(prefix .. name .. suffix) then return prefix .. name .. suffix end
	local glyph = "[%z\1-\127\194-\244][\128-\191]*"
	local first = name:match(glyph) or ""
	if not fits(prefix .. first .. ".." .. suffix) then prefix = "" end
	if fits(prefix .. name .. suffix) then return prefix .. name .. suffix end
	-- Measure complete UTF-8 candidates, including punctuation and the level.
	if not fits(first .. suffix) then suffix = suffix:match("Lv%.%d+") or "" end
	if not fits(first .. suffix) then suffix = "" end
	local best, part = "", ""
	for char in name:gmatch(glyph) do
		part = part .. char
		local candidate = prefix .. part
		if not fits(candidate .. suffix) then break end
		if fits(candidate .. ".." .. suffix) then
			best = candidate .. ".." .. suffix
		elseif best == "" then
			best = candidate .. suffix
		end
	end
	return best
end

local function mobileLevelupSize()
	local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
	local dp0 = (util and util.dp) or function(v) return v end
	local pad_x = (safe and safe.w and safe.w > 0) and math.min(math.max(20, math.floor(dp0(28))), math.floor(safe.w * 0.08)) or 20
	local pad_y = (safe and safe.h and safe.h > 0) and math.min(math.max(12, math.floor(dp0(16))), math.floor(safe.h * 0.06)) or 12
	local dw = (safe and safe.w and safe.w > 0) and math.max(320, math.floor(safe.w - pad_x * 2)) or math.floor(game.w * 0.92)
	local dh = (safe and safe.h and safe.h > 0) and math.max(240, math.floor(safe.h - pad_y * 2)) or math.floor(game.h * 0.92)
	return dw, dh
end

local function reclampMobileLevelup(self)
	self._desired_w, self._desired_h = mobileLevelupSize()
	Dialog.reclampToSafeArea(self)
end

function _M:init(actor, on_finish, on_birth)
	self.on_birth = on_birth
	actor.is_dialog_talent_leveling = true
	actor.no_last_learnt_talents_cap = true
	self.actor = actor
	self.unused_stats = self.actor.unused_stats
	self.new_stats_changed = false
	self.new_talents_changed = false

	self.talents_changed = {}
	self.on_finish = on_finish
	self.running = true
	self.prev_stats = {}
	self.font_h = self.font:lineSkip()
	self.talents_learned = {}
	self.talent_types_learned = {}
	self.stats_increased = {}

	self.font = core.display.newFont(FontPackage:getFont("mono_small", "mono"))
	self.font_h = self.font:lineSkip()

	self.actor.__hidden_talent_types = self.actor.__hidden_talent_types or {}
	self.actor.__increased_talent_types = self.actor.__increased_talent_types or {}

	actor.last_learnt_talents = actor.last_learnt_talents or { class={}, generic={} }
	self.actor_dup = backup(actor)
	self._orig_golem = actor.alchemy_golem
	if actor.alchemy_golem then self.golem_dup = backup(actor.alchemy_golem) end

	if actor.descriptor then
		for _, v in pairs(engine.Birther.birth_descriptor_def) do
			if v.type == "subclass" and v.name == actor.descriptor.subclass then self.desc_def = v break end
		end
	end

	self.is_mobile = util and util.isMobileUI and util.isMobileUI() or false
	if self.is_mobile then
		self._orig_game_player = (game and game.player) or nil
		self._actor_was_game_player = (actor ~= nil and game and game.player == actor) and true or false
		local party_st = queryActorPartyStatus(actor)
		self._actor_was_in_party = (party_st == "member")
		self._was_in_party = self._actor_was_in_party
		self._party_capture_failed = (party_st == "error")
	end
	self.selected_item = nil
	if self.is_mobile then
		local dw, dh = mobileLevelupSize()
		local name = tostring(actor:getName()):gsub("#[^#]*#", ""):gsub("#", "")
		local prefix, suffix = mtr("Levelup: ", "升级："), (" (Lv.%d)"):format(actor.level)
		self._mobile_title_text = prefix .. name .. suffix
		self.font_bold_h = self.font_bold_h or self.font_h
		self._fitMobileTitle = function(d)
			local font = d.font_bold
			if font.setStyle then font:setStyle("bold") end
			d.title = fitMobileTitle(font, math.max(0, d.w - 16), prefix, name, suffix)
			if font.setStyle then font:setStyle("normal") end
		end
		Dialog.init(self, self._mobile_title_text, dw, dh)
		if self.key and self.key.addBind and self.resize then
			self.key:addBind("EXIT", function() end)
			self:resize(self.w, self.h, true, true)
		end
		self.mobile_guide = mtr("Tap a stat, talent or category to see details. Use +1 or - to adjust points.",
			"点击属性、技能或技能树查看详情。用下方 +1 或 - 分配点数。"):toTString()
		self.no_tooltip = true
	else
		Dialog.init(self, ("Levelup: %s, level %s"):tformat(actor:getName(), actor.level), game.w * 0.9, game.h * 0.9, game.w * 0.05, game.h * 0.05)
		if game.w * 0.9 >= 1000 then
			self.no_tooltip = true
		end
	end

	self:generateList()

	self:loadUI(self:createDisplay())
	self:setupUI()
	if self.is_mobile then
		self.resize = self.resizeMobileLevelup
		self.reclampToSafeArea = reclampMobileLevelup
		self.mouseEvent = self.mobileLevelupMouseEvent
	end

	self.key:addCommands{
		[{"_p","ctrl"}] = function() if config.settings.cheat then
			local tid = self.last_drawn_talent
			if tid then
				-- package.loaded["mod.dialogs.debug.PlotTalent"] = nil
				game:registerDialog(require("mod.dialogs.debug.PlotTalent").new(self.actor, self.actor:getTalentFromId(tid)))
			end
		end end,
		[{"_l","ctrl"}] = function() if profile and profile.auth and profile.hash_valid then
			local tid = self.last_drawn_talent
			if tid and profile.chat and profile.chat.uc_ext then profile.chat.uc_ext:sendTalentLink(tid) end
		end end,
		__TEXTINPUT = function(c)
			if c == 'x' then
				self:toggleDetailedTalentsDesc()
			end
			if self.focus_ui and self.focus_ui.ui and self.focus_ui.ui.last_mz then
				if c == "+" and self.focus_ui.ui.onUse then
					self.focus_ui.ui:onUse(self.focus_ui.ui.last_mz.item, true)
				elseif c == "-" and self.focus_ui.ui.onUse then
					self.focus_ui.ui:onUse(self.focus_ui.ui.last_mz.item, false)
				end
			end
		end,
	}
	self.key:addBinds{
		EXIT = function()
			self:requestClose()
		end,
	}
end

function _M:requestClose()
	if self.is_mobile and not self:isActorLiveForMutation() then
		self:cancel()
		game:unregisterDialog(self)
		self.actor_dup = {}
		self.golem_dup = nil
		return false
	end
	if self:hasPendingChanges() then
		self:yesnocancelPopup(_t"Finish", _t"Do you accept changes?", function(yes, cancel)
			if cancel then
				return nil
			end
			if self.is_mobile and not self:isActorLiveForMutation() then
				self:cancel()
				game:unregisterDialog(self)
				self.actor_dup = {}
				self.golem_dup = nil
				return false
			end
			local ok
			if yes then
				ok = self:finish()
			else
				ok = true
				self:cancel()
			end
			if ok then
				game:unregisterDialog(self)
				self.actor_dup = {}
				self.golem_dup = nil
				if self.on_finish then self.on_finish() end
			end
		end)
		return false
	end
	game:unregisterDialog(self)
	self.actor_dup = {}
	self.golem_dup = nil
	if self.on_finish then self.on_finish() end
	return true
end

function _M:hasPendingChanges()
	if not self.actor or not self.actor_dup then return false end
	local ac = self.actor.last_learnt_talents and self.actor.last_learnt_talents.class or {}
	local dc = self.actor_dup.last_learnt_talents and self.actor_dup.last_learnt_talents.class or {}
	local ag = self.actor.last_learnt_talents and self.actor.last_learnt_talents.generic or {}
	local dg = self.actor_dup.last_learnt_talents and self.actor_dup.last_learnt_talents.generic or {}
	if #ac ~= #dc or #ag ~= #dg then return true end
	for i = 1, #ac do if ac[i] ~= dc[i] then return true end end
	for i = 1, #ag do if ag[i] ~= dg[i] then return true end end
	return self.actor.unused_stats ~= self.actor_dup.unused_stats
		or self.actor.unused_talents_types ~= self.actor_dup.unused_talents_types
		or self.actor.unused_talents ~= self.actor_dup.unused_talents
		or self.actor.unused_generics ~= self.actor_dup.unused_generics
		or self.actor.unused_prodigies ~= self.actor_dup.unused_prodigies
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

function _M:unload()
	self.actor.is_dialog_talent_leveling = nil
	self.actor.no_last_learnt_talents_cap = nil
	self.actor:capLastLearntTalents("class")
	self.actor:capLastLearntTalents("generic")
end

function _M:cancel()
	if self.is_mobile then
		local stale = not self:isActorLiveForMutation()
		local cur_golem = self.actor and self.actor.alchemy_golem
		if type(self.actor_dup) == "table" and next(self.actor_dup) ~= nil then
			safeRollbackActor(self.actor, self.actor_dup, stale)
		end
		if self.actor then
			if cur_golem ~= self._orig_golem then
				-- Preserve replacement golem or cleared nil; never reattach stale snapshot golem
				-- and never apply original golem_dup onto a replacement golem.
				self.actor.alchemy_golem = cur_golem
			elseif self._orig_golem ~= nil and cur_golem == self._orig_golem then
				self.actor.alchemy_golem = cur_golem
				if self.golem_dup then
					safeRollbackActor(cur_golem, self.golem_dup, stale)
				end
			end
		end
		return
	end
	restore(self.actor, self.actor_dup)
	if self.golem_dup then restore(self.actor.alchemy_golem, self.golem_dup) end
end

function _M:getMaxTPoints(t)
	if t.points == 1 then return 1 end
	return t.points + math.max(0, math.floor((self.actor.level - 50) / 10)) + (self.actor.talents_inc_cap and self.actor.talents_inc_cap[t.id] or 0)
end

function _M:subtleMessage(title, message, color)
	if not self.t_messages then return self:simplePopup(title, message) end
	return self.t_messages:setTextColor(message, color)
end

-- Some common colors
local subtleMessageErrorColor = {r=255, g=100, b=100}
local subtleMessageWarningColor = {r=255, g=255, b=80}
local subtleMessageOtherColor = {r=255, g=215, b=0}

function _M:finish()
	if self.is_mobile and not self:isActorLiveForMutation() then
		self:cancel()
		return nil
	end
	local ok, dep_miss = self:checkDeps(true, true)
	if not ok and not config.settings.cheat then
		self:simpleLongPopup(_t"Impossible", _t"You cannot learn this talent(s): "..dep_miss, game.w * 0.4)
		return nil
	end

	if self._mobile_save_points then self:updateButtonsText() end
	local txt = _t"#LIGHT_BLUE#Warning: You have increased some of your statistics or talent. Talent(s) actually sustained: \n %s If these are dependent on one of the stats you changed, you need to re-use them for the changes to take effect."
	local talents = ""
	for _, tid in ipairs(self.actor:udpateSustains()) do
		local t = self.actor:getTalentFromId(tid)
		talents = talents.."#GOLD# - "..t.name.."#LAST#\n"
	end
	if talents ~= "" then game.logPlayer(self.actor, txt:format(talents)) end

	-- Prodigies
	if self.on_finish_prodigies then
		for tid, ok in pairs(self.on_finish_prodigies) do if ok then
			local t = self.actor:getTalentFromId(tid)
			if self.actor:canLearnTalent(t) or config.settings.cheat then
				self.actor:learnTalent(tid, true, nil, {no_unlearn=true})
			else
				game.log("#LIGHT_RED#Requirements for %s not met, prodigy not learnt.", t.name)
				self.actor.unused_prodigies = self.actor.unused_prodigies + 1
			end
		end end
	end

	if not self.on_birth then
		for t_id, level in pairs(self.talents_learned) do
			local t = self.actor:getTalentFromId(t_id)
			if level > 0 and self.actor:knowTalent(t_id) and not self.actor_dup:knowTalent(t_id) and not self.actor:isTalentCoolingDown(t) then
				self.actor:startTalentCooldown(t)
			end
		end
	end

	for t_id, level in pairs(self.talents_learned) do
		local t = self.actor:getTalentFromId(t_id)
		if level > 0 and t.on_levelup_close then
			local lvl = self.actor:getTalentLevel(t_id)
			local lvl_raw = self.actor:getTalentLevelRaw(t_id)
			local old_lvl = self.actor_dup:getTalentLevel(t_id)
			local old_lvl_raw = self.actor_dup:getTalentLevelRaw(t_id)
			t.on_levelup_close(self.actor, t, lvl, old_lvl, lvl_raw, old_lvl_raw, true)
		end
	end

	for t_id, _ in pairs(self.talents_changed) do
		local t = self.actor:getTalentFromId(t_id)
		if t.on_levelup_changed then
			local lvl = self.actor:getTalentLevel(t_id)
			local lvl_raw = self.actor:getTalentLevelRaw(t_id)
			local old_lvl = self.actor_dup:getTalentLevel(t_id)
			local old_lvl_raw = self.actor_dup:getTalentLevelRaw(t_id)
			t.on_levelup_changed(self.actor, t, lvl, old_lvl, lvl_raw, old_lvl_raw)
		end
	end

	if self.actor.player then
		if self.actor.descriptor and self.actor.descriptor.race == "Dwarf" then
			local count_nature, count_spell = 0, 0
			for tid, lev in pairs(self.actor.talents) do
				local t = self.actor:getTalentFromId(tid)
				if t and t.is_spell then count_spell = count_spell + lev end
				if t and t.is_nature then count_nature = count_nature + lev end
			end
			if count_nature >= 10 and count_spell >= 10 then
				game:setAllowedBuild("wilder_stone_warden", true)
			end
		end
	end
	return true
end

function _M:incStat(sid, v)
	if v == 1 then
		if self.actor.unused_stats <= 0 then
			self:subtleMessage(_t"Not enough stat points", _t"You have no stat points left!", subtleMessageErrorColor)
			return
		end
		if self.actor:getStat(sid, nil, nil, true) >= self.actor.level * 1.4 + 20 then
			self:subtleMessage(_t"Stat is at the maximum for your level", _t"You cannot increase this stat further until next level!", subtleMessageOtherColor)
			return
		end
		if self.actor:isStatMax(sid) or self.actor:getStat(sid, nil, nil, true) >= 60 + math.max(0, (self.actor.level - 50)) then
			self:subtleMessage(_t"Stat is at the maximum", _t"You cannot increase this stat further!", subtleMessageWarningColor)
			return
		end
	else
		if self.actor_dup:getStat(sid, nil, nil, true) == self.actor:getStat(sid, nil, nil, true) then
			self:subtleMessage(_t"Impossible", _t"You cannot take out more points!", subtleMessageErrorColor)
			return
		end
	end

	self.actor:incStat(sid, v)
	self.actor.unused_stats = self.actor.unused_stats - v

	self.stats_increased[sid] = (self.stats_increased[sid] or 0) + v
	if util and util.haptic then util.haptic(0) end
	self:updateTooltip()
end

function _M:computeDeps(t)
	local d = {}
	self.talents_deps[t.id] = d

	-- Check prerequisites
	if rawget(t, "require") then
		local req = t.require
		if type(req) == "function" then req = req(self.actor, t) end

		if req.talent then
			for _, tid in ipairs(req.talent) do
				if type(tid) == "table" then
					d[tid[1]] = true
--					print("Talent deps: ", t.id, "depends on", tid[1])
				else
					d[tid] = true
--					print("Talent deps: ", t.id, "depends on", tid)
				end
			end
		end
	end

	-- Check number of talents
	for id, nt in pairs(self.actor.talents_def) do
		if nt.type[1] == t.type[1] and not t.no_levelup_category_deps then
			d[id] = true
--			print("Talent deps: ", t.id, "same category as", id)
		end
	end
end

function _M:checkDeps(simple, ignore_special)
	local talents = ""
	local stats_ok = true

	local checked = {}

	local function check(t_id, force)
		if checked[t_id] then return end
		checked[t_id] = true

		local t = self.actor:getTalentFromId(t_id)
		local ok, reason = self.actor:canLearnTalent(t, 0, ignore_special)
		if not ok and (self.actor:knowTalent(t) or force) then talents = talents.."\n#GOLD##{bold}#    - "..t.name.."#{normal}##LAST#("..(reason or _t"unknown")..")" end
		if reason == _t"not enough stat" then
			stats_ok = false
		end

		local dlist = self.talents_deps[t_id]
		if dlist and not simple then for dtid, _ in pairs(dlist) do check(dtid) end end
	end

	for t_id, _ in pairs(self.talents_changed) do check(t_id) end

	-- Prodigies
	if self.on_finish_prodigies then
		for tid, ok in pairs(self.on_finish_prodigies) do if ok then check(tid, true) end end
	end

	if talents ~="" then
		return false, talents, stats_ok
	else
		return true, "", stats_ok
	end
end

function _M:isUnlearnable(t, limit)
	-- Dont let them unlearn talents granted by items
	if self.actor.item_talent_levels_learnt and self.actor.item_talent_levels_learnt[t.id] then
		if self.actor:getTalentLevelRaw(t) <= self.actor.item_talent_levels_learnt[t.id] then return nil end
	end

	if config.settings.cheat then return 9999 end
	if not self.actor.last_learnt_talents then return end
	if self.on_birth and self.actor:knowTalent(t.id) and not t.no_unlearn_last then return 1 end -- On birth we can reset any talents except a very few
	local list = self.actor.last_learnt_talents[t.generic and "generic" or "class"]
	local max = self.actor:lastLearntTalentsMax(t.generic and "generic" or "class")
	local min = 1
	if limit then min = math.max(1, #list - (max - 1)) end
	for i = #list, min, -1 do
		if list[i] == t.id then
			if not self.actor.in_combat or (game.level and game.level.data and game.level.data.allow_respec == "limited") then
				return i
			else
				return nil, i
			end
		end
	end
	return nil
end

function _M:learnTalent(t_id, v)
	self.talents_learned[t_id] = self.talents_learned[t_id] or 0
	local t = self.actor:getTalentFromId(t_id)
	local t_type, t_index = _t"class", "unused_talents"
	if t.generic then t_type, t_index = _t"generic", "unused_generics" end
	if v then
		if self.actor[t_index] < 1 then
			self:subtleMessage(("Not enough %s talent points"):tformat(t_type), ("You have no %s talent points left!"):tformat(t_type), subtleMessageErrorColor)
			return
		end
		if not self.actor:canLearnTalent(t) then
			self:subtleMessage(_t"Cannot learn talent", _t"Prerequisites not met!", subtleMessageErrorColor)
			return
		end
		if self.actor:getTalentLevelRaw(t_id) >= self:getMaxTPoints(t) then
			self:subtleMessage(_t"Already known", _t"You already fully know this talent!", subtleMessageWarningColor)
			return
		end
		self.actor:learnTalent(t_id, true)
		self.actor[t_index] = self.actor[t_index] - 1
		self.talents_changed[t_id] = true
		self.talents_learned[t_id] = self.talents_learned[t_id] + 1
		self.new_talents_changed = true
	else
		if not self.actor:knowTalent(t_id) then
			self:subtleMessage(_t"Impossible", _t"You do not know this talent!", subtleMessageErrorColor)
			return
		end
		if not self:isUnlearnable(t, true) and self.actor_dup:getTalentLevelRaw(t_id) >= self.actor:getTalentLevelRaw(t_id) then
			local _, could = self:isUnlearnable(t, true)
			if could then
				self:subtleMessage(_t"Impossible here", _t"You must be out of combat or in a quiet place like a #{bold}#town#{normal}# to unlearn this talent.", {r=200, g=200, b=255})
			else
				self:subtleMessage(_t"Impossible", _t"You cannot unlearn this talent!", subtleMessageErrorColor)
			end
			return
		end
		self.actor:unlearnTalent(t_id, nil, true, {no_unlearn=true})
		self.talents_changed[t_id] = true
		local _, reason = self.actor:canLearnTalent(t, 0)
		local ok, dep_miss, stats_ok = self:checkDeps(nil, true)
		self.actor:learnTalent(t_id, true, nil, {no_unlearn=true})
		if ok or reason == _t"not enough stat" or not stats_ok then
			self.actor:unlearnTalent(t_id)
			self.actor[t_index] = self.actor[t_index] + 1
			self.talents_learned[t_id] = self.talents_learned[t_id] - 1
			self.new_talents_changed = true
		else
			self:simpleLongPopup(_t"Impossible", _t"You cannot unlearn this talent because of talent(s): "..dep_miss, game.w * 0.4)
			return
		end
	end
	if util and util.haptic then util.haptic(0) end
	self:updateTooltip()
end

function _M:learnType(tt, v)
	self.talent_types_learned[tt] = self.talent_types_learned[tt] or {}
	if v then
		if self.actor:knowTalentType(tt) and self.actor.__increased_talent_types[tt] and self.actor.__increased_talent_types[tt] >= 1 then
			self:subtleMessage(_t"Impossible", _t"You can only improve a category mastery once!", subtleMessageWarningColor)
			return
		end
		if self.actor.unused_talents_types <= 0 then
			self:subtleMessage(_t"Not enough talent category points", _t"You have no category points left!", subtleMessageErrorColor)
			return
		end
		if not self.actor.talents_types_def[tt] or (self.actor.talents_types_def[tt].min_lev or 0) > self.actor.level then
			self:simplePopup(_t"Too low level", ("This talent tree only provides talents starting at level %d. Learning it now would be useless."):tformat(self.actor.talents_types_def[tt].min_lev))
			return
		end
		if not self.actor:knowTalentType(tt) then
			self.actor:learnTalentType(tt)
			self.talent_types_learned[tt][1] = true
		else
			self.actor.__increased_talent_types[tt] = (self.actor.__increased_talent_types[tt] or 0) + 1
			self.actor:setTalentTypeMastery(tt, self.actor:getTalentTypeMastery(tt, true) + 0.2)
			self.talent_types_learned[tt][2] = true
		end
		self:triggerHook{"PlayerLevelup:addTalentType", actor=self.actor, tt=tt}
		self.actor.unused_talents_types = self.actor.unused_talents_types - 1
		self.new_talents_changed = true
	else
		if self.actor_dup:knowTalentType(tt) == true and self.actor:knowTalentType(tt) == true and (self.actor_dup.__increased_talent_types[tt] or 0) >= (self.actor.__increased_talent_types[tt] or 0) then
			self:subtleMessage(_t"Impossible", _t"You cannot take out more points!", subtleMessageErrorColor)
			return
		end
		if self.actor_dup:knowTalentType(tt) == true and self.actor:knowTalentType(tt) == true and (self.actor.__increased_talent_types[tt] or 0) == 0 then
			self:subtleMessage(_t"Impossible", _t"You cannot unlearn this category!", subtleMessageWarningColor)
			return
		end
		if not self.actor:knowTalentType(tt) then
			self:subtleMessage(_t"Impossible", _t"You do not know this category!", subtleMessageErrorColor)
			return
		end

		if (self.actor.__increased_talent_types[tt] or 0) > 0 then
			self.actor.__increased_talent_types[tt] = (self.actor.__increased_talent_types[tt] or 0) - 1
			self.actor:setTalentTypeMastery(tt, self.actor:getTalentTypeMastery(tt, true) - 0.2)
			self.actor.unused_talents_types = self.actor.unused_talents_types + 1
			self.new_talents_changed = true
			self.talent_types_learned[tt][2] = nil
		else
			self.actor:unlearnTalentType(tt)
			local ok, dep_miss = self:checkDeps(nil, true)
			if ok then
				self.actor.unused_talents_types = self.actor.unused_talents_types + 1
				self.new_talents_changed = true
				self.talent_types_learned[tt][1] = nil
			else
				self:simpleLongPopup(_t"Impossible", ("You cannot unlearn this category because of: %s"):tformat(dep_miss), game.w * 0.4)
				self.actor:learnTalentType(tt)
				return
			end
		end
		self:triggerHook{"PlayerLevelup:subTalentType", actor=self.actor, tt=tt}
	end
	if util and util.haptic then util.haptic(0) end
	self:updateTooltip()
end

function _M:generateList()
	self.actor.__show_special_talents = self.actor.__show_special_talents or {}

	-- Makes up the list
	local ctree = {}
	local gtree = {}
	self.talents_deps = {}
	for i, tt in ipairs(self.actor.talents_types_def) do
		local ttknown = self.actor:knowTalentType(tt.type)
		if (ttknown or not self.actor.levelup_hide_unknown_catgories) and not tt.hide and not (self.actor.talents_types[tt.type] == nil) then
			local cat = tt.type:gsub("/.*", "")
			local isgeneric = self.actor.talents_types_def[tt.type].generic
			local tshown = (self.actor.__hidden_talent_types[tt.type] == nil and ttknown) or (self.actor.__hidden_talent_types[tt.type] ~= nil and not self.actor.__hidden_talent_types[tt.type])
			local node = {
				name=function(item) return tstring{{"font", "bold"}, _t(cat, "talent category"):capitalize().." / "..tt.name:capitalize() ..(" (%s)"):format((isgeneric and _t"generic" or _t"class")), {"font", "normal"}} end,
				rawname=function(item) return _t(cat, "talent category"):capitalize().." / "..tt.name:capitalize() ..(" (x%.2f)"):format(self.actor:getTalentTypeMastery(item.type)) end,
				mobile_title=function(item) return _t(cat, "talent category"):capitalize().." / "..tt.name:capitalize() end,
				mobile_badge=function(item)
					return ("x%.2f"):format(self.actor:getTalentTypeMastery(item.type))
				end,
				mobile_badge_color=function(item)
					if not self.actor:knowTalentType(item.type) then
						return {220, 140, 140}
					elseif (self.actor.__increased_talent_types[item.type] or 0) >= 1 then
						return {255, 215, 0}
					else
						return {0, 220, 0}
					end
				end,
				type=tt.type,
				color=function(item) return ((self.actor:knowTalentType(item.type) ~= self.actor_dup:knowTalentType(item.type)) or ((self.actor.__increased_talent_types[item.type] or 0) ~= (self.actor_dup.__increased_talent_types[item.type] or 0))) and {255, 215, 0} or self.actor:knowTalentType(item.type) and {0,200,0} or {175,175,175} end,
				shown = tshown,
				status = function(item)
					if self.is_mobile then return item:mobile_badge():toTString() end
					return self.actor:knowTalentType(item.type) and tstring{{"font", "bold"}, ((self.actor.__increased_talent_types[item.type] or 0) >=1) and {"color", 255, 215, 0} or {"color", 0x00, 0xFF, 0x00}, ("%.2f"):format(self.actor:getTalentTypeMastery(item.type)), {"font", "normal"}} or tstring{{"color",  0xFF, 0x00, 0x00}, _t"unknown"}
				end,
				nodes = {},
				isgeneric = isgeneric and 0 or 1,
				order_id = i,
			}
			if isgeneric then gtree[#gtree+1] = node
			else ctree[#ctree+1] = node end

			local list = node.nodes

			-- Find all talents of this school
			for j, t in ipairs(tt.talents) do
				if not t.hide or self.actor.__show_special_talents[t.id] then
					self:computeDeps(t)
					local isgeneric = self.actor.talents_types_def[tt.type].generic

					-- Pregenenerate icon with the Tiles instance that allows images
					if t.display_entity then t.display_entity:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1) end

					list[#list+1] = {
						__id=t.id,
						name=t.name:toTString(),
						rawname=t.name,
						entity=t.display_entity,
						talent=t.id,
						break_line=t.levelup_screen_break_line,
						isgeneric=isgeneric and 0 or 1,
						_type=tt.type,
						do_shadow = function(item)
							if self.actor:canLearnTalent(t) then return false end
							if core.browser then
								-- Already usable, but another point cannot be spent.
								if (self.actor.talents[item.talent] or 0) > 0 then return 104 end
								return self.actor:knowTalentType(item._type) and 145 or 165
							end
							return true
						end,
						color=function(item)
							if ((self.actor.talents[item.talent] or 0) ~= (self.actor_dup.talents[item.talent] or 0)) then return {255, 215, 0}
							elseif self:isUnlearnable(t, true) then return colors.simple(colors.LIGHT_BLUE)
							elseif self.actor:knowTalentType(item._type) then return {255,255,255}
							else return {175,175,175}
							end
						end,
					}
					list[#list].status = function(item)
						local t = self.actor:getTalentFromId(item.talent)
						local ttknown = self.actor:knowTalentType(item._type)
						if self.actor:getTalentLevelRaw(t.id) == self:getMaxTPoints(t) then
							return tstring{core.browser and {"color", 0xA4, 0xDE, 0x96} or {"color", 0x00, 0xFF, 0x00}, self.actor:getTalentLevelRaw(t.id).."/"..self:getMaxTPoints(t)}
						else
							local locked = core.browser and {"color", 0xAB, 0xAB, 0xA4} or {"color", 0x80, 0x80, 0x80}
							if not self.actor:canLearnTalent(t) then
								local blocked = core.browser and {"color", 0xFF, 0x89, 0x72} or {"color", 0xFF, 0x00, 0x00}
								return tstring{ttknown and blocked or locked, self.actor:getTalentLevelRaw(t.id).."/"..self:getMaxTPoints(t)}
							else
								return tstring{ttknown and {"color", "WHITE"} or locked, self.actor:getTalentLevelRaw(t.id).."/"..self:getMaxTPoints(t)}
							end
						end
					end
				end
			end
		end
	end
	table.sort(ctree, function(a, b)
		if self.actor:knowTalentType(a.type) and not self.actor:knowTalentType(b.type) then return 1
		elseif not self.actor:knowTalentType(a.type) and self.actor:knowTalentType(b.type) then return nil
		else return a.order_id < b.order_id end
	end)
	self.ctree = ctree
	table.sort(gtree, function(a, b)
		if self.actor:knowTalentType(a.type) and not self.actor:knowTalentType(b.type) then return 1
		elseif not self.actor:knowTalentType(a.type) and self.actor:knowTalentType(b.type) then return nil
		else return a.order_id < b.order_id end
	end)
	self.gtree = gtree

	-- Makes up the stats list
	local stats = {}
	self.tree_stats = stats

	for i, sid in ipairs{self.actor.STAT_STR, self.actor.STAT_DEX, self.actor.STAT_CON, self.actor.STAT_MAG, self.actor.STAT_WIL, self.actor.STAT_CUN } do
		local s = self.actor.stats_def[sid]
		local e = engine.Entity.new{image="stats/"..(s.original_name or s.name):lower()..".png", is_stat=true}
		e:getMapObjects(game.uiset.hotkeys_display_icons.tiles, {}, 1)

		stats[#stats+1] = {shown=true, nodes={{
			name=s.name,
			rawname=s.name,
			entity=e,
			stat=sid,
			desc=s.description,
			color=function(item)
				if self.actor:getStat(sid, nil, nil, true) ~= self.actor_dup:getStat(sid, nil, nil, true) then return {255, 215, 0}
				elseif self.actor:getStat(sid, nil, nil, true) >= self.actor.level * 1.4 + 20 or
				   self.actor:isStatMax(sid) or
				   self.actor:getStat(sid, nil, nil, true) >= 60 + math.max(0, (self.actor.level - 50)) then
					return {0, 255, 0}
				else
					return {175,175,175}
				end
			end,
			status = function(item)
				if self.actor:getStat(sid, nil, nil, true) >= self.actor.level * 1.4 + 20 or
				   self.actor:isStatMax(sid) or
				   self.actor:getStat(sid, nil, nil, true) >= 60 + math.max(0, (self.actor.level - 50)) then
					return tstring{{"color", 175, 175, 175}, ("%d (%d)"):format(self.actor:getStat(sid), self.actor:getStat(sid, nil, nil, true))}
				else
					return tstring{{"color", 0x00, 0xFF, 0x00}, ("%d (%d)"):format(self.actor:getStat(sid), self.actor:getStat(sid, nil, nil, true))}
				end
			end,
		}}}
	end
end

-----------------------------------------------------------------
-- UI Stuff
-----------------------------------------------------------------

local _points_left = _t[[
Stats points left: #00FF00#%d#LAST#
Category points left: #00FF00#%d#LAST#
Class talent points left: #00FF00#%d#LAST#
Generic talent points left: #00FF00#%d#LAST#]]

local desc_stats = (_t[[Stat points allow you to increase your core stats.
Each level you gain 3 new stat points to use.

You may only increase stats to a natural maximum of 60 or lower (relative to your level).]]):toTString()

local desc_class = (_t[[Class talent points allow you to learn new class talents or improve them.
Class talents are core to your class and can not be learnt by training.

Each level you gain 1 new class point to use.
Each five levels you gain one more.
]]):toTString()

local desc_generic = (_t[[Generic talent points allow you to learn new generic talents or improve them.
Generic talents comes from your class, your race or various outside training you can get during your adventures.

Each level you gain 1 new generic point to use.
Each five levels you gain one less.
]]):toTString()

local desc_types = (_t[[Talent category points allow you to either:
- learn a new talent (class or generic) category
- improve a known talent category efficiency by 0.2
- learn a new inscription slot (up to a maximum of 5, learning it is automatic when using an inscription)

You gain a new point at level 10, 20 and 34.
Some races or items may increase them as well.]]):toTString()

local desc_prodigies = (_t[[Prodigies are special talents that only the most powerful of characters can attain.
All of them require at least 50 in a core stat and many also have more special demands. You can learn a new prodigy at level 25 and 42.]]):toTString()

local desc_inscriptions = (_t[[You can use a category point to unlock a new inscription slot (up to 5 slots).]]):toTString()

local function computeFittedOuterWidths(specs, avail_w, gap)
	local n = #specs
	if n == 0 then return {} end
	local usable = math.max(n * 18, avail_w - gap * math.max(0, n - 1))
	local out = {}
	local sum = 0
	for i = 1, n do
		local w = math.max(specs[i].min_w or 24, specs[i].nat_w or 40)
		if specs[i].max_w and w > specs[i].max_w then w = specs[i].max_w end
		out[i] = math.floor(w)
		sum = sum + out[i]
	end
	if sum > usable then
		local min_floor = math.max(18, math.min(28, math.floor(usable / n)))
		local scale = usable / sum
		local new_sum = 0
		for i = 1, n do
			out[i] = math.max(min_floor, math.floor(out[i] * scale))
			new_sum = new_sum + out[i]
		end
		-- Trim excess pixels from widest entries first so sum <= usable strictly
		while new_sum > usable do
			local best_i, best_w = nil, -1
			for i = 1, n do
				if out[i] > 18 and out[i] > best_w then
					best_i, best_w = i, out[i]
				end
			end
			if not best_i then break end
			out[best_i] = out[best_i] - 1
			new_sum = new_sum - 1
		end
	end
	return out
end

local function clampRealizedButtonRow(btns, avail_w, gap)
	local n = #btns
	if n == 0 then return end
	local usable = math.max(n, avail_w - gap * math.max(0, n - 1))
	local sum = 0
	for i = 1, n do sum = sum + (btns[i].w or 0) end
	local guard = 0
	while sum > usable and guard < 64 do
		guard = guard + 1
		local best_i, best_w = nil, -1
		for i = 1, n do
			local fw = btns[i].force_w
			if fw and fw > 1 and (btns[i].w or 0) > best_w then
				best_i, best_w = i, btns[i].w
			end
		end
		if not best_i then break end
		local b = btns[best_i]
		local excess = sum - usable
		local step = math.min(b.force_w - 1, math.max(1, math.ceil(excess / 2)))
		local old_w = b.w or 0
		b.force_w = math.max(1, b.force_w - step)
		if b.generate then b:generate() end
		local new_w = b.w or 0
		if new_w >= old_w then break end
		sum = sum - (old_w - new_w)
	end
end

function _M:getMobileTopLabels()
	local ultra = self._mobile_top_ultra
	local wide = self._mobile_top_wide
	local hide_on = self.actor.levelup_hide_unknown_catgories and true or false
	local prod_n = self.actor.unused_prodigies or 0
	local saved = self._mobile_save_points and self.actor.addon and self.actor.addon.savepoints
	local function count(pool)
		local unused = self.actor["unused_"..pool]
		local held = saved and saved[pool] or 0
		if held > 0 then
			held = math.min(held, unused)
			return ("%d+%d"):format(unused - held, held)
		end
		return unused
	end
	return {
		stat = (ultra and mtr("S:%s", "属:%s") or mtr("Stat: %s", "属性: %s")):tformat(count("stats")),
		class = (ultra and mtr("C:%s", "职:%s") or mtr("Class: %s", "职业: %s")):tformat(count("talents")),
		generic = (ultra and mtr("G:%s", "通:%s") or mtr("Gen: %s", "通用: %s")):tformat(count("generics")),
		types = (ultra and mtr("T:%s", "类:%s") or mtr("Cat: %s", "大类: %s")):tformat(count("talents_types")),
		prodigies = (ultra and mtr("P:%d", "觉:%d") or mtr("Prodigy(%d)", "觉醒(%d)")):format(prod_n),
		inscriptions = ultra
			and mtr("Ins", "纹")
			or (wide and mtr("Inscriptions", "纹身槽") or mtr("Inscr", "纹身")),
		hide = ultra
			and (hide_on and mtr("H:ON", "隐") or mtr("H:OFF", "全"))
			or (hide_on and mtr("Hide: ON", "隐未学:开") or mtr("Hide: OFF", "隐未学:关")),
	}
end

function _M:getMobileTabLabels()
	local compact = self._mobile_tab_compact
	if compact then
		return (mtr("Cls(%d)", "职(%d)")):format(self.actor.unused_talents or 0),
			(mtr("Gen(%d)", "通(%d)")):format(self.actor.unused_generics or 0)
	end
	return (mtr("Class (%d)", "职业 (%d)")):format(self.actor.unused_talents or 0),
		(mtr("Generic (%d)", "通用 (%d)")):format(self.actor.unused_generics or 0)
end

function _M:updateMobileTopSummary()
	if not self.is_mobile then return end
	local lbl = self:getMobileTopLabels()
	local function setText(btn, txt)
		if btn and btn.text ~= txt then
			btn.text = txt
			if btn.generate then btn:generate() end
		end
	end
	setText(self.b_stat, lbl.stat)
	setText(self.b_class, lbl.class)
	setText(self.b_generic, lbl.generic)
	setText(self.b_types, lbl.types)
	if self.b_prodigies then
		setText(self.b_prodigies, lbl.prodigies)
		self.b_prodigies.glow = ((self.actor.unused_prodigies or 0) > 0) and 0.6 or nil
	end
	if self.b_inscriptions then
		setText(self.b_inscriptions, lbl.inscriptions)
		self.b_inscriptions.glow = ((self.actor.unused_talents_types or 0) > 0 and (self.actor.inscriptions_slots_added or 0) < 2) and 0.6 or nil
	end
	if self.b_hide_unknown then
		setText(self.b_hide_unknown, lbl.hide)
		local checked = self.actor.levelup_hide_unknown_catgories and true or false
		self.b_hide_unknown.checked = checked
		self.b_hide_unknown.glow = checked and 0.55 or nil
	end
	if self.mobile_layout_mode == "3col" and self.b_tab_class and self.b_tab_generic then
		local ct, gt = self:getMobileTabLabels()
		setText(self.b_tab_class, ct)
		setText(self.b_tab_generic, gt)
		self.b_tab_class.glow = (self.mobile_active_tree_tab == "class") and 0.55 or nil
		self.b_tab_generic.glow = (self.mobile_active_tree_tab == "generic") and 0.55 or nil
	end
end

-- Installed immediately after the matching ZOmnibus superload, before
-- subsequent addons capture its methods. Keep its planner and save-point
-- logic, but skip the desktop stat renderer and positional button edits.
function _M:adaptMobilePointPlanner(previous)
	local desktop, update = self.createDisplay, self.updateButtonsText
	-- Consume the planner's post-process event exactly once. Do not put
	-- provenance on either actor (it would be copied into saves and clones).
	local pending = setmetatable({}, {__mode="k"})
	class:bindHook("TalentPointPlanner:postProcess", function(dialog, data)
		local planner = package.loaded["mod.dialogs.PointPlanDialog"]
		local clone = data.actor_dup
		if type(planner) == "table" and (getmetatable(dialog) or {}).__index == planner and data.dialog == dialog
			and data.actor and data.actor == dialog.actor and dialog.actor == game.player and not dialog.actor.dead
			and clone and clone ~= dialog.actor and clone.planning and clone.silent_levelup
			and dialog.plyr_baseline and dialog.plyr_baseline ~= dialog.actor and dialog.plyr_baseline ~= clone
			and queryActorPartyStatus(dialog.actor) == "member" and queryActorPartyStatus(clone) == "not_member" then
			pending[clone] = {source=dialog.actor, baseline=dialog.plyr_baseline}
		end
	end)
	function self:createDisplay(...)
		if not self.is_mobile then return desktop(self, ...) end
		local plan = pending[self.actor]
		pending[self.actor] = nil
		if (plan or self._mobile_plan) and self.actor.planning then
			plan = plan or self._mobile_plan
			plan.clone = self.actor
			self._mobile_plan = plan
			-- Keep the original Change Sources callback, including restart
			-- state set after construction. Only its compact button is laid out.
			local rows = desktop(self, ...)
			self.c_stat.w, self.c_stat.display = self.mobile_layout.stat_w, self._mobile_stat_display
			self._change_sources = self.b_go_back.fct
			table.remove(rows)
			self.b_go_back = self.b_mobile_sources
			return rows
		end
		if self.actor.planning then return previous(self, ...) end
		self._mobile_save_points = true
		return previous(self, ...)
	end
	function self:updateButtonsText(...)
		local function refresh(...)
			if self._mobile_save_points then self:updateMobileTopSummary() end
			return ...
		end
		return refresh(update(self, ...))
	end
end

function _M:createDisplay()
	local mobile = self.is_mobile
	local dp_fn = (util and util.dp) or function(v) return v end

	if mobile then
		return self:createMobileDisplay(dp_fn)
	end

	self.b_prodigies = Button.new{text=_t"Prodigies", fct=function()
			self.on_finish_prodigies = self.on_finish_prodigies or {}
			local d = require("mod.dialogs.UberTalent").new(self.actor, self.on_finish_prodigies)
			game:registerDialog(d)
		end, on_select=function()
		local str = desc_prodigies
		if self.no_tooltip then
			self.c_desc:erase()
			self.c_desc:switchItem(str, str, true)
		else
			game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
		end
	end}

	if self.actor.inscriptions_slots_added < 2 then
		self.b_inscriptions = Button.new{text=_t"Inscriptions", fct=function()
				if self.actor.inscriptions_slots_added >= 2 then
					Dialog:simplePopup(_t"Inscriptions", _t"You have learnt all the inscription slots you could.")
				else
					if self.actor.unused_talents_types > 0 then
						Dialog:yesnoPopup(_t"Inscriptions", ("You can learn %d new slot(s). Do you wish to buy one with one category point?"):tformat(2 - self.actor.inscriptions_slots_added), function(ret) if ret then
							self.actor.unused_talents_types = self.actor.unused_talents_types - 1
							self.actor.max_inscriptions = self.actor.max_inscriptions + 1
							self.actor.inscriptions_slots_added = self.actor.inscriptions_slots_added + 1
							self.b_types.text = (_t"Category points: %s"):tformat(self.actor.unused_talents_types)
							self.b_types:generate()
						end end)
					else
						Dialog:simplePopup(_t"Inscriptions", ("You can still learn %d new slot(s) but you need a category point."):tformat(2 - self.actor.inscriptions_slots_added))
					end
				end
			end, on_select=function()
			local str = desc_inscriptions
			if self.no_tooltip then
				self.c_desc:erase()
				self.c_desc:switchItem(str, str, true)
			else
				game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
			end
		end}
	end

	if self.actor.unused_prodigies > 0 then self.b_prodigies.glow = 0.6 end
	if self.actor.unused_talents_types > 0 and self.b_inscriptions then self.b_inscriptions.glow = 0.6 end

	self.b_stat = Button.new{can_focus = false, can_focus_mouse=true, text=(_t"Stats: %s"):tformat(self.actor.unused_stats), fct=function() end, on_select=function()
		local str = desc_stats
		if self.no_tooltip then
			self.c_desc:erase()
			self.c_desc:switchItem(str, str, true)
		elseif self.b_stat.last_display_x then
			game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
		end
	end}
	self.b_class = Button.new{can_focus = false, can_focus_mouse=true, text=(_t"Class points: %s"):tformat(self.actor.unused_talents), fct=function() end, on_select=function()
		local str = desc_class
		if self.no_tooltip then
			self.c_desc:erase()
			self.c_desc:switchItem(str, str, true)
		elseif self.b_stat.last_display_x then
			game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
		end
	end}
	self.b_generic = Button.new{can_focus = false, can_focus_mouse=true, text=(_t"Generic points: %s"):tformat(self.actor.unused_generics), fct=function() end, on_select=function()
		local str = desc_generic
		if self.no_tooltip then
			self.c_desc:erase()
			self.c_desc:switchItem(str, str, true)
		elseif self.b_stat.last_display_x then
			game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
		end
	end}
	self.b_types = Button.new{can_focus = false, can_focus_mouse=true, text=(_t"Category points: %s"):tformat(self.actor.unused_talents_types), fct=function() end, on_select=function()
		local str = desc_types
		if self.no_tooltip then
			self.c_desc:erase()
			self.c_desc:switchItem(str, str, true)
		elseif self.b_stat.last_display_x then
			game:tooltipDisplayAtMap(self.b_stat.last_display_x + self.b_stat.w, self.b_stat.last_display_y, str)
		end
	end}

	local recreate_trees = function()
		self.c_ctree = TalentTrees.new{
			font = core.display.newFont(FontPackage:getFont("default"), 14),
			tiles=game.uiset.hotkeys_display_icons,
			tree=self.ctree,
			width=320,
			height=self.ih-50,
			tooltip=function(item)
				local x
				if not self.no_tooltip and self.uis and self.uis[5] then
					x = self.display_x + self.uis[5].x - game.tooltip.max
					if self.display_x + self.w + game.tooltip.max <= game.w then x = self.display_x + self.w end
				end
				local ret = self:getTalentDesc(item)
				if self.no_tooltip and self.c_desc then
					self.c_desc:erase()
					self.c_desc:switchItem(ret, ret)
				end
				return ret, x, nil
			end,
			on_use = function(item, inc) self:onUseTalent(item, inc) end,
			on_expand = function(item) self.actor.__hidden_talent_types[item.type] = not item.shown end,
			scrollbar = true, no_tooltip = self.no_tooltip,
			message_box = self.t_
		}

		self.c_gtree = TalentTrees.new{
			font = core.display.newFont(FontPackage:getFont("default"), 14),
			tiles=game.uiset.hotkeys_display_icons,
			tree=self.gtree,
			width=320,
			height=(self.no_tooltip and self.ih - 50) or self.ih-50 - math.max((not self.b_prodigies and 0 or self.b_prodigies.h + 5), (not self.b_inscriptions and 0 or self.b_inscriptions.h + 5)),
			tooltip=function(item)
				local x
				if not self.no_tooltip and self.uis and self.uis[8] then
					x = self.display_x + self.uis[8].x - game.tooltip.max
					if self.display_x + self.w + game.tooltip.max <= game.w then x = self.display_x + self.w end
				end
				local ret = self:getTalentDesc(item)
				if self.no_tooltip and self.c_desc then
					self.c_desc:erase()
					self.c_desc:switchItem(ret, ret)
				end
				return ret, x, nil
			end,
			on_use = function(item, inc) self:onUseTalent(item, inc) end,
			on_expand = function(item) self.actor.__hidden_talent_types[item.type] = not item.shown end,
			scrollbar = true, no_tooltip = self.no_tooltip,
		}
	end
	recreate_trees()

	self.c_stat = TalentTrees.new{
		font = core.display.newFont(FontPackage:getFont("default"), 14),
		tiles=game.uiset.hotkeys_display_icons,
		tree=self.tree_stats, no_cross = true,
		width=50,
		height=self.ih,
		dont_select_top = true,
		tooltip=function(item)
			local x
			if not self.no_tooltip and self.uis and self.uis[2] then
				x = self.display_x + self.uis[2].x + self.uis[2].ui.w
				if self.display_x + self.w + game.tooltip.max <= game.w then x = self.display_x + self.w end
			end
			local ret = self:getStatDesc(item)
			if self.no_tooltip and self.c_desc then
				self.c_desc:erase()
				self.c_desc:switchItem(ret, ret)
			end
			return ret, x, nil
		end,
		on_use = function(item, inc) self:onUseTalent(item, inc) end,
		no_tooltip = self.no_tooltip,
	}

	local on_hide_change = function(s)
		self.actor.levelup_hide_unknown_catgories = s
		self:generateList()
		local oldctree, oldgtree = self.c_ctree, self.c_gtree
		recreate_trees()
		self:replaceUI(oldctree, self.c_ctree)
		self:replaceUI(oldgtree, self.c_gtree)
	end
	self.c_hide_unknown = Checkbox.new{title=_t"Hide unlearnt categories", default=self.actor.levelup_hide_unknown_catgories, fct=function() end, on_change=on_hide_change}

	self.t_messages = StatusBox.new{
		font = core.display.newFont(FontPackage:getFont("default"), 16),
		width = math.floor(2 * self.iw / 3), delay = 1,
	}

	local vsep1 = Separator.new{dir="horizontal", size=self.ih - self.b_stat.h - 10}
	local vsep2 = Separator.new{dir="horizontal", size=self.ih - self.b_stat.h - 10}
	local hsep = Separator.new{dir="vertical", size=180}
	local align_empty1 = Empty.new{width=0,height=10}
	local align_empty2 = Empty.new{width=0,height=0}


	local ret = {
		{left=-10, top=0, ui=self.b_stat},
		{left=0, top=self.b_stat, ui=align_empty1},
		{left=0, top=align_empty1, ui=self.c_stat},

		{left=self.c_stat, top=align_empty1, ui=vsep1},

		{left=vsep1, top=0, ui=self.b_class},
		{left=vsep1, top=align_empty1, ui=self.c_ctree},

		{left=self.c_ctree, top=align_empty1, ui=vsep2},

		{left=vsep2, top=align_empty1, ui=self.c_gtree},
		{left=self.c_gtree, top=0, ui=align_empty2},
		{right=align_empty2, top=0, ui=self.b_generic},

		{hcenter=vsep2, top=0, ui=self.b_types},

		{right=0, bottom=0, ui=self.b_prodigies},

		{hcenter=self.b_types, top=-self.t_messages.h, ui=self.t_messages},
	}
	if self.b_inscriptions then table.insert(ret, {right=self.b_prodigies.w, bottom=0, ui=self.b_inscriptions}) end
	table.insert(ret, {right=self.b_inscriptions or self.b_prodigies, bottom=0, ui=self.c_hide_unknown})

	if self.no_tooltip then
		local vsep3 = Separator.new{dir="horizontal", size=self.ih - self.b_stat.h - 10}
		-- will be recalculated
		self.c_desc = TextzoneList.new{ focus_check = true, scrollbar = true, pingpong=20, width=200, height = self.ih - (self.b_prodigies and self.b_prodigies.h + 5 or 0), dest_area = { h = self.ih - (self.b_prodigies and self.b_prodigies.h + 5 or 0) } }
		ret[#ret+1] = {left=self.c_gtree, top=align_empty1, ui=vsep3}
		ret[#ret+1] = {left=vsep3, right=0, top=0, ui=self.c_desc, calc_width=3}
	end

	return ret
end

-- Mouse dispatches releases even if its down state was cancelled. Never
-- apply a pre-resize press to a button that moved under the pointer.
function _M:mobileLevelupMouseEvent(button, x, y, xrel, yrel, bx, by, event)
	local stale = self._mobile_stale_buttons
	if stale and stale[button] and (event == "button" or event == "button-down") then
		local tm = package.loaded["engine.TouchManager"]
		if not (tm and tm.isSynthesizing and tm:isSynthesizing()) then
			stale[button] = nil
			if event == "button" then return end
		end
	end
	return Dialog.mouseEvent(self, button, x, y, xrel, yrel, bx, by, event)
end

-- Dialog also calls resize during reclamping. Keep its desired size and
-- rebuild only the view, leaving the transaction and generated nodes intact.
function _M:resizeMobileLevelup(w, h, nogen, reclamp)
	local x, y, ix, iy = self.display_x, self.display_y, self.ix, self.iy
	local ow, oh, iw, ih = self.w, self.h, self.iw, self.ih
	Dialog.resize(self, w, h, nogen, reclamp)
	local rebuild = self.iw ~= iw or self.ih ~= ih or self._mobile_dp700 ~= util.dp(700)
		or self._mobile_dp100 ~= util.dp(100)
	if not rebuild and self.display_x == x and self.display_y == y and self.ix == ix and self.iy == iy
		and self.w == ow and self.h == oh then return end

	local tm = package.loaded["engine.TouchManager"]
	if tm and tm.cancelAll and (not tm._current_mouse or tm._current_mouse == self.mouse) then
		tm:cancelAll("levelup resize")
	end
	self._last_mouse_ui, self._mobile_bg_down = nil, false
	self.mouse.last_m = nil
	for _, button in ipairs{"left", "right"} do
		if self.mouse.status[button] then
			self._mobile_stale_buttons = self._mobile_stale_buttons or {}
			self._mobile_stale_buttons[button] = true
			self.mouse.status[button] = false
		end
	end

	local sel = self:mobileSelectionValid() and self.mobile_selection
	local selected_tree
	local scroll = {}
	for _, key in ipairs{"c_stat", "c_ctree", "c_gtree"} do
		local tree = self[key]
		if sel and tree == sel.tree then selected_tree = key end
		scroll[key] = tree:getScrollPos()
		tree:cancelMobileInput(rebuild)
	end
	if not rebuild then return end
	if selected_tree == "c_gtree" then self.mobile_active_tree_tab = "generic"
	elseif selected_tree == "c_ctree" then self.mobile_active_tree_tab = "class" end
	self.selected_item, self.mobile_selection = nil, nil
	self:loadUI(self:createMobileDisplay(util.dp))
	self:_layoutUIs(3, true)
	for key, pos in pairs(scroll) do self[key]:setScrollPos(pos) end
	self._mobile_tab_state.class.scroll = self.c_ctree:getScrollPos()
	self._mobile_tab_state.generic.scroll = self.c_gtree:getScrollPos()
	if selected_tree then
		local tree = self[selected_tree]
		self:mobileSelectItem(tree:selectByIdentity(sel.kind, sel.id), tree)
	end
end

function _M:createMobileDisplay(dp_fn)
	local iw, ih = self.iw, self.ih
	self._mobile_dp700, self._mobile_dp100 = dp_fn(700), dp_fn(100)
	local use_4col = iw >= self._mobile_dp700
	self.mobile_layout_mode = use_4col and "4col" or "3col"
	self.mobile_active_tree_tab = self.mobile_active_tree_tab or "class"
	self._mobile_tab_state = self._mobile_tab_state or {
		class = { scroll = 0, kind = nil, id = nil },
		generic = { scroll = 0, kind = nil, id = nil },
	}

	local v_gap = (ih < 240) and 2 or 4
	local h_gap = (iw < 400) and 2 or 4
	self._mobile_top_ultra = (iw < dp_fn(460))
	self._mobile_top_wide = (iw >= dp_fn(900))
	self._mobile_primary_compact = (iw < dp_fn(460))

	local measure_font = Button.font or self.font
	local function measureOuterW(txt, pad)
		local tw = (measure_font and measure_font.size) and (select(1, measure_font:size(txt)) or (#txt * 8)) or (#txt * 8)
		return math.floor(tw) + (pad or 18)
	end

	local function showPoolDesc(str)
		self:mobileSelectItem(nil, nil, str)
	end

	-- ------------------------------------------------------------------
	-- 1. Single-Row Top Summary Bar (measure realized Button.h FIRST!)
	-- ------------------------------------------------------------------
	local top_want_h = math.min(math.max(26, math.floor(dp_fn(34))), math.max(24, math.floor(ih * 0.16)))
	local show_inscriptions = ((self.actor.inscriptions_slots_added or 0) < 2)
	local top_lbl = self:getMobileTopLabels()

	local top_specs = {
		{
			key = "b_stat", group = "left", text = top_lbl.stat,
			nat_w = measureOuterW(top_lbl.stat), min_w = 34,
			can_focus = false, can_focus_mouse = true,
			fct = function() showPoolDesc(desc_stats) end,
		},
		{
			key = "b_class", group = "left", text = top_lbl.class,
			nat_w = measureOuterW(top_lbl.class), min_w = 34,
			can_focus = false, can_focus_mouse = true,
			fct = function() showPoolDesc(desc_class) end,
		},
		{
			key = "b_generic", group = "left", text = top_lbl.generic,
			nat_w = measureOuterW(top_lbl.generic), min_w = 34,
			can_focus = false, can_focus_mouse = true,
			fct = function() showPoolDesc(desc_generic) end,
		},
		{
			key = "b_types", group = "left", text = top_lbl.types,
			nat_w = measureOuterW(top_lbl.types), min_w = 34,
			can_focus = false, can_focus_mouse = true,
			fct = function() showPoolDesc(desc_types) end,
		},
	}

	local prodigies_fct = function()
		if not self:isActorLiveForMutation() then return end
		self.on_finish_prodigies = self.on_finish_prodigies or {}
		local d = require("mod.dialogs.UberTalent").new(self.actor, self.on_finish_prodigies)
		game:registerDialog(d)
	end
	local inscriptions_fct = function()
		if not self:isActorLiveForMutation() then return end
		if (self.actor.inscriptions_slots_added or 0) >= 2 then
			Dialog:simplePopup(_t"Inscriptions", _t"You have learnt all the inscription slots you could.")
		else
			if (self.actor.unused_talents_types or 0) > 0 then
				Dialog:yesnoPopup(_t"Inscriptions", ("You can learn %d new slot(s). Do you wish to buy one with one category point?"):tformat(2 - self.actor.inscriptions_slots_added), function(ret)
					if ret then
						if not self:isActorLiveForMutation() then return end
						if (self.actor.unused_talents_types or 0) <= 0 or (self.actor.inscriptions_slots_added or 0) >= 2 then return end
						self.actor.unused_talents_types = self.actor.unused_talents_types - 1
						self.actor.max_inscriptions = self.actor.max_inscriptions + 1
						self.actor.inscriptions_slots_added = self.actor.inscriptions_slots_added + 1
						if self._mobile_save_points then self:updateButtonsText() else self:updateMobileTopSummary() end
						self:updateMobileActionBar()
					end
				end)
			else
				Dialog:simplePopup(_t"Inscriptions", ("You can still learn %d new slot(s) but you need a category point."):tformat(2 - self.actor.inscriptions_slots_added))
			end
		end
	end

	local on_hide_toggle_ref = { fn = nil }
	local hide_fct = function()
		if on_hide_toggle_ref.fn then
			on_hide_toggle_ref.fn(not self.actor.levelup_hide_unknown_catgories)
		end
	end

	-- Keep prerequisites browsable even before earning the first point.
	top_specs[#top_specs + 1] = {
		key = "b_prodigies", group = "right", text = top_lbl.prodigies,
		nat_w = measureOuterW(top_lbl.prodigies), min_w = 34,
		glow = ((self.actor.unused_prodigies or 0) > 0) and 0.6 or nil,
		fct = prodigies_fct,
	}
	if show_inscriptions then
		top_specs[#top_specs + 1] = {
			key = "b_inscriptions", group = "right", text = top_lbl.inscriptions,
			nat_w = measureOuterW(top_lbl.inscriptions), min_w = 34,
			glow = ((self.actor.unused_talents_types or 0) > 0) and 0.6 or nil,
			fct = inscriptions_fct,
		}
	end
	top_specs[#top_specs + 1] = {
		key = "b_hide_unknown", group = "right", text = top_lbl.hide,
		nat_w = measureOuterW(top_lbl.hide), min_w = 34,
		glow = self.actor.levelup_hide_unknown_catgories and 0.55 or nil,
		fct = hide_fct,
	}

	if self._mobile_plan then
		local label = mtr("Sources", "来源")
		top_specs[#top_specs + 1] = {
			key = "b_mobile_sources", group = "right", text = label,
			nat_w = measureOuterW(label), min_w = 34,
			fct = function()
				if self:isActorLiveForMutation() then return self._change_sources() end
			end,
		}
	end
	local top_outer_w = computeFittedOuterWidths(top_specs, iw, h_gap)
	local top_btns = {}
	local top_left_btns, top_right_btns = {}, {}
	for i, sp in ipairs(top_specs) do
		local fw = math.max(1, top_outer_w[i] - 16)
		local b = Button.new{
			text = sp.text,
			width = fw,
			height = top_want_h,
			can_focus = sp.can_focus,
			can_focus_mouse = sp.can_focus_mouse,
			fct = sp.fct,
		}
		if sp.glow then b.glow = sp.glow end
		self[sp.key] = b
		top_btns[#top_btns + 1] = b
		if sp.group == "left" then
			top_left_btns[#top_left_btns + 1] = b
		else
			top_right_btns[#top_right_btns + 1] = b
		end
	end
	clampRealizedButtonRow(top_btns, iw, h_gap)
	if self._mobile_plan then self.b_go_back = self.b_mobile_sources end
	if self._mobile_save_points then
		local function bind(button, pool, label)
			button.fct = function()
				if self:isActorLiveForMutation() then return self:saveBtnCallback(pool, label) end
			end
		end
		bind(self.b_stat, "stats", _t"stat points")
		bind(self.b_class, "talents", _t"class talent points")
		bind(self.b_generic, "generics", _t"generic talent points")
		bind(self.b_types, "talents_types", _t"talent category points")
	end
	if not show_inscriptions then
		self.b_inscriptions = nil
	end
	self.b_hide_unknown.checked = self.actor.levelup_hide_unknown_catgories and true or false
	self.b_hide_unknown.select = function() hide_fct() end
	self.c_hide_unknown = self.b_hide_unknown

	local real_top_h = 0
	for i = 1, #top_btns do
		if (top_btns[i].h or 0) > real_top_h then real_top_h = top_btns[i].h end
	end

	-- ------------------------------------------------------------------
	-- 2. Streamlined Fixed Bottom Action Bar (<= 5 buttons, measured FIRST!)
	-- ------------------------------------------------------------------
	local btn_want_h = math.min(math.max(34, math.floor(dp_fn(40))), math.max(30, math.floor(ih * 0.20)))
	local bar_avail_w = iw - h_gap * 4
	local minus_w = math.max(34, math.min(math.floor(dp_fn(52)), math.floor(bar_avail_w * 0.13)))
	local primary_w = math.max(70, math.min(math.floor(dp_fn(150)), math.floor(bar_avail_w * 0.31)))
	local detail_w = math.max(46, math.min(math.floor(dp_fn(104)), math.floor(bar_avail_w * 0.19)))
	local cancel_w = math.max(44, math.min(math.floor(dp_fn(92)), math.floor(bar_avail_w * 0.18)))
	local confirm_w = math.max(44, math.min(math.floor(dp_fn(96)), math.floor(bar_avail_w * 0.19)))

	local bar_specs = {
		{ nat_w = minus_w, min_w = 28, max_w = math.floor(dp_fn(60)) },
		{ nat_w = primary_w, min_w = 60, max_w = math.floor(dp_fn(164)) },
		{ nat_w = detail_w, min_w = 40, max_w = math.floor(dp_fn(116)) },
		{ nat_w = cancel_w, min_w = 40, max_w = math.floor(dp_fn(100)) },
		{ nat_w = confirm_w, min_w = 40, max_w = math.floor(dp_fn(104)) },
	}
	local bar_outer_w = computeFittedOuterWidths(bar_specs, iw, h_gap)
	self._mobile_detail_compact = (bar_outer_w[3] < math.floor(dp_fn(76)))

	self.b_mobile_minus = Button.new{text=" - ", width=math.max(1, bar_outer_w[1] - 16), height=btn_want_h, disabled=true, fct=function() self:mobileApplySelected(false) end}
	self.b_mobile_primary = Button.new{text="+1", width=math.max(1, bar_outer_w[2] - 16), height=btn_want_h, disabled=true, fct=function() self:mobilePrimaryAction() end}
	self.b_mobile_plus = self.b_mobile_primary
	self.b_mobile_unlock = nil
	self.b_mobile_detail = Button.new{text=self:getMobileDetailToggleText(), width=math.max(1, bar_outer_w[3] - 16), height=btn_want_h, fct=function() self:toggleDetailedTalentsDesc() end}
	self.b_mobile_cancel = Button.new{text=mtr("Cancel", "取消"), width=math.max(1, bar_outer_w[4] - 16), height=btn_want_h, fct=function() self:mobileCancel() end}
	self.b_mobile_confirm = Button.new{text=mtr("Confirm", "确认"), width=math.max(1, bar_outer_w[5] - 16), height=btn_want_h, fct=function() self:mobileConfirm() end}

	local bar_btns = { self.b_mobile_minus, self.b_mobile_primary, self.b_mobile_detail, self.b_mobile_cancel, self.b_mobile_confirm }
	clampRealizedButtonRow(bar_btns, iw, h_gap)
	self._mobile_detail_compact = ((self.b_mobile_detail.w or 0) < math.floor(dp_fn(76)))
	local cur_dtl = self:getMobileDetailToggleText()
	if self.b_mobile_detail.text ~= cur_dtl then
		self.b_mobile_detail.text = cur_dtl
		if self.b_mobile_detail.generate then self.b_mobile_detail:generate() end
	end

	local real_bar_h = 0
	for i = 1, #bar_btns do
		if (bar_btns[i].h or 0) > real_bar_h then real_bar_h = bar_btns[i].h end
	end

	local left_bar_w = self.b_mobile_minus.w + self.b_mobile_primary.w + h_gap
	local right_bar_w = self.b_mobile_detail.w + self.b_mobile_cancel.w + self.b_mobile_confirm.w + h_gap * 2
	local mid_bar_w = iw - left_bar_w - right_bar_w - h_gap * 2
	local sel_h = math.min(real_bar_h, math.max(20, (self.font_h or 16) + 4))
	self.t_mobile_sel = nil
	if mid_bar_w >= math.max(96, math.floor(dp_fn(110))) then
		self.t_mobile_sel = Textzone.new{width=mid_bar_w, height=sel_h, auto_height=false, can_focus=false, text=mtr("Tap a stat, talent, or category", "点击属性、技能或技能树")}
	end

	-- ------------------------------------------------------------------
	-- 3. Body Budget (computed STRICTLY from realized top_h & bar_h)
	-- ------------------------------------------------------------------
	local m_body_y = real_top_h + v_gap
	local m_body_h = math.max(1, ih - m_body_y - real_bar_h - v_gap)
	local sample_sep = Separator.new{dir="horizontal", size=math.max(1, m_body_h - 4)}
	local sep_w = sample_sep.w or 10
	local m_row_gap = 6
	local m_hdr_h = math.max(22, math.floor(dp_fn(22)))
	local m_frame_off = (iw < dp_fn(800)) and 3 or math.max(3, math.min(5, math.floor(dp_fn(4))))
	local m_stat_w, m_tree_w, m_desc_w, m_icon_s, m_stat_icon_s
	local tree_font = core.display.newFont(FontPackage:getFont("default"), 16)
	local m_tree_y, m_tree_h = m_body_y, m_body_h
	local tab_gap = (ih < 240) and 2 or 4

	if use_4col then
		local avail_w = math.max(4, iw - sep_w * 3)
		m_icon_s = (iw >= dp_fn(900)) and math.floor(dp_fn(40)) or math.floor(dp_fn(38))
		m_stat_w = math.max(math.floor(dp_fn(76)), m_icon_s + 24)
		local rem_w = math.max(3, avail_w - m_stat_w)
		local min_desc_w = math.floor(dp_fn(224))
		local target_tree_w = math.max(math.floor(dp_fn(202)), 4 * (m_icon_s + 2) + 3 * m_frame_off + 20)
		local max_tree_w = math.max(math.floor(dp_fn(180)), math.floor((rem_w - min_desc_w) / 2))
		m_tree_w = math.min(target_tree_w, max_tree_w, math.floor(dp_fn(240)))
		m_desc_w = math.max(1, avail_w - m_stat_w - m_tree_w * 2)
		local max_icon_for_w = math.floor((m_tree_w - 18 - 3 * m_frame_off) / 4) - 2
		if max_icon_for_w < m_icon_s then
			m_icon_s = math.max(16, max_icon_for_w)
		end
		-- Budget one header, icon frame and rank line per expanded category.
		local rows = m_body_h >= dp_fn(384) and 5 or 4
		local row_h = math.floor(m_body_h / rows)
		local frame_budget
		for _, size in ipairs{16, 14, 13, 12, 11} do
			if size ~= 16 then tree_font = core.display.newFont(FontPackage:getFont("default"), size) end
			local _, line_h = tree_font:size("0/5")
			m_hdr_h = math.max(line_h + 4, math.min(math.floor(dp_fn(20)), line_h + 6))
			frame_budget = row_h - m_hdr_h - line_h
			if frame_budget >= (size <= 12 and 24 or dp_fn(30)) + 2 + 3 then break end
		end
		m_row_gap = math.max(3, math.min(m_row_gap, frame_budget - m_icon_s - 2))
		local fit_icon = frame_budget - 2 - m_row_gap
		m_icon_s = math.min(m_icon_s, math.max(24, fit_icon))
		-- Match TalentTrees:recalcHeights, including its bottom scroll padding.
		local _, stat_text_h = tree_font:size("10 (10)")
		local fit_6_icon = math.floor((m_body_h - dp_fn(4)) / 6) - 2 - stat_text_h - m_row_gap
		m_stat_icon_s = math.max(16, math.min(m_icon_s, fit_6_icon))
		self.b_tab_class = nil
		self.b_tab_generic = nil
	else
		local avail_w = math.max(3, iw - sep_w * 2)
		local dp_540 = math.floor(dp_fn(540))
		if avail_w >= dp_540 then
			-- 640x360 @ dp=1.0 (and 1280x800 @ dp=2.0): Stats ~68dp | Class/Generic ~252dp | Detail ~234dp
			m_stat_w = math.max(math.floor(dp_fn(64)), math.min(math.floor(dp_fn(72)), math.floor(avail_w * 0.123)))
			m_tree_w = math.max(math.floor(dp_fn(220)), math.min(math.floor(dp_fn(260)), math.floor(avail_w * 0.455)))
			m_desc_w = math.max(1, avail_w - m_stat_w - m_tree_w)
		else
			-- Ultra-narrow (e.g. 320x240): keep persistent stats + tabbed trees + detail inside iw
			m_stat_w = math.max(40, math.floor(avail_w * 0.18))
			m_tree_w = math.max(76, math.floor(avail_w * 0.44))
			m_desc_w = math.max(1, avail_w - m_stat_w - m_tree_w)
		end
		local min_3col_icon = math.floor(dp_fn(44))
		local max_3col_icon = math.floor(dp_fn(48))
		local target_3col_icon = (avail_w >= dp_540)
			and math.min(max_3col_icon, math.max(min_3col_icon, math.floor(dp_fn(46))))
			or math.floor(dp_fn(24))
		local max_icon_for_w = math.floor((m_tree_w - 22 - 3 * m_frame_off) / 4) - 2
		m_icon_s = math.max(16, math.min(target_3col_icon, max_icon_for_w))
		if avail_w >= dp_540 and m_icon_s < min_3col_icon and (4 * (min_3col_icon + 2) + 3 * m_frame_off + 20) <= m_tree_w then
			m_icon_s = min_3col_icon
		end
		m_stat_icon_s = math.max(16, math.min(m_icon_s, m_stat_w - 22))

		-- Build Class / Generic tab strip and measure realized tab_h BEFORE creating trees
		local tab_btn_gap = 2
		local tab_usable_w = math.max(36, m_tree_w - tab_btn_gap)
		local tab_w1 = math.floor(tab_usable_w / 2)
		local tab_w2 = tab_usable_w - tab_w1
		self._mobile_tab_compact = (tab_w1 < math.floor(dp_fn(86)))
		local ct_lbl, gt_lbl = self:getMobileTabLabels()
		local tab_want_h = math.min(math.max(26, math.floor(dp_fn(34))), math.max(24, math.floor(m_body_h * 0.24)))
		self.b_tab_class = Button.new{
			text = ct_lbl,
			width = math.max(1, tab_w1 - 16),
			height = tab_want_h,
			fct = function() self:switchMobileTreeTab("class") end,
		}
		self.b_tab_generic = Button.new{
			text = gt_lbl,
			width = math.max(1, tab_w2 - 16),
			height = tab_want_h,
			fct = function() self:switchMobileTreeTab("generic") end,
		}
		clampRealizedButtonRow({ self.b_tab_class, self.b_tab_generic }, m_tree_w, tab_btn_gap)
		self.b_tab_class.glow = (self.mobile_active_tree_tab == "class") and 0.55 or nil
		self.b_tab_generic.glow = (self.mobile_active_tree_tab == "generic") and 0.55 or nil
		local real_tab_h = math.max(self.b_tab_class.h or 0, self.b_tab_generic.h or 0)
		m_tree_y = m_body_y + real_tab_h + tab_gap
		m_tree_h = math.max(1, m_body_h - real_tab_h - tab_gap)
	end

	local recreate_trees = function()
		self.c_ctree = TalentTrees.new{
			font = tree_font,
			tiles=game.uiset.hotkeys_display_icons,
			tree=self.ctree,
			width=m_tree_w,
			height=m_tree_h,
			select_only=true,
			icon_size=m_icon_s,
			frame_offset=m_frame_off,
			header_min_h=m_hdr_h,
			row_gap=m_row_gap,
			on_select=function(item, src) self:mobileSelectItem(item, src) end,
			tooltip=function(item) return self:getTalentDesc(item) end,
			on_use = function(item, inc) self:onUseTalent(item, inc) end,
			on_expand = function(item) self.actor.__hidden_talent_types[item.type] = not item.shown end,
			scrollbar = true, no_tooltip = self.no_tooltip,
			message_box = self.t_
		}

		self.c_gtree = TalentTrees.new{
			font = tree_font,
			tiles=game.uiset.hotkeys_display_icons,
			tree=self.gtree,
			width=m_tree_w,
			height=m_tree_h,
			select_only=true,
			icon_size=m_icon_s,
			frame_offset=m_frame_off,
			header_min_h=m_hdr_h,
			row_gap=m_row_gap,
			on_select=function(item, src) self:mobileSelectItem(item, src) end,
			tooltip=function(item) return self:getTalentDesc(item) end,
			on_use = function(item, inc) self:onUseTalent(item, inc) end,
			on_expand = function(item) self.actor.__hidden_talent_types[item.type] = not item.shown end,
			scrollbar = true, no_tooltip = self.no_tooltip,
		}
	end
	recreate_trees()

	self.c_stat = TalentTrees.new{
		font = tree_font,
		tiles=game.uiset.hotkeys_display_icons,
		tree=self.tree_stats, no_cross = true,
		width=m_stat_w,
		height=m_body_h,
		dont_select_top = true,
		scrollbar = true,
		select_only = true,
		center_single = true,
		icon_size = m_stat_icon_s,
		row_gap = m_row_gap,
		on_select = function(item, src) self:mobileSelectItem(item, src) end,
		tooltip=function(item) return self:getStatDesc(item) end,
		on_use = function(item, inc) self:onUseTalent(item, inc) end,
		no_tooltip = self.no_tooltip,
	}

	on_hide_toggle_ref.fn = function(s)
		local c_scroll = (self.c_ctree and self.c_ctree.getScrollPos) and self.c_ctree:getScrollPos() or 0
		local g_scroll = (self.c_gtree and self.c_gtree.getScrollPos) and self.c_gtree:getScrollPos() or 0
		local sel = self.mobile_selection
		local ck, cid = self.c_ctree:getSelectedIdentity()
		local gk, gid = self.c_gtree:getSelectedIdentity()

		self.actor.levelup_hide_unknown_catgories = s and true or false
		self:generateList()
		local oldctree, oldgtree = self.c_ctree, self.c_gtree
		recreate_trees()
		syncReplaceUI(self, oldctree, self.c_ctree)
		syncReplaceUI(self, oldgtree, self.c_gtree)
		if self.mobile_layout_mode == "3col" then
			self:toggleDisplay(self.c_ctree, self.mobile_active_tree_tab == "class")
			self:toggleDisplay(self.c_gtree, self.mobile_active_tree_tab == "generic")
		end
		if self.c_ctree.setScrollPos then self.c_ctree:setScrollPos(c_scroll) end
		if self.c_gtree.setScrollPos then self.c_gtree:setScrollPos(g_scroll) end
		self:updateMobileTopSummary()
		if sel and sel.tree == oldctree and ck == sel.kind and cid == sel.id then
			self:mobileSelectItem(self.c_ctree:selectByIdentity(ck, cid), self.c_ctree)
		elseif sel and sel.tree == oldgtree and gk == sel.kind and gid == sel.id then
			self:mobileSelectItem(self.c_gtree:selectByIdentity(gk, gid), self.c_gtree)
		elseif sel and sel.tree == self.c_stat then
			self:updateMobileActionBar()
		else
			self:mobileSelectItem(nil)
		end
	end
	self.b_hide_unknown.on_change = on_hide_toggle_ref.fn

	local msg_w = math.max(80, math.min(math.floor(2 * iw / 3), iw - 12))
	self.t_messages = StatusBox.new{
		font = core.display.newFont(FontPackage:getFont("default"), 16),
		width = msg_w, delay = 1,
	}

	-- Assemble single-row top bar UI entries
	local ret = {}
	local left_sum = 0
	for i = 1, #top_left_btns do left_sum = left_sum + top_left_btns[i].w + (i > 1 and h_gap or 0) end
	local right_sum = 0
	for i = 1, #top_right_btns do right_sum = right_sum + top_right_btns[i].w + (i > 1 and h_gap or 0) end
	local tx = 0
	for i = 1, #top_left_btns do
		local b = top_left_btns[i]
		ret[#ret + 1] = { left = tx, top = 0, ui = b }
		tx = tx + b.w + h_gap
	end
	if left_sum + h_gap + right_sum <= iw then
		local rx = iw - right_sum
		for i = 1, #top_right_btns do
			local b = top_right_btns[i]
			ret[#ret + 1] = { left = rx, top = 0, ui = b }
			rx = rx + b.w + h_gap
		end
	else
		for i = 1, #top_right_btns do
			local b = top_right_btns[i]
			ret[#ret + 1] = { left = tx, top = 0, ui = b }
			tx = tx + b.w + h_gap
		end
	end

	-- Assemble adaptive body UI entries
	if self._mobile_plan then self._mobile_stat_display = rawget(self.c_stat, "display") end
	local sep_h = math.max(1, m_body_h - 4)
	local cx = 0
	ret[#ret + 1] = { left = cx, top = m_body_y, ui = self.c_stat }
	cx = cx + m_stat_w
	local vsep1 = Separator.new{dir="horizontal", size=sep_h}
	ret[#ret + 1] = { left = cx, top = m_body_y + 2, ui = vsep1 }
	cx = cx + vsep1.w

	if use_4col then
		ret[#ret + 1] = { left = cx, top = m_body_y, ui = self.c_ctree }
		cx = cx + m_tree_w
		local vsep2 = Separator.new{dir="horizontal", size=sep_h}
		ret[#ret + 1] = { left = cx, top = m_body_y + 2, ui = vsep2 }
		cx = cx + vsep2.w
		ret[#ret + 1] = { left = cx, top = m_body_y, ui = self.c_gtree }
		cx = cx + m_tree_w
		local vsep3 = Separator.new{dir="horizontal", size=sep_h}
		ret[#ret + 1] = { left = cx, top = m_body_y + 2, ui = vsep3 }
		cx = cx + vsep3.w
	else
		local tree_x = cx
		ret[#ret + 1] = { left = tree_x, top = m_body_y, ui = self.b_tab_class }
		ret[#ret + 1] = { left = tree_x + self.b_tab_class.w + 2, top = m_body_y, ui = self.b_tab_generic }
		ret[#ret + 1] = { left = tree_x, top = m_tree_y, ui = self.c_ctree, hidden = (self.mobile_active_tree_tab ~= "class") }
		ret[#ret + 1] = { left = tree_x, top = m_tree_y, ui = self.c_gtree, hidden = (self.mobile_active_tree_tab ~= "generic") }
		cx = cx + m_tree_w
		local vsep2 = Separator.new{dir="horizontal", size=sep_h}
		ret[#ret + 1] = { left = cx, top = m_body_y + 2, ui = vsep2 }
		cx = cx + vsep2.w
	end

	local final_desc_w = math.max(1, iw - cx)
	self.c_desc = TextzoneList.new{ focus_check = true, scrollbar = true, width = final_desc_w, height = m_body_h, dest_area = { h = m_body_h } }
	m_desc_w = final_desc_w
	ret[#ret + 1] = { left = cx, top = m_body_y, ui = self.c_desc }

	-- Assemble fixed bottom action bar (5 buttons)
	ret[#ret + 1] = { left = 0, bottom = 0, ui = self.b_mobile_minus }
	ret[#ret + 1] = { left = self.b_mobile_minus.w + h_gap, bottom = 0, ui = self.b_mobile_primary }
	if self.t_mobile_sel then
		ret[#ret + 1] = { left = left_bar_w + h_gap, bottom = math.max(0, math.floor((real_bar_h - sel_h) / 2)), ui = self.t_mobile_sel }
	end
	ret[#ret + 1] = { right = 0, bottom = 0, ui = self.b_mobile_confirm }
	ret[#ret + 1] = { right = self.b_mobile_confirm.w + h_gap, bottom = 0, ui = self.b_mobile_cancel }
	ret[#ret + 1] = { right = self.b_mobile_confirm.w + self.b_mobile_cancel.w + h_gap * 2, bottom = 0, ui = self.b_mobile_detail }
	ret[#ret + 1] = { hcenter = 0, top = m_body_y, ui = self.t_messages }

	self.mobile_layout = {
		mode = self.mobile_layout_mode,
		top_h = real_top_h,
		body_y = m_body_y,
		body_h = m_body_h,
		tree_y = m_tree_y,
		tree_h = m_tree_h,
		btn_h = real_bar_h,
		stat_w = m_stat_w,
		tree_w = m_tree_w,
		desc_w = m_desc_w,
		icon_s = m_icon_s,
		stat_icon_s = m_stat_icon_s,
		hdr_h = m_hdr_h,
		row_gap = m_row_gap,
		top_wrap = false,
		bottom_button_count = #bar_btns,
	}
	if self._mobile_save_points then self:updateButtonsText() end
	self:updateMobileActionBar()
	return ret
end

function _M:getStatDesc(item)
	local stat_id = item.stat
	if not stat_id then return item.desc end
	local text = tstring{}
	text:merge(item.desc:toTString())
	text:add(true, true)
	local diff = self.actor:getStat(stat_id, nil, nil, true) - self.actor_dup:getStat(stat_id, nil, nil, true)
	local color = diff >= 0 and {"color", "LIGHT_GREEN"} or {"color", "RED"}
	local dc = {"color", "LAST"}

	text:add(_t"Current value: ", {"color", "LIGHT_GREEN"}, ("%d"):format(self.actor:getStat(stat_id)), dc, true)
	text:add(_t"Base value: ", {"color", "LIGHT_GREEN"}, ("%d"):format(self.actor:getStat(stat_id, nil, nil, true)), dc, true, true)

	text:add({"color", "LIGHT_BLUE"}, _t"Stat gives:", dc, true)
	if stat_id == self.actor.STAT_CON then
		local multi_life = 4 + (self.actor.inc_resource_multi.life or 0)
		text:add(_t"Max life: ", color, ("%0.2f"):format(diff * multi_life), dc, true)
		text:add(_t"Physical save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Healing mod: ", color, ("%0.1f%%"):format((self.actor:combatStatLimit("con", 1.5, 0, 0.5) - self.actor_dup:combatStatLimit("con", 1.5, 0, 0.5))*100), dc, true)
	elseif stat_id == self.actor.STAT_WIL then
		if self.actor:knowTalent(self.actor.T_MANA_POOL) then
			local multi_mana = 5 + (self.actor.inc_resource_multi.mana or 0)
			text:add(_t"Max mana: ", color, ("%0.2f"):format(diff * multi_mana), dc, true)
		end
		if self.actor:knowTalent(self.actor.T_STAMINA_POOL) then
			local multi_stamina = 2.5 + (self.actor.inc_resource_multi.stamina or 0)
			text:add(_t"Max stamina: ", color, ("%0.2f"):format(diff * multi_stamina), dc, true)
		end
		if self.actor:knowTalent(self.actor.T_PSI_POOL) then
			local multi_psi = 1 + (self.actor.inc_resource_multi.psi or 0)
			text:add(_t"Max psi: ", color, ("%0.2f"):format(diff * multi_psi), dc, true)
		end
		text:add(_t"Mindpower: ", color, ("%0.2f"):format(diff * 0.7), dc, true)
		text:add(_t"Mental save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Spell save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
--		if self.actor:attr("use_psi_combat") then
--			text:add("Accuracy: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
--		end
	elseif stat_id == self.actor.STAT_STR then
		text:add(_t"Physical power: ", color, ("%0.2f"):format(diff), dc, true)
		text:add(_t"Max encumbrance: ", color, ("%0.2f"):format(diff * 1.8), dc, true)
		text:add(_t"Physical save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
	elseif stat_id == self.actor.STAT_CUN then
		text:add(_t"Crit. chance: ", color, ("%0.2f"):format(diff * 0.3), dc, true)
		text:add(_t"Mental save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Mindpower: ", color, ("%0.2f"):format(diff * 0.4), dc, true)
		if self.actor:attr("use_psi_combat") then
			text:add(_t"Accuracy: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		end
	elseif stat_id == self.actor.STAT_MAG then
		text:add(_t"Spell save: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Spellpower: ", color, ("%0.2f"):format(diff * 1), dc, true)
	elseif stat_id == self.actor.STAT_DEX then
		text:add(_t"Defense: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Ranged defense: ", color, ("%0.2f"):format(diff * 0.35), dc, true)
		text:add(_t"Accuracy: ", color, ("%0.2f"):format(diff), dc, true)
		text:add(_t"Shrug off criticals chance: ", color, ("%0.2f%%"):format(diff * 0.3), dc, true)
	end

	if self.actor.player and self.desc_def and self.desc_def.getStatDesc and self.desc_def.getStatDesc(stat_id, self.actor) then
		text:add({"color", "LIGHT_BLUE"}, _t"Class powers:", dc, true)
		text:add(self.desc_def.getStatDesc(stat_id, self.actor))
	end
	return text
end

local tokenize_number = {}
local tokenize_digit = lpeg.R("09") + lpeg.P"%"

-- Matches: 10, -10, 0
tokenize_number.integer =
	(lpeg.S("+-") ^ -1) *
	(tokenize_digit   ^  1)

-- Matches: .6, .899, .9999873
tokenize_number.fractional =
	(lpeg.P(".")   ) *
	(tokenize_digit ^ 1)

-- Matches: 55.97, -90.8, .9 
tokenize_number.decimal =	
	(tokenize_number.integer *                     -- Integer
	(tokenize_number.fractional ^ -1)) +           -- Fractional
	((lpeg.S("+-") ^ -1) * tokenize_number.fractional)  -- Completely fractional number

function _M:getTalentDesc(item)
	self.last_drawn_talent = item.talent
	local text = tstring{}

	if config.settings.cheat and item.talent then
 		text:add({"color", "GOLD"}, {"font", "bold"}, util.getval(item.rawname, item), " (", self.actor:getTalentFromId(item.talent).id,")", {"color", "LAST"}, {"font", "normal"})
	else
 		text:add({"color", "GOLD"}, {"font", "bold"}, util.getval(item.rawname, item), {"color", "LAST"}, {"font", "normal"})
 	end
	text:add(true, true)

	if item.type then
		text:add({"color",0x00,0xFF,0xFF}, _t"Talent Category", true)
		text:add({"color",0x00,0xFF,0xFF}, _t"A talent category contains talents you may learn. You gain a talent category point at level 10, 20 and 34. You may also find trainers or artifacts that allow you to learn more.\nA talent category point can be used either to learn a new category or increase the mastery of a known one.", true, true, {"color", "WHITE"})

		if self.actor.talents_types_def[item.type].generic then
			text:add({"color",0x00,0xFF,0xFF}, _t"Generic talent tree", true)
			text:add({"color",0x00,0xFF,0xFF}, _t"A generic talent allows you to perform various utility actions and improve your character. It represents a skill anybody can learn (should you find a trainer for it). You gain one point every level (except every 5th level). You may also find trainers or artifacts that allow you to learn more.", true, true, {"color", "WHITE"})
		else
			text:add({"color",0x00,0xFF,0xFF}, _t"Class talent tree", true)
			text:add({"color",0x00,0xFF,0xFF}, _t"A class talent allows you to perform new combat moves, cast spells, and improve your character. It represents the core function of your class. You gain one point every level and two every 5th level. You may also find trainers or artifacts that allow you to learn more.", true, true, {"color", "WHITE"})
		end

		text:add(self.actor:getTalentTypeFrom(item.type).description)

	else
		local t = self.actor:getTalentFromId(item.talent)

		local unlearnable, could_unlearn = self:isUnlearnable(t, true)
		if unlearnable then
			local max = tostring(self.actor:lastLearntTalentsMax(t.generic and "generic" or "class"))
			text:add({"color","LIGHT_BLUE"}, _t"This talent was recently learnt; you can still unlearn it.", true, ("The last %d %s talents you learnt are always unlearnable."):tformat(max, t.generic and _t" generic" or _t" class"), " ", {"color","LAST"}, true, true)
		elseif t.no_unlearn_last then
			text:add({"color","YELLOW"}, _t"This talent can alter the world in a permanent way; as such, you can never unlearn it once known.", {"color","LAST"}, true, true)
		elseif could_unlearn then
			local max = tostring(self.actor:lastLearntTalentsMax(t.generic and "generic" or "class"))
			text:add({"color","LIGHT_BLUE"}, _t"This talent was recently learnt; you can still unlearn it if you are out of combat or in a quiet area like a #{bold}#town#{normal}#.", true, ("The last %d %s talents you learnt are always unlearnable."):tformat(max, t.generic and _t" generic" or _t" class"), {"color","LAST"}, true, true)
		end

		local traw = self.actor:getTalentLevelRaw(t.id)
		local lvl_alt = self.actor:alterTalentLevelRaw(t, traw) - traw
		if config.settings.tome.show_detailed_talents_desc then
			local list = {}
			for i = 1, 5 do
				local d = self.actor:getTalentReqDesc(item.talent, i-traw):toTString():tokenize(" ()[]")
				d:merge(self.actor:getTalentFullDescription(t, i-traw))
				list[i] = d
				-- list[i] = d:tokenize(tokenize_number.decimal)
			end			
			text:add({"font", "bold"}, _t"Current talent level: "..traw)
			if lvl_alt ~= 0 then text:add((" (%+0.1f bonus level)"):tformat(lvl_alt)) end
			text:add({"font", "normal"}, true)
			text:merge(tstring:diffMulti(list, function(diffs, res)
				for i, d in ipairs(diffs) do
					if i ~= traw then
						res:add{"color", "YELLOW_GREEN"}
					else
						res:add{"color", "LIGHT_GREEN"}
						res:add{"font", "bold"}
					end
					res:add(d.str)
					if i == traw then
						res:add{"font", "normal"}
					end
					res:add{"color", "LAST"}
					if i < #list then res:add(", ") end
				end
			end))
			if self.is_mobile then
				text:add(true, true, {"font", "italic"}, {"color", "GREY"}, mtr("<Tap 'Detail' below to swap to simple display>", "<点击下方「详细」按钮切换为简洁显示>"), {"color", "LAST"}, {"font", "normal"})
			else
				text:add(true, true, {"font", "italic"}, {"color", "GREY"}, _t"<Press 'x' to swap to simple display>", {"color", "LAST"}, {"font", "normal"})
			end
		else
			local diff_full = function(i2, i1, res)
				res:add({"color", "LIGHT_GREEN"}, i1, {"color", "LAST"}, " [->", {"color", "YELLOW_GREEN"}, i2, {"color", "LAST"}, "]")
			end
			local diff_color = function(i2, i1, res)
				res:add({"color", "LIGHT_GREEN"}, i1, {"color", "LAST"})
			end
			if traw == 0 then
				local req = self.actor:getTalentReqDesc(item.talent, 1):toTString():tokenize(" ()[]")
				text:add{"color","WHITE"}
				text:add({"font", "bold"}, _t"First talent level: ", tostring(traw+1))
				if lvl_alt ~= 0 then text:add((" (%+0.1f bonus level)"):tformat(lvl_alt)) end
				text:add({"font", "normal"}, true)
				text:merge(req)
				text:merge(self.actor:getTalentFullDescription(t, 1000):diffWith(self.actor:getTalentFullDescription(t, 1), diff_color))
			elseif traw < self:getMaxTPoints(t) then
				local req = self.actor:getTalentReqDesc(item.talent):toTString():tokenize(" ()[]")
				local req2 = self.actor:getTalentReqDesc(item.talent, 1):toTString():tokenize(" ()[]")
				text:add{"color","WHITE"}
				text:add({"font", "bold"}, traw == 0 and _t"Next talent level" or _t"Current talent level: ", tostring(traw), " [-> ", tostring(traw + 1), "]")
				if lvl_alt ~= 0 then text:add((" (%+0.1f bonus level)"):tformat(lvl_alt)) end
				text:add({"font", "normal"}, true)
				text:merge(req2:diffWith(req, diff_full))
				text:merge(self.actor:getTalentFullDescription(t, 1):diffWith(self.actor:getTalentFullDescription(t), diff_full))
			else
				local req = self.actor:getTalentReqDesc(item.talent):toTString():tokenize(" ()[]")
				text:add({"font", "bold"}, _t"Current talent level: "..traw)
				if lvl_alt ~= 0 then text:add((" (%+0.1f bonus level)"):tformat(lvl_alt)) end
				text:add({"font", "normal"}, true)
				text:merge(req)
				text:merge(self.actor:getTalentFullDescription(t, 1000):diffWith(self.actor:getTalentFullDescription(t), diff_color))
			end
			if self.is_mobile then
				text:add(true, true, {"font", "italic"}, {"color", "GREY"}, mtr("<Tap 'Detail' below to swap to advanced display>", "<点击下方「详细」按钮切换为详细显示>"), {"color", "LAST"}, {"font", "normal"})
			else
				text:add(true, true, {"font", "italic"}, {"color", "GREY"}, _t"<Press 'x' to swap to advanced display>", {"color", "LAST"}, {"font", "normal"})
			end
		end
	end

	return text
end

function _M:onUseTalent(item, inc)
	if self.is_mobile and not self:isActorLiveForMutation() then return end
	if item.type then
		self:learnType(item.type, inc)
		item.shown = (self.actor.__hidden_talent_types[item.type] == nil and self.actor:knowTalentType(item.type)) or (self.actor.__hidden_talent_types[item.type] ~= nil and not self.actor.__hidden_talent_types[item.type])
		local t = (item.isgeneric==0 and self.c_gtree or self.c_ctree)
		item.shown = not item.shown t:onExpand(item, inc)
		t:redrawAllItems()
	elseif item.talent then
		self:learnTalent(item.talent, inc)
		local t = (item.isgeneric==0 and self.c_gtree or self.c_ctree)
		t:redrawAllItems()
	elseif item.stat then
		self:incStat(item.stat, inc and 1 or -1)
		self.c_stat:redrawAllItems()
		self.c_ctree:redrawAllItems()
		self.c_gtree:redrawAllItems()
	end

	if self.is_mobile then
		-- Never auto-jump Class/Generic tab when point pools reach 0.
		self:updateMobileTopSummary()
		self:updateMobileActionBar()
	else
		self.b_stat.text = (_t"Stats: %s"):tformat(self.actor.unused_stats)
		self.b_stat:generate()
		self.b_class.text = (_t"Class points: %s"):tformat(self.actor.unused_talents)
		self.b_class:generate()
		self.b_generic.text = (_t"Generic points: %s"):tformat(self.actor.unused_generics)
		self.b_generic:generate()
		self.b_types.text = (_t"Category points: %s"):tformat(self.actor.unused_talents_types)
		self.b_types:generate()
	end
end

function _M:switchMobileTreeTab(tab)
	if not self.is_mobile or self.mobile_layout_mode ~= "3col" then return false end
	if tab ~= "class" and tab ~= "generic" then return false end
	if self.mobile_active_tree_tab == tab then return true end

	local old_tab = self.mobile_active_tree_tab
	local old_tree = (old_tab == "class") and self.c_ctree or self.c_gtree
	local new_tree = (tab == "class") and self.c_ctree or self.c_gtree
	self._mobile_tab_state = self._mobile_tab_state or { class = {}, generic = {} }
	local old_st = self._mobile_tab_state[old_tab]
	if old_tree then
		if old_tree.getScrollPos then old_st.scroll = old_tree:getScrollPos() end
		if old_tree.getSelectedIdentity then
			local k, id = old_tree:getSelectedIdentity()
			if k ~= nil and id ~= nil then
				old_st.kind, old_st.id = k, id
			end
		end
	end

	self.mobile_active_tree_tab = tab
	self:toggleDisplay(self.c_ctree, tab == "class")
	self:toggleDisplay(self.c_gtree, tab == "generic")
	if self.b_tab_class then self.b_tab_class.glow = (tab == "class") and 0.55 or nil end
	if self.b_tab_generic then self.b_tab_generic.glow = (tab == "generic") and 0.55 or nil end

	local new_st = self._mobile_tab_state[tab] or {}
	if new_tree and new_tree.setScrollPos then
		new_tree:setScrollPos(new_st.scroll or 0)
	end
	local stat_selected = self.selected_item and self.selected_item.stat ~= nil
	if not stat_selected then
		local restored = nil
		if new_tree and new_st.kind ~= nil and new_st.id ~= nil and new_tree.selectByIdentity then
			restored = new_tree:selectByIdentity(new_st.kind, new_st.id)
		end
		self:mobileSelectItem(restored, new_tree)
	else
		clearTreeSelection(new_tree)
	end
	return true
end

function _M:mobileTreeVisible(tree)
	local entry = self.ui_by_ui and self.ui_by_ui[tree]
	if not entry then
		for _, ui in ipairs(self.uis or {}) do
			if ui.ui == tree then entry = ui break end
		end
	end
	if not entry or entry.hidden then return false end
	return tree == self.c_stat
		or (tree == self.c_ctree and (self.mobile_layout_mode == "4col" or self.mobile_active_tree_tab == "class"))
		or (tree == self.c_gtree and (self.mobile_layout_mode == "4col" or self.mobile_active_tree_tab == "generic"))
end

function _M:mobileSelectItem(item, tree, help)
	local kind = item and (item.stat and "stat" or item.talent and "talent" or item.type and "type")
	local id = kind and item[kind]
	if not kind or not self:mobileTreeVisible(tree) or tree:selectByIdentity(kind, id) ~= item then
		item, tree, kind, id = nil, nil, nil, nil
	end
	for _, other in ipairs({self.c_stat, self.c_ctree, self.c_gtree}) do
		if other ~= tree then clearTreeSelection(other) end
	end
	if self.mobile_layout_mode == "3col" and tree ~= self.c_stat then
		local state = self._mobile_tab_state[self.mobile_active_tree_tab]
		state.kind, state.id = kind, id
	end
	self.selected_item, self.mobile_help = item, help
	self.mobile_selection = item and {tree=tree, actor=self.actor, kind=kind, id=id}
	self:updateMobileActionBar()
end

function _M:mobileSelectionValid()
	local sel = self.mobile_selection
	if not sel or sel.actor ~= self.actor or not self:mobileTreeVisible(sel.tree) then return false end
	local kind, id, item = sel.tree:getSelectedIdentity()
	if kind ~= sel.kind or id ~= sel.id or item ~= self.selected_item or item[kind] ~= id then return false end
	local row = sel.tree.tree[sel.tree.sel_i]
	return row and (row == item or (row.shown and row.nodes[sel.tree.sel_j] == item))
end

function _M:on_recover_focus()
	if not self.is_mobile or not self:isActorLiveForMutation() then return end
	self:updateMobileTopSummary()
	self:updateMobileActionBar()
end

function _M:getMobileSelectionCapabilities(item)
	local reason
	local can_dec, can_inc, can_unlock = false, false, false
	local unlock_text = mtr("Unlock", "解锁")
	local primary_text = "+1"
	local label = mtr("Tap a stat, talent, or category", "点击属性、技能或技能树")
	local compact = self._mobile_primary_compact and true or false

	if item and item.stat then
		local sid = item.stat
		local cur = self.actor:getStat(sid, nil, nil, true)
		local base = self.actor_dup:getStat(sid, nil, nil, true)
		local limit = 60 + math.max(0, self.actor.level - 50)
		local level_cap = self.actor.level * 1.4 + 20
		if self.actor:isStatMax(sid) or cur >= limit then
			reason = mtr("Stat maximum reached (%d)", "已达到属性上限（%d）"):format(cur)
		elseif cur >= level_cap then
			local required = math.floor((cur - 20) / 1.4) + 1
			reason = mtr("Stat cap %d. Requires level %d.", "当前属性上限%d，需要角色等级%d。"):format(math.ceil(level_cap), required)
		elseif (self.actor.unused_stats or 0) <= 0 then
			reason = mtr("No stat points left", "属性点不足")
		end
		can_inc = not reason
		can_dec = cur > base
		primary_text = compact and mtr("+1 Stat", "+1属") or mtr("+1 (1 Stat)", "+1 (1属性)")
		local sname = util.getval(item.rawname, item) or util.getval(item.name, item) or ""
		label = ("%s: %d (%d)"):format(tostring(sname), self.actor:getStat(sid), cur)
	elseif item and item.talent then
		local tid = item.talent
		local t = self.actor:getTalentFromId(tid)
		if t then
			local t_index = t.generic and "unused_generics" or "unused_talents"
			local raw = self.actor:getTalentLevelRaw(tid)
			local maxp = self:getMaxTPoints(t)
			if raw >= maxp then
				reason = mtr("Talent maximum reached", "技能已满级")
			elseif (self.actor[t_index] or 0) < 1 then
				reason = t.generic and mtr("No generic points left", "通用技能点不足") or mtr("No class points left", "职业技能点不足")
			elseif not self.actor:canLearnTalent(t) then
				local req = t.require
				if type(req) == "function" then req = req(self.actor, t) end
				local level = req and util.getval(req.level, raw + 1)
				reason = level and level > self.actor.level and mtr("Requires level %d", "需要角色等级%d"):format(level)
					or mtr("Talent prerequisites not met", "尚未满足技能学习条件")
			end
			can_inc = not reason
			can_dec = (self.actor:knowTalent(tid) and true or false)
				and ((self:isUnlearnable(t, true) and true or false) or raw > self.actor_dup:getTalentLevelRaw(tid))
			if t.generic then
				primary_text = compact and mtr("+1 Gen", "+1通") or mtr("+1 (1 Gen)", "+1 (1通用)")
			else
				primary_text = compact and mtr("+1 Cls", "+1职") or mtr("+1 (1 Class)", "+1 (1职业)")
			end
			label = ("%s (%d/%d)"):format(tostring(util.getval(item.rawname, item) or t.name), raw, maxp)
		end
	elseif item and item.type then
		local tt = item.type
		local known = self.actor:knowTalentType(tt)
		local inc_cnt = (self.actor.__increased_talent_types and self.actor.__increased_talent_types[tt]) or 0
		local dup_known = self.actor_dup:knowTalentType(tt)
		local dup_inc = (self.actor_dup.__increased_talent_types and self.actor_dup.__increased_talent_types[tt]) or 0
		local def = self.actor.talents_types_def and self.actor.talents_types_def[tt]
		unlock_text = known and mtr("Enhance", "强化") or mtr("Unlock", "解锁")
		if known then
			primary_text = compact and mtr("Enh(1)", "强化(1)") or mtr("Enhance (1 Cat)", "强化 (1大类)")
		else
			primary_text = compact and mtr("Unl(1)", "解锁(1)") or mtr("Unlock (1 Cat)", "解锁 (1大类)")
		end
		if not def then
			reason = mtr("Category unavailable", "技能树不可用")
		elseif known and inc_cnt >= 1 then
			reason = mtr("Each category can be enhanced only once", "每个技能树只能强化一次")
		elseif (def.min_lev or 0) > self.actor.level then
			reason = mtr("Requires level %d", "需要角色等级%d"):format(def.min_lev)
		elseif (self.actor.unused_talents_types or 0) <= 0 then
			reason = mtr("No category points left", "大类技能点不足")
		end
		can_unlock = not reason
		can_dec = (known and true or false) and ((inc_cnt > dup_inc) or not dup_known)
		label = tostring(util.getval(item.rawname, item) or tt)
	end

	local can_primary = (item and item.type) and can_unlock or can_inc

	return {
		reason = reason,
		can_dec = can_dec and true or false,
		can_inc = can_inc and true or false,
		can_unlock = can_unlock and true or false,
		can_primary = can_primary and true or false,
		unlock_text = unlock_text,
		primary_text = primary_text,
		label = label,
	}
end

function _M:refreshMobileDetail()
	local item = self.selected_item
	if self.c_desc and self.c_desc.switchItem then
		local text = tstring{}
		if self.title ~= self._mobile_title_text then text:add(self._mobile_title_text, true) end
		if self.mobile_reason then text:add({"color", "GOLD"}, self.mobile_reason, {"color", "LAST"}, true) end
		local desc = item and (item.stat and self:getStatDesc(item) or self:getTalentDesc(item)) or self.mobile_help or self.mobile_guide
		if desc then
			if #text == 0 then text = desc else text:merge(desc) end
		end
		self.c_desc:erase()
		self.c_desc.cur_item = nil
		self.c_desc.scroll_inertia = 0
		if desc or #text > 0 then
			self.c_desc:switchItem(text, text, true)
		else
			self.c_desc.max_h, self.c_desc.can_focus = 0, false
			local bar = self.c_desc.scrollbar
			if type(bar) == "table" then bar.pos, bar.max = 0, 0 end
		end
	end
end

function _M:updateMobileActionBar()
	if not self.is_mobile or not self.b_mobile_minus then return end
	if self.selected_item and not self:mobileSelectionValid() then return self:mobileSelectItem(nil) end
	local item = self.selected_item
	local cap = self:getMobileSelectionCapabilities(item)
	self.mobile_reason = cap.reason
	self:refreshMobileDetail()

	self.b_mobile_minus.disabled = not cap.can_dec
	if self.b_mobile_primary then
		self.b_mobile_primary.disabled = not cap.can_primary
		if self.b_mobile_primary.text ~= cap.primary_text then
			self.b_mobile_primary.text = cap.primary_text
			if self.b_mobile_primary.generate then self.b_mobile_primary:generate() end
		end
	end
	if self.t_mobile_sel and self.t_mobile_sel.text ~= cap.label then
		self.t_mobile_sel.text = cap.label
		self.t_mobile_sel:generate()
	end
end

function _M:mobilePrimaryAction()
	if not self:isActorLiveForMutation() then return false end
	if not self.selected_item then return false end
	if self.selected_item.type then
		return self:mobileUnlockSelected()
	end
	return self:mobileApplySelected(true)
end

function _M:mobileApplySelected(inc)
	if not self:isActorLiveForMutation() then return false end
	if not self:mobileSelectionValid() then self:mobileSelectItem(nil) return false end
	if not self.selected_item then return false end
	if inc and self.selected_item.type then
		self:updateMobileActionBar()
		return false
	end
	local cap = self:getMobileSelectionCapabilities(self.selected_item)
	if (inc and not cap.can_inc) or ((not inc) and not cap.can_dec) then
		self:updateMobileActionBar()
		return false
	end
	self:onUseTalent(self.selected_item, inc)
	return true
end

function _M:mobileUnlockSelected()
	if not self:isActorLiveForMutation() then return false end
	if not self:mobileSelectionValid() then self:mobileSelectItem(nil) return false end
	if not self.selected_item or not self.selected_item.type then
		self:updateMobileActionBar()
		return false
	end
	local cap = self:getMobileSelectionCapabilities(self.selected_item)
	if not cap.can_unlock then
		self:updateMobileActionBar()
		return false
	end
	self:onUseTalent(self.selected_item, true)
	return true
end

function _M:mobileConfirm()
	if not self:isActorLiveForMutation() then
		self:cancel()
		game:unregisterDialog(self)
		self.actor_dup = {}
		self.golem_dup = nil
		return false
	end
	local ok = self:finish()
	if ok then
		game:unregisterDialog(self)
		self.actor_dup = {}
		self.golem_dup = nil
		if self.on_finish then self.on_finish() end
	end
	return ok
end

function _M:mobileCancel()
	return self:requestClose()
end

function _M:getMobileDetailToggleText()
	local detailed = config and config.settings and config.settings.tome and config.settings.tome.show_detailed_talents_desc
	if self._mobile_detail_compact then
		return detailed and mtr("Dtl:ON", "详:开") or mtr("Dtl:OFF", "详:关")
	end
	return detailed and mtr("Detail: ON", "详细:开") or mtr("Detail: OFF", "详细:关")
end

function _M:toggleDetailedTalentsDesc()
	config.settings.tome = config.settings.tome or {}
	config.settings.tome.show_detailed_talents_desc = not config.settings.tome.show_detailed_talents_desc
	if game and game.saveSettings then
		game:saveSettings("tome.show_detailed_talents_desc", ("tome.show_detailed_talents_desc = %s\n"):format(config.settings.tome.show_detailed_talents_desc and "true" or "false"))
	end
	if self.b_mobile_detail then
		self.b_mobile_detail.text = self:getMobileDetailToggleText()
		if self.b_mobile_detail.generate then self.b_mobile_detail:generate() end
	end
	if self.is_mobile then
		if self.selected_item and self.selected_item.talent then self:refreshMobileDetail() end
	else
		self:updateTooltip()
	end
end

function _M:updateTooltip()
	self.c_gtree:updateTooltip()
	self.c_ctree:updateTooltip()
	self.c_stat:updateTooltip()
	if self.focus_ui and self.focus_ui.ui and self.focus_ui.ui.updateTooltip then self.focus_ui.ui:updateTooltip() end
end
