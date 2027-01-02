-- Pure LuaJIT production-fidelity regression tests for Batch 93:
-- Mobile Monster Info Tactics Combat Stats (Damage, Accuracy, Powers, Saves) & Deduplicated Key Talents
--   1. Real Actor:getCombatStats + real Combat combatDamage/combatAttack/combatAttackRanged/getObjectCombat/getOffHandMult:
--      - Archer with bow + quiver (ranged dmg & true ranged accuracy > melee, 0 RNG, 0 mutation)
--      - Bow without matching ammo falls back cleanly to unarmed (is_ranged == false)
--      - Dual-wield melee ("42/21"), mainhand + real ToME4 shield (single), mainhand + non-weapon shield (single),
--        mainhand + zero-damage offhand (single), unarmed monster (single, no duplicate), disarmed dual-wielder (single)
--      - Psionic focus actor: restores the exact raw value of use_psi_combat
--   2. Unidentified enemy weapon anti-spoiler: 0 SECRET leak, 0 getName/getShortName/force_id calls
--   3. Skeleton Archer scenario (Absorb Life (1) [ON] + Drain (3)):
--      - Absorb Life shown in left column Buffs & Sustains, NOT duplicated under right column Key Talents
--      - Drain (3) shown under right column Key Talents ("Key Talents" / "主要技能", NEVER "Key Threats" / "高危技能")
--      - Talents tab remains complete (all 5 tiers including Active Sustains)
--   4. Key Talents priority ordering (Prodigy > Instant/Inscription > higher-level Activated > lower-level Activated >
--      effective-level tie-break > alphabetical > Inactive Sustain > Passive) and 0-candidate omission
--   5. Tactics right column 4 combat lines (Dmg/Acc, Arm/Def, Pow(P/S/M), Sav(P/S/M)) in en_US & zh_hans,
--      damage-only and accuracy-only edge cases, and Details tab Dmg / 伤害 alongside Acc / Def
--   6. MobileInspectCard geometry sweep across
--      {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800} x {en_US, zh_hans} x {font_scale=100, 140, 170}
--      (0 overflow, 0 overlap, scrollable right pane, valid UTF-8, 0 RNG calls)
-- Run with: /usr/bin/luajit tests/mobile_monster_info_93_test.lua

local real_os_exit = os.exit
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

local passed = 0
local failed = 0

local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function is_valid_utf8(s)
	local i, n = 1, #s
	while i <= n do
		local b = s:byte(i)
		if b < 0x80 then
			i = i + 1
		elseif b >= 0xC2 and b <= 0xDF then
			local b2 = s:byte(i + 1)
			if not b2 or b2 < 0x80 or b2 > 0xBF then return false end
			i = i + 2
		elseif b >= 0xE0 and b <= 0xEF then
			local b2, b3 = s:byte(i + 1), s:byte(i + 2)
			if not b2 or not b3 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
			i = i + 3
		elseif b >= 0xF0 and b <= 0xF4 then
			local b2, b3, b4 = s:byte(i + 1), s:byte(i + 2), s:byte(i + 3)
			if not b2 or not b3 or not b4 or b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then return false end
			i = i + 4
		else
			return false
		end
	end
	return true
end

local function snapshotShallow(t)
	local snap = {}
	for k, v in pairs(t) do snap[k] = v end
	return snap
end

local function tablesShallowEqual(a, b)
	for k, v in pairs(a) do
		if b[k] ~= v then return false, "changed/removed key: " .. tostring(k) end
	end
	for k, v in pairs(b) do
		if a[k] ~= v then return false, "added key: " .. tostring(k) end
	end
	return true
end

-- =========================================================================
-- Harness & Strict RNG Traps
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.percent() MUST NOT be called!")
	end,
	range = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.range() MUST NOT be called!")
	end,
	chance = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.chance() MUST NOT be called!")
	end,
}

_G._t = function(s) return s end
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }
local mock_font_scale = 100
_G.config = { settings = { locale = "en_US", mobile_ui = true, screen_zoom = 1, font_scale = 100, tome = {} } }
package.loaded["config"] = _G.config
package.loaded["engine.FontPackage"] = {
	getFont = function(_, name)
		local base_sz = (name == "bold") and 15 or 14
		local eff = math.max(10, math.floor(base_sz * (mock_font_scale / 100) + 0.5))
		return "/data/font/DroidSans.ttf", eff
	end,
	get = function() return { list = {} } end,
}

local mock_safe = { x = 0, y = 0, w = 800, h = 440 }
local mock_scale = 1.0

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s, fh)
	local scale = (fh or 16) / 16
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + math.floor(14 * scale + 0.5); i = i + 4
		elseif b >= 0xE0 then px = px + math.floor(14 * scale + 0.5); i = i + 3
		elseif b >= 0xC0 then px = px + math.floor(10 * scale + 0.5); i = i + 2
		else px = px + math.floor(8 * scale + 0.5); i = i + 1
		end
	end
	return px
end

local font_mt = {}
font_mt.__index = font_mt
function font_mt:size(s) return utf8PxWidth(s, self._h), self._h end
function font_mt:lineSkip() return self._h end
function font_mt:getStyle() return "normal" end
function font_mt:setStyle() end
function font_mt:draw(text, max_w)
	local str = tostring(text or "")
	local lines = {}
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		local lw = utf8PxWidth(line, self._h)
		lines[#lines + 1] = { _tex = makeMockTex(math.min(max_w or 200, lw), self._h), w = lw, h = self._h }
	end
	if #lines == 0 then lines[1] = { _tex = makeMockTex(8, self._h), w = 8, h = self._h } end
	return lines, #lines, max_w or 200
end

local function makeMockFont(sz)
	local fh = math.max(12, math.floor((sz or 14) * 1.15 + 0.5))
	return setmetatable({ _h = fh, _sz = sz or 14 }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end
function surface_mt:drawStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	return nil, nil, nil, tw, th, x, y
end

_G.core = {
	display = {
		newFont = function(_, size) return makeMockFont(size or 14) end,
		size = function() return mock_safe.w, mock_safe.h, false, false, mock_safe.w, mock_safe.h end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0 end,
		drawQuad = function() end,
		loadImage = function() return nil end,
		getBreakTextAllCharacter = function() return false end,
		newSurface = function(w, h) return setmetatable({ w = w, h = h }, surface_mt) end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
	game = { getTime = function() return 1000 end },
	key = { setClipboard = function() end, setCurrent = function() end, set_current_handler = function() end },
	mouse = { set = function() end, getPos = function() return 0, 0 end, setCurrent = function() end, set_current_handler = function() end, setTouchMouseEvents = function() return true end },
}

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({}, dummy_lpeg_mt) end
dummy_lpeg_mt.__add = dummy_pat
dummy_lpeg_mt.__sub = dummy_pat
dummy_lpeg_mt.__mul = dummy_pat
dummy_lpeg_mt.__pow = dummy_pat
dummy_lpeg_mt.__div = dummy_pat
dummy_lpeg_mt.__unm = dummy_pat
_G.util = {}
package.loaded["lpeg"] = {
	P = dummy_pat, S = dummy_pat, R = dummy_pat, C = dummy_pat, Cs = dummy_pat,
	Ct = dummy_pat, Cg = dummy_pat, Cb = dummy_pat, V = dummy_pat, B = dummy_pat,
	locale = function() return setmetatable({}, { __index = function() return dummy_pat() end }) end,
	match = function() return nil end,
}

require "engine.utils"
local ts_proto = getmetatable(tstring{})
if ts_proto and ts_proto.__index then
	ts_proto.__index.drawOnSurface = function() end
end
function string:toTString()
	local plain = tostring(self or ""):gsub("#[^#]*#", "")
	return tstring{ plain }
end
function string:tformat(...)
	return self:format(...)
end
font_mt.size = function(self, s) return utf8PxWidth(s, self._h), self._h end
util.isMobileUI = function() return config.settings.mobile_ui == true end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.max(1, math.floor(v * mock_scale + 0.5)) end

package.loaded["engine.ui.Base"] = nil
local Base = require "engine.ui.Base"
Base.ui = "metal"
Base.ui_conf = {
	metal = {
		frame_shadow = { x = 0, y = 0, a = 0.5 },
		frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
		dialog_h_border = 0,
	},
}
Base.getUITexture = function()
	return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 }
end
Base.drawFontLine = function(_, font, text)
	local w, h = font:size(text)
	return { t = makeMockTex(w, h), w = w, h = h, tw = w, th = h }
end
Base.makeFrame = function(_, _, w, h)
	local seg = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 }
	return {
		w = w or 32, h = h or 32,
		ox1 = -4, ox2 = 4, oy1 = -4, oy2 = 4,
		b1 = seg, b2 = seg, b3 = seg, b4 = seg, b5 = seg, b6 = seg, b7 = seg, b8 = seg, b9 = seg,
	}
end
Base.sound = function() end
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Separator = require "engine.ui.Separator"
local Slider = require "engine.ui.Slider"
local Tabs = require "engine.ui.Tabs"
local Tab = require "engine.ui.Tab"
local TreeList = require "engine.ui.TreeList"
local List = require "engine.ui.List"

local DT = {
	PHYSICAL = "PHYSICAL", FIRE = "FIRE", COLD = "COLD", LIGHTNING = "LIGHTNING",
	ARCANE = "ARCANE", BLIGHT = "BLIGHT", DARKNESS = "DARKNESS", ACID = "ACID",
	dam_def = {
		PHYSICAL = { type = "PHYSICAL", name = "physical", text_color = "#WHITE#" },
		FIRE = { type = "FIRE", name = "fire", text_color = "#LIGHT_RED#" },
		COLD = { type = "COLD", name = "cold", text_color = "#LIGHT_BLUE#" },
		LIGHTNING = { type = "LIGHTNING", name = "lightning", text_color = "#ROYAL_BLUE#" },
		ARCANE = { type = "ARCANE", name = "arcane", text_color = "#PURPLE#" },
		BLIGHT = { type = "BLIGHT", name = "blight", text_color = "#DARK_GREEN#" },
		DARKNESS = { type = "DARKNESS", name = "darkness", text_color = "#GREY#" },
		ACID = { type = "ACID", name = "acid", text_color = "#GREEN#" },
	},
}
function DT:get(t) return self.dam_def[t] or { name = tostring(t):lower(), text_color = "#WHITE#" } end
package.loaded["engine.DamageType"] = DT

local Map = { ACTOR = 3, OBJECT = 2, TRAP = 1, TERRAIN = 0 }
package.loaded["engine.Map"] = Map
package.loaded["engine.Chat"] = {}
package.loaded["engine.Target"] = {}
package.loaded["engine.interface.ActorTalents"] = {
	T_WEAPON_COMBAT = "T_WEAPON_COMBAT",
	T_LETHALITY = "T_LETHALITY",
	T_ARCANE_MIGHT = "T_ARCANE_MIGHT",
	T_ARCANE_DESTRUCTION = "T_ARCANE_DESTRUCTION",
	T_BLOOD_FRENZY = "T_BLOOD_FRENZY",
	T_DUAL_WEAPON_TRAINING = "T_DUAL_WEAPON_TRAINING",
	T_DUAL_WEAPON_MASTERY = "T_DUAL_WEAPON_MASTERY",
	T_CORRUPTED_STRENGTH = "T_CORRUPTED_STRENGTH",
}

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local Combat = require "mod.class.interface.Combat"
local MobileMonsterInfo = require "mod.class.uiset.MobileMonsterInfo"
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

do
	local function richName(text)
		return MobileMonsterInfo.getSafeObjectName{
			isIdentified = function() return true end, getShortName = function() return text end,
		}
	end
	check(richName("Guard #1 and #2") == "Guard 1 and 2", "Literal hashes cannot pair across words")
	check(richName("#GOLD#Sword #1#LAST#") == "#GOLD#Sword 1#LAST#", "Literal hash leaves adjacent reset intact")
	local tags = "#aB1234##{bold}##UID:123:1##&linebg:GOLD##{normal}##LAST#"
	check(richName(tags) == tags, "Valid rich text tokens survive inspection")
end

-- Extract REAL Actor:getCombatStats from Actor.lua and REAL Entity:attr from Entity.lua
local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
local gcs_chunk = assert(actor_src:match("(function _M:getCombatStats%(type, inven_id, item%).-\nend)\n%-%- Gets the full name"))
local actor_env = setmetatable({ _M = {} }, { __index = _G })
setfenv(assert(loadstring(gcs_chunk, "Actor_getCombatStats")), actor_env)()
local real_getCombatStats = assert(actor_env._M.getCombatStats)

local entity_src = assert(io.open("game/engines/default/engine/Entity.lua", "r")):read("*a")
local attr_chunk = assert(entity_src:match("(function _M:attr%(.-end)\n\n"))
local ent_env = setmetatable({ _M = {} }, { __index = _G })
setfenv(assert(loadstring(attr_chunk, "Entity_attr")), ent_env)()
local real_attr = assert(ent_env._M.attr)

-- Build a production-faithful Actor instance backed by real Actor:getCombatStats + real Combat methods + real Entity:attr
local function makeRealActor(opts)
	opts = opts or {}
	local INVEN_MAINHAND = 1
	local INVEN_OFFHAND = 2
	local INVEN_QUIVER = 3
	local INVEN_PSIONIC_FOCUS = 4

	local inven_by_id = {
		[INVEN_MAINHAND] = { name = "MAINHAND", worn = true },
		[INVEN_OFFHAND] = { name = "OFFHAND", worn = true },
		[INVEN_QUIVER] = { name = "QUIVER", worn = true },
		[INVEN_PSIONIC_FOCUS] = { name = "PSIONIC_FOCUS", worn = true },
	}
	if opts.mainhand then inven_by_id[INVEN_MAINHAND][1] = opts.mainhand end
	if opts.offhand then inven_by_id[INVEN_OFFHAND][1] = opts.offhand end
	if opts.quiver then inven_by_id[INVEN_QUIVER][1] = opts.quiver end
	if opts.psionic then inven_by_id[INVEN_PSIONIC_FOCUS][1] = opts.psionic end

	local stats = opts.stats or { str = 16, dex = 20, mag = 14, wil = 12, cun = 14, con = 12, lck = 50 }
	local a = {
		__is_actor = true,
		name = opts.name or "Test Actor",
		type = opts.type or "undead",
		subtype = opts.subtype or "skeleton",
		rank = opts.rank or 2,
		level = opts.level or 10,
		life = opts.life or 180,
		max_life = opts.max_life or 200,
		life_regen = opts.life_regen or 0,
		healing_factor = 1,
		x = opts.x or 5,
		y = opts.y or 5,
		dead = false,
		INVEN_MAINHAND = INVEN_MAINHAND,
		INVEN_OFFHAND = INVEN_OFFHAND,
		INVEN_QUIVER = INVEN_QUIVER,
		INVEN_PSIONIC_FOCUS = INVEN_PSIONIC_FOCUS,
		inven = inven_by_id,
		inven_def = {
			[INVEN_MAINHAND] = { name = "In main hand", short_name = "MAINHAND", is_worn = true, is_shown_equip = true },
			[INVEN_OFFHAND] = { name = "In off hand", short_name = "OFFHAND", is_worn = true, is_shown_equip = true },
			[INVEN_QUIVER] = { name = "Quiver", short_name = "QUIVER", is_worn = true, is_shown_equip = true },
		},
		combat = opts.combat or { dam = 10, atk = 2, apr = 0, physcrit = 1, physspeed = 1, dammod = { str = 1 } },
		combat_atk = opts.combat_atk or 4,
		combat_atk_ranged = opts.combat_atk_ranged or 0,
		combat_dam = opts.combat_dam or 0,
		combat_apr = opts.combat_apr or 0,
		combat_physcrit = opts.combat_physcrit or 2,
		combat_physspeed = opts.combat_physspeed or 1,
		combat_spellpower = opts.combat_spellpower or 0,
		combat_mindpower = opts.combat_mindpower or 0,
		combat_spellcrit = 0,
		size_category = 3,
		talents = opts.talents or {},
		talents_def = opts.talents_def or {},
		sustain_talents = opts.sustain_talents or {},
		tmp = opts.tmp or {},
		tempeffect_def = opts.tempeffect_def or {},
		resists = opts.resists or {},
		resists_cap = opts.resists_cap or { all = 70 },
		T_STONESHIELD = "T_STONESHIELD",
		T_WEAPON_COMBAT = "T_WEAPON_COMBAT",
		T_FORM_AND_FUNCTION = "T_FORM_AND_FUNCTION",
		T_UMBRAL_AGILITY = "T_UMBRAL_AGILITY",
		T_ARCANE_MIGHT = "T_ARCANE_MIGHT",
		T_SUPERPOWER = "T_SUPERPOWER",
		T_BLOODY_BUTCHER = "T_BLOODY_BUTCHER",
		T_EMPTY_HAND = "T_EMPTY_HAND",
		T_ARCANE_CUNNING = "T_ARCANE_CUNNING",
		T_SHADOW_CUNNING = "T_SHADOW_CUNNING",
		T_LUNACY = "T_LUNACY",
		T_RESONANT_FOCUS = "T_RESONANT_FOCUS",
		EFF_BLOODLUST = "EFF_BLOODLUST",
		EFF_CURSE_OF_MADNESS = "EFF_CURSE_OF_MADNESS",
		_stats = stats,
		attr = real_attr,
		getInven = function(self, id)
			if type(id) == "string" then
				local mapped = self["INVEN_" .. id]
				if mapped then return self.inven[mapped] end
			end
			return self.inven[id]
		end,
		getStat = function(self, k) return self._stats[k] or 10 end,
		getStr = function(self) return self._stats.str or 10 end,
		getDex = function(self) return self._stats.dex or 10 end,
		getMag = function(self) return self._stats.mag or 10 end,
		getWil = function(self) return self._stats.wil or 10 end,
		getCun = function(self) return self._stats.cun or 10 end,
		getCon = function(self) return self._stats.con or 10 end,
		getLck = function(self) return self._stats.lck or 50 end,
		knowTalent = function(self, tid)
			local id = type(tid) == "table" and tid.id or tid
			return id ~= nil and (self.talents[id] or 0) > 0
		end,
		isTalentActive = function(self, tid)
			local id = type(tid) == "table" and tid.id or tid
			return id ~= nil and self.sustain_talents[id] ~= nil
		end,
		getTalentFromId = function(self, tid) return self.talents_def[tid] end,
		getTalentLevelRaw = function(self, t)
			local id = type(t) == "table" and t.id or t
			return self.talents[id] or 0
		end,
		getTalentLevel = function(self, t)
			local id = type(t) == "table" and t.id or t
			if opts.eff_levels and opts.eff_levels[id] ~= nil then return opts.eff_levels[id] end
			return self.talents[id] or 0
		end,
		callTalent = function() return 0 end,
		fireTalentCheck = function() return nil end,
		triggerHook = function() return false end,
		hasEffect = function(self, id) return self.tmp[id] end,
		getName = function(self) return self.name end,
		TextRank = function(self)
			if (self.rank or 2) >= 4 then return "boss", "#ORANGE#" end
			if (self.rank or 2) == 3 then return "elite", "#GOLD#" end
			return "normal", "#ANTIQUE_WHITE#"
		end,
		-- Bind real production Combat & Actor methods:
		getCombatStats = real_getCombatStats,
		getObjectCombat = Combat.getObjectCombat,
		getDammod = Combat.getDammod,
		combatDamage = Combat.combatDamage,
		combatDamagePower = Combat.combatDamagePower,
		combatPhysicalpower = Combat.combatPhysicalpower,
		combatPhysicalpowerRaw = Combat.combatPhysicalpowerRaw,
		combatSpellpower = Combat.combatSpellpower,
		combatSpellpowerRaw = Combat.combatSpellpowerRaw,
		combatAttackBase = Combat.combatAttackBase,
		combatAttack = Combat.combatAttack,
		combatAttackRanged = Combat.combatAttackRanged,
		combatAPR = Combat.combatAPR,
		combatCrit = Combat.combatCrit,
		combatSpeed = Combat.combatSpeed,
		combatTrainingDamage = Combat.combatTrainingDamage,
		combatTrainingPercentInc = Combat.combatTrainingPercentInc,
		combatGetTraining = Combat.combatGetTraining,
		getOffHandMult = Combat.getOffHandMult,
		rescaleCombatStats = Combat.rescaleCombatStats,
		rescaleDamage = Combat.rescaleDamage,
		isUnarmed = Combat.isUnarmed,
		combatArmor = function() return opts.armor or 5 end,
		combatArmorHardiness = function() return opts.hardiness or 30 end,
		combatDefense = function() return opts.defense or 3 end,
		combatMindpower = function() return opts.mind_power or 10 end,
		combatPhysicalResist = function() return opts.phys_save or 6 end,
		combatSpellResist = function() return opts.spell_save or 10 end,
		combatMentalResist = function() return opts.mind_save or 7 end,
	}
	if opts.disarmed then a.disarmed = opts.disarmed end
	if opts.psi_focus_combat then a.psi_focus_combat = opts.psi_focus_combat end
	if opts.phys_power_override then a.combatPhysicalpower = function() return opts.phys_power_override end end
	if opts.spell_power_override then a.combatSpellpower = function() return opts.spell_power_override end end
	if opts.global_speed then a.global_speed = opts.global_speed end
	if opts.stun_immune then a.stun_immune = opts.stun_immune end
	if opts.inc_damage then a.inc_damage = opts.inc_damage end
	if opts.resists_pen then a.resists_pen = opts.resists_pen end
	if opts.summon_time then a.summon_time = opts.summon_time end
	return a
end

-- =========================================================================
-- 1. Real Actor:getCombatStats: Archer, Dual-Wield, Shield, Unarmed, Disarmed, Psionic Guard
-- =========================================================================
do
	-- 1a. Archer with bow + quiver: ranged dmg & true ranged accuracy > melee, 0 RNG, 0 mutation
	local bow = {
		archery = "bow",
		combat = { range = 8, dam_mult = 1.25, atk = 5, physspeed = 1, talented = "bow" },
		isIdentified = function() return true end,
		getShortName = function() return "elm longbow" end,
	}
	local arrows = {
		archery_ammo = "bow",
		combat = { dam = 24, apr = 4, atk = 7, dammod = { dex = 0.7, str = 0.5 } },
		isIdentified = function() return true end,
		getShortName = function() return "quiver of elm arrows" end,
	}
	local psionic_calls = 0
	local archer = makeRealActor{
		name = "Skeleton Archer",
		stats = { str = 14, dex = 28, mag = 12, wil = 12, cun = 14, con = 10, lck = 50 },
		combat_atk = 6,
		combat_atk_ranged = 14,
		mainhand = bow,
		quiver = arrows,
	}
	local base_gcs = archer.getCombatStats
	archer.getCombatStats = function(self, kind, inven_id, item)
		if kind == "psionic" then
			psionic_calls = psionic_calls + 1
			error("MUTATION TRAP: getCombatStats('psionic') MUST NEVER be called!")
		end
		return base_gcs(self, kind, inven_id, item)
	end

	local snap_before = snapshotShallow(archer)
	local expected_stats = real_getCombatStats(archer, "mainhand", archer.INVEN_MAINHAND, 1)
	local melee_atk_only = math.floor(archer:combatAttack() + 0.5)
	rng_calls = 0
	local m_arch = MobileMonsterInfo.buildModel(archer)
	local snap_after = snapshotShallow(archer)
	local eq_ok, eq_err = tablesShallowEqual(snap_before, snap_after)

	check(rng_calls == 0, "1a: Archer extraction consumes 0 RNG")
	check(eq_ok, "1a: Archer actor has 0 persistent mutation (" .. tostring(eq_err) .. ")")
	check(psionic_calls == 0 and archer.use_psi_combat == nil, "1a: psionic path never invoked")
	check(expected_stats.archery == true and m_arch.combat.is_ranged == true, "1a: Archer detected as ranged")
	check(m_arch.combat.damage_main == math.floor(expected_stats.dmg) and m_arch.combat.damage_main > 0,
		("1a: Archer damage_main == floor(ranged dmg) (%s == %d)"):format(tostring(m_arch.combat.damage_main), math.floor(expected_stats.dmg)))
	check(m_arch.combat.damage_off == nil, "1a: Archer has no offhand damage")
	check(m_arch.combat.damage_text == tostring(m_arch.combat.damage_main), "1a: Archer damage_text is single integer")
	check(m_arch.combat.accuracy == math.floor(expected_stats.atk + 0.5),
		("1a: Archer accuracy uses ranged atk (%s == %d)"):format(tostring(m_arch.combat.accuracy), math.floor(expected_stats.atk + 0.5)))
	check(m_arch.combat.accuracy > melee_atk_only,
		("1a: Archer ranged accuracy (%d) strictly exceeds melee combatAttack (%d)"):format(m_arch.combat.accuracy, melee_atk_only))

	-- 1b. Bow without matching quiver ammo falls back to unarmed (is_ranged == false)
	local archer_no_ammo = makeRealActor{
		name = "Empty Quiver Archer",
		mainhand = bow,
		quiver = { archery_ammo = "shot", combat = { dam = 24 } }, -- mismatched ammo!
	}
	local m_noammo = MobileMonsterInfo.buildModel(archer_no_ammo)
	check(m_noammo.combat.is_ranged == false, "1b: Bow with mismatched ammo has is_ranged == false")
	check(m_noammo.combat.damage_off == nil and type(m_noammo.combat.damage_main) == "number",
		"1b: Bow with mismatched ammo falls back cleanly to unarmed single damage")

	-- 1c. Dual-wield melee ("main/off" format with real offhand multiplier)
	local sword = {
		type = "weapon", subtype = "longsword",
		combat = { dam = 32, atk = 4, apr = 3, dammod = { str = 1 }, talented = "sword" },
		isIdentified = function() return true end,
		getShortName = function() return "steel longsword" end,
	}
	local dagger = {
		type = "weapon", subtype = "dagger",
		combat = { dam = 22, atk = 6, apr = 5, dammod = { str = 0.45, dex = 0.45 }, talented = "knife" },
		isIdentified = function() return true end,
		getShortName = function() return "steel dagger" end,
	}
	local rogue = makeRealActor{
		name = "Cutthroat",
		stats = { str = 22, dex = 24, mag = 10, wil = 10, cun = 16, con = 12, lck = 50 },
		mainhand = sword,
		offhand = dagger,
	}
	local exp_main = real_getCombatStats(rogue, "mainhand", rogue.INVEN_MAINHAND, 1)
	local exp_off = real_getCombatStats(rogue, "offhand", rogue.INVEN_OFFHAND, 1)
	local m_rogue = MobileMonsterInfo.buildModel(rogue)
	check(m_rogue.combat.is_ranged == false, "1c: Dual-wield melee is_ranged == false")
	check(m_rogue.combat.damage_main == math.floor(exp_main.dmg), "1c: Dual-wield damage_main matches real getCombatStats")
	check(m_rogue.combat.damage_off == math.floor(exp_off.dmg) and m_rogue.combat.damage_off > 0,
		("1c: Dual-wield damage_off matches real getCombatStats (%s)"):format(tostring(m_rogue.combat.damage_off)))
	check(m_rogue.combat.damage_off < m_rogue.combat.damage_main, "1c: Real offhand multiplier makes offhand dmg < mainhand dmg")
	check(m_rogue.combat.damage_text == ("%d/%d"):format(m_rogue.combat.damage_main, m_rogue.combat.damage_off),
		"1c: Dual-wield damage_text formatted as 'main/off': " .. tostring(m_rogue.combat.damage_text))

	-- 1d. Mainhand + real ToME4 shield (special_combat, NO combat, NO T_STONESHIELD): single mainhand dmg!
	local real_shield = {
		slot = "OFFHAND",
		type = "armor", subtype = "shield",
		special_combat = { dam = 15, block = 35, physcrit = 3, dammod = { str = 1 }, talented = "shield" },
		isIdentified = function() return true end,
		getShortName = function() return "steel shield" end,
	}
	local bulwark = makeRealActor{
		name = "Skeleton Warrior",
		mainhand = sword,
		offhand = real_shield,
	}
	local m_bul = MobileMonsterInfo.buildModel(bulwark)
	check(m_bul.combat.damage_main == math.floor(real_getCombatStats(bulwark, "mainhand", bulwark.INVEN_MAINHAND, 1).dmg),
		"1d: Sword + real shield computes mainhand damage")
	check(m_bul.combat.damage_off == nil, "1d: Ordinary shield (special_combat only, no T_STONESHIELD) does NOT produce damage_off")
	check(m_bul.combat.damage_text == tostring(m_bul.combat.damage_main) and not m_bul.combat.damage_text:find("/", 1, true),
		"1d: Sword + real shield formats as single value: " .. tostring(m_bul.combat.damage_text))

	-- 1e. Mainhand + plain non-weapon shield (no combat, no special_combat): must NOT fall back to unarmed duplicate!
	local plain_shield = {
		slot = "OFFHAND",
		type = "armor", subtype = "shield",
		isIdentified = function() return true end,
		getShortName = function() return "wooden buckler" end,
	}
	local guard = makeRealActor{
		name = "Town Guard",
		mainhand = sword,
		offhand = plain_shield,
	}
	local m_guard = MobileMonsterInfo.buildModel(guard)
	check(m_guard.combat.damage_off == nil, "1e: Plain non-weapon shield does NOT produce unarmed duplicate damage_off")
	check(m_guard.combat.damage_text == tostring(m_guard.combat.damage_main), "1e: Plain non-weapon shield shows single mainhand damage")

	-- 1f. Mainhand + zero-damage offhand weapon: omitted (dmg must be > 0)!
	local zero_off_actor = {
		combat = { dam = 10 },
		getCombatStats = function(_, kind)
			if kind == "psionic" then error("psionic forbidden") end
			if kind == "mainhand" then return { dmg = 42.9, atk = 18.2, archery = false } end
			if kind == "offhand" then return { obj = { combat = { dam = 0 } }, dmg = 0.4, atk = 10, archery = false } end
		end,
	}
	local m_zero = MobileMonsterInfo.buildModel(zero_off_actor)
	check(m_zero.combat.damage_main == 42 and m_zero.combat.damage_off == nil and m_zero.combat.damage_text == "42",
		"1f: Zero-floor offhand damage (0.4 -> 0) omitted cleanly, mainhand floored to 42")

	-- 1g. Unarmed monster (empty MAINHAND & OFFHAND): single unarmed damage, NO redundant offhand duplicate!
	local bear = makeRealActor{
		name = "Grizzly Bear",
		stats = { str = 24, dex = 14, mag = 8, wil = 10, cun = 10, con = 18, lck = 50 },
		combat = { dam = 18, atk = 6, apr = 2, dammod = { str = 1 } },
	}
	local exp_bear = real_getCombatStats(bear, "mainhand", bear.INVEN_MAINHAND, 1)
	local m_bear = MobileMonsterInfo.buildModel(bear)
	check(m_bear.combat.damage_main == math.floor(exp_bear.dmg) and m_bear.combat.damage_main > 0,
		"1g: Unarmed monster extracts innate combat damage")
	check(m_bear.combat.damage_off == nil, "1g: Unarmed monster does NOT duplicate unarmed damage into damage_off")
	check(m_bear.combat.damage_text == tostring(m_bear.combat.damage_main), "1g: Unarmed damage_text is single integer")

	-- 1h. Disarmed dual-wielder: unarmed mainhand only, no offhand!
	local disarmed_rogue = makeRealActor{
		name = "Disarmed Rogue",
		mainhand = sword,
		offhand = dagger,
		disarmed = 1,
	}
	local m_dis = MobileMonsterInfo.buildModel(disarmed_rogue)
	check(m_dis.combat.damage_off == nil, "1h: Disarmed dual-wielder omits damage_off")
	check(m_dis.combat.damage_main == math.floor(real_getCombatStats(disarmed_rogue, "mainhand", disarmed_rogue.INVEN_MAINHAND, 1).dmg),
		"1h: Disarmed dual-wielder shows unarmed mainhand damage")

	-- 1i. Psionic-focus actor: restore the exact raw slot even when projection fails.
	local psi_called = false
	local mindslayer = makeRealActor{
		name = "Mindslayer",
		psi_focus_combat = 1,
		mainhand = sword,
		psionic = dagger,
	}
	local orig_gcs_ms = mindslayer.getCombatStats
	mindslayer.getCombatStats = function(self, kind, inv, item)
		if kind == "psionic" then psi_called = true; self:attr("use_psi_combat", 1); error("injected focus failure") end
		return orig_gcs_ms(self, kind, inv, item)
	end
	local ms_before = snapshotShallow(mindslayer)
	local m_ms = MobileMonsterInfo.buildModel(mindslayer)
	local ms_after = snapshotShallow(mindslayer)
	local ms_eq, ms_err = tablesShallowEqual(ms_before, ms_after)
	check(psi_called and rawget(mindslayer, "use_psi_combat") == nil and ms_eq,
		"1i: Psionic-focus actor restores raw slot on error (" .. tostring(ms_err) .. ")")
	check(m_ms.combat.damage_main ~= nil and m_ms.combat.damage_off == nil, "1i: Psionic-focus actor extracts mainhand cleanly")
	check(rng_calls == 0, "1: Zero RNG calls across all combat extraction tests")
end

-- =========================================================================
-- 2. Unidentified Enemy Weapon Anti-Spoiler (0 SECRET leak, 0 getName/force_id)
-- =========================================================================
do
	local name_calls = 0
	local short_calls = 0
	local force_id_seen = false
	local function makeSecretWeapon(extra)
		local w = {
			name = "SECRET_ARTIFACT_SPOILER",
			isIdentified = function() return false end,
			getUnidentifiedName = function() return "unidentified weapon" end,
			getName = function(_, t)
				name_calls = name_calls + 1
				if t and t.force_id then force_id_seen = true end
				return "SECRET_ARTIFACT_SPOILER"
			end,
			getShortName = function(_, t)
				short_calls = short_calls + 1
				if t and t.force_id then force_id_seen = true end
				return "SECRET_ARTIFACT_SPOILER"
			end,
			getDesc = function(_, t)
				if t and t.force_id then force_id_seen = true end
				error("getDesc MUST NOT be called on unidentified enemy weapon")
			end,
		}
		for k, v in pairs(extra) do w[k] = v end
		return w
	end

	local secret_sword = makeSecretWeapon{ type = "weapon", combat = { dam = 35, atk = 5, dammod = { str = 1 } } }
	local secret_dagger = makeSecretWeapon{ type = "weapon", combat = { dam = 20, atk = 4, dammod = { str = 0.5, dex = 0.5 } } }
	local enemy = makeRealActor{
		name = "Masked Duelist",
		mainhand = secret_sword,
		offhand = secret_dagger,
	}

	local m = MobileMonsterInfo.buildModel(enemy)
	local left_txt, right_txt = MobileMonsterInfo.formatTacticsColumns(m)
	local talents_txt = MobileMonsterInfo.formatTalentsText(m)
	local details_txt = MobileMonsterInfo.formatActorDetailsText(m)

	check(name_calls == 0 and short_calls == 0 and force_id_seen == false,
		("2: 0 getName/getShortName/force_id calls on unidentified enemy weapons (name=%d, short=%d)"):format(name_calls, short_calls))
	check(m.combat.damage_main ~= nil and m.combat.damage_off ~= nil and m.combat.damage_text:find("/", 1, true) ~= nil,
		"2: Numeric dual-wield damage extracted cleanly from unidentified enemy weapons: " .. tostring(m.combat.damage_text))
	check(not left_txt:find("SECRET_ARTIFACT_SPOILER", 1, true)
		and not right_txt:find("SECRET_ARTIFACT_SPOILER", 1, true)
		and not talents_txt:find("SECRET_ARTIFACT_SPOILER", 1, true)
		and not details_txt:find("SECRET_ARTIFACT_SPOILER", 1, true),
		"2: Zero SECRET_ARTIFACT_SPOILER leak across Tactics, Talents, and Details")
	check(details_txt:find("unidentified weapon", 1, true) ~= nil,
		"2: Details tab shows safe unidentified placeholder")
end

-- =========================================================================
-- 3. Skeleton Archer Scenario: Deduplicate Active Sustains & Rename Header
-- =========================================================================
do
	local skel_archer = makeRealActor{
		name = "Skeleton Archer",
		type = "undead", subtype = "skeleton",
		rank = 2, level = 8,
		stats = { str = 14, dex = 24, mag = 16, wil = 12, cun = 14, con = 10, lck = 50 },
		combat_atk_ranged = 10,
		armor = 5, hardiness = 30, defense = 3,
		phys_power_override = 14, spell_power_override = 22, mind_power = 10,
		phys_save = 6, spell_save = 10, mind_save = 7,
		mainhand = {
			archery = "bow",
			combat = { range = 8, dam_mult = 1.1, atk = 3, physspeed = 1 },
			isIdentified = function() return true end,
			getShortName = function() return "elm longbow" end,
		},
		quiver = {
			archery_ammo = "bow",
			combat = { dam = 18, apr = 3, atk = 4, dammod = { dex = 0.7, str = 0.5 } },
			isIdentified = function() return true end,
			getShortName = function() return "elm arrows" end,
		},
		sustain_talents = { T_ABSORB_LIFE = true },
		talents = { T_ABSORB_LIFE = 1, T_DRAIN = 3, T_ATTACK = 1 },
		talents_def = {
			T_ABSORB_LIFE = { id = "T_ABSORB_LIFE", name = "Absorb Life", mode = "sustained", type = { "spell/necrosis", 1 } },
			T_DRAIN = { id = "T_DRAIN", name = "Drain", mode = "activated", type = { "corruption/blight", 1 } },
			T_ATTACK = { id = "T_ATTACK", name = "Attack", mode = "activated", type = { "base/class", 1 } },
		},
	}

	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		local m = MobileMonsterInfo.buildModel(skel_archer)
		local left_raw, right_raw = MobileMonsterInfo.formatTacticsColumns(m)
		local left_p = MobileMonsterInfo.stripColorCodes(left_raw)
		local right_p = MobileMonsterInfo.stripColorCodes(right_raw)
		local talents_p = MobileMonsterInfo.stripColorCodes(MobileMonsterInfo.formatTalentsText(m))

		if loc == "zh_hans" then
			check(left_p:find("增益与持续", 1, true) ~= nil and left_p:find("Absorb Life", 1, true) ~= nil,
				"3 (zh): Absorb Life appears in left column 增益与持续")
			check(right_p:find("主要技能", 1, true) ~= nil, "3 (zh): Right column uses header '主要技能'")
			check(right_p:find("高危技能", 1, true) == nil, "3 (zh): Old header '高危技能' removed")
		else
			check(left_p:find("Buffs & Sustains", 1, true) ~= nil and left_p:find("Absorb Life", 1, true) ~= nil,
				"3 (en): Absorb Life appears in left column Buffs & Sustains")
			check(right_p:find("Key Talents", 1, true) ~= nil, "3 (en): Right column uses header 'Key Talents'")
			check(right_p:find("Key Threats", 1, true) == nil, "3 (en): Old header 'Key Threats' removed")
		end
		check(right_p:find("Absorb Life", 1, true) == nil,
			"3 (" .. loc .. "): Active sustain Absorb Life is NOT duplicated under right column Key Talents")
		check(right_p:find("Drain (3)", 1, true) ~= nil,
			"3 (" .. loc .. "): Activated Drain (3) appears under right column Key Talents")
		check(talents_p:find("Absorb Life", 1, true) ~= nil and talents_p:find("Drain", 1, true) ~= nil,
			"3 (" .. loc .. "): Talents tab remains complete with BOTH Active Sustains and Activated talents")
	end
end

-- =========================================================================
-- 4. Key Talents Priority Ordering & 0-Candidate Omission
-- =========================================================================
do
	config.settings.locale = "en_US"
	local function makeTalentActor(talents, sustains, eff_levels)
		local defs = {
			T_PRODIGY = { id = "T_PRODIGY", name = "Irresistible Sun", mode = "activated", uber = true, type = { "uber/strength", 1 } },
			T_INSTANT = { id = "T_INSTANT", name = "Shadowstep", mode = "activated", no_energy = true, type = { "cunning/stealth", 1 } },
			T_RUNE = { id = "T_RUNE", name = "Rune: Shielding", mode = "activated", type = { "inscriptions/runes", 1 } },
			T_ACT_HI = { id = "T_ACT_HI", name = "Flame", mode = "activated", type = { "spell/fire", 1 } },
			T_ACT_TIE_A = { id = "T_ACT_TIE_A", name = "Alpha Strike", mode = "activated", type = { "technique/combat", 1 } },
			T_ACT_TIE_B = { id = "T_ACT_TIE_B", name = "Beta Strike", mode = "activated", type = { "technique/combat", 1 } },
			T_ACT_LO = { id = "T_ACT_LO", name = "Spark", mode = "activated", type = { "spell/air", 1 } },
			T_SUS_ACTIVE = { id = "T_SUS_ACTIVE", name = "Active Aura", mode = "sustained", type = { "spell/aether", 1 } },
			T_SUS_INACTIVE = { id = "T_SUS_INACTIVE", name = "Dormant Aura", mode = "sustained", type = { "spell/aether", 1 } },
			T_PASSIVE = { id = "T_PASSIVE", name = "Thick Skin", mode = "passive", type = { "technique/combat-training", 1 } },
		}
		return makeRealActor{
			name = "Priority Tester",
			talents = talents,
			talents_def = defs,
			sustain_talents = sustains or {},
			eff_levels = eff_levels,
		}
	end

	-- 4a. Prodigy (raw 1) > Instant/Inscription (raw 2) > Activated (raw 5) even when Prodigy has lower raw_level!
	local a1 = makeTalentActor(
		{ T_SUS_ACTIVE = 5, T_PASSIVE = 5, T_SUS_INACTIVE = 5, T_ACT_HI = 5, T_INSTANT = 1, T_RUNE = 2, T_PRODIGY = 1 },
		{ T_SUS_ACTIVE = true }
	)
	local _, r1 = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(a1))
	local p1 = MobileMonsterInfo.stripColorCodes(r1)
	local pos_prod = p1:find("Irresistible Sun (1)", 1, true)
	local pos_rune = p1:find("Rune: Shielding (2)", 1, true)
	check(pos_prod ~= nil and pos_rune ~= nil and pos_prod < pos_rune,
		"4a: Prodigy > Inscription (higher raw_level than Instant), Active Sustain excluded")
	check(p1:find("Active Aura", 1, true) == nil and p1:find("Flame", 1, true) == nil,
		"4a: Only top 2 non-active-sustain candidates shown")

	-- 4b. Instant (tier 3) > higher-level Activated (tier 4)
	local a2 = makeTalentActor(
		{ T_SUS_ACTIVE = 5, T_ACT_HI = 5, T_INSTANT = 1, T_PASSIVE = 5 },
		{ T_SUS_ACTIVE = true }
	)
	local _, r2 = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(a2))
	local p2 = MobileMonsterInfo.stripColorCodes(r2)
	local pos_inst = p2:find("Shadowstep (1)", 1, true)
	local pos_flame = p2:find("Flame (5)", 1, true)
	check(pos_inst ~= nil and pos_flame ~= nil and pos_inst < pos_flame,
		"4b: Instant (tier 3) > Activated (tier 4)")

	-- 4c. Activated tie-break: raw_level desc, then effective level desc, then name asc
	local a3 = makeTalentActor(
		{ T_ACT_LO = 2, T_ACT_TIE_A = 3, T_ACT_TIE_B = 3, T_SUS_INACTIVE = 5 },
		{},
		{ T_ACT_TIE_A = 3.0, T_ACT_TIE_B = 4.5, T_ACT_LO = 2.0 }
	)
	local _, r3 = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(a3))
	local p3 = MobileMonsterInfo.stripColorCodes(r3)
	local pos_b = p3:find("Beta Strike (3)", 1, true)
	local pos_a = p3:find("Alpha Strike (3)", 1, true)
	check(pos_b ~= nil and pos_a ~= nil and pos_b < pos_a,
		"4c: Equal raw_level breaks tie by effective level descending (Beta 4.5 > Alpha 3.0)")
	check(p3:find("Spark", 1, true) == nil and p3:find("Dormant Aura", 1, true) == nil,
		"4c: Lower-level Activated and Inactive Sustain stay below top 2")

	-- 4d. Inactive Sustain (tier 4 sustained) > Passive (tier 5)
	local a4 = makeTalentActor(
		{ T_SUS_ACTIVE = 5, T_SUS_INACTIVE = 2, T_PASSIVE = 5 },
		{ T_SUS_ACTIVE = true }
	)
	local _, r4 = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(a4))
	local p4 = MobileMonsterInfo.stripColorCodes(r4)
	local pos_inact = p4:find("Dormant Aura (2)", 1, true)
	local pos_pass = p4:find("Thick Skin (5)", 1, true)
	check(pos_inact ~= nil and pos_pass ~= nil and pos_inact < pos_pass,
		"4d: Inactive Sustain > Passive (even when Passive has higher raw_level)")
	check(p4:find("Active Aura", 1, true) == nil, "4d: Active Sustain still excluded")

	-- 4e. 0-candidate omission when monster ONLY knows active sustains!
	local a5 = makeTalentActor(
		{ T_SUS_ACTIVE = 3 },
		{ T_SUS_ACTIVE = true }
	)
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		local l5, r5 = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(a5))
		local pl5 = MobileMonsterInfo.stripColorCodes(l5)
		local pr5 = MobileMonsterInfo.stripColorCodes(r5)
		check(pl5:find("Active Aura", 1, true) ~= nil, "4e (" .. loc .. "): Active sustain shown on left")
		check(pr5:find("Key Talents", 1, true) == nil and pr5:find("主要技能", 1, true) == nil
			and pr5:find("Active Aura", 1, true) == nil,
			"4e (" .. loc .. "): Key Talents block cleanly omitted when 0 non-active-sustain candidates remain")
	end

	-- 4f. Dedup via left column sustain list (effs.sustains) even if talent entry lacks is_active flag
	config.settings.locale = "en_US"
	local custom_model = {
		effects = {
			buffs = { { id = "T_MY_SUSTAIN", name = "My Sustain", is_sustain = true, label = "My Sustain" } },
			debuffs = {},
			sustains = { { id = "T_MY_SUSTAIN", name = "My Sustain", is_sustain = true, label = "My Sustain" } },
		},
		talents = {
			list = {
				{ id = "T_MY_SUSTAIN", name = "My Sustain", raw_level = 5, level = 5, mode = "activated", tier = 4, is_active = false },
				{ id = "T_BOLT", name = "Arcane Bolt", raw_level = 2, level = 2, mode = "activated", tier = 4, is_active = false },
			},
		},
	}
	local cl_raw, cr_raw = MobileMonsterInfo.formatTacticsColumns(custom_model)
	local cl_p = MobileMonsterInfo.stripColorCodes(cl_raw)
	local cr_p = MobileMonsterInfo.stripColorCodes(cr_raw)
	check(cl_p:find("My Sustain", 1, true) ~= nil and cr_p:find("My Sustain", 1, true) == nil and cr_p:find("Arcane Bolt (2)", 1, true) ~= nil,
		"4f: Left column sustain ID excludes duplicate from right column Key Talents even without is_active flag")
end

-- =========================================================================
-- 5. Tactics Right Column All 4 Combat Lines & Details Tab Dmg/伤害
-- =========================================================================
do
	local function makeStatActor(opts)
		return {
			name = "Combat Stat Mob",
			level = 12, rank = 2, life = 100, max_life = 100,
			getCombatStats = opts.getCombatStats,
			combatAttack = opts.combatAttack,
			combatArmor = opts.combatArmor,
			combatArmorHardiness = opts.combatArmorHardiness,
			combatDefense = opts.combatDefense,
			combatPhysicalpower = opts.combatPhysicalpower,
			combatSpellpower = opts.combatSpellpower,
			combatMindpower = opts.combatMindpower,
			combatPhysicalResist = opts.combatPhysicalResist,
			combatSpellResist = opts.combatSpellResist,
			combatMentalResist = opts.combatMentalResist,
			attr = real_attr,
		}
	end

	-- 5a. Full 4 lines (single damage + dual-wield) in en_US and zh_hans
	local full_single = makeStatActor{
		getCombatStats = function(_, kind)
			if kind == "mainhand" then return { dmg = 42.8, atk = 18.1, archery = false } end
			return nil
		end,
		combatArmor = function() return 5 end,
		combatArmorHardiness = function() return 30 end,
		combatDefense = function() return 3 end,
		combatPhysicalpower = function() return 14 end,
		combatSpellpower = function() return 22 end,
		combatMindpower = function() return 10 end,
		combatPhysicalResist = function() return 6 end,
		combatSpellResist = function() return 10 end,
		combatMentalResist = function() return 7 end,
	}

	config.settings.locale = "en_US"
	local m_en = MobileMonsterInfo.buildModel(full_single)
	local _, r_en = MobileMonsterInfo.formatTacticsColumns(m_en)
	local rp_en = MobileMonsterInfo.stripColorCodes(r_en)
	check(rp_en:find("Dmg 42  Acc 18", 1, true) ~= nil, "5a (en): Line 1 'Dmg 42  Acc 18' present: " .. rp_en)
	check(rp_en:find("Arm 5/30%  Def 3", 1, true) ~= nil, "5a (en): Line 2 'Arm 5/30%  Def 3' present")
	check(rp_en:find("Pow(P/S/M) 14/22/10", 1, true) ~= nil, "5a (en): Line 3 'Pow(P/S/M) 14/22/10' present")
	check(rp_en:find("Sav(P/S/M) 6/10/7", 1, true) ~= nil, "5a (en): Line 4 'Sav(P/S/M) 6/10/7' present")
	local det_en = MobileMonsterInfo.stripColorCodes(MobileMonsterInfo.formatActorDetailsText(m_en))
	check(det_en:find("Dmg: 42", 1, true) ~= nil and det_en:find("Acc: 18", 1, true) ~= nil and det_en:find("Def: 3", 1, true) ~= nil,
		"5a (en): Details tab includes Dmg alongside Acc and Def")

	config.settings.locale = "zh_hans"
	local m_zh = MobileMonsterInfo.buildModel(full_single)
	local _, r_zh = MobileMonsterInfo.formatTacticsColumns(m_zh)
	local rp_zh = MobileMonsterInfo.stripColorCodes(r_zh)
	check(rp_zh:find("伤害 42  命中 18", 1, true) ~= nil, "5a (zh): Line 1 '伤害 42  命中 18' present")
	check(rp_zh:find("护甲 5/30%  闪避 3", 1, true) ~= nil, "5a (zh): Line 2 '护甲 5/30%  闪避 3' present")
	check(rp_zh:find("强度(物/法/精) 14/22/10", 1, true) ~= nil, "5a (zh): Line 3 '强度(物/法/精) 14/22/10' present")
	check(rp_zh:find("豁免(物/法/精) 6/10/7", 1, true) ~= nil, "5a (zh): Line 4 '豁免(物/法/精) 6/10/7' present")
	local det_zh = MobileMonsterInfo.stripColorCodes(MobileMonsterInfo.formatActorDetailsText(m_zh))
	check(det_zh:find("伤害: 42", 1, true) ~= nil and det_zh:find("命中: 18", 1, true) ~= nil and det_zh:find("闪避: 3", 1, true) ~= nil,
		"5a (zh): Details tab includes 伤害 alongside 命中 and 闪避")

	-- 5b. Dual-wield "42/21" formatting in both locales
	local dual_mob = makeStatActor{
		getCombatStats = function(_, kind)
			if kind == "mainhand" then return { dmg = 42.3, atk = 18.0, archery = false } end
			if kind == "offhand" then return { obj = { combat = { dam = 15 } }, dmg = 21.9, atk = 18.0, archery = false } end
		end,
	}
	config.settings.locale = "en_US"
	local _, rd_en = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(dual_mob))
	check(MobileMonsterInfo.stripColorCodes(rd_en):find("Dmg 42/21  Acc 18", 1, true) ~= nil,
		"5b (en): Dual-wield displays 'Dmg 42/21  Acc 18'")
	config.settings.locale = "zh_hans"
	local _, rd_zh = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(dual_mob))
	check(MobileMonsterInfo.stripColorCodes(rd_zh):find("伤害 42/21  命中 18", 1, true) ~= nil,
		"5b (zh): Dual-wield displays '伤害 42/21  命中 18'")

	-- 5c. Damage-only & Accuracy-only line 1 variants in both locales
	local dmg_only = makeStatActor{
		getCombatStats = function(_, kind)
			if kind == "mainhand" then return { dmg = 42.0, archery = false } end
		end,
	}
	local acc_only = makeStatActor{
		combatAttack = function() return 18 end,
	}
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		local _, rdo = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(dmg_only))
		local _, rao = MobileMonsterInfo.formatTacticsColumns(MobileMonsterInfo.buildModel(acc_only))
		local pdo = MobileMonsterInfo.stripColorCodes(rdo)
		local pao = MobileMonsterInfo.stripColorCodes(rao)
		if loc == "en_US" then
			check(pdo == "Dmg 42", "5c (en): Damage-only renders exact 'Dmg 42' (got '" .. pdo .. "')")
			check(pao == "Acc 18", "5c (en): Accuracy-only renders exact 'Acc 18' (got '" .. pao .. "')")
		else
			check(pdo == "伤害 42", "5c (zh): Damage-only renders exact '伤害 42' (got '" .. pdo .. "')")
			check(pao == "命中 18", "5c (zh): Accuracy-only renders exact '命中 18' (got '" .. pao .. "')")
		end
	end
end

-- =========================================================================
-- 6. MobileInspectCard Geometry Sweep:
--    {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800} x {en_US, zh_hans} x {font_scale=100, 140, 170}
-- =========================================================================
do
	local FONT_CLASSES = { Base, Dialog, Button, Textzone, TextzoneList, Separator, Slider, MobileInspectCard }
	local function applyFontScale(fs_pct)
		mock_font_scale = fs_pct
		config.settings.font_scale = fs_pct
		local f = makeMockFont(math.max(10, math.floor(14 * (fs_pct / 100) + 0.5)))
		local fb = makeMockFont(math.max(10, math.floor(15 * (fs_pct / 100) + 0.5)))
		for _, cls in ipairs(FONT_CLASSES) do
			cls.font = f
			cls.font_h = f:lineSkip()
			cls.font_bold = fb
			cls.font_bold_h = fb:lineSkip()
		end
	end

	do
		local a = makeRealActor{}
		a.T_SOLIPSISM, a.psi, a.max_psi = "SOL", 80, 80
		local function build() return MobileMonsterInfo.buildModel(a, {viewer=a}) end
		check(not build().psi_label, "No Psi for a non-Solipsist")
		a.talents.SOL = 1
		local saved = config.settings.locale
		config.settings.locale = "en_US"
		-- Model real registered effects on both Lua 5.1 and LuaJIT.
		local old = package.loaded["engine.interface.ActorTemporaryEffects"]
		local effects = {tempeffect_def=a.tempeffect_def}
		package.loaded["engine.interface.ActorTemporaryEffects"] = effects
		local charges = setfenv(assert(loadstring('return "2#"', "@/data/timed_effects/other.lua")), {TemporaryEffects=effects})
		for idx, kind in ipairs({"physical", "magical", "mental", "magical", "other", "mental"}) do
			local id = "EFF_TEST"..idx
			a.tmp[id] = {dur=3}
			a.tempeffect_def[id] = {id=id, name="TEST"..idx, type=kind, desc="Effect"..idx.."#", status="detrimental",
				subtype={disease=idx==4}, hide=idx==6, charges=charges}
		end
		for _, value in ipairs({0, 40, 80}) do
			a.psi = value
			local model = build()
			for _, body in ipairs({MobileMonsterInfo.formatActorDetailsText(model), MobileMonsterInfo.formatClassicTooltipText(model),
				(MobileMonsterInfo.formatTacticsColumns(model))}) do
				check(body:find(("Psi %d/80 (%d%%)"):format(value, value*1.25), 1, true), "Separate Psi amount and percentage")
				for idx, label in ipairs({"Phys","Mag","Ment","Dis","Other"}) do
					check(body:find("Effect"..idx.."(4, 2) ["..label.."]",1,true), "Cleanse type and duration " .. label)
				end
				check(not body:find("Effect6") and not body:gsub("#[^#]*#", ""):find("#"), "Hidden effects and unsafe hashes suppressed")
			end
		end
		config.settings.locale = "zh_hans"
		check(MobileMonsterInfo.formatClassicTooltipText(build()):find("疾病"), "Localized disease")
		config.settings.locale = saved
		a.max_psi = 0
		check(not build().psi_label, "No invalid Psi ratio")
		a.max_psi = nil
		check(not build().psi_label, "No missing Psi denominator")
		package.loaded["engine.interface.ActorTemporaryEffects"] = old
	end

	local rich_boss = makeRealActor{
		name = "Master Skeleton Archer",
		type = "undead", subtype = "skeleton",
		rank = 4, level = 24, life = 680, max_life = 920,
		stats = { str = 18, dex = 34, mag = 22, wil = 18, cun = 20, con = 16, lck = 50 },
		combat_atk_ranged = 16,
		armor = 15, hardiness = 45, defense = 24,
		phys_power_override = 28, spell_power_override = 36, mind_power = 18,
		phys_save = 22, spell_save = 26, mind_save = 19,
		global_speed = 1.2,
		stun_immune = 0.8,
		resists = { all = 10, FIRE = 45, COLD = -25 },
		inc_damage = { DARKNESS = 30 },
		resists_pen = { DARKNESS = 20 },
		summon_time = 8,
		mainhand = {
			archery = "bow",
			combat = { range = 9, dam_mult = 1.25, atk = 6, physspeed = 1 },
			isIdentified = function() return true end,
			getShortName = function() return "yew longbow" end,
		},
		quiver = {
			archery_ammo = "bow",
			combat = { dam = 30, apr = 6, atk = 8, dammod = { dex = 0.7, str = 0.5 } },
			isIdentified = function() return true end,
			getShortName = function() return "yew arrows" end,
		},
		sustain_talents = { T_ABSORB_LIFE = true },
		talents = { T_ABSORB_LIFE = 3, T_DRAIN = 5, T_CRIPPLING_SHOT = 4 },
		talents_def = {
			T_ABSORB_LIFE = { id = "T_ABSORB_LIFE", name = "Absorb Life", mode = "sustained", type = { "spell/necrosis", 1 } },
			T_DRAIN = { id = "T_DRAIN", name = "Drain", mode = "activated", type = { "corruption/blight", 1 } },
			T_CRIPPLING_SHOT = { id = "T_CRIPPLING_SHOT", name = "Crippling Shot", mode = "activated", type = { "technique/archery-training", 1 } },
		},
		tmp = {
			EFF_DAMAGE_SHIELD = { dur = 3, power = 240 },
			EFF_BURNING = { dur = 2 },
		},
		tempeffect_def = {
			EFF_DAMAGE_SHIELD = { desc = "Damage Shield", status = "beneficial", decrease = 1 },
			EFF_BURNING = { desc = "Burning", status = "detrimental", decrease = 1 },
		},
	}
	rich_boss.damage_shield = 1
	rich_boss.damage_shield_absorb = 240
	rich_boss.EFF_DAMAGE_SHIELD = "EFF_DAMAGE_SHIELD"

	local gmap = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function(_, _, _, layer)
			if layer == Map.TERRAIN then return "Stone floor" end
			return nil
		end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR and x == 5 and y == 5 then return rich_boss end
			if layer == Map.TERRAIN then return { name = "Stone floor" } end
			return nil
		end,
	})
	local viewer = {
		x = 3, y = 5, player = true,
		canSee = function() return true end,
		reactionToward = function() return -100 end,
	}
	_G.game = {
		w = 800, h = 440, dialogs = {},
		player = viewer,
		level = { map = gmap },
		key = KeyBind.new(),
		mouse = Mouse.new(),
		registerDialog = function() end,
		unregisterDialog = function() end,
	}

	rich_boss.T_SOLIPSISM = "T_SOLIPSISM"
	rich_boss.talents.T_SOLIPSISM = 1
	rich_boss.psi, rich_boss.max_psi = 0, 80

	local viewports = {
		{ w = 320,  h = 240, scale = 1.0  },
		{ w = 640,  h = 360, scale = 1.0  },
		{ w = 800,  h = 440, scale = 1.0  },
		{ w = 1371, h = 617, scale = 1.71 },
		{ w = 1280, h = 800, scale = 1.0  },
	}
	local locales = { "en_US", "zh_hans" }
	local font_scales = { 100, 140, 170 }

	rng_calls = 0
	for _, vp in ipairs(viewports) do
		for _, loc in ipairs(locales) do
			for _, fs_pct in ipairs(font_scales) do
				mock_safe = { x = 0, y = 0, w = vp.w, h = vp.h }
				mock_scale = vp.scale
				_G.game.w, _G.game.h = vp.w, vp.h
				config.settings.locale = loc
				applyFontScale(fs_pct)

				local tag = ("%dx%d@%.2f %s fs=%d"):format(vp.w, vp.h, vp.scale, loc, fs_pct)
				local card = MobileInspectCard.new(math.floor(vp.w * 0.2), math.floor(vp.h * 0.5), 5, 5, { safe = mock_safe })
				local r = card.card_rect

				check(card._is_actor_card == true and card.active_tab == "tactics", "6: actor card opened on tactics (" .. tag .. ")")
				check(r.x >= 0 and r.y >= 0 and (r.x + r.w) <= vp.w and (r.y + r.h) <= vp.h,
					("6: card_rect strictly inside safe (%d,%d %dx%d) [%s]"):format(r.x, r.y, r.w, r.h, tag))

				check(card._actor_model.psi_pct == 0 and MobileMonsterInfo.stripColorCodes(card.tactics_left.text):gsub("%s",""):find("0/80(0%)", 1, true),
					"Psi visible on first tactical view " .. tag)
				local ul = card.ui_by_ui[card.tactics_left]
				local ur = card.ui_by_ui[card.tactics_right]
				check(ul ~= nil and ur ~= nil, "6: tactics_left and tactics_right mounted (" .. tag .. ")")
				check((ul.x + card.tactics_left.w) < ur.x and (ur.x + card.tactics_right.w) <= (card.iw or r.w),
					("6: 2 columns horizontally disjoint inside iw (%d+%d < %d, right=%d <= %d) [%s]"):format(
						ul.x, card.tactics_left.w, ur.x, ur.x + card.tactics_right.w, card.iw or r.w, tag))

				-- Zero vertical overlap with tab bar above & bottom action bar below
				local tab_bottom = (card.iy or 0) + card._tab_bar_rect.y + card._tab_bar_rect.h
				check(ul.y >= tab_bottom and ur.y >= tab_bottom,
					("6: columns below tab bar (ul.y=%d, ur.y=%d >= %d) [%s]"):format(ul.y, ur.y, tab_bottom, tag))
				if #card.action_buttons > 0 then
					local min_btn_y = math.huge
					for _, b in ipairs(card.action_buttons) do
						local ub = card.ui_by_ui[b]
						if ub and ub.y < min_btn_y then min_btn_y = ub.y end
					end
					if min_btn_y < math.huge then
						check((ul.y + card.tactics_left.h) <= min_btn_y and (ur.y + card.tactics_right.h) <= min_btn_y,
							("6: columns above action bar (bot=%d <= btn_y=%d) [%s]"):format(
								math.max(ul.y + card.tactics_left.h, ur.y + card.tactics_right.h), min_btn_y, tag))
					end
				end

				-- Scrollable right pane
				check(card.tactics_right.scrollbar ~= nil, "6: tactics_right has scrollbar enabled (" .. tag .. ")")

				-- Valid UTF-8 & zero horizontal line overflow inside both columns
				local fh = card.font and card.font:lineSkip() or 16
				local left_p = MobileMonsterInfo.stripColorCodes(card.tactics_left.text or "")
				local right_p = MobileMonsterInfo.stripColorCodes(card.tactics_right.text or "")
				check(is_valid_utf8(left_p) and is_valid_utf8(right_p), "6: valid UTF-8 in both columns (" .. tag .. ")")
				check(right_p:find("Absorb Life", 1, true) == nil, "6: Absorb Life never duplicated in right pane (" .. tag .. ")")

				for line in (left_p .. "\n"):gmatch("([^\n]*)\n") do
					check(utf8PxWidth(line, fh) <= card.tactics_left.w,
						("6: left line fits col_w=%d (%dpx: %s) [%s]"):format(card.tactics_left.w, utf8PxWidth(line, fh), line, tag))
				end
				for line in (right_p .. "\n"):gmatch("([^\n]*)\n") do
					check(utf8PxWidth(line, fh) <= card.tactics_right.w,
						("6: right line fits col_w=%d (%dpx: %s) [%s]"):format(card.tactics_right.w, utf8PxWidth(line, fh), line, tag))
				end

				-- Render cleanly without errors
				card:innerDisplayBack(0, 0, 1)
				card:innerDisplay(0, 0, 1)
			end
		end
	end
	check(rng_calls == 0, "6: Zero RNG calls across 30-cell MobileInspectCard geometry sweep")

	-- =========================================================================
	-- 7. GameOptions Mobile Tab: mobile_inspect_style (Default, 1-Tap Toggle, Persistence)
	-- =========================================================================
	do
		local saved_settings = {}
		local popup_opened = false
		local orig_dofile = _G.dofile
		_G.dofile = function(path)
			if path == "/mod/settings.lua" then return end
			return orig_dofile(path)
		end
		_G.colors = _G.colors or {
			WHITE = { r = 255, g = 255, b = 255 },
			BLACK = { r = 0, g = 0, b = 0 },
			GOLD = { r = 255, g = 215, b = 0 },
			GREY = { r = 160, g = 160, b = 160 },
			LIGHT_GREEN = { r = 0, g = 255, b = 0 },
			LIGHT_RED = { r = 255, g = 100, b = 100 },
			LIGHT_BLUE = { r = 100, g = 180, b = 255 },
			YELLOW = { r = 255, g = 255, b = 0 },
			simple = function(c) return { c.r, c.g, c.b } end,
		}
		package.loaded["engine.dialogs.GetQuantity"] = { new = function() return {} end }
		package.loaded["engine.dialogs.GetQuantitySlider"] = { new = function() return {} end }
		package.loaded["engine.dialogs.GetText"] = { new = function() return {} end }
		package.loaded["engine.ui.Textbox"] = { new = function() return {} end }
		package.loaded["engine.ui.Numberbox"] = { new = function() return {} end }
		package.loaded["engine.ui.NumberSlider"] = { new = function() return {} end }
		package.loaded["engine.ui.Checkbox"] = { new = function() return {} end }
		package.loaded["engine.ui.VariableList"] = List
		package.loaded["engine.Tiles"] = { loadImage = function() return nil end }
		package.loaded["mod.dialogs.GameOptions"] = nil
		local orig_listPopup = Dialog.listPopup
		Dialog.listPopup = function(...)
			popup_opened = true
			return orig_listPopup(...)
		end

		mock_safe = { x = 0, y = 0, w = 800, h = 440 }
		mock_scale = 1.0
		applyFontScale(100)
		_G.game.__mod_info = { short_name = "tome" }
		_G.game.checkGameOption = function() return false end
		_G.game.triggerHook = function() end
		_G.game.isAddonActive = function() return false end
		_G.game.w, _G.game.h = 800, 440
		_G.game.saveSettings = function(_, name, data)
			saved_settings[name] = data
			return true
		end
		_G.game.uiset = { layout = {}, checkGameOption = function() return false end }
		config.settings.mobile_ui = true
		config.settings.tome = {}
		config.settings.mobile_inspect_style = nil

		local GameOptions = require "mod.dialogs.GameOptions"
		local function baseTomeSettings()
			return {
				gfx = { tiles = "shockbolt", size = "64x64" },
				ui_mode = "minimalist",
				uiset_mode = "Minimalist",
				log_fade = 3,
				fonts = { type = "fantasy", size = "normal" },
				hotkey_icons = true,
				hotkey_icons_size = 48,
				hotkey_icons_rows = 1,
				effects_icons = true,
				map_zoom = 1,
			}
		end
		for _, loc in ipairs({ "en_US", "zh_hans" }) do
			config.settings.locale = loc
			config.settings.tome = baseTomeSettings()
			config.settings.mobile_inspect_style = nil
			saved_settings = {}
			popup_opened = false

			local go = GameOptions.new("mobile")
			local item = nil
			for _, it in ipairs(go.list or {}) do
				if it.id == "mobile_inspect_style" then item = it break end
			end
			check(item ~= nil, "7 (" .. loc .. "): mobile_inspect_style exposed in GameOptions Mobile tab")
			if item then
				local name_p = MobileMonsterInfo.stripColorCodes(item.name:toString())
				if loc == "zh_hans" then
					check(name_p == "怪物查看样式", "7 (zh): Option label is '怪物查看样式' (got " .. name_p .. ")")
					check(item.status() == "战术卡片", "7 (zh): Default status is '战术卡片' (got " .. tostring(item.status()) .. ")")
				else
					check(name_p == "Monster Inspect Style", "7 (en): Option label is 'Monster Inspect Style' (got " .. name_p .. ")")
					check(item.status() == "Tactical Card", "7 (en): Default status is 'Tactical Card' (got " .. tostring(item.status()) .. ")")
				end

				-- 1-tap toggle tactical -> classic (no listPopup)
				item.fct(item, 1, "left")
				check(popup_opened == false, "7 (" .. loc .. "): 2-choice option toggles in 1 tap without listPopup")
				check(config.settings.tome.mobile_inspect_style == "classic",
					"7 (" .. loc .. "): 1st tap switches config.settings.tome.mobile_inspect_style to 'classic'")
				check(saved_settings["tome.mobile_inspect_style"] == 'tome.mobile_inspect_style = "classic"\n',
					"7 (" .. loc .. "): saveSettings persists tome.mobile_inspect_style = 'classic'")
				check(type(saved_settings["mobile_settings"]) == "string"
					and saved_settings["mobile_settings"]:find('mobile_inspect_style = "classic"', 1, true) ~= nil,
					"7 (" .. loc .. "): mobile_settings also persists mobile_inspect_style = 'classic'")
				if loc == "zh_hans" then
					check(item.status() == "原版显示", "7 (zh): Classic status is '原版显示'")
				else
					check(item.status() == "Classic", "7 (en): Classic status is 'Classic'")
				end

				-- 2nd 1-tap toggle classic -> tactical
				item.fct(item, 1, "left")
				check(config.settings.tome.mobile_inspect_style == "tactical",
					"7 (" .. loc .. "): 2nd tap toggles back to 'tactical'")
				check(saved_settings["tome.mobile_inspect_style"] == 'tome.mobile_inspect_style = "tactical"\n',
					"7 (" .. loc .. "): saveSettings persists tome.mobile_inspect_style = 'tactical'")
			end
		end

		-- Desktop isolation: mobile tab is NOT added when isMobileUI() == false
		config.settings.mobile_ui = false
		config.settings.locale = "en_US"
		local go_desk = GameOptions.new()
		local has_mobile_tab = false
		if go_desk.c_tabs and go_desk.c_tabs.tabs then
			for _, t in ipairs(go_desk.c_tabs.tabs) do
				if t.kind == "mobile" then has_mobile_tab = true end
			end
		end
		check(has_mobile_tab == false, "7: Desktop GameOptions stays untouched (no Mobile tab)")
		config.settings.mobile_ui = true
		Dialog.listPopup = orig_listPopup
		_G.dofile = orig_dofile
	end

	-- =========================================================================
	-- 8. Classic Display Mode (formatClassicTooltipText + MobileInspectCard Classic)
	-- =========================================================================
	do
		-- 8a. Normalization of mobile_inspect_style
		config.settings.tome = {}
		config.settings.mobile_inspect_style = nil
		check(MobileInspectCard.getInspectStyle() == "tactical", "8a: nil normalizes to 'tactical'")
		config.settings.tome.mobile_inspect_style = "unknown_garbage"
		check(MobileInspectCard.getInspectStyle() == "tactical", "8a: unknown value normalizes to 'tactical'")
		config.settings.tome.mobile_inspect_style = "classic"
		check(MobileInspectCard.getInspectStyle() == "classic", "8a: 'classic' honored cleanly")
		config.settings.tome.mobile_inspect_style = "tactical"
		config.settings.mobile_inspect_style = "classic"
		check(MobileInspectCard.getInspectStyle() == "tactical", "8a: explicit tome.mobile_inspect_style='tactical' overrides stale top-level")

		-- 8b. Classic mode card with unidentified weapon, Actor:tooltip() trap, talents_cd trap, RNG trap!
		local classic_tooltip_called = false
		local classic_name_calls = 0
		local classic_force_id = false
		local secret_bow = {
			name = "SECRET_CLASSIC_SPOILER",
			archery = "bow",
			combat = { range = 9, dam_mult = 1.25, atk = 6, physspeed = 1 },
			isIdentified = function() return false end,
			getUnidentifiedName = function() return "unidentified yew longbow" end,
			getName = function(_, t)
				classic_name_calls = classic_name_calls + 1
				if t and t.force_id then classic_force_id = true end
				return "SECRET_CLASSIC_SPOILER"
			end,
			getShortName = function(_, t)
				classic_name_calls = classic_name_calls + 1
				if t and t.force_id then classic_force_id = true end
				return "SECRET_CLASSIC_SPOILER"
			end,
			getDesc = function() error("must not call getDesc on unidentified enemy weapon") end,
		}
		local classic_arrows = {
			archery_ammo = "bow",
			combat = { dam = 30, apr = 6, atk = 8, dammod = { dex = 0.7, str = 0.5 } },
			isIdentified = function() return true end,
			getShortName = function() return "yew arrows" end,
		}
		local classic_boss = makeRealActor{
			name = "Classic Dread Archer",
			type = "undead", subtype = "skeleton",
			rank = 4, level = 24, life = 680, max_life = 920, life_regen = 2.5,
			stats = { str = 18, dex = 34, mag = 22, wil = 18, cun = 20, con = 16, lck = 50 },
			combat_atk_ranged = 16,
			armor = 15, hardiness = 45, defense = 24,
			phys_power_override = 28, spell_power_override = 36, mind_power = 18,
			phys_save = 22, spell_save = 26, mind_save = 19,
			global_speed = 1.25,
			stun_immune = 0.8,
			resists = { all = 10, FIRE = 45, COLD = -25 },
			summon_time = 8,
			mainhand = secret_bow,
			quiver = classic_arrows,
			sustain_talents = { T_ABSORB_LIFE = true },
			talents = { T_ABSORB_LIFE = 3, T_DRAIN = 5 },
			talents_def = {
				T_ABSORB_LIFE = { id = "T_ABSORB_LIFE", name = "Absorb Life", mode = "sustained", type = { "spell/necrosis", 1 } },
				T_DRAIN = { id = "T_DRAIN", name = "Drain", mode = "activated", type = { "corruption/blight", 1 } },
			},
			tmp = {
				EFF_DAMAGE_SHIELD = { dur = 3, power = 240 },
				EFF_BURNING = { dur = 2 },
			},
			tempeffect_def = {
				EFF_DAMAGE_SHIELD = { desc = "Damage Shield", status = "beneficial", decrease = 1 },
				EFF_BURNING = { desc = "Burning", status = "detrimental", decrease = 1 },
			},
		}
		classic_boss.combat_critical_power = 25
		classic_boss.size_category = 4
		classic_boss.on_melee_hit = { FIRE = 20 }
		classic_boss.damage_shield = 1
		classic_boss.damage_shield_absorb = 240
		classic_boss.EFF_DAMAGE_SHIELD = "EFF_DAMAGE_SHIELD"
		classic_boss.desc = "A classic skeletal marksman."
		classic_boss.faction = "undead"
		classic_boss.talents_cd = { T_DRAIN = 9 }
		classic_boss.isTalentCoolingDown = function() error("MUST NOT read enemy cooldowns in classic mode!") end
		classic_boss.tooltip = function()
			classic_tooltip_called = true
			error("Actor:tooltip() MUST NEVER be called in classic mode!")
		end

		local classic_seen = true
		local classic_map = setmetatable({
			w = 20, h = 20,
			seens = function() return classic_seen end,
			remembers = function() return true end,
			checkEntity = function(_, _, _, layer)
				if layer == Map.TERRAIN then return "Stone floor" end
				return nil
			end,
		}, {
			__call = function(_, x, y, layer)
				if layer == Map.ACTOR and x == 5 and y == 5 then return classic_boss end
				if layer == Map.TERRAIN then return { name = "Stone floor" } end
				return nil
			end,
		})
		_G.game.level = { map = classic_map }
		_G.game.player = viewer

		-- Tactical mode first: verify 2-column tabbed card
		mock_safe = { x = 0, y = 0, w = 800, h = 440 }
		mock_scale = 1.0
		_G.game.__mod_info = { short_name = "tome" }
		_G.game.checkGameOption = function() return false end
		_G.game.triggerHook = function() end
		_G.game.isAddonActive = function() return false end
		_G.game.w, _G.game.h = 800, 440
		applyFontScale(100)
		config.settings.locale = "en_US"
		config.settings.tome.mobile_inspect_style = "tactical"
		local tac_card = MobileInspectCard.new(120, 200, 5, 5, { safe = mock_safe })
		check(tac_card._is_actor_card == true and tac_card._is_classic_actor == false
			and tac_card.tab_buttons ~= nil and tac_card.tactics_left ~= nil and tac_card.tactics_right ~= nil
			and tac_card.classic_zone == nil,
			"8b: 'tactical' mode opens 2-column tabbed card with 0 classic_zone")

		-- Targeting opens the full-width scrollable details first, without
		-- replacing actor data or the normal inspection defaults.
		local aim = "Lightning\n(5, 5)\nChoose endpoint\nRange 2/10"
		for _, style in ipairs{"tactical", "classic"} do
			config.settings.tome.mobile_inspect_style = style
			local card = MobileInspectCard.new(60, 120, 5, 5, {
				safe = {x=0, y=0, w=320, h=240}, read_only=true, target_details=aim,
			})
			check(card._is_actor_card and #card.action_buttons == 0 and card.card_rect.w <= 320,
				"Target details stay read-only on a narrow screen: " .. style)
			local text
			if style == "classic" then
				text = card._classic_text
				check(card.classic_zone.scrollbar and #card.classic_zone.list > 0, "Scrollable classic target")
			else
				text = card.textzone.text
				check(card.active_tab == "details" and card.textzone.scrollbar, "Target details initially visible")
				card:switchTab("tactics")
				check(card.active_tab == "tactics", "Tactics remain accessible")
			end
			check(text:sub(1,#aim) == aim and text:find("Stone floor",1,true) and not text:find("SECRET",1,true),
				"Aim precedes safe actor details: " .. style)
		end

		-- Switch to Classic mode and verify single-column scrollable TextzoneList + full vanilla fields in en_US & zh_hans
		config.settings.tome.mobile_inspect_style = "classic"
		rng_calls = 0
		for _, loc in ipairs({ "en_US", "zh_hans" }) do
			config.settings.locale = loc
			local cl_card = MobileInspectCard.new(120, 200, 5, 5, { safe = mock_safe })
			check(cl_card._is_actor_card == true and cl_card._is_classic_actor == true,
				"8b (" .. loc .. "): 'classic' mode opens classic actor card")
			check(cl_card.tab_buttons == nil and cl_card._tab_bar_rect == nil and cl_card.active_tab == nil
				and cl_card.tactics_left == nil and cl_card.tactics_right == nil and cl_card.talents_zone == nil,
				"8b (" .. loc .. "): 'classic' mode has 0 tab bar and 0 2-column panes")
			check(cl_card.classic_zone ~= nil and cl_card.classic_zone.scrollbar ~= nil
				and type(cl_card.classic_zone.list) == "table" and #cl_card.classic_zone.list > 0,
				"8b (" .. loc .. "): 'classic' mode renders single scrollable TextzoneList body")
			check(#cl_card.action_buttons == 3,
				"8b (" .. loc .. "): 'classic' mode preserves bottom mobile action bar (Move/Attack, Inspect, More...)")

			local txt = MobileMonsterInfo.stripColorCodes(cl_card._classic_text or "")
			local card_title = MobileMonsterInfo.stripColorCodes(cl_card.title or "")
			check(card_title:find("Classic Dread Archer", 1, true) ~= nil, "8b (" .. loc .. "): Classic card title has actor name")
			check(txt:find("Classic Dread Archer", 1, true) == nil, "8b (" .. loc .. "): Classic card body omits redundant title repetition")
			check(txt:find(loc == "zh_hans" and "生命: 680/920" or "HP: 680/920", 1, true) ~= nil, "8b (" .. loc .. "): Classic text has localized HP/regen")
			local full_btn_found = false
			for _, b in ipairs(cl_card.action_buttons) do
				if b.text == (loc == "zh_hans" and "完整面板" or "Full Sheet") then full_btn_found = true end
			end
			check(full_btn_found, "8b (" .. loc .. "): Classic card uses unified Full Sheet / 完整面板 button label")
			check(txt:find("175%", 1, true) ~= nil, "8b (" .. loc .. "): Classic text has Critical Mult 175%")
			check(txt:find("unidentified yew longbow", 1, true) ~= nil,
				"8b (" .. loc .. "): Classic text uses safe unidentified weapon name")
			check(txt:find("yew arrows", 1, true) ~= nil, "8b (" .. loc .. "): Classic text shows quiver ammo")
			check(txt:find("Absorb Life", 1, true) ~= nil and txt:find("Drain", 1, true) ~= nil,
				"8b (" .. loc .. "): Classic text shows active sustains and known talents")
			check(txt:find("A classic skeletal marksman.", 1, true) ~= nil, "8b (" .. loc .. "): Classic text shows desc")
			check(txt:find("Stone floor", 1, true) ~= nil, "8b (" .. loc .. "): Classic text shows ground tooltip")
			check(txt:find("SECRET_CLASSIC_SPOILER", 1, true) == nil,
				"8b (" .. loc .. "): ZERO SECRET_CLASSIC_SPOILER leak in classic mode")
			check(txt:find("CD", 1, true) == nil, "8b (" .. loc .. "): ZERO enemy cooldown leak in classic mode")

			if loc == "en_US" then
				check(txt:find("Hardiness/Armour: 45% / 15", 1, true) ~= nil, "8b (en): Hardiness/Armour present")
				check(txt:find("Size: big", 1, true) ~= nil, "8b (en): Size present")
				check(txt:find("Accuracy:", 1, true) ~= nil and txt:find("Defense:  24", 1, true) ~= nil, "8b (en): Accuracy/Defense present")
				check(txt:find("P. power: 28", 1, true) ~= nil and txt:find("P. save:  22", 1, true) ~= nil, "8b (en): P. power/P. save present")
				check(txt:find("S. power: 36", 1, true) ~= nil and txt:find("S. save:  26", 1, true) ~= nil, "8b (en): S. power/S. save present")
				check(txt:find("M. power: 18", 1, true) ~= nil and txt:find("M. save:  19", 1, true) ~= nil, "8b (en): M. power/M. save present")
				check(txt:find("Main: unidentified yew longbow (", 1, true) ~= nil, "8b (en): Main weapon + numeric damage present")
				check(txt:find("Melee Retaliation: 20", 1, true) ~= nil, "8b (en): Melee Retaliation present")
				check(txt:find("Time left: 8t", 1, true) ~= nil, "8b (en): Time left present")
			else
				check(txt:find("护甲强度/护甲: 45% / 15", 1, true) ~= nil, "8b (zh): 护甲强度/护甲 present")
				check(txt:find("体型: 大型", 1, true) ~= nil, "8b (zh): 体型 present")
				check(txt:find("命中值　：", 1, true) ~= nil and txt:find("闪避值　：24", 1, true) ~= nil, "8b (zh): 命中/闪避 present")
				check(txt:find("物理强度：28", 1, true) ~= nil and txt:find("物理豁免：22", 1, true) ~= nil, "8b (zh): 物理强度/物理豁免 present")
				check(txt:find("法术强度：36", 1, true) ~= nil and txt:find("法术豁免：26", 1, true) ~= nil, "8b (zh): 法术强度/法术豁免 present")
				check(txt:find("精神强度：18", 1, true) ~= nil and txt:find("精神豁免：19", 1, true) ~= nil, "8b (zh): 精神强度/精神豁免 present")
				check(txt:find("主手: unidentified yew longbow (", 1, true) ~= nil, "8b (zh): 主手 + numeric damage present")
				check(txt:find("近战反伤: 20", 1, true) ~= nil, "8b (zh): 近战反伤 present")
				check(txt:find("剩余回合: 8回", 1, true) ~= nil, "8b (zh): 剩余回合 present")
			end
		end

		-- Unarmed classic mode displays Damage: <N> & respects hide_level_tooltip
		config.settings.locale = "en_US"
		local unarmed_classic = makeRealActor{ name = "Wild Bear", level = 15, combat = { dam = 20, dammod = { str = 1 } } }
		unarmed_classic.hide_level_tooltip = true
		local un_txt = MobileMonsterInfo.stripColorCodes(MobileMonsterInfo.formatClassicTooltipText(MobileMonsterInfo.buildModel(unarmed_classic)))
		check(un_txt:find("Level: ??", 1, true) ~= nil, "8b: Classic mode respects hide_level_tooltip -> '??'")
		check(un_txt:find("Damage:", 1, true) ~= nil and un_txt:find("Main:", 1, true) == nil,
			"8b: Unarmed actor in classic mode displays 'Damage:' instead of 'Main:'")

		-- Fail-closed visibility loss wipes classic_zone completely
		local wipe_card = MobileInspectCard.new(120, 200, 5, 5, { safe = mock_safe })
		classic_seen = false
		wipe_card:innerDisplay(0, 0, 1)
		check(wipe_card._inspected_actor == nil and wipe_card._actor_model == nil
			and wipe_card._classic_text:find("Classic Dread Archer", 1, true) == nil
			and wipe_card.classic_zone.items["classic"] == nil,
			"8b: Visibility loss wipes classic_zone cache and _classic_text")
		classic_seen = true

		check(classic_tooltip_called == false and classic_name_calls == 0 and classic_force_id == false and rng_calls == 0,
			("8b: Classic mode preserves 0 Actor:tooltip / 0 getName / 0 force_id / 0 RNG (name=%d)"):format(classic_name_calls))

		-- 8c. Full 30-cell geometry sweep in Classic mode across viewports x locales x font_scales + reclampToSafeArea()
		config.settings.tome.mobile_inspect_style = "classic"
		rng_calls = 0
		for _, vp in ipairs(viewports) do
			for _, loc in ipairs(locales) do
				for _, fs_pct in ipairs(font_scales) do
					mock_safe = { x = 0, y = 0, w = vp.w, h = vp.h }
					mock_scale = vp.scale
					_G.game.w, _G.game.h = vp.w, vp.h
					config.settings.locale = loc
					applyFontScale(fs_pct)

					local tag = ("classic %dx%d@%.2f %s fs=%d"):format(vp.w, vp.h, vp.scale, loc, fs_pct)
					local card = MobileInspectCard.new(math.floor(vp.w * 0.2), math.floor(vp.h * 0.5), 5, 5, { safe = mock_safe })
					card:reclampToSafeArea()
					local r = card.card_rect
					check(card._is_classic_actor == true and card.tab_buttons == nil and card.classic_zone ~= nil,
						"8c: classic layout active (" .. tag .. ")")
					check(r.x >= 0 and r.y >= 0 and (r.x + r.w) <= vp.w and (r.y + r.h) <= vp.h,
						("8c: classic card_rect inside safe (%d,%d %dx%d) [%s]"):format(r.x, r.y, r.w, r.h, tag))
					check(card.classic_zone.scrollbar ~= nil, "8c: classic_zone scrollable (" .. tag .. ")")
					local uc = card.ui_by_ui[card.classic_zone]
					check(uc ~= nil and (uc.x + card.classic_zone.w) <= (card.iw or r.w),
						("8c: classic_zone fits iw (%d+%d <= %d) [%s]"):format(
							uc and uc.x or -1, card.classic_zone.w, card.iw or r.w, tag))
					if #card.action_buttons > 0 then
						local min_btn_y = math.huge
						for _, b in ipairs(card.action_buttons) do
							local ub = card.ui_by_ui[b]
							if ub and ub.y < min_btn_y then min_btn_y = ub.y end
						end
						check(uc ~= nil and (uc.y + card.classic_zone.h) <= min_btn_y,
							("8c: classic_zone strictly above bottom buttons (bot=%d <= btn_y=%d) [%s]"):format(
								uc and (uc.y + card.classic_zone.h) or -1, min_btn_y, tag))
					end
					check(is_valid_utf8(MobileMonsterInfo.stripColorCodes(card._classic_text or "")),
						"8c: classic text valid UTF-8 (" .. tag .. ")")
					card:innerDisplayBack(0, 0, 1)
					card:innerDisplay(0, 0, 1)
				end
			end
		end
		check(rng_calls == 0, "8c: Zero RNG calls across 30-cell Classic mode geometry sweep")
		config.settings.tome.mobile_inspect_style = "tactical"
	end

	-- Batch 101b: verify target context in both scroll bodies with the real
	-- Predator scaling getters and production faction direction.
	do
		local locale, old_engine = config.settings.locale, _G.engine
		config.settings.locale = "en_US"
		local faction_src = assert(io.open("game/engines/default/engine/Faction.lua")):read("*a")
		local faction_env = { _M = { factions = { foes = { name = "Foes", reaction = { allies = 17 } } } }, game = game }
		setfenv(assert(loadstring(assert(faction_src:match("(function _M:factionReaction.-\nend)")))), faction_env)()
		_G.engine = setmetatable({ Faction = faction_env._M }, { __index = old_engine or {} })
		local source = assert(io.open("game/modules/tome/data/talents/cursed/predator.lua")):read("*a")
		local predator
		local chunk = assert(source:match('(newTalent{%s*name = "Predator".-\n})'))
		setfenv(assert(loadstring(chunk)), { newTalent = function(t) predator = t end })()
		predator.id = "predator"
		local viewer = makeRealActor({name = "Hunter"})
		viewer.T_VIM_POOL, viewer.T_PREDATOR = "vim", predator.id
		viewer.talents_def = { predator = predator }
		viewer.combatTalentScale = Combat.combatTalentScale
		viewer.knowTalentType = function(self, key) return key == "wild-gift/antimagic" and self.antimagic end
		local foe = makeRealActor({name = "dreaming horror", type = "horror", rank = 3})
		foe.faction, viewer.faction = "foes", "allies"
		viewer.reactionToward = function() return 99 end
		foe.reactionToward = function(self, other, direct) if other == viewer then return direct and self.personal or -99 end end
		foe.personal = -42
		foe.descriptor = {classes = {"#GREEN#Mage#LAST#", "Archer#"}}
		local hooks = 0
		foe.custom_tooltip = function() hooks = hooks + 1 end
		for _, pool in ipairs({"mana", "vim", "positive", "negative"}) do
			foe["T_" .. pool:upper() .. "_POOL"] = pool
			foe[pool], foe["max_" .. pool], foe.talents[pool] = 0, 120, 1
		end
		local function both(test)
			local model = MobileMonsterInfo.buildModel(foe, {viewer = viewer})
			for _, format in ipairs({MobileMonsterInfo.formatActorDetailsText, MobileMonsterInfo.formatClassicTooltipText}) do
				local text = MobileMonsterInfo.stripColorCodes(format(model))
				test(function(value) return text:find(value, 1, true) end)
			end
		end
		both(function(has)
			check(has("Faction: Foes (friendly, +17)") and has("Personal reaction: hostile, -42"), "Target-facing standings")
			check(has("Classes: Mage, Archer") and not has("#") and has("awake, beware!"), "Public class names and awake warning")
			check(not has("0/120") and not has("Vim Value") and not has("Predator:"), "No viewer privileges")
		end)
		foe.personal, foe.dreamer_sleep_state = 0, 1
		viewer.antimagic, viewer.talents.predator = true, 5
		both(function(has)
			check(has("Personal reaction: neutral, +0") and has("asleep and dreamy"), "Neutral and asleep")
			check(has("Mana: 0/120") and has("Vim: 0/120") and has("Positive: 0/120") and has("Negative: 0/120"), "All known pools at zero")
			check(not has("Vim Value") and has("Predator: +0 acc, +0 apr"), "No prior Predator kills")
		end)
		check(viewer.predator_type_history == nil, "No history created while inspecting")
		foe.name, foe.dreamer_sleep_state, foe.sleep_particle = "Aster the dreaming horror", nil, {}
		both(function(has) check(has("awake, beware!"), "Renamed dreaming horror retains its wake warning") end)
		foe.name, foe.sleep_particle, foe.talents.vim = "Other horror", nil, nil
		viewer.predator_type_history, viewer.talents.vim = {horror = 11}, 1
		both(function(has)
			check(not has("awake") and not has("Vim: 0/120") and has("Vim Value: 21"), "Independent kill value, no spurious warning")
			check(has("Predator: +13 acc, +6 apr"), "Real Predator ATK and APR by type")
		end)
		viewer = foe
		foe.reactionToward = function() return 100 end
		both(function(has) check(not has("Personal reaction"), "Self omits personal reaction") end)
		check(hooks == 0 and rng_calls == 0, "No tooltip hooks or RNG in context")
		config.settings.locale, _G.engine = locale, old_engine
	end

	-- =========================================================================
	-- 9. R1-M1: Real Combat:combatDefense(true) + Real Tactical Expert + Real Actor:canSee
	--    (0 RNG, 0 canSeeNoCache, 0 can_see_cache mutation, unconditional canSee restoration)
	-- =========================================================================
	do
		-- Load REAL Actor:canSee from Actor.lua
		local cansee_chunk = assert(actor_src:match("(function _M:canSee%(.-end)\n\n%-%-%- Reset our own seeing cache"))
		local cs_env = setmetatable({ _M = {} }, { __index = _G })
		setfenv(assert(loadstring(cansee_chunk, "Actor_canSee_r1m1")), cs_env)()
		local real_canSee = assert(cs_env._M.canSee)

		-- Load REAL T_TACTICAL_EXPERT talent definition from data/talents/cunning/tactical.lua
		local tact_src = assert(io.open("game/modules/tome/data/talents/cunning/tactical.lua", "r")):read("*a")
		local tact_chunk = assert(tact_src:match("(newTalent{%s*name = \"Tactical Expert\".-\n})"))
		local captured_tact = nil
		local tact_env = setmetatable({
			newTalent = function(def) captured_tact = def end,
			cuns_req1 = {},
		}, { __index = _G })
		setfenv(assert(loadstring(tact_chunk, "TacticalExpert_r1m1")), tact_env)()
		check(type(captured_tact) == "table" and type(captured_tact.do_tact_update) == "function",
			"9: Loaded real T_TACTICAL_EXPERT.do_tact_update from data/talents/cunning/tactical.lua")

		local cansee_nocache_calls = 0
		local cache_writes = 0
		local function makeReadOnlyCache(initial)
			local backing = initial or {}
			return setmetatable({}, {
				__index = backing,
				__newindex = function()
					cache_writes = cache_writes + 1
					error("CACHE MUTATION TRAP: can_see_cache MUST NOT be mutated during inspection!")
				end,
			})
		end

		local visible_foe = { __is_actor = true, x = 6, y = 5, dead = false, __sqdist = 1, attr = real_attr }
		local uncached_stealth_foe = { __is_actor = true, x = 5, y = 6, dead = false, __sqdist = 1, stealth = 35, attr = real_attr }
		local cached_stealth_foe = { __is_actor = true, x = 4, y = 4, dead = false, __sqdist = 2, stealth = 35, attr = real_attr }

		local entity_set = {
			[visible_foe] = true,
			[uncached_stealth_foe] = true,
			[cached_stealth_foe] = true,
		}
		local saved_level = _G.game.level
		_G.game.level = {
			map = saved_level and saved_level.map,
			hasEntity = function(_, e) return entity_set[e] == true end,
		}

		local ActorProto = {
			canSee = real_canSee,
			canSeeNoCache = function()
				cansee_nocache_calls = cansee_nocache_calls + 1
				return rng.percent(50) -- would trip RNG trap if ever reached!
			end,
			combatDefense = Combat.combatDefense,
			combatDefenseBase = Combat.combatDefenseBase,
			hasLightArmor = function() return false end,
			hasDualWeapon = function() return false end,
			rescaleCombatStats = Combat.rescaleCombatStats,
			combatStatScale = function() return 10 end,
			combatTalentLimit = function() return 4 end,
			reactionToward = function() return -100 end,
			attr = real_attr,
		}

		local function makeTactActor(foes, initial_cache, own_can_see)
			local a = setmetatable({
				__is_actor = true,
				name = "Rogue Duelist",
				x = 5, y = 5,
				combat_def = 10,
				can_see_cache = makeReadOnlyCache(initial_cache),
				fov = { actors_dist = foes },
				T_TACTICAL_EXPERT = "T_TACTICAL_EXPERT",
				T_DUAL_WEAPON_DEFENSE = "T_DUAL_WEAPON_DEFENSE",
				T_LIGHT_ARMOUR_TRAINING = "T_LIGHT_ARMOUR_TRAINING",
				T_CORRUPTED_SHELL = "T_CORRUPTED_SHELL",
				T_STEADY_MIND = "T_STEADY_MIND",
				T_UMBRAL_AGILITY = "T_UMBRAL_AGILITY",
				T_MOBILE_DEFENCE = "T_MOBILE_DEFENCE",
				talents = { T_TACTICAL_EXPERT = 5 },
				talents_def = { T_TACTICAL_EXPERT = captured_tact },
				knowTalent = function(self, tid)
					local id = type(tid) == "table" and tid.id or tid
					return id ~= nil and (self.talents[id] or 0) > 0
				end,
				isTalentActive = function() return false end,
				getTalentFromId = function(self, tid) return self.talents_def[tid] end,
				getDex = function() return 20 end,
				getLck = function() return 50 end,
				getCon = function() return 14 end,
				getName = function(self) return self.name end,
			}, { __index = ActorProto })
			if own_can_see then
				rawset(a, "canSee", real_canSee)
			end
			return a
		end

		-- Precondition: calling real combatDefense(true) directly without MobileMonsterInfo trips RNG / cache trap!
		local raw_actor = makeTactActor({ uncached_stealth_foe }, {}, false)
		local raw_ok = pcall(raw_actor.combatDefense, raw_actor, true)
		check(raw_ok == false, "9 precondition: raw combatDefense(true) with Tactical Expert & uncached stealth foe trips RNG/cache trap")
		rng_calls = 0
		cansee_nocache_calls = 0
		cache_writes = 0

		-- 9a. Inherited canSee (rawget == nil): visible foe counted, uncached stealth excluded, 0 RNG, 0 cache writes, rawget restored to nil
		local a_no_foes = makeTactActor({}, {}, false)
		local a_vis_and_stealth = makeTactActor({ visible_foe, uncached_stealth_foe }, {}, false)
		local a_vis_and_cached = makeTactActor(
			{ visible_foe, uncached_stealth_foe, cached_stealth_foe },
			{ [cached_stealth_foe] = { ["nil/nil"] = { true, 100 } } },
			false
		)

		local c_none = MobileMonsterInfo.extractCombatStats(a_no_foes)
		local c_one = MobileMonsterInfo.extractCombatStats(a_vis_and_stealth)
		local c_two = MobileMonsterInfo.extractCombatStats(a_vis_and_cached)

		check(rng_calls == 0 and cansee_nocache_calls == 0 and cache_writes == 0,
			("9a: 0 RNG / 0 canSeeNoCache / 0 can_see_cache writes (rng=%d, nocache=%d, cache_w=%d)"):format(
				rng_calls, cansee_nocache_calls, cache_writes))
		check(c_none.defense ~= nil and c_one.defense ~= nil and c_two.defense ~= nil,
			"9a: defense extracted cleanly across all 3 Tactical Expert scenarios")
		check(c_one.defense > c_none.defense,
			("9a: Tactical Expert deterministically counts adjacent visible foe (%d > %d)"):format(c_one.defense, c_none.defense))
		check(c_two.defense > c_one.defense,
			("9a: Tactical Expert deterministically counts cached stealthed foe too (%d > %d)"):format(c_two.defense, c_one.defense))
		check(rawget(a_vis_and_stealth, "canSee") == nil and a_vis_and_stealth.canSee == real_canSee,
			"9a: Inherited canSee restored with rawget == nil (no lingering own-key!)")

		-- 9b. Own-key canSee (rawget == real_canSee): exact function identity preserved
		local a_own = makeTactActor({ visible_foe, uncached_stealth_foe }, {}, true)
		local c_own = MobileMonsterInfo.extractCombatStats(a_own)
		check(c_own.defense == c_one.defense, "9b: Own-key actor produces identical deterministic defense")
		check(rawget(a_own, "canSee") == real_canSee, "9b: Own-key rawget(actor, 'canSee') restored to exact original function")

		-- 9c. Injected error inside combatDefense(true) AND directly in withZeroRngCanSee: unconditional restoration!
		local a_err_inh = makeTactActor({ visible_foe }, {}, false)
		a_err_inh.combatDefense = function() error("INJECTED_DEFENSE_ERROR") end
		local c_err_inh = MobileMonsterInfo.extractCombatStats(a_err_inh)
		check(c_err_inh.defense == nil and rawget(a_err_inh, "canSee") == nil and a_err_inh.canSee == real_canSee,
			"9c: Inherited canSee restored cleanly even when combatDefense throws")

		local a_err_own = makeTactActor({ visible_foe }, {}, true)
		a_err_own.combatDefense = function() error("INJECTED_DEFENSE_ERROR") end
		local c_err_own = MobileMonsterInfo.extractCombatStats(a_err_own)
		check(c_err_own.defense == nil and rawget(a_err_own, "canSee") == real_canSee,
			"9c: Own-key canSee restored cleanly even when combatDefense throws")

		local direct_res = MobileMonsterInfo.withZeroRngCanSee(a_err_own, function()
			check(rawget(a_err_own, "canSee") ~= real_canSee, "9c: Zero-RNG canSee shadow active inside withZeroRngCanSee")
			error("INJECTED_DIRECT_ERROR")
		end)
		check(direct_res == nil and rawget(a_err_own, "canSee") == real_canSee,
			"9c: withZeroRngCanSee unconditionally restores rawget(actor, 'canSee') on thrown error")

		check(rng_calls == 0 and cansee_nocache_calls == 0 and cache_writes == 0,
			"9: Zero RNG, zero canSeeNoCache, and zero can_see_cache writes across entire R1-M1 suite")
		_G.game.level = saved_level
	end
end

-- Both full inspection modes share defense, distance and indexed attack details.
do
	config.settings.locale = "en_US"
	local function weapon(name, dam)
		return {
			type = "weapon", name = "SECRET_FOCUS",
			combat = {dam = dam, atk = 4, apr = 3, dammod = {str = 1}, talented = "sword"},
			isIdentified = function() return false end,
			getUnidentifiedName = function() return name end,
		}
	end
	local a = makeRealActor{mainhand = weapon("blade", 30), offhand = weapon("knife", 20),
		psionic = weapon("focus", 35), psi_focus_combat = 1}
	a.inven[a.INVEN_MAINHAND][2] = weapon("axe", 41)
	a.inven[a.INVEN_OFFHAND][2] = weapon("sabre", 27)
	a.inven[a.INVEN_PSIONIC_FOCUS][2] = weapon("gem", 45)
	a.speed_resist, a.global_speed, a.movement_speed = 1, 0.8, 0.5
	a.combat_spellspeed, a.combat_mindspeed = 1.3, 1.4
	a.combat_critical_power, a.size_category = 85, 4
	a.damage_affinity = {FIRE = 23, COLD = 31}
	local m = MobileMonsterInfo.buildModel(a, {viewer = {x = 2, y = 5}})
	check(#m.combat.attacks == 6 and rawget(a, "use_psi_combat") == nil, "101b: all six projected attacks, no raw psi slot")
	for _, fmt in ipairs{MobileMonsterInfo.formatClassicTooltipText, MobileMonsterInfo.formatActorDetailsText} do
		local text = MobileMonsterInfo.stripColorCodes(fmt(m))
		for _, fragment in ipairs{"Distance: 3", "60% from speed", "+23%", "+31%", "Global 80%", "Movement 50%",
			"Spell 130%", "Mental 140%", "Critical Mult: 235%", "Size: big", "Main 2: axe (", "Off 2: sabre (",
			"Psi: focus (", "Psi 2: gem ("} do
			check(text:find(fragment, 1, true), "101b: full combat details include " .. fragment)
		end
		check(not text:find("SECRET_FOCUS", 1, true), "101b: no raw item names")
	end
	local translate = _G._t
	config.settings.locale = "zh_hans"
	_G._t = function(key) return key == "Psi" and "灵能值" or key end
	for _, fmt in ipairs{MobileMonsterInfo.formatClassicTooltipText, MobileMonsterInfo.formatActorDetailsText} do
		check(MobileMonsterInfo.stripColorCodes(fmt(m)):find("灵能: focus (", 1, true), "Focus header uses the short Chinese label")
	end
	_G._t, config.settings.locale = translate, "en_US"
	a.use_psi_combat = 3
	MobileMonsterInfo.extractCombatStats(a)
	check(rawget(a, "use_psi_combat") == 3, "101b: preserve nonzero raw psi slot")
	a.disarmed = 1
	a.INVEN_HANDS = 5
	a.inven[5] = {weapon("gloves", 12)}
	local bare = MobileMonsterInfo.buildModel(a)
	check(#bare.combat.attacks == 1 and bare.combat.attacks[1].mode == "barehand", "101b: disarm suppresses weapon projections")
	for _, fmt in ipairs{MobileMonsterInfo.formatClassicTooltipText, MobileMonsterInfo.formatActorDetailsText} do
		check(MobileMonsterInfo.stripColorCodes(fmt(bare)):find("Unarmed: gloves (" .. bare.combat.damage_main .. ")", 1, true),
			"101b: gloves paired with barehand damage")
	end
	local shield = {type = "armor", subtype = "shield", special_combat = {dam = 24, dammod = {str = 1}, talented = "shield"}}
	local guardian = makeRealActor{mainhand = weapon("blade", 30), offhand = shield}
	check(#MobileMonsterInfo.extractCombatStats(guardian).attacks == 1, "101b: ordinary shield omitted")
	guardian.talents[guardian.T_STONESHIELD] = 1
	guardian.talents_def[guardian.T_STONESHIELD] = {id = guardian.T_STONESHIELD}
	check(#MobileMonsterInfo.extractCombatStats(guardian).attacks == 2, "101b: Stone Warden shield attack")
	local single = makeRealActor{offhand = weapon("knife", 20)}
	local hits = MobileMonsterInfo.extractCombatStats(single).attacks
	check(#hits == 1 and hits[1].mode == "offhand", "No innate strike alongside an offhand-only weapon")
	local dual = weapon("staff", 33)
	dual.double_weapon = true
	local multi = makeRealActor{mainhand = dual, offhand = shield}
	multi.inven[1][2] = dual
	hits = MobileMonsterInfo.extractCombatStats(multi).attacks
	check(#hits == 3 and hits[3].mode == "offhand" and hits[3].index == 1, "First double weapon fills non-attacking offhand")

	local src = assert(io.open("game/engines/default/engine/interface/ActorTalents.lua")):read("*a")
	local calls, fail = 0, false
	local talent = {id="focus", bonus=function()
		calls = calls + 1
		if fail then error("focus interrupted") end
		return 0
	end}
	local env = setmetatable({_M={talents_def={focus=talent}}}, {__index=_G})
	local focus = makeRealActor{psionic=weapon("focus", 35), psi_focus_combat=1}
	focus.T_RESONANT_FOCUS = talent.id
	for _, key in ipairs{"callTalent", "setCurrentTalentMode"} do
		setfenv(assert(loadstring(assert(src:match("function _M:"..key.."%b().-\nend")))), env)()
		focus[key] = env._M[key]
	end
	focus.callTalent = function(self, id, ...)
		if id == talent.id then return env._M.callTalent(self, id, ...) end
		return 0
	end
	hits = MobileMonsterInfo.extractCombatStats(focus).attacks
	check(calls > 0 and #hits == 2 and not rawget(focus, "_temp_data") and not rawget(focus, "use_psi_combat"),
		"Real Resonant Focus dispatch leaves no temporary stacks")
	local prior = {current_talent={"outer"}, current_talent_mode={"use"}}
	focus._temp_data, focus.__talent_running, fail, calls = prior, talent, true, 0
	hits = MobileMonsterInfo.extractCombatStats(focus).attacks
	check(calls > 0 and #hits == 1 and focus._temp_data == prior and #prior.current_talent == 1
		and #prior.current_talent_mode == 1 and focus.__talent_running == talent and not rawget(focus, "use_psi_combat"),
		"Failing real callTalent preserves outer talent stacks and raw focus state")
	local name = ("Long talent "):rep(12)
	local rows = {{name = name, raw_level = 6, is_active = true}, {name = name, raw_level = 4, cd_text = "7t"}}
	local _, preview = MobileMonsterInfo.formatTacticsColumns({talents={list=rows}}, 60, makeMockFont(16))
	preview = MobileMonsterInfo.stripColorCodes(preview):gsub("%s", "")
	check(preview:find("(6)[ON]", 1, true) and preview:find("(4)[7t]", 1, true), "Narrow tactical preview retains both suffixes")
	local txt = MobileMonsterInfo.formatTalentsText({talents = {list = rows, groups = {{title = "Group", items = rows}}}},
		50, {size = function(_, s) return #s * 10 end})
	txt = MobileMonsterInfo.stripColorCodes(txt)
	check(txt:find(name, 1, true) and txt:find("Lv.6 [Active]", 1, true) and txt:find("Lv.4 [7t]", 1, true),
		"101b: long talent rows retain level, active and authorized cooldown suffixes")
	check(rng_calls == 0, "101b: combat projections consume zero RNG")
end

-- Sheet-specific projections must not change the shared tactical model.
do
	local m = MobileMonsterInfo
	local calls = 0
	local tinker = {
		isIdentified = function() return false end,
		getName = function() calls = calls + 1 return "secret" end,
		getDesc = function() calls = calls + 1 return "secret" end,
		getUnidentifiedName = function() return "unknown" end,
	}
	local host = {
		tinker = tinker, isIdentified = function(self) self.identified = true return true end,
		getName = function() return "host" end,
	}
	local actor = {
		inven = {MAINHAND={host, worn=true}, OFFHAND={host, worn=true}, QS_MAINHAND={}},
		quickSwitchWeapons = function() error("preview swapped equipment") end,
		talents={T_TEST=2}, turn_procs={cache={count=1}}, tmp={BUFF={dur=3}},
	}
	local rows = m.extractEquipment(actor, "main", true)
	check(#rows == 4 and rows[2].is_tinker and rows[2].display_name == "unknown"
		and not host.identified, "102a: tinker identity and host ID writes isolated")
	check(not m.getSafeObjectDesc(rows[2].object, actor, true):find("secret") and calls == 0,
		"102a: unknown attachment never requests an identified name or description")
	rows = m.extractEquipment(actor, "off", true)
	check(m.hasQuickSwitchWeaponSlots(actor) and #rows == 2 and not rows[1].object and not rows[2].object,
		"102a: missing offset slots never fall through to active weapons")
	local saved_rng, before = rng, rng_calls
	local t = {id="T_TEST", type={"spell/fire"}}
	actor.getTalentFullDescription = function(self, talent)
		self.talents.T_TEST = 9
		self.turn_procs.cache.count = 42
		self.tmp.BUFF.dur = 0
		self.inven.MAINHAND[1].tinker.identified = true
		talent.type[1] = "changed"
		rng.percent(50)
		error("description failed")
	end
	check(not m.sheetTalentDescription(actor, t) and actor.talents.T_TEST == 2
		and actor.turn_procs.cache.count == 1 and actor.tmp.BUFF.dur == 3
		and not tinker.identified and t.type[1] == "spell/fire" and rng == saved_rng and rng_calls == before,
		"102a: throwing talent description cannot change actor data, talent definitions or RNG")
end

-- Batch 106c: use the production translation keys, including their contexts and spacing.
do
	local old_t, old_locale = _t, config.settings.locale
	local translations = {}
	for line in io.lines("game/modules/tome/data/locales/zh_hans.lua") do
		local key, value, context = line:match('^t%("([^"]+)", "([^"]+)", "([^"]+)"%)')
		if context == "entity type" or context == "entity subtype" or (context == "_t" and key:find("#FFFFFF#:", 1, true)) then
			translations[context .. key] = value
		end
	end
	_G._t = function(key, context)
		if util.isZhHans() then return translations[(context or "_t") .. key] or key end
		return key
	end
	local info = MobileMonsterInfo
	local model = info.buildModel(makeRealActor{})
	model.combat = {accuracy=9, defense=20, phys_power=40, phys_save=60,
		spell_power=100, spell_save=80, mind_power=81, mind_save=21}
	local res = model.resists
	res.all, res.absolute, res.speed_resist = 12, 7, 6
	res.resistances, res.vulnerabilities = {{name="Fire", value=50}}, {{name="Cold", value=-50}}
	model.speeds.abnormal = {{label="Fast", short="Fast", pct=120}, {label="Slow", short="Slow", pct=85}}
	model.effects = {buffs={{label="Blessed"}}, debuffs={{label="Cursed"}}, sustains={}}
	for _, locale in ipairs{"en_US", "zh_hans"} do
		config.settings.locale = locale
		for _, pair in ipairs{
			{"giant", "troll", "巨人 / 巨魔"}, {"humanoid", "human", "人形生物 / 人类"},
			{"undead", "skeleton", "亡灵 / 骷髅"}, {"horror", "corrupted", "恐魔 / 堕落者"},
			{"dragon", "sand", "龙 / 沙"}, {"construct", "golem", "机关 / 傀儡"},
			{"custom#", "#RED#odd#LAST#", "Custom / Odd", "Custom / Odd"},
			{"", "troll", "巨魔", "Troll"}, {"giant", nil, "巨人", "Giant"},
		} do
			model.actor.type, model.actor.subtype = pair[1], pair[2]
			local expected = util.isZhHans() and pair[3] or pair[4] or
				(pair[1]:gsub("^%l", string.upper) .. " / " .. pair[2]:gsub("^%l", string.upper))
			for _, format in ipairs{info.formatClassicTooltipText, info.formatActorDetailsText} do
				local body = format(model)
				check(body:find("\n" .. expected .. "\n", 1, true), locale .. " entity " .. expected)
			end
		end
		local classic = info.formatClassicTooltipText(model)
		for _, tag in ipairs{"#B4B4B4# 9", "#B4B4B4#20", "#FFFFFF#40", "#00FF80#60",
			"#8d55ff#100", "#0080FF#80", "#8d55ff#81", "#FFFFFF#21"} do
			check(classic:find(tag .. "#LAST#", 1, true), locale .. " stat " .. tag)
		end
		local function width(_, text)
			local _, wide = text:gsub("[\224-\239][\128-\191][\128-\191]", "")
			local _, narrow = text:gsub("[i. ]", "")
			return (#text - wide * 3) * 8 + wide * 16 - narrow * 4
		end
		local labels = util.isZhHans() and {"闪避值　", "物理豁免", "法术豁免", "精神豁免"}
			or {"Defense", "P. save", "S. save", "M. save"}
		-- A blue left score shares its color tag with the right label.
		model.combat.mind_power = 61
		for _, font in ipairs{false, {size=width}} do
			local text = info.formatClassicTooltipText(model, nil, font)
			check(text:find("#0080FF#61#LAST#", 1, true), locale .. " blue left score")
			local target
			for _, label in ipairs(labels) do
				local prefix = assert(text:match("(#FFD700#[^\n]-)#0080FF#" .. label:gsub("%.", "%%.") .. "#FFFFFF#"))
				local plain = info.stripColorCodes(prefix)
				local w = font and width(nil, plain) or #plain
				target = target or w
				check(target == w, locale .. " aligned " .. label)
			end
		end
		model.combat.mind_power = 81
	end
	config.settings.locale = "en_US"
	local immune = makeRealActor{stun_immune=1}
	immune.silence_immune = 0.5
	model.immunities = info.extractImmunities(immune)
	local _, controls = info.formatTacticsColumns(model)
	check(controls:find("#LIGHT_GREEN#Stun 100%#LAST#", 1, true), "full control immunity")
	check(controls:find("#AQUAMARINE#Silence 50%#LAST#", 1, true), "partial control immunity")
	for _, all in ipairs{12, -12} do
		res.all = all
		local left, right = info.formatTacticsColumns(model)
		for _, body in ipairs{left .. right, info.formatActorDetailsText(model), info.formatClassicTooltipText(model)} do
			for _, tag in ipairs{all > 0 and "#LIGHT_BLUE#All +12%" or "#LIGHT_RED#All -12%",
				"#LIGHT_BLUE#Abs 7%", "#LIGHT_GREEN#Fire 50%", "#LIGHT_RED#Cold -50%",
				"#LIGHT_GREEN#6% from speed", "#LIGHT_GREEN#Fast 120%", "#LIGHT_RED#Slow 85%",
				"#LIGHT_GREEN#Blessed", "#LIGHT_RED#Cursed"} do
				check(body:gsub("• ", ""):find(tag .. "#LAST#", 1, true), "actor color " .. tag)
			end
		end
	end
	_G._t, config.settings.locale = old_t, old_locale
end

print(("mobile_monster_info_93_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then real_os_exit(1) end
