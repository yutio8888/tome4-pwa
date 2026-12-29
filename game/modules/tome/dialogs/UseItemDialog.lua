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
require "engine.ui.Dialog"
local List = require "engine.ui.List"
local Savefile = require "engine.Savefile"
local Map = require "engine.Map"
local GetQuantity = require "engine.dialogs.GetQuantity"
local PartySendItem = require "mod.dialogs.PartySendItem"

module(..., package.seeall, class.inherit(engine.ui.Dialog))

function _M:init(center_mouse, actor, object, item, inven, onuse, no_use, dst_actor)
	self.actor = actor
	self.dst_actor = dst_actor
	self.object = object
	self.inven = inven
	self.item = item
	self.onuse = onuse
	self.no_use_allowed = no_use

	self:generateList()
	local name = object:getName()
	local w = self.font_bold:size(name)
	engine.ui.Dialog.init(self, name, 1, 1)

	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local list
	if mobile then
		local safe = (util.getHudSafeArea and util.getHudSafeArea()) or util.getSafeArea()
		local dp_fn = (util and util.dp) or function(v) return v end
		local sw = (safe and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
		local sh = (safe and safe.h and safe.h > 0) and safe.h or (game and game.h) or 600
		local pad_x = math.min(math.max(20, math.floor(dp_fn(28))), math.floor(sw * 0.08))
		local pad_y = math.min(math.max(12, math.floor(dp_fn(16))), math.floor(sh * 0.06))
		local max_iw = math.max(120, math.floor(sw - pad_x * 2) - 10)
		local close_inset = (self.getMobileCloseTopInset and self:getMobileCloseTopInset()) or 0
		local iy = math.max(5 + 2 + (self.font_bold_h or 16), close_inset)
		local max_ih = math.max(90, math.floor(sh - pad_y * 2) - iy - 5)
		local btn_h = math.min(math.max(44, math.floor(dp_fn(44))), math.max(32, math.floor(max_ih * 0.30)))
		local close_btn = require("engine.ui.Button").new{text=_t"Close", height=btn_h, fct=function() game:unregisterDialog(self) end}
		local row_h = math.max((self.font_h or 16) + 8, math.floor(dp_fn((util.getMobileListDensityDp and util.getMobileListDensityDp()) or 36)))
		local list_w = math.min(math.max(w, self.max or 100, close_btn.w or 80) + 16, max_iw)
		local max_list_h = math.max(row_h, max_ih - (close_btn.h or btn_h) - 12)
		local nat_list_h = #self.list * row_h
		local list_h = math.min(nat_list_h, max_list_h)
		list = List.new{width=list_w, height=math.max(row_h, list_h), nb_items=#self.list, scrollbar=(nat_list_h > max_list_h) and true or nil, list=self.list, fct=function(item) self:use(item) end}
		self.c_list = list
		self.b_close = close_btn
		self:loadUI{
			{left=0, top=0, ui=list},
			{hcenter=0, bottom=3, ui=close_btn},
		}
		self:setFocus(list)
		self:setupUI(true, true)
	else
		list = List.new{width=math.max(w, self.max) + 10, nb_items=#self.list, list=self.list, fct=function(item) self:use(item) end}

		self:loadUI{
			{left=0, top=0, ui=list},
		}
		self:setupUI(true, true, function(w, h)
			if center_mouse then
				local mx, my = core.mouse.get()
				self.force_x = mx - w / 2
				self.force_y = my - (self.h - self.ih + list.fh / 3)
			end
		end)
	end

	self.key:addBinds{ EXIT = function() game:unregisterDialog(self) end, }
end

function _M:use(item)
	if not item then return end
	game:unregisterDialog(self)

	local act = item.action

	if act == "use" then
		if self.object:wornInven() and not self.object.wielded and not self.object.use_no_wear then
			self:simplePopup(_t"Impossible", _t"You must wear this object to use it!")
		else
			self.actor:playerUseItem(self.object, self.item, self.inven, self.onuse)
			self.onuse(self.inven, self.item, self.object, true)
		end
	elseif act == "identify" then
		self.object:identify(true)
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "drop" then
		local mobile = util and util.isMobileUI and util.isMobileUI()
		local function resolveLiveDrop(min_qty)
			local inv_tbl = (self.actor and self.actor.getInven) and (type(self.inven) == "table" and self.inven or self.actor:getInven(self.inven)) or nil
			if type(inv_tbl) ~= "table" or not self.object then return nil end
			local live_idx = nil
			if self.item and inv_tbl[self.item] == self.object then
				live_idx = self.item
			else
				for i = 1, #inv_tbl do
					if inv_tbl[i] == self.object then live_idx = i break end
				end
			end
			local cur_o = live_idx and inv_tbl[live_idx] or nil
			local cur_count = (cur_o and cur_o.getNumber) and cur_o:getNumber() or (cur_o and 1 or 0)
			if not cur_o or cur_o.plot or cur_o.__tagged or not min_qty or min_qty < 1 or cur_count < min_qty then
				return nil
			end
			return live_idx
		end
		if self.object:getNumber() > 1 then
			game:registerDialog(GetQuantity.new(_t"Drop how many?", ("1 to %d"):tformat(self.object:getNumber()), self.object:getNumber(), self.object:getNumber(), function(qty)
				if mobile then
					local live_idx = resolveLiveDrop(qty)
					if not live_idx then
						self.onuse(self.inven, self.item, self.object, false)
						return
					end
					self.actor:doDrop(self.inven, live_idx, function() self.onuse(self.inven, live_idx, self.object, false) end, qty)
					return
				end
				qty = util.bound(qty, 1, self.object:getNumber())
				self.actor:doDrop(self.inven, self.item, function() self.onuse(self.inven, self.item, self.object, false) end, qty)
			end, 1))
		else
			if mobile then
				local live_idx = resolveLiveDrop(1)
				if not live_idx then
					self.onuse(self.inven, self.item, self.object, false)
					return
				end
				self.actor:doDrop(self.inven, live_idx, function() self.onuse(self.inven, live_idx, self.object, false) end)
				return
			end
			self.actor:doDrop(self.inven, self.item, function() self.onuse(self.inven, self.item, self.object, false) end)
		end
	elseif act == "wear" then
		self.actor:doWear(self.inven, self.item, self.object, self.dst_actor)
		if self.object.wielded and not self.actor.player and game.party:hasMember(self.actor) then -- make sure usable equipment worn by party members begins cooling down
			mod.class.Player.cooldownWornObject(self.actor, self.object)
		end
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "takeoff" then
		self.actor:doTakeoff(self.inven, self.item, self.object, nil, self.dst_actor)
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "tinker-remove" then
		self.actor:doTakeoffTinker(self.inven[self.item], self.object)
		self.actor:sortInven()
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "tinker-detach" then
		self.actor:doTakeoffTinker(self.object, self.object.tinker)
		self.actor:sortInven()
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "tinker-add" then
		local list = {}
		for inven_idx, inven in pairs(self.actor.inven) do if inven.worn then
			for item_idx, o in ipairs(inven) do
				if self.actor.tinker_restrict_slots and (not self.actor.tinker_restrict_slots[inven.name] or self.actor.tinker_restrict_slots[inven.name] < item_idx) then
					-- nothing
				else
					if o:canAttachTinker(self.object, true) then list[#list+1] = {name=o:getName{do_color=true}, inven=inven, item=item_idx, o=o} end
				end
			end
		end end
		local doit = function(w)
			if not w then return end
			self.actor:doWearTinker(self.inven, self.item, self.object, w.inven, w.item, w.o, true)
			self.actor:sortInven()
			self.onuse(self.inven, self.item, self.object, false)
		end
		if #list == 1 then doit(list[1])
		elseif #list == 0 then
			self:simplePopup(_t"Attach to item", _t"You do not have any equipped items that it can be attached to.")
		else
			self:listPopup(_t"Attach to item", _t"Select which item to attach it to:", list, 300, 400, doit)
		end
	elseif act == "transfer" then
		game:registerDialog(PartySendItem.new(self.actor, self.object, self.inven, self.item, function()
			self.onuse(self.inven, self.item, self.object, false)
		end))		
	elseif act == "transmo" then
		local target_obj, target_inven = self.object, self.inven
		local was_in_chest = (target_obj and target_obj.__transmo) and true or false
		self:yesnoPopup(self.actor:transmoGetWord():capitalize(), ("Really %s %s"):tformat(self.actor:transmoGetWord(), self.object:getName{}), function(ret)
			if not ret then return end
			if util and util.isMobileUI and util.isMobileUI() then
				if self.dst_actor then
					self.onuse(target_inven, self.item, target_obj, false)
					return
				end
				local inven_tbl = (type(target_inven) == "table") and target_inven or (self.actor.getInven and self.actor:getInven(target_inven))
				local live_item = nil
				if type(inven_tbl) == "table" then
					for idx, obj in ipairs(inven_tbl) do
						if obj == target_obj then live_item = idx; break end
					end
				end
				local sei = package.loaded["mod.dialogs.ShowEquipInven"]
				if not sei then
					local ok_sei, mod_sei = pcall(require, "mod.dialogs.ShowEquipInven")
					if ok_sei then sei = mod_sei end
				end
				local ok = live_item ~= nil
					and sei and sei.canTransmoMobileObject
					and sei.canTransmoMobileObject(self.actor, target_obj, target_inven, was_in_chest)
				if not ok then
					self.onuse(target_inven, self.item, target_obj, false)
					return
				end
				self.actor:transmoInven(target_inven, live_item, target_obj)
				self.onuse(target_inven, live_item, target_obj, false)
				return
			end
			self.actor:transmoInven(self.inven, self.item, self.object)
			self.onuse(self.inven, self.item, self.object, false)
		end)
	elseif act == "toinven" then
		self.object.__transmo = false
		self.actor:checkEncumbrance()
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "untag" then
		self.object.__tagged = nil
		self.onuse(self.inven, self.item, self.object, false)
	elseif act == "tag" then
		local d = require("engine.dialogs.GetText").new(_t"Tag object (tagged objects can not be destroyed or dropped)", _t"Tag:", 2, 25, function(tag) if tag then
			self.object.__tagged = tag
			self.object.__transmo = false
			self.onuse(self.inven, self.item, self.object, false)
		end end)
		game:registerDialog(d)
	elseif act == "chat-link" then
		if profile and profile.chat and profile.chat.uc_ext then
			profile.chat.uc_ext:sendObjectLink(self.object)
		end
	elseif act == "debug-inspect" then
		local DebugConsole = require"engine.DebugConsole"
		local d = DebugConsole.new()
		game:registerDialog(d)
		DebugConsole.line = "=__uids["..self.object.uid.."]"
		DebugConsole.line_pos = #DebugConsole.line
		d.changed = true
	else
		self:triggerHook{"UseItemMenu:use", actor=self.actor, object=self.object, inven=self.inven, item=self.item, act=act, onuse=self.onuse}
	end
end

function _M:generateList()
	local list = {}

	local transmo_chest = self.actor:attr("has_transmo")

	if not self.object:isIdentified() and self.actor:attr("auto_id") and self.actor:attr("auto_id") >= 2 then list[#list+1] = {name=_t"Identify", action="identify"} end
	if not self.dst_actor and self.object.__transmo then list[#list+1] = {name=_t"Move to normal inventory", action="toinven"} end
	if not self.dst_actor and not self.object.__transmo and not self.no_use_allowed then if self.object:canUseObject() then list[#list+1] = {name=_t"Use", action="use"} end end
	if self.inven == self.actor.INVEN_INVEN and self.object:wornInven() and self.actor:getInven(self.object:wornInven()) then list[#list+1] = {name=_t"Wield/Wear", action="wear"} end
	if not self.object.__transmo then if self.inven ~= self.actor.INVEN_INVEN and self.object:wornInven() then list[#list+1] = {name=_t"Take off", action="takeoff"} end end
	if not self.object.__transmo then if self.inven ~= self.actor.INVEN_INVEN and self.object.is_tinker and self.object.tinkered then list[#list+1] = {name=_t"Detach from item", action="tinker-remove"} end end
	if not self.object.__transmo then if self.inven == self.actor.INVEN_INVEN and self.object.is_tinker and not self.object.tinkered then list[#list+1] = {name=_t"Attach to item", action="tinker-add"} end end
	if not self.object.__transmo and self.object.tinker then list[#list+1] = { name = _t'Detach tinker', action='tinker-detach' } end
	if not self.dst_actor and not self.object.__tagged and self.inven == self.actor.INVEN_INVEN then list[#list+1] = {name=_t"Drop", action="drop"} end
	if not self.dst_actor and self.inven == self.actor.INVEN_INVEN and not self.object.plot and not self.object.quest and game.party:countInventoryAble() >= 2 then list[#list+1] = {name=_t"Transfer to party", action="transfer"} end
	if not self.dst_actor and not self.object.__tagged and self.inven == self.actor.INVEN_INVEN and transmo_chest and self.actor:transmoFilter(self.object) then list[#list+1] = {name=("%s now"):tformat(self.actor:transmoGetWord():capitalize()), action="transmo"} end
	if profile.auth and profile.hash_valid then list[#list+1] = {name=_t"Link item in chat", action="chat-link"} end
	if config.settings.cheat then list[#list+1] = {name=_t"Lua inspect", action="debug-inspect", color=colors.simple(colors.LIGHT_BLUE)} end
	if not self.object.__tagged then list[#list+1] = {name=_t"Tag", action="tag"} end
	if self.object.__tagged then list[#list+1] = {name=_t"Untag", action="untag"} end

	self:triggerHook{"UseItemMenu:generate", actor=self.actor, object=self.object, inven=self.inven, item=self.item, menu=list}

	self.max = 0
	self.maxh = 0
	for i, v in ipairs(list) do
		local w, h = self.font:size(v.name)
		self.max = math.max(self.max, w)
		self.maxh = self.maxh + self.font_h
	end

	self.list = list
end
