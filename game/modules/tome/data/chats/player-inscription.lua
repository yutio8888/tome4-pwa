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

local iname = iname
local idata = idata
local obj = obj
local inven = inven
local item = item
local replace_same = replace_same
local answers = {}

local function resolveLiveItem(p, inv_id, target_obj, hint_idx)
	if not (p and inv_id and target_obj) then return nil end
	local inv
	if type(inv_id) == "table" then
		-- M14: verify raw inventory table actually belongs to this player
		local owned = false
		if p.getInven and p:getInven("INVEN") == inv_id then
			owned = true
		elseif type(p.inven) == "table" then
			for _, v in pairs(p.inven) do
				if v == inv_id then owned = true; break end
			end
		end
		if not owned then return nil end
		inv = inv_id
	else
		inv = p.getInven and p:getInven(inv_id)
	end
	if type(inv) ~= "table" then return nil end
	if hint_idx and inv[hint_idx] == target_obj then return hint_idx end
	for idx, o in ipairs(inv) do
		if o == target_obj then return idx end
	end
	return nil
end

for i = 1, player.max_inscriptions do
	local name = player.inscriptions[i]
	if (not replace_same or replace_same.."_"..i == name) then
		local t = player:getTalentFromId("T_"..name)
		answers[#answers+1] = {t.name, action=function(npc, player)
			local live_item = resolveLiveItem(player, inven, obj, item)
			if not live_item then return end
			local ok = player:setInscription(i, iname, idata, true, true, {obj=obj}, replace_same)
			if ok then
				player:removeObject(inven, live_item)
			end
		end, on_select=function(npc, player)
			game.tooltip_x, game.tooltip_y = 1, 1
			game:tooltipDisplayAtMap(game.w, game.h, ("#GOLD#%s#LAST#\n%s"):tformat(t.name,tostring(player:getTalentFullDescription(t))))
		end, }
	end
end

if not replace_same and player.inscriptions_slots_added < 2 and player.unused_talents_types > 0 then
	answers[#answers+1] = {_t"Buy a new slot with one #{bold}#talent category point#{normal}#.", action=function(npc, player)
		if replace_same or not (player.inscriptions_slots_added < 2 and player.unused_talents_types > 0) then return end
		local live_item = resolveLiveItem(player, inven, obj, item)
		if not live_item then return end
		local prev_pts = player.unused_talents_types
		local prev_max = player.max_inscriptions
		local prev_added = player.inscriptions_slots_added
		player.unused_talents_types = prev_pts - 1
		player.max_inscriptions = prev_max + 1
		player.inscriptions_slots_added = prev_added + 1
		local ok = player:setInscription(nil, iname, idata, true, true, {obj=obj})
		if ok then
			player:removeObject(inven, live_item)
		else
			player.unused_talents_types = prev_pts
			player.max_inscriptions = prev_max
			player.inscriptions_slots_added = prev_added
		end
	end, mobile_confirm_preview=function(npc, p)
		local cur_pts = (p and p.unused_talents_types) or 0
		local cur_max = (p and p.max_inscriptions) or 0
		local tpl_en = "#GOLD#Spend 1 Talent Category Point#LAST#\nInscription slots: %d -> %d\nCategory points: %d -> %d\n\nPermanently spends 1 category point to unlock a new inscription slot and apply this inscription."
		local tr = (_t and _t(tpl_en)) or tpl_en
		if tr == tpl_en and util and util.isZhHans and util.isZhHans() then
			tr = "#GOLD#消耗 1 点技能树点数购买新纹身栏位#LAST#\n当前栏位：%d -> %d\n剩余技能树点数：%d -> %d\n\n确认后将永久消耗 1 点技能树点数并立即铭刻当前纹身。"
		end
		return tr:format(cur_max, cur_max + 1, cur_pts, math.max(0, cur_pts - 1))
	end}
end

answers[#answers+1] = {_t"Cancel"}

newChat{ id="welcome",
	text = replace_same and _t[[You have too many of this type of inscription. You can only override an existing one. The old inscription will be lost.]]
	or _t[[You have reached your maximum number of inscriptions (infusions/runes).
If you have unassigned #{bold}#talent category points#{normal}# you can use one to create a new slot (up to 5).
You can replace an existing one or cancel.
The old inscription will be lost.]],
	answers = answers,
}

return "welcome"
