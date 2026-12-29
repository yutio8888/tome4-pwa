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
local PartyList = require "mod.dialogs.PartyList"

module(..., package.seeall, class.inherit(engine.ui.Dialog))

function _M:init(source, o, inven, item, on_end)
	self.on_end = on_end
	self.source = source
	self.inven = inven
	self.item = item
	self.o = o
	self:generateList()
	PartyList.setup(self, _t"Give item to a party member", _t"Transfer to party")
end

function _M:on_register()
	game:onTickEnd(function() self.key:unicodeInput(true) end)
end

local function refused(d)
	d.done = false
	game.log("%s - %s", _t"Transfer to party", _t"Failure")
end

function _M:use(item)
	if not PartyList.valid(self, item) then return end
	local actor = item.actor
	if not actor or actor == self.source or actor == game.player or actor.dead or actor.no_inventory_access
		or not game.party.members[actor] or not actor:getInven(actor.INVEN_INVEN) then return refused(self) end
	local inven = self.source:getInven(self.inven)
	if not self.o or not inven or inven[self.item] ~= self.o then return refused(self) end
	if actor:attr("sleep") and not actor:attr("lucid_dreamer") then
		game.log("%s cannot receive items while asleep!", actor:getName():capitalize())
		return
	end
	if not actor:canAddToInven(actor.INVEN_INVEN) then
		game.log("%s%s", actor:getName(), _t" #YELLOW#[NO ROOM]#LAST#")
		return
	end
	if self.source:attr("sleep") and not self.source:attr("lucid_dreamer") then
		game.log("%s cannot transfer items while asleep!", self.source:getName():capitalize())
		return
	end
	self.done = true
	-- For a full stack ActorInventory checks capacity, then on_preaddobject
	-- is its last veto point before insertion. Defer removal until then so
	-- neither refusal needs a compensating pickup on the source actor.
	local o = self.o
	local original = rawget(o, "on_preaddobject")
	local removing = false
	local function beforeAdd(obj, recipient, pack)
		-- Restore even inherited hooks before running any object/actor code.
		rawset(obj, "on_preaddobject", original)
		if obj:check("on_preaddobject", recipient, pack) then return true end
		if inven[self.item] ~= obj or not recipient:canAddToInven(recipient.INVEN_INVEN) then return true end
		removing = true
		if not self.source:removeObject(self.inven, self.item, true) then return true end
		obj.__transmo = nil
	end
	rawset(o, "on_preaddobject", beforeAdd)
	local ok, added = pcall(actor.addObject, actor, actor.INVEN_INVEN, o, true)
	-- Capacity refusal or an error may occur before the hook is reached.
	if rawget(o, "on_preaddobject") == beforeAdd then rawset(o, "on_preaddobject", original) end
	if not ok then
		-- Once removal starts, callbacks may already have changed ownership.
		if not removing and self.source:getInven(self.inven) == inven and inven[self.item] == o then
			self.done = false
		end
		error(added, 0)
	end
	if not added then return refused(self) end
	game:unregisterDialog(self)
	self.source:sortInven(self.inven)
	game.log("You give %s to %s.", self.o:getName{do_color=true}, actor:getName())
	actor:sortInven(actor.INVEN_INVEN)
	if self.on_end then self.on_end() end
end

function _M:generateList()
	local list = {}

	for i, act in ipairs(game.party.m_list) do
		if not act.no_inventory_access and act ~= game.player and act ~= self.source and act:getInven(act.INVEN_INVEN) then
			local warn = act:attr("sleep") and not act:attr("lucid_dreamer") and _t" #YELLOW#[SLEEPING]#LAST#" or ""
			if not act:canAddToInven(act.INVEN_INVEN) then warn = warn .. _t" #YELLOW#[NO ROOM]#LAST#" end
			local name = util.isMobileUI() and warn ~= "" and (warn.." "..act.name) or (act.name..warn)
			list[#list+1] = {name=name, actor=act, warning=warn, blocked=warn ~= ""}
		end
	end

	local chars = {}
	for i, v in ipairs(list) do
		v.name = self:makeKeyChar(i)..") "..v.name
		chars[self:makeKeyChar(i)] = i
	end
	list.chars = chars

	self.list = list
end
