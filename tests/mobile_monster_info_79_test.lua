-- Pure LuaJIT unit tests for Batch 79:
--   1. MobileMonsterInfo: zero-RNG immunities (real Actor.StatusTypes + rng.percent trap = 0 calls),
--      separate shield/protection types (never summed), dur+1 / decrease effect rules,
--      resists/vulnerabilities/affinities/flat armor/retaliation/abnormal speed filtering,
--      hide_level_tooltip, threat-ordered talents with zero enemy CD leak,
--      unidentified gear anti-spoiler (never force_id=true), pixel-measured UTF-8 truncation.
--   2. MobileInspectCard: visible monster 2-column tactical card + 3 inline tabs (Tactics/Talents/Details),
--      interactive vs read_only targeting mode, ordinary monster auto-shrink,
--      non-actor compact single-column card (no tabs/HP bar), fail-closed visibility-loss wipe,
--      multi-resolution geometry across 640x360, 800x400, 960x440, 320x240.
-- Run with: /usr/bin/luajit tests/mobile_monster_info_79_test.lua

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
		print("[FAIL] " .. tostring(msg))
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

-- =========================================================================
-- Harness & RNG Traps
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP TRIGGERED: rng.percent() MUST NOT be called during monster info extraction!")
	end,
	range = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP TRIGGERED: rng.range() MUST NOT be called!")
	end,
}

_G._t = function(s) return s end
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }
_G.config = { settings = { locale = "en_US", mobile_ui = true, screen_zoom = 1, tome = {} } }
package.loaded["config"] = _G.config
package.loaded["engine.FontPackage"] = {
	getFont = function(_, name) return "/data/font/DroidSans.ttf", 16 end,
	get = function() return { list = {} } end,
}

local mock_safe = { x = 0, y = 0, w = 800, h = 400 }
local mock_scale = 1.0
local draw_quads = {}

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s)
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + 14; i = i + 4
		elseif b >= 0xE0 then px = px + 14; i = i + 3
		elseif b >= 0xC0 then px = px + 10; i = i + 2
		else px = px + 8; i = i + 1
		end
	end
	return px
end

local font_mt = {}
font_mt.__index = font_mt
function font_mt:size(s) return utf8PxWidth(s), self._h end
function font_mt:lineSkip() return self._h end
function font_mt:setStyle() end
function font_mt:draw(text, max_w)
	local str = tostring(text or "")
	local lines = {}
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		lines[#lines + 1] = { _tex = makeMockTex(math.min(max_w or 200, utf8PxWidth(line)), self._h), w = utf8PxWidth(line), h = self._h }
	end
	if #lines == 0 then lines[1] = { _tex = makeMockTex(8, self._h), w = 8, h = self._h } end
	return lines, #lines, max_w or 200
end

local function makeMockFont(fh)
	return setmetatable({ _h = fh or 16 }, font_mt)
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
		newFont = function(_, size) return makeMockFont(size or 16) end,
		size = function() return mock_safe.w, mock_safe.h, false, false, mock_safe.w, mock_safe.h end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		loadImage = function() return nil end,
		newSurface = function(w, h)
			return setmetatable({ w = w, h = h }, surface_mt)
		end,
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
function string:toTString()
	local plain = tostring(self or ""):gsub("#[^#]*#", "")
	return tstring{ plain }
end
function string:tformat(...)
	return self:format(...)
end
font_mt.size = function(self, s) return utf8PxWidth(s), self._h end
util.isMobileUI = function() return config.settings.mobile_ui == true end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.max(1, math.floor(v * mock_scale + 0.5)) end

local mock_img = {
	getSize = function() return 8, 8 end,
	glTexture = function() return makeMockTex(8, 8), 8, 8 end,
}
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
Base.getUITexture = function(_, path)
	return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 }
end
Base.drawFontLine = function(_, font, text)
	local w, h = font:size(text)
	return { t = makeMockTex(w, h), w = w, h = h, tw = w, th = h }
end
Base.makeFrame = function(_, name, w, h)
	local seg = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 }
	return {
		w = w or 32, h = h or 32,
		ox1 = -4, ox2 = 4, oy1 = -4, oy2 = 4,
		b1 = seg, b2 = seg, b3 = seg, b4 = seg, b5 = seg, b6 = seg, b7 = seg, b8 = seg, b9 = seg,
	}
end
Base.sound = function() end

-- Mock DamageType with realistic entries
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

-- Load real Actor.StatusTypes directly from Actor.lua so tests verify real engine definitions!
local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
local st_chunk = assert(actor_src:match("(_M%.StatusTypes = {.-for what, method in pairs%(_M%.StatusTypes%) do.-end)"))
local real_actor_env = setmetatable({ _M = {}, game = {}, pairs = pairs, type = type }, { __index = _G })
setfenv(assert(loadstring(st_chunk, "Actor_StatusTypes")), real_actor_env)()
_G.mod = { class = { Actor = real_actor_env._M } }

local Map = { ACTOR = 3, OBJECT = 2, TRAP = 1, TERRAIN = 0 }
package.loaded["engine.Map"] = Map

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local MobileMonsterInfo = require "mod.class.uiset.MobileMonsterInfo"
local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

-- =========================================================================
-- 1. Zero-RNG Immunities (real Actor.StatusTypes + rng.percent trap = 0 calls)
-- =========================================================================
do
	local canbe_calls = 0
	local cansee_nocache_calls = 0
	local boss = {
		StatusTypes = mod.class.Actor.StatusTypes,
		StatusTypesIsEffect = mod.class.Actor.StatusTypesIsEffect,
		StatusTypesIsBad = mod.class.Actor.StatusTypesIsBad,
		stun_immune = 0.85,
		silence_immune = 1.0,
		confusion_immune = 0.5,
		blind_immune = 0, -- 0% must be omitted!
		cut_immune = 0.6,
		poison_immune = 0.4,
		levitation = 1, -- triggers real Actor.StatusTypes.pin function -> 100%!
		never_move = 1, -- triggers real Actor.StatusTypes.knockback function -> 100%!
		encased_in_ice = 1, -- triggers real Actor.StatusTypes.teleport function -> 100%!
		dispel_immune = 0.3,
		dispel_sustains_immune = 0.2, -- real dispel_sustains function -> 50%!
		all_bad_immune = 0.1, -- adds +10% to non-bad statuses (stun 85+10=95, confusion 50+10=60, blind 0+10=10)
		attr = function(self, k)
			local v = self[k]
			if v ~= nil and v ~= false and v ~= 0 then return v end
			return nil
		end,
		canBe = function()
			canbe_calls = canbe_calls + 1
			error("canBe() MUST NOT be called!")
		end,
		canSeeNoCache = function()
			cansee_nocache_calls = cansee_nocache_calls + 1
			error("canSeeNoCache() MUST NOT be called!")
		end,
	}

	rng_calls = 0
	check(MobileMonsterInfo.getStatusImmunity(boss, "stun") == 95, "stun 0.85 + all_bad 0.10 = 95%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "pin") == 100, "levitation triggers real pin function -> 100%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "knockback") == 100, "never_move triggers real knockback function -> 100%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "teleport") == 100, "encased_in_ice triggers real teleport function -> 100%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "dispel_sustains") == 60, "dispel_sustains 30%+20%+all_bad 10% = 60%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "silence") == 100, "silence 100%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "confusion") == 60, "confusion 50%+10% = 60%")
	check(MobileMonsterInfo.getStatusImmunity(boss, "cut") == 70, "cut 60%+10% = 70%")
	-- R1-M4: non-vanilla bleed_immune must NOT alter cut immunity (100% vanilla Actor:canBe parity)
	local cut_only = {
		StatusTypes = mod.class.Actor.StatusTypes,
		StatusTypesIsEffect = mod.class.Actor.StatusTypesIsEffect,
		StatusTypesIsBad = mod.class.Actor.StatusTypesIsBad,
		cut_immune = 0,
		bleed_immune = 1.0,
		attr = function(self, k) local v = self[k]; return (v ~= 0 and v ~= false) and v or nil end,
	}
	check(MobileMonsterInfo.getStatusImmunity(cut_only, "cut") == 0,
		"R1-M4: cut immunity ignores non-vanilla bleed_immune (matches Actor:canBe)")
	check(rng_calls == 0 and canbe_calls == 0 and cansee_nocache_calls == 0,
		"ZERO rng/canBe/canSeeNoCache calls during immunity calculation")

	-- Actor with all_bad_immune=0 and negative_status_effect_immune=0 omits 0% immunities
	local plain = {
		StatusTypes = mod.class.Actor.StatusTypes,
		StatusTypesIsEffect = mod.class.Actor.StatusTypesIsEffect,
		StatusTypesIsBad = mod.class.Actor.StatusTypesIsBad,
		stun_immune = 0.5,
		poison_immune = 0,
		sleep_immune = 0,
		attr = function(self, k) local v = self[k]; return (v ~= 0 and v ~= false) and v or nil end,
	}
	local imm = MobileMonsterInfo.extractImmunities(plain)
	check(#imm.all == 1 and imm.all[1].id == "stun" and imm.all[1].pct == 50,
		"0% immunities strictly omitted (got count=" .. tostring(#imm.all) .. ")")

	-- negative_status_effect_immune makes StatusTypesIsEffect statuses 100%
	plain.negative_status_effect_immune = 1
	check(MobileMonsterInfo.getStatusImmunity(plain, "blind") == 100,
		"negative_status_effect_immune grants 100% on effect statuses")
	check(rng_calls == 0, "still 0 RNG calls")
end

-- =========================================================================
-- 2. Separate Shield & Protection Extraction (NEVER summed!)
-- =========================================================================
do
	local shielded = {
		damage_shield = 1,
		damage_shield_absorb = 340,
		damage_shield_absorb_max = 500,
		damage_shield_reflect = 25,
		time_shield = 1,
		time_shield_absorb = 220,
		displacement_shield = 180,
		displacement_shield_chance = 50,
		invulnerable = 1,
		die_at = -120,
		EFF_DAMAGE_SHIELD = "EFF_DAMAGE_SHIELD",
		EFF_PSIONIC_SHIELD = "EFF_PSIONIC_SHIELD",
		EFF_TIME_SHIELD = "EFF_TIME_SHIELD",
		EFF_DISPLACEMENT_SHIELD = "EFF_DISPLACEMENT_SHIELD",
		EFF_WARD = "EFF_WARD",
		EFF_PRISMATIC_SHIELD = "EFF_PRISMATIC_SHIELD",
		EFF_FROZEN = "EFF_FROZEN",
		EFF_UNSTOPPABLE = "EFF_UNSTOPPABLE",
		T_BONE_SHIELD = "T_BONE_SHIELD",
		sustain_talents = { T_BONE_SHIELD = { nb = 3 } },
		tmp = {
			EFF_DAMAGE_SHIELD = { dur = 4, power = 500 },
			EFF_PSIONIC_SHIELD = { dur = 3, power = 45, kind = "kinetic" },
			EFF_TIME_SHIELD = { dur = 2 },
			EFF_DISPLACEMENT_SHIELD = { dur = 5, chance = 50 },
			EFF_WARD = { dur = 4, d_type = "FIRE", particles = { 1, 2 } },
			EFF_PRISMATIC_SHIELD = { dur = 3, wards = { COLD = 2, LIGHTNING = 1 } },
			EFF_FROZEN = { dur = 2, hp = 150 },
			EFF_UNSTOPPABLE = { dur = 1 },
		},
		wards = { ACID = 1 },
		attr = function(self, k) local v = self[k]; return (v ~= 0 and v ~= false) and v or nil end,
		hasEffect = function(self, id) return self.tmp[id] end,
	}
	local p = MobileMonsterInfo.extractProtections(shielded)
	check(p.invulnerable == true, "invulnerable extracted")
	check(p.unstoppable and p.unstoppable.dur == 2, "unstoppable dur+1 = 2")
	check(p.damage_shield and p.damage_shield.cur == 340 and p.damage_shield.dur == 5 and p.damage_shield.reflect == 25,
		"damage_shield kept separate at 340 (NOT summed with time/displacement/psionic!)")
	check(p.psionic_shield and p.psionic_shield.power == 45 and p.psionic_shield.kind == "kinetic",
		"psionic_shield extracted separately")
	check(p.time_shield and p.time_shield.cur == 220 and p.time_shield.dur == 3,
		"time_shield extracted separately at 220")
	check(p.displacement_shield and p.displacement_shield.cur == 180 and p.displacement_shield.chance == 50,
		"displacement_shield extracted separately at 180")
	check(p.bone_shield and p.bone_shield.nb == 3, "bone_shield stacks = 3")
	check(#p.wards == 4, "wards merged cleanly across EFF_WARD + EFF_PRISMATIC_SHIELD + actor.wards (4 elements)")
	check(p.iceblock and p.iceblock.hp == 150 and p.iceblock.dur == 3, "frozen iceblock hp=150, dur+1=3")
	check(p.die_at == -120, "negative die_at=-120 extracted")
	-- Ensure none of the items contain summed 340+220=560 or 340+220+180=740
	for _, it in ipairs(p.items) do
		check(it.value ~= 560 and it.value ~= 740, "no summed incompatible shield values in items")
	end
end

-- =========================================================================
-- 3. Effects (dur+1, decrease=0, hide omitted), Resists, Speeds, hide_level_tooltip
-- =========================================================================
do
	local actor = {
		name = "Archmage Boss",
		level = 42,
		hide_level_tooltip = true,
		rank = 4,
		life = 842, max_life = 1200, life_regen = 5, healing_factor = 1,
		global_speed = 1.35,
		movement_speed = 1.0, -- normal 100% -> omitted from abnormal!
		combat_physspeed = 1.0,
		combat_spellspeed = 1.25,
		combat_mindspeed = 0.80,
		resists = { all = 15, FIRE = 65, COLD = -35, LIGHTNING = 0, DARKNESS = 40 },
		resists_cap = { all = 70 },
		damage_affinity = { FIRE = 20, COLD = 0 },
		flat_damage_armor = { PHYSICAL = 18, ACID = 0 },
		on_melee_hit = { FIRE = 32, COLD = 0 },
		combatGetResist = function(self, dt)
			if dt == "all" then return self.resists.all end
			local raw = (self.resists[dt] or 0) + (self.resists.all or 0)
			return math.min(raw, self.resists_cap.all or 70)
		end,
		TextRank = function() return "boss", "#ORANGE#" end,
		sustain_talents = { T_ARCANE_POWER = true, T_HIDDEN_SUS = true },
		talents = { T_ARCANE_POWER = 5, T_HIDDEN_SUS = 1 },
		talents_def = {
			T_ARCANE_POWER = { id = "T_ARCANE_POWER", name = "Arcane Power", mode = "sustained" },
			T_HIDDEN_SUS = { id = "T_HIDDEN_SUS", name = "Secret Internal", mode = "sustained", hide = "always" },
		},
		tmp = {
			EFF_HEROISM = { dur = 4 },
			EFF_PERM_AURA = { dur = 10 },
			EFF_STUNNED = { dur = 2 },
			EFF_HIDDEN_INT = { dur = 9 },
		},
		tempeffect_def = {
			EFF_HEROISM = { desc = "Heroism", status = "beneficial", type = "mental", decrease = 1 },
			EFF_PERM_AURA = { desc = "Eternal Aura", status = "beneficial", type = "other", decrease = 0 },
			EFF_STUNNED = { desc = "Stunned", status = "detrimental", type = "physical", decrease = 1 },
			EFF_HIDDEN_INT = { desc = "Internal Flag", status = "beneficial", hide = true, decrease = 1 },
		},
		attr = function(self, k) local v = self[k]; return (v ~= 0 and v ~= false) and v or nil end,
	}

	local model = MobileMonsterInfo.buildModel(actor, { viewer = { x = 1, y = 1 }, tx = 4, ty = 5 })
	check(model.level_hidden == true and model.level_text == "??", "hide_level_tooltip produces '??'")
	check(model.dist == 4, "distance calculated accurately")

	-- Effects: dur+1, decrease=0 omits duration, hide omitted
	local buff_by_id, debuff_by_id = {}, {}
	for _, b in ipairs(model.effects.buffs) do buff_by_id[b.id] = b end
	for _, d in ipairs(model.effects.debuffs) do debuff_by_id[d.id] = d end
	check(buff_by_id.EFF_HEROISM and buff_by_id.EFF_HEROISM.dur == 5, "beneficial effect follows dur+1 (4->5)")
	check(buff_by_id.EFF_PERM_AURA and buff_by_id.EFF_PERM_AURA.dur == nil, "decrease==0 omits duration")
	check(buff_by_id.EFF_HIDDEN_INT == nil, "hidden temp effect omitted")
	check(buff_by_id.T_ARCANE_POWER ~= nil and buff_by_id.T_HIDDEN_SUS == nil, "visible sustain included, hidden sustain omitted")
	check(debuff_by_id.EFF_STUNNED and debuff_by_id.EFF_STUNNED.dur == 3, "detrimental effect split to debuffs with dur+1 (2->3)")

	-- Resists: 0% omitted, vulnerabilities < 0 sorted most negative first, resists > 0 sorted highest first
	check(model.resists.all == 15, "all resist = 15%")
	check(#model.resists.vulnerabilities == 1 and model.resists.vulnerabilities[1].type == "COLD" and model.resists.vulnerabilities[1].value == -20,
		"vulnerability COLD (-35+15=-20%) partitioned cleanly")
	check(#model.resists.resistances == 2 and model.resists.resistances[1].type == "FIRE" and model.resists.resistances[1].value == 70
		and model.resists.resistances[2].type == "DARKNESS" and model.resists.resistances[2].value == 55,
		"resistances sorted highest first with cap (FIRE 70% > DARKNESS 55%) and 0% LIGHTNING omitted")
	check(#model.resists.affinities == 1 and model.resists.affinities[1].type == "FIRE" and model.resists.affinities[1].value == 20,
		"non-zero damage_affinity extracted, 0% omitted")
	check(#model.resists.flat_armor == 1 and model.resists.flat_armor[1].value == 18, "non-zero flat_damage_armor extracted")
	check(model.resists.retaliation_total == 32, "melee retaliation total = 32")

	-- Speeds: normal 100% omitted from abnormal
	check(#model.speeds.all == 5, "all_speeds contains all 5 speeds")
	check(#model.speeds.abnormal == 3, "abnormal speeds omits 100% movement & phys speed (3 abnormal)")
	check(model.hp_banner:find("135%", 1, true) ~= nil, "hp_banner flags abnormal global speed 135%")
end

-- =========================================================================
-- 4. Talents Threat Order & Strict Anti-Spoiler (NO enemy CD leak!) + Unidentified Gear
-- =========================================================================
do
	local player = { x = 1, y = 1, player = true }
	local enemy = {
		name = "Enemy Necro",
		player = false,
		talents = {
			T_ATTACK = 1,
			T_MANA_POOL = 1,
			T_HIDDEN_ALWAYS = 3,
			T_HIDDEN_BOOL = 2,
			T_PASSIVE_ARMOUR = 5,
			T_ACTIVATED_BOLT = 4,
			T_INSTANT_STEP = 3,
			T_INSCRIPTION_SHIELD = 1,
			T_SUSTAIN_ACTIVE = 5,
			T_PRODIGY_LICH = 1,
		},
		talents_cd = {
			T_ACTIVATED_BOLT = 7,
			T_INSTANT_STEP = 12,
			T_INSCRIPTION_SHIELD = 15,
		},
		sustain_talents = { T_SUSTAIN_ACTIVE = true },
		talents_def = {
			T_ATTACK = { id = "T_ATTACK", name = "Attack", mode = "activated", type = { "base/class", 1 } },
			T_MANA_POOL = { id = "T_MANA_POOL", name = "Mana Pool", mode = "passive", type = { "base/class", 1 } },
			T_HIDDEN_ALWAYS = { id = "T_HIDDEN_ALWAYS", name = "Hidden Always", mode = "activated", hide = "always", type = { "spell/dark", 1 } },
			T_HIDDEN_BOOL = { id = "T_HIDDEN_BOOL", name = "Hidden True", mode = "passive", hide = true, type = { "spell/dark", 1 } },
			T_PASSIVE_ARMOUR = { id = "T_PASSIVE_ARMOUR", name = "Armour Training", mode = "passive", type = { "technique/combat-training", 1 } },
			T_ACTIVATED_BOLT = { id = "T_ACTIVATED_BOLT", name = "Dark Bolt", mode = "activated", type = { "spell/dark", 1 } },
			T_INSTANT_STEP = { id = "T_INSTANT_STEP", name = "Shadow Step", mode = "activated", no_energy = true, type = { "cunning/stealth", 1 } },
			T_INSCRIPTION_SHIELD = { id = "T_INSCRIPTION_SHIELD", name = "Rune: Shielding", mode = "activated", type = { "inscriptions/runes", 1 } },
			T_SUSTAIN_ACTIVE = { id = "T_SUSTAIN_ACTIVE", name = "Necrotic Aura", mode = "sustained", type = { "spell/necrosis", 1 } },
			T_PRODIGY_LICH = { id = "T_PRODIGY_LICH", name = "Lichform", mode = "passive", uber = true, type = { "uber/magic", 1 } },
		},
		isTalentActive = function(self, tid) return self.sustain_talents[tid] == true end,
		isTalentCoolingDown = function(self, t) return self.talents_cd[t.id] end,
		knowTalent = function(self, tid) return (self.talents[tid] or 0) > 0 end,
		getTalentLevelRaw = function(self, t) local id = type(t) == "table" and t.id or t; return self.talents[id] or 0 end,
	}

	local et = MobileMonsterInfo.extractTalents(enemy, player)
	check(et.can_see_cd == false, "enemy can_see_cd == false")
	check(#et.list == 6, "filters out T_ATTACK, _POOL, hide=='always', hide==true (6 visible talents)")
	check(et.list[1].id == "T_PRODIGY_LICH" and et.list[1].tier == 1, "Tier 1: Prodigies first")
	check(et.list[2].id == "T_SUSTAIN_ACTIVE" and et.list[2].tier == 2, "Tier 2: Active Sustains second")
	check(et.list[3].tier == 3 and et.list[4].tier == 3, "Tier 3: Instants & Inscriptions third")
	check(et.list[5].id == "T_ACTIVATED_BOLT" and et.list[5].tier == 4, "Tier 4: Activated fourth")
	check(et.list[6].id == "T_PASSIVE_ARMOUR" and et.list[6].tier == 5, "Tier 5: Passive fifth")
	for _, item in ipairs(et.list) do
		check(item.cd == nil and item.cd_text == nil, "ZERO enemy CD leak for " .. item.id)
	end
	local formatted_enemy = MobileMonsterInfo.formatTalentsText({ talents = et })
	check(formatted_enemy:find("CD", 1, true) == nil and formatted_enemy:find("12", 1, true) == nil and formatted_enemy:find("15", 1, true) == nil,
		"formatted enemy talents text contains zero CD numbers")

	-- Player CAN see own cooldowns
	enemy.player = true
	local pt = MobileMonsterInfo.extractTalents(enemy, enemy)
	check(pt.can_see_cd == true, "player can_see_cd == true")
	local found_cd = false
	for _, item in ipairs(pt.list) do
		if item.id == "T_ACTIVATED_BOLT" and item.cd == 7 and item.cd_text == "CD 7t" then
			found_cd = true
		end
	end
	check(found_cd, "player sees own talent cooldown 'CD 7t'")

	-- Unidentified gear anti-spoiler (NEVER force_id = true!)
	local force_id_seen = false
	local unid_sword = {
		identified = false,
		isIdentified = function(self) return self.identified end,
		getUnidentifiedName = function() return "unidentified iron greatsword" end,
		getShortName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return t and t.force_id and "SPOILER Artifact Blade" or "unidentified iron greatsword"
		end,
		getName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return t and t.force_id and "SPOILER Artifact Blade" or "unidentified iron greatsword"
		end,
		getDesc = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return "An unidentified weapon."
		end,
	}
	local id_ring = {
		identified = true,
		isIdentified = function(self) return true end,
		getShortName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return "#GOLD#Ring of Power#LAST#"
		end,
		getDesc = function() return "+10 All Stats" end,
	}
	local equip_actor = {
		inven_def = {
			[1] = { name = "In main hand", short_name = "MAINHAND", is_worn = true, is_shown_equip = true },
			[2] = { name = "On fingers", short_name = "FINGER", is_worn = true, is_shown_equip = true },
			[3] = { name = "In backpack", short_name = "INVEN", is_worn = false },
		},
		inven = {
			[1] = { unid_sword, worn = true },
			[2] = { id_ring, worn = true },
			[3] = { { name = "Hidden Loot" }, worn = false },
		},
	}
	local eq = MobileMonsterInfo.extractEquipment(equip_actor, "main")
	check(force_id_seen == false, "extractEquipment NEVER passes force_id=true")
	check(#eq == 2, "only worn slots enumerated (backpack omitted)")
	check(eq[1].identified == false and eq[1].display_name == "unidentified iron greatsword"
		and eq[1].display_name:find("SPOILER", 1, true) == nil,
		"unidentified gear uses safe unidentified name without spoilers")
	check(eq[2].identified == true and eq[2].display_name:find("Ring of Power", 1, true) ~= nil,
		"identified gear uses short name")
	local unid_desc_called = false
	unid_sword.getDesc = function(self, t)
		unid_desc_called = true
		if t and t.force_id then force_id_seen = true end
		return "SPOILER secret powers"
	end
	local unid_desc = MobileMonsterInfo.getSafeObjectDesc(unid_sword, equip_actor)
	check(force_id_seen == false and unid_desc_called == false
		and unid_desc:find("unidentified iron greatsword", 1, true) ~= nil
		and unid_desc:find("SPOILER", 1, true) == nil,
		"R1-M1: getSafeObjectDesc never calls getDesc() on unidentified item")

	-- R1-M1 adversarial fail-closed identification tests (missing/throwing isIdentified)
	local missing_id_obj = { name = "SPOILER Raw Name", getDesc = function() error("must not call getDesc") end }
	check(MobileMonsterInfo.isObjectIdentified(missing_id_obj) == false, "R1-M1: missing isIdentified fails closed")
	check(MobileMonsterInfo.getSafeObjectName(missing_id_obj):find("SPOILER", 1, true) == nil,
		"R1-M1: missing isIdentified never leaks raw o.name")
	check(MobileMonsterInfo.getSafeObjectDesc(missing_id_obj):find("SPOILER", 1, true) == nil,
		"R1-M1: missing isIdentified getSafeObjectDesc never calls getDesc or leaks")

	local throwing_id_obj = {
		name = "SPOILER Throw Name",
		isIdentified = function() error("corrupt isIdentified") end,
		getName = function() return "SPOILER Leaked getName" end,
		getDesc = function() error("must not call getDesc") end,
	}
	check(MobileMonsterInfo.isObjectIdentified(throwing_id_obj) == false, "R1-M1: throwing isIdentified fails closed")
	check(MobileMonsterInfo.getSafeObjectName(throwing_id_obj):find("SPOILER", 1, true) == nil,
		"R1-M1: throwing isIdentified never calls getName or leaks raw name")
	check(MobileMonsterInfo.getSafeObjectDesc(throwing_id_obj):find("SPOILER", 1, true) == nil,
		"R1-M1: throwing isIdentified getSafeObjectDesc never calls getDesc")
end

-- =========================================================================
-- 5. Pixel-Measured UTF-8 Truncation
-- =========================================================================
do
	local font = makeMockFont(16)
	local cn = "#GOLD#远古森林里的超级无敌大蓝色果冻史莱姆王#LAST#"
	local t_cn = MobileMonsterInfo.truncateToPx(cn, 110, font)
	check(is_valid_utf8(t_cn), "truncated Chinese string is valid UTF-8")
	check(utf8PxWidth(t_cn) <= 110, "truncated Chinese string fits within max_px (got " .. tostring(utf8PxWidth(t_cn)) .. ")")
	check(t_cn:find("%.%.%.") ~= nil and t_cn:sub(-6) == "#LAST#", "truncated colored string ends with ...#LAST#")

	local mix = "Elite精英Boss蓝色果冻12345"
	local t_mix = MobileMonsterInfo.truncateToPx(mix, 96, font)
	check(is_valid_utf8(t_mix) and utf8PxWidth(t_mix) <= 96, "mixed UTF-8 string truncated cleanly <= 96px")

	local short = "Orc"
	check(MobileMonsterInfo.truncateToPx(short, 100, font) == "Orc", "short string unchanged")
end

-- =========================================================================
-- 6. MobileInspectCard: Monster 2-Column Card, 3 Tabs, Read-Only, Non-Actor, Visibility Wipe, Multi-Res
-- =========================================================================
do
	local seen_tile = true
	local can_see_boss = true
	local tile_actor = nil

	local boss = {
		x = 5, y = 5, dead = false, name = "Dreadmaster", level = 28, rank = 4,
		life = 842, max_life = 1200, life_regen = 4, healing_factor = 1,
		damage_shield = 1, damage_shield_absorb = 340,
		global_speed = 1.35, movement_speed = 1.0, combat_physspeed = 1.0, combat_spellspeed = 1.0, combat_mindspeed = 1.0,
		stun_immune = 1.0, silence_immune = 0.5,
		resists = { FIRE = 60, COLD = -30 },
		resists_cap = { all = 70 },
		on_melee_hit = { DARKNESS = 25 },
		T_BONE_SHIELD = "T_BONE_SHIELD",
		EFF_DAMAGE_SHIELD = "EFF_DAMAGE_SHIELD",
		sustain_talents = { T_BONE_SHIELD = { nb = 3 } },
		talents = { T_BONE_SHIELD = 4, T_SOUL_ROT = 5 },
		talents_cd = { T_SOUL_ROT = 4 },
		talents_def = {
			T_BONE_SHIELD = { id = "T_BONE_SHIELD", name = "Bone Shield", mode = "sustained", type = { "corruption/bone", 1 } },
			T_SOUL_ROT = { id = "T_SOUL_ROT", name = "Soul Rot", mode = "activated", type = { "corruption/blight", 1 } },
		},
		tmp = { EFF_DAMAGE_SHIELD = { dur = 3, power = 400 }, EFF_BURNING = { dur = 2 } },
		tempeffect_def = {
			EFF_DAMAGE_SHIELD = { desc = "Damage Shield", status = "beneficial", decrease = 1 },
			EFF_BURNING = { desc = "Burning", status = "detrimental", type = "magical", decrease = 1 },
		},
		TextRank = function() return "boss", "#ORANGE#" end,
		getName = function(s) return s.name end,
		attr = function(self, k) local v = self[k]; return (v ~= 0 and v ~= false) and v or nil end,
		hasEffect = function(self, id) return self.tmp[id] end,
		knowTalent = function(self, id) return (self.talents[id] or 0) > 0 end,
		isTalentActive = function(self, id) return self.sustain_talents[id] ~= nil end,
		getTalentLevelRaw = function(self, t) return self.talents[type(t) == "table" and t.id or t] or 0 end,
		combatArmor = function() return 24 end,
		combatArmorHardiness = function() return 45 end,
		combatDefense = function() return 38 end,
		combatPhysicalResist = function() return 40 end,
		combatSpellResist = function() return 55 end,
		combatMentalResist = function() return 35 end,
	}

	local rat = {
		x = 6, y = 5, dead = false, name = "White Rat", level = 1, rank = 2,
		life = 20, max_life = 20, life_regen = 0, healing_factor = 1,
		global_speed = 1.0, movement_speed = 1.0,
		TextRank = function() return "normal", "#ANTIQUE_WHITE#" end,
		getName = function(s) return s.name end,
		attr = function() return nil end,
	}

	tile_actor = boss
	local map = setmetatable({
		w = 20, h = 20,
		seens = function(x, y) return seen_tile end,
		remembers = function(x, y) return true end,
		checkEntity = function(_, x, y, layer)
			if layer == Map.TERRAIN then return "Stone floor" end
			return nil
		end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR then
				if x == 5 and y == 5 then return tile_actor end
				if x == 6 and y == 5 then return rat end
			elseif layer == Map.TERRAIN then
				return { name = "stone floor" }
			end
			return nil
		end,
	})

	local player = {
		x = 3, y = 5, player = true,
		canSee = function(_, a) return (a == boss and can_see_boss) or a == rat end,
		reactionToward = function() return -100 end,
	}
	_G.game = {
		w = 800, h = 400, dialogs = {},
		player = player,
		level = { map = map },
		key = KeyBind.new(),
		mouse = Mouse.new(),
		tooltip = {
			getTooltipAtMap = function(_, x, y)
				if x == 5 and y == 5 and tile_actor == boss then return "Dreadmaster\nFull vanilla lore tooltip" end
				if x == 6 and y == 5 then return "White Rat\nA tiny rat." end
				return "Stone floor\nPlain dungeon stone."
			end,
		},
		registerDialog = function() end,
		unregisterDialog = function() end,
	}

	-- 6a. Interactive boss card: 2-column Tactics, 3 tabs, HP+Shield bar, Full Sheet button
	config.settings.locale = "zh_hans"
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	local card = MobileInspectCard.new(120, 200, 5, 5)
	check(card._is_actor_card == true, "boss tile opens actor tactical card")
	check(card.active_tab == "tactics", "default active tab is 'tactics'")
	check(card.tactics_left ~= nil and card.tactics_right ~= nil, "Tactics tab has 2 columns")
	check(not card.ui_by_ui[card.tactics_left].hidden and not card.ui_by_ui[card.tactics_right].hidden,
		"Tactics 2 columns visible by default")
	check(card.ui_by_ui[card.talents_zone].hidden and card.ui_by_ui[card.textzone].hidden,
		"Talents & Details hidden on default Tactics tab")
	check(card._hp_bar_rect ~= nil and card._hp_bar_rect.h >= 16 and card._hp_bar_rect.h <= 18,
		"HP+Shield bar height is 16-18dp (got " .. tostring(card._hp_bar_rect and card._hp_bar_rect.h) .. ")")
	check(card._tab_bar_rect ~= nil and card._tab_bar_rect.h == 24,
		"inline 3-segment tab bar is 24dp tall")
	check(card._actor_model.hp_banner:find("842/1200", 1, true) ~= nil
		and card._actor_model.hp_banner:find("盾340", 1, true) ~= nil
		and card._actor_model.hp_banner:find("135%", 1, true) ~= nil,
		"HP banner displays HP, Damage Shield, and abnormal speed: " .. tostring(card._actor_model.hp_banner))

	-- Check Full Sheet localized button label on actor card
	local found_full_sheet = false
	for _, b in ipairs(card.action_buttons) do
		if b.text == "完整面板" then found_full_sheet = true end
	end
	check(found_full_sheet, "actor card inspect button displays '完整面板' (Full Sheet)")

	-- Render innerDisplay and verify cyan Damage Shield overlay quad is drawn
	draw_quads = {}
	card:innerDisplay(0, 0, 1)
	local found_cyan = false
	for _, q in ipairs(draw_quads) do
		if q.r == 90 and q.g == 225 and q.b == 245 then found_cyan = true end
	end
	check(found_cyan, "innerDisplay renders subtle cyan Damage Shield overlay on HP bar")

	-- Switch to Talents tab & Details tab
	card.tab_buttons.talents.fct()
	check(card.active_tab == "talents"
		and card.ui_by_ui[card.tactics_left].hidden
		and not card.ui_by_ui[card.talents_zone].hidden
		and card.ui_by_ui[card.textzone].hidden,
		"switching to Talents tab shows talents_zone and hides others")
	check(card.talents_zone.text:find("Soul Rot", 1, true) ~= nil
		and card.talents_zone.text:find("CD", 1, true) == nil,
		"Talents tab shows enemy talents with ZERO CD leak")

	card.tab_buttons.details.fct()
	check(card.active_tab == "details"
		and not card.ui_by_ui[card.textzone].hidden
		and card.ui_by_ui[card.talents_zone].hidden,
		"switching to Details tab shows identification-aware actor details textzone")
	check(card.textzone.text:find("Dreadmaster", 1, true) ~= nil
		and card.textzone.text:find("Stone floor", 1, true) ~= nil,
		"R1-B3: Details tab includes actor summary + ground terrain without Actor:tooltip()")

	-- 6b. Read-only targeting mode: NO bottom action bar, +content height, tabs work freely!
	local ro_card = MobileInspectCard.new(120, 200, 5, 5, { read_only = true })
	check(ro_card.read_only == true and #ro_card.action_buttons == 0,
		"read_only card has zero bottom action buttons")
	check(ro_card._content_h > card._content_h,
		("read_only gives extra height to content (%d > %d)"):format(ro_card._content_h, card._content_h))
	ro_card:switchTab("talents")
	check(ro_card.active_tab == "talents", "read_only card switches to Talents tab cleanly")
	ro_card:switchTab("details")
	check(ro_card.active_tab == "details", "read_only card switches to Details tab cleanly")

	-- 6c. Ordinary white monster auto-shrinks height cleanly vs rich boss
	local rat_card = MobileInspectCard.new(120, 200, 6, 5)
	check(rat_card._is_actor_card == true and rat_card.card_rect.h < card.card_rect.h,
		("ordinary white monster auto-shrinks card height (%d < %d)"):format(rat_card.card_rect.h, card.card_rect.h))

	-- 6d. Non-actor tile (terrain): compact single-column card, NO tabs, NO HP bar
	local floor_card = MobileInspectCard.new(120, 200, 2, 2)
	check(floor_card._is_actor_card == false, "terrain tile uses non-actor compact card")
	check(floor_card.tab_buttons == nil and floor_card._hp_actor == nil and floor_card.tactics_left == nil,
		"non-actor card has NO tabs and NO HP bar")
	check(floor_card.card_rect.w <= 300 and floor_card.card_rect.h <= math.floor(400 * 0.62),
		("non-actor card stays compact (%dx%d)"):format(floor_card.card_rect.w, floor_card.card_rect.h))

	-- 6e. Fail-closed visibility loss wipes ALL cached monster data
	can_see_boss = false
	card:switchTab("tactics")
	check(card._hp_actor == nil and card._actor_model == nil, "visibility loss wipes _hp_actor and _actor_model")
	check(card.tactics_left.text:find("Dreadmaster", 1, true) == nil
		and card.talents_zone.text:find("Soul Rot", 1, true) == nil
		and card.textzone.text:find("Full vanilla", 1, true) == nil,
		"visibility loss wipes tactics, talents, and details textzones")
	check(card.title == "查看", "visibility loss resets title to localized Inspect placeholder ('查看')")
	can_see_boss = true

	-- 6f. Multi-resolution geometry checks: 640x360, 800x400, 960x440, 320x240
	config.settings.locale = "en_US"
	local resolutions = {
		{ w = 640, h = 360 },
		{ w = 800, h = 400 },
		{ w = 960, h = 440 },
		{ w = 320, h = 240 },
	}
	for _, res in ipairs(resolutions) do
		mock_safe = { x = 0, y = 0, w = res.w, h = res.h }
		game.w, game.h = res.w, res.h
		local ac = MobileInspectCard.new(res.w * 0.2, res.h * 0.5, 5, 5)
		local r = ac.card_rect
		check(r.x >= 0 and r.y >= 0 and r.x + r.w <= res.w and r.y + r.h <= res.h,
			("actor card fits strictly inside %dx%d (%d,%d %dx%d)"):format(res.w, res.h, r.x, r.y, r.w, r.h))
		check(r.w <= res.w - 16 and r.h <= res.h - 16,
			("actor card obeys pad margins at %dx%d"):format(res.w, res.h))
		-- Verify 2 columns do not overlap horizontally
		local u_l = ac.ui_by_ui[ac.tactics_left]
		local u_r = ac.ui_by_ui[ac.tactics_right]
		check(u_l and u_r and (u_l.x + ac.tactics_left.w < u_r.x) and (u_r.x + ac.tactics_right.w <= ac.iw),
			("2-column tactics layout disjoint inside iw at %dx%d"):format(res.w, res.h))

		local nc = MobileInspectCard.new(res.w * 0.8, res.h * 0.5, 2, 2)
		local nr = nc.card_rect
		check(nr.x >= 0 and nr.y >= 0 and nr.x + nr.w <= res.w and nr.y + nr.h <= res.h,
			("non-actor card fits strictly inside %dx%d"):format(res.w, res.h))
	end
	check(rng_calls == 0, "ZERO RNG calls across entire Batch 79 suite")
end

-- =========================================================================
-- 7. Round 1 Production-Fidelity Regression Tests (R1-B1/B2/B3, R2-B1, R1-M2, R2-M1/M2, R1-N2)
-- =========================================================================
do
	-- 7a. R1-B1: Real production Actor:canSee, Actor:canSeeNoCache, Entity:attr -> ZERO RNG on uncached stealth/invis!
	local cansee_nocache_calls = 0
	local checkhit_calls = 0
	local entity_src = assert(io.open("game/engines/default/engine/Entity.lua", "r")):read("*a")
	local attr_chunk = assert(entity_src:match("(function _M:attr%(.-end)\n\n"))
	local ent_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(attr_chunk, "Entity_attr")), ent_env)()
	local real_attr = ent_env._M.attr

	local cansee_chunk = assert(actor_src:match("(function _M:canSee%(.-end)\n\n%-%-%- Reset our own seeing cache"))
	local act_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(cansee_chunk, "Actor_canSee")), act_env)()
	local real_canSee = act_env._M.canSee

	local function makeRealViewer(cache)
		return {
			x = 2, y = 2,
			can_see_cache = cache,
			attr = real_attr,
			canSee = real_canSee,
			canSeeNoCache = function()
				cansee_nocache_calls = cansee_nocache_calls + 1
				error("R1-B1: canSeeNoCache MUST NOT be called!")
			end,
			checkHitOld = function()
				checkhit_calls = checkhit_calls + 1
				error("R1-B1: checkHitOld MUST NOT be called!")
			end,
			reactionToward = function() return -100 end,
		}
	end

	local stealth_npc = { __is_actor = true, x = 4, y = 2, dead = false, name = "Assassin", stealth = 30, attr = real_attr }
	local invis_npc = { __is_actor = true, x = 4, y = 2, dead = false, name = "Ghost", invisible = 25, attr = real_attr }
	local conc_npc = { __is_actor = true, x = 6, y = 2, dead = false, name = "Lurker", concealment = 3, attr = real_attr }
	local cur_target = stealth_npc
	local vis_map = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR and x == cur_target.x and y == cur_target.y then return cur_target end
			return nil
		end,
	})

	rng_calls = 0
	for _, cache_val in ipairs({ false, {} }) do
		local viewer = makeRealViewer(cache_val == false and nil or cache_val)
		cur_target = stealth_npc
		check(MobileInspectCard.isActorStrictlyVisible(stealth_npc, 4, 2, vis_map, viewer) == false,
			"R1-B1: uncached stealth actor fails closed without RNG")
		cur_target = invis_npc
		check(MobileInspectCard.isActorStrictlyVisible(invis_npc, 4, 2, vis_map, viewer) == false,
			"R1-B1: uncached invisible actor fails closed without RNG")
		-- Build actions & collectTileTooltip on uncached stealth actor must also consume 0 RNG
		cur_target = stealth_npc
		local acts = MobileInspectCard.buildActions(4, 2, viewer, { map = vis_map })
		check(acts[1] and acts[1].id ~= "attack" and acts[1].id ~= "move_attack",
			"R1-B1: buildActions does not expose hidden stealth actor")
		local tt = MobileInspectCard.collectTileTooltip(4, 2, { level = { map = vis_map }, player = viewer })
		check(tt:find("Assassin", 1, true) == nil, "R1-B1: collectTileTooltip does not leak hidden stealth actor")
	end

	-- Cached positive entry succeeds with 0 RNG; ESP overrides; blind fails; concealment distance deterministic
	local cached_viewer = makeRealViewer({ [stealth_npc] = { ["nil/nil"] = { true, 100 } } })
	cur_target = stealth_npc
	check(MobileInspectCard.isActorStrictlyVisible(stealth_npc, 4, 2, vis_map, cached_viewer) == true,
		"R1-B1: cached can_see_cache=true allows stealth actor with 0 RNG")
	local esp_viewer = makeRealViewer({})
	esp_viewer.esp_all = 1
	check(MobileInspectCard.isActorStrictlyVisible(stealth_npc, 4, 2, vis_map, esp_viewer) == true,
		"R1-B1: esp_all allows actor deterministically with 0 RNG")
	local blind_viewer = makeRealViewer({})
	blind_viewer.blind = 1
	cur_target = conc_npc
	check(MobileInspectCard.isActorStrictlyVisible(conc_npc, 6, 2, vis_map, blind_viewer) == false,
		"R1-B1: blind viewer cannot see actor")
	local norm_viewer = makeRealViewer({})
	check(MobileInspectCard.isActorStrictlyVisible(conc_npc, 6, 2, vis_map, norm_viewer) == false,
		"R1-B1: concealment=3 at dist=4 hidden deterministically")
	conc_npc.x = 5
	check(MobileInspectCard.isActorStrictlyVisible(conc_npc, 5, 2, vis_map, norm_viewer) == true,
		"R1-B1: concealment=3 at dist=3 visible deterministically")
	check(rng_calls == 0 and cansee_nocache_calls == 0 and checkhit_calls == 0,
		"R1-B1: ZERO rng / canSeeNoCache / checkHitOld calls across all visibility checks")

	-- 7b. R1-B2: Real production Combat:combatMentalResistRaw with active Curse of Nightmares -> 0 RNG!
	local combat_src = assert(io.open("game/modules/tome/class/interface/Combat.lua", "r")):read("*a")
	local cmr_chunk = assert(combat_src:match("(function _M:combatMentalResistRaw%(.-function _M:combatMentalResist%(.-end)"))
	local cmt_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(cmr_chunk, "Combat_mentalResist")), cmt_env)()
	local cursed_actor = {
		name = "Cursed Boss",
		combat_mentalresist = 30,
		EFF_CURSE_OF_NIGHTMARES = "EFF_CURSE_OF_NIGHTMARES",
		tempeffect_def = { EFF_CURSE_OF_NIGHTMARES = { getVisionsReduction = function() return 25 end } },
		hasEffect = function(_, id) if id == "EFF_CURSE_OF_NIGHTMARES" then return { level = 5 } end end,
		knowTalent = function() return false end,
		getCun = function() return 20 end,
		getWil = function() return 20 end,
		getLck = function() return 50 end,
		attr = real_attr,
		rescaleCombatStats = function(_, v) return v end,
		combatMentalResistRaw = cmt_env._M.combatMentalResistRaw,
		combatMentalResist = cmt_env._M.combatMentalResist,
	}
	rng_calls = 0
	local m_cursed = MobileMonsterInfo.buildModel(cursed_actor)
	check(rng_calls == 0 and m_cursed.combat.mind_save == 44,
		"R1-B2: production combatMentalResist(true) with Curse of Nightmares consumes 0 RNG (save=" .. tostring(m_cursed.combat.mind_save) .. ")")

	-- 7c. R1-B3: Actor Details tab NEVER calls Actor:tooltip() or force_id=true on unidentified worn gear!
	local actor_tooltip_called = false
	local details_force_id = false
	local secret_weapon = {
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "unidentified iron dagger" end,
		getShortName = function(_, t)
			if t and t.force_id then details_force_id = true end
			return t and t.force_id and "SPOILER Artifact" or "unidentified blade"
		end,
		getName = function(_, t)
			if t and t.force_id then details_force_id = true end
			return t and t.force_id and "SPOILER Artifact" or "unidentified iron dagger"
		end,
		getDesc = function() error("must not call getDesc on unidentified weapon") end,
	}
	local floor_unid = {
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "unidentified amulet" end,
		getName = function(_, t)
			if t and t.force_id then details_force_id = true end
			return "unidentified amulet"
		end,
		getDesc = function() error("must not call getDesc on unidentified floor object") end,
	}
	local gear_boss = {
		x = 5, y = 5, dead = false, name = "Vault Guardian", level = 20, rank = 4,
		life = 500, max_life = 500, desc = "An ancient guardian of the vault.",
		inven_def = { [1] = { name = "Main hand", short_name = "MAINHAND", is_worn = true, is_shown_equip = true } },
		inven = { [1] = { secret_weapon, worn = true } },
		tooltip = function()
			actor_tooltip_called = true
			return "SPOILER " .. secret_weapon:getShortName({ force_id = true })
		end,
		attr = real_attr,
		getName = function(s) return s.name end,
		TextRank = function() return "boss", "#ORANGE#" end,
	}
	local gb_map = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function(_, x, y, layer)
			if layer == Map.TERRAIN then return "Vault Floor" end
			if layer == Map.ACTOR then return gear_boss:tooltip() end
			return nil
		end,
	}, {
		__call = function(_, x, y, layer)
			if x == 5 and y == 5 then
				if layer == Map.ACTOR then return gear_boss end
				if layer == Map.OBJECT then return floor_unid end
				if layer == Map.TERRAIN then return { name = "vault floor" } end
			end
			return nil
		end,
	})
	local gb_player = { x = 4, y = 5, canSee = function() return true end, reactionToward = function() return -100 end }
	game.level = { map = gb_map }
	game.player = gb_player
	game.tooltip = {
		getTooltipAtMap = function()
			actor_tooltip_called = true
			return gear_boss:tooltip()
		end,
	}
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400
	local gb_card = MobileInspectCard.new(100, 200, 5, 5)
	check(actor_tooltip_called == false and details_force_id == false,
		"R1-B3: actor inspect card NEVER invokes Actor:tooltip() or force_id=true")
	check(gb_card.textzone.text:find("unidentified iron dagger", 1, true) ~= nil
		and gb_card.textzone.text:find("unidentified amulet", 1, true) ~= nil
		and gb_card.textzone.text:find("Vault Floor", 1, true) ~= nil
		and gb_card.textzone.text:find("ancient guardian", 1, true) ~= nil
		and gb_card.textzone.text:find("SPOILER", 1, true) == nil,
		"R1-B3: Details tab preserves lore, ground object/terrain, and unidentified gear without spoilers")

	-- 7d. R2-B1: Real Dialog:mouseEvent (card.mouse:receiveMouse) AND real TouchManager tap switch inline tabs!
	local TouchManager = require "engine.TouchManager"
	TouchManager:reset()
	local now_ms = 5000
	TouchManager:setClock(function() return now_ms end)
	gb_card.mouse:setCurrent()
	-- Compute screen coordinates of center of Talents and Details tabs
	local u_tal = gb_card.ui_by_ui[gb_card.tab_buttons.talents]
	local u_det = gb_card.ui_by_ui[gb_card.tab_buttons.details]
	local u_tac = gb_card.ui_by_ui[gb_card.tab_buttons.tactics]
	check(gb_card.tab_buttons.talents.can_focus_mouse == true, "R2-B1: inline tab Textzone sets can_focus_mouse=true")
	local tal_gx = gb_card.display_x + u_tal.x + math.floor(gb_card.tab_buttons.talents.w * 0.5)
	local tal_gy = gb_card.display_y + u_tal.y + math.floor(gb_card.tab_buttons.talents.h * 0.5)
	gb_card.mouse:receiveMouse("left", tal_gx, tal_gy, true)
	check(gb_card.active_tab == "talents", "R2-B1: real card.mouse:receiveMouse click switches to Talents tab")

	local det_gx = gb_card.display_x + u_det.x + math.floor(gb_card.tab_buttons.details.w * 0.5)
	local det_gy = gb_card.display_y + u_det.y + math.floor(gb_card.tab_buttons.details.h * 0.5)
	TouchManager:onTouch(gb_card.mouse, 1, det_gx, det_gy, 0, 0, 1, false, false, 0, now_ms)
	now_ms = now_ms + 40
	TouchManager:onTouch(gb_card.mouse, 1, det_gx, det_gy, 0, 0, 0, true, false, 0, now_ms)
	check(gb_card.active_tab == "details", "R2-B1: real TouchManager tap switches to Details tab")

	local tac_gx = gb_card.display_x + u_tac.x + math.floor(gb_card.tab_buttons.tactics.w * 0.5)
	local tac_gy = gb_card.display_y + u_tac.y + math.floor(gb_card.tab_buttons.tactics.h * 0.5)
	TouchManager:onTouch(gb_card.mouse, 2, tac_gx, tac_gy, 0, 0, 1, false, false, 0, now_ms + 20)
	TouchManager:onTouch(gb_card.mouse, 2, tac_gx, tac_gy, 0, 0, 0, true, false, 0, now_ms + 60)
	check(gb_card.active_tab == "tactics", "R2-B1: real TouchManager tap switches back to Tactics tab")

	-- 7e. R2-M1 & R2-M2: Tab backdrop draws in innerDisplayBack (behind text) & zero tab overlap at dp=1.0, 1.5, 2.0
	draw_quads = {}
	gb_card:innerDisplayBack(0, 0, 1)
	local back_quads = #draw_quads
	draw_quads = {}
	gb_card:innerDisplay(0, 0, 1)
	local front_tab_bg = false
	for _, q in ipairs(draw_quads) do
		if (q.r == 56 and q.g == 72 and q.b == 98) or (q.r == 22 and q.g == 26 and q.b == 36) then
			front_tab_bg = true
		end
	end
	check(back_quads >= 3 and not front_tab_bg,
		"R2-M1: tab backdrop quads drawn in innerDisplayBack (behind text), NOT in innerDisplay")

	for _, sc in ipairs({ 1.0, 1.5, 2.0 }) do
		mock_scale = sc
		mock_safe = { x = 0, y = 0, w = 960, h = 440 }
		game.w, game.h = 960, 440
		local sc_card = MobileInspectCard.new(100, 200, 5, 5)
		local content_top_y = (sc_card.iy or 0) + sc_card._content_top
		for _, id in ipairs({ "tactics", "talents", "details" }) do
			local tb = sc_card.tab_buttons[id]
			local ue = sc_card.ui_by_ui[tb]
			check(ue and (ue.y + tb.h) <= content_top_y,
				("R2-M2: tab '%s' bottom (%d) <= content_top (%d) at dp=%.1f"):format(id, ue.y + tb.h, content_top_y, sc))
		end
	end
	mock_scale = 1.0

	-- 7f. R1-M2: Actor without max_life still tracked via _inspected_actor & wiped including actions/buttons
	local no_hp_actor = { x = 5, y = 5, dead = false, name = "Spirit", getName = function(s) return s.name end, attr = real_attr }
	local spirit_vis = true
	local sp_map = setmetatable({
		w = 20, h = 20,
		seens = function() return spirit_vis end,
		remembers = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR and x == 5 and y == 5 and spirit_vis then return no_hp_actor end
			return nil
		end,
	})
	game.level = { map = sp_map }
	local sp_card = MobileInspectCard.new(100, 200, 5, 5)
	check(sp_card._hp_actor == nil and sp_card._inspected_actor == no_hp_actor and #sp_card.actions > 0,
		"R1-M2: actor without max_life tracked via _inspected_actor with actions")
	spirit_vis = false
	sp_card:innerDisplay(0, 0, 1)
	check(sp_card._inspected_actor == nil and sp_card._actor_model == nil
		and #sp_card.actions == 0 and #sp_card.action_buttons == 0 and sp_card.title == "Inspect",
		"R1-M2: visibility loss wipes _inspected_actor, model, title, cached actions, and action_buttons")

	-- 7g. R1-N2: Tiny safe rect (100x80) strictly clamped inside safe bounds
	local tiny = { x = 10, y = 10, w = 100, h = 80 }
	for _, is_act in ipairs({ true, false }) do
		local tr = MobileInspectCard.computeCardRect(25, 25, tiny, util.dp, { is_actor = is_act })
		check(tr.x >= tiny.x and tr.y >= tiny.y and tr.x + tr.w <= tiny.x + tiny.w and tr.y + tr.h <= tiny.y + tiny.h,
			("R1-N2: tiny safe rect 100x80 clamped strictly (is_actor=%s -> %d,%d %dx%d)"):format(tostring(is_act), tr.x, tr.y, tr.w, tr.h))
	end

	-- 7h. Round 2 R1-B1: Undetected trap NEVER disclosed via collectGroundTooltip name fallback (actor & non-actor cards)
	local trap_src = assert(io.open("game/modules/tome/class/Trap.lua", "r")):read("*a")
	local trap_tt_chunk = assert(trap_src:match("(function _M:tooltip%(%).-\nend)\n"))
	local trap_env = setmetatable({ _M = {}, Faction = { factions = {} } }, { __index = _G })
	setfenv(assert(loadstring(trap_tt_chunk, "Trap_tooltip")), trap_env)()
	local trap_known = false
	local secret_trap = {
		uid = 999,
		name = "SECRET_ALARM_TRAP",
		detect_power = 20,
		disarm_power = 20,
		knownBy = function() return trap_known end,
		isIdentified = function() return true end,
		getName = function(s) return s.name end,
		tooltip = trap_env._M.tooltip,
	}
	local trap_actor = {
		x = 5, y = 5, dead = false, name = "Guard", level = 10, rank = 2,
		life = 100, max_life = 100,
		attr = real_attr,
		getName = function(s) return s.name end,
		TextRank = function() return "normal", "#ANTIQUE_WHITE#" end,
	}
	local trap_map = setmetatable({
		w = 20, h = 20,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function(self, x, y, layer, what)
			local ent = self(x, y, layer)
			if ent and what == "tooltip" and type(ent.tooltip) == "function" then
				return ent:tooltip()
			end
			return nil
		end,
	}, {
		__call = function(_, x, y, layer)
			if x == 5 and y == 5 and layer == Map.ACTOR then return trap_actor end
			if (x == 5 or x == 6) and y == 5 and layer == Map.TRAP then return secret_trap end
			if (x == 5 or x == 6) and y == 5 and layer == Map.TERRAIN then return { name = "Stone floor" } end
			return nil
		end,
	})
	game.level = { map = trap_map }
	game.player = { x = 4, y = 5, canSee = function() return true end, reactionToward = function() return -100 end }
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400

	-- Unknown trap: NEVER disclosed on actor Details tab OR non-actor card!
	trap_known = false
	local actor_trap_card = MobileInspectCard.new(100, 200, 5, 5)
	local ground_trap_card = MobileInspectCard.new(100, 200, 6, 5)
	check(actor_trap_card.textzone.text:find("SECRET_ALARM_TRAP", 1, true) == nil,
		"R2/R1-B1: unknown trap NEVER leaked in actor Details tab")
	check(ground_trap_card.textzone.text:find("SECRET_ALARM_TRAP", 1, true) == nil
		and ground_trap_card.textzone.text:find("Stone floor", 1, true) ~= nil,
		"R2/R1-B1: unknown trap NEVER leaked in non-actor tile card (terrain preserved)")

	-- Known trap: disclosed cleanly!
	trap_known = true
	local known_trap_card = MobileInspectCard.new(100, 200, 6, 5)
	check(known_trap_card.textzone.text:find("SECRET_ALARM_TRAP", 1, true) ~= nil,
		"R2/R1-B1: known trap tooltip IS displayed when knownBy(player) == true")

	-- 7i. Round 2 R1-B2: Production Object:getName() with isIdentified()==false and getUnidentifiedName()==nil NEVER leaks SECRET_ITEM!
	local obj_src = assert(io.open("game/modules/tome/class/Object.lua", "r")):read("*a")
	local obj_gn_chunk = assert(obj_src:match("(function _M:getName%(t%).-end)\n\n%-%-%- Gets the short name of the object"))
	local obj_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(obj_gn_chunk, "Object_getName")), obj_env)()
	local real_obj_getName = obj_env._M.getName
	local secret_nil_unid = {
		name = "SECRET_ITEM",
		unided_name = nil,
		getNumber = function() return 1 end,
		isIdentified = function() return false end,
		getUnidentifiedName = function(s) return s.unided_name end,
		descAttribute = function(_, a) return a end,
		getName = real_obj_getName,
		getShortName = real_obj_getName,
		getDesc = function() error("must not call getDesc on unidentified item") end,
	}
	-- Confirm production Object:getName() itself DOES return SECRET_ITEM when unided_name==nil
	check(secret_nil_unid:getName{ no_add_name = true, no_count = true }:find("SECRET_ITEM", 1, true) ~= nil,
		"R2/R1-B2 precondition: production Object:getName() leaks SECRET_ITEM when getUnidentifiedName()==nil")
	-- Confirm MobileMonsterInfo.getSafeObjectName(), extractEquipment(), and Details tab NEVER leak SECRET_ITEM!
	local safe_nm = MobileMonsterInfo.getSafeObjectName(secret_nil_unid)
	check(safe_nm:find("SECRET_ITEM", 1, true) == nil and safe_nm == "Unidentified item",
		"R2/R1-B2: getSafeObjectName() returns generic placeholder without calling Object:getName()")
	local eq_actor_b2 = {
		x = 5, y = 5, dead = false, name = "Treasure Boss", level = 15, rank = 4,
		life = 200, max_life = 200,
		inven_def = { [1] = { name = "Main hand", short_name = "MAINHAND", is_worn = true, is_shown_equip = true } },
		inven = { [1] = { secret_nil_unid, worn = true } },
		attr = real_attr,
		getName = function(s) return s.name end,
		TextRank = function() return "boss", "#ORANGE#" end,
	}
	local eq_list_b2 = MobileMonsterInfo.extractEquipment(eq_actor_b2, "main")
	check(#eq_list_b2 == 1 and eq_list_b2[1].display_name:find("SECRET_ITEM", 1, true) == nil,
		"R2/R1-B2: extractEquipment() never leaks SECRET_ITEM")
	local det_b2 = MobileMonsterInfo.formatActorDetailsText(MobileMonsterInfo.buildModel(eq_actor_b2))
	check(det_b2:find("SECRET_ITEM", 1, true) == nil,
		"R2/R1-B2: actor Details pane never leaks SECRET_ITEM")
end

print(("mobile_monster_info_79_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then real_os_exit(1) end
