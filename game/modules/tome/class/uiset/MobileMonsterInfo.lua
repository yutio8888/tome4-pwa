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

local ok_dt, DamageType = pcall(require, "engine.DamageType")
if not ok_dt then DamageType = nil end

--- Shared tactical data extraction and formatting helpers for Mobile
-- monster inspection (MobileInspectCard and mobile CharacterSheet).
-- Strict invariants:
--   - Tactical summaries and visibility checks never roll for status or sight.
--     Inspected anomaly and trap descriptions use their native random rolls.
--   - Strict vanilla information boundary (never exposes enemy talents_cd;
--     never passes force_id = true on unidentified gear; respects hide_level_tooltip).
--   - Incompatible shield types are never summed together.
-- @module mod.class.uiset.MobileMonsterInfo
local _M = {}

local function mtr(en, zh)
	local s = (_t and _t(en)) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end
_M.mtr = mtr

local function safeCall(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, r1, r2, r3 = pcall(fn, ...)
	if not ok then return nil end
	return r1, r2, r3
end

local function actorAttr(actor, key)
	if type(actor) ~= "table" then return nil end
	if type(actor.attr) == "function" then
		local v = safeCall(actor.attr, actor, key)
		if v ~= nil and v ~= false and v ~= 0 then return v end
		return nil
	end
	local v = actor[key]
	if v ~= nil and v ~= false and v ~= 0 then return v end
	return nil
end

local function actorAttrNum(actor, key)
	local v = actorAttr(actor, key)
	if type(v) == "number" then return v end
	if v == true then return 1 end
	return 0
end

local function actorHasEffect(actor, eff_id)
	if type(actor) ~= "table" or not eff_id then return nil end
	if type(actor.hasEffect) == "function" then
		local r = safeCall(actor.hasEffect, actor, eff_id)
		if r then return r end
	end
	if type(actor.tmp) == "table" then
		return actor.tmp[eff_id]
	end
	return nil
end

local function resolveEffectId(actor, key)
	if type(actor) == "table" and actor[key] then return actor[key] end
	return key
end

-- Share the comparison scanner so a literal hash cannot swallow a following tag.
local ok_compare, MobileCompare = pcall(require, "mod.class.uiset.MobileCompare")
if not ok_compare then MobileCompare = require "class.uiset.MobileCompare" end
local safeMarkup = MobileCompare.sanitizeMarkup
_M.sanitizeMarkup = safeMarkup
_M.stripColorCodes = MobileCompare.sanitizePlainText

local function estimateCharWidth(b)
	if b >= 0xE0 then return 13 end
	if b >= 0xC0 then return 10 end
	return 7
end

local function measurePlainPx(plain, font)
	if plain == "" then return 0 end
	if font and type(font.size) == "function" then
		local ok, w = pcall(font.size, font, plain)
		if ok and type(w) == "number" and w >= 0 then return w end
	end
	local px = 0
	local i, n = 1, #plain
	while i <= n do
		local b = plain:byte(i)
		local clen = 1
		if b >= 0xF0 then clen = 4
		elseif b >= 0xE0 then clen = 3
		elseif b >= 0xC0 then clen = 2
		end
		px = px + estimateCharWidth(b)
		i = i + clen
	end
	return px
end

--- Pixel-measured UTF-8 truncation that respects codepoint boundaries and preserves
-- color tags without splitting tags or multibyte characters.
function _M.truncateToPx(text, max_px, font)
	if type(text) ~= "string" then return "" end
	if type(max_px) ~= "number" or max_px <= 0 then return "" end

	local plain_full = _M.stripColorCodes(text)
	if measurePlainPx(plain_full, font) <= max_px then
		return text
	end

	local ellipsis = "..."
	local ell_px = measurePlainPx(ellipsis, font)
	if max_px <= ell_px then
		return ""
	end
	local budget = max_px - ell_px

	local out = {}
	local plain_parts = {}
	local has_color = false
	local i, n = 1, #text

	while i <= n do
		local b = text:byte(i)
		if b == 35 then -- '#'
			local close_idx = text:find("#", i + 1, true)
			if close_idx then
				local tag = text:sub(i, close_idx)
				out[#out + 1] = tag
				has_color = true
				i = close_idx + 1
			else
				local next_plain = table.concat(plain_parts) .. "#"
				if measurePlainPx(next_plain, font) > budget then break end
				plain_parts[#plain_parts + 1] = "#"
				out[#out + 1] = "#"
				i = i + 1
			end
		elseif b >= 0x80 and b <= 0xBF then
			-- Skip orphan continuation byte defensively
			i = i + 1
		else
			local clen = 1
			if b >= 0xF0 then clen = 4
			elseif b >= 0xE0 then clen = 3
			elseif b >= 0xC0 then clen = 2
			end
			local next_end = math.min(n, i + clen - 1)
			local ch = text:sub(i, next_end)
			local next_plain = table.concat(plain_parts) .. ch
			if measurePlainPx(next_plain, font) > budget then
				break
			end
			plain_parts[#plain_parts + 1] = ch
			out[#out + 1] = ch
			i = next_end + 1
		end
	end

	local res = table.concat(out) .. ellipsis
	if has_color then
		res = res .. "#LAST#"
	end
	return res
end

local function isCallable(v)
	local tv = type(v)
	if tv == "function" then return true end
	if tv == "table" or tv == "userdata" then
		local mt = getmetatable(v)
		return type(mt) == "table" and type(mt.__call) == "function"
	end
	return false
end

--- Observation-only strictly zero-RNG visibility check mirroring Actor:canSeeNoCache order:
-- cached entry -> ESP -> Shadow Senses -> blind -> deterministic concealment distance ->
-- fail closed false for uncached invisible/stealth -> true.
-- Never calls Actor:canSeeNoCache(), Combat:checkHitOld(), or rng.percent().
local function canSeeActorZeroRngImpl(player, actor, allow_mock_fallback)
	if type(actor) ~= "table" or actor.dead then return false end
	if type(player) ~= "table" then return false end
	if allow_mock_fallback and not isCallable(player.canSee) then return false end

	-- 1. Cached entry in player.can_see_cache[actor]["nil/nil"]
	if type(player.can_see_cache) == "table" then
		local cache_actor = player.can_see_cache[actor]
		if type(cache_actor) == "table" then
			local slot = cache_actor["nil/nil"]
			if type(slot) == "table" and slot[1] ~= nil then
				return slot[1] and true or false
			end
		end
	end

	-- Lightweight test mock player (no canSeeNoCache and no concealment/stealth/invisible/blind):
	-- preserve test double semantics while guaranteeing 0 RNG on all real Actors and stealth/invis targets.
	if allow_mock_fallback then
		local has_real_actor_vis = (type(player.canSeeNoCache) == "function")
			or (type(player.can_see_cache) == "table")
			or (actor ~= player and (actorAttr(actor, "invisible") or actorAttr(actor, "stealth") or actorAttr(actor, "concealment")))
			or actorAttr(player, "blind")
		if not has_real_actor_vis then
			local ok, vis = pcall(player.canSee, player, actor)
			return (ok and vis) and true or false
		end
	end

	-- 2. ESP against actors (Actor.lua:7525-7540)
	if actor.__is_actor then
		if type(player.esp_all) == "number" and player.esp_all > 0 then
			return true
		end
		if type(player.esp) == "table" then
			local esp = player.esp
			local t = tostring(rawget(actor, "type") or "???")
			local st = tostring(rawget(actor, "subtype") or "???")
			if type(esp[t]) == "number" and esp[t] > 0 then return true end
			local full = t .. "/" .. st
			if type(esp[full]) == "number" and esp[full] > 0 then return true end
		end
	end

	-- 3. Shadow Senses (Actor.lua:7542-7544)
	if actor.is_doomed_shadow and type(player.knowTalent) == "function" and player.T_SHADOW_SENSES then
		if safeCall(player.knowTalent, player, player.T_SHADOW_SENSES) then
			return true
		end
	end

	-- 4. Blindness (Actor.lua:7547-7550)
	if actorAttr(player, "blind") then
		return false
	end

	-- 5. Deterministic concealment distance (Actor.lua:7553-7558)
	if actor ~= player then
		local conc = actorAttr(actor, "concealment")
		if type(conc) == "number" then
			if not (player.x and player.y and actor.x and actor.y) then
				return false
			end
			local dist = nil
			if type(core) == "table" and core.fov and type(core.fov.distance) == "function" then
				dist = safeCall(core.fov.distance, player.x, player.y, actor.x, actor.y)
			end
			if type(dist) ~= "number" then
				dist = math.max(math.abs(player.x - actor.x), math.abs(player.y - actor.y))
			end
			if dist > conc then
				return false
			end
		end
	end

	-- 6. Uncached invisible or stealth targets: fail closed (never roll checkHitOld / rng.percent!)
	if actor ~= player then
		if actorAttr(actor, "invisible") or actorAttr(actor, "stealth") then
			return false
		end
	end

	return true
end

function _M.canSeeActorZeroRng(player, actor)
	return canSeeActorZeroRngImpl(player, actor, true)
end

--- Temporarily shadow actor.canSee with the strict zero-RNG, zero-cache-mutation
-- observer for the duration of pcall(fn), then unconditionally restore rawget(actor, "canSee").
local function withZeroRngCanSee(actor, fn)
	if type(fn) ~= "function" then return nil end
	if type(actor) ~= "table" then
		return safeCall(fn)
	end
	-- ActorTalents:callTalent pushes stacks and overwrites __talent_running
	-- even for a read-only Resonant Focus bonus. Never share those stacks.
	local previous_temp = rawget(actor, "_temp_data")
	local running = rawget(actor, "__talent_running")
	local temp = {}
	for k, v in pairs(actor._temp_data or {}) do
		if k == "current_talent" or k == "current_talent_mode" then
			temp[k] = {unpack(v)}
		else
			temp[k] = v
		end
	end
	rawset(actor, "_temp_data", temp)
	local prev_can_see = rawget(actor, "canSee")
	local installed = false
	if isCallable(actor.canSee) then
		rawset(actor, "canSee", function(self_a, target_a)
			return canSeeActorZeroRngImpl(self_a, target_a, false)
		end)
		installed = true
	end
	local ok, r1, r2, r3 = pcall(fn)
	rawset(actor, "_temp_data", previous_temp)
	rawset(actor, "__talent_running", running)
	if installed then
		rawset(actor, "canSee", prev_can_see)
	end
	if not ok then return nil end
	return r1, r2, r3
end
_M.withZeroRngCanSee = withZeroRngCanSee

-- Project mutable actor state without invoking Entity:clone (which allocates
-- identities and can run gameplay callbacks). Keep shared engine definitions,
-- map entities and rendering handles outside the traversal.
local function sheetCopy(value, seen)
	if type(value) ~= "table" then return value end
	if seen[value] then return seen[value] end
	local copy = {}
	seen[value] = copy
	for key, child in pairs(value) do
		local class = type(child) == "table" and rawget(child, "__CLASSNAME")
		if not class or class == "mod.class.Object" then
			copy[key] = sheetCopy(child, seen)
		end
	end
	local mt = getmetatable(value)
	if type(mt) == "table" then setmetatable(copy, mt) end
	return copy
end

local privateSheetFields = {inven=true, object_talent_data=true, inscriptions=true, inscriptions_data=true}

function _M.sheetActorView(actor, can_cd, methods)
	if type(actor) ~= "table" then return end
	local view = {}
	local seen = {[actor] = view}
	for key, value in pairs(actor) do
		if type(value) ~= "table" and not (methods and type(value) == "function") then view[key] = value end
	end
	for _, key in ipairs{
		"talents", "talents_types", "talents_types_mastery", "turn_procs",
		"sustain_talents", "tmp", "inven", "inscriptions", "inscriptions_data",
		"stats", "inc_stats", "combat", "resists", "resists_cap", "resists_pen",
		"inc_damage", "damage_affinity", "flat_damage_armor", "on_melee_hit",
		"melee_project", "ranged_project", "esp", "descriptor", "_temp_data",
	} do
		if not methods or not privateSheetFields[key] then view[key] = sheetCopy(actor[key], seen) end
	end
	view.talents_cd = can_cd and sheetCopy(actor.talents_cd, seen) or {}
	view.talents = view.talents or {}
	view.turn_procs = view.turn_procs or {}
	view.__inscription_data_fake = false
	view.canBe = function() error("Status rolls are unavailable during inspection") end
	view.canSee = function(_, target) return canSeeActorZeroRngImpl(actor, target, false) end
	-- Lazily detach additional addon state. The shared definition registries
	-- are immutable inputs. Only the selected talent is copied for its callback.
	return setmetatable(view, {__index = function(self, key)
		if methods and (privateSheetFields[key] or key == "summoner" and rawget(actor, key)) then error("Private inspection data") end
		local v = actor[key]
		if methods and type(v) == "function" then
			-- Do not call an instance override through a copied receiver.
			if v ~= methods[key] then error("Non-class inspection method") end
			return v
		end
		if methods and type(v) == "table" and rawget(v, "__CLASSNAME") then
			error("External entity during inspection")
		end
		if type(v) ~= "table" or rawget(v, "__CLASSNAME")
			or type(key) == "string" and key:match("_def$") then return v end
		local copy = sheetCopy(v, seen)
		rawset(self, key, copy)
		return copy
	end})
end

local function unavailableField()
	error("Unavailable inspection field")
end

-- Guard synchronous callbacks by default. Only verified inspection formulas
-- below can borrow the engine RNG. Always restore bindings, never rewind rolls.
local function sheetCall(fn, ...)
	local previous = rawget(_G, "rng")
	local format, random, seed = string.format, math.random, math.randomseed
	rawset(_G, "rng", false)
	math.random, math.randomseed = unavailableField, unavailableField
	local ok, value = pcall(fn, ...)
	string.format, math.random, math.randomseed = format, random, seed
	rawset(_G, "rng", previous)
	if ok then return value end
end

function _M.sheetTalentDescription(actor, talent)
	if not talent or type(actor.getTalentFullDescription) ~= "function" then return end
	local view = _M.sheetActorView(actor)
	return withZeroRngCanSee(view, function()
		return sheetCall(view.getTalentFullDescription, view, sheetCopy(talent, {}))
	end)
end

-- Only evaluate stock, level-based formulas. A copied actor still has access
-- to inventory, effects and other talents, and a callback's original environment
-- can reach game or rng. Give fresh copies of the functions neither.
local function levelFormula(fn, env)
	local source = debug.getinfo(fn, "S").source
	assert(source:match("^@/data/talents/") or source:match("^@game/modules/tome/data/talents/"))
	assert(not debug.getupvalue(fn, 1))
	return setfenv(assert(loadstring(string.dump(fn))), env)
end

local function engineMethod(fn, path)
	if type(fn) ~= "function" then return false end
	local source = debug.getinfo(fn, "S").source
	local root = path:match("^/data/") and "@game/modules/tome" or "@game/engines/default"
	return source == "@" .. path or source == root .. path
end

local function scriptDigest(path, limit)
	local file = fs.open(path, "r")
	if not file then return false end
	local ok, bytes = pcall(file.read, file, limit or 8192)
	file:close()
	return ok and bytes and require("md5").sumhexa(bytes)
end

-- Both reviewed chn-mod helpers wrap info at lines 5-23 with one func
-- upvalue. Their formatting differs, but the registration superload is identical.
local talentSuperload = "f97afa6ebc976b3d9a9771d3368c1a19"
local helperSuperloads = {
	["e96c0652ee96ce4eded78c7936fcb361"] = talentSuperload, -- 0.3.22
	["2c20fb258b9101750e5204b0900b1260"] = talentSuperload, -- 0.3.24
}

-- The overload mounts at the VFS root. Never run replaceFormat here: it
-- temporarily replaces string.format. Pass only its input to levelFormula.
local function originalInfo(info)
	local meta = debug.getinfo(info, "Su")
	if meta.source ~= "@/engine/i18nhelper.lua" then return info end
	if meta.linedefined ~= 5 or meta.lastlinedefined ~= 23 or meta.nups ~= 1 then return end
	local key, fn = debug.getupvalue(info, 1)
	if key ~= "func" or type(fn) ~= "function" then return end
	local expected = helperSuperloads[scriptDigest("/engine/i18nhelper.lua")]
	if not expected or scriptDigest("/mod/addons/chn-mod/superload/engine/interface/ActorTalents.lua") ~= expected then return end
	return fn
end

local function levelDescription(item)
	local talents = package.loaded["engine.interface.ActorTalents"]
	local combat = package.loaded["mod.class.interface.Combat"]
	local def = rawget(talents.talents_def, item.id)
	if not def or not rawequal(def, item.talent) or item.is_inscription or rawget(def, "is_object_use") then return end
	local category = rawget(def, "type")
	local group = type(category) == "table" and rawget(category, 1)
	if type(group) ~= "string" or group:match("/objects$") or group:match("^inscriptions/") then return end

	-- ActorTalents:newTalent wraps info for indentation and constant strings.
	-- Handle the outer engine closures before checking the original provider.
	local info = rawget(def, "info")
	for i = 1, 2 do
		if not engineMethod(info, "/engine/interface/ActorTalents.lua") then break end
		local key, value = debug.getupvalue(info, 1)
		if key ~= "info" and key ~= "infostr" then return end
		info = value
	end
	if type(info) == "string" then return info end
	if type(info) ~= "function" then return end
	info = originalInfo(info)
	if not info then return end

	local env = setmetatable({
		_t = _t, type = type, tonumber = tonumber, tostring = tostring,
		math = {min=math.min, max=math.max, floor=math.floor, ceil=math.ceil, sqrt=math.sqrt, abs=math.abs},
	}, {__index=unavailableField})
	local t = setmetatable({id=item.id, name=item.name, mode=item.mode}, {__index=function(self, key)
		local value = rawget(def, key)
		if type(value) == "function" then
			value = levelFormula(value, env)
		elseif key ~= "range" and key ~= "radius" and key ~= "points" then
			error("Unavailable talent field")
		elseif value ~= nil and type(value) ~= "number" then
			error("Expected a numeric talent field")
		end
		rawset(self, key, value)
		return value
	end})
	local view = setmetatable({
		getTalentLevel = function(_, talent)
			assert(talent == t or talent == item.id)
			return item.eff_level
		end,
		getTalentLevelRaw = function(_, talent)
			assert(talent == t or talent == item.id)
			return item.raw_level
		end,
	}, {__index=function(self, key)
		-- Use the engine's pure arithmetic, not actor overrides or addon hooks.
		local fn
		if key == "getTalentRange" or key == "getTalentRadius" then
			fn = rawget(talents, key)
			assert(engineMethod(fn, "/engine/interface/ActorTalents.lua"))
		elseif key == "combatTalentScale" or key == "combatTalentLimit" or key == "combatTalentWeaponDamage"
			or key == "combatScale" or key == "combatLimit" then
			fn = rawget(combat, key)
			local source = debug.getinfo(fn, "S").source
			assert(source == "@/mod/class/interface/Combat.lua" or source == "@game/modules/tome/class/interface/Combat.lua")
		else
			unavailableField()
		end
		rawset(self, key, fn)
		return fn
	end})
	return levelFormula(info, env)(view, t)
end

local function stockTalentFunction(fn)
	local src = debug.getinfo(fn, "S").source
	return src:match("^@/data/talents/") or src:match("^@game/modules/tome/data/talents/")
end

-- Rebuild the module's reverse-argument aliases on the detached definition.
-- A matching source alone does not establish which method was captured.
local function inspectionMethod(def, key, fn, env)
	-- Archery registers its shared range function outside the talent environment.
	-- Check both the exported identity and the original registration alias.
	if key == "range" and fn == rawget(env, "archery_range") then
		local archery = package.loaded["mod.class.interface.Archery"]
		local alias = rawget(def, "_range")
		if not archery or fn ~= rawget(archery, "archery_range")
			or debug.getinfo(fn, "S").source ~= "@/mod/class/interface/Archery.lua"
			or not engineMethod(alias, "/data/talents.lua") or getfenv(alias) ~= env
			or debug.getinfo(alias, "u").nups ~= 1 then return unavailableField end
		local up, method = debug.getupvalue(alias, 1)
		return up == "e" and method == fn and fn or unavailableField
	end
	if getfenv(fn) ~= env then return unavailableField end
	local name = type(key) == "string" and key:match("^_(.+)$")
	if not name then return stockTalentFunction(fn) and fn or unavailableField end
	if not engineMethod(fn, "/data/talents.lua") or debug.getinfo(fn, "u").nups ~= 1 then return unavailableField end
	local up, method = debug.getupvalue(fn, 1)
	if up ~= "e" or type(method) ~= "function" or method ~= rawget(def, name)
		or not stockTalentFunction(method) or getfenv(method) ~= env then return unavailableField end
	return function(t, self, ...) return method(self, t, ...) end
end

-- Project only the first equipped item of slots used by stock formulas.
-- Never traverse the pack, invoke item methods, or retain item metatables.
local equipmentSlots = {
	"MAINHAND", "OFFHAND", "BODY", "QUIVER", "PSIONIC_FOCUS",
	"QS_MAINHAND", "QS_OFFHAND", "QS_QUIVER", "QS_PSIONIC_FOCUS",
}
local gearFields = {"type", "subtype", "archery", "archery_kind", "archery_ammo", "double_weapon",
	"twohanded", "shield_normal_combat", "material_level"}
local combatFields = {"dam", "damrange", "physspeed", "talented", "range", "atk", "apr", "physcrit",
	"no_offhand_penalty", "block", "capacity", "spellplated", "reflective", "bloodruned"}

local textMechanics = {type=true, subtype=true, archery=true, archery_kind=true, archery_ammo=true, talented=true}
local function mechanics(source, fields)
	local copy = {}
	for _, key in ipairs(fields) do
		local v = rawget(source, key)
		if v ~= nil and type(v) ~= "boolean" and type(v) ~= "number"
			and not (textMechanics[key] and type(v) == "string") then unavailableField() end
		copy[key] = v
	end
	return copy
end

-- Psychometry only needs the material and three power flags of worn items.
local function wornSources(actor, class)
	local worn = {}
	for id, slot in next, rawget(actor, "inven") do
		if id ~= class.INVEN_INVEN and rawget(slot, "worn") then
			local items = {worn=true}
			worn[id] = items
			while true do
				local o = rawget(slot, #items + 1)
				if not o then break end
				local item = mechanics(o, {"material_level"})
				local source = rawget(o, "power_source")
				if source then item.power_source = mechanics(source, {"nature", "psionic", "antimagic"}) end
				items[#items + 1] = item
			end
		end
	end
	return worn
end

-- Price flags consult only numeric properties and flat bonus maps. Resolve
-- those lazily on a detached receiver without invoking any item callbacks.
local function priceFields(source)
	return setmetatable({}, {__index=function(_, key)
		local value = rawget(source, key)
		if value == nil or type(value) == "number" or type(value) == "boolean" then return value end
		if type(value) ~= "table" then unavailableField() end
		local values = {}
		for k, v in next, value do
			if type(k) ~= "number" and type(k) ~= "string" or type(v) ~= "number" and type(v) ~= "boolean" then unavailableField() end
			values[k] = v
		end
		return values
	end})
end

local function headSlot(actor, class)
	if not class.INVEN_HEAD or actor.getInven ~= class.getInven or class.INVEN_HEAD == class.INVEN_INVEN then unavailableField() end
	local slot = rawget(rawget(actor, "inven"), class.INVEN_HEAD)
	if not slot then return end
	if not rawget(slot, "worn") then unavailableField() end
	local o = rawget(slot, 1)
	if not o then return {} end
	local object = package.loaded["mod.class.Object"]
	local mt = getmetatable(o)
	if type(mt) ~= "table" or rawget(mt, "__index") ~= object then unavailableField() end
	local flags, rank = object.getPriceFlags, object.getPowerRank
	if not engineMethod(flags, "/mod/class/Object.lua") or not engineMethod(rank, "/mod/class/Object.lua")
		or rawget(o, "getPriceFlags") or rawget(o, "getPowerRank") or rawget(o, "attr") then unavailableField() end
	local data = mechanics(o, {"greater_ego"})
	for _, key in ipairs{"godslayer", "legendary", "unique", "egoed", "rare"} do data[key] = not not rawget(o, key) end
	for _, key in ipairs{"carrier", "wielder", "combat"} do
		local source = rawget(o, key)
		if source then data[key] = priceFields(source) end
	end
	local price, power = flags(data), rank(data)
	local item = mechanics(o, {"material_level", "skullcracker_mult", "metallic"})
	item.getPriceFlags = function() return price end
	item.getPowerRank = function() return power end
	item.attr = function(self, key) if key == "metallic" then return self.metallic and self.metallic ~= 0 end end
	return {item}
end

local function equipmentReader(actor, class, head)
	local slots = {}
	return function(_, which)
		if head and which == class.INVEN_HEAD and actor.INVEN_HEAD == which then return headSlot(actor, class) end
		if actor.getInven ~= class.getInven then unavailableField() end
		local id, quickset
		for _, name in ipairs(equipmentSlots) do
			local index = class["INVEN_"..name]
			if which == name or index and which == index then
				id, quickset = index, name:sub(1, 3) == "QS_"
				break
			end
		end
		if not id or id == class.INVEN_INVEN then unavailableField() end
		if slots[id] then return slots[id] end
		local slot = rawget(rawget(actor, "inven"), id)
		if slot == nil then return nil end
		-- Secondary weapon slots are intentionally not marked worn.
		if not quickset and rawget(slot, "worn") == false then unavailableField() end
		local o = rawget(slot, 1)
		local result = {}
		if o then
			local item = mechanics(o, gearFields)
			for _, key in ipairs{"combat", "special_combat"} do
				local combat = rawget(o, key)
				if combat then
					local data = mechanics(combat, combatFields)
					local mods = rawget(combat, "dammod")
					if mods then
						data.dammod = {}
						for stat, value in next, mods do
							if type(stat) ~= "string" or type(value) ~= "number" then unavailableField() end
							data.dammod[stat] = value
						end
					end
					item[key] = data
				end
			end
			result[1] = item
		end
		slots[id] = result
		return result
	end
end

-- Combat:combatSpellpowerRaw needs only Blighted Summoning and, when
-- learned, Magic. Resolve both on detached inputs, never on the summoner.
local function spellpowerOwner(owner, class)
	local name = rawget(owner, "__CLASSNAME")
	if name ~= "mod.class.NPC" and name ~= "mod.class.Player" and name ~= "mod.class.Actor" then unavailableField() end
	local id = "T_BLIGHTED_SUMMONING"
	if owner.T_BLIGHTED_SUMMONING ~= id or owner.knowTalent ~= class.knowTalent
		or owner.getTalentLevelRaw ~= class.getTalentLevelRaw then unavailableField() end
	local levels = rawget(owner, "_object_talent_levels")
	local data = {
		talents={[id]=rawget(rawget(owner, "talents"), id)},
		_object_talent_levels=levels and {[id]=rawget(levels, id)},
		getTalentLevelRaw=class.getTalentLevelRaw,
	}
	if not class.knowTalent(data, id) then return false end
	if owner.getMag ~= class.getMag or owner.getStat ~= class.getStat then unavailableField() end
	local mag = package.loaded["engine.interface.ActorStats"].STAT_MAG
	local value = class.getMag{
		stats={[mag]=rawget(rawget(owner, "stats"), mag)},
		inc_stats={[mag]=rawget(rawget(owner, "inc_stats"), mag)},
		getStat=class.getStat,
	}
	return {T_BLIGHTED_SUMMONING=id, knowTalent=function(_, tid) return tid == id end, getMag=function() return value end}
end

local anomalySource = "/data/talents/chronomancy/anomalies.lua"
local trapSource = "/data/talents/cunning/traps.lua"

local function stockHelpers(env, source, keys, owner)
	for _, key in ipairs(keys) do
		local fn = rawget(owner or env, key)
		if not engineMethod(fn, source) or getfenv(fn) ~= env then return false end
	end
	return true
end

-- Both preparation descriptions enumerate designs outside the selected
-- definition. Reject foreign summaries and unlock callbacks before rolling.
local function stockTrapList(talents)
	local env = talents.main_env
	if not stockHelpers(env, trapSource, {"trap_stealth", "trap_effectiveness", "traps_getunlocked"}) then return false end
	local defs = talents.talents_def
	if not stockHelpers(env, trapSource, {"trapStealth"}, defs.T_TRAP_LAUNCHER)
		or not stockHelpers(env, trapSource, {"getTrapMastery", "getDuration"}, defs.T_TRAP_MASTERY)
		or not stockHelpers(env, trapSource, {"getTrapMastery"}, defs.T_TRAP_PRIMING) then return false end
	local callbacks = {"short_info", "unlock_talent", "getDamage", "getPower", "getDuration", "getNb"}
	local unlocked = game.state.unlocked_talents
	for id in next, rawget(env, "trap_mastery_tids") do
		local trap = rawget(defs, id)
		if not trap or unlocked and type(rawget(unlocked, id)) == "function" then return false end
		for _, key in ipairs(callbacks) do
			local fn = rawget(trap, key)
			if type(fn) == "function" and (not engineMethod(fn, trapSource) or getfenv(fn) ~= env) then return false end
		end
	end
	return true
end

local function inspectedDescription(actor, item, anomalyBody)
	local class = package.loaded["mod.class.Actor"]
	local talents = package.loaded["engine.interface.ActorTalents"]
	local full = class and rawget(class, "getTalentFullDescription")
	if type(full) ~= "function" or actor.getTalentFullDescription ~= full then return end
	local source = debug.getinfo(full, "S").source
	if source ~= "@/mod/class/Actor.lua" and source ~= "@game/modules/tome/class/Actor.lua" then return end
	local def = rawget(talents.talents_def, item.id)
	if not def or not rawequal(def, item.talent) or rawget(def, "id") ~= item.id then return end
	local group = rawget(rawget(def, "type"), 1)
	if type(group) ~= "string" or def.is_object_use or def.is_pool or def.hide == true or def.hide == "always" then return end

	-- Only accept the registration wrapper and a stock provider, optionally
	-- wrapped by the reviewed translation helper. Never call arbitrary row data.
	local info = rawget(def, "info")
	-- The bundled translation adds a second wrapper just for Clarity.
	-- Unwrap it without executing hook code, then check the normal chain.
	local tail
	if item.id == "T_CLARITY" and rawget(def, "__chn_clarity") then
		local meta = debug.getinfo(info, "Su")
		if meta.source ~= "@/hooks/chn-mod/load.lua" or meta.linedefined ~= 156 or meta.lastlinedefined ~= 162
			or meta.nups ~= 2 or scriptDigest("/hooks/chn-mod/load.lua", 16384) ~= "7d10b95eba9dc00104d37fa2c62c465b" then return end
		local key, inner = debug.getupvalue(info, 1)
		local name, suffix = debug.getupvalue(info, 2)
		if key ~= "info" or name ~= "tail" or suffix ~= " Exceptional focus on this talent can suppress your solipsism threshold." then return end
		info, tail = inner, suffix
	end
	if not engineMethod(info, "/engine/interface/ActorTalents.lua") then return end
	local key, provider = debug.getupvalue(info, 1)
	if key ~= "info" or type(provider) ~= "function" then return end
	local original = originalInfo(provider)
	if not original or not stockTalentFunction(original) then return end
	if getfenv(original) ~= talents.main_env then return end
	if provider ~= original then
		-- A lookalike closure can claim the helper's source and line range.
		local helper = package.loaded["engine.i18nhelper"]
		if not helper or not engineMethod(helper.replaceFormat, "/engine/i18nhelper.lua") then return end
		local known = helper:replaceFormat(original)
		if getfenv(known) ~= getfenv(provider) or string.dump(known) ~= string.dump(provider) then return end
	end
	-- The module creates a reverse-argument alias before registration.
	local alias = rawget(def, "_info")
	if not engineMethod(alias, "/data/talents.lua") then return end
	local _, registered = debug.getupvalue(alias, 1)
	if registered ~= original then return end
	if tail and not engineMethod(original, "/data/talents/psionic/solipsism.lua") then return end

	-- Only the installed slot contributes inscription parameters. Ignore
	-- preview data, source objects, item names and all other slots.
	local inscription
	if item.is_inscription or def.is_inscription or group:match("^inscriptions/") then
		if not def.is_inscription or not group:match("^inscriptions/") or not engineMethod(original, "/data/talents/misc/inscriptions.lua")
			or not engineMethod(def.old_info, "/data/talents/misc/inscriptions.lua") then return end
		local name = def.short_name
		local slot = tonumber(name:match("_([1-6])$"))
		if not slot or item.id ~= "T_"..name or rawget(actor.inscriptions, slot) ~= name then return end
		inscription = rawget(actor.inscriptions_data, name)
		if type(inscription) ~= "table" or rawget(inscription, "__id") ~= slot then return end
	elseif group:match("/objects$") and not engineMethod(original, "/data/talents/misc/objects.lua") then
		return
	end

	-- Only these registered stock descriptions need engine rolls. Keep
	-- the rest of the sheet, including visibility and level fallback, guarded.
	local trap = (item.id == "T_TRAP_MASTERY" or item.id == "T_TRAP_PRIMING")
		and engineMethod(original, trapSource)
	local anomaly = group == "chronomancy/anomalies" and engineMethod(original, anomalySource)
	if anomalyBody and not anomaly then return end
	if trap and not stockTrapList(talents) then return end
	if anomaly then
		if not stockHelpers(talents.main_env, anomalySource,
			{"getAnomalyDuration", "getAnomalyEffectPower", "getAnomalyDamage", "getAnomalyRadius"})
			or not stockHelpers(talents.main_env, "/data/talents/chronomancy/chronomancer.lua",
				{"getParadoxModifier", "getParadoxSpellpower"}) then return end
	end
	local engineRng = (trap or anomaly) and rawget(_G, "rng")
	local function describe(complete)
		-- A failed builder may already have changed its working level or stacks.
		local view = _M.sheetActorView(actor, false, class)
		if inscription then
			local data = {}
			for k, v in next, inscription do
				if type(v) == "number" or type(v) == "boolean" or k == "use_stat" and type(v) == "string" then
					data[k] = v
				elseif (k == "what" or k == "wards") and type(v) == "table" then
					data[k] = {}
					for id, value in next, v do
						if type(value) == "number" or type(value) == "boolean" then data[k][id] = value end
					end
				end
			end
			view.inscriptions_data = {[def.short_name]=data}
		end
		view.getInven = equipmentReader(actor, class, item.id == "T_SKULLCRACKER"
			and engineMethod(original, "/data/talents/techniques/thuggery.lua"))
		local owner = rawget(actor, "summoner")
		if owner then
			view.combatSpellpowerRaw = function(_, add)
				if actor.combatSpellpowerRaw ~= class.combatSpellpowerRaw then unavailableField() end
				local proxy = setmetatable({summoner=spellpowerOwner(owner, class)}, {__index=view})
				return class.combatSpellpowerRaw(proxy, add)
			end
		end
		view.triggerHook = function() end
		view.getReplacedSustains = function() return {} end
		view.talents_add_levels_custom = {}
		local t = sheetCopy(def, {})
		for k, fn in pairs(t) do
			if type(fn) == "function" and k ~= "info" then
				t[k] = inspectionMethod(def, k, fn, talents.main_env)
			end
		end
		if tail then
			t.info = function(...)
				local text = info(...)
				if text:sub(-#tail) == tail then return text:sub(1, -#tail-1).._t(tail) end
				return text
			end
		elseif item.id == "T_PSYCHOMETRY" and engineMethod(original, "/data/talents/psionic/mentalism.lua") then
			local count = t.getPsychometryCount
			if not engineMethod(count, "/data/talents/psionic/mentalism.lua") then return end
			t.getPsychometryCount = function(self, talent)
				return count(setmetatable({inven=wornSources(actor, class)}, {__index=self}), talent)
			end
		end
		-- Dual Weapon Mastery's stock info assigns three module globals.
		local env = talents.main_env
		local mult, block, chance = rawget(env, "mult"), rawget(env, "block"), rawget(env, "chance")
		-- Dragonsfire Trap's nested short_info writes dam in the talent environment.
		local dam = rawget(env, "dam")
		local state = trap and game.state
		local unlocked = state and rawget(state, "unlocked_talents")
		local result = withZeroRngCanSee(view, function()
			if engineRng then rawset(_G, "rng", engineRng) end
			if complete then return full(view, t):toString() end
			return t.info(view, t)
		end)
		if trap then
			rawset(env, "dam", dam)
			-- GameState:unlockTalentCheck lazily creates this table.
			rawset(state, "unlocked_talents", unlocked)
		end
		rawset(env, "mult", mult)
		rawset(env, "block", block)
		rawset(env, "chance", chance)
		return result
	end
	if anomalyBody then return sheetCall(describe, false) end
	local text = sheetCall(describe, true)
	if type(text) == "string" and _M.stripColorCodes(text):find("%S") then return text end
	return sheetCall(describe, false)
end

function _M.sheetTalentDetails(actor, item, trusted)
	if trusted and item.talent then
		local text = sheetCall(function()
			local d = _M.sheetTalentDescription(actor, item.talent)
			if type(d) == "table" then return d:toString() end
			return d
		end)
		if type(text) == "string" and _M.stripColorCodes(text):find("%S") then return text end
	end
	if not trusted and item.talent then
		local text = safeCall(inspectedDescription, actor, item)
		if type(text) == "string" and _M.stripColorCodes(text):find("%S") then return text end
	end
	local text = safeCall(levelDescription, item)
	if type(text) == "string" and _M.stripColorCodes(text):find("%S") then return (text:gsub("\n\t+", "\n")) end
	return mtr("No description is available from public talent data alone.", "仅凭公开的技能信息无法显示此技能的说明。")
end

local function sheetAccess(actor, viewer)
	if actor == viewer then return true end
	local party = game and game.party
	local member = party and safeCall(party.hasMember, party, actor)
	return member == true or type(member) == "table"
end

--- Check whether viewer is allowed to see actor's cooldowns (player / controllable party).
function _M.canViewCooldowns(actor, viewer, sheet)
	if type(actor) ~= "table" then return false end
	viewer = viewer or (game and game.player)
	if viewer and actor == viewer then return true end
	if sheet then return actor.player and sheetAccess(actor, viewer) or false end
	if actor.player == true then return true end
	if game and game.getPlayer and safeCall(game.getPlayer, game) == actor then return true end
	if game and game.party and type(game.party.hasMember) == "function" then
		local in_party = safeCall(game.party.hasMember, game.party, actor)
		if in_party and actor.player then return true end
	end
	return false
end

-- Fallback Actor.StatusTypes table (identical semantics to Actor.lua:7670-7686, 100% pure).
local DEFAULT_STATUS_TYPES = {
	poison = "poison_immune",
	disease = "disease_immune",
	cut = "cut_immune",
	confusion = "confusion_immune",
	blind = "blind_immune",
	silence = "silence_immune",
	disarm = "disarm_immune",
	stun = "stun_immune",
	sleep = "sleep_immune",
	fear = "fear_immune",
	stone = "stone_immune",
	slow = "slow_immune",
	instakill = "instakill_immune",
	anomaly = "anomaly_immune",
	dispel_sustains = function(self)
		return 100 * (actorAttrNum(self, "dispel_sustains_immune") + actorAttrNum(self, "dispel_immune"))
	end,
	dispel_effects = function(self)
		return 100 * (actorAttrNum(self, "dispel_effects_immune") + actorAttrNum(self, "dispel_immune"))
	end,
	pin = function(self)
		return (actorAttr(self, "negative_status_effect_immune") or actorAttr(self, "levitation") or actorAttr(self, "fly"))
			and 100 or (100 * actorAttrNum(self, "pin_immune"))
	end,
	knockback = function(self)
		return actorAttr(self, "never_move") and 100 or (100 * actorAttrNum(self, "knockback_immune"))
	end,
	teleport = function(self)
		return actorAttr(self, "encased_in_ice") and 100 or (100 * actorAttrNum(self, "teleport_immune"))
	end,
	worldport = function()
		return (game and game.level and game.level.data and game.level.data.no_worldport) and 100 or 0
	end,
	planechange = function()
		return (game and game.level and game.level.data and game.level.data.no_planechange) and 100 or 0
	end,
	summon = function(self)
		return actorAttr(self, "suppress_summon") and 100 or 0
	end,
}

local DEFAULT_STATUS_IS_EFFECT = {
	poison = true, disease = true, cut = true, confusion = true, blind = true,
	silence = true, disarm = true, stun = true, sleep = true, fear = true,
	stone = true, slow = true,
}

local DEFAULT_STATUS_IS_BAD = {
	worldport = true, planechange = true, summon = true,
}

local IMMUNITY_META = {
	stun = { en = "Stun", zh = "震慑", core = true, order = 1 },
	pin = { en = "Pin", zh = "定身", core = true, order = 2 },
	silence = { en = "Silence", zh = "沉默", core = true, order = 3 },
	confusion = { en = "Confusion", zh = "混乱", core = true, order = 4 },
	blind = { en = "Blind", zh = "致盲", core = true, order = 5 },
	sleep = { en = "Sleep", zh = "睡眠", order = 6 },
	fear = { en = "Fear", zh = "恐惧", order = 7 },
	disarm = { en = "Disarm", zh = "缴械", order = 8 },
	knockback = { en = "Knockback", zh = "击退", order = 9 },
	teleport = { en = "Teleport", zh = "传送", order = 10 },
	instakill = { en = "Instakill", zh = "即死", order = 11 },
	cut = { en = "Bleed", zh = "流血", order = 12 },
	poison = { en = "Poison", zh = "毒素", order = 13 },
	disease = { en = "Disease", zh = "疾病", order = 14 },
	stone = { en = "Stone", zh = "石化", order = 15 },
	slow = { en = "Slow", zh = "减速", order = 16 },
	dispel_sustains = { en = "Dispel Sustains", zh = "驱散持续", order = 17 },
	dispel_effects = { en = "Dispel Effects", zh = "驱散效果", order = 18 },
	anomaly = { en = "Anomaly", zh = "异常", order = 19 },
	negative_status_effect = { en = "All Status", zh = "全异常", general = true, order = 0 },
	physical_negative_status_effect = { en = "Physical Status", zh = "物理异常", general = true, order = 0.1 },
	mental_negative_status_effect = { en = "Mental Status", zh = "精神异常", general = true, order = 0.2 },
	spell_negative_status_effect = { en = "Magical Status", zh = "魔法异常", general = true, order = 0.3 },
}

local function getActorStatusTables(actor)
	local ActorCls = mod and mod.class and mod.class.Actor
	local st = (actor and actor.StatusTypes) or (ActorCls and ActorCls.StatusTypes) or DEFAULT_STATUS_TYPES
	local is_eff = (actor and actor.StatusTypesIsEffect) or (ActorCls and ActorCls.StatusTypesIsEffect) or DEFAULT_STATUS_IS_EFFECT
	local is_bad = (actor and actor.StatusTypesIsBad) or (ActorCls and ActorCls.StatusTypesIsBad) or DEFAULT_STATUS_IS_BAD
	return st, is_eff, is_bad
end

--- Compute deterministic status immunity percentage [0..100] with ZERO RNG calls.
-- Mirrors Actor.lua:7713-7743 without ever calling actor:canBe() or rng.percent().
function _M.getStatusImmunity(actor, what, fallback_attr)
	if type(actor) ~= "table" or not what then return 0 end
	local st, is_eff, is_bad = getActorStatusTables(actor)

	-- General negative status immunity buckets
	if what == "negative_status_effect"
		or what == "physical_negative_status_effect"
		or what == "mental_negative_status_effect"
		or what == "spell_negative_status_effect"
	then
		local attr_name = fallback_attr or (what .. "_immune")
		return math.floor(util.bound(actorAttrNum(actor, attr_name) * 100, 0, 100) + 0.5)
	end

	if is_eff[what] and actorAttr(actor, "negative_status_effect_immune") then
		return 100
	end

	local test = st[what]
	-- Only execute the built-in, deterministic status formulas.
	if test == nil or type(test) == "function" then
		test = DEFAULT_STATUS_TYPES[what]
	end

	local resist = 0
	if type(test) == "function" then
		local v = safeCall(test, actor)
		resist = type(v) == "number" and v or 0
	elseif type(test) == "string" then
		resist = 100 * actorAttrNum(actor, test)
	elseif test == true then
		resist = 100 * actorAttrNum(actor, what .. "_immune")
	elseif fallback_attr then
		resist = 100 * actorAttrNum(actor, fallback_attr)
	else
		resist = 100 * actorAttrNum(actor, what .. "_immune")
	end

	resist = util.bound(resist, 0, 100)
	if not is_bad[what] and actorAttr(actor, "all_bad_immune") then
		resist = util.bound(resist + actorAttrNum(actor, "all_bad_immune") * 100, 0, 100)
	end
	return math.floor(resist + 0.5)
end

local function immunityLabel(what)
	local meta = IMMUNITY_META[what]
	if meta then return mtr(meta.en, meta.zh) end
	return tostring(what):gsub("_", " "):gsub("^%l", string.upper)
end

--- Extract all non-zero status immunities (zero RNG) + core control subset.
function _M.extractImmunities(actor)
	local all = {}
	local core = {}
	local general = {}
	if type(actor) ~= "table" then
		return { all = all, core = core, general = general }
	end

	local st, _, is_bad = getActorStatusTables(actor)
	local keys_seen = {}
	local candidate_keys = {
		"negative_status_effect",
		"physical_negative_status_effect",
		"mental_negative_status_effect",
		"spell_negative_status_effect",
		"stun", "pin", "silence", "confusion", "blind",
		"sleep", "fear", "disarm", "knockback", "teleport",
		"instakill", "cut", "poison", "disease", "stone", "slow",
		"dispel_sustains", "dispel_effects", "anomaly",
	}
	for _, k in ipairs(candidate_keys) do keys_seen[k] = true end
	for k in pairs(st) do
		if type(k) == "string" and not is_bad[k] and not keys_seen[k] then
			keys_seen[k] = true
			candidate_keys[#candidate_keys + 1] = k
		end
	end

	for _, k in ipairs(candidate_keys) do
		if not is_bad[k] then
			local pct = _M.getStatusImmunity(actor, k)
			if pct > 0 then
				local meta = IMMUNITY_META[k]
				local entry = {
					id = k,
					label = immunityLabel(k),
					pct = pct,
					core = meta and meta.core or false,
					general = meta and meta.general or false,
					order = (meta and meta.order) or 99,
				}
				all[#all + 1] = entry
				if entry.core then core[#core + 1] = entry end
				if entry.general then general[#general + 1] = entry end
			end
		end
	end

	table.sort(all, function(a, b)
		if a.general ~= b.general then return a.general end
		if a.pct ~= b.pct then return a.pct > b.pct end
		if a.order ~= b.order then return a.order < b.order end
		return a.id < b.id
	end)
	table.sort(core, function(a, b)
		if a.pct ~= b.pct then return a.pct > b.pct end
		return a.order < b.order
	end)

	return { all = all, core = core, general = general }
end

local function damageTypeName(dt)
	if dt == "all" then return mtr("All", "全抗") end
	if dt == "absolute" then return mtr("Absolute", "绝对") end
	if DamageType and type(DamageType.get) == "function" then
		local ok, def = pcall(DamageType.get, DamageType, dt)
		if ok and type(def) == "table" and def.name then
			return def.name:gsub("^%l", string.upper)
		end
	end
	if DamageType and type(DamageType.dam_def) == "table" then
		local def = DamageType.dam_def[dt]
		if type(def) == "table" and def.name then
			return def.name:gsub("^%l", string.upper)
		end
	end
	return tostring(dt):lower():gsub("^%l", string.upper)
end

local function damageTypeColor(dt)
	if DamageType and type(DamageType.get) == "function" then
		local ok, def = pcall(DamageType.get, DamageType, dt)
		if ok and type(def) == "table" and def.text_color then
			return def.text_color
		end
	end
	if DamageType and type(DamageType.dam_def) == "table" then
		local def = DamageType.dam_def[dt]
		if type(def) == "table" and def.text_color then
			return def.text_color
		end
	end
	return "#WHITE#"
end

--- Extract distinct shield & protection layers WITHOUT ever summing incompatible types.
function _M.extractProtections(actor)
	local res = {
		items = {},
		invulnerable = false,
		unstoppable = nil,
		damage_shield = nil,
		psionic_shield = nil,
		time_shield = nil,
		displacement_shield = nil,
		bone_shield = nil,
		wards = {},
		iceblock = nil,
		die_at = nil,
		summary_tags = {},
	}
	if type(actor) ~= "table" then return res end

	-- Invulnerable
	if actorAttr(actor, "invulnerable") then
		res.invulnerable = true
		res.items[#res.items + 1] = {
			kind = "invulnerable",
			label = mtr("INVULNERABLE", "无敌"),
			short = mtr("INVULN", "无敌"),
			color = "#ORCHID#",
		}
		res.summary_tags[#res.summary_tags + 1] = mtr("INVULN", "无敌")
	end

	-- Unstoppable
	local unstop = actorHasEffect(actor, resolveEffectId(actor, "EFF_UNSTOPPABLE"))
	if unstop then
		local dur = type(unstop.dur) == "number" and (unstop.dur + 1) or nil
		res.unstoppable = { dur = dur }
		res.items[#res.items + 1] = {
			kind = "unstoppable",
			label = dur and (mtr("Unstoppable (%dt)", "势不可挡(%d回)")):format(dur) or mtr("Unstoppable", "势不可挡"),
			short = mtr("Unstop", "不死"),
			dur = dur,
			color = "#LIGHT_RED#",
		}
		res.summary_tags[#res.summary_tags + 1] = dur and (mtr("Unstop %dt", "不死%d回")):format(dur) or mtr("Unstop", "不死")
	end

	-- Damage Shield (EFF_DAMAGE_SHIELD / EFF_PSI_DAMAGE_SHIELD / damage_shield_absorb)
	local ds_eff = actorHasEffect(actor, resolveEffectId(actor, "EFF_DAMAGE_SHIELD"))
		or actorHasEffect(actor, resolveEffectId(actor, "EFF_PSI_DAMAGE_SHIELD"))
	local ds_absorb = type(actor.damage_shield_absorb) == "number" and actor.damage_shield_absorb or 0
	if ds_absorb > 0 and (ds_eff or actorAttr(actor, "damage_shield")) then
		local cur = math.floor(ds_absorb + 0.5)
		local max_v = type(actor.damage_shield_absorb_max) == "number" and actor.damage_shield_absorb_max > 0
			and math.floor(actor.damage_shield_absorb_max + 0.5)
			or (ds_eff and type(ds_eff.power) == "number" and ds_eff.power > 0 and math.floor(ds_eff.power + 0.5))
			or cur
		local dur = ds_eff and type(ds_eff.dur) == "number" and (ds_eff.dur + 1) or nil
		local reflect = actorAttrNum(actor, "damage_shield_reflect")
		res.damage_shield = { cur = cur, max = max_v, dur = dur, reflect = reflect }
		local lbl = dur and (mtr("Damage Shield: %d (%dt)", "护盾: %d (%d回)")):format(cur, dur)
			or (mtr("Damage Shield: %d", "护盾: %d")):format(cur)
		if reflect > 0 then
			lbl = lbl .. (mtr(" [%d%% refl]", " [反伤%d%%]")):format(math.floor(reflect + 0.5))
		end
		res.items[#res.items + 1] = {
			kind = "damage_shield",
			label = lbl,
			short = (mtr("Shd %d", "盾%d")):format(cur),
			value = cur,
			dur = dur,
			color = "#AQUAMARINE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Shd %d", "盾%d")):format(cur)
	end

	-- Psionic Shield (EFF_PSIONIC_SHIELD: flat reduction per hit, distinct from Damage Shield!)
	local psi_eff = actorHasEffect(actor, resolveEffectId(actor, "EFF_PSIONIC_SHIELD"))
	if psi_eff then
		local pwr = type(psi_eff.power) == "number" and math.floor(psi_eff.power + 0.5) or 0
		local kind = type(psi_eff.kind) == "string" and psi_eff.kind or "psionic"
		local dur = type(psi_eff.dur) == "number" and (psi_eff.dur + 1) or nil
		res.psionic_shield = { power = pwr, kind = kind, dur = dur }
		local lbl = dur and (mtr("Psi Shield(%s): -%d (%dt)", "灵能盾(%s): -%d (%d回)")):format(kind, pwr, dur)
			or (mtr("Psi Shield(%s): -%d", "灵能盾(%s): -%d")):format(kind, pwr)
		res.items[#res.items + 1] = {
			kind = "psionic_shield",
			label = lbl,
			short = (mtr("Psi-%d", "灵-%d")):format(pwr),
			value = pwr,
			dur = dur,
			color = "#AQUAMARINE#",
		}
	end

	-- Time Shield (time_shield_absorb / EFF_TIME_SHIELD)
	local ts_eff = actorHasEffect(actor, resolveEffectId(actor, "EFF_TIME_SHIELD"))
	local ts_absorb = type(actor.time_shield_absorb) == "number" and actor.time_shield_absorb or 0
	if ts_absorb > 0 and (ts_eff or actorAttr(actor, "time_shield")) then
		local cur = math.floor(ts_absorb + 0.5)
		local dur = ts_eff and type(ts_eff.dur) == "number" and (ts_eff.dur + 1) or nil
		res.time_shield = { cur = cur, dur = dur }
		res.items[#res.items + 1] = {
			kind = "time_shield",
			label = dur and (mtr("Time Shield: %d (%dt)", "时间盾: %d (%d回)")):format(cur, dur)
				or (mtr("Time Shield: %d", "时间盾: %d")):format(cur),
			short = (mtr("Time %d", "时%d")):format(cur),
			value = cur,
			dur = dur,
			color = "#STEEL_BLUE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Time %d", "时%d")):format(cur)
	end

	-- Displacement Shield (EFF_DISPLACEMENT_SHIELD)
	local disp_eff = actorHasEffect(actor, resolveEffectId(actor, "EFF_DISPLACEMENT_SHIELD"))
	local disp_val = actorAttrNum(actor, "displacement_shield")
	if disp_eff or disp_val > 0 then
		local cur = disp_val > 0 and math.floor(disp_val + 0.5) or (disp_eff and type(disp_eff.power) == "number" and math.floor(disp_eff.power + 0.5)) or 0
		local chance = actorAttrNum(actor, "displacement_shield_chance")
		if chance <= 0 and disp_eff and type(disp_eff.chance) == "number" then chance = disp_eff.chance end
		local dur = disp_eff and type(disp_eff.dur) == "number" and (disp_eff.dur + 1) or nil
		res.displacement_shield = { cur = cur, chance = chance, dur = dur }
		local parts = { (mtr("Displace Shield: %d", "转移盾: %d")):format(cur) }
		if chance > 0 then parts[#parts + 1] = ("%d%%"):format(math.floor(chance + 0.5)) end
		if dur then parts[#parts + 1] = (mtr("(%dt)", "(%d回)")):format(dur) end
		res.items[#res.items + 1] = {
			kind = "displacement_shield",
			label = table.concat(parts, " "),
			short = (mtr("Disp %d", "移%d")):format(cur),
			value = cur,
			dur = dur,
			color = "#AQUAMARINE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Disp %d", "移%d")):format(cur)
	end

	-- Bone Shield (sustain_talents.T_BONE_SHIELD.nb or EFF_BONE_SHIELD.nb)
	local bone_nb = 0
	local bone_tid = actor.T_BONE_SHIELD or "T_BONE_SHIELD"
	if type(actor.sustain_talents) == "table" and type(actor.sustain_talents[bone_tid]) == "table" then
		bone_nb = tonumber(actor.sustain_talents[bone_tid].nb) or 0
	end
	if bone_nb <= 0 then
		local bone_eff = actorHasEffect(actor, resolveEffectId(actor, "EFF_BONE_SHIELD"))
		if bone_eff and type(bone_eff.nb) == "number" then bone_nb = bone_eff.nb end
	end
	if bone_nb > 0 then
		bone_nb = math.floor(bone_nb)
		res.bone_shield = { nb = bone_nb }
		res.items[#res.items + 1] = {
			kind = "bone_shield",
			label = (mtr("Bone Shield: x%d", "骨盾: %d层")):format(bone_nb),
			short = (mtr("Bone %d", "骨%d")):format(bone_nb),
			value = bone_nb,
			color = "#AQUAMARINE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Bone %d", "骨%d")):format(bone_nb)
	end

	-- Elemental Wards (EFF_WARD, EFF_PRISMATIC_SHIELD, actor.wards)
	local ward_counts = {}
	local ward_order = {}
	local function addWard(dt, count)
		if not dt or type(count) ~= "number" or count <= 0 then return end
		if not ward_counts[dt] then
			ward_counts[dt] = 0
			ward_order[#ward_order + 1] = dt
		end
		ward_counts[dt] = ward_counts[dt] + math.floor(count)
	end
	local eff_ward = actorHasEffect(actor, resolveEffectId(actor, "EFF_WARD"))
	if eff_ward then
		local cnt = (type(eff_ward.particles) == "table" and #eff_ward.particles) or eff_ward.nb or 0
		if cnt > 0 then addWard(eff_ward.d_type or "ELEMENT", cnt) end
	end
	local eff_prism = actorHasEffect(actor, resolveEffectId(actor, "EFF_PRISMATIC_SHIELD"))
	if eff_prism and type(eff_prism.wards) == "table" then
		for dt, cnt in pairs(eff_prism.wards) do addWard(dt, cnt) end
	end
	if type(actor.wards) == "table" then
		for dt, cnt in pairs(actor.wards) do addWard(dt, cnt) end
	end
	table.sort(ward_order, function(a, b) return tostring(a) < tostring(b) end)
	for _, dt in ipairs(ward_order) do
		local cnt = ward_counts[dt]
		local dname = damageTypeName(dt)
		res.wards[#res.wards + 1] = { type = dt, name = dname, count = cnt }
	end
	if #res.wards > 0 then
		local parts = {}
		for _, w in ipairs(res.wards) do
			parts[#parts + 1] = ("%s x%d"):format(w.name, w.count)
		end
		res.items[#res.items + 1] = {
			kind = "ward",
			label = (mtr("Ward: %s", "元素结界: %s")):format(table.concat(parts, ", ")),
			short = (mtr("Ward %d", "结界%d")):format(#res.wards),
			color = "#AQUAMARINE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Ward", "结界"))
	end

	-- Frozen Iceblock (EFF_FROZEN.hp)
	local frozen = actorHasEffect(actor, resolveEffectId(actor, "EFF_FROZEN"))
	if frozen and type(frozen.hp) == "number" and frozen.hp > 0 then
		local hp = math.floor(frozen.hp + 0.5)
		local dur = type(frozen.dur) == "number" and (frozen.dur + 1) or nil
		res.iceblock = { hp = hp, dur = dur }
		res.items[#res.items + 1] = {
			kind = "iceblock",
			label = dur and (mtr("Iceblock: %d (%dt)", "冰块: %d (%d回)")):format(hp, dur)
				or (mtr("Iceblock: %d", "冰块: %d")):format(hp),
			short = (mtr("Ice %d", "冰%d")):format(hp),
			value = hp,
			dur = dur,
			color = "#LIGHT_BLUE#",
		}
		res.summary_tags[#res.summary_tags + 1] = (mtr("Ice %d", "冰%d")):format(hp)
	end

	-- Negative die_at threshold
	if type(actor.die_at) == "number" and actor.die_at < 0 then
		local da = math.floor(actor.die_at + 0.5)
		res.die_at = da
		res.items[#res.items + 1] = {
			kind = "die_at",
			label = (mtr("Dies at: %d HP", "死亡线: %d HP")):format(da),
			short = (mtr("Die %d", "死线%d")):format(da),
			value = da,
			color = "#ORANGE#",
		}
	end

	return res
end

-- Only registered module effects may supply callbacks to inspection views.
-- The translation wraps long_desc, but not display_desc or charges.
local effectHooks = {
	["e96c0652ee96ce4eded78c7936fcb361"] = {line=124, digest="c6aa066a206a4b08dac2e79e791328c9"},
	["2c20fb258b9101750e5204b0900b1260"] = {line=134, digest="7d10b95eba9dc00104d37fa2c62c465b"},
}
local effectFiles = {magical=true, physical=true, mental=true, other=true, floor=true}
local function effectMethod(fn, registry, checks)
	if type(fn) ~= "function" then return end
	local meta = debug.getinfo(fn, "Su")
	local original = fn
	if meta.source == "@/engine/i18nhelper.lua" then
		if meta.linedefined ~= 5 or meta.lastlinedefined ~= 23 or meta.nups ~= 1 then return end
		local key, inner = debug.getupvalue(fn, 1)
		if key ~= "func" or type(inner) ~= "function" then return end
		if checks.translated == nil then
			checks.hook = effectHooks[scriptDigest("/engine/i18nhelper.lua")]
			checks.translated = checks.hook
				and scriptDigest("/mod/addons/chn-mod/superload/engine/interface/ActorTemporaryEffects.lua") == "d06a18bfbab33365d92be1508df3985b"
		end
		if not checks.translated then return end
		local helper = package.loaded["engine.i18nhelper"]
		if not helper or not engineMethod(helper.replaceFormat, "/engine/i18nhelper.lua") then return end
		if getfenv(helper.replaceFormat) ~= getfenv(fn) then return end
		local known = helper:replaceFormat(inner)
		if getfenv(known) ~= getfenv(fn) or string.dump(known) ~= string.dump(fn) then return end
		original = inner
		meta = debug.getinfo(original, "S")
	end
	local file = meta.source:match("^@/data/timed_effects/(%w+)%.lua$")
	if not effectFiles[file] or not rawequal(rawget(getfenv(original), "TemporaryEffects"), registry) then return end
	if engineMethod(registry.newEffect, "/data/timed_effects.lua") and getfenv(original) ~= getfenv(registry.newEffect) then return end
	return fn
end

-- Copy flat numeric modifiers, never references to entities or equipment.
local function effectNumbers(values)
	if type(values) ~= "table" or rawget(values, "__CLASSNAME") then return end
	local out = {}
	for k, v in next, values do
		if (type(k) == "number" or type(k) == "string") and (type(v) == "number" or type(v) == "boolean") then out[k] = v end
	end
	return out
end

local function effectAttr(self, key)
	local v = rawget(self, key)
	if v and v ~= 0 then return v end
end

local function effectName(self) return self.name end

local function effectActor(actor, viewer, inspected)
	local view = {name=_t"something", getName=effectName, attr=effectAttr}
	if type(actor) ~= "table" then return view end
	local class = rawget(actor, "__CLASSNAME")
	if not inspected and class ~= "mod.class.Actor" and class ~= "mod.class.NPC" and class ~= "mod.class.Player" then return view end
	-- An external source is not necessarily on the map or visible. Only
	-- identify the inspected actor and viewer; never call a source's getName.
	if inspected or rawequal(actor, viewer) then
		local name = rawget(actor, "name")
		if type(name) == "string" then view.name = _M.stripColorCodes(name) end
	end
	for _, key in ipairs{"level", "dazed", "stunned", "numbed", "generic_damage_penalty",
		"invisible_damage_penalty", "invisible_damage_penalty_divisor"} do
		local v = rawget(actor, key)
		if type(v) == "number" or type(v) == "boolean" then view[key] = v end
	end
	local talents = package.loaded["engine.interface.ActorTalents"]
	local combat = package.loaded["mod.class.interface.Combat"]
	if talents and engineMethod(talents.damDesc, "/data/talents.lua") then view.damDesc = talents.damDesc end
	if combat and type(combat.combatGetDamageIncrease) == "function"
		and debug.getinfo(combat.combatGetDamageIncrease, "S").source == "@/mod/class/interface/Combat.lua" then
		view.combatGetDamageIncrease = combat.combatGetDamageIncrease
	end
	view.inc_damage = effectNumbers(rawget(actor, "inc_damage"))
	view.auto_highest_inc_damage = effectNumbers(rawget(actor, "auto_highest_inc_damage"))
	view.inc_damage_level_penalty = effectNumbers(rawget(actor, "inc_damage_level_penalty"))
	return view
end

-- The reviewed hook only localizes the leading "pinned" token. Verify the
-- chain, then apply that substitution without running the addon's hook.
local function bearTrapDescription(fn, registry, checks)
	local meta = debug.getinfo(fn, "Su")
	if meta.source ~= "@/hooks/chn-mod/load.lua" or meta.nups ~= 1 then return end
	local key, inner = debug.getupvalue(fn, 1)
	if key ~= "long_desc" or not engineMethod(inner, "/engine/i18nhelper.lua")
		or not effectMethod(inner, registry, checks) then return end
	local hook = checks.hook
	if meta.linedefined ~= hook.line or meta.lastlinedefined ~= hook.line + 10
		or scriptDigest("/hooks/chn-mod/load.lua", 16384) ~= hook.digest then return end
	return function(actor, p)
		local text = inner(actor, p)
		local prefix, pinned = _t"Caught in a bear trap: ", _t"pinned##bear_trap"
		if p.pinid and pinned ~= "pinned##bear_trap" and text:sub(1, #prefix+6) == prefix.."pinned" then
			return prefix..pinned..text:sub(#prefix+7)
		end
		return text
	end
end

-- Standalone views may lack a registry. Accept only literal string
-- providers there, without executing even the original function.
local function literalText(fn)
	-- Web uses Lua 5.1. Without a registry or LuaJIT inspection, fail closed.
	if type(fn) ~= "function" or not jit then return end
	local j = require "jit.util"
	local function literal() return "text" end
	if j.funcbc(fn, 1) == j.funcbc(literal, 1) and j.funcbc(fn, 2) == j.funcbc(literal, 2)
		and not j.funcbc(fn, 3) then
		local value = j.funck(fn, -1)
		if type(value) == "string" then return value end
	end
end

-- Original Predator iterates every level entity, including unseen prey.
-- Keep the registered numeric clause only. Never query the map or mark list.
local function predatorDescription(def, registry, checks, view, params)
	local fn = rawget(def, "long_desc")
	if engineMethod(fn, "/hooks/chn-mod/creature_subtype.lua") then
		local meta = debug.getinfo(fn, "Su")
		local key, inner = debug.getupvalue(fn, 1)
		if not rawget(def, "__chn_creature_subtype") or meta.linedefined ~= 32 or meta.lastlinedefined ~= 49
			or meta.nups ~= 2 or key ~= "long_desc" or not engineMethod(inner, "/engine/i18nhelper.lua")
			or scriptDigest("/hooks/chn-mod/creature_subtype.lua") ~= "bc077f32a6d0c63595ebcfe166699fb1" then return end
		fn = inner
	end
	if type(params.power) ~= "number" or not effectMethod(fn, registry, checks) then return end
	if engineMethod(fn, "/engine/i18nhelper.lua") then fn = select(2, debug.getupvalue(fn, 1)) end
	if not engineMethod(fn, "/data/timed_effects/other.lua") or debug.getupvalue(fn, 1) then return end
	-- Use the stock no-level branch without replacing the global game.
	local describe = setfenv(assert(loadstring(string.dump(fn))), {game={}, _t=_t})
	return describe(view, params)
end

-- Effect parameters contain plain lists and dictionaries as well as actors,
-- inventory references, temporary-value handles and rendering objects.
-- Copy ordinary values only. Never follow a live entity or its metatable.
local privateEffectKeys = {
	src=true, target=true, trgt=true, summoner=true, owner=true, actor=true, source=true,
	object=true, item=true, inven=true, equipment=true, gem=true, effects=true, talents_cd=true,
	particles=true, __tmpvals=true, __orig_params=true, name=true, dtype=true,
}
local function copyEffectData(input, depth, seen)
	if type(input) ~= "table" or seen[input] or rawget(input, "__CLASSNAME") or getmetatable(input) then return end
	seen[input] = true
	local result = {}
	for key, value in next, input do
		if (type(key) == "string" or type(key) == "number") and not privateEffectKeys[key] then
			local kind = type(value)
			if kind == "string" or kind == "number" or kind == "boolean" then
				result[key] = value
			elseif kind == "table" and depth > 0 then
				result[key] = copyEffectData(value, depth-1, seen)
			end
		end
	end
	seen[input] = nil
	return result
end

local function effectParameters(id, params, actor, view, authorized)
	local p = copyEffectData(params, 2, {})
	if not p then return end
	if id == "EFF_CHROMATIC_RESISTANCE" then
		local dtype = rawget(params, "dtype")
		if type(dtype) == "table" and DamageType and rawequal(dtype, rawget(DamageType.dam_def, p.type))
			and type(rawget(dtype, "name")) == "string" then p.dtype = {name=rawget(dtype, "name")} end
	elseif id == "EFF_WARD" then
		local particles = rawget(params, "particles")
		if type(particles) == "table" and not getmetatable(particles) and #particles <= 256 then
			p.particles = {}
			for i = 1, #particles do p.particles[i] = true end
		end
	elseif id == "EFF_CRYSTAL_BUFF" then
		local name = rawget(params, "name")
		p.name = authorized and type(name) == "string" and name or _t"something"
	elseif id == "EFF_VULNERABILITY_POISON" then
		local vals = rawget(params, "__tmpvals")
		local slot = type(vals) == "table" and rawget(vals, 2)
		local key = type(slot) == "table" and rawget(slot, 1) == "poison_immune" and rawget(slot, 2)
		local values = rawget(actor, "compute_vals")
		if type(key) == "number" and type(values) == "table" then
			p.__tmpvals = {[2]={"poison_immune",key}}
			local value = rawget(values, key)
			if type(value) == "number" then view.compute_vals = {[key]=value} end
		end
		view.getTemporaryValue = function(self, k) return self.compute_vals and self.compute_vals[k] end
	end
	return p
end

-- Only these effects need class formulas beyond the plain effect fields.
-- Resolve numeric inputs on a detached receiver. Never dispatch through
-- the inspected actor, its talent overrides or its equipment.
local combatEffects = {
	EFF_THROWING_KNIVES=true, EFF_ELEMENTAL_HARMONY=true, EFF_GESTURE_OF_GUARDING=true,
	EFF_CURSE_OF_NIGHTMARES=true, EFF_KINSPIKE_SHIELD=true, EFF_THERMSPIKE_SHIELD=true,
	EFF_CHARGESPIKE_SHIELD=true, EFF_DEFENSIVE_GRAPPLING=true, EFF_STALKER=true, EFF_STALKED=true,
}

local function effectCombat(view, actor, id)
	local talents = package.loaded["engine.interface.ActorTalents"]
	local combat = package.loaded["mod.class.interface.Combat"]
	local stats = package.loaded["engine.interface.ActorStats"]
	local class = package.loaded["mod.class.Actor"]
	for _, key in ipairs{"stats", "inc_stats", "talents", "talents_types_mastery", "talents_mastery_bonus",
		"talents_add_levels", "combat"} do view[key] = effectNumbers(rawget(actor, key)) end
	for _, key in ipairs{"combat_precomputed_accuracy", "combat_precomputed_physpower", "combat_precomputed_mindpower",
		"combat_atk", "combat_apr", "combat_dam", "combat_physcrit", "combat_spellcrit", "combat_generic_crit",
		"combat_mindpower", "combat_critical_power", "combat_generic_power", "psychometry_power", "scoured",
		"blood_frenzy", "hit_penalty_2h", "use_psi_combat", "all_talents_bonus_level", "spells_bonus_level"} do
		local value = rawget(actor, key)
		if type(value) == "number" or type(value) == "boolean" then view[key] = value end
	end
	local active = rawget(actor, "sustain_talents")
	view.sustain_talents = {}
	for _, key in ipairs{"T_BLOOD_FRENZY","T_GESTURE_OF_PAIN"} do
		if active and rawget(active, key) then view.sustain_talents[key] = true end
	end
	local hands = {}
	local needsHands = id == "EFF_GESTURE_OF_GUARDING" or id == "EFF_DEFENSIVE_GRAPPLING"
		or id == "EFF_THROWING_KNIVES" or id == "EFF_CURSE_OF_NIGHTMARES"
	local inventory = needsHands and rawget(actor, "inven")
	for _, hand in ipairs{"MAINHAND","OFFHAND"} do
		local slot = class and class["INVEN_"..hand] or rawget(actor, "INVEN_"..hand)
		local items = slot and inventory and rawget(inventory, slot)
		if items then
			local item = rawget(items, 1)
			hands[hand] = {}
			if item then
				local held = {}
				if type(item) == "table" and rawget(item, "subtype") == "mindstar" then
					held.subtype = "mindstar"
					held.combat = effectNumbers(rawget(item, "combat"))
				end
				hands[hand][1] = held
			end
		end
	end
	view.getInven = function(_, key)
		if not inventory then unavailableField() end
		return hands[key]
	end
	view.triggerHook = function() end
	local callbacks = rawget(actor, "talents_on_combat_attack")
	view.fireTalentCheck = function(_, event)
		if event ~= "callbackOnCombatAttack" or callbacks and next(rawget(callbacks, "__priorities") or callbacks) then unavailableField() end
	end
	local copies = {}
	view.getTalentFromId = function(_, tid)
		if not tid then return end
		if copies[tid] then return copies[tid] end
		local def = rawget(talents.talents_def, tid)
		if not def or rawget(def, "id") ~= tid then return end
		local t = {id=tid, type={rawget(rawget(def, "type"), 1)}, is_spell=rawget(def, "is_spell") == true}
		for key, fn in next, def do
			if type(fn) == "function" and type(key) == "string" and (key:match("^get%u") or key=="range"
				or key=="knivesInfo" or key=="bonus" or tid=="T_ELEMENTAL_HARMONY" and key:match("^[a-z]+%u")) then
				t[key] = inspectionMethod(def, key, fn, talents.main_env)
			end
		end
		copies[tid] = t
		return t
	end
	view.callTalent = function(self, tid, key, ...)
		local t = self:getTalentFromId(tid)
		return t[key](self, t, ...)
	end
	setmetatable(view, {__index=function(_, key)
		if type(key) ~= "string" then return end
		if key:match("^T_") then return key end
		if not (key:match("^get%u") or key:match("^combat%u") or key:match("^rescale%u")
			or key == "knowTalent" or key == "alterTalentLevelRaw" or key == "isTalentActive" or key == "isUnarmed") then return end
		if class and engineMethod(class[key], "/mod/class/Actor.lua") and
			(key == "getTalentTypeMastery" or key == "alterTalentLevelRaw") then return class[key] end
		if combat and engineMethod(combat[key], "/mod/class/interface/Combat.lua") then return combat[key] end
		if stats and engineMethod(stats[key], "/engine/interface/ActorStats.lua") then return stats[key] end
		if talents and engineMethod(talents[key], "/engine/interface/ActorTalents.lua") then return talents[key] end
	end})
end

local function inspectionEffectValues(actor, viewer, id, def, params, checks, authorized, title_only)
	local registry = package.loaded["engine.interface.ActorTemporaryEffects"]
	if not registry or not rawequal(rawget(registry.tempeffect_def, id), def)
		or rawget(def, "id") ~= id or id ~= "EFF_"..rawget(def, "name") then return end
	local view = effectActor(actor, viewer, true)
	for _, key in ipairs{"damage_shield_absorb", "damage_shield_reflect", "displacement_shield",
		"kinspike_shield_absorb", "thermspike_shield_absorb", "chargespike_shield_absorb",
		"resonance_field_absorb", "time_shield_absorb", "clear_mind_immune", "max_life",
		"size_category", "brawler_block", "disarmed", "encased_in_ice", "spell_failure", "no_evasion", "x", "y"} do
		local v = rawget(actor, key)
		if type(v) == "number" or type(v) == "boolean" then view[key] = v end
	end
	local p = effectParameters(id, params, actor, view, authorized)
	if not p then return end
	for _, key in ipairs{"src", "target", "trgt"} do
		local entity = rawget(params, key)
		if entity then p[key] = rawequal(entity, actor) and view or effectActor(entity, viewer) end
	end
	if id == "EFF_PANICKED" and not p.src then p.src = effectActor(nil) end
	if id == "EFF_ZONE_AURA_CHALLENGE" and authorized then
		local quests = rawget(actor, "quests")
		local q = quests and rawget(quests, p.id_challenge_quest)
		if type(q) == "table" and type(rawget(q, "name")) == "string" then
			view.quests = {[p.id_challenge_quest]={name=rawget(q, "name")}}
			view.hasQuest = function(self, key) return self.quests[key] end
		end
	elseif id == "EFF_TIME_STOP" then
		-- The stock counter calls removeEffect when exhausted. Give it the
		-- energy value only and no route to resume animations.
		view.energy = effectNumbers(rawget(actor, "energy"))
		view.removeEffect = function() end
	elseif id == "EFF_STALKER" or id == "EFF_STALKED" then
		-- A remote stalker or prey is not necessarily visible. The stock
		-- description has a short form when no linked effect is available.
		local key = id == "EFF_STALKER" and "target" or "src"
		local other = rawget(params, key)
		local link = id == "EFF_STALKER" and "EFF_STALKED" or "EFF_STALKER"
		local subject = p[key]
		if subject and engineMethod(registry.hasEffect, "/engine/interface/ActorTemporaryEffects.lua") then
			subject.hasEffect, subject.tmp, subject[link] = registry.hasEffect, {}, link
			if rawequal(other, viewer) and type(other) == "table" and subject.damDesc then
				subject.tmp[link] = effectNumbers(rawget(other.tmp, link))
				if key == "src" then effectCombat(subject, other) end
			end
		end
	elseif id == "EFF_STARLIGHT_FATIGUE" and p.src and type(rawget(params, "src")) == "table" then
		p.src.summoner = effectActor(rawget(params.src, "summoner"), viewer)
	elseif id == "EFF_SEAL_FATE" then
		local spin = rawget(actor.tmp, "EFF_SPIN_FATE")
		view.EFF_SPIN_FATE = "EFF_SPIN_FATE"
		view.tmp = {EFF_SPIN_FATE=effectNumbers(spin)}
		if engineMethod(registry.hasEffect, "/engine/interface/ActorTemporaryEffects.lua") then view.hasEffect = registry.hasEffect end
	elseif id == "EFF_ELDRITCH_STONE" then
		local res = package.loaded["engine.interface.ActorResource"]
		local talents = package.loaded["engine.interface.ActorTalents"]
		local eq, minimum = rawget(actor, "equilibrium"), rawget(actor, "min_equilibrium")
		if type(eq) ~= "number" or type(minimum) ~= "number" then return end
		view.equilibrium, view.min_equilibrium = eq, minimum
		view.talents = effectNumbers(rawget(actor, "talents"))
		for _, key in ipairs{"getEquilibrium", "getMinEquilibrium"} do
			if res and engineMethod(res[key], "/engine/interface/ActorResource.lua") then view[key] = res[key] end
		end
		for _, key in ipairs{"knowTalent", "getTalentLevelRaw"} do
			if talents and engineMethod(talents[key], "/engine/interface/ActorTalents.lua") then view[key] = talents[key] end
		end
	elseif id == "EFF_PARRY" or id == "EFF_DUAL_WEAPON_DEFENSE" or id == "EFF_COUNTER_ATTACKING"
		or id == "EFF_DEFENSIVE_GRAPPLING" or id:match("^EFF_CURSE_OF_") then
		local methods = setmetatable({}, {__index=function(_, key)
			if key:match("^get%u") or key:match("chance$") then return effectMethod(rawget(def, key), registry, checks) end
		end})
		view[id] = id
		view.tempeffect_def = {[id]=methods}
		view.callEffect = function(self, which, key)
			if which == id then return methods[key](self, p) end
		end
	end
	if combatEffects[id] then effectCombat(view, actor, id) end
	local function read(key)
		local provider = rawget(def, key)
		local fn = safeCall(effectMethod, provider, registry, checks)
		if not fn and key == "long_desc" and id == "EFF_BEAR_TRAP" and rawget(def, "__chn_long_desc") then
			fn = safeCall(bearTrapDescription, provider, registry, checks)
		end
		if fn and key == "long_desc" and id == "EFF_TWIST_FATE" then
			-- Reuse the talent sheet's validated anomaly provider, not a
			-- callback taken from the effect or the actor.
			local talents = package.loaded["engine.interface.ActorTalents"]
			local talent = type(p.talent) == "string" and rawget(talents.talents_def, p.talent)
			if not talent then return end
			local body = safeCall(inspectedDescription, actor, {id=p.talent, talent=talent}, true)
			if type(body) ~= "string" then return end
			view.getTalentFromId = function(_, tid)
				if tid == p.talent then return {name=talent.name, info=function() return body end} end
			end
		end
		if fn then return sheetCall(fn, view, p) end
	end
	local charges = read("charges")
	local name = read("display_desc")
	if title_only then return charges, name end
	-- Predator scans live level entities, including unseen actors.
	local desc
	if id == "EFF_PREDATOR" then desc = sheetCall(predatorDescription, def, registry, checks, view, p)
	else desc = read("long_desc") end
	return charges, name, desc
end

local function effectText(eff_id, e, cv, raw_name, long_desc)
	if eff_id == "EFF_TIME_STOP" and (type(cv) ~= "number" or cv <= 0) then cv = nil end
	local charges
	if type(cv) == "number" or type(cv) == "string" and cv ~= "" then charges = _M.stripColorCodes(tostring(cv)) end
	if type(e.display_desc) == "string" then raw_name = e.display_desc end
	if type(raw_name) ~= "string" or raw_name == "" then
		raw_name = e.desc or e.name or tostring(eff_id)
	end
	local name = _M.stripColorCodes(tostring(raw_name))
	return name, charges, type(long_desc) == "string" and safeMarkup(long_desc) or nil
end

-- The HUD owns the current player, but external effect sources may be hidden.
function _M.playerEffectText(player, id, def, params, title_only)
	if not player or player ~= game.player or not player.tmp or player.tmp[id] ~= params
		or not player.tempeffect_def or player.tempeffect_def[id] ~= def then return end
	return effectText(id, def, safeCall(inspectionEffectValues, player, player, id, def, params, {}, true, title_only))
end

--- Extract active effects & sustains following Actor.lua:2339-2353 duration rules (dur + 1 / decrease).
function _M.extractEffects(actor, sheet, authorized, source, viewer)
	local checks = {}
	local buffs = {}
	local debuffs = {}
	local sustains = {}
	if type(actor) ~= "table" then
		return { buffs = buffs, debuffs = debuffs, sustains = sustains }
	end

	-- Active sustains
	if type(actor.sustain_talents) == "table" then
		for tid, act in pairs(actor.sustain_talents) do
			if act then
				local t = (type(actor.getTalentFromId) == "function" and safeCall(actor.getTalentFromId, actor, tid))
					or (type(actor.talents_def) == "table" and actor.talents_def[tid])
					or nil
				if t and t.hide ~= "always" and t.hide ~= true then
					local name = _M.stripColorCodes(t.name or tostring(tid))
					local extra = nil
					if type(act) == "table" and type(act.nb) == "number" and act.nb > 0 then
						extra = "x" .. tostring(math.floor(act.nb))
					end
					local entry = {
						id = tid,
						name = name,
						is_sustain = true,
						talent = t,
						charges = extra,
						label = extra and ("%s (%s)"):format(name, extra) or name,
					}
					sustains[#sustains + 1] = entry
					buffs[#buffs + 1] = entry
				end
			end
		end
	end

	-- Temporary effects (actor.tmp)
	if type(actor.tmp) == "table" then
		local defs = actor.tempeffect_def or {}
		for eff_id, p in pairs(actor.tmp) do
			local e = defs[eff_id]
			if type(e) == "table" and not e.hide and not e.no_display and not e.internal then
				local dec = e.decrease
				local dur = nil
				if (dec == nil or type(dec) == "number" and dec > 0) and type(p) == "table" and type(p.dur) == "number" then
					dur = math.floor(p.dur) + 1
				end
				local cv, raw_name, long_desc
				if not package.loaded["engine.interface.ActorTemporaryEffects"] then
					if not sheet or authorized then
						cv = safeCall(literalText, e.charges)
						raw_name = safeCall(literalText, e.display_desc)
						long_desc = safeCall(literalText, e.long_desc)
					end
				else
					local owner = source or actor
					local params = type(owner.tmp) == "table" and rawget(owner.tmp, eff_id)
					local observer = viewer or (game and game.player)
					local trusted = authorized or (not sheet and (eff_id == "EFF_CRYSTAL_BUFF" or eff_id == "EFF_ZONE_AURA_CHALLENGE") and sheetAccess(owner, observer))
					cv, raw_name, long_desc = safeCall(inspectionEffectValues, owner, observer, eff_id, e, params, checks, trusted)
				end
				local name, charges, desc = effectText(eff_id, e, cv, raw_name, long_desc)
				local suffix = ""
				if dur and charges then
					suffix = ("(%d, %s)"):format(dur, charges)
				elseif dur then
					suffix = ("(%d)"):format(dur)
				elseif charges then
					suffix = ("(%s)"):format(charges)
				end
				local entry = {
					id = eff_id,
					name = name,
					dur = dur,
					charges = charges,
					eff_type = e.type or "other",
					status = e.status or "beneficial",
					label = name .. suffix,
					desc = desc,
				}
				if e.status == "detrimental" then
					entry.disease = type(e.subtype) == "table" and e.subtype.disease or false
					local kind = entry.disease and mtr("Dis", "疾病")
						or e.type == "physical" and mtr("Phys", "物理")
						or e.type == "magical" and mtr("Mag", "魔法")
						or e.type == "mental" and mtr("Ment", "精神")
						or mtr("Other", "其他")
					entry.label = entry.label .. " [" .. kind .. "]"
					debuffs[#debuffs + 1] = entry
				else
					buffs[#buffs + 1] = entry
				end
			end
		end
	end

	local function sortEffects(a, b)
		if (a.is_sustain == true) ~= (b.is_sustain == true) then
			return a.is_sustain ~= true -- timed buffs first, then sustains
		end
		local da, db = a.dur or 99999, b.dur or 99999
		if da ~= db then return da < db end
		if a.name ~= b.name then return a.name < b.name end
		return tostring(a.id) < tostring(b.id)
	end
	table.sort(buffs, sortEffects)
	table.sort(debuffs, sortEffects)
	table.sort(sustains, function(a, b)
		if a.name ~= b.name then return a.name < b.name end
		return tostring(a.id) < tostring(b.id)
	end)

	return { buffs = buffs, debuffs = debuffs, sustains = sustains }
end

local function computeResistSafe(actor, dt)
	if type(actor.combatGetResist) == "function" then
		local v = safeCall(actor.combatGetResist, actor, dt)
		if type(v) == "number" then return v end
	end
	local r = type(actor.resists) == "table" and actor.resists or {}
	local caps = type(actor.resists_cap) == "table" and actor.resists_cap or {}
	local raw = (r[dt] or 0) + (r.all or 0)
	local cap = (caps[dt] or 0) + (caps.all or 70)
	if raw > cap then return cap end
	return raw
end

-- These vanilla tdesc values are chances or resource costs, not damage.
-- Describe them without invoking arbitrary damage-type callbacks (some write globals).
local retaliation_effects = {
	ITEM_DARKNESS_NUMBING = {"chance to reduce damage dealt", "几率降低伤害"},
	ITEM_MIND_EXPOSE = {"chance to reduce saves and defense", "几率降低豁免和闪避"},
	ITEM_TEMPORAL_ENERGIZE = {"chance to gain 10% of a turn (3/turn)", "几率获得10%回合（每回合3次）"},
	ITEM_ACID_CORRODE = {"chance to reduce armor", "几率降低护甲"},
	ITEM_BLIGHT_DISEASE = {"chance to reduce Str, Dex and Con", "几率降低力量、敏捷和体质"},
	ITEM_ANTIMAGIC_MANABURN = {"arcane resource burn", "奥术资源燃烧"},
	ITEM_NATURE_SLOW = {"chance to slow global speed", "几率降低全局速度"},
	ITEM_ANTIMAGIC_SCOURING = {"chance to reduce powers by 20%", "几率降低强度20%"},
	ITEM_LIGHTNING_DAZE = {"chance to daze at turn end", "几率在回合结束时眩晕"},
	ITEM_LIGHT_BLIND = {"chance to blind", "几率致盲"},
	ITEM_MIND_GLOOM = {"chance to cause random gloom", "几率造成随机阴郁效果"},
	PESTILENT_BLIGHT = {"chance to cause random blight", "几率造成随机枯萎效果"},
}

--- Extract non-zero resists (partitioned into vulnerabilities < 0 and resistances > 0),
-- all/absolute/speed resists, damage affinities, flat damage armor, and melee retaliation.
function _M.extractResists(actor)
	local out = {
		all = nil,
		all_cap = nil,
		absolute = nil,
		absolute_cap = nil,
		speed_resist = nil,
		vulnerabilities = {},
		resistances = {},
		actor_type_resists = {},
		affinities = {},
		flat_armor = {},
		retaliation = {},
		retaliation_total = 0,
	}
	if type(actor) ~= "table" then return out end

	local r = type(actor.resists) == "table" and actor.resists or {}
	local caps = type(actor.resists_cap) == "table" and actor.resists_cap or {}

	if type(r.all) == "number" and r.all ~= 0 then
		local cap = type(caps.all) == "number" and caps.all or 100
		local eff = math.floor(math.min(r.all, cap) + 0.5)
		if eff ~= 0 then
			out.all = eff
			out.all_cap = math.floor(cap + 0.5)
		end
	end
	if type(r.absolute) == "number" and r.absolute ~= 0 then
		local cap = type(caps.absolute) == "number" and caps.absolute or 70
		local eff = math.floor(math.min(r.absolute, cap) + 0.5)
		if eff ~= 0 then
			out.absolute = eff
			out.absolute_cap = math.floor(cap + 0.5)
		end
	end
	if actorAttr(actor, "speed_resist") then
		local cap = actor.speed_resist_cap or 70
		local gs = actor.global_speed or 1
		local ms = actor.movement_speed or 1
		local sres = math.floor((100 - util.bound(gs * ms, 1 - cap / 100, 1) * 100) + 0.5)
		if sres > 0 then
			out.speed_resist = sres
		end
	end

	-- Collect damage types from DamageType.dam_def and actor.resists keys
	local seen_dt = {}
	local dtypes = {}
	if DamageType and type(DamageType.dam_def) == "table" then
		for _, def in pairs(DamageType.dam_def) do
			if type(def) == "table" and def.type then
				local dt = DamageType[def.type] or def.type
				if not seen_dt[dt] then
					seen_dt[dt] = true
					dtypes[#dtypes + 1] = dt
				end
			end
		end
	end
	for dt in pairs(r) do
		if dt ~= "all" and dt ~= "absolute" and not seen_dt[dt] then
			seen_dt[dt] = true
			dtypes[#dtypes + 1] = dt
		end
	end

	for _, dt in ipairs(dtypes) do
		local raw = r[dt]
		if type(raw) == "number" and raw ~= 0 then
			local val = math.floor(computeResistSafe(actor, dt) + 0.5)
			if val ~= 0 then
				local cap = math.floor(((caps[dt] or 0) + (caps.all or 70)) + 0.5)
				local item = {
					type = dt,
					name = damageTypeName(dt),
					color = damageTypeColor(dt),
					value = val,
					cap = cap,
				}
				if val < 0 then
					out.vulnerabilities[#out.vulnerabilities + 1] = item
				else
					out.resistances[#out.resistances + 1] = item
				end
			end
		end
	end

	table.sort(out.vulnerabilities, function(a, b)
		if a.value ~= b.value then return a.value < b.value end
		return a.name < b.name
	end)
	table.sort(out.resistances, function(a, b)
		if a.value ~= b.value then return a.value > b.value end
		return a.name < b.name
	end)

	-- Resists vs actor types
	if type(actor.resists_actor_type) == "table" then
		local cap = actor.resists_cap_actor_type or 100
		for at, val in pairs(actor.resists_actor_type) do
			if type(val) == "number" and val ~= 0 then
				out.actor_type_resists[#out.actor_type_resists + 1] = {
					type = at,
					name = tostring(at):gsub("^%l", string.upper),
					value = math.floor(val + 0.5),
					cap = math.floor(cap + 0.5),
				}
			end
		end
		table.sort(out.actor_type_resists, function(a, b)
			if a.value ~= b.value then return a.value > b.value end
			return a.name < b.name
		end)
	end

	-- Keep signed effective values at full precision until sheet comparison.
	-- The vanilla flat armor getter also adds the global value to each type.
	local function bonuses(values, rows)
		if type(values) ~= "table" then return end
		local base = type(values.all) == "number" and values.all or 0
		for dt, val in pairs(values) do
			if type(val) == "number" and val ~= 0 then
				rows[#rows + 1] = {
					type = dt,
					name = dt == "all" and mtr("All", "全属性") or damageTypeName(dt),
					color = dt == "all" and "#LIGHT_BLUE#" or damageTypeColor(dt),
					value = dt == "all" and val or val + base,
				}
			end
		end
		table.sort(rows, function(a, b)
			if a.value ~= b.value then return a.value > b.value end
			return a.name < b.name
		end)
	end
	bonuses(actor.damage_affinity, out.affinities)
	bonuses(actor.flat_damage_armor, out.flat_armor)

	if type(actor.on_melee_hit) == "table" then
		local total = 0
		for dt, v in pairs(actor.on_melee_hit) do
			local raw_dam = type(v) == "number" and v or (type(v) == "table" and type(v.dam) == "number" and v.dam) or 0
			if raw_dam ~= 0 then
				local def = DamageType and safeCall(DamageType.get, DamageType, dt)
				local key = retaliation_effects[dt] and dt or def and def.type
				local effect = retaliation_effects[key]
				local val = raw_dam
				if not effect and type(actor.damDesc) == "function" then
					local scaled = sheetCall(actor.damDesc, actor, dt, raw_dam)
					if type(scaled) == "number" then val = scaled end
				end
				if not effect then total = total + val end
				out.retaliation[#out.retaliation + 1] = {
					description = effect and mtr(effect[1], effect[2]),
					chance = effect and key ~= "ITEM_ANTIMAGIC_MANABURN",
					type = dt,
					name = damageTypeName(dt),
					color = damageTypeColor(dt),
					value = val,
				}
			end
		end
		out.retaliation_total = math.floor(total + 0.5)
		table.sort(out.retaliation, function(a, b)
			if a.value ~= b.value then return a.value > b.value end
			return a.name < b.name
		end)
	end

	return out
end

--- Extract strictly vanilla-public, zero-RNG, side-effect-free offensive bonuses:
-- positive inc_damage (including .all) and positive resists_pen (including .all),
-- matching CharacterSheet.lua:1643-1680 semantics without ever touching AI or cooldowns.
function _M.extractOffense(actor)
	local inc_list = {}
	local pen_list = {}
	if type(actor) ~= "table" then
		return { inc_damage = inc_list, resists_pen = pen_list }
	end

	local function collectDtypes(tbl)
		local seen_dt = {}
		local dtypes = {}
		if DamageType and type(DamageType.dam_def) == "table" then
			for _, def in pairs(DamageType.dam_def) do
				if type(def) == "table" and def.type then
					local dt = DamageType[def.type] or def.type
					if not seen_dt[dt] then
						seen_dt[dt] = true
						dtypes[#dtypes + 1] = dt
					end
				end
			end
		end
		for dt in pairs(tbl) do
			if dt ~= "all" and not seen_dt[dt] then
				seen_dt[dt] = true
				dtypes[#dtypes + 1] = dt
			end
		end
		return dtypes
	end

	local inc = type(actor.inc_damage) == "table" and actor.inc_damage or nil
	if inc then
		local inc_all_raw = type(inc.all) == "number" and inc.all or 0
		if inc_all_raw > 0 then
			-- Match CharacterSheet.lua:1643-1649 by displaying raw inc_damage.all for the All entry.
			local val = math.floor(inc_all_raw + 0.5)
			if val > 0 then
				inc_list[#inc_list + 1] = {
					type = "all",
					name = mtr("All", "全伤"),
					color = "#LIGHT_BLUE#",
					value = val,
				}
			end
		end
		for _, dt in ipairs(collectDtypes(inc)) do
			local raw = inc[dt]
			if type(raw) == "number" and raw > 0 then
				local eff = (type(actor.combatGetDamageIncrease) == "function" and safeCall(actor.combatGetDamageIncrease, actor, dt)) or (raw + inc_all_raw)
				if type(eff) == "number" then
					local val = math.floor(eff + 0.5)
					if val > 0 then
						inc_list[#inc_list + 1] = {
							type = dt,
							name = damageTypeName(dt),
							color = damageTypeColor(dt),
							value = val,
						}
					end
				end
			end
		end
		table.sort(inc_list, function(a, b)
			if a.value ~= b.value then return a.value > b.value end
			if a.name ~= b.name then return a.name < b.name end
			return tostring(a.type) < tostring(b.type)
		end)
	end

	local pen = type(actor.resists_pen) == "table" and actor.resists_pen or nil
	if pen then
		local pen_all_raw = type(pen.all) == "number" and pen.all or 0
		if pen_all_raw > 0 then
			-- NOTE: Combat:combatGetResistPen("all") double-counts resists_pen.all; cap directly like CharacterSheet.lua.
			local val = math.floor(math.min(pen_all_raw, 70) + 0.5)
			if val > 0 then
				pen_list[#pen_list + 1] = {
					type = "all",
					name = mtr("All", "全穿"),
					color = "#LIGHT_BLUE#",
					value = val,
				}
			end
		end
		for _, dt in ipairs(collectDtypes(pen)) do
			local raw = pen[dt]
			if type(raw) == "number" and raw > 0 then
				local eff = (type(actor.combatGetResistPen) == "function" and safeCall(actor.combatGetResistPen, actor, dt)) or (raw + pen_all_raw)
				if type(eff) == "number" then
					local val = math.floor(math.min(70, eff) + 0.5)
					if val > 0 then
						pen_list[#pen_list + 1] = {
							type = dt,
							name = damageTypeName(dt),
							color = damageTypeColor(dt),
							value = val,
						}
					end
				end
			end
		end
		table.sort(pen_list, function(a, b)
			if a.value ~= b.value then return a.value > b.value end
			if a.name ~= b.name then return a.name < b.name end
			return tostring(a.type) < tostring(b.type)
		end)
	end

	return {
		inc_damage = inc_list,
		resists_pen = pen_list,
	}
end

--- Extract all 5 actor speeds and separate abnormal (non-100%) speeds for summary.
function _M.extractSpeeds(actor)
	local all = {}
	local abnormal = {}
	if type(actor) ~= "table" then
		return { all = all, abnormal = abnormal, global_pct = 100 }
	end

	local function speedPct(kind, raw_field)
		if kind == "global" then
			local gs = type(actor.global_speed) == "number" and actor.global_speed or 1
			return math.floor(gs * 100 + 0.5)
		end
		if type(actor.getSpeed) == "function" then
			local cost = safeCall(actor.getSpeed, actor, kind)
			if type(cost) == "number" and cost > 0 then
				return math.floor((100 / cost) + 0.5)
			end
		end
		local raw = type(actor[raw_field]) == "number" and actor[raw_field] or 1
		if raw <= 0 then raw = 1 end
		return math.floor(raw * 100 + 0.5)
	end

	local defs = {
		{ id = "global", en = "Global", zh = "整体速度", short_en = "Spd", short_zh = "速", raw = "global_speed" },
		{ id = "movement", en = "Movement", zh = "移动速度", short_en = "Mov", short_zh = "移速", raw = "movement_speed" },
		{ id = "weapon", en = "Attack", zh = "攻击速度", short_en = "Atk", short_zh = "攻速", raw = "combat_physspeed" },
		{ id = "spell", en = "Spell", zh = "施法速度", short_en = "Spl", short_zh = "施法", raw = "combat_spellspeed" },
		{ id = "mind", en = "Mental", zh = "精神速度", short_en = "Mnd", short_zh = "精神", raw = "combat_mindspeed" },
	}

	local global_pct = 100
	for _, d in ipairs(defs) do
		local pct = speedPct(d.id, d.raw)
		if d.id == "global" then global_pct = pct end
		local entry = {
			id = d.id,
			label = mtr(d.en, d.zh),
			short = mtr(d.short_en, d.short_zh),
			pct = pct,
		}
		all[#all + 1] = entry
		if math.abs(pct - 100) >= 1 then
			abnormal[#abnormal + 1] = entry
		end
	end

	return { all = all, abnormal = abnormal, global_pct = global_pct }
end

local TIER_META = {
	[1] = { key = "prodigy", en = "Prodigies", zh = "觉醒技能", color = "#GOLD#" },
	[2] = { key = "sustain", en = "Active Sustains", zh = "持续激活", color = "#ORANGE#" },
	[3] = { key = "instant", en = "Instants & Inscriptions", zh = "瞬发与纹身", color = "#AQUAMARINE#" },
	[4] = { key = "activated", en = "Activated", zh = "主动技能", color = "#LIGHT_GREEN#" },
	[5] = { key = "passive", en = "Passive", zh = "被动技能", color = "#LIGHT_STEEL_BLUE#" },
}
_M.TALENT_TIERS = TIER_META

--- Extract known talents grouped & sorted by tactical threat.
-- STRICT ANTI-SPOILER: never reads or exposes talents_cd for enemies / non-party NPCs!
function _M.extractTalents(actor, viewer, sheet)
	local list = {}
	local groups = {}
	for i = 1, 5 do
		groups[i] = { tier = i, key = TIER_META[i].key, title = mtr(TIER_META[i].en, TIER_META[i].zh), color = TIER_META[i].color, items = {} }
	end
	if type(actor) ~= "table" then
		return { list = list, groups = groups, can_see_cd = false }
	end

	local can_see_cd = _M.canViewCooldowns(actor, viewer, sheet)
	local trusted = sheet and sheetAccess(actor, viewer)
	if sheet then actor = _M.sheetActorView(actor, can_see_cd) end
	local seen = {}

	local function collectTalent(tid, t)
		if not tid or seen[tid] then return end
		seen[tid] = true
		if tid == "T_ATTACK" or (actor.T_ATTACK and tid == actor.T_ATTACK) then return end
		if type(tid) == "string" and tid:find("_POOL$") then return end
		if type(t) ~= "table" then return end
		if t.hide == "always" or t.hide == true or t.is_pool then return end

		local knows = false
		if type(actor.knowTalent) == "function" then
			knows = safeCall(actor.knowTalent, actor, tid) and true or false
		elseif type(actor.talents) == "table" then
			knows = (actor.talents[tid] or 0) > 0
		end
		if not knows then return end

		local raw_lvl = 1
		if type(actor.getTalentLevelRaw) == "function" then
			raw_lvl = safeCall(actor.getTalentLevelRaw, actor, t) or safeCall(actor.getTalentLevelRaw, actor, tid) or 1
		elseif type(actor.talents) == "table" and type(actor.talents[tid]) == "number" then
			raw_lvl = actor.talents[tid]
		end
		local eff_lvl = raw_lvl
		if type(actor.getTalentLevel) == "function" then
			eff_lvl = safeCall(actor.getTalentLevel, actor, t) or safeCall(actor.getTalentLevel, actor, tid) or raw_lvl
		end

		local ttype = (type(t.type) == "table" and t.type[1]) or ""
		local is_prodigy = (t.uber == true) or (t.is_prodigy == true) or (type(ttype) == "string" and ttype:find("^uber/") ~= nil)
		local is_inscription = (type(ttype) == "string" and ttype:find("^inscriptions/") ~= nil) or (t.is_inscription == true)
		local is_active = false
		if type(actor.isTalentActive) == "function" then
			is_active = safeCall(actor.isTalentActive, actor, tid) and true or false
		elseif type(actor.sustain_talents) == "table" then
			is_active = actor.sustain_talents[tid] and true or false
		end

		local is_instant = false
		if t.mode == "activated" then
			local no_e = t.no_energy
			if type(no_e) == "function" then
				if not sheet then
					no_e = safeCall(no_e, actor, t)
				elseif trusted then
					no_e = sheetCall(no_e, _M.sheetActorView(actor), sheetCopy(t, {}))
				else
					no_e = false
				end
			end
			is_instant = (no_e == true)
		end

		local tier
		if is_prodigy then
			tier = 1
		elseif is_active and t.mode == "sustained" then
			tier = 2
		elseif is_instant or is_inscription then
			tier = 3
		elseif t.mode == "activated" or t.mode == "sustained" then
			tier = 4
		else
			tier = 5
		end

		local cd = nil
		local cd_text = nil
		if can_see_cd then
			local raw_cd = nil
			if type(actor.isTalentCoolingDown) == "function" then
				raw_cd = safeCall(actor.isTalentCoolingDown, actor, t)
			elseif type(actor.talents_cd) == "table" then
				raw_cd = actor.talents_cd[tid]
			end
			if type(raw_cd) == "number" and raw_cd > 0 then
				cd = math.floor(raw_cd + 0.5)
				cd_text = (mtr("CD %dt", "冷却%d回")):format(cd)
			elseif t.mode == "activated" then
				cd = 0
				cd_text = sheet and util.isZhHans and util.isZhHans() and "就绪" or mtr("Ready", "就绪")
			end
		end

		local name = _M.stripColorCodes(t.name or tostring(tid))
		local group_label = ttype ~= "" and ttype or mtr("Other", "其他")
		if type(actor.getTalentTypeFrom) == "function" and ttype ~= "" then
			local tt_def = safeCall(actor.getTalentTypeFrom, actor, ttype)
			if type(tt_def) == "table" and tt_def.name then
				local cat = ttype:gsub("/.*", "")
				group_label = cat .. "/" .. tostring(tt_def.name)
			end
		end

		local item = {
			id = tid,
			talent = t,
			name = name,
			raw_level = math.floor(raw_lvl + 0.5),
			level = eff_lvl,
			mode = t.mode or "passive",
			tier = tier,
			tier_color = TIER_META[tier].color,
			is_prodigy = is_prodigy,
			is_active = is_active,
			is_instant = is_instant,
			is_inscription = is_inscription,
			group_label = group_label,
			cd = cd,
			cd_text = cd_text,
		}
		list[#list + 1] = item
		groups[tier].items[#groups[tier].items + 1] = item
	end

	if type(actor.talents) == "table" then
		for tid, lvl in pairs(actor.talents) do
			if type(lvl) == "number" and lvl > 0 then
				local t = (type(actor.getTalentFromId) == "function" and safeCall(actor.getTalentFromId, actor, tid))
					or (type(actor.talents_def) == "table" and actor.talents_def[tid])
					or nil
				collectTalent(tid, t)
			end
		end
	end
	if type(actor.talents_def) == "table" then
		for tid, t in pairs(actor.talents_def) do
			if not seen[tid] then
				collectTalent(tid, t)
			end
		end
	end

	local function cmpThreat(a, b)
		if a.tier ~= b.tier then return a.tier < b.tier end
		if a.raw_level ~= b.raw_level then return a.raw_level > b.raw_level end
		if a.name ~= b.name then return a.name < b.name end
		return tostring(a.id) < tostring(b.id)
	end
	table.sort(list, cmpThreat)
	for i = 1, 5 do
		table.sort(groups[i].items, cmpThreat)
	end

	return { list = list, groups = groups, can_see_cd = can_see_cd }
end

--- Fail-closed object identification check.
-- Requires callable o.isIdentified returning explicit true; missing method, throwing method,
-- false, or nil all fail closed to false (unidentified).
function _M.isObjectIdentified(o)
	if type(o) ~= "table" then return false end
	if type(o.isIdentified) ~= "function" then return false end
	local ok, res = pcall(o.isIdentified, o)
	return (ok and res == true) and true or false
end

--- Safe anti-spoiler object display name (NEVER passes force_id = true; NEVER leaks raw o.name!).
local function objectName(o, is_id, call)
	if is_id then
		if type(o.getName) == "function" then
			local s = call(o.getName, o, { do_color = true, no_image = true, no_add_name = true, no_count = true })
			if type(s) == "table" and type(s.toString) == "function" then s = call(s.toString, s) end
			if type(s) == "string" and s ~= "" then return safeMarkup(s) end
		end
		if type(o.getShortName) == "function" then
			local s = call(o.getShortName, o, { do_color = true, no_image = true, no_add_name = true })
			if type(s) == "table" and type(s.toString) == "function" then s = call(s.toString, s) end
			if type(s) == "string" and s ~= "" then return safeMarkup(s) end
		end
		return mtr("Item", "物品")
	end

	-- Unidentified or unknown identification status: fail closed!
	-- NEVER call o:getName(), o:getShortName(), or read raw o.name (Object:getName leaks
	-- self.name when getUnidentifiedName() returns nil).
	if type(o.getUnidentifiedName) == "function" then
		local s = call(o.getUnidentifiedName, o)
		if type(s) == "string" and s ~= "" then
			local clean = s:gsub("~", ""):gsub("&", "a")
			if clean ~= "" then return safeMarkup(clean) end
		end
	end
	return mtr("Unidentified item", "未鉴定物品")
end

function _M.getSafeObjectName(o)
	if type(o) ~= "table" then return "" end
	return objectName(o, _M.isObjectIdentified(o), safeCall)
end

--- Safe anti-spoiler object detail description (NEVER passes force_id = true; NEVER calls getDesc on unidentified!).
function _M.getSafeObjectDesc(o, actor, sheet)
	if sheet then
		o = sheetCopy(o, {})
		actor = _M.sheetActorView(actor)
	end
	if type(o) ~= "table" then return "" end
	local call = sheet and sheetCall or safeCall
	if not call(_M.isObjectIdentified, o) then
		return objectName(o, false, call) .. "\n\n#GREY#" .. mtr("Unidentified item.", "未鉴定物品。") .. "#LAST#"
	end
	if sheet then o.tinker = nil end
	if type(o.getDesc) == "function" then
		local d = call(o.getDesc, o, { do_color = true }, nil, true, actor)
		if type(d) == "string" and d ~= "" then return d end
		if type(d) == "table" and type(d.toString) == "function" then
			local s = safeCall(d.toString, d)
			if type(s) == "string" and s ~= "" then return s end
		end
	end
	return objectName(o, true, call)
end

local WEAPON_SLOT_REMAP = {
	MAINHAND = "QS_MAINHAND",
	OFFHAND = "QS_OFFHAND",
	PSIONIC_FOCUS = "QS_PSIONIC_FOCUS",
	QUIVER = "QS_QUIVER",
}

function _M.hasQuickSwitchWeaponSlots(actor)
	if not actor or not actor.quickSwitchWeapons or type(actor.inven) ~= "table" then return false end
	for _, qs in pairs(WEAPON_SLOT_REMAP) do
		if type(actor.inven[actor["INVEN_" .. qs] or qs]) == "table" then return true end
	end
	return false
end

--- Extract worn equipment without equipping, swapping or identifying anything.
function _M.extractEquipment(actor, equip_set, sheet)
	local slots = {}
	if type(actor) ~= "table" or type(actor.inven) ~= "table" then return slots end
	local show_off = (equip_set == "off") ~= (not not actor.off_weapon_slots)
	local function addSlot(id, name, label)
		local qs = WEAPON_SLOT_REMAP[name]
		if show_off and qs then
			local other = actor["INVEN_" .. qs] or qs
			if sheet or type(actor.inven[other]) == "table" then id = other end
		end
		local inv = actor.inven[id] or {}
		if #inv == 0 then
			slots[#slots + 1] = {
				slot_id = id, slot_name = label, identified = true,
				display_name = "#GREY#" .. mtr("(empty)", "(空)") .. "#LAST#",
			}
		end
		for idx, item in ipairs(inv) do
			local o = sheet and sheetCopy(item, {}) or item
			local call = sheet and sheetCall or safeCall
			local known = call(_M.isObjectIdentified, o)
			local attachment = sheet and known and o.tinker
			if sheet then o.tinker = nil end
			slots[#slots + 1] = {
				slot_id = id, slot_name = label, item_idx = idx, object = o,
				identified = known, display_name = objectName(o, known, call),
			}
			if sheet and known then
				local tinker = attachment or (type(o.getTinker) == "function" and sheetCall(o.getTinker, o))
				if type(tinker) == "table" then
					tinker = sheetCopy(tinker, {})
					local identified = call(_M.isObjectIdentified, tinker)
					slots[#slots + 1] = {
						slot_id = id, slot_name = mtr("Tinker", "插件"), item_idx = idx,
						is_tinker = true, object = tinker, identified = identified,
						display_name = objectName(tinker, identified, call),
					}
				end
			end
		end
	end
	for id, def in ipairs(actor.inven_def or {}) do
		if type(def) == "table" and def.is_worn == true and def.is_shown_equip ~= false and not (def.infos and def.infos.etheral)
			and type(actor.inven[id]) == "table" then
			addSlot(id, def.short_name or def.name, def.name or def.short_name or tostring(id))
		end
	end
	if #slots == 0 then
		local keys = {}
		for id, inv in pairs(actor.inven) do
			if type(inv) == "table" and inv.worn == true then keys[#keys + 1] = id end
		end
		table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
		for _, id in ipairs(keys) do
			local inv = actor.inven[id]
			local name = inv.short_name or id
			for main in pairs(WEAPON_SLOT_REMAP) do
				if id == actor["INVEN_" .. main] then name = main end
			end
			if not sheet or not tostring(name):match("^QS_") then addSlot(id, name, inv.name or tostring(id)) end
		end
	end
	return slots
end

local function isFiniteNumber(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function getActorInvenList(actor, inven_key, const_key)
	if type(actor) ~= "table" then return nil end
	local id = (const_key and actor[const_key]) or inven_key
	if type(actor.getInven) == "function" then
		local inv = safeCall(actor.getInven, actor, id)
		if type(inv) ~= "table" and id ~= inven_key then
			inv = safeCall(actor.getInven, actor, inven_key)
		end
		if type(inv) == "table" then return inv end
	end
	if type(actor.inven) == "table" then
		local inv = actor.inven[id] or actor.inven[inven_key]
		if type(inv) == "table" then return inv end
	end
	return nil
end

local function isActualOffhandWeapon(actor, obj, off_stats)
	if type(obj) ~= "table" then return false end
	-- Reject fallback to actor's innate unarmed combat table
	if type(off_stats) == "table" and actor.combat ~= nil
		and off_stats.mean == actor.combat and obj.combat ~= actor.combat then
		return false
	end
	-- Offhand archery weapons only count when actually firing ranged
	if obj.archery then
		return type(off_stats) == "table" and not not off_stats.archery
	end
	-- Prefer real Combat:getObjectCombat(obj, "offhand"): returns obj.combat for weapons,
	-- obj.special_combat for Stone Warden shields, and nil for ordinary non-weapon shields/armor.
	if type(actor.getObjectCombat) == "function" then
		local oc = safeCall(actor.getObjectCombat, actor, obj, "offhand")
		return type(oc) == "table"
	end
	return type(obj.combat) == "table"
end

--- Extract zero-RNG, zero-mutation combat stats (damage_main, damage_off, damage_text,
-- is_ranged, accuracy, armor, hardiness, defense, powers, saves).
-- Keep numeric projections separate from identification-aware equipment labels.
function _M.extractCombatStats(actor)
	local out = {
		attacks = {},
		damage_main = nil,
		damage_off = nil,
		damage_text = nil,
		is_ranged = false,
		armor = nil,
		hardiness = nil,
		defense = nil,
		accuracy = nil,
		phys_power = nil,
		spell_power = nil,
		mind_power = nil,
		phys_save = nil,
		spell_save = nil,
		mind_save = nil,
	}
	if type(actor) ~= "table" then return out end

	local function numMethod(method_name, ...)
		if type(actor[method_name]) == "function" then
			local v = safeCall(actor[method_name], actor, ...)
			if isFiniteNumber(v) then return math.floor(v + 0.5) end
		end
		return nil
	end

	withZeroRngCanSee(actor, function()
		local main_stats = nil
		out.armor = numMethod("combatArmor")
		out.hardiness = numMethod("combatArmorHardiness")
		out.defense = numMethod("combatDefense", true)
		out.phys_power = numMethod("combatPhysicalpower")
		out.spell_power = numMethod("combatSpellpower")
		out.mind_power = numMethod("combatMindpower")
		out.phys_save = numMethod("combatPhysicalResist", true)
		out.spell_save = numMethod("combatSpellResist", true)
		out.mind_save = numMethod("combatMentalResist", true)

		if type(actor.getCombatStats) == "function" then
			local main = getActorInvenList(actor, "MAINHAND", "INVEN_MAINHAND")
			local off = getActorInvenList(actor, "OFFHAND", "INVEN_OFFHAND")
			local disabled = actorAttr(actor, "disarmed")
			local function project(mode, slot, index, obj)
				local id = actor["INVEN_" .. slot] or slot
				-- Actor:getCombatStats increments this attribute before querying damage.
				-- Restore the exact raw slot even on a thrown error or inherited value.
				local prior = rawget(actor, "use_psi_combat")
				-- A zero index selects innate combat even with a nonweapon in the hand.
				local stats = safeCall(actor.getCombatStats, actor, mode, id, mode == "barehand" and 0 or index)
				if mode == "psionic" then rawset(actor, "use_psi_combat", prior) end
				if type(stats) ~= "table" or not isFiniteNumber(stats.dmg) or stats.dmg < 0 then return end
				if mode == "mainhand" and obj and obj.archery and not stats.archery then return end
				local dmg = math.floor(stats.dmg)
				if mode == "offhand" then
					if dmg <= 0 or not isActualOffhandWeapon(actor, obj or stats.obj, stats) then return end
					out.damage_off = out.damage_off or dmg
				elseif mode ~= "psionic" and not main_stats then
					main_stats = stats
					out.damage_main = dmg
					out.is_ranged = not not stats.archery
				end
				out.attacks[#out.attacks + 1] = {mode = mode, index = index, object = obj, damage = dmg}
			end

			if not disabled then
				local dual
				if not main and not actor.getInven and not actor.inven then project("mainhand", "MAINHAND", 1) end
				for i, obj in ipairs(main or {}) do
					local combat = obj.combat
					if actor.getObjectCombat then combat = safeCall(actor.getObjectCombat, actor, obj, "mainhand") end
					if obj.archery or combat then
						project("mainhand", "MAINHAND", i, obj)
						if not dual and obj.double_weapon and not obj.archery then dual = i end
					end
				end
				for i, obj in ipairs(off or {}) do
					if obj.archery or isActualOffhandWeapon(actor, obj) then project("offhand", "OFFHAND", i, obj) end
				end
				if not actor.getInven and not actor.inven then project("offhand", "OFFHAND", 1) end
				if dual and not out.damage_off then project("offhand", "MAINHAND", dual, main[dual]) end
			end
			if #out.attacks == 0 then
				local gloves = getActorInvenList(actor, "HANDS", "INVEN_HANDS") or {}
				for i = 1, math.max(1, #gloves) do project("barehand", "MAINHAND", i, gloves[i]) end
			end
			if not disabled and actorAttr(actor, "psi_focus_combat") then
				for i, obj in ipairs(getActorInvenList(actor, "PSIONIC_FOCUS", "INVEN_PSIONIC_FOCUS") or {}) do
					if obj.combat or obj.archery then project("psionic", "PSIONIC_FOCUS", i, obj) end
				end
			end
		end

		if out.damage_off and not out.damage_main then
			out.damage_text = tostring(out.damage_off)
		elseif out.damage_main ~= nil then
			if out.damage_off ~= nil then
				out.damage_text = ("%d/%d"):format(out.damage_main, out.damage_off)
			else
				out.damage_text = tostring(out.damage_main)
			end
		end

		if type(main_stats) == "table" and isFiniteNumber(main_stats.atk) then
			out.accuracy = math.floor(main_stats.atk + 0.5)
		else
			out.accuracy = numMethod("combatAttack")
		end
	end)

	return out
end

local function standing(value)
	if type(value) ~= "number" then return "" end
	local state = value < 0 and mtr("hostile", "敌对") or value > 0 and mtr("friendly", "友好") or mtr("neutral", "中立")
	return ("%s, %+g"):format(state, value)
end

-- Shared by both scroll bodies. Use only the known read-only talent getters,
-- never the actor tooltip, custom hooks or Predator's combat callbacks.
local function contextLines(actor, viewer)
	local lines = {}
	local function add(label, value)
		lines[#lines + 1] = label .. ": " .. value
	end
	local function knows(a, id)
		return id and safeCall(a.knowTalent, a, id)
	end
	if viewer and safeCall(viewer.knowTalentType, viewer, "wild-gift/antimagic") then
		for _, pool in ipairs({
			{"mana", actor.T_MANA_POOL, mtr("Mana", "法力")},
			{"vim", actor.T_VIM_POOL, mtr("Vim", "活力")},
			{"positive", actor.T_POSITIVE_POOL, mtr("Positive", "正能量")},
			{"negative", actor.T_NEGATIVE_POOL, mtr("Negative", "负能量")},
		}) do
			if knows(actor, pool[2]) then
				local cur, max = actor[pool[1]], actor["max_" .. pool[1]]
				if type(cur) == "number" and type(max) == "number" then add(pool[3], ("%d/%d"):format(cur, max)) end
			end
		end
	end
	if viewer and knows(viewer, viewer.T_VIM_POOL) and type(actor.rank) == "number" then
		local wil = safeCall(viewer.getWil, viewer)
		if type(wil) == "number" then add(mtr("Vim Value", "击杀活力"), ("%d"):format((wil * 0.5 + 1) * actor.rank)) end
	end
	if viewer and knows(viewer, viewer.T_PREDATOR) then
		local history = viewer.predator_type_history
		local count = type(history) == "table" and history[actor.type] or 0
		local t = safeCall(viewer.getTalentFromId, viewer, viewer.T_PREDATOR)
		if type(t) == "table" and type(count) == "number" then
			local atk, apr = safeCall(t.getATK, viewer, t), safeCall(t.getAPR, viewer, t)
			if type(atk) == "number" and type(apr) == "number" then
				add(mtr("Predator", "掠食者"), ("%+d %s, %+d %s"):format(atk * count, mtr("acc", "命中"), apr * count, mtr("apr", "护甲穿透")))
			end
		end
	end
	local classes = actor.descriptor and actor.descriptor.classes
	if type(classes) == "table" then
		local names = {}
		for _, name in ipairs(classes) do
			if type(name) == "string" then
				names[#names + 1] = _M.stripColorCodes(_t and _t(name, "birth descriptor name") or name)
			end
		end
		if #names > 0 then add(mtr("Classes", "职业"), table.concat(names, ", ")) end
	end
	-- The dreaming horror clears its sleep counter on waking.
	if actor.dreamer_sleep_state then
		lines[#lines + 1] = mtr("It looks asleep and dreamy.", "它似乎正在沉睡做梦。")
	elseif actor.name == "dreaming horror" or actor.dreamer_sleep_state == false or actor.sleep_particle ~= nil then
		lines[#lines + 1] = mtr("It looks awake, beware!", "它醒了，小心！")
	end
	if type(actor.faction) == "string" and actor.faction ~= "" then
		local f = engine and engine.Faction or package.loaded["engine.Faction"]
		local def = f and f.factions and f.factions[actor.faction]
		local name = _M.stripColorCodes(def and def.name or actor.faction)
		local level = f and viewer and viewer.faction and safeCall(f.factionReaction, f, actor.faction, viewer.faction)
		add(mtr("Faction", "阵营"), name .. (type(level) == "number" and " (" .. standing(level) .. ")" or ""))
	end
	if viewer and viewer ~= actor then
		-- Suppress reflection so a lower reverse reaction cannot mask this direction.
		local personal = standing(safeCall(actor.reactionToward, actor, viewer, true))
		if personal ~= "" then add(mtr("Personal reaction", "个人关系"), personal) end
	end
	return lines
end

--- Build complete zero-RNG tactical model for an actor.
function _M.buildModel(actor, opts)
	opts = opts or {}
	local viewer = opts.viewer or (game and game.player)
	if type(actor) ~= "table" then return nil end

	local source = actor
	if opts.sheet then actor = _M.sheetActorView(actor) end
	local raw_name = (type(actor.getName) == "function" and safeCall(actor.getName, actor)) or actor.name or "?"
	local name = _M.stripColorCodes(tostring(raw_name))

	local rank_name, rank_color = mtr("normal", "普通"), "#ANTIQUE_WHITE#"
	if type(actor.TextRank) == "function" then
		local rn, rc = safeCall(actor.TextRank, actor)
		if rn then rank_name = tostring(rn) end
		if rc then rank_color = tostring(rc) end
	elseif type(actor.textRank) == "function" then
		local rn, rc = safeCall(actor.textRank, actor)
		if rn then rank_name = tostring(rn) end
		if rc then rank_color = tostring(rc) end
	end

	local level_hidden = actor.hide_level_tooltip and true or false
	local level_num = type(actor.level) == "number" and math.floor(actor.level) or nil
	local level_text = level_hidden and "??" or (level_num and tostring(level_num) or "??")

	-- Callers validate the occupied tile and visibility before building the model.
	local psi, max_psi, psi_pct, psi_label
	if actor.T_SOLIPSISM and type(actor.knowTalent) == "function"
		and safeCall(actor.knowTalent, actor, actor.T_SOLIPSISM)
		and isFiniteNumber(actor.psi) and isFiniteNumber(actor.max_psi) and actor.max_psi > 0 then
		psi, max_psi = actor.psi, actor.max_psi
		psi_pct = math.floor(100 * psi / max_psi)
		psi_label = ("#7fffd4#%s %d/%d (%d%%)#LAST#"):format(mtr("Psi", "灵能"), psi, max_psi, psi_pct)
	end

	local raw_life = type(actor.life) == "number" and actor.life or 0
	local raw_max_life = (type(actor.max_life) == "number" and actor.max_life > 0) and actor.max_life or 0
	local life = math.floor(raw_life + 0.5)
	local max_life = math.floor(raw_max_life + 0.5)
	local life_pct = raw_max_life > 0 and math.floor(util.bound(raw_life / raw_max_life, 0, 1) * 100 + 0.5) or 0
	local life_regen = (type(actor.life_regen) == "number" and actor.life_regen or 0) * util.bound(actor.healing_factor or 1, 0, actor.healing_factor_max or 2.5)

	local dist = nil
	local tx, ty = opts.tx or actor.x, opts.ty or actor.y
	if viewer and viewer.x and viewer.y and tx and ty then
		if type(core) == "table" and core.fov and type(core.fov.distance) == "function" then
			dist = safeCall(core.fov.distance, viewer.x, viewer.y, tx, ty)
		end
		if not dist then
			dist = math.max(math.abs(viewer.x - tx), math.abs(viewer.y - ty))
		end
	end

	local reaction = 0
	if not opts.sheet and viewer and viewer ~= actor and type(viewer.reactionToward) == "function" then
		reaction = safeCall(viewer.reactionToward, viewer, actor) or 0
	end

	local protections = _M.extractProtections(actor)
	local effects = _M.extractEffects(actor, opts.sheet, opts.sheet and sheetAccess(source, viewer), source, viewer)
	local resists = _M.extractResists(actor)
	local offense = _M.extractOffense(actor)
	local immunities = _M.extractImmunities(actor)
	local speeds = _M.extractSpeeds(actor)
	local talents = _M.extractTalents(source, viewer, opts.sheet)
	local equipment = _M.extractEquipment(source, opts.equip_set, opts.sheet)
	local summon_time = (type(actor.summon_time) == "number" and actor.summon_time > 0)
		and math.max(1, math.floor(actor.summon_time))
		or nil

	local combat = _M.extractCombatStats(actor)

	-- Compact HP + Shield + Abnormal Speed banner line
	local hp_parts = {}
	if max_life > 0 then
		if protections.die_at and life < 0 then
			hp_parts[#hp_parts + 1] = ("HP %d/%d (%d)"):format(life, max_life, protections.die_at)
		else
			hp_parts[#hp_parts + 1] = ("HP %d/%d"):format(life, max_life)
		end
	end
	for i = 1, math.min(2, #protections.summary_tags) do
		hp_parts[#hp_parts + 1] = protections.summary_tags[i]
	end
	if math.abs(speeds.global_pct - 100) >= 1 then
		hp_parts[#hp_parts + 1] = ("%s%d%%"):format(mtr("Spd", "速"), speeds.global_pct)
	end

	return {
		actor = actor,
		name = name,
		rank = actor.rank or 2,
		rank_name = rank_name,
		rank_color = rank_color,
		level_hidden = level_hidden,
		level_text = level_text,
		life = life,
		max_life = max_life,
		life_pct = life_pct,
		psi = psi, max_psi = max_psi, psi_pct = psi_pct, psi_label = psi_label,
		life_regen = life_regen,
		dist = dist,
		reaction = reaction,
		context_lines = opts.sheet and {} or contextLines(actor, viewer),
		hp_banner = table.concat(hp_parts, "  "),
		protections = protections,
		effects = effects,
		resists = resists,
		offense = offense,
		summon_time = summon_time,
		immunities = immunities,
		speeds = speeds,
		talents = talents,
		equipment = equipment,
		combat = combat,
	}
end

--- Format at most 2 compact tactical summary lines (summon_time, top inc_damage, top resists_pen).
-- Strictly omitted when empty; prioritizes summon_time over secondary damage bonuses.
function _M.formatCompactTacticalSummary(model)
	local out = {}
	if type(model) ~= "table" then return out end

	local summon_str = nil
	if type(model.summon_time) == "number" and model.summon_time > 0 then
		summon_str = ("#ANTIQUE_WHITE#%s %s#LAST#"):format(
			mtr("Summon", "召唤"),
			(mtr("%dt", "%d回")):format(model.summon_time)
		)
	end

	local off = model.offense
	local inc = off and off.inc_damage or nil
	local pen = off and off.resists_pen or nil

	local function fmtDmg(limit)
		if not (inc and #inc > 0) then return nil end
		local parts = {}
		for i = 1, math.min(limit, #inc) do
			local it = inc[i]
			parts[#parts + 1] = ("%s%s +%d%%#LAST#"):format(it.color or "#WHITE#", it.name, it.value)
		end
		return ("#ORANGE#%s#LAST# %s"):format(mtr("Dmg", "增伤"), table.concat(parts, ", "))
	end

	local function fmtPen(limit)
		if not (pen and #pen > 0) then return nil end
		local parts = {}
		for i = 1, math.min(limit, #pen) do
			local it = pen[i]
			parts[#parts + 1] = ("%s%s %d%%#LAST#"):format(it.color or "#WHITE#", it.name, it.value)
		end
		return ("#LIGHT_RED#%s#LAST# %s"):format(mtr("Pen", "穿透"), table.concat(parts, ", "))
	end

	local has_dmg = inc and #inc > 0
	local has_pen = pen and #pen > 0

	if summon_str and has_dmg and has_pen then
		-- Prioritize summon_time first on line 1, with top-2 damage bonuses; pen gets line 2 (strictly <= 2 lines).
		out[1] = summon_str .. " | " .. fmtDmg(2)
		out[2] = fmtPen(3)
	elseif summon_str then
		out[#out + 1] = summon_str
		if has_dmg then
			out[#out + 1] = fmtDmg(3)
		elseif has_pen then
			out[#out + 1] = fmtPen(3)
		end
	else
		if has_dmg then out[#out + 1] = fmtDmg(3) end
		if has_pen then out[#out + 1] = fmtPen(3) end
	end

	return out
end

local function resistanceParts(res, compact)
	local parts = {}
	if res.all then
		local color = res.all < 0 and "#LIGHT_RED#" or "#LIGHT_BLUE#"
		parts[#parts + 1] = ("%s%s %+d%%#LAST#"):format(color, mtr("All", "全抗"), res.all)
	end
	if res.absolute then
		parts[#parts + 1] = ("#LIGHT_BLUE#%s %d%%#LAST#"):format(mtr("Abs", "绝对"), res.absolute)
	end
	for i = 1, compact and math.min(3, #res.vulnerabilities) or #res.vulnerabilities do
		local v = res.vulnerabilities[i]
		parts[#parts + 1] = ("#LIGHT_RED#%s %d%%#LAST#"):format(v.name, v.value)
	end
	for i = 1, compact and math.min(4, #res.resistances) or #res.resistances do
		local r = res.resistances[i]
		parts[#parts + 1] = ("#LIGHT_GREEN#%s %d%%#LAST#"):format(r.name, r.value)
	end
	if res.speed_resist and res.speed_resist > 0 then
		parts[#parts + 1] = ("#LIGHT_GREEN#%d%% %s#LAST#"):format(res.speed_resist, mtr("from speed", "来自速度"))
	end
	return parts
end

--- Build structured 2-column rich text for MobileInspectCard's Tactics tab (<= 4 clean groups).
function _M.formatTacticsColumns(model, col_px, font)
	local left_lines = {}
	local right_lines = {}
	if not model then return "", "" end

	local function addLine(dst, line)
		if font and col_px and col_px > 24 then
			dst[#dst + 1] = _M.truncateToPx(line, col_px, font)
		else
			dst[#dst + 1] = line
		end
	end

	-- LEFT COLUMN: Protections + Active Buffs/Sustains + Active Debuffs
	-- Preserve resource values and cleanse suffixes even at large font scales.
	local function addWrapped(dst, color, text)
		local line = ""
		local function flush()
			dst[#dst + 1] = color .. line .. "#LAST#"
			line = ""
		end
		for word in text:gmatch("%S+") do
			local combined = line == "" and word or line .. " " .. word
			if not col_px or measurePlainPx(combined, font) <= col_px then
				line = combined
			else
				if line ~= "" then flush() end
				for ch in word:gmatch("[^\128-\191][\128-\191]*") do
					if line ~= "" and measurePlainPx(line .. ch, font) > col_px then flush() end
					line = line .. ch
				end
			end
		end
		if line ~= "" then flush() end
	end
	if model.psi_label then addWrapped(left_lines, "#7fffd4#", _M.stripColorCodes(model.psi_label)) end
	local prot = model.protections
	if prot and #prot.items > 0 then
		addLine(left_lines, "#AQUAMARINE#" .. mtr("Protections", "护盾与防护") .. "#LAST#")
		for i = 1, math.min(4, #prot.items) do
			local it = prot.items[i]
			addLine(left_lines, (it.color or "#AQUAMARINE#") .. "• " .. it.label .. "#LAST#")
		end
	end

	local effs = model.effects
	if effs and #effs.buffs > 0 then
		if #left_lines > 0 then left_lines[#left_lines + 1] = "" end
		addLine(left_lines, "#GOLD#" .. mtr("Buffs & Sustains", "增益与持续") .. "#LAST#")
		local cap = math.min(5, #effs.buffs)
		for i = 1, cap do
			local b = effs.buffs[i]
			local col = b.is_sustain and "#GOLD#" or "#LIGHT_GREEN#"
			addLine(left_lines, col .. "• " .. b.label .. "#LAST#")
		end
		if #effs.buffs > cap then
			addLine(left_lines, ("#GREY#(+%d %s)#LAST#"):format(#effs.buffs - cap, mtr("more", "项")))
		end
	end

	if effs and #effs.debuffs > 0 then
		if #left_lines > 0 then left_lines[#left_lines + 1] = "" end
		addLine(left_lines, "#LIGHT_RED#" .. mtr("Debuffs on Target", "负面状态") .. "#LAST#")
		local cap = math.min(5, #effs.debuffs)
		for i = 1, cap do
			local d = effs.debuffs[i]
			addWrapped(left_lines, "#LIGHT_RED#", "• " .. d.label)
		end
		if #effs.debuffs > cap then
			addLine(left_lines, ("#GREY#(+%d %s)#LAST#"):format(#effs.debuffs - cap, mtr("more", "项")))
		end
	end

	if #left_lines == 0 then
		addLine(left_lines, "#GREY#" .. mtr("No active shields or effects", "无护盾与状态效果") .. "#LAST#")
	end

	-- RIGHT COLUMN: Vulnerabilities & High Resists + Core Control Immunities + Speed/Retal + Core Stats & Top 2 Threats
	local res = model.resists
	local res_parts = {}
	if res then
		res_parts = resistanceParts(res, true)
		if #res.affinities > 0 then
			local a = res.affinities[1]
			res_parts[#res_parts + 1] = ("#AQUAMARINE#%s+%d%%#LAST#"):format(a.name, a.value)
		end
	end
	if #res_parts > 0 then
		addLine(right_lines, "#GREY#" .. mtr("Resists & Weaknesses", "抗性与弱点") .. "#LAST#")
		for i = 1, #res_parts, 2 do
			local line = res_parts[i]
			if res_parts[i + 1] then line = line .. "  " .. res_parts[i + 1] end
			addLine(right_lines, line)
		end
	end

	local imm = model.immunities
	local imm_list = {}
	if imm then
		for i = 1, #imm.general do imm_list[#imm_list + 1] = imm.general[i] end
		for i = 1, #imm.core do imm_list[#imm_list + 1] = imm.core[i] end
	end
	if #imm_list > 0 then
		if #right_lines > 0 then right_lines[#right_lines + 1] = "" end
		addLine(right_lines, "#GREY#" .. mtr("Control Immunities", "控制免疫") .. "#LAST#")
		local segs = {}
		for i = 1, math.min(5, #imm_list) do
			local im = imm_list[i]
			local col = im.pct >= 100 and "#LIGHT_GREEN#" or "#AQUAMARINE#"
			segs[#segs + 1] = ("%s%s %d%%#LAST#"):format(col, im.label, im.pct)
		end
		for i = 1, #segs, 2 do
			local line = segs[i]
			if segs[i + 1] then line = line .. "  " .. segs[i + 1] end
			addLine(right_lines, line)
		end
	end

	-- Abnormal Speed / Retaliation / Compact Combat
	local stat_lines = {}
	if model.speeds and #model.speeds.abnormal > 0 then
		local sp = {}
		for i = 1, math.min(3, #model.speeds.abnormal) do
			local s = model.speeds.abnormal[i]
			local col = s.pct > 100 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
			sp[#sp + 1] = ("%s%s %d%%#LAST#"):format(col, s.short, s.pct)
		end
		stat_lines[#stat_lines + 1] = table.concat(sp, " ")
	end
	if res and res.retaliation_total > 0 then
		stat_lines[#stat_lines + 1] = ("#LIGHT_RED#%s %d#LAST#"):format(mtr("Retal", "近战反伤"), res.retaliation_total)
	end
	local c = model.combat
	if c and (c.damage_text or c.accuracy) then
		if c.damage_text and c.accuracy then
			stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# #LIGHT_RED#%s#LAST#  #GREY#%s#LAST# %s"):format(
				mtr("Dmg", "伤害"), tostring(c.damage_text), mtr("Acc", "命中"), tostring(c.accuracy))
		elseif c.damage_text then
			stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# #LIGHT_RED#%s#LAST#"):format(
				mtr("Dmg", "伤害"), tostring(c.damage_text))
		else
			stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# %s"):format(
				mtr("Acc", "命中"), tostring(c.accuracy))
		end
	end
	if c and (c.armor or c.defense) then
		local a_str = c.armor and (c.hardiness and ("%d/%d%%"):format(c.armor, c.hardiness) or tostring(c.armor)) or "-"
		local d_str = c.defense and tostring(c.defense) or "-"
		stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# %s  #GREY#%s#LAST# %s"):format(
			mtr("Arm", "护甲"), a_str, mtr("Def", "闪避"), d_str)
	end
	if c and (c.phys_power or c.spell_power or c.mind_power) then
		stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# %s/%s/%s"):format(
			mtr("Pow(P/S/M)", "强度(物/法/精)"),
			tostring(c.phys_power or "-"),
			tostring(c.spell_power or "-"),
			tostring(c.mind_power or "-"))
	end
	if c and (c.phys_save or c.spell_save or c.mind_save) then
		stat_lines[#stat_lines + 1] = ("#GREY#%s#LAST# %s/%s/%s"):format(
			mtr("Sav(P/S/M)", "豁免(物/法/精)"),
			tostring(c.phys_save or "-"),
			tostring(c.spell_save or "-"),
			tostring(c.mind_save or "-"))
	end
	local compact_tac = _M.formatCompactTacticalSummary(model)
	for i = 1, math.min(2, #compact_tac) do
		stat_lines[#stat_lines + 1] = compact_tac[i]
	end
	if #stat_lines > 0 then
		if #right_lines > 0 then right_lines[#right_lines + 1] = "" end
		for _, sl in ipairs(stat_lines) do addLine(right_lines, sl) end
	end

	-- Top 2 key talents preview (deduplicated against active sustains already shown on the left)
	if model.talents and #model.talents.list > 0 then
		local left_sustain_ids = {}
		if effs and type(effs.sustains) == "table" then
			for i = 1, #effs.sustains do
				local s = effs.sustains[i]
				if s and s.id ~= nil then
					left_sustain_ids[s.id] = true
				end
			end
		end

		local function keyTalentPriority(t)
			if t.tier == 1 then return 1 end -- Prodigies
			if t.tier == 3 then return 2 end -- Instants & Inscriptions
			if t.tier == 4 and t.mode == "activated" then return 3 end -- Activated talents
			if t.tier == 4 and t.mode == "sustained" then return 4 end -- Inactive sustains
			if t.tier == 5 then return 5 end -- Passives
			return 6
		end

		local key_candidates = {}
		for i = 1, #model.talents.list do
			local t = model.talents.list[i]
			local is_active_sustain = (t.is_active == true and t.mode == "sustained")
				or (t.id ~= nil and left_sustain_ids[t.id] == true)
			if not is_active_sustain then
				key_candidates[#key_candidates + 1] = t
			end
		end

		if #key_candidates > 0 then
			table.sort(key_candidates, function(a, b)
				local pa, pb = keyTalentPriority(a), keyTalentPriority(b)
				if pa ~= pb then return pa < pb end
				local ra = type(a.raw_level) == "number" and a.raw_level or 0
				local rb = type(b.raw_level) == "number" and b.raw_level or 0
				if ra ~= rb then return ra > rb end
				local la = type(a.level) == "number" and a.level or 0
				local lb = type(b.level) == "number" and b.level or 0
				if la ~= lb then return la > lb end
				local na, nb = tostring(a.name or ""), tostring(b.name or "")
				if na ~= nb then return na < nb end
				return tostring(a.id or "") < tostring(b.id or "")
			end)

			if #right_lines > 0 then right_lines[#right_lines + 1] = "" end
			addLine(right_lines, "#GOLD#" .. mtr("Key Talents", "主要技能") .. "#LAST#")
			for i = 1, math.min(2, #key_candidates) do
				local t = key_candidates[i]
				local mark = t.is_active and mtr(" [ON]", " [开]") or ""
				local cd_s = t.cd_text and (" [" .. t.cd_text .. "]") or ""
				addWrapped(right_lines, t.tier_color or "#WHITE#", ("• %s (%d)%s%s"):format(t.name, t.raw_level, mark, cd_s))
			end
		end
	end

	if #right_lines == 0 then
		addLine(right_lines, "#GREY#" .. mtr("No notable resists or immunities", "无显著抗性或免疫") .. "#LAST#")
	end

	return table.concat(left_lines, "\n"), table.concat(right_lines, "\n")
end

--- Build formatted threat-ordered talent list text for MobileInspectCard's Talents tab.
function _M.formatTalentsText(model, max_px, font)
	if not (model and model.talents and #model.talents.list > 0) then
		return "#GREY#" .. mtr("No visible talents.", "无可见技能。") .. "#LAST#"
	end
	local lines = {}
	for _, g in ipairs(model.talents.groups) do
		if #g.items > 0 then
			if #lines > 0 then lines[#lines + 1] = "" end
			lines[#lines + 1] = ("%s%s (%d)#LAST#"):format(g.color or "#GOLD#", g.title, #g.items)
			for _, t in ipairs(g.items) do
				local tag = ""
				if t.is_active then tag = mtr(" [Active]", " [已激活]")
				elseif t.cd_text then tag = " [" .. t.cd_text .. "]"
				end
				local line = ("%s• %s#LAST# #GREY#Lv.%d#LAST#%s"):format(t.tier_color or "#WHITE#", t.name, t.raw_level, tag)
				-- The scrollable Textzone wraps the entire row, including level and status.
				lines[#lines + 1] = line
			end
		end
	end
	return table.concat(lines, "\n")
end

local SIZE_CATEGORIES = {
	[1] = { en = "tiny", zh = "极小" },
	[2] = { en = "small", zh = "小型" },
	[3] = { en = "medium", zh = "中型" },
	[4] = { en = "big", zh = "大型" },
	[5] = { en = "huge", zh = "巨型" },
	[6] = { en = "gargantuan", zh = "超巨型" },
}

local function getActorSizeLabel(actor)
	if type(actor) ~= "table" then return nil end
	if type(actor.TextSizeCategory) == "function" then
		local s = safeCall(actor.TextSizeCategory, actor)
		if type(s) == "string" and s ~= "" then return s end
	elseif type(actor.textSizeCategory) == "function" then
		local s = safeCall(actor.textSizeCategory, actor)
		if type(s) == "string" and s ~= "" then return s end
	end
	if type(actor.size_category) == "number" then
		local idx = math.max(1, math.min(6, math.floor(actor.size_category + 0.5)))
		local meta = SIZE_CATEGORIES[idx]
		if meta then return mtr(meta.en, meta.zh) end
	end
	return nil
end

local function appendCombatDetails(lines, model, classic, omit_distance)
	local a = model.actor or {}
	if not omit_distance and isFiniteNumber(model.dist) then
		lines[#lines + 1] = ("%s: %g"):format(mtr("Distance", "距离"), model.dist)
	end
	-- Resists & Weaknesses, Immunities, Abnormal Speeds
	local res = model.resists
	if res then
		local r_parts = resistanceParts(res)
		if #r_parts > 0 then
			lines[#lines + 1] = mtr("Resists", "抗性") .. ": " .. table.concat(r_parts, ", ")
		end
		if res.flat_armor and #res.flat_armor > 0 then
			local flat = {}
			for _, f in ipairs(res.flat_armor) do flat[#flat + 1] = ("%s %d"):format(f.name, f.value) end
			lines[#lines + 1] = mtr("Flat reduction", "固定减伤") .. ": " .. table.concat(flat, ", ")
		end
		if #res.affinities > 0 then
			local af_parts = {}
			for _, af in ipairs(res.affinities) do
				af_parts[#af_parts + 1] = ("%s+%d%%"):format(af.name, af.value)
			end
			lines[#lines + 1] = "#AQUAMARINE#" .. mtr("Affinity", "吸收") .. ":#LAST# " .. table.concat(af_parts, ", ")
		end
	end
	if model.immunities and #model.immunities.all > 0 then
		local i_parts = {}
		for _, im in ipairs(model.immunities.all) do
			i_parts[#i_parts + 1] = ("%s %d%%"):format(im.label, im.pct)
		end
		lines[#lines + 1] = mtr("Immunities", "免疫") .. ": " .. table.concat(i_parts, ", ")
	end
	if model.speeds and #model.speeds.abnormal > 0 then
		local sp_parts = {}
		for _, s in ipairs(model.speeds.abnormal) do
			local col = s.pct > 100 and "#LIGHT_GREEN#" or "#LIGHT_RED#"
			sp_parts[#sp_parts + 1] = ("%s%s %d%%#LAST#"):format(col, s.label, s.pct)
		end
		lines[#lines + 1] = mtr("Speeds", "速度") .. ": " .. table.concat(sp_parts, ", ")
	end

	local size_lbl = getActorSizeLabel(a)
	if size_lbl then
		lines[#lines + 1] = ("%s: #ANTIQUE_WHITE#%s#LAST#"):format(mtr("Size", "体型"), size_lbl)
	end

	if type(a.combat_critical_power) == "number" and (150 + a.combat_critical_power) > 150 then
		lines[#lines + 1] = ("%s: %d%%"):format(
			mtr("Critical Mult", "暴击倍率"), math.floor(150 + a.combat_critical_power + 0.5))
	end

	local labels = {
		mainhand = mtr("Main", "主手"), offhand = mtr("Off", "副手"),
		psionic = util.isZhHans() and "灵能" or "Psi", barehand = mtr("Unarmed", "徒手"),
	}
	local shown = {}
	for _, attack in ipairs(model.combat and model.combat.attacks or {}) do
		local label = labels[attack.mode]
		if attack.index > 1 then label = label .. " " .. attack.index end
		if attack.object then
			shown[attack.object] = true
			lines[#lines + 1] = ("#LIGHT_BLUE#%s:#LAST# %s (#LIGHT_RED#%d#LAST#)"):format(
				label, _M.getSafeObjectName(attack.object), attack.damage)
		else
			local sep = (util and util.isZhHans and util.isZhHans()) and "" or " "
			lines[#lines + 1] = ("#LIGHT_BLUE#%s%s%s:#LAST# #LIGHT_RED#%d#LAST#"):format(
				label, sep, mtr("Damage", "伤害"), attack.damage)
		end
	end
	-- Classic has no separate equipment section. Keep non-attacking gear
	-- (shields, launchers without ammunition) visible without inventing damage.
	if classic then
		for _, slot in ipairs({"MAINHAND", "OFFHAND"}) do
			for i, obj in ipairs(getActorInvenList(a, slot, "INVEN_" .. slot) or {}) do
				if not shown[obj] then
					lines[#lines + 1] = ("#LIGHT_BLUE#%s %d:#LAST# %s"):format(
						labels[slot:lower()], i, _M.getSafeObjectName(obj))
				end
			end
		end
	end
	for _, obj in ipairs(getActorInvenList(a, "QUIVER", "INVEN_QUIVER") or {}) do
		lines[#lines + 1] = ("#LIGHT_BLUE#%s:#LAST# %s"):format(mtr("Ammo", "弹药"), _M.getSafeObjectName(obj))
	end
end

local function appendEntityType(lines, actor)
	local parts = {}
	local function add(value, context)
		if type(value) ~= "string" or value == "" then return end
		local name = _M.stripColorCodes((_t and _t(value, context)) or value)
		if name:find("%S") then parts[#parts + 1] = name:gsub("^%l", string.upper) end
	end
	add(actor.type, "entity type")
	add(actor.subtype, "entity subtype")
	if #parts > 0 then lines[#lines + 1] = table.concat(parts, " / ") end
end

--- Build identification-aware complete actor details text (NEVER calls Actor:tooltip() / force_id=true).
function _M.formatActorDetailsText(model, ground_text)
	if not model then
		return (type(ground_text) == "string" and ground_text ~= "") and ground_text
			or mtr("Nothing visible here.", "此处视野之外。")
	end
	local a = model.actor or {}
	local lines = {}
	lines[#lines + 1] = ("%s%s#LAST#"):format(model.rank_color or "#ANTIQUE_WHITE#", model.name or "?")
	appendEntityType(lines, a)
	lines[#lines + 1] = ("%s: %s%s#LAST#  %s: #00ffff#%s#LAST#"):format(
		mtr("Rank", "阶位"), model.rank_color or "#ANTIQUE_WHITE#", model.rank_name or "",
		mtr("Level", "等级"), tostring(model.level_text or "??"))
	if model.max_life > 0 then
		lines[#lines + 1] = ("#LIGHT_RED#%s: %d/%d (%d%%)#LAST# #LIGHT_GREEN#%+.1f#LAST#"):format(
			mtr("HP", "生命"), model.life, model.max_life, model.life_pct, model.life_regen or 0)
	end
	if model.psi_label then lines[#lines + 1] = model.psi_label end
	if type(model.summon_time) == "number" and model.summon_time > 0 then
		lines[#lines + 1] = ("%s: #ANTIQUE_WHITE#%s#LAST#"):format(
			mtr("Time left", "剩余回合"), (mtr("%dt", "%d回")):format(model.summon_time))
	end
	if model.protections and #model.protections.items > 0 then
		local p_parts = {}
		for _, it in ipairs(model.protections.items) do p_parts[#p_parts + 1] = it.label end
		lines[#lines + 1] = "#AQUAMARINE#" .. mtr("Protections", "防护") .. ":#LAST# " .. table.concat(p_parts, ", ")
	end
	local c = model.combat or {}
	if c.damage_text or c.armor or c.hardiness or c.defense or c.accuracy then
		local parts = {}
		if c.damage_text then
			parts[#parts + 1] = ("%s: #LIGHT_RED#%s#LAST#"):format(mtr("Dmg", "伤害"), tostring(c.damage_text))
		end
		if c.armor or c.hardiness then
			parts[#parts + 1] = ("%s: %s/%s%%"):format(mtr("Armor/Hard", "护甲/硬度"), tostring(c.armor or 0), tostring(c.hardiness or 0))
		end
		if c.accuracy then
			parts[#parts + 1] = ("%s: %s"):format(mtr("Acc", "命中"), tostring(c.accuracy))
		end
		if c.defense then
			parts[#parts + 1] = ("%s: %s"):format(mtr("Def", "闪避"), tostring(c.defense))
		end
		lines[#lines + 1] = table.concat(parts, "  ")
	end
	if c.phys_power or c.spell_power or c.mind_power or c.phys_save or c.spell_save or c.mind_save then
		local ps_parts = {}
		if c.phys_power or c.spell_power or c.mind_power then
			ps_parts[#ps_parts + 1] = ("%s: %s/%s/%s"):format(
				mtr("Pow(P/S/M)", "强度(物/法/精)"),
				tostring(c.phys_power or 0), tostring(c.spell_power or 0), tostring(c.mind_power or 0))
		end
		if c.phys_save or c.spell_save or c.mind_save then
			ps_parts[#ps_parts + 1] = ("%s: %s/%s/%s"):format(
				mtr("Sav(P/S/M)", "豁免(物/法/精)"),
				tostring(c.phys_save or 0), tostring(c.spell_save or 0), tostring(c.mind_save or 0))
		end
		lines[#lines + 1] = table.concat(ps_parts, "  ")
	end
	appendCombatDetails(lines, model)
	if model.resists and model.resists.retaliation_total > 0 then
		lines[#lines + 1] = ("#LIGHT_RED#%s: %d#LAST#"):format(mtr("Melee Retaliation", "近战反伤"), model.resists.retaliation_total)
	end
	if model.equipment and #model.equipment > 0 then
		local eq_lines = {}
		for _, sl in ipairs(model.equipment) do
			if sl.object then
				eq_lines[#eq_lines + 1] = ("#LIGHT_BLUE#%s:#LAST# %s"):format(sl.slot_name, sl.display_name)
			end
		end
		if #eq_lines > 0 then
			lines[#lines + 1] = ""
			lines[#lines + 1] = "#GOLD#" .. mtr("Worn Gear", "穿戴装备") .. ":#LAST#"
			for _, el in ipairs(eq_lines) do lines[#lines + 1] = el end
		end
	end
	if type(a.desc) == "string" and a.desc ~= "" then
		lines[#lines + 1] = ""
		lines[#lines + 1] = safeMarkup(a.desc)
	end
	for _, line in ipairs(model.context_lines or {}) do lines[#lines + 1] = line end
	if model.effects then
		if #model.effects.sustains > 0 then
			local s_parts = {}
			for _, s in ipairs(model.effects.sustains) do s_parts[#s_parts + 1] = "#GOLD#" .. s.label .. "#LAST#" end
			lines[#lines + 1] = "#ORANGE#" .. mtr("Sustains", "持续技能") .. ":#LAST# " .. table.concat(s_parts, ", ")
		end
		if #model.effects.buffs > 0 or #model.effects.debuffs > 0 then
			local e_parts = {}
			for _, b in ipairs(model.effects.buffs) do if not b.is_sustain then e_parts[#e_parts + 1] = "#LIGHT_GREEN#" .. b.label .. "#LAST#" end end
			for _, d in ipairs(model.effects.debuffs) do e_parts[#e_parts + 1] = "#LIGHT_RED#" .. d.label .. "#LAST#" end
			if #e_parts > 0 then
				lines[#lines + 1] = mtr("Effects", "状态效果") .. ": " .. table.concat(e_parts, ", ")
			end
		end
	end
	if type(ground_text) == "string" and ground_text ~= "" then
		lines[#lines + 1] = "---"
		lines[#lines + 1] = ground_text
	end
	return table.concat(lines, "\n")
end

local function colorVanillaStat(val)
	if not isFiniteNumber(val) then return "-" end
	local score = math.floor(val)
	local color = score <= 20 and "#B4B4B4#" or score <= 40 and "#FFFFFF#"
		or score <= 60 and "#00FF80#" or score <= 80 and "#0080FF#" or "#8d55ff#"
	return color .. ("%2d"):format(score) .. "#LAST#"
end

local function appendClassicStats(lines, c, font)
	local rows, widest = {}, 0
	local function pair(left, right, power, save)
		if power == nil and save == nil then return end
		local first = left .. colorVanillaStat(power)
		local plain = _M.stripColorCodes(first)
		local width = measurePlainPx(plain, font)
		widest = math.max(widest, width)
		rows[#rows + 1] = {first = first, width = width, second = right .. colorVanillaStat(save)}
	end
	pair(mtr("#FFD700#Accuracy#FFFFFF#: ", "#FFD700#命中值　#FFFFFF#："),
		mtr("#0080FF#Defense#FFFFFF#:  ", "#0080FF#闪避值　#FFFFFF#："), c.accuracy, c.defense)
	pair(mtr("#FFD700#P. power#FFFFFF#: ", "#FFD700#物理强度#FFFFFF#："),
		mtr("#0080FF#P. save#FFFFFF#:  ", "#0080FF#物理豁免#FFFFFF#："), c.phys_power, c.phys_save)
	pair(mtr("#FFD700#S. power#FFFFFF#: ", "#FFD700#法术强度#FFFFFF#："),
		mtr("#0080FF#S. save#FFFFFF#:  ", "#0080FF#法术豁免#FFFFFF#："), c.spell_power, c.spell_save)
	pair(mtr("#FFD700#M. power#FFFFFF#: ", "#FFD700#精神强度#FFFFFF#："),
		mtr("#0080FF#M. save#FFFFFF#:  ", "#0080FF#精神豁免#FFFFFF#："), c.mind_power, c.mind_save)

	-- Round to the nearest space in the display font, excluding markup.
	local space = math.max(1, measurePlainPx(" ", font))
	for _, row in ipairs(rows) do
		local gap = 2 + math.floor((widest - row.width) / space + 0.5)
		lines[#lines + 1] = row.first .. string.rep(" ", gap) .. row.second
	end
end

--- Build a vanilla-style single-column monster tooltip (100% zero-RNG, zero Actor:tooltip() /
-- force_id=true, zero enemy talents_cd leak, strictly identification-aware).
-- When opts.omit_card_header is true (used inside MobileInspectCard whose title bar already
-- displays Name, Level, Rank, and Distance), skips those duplicated lines while retaining
-- type/subtype and all combat/talent details. Standalone calls remain complete.
function _M.formatClassicTooltipText(model, ground_text, font, opts)
	if not model then
		return (type(ground_text) == "string" and ground_text ~= "") and ground_text
			or mtr("Nothing visible here.", "此处视野之外。")
	end

	local omit_header = type(opts) == "table" and opts.omit_card_header == true
	local a = model.actor or {}
	local lines = {}

	-- Header: Rank-colored Name, Type/Subtype, Rank & Level
	if not omit_header then
		lines[#lines + 1] = ("%s%s#LAST#"):format(model.rank_color or "#ANTIQUE_WHITE#", model.name or "?")
	end
	appendEntityType(lines, a)
	if not omit_header then
		lines[#lines + 1] = ("%s: %s%s#LAST#  %s: #00ffff#%s#LAST#"):format(
			mtr("Rank", "阶位"), model.rank_color or "#ANTIQUE_WHITE#", model.rank_name or "",
			mtr("Level", "等级"), tostring(model.level_text or "??"))
	end

	-- Life / Regen / Protections
	if model.max_life > 0 then
		lines[#lines + 1] = ("#LIGHT_RED#%s: %d/%d (%d%%)#LAST# #LIGHT_GREEN#%+.2f#LAST#"):format(
			mtr("HP", "生命"), model.life, model.max_life, model.life_pct, model.life_regen or 0)
	end
	if model.psi_label then lines[#lines + 1] = model.psi_label end
	if model.protections and #model.protections.items > 0 then
		local p_parts = {}
		for _, it in ipairs(model.protections.items) do p_parts[#p_parts + 1] = it.label end
		lines[#lines + 1] = "#AQUAMARINE#" .. mtr("Protections", "防护") .. ":#LAST# " .. table.concat(p_parts, ", ")
	end

	local res = model.resists
	-- Hardiness/Armour
	local c = model.combat or {}
	if c.armor or c.hardiness then
		lines[#lines + 1] = ("%s: %s%% / %s"):format(
			mtr("Hardiness/Armour", "护甲强度/护甲"),
			tostring(c.hardiness or 0),
			tostring(c.armor or 0))
	end
	appendClassicStats(lines, c, font)

	-- Time left, Melee Retaliation
	if type(model.summon_time) == "number" and model.summon_time > 0 then
		lines[#lines + 1] = ("%s: #ANTIQUE_WHITE#%s#LAST#"):format(
			mtr("Time left", "剩余回合"), (mtr("%dt", "%d回")):format(model.summon_time))
	end
	if res and res.retaliation_total > 0 then
		lines[#lines + 1] = ("#LIGHT_RED#%s: %d#LAST#"):format(mtr("Melee Retaliation", "近战反伤"), res.retaliation_total)
	end

	appendCombatDetails(lines, model, true, omit_header)

	-- Active Sustains & Timed Effects
	if model.effects then
		if #model.effects.sustains > 0 then
			local s_parts = {}
			for _, s in ipairs(model.effects.sustains) do s_parts[#s_parts + 1] = "#GOLD#" .. s.label .. "#LAST#" end
			lines[#lines + 1] = "#ORANGE#" .. mtr("Sustains", "持续技能") .. ":#LAST# " .. table.concat(s_parts, ", ")
		end
		if #model.effects.buffs > 0 or #model.effects.debuffs > 0 then
			local e_parts = {}
			for _, b in ipairs(model.effects.buffs) do
				if not b.is_sustain then e_parts[#e_parts + 1] = "#LIGHT_GREEN#" .. b.label .. "#LAST#" end
			end
			for _, d in ipairs(model.effects.debuffs) do
				e_parts[#e_parts + 1] = "#LIGHT_RED#" .. d.label .. "#LAST#"
			end
			if #e_parts > 0 then
				lines[#lines + 1] = mtr("Effects", "状态效果") .. ": " .. table.concat(e_parts, ", ")
			end
		end
	end

	-- Known Talents (strictly no enemy CDs; model.talents already gates cd_text via canViewCooldowns)
	if model.talents and #model.talents.list > 0 then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "#GOLD#" .. mtr("Talents", "技能") .. ":#LAST#"
		for _, t in ipairs(model.talents.list) do
			local tag = ""
			if t.is_active then tag = mtr(" [Active]", " [已激活]")
			elseif t.cd_text then tag = " [" .. t.cd_text .. "]"
			end
			lines[#lines + 1] = ("%s• %s#LAST# #GREY#Lv.%d#LAST#%s"):format(
				t.tier_color or "#WHITE#", t.name, t.raw_level, tag)
		end
	end

	-- Description & Faction
	if type(a.desc) == "string" and a.desc ~= "" then
		lines[#lines + 1] = ""
		lines[#lines + 1] = safeMarkup(a.desc)
	end
	for _, line in ipairs(model.context_lines or {}) do lines[#lines + 1] = line end

	-- Ground tooltip
	if type(ground_text) == "string" and ground_text ~= "" then
		lines[#lines + 1] = "---"
		lines[#lines + 1] = ground_text
	end

	return table.concat(lines, "\n")
end

return _M
