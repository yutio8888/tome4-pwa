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

require "engine.class"
local Shader = require "engine.Shader"
local Dialog = require "engine.ui.Dialog"
local Textzone = require "engine.ui.Textzone"
local Separator = require "engine.ui.Separator"
local List = require "engine.ui.List"
local Savefile = require "engine.Savefile"
local Map = require "engine.Map"

module(..., package.seeall, class.inherit(Dialog))

local function getMobileDeathDialogDims()
	local safe_w, safe_h = (game and game.w) or 800, (game and game.h) or 600
	if util and type(util.getHudSafeArea) == "function" then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			safe_w, safe_h = safe.w, safe.h
		end
	elseif util and type(util.getSafeArea) == "function" then
		local safe = util.getSafeArea()
		if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 and type(safe.h) == "number" and safe.h > 0 then
			safe_w, safe_h = safe.w, safe.h
		end
	end
	local dp_fn = (util and util.dp) or function(v) return v end
	local pad = math.max(4, math.floor(dp_fn(4)))
	local dw = math.min(500, math.max(160, math.floor(safe_w - pad * 2)))
	local dh = math.min(600, math.max(120, math.floor(safe_h - pad * 2)))
	return dw, dh, safe_w, safe_h
end

function _M:_buildMobileLayout(is_reflow)
	local dp_fn = (util and util.dp) or function(v) return v end
	if is_reflow then
		if self._mobile_desc_text then
			self.c_desc = Textzone.new{width=self.iw, auto_height=true, text=self._mobile_desc_text}
			self.c_desc:setTextShadow(1)
			self.c_desc:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.2)
		end
		if self._mobile_achv_text then
			self.c_achv = Textzone.new{width=self.iw, scrollbar=true, height=100, text=self._mobile_achv_text}
		end
	end

	local final_ih = math.max(80, self.ih or 160)
	local chrome_h = math.max(24, (self.h or (final_ih + 32)) - final_ih)
	local sep = Separator.new{ui="deathbox", dir="vertical", size=math.max(10, self.iw - 10)}
	local sep_gap = 4
	local sep_h = (sep.h or 10) + sep_gap * 2
	local min_dp = (util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36
	local est_row_h = math.max((self.font_h or 16) + 8, math.floor(dp_fn(min_dp)))
	local natural_list_h = math.max(est_row_h, #(self.list or {}) * est_row_h)

	-- Jointly allocate c_desc, optional c_achv, separator, and c_list strictly within final_ih
	local min_list_h = math.min(natural_list_h, math.max(est_row_h, math.floor(final_ih * 0.36)))
	local header_budget = math.max(24, final_ih - sep_h - min_list_h)
	if self.c_achv then
		local desc_cap = math.max(16, math.floor(header_budget * 0.56))
		if self.c_desc and (self.c_desc.h or 0) > desc_cap then
			self.c_desc = Textzone.new{width=self.iw, height=desc_cap, scrollbar=true, text=self.c_desc.text}
			self.c_desc:setTextShadow(1)
			self.c_desc:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.2)
		end
		local desc_used = self.c_desc and (self.c_desc.h or 0) or 0
		local achv_cap = math.max(16, header_budget - desc_used)
		if (self.c_achv.h or 0) > achv_cap then
			self.c_achv = Textzone.new{width=self.iw, height=achv_cap, scrollbar=true, text=self.c_achv.text}
		end
	elseif self.c_desc and (self.c_desc.h or 0) > header_budget then
		self.c_desc = Textzone.new{width=self.iw, height=header_budget, scrollbar=true, text=self.c_desc.text}
		self.c_desc:setTextShadow(1)
		self.c_desc:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.2)
	end

	local top_used = (self.c_desc and self.c_desc.h or 0) + (self.c_achv and self.c_achv.h or 0)
	local avail_list_h = math.max(16, final_ih - top_used - sep_h)
	local list_h = math.min(natural_list_h, avail_list_h)
	self.c_list = List.new{width=self.iw, height=list_h, scrollbar=true, list=self.list, fct=function(item) self:use(item) end, select=function(item) self.cur_item = item end}

	if self.c_achv then
		self:loadUI{
			{left=0, top=0, ui=self.c_desc},
			{left=0, top=self.c_desc.h, ui=self.c_achv},
			{left=5, top=top_used + sep_gap, ui=sep},
			{left=0, top=top_used + sep_h, ui=self.c_list},
		}
	else
		self:loadUI{
			{left=0, top=0, ui=self.c_desc},
			{left=5, top=top_used + sep_gap, ui=sep},
			{left=0, top=top_used + sep_h, ui=self.c_list},
		}
	end
	local used_ih = top_used + sep_h + (self.c_list.h or list_h)
	if used_ih < final_ih and self.resize then
		self:resize(self.w, used_ih + chrome_h, true, false)
	end
	self:setFocus(self.c_list)
	self:setupUI(false, false)
	self._last_layout_iw = self.iw
	self._last_layout_ih = self.ih
	self._last_layout_dp = math.floor(dp_fn(100))
end

function _M:_mobile_reflow()
	if not self.is_mobile or self.dont_show then return false end
	local dw, dh, sw, sh = getMobileDeathDialogDims()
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
		local prev_sel = self.c_list and self.c_list.sel or 1
		local prev_item = self.cur_item
		local prev_scroll = self.c_list and self.c_list.scrollbar and self.c_list.scrollbar.pos or nil
		self._last_safe_w, self._last_safe_h = sw, sh
		self:_buildMobileLayout(true)
		if self.c_list and self.list and #self.list > 0 then
			local idx = nil
			if prev_item then
				for i, it in ipairs(self.list) do
					if it == prev_item then idx = i break end
				end
			end
			idx = util.bound(idx or prev_sel or 1, 1, #self.list)
			self.c_list.sel = idx
			self.cur_item = self.list[idx]
			if prev_scroll and self.c_list.scrollbar then
				self.c_list.scrollbar.pos = util.bound(prev_scroll, 0, math.max(0, self.c_list.scrollbar.max or 0))
			end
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

function _M:init(actor)
	self.actor = actor
	self.ui = "deathbox"
	self.no_outside_close = true
	local is_mobile = (util and util.isMobileUI and util.isMobileUI()) and true or false
	self.is_mobile = is_mobile
	local dw, dh = 500, 600
	if is_mobile then
		local sw, sh
		dw, dh, sw, sh = getMobileDeathDialogDims()
		self._last_safe_w, self._last_safe_h = sw, sh
	end
	Dialog.init(self, _t"You have #LIGHT_RED#died#LAST#!", dw, dh)

	actor:saveUUID()

	self:generateList()
	if self.dont_show then return end
	if not config.settings.cheat then game:onTickEnd(function() game:saveGame() end) end

	self:setupDescription()
	if is_mobile then
		self._mobile_desc_text = self.c_desc and self.c_desc.text or nil
		self._mobile_achv_text = self.c_achv and self.c_achv.text or nil
	end

	self:setTitleShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.5)

	if is_mobile then
		self.graphical_options = {
			blood_life = {
				available   = self:getUITexture("ui/active_blood_life.png"),
				unavailable = self:getUITexture("ui/inactive_blood_life.png"),
			},
			consume = {
				available   = self:getUITexture("ui/active_consume.png"),
				unavailable = self:getUITexture("ui/inactive_consume.png"),
			},
			skeleton = {
				available   = self:getUITexture("ui/active_skeleton.png"),
				unavailable = self:getUITexture("ui/inactive_skeleton.png"),
			},
		}
		self:_buildMobileLayout(false)
	else
		self.c_list = List.new{width=self.iw, nb_items=#self.list, list=self.list, fct=function(item) self:use(item) end, select=function(item) self.cur_item = item end}

		self.graphical_options = {
			blood_life = {
				available   = self:getUITexture("ui/active_blood_life.png"),
				unavailable = self:getUITexture("ui/inactive_blood_life.png"),
			},
			consume = {
				available   = self:getUITexture("ui/active_consume.png"),
				unavailable = self:getUITexture("ui/inactive_consume.png"),
			},
			skeleton = {
				available   = self:getUITexture("ui/active_skeleton.png"),
				unavailable = self:getUITexture("ui/inactive_skeleton.png"),
			},
		}

		if self.c_achv then
			self:loadUI{
				{left=0, top=0, ui=self.c_desc},
				{left=0, top=self.c_desc.h, ui=self.c_achv},
				{left=5, top=self.c_desc.h+self.c_achv.h, padding_h=10, ui=Separator.new{ui="deathbox", dir="vertical", size=self.iw - 10}},
				{left=0, bottom=0, ui=self.c_list},
			}
		else
			self:loadUI{
				{left=0, top=0, ui=self.c_desc},
				{left=5, top=self.c_desc.h, padding_h=10, ui=Separator.new{ui="deathbox", dir="vertical", size=self.iw - 10}},
				{left=0, bottom=0, ui=self.c_list},
			}
		end
		self:setFocus(self.c_list)
		self:setupUI(false, true)
	end
end

function _M:setupDescription()
	self.c_desc = Textzone.new{width=self.iw, auto_height=true, text=_t[[Death in #{bold}#Tales of Maj'Eyal#{normal}# is usually permanent, but if you have a means of resurrection it will be proposed in the menu below.
You can dump your character data to a file to remember her/him forever, or you can exit and try once again to survive in the wilds!
]]}
	self.c_desc:setTextShadow(1)
	self.c_desc:setShadowShader(Shader.default.textoutline and Shader.default.textoutline.shad, 1.2)

	if #game.party.on_death_show_achieved > 0 then
		self.c_achv = Textzone.new{width=self.iw, scrollbar=true, height=100, text=("#LIGHT_GREEN#During your game you#WHITE#:\n* %s"):tformat(table.concat(game.party.on_death_show_achieved, "\n* "))}
	end
end

--- Clean the actor from debuffs/buffs
function _M:cleanActor(actor)
	local effs = {}

	-- Remove chronoworlds
	game:chronoCancel()

	-- Go through all spell effects
	for eff_id, p in pairs(actor.tmp) do
		local e = actor.tempeffect_def[eff_id]
		effs[#effs+1] = {"effect", eff_id}
	end

	-- Go through all sustained spells
	for tid, act in pairs(actor.sustain_talents) do
		if act then
			effs[#effs+1] = {"talent", tid}
		end
	end

	while #effs > 0 do
		local eff = rng.tableRemove(effs)

		if eff[1] == "effect" then
			actor:removeEffect(eff[2], false, true)
		else
			actor:forceUseTalent(eff[2], {ignore_energy=true, no_equilibrium_fail=true, no_paradox_fail=true, save_cleanup=true})
		end
	end
end

--- Restore resources
function _M:restoreResources(actor)
	if actor.resetToFull then
		actor:resetToFull()
		actor.energy.value = game.energy_to_act
	end
end

--- Basic resurrection
function _M:resurrectBasic(actor, reason)
	actor.dead = false
	actor.died = (actor.died or 0) + 1
	
	-- Find the position of the last dead
	local last = game.party:findLastDeath()

	local x, y = util.findFreeGrid(last.x, last.y, 20, true, {[Map.ACTOR]=true})
	if not x then x, y = last.x, last.y end
	
	-- invulnerable while moving so we don't get killed twice
	local old_invuln = actor.invulnerable
	actor.invulnerable = 1
	actor.x, actor.y = nil, nil
	actor:move(x, y, true)
	actor.invulnerable = old_invuln

	game.level:addEntity(actor)
	game:unregisterDialog(self)
	game.level.map:redisplay()
	actor.energy.value = game.energy_to_act

	-- apply cursed equipment
	if actor.hasTalent and actor.hasTalent(actor.T_DEFILING_TOUCH) then
		local t = actor:getTalentFromId(actor.T_DEFILING_TOUCH)
		t.updateCurses(actor, t, true)
	end

	actor.changed = true
	game.paused = true

	actor:checkTwoHandedPenalty()

	actor:fireTalentCheck("callbackOnResurrect", reason or "unknown")
end

--- Send the party to the Eidolon Plane
function _M:eidolonPlane()
--	self.actor:setEffect(self.actor.EFF_EIDOLON_PROTECT, 1, {})
	game:onTickEnd(function()
		if not self.actor:attr("infinite_lifes") then
			self.actor:attr("easy_mode_lifes", -1)
			local nb = self.actor:attr("easy_mode_lifes") and self.actor:attr("easy_mode_lifes") or 0
			local style
			if(nb > 0) then style = ("#LIGHT_RED#You have %d life(s) left."):tformat(nb)
			else style = ("#LIGHT_RED#You have no more lives left."):tformat() end
			game.log(style)
		end

		local is_exploration = game.permadeath == game.PERMADEATH_INFINITE
		self:cleanActor(self.actor)
		self:resurrectBasic(self.actor, "eidolon_plane")
		for e, _ in pairs(game.party.members) do if e ~= self.actor then
			self:cleanActor(e)
		end end
		for uid, e in pairs(game.level.entities) do
			if not is_exploration or game.party:hasMember(e) then
				self:restoreResources(e)
			end
		end

		game.party:goToEidolon(self.actor)

		game.log("#LIGHT_RED#From the brink of death you seem to be yanked to another plane.")
		game.player:updateMainShader()
		if not config.settings.cheat then game:onTickEnd(function() game:saveGame() end) end

		self.actor:checkTwoHandedPenalty()
	end)
	return true
end

function _M:_performExit(item)
	if item.subaction == "none" then
		util.showMainMenu()
	elseif item.subaction == "restart" then
		local addons = {}
		for add, _ in pairs(game.__mod_info.addons) do addons[#addons+1] = "'"..add.."'" end
		util.showMainMenu(false, engine.version[4], engine.version[1].."."..engine.version[2].."."..engine.version[3], game.__mod_info.short_name, game.save_name, true, ("auto_quickbirth=%q set_addons={%s}"):format(game:getPlayer(true).name, table.concat(addons, ", ")))
	elseif item.subaction == "restart-new" then
		util.showMainMenu(false, engine.version[4], engine.version[1].."."..engine.version[2].."."..engine.version[3], game.__mod_info.short_name, game.save_name, true)
	end
end

function _M:use(item)
	if not item then return end
	local act = item.action

	if type(act) == "function" then
		act()
	elseif act == "exit" then
		if util and util.isMobileUI and util.isMobileUI() then
			local msg
			if item.subaction == "restart" then
				msg = _t"Restart the same character? Your current dead character will be abandoned."
			elseif item.subaction == "restart-new" then
				msg = _t"Restart with a new character? Your current dead character will be abandoned."
			else
				msg = _t"Exit to main menu? Your current dead character will be abandoned."
			end
			local sw = (game and game.w) or 400
			if util and type(util.getHudSafeArea) == "function" then
				local safe = util.getHudSafeArea()
				if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 then sw = safe.w end
			elseif util and type(util.getSafeArea) == "function" then
				local safe = util.getSafeArea()
				if type(safe) == "table" and type(safe.w) == "number" and safe.w > 0 then sw = safe.w end
			end
			local popup_w = math.max(160, math.min(400, math.floor(sw - 48)))
			Dialog:yesnoLongPopup(_t"Confirm", msg, popup_w, function(ret)
				if ret then self:_performExit(item) end
			end)
		else
			self:_performExit(item)
		end
	elseif act == "dump" then
		game:registerDialog(require("mod.dialogs.CharacterSheet").new(self.actor))
	elseif act == "log" then
		game:registerDialog(require("mod.dialogs.ShowChatLog").new(_t"Message Log", 0.6, game.uiset.logdisplay, profile.chat))
	elseif act == "cheat" then
		game.logPlayer(self.actor, "#LIGHT_BLUE#You resurrect! CHEATER!")

		self:cleanActor(self.actor)
		self:resurrectBasic(self.actor, "cheat")
		self:restoreResources(self.actor)
		self.actor:check("on_resurrect", "cheat")
		self.actor:triggerHook{"Actor:resurrect", reason="cheat"}
	elseif act == "blood_life" then
		self.actor.blood_life = false
		game.logPlayer(self.actor, "#LIGHT_RED#The Blood of Life rushes through your dead body. You come back to life!")

		self:cleanActor(self.actor)
		self:resurrectBasic(self.actor, "blood_life")
		self:restoreResources(self.actor)
		world:gainAchievement("UNSTOPPABLE", actor)
		self.actor:check("on_resurrect", "blood_life")
		self.actor:triggerHook{"Actor:resurrect", reason="blood_life"}
		game:saveGame()
	elseif act == "threads" then
		game:chronoRestore("see_threads_base", true)
		game:onTickEnd(function()
			game:chronoCancel()
			game.player:removeEffect(game.player.EFF_SEE_THREADS)end
		)
		game:saveGame()
	elseif act == "easy_mode" then
		self:eidolonPlane()
	elseif act == "skeleton" then
		self.actor:attr("re-assembled", 1)
		game.logPlayer(self.actor, "#YELLOW#Your bones magically knit back together. You are once more able to dish out pain to your foes!")

		self:cleanActor(self.actor)
		self:resurrectBasic(self.actor, "skeleton")
		self:restoreResources(self.actor)
		world:gainAchievement("UNSTOPPABLE", actor)
		self.actor:check("on_resurrect", "skeleton")
		self.actor:triggerHook{"Actor:resurrect", reason="skeleton"}
		game:saveGame()
	elseif act:find("^consume") then
		local inven, item, o = item.inven, item.item, item.object
		self.actor:removeObject(inven, item)
		game.logPlayer(self.actor, "#YELLOW#Your %s is consumed and disappears! You come back to life!", o:getName{do_colour=true})

		self:cleanActor(self.actor)
		self:resurrectBasic(self.actor, "consume", o)
		self:restoreResources(self.actor)
		world:gainAchievement("UNSTOPPABLE", actor)
		self.actor:check("on_resurrect", "consume", o)
		o:check("on_resurrect", self.actor)
		self.actor:triggerHook{"Actor:resurrect", reason="consume", object=o}
		game:saveGame()
	end
end

function _M:generateList()
	local list = {}
	self.possible_items = {}
	local allow_res = true

	-- Pause the game
	game:onTickEnd(function()
		game.paused = true
		game.player.energy.value = game.energy_to_act
	end)

	if game.zone.is_eidolon_plane then
		game.logPlayer(self, "You managed to die on the eidolon plane! DIE!")
		game:onTickEnd(function() world:gainAchievement("EIDOLON_DEATH", self.actor) end)
		allow_res = false
	end

	if game.state.death_is_final then
		allow_res = false
	end

	local hd = {"DeathDialog:isDeathFinal"}
	if self:triggerHook(hd) then
		allow_res = false
	end

	if config.settings.cheat then list[#list+1] = {name=_t"Resurrect by cheating", action="cheat"} end
	if not self.actor.no_resurrect and allow_res then
		if self.actor:hasEffect(self.actor.EFF_SEE_THREADS) and game._chronoworlds then
			self:use{action="threads"}
			self.dont_show =true
			return
		end
		
		if self.actor:fireTalentCheck("callbackOnDeathbox", self, list) then return end

		if self.actor:attr("blood_life") and not self.actor:attr("undead") then list[#list+1] = {name=_t"Resurrect with the Blood of Life", action="blood_life"} end
		if self.actor:getTalentLevel(self.actor.T_SKELETON_REASSEMBLE) >= 5 and not self.actor:attr("re-assembled") then list[#list+1] = {name=_t"Re-assemble your bones and resurrect (Skeleton ability)", action="skeleton"} end

		local consumenb = 1
		self.actor:inventoryApplyAll(function(inven, item, o)
			if o.one_shot_life_saving and (not o.slot or inven.worn) then
				list[#list+1] = {name=("Resurrect by consuming %s"):tformat(o:getName{do_colour=true}), action="consume"..consumenb, inven=inven, item=item, object=o, is_consume=true}
				consumenb = consumenb + 1
				self.possible_items.consume = true
			end
		end)

		local can_auto_select = true
		for i, d in ipairs(list) do if d.force_choice then can_auto_select = false break end end

		if self.actor:attr("easy_mode_lifes") then
			list[#list+1] = {name=("Resurrect with Adventurer Mode (%d life(s) left)"):tformat(self.actor.easy_mode_lifes), action="easy_mode"}
			if can_auto_select then
				self:use{action="easy_mode"}
				self.dont_show = true
				return
			end
		end
		if self.actor:attr("infinite_lifes") then
			list[#list+1] = {name=_t"Resurrect with Exploration Mode", action="easy_mode"}
			if can_auto_select then
				self:use{action="easy_mode"}
				self.dont_show = true
				return
			end
		end
	end

	list[#list+1] = {name=(not profile.auth and _t"Message Log" or _t"Message/Chat log (allows to talk)"), action="log"}
	list[#list+1] = {name=_t"Character dump", action="dump"}
	list[#list+1] = {name=_t"Restart the same character", action="exit", subaction="restart"}
	list[#list+1] = {name=_t"Restart with a new character", action="exit", subaction="restart-new"}
	list[#list+1] = {name=_t"Exit to main menu", action="exit", subaction="none"}

	self.list = list
	for _, item in ipairs(list) do self.possible_items[item.action] = true end
end

function _M:innerDisplayBack(x, y, nb_keyframes, tx, ty)
	x = x + self.frame.ox1
	y = y + self.frame.oy1

	if self.possible_items.blood_life then
		local d = self.graphical_options.blood_life[self.cur_item and self.cur_item.action == "blood_life" and "available" or "unavailable"]
		d.t:toScreenFull(x + self.frame.w - d.w, y, d.w, d.h, d.tw, d.th, 1, 1, 1, 1)
	end
	if self.possible_items.consume then
		local d = self.graphical_options.consume[self.cur_item and self.cur_item.is_consume and "available" or "unavailable"]
		d.t:toScreenFull(x, y, d.w, d.h, d.tw, d.th, 1, 1, 1, 1)
	end
	if self.possible_items.skeleton then
		local d = self.graphical_options.skeleton[self.cur_item and (self.cur_item.action == "skeleton" or self.cur_item.action == "lichform") and "available" or "unavailable"]
		d.t:toScreenFull(x, y + self.frame.h - d.h, d.w, d.h, d.tw, d.th, 1, 1, 1, 1)
	end
end
