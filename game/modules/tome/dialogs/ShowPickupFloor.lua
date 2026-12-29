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
local Base = require "engine.dialogs.ShowPickupFloor"
local ok_mc, MobileCompare = pcall(require, "mod.class.uiset.MobileCompare")
if not ok_mc then MobileCompare = require "class.uiset.MobileCompare" end

module(..., package.seeall, class.inherit(Base))

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

function _M:init(...)
	Base.init(self, ...)

	self.key.any_key = function(sym)
		-- Control resets the tooltip
		if (sym == self.key._LCTRL or sym == self.key._RCTRL) and self.cur_item then self.cur_item.desc = nil self:select(self.cur_item) end
	end

	for i, item in ipairs(self.list) do item.desc = nil end

	self:select(self.list[1])
end

function _M:buildMobileFloorEntry(o, idx, i, char, enc)
	local known = MobileCompare.isObjectIdentifiedSafe(o)
	local compare_actor = self.actor or (type(game) == "table" and game.player)
	local name
	if not known then
		name = MobileCompare.getSafeObjectDisplayName(o, { do_color = false, no_add_name = true })
		if type(o.getNumber) == "function" then
			local ok_q, qty = pcall(o.getNumber, o)
			if ok_q and type(qty) == "number" and qty > 1 then
				name = ("%s x%d"):format(name, qty)
			end
		end
	elseif MobileCompare.isInscriptionScroll(o) then
		local base = MobileCompare.getSafeObjectDisplayName(o, { do_color = false, no_image = true, no_add_name = true, no_count = true })
		local short = MobileCompare.buildInscriptionShortInfo(compare_actor, o)
		if type(short) == "string" and short ~= "" then
			name = base .. (" (%s)"):format(MobileCompare.sanitizePlainText(short))
		else
			name = base
		end
	else
		name = MobileCompare.getSafeObjectDisplayName(o, { do_color = false, no_image = true })
	end
	local color = { 255, 255, 255 }
	if known and type(o.getDisplayColor) == "function" then
		local ok_c, c = pcall(o.getDisplayColor, o)
		if ok_c and type(c) == "table" then color = c end
	end
	local cat = MobileCompare.sanitizePlainText(known and ((_t and _t(o.subtype, "entity subtype")) or o.subtype or "") or mtr("Unknown", "未知"))
	return {
		char = char,
		name = name,
		sortname = MobileCompare.sanitizePlainText(name),
		color = color,
		object = o,
		item = idx,
		cat = cat,
		encumberance = enc,
		desc = nil,
	}
end

function _M:select(item)
	if self.is_mobile then
		if self._suppress_mobile_select then return end
		if self.c_desc and self.c_desc.erase then self.c_desc:erase() end
		if item and item.object then
			self.cur_item = item
			self.selected_obj = item.object
			local o = item.object
			local compare_actor = self.actor or (type(game) == "table" and game.player)
			local identified = MobileCompare.isObjectIdentifiedSafe(o)
			local desc
			if not identified then
				desc = MobileCompare.buildUnidentifiedDesc(o, compare_actor)
			elseif MobileCompare.isInscriptionScroll(o) then
				desc = MobileCompare.buildStaticInscriptionDetail(compare_actor, o, true)
			else
				local compare_with = MobileCompare.getCompareTargets(compare_actor, o, false)
				desc = o:getDesc({ do_color = true, force_compare = true }, compare_with, true, compare_actor)
				if desc then
					local summary = MobileCompare.buildCompareSummary(compare_actor, o, false)
					if summary then
						desc = MobileCompare.prependCompareSummary(desc, summary)
					end
				end
			end
			if desc then
				local metadata = MobileCompare.mobileItemMetadata(o, identified)
				desc = MobileCompare.prependCompareSummary(desc, metadata)
				item.desc = desc
				self.c_desc:switchItem(desc, desc, true)
			end
		else
			self.cur_item = nil
			self.selected_obj = nil
		end
		if self.updateMobileActionBar then
			self:updateMobileActionBar()
		end
		return
	end
	if item then
		self.cur_item = item
		local want_compare = core.key.modState("ctrl")
		if not item.desc or item.ctrl_state ~= want_compare then
			item.ctrl_state = want_compare
			item.desc = item.object:getDesc({do_color=true}, self.actor:getInven(item.object:wornInven()))
			self.c_desc:createItem(item, item.desc)
		end
		self.c_desc:switchItem(item, item.desc)
	end
end

function _M:updateTitle(title)
	Base.updateTitle(self, title)

	local green = colors.LIGHT_GREEN
	local red = colors.LIGHT_RED

	local enc, max = self.actor:getEncumbrance(), self.actor:getMaxEncumbrance()
	local v = math.min(enc, max) / max
	self.title_fill = self.iw * v
	self.title_fill_color = {
		r = util.lerp(green.r, red.r, v),
		g = util.lerp(green.g, red.g, v),
		b = util.lerp(green.b, red.b, v),
	}
end

function _M:drawFrame(x, y, r, g, b, a)
	Base.drawFrame(self, x, y, r, g, b, a)
	if r == 0 then return end -- Drawing the shadow
	if self.ui ~= "metal" then return end
	if not self.title_fill then return end

	core.display.drawQuad(x + self.frame.title_x, y + self.frame.title_y, self.title_fill, self.frame.title_h, self.title_fill_color.r, self.title_fill_color.g, self.title_fill_color.b, 60)
end
