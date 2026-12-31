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

--- Shared mobile compare and inscription presentation helper for ShowEquipInven and ShowStore.
-- Strict invariants:
--   - Fail-closed identification: missing/throwing/false/nil isIdentified() -> false.
--   - Zero spoiler leakage: never calls getName()/getShortName()/getDesc() or reads raw o.name
--     or reveals inscription_data for unidentified objects; never passes force_compare=true for
--     unidentified items.
--   - Authentic vanilla inscription descriptions: uses vanilla t.short_info / t.info on identified
--     inscription scrolls while ALWAYS saving and restoring actor.__inscription_data_fake inside
--     pcall, sanitizing all '#' tags, and falling back cleanly when actor:getTalentFromId or
--     talent callbacks are unavailable.
--   - Same-kind inscription comparison: compares actor-scaled effective values of o.inscription_data
--     only against matching same-kind engraved slots.
-- @module mod.class.uiset.MobileCompare
local _M = {}

local function mtr(en, zh)
	local s = (_t and _t(en)) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

-- _t"Weight" in zh_hans.lua translates to AI talent priority weight, not item encumbrance weight.
local function weightLabel()
	if util and util.isZhHans and util.isZhHans() then
		return "重量"
	end
	return "Weight"
end

-- The Simplified Chinese translation of "self" is an unrelated entity keyword.
local function selfLabel()
	if util and util.isZhHans and util.isZhHans() then
		return "当前"
	end
	return mtr("self", nil)
end

-- Standard color names defined by engine/colors.lua plus LAST.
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
	if not body:match("^[A-Z_][A-Z_][A-Z_]+$") then
		return false
	end
	if STANDARD_COLORS[body] then
		return true
	end
	if type(colors) == "table" and type(colors[body]) == "table" then
		return true
	end
	return false
end

local function isValidTagBody(body)
	if body == "{bold}" or body == "{italic}" or body == "{underline}" or body == "{normal}" then
		return true
	end
	if isKnownColorName(body) then
		return true
	end
	if body:match("^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]$") then
		return true
	end
	if body:match("^UID:%d+:%d$") then
		return true
	end
	local bg = body:match("^&linebg:(.+)$")
	if bg and (bg:match("^%d+$") or isKnownColorName(bg)) then
		return true
	end
	return false
end

-- Strip stray literal '#' characters that would invert color-tag parity in toTString() / font:draw().
-- When keep_valid_tags is true, only genuine T-Engine #TAG# sequences are preserved intact and
-- unrecognized '#' advances by 1 char so an adjacent genuine tag (e.g. '#ABC#GOLD#') is still recognized.
-- When keep_valid_tags is false, all genuine tags are stripped and all remaining '#' are removed.
local function sanitizeHash(s, keep_valid_tags)
	if type(s) == "table" and type(s.toString) == "function" then
		s = s:toString()
	elseif type(s) ~= "string" then
		s = tostring(s or "")
	end
	if not s:find("#", 1, true) then return s end
	local out = {}
	local i, len = 1, #s
	while i <= len do
		local pos = s:find("#", i, true)
		if not pos then
			out[#out + 1] = s:sub(i)
			break
		end
		if pos > i then
			out[#out + 1] = s:sub(i, pos - 1)
		end
		local close = s:find("#", pos + 1, true)
		if close and isValidTagBody(s:sub(pos + 1, close - 1)) then
			if keep_valid_tags then
				out[#out + 1] = s:sub(pos, close)
			end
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
	return table.concat(out)
end

local function sanitizePlainText(s)
	return sanitizeHash(s, false)
end

_M.sanitizePlainText = sanitizePlainText
_M.sanitizeMarkup = function(s) return sanitizeHash(s, true) end

local function safeTableGetOk(tbl, key)
	if type(tbl) ~= "table" then return nil, false end
	local ok, v = pcall(function() return tbl[key] end)
	if not ok then return nil, false end
	return v, true
end

local function safeTableGet(tbl, key)
	local v = safeTableGetOk(tbl, key)
	return v
end

local function safeActorAttr(actor, key)
	local v, ok = safeTableGetOk(actor, key)
	if not ok or not v or v == 0 then return nil end
	return v
end

--- Fail-closed identification check (read-only for stock ObjectIdentify:isIdentified).
-- Missing method, throwing method, false, or nil all return false.
-- When o uses stock engine.interface.ObjectIdentify.isIdentified, mirrors its logic
-- without writing o.identified back onto o.
function _M.isObjectIdentifiedSafe(o)
	if type(o) ~= "table" then return false end
	local is_id_fn, ok_fn = safeTableGetOk(o, "isIdentified")
	if not ok_fn or type(is_id_fn) ~= "function" then
		return false
	end
	local oi_mod = type(package) == "table" and type(package.loaded) == "table" and package.loaded["engine.interface.ObjectIdentify"] or nil
	local stock_fn = (type(oi_mod) == "table") and oi_mod.isIdentified or nil
	if stock_fn and is_id_fn == stock_fn then
		local auto_id = safeTableGet(o, "auto_id")
		if auto_id ~= nil and auto_id ~= false then
			return auto_id == true
		end
		if type(game) == "table" then
			local okt = safeTableGet(game, "object_known_types")
			if type(okt) == "table" then
				local ot = safeTableGet(o, "type")
				local os = safeTableGet(o, "subtype")
				local on = safeTableGet(o, "name")
				local t1 = (ot ~= nil) and safeTableGet(okt, ot) or nil
				local t2 = (type(t1) == "table" and os ~= nil) and safeTableGet(t1, os) or nil
				if type(t2) == "table" and on ~= nil then
					local known = safeTableGet(t2, on)
					if known ~= nil and known ~= false then
						return known == true
					end
				end
			end
		end
		return safeTableGet(o, "identified") == true
	end
	local ok, res = pcall(is_id_fn, o)
	return (ok and res == true) and true or false
end

local function hasUnsafeInscriptionToken(s)
	return type(s) == "string" and s:gsub("~", ""):gsub("&", "a"):find("#INSCRIPTION#", 1, true) ~= nil
end

local MAX_GETNAME_TINKER_DEPTH = 4

-- Check whether calling o:getName(opts) could expand #INSCRIPTION# through
-- Object:descAttribute and mutate game.player.__inscription_data_fake.
-- Mirrors Object.lua:569-599: validates the fully assembled effective name
-- (been_reshaped + name + been_imbued + optional shimmer_suffix), add_name,
-- unidentified names (e.g. unidentified tinkers), and recursive tinkers with
-- fail-closed depth and cycle guards.
local function isSafeForGetName(o, opts, depth, seen)
	depth = depth or 0
	if type(o) ~= "table" or depth > MAX_GETNAME_TINKER_DEPTH then
		return false, nil
	end
	seen = seen or {}
	if seen[o] then return false, nil end
	seen[o] = true

	local no_add_name = (opts == true) or (type(opts) == "table" and opts.no_add_name == true)
	local use_shimmer = (type(opts) == "table" and opts.use_shimmer_suffix == true)
	local force_id = (type(opts) == "table" and opts.force_id == true)

	local ok_n, raw_name = pcall(function() return rawget(o, "name") or o.name end)
	if not ok_n then return false, nil end
	if hasUnsafeInscriptionToken(raw_name) then return false, raw_name end

	local ok_tr, tr_name = pcall(function()
		if type(raw_name) == "string" and _t then
			return _t(raw_name, "entity name") or _t("object")
		end
		return _t and _t("object") or "object"
	end)
	if not ok_tr then return false, raw_name end
	if hasUnsafeInscriptionToken(tr_name) then return false, tr_name end

	local pre, post, shim = "", "", ""
	if not no_add_name then
		local reshaped, ok_r = safeTableGetOk(o, "been_reshaped")
		if not ok_r or hasUnsafeInscriptionToken(reshaped) then
			return false, tr_name or raw_name
		end
		if type(reshaped) == "string" then pre = reshaped end

		local imbued, ok_i = safeTableGetOk(o, "been_imbued")
		if not ok_i or hasUnsafeInscriptionToken(imbued) then
			return false, tr_name or raw_name
		end
		if type(imbued) == "string" then post = imbued end
	end
	if use_shimmer then
		local shimmer, ok_s = safeTableGetOk(o, "shimmer_suffix")
		if not ok_s or hasUnsafeInscriptionToken(shimmer) then
			return false, tr_name or raw_name
		end
		if type(shimmer) == "string" then shim = " " .. shimmer end
	end

	-- Validate fully assembled effective names before :gsub("~",""):gsub("&","a"):gsub("#([^#]+)#",...)
	local eff_raw = pre .. (type(raw_name) == "string" and raw_name or "") .. post .. shim
	local eff_tr = pre .. (type(tr_name) == "string" and tr_name or "") .. post .. shim
	if hasUnsafeInscriptionToken(eff_raw) then return false, eff_raw end
	if hasUnsafeInscriptionToken(eff_tr) then return false, eff_tr end

	-- Unidentified objects (including unidentified attached tinkers) replace `name`
	-- with getUnidentifiedName() before attribute expansion in Object:getName().
	if not force_id and not _M.isObjectIdentifiedSafe(o) then
		local unid_field, ok_uf = safeTableGetOk(o, "unided_name")
		if not ok_uf or hasUnsafeInscriptionToken(unid_field) then
			return false, tr_name or raw_name
		end
		local get_unid, ok_gu = safeTableGetOk(o, "getUnidentifiedName")
		if not ok_gu then
			return false, tr_name or raw_name
		end
		if type(get_unid) == "function" then
			local ok_u, unid_res = pcall(get_unid, o)
			if not ok_u or hasUnsafeInscriptionToken(unid_res) then
				return false, tr_name or raw_name
			end
		end
	end

	if not no_add_name then
		local add_name, ok_a = safeTableGetOk(o, "add_name")
		if not ok_a or hasUnsafeInscriptionToken(add_name) then
			return false, tr_name or raw_name
		end
		local tk, ok_tk = safeTableGetOk(o, "tinker")
		if not ok_tk then return false, tr_name or raw_name end
		if tk ~= nil and tk ~= false then
			if type(tk) ~= "table" or not isSafeForGetName(tk, opts, depth + 1, seen) then
				return false, tr_name or raw_name
			end
		end
	end
	return true, tr_name or raw_name
end

local function fallbackSafeBaseName(o, candidate)
	local s = candidate
	if type(s) ~= "string" or s == "" then
		local ok_n, raw_name = pcall(function() return rawget(o, "name") or o.name end)
		if ok_n and type(raw_name) == "string" and raw_name ~= "" then
			s = raw_name
		end
	end
	if type(s) ~= "string" or s == "" then
		return mtr("Item", "物品")
	end
	s = s:gsub("~", ""):gsub("&", "a"):gsub("#INSCRIPTION#", "")
	s = sanitizePlainText(s):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then return mtr("Item", "物品") end
	return s
end

--- Safe display name for an object (never leaks raw name/getName/getShortName on unidentified items).
function _M.getSafeObjectDisplayName(o, opts)
	if type(o) ~= "table" then
		return mtr("Unidentified item", "未鉴定物品")
	end
	if _M.isObjectIdentifiedSafe(o) then
		local keep_color = (type(opts) == "table" and opts.do_color == true)
		local p = {}
		if type(opts) == "table" then
			for k, v in pairs(opts) do p[k] = v end
		end
		p.force_id = nil
		local safe_gn, cand = isSafeForGetName(o, p)
		if safe_gn and type(o.getName) == "function" then
			local ok, raw = pcall(o.getName, o, p)
			if ok and raw ~= nil then
				local s = (type(raw) == "table" and type(raw.toString) == "function") and raw:toString() or tostring(raw)
				if type(s) == "string" and s ~= "" then
					s = sanitizeHash(s, keep_color)
					if s ~= "" then return s end
				end
			end
		elseif not safe_gn then
			return fallbackSafeBaseName(o, cand)
		end
		if type(o.name) == "string" and o.name ~= "" then
			local s = sanitizeHash(o.name, keep_color)
			if s ~= "" then return s end
		end
		return mtr("Item", "物品")
	end

	-- Unidentified: fail closed; ONLY accept non-empty string from getUnidentifiedName().
	if type(o.getUnidentifiedName) == "function" then
		local ok, raw = pcall(o.getUnidentifiedName, o)
		if ok and type(raw) == "string" and raw ~= "" then
			local clean = sanitizePlainText(raw:gsub("~", ""):gsub("&", "a"))
			if clean ~= "" then return clean end
		end
	end
	return mtr("Unidentified item", "未鉴定物品")
end

--- Resolve localized slot display name from actor.inven_def.
function _M.getSlotDisplayName(actor, slot_key)
	if not slot_key then return nil end
	if type(actor) == "table" and type(actor.inven_def) == "table" then
		for i = 1, #actor.inven_def do
			local def = actor.inven_def[i]
			if def and (def.short_name == slot_key or i == slot_key or def.name == slot_key) then
				if type(def.name) == "string" and def.name ~= "" then
					return sanitizePlainText((_t and _t(def.name)) or def.name)
				end
				return sanitizePlainText(tostring(def.short_name or slot_key))
			end
		end
	end
	return sanitizePlainText(tostring(slot_key))
end

local function getSafeTag(o)
	local tag = safeTableGet(o, "__tagged")
	if type(tag) ~= "string" or tag == "" then return nil end
	local clean = sanitizePlainText(tag):gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if clean == "" then return nil end
	return clean
end

local function getSafeStackCount(o)
	if type(o) ~= "table" then return 1 end
	local get_num = safeTableGet(o, "getNumber")
	if type(get_num) == "function" then
		local ok, n = pcall(get_num, o)
		if ok and type(n) == "number" and n >= 1 and n < math.huge and math.floor(n) == n then
			return n
		end
	end
	local stacked = safeTableGet(o, "stacked")
	if type(stacked) == "table" then
		return 1 + #stacked
	end
	return 1
end

local function collectWearableComparePlan(actor, o, worn, opts)
	if type(actor) ~= "table" or type(o) ~= "table" then return nil end
	local get_inven = safeTableGet(actor, "getInven")
	local worn_inven = safeTableGet(o, "wornInven")
	if type(get_inven) ~= "function" or type(worn_inven) ~= "function" then return nil end
	if not _M.isObjectIdentifiedSafe(o) then return nil end

	local ok_sl, slot = pcall(worn_inven, o)
	if not ok_sl or not slot then return nil end
	local ok_inv, inv_tbl = pcall(get_inven, actor, slot)
	if not ok_inv or type(inv_tbl) ~= "table" then return nil end

	local max_slots = math.max(tonumber(safeTableGet(inv_tbl, "max")) or 0, #inv_tbl)
	if max_slots < 1 then max_slots = 1 end

	local targets = {}
	local entries = {}
	for i = 1, max_slots do
		local eq = inv_tbl[i]
		if not eq then
			entries[#entries + 1] = { kind = "empty", phys_slot = i }
		elseif worn and eq == o then
			entries[#entries + 1] = { kind = "self", phys_slot = i, object = eq }
		elseif not _M.isObjectIdentifiedSafe(eq) then
			entries[#entries + 1] = { kind = "unid", phys_slot = i, object = eq }
		else
			targets[#targets + 1] = eq
			entries[#entries + 1] = { kind = "target", phys_slot = i, target_idx = #targets, object = eq }
		end
	end
	local slot_name = sanitizePlainText((opts and opts.slot_name) or _M.getSlotDisplayName(actor, slot) or tostring(slot))
	return {
		slot = slot,
		slot_name = slot_name,
		max_slots = max_slots,
		targets = targets,
		entries = entries,
	}
end

--- Resolve identified equipped comparison targets for a wearable item.
-- Returns filtered array of identified worn objects (excluding o when worn==true), or nil.
function _M.getCompareTargets(actor, o, worn)
	local plan = collectWearableComparePlan(actor, o, worn)
	if plan and #plan.targets > 0 then
		return plan.targets
	end
	return nil
end

--- Return whether o is an identified inscription scroll with static inscription_data.
function _M.isInscriptionScroll(o)
	if not _M.isObjectIdentifiedSafe(o) then return false end
	if type(o.inscription_talent) ~= "string" or o.inscription_talent == "" then return false end
	if type(o.inscription_data) ~= "table" then return false end
	return true
end

-- Curated static numeric fields on ToME4 inscription_data tables:
-- dir = -1 (lower is better), 1 (higher is better), 0 (ambiguous -> neutral color).
local INSCR_STAT_FIELDS = {
	{ key = "cooldown",  en = "CD",    zh = "冷却", dir = -1 },
	{ key = "heal",      en = "Heal",  zh = "治疗", dir =  1 },
	{ key = "power",     en = "Power", zh = "强度", dir =  1 },
	{ key = "shield",    en = "Shd",   zh = "护盾", dir =  1 },
	{ key = "mana",      en = "Mana",  zh = "法力", dir =  1 },
	{ key = "speed",     en = "Speed", zh = "移速", dir =  1 },
	{ key = "range",     en = "Range", zh = "距离", dir =  1 },
	{ key = "blocks",    en = "Blk",   zh = "格挡", dir =  1 },
	{ key = "resist",    en = "Res",   zh = "抗性", dir =  1 },
	{ key = "move",      en = "Move",  zh = "移速", dir =  1 },
	{ key = "die_at",    en = "DieAt", zh = "死线", dir =  1 },
	{ key = "dur",       en = "Dur",   zh = "持续", dir =  0 },
	{ key = "threshold", en = "Thr",   zh = "阈值", dir =  0 },
}

-- Mirror ActorInscriptions:getInscriptionData without installing a fake scroll.
-- Only read ActorStats values. Combat power and talent callbacks can run hooks.
local function hasFiniteNum(v)
	return type(v) == "number" and math.abs(v) < math.huge
end

local function finite(v, fallback)
	if hasFiniteNum(v) then return v end
	return fallback or 0
end

local function toInt(v)
	v = finite(v)
	local r = (v >= 0) and math.floor(v + 1e-9) or math.ceil(v - 1e-9)
	if r == 0 then r = 0 end
	return r
end

local function statValue(actor, stat)
	local get_stat = safeTableGet(actor, "getStat")
	if type(get_stat) == "function" then
		local ok, value = pcall(get_stat, actor, stat)
		if ok then return finite(value) end
	end
	return 0
end

local function inscriptionBonus(actor, d)
	if type(d) ~= "table" then return 0 end
	local value = 0
	if d.use_any_stat and d.use_stat_mod then
		for _, key in ipairs{"str", "dex", "con", "mag", "wil", "cun"} do
			value = math.max(value, statValue(actor, key))
		end
		value = value * finite(d.use_any_stat)
	elseif d.use_stat and d.use_stat_mod then
		value = statValue(actor, d.use_stat)
	else
		return 0 -- ActorInscriptions resets inc_stat before applying scaling.
	end
	local mult = finite(safeTableGet(actor, "inscriptions_stat_multiplier"))
	return value * finite(d.use_stat_mod) * (1 + mult)
end

local function shieldAmount(actor, amount)
	local sf = finite(safeTableGet(actor, "shield_factor"))
	return amount * (1 + sf / 100)
end

local function shieldDuration(actor, duration)
	local sd = finite(safeTableGet(actor, "shield_dur"))
	return duration + sd
end

-- Pure, read-only, zero-RNG, zero-hook mirror of game/modules/tome/data/talents.lua
-- damDesc() + Combat:combatGetDamageIncrease() for simple scalar damage types.
local function projectPureDamDesc(actor, dam_type, dam)
	dam = finite(dam)
	if type(actor) ~= "table" then return dam end
	if safeActorAttr(actor, "dazed") then
		dam = dam * 0.5
	end
	if safeActorAttr(actor, "stunned") then
		dam = dam * 0.5
	end
	local inv_pen = safeActorAttr(actor, "invisible_damage_penalty")
	if hasFiniteNum(inv_pen) then
		local div = safeTableGet(actor, "invisible_damage_penalty_divisor")
		div = (hasFiniteNum(div) and div ~= 0) and div or 1
		local ratio = 1 - (inv_pen / div)
		if ratio < 0 then ratio = 0 elseif ratio > 1 then ratio = 1 end
		dam = dam * ratio
	end
	local numbed = safeActorAttr(actor, "numbed")
	if hasFiniteNum(numbed) then
		dam = dam - dam * numbed / 100
	end
	local gen_pen = safeActorAttr(actor, "generic_damage_penalty")
	if hasFiniteNum(gen_pen) then
		dam = dam - dam * math.min(100, gen_pen) / 100
	end

	local inc_damage = safeTableGet(actor, "inc_damage")
	if type(inc_damage) == "table" then
		local all_inc = finite(safeTableGet(inc_damage, "all"))
		local type_inc = (dam_type ~= "all") and finite(safeTableGet(inc_damage, dam_type)) or 0
		local inc = all_inc + type_inc

		local auto_hi = safeTableGet(actor, "auto_highest_inc_damage")
		local auto_v = type(auto_hi) == "table" and safeTableGet(auto_hi, dam_type) or nil
		if hasFiniteNum(auto_v) and auto_v > 0 then
			local highest = all_inc
			local ok_iter = pcall(function()
				for kind, v in pairs(inc_damage) do
					if kind ~= "all" and hasFiniteNum(v) then
						highest = math.max(highest, all_inc + v)
					end
				end
			end)
			if ok_iter then
				inc = highest + auto_v
			end
		else
			local lvl_pen = safeTableGet(actor, "inc_damage_level_penalty")
			local actor_lvl = safeTableGet(actor, "level")
			if type(lvl_pen) == "table" and hasFiniteNum(actor_lvl) then
				local end_lvl = safeTableGet(lvl_pen, "end_level")
				local start_at = safeTableGet(lvl_pen, "start_at")
				if hasFiniteNum(end_lvl) and end_lvl > 0 and hasFiniteNum(start_at) and end_lvl > actor_lvl then
					local eff_level = end_lvl - actor_lvl
					local penalty = math.ceil((start_at / end_lvl) * eff_level)
					inc = inc + penalty
				end
			end
		end

		dam = dam + (dam * inc / 100)
	end
	return dam
end

local function rescaleSunBlind(power)
	local p = math.max(0, finite(power))
	local tier = math.floor((math.sqrt(1 + p * 0.4) - 1) / 2)
	return math.floor(20 * tier + (p - 10 * tier * (tier + 1)) / (tier + 1))
end

local function plainField(s)
	return (sanitizePlainText(s):gsub("%c", " "))
end

local function formatStaticNum(v)
	local rounded = math.floor(v + 0.5)
	if math.abs(v - rounded) < 1e-4 then
		if rounded == 0 then return "0" end
		return tostring(rounded)
	end
	return ("%.1f"):format(v)
end

local function formatStaticDelta(delta)
	local rounded = math.floor(delta + 0.5)
	if math.abs(delta - rounded) < 1e-4 then
		if rounded == 0 then return "0" end
		return ("%+d"):format(rounded)
	end
	return ("%+.1f"):format(delta)
end

local function humanizeInscriptionBase(base_name)
	local s = tostring(base_name or "")
	local kind, rest = s:match("^([A-Z]+):_(.+)$")
	if kind and rest then
		local clean_rest = rest:lower():gsub("_", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
		local clean_kind = kind:lower():gsub("^%l", string.upper)
		return clean_rest .. " " .. clean_kind
	end
	return s:lower():gsub("_", " "):gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
end

local function resolveInscriptionLabel(actor, inscr_key, base_tal)
	if type(actor) == "table" then
		local tid = "T_" .. tostring(inscr_key)
		local t = nil
		local tdef = safeTableGet(actor, "talents_def")
		if type(tdef) == "table" then
			t = safeTableGet(tdef, tid)
		end
		local get_tf = safeTableGet(actor, "getTalentFromId")
		if not t and type(get_tf) == "function" then
			local ok, res = pcall(get_tf, actor, tid)
			if ok and type(res) == "table" then t = res end
		end
		if type(t) == "table" and type(t.name) == "string" and t.name ~= "" then
			return sanitizePlainText(t.name)
		end
	end
	return sanitizePlainText(humanizeInscriptionBase(base_tal))
end

local function stripSlotSuffix(inscr_key)
	if type(inscr_key) ~= "string" then return "" end
	return (inscr_key:gsub("_%d+$", ""))
end

-- Execute fn(...) with actor.__inscription_data_fake temporarily bound to data,
-- ALWAYS restoring the prior value even on error. Returns false, nil if actor is
-- read-only or unavailable so callers can gracefully fall back.
local function withFakeInscriptionData(actor, data, fn, ...)
	if type(actor) ~= "table" or type(data) ~= "table" or type(fn) ~= "function" then
		return false, nil
	end
	local ok_get, prev = pcall(function() return actor.__inscription_data_fake end)
	if not ok_get then return false, nil end
	local ok_set = pcall(function() actor.__inscription_data_fake = data end)
	if not ok_set then return false, nil end
	local ok, res = pcall(fn, ...)
	pcall(function() actor.__inscription_data_fake = prev end)
	return ok, res
end

-- Resolve the inscription talent definition via actor:getTalentFromId().
-- Returns nil when actor does not implement getTalentFromId (e.g. minimal fixtures).
local function resolveInscriptionTalent(actor, o)
	if type(actor) ~= "table" or type(o) ~= "table" then return nil end
	local get_tf = safeTableGet(actor, "getTalentFromId")
	if type(get_tf) ~= "function" then return nil end
	local raw_tal = safeTableGet(o, "inscription_talent")
	if type(raw_tal) ~= "string" or raw_tal == "" then return nil end
	local base_tal = stripSlotSuffix(raw_tal)
	if base_tal == "" then return nil end
	local ok, t = pcall(get_tf, actor, "T_" .. base_tal .. "_1")
	if ok and type(t) == "table" then
		return t
	end
	if raw_tal ~= base_tal then
		local ok2, t2 = pcall(get_tf, actor, "T_" .. raw_tal)
		if ok2 and type(t2) == "table" then
			return t2
		end
	end
	return nil
end

local function inscriptionStatLabel(base, field)
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	if base == "INFUSION:_SUN" and field.key == "range" then
		return is_zh and "半径" or mtr("Radius", "半径")
	end
	if is_zh and field.zh then return field.zh end
	return mtr(field.en, field.zh)
end

-- Pure per-kind projection of effective scaled metrics for all 34 vanilla inscriptions.
-- Used for like-unit, actor-scaled comparisons in buildInscriptionCompareSummary.
-- Returns { supported = true, metrics = {...} } for known vanilla inscriptions,
-- or { supported = false } for unknown/addon formulas so directional color is suppressed.
local function projectInscriptionMetrics(actor, key, d)
	if type(d) ~= "table" then return { supported = false } end
	actor = type(actor) == "table" and actor or {}
	local bonus = inscriptionBonus(actor, d)
	local metrics = {}
	local function addM(mkey, en, zh, val, dir)
		metrics[#metrics + 1] = { key = mkey, en = en, zh = zh, val = val, dir = dir }
	end
	local function addCd(prefer_cd_alias)
		local cd
		if prefer_cd_alias then
			cd = d.cd
			if not hasFiniteNum(cd) then cd = d.cooldown end
		else
			cd = d.cooldown
		end
		if hasFiniteNum(cd) and cd >= 0 then
			addM("cd", "CD", "冷却", toInt(cd), -1)
		end
	end

	local supported = true
	if key == "INFUSION:_HEALING" then
		addCd(false)
		if hasFiniteNum(d.heal) then addM("heal", "Heal", "治疗", toInt(d.heal + bonus), 1) end
	elseif key == "INFUSION:_REGENERATION" then
		if hasFiniteNum(d.heal) then addM("heal", "Heal", "回复", toInt(d.heal + bonus), 1) end
		addCd(false)
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "INFUSION:_WILD" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("res", "Res", "减伤", toInt(d.power + bonus), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "INFUSION:_PRIMAL" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("aff", "Aff", "吸收", toInt(d.power + 10 * bonus), 1) end
		if hasFiniteNum(d.reduce) then addM("red", "Red", "减时", math.floor(d.reduce + 2 * bonus + 1e-9), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "INFUSION:_MOVEMENT" then
		addCd(false)
		if hasFiniteNum(d.speed) then addM("speed", "Speed", "移速", toInt(d.speed + bonus), 1) end
	elseif key == "INFUSION:_HEROISM" then
		addCd(false)
		if hasFiniteNum(d.die_at) then addM("die_at", "DieAt", "死线", toInt(d.die_at + 30 * bonus), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "INFUSION:_WILD_GROWTH" then
		addCd(false)
		addM("armor", "Armor", "护甲", toInt(hasFiniteNum(d.armor) and d.armor or 50), 1)
		addM("hard", "Hard", "硬度", toInt(hasFiniteNum(d.hard) and d.hard or 30), 1)
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "INFUSION:_SUN" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("radius", "Radius", "半径", toInt(d.range), 1) end
		if hasFiniteNum(d.power) then addM("blind", "Blind", "致盲", rescaleSunBlind(d.power + bonus), 1) end
		if hasFiniteNum(d.turns) then addM("dur", "Dur", "持续", toInt(d.turns), 0) end
	elseif key == "INFUSION:_INSIDIOUS_POISON" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam/t", "每回伤", toInt(projectPureDamDesc(actor, "NATURE", d.power + bonus) / 7), 1) end
		if hasFiniteNum(d.heal_factor) then addM("heal_factor", "HealRed", "减疗", toInt(d.heal_factor), 1) end
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range), 1) end
	elseif key == "RUNE:_TELEPORTATION" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range + bonus), 1) end
	elseif key == "RUNE:_SHIELDING" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("shield", "Shield", "护盾", toInt(shieldAmount(actor, d.power + bonus)), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(shieldDuration(actor, d.dur)), 0) end
	elseif key == "RUNE:_REFLECTION_SHIELD" then
		addCd(true)
		local raw_pow = hasFiniteNum(d.power) and (d.power + bonus) or (100 + 5 * statValue(actor, "mag"))
		addM("shield", "Shield", "反伤盾", toInt(shieldAmount(actor, raw_pow)), 1)
		addM("dur", "Dur", "持续", toInt(shieldDuration(actor, hasFiniteNum(d.dur) and d.dur or 5)), 0)
	elseif key == "RUNE:_SHATTER_AFFLICTIONS" then
		addCd(false)
		if hasFiniteNum(d.shield) then addM("shield", "Shield", "护盾", toInt(shieldAmount(actor, d.shield + bonus)), 1) end
	elseif key == "RUNE:_BLINK" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", math.floor(d.range + bonus + 1e-9), 1) end
		if hasFiniteNum(d.power) then addM("phase", "Phase", "相位", toInt(d.power + 3 * bonus), 1) end
	elseif key == "RUNE:_PHASE_DOOR" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range + bonus), 1) end
		if hasFiniteNum(d.power) or hasFiniteNum(d.range) then
			local bp = hasFiniteNum(d.power) and d.power or finite(d.range)
			addM("phase", "Phase", "相位", toInt(bp + 3 * bonus), 1)
		end
		addM("dur", "Dur", "持续", toInt(hasFiniteNum(d.dur) and d.dur or 3), 0)
	elseif key == "RUNE:_CONTROLLED_PHASE_DOOR" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range + bonus), 1) end
	elseif key == "RUNE:_BITING_GALE" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam", "冰伤", toInt(projectPureDamDesc(actor, "COLD", d.power + bonus)), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_ACID_WAVE" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam", "酸伤", toInt(projectPureDamDesc(actor, "ACID", d.power + bonus)), 1) end
		addM("dur", "Dur", "持续", toInt(hasFiniteNum(d.dur) and d.dur or 3), 0)
	elseif key == "RUNE:_FROZEN_SPEAR" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam", "寒冰", toInt(projectPureDamDesc(actor, "COLD", d.power + bonus)), 1) end
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range), 1) end
	elseif key == "RUNE:_HEAT_BEAM" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam", "火焰", toInt(projectPureDamDesc(actor, "FIRE", d.power + bonus)), 1) end
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range), 1) end
	elseif key == "RUNE:_LIGHTNING" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("dam", "Dam", "闪电", toInt(projectPureDamDesc(actor, "LIGHTNING", d.power + bonus)), 1) end
		if hasFiniteNum(d.range) then addM("range", "Range", "距离", toInt(d.range), 1) end
	elseif key == "RUNE:_MANASURGE" then
		addCd(false)
		if hasFiniteNum(d.mana) then
			local raw_m = d.mana + bonus
			addM("mana", "Mana", "瞬回", toInt(raw_m / 20), 1)
			addM("regen", "Regen", "回复", toInt(raw_m), 1)
		end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE_OF_THE_RIFT" then
		addCd(false)
		addM("dam", "Dam", "时空", toInt(projectPureDamDesc(actor, "TEMPORAL", 150 + 4 * statValue(actor, "wil"))), 1)
	elseif key == "RUNE:_ETHEREAL" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("invis", "Invis", "隐形", math.ceil(d.power + 2 * bonus - 1e-9), 1) end
		if hasFiniteNum(d.resist) then addM("res", "Res", "抗性", toInt(d.resist + 2 * bonus), 1) end
		if hasFiniteNum(d.move) then addM("move", "Move", "移速", toInt(d.move + bonus), 1) end
	elseif key == "RUNE:_STORMSHIELD" then
		addCd(false)
		if hasFiniteNum(d.blocks) then addM("blk", "Blk", "格挡", math.ceil(d.blocks + bonus - 1e-9), 1) end
		if hasFiniteNum(d.threshold) then addM("thr", "Thr", "阈值", math.ceil(d.threshold - 1e-9), 0) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_PRISMATIC" then
		addCd(false)
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_MIRROR_IMAGE" then
		addCd(false)
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_DISSIPATION" then
		addCd(false)
	elseif key == "RUNE:_SPEED" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("speed", "Speed", "提速", toInt(d.power + bonus), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_VISION" then
		addCd(false)
		if hasFiniteNum(d.range) then addM("range", "Range", "范围", toInt(d.range), 1) end
		if hasFiniteNum(d.power) then addM("power", "Power", "侦测", toInt(d.power + bonus), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "RUNE:_INVISIBILITY" then
		addCd(false)
		if hasFiniteNum(d.power) then addM("invis", "Invis", "隐形", toInt(d.power + bonus), 1) end
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "持续", toInt(d.dur), 0) end
	elseif key == "TAINT:_DEVOURER" then
		addCd(false)
		if hasFiniteNum(d.effects) then addM("eff", "Eff", "效果", toInt(d.effects), 1) end
		if hasFiniteNum(d.heal) then addM("heal", "Heal", "治疗", toInt(d.heal + bonus), 1) end
	elseif key == "TAINT:_PURGING" then
		addCd(false)
		if hasFiniteNum(d.dur) then addM("dur", "Dur", "净化", toInt(d.dur + bonus), 1) end
	elseif key == "TAINT:_TELEPATHY" then
		addCd(false)
		addM("dur", "Dur", "持续", toInt(hasFiniteNum(d.dur) and d.dur or 5), 0)
	else
		supported = false
	end

	return { supported = supported, metrics = metrics }
end

local function formatInscriptionDeltaParts(actor, base, new_data, old_data)
	local parts = {}
	if type(new_data) ~= "table" or type(old_data) ~= "table" then return parts, false end
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false

	local p_new = projectInscriptionMetrics(actor, base, new_data)
	local p_old = projectInscriptionMetrics(actor, base, old_data)
	if p_new.supported and p_old.supported then
		local old_by_key = {}
		for i = 1, #p_old.metrics do
			local om = p_old.metrics[i]
			old_by_key[om.key] = om
		end
		for i = 1, #p_new.metrics do
			local nm = p_new.metrics[i]
			local om = old_by_key[nm.key]
			if om then
				local delta = nm.val - om.val
				-- All vanilla Regeneration Infusions are fixed 5 turns; omit unchanged duration noise.
				if not (base == "INFUSION:_REGENERATION" and nm.key == "dur" and math.abs(delta) < 1e-4) then
					local col
					if math.abs(delta) < 1e-4 then
						col = "#WHITE#"
					elseif nm.dir == 0 then
						col = "#LIGHT_BLUE#"
					elseif (delta > 0 and nm.dir > 0) or (delta < 0 and nm.dir < 0) then
						col = "#LIGHT_GREEN#"
					else
						col = "#LIGHT_RED#"
					end
					-- Prefer curated zh metric labels directly to avoid zh_hans.lua collisions
					-- (e.g. _t("Heal") resolving to the Nature talent name instead of the metric label).
					local lbl = sanitizePlainText((is_zh and nm.zh) or mtr(nm.en, nm.zh))
					parts[#parts + 1] = ("%s %s(%s%s#LAST#)"):format(lbl, formatStaticNum(nm.val), col, formatStaticDelta(delta))
				end
			end
		end
		return parts, false
	end

	-- Unsupported / addon formula: suppress directional green/red verdicts and label as Base only.
	for i = 1, #INSCR_STAT_FIELDS do
		local f = INSCR_STAT_FIELDS[i]
		local nv = new_data[f.key]
		local ov = old_data[f.key]
		if hasFiniteNum(nv) and hasFiniteNum(ov) then
			local delta = nv - ov
			local col = (math.abs(delta) < 1e-4) and "#WHITE#" or "#LIGHT_BLUE#"
			local lbl = sanitizePlainText(inscriptionStatLabel(base, f))
			parts[#parts + 1] = ("%s %s(%s%s#LAST#)"):format(lbl, formatStaticNum(nv), col, formatStaticDelta(delta))
		end
	end
	return parts, (#parts > 0)
end

--- Build same-kind-only inscription comparison summary header.
-- Compares actor-scaled effective values of o.inscription_data strictly against
-- matching same-kind engraved slots on actor.inscriptions / actor.inscriptions_data.
-- Returns nil when no matching same-kind inscription is currently engraved.
function _M.buildInscriptionCompareSummary(actor, o)
	if not _M.isInscriptionScroll(o) then return nil end
	if type(actor) ~= "table" or type(actor.inscriptions) ~= "table" then return nil end

	local inscrs = actor.inscriptions
	local idata_map = type(actor.inscriptions_data) == "table" and actor.inscriptions_data or {}
	local max_slots = math.max(tonumber(actor.max_inscriptions) or 0, #inscrs)
	for k in pairs(inscrs) do
		if type(k) == "number" and k > max_slots then max_slots = k end
	end
	if max_slots < 1 then return nil end

	local target_base = stripSlotSuffix(o.inscription_talent)
	local matches = {}

	for i = 1, max_slots do
		local key = inscrs[i]
		if type(key) == "string" and key ~= "" then
			local base_tal = stripSlotSuffix(key)
			if base_tal == target_base then
				local label = resolveInscriptionLabel(actor, key, base_tal)
				local old_data = idata_map[key] or idata_map[base_tal]
				local stat_parts, base_only = formatInscriptionDeltaParts(actor, target_base, o.inscription_data, old_data)
				matches[#matches + 1] = {
					slot = i,
					label = label,
					stats = stat_parts,
					base_only = base_only,
				}
			end
		end
	end

	if #matches == 0 then
		return nil
	end

	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	local lines = {}
	for i = 1, #matches do
		local m = matches[i]
		local qual = m.base_only and (" (%s)"):format(is_zh and "仅基础值" or mtr("Base only", "仅基础值")) or ""
		if #m.stats > 0 then
			local hdr = is_zh
				and ("对比 [%d] %s%s："):format(m.slot, m.label, qual)
				or ("Compare Inscription [%d] %s%s:"):format(m.slot, m.label, qual)
			lines[#lines + 1] = hdr
			for j = 1, #m.stats do
				lines[#lines + 1] = m.stats[j]
			end
		else
			if is_zh then
				lines[#lines + 1] = ("对比 [%d] %s%s"):format(m.slot, m.label, qual)
			else
				lines[#lines + 1] = ("Compare Inscription [%d] %s%s"):format(m.slot, m.label, qual)
			end
		end
	end

	return sanitizeHash(table.concat(lines, "\n"), true)
end

local STAT_REQ_ORDER = { "str", "dex", "con", "mag", "wil", "cun" }
local STAT_REQ_EN = {
	str = "Strength", dex = "Dexterity", con = "Constitution",
	mag = "Magic", wil = "Willpower", cun = "Cunning",
}
local STAT_REQ_ZH = {
	str = "力量", dex = "敏捷", con = "体质",
	mag = "魔法", wil = "意志", cun = "灵巧",
}

local DAMTYPE_EN = {
	PHYSICAL = "physical", FIRE = "fire", COLD = "cold", LIGHTNING = "lightning",
	ACID = "acid", NATURE = "nature", BLIGHT = "blight", LIGHT = "light",
	DARKNESS = "darkness", MIND = "mind", ARCANE = "arcane", TEMPORAL = "temporal",
}
local DAMTYPE_ZH = {
	PHYSICAL = "物理", FIRE = "火焰", COLD = "寒冷", LIGHTNING = "闪电",
	ACID = "酸性", NATURE = "自然", BLIGHT = "枯萎", LIGHT = "光系",
	DARKNESS = "暗影", MIND = "精神", ARCANE = "奥术", TEMPORAL = "时空",
}

local function safeKnowTalentType(actor, tt)
	if type(actor) ~= "table" then return false end
	local fn = safeTableGet(actor, "knowTalentType")
	if type(fn) == "function" then
		local ok, res = pcall(fn, actor, tt)
		if ok then return res and true or false end
	end
	local tts = safeTableGet(actor, "talents_types")
	return type(tts) == "table" and (safeTableGet(tts, tt) and true or false) or false
end

local function safeKnowTalent(actor, tid)
	if type(actor) ~= "table" or not tid then return false end
	local fn = safeTableGet(actor, "knowTalent")
	if type(fn) == "function" then
		local ok, res = pcall(fn, actor, tid)
		if ok then return res and true or false end
	end
	local tals = safeTableGet(actor, "talents")
	return type(tals) == "table" and finite(safeTableGet(tals, tid)) > 0
end

local function safeConfigTome(key)
	if type(config) ~= "table" then return false end
	local st = safeTableGet(config, "settings")
	if type(st) ~= "table" then return false end
	local tome = safeTableGet(st, "tome")
	if type(tome) ~= "table" then return false end
	return safeTableGet(tome, key) and true or false
end

local function isUsableDamageTypeMod(mod)
	if type(mod) ~= "table" or type(mod.get) ~= "function" then return false end
	if type(mod.dam_def) == "table" and next(mod.dam_def) == nil then return false end
	return true
end

local function resolveDamageTypeMod()
	local loaded = type(package) == "table" and type(package.loaded) == "table" and package.loaded["engine.DamageType"] or nil
	if isUsableDamageTypeMod(loaded) then return loaded end
	if type(engine) == "table" and isUsableDamageTypeMod(engine.DamageType) then
		return engine.DamageType
	end
	if isUsableDamageTypeMod(DamageType) then
		return DamageType
	end
	local ok, mod = pcall(require, "engine.DamageType")
	if ok and isUsableDamageTypeMod(mod) then
		return mod
	end
	return nil
end

-- Resolve a public combat damage type strictly fail-closed:
-- returns (label, is_special). Never leaks raw internal keys (e.g. ITEM_DARKNESS_NUMBING
-- or unresolved custom/tdesc damage types); those fail closed to is_special = true.
local function resolvePublicDamageTypeLabel(dt_mod, dt_key, is_zh, uppercase_en)
	if type(dt_key) ~= "string" or dt_key == "" then return nil, false end
	local uk = dt_key:upper()
	if uk:find("^ITEM_") then
		return nil, true
	end
	local dt_def = nil
	if dt_mod then
		local ok_dt, res = pcall(dt_mod.get, dt_mod, dt_key)
		if ok_dt and type(res) == "table" then
			dt_def = res
		end
	end
	if dt_def then
		if dt_def.tdesc then
			return nil, true
		end
		local lbl
		if is_zh then
			lbl = DAMTYPE_ZH[uk] or (type(dt_def.name) == "string" and plainField(dt_def.name) or nil)
		else
			lbl = DAMTYPE_EN[uk] or (type(dt_def.name) == "string" and plainField(dt_def.name) or nil)
			if lbl and uppercase_en then lbl = lbl:upper() end
		end
		if lbl and lbl ~= "" then
			return lbl, false
		end
		return nil, true
	end
	-- Unresolved in DamageType registry: ONLY allow the 12 core scalar elements when
	-- no DamageType registry is loaded; fail closed on all other unresolved keys!
	if not dt_mod and DAMTYPE_EN[uk] then
		local lbl = is_zh and DAMTYPE_ZH[uk] or (uppercase_en and DAMTYPE_EN[uk]:upper() or DAMTYPE_EN[uk])
		return lbl, false
	end
	return nil, true
end

local function appendPublicNotices(lines, o)
	if safeTableGet(o, "__new_pickup") then
		lines[#lines + 1] = "#LIGHT_BLUE#" .. sanitizePlainText(mtr("Newly picked up", "新拾取")) .. "#WHITE#"
	end
	if safeTableGet(o, "__transmo") then
		lines[#lines + 1] = "#YELLOW#" .. sanitizePlainText(mtr(
			"This item will automatically be transmogrified when you leave the level.",
			"当你离开这一层时，此物品将自动转化。"
		)) .. "#WHITE#"
	end
end

local function appendPowerSourceLines(lines, o)
	local ps = safeTableGet(o, "power_source")
	if type(ps) ~= "table" then return end
	if safeTableGet(ps, "arcane") then
		lines[#lines + 1] = mtr("Powered by #VIOLET#arcane forces#WHITE#.", "由#VIOLET#奥术力量#WHITE#驱动。")
	end
	if safeTableGet(ps, "nature") then
		lines[#lines + 1] = mtr("Infused by #OLIVE_DRAB#nature#WHITE#.", "注入了#OLIVE_DRAB#自然力量#WHITE#。")
	end
	if safeTableGet(ps, "antimagic") then
		lines[#lines + 1] = mtr("Infused by #ORCHID#arcane disrupting forces#WHITE#.", "注入了#ORCHID#反魔力量#WHITE#。")
	end
	if safeTableGet(ps, "technique") then
		lines[#lines + 1] = mtr("Crafted by #LIGHT_UMBER#a master#WHITE#.", "由#LIGHT_UMBER#大师#WHITE#打造。")
	end
	if safeTableGet(ps, "psionic") then
		lines[#lines + 1] = mtr("Infused by #YELLOW#psionic forces#WHITE#.", "注入了#YELLOW#超能力量#WHITE#。")
	end
	if safeTableGet(ps, "unknown") then
		lines[#lines + 1] = mtr("Powered by #CRIMSON#unknown forces#WHITE#.", "由#CRIMSON#未知力量#WHITE#驱动。")
	end
end

local function appendPublicRequirements(lines, o, actor)
	local req = (type(o) == "table") and rawget(o, "require") or nil
	if type(req) ~= "table" then return end
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	local has_actor_stat = (type(actor) == "table" and type(safeTableGet(actor, "getStat")) == "function")
	local actor_lvl = (type(actor) == "table") and safeTableGet(actor, "level") or nil
	local req_lines = {}

	local flags = safeTableGet(req, "flag")
	if type(flags) == "table" then
		local fnames = safeTableGet(o, "requirement_flags_names")
		for i = 1, #flags do
			local f = flags[i]
			if type(f) == "table" and type(f[1]) == "string" and hasFiniteNum(f[2]) then
				local fn = (type(fnames) == "table" and type(safeTableGet(fnames, f[1])) == "string") and safeTableGet(fnames, f[1]) or f[1]
				local av = type(actor) == "table" and safeActorAttr(actor, f[1]) or nil
				local col = (type(actor) == "table") and ((hasFiniteNum(av) and av >= f[2]) and "#LIGHT_GREEN#" or "#LIGHT_RED#") or "#WHITE#"
				req_lines[#req_lines + 1] = ("%s- %s (%s %d)#WHITE#"):format(col, plainField(fn), mtr("level", "等级"), toInt(f[2]))
			elseif type(f) == "string" then
				local fn = (type(fnames) == "table" and type(safeTableGet(fnames, f)) == "string") and safeTableGet(fnames, f) or f
				local av = type(actor) == "table" and safeActorAttr(actor, f) or nil
				local col = (type(actor) == "table") and (av and "#LIGHT_GREEN#" or "#LIGHT_RED#") or "#WHITE#"
				req_lines[#req_lines + 1] = ("%s- %s#WHITE#"):format(col, plainField(fn))
			end
		end
	end

	local stats = safeTableGet(req, "stat")
	if type(stats) == "table" then
		-- Mirror Actor:updateObjectRequirements (Actor.lua:5120-5144) on a local
		-- shallow copy without ever mutating o or o.require.
		local eff_stats = {}
		for k, v in pairs(stats) do
			eff_stats[k] = v
		end
		if type(actor) == "table" and eff_stats.str ~= nil then
			local otype = safeTableGet(o, "type")
			local osub = safeTableGet(o, "subtype")
			local t_buckler = safeTableGet(actor, "T_SKIRMISHER_BUCKLER_EXPERTISE") or "T_SKIRMISHER_BUCKLER_EXPERTISE"
			local t_agile = safeTableGet(actor, "T_AGILE_DEFENSE") or "T_AGILE_DEFENSE"
			local t_sop = safeTableGet(actor, "T_STRENGTH_OF_PURPOSE") or "T_STRENGTH_OF_PURPOSE"
			if osub == "shield" and eff_stats.str ~= nil and safeKnowTalent(actor, t_buckler) then
				eff_stats.cun, eff_stats.str = eff_stats.str, nil
			end
			if osub == "shield" and eff_stats.str ~= nil and safeKnowTalent(actor, t_agile) then
				eff_stats.dex, eff_stats.str = eff_stats.str, nil
			end
			if (otype == "weapon" or otype == "ammo") and eff_stats.str ~= nil and safeKnowTalent(actor, t_sop) then
				eff_stats.mag, eff_stats.str = eff_stats.str, nil
			end
		end

		local seen_s = {}
		for i = 1, #STAT_REQ_ORDER do
			local sk = STAT_REQ_ORDER[i]
			local v = eff_stats[sk]
			if hasFiniteNum(v) then
				seen_s[sk] = true
				local lbl = is_zh and STAT_REQ_ZH[sk] or STAT_REQ_EN[sk]
				local col = has_actor_stat and ((statValue(actor, sk) >= v) and "#LIGHT_GREEN#" or "#LIGHT_RED#") or "#WHITE#"
				req_lines[#req_lines + 1] = ("%s- %s %d#WHITE#"):format(col, lbl, toInt(v))
			end
		end
		local extra_s = {}
		for sk, v in pairs(eff_stats) do
			if type(sk) == "string" and not seen_s[sk] and hasFiniteNum(v) then
				extra_s[#extra_s + 1] = sk
			end
		end
		table.sort(extra_s)
		for i = 1, #extra_s do
			local sk = extra_s[i]
			local v = eff_stats[sk]
			local col = has_actor_stat and ((statValue(actor, sk) >= v) and "#LIGHT_GREEN#" or "#LIGHT_RED#") or "#WHITE#"
			req_lines[#req_lines + 1] = ("%s- %s %d#WHITE#"):format(col, plainField(sk), toInt(v))
		end
	end

	local rlvl = safeTableGet(req, "level")
	if hasFiniteNum(rlvl) then
		local col = hasFiniteNum(actor_lvl) and ((actor_lvl >= rlvl) and "#LIGHT_GREEN#" or "#LIGHT_RED#") or "#WHITE#"
		req_lines[#req_lines + 1] = ("%s- %s %d#WHITE#"):format(col, mtr("Level", "等级"), toInt(rlvl))
	end

	local tals = safeTableGet(req, "talent")
	if type(tals) == "table" then
		local tdef = type(actor) == "table" and safeTableGet(actor, "talents_def") or nil
		for i = 1, #tals do
			local entry = tals[i]
			local tid = (type(entry) == "table") and entry[1] or entry
			local need = (type(entry) == "table" and hasFiniteNum(entry[2])) and toInt(entry[2]) or nil
			if type(tid) == "string" and tid ~= "" then
				local td = type(tdef) == "table" and safeTableGet(tdef, tid) or nil
				local tname = (type(td) == "table" and type(td.name) == "string" and td.name ~= "") and plainField(td.name) or plainField(tid)
				local col = "#WHITE#"
				if type(actor) == "table" then
					if need then
						local fn = safeTableGet(actor, "getTalentLevelRaw")
						local cur = 0
						if type(fn) == "function" then
							local ok, r = pcall(fn, actor, tid)
							if ok then cur = finite(r) end
						else
							local at = safeTableGet(actor, "talents")
							if type(at) == "table" then cur = finite(safeTableGet(at, tid)) end
						end
						col = (cur >= need) and "#LIGHT_GREEN#" or "#LIGHT_RED#"
					else
						col = safeKnowTalent(actor, tid) and "#LIGHT_GREEN#" or "#LIGHT_RED#"
					end
				end
				if need then
					req_lines[#req_lines + 1] = ("%s- %s %s (%s %d)#WHITE#"):format(col, mtr("Talent", "技能"), tname, mtr("level", "等级"), need)
				else
					req_lines[#req_lines + 1] = ("%s- %s %s#WHITE#"):format(col, mtr("Talent", "技能"), tname)
				end
			end
		end
	end

	if #req_lines > 0 then
		lines[#lines + 1] = mtr("Requires:", "需要：")
		for i = 1, #req_lines do
			lines[#lines + 1] = req_lines[i]
		end
	end
end

--- Build strictly fail-closed description for an unidentified object with ONLY
-- explicitly permitted desktop-public fields (Object.lua:602-615,1216-1277,2252-2282).
-- NEVER calls o:getDesc(), o:getName(), o:getShortName(), or reads raw o.name / secret o.subtype.
function _M.buildUnidentifiedDesc(o, actor)
	local use_actor = (type(actor) == "table" and actor)
		or (type(game) == "table" and type(safeTableGet(game, "player")) == "table" and safeTableGet(game, "player"))
		or nil
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false

	local lines = {}
	appendPublicNotices(lines, o)

	local title = sanitizePlainText(_M.getSafeObjectDisplayName(o, { do_color = false, no_add_name = true }))
	local qty = getSafeStackCount(o)
	if qty > 1 then
		title = ("%s x%d"):format(title, qty)
	end
	local tag = getSafeTag(o)
	if tag then
		lines[#lines + 1] = ("#WHITE#%s #ORANGE#=%s=#WHITE#"):format(title, tag)
	else
		lines[#lines + 1] = ("#WHITE#%s#WHITE#"):format(title)
	end

	appendPublicRequirements(lines, o, use_actor)

	-- Public handedness hints (Object.lua:1218-1219)
	if safeTableGet(o, "slot_forbid") == "OFFHAND" then
		lines[#lines + 1] = mtr("It must be held with both hands.", "必须双手持握。")
	end
	if safeTableGet(o, "double_weapon") then
		lines[#lines + 1] = mtr("It can be used as a weapon and offhand.", "可同时作为主手和副手武器使用。")
	end

	-- Public combat damage types & on-hit/on-block clues (NO numeric amounts),
	-- strictly mirroring desktop actor gates for shields & gloves (Object.lua:1222-1266).
	local combat = safeTableGet(o, "combat")
	if type(combat) ~= "table" then combat = nil end
	if not combat and safeTableGet(o, "wielded") then
		local sub = safeTableGet(o, "subtype")
		if sub == "shield" then
			local sc = safeTableGet(o, "special_combat")
			if type(sc) == "table" and (
				safeKnowTalentType(use_actor, "technique/shield-offense")
				or safeKnowTalentType(use_actor, "technique/shield-defense")
				or safeActorAttr(use_actor, "show_shield_combat")
				or safeConfigTome("display_shield_stats")
			) then
				combat = sc
			end
		elseif sub == "hands" then
			local w = safeTableGet(o, "wielder")
			local wc = type(w) == "table" and safeTableGet(w, "combat") or nil
			local t_empty = (type(use_actor) == "table" and safeTableGet(use_actor, "T_EMPTY_HAND")) or "T_EMPTY_HAND"
			if type(wc) == "table" and (
				safeKnowTalent(use_actor, t_empty)
				or safeActorAttr(use_actor, "show_gloves_combat")
				or safeConfigTome("display_glove_stats")
			) then
				combat = wc
			end
		end
	end

	if type(combat) == "table" then
		if safeTableGet(combat, "wil_attack") then
			lines[#lines + 1] = mtr("Accuracy is based on willpower for this weapon.", "此武器命中基于意志。")
		end
		local dt_mod = resolveDamageTypeMod()
		local base_dt = safeTableGet(combat, "damtype")
		if type(base_dt) ~= "string" or base_dt == "" then base_dt = "PHYSICAL" end
		local dt_labels = {}
		local seen_dt = {}
		local special_count = 0
		local base_lbl, base_special = resolvePublicDamageTypeLabel(dt_mod, base_dt, is_zh, true)
		if base_special then
			special_count = special_count + 1
		elseif base_lbl and base_lbl ~= "" then
			dt_labels[#dt_labels + 1] = base_lbl
			seen_dt[base_dt:upper()] = true
		end
		local proj = safeTableGet(combat, "melee_project")
		if type(proj) ~= "table" then proj = safeTableGet(combat, "ranged_project") end
		if type(proj) == "table" then
			local pkeys = {}
			for k in pairs(proj) do
				if type(k) == "string" and k ~= "" then pkeys[#pkeys + 1] = k end
			end
			table.sort(pkeys)
			for i = 1, #pkeys do
				local pk = pkeys[i]
				local plbl, is_spec = resolvePublicDamageTypeLabel(dt_mod, pk, is_zh, false)
				if is_spec then
					special_count = special_count + 1
				elseif plbl and plbl ~= "" and not seen_dt[pk:upper()] then
					dt_labels[#dt_labels + 1] = plbl
					seen_dt[pk:upper()] = true
				end
			end
		end
		if #dt_labels > 0 then
			lines[#lines + 1] = mtr("Weapon Damage: ", "武器伤害类型：") .. table.concat(dt_labels, ", ")
		end
		if special_count > 0
			or safeTableGet(combat, "special_on_hit")
			or safeTableGet(combat, "special_on_crit")
			or safeTableGet(combat, "special_on_kill")
			or safeTableGet(combat, "burst_on_crit")
			or safeTableGet(combat, "burst_on_hit")
			or safeTableGet(combat, "talent_on_hit")
			or safeTableGet(combat, "talent_on_crit") then
			lines[#lines + 1] = "#YELLOW#" .. sanitizePlainText(mtr(
				"It can cause special effects when it strikes in combat.",
				"它在战斗命中时可能触发特殊效果。"
			)) .. "#WHITE#"
		end
		if safeTableGet(o, "on_block") then
			lines[#lines + 1] = "#ORCHID#" .. sanitizePlainText(mtr(
				"It can cause special effects when a melee attack is blocked.",
				"格挡近战攻击时可能触发特殊效果。"
			)) .. "#WHITE#"
		end
	end

	-- Public ambient light radius (Object.lua:1267-1271)
	local wielder = safeTableGet(o, "wielder")
	local lite = type(wielder) == "table" and safeTableGet(wielder, "lite") or nil
	if hasFiniteNum(lite) and lite ~= 0 then
		local lv = toInt(lite)
		if lv >= 0 then
			lines[#lines + 1] = mtr("It provides ambient light (%+d radius).", "提供周围光照（%+d 半径）。"):format(lv)
		else
			lines[#lines + 1] = mtr("It dims ambient light (%+d radius).", "削弱周围光照（%+d 半径）。"):format(lv)
		end
	end

	-- Public activatable power clue (ONLY when wielded, Object.lua:1272-1276)
	if safeTableGet(o, "wielded") and (
		safeTableGet(o, "use_power")
		or safeTableGet(o, "use_simple")
		or safeTableGet(o, "use_talent")
	) then
		lines[#lines + 1] = "#ORANGE#" .. sanitizePlainText(mtr(
			"It has an activatable power.",
			"它拥有可激活的能力。"
		)) .. "#WHITE#"
	end

	local body = sanitizePlainText(mtr(
		"You need to identify this item to learn more about it.",
		"需要鉴定此物品以了解其详细属性。"
	))
	lines[#lines + 1] = ""
	lines[#lines + 1] = "#GREY#" .. body .. "#LAST#"

	local raw = sanitizeHash(table.concat(lines, "\n"), true)
	if type(raw.toTString) == "function" then
		local ok, ts = pcall(raw.toTString, raw)
		if ok and type(ts) == "table" then return ts end
	end
	if type(tstring) == "function" or (type(tstring) == "table" and getmetatable(tstring) and getmetatable(tstring).__call) then
		return tstring{ raw }
	end
	return raw
end

local CLEANSE_TYPE_EN = {
	physical = "physical",
	magical = "magical",
	mental = "mental",
	other = "other",
}

local CLEANSE_TYPE_ZH = {
	physical = "物理",
	magical = "魔法",
	mental = "精神",
	other = "其他",
}

local WARD_TYPE_ZH = {
	PHYSICAL = "物理",
	FIRE = "火焰",
	COLD = "寒冷",
	LIGHTNING = "闪电",
	ACID = "酸性",
	NATURE = "自然",
	BLIGHT = "枯萎",
	LIGHT = "光系",
	DARKNESS = "暗影",
	MIND = "精神",
	ARCANE = "奥术",
	TEMPORAL = "时空",
}

local VISION_ESP_ZH = {
	humanoid = "人形",
	demon = "恶魔",
	dragon = "龙类",
	horror = "恐魔",
	undead = "亡灵",
	animal = "动物",
	giant = "巨人",
	elemental = "元素",
	construct = "构装体",
	vermin = "害虫",
	aquatic = "水生生物",
	spiderkin = "蛛类",
	insect = "昆虫",
	plant = "植物",
	immovable = "不可移动生物",
	human = "人类",
	elf = "精灵",
	dwarf = "矮人",
	orc = "兽人",
}

local ADDON_DETAIL_FIELDS = {
	{ key = "dur",      alias = "turns", en = "Duration", zh = "持续", scale = false, zh_unit = " 回合" },
	{ key = "power",                     en = "Power",    zh = "效果", scale = true },
	{ key = "dam",                       en = "Damage",   zh = "伤害", scale = true },
	{ key = "heal",                      en = "Heal",     zh = "治疗", scale = true },
	{ key = "shield",                    en = "Shield",   zh = "护盾", scale = true },
}

-- Static instant-speed fallback table matching data/talents/misc/inscriptions.lua (no_energy = true).
-- Used only when actor lacks getTalentFromId (e.g. minimal unit test fixtures).
local STATIC_INSTANT_INSCRIPTIONS = {
	["INFUSION:_HEALING"] = true,
	["INFUSION:_WILD"] = true,
	["INFUSION:_PRIMAL"] = true,
	["INFUSION:_MOVEMENT"] = true,
	["INFUSION:_HEROISM"] = true,
	["INFUSION:_WILD_GROWTH"] = true,
	["RUNE:_SHIELDING"] = true,
	["RUNE:_REFLECTION_SHIELD"] = true,
	["RUNE:_BITING_GALE"] = true,
	["RUNE:_ACID_WAVE"] = true,
	["RUNE:_ETHEREAL"] = true,
	["RUNE:_STORMSHIELD"] = true,
	["RUNE:_SHATTER_AFFLICTIONS"] = true,
	["TAINT:_DEVOURER"] = true,
	["RUNE:_FROZEN_SPEAR"] = true,
	["RUNE:_HEAT_BEAM"] = true,
	["RUNE:_SPEED"] = true,
	["RUNE:_LIGHTNING"] = true,
}

local STATIC_KNOWN_INSCRIPTIONS = {
	["INFUSION:_HEALING"] = true, ["INFUSION:_REGENERATION"] = true, ["INFUSION:_WILD"] = true,
	["INFUSION:_PRIMAL"] = true, ["INFUSION:_MOVEMENT"] = true, ["INFUSION:_HEROISM"] = true,
	["INFUSION:_WILD_GROWTH"] = true, ["INFUSION:_SUN"] = true, ["INFUSION:_INSIDIOUS_POISON"] = true,
	["RUNE:_SHIELDING"] = true, ["RUNE:_REFLECTION_SHIELD"] = true, ["RUNE:_SHATTER_AFFLICTIONS"] = true,
	["RUNE:_TELEPORTATION"] = true, ["RUNE:_PHASE_DOOR"] = true, ["RUNE:_BLINK"] = true,
	["RUNE:_CONTROLLED_PHASE_DOOR"] = true, ["RUNE:_BITING_GALE"] = true, ["RUNE:_ACID_WAVE"] = true,
	["RUNE:_FROZEN_SPEAR"] = true, ["RUNE:_HEAT_BEAM"] = true, ["RUNE:_LIGHTNING"] = true,
	["RUNE:_MANASURGE"] = true, ["RUNE_OF_THE_RIFT"] = true, ["RUNE:_ETHEREAL"] = true,
	["RUNE:_STORMSHIELD"] = true, ["RUNE:_PRISMATIC"] = true, ["RUNE:_MIRROR_IMAGE"] = true,
	["RUNE:_DISSIPATION"] = true, ["RUNE:_SPEED"] = true, ["RUNE:_VISION"] = true,
	["RUNE:_INVISIBILITY"] = true, ["TAINT:_DEVOURER"] = true, ["TAINT:_PURGING"] = true,
	["TAINT:_TELEPATHY"] = true,
}

-- These are activation values before critical hits, outgoing damage modifiers
-- and target mitigation. Follow the actions in data/talents/misc/inscriptions.lua
-- where they differ from the legacy tooltips.
local preserves_stealth = {
	["INFUSION:_REGENERATION"]=true, ["RUNE:_TELEPORTATION"]=true,
	["RUNE:_MANASURGE"]=true, ["RUNE:_PRISMATIC"]=true,
	["RUNE:_MIRROR_IMAGE"]=true, ["TAINT:_PURGING"]=true,
}

local function getInscriptionCooldown(key, d)
	if type(d) ~= "table" then return nil end
	local cd
	if key == "RUNE:_REFLECTION_SHIELD" then
		cd = d.cd
		if not hasFiniteNum(cd) then cd = d.cooldown end
	else
		cd = d.cooldown
	end
	if hasFiniteNum(cd) and cd >= 0 then
		return cd
	end
	return nil
end

local function appendInscriptionMetadata(lines, actor, t, key, d, is_zh)
	local bonus = inscriptionBonus(actor, d)

	-- 1. Usage Speed: ONLY show when non-standard (e.g. Instant or non-100% turn speed).
	--    Never display "1 turn" (or localized equivalent) for standard 1-turn inscriptions.
	local speed_str = nil
	if t then
		local ne = safeTableGet(t, "no_energy")
		if type(ne) == "function" then
			local ok_ne, ne_res = withFakeInscriptionData(actor, d, ne, actor, t)
			ne = ok_ne and ne_res or nil
		end
		if ne == true then
			speed_str = is_zh and "瞬发" or "Instant"
		else
			local disp_spd = safeTableGet(t, "display_speed")
			if type(disp_spd) == "function" then
				local ok_ds, ds_res = withFakeInscriptionData(actor, d, disp_spd, actor, t)
				disp_spd = ok_ds and ds_res or nil
			end
			if type(disp_spd) == "string" and disp_spd ~= "" then
				local clean_ds = sanitizePlainText(disp_spd):gsub("^%s+", ""):gsub("%s+$", "")
				if clean_ds ~= "" then speed_str = clean_ds end
			else
				local get_ts = safeTableGet(actor, "getTalentSpeed")
				if type(get_ts) == "function" then
					local ok_sp, sp = withFakeInscriptionData(actor, d, get_ts, actor, t)
					if ok_sp and hasFiniteNum(sp) then
						if sp <= 0 then
							speed_str = is_zh and "瞬发" or "Instant"
						elseif math.abs(sp - 1.0) > 1e-4 then
							local pct = toInt(sp * 100 + 0.5)
							speed_str = is_zh and ("%d%% 回合"):format(pct) or ("%d%% of a turn"):format(pct)
						end
					end
				end
			end
		end
	elseif STATIC_INSTANT_INSCRIPTIONS[key] then
		speed_str = is_zh and "瞬发" or "Instant"
	end
	if speed_str then
		lines[#lines + 1] = is_zh
			and ("#6fff83#使用时间：%s#WHITE#"):format(speed_str)
			or ("#6fff83#Use Speed: %s#WHITE#"):format(speed_str)
	end

	-- 2. Range: ONLY show when the inscription targets at a range (range > 0).
	--    Never show "Range: Self" (or localized equivalent).
	local eff_range = nil
	if t then
		local tr = safeTableGet(t, "range")
		if tr ~= nil then
			local ok_r, r
			local get_tr = safeTableGet(actor, "getTalentRange")
			if type(get_tr) == "function" then
				ok_r, r = withFakeInscriptionData(actor, d, get_tr, actor, t)
			elseif type(tr) == "function" then
				ok_r, r = withFakeInscriptionData(actor, d, tr, actor, t)
			else
				ok_r, r = true, tr
			end
			if ok_r and hasFiniteNum(r) and r > 0 then
				eff_range = r
			end
		end
	else
		if key == "RUNE_OF_THE_RIFT" then
			eff_range = 6
		elseif key == "RUNE:_DISSIPATION" or key == "TAINT:_TELEPATHY" then
			eff_range = 10
		elseif key == "TAINT:_DEVOURER" then
			eff_range = 5
		elseif key == "RUNE:_BLINK" then
			if hasFiniteNum(d.range) then eff_range = math.floor(d.range + bonus + 1e-9) end
		elseif key == "RUNE:_FROZEN_SPEAR" or key == "RUNE:_HEAT_BEAM"
			or key == "RUNE:_LIGHTNING" or key == "INFUSION:_INSIDIOUS_POISON" then
			if hasFiniteNum(d.range) and d.range > 0 then eff_range = d.range end
		elseif not STATIC_KNOWN_INSCRIPTIONS[key] then
			if hasFiniteNum(d.range) and d.range > 0 then eff_range = d.range end
		end
	end
	if hasFiniteNum(eff_range) and eff_range > 0 then
		lines[#lines + 1] = is_zh
			and ("#6fff83#施放距离：%s#WHITE#"):format(formatStaticNum(eff_range))
			or ("#6fff83#Range: %s#WHITE#"):format(formatStaticNum(eff_range))
	end

	-- 3. Radius: ONLY show when radius > 0 (e.g. Biting Gale, Acid Wave, Wild Growth, Sun).
	local eff_radius = nil
	if t then
		local trd = safeTableGet(t, "radius")
		if trd ~= nil then
			local ok_rd, rd
			local get_trd = safeTableGet(actor, "getTalentRadius")
			if type(get_trd) == "function" then
				ok_rd, rd = withFakeInscriptionData(actor, d, get_trd, actor, t)
			elseif type(trd) == "function" then
				ok_rd, rd = withFakeInscriptionData(actor, d, trd, actor, t)
			else
				ok_rd, rd = true, trd
			end
			if ok_rd and hasFiniteNum(rd) and rd > 0 then
				eff_radius = rd
			end
		end
	else
		if key == "INFUSION:_WILD_GROWTH" then
			eff_radius = 5
		elseif key == "RUNE:_BITING_GALE" or key == "RUNE:_ACID_WAVE" then
			eff_radius = 6
		elseif key == "INFUSION:_SUN" then
			if hasFiniteNum(d.range) and d.range > 0 then eff_radius = d.range end
		end
	end
	if hasFiniteNum(eff_radius) and eff_radius > 0 then
		lines[#lines + 1] = is_zh
			and ("#6fff83#作用半径：%s#WHITE#"):format(formatStaticNum(eff_radius))
			or ("#6fff83#Radius: %s#WHITE#"):format(formatStaticNum(eff_radius))
	end

	-- 4. Cooldown: own clean line matching vanilla ToME4 talent display style.
	local eff_cd = nil
	if t then
		local get_cd = safeTableGet(actor, "getTalentCooldown")
		if type(get_cd) == "function" then
			local ok_cd, cd_res = withFakeInscriptionData(actor, d, get_cd, actor, t, true)
			if ok_cd and hasFiniteNum(cd_res) and cd_res >= 0 then
				eff_cd = cd_res
			end
		else
			local tcd = safeTableGet(t, "cooldown")
			if type(tcd) == "function" then
				local ok_cd, cd_res = withFakeInscriptionData(actor, d, tcd, actor, t)
				if ok_cd and hasFiniteNum(cd_res) and cd_res >= 0 then
					eff_cd = cd_res
				end
			elseif hasFiniteNum(tcd) and tcd >= 0 then
				eff_cd = tcd
			end
		end
	end
	if not hasFiniteNum(eff_cd) then
		eff_cd = getInscriptionCooldown(key, d)
	end
	if hasFiniteNum(eff_cd) and eff_cd >= 0 then
		lines[#lines + 1] = is_zh
			and ("#6fff83#冷却时间：%s#WHITE#"):format(formatStaticNum(eff_cd))
			or ("#6fff83#Cooldown: %s#WHITE#"):format(formatStaticNum(eff_cd))
	end
end

local function appendMechanics(lines, actor, key, d)
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	local bonus = inscriptionBonus(actor, d)
	local function n(field, default) return finite(d[field], default) end
	local function fnum(v) return formatStaticNum(finite(v)) end
	local power, dur = n("power") + bonus, n("dur")
	local function add(en, zh, ...)
		lines[#lines+1] = "#WHITE#" .. (is_zh and zh or en):format(...)
	end
	local function shield(amount, duration)
		return fnum(shieldAmount(actor, amount)), fnum(shieldDuration(actor, duration))
	end
	local function damPreview(dam_type, base_dam)
		local adj = projectPureDamDesc(actor, dam_type, base_dam)
		if math.abs(adj - base_dam) > 1e-4 then
			return (is_zh and "%s（修正后，原始伤害 %s）" or "%s (adjusted from %s base)"):format(formatStaticNum(adj), formatStaticNum(base_dam))
		end
		return (is_zh and "%s（角色修正前）" or "%s (before actor modifiers)"):format(formatStaticNum(base_dam))
	end
	local function damRangePreview(dam_type, base_lo, base_hi)
		local adj_lo = projectPureDamDesc(actor, dam_type, base_lo)
		local adj_hi = projectPureDamDesc(actor, dam_type, base_hi)
		if math.abs(adj_hi - base_hi) > 1e-4 then
			return (is_zh and "%s–%s（修正后，原始伤害 %s–%s）" or "%s–%s (adjusted from %s–%s base)"):format(
				formatStaticNum(adj_lo), formatStaticNum(adj_hi), formatStaticNum(base_lo), formatStaticNum(base_hi))
		end
		return (is_zh and "%s–%s（角色修正前）" or "%s–%s (before actor modifiers)"):format(
			formatStaticNum(base_lo), formatStaticNum(base_hi))
	end
	local attack = false
	local known = true
	if key == "INFUSION:_HEALING" then
		add("Heal %s life and cleanse 1 wound, 1 poison and 1 disease.", "恢复 %s 生命，清除伤口、中毒和疾病各 1 个。", fnum(n("heal")+bonus))
	elseif key == "INFUSION:_REGENERATION" then
		add("Regenerate %s life over %s turns.", "激活纹身，在 %s 回合内回复 %s 点生命值。", is_zh and fnum(dur) or fnum(n("heal")+bonus), is_zh and fnum(n("heal")+bonus) or fnum(dur))
	elseif key == "INFUSION:_WILD" then
		local what_labels = {}
		if type(d.what) == "table" then
			local raw_keys = {}
			for k, v in pairs(d.what) do
				if v and type(k) == "string" and k ~= "" then
					raw_keys[#raw_keys + 1] = k
				end
			end
			table.sort(raw_keys)
			for i = 1, #raw_keys do
				local lk = raw_keys[i]:lower()
				local lbl = is_zh and (CLEANSE_TYPE_ZH[lk] or plainField(raw_keys[i])) or (CLEANSE_TYPE_EN[lk] or plainField(raw_keys[i]))
				if lbl ~= "" then what_labels[#what_labels + 1] = lbl end
			end
		end
		if #what_labels == 1 then
			add(
				"Cures 1 random %s detrimental effect (plus matching cross-tier effect) and grants %s%% resist all for %s turns.",
				"随机解除 1 个%s负面效果，额外清除对应的跨阶效果，并使全抗提高 %s%%，持续 %s 回合。",
				what_labels[1], fnum(power), fnum(dur)
			)
		elseif #what_labels > 1 then
			add(
				"Cures 1 random %s detrimental effect of each type (plus matching cross-tier effects) and grants %s%% resist all for %s turns.",
				"随机解除%s负面效果各 1 个，额外清除对应的跨阶效果，并使全抗提高 %s%%，持续 %s 回合。",
				table.concat(what_labels, is_zh and "、" or ", "), fnum(power), fnum(dur)
			)
		else
			add(
				"Cures 1 random detrimental effect (plus matching cross-tier effect) and grants %s%% resist all for %s turns.",
				"随机解除 1 个负面效果，额外清除对应的跨阶效果，并使全抗提高 %s%%，持续 %s 回合。",
				fnum(power), fnum(dur)
			)
		end
	elseif key == "INFUSION:_PRIMAL" then
		add("Heal %s%% of damage before resistance. Shorten one random debuff by %s each turn for %s turns.", "按抗性减免前伤害的 %s%% 治疗自身。每回合随机缩短一个负面效果 %s 回合，持续 %s 回合。", fnum(n("power")+10*bonus), fnum(math.floor(n("reduce")+2*bonus+1e-9)), fnum(dur))
	elseif key == "INFUSION:_MOVEMENT" then
		add("Movement speed +%s%% and 100%% stun, pin and daze immunity for 1 game turn. Non-movement actions cancel it.", "移动速度 +%s%%，免疫震慑、定身和眩晕，持续 1 游戏回合。移动以外的行动会取消效果。", fnum(n("speed")+bonus))
	elseif key == "INFUSION:_HEROISM" then
		local max = finite(safeTableGet(actor, "max_life"))
		local factor = max > 0 and 2-math.max(0,finite(safeTableGet(actor, "life"),max))/max or 1
		local threshold = n("die_at")+30*bonus
		add("Die at -%s life for %s turns. Both increase by lost life %% (up to double), currently -%s for %s turns. Negative life becomes 1 on expiry.", "死亡线降至 -%s，持续 %s 回合。两者按已损生命比例提高，最多翻倍。当前 -%s，持续 %s 回合。结束时负生命恢复至 1。", fnum(threshold), fnum(dur), fnum(threshold*factor), fnum(math.floor(dur*factor+1e-9)))
	elseif key == "INFUSION:_WILD_GROWTH" then
		add("Vines pin for 5 turns and deal 10 + 3.6 × mindpower damage before actor modifiers (1/3 physical, 2/3 nature). Armour +%s and hardiness +%s%% for %s turns.", "藤蔓定身 5 回合，造成 10 + 3.6 × 精神强度伤害（角色修正前，1/3 物理、2/3 自然）。护甲 +%s，硬度 +%s%%，持续 %s 回合。", fnum(n("armor",50)), fnum(n("hard",30)), fnum(dur))
	elseif key == "INFUSION:_SUN" then
		local apply = rescaleSunBlind(power)
		add("Illuminate, blind (power %s) and reveal stealth (−%s) for %s turns. Power 19+ banishes magical darkness.", "照明、致盲（强度 %s）并削弱潜行（−%s），持续 %s 回合。强度达到 19 可驱散魔法黑暗。", fnum(apply), fnum(apply/2), fnum(n("turns")))
	elseif key == "INFUSION:_INSIDIOUS_POISON" then
		add("Poison bolt deals %s nature per turn for 7 turns and reduces healing by %s%%. Cleanse 1 random magical debuff.", "毒弹每回合造成 %s 自然伤害，持续 7 回合，治疗降低 %s%%。随机清除自身 1 个魔法负面效果。", damPreview("NATURE", power/7), fnum(n("heal_factor")))
	elseif key == "RUNE:_SHIELDING" then
		add("Shield absorbs %s damage for %s turns.", "护盾吸收 %s 伤害，持续 %s 回合。", shield(power,dur))
	elseif key == "RUNE:_REFLECTION_SHIELD" then
		add("Shield absorbs and reflects %s damage for %s turns.", "护盾吸收并反射 %s 伤害，持续 %s 回合。", shield(hasFiniteNum(d.power) and power or (100+5*statValue(actor,"mag")), n("dur",5)))
	elseif key == "RUNE:_SHATTER_AFFLICTIONS" then
		add("Cleanse up to 3 cross-tier effects and 1 physical, 1 mental and 1 magical debuff. Shield absorbs %s per non-cross-tier cleanse for %s turns. Cross-tier only gives no shield and 75%% shorter cooldown.", "清除最多 3 个跨阶效果，另清除物理、精神和魔法负面效果各 1 个。每个非跨阶效果提供 %s 护盾，持续 %s 回合。只清除跨阶效果时无护盾，冷却缩短 75%%。", shield(n("shield")+bonus,3))
	elseif key == "RUNE:_TELEPORTATION" then
		local dist = hasFiniteNum(d.range) and fnum(d.range + bonus) or "?"
		add("Random teleport in a range of %s, minimum distance 15.", "在 %s 格范围内随机传送，最短距离 15。", dist)
	elseif key == "RUNE:_PHASE_DOOR" or key == "RUNE:_BLINK" then
		local blink = key == "RUNE:_BLINK"
		local dist = hasFiniteNum(d.range) and fnum(blink and math.floor(d.range + bonus + 1e-9) or (d.range + bonus)) or "?"
		local head = blink
			and (is_zh and ("视野内传送至多 %s 格。"):format(dist) or ("Teleport up to %s tiles within sight."):format(dist))
			or (is_zh and ("在 %s 格范围内随机传送。"):format(dist) or ("Random teleport within %s tiles."):format(dist))
		add("%s For %s turns gain %s defense and the same percentage in all resistances and duration reduction for new debuffs.", "%s 在 %s 回合内增加 %s 闪避，并按相同百分比增加全抗、缩短新负面效果持续时间。", head, fnum(n("dur",3)), fnum(n("power") + 3*bonus))
	elseif key == "RUNE:_CONTROLLED_PHASE_DOOR" then
		local dist = hasFiniteNum(d.range) and fnum(d.range + bonus) or "?"
		add("Teleport within 3 tiles of target (range %s). Outside sight, base 35%% chance of random teleport.", "传送至 %s 格范围内目标周围 3 格。视野外有 35%% 默认概率随机传送。", dist)
	elseif key == "RUNE:_BITING_GALE" then
		attack = true
		add("Cone deals %s cold, soaks for 5 turns (−50%% stun resistance) and attempts to freeze for %s turns. No save.", "锥形造成 %s 寒冷伤害，潮湿 5 回合（震慑抗性 −50%%），尝试冻结 %s 回合。无豁免。", damPreview("COLD", power), fnum(dur))
	elseif key == "RUNE:_ACID_WAVE" then
		attack = true
		add("Cone deals %s acid and attempts to disarm for %s turns. No save.", "锥形造成 %s 酸性伤害，尝试缴械 %s 回合。无豁免。", damPreview("ACID", power), fnum(n("dur",3)))
	elseif key == "RUNE:_FROZEN_SPEAR" then
		attack = true
		add("Ice bolt deals %s cold and may freeze. Cleanse 1 random mental debuff.", "冰弹造成 %s 寒冷伤害，可能冻结。随机清除 1 个精神负面效果。", damPreview("COLD", power))
	elseif key == "RUNE:_HEAT_BEAM" then
		attack = true
		add("Beam burns for %s fire over 5 turns. Cleanse 1 random physical debuff.", "射线在 5 回合内造成 %s 火焰伤害。随机清除 1 个物理负面效果。", damPreview("FIRE", power))
	elseif key == "RUNE:_LIGHTNING" then
		attack = true
		add("Beam deals %s lightning. For 2 turns negate damage once per turn by teleporting to an adjacent tile.", "射线造成 %s 闪电伤害。接下来 2 回合每回合可传送到相邻格抵消一次伤害。", damRangePreview("LIGHTNING", power/3, power))
	elseif key == "RUNE:_MANASURGE" then
		local mana = n("mana")+bonus
		add("Restore %s mana now. Positive mana regeneration +%s%% for %s turns (%s extra total). Resting grants +0.5 mana per turn.", "立即恢复 %s 法力。正法力回复 +%s%%，持续 %s 回合（额外共 %s）。休息时每回合额外恢复 0.5 法力。", fnum(mana/20), fnum(mana), fnum(dur), fnum(math.max(0,finite(safeTableGet(actor, "mana_regen")))*mana*dur/100))
	elseif key == "RUNE_OF_THE_RIFT" then
		local rift_base = 150 + 4 * statValue(actor, "wil")
		add("Check spellpower against spell save and continuum destabilization. On success deal %s temporal damage and reduce paradox by 25. Send a surviving non-player target 4 turns into the future. Time travel immunity prevents the effect.", "法术强度对抗法术豁免和时空不稳定。成功时造成 %s 时空伤害，降低 25 紊乱值，将幸存的非玩家目标送至 4 回合后。时间旅行免疫可阻止效果。", damPreview("TEMPORAL", rift_base))
	elseif key == "RUNE:_ETHEREAL" then
		add("For 5 turns deal %s%% less damage, resist all +%s%%, move +%s%% and gain invisibility %s.", "持续 5 回合，伤害降低 %s%%，全抗 +%s%%，移动 +%s%%，隐形强度 %s。", fnum(n("reduction")*100), fnum(n("resist")+2*bonus), fnum(n("move")+bonus), fnum(math.ceil(power+bonus-1e-9)))
	elseif key == "RUNE:_STORMSHIELD" then
		add("Block up to %s hits over %s damage for %s turns.", "最多格挡 %s 次超过 %s 的伤害，持续 %s 回合。", fnum(math.ceil(n("blocks")+bonus-1e-9)), fnum(math.ceil(n("threshold")-1e-9)), fnum(dur))
	elseif key == "RUNE:_PRISMATIC" then
		local ward_parts = {}
		if type(d.wards) == "table" then
			local wkeys = {}
			for k, v in pairs(d.wards) do
				if hasFiniteNum(v) and v > 0 and type(k) == "string" and k ~= "" then
					wkeys[#wkeys + 1] = k
				end
			end
			table.sort(wkeys)
			for i = 1, #wkeys do
				local k = wkeys[i]
				local uk = k:upper()
				local v_str = fnum(d.wards[k])
				if is_zh then
					local lbl = WARD_TYPE_ZH[uk] or plainField(k)
					if lbl ~= "" then
						ward_parts[#ward_parts + 1] = ("%s %s 次"):format(lbl, v_str)
					end
				else
					local lbl = DAMTYPE_EN[uk] or plainField(k):lower()
					if lbl ~= "" then
						ward_parts[#ward_parts + 1] = ("%s %s"):format(v_str, lbl)
					end
				end
			end
		end
		if #ward_parts > 0 then
			add("Block hits by damage type for %s turns: %s.", "按伤害类型格挡攻击，持续 %s 回合：%s。", fnum(dur), table.concat(ward_parts, is_zh and "、" or ", "))
		else
			add("Block hits by damage type for %s turns.", "按伤害类型格挡攻击，持续 %s 回合。", fnum(dur))
		end
	elseif key == "RUNE:_MIRROR_IMAGE" then
		add("Summon up to 3 images for %s turns, one per randomly selected enemy. Images inherit life, resistances, armour, defense and hardiness and taunt immediately and each turn.", "随机选择敌人，在每个目标附近召唤一个镜像，最多 3 个，持续 %s 回合。继承生命、抗性、护甲、闪避和硬度，立即及每回合嘲讽。", fnum(dur))
	elseif key == "RUNE:_DISSIPATION" then
		add("Remove up to 8 beneficial magical sustains from a foe or all magical debuffs from yourself or an ally.", "移除敌人最多 8 个有益魔法维持技能，或清除自己或友方全部魔法负面效果。")
	elseif key == "RUNE:_SPEED" then
		add("Global speed +%s%% for %s turns.", "整体速度 +%s%%，持续 %s 回合。", fnum(power), fnum(dur))
	elseif key == "RUNE:_VISION" then
		local esp_raw = (type(d.esp) == "string" and d.esp ~= "") and d.esp or "humanoid"
		local esp_clean = plainField(esp_raw)
		if esp_clean == "" then esp_clean = "humanoid" end
		local esp_lbl = is_zh and (VISION_ESP_ZH[esp_raw:lower()] or VISION_ESP_ZH[esp_clean:lower()] or esp_clean) or esp_clean
		local rad = hasFiniteNum(d.range) and fnum(d.range) or "?"
		add("Map surroundings (radius %s). Detect stealth and invisibility at power %s and sense %s for %s turns.", "探明周围地形（半径 %s）。以 %s 强度侦测潜行与隐形，并感知%s，持续 %s 回合。", rad, fnum(power), esp_lbl, fnum(dur))
	elseif key == "RUNE:_INVISIBILITY" then
		add("Invisibility %s for %s turns. Deal 40%% less damage.", "隐形强度 %s，持续 %s 回合。伤害降低 40%%。", fnum(math.ceil(power-1e-9)), fnum(dur))
	elseif key == "TAINT:_DEVOURER" then
		add("Remove up to %s random effects from a foe, including physical or magical effects of either sign and any active sustains. Heal %s per removal.", "随机移除敌人最多 %s 个物理或魔法效果（含负面效果）或任意维持技能，每个恢复 %s 生命。", fnum(n("effects")), fnum(n("heal")+bonus))
	elseif key == "TAINT:_PURGING" then
		add("For %s turns cleanse 1 physical debuff each turn. Each cleanse extends purging by 1 turn.", "持续 %s 回合，每回合清除 1 个物理负面效果。每次成功延长 1 回合。", fnum(dur+bonus))
	elseif key == "TAINT:_TELEPATHY" then
		add("Take 20%% max life damage. Sense creatures for 5 turns. Mental save −10 and mindpower +35 for 10 turns.", "受到最大生命 20%% 的伤害，感知生物 5 回合。精神豁免 −10，精神强度 +35，持续 10 回合。")
	else
		known = false
	end

	-- Unknown / third-party addon inscriptions ONLY: minimal player-facing gameplay summary
	-- strictly excluding all internal keys (use_stat, use_stat_mod, use_any_stat, inc_stat, __id, what, etc.).
	if not known then
		for i = 1, #ADDON_DETAIL_FIELDS do
			local f = ADDON_DETAIL_FIELDS[i]
			local v = d[f.key]
			if not hasFiniteNum(v) and f.alias then
				v = d[f.alias]
			end
			if hasFiniteNum(v) then
				local val = f.scale and (v + bonus) or v
				if is_zh then
					lines[#lines + 1] = ("#WHITE#%s：%s%s"):format(f.zh, fnum(val), f.zh_unit or "")
				else
					lines[#lines + 1] = ("#WHITE#%s: %s"):format(f.en, fnum(val))
				end
			end
		end
		return
	end

	if preserves_stealth[key] then add("Preserves stealth.", "不会打破潜行。") end
	if key == "RUNE:_SHIELDING" or key == "RUNE:_REFLECTION_SHIELD" then
		add("Requires no active damage shield.", "已有伤害护盾时无法使用。")
	elseif key == "INFUSION:_REGENERATION" then
		add("Requires no active regeneration effect.", "已有再生效果时无法使用。")
	elseif key == "RUNE:_MANASURGE" then
		add("Requires a mana pool and no active Manasurge.", "需要法力池，法力激增期间无法使用。")
	end
	if attack then add("Other ready attack runes enter a 1-turn cooldown.", "其他可用攻击符文进入 1 回合冷却。") end
end

local function resolveInscriptionItemDisplayName(o)
	if type(o) ~= "table" then return nil end
	local raw_name = safeTableGet(o, "name")
	if type(raw_name) ~= "string" or raw_name == "" then return nil end
	local disp = _M.getSafeObjectDisplayName(o, { do_color = true, no_image = true, no_add_name = true, no_count = true })
	if type(disp) ~= "string" or disp == "" then return nil end
	local plain = sanitizePlainText(disp):gsub("^%s+", ""):gsub("%s+$", "")
	if plain == "" then return nil end
	-- Replace trailing #LAST# with explicit #WHITE# so sdl_font_draw's 1-slot saved color cannot bleed.
	local clean = sanitizeHash(disp, true):gsub("#LAST#%s*$", "")
	if not clean:find("^#") then
		clean = "#WHITE#" .. clean
	end
	return clean, plain
end

--- Build clean mobile detail description for an identified inscription scroll.
-- Uses authentic vanilla t.info(actor, t) (with actor.__inscription_data_fake cleanly
-- saved & restored inside pcall) and clean vanilla-style metadata lines (omitting standard
-- 1-turn speed and self-only range). Falls back to static descriptions only when actor
-- lacks getTalentFromId or t.info is unavailable/fails. Returns nil if unidentified.
function _M.buildStaticInscriptionDetail(actor, o, include_compare)
	if not _M.isInscriptionScroll(o) then return nil end

	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false
	local base_tal = stripSlotSuffix(o.inscription_talent)
	local d = o.inscription_data
	local t = resolveInscriptionTalent(actor, o)
	local title = resolveInscriptionLabel(actor, base_tal .. "_1", base_tal)
	if (not title or title == "") and type(o.name) == "string" and o.name ~= "" then
		title = sanitizePlainText(o.name):gsub("^%l", string.upper)
	end
	if not title or title == "" then
		title = sanitizePlainText(is_zh and "纹身/符文" or "Inscription")
	end

	local lines = {}
	local tag = getSafeTag(o)
	local full_item_name, full_item_plain = resolveInscriptionItemDisplayName(o)
	local same_as_title = (full_item_plain ~= nil and full_item_plain:lower() == title:lower())

	if full_item_name then
		if same_as_title and full_item_name:find("^#WHITE#") then
			full_item_name = "#GOLD#" .. full_item_name:sub(8)
		end
		if tag then
			lines[#lines + 1] = ("%s #ORANGE#=%s=#WHITE#"):format(full_item_name, tag)
		else
			lines[#lines + 1] = full_item_name .. "#WHITE#"
		end
	end

	if include_compare then
		local summary = _M.buildInscriptionCompareSummary(actor, o)
		if summary and summary ~= "" then
			-- Explicitly reset to #WHITE# because inner delta tags (#LIGHT_GREEN#...#LAST#)
			-- overwrite sdl_font_draw's 1-slot saved color with LIGHT_BLUE.
			lines[#lines + 1] = "#LIGHT_BLUE#" .. sanitizeHash(summary, true) .. "#WHITE#"
			lines[#lines + 1] = ""
		end
	end

	appendPublicNotices(lines, o)

	if not full_item_name then
		if tag then
			lines[#lines + 1] = ("#GOLD#%s #ORANGE#=%s=#WHITE#"):format(title, tag)
		else
			lines[#lines + 1] = "#GOLD#" .. title .. "#WHITE#"
		end
	elseif not same_as_title then
		lines[#lines + 1] = "#GOLD#" .. title .. "#WHITE#"
	end
	appendPowerSourceLines(lines, o)
	appendInscriptionMetadata(lines, actor or {}, t, base_tal, d, is_zh)

	-- Effect description body: prefer authentic vanilla t.info(actor, t) with safe
	-- __inscription_data_fake save/restore; fall back to static mechanics only if unavailable.
	local dynamic_body = nil
	if t then
		local info_fn = safeTableGet(t, "info")
		if type(info_fn) == "function" then
			local ok_i, res = withFakeInscriptionData(actor, d, info_fn, actor, t)
			if ok_i and res ~= nil then
				local s = res
				if type(s) == "table" and type(s.toString) == "function" then
					local ok_s, ts_str = pcall(s.toString, s)
					s = ok_s and ts_str or nil
				elseif type(s) ~= "string" then
					s = tostring(s)
				end
				if type(s) == "string" then
					s = s:gsub("\r\n", "\n"):gsub("\n[ \t]+", "\n"):gsub("^[ \t]+", ""):gsub("%s+$", "")
					s = sanitizeHash(s, true)
					if s ~= "" then
						dynamic_body = s
					end
				end
			end
		end
	end

	if dynamic_body then
		lines[#lines + 1] = "#WHITE#" .. dynamic_body
	else
		appendMechanics(lines, actor or {}, base_tal, d)
	end

	local raw = sanitizeHash(table.concat(lines, "\n"), true)
	if type(raw.toTString) == "function" then
		local ok, ts = pcall(raw.toTString, raw)
		if ok and type(ts) == "table" then return ts end
	end
	if type(tstring) == "function" or (type(tstring) == "table" and getmetatable(tstring) and getmetatable(tstring).__call) then
		return tstring{ raw }
	end
	return raw
end

--- Build unified compact compare summary header for wearable items OR inscription scrolls.
-- Builds labels and comparison objects from ONE indexed sequence: numbers ONLY actual
-- comparison targets and marks empty, skipped unidentified, and self slots separately.
-- For worn items (e.g. inspecting worn Ring 1 while Ring 2 is worn), shows comparison
-- against remaining identified worn targets in the same slot; returns nil when none exist.
function _M.buildCompareSummary(actor, o, worn, opts)
	if type(actor) ~= "table" or type(o) ~= "table" then return nil end
	if not _M.isObjectIdentifiedSafe(o) then return nil end

	local plan = collectWearableComparePlan(actor, o, worn, opts)
	if plan then
		if worn and #plan.targets == 0 then
			return nil
		end
		local parts = {}
		local slot_name = plan.slot_name
		local multi = (plan.max_slots > 1)
		for i = 1, #plan.entries do
			local e = plan.entries[i]
			if e.kind == "target" then
				-- Preserve safe known decorations (tags, tinkers, charges/cooldowns)
				-- so two same-name items (e.g. rings) are clearly distinguishable.
				local eq_name = sanitizePlainText(_M.getSafeObjectDisplayName(e.object, { do_color = false, no_add_name = false }))
				local slot_lbl = multi and ("%s[%d]"):format(slot_name, e.target_idx) or slot_name
				parts[#parts + 1] = ("%s %s"):format(slot_lbl, eq_name)
			elseif e.kind == "unid" then
				local eq_name = sanitizePlainText(_M.getSafeObjectDisplayName(e.object, { do_color = false, no_add_name = true }))
				parts[#parts + 1] = ("%s (%s) %s"):format(slot_name, mtr("unid, skipped", "未鉴定已跳过"), eq_name)
			elseif e.kind == "self" then
				parts[#parts + 1] = ("%s (%s)"):format(slot_name, selfLabel())
			else
				parts[#parts + 1] = ("%s %s"):format(slot_name, mtr("(empty)", "(空)"))
			end
		end
		return sanitizeHash(mtr("Compare: ", "对比：") .. table.concat(parts, mtr(" | ", " · ")), true)
	end

	if not worn and _M.isInscriptionScroll(o) then
		return _M.buildInscriptionCompareSummary(actor, o)
	end

	return nil
end

local WILD_WHAT_EN = {
	physical = "phys",
	mental = "ment",
	magical = "mag",
}

local WILD_WHAT_ZH = {
	physical = "物理",
	mental = "精神",
	magical = "魔法",
}

local SHORT_FALLBACK_FIELDS = {
	{ key = "heal",      en = "heal %s",    zh = "治疗%s",   scale = true },
	{ key = "shield",    en = "shield %s",  zh = "护盾%s",   scale = true },
	{ key = "mana",      en = "mana %s",    zh = "法力%s",   scale = true },
	{ key = "speed",     en = "speed %s%%", zh = "移速%s%%", scale = true },
	{ key = "dam",       en = "dam %s",     zh = "伤害%s",   scale = true },
	{ key = "power",     en = "power %s",   zh = "强度%s",   scale = true },
	{ key = "blocks",    en = "blk %s",     zh = "格挡%s",   scale = true },
	{ key = "resist",    en = "res %s%%",   zh = "抗性%s%%", scale = true },
	{ key = "move",      en = "move %s%%",  zh = "移动%s%%", scale = true },
	{ key = "die_at",    en = "die -%s",    zh = "死线-%s",  scale = false },
	{ key = "range",     en = "range %s",   zh = "范围%s",   scale = false },
	{ key = "effects",   en = "%s eff",     zh = "%s效果",   scale = false },
	{ key = "dur",       en = "%st",        zh = "%s回",     scale = false },
	{ key = "turns",     en = "%st",        zh = "%s回",     scale = false },
	{ key = "threshold", en = "thr %s",     zh = "阈值%s",   scale = false },
}

--- Build concise short numerical summary for an identified inscription scroll.
-- Prefers authentic vanilla t.short_info(actor, t) (with actor.__inscription_data_fake
-- cleanly saved & restored inside pcall), and falls back to static actor-scaled formatting
-- only when actor lacks getTalentFromId or t.short_info is missing/fails/empty.
-- Returns nil if unidentified or no numeric info is available. Always stripped of literal '#'.
function _M.buildInscriptionShortInfo(actor, o)
	if not _M.isInscriptionScroll(o) then return nil end
	actor = type(actor) == "table" and actor or {}

	local d = o.inscription_data
	local t = resolveInscriptionTalent(actor, o)
	if t then
		local si_fn = safeTableGet(t, "short_info")
		if type(si_fn) == "function" then
			local ok_si, res = withFakeInscriptionData(actor, d, si_fn, actor, t)
			if ok_si and res ~= nil then
				local s = res
				if type(s) == "table" and type(s.toString) == "function" then
					local ok_s, ts_str = pcall(s.toString, s)
					s = ok_s and ts_str or nil
				elseif type(s) ~= "string" then
					s = tostring(s)
				end
				if type(s) == "string" then
					local clean = sanitizePlainText(s):gsub("%c", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
					if clean ~= "" and clean ~= "--" then
						return clean
					end
				end
			end
		end
	end

	local key = stripSlotSuffix(o.inscription_talent)
	local bonus = inscriptionBonus(actor, d)
	local is_zh = (util and util.isZhHans and util.isZhHans()) and true or false

	local function durSuffix(val)
		if hasFiniteNum(val) and val > 0 then
			return is_zh and ("/%d回"):format(toInt(val)) or ("/%dt"):format(toInt(val))
		end
		return ""
	end

	local function getCd(prefer_cd_alias)
		local cd
		if prefer_cd_alias then
			cd = d.cd
			if not hasFiniteNum(cd) then cd = d.cooldown end
		else
			cd = d.cooldown
		end
		if hasFiniteNum(cd) and cd >= 0 then return toInt(cd) end
		return nil
	end

	local function withCd(body, cd)
		if cd then
			local cd_str = is_zh and ("冷却%d"):format(cd) or ("cd %d"):format(cd)
			if body and body ~= "" then
				return body .. "; " .. cd_str
			end
			return cd_str
		end
		return body
	end

	local cd = getCd(false)
	local body = nil

	if key == "INFUSION:_HEALING" then
		if hasFiniteNum(d.heal) then
			local v = toInt(d.heal + bonus)
			body = is_zh and ("治疗%d"):format(v) or ("heal %d"):format(v)
		end
	elseif key == "INFUSION:_REGENERATION" then
		if hasFiniteNum(d.heal) then
			local v = toInt(d.heal + bonus)
			if cd then
				return sanitizePlainText(is_zh and ("回复 %d; 冷却 %d"):format(v, cd) or ("heal %d; %d cd"):format(v, cd))
			end
			body = is_zh and ("回复 %d"):format(v) or ("heal %d"):format(v)
		end
	elseif key == "INFUSION:_WILD" then
		local what_str = nil
		if type(d.what) == "table" then
			local raw_keys = {}
			for k, v in pairs(d.what) do
				if v and type(k) == "string" and k ~= "" then
					raw_keys[#raw_keys + 1] = k
				end
			end
			table.sort(raw_keys)
			if #raw_keys > 0 then
				local labels = {}
				for i = 1, #raw_keys do
					local lk = raw_keys[i]:lower()
					local lbl
					if is_zh then
						lbl = WILD_WHAT_ZH[lk] or plainField(raw_keys[i])
					else
						lbl = WILD_WHAT_EN[lk] or plainField(raw_keys[i])
					end
					if lbl ~= "" then labels[#labels + 1] = lbl end
				end
				if #labels > 0 then
					what_str = table.concat(labels, "/")
				end
			end
		end
		if hasFiniteNum(d.power) then
			local p = toInt(d.power + bonus)
			local ds = durSuffix(d.dur)
			if what_str then
				body = is_zh and ("解%s 减伤%d%%%s"):format(what_str, p, ds)
					or ("cure %s %d%%%s"):format(what_str, p, ds)
			else
				body = is_zh and ("减伤%d%%%s"):format(p, ds)
					or ("res %d%%%s"):format(p, ds)
			end
		elseif what_str then
			body = is_zh and ("解%s"):format(what_str) or ("cure %s"):format(what_str)
		end
	elseif key == "INFUSION:_PRIMAL" then
		if hasFiniteNum(d.power) or hasFiniteNum(d.reduce) then
			local aff = toInt(finite(d.power) + 10 * bonus)
			local red = math.floor(finite(d.reduce) + 2 * bonus + 1e-9)
			local ds = durSuffix(d.dur)
			body = is_zh and ("吸收%d%% 减%d%s"):format(aff, red, ds)
				or ("aff %d%% -%d%s"):format(aff, red, ds)
		end
	elseif key == "INFUSION:_MOVEMENT" then
		if hasFiniteNum(d.speed) then
			local spd = toInt(d.speed + bonus)
			body = is_zh and ("%d%%移速"):format(spd) or ("%d%% speed"):format(spd)
		end
	elseif key == "INFUSION:_HEROISM" then
		if hasFiniteNum(d.die_at) then
			local die = toInt(d.die_at + 30 * bonus)
			local ds = durSuffix(d.dur)
			body = is_zh and ("死线-%d%s"):format(die, ds) or ("die -%d%s"):format(die, ds)
		end
	elseif key == "INFUSION:_WILD_GROWTH" then
		local ds = durSuffix(d.dur)
		body = is_zh and ("半径5%s"):format(ds) or ("rad 5%s"):format(ds)
	elseif key == "INFUSION:_SUN" then
		if hasFiniteNum(d.range) or hasFiniteNum(d.power) or hasFiniteNum(d.turns) then
			local apply = rescaleSunBlind(finite(d.power) + bonus)
			local ts = durSuffix(d.turns)
			local dispel = (apply >= 19) and (is_zh and " 驱暗" or "; dispel") or ""
			body = is_zh and ("半径%d 致盲%d%s%s"):format(toInt(finite(d.range)), apply, ts, dispel)
				or ("rad %d; blind %d%s%s"):format(toInt(finite(d.range)), apply, ts, dispel)
		end
	elseif key == "INFUSION:_INSIDIOUS_POISON" then
		if hasFiniteNum(d.power) or hasFiniteNum(d.heal_factor) then
			local dam = toInt(projectPureDamDesc(actor, "NATURE", finite(d.power) + bonus) / 7)
			local hf = toInt(finite(d.heal_factor))
			body = is_zh and ("自然%d/回 -%d%%治疗"):format(dam, hf)
				or ("nature %d/t, -%d%% heal"):format(dam, hf)
		end
	elseif key == "RUNE:_TELEPORTATION" then
		if hasFiniteNum(d.range) then
			local r = toInt(d.range + bonus)
			body = is_zh and ("范围%d"):format(r) or ("range %d"):format(r)
		end
	elseif key == "RUNE:_SHIELDING" then
		if hasFiniteNum(d.power) then
			local amt = toInt(shieldAmount(actor, d.power + bonus))
			local ds = hasFiniteNum(d.dur) and durSuffix(shieldDuration(actor, d.dur)) or ""
			body = is_zh and ("护盾%d%s"):format(amt, ds) or ("shield %d%s"):format(amt, ds)
		end
	elseif key == "RUNE:_REFLECTION_SHIELD" then
		local raw_pow = hasFiniteNum(d.power) and (d.power + bonus) or (100 + 5 * statValue(actor, "mag"))
		local amt = toInt(shieldAmount(actor, raw_pow))
		local dv = toInt(shieldDuration(actor, hasFiniteNum(d.dur) and d.dur or 5))
		cd = getCd(true)
		body = is_zh and ("反伤盾%d/%d回"):format(amt, dv) or ("reflect %d/%dt"):format(amt, dv)
	elseif key == "RUNE:_SHATTER_AFFLICTIONS" then
		if hasFiniteNum(d.shield) then
			local amt = toInt(shieldAmount(actor, d.shield + bonus))
			body = is_zh and ("护盾%d"):format(amt) or ("shield %d"):format(amt)
		end
	elseif key == "RUNE:_BLINK" then
		if hasFiniteNum(d.range) or hasFiniteNum(d.power) then
			local r = math.floor(finite(d.range) + bonus + 1e-9)
			local ph = toInt(finite(d.power) + 3 * bonus)
			body = is_zh and ("范围%d 相位%d"):format(r, ph) or ("range %d; phase %d"):format(r, ph)
		end
	elseif key == "RUNE:_PHASE_DOOR" then
		if hasFiniteNum(d.range) or hasFiniteNum(d.power) then
			local r = toInt(finite(d.range) + bonus)
			local base_pow = hasFiniteNum(d.power) and d.power or finite(d.range)
			local ph = toInt(base_pow + 3 * bonus)
			local dv = toInt(hasFiniteNum(d.dur) and d.dur or 3)
			body = is_zh and ("范围%d 相位%d/%d回"):format(r, ph, dv)
				or ("range %d; phase %d/%dt"):format(r, ph, dv)
		end
	elseif key == "RUNE:_CONTROLLED_PHASE_DOOR" then
		if hasFiniteNum(d.range) then
			local r = toInt(d.range + bonus)
			body = is_zh and ("范围%d"):format(r) or ("range %d"):format(r)
		end
	elseif key == "RUNE:_BITING_GALE" then
		if hasFiniteNum(d.power) then
			local dam = toInt(projectPureDamDesc(actor, "COLD", d.power + bonus))
			local ds = durSuffix(d.dur)
			body = is_zh and ("冰伤%d%s"):format(dam, ds) or ("cold %d%s"):format(dam, ds)
		end
	elseif key == "RUNE:_ACID_WAVE" then
		if hasFiniteNum(d.power) then
			local dam = toInt(projectPureDamDesc(actor, "ACID", d.power + bonus))
			local dv = toInt(hasFiniteNum(d.dur) and d.dur or 3)
			body = is_zh and ("酸伤%d/%d回"):format(dam, dv) or ("acid %d/%dt"):format(dam, dv)
		end
	elseif key == "RUNE:_FROZEN_SPEAR" then
		if hasFiniteNum(d.power) then
			local dam = toInt(projectPureDamDesc(actor, "COLD", d.power + bonus))
			body = is_zh and ("寒冰%d"):format(dam) or ("cold %d"):format(dam)
		end
	elseif key == "RUNE:_HEAT_BEAM" then
		if hasFiniteNum(d.power) then
			local dam = toInt(projectPureDamDesc(actor, "FIRE", d.power + bonus))
			body = is_zh and ("火焰%d"):format(dam) or ("fire %d"):format(dam)
		end
	elseif key == "RUNE:_LIGHTNING" then
		if hasFiniteNum(d.power) then
			local dam = toInt(projectPureDamDesc(actor, "LIGHTNING", d.power + bonus))
			body = is_zh and ("闪电%d"):format(dam) or ("lightning %d"):format(dam)
		end
	elseif key == "RUNE:_MANASURGE" then
		if hasFiniteNum(d.mana) then
			local raw_m = d.mana + bonus
			local m = toInt(raw_m)
			local inst = toInt(raw_m / 20)
			local ds = durSuffix(d.dur)
			body = is_zh and ("法力+%d %d%%%s"):format(inst, m, ds)
				or ("mana +%d, %d%%%s"):format(inst, m, ds)
		end
	elseif key == "RUNE_OF_THE_RIFT" then
		local dam = toInt(150 + 4 * statValue(actor, "wil"))
		body = is_zh and ("时空%d/4回"):format(dam) or ("temporal %d/4t"):format(dam)
	elseif key == "RUNE:_ETHEREAL" then
		if hasFiniteNum(d.power) or hasFiniteNum(d.resist) or hasFiniteNum(d.move) then
			local pow = math.ceil(finite(d.power) + 2 * bonus - 1e-9)
			local res = toInt(finite(d.resist) + 2 * bonus)
			local mv = toInt(finite(d.move) + bonus)
			body = is_zh and ("隐形%d 抗%d%% 移%d%%/5回"):format(pow, res, mv)
				or ("invis %d; res %d%%; move %d%%/5t"):format(pow, res, mv)
		end
	elseif key == "RUNE:_STORMSHIELD" then
		if hasFiniteNum(d.blocks) or hasFiniteNum(d.threshold) then
			local blk = math.ceil(finite(d.blocks) + bonus - 1e-9)
			local thr = math.ceil(finite(d.threshold) - 1e-9)
			local ds = durSuffix(d.dur)
			body = is_zh and ("格挡%d >%d%s"):format(blk, thr, ds)
				or ("blk %d >%d%s"):format(blk, thr, ds)
		end
	elseif key == "RUNE:_PRISMATIC" then
		local wards_str = nil
		if type(d.wards) == "table" then
			local wkeys = {}
			for k, v in pairs(d.wards) do
				if v and type(k) == "string" and k ~= "" then
					wkeys[#wkeys + 1] = k
				end
			end
			table.sort(wkeys)
			if #wkeys > 0 then
				local labels = {}
				for i = 1, #wkeys do
					local uk = wkeys[i]:upper()
					local lbl
					if is_zh then
						lbl = WARD_TYPE_ZH[uk] or plainField(wkeys[i])
					else
						lbl = plainField(wkeys[i]):lower()
					end
					if lbl ~= "" then labels[#labels + 1] = lbl end
				end
				if #labels > 0 then
					wards_str = table.concat(labels, "/")
				end
			end
		end
		if hasFiniteNum(d.dur) and d.dur > 0 then
			local dv = toInt(d.dur)
			if wards_str then
				body = is_zh and ("防护%d回 %s"):format(dv, wards_str)
					or ("%dt: %s"):format(dv, wards_str)
			else
				body = is_zh and ("防护%d回"):format(dv) or ("ward %dt"):format(dv)
			end
		elseif wards_str then
			body = is_zh and ("防护%s"):format(wards_str) or ("ward %s"):format(wards_str)
		end
	elseif key == "RUNE:_MIRROR_IMAGE" then
		if hasFiniteNum(d.dur) and d.dur > 0 then
			local dv = toInt(d.dur)
			body = is_zh and ("持续%d回"):format(dv) or ("dur %dt"):format(dv)
		end
	elseif key == "RUNE:_DISSIPATION" then
		body = is_zh and "驱散8" or "dispel 8"
	elseif key == "RUNE:_SPEED" then
		if hasFiniteNum(d.power) then
			local spd = toInt(d.power + bonus)
			local ds = durSuffix(d.dur)
			body = is_zh and ("提速%d%%%s"):format(spd, ds) or ("speed %d%%%s"):format(spd, ds)
		end
	elseif key == "RUNE:_VISION" then
		if hasFiniteNum(d.range) or hasFiniteNum(d.dur) then
			local esp_raw = (type(d.esp) == "string" and d.esp ~= "") and d.esp or "humanoid"
			local esp_clean = plainField(esp_raw)
			if esp_clean == "" then esp_clean = "humanoid" end
			local esp_lbl = is_zh and (VISION_ESP_ZH[esp_raw:lower()] or VISION_ESP_ZH[esp_clean:lower()] or esp_clean) or esp_clean
			local ds = durSuffix(d.dur)
			body = is_zh and ("范围%d%s %s"):format(toInt(finite(d.range)), ds, esp_lbl)
				or ("rad %d%s %s"):format(toInt(finite(d.range)), ds, esp_lbl)
		end
	elseif key == "RUNE:_INVISIBILITY" then
		if hasFiniteNum(d.power) then
			local pow = toInt(d.power + bonus)
			local ds = durSuffix(d.dur)
			body = is_zh and ("隐形%d%s"):format(pow, ds) or ("invis %d%s"):format(pow, ds)
		end
	elseif key == "TAINT:_DEVOURER" then
		if hasFiniteNum(d.effects) or hasFiniteNum(d.heal) then
			local eff = toInt(finite(d.effects))
			local hl = toInt(finite(d.heal) + bonus)
			body = is_zh and ("%d效果/治疗%d"):format(eff, hl)
				or ("%d eff / heal %d"):format(eff, hl)
		end
	elseif key == "TAINT:_PURGING" then
		if hasFiniteNum(d.dur) then
			local dv = toInt(d.dur + bonus)
			body = is_zh and ("净化%d回"):format(dv) or ("purge %dt"):format(dv)
		end
	elseif key == "TAINT:_TELEPATHY" then
		local dv = toInt(hasFiniteNum(d.dur) and d.dur or 5)
		body = is_zh and ("感应10格/%d回"):format(dv) or ("range 10/%dt"):format(dv)
	end

	-- Generic fallback for unknown / addon / DLC inscriptions (or partial data)
	if not body then
		local parts = {}
		for i = 1, #SHORT_FALLBACK_FIELDS do
			local f = SHORT_FALLBACK_FIELDS[i]
			local v = d[f.key]
			if hasFiniteNum(v) then
				local val = f.scale and (v + bonus) or v
				local fmt = is_zh and f.zh or f.en
				parts[#parts + 1] = fmt:format(formatStaticNum(val))
				if #parts >= 4 then break end
			end
		end
		if #parts > 0 then
			body = table.concat(parts, is_zh and " " or ", ")
		end
	end

	local raw = withCd(body, cd)
	if type(raw) ~= "string" or raw == "" then return nil end
	local clean = sanitizePlainText(raw)
	if clean == "" then return nil end
	return clean
end

function _M.mobileBagColumns(inven_w, dp_fn)
	local mobile_cols, mobile_direct_draw
	local icon_cap = math.max(20, math.floor(dp_fn(28)))
	local icon_col_w = math.min(math.max(28, math.floor(dp_fn(32))), math.max(24, math.floor(inven_w * 0.22)))
	mobile_direct_draw = function(item, x, y, w, h, total_w, total_h, loffset_x, loffset_y, dest_area)
		if core.display.FBOActive() and item and item.object and item.object.getEntityFinalTexture and total_h + h > loffset_y and total_h < loffset_y + dest_area.h then
			local row_clip_top = math.max(0, loffset_y - total_h)
			local row_clip_bot = math.max(0, (total_h + h) - (loffset_y + dest_area.h))
			local avail = math.min(icon_cap, math.floor((w or icon_col_w) - 4), math.floor(h - 4))
			if avail <= 0 then return 0, 0, 0, 0, row_clip_top, row_clip_bot end
			local icon_s = avail
			local pad_x = math.floor(((w or icon_col_w) - icon_s) * 0.5)
			local pad_y = math.floor((h - icon_s) * 0.5)
			local icon_top = total_h + pad_y
			local icon_bot = icon_top + icon_s
			if icon_bot > loffset_y and icon_top < loffset_y + dest_area.h then
				local clip_top = math.max(0, loffset_y - icon_top)
				local clip_bot = math.max(0, icon_bot - (loffset_y + dest_area.h))
				local draw_h = icon_s - clip_top - clip_bot
				if draw_h > 0 then
					local texture = item.object:getEntityFinalTexture(nil, icon_s, icon_s)
					if not texture then return 0, 0, 0, 0, 0, 0 end
					local draw_y = y + math.max(0, pad_y - row_clip_top)
					texture:toScreenPrecise(x + pad_x, draw_y, icon_s, draw_h, 0, 1, clip_top / icon_s, (icon_s - clip_bot) / icon_s)
				end
			end
			return icon_s, icon_s, 0, 0, row_clip_top, row_clip_bot
		end
		return 0, 0, 0, 0, 0, 0
	end
	if inven_w >= math.floor(dp_fn(190)) then
		local enc_w = math.max(36, math.min(math.floor(dp_fn(42)), math.floor(inven_w * 0.18)))
		mobile_cols = {
			{name=_t"", width={icon_col_w,"fixed"}, display_prop="object", sort="sortname", direct_draw=mobile_direct_draw},
			{name=_t"Inventory", width=100, display_prop="name", sort="sortname"},
			{name=_t"Enc.", width={enc_w,"fixed"}, display_prop="encumberance", sort="encumberance"},
		}
	else
		local narrow_icon_w = math.min(math.max(24, math.floor(dp_fn(28))), math.max(24, math.floor(inven_w * 0.22)))
		mobile_cols = {
			{name=_t"", width={narrow_icon_w,"fixed"}, display_prop="object", sort="sortname", direct_draw=mobile_direct_draw},
			{name=_t"Inventory", width=100, display_prop="name", sort="sortname"},
		}
	end
	if core and core.browser then
		mobile_cols[2].fit_text = require("mod.class.uiset.MobileMonsterInfo").truncateToPx
	end
	return mobile_cols, mobile_direct_draw
end

-- inv_tiers 1.1.0 ranks groups before ordinary equipment. Keep its
-- numeric keys local to the safe mobile rows, including negative sort order.
local function ranks(groups)
	local out = {}
	for _, group in ipairs(groups) do
		for i, id in ipairs(group) do out[id] = i end
	end
	return out
end

local types = ranks{{"gem","tinker","misc","charm","tool","lite","armor","jewelry","ammo","weapon"}}
local subtypes = ranks{
	{"torque","totem","wand"}, {"digger","misc","injector"},
	{"feet","hands","belt","cloak","heavy","massive","light","cloth","mummy","head","shield"},
	{"shot","arrow"},
	{"steamgun","sling","longbow","steamsaw","whip","mindstar","dagger","waraxe","mace","longsword",
	 "trident","greatsword","greatmaul","battleaxe","staff"},
}
local scrolls = {rune=500, infusion=400, taint=300, inscription=200}

local function quality(o)
	if o.unique then
		if o.legendary then return 8 end
		if o.godslayer then return 7 end
		return o.randart and 5 or 6
	end
	if o.rare then return 4 end
	if not o.egoed then return 0 end
	if not o.greater_ego then return 1 end
	return finite(o.greater_ego, 1) > 1 and 3 or 2
end

local function tierFields(o, known)
	-- Do not expose hidden quality, subtype or material through ordering.
	if not known then return "-", safeTableGet(o, "__transmo") and -1000000 or 0 end
	local level = hasFiniteNum(o.material_level) and o.material_level
	local kind, sub = o.type, o.subtype
	local tier, n = level or "-", level or 0
	if o.__transmo and (not level or kind == "scroll" or kind == "tinker" or kind == "gem" or sub == "salve") then
		return tier, -1000000
	end
	local q = quality(o)
	local group = kind == "scroll" and scrolls[sub] or sub == "salve" and 100
	if group then return tier, -(100000 + group + n*10 + q) end
	if kind == "gem" then return tier, -(9500 + (n+q)*10) end
	if kind == "alchemist-gem" then return tier, -(9400 + n*10 + q) end
	return tier, -(n*10000 + q*1000 + (types[kind] or 0)*100 + (subtypes[sub] or 0))
end

local function enableTiers(inv, opts)
	local addons = game and game.__mod_info and game.__mod_info.addons
	local add = addons and addons.inv_tiers
	if type(add) ~= "table" then return end
	local v = add.addon_version
	if not (add.superload and add.short_name == "inv_tiers" and type(v) == "table"
		and v[1] == 1 and v[2] == 1 and v[3] == 0 and util.isMobileUI()) then return end

	local cols = opts.columns or _M.mobileBagColumns(opts.width, util.dp)
	local width = math.max(24, math.min(math.floor(util.dp(36)), math.floor(opts.width * 0.2)))
	table.insert(cols, 2, {name="T", width={width,"fixed"}, display_prop="tier", sort="tier_sort"})
	opts.columns, opts.hide_columns = cols, false
	local old = opts.previous_bag
	inv.tier_column = old and old.tier_column or (safeConfigTome("tier_sorting") and 2 or 1)
	inv.tier_reverse = old and old.tier_reverse or false
	if not cols[inv.tier_column] then inv.tier_column = 1 end
end

-- Keep the preview on the same row object when tapping a floating header.
local function bindTierHeaders(inv)
	local list = inv.c_inven
	list.cur_col, list.sort_reverse = inv.tier_column, inv.tier_reverse
	local selectColumn = list.selectColumn
	function list:selectColumn(i, force, reverse, defer)
		if force then return selectColumn(self, i, force, reverse, defer) end
		if reverse == nil and not defer then reverse = self.cur_col == i and not self.sort_reverse end
		local row = self.list[self.sel]
		selectColumn(self, i, false, reverse, true)
		if self.list.chars then
			for index, entry in ipairs(self.list) do self.list.chars[entry.char] = index end
		end
		if defer then return end
		inv.tier_column, inv.tier_reverse = self.cur_col, self.sort_reverse
		self.prevclick, self.prevclick_item = nil, nil
		for index, entry in ipairs(self.list) do
			if entry == row then
				self.sel, self.prev_sel = index, index
				local bottom = index * self.row_height
				local top = bottom - self.row_height
				self.scrollbar.pos = math.min(top, math.max(self.scrollbar.pos, bottom + self.max_h_columns - self.h))
				self.scroll_inertia, self._last_display_offset_y = 0, nil
				self:onSelect()
				break
			end
		end
	end
end

-- Inventory:generateList expands #INSCRIPTION# through Object:getName before
-- item_name_decorator runs. Build the same rows locally so filtering, sorting
-- and selection retain the original objects without patching their methods.
local function generateMobileList(self, no_update)
	if self.on_before_generate_list then self.on_before_generate_list(self) end
	self:updateTabFilter()
	local list = {chars={}}
	self.inven_list = list
	for index, o in ipairs(self.inven) do
		if (not self.filter or self.filter(o)) and (not self.tab_filter or self.tab_filter(o)) then
			local id = #list + 1
			local char = self:makeKeyChar(id)
			local weight = 0
			o:forAllStack(function(unit) weight = weight + unit.encumber end)
			local known = _M.isObjectIdentifiedSafe(o)
			local name, sort_base
			if not known then
				local base = _M.getSafeObjectDisplayName(o)
				sort_base = base
				name = base
				local qty = getSafeStackCount(o)
				if qty > 1 then
					name = ("%s x%d"):format(name, qty)
				end
				local tag = getSafeTag(o)
				if tag then
					local tag_tok = ("=%s="):format(tag)
					if not name:find(tag_tok, 1, true) then
						name = name .. (" #ORANGE#%s#LAST#"):format(tag_tok)
					end
				end
			elseif o.inscription_talent then
				local safe_gn, cand = isSafeForGetName(o, { no_add_name = true })
				local base
				if safe_gn and type(o.getName) == "function" then
					base = sanitizeHash(o:getName{no_add_name=true}, true)
				else
					base = fallbackSafeBaseName(o, cand)
				end
				sort_base = base
				local stat_actor = self.stat_actor or self.actor or (type(game) == "table" and game.player)
				local short = _M.buildInscriptionShortInfo(stat_actor, o)
				if type(short) == "string" and short ~= "" then
					name = base .. (" (%s)"):format(sanitizePlainText(short))
				else
					name = base
				end
				local tag = getSafeTag(o)
				if tag then
					local tag_tok = ("=%s="):format(tag)
					if not name:find(tag_tok, 1, true) then
						name = name .. (" #ORANGE#%s#LAST#"):format(tag_tok)
					end
				end
			else
				local safe_gn, cand = isSafeForGetName(o, { no_add_name = false })
				if safe_gn and type(o.getName) == "function" then
					name = sanitizeHash(o:getName(), true)
				else
					name = fallbackSafeBaseName(o, cand)
				end
				sort_base = name
			end
			local cat = sanitizePlainText(known and _t(o.subtype, "entity subtype") or mtr("Unknown", "未知"))
			list[id] = {
				id=id, char=char, object=o, inven=self.actor.INVEN_INVEN, item=index,
				name=self.item_name_decorator and self.item_name_decorator(o, name) or name,
				sortname=sort_base:toString():removeColorCodes(), special_bg=self.special_bg,
				color=known and o:getDisplayColor() or {255,255,255},
				cat=cat,
				encumberance=weight,
			}
			if self.tier_column then list[id].tier, list[id].tier_sort = tierFields(o, known) end
			list.chars[char] = id
		end
	end
	if not no_update then
		if self.tier_column and not self.c_inven._tier_headers then
			bindTierHeaders(self)
			self.c_inven._tier_headers = true
		end
		self.c_inven:setList(list)
		if self._last_x then self:display(self._last_x, self._mobile_last_y or 0, 0, self._last_ox, self._last_oy) end
	end
end

function _M.newMobileInventory(opts)
	local Inventory = require "engine.ui.Inventory"
	if not Inventory.castAs then return Inventory.new(opts) end
	-- Install the override before init constructs the first list.
	local inventory = Inventory.castAs{
		__ATOMIC = true,
		generateList = generateMobileList,
		stat_actor = type(opts) == "table" and opts.stat_actor or nil,
	}
	-- Inventory stores its last Y at module scope, shared between shop and bag.
	function inventory:display(x, y, ...)
		self._mobile_last_y = y
		return Inventory.display(self, x, y, ...)
	end
	if opts.inventory_tiers then enableTiers(inventory, opts) end
	inventory:init(opts)
	return inventory
end

-- Only generic base categories are public for unidentified objects.
local public_types = {
	weapon=true, armor=true, ammo=true, gem=true, scroll=true, jewelry=true,
	tool=true, misc=true, lite=true, potion=true, wand=true, staff=true,
}

function _M.mobileItemMetadata(o, identified)
	local category = mtr("Unknown", "未知")
	if identified and type(o.subtype) == "string" then
		category = _t(o.subtype, "entity subtype")
	elseif type(o.type) == "string" and (identified or public_types[o.type]) then
		category = _t(o.type, "entity type")
	end
	category = sanitizePlainText(category)
	local parts = { mtr("Category", "分类") .. ": " .. category }
	local unit = o.encumber
	if type(unit) == "number" and unit >= 0 and unit < math.huge then
		parts[#parts+1] = weightLabel() .. ": " .. unit
		-- Object:forAllStack includes the base object once. Stacked units
		-- can differ in weight, so never multiply by the stack count.
		if type(o.stacked) == "table" and #o.stacked > 0 then
			local total = unit
			for _, so in ipairs(o.stacked) do
				local weight = type(so) == "table" and so.encumber
				if type(weight) ~= "number" or not (weight >= 0 and weight < math.huge) then
					total = nil
					break
				end
				total = total + weight
			end
			if total then parts[#parts+1] = mtr("Total", "总重") .. ": " .. total end
		end
	end
	return sanitizePlainText(table.concat(parts, " | "))
end

--- Prepend a colored compare summary header cleanly above a desc (tstring or string).
function _M.prependCompareSummary(desc, summary)
	if not desc or type(summary) ~= "string" or summary == "" then
		return desc
	end
	local safe_summary = sanitizeHash(summary, true)
	if safe_summary == "" then
		return desc
	end
	local close_tag = safe_summary:find("#", 1, true) and "#WHITE#" or "#LAST#"
	if type(desc) == "table" and type(desc.merge) == "function" then
		local raw_hdr = ("#LIGHT_BLUE#%s%s\n"):format(safe_summary, close_tag)
		local hdr = nil
		if type(raw_hdr.toTString) == "function" then
			local ok, ts = pcall(raw_hdr.toTString, raw_hdr)
			if ok and type(ts) == "table" and type(ts.merge) == "function" then
				hdr = ts
			end
		end
		if not hdr and (type(tstring) == "function" or (type(tstring) == "table" and getmetatable(tstring) and getmetatable(tstring).__call)) then
			hdr = tstring{ "#LIGHT_BLUE#", safe_summary, close_tag, true }
		end
		if hdr and type(hdr.merge) == "function" then
			hdr:merge(desc)
			return hdr
		end
	elseif type(desc) == "string" then
		return ("#LIGHT_BLUE#%s%s\n%s"):format(safe_summary, close_tag, sanitizeHash(desc, true))
	end
	return desc
end

return _M
