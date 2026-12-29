-- Pure LuaJIT unit tests for Batch 80:
--   Mobile CharacterSheet full reflow (zero 2D horizontal panning, +49% to +77%+
--   reclaimed content height, monster vs player chrome hiding, all 5 tabs including
--   talent grid and read-only equipment doll, zero canBe()/rng.percent() calls,
--   unidentified gear anti-spoiler, and desktop 100% zero regression).
-- Run with: /usr/bin/luajit tests/mobile_character_sheet_80_test.lua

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

-- =========================================================================
-- Harness & RNG Traps
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP TRIGGERED: rng.percent() MUST NOT be called on mobile CharacterSheet!")
	end,
}

_G._t = function(s) return s end
_G.fs = { exists = function() return false end, mkdir = function() end, open = function() return nil end }
_G.profile = { mod = {}, auth = nil }
_G.config = { settings = { locale = "zh_hans", mobile_ui = true, screen_zoom = 1, tome = {} } }
package.loaded["config"] = _G.config

local mock_safe = { x = 0, y = 0, w = 800, h = 400 }
local mock_scale = 1.0
local drawn_strings = {}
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
	if config.settings.mobile_ui then
		assert(not str:gsub("#[^#]+#", ""):find("#", 1, true), str)
		for _, token in ipairs(str:toTString()) do
			assert(type(token) ~= "string" or not token:find("#", 1, true), str)
		end
	end
	local lines = {}
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		local lw = utf8PxWidth(line)
		lines[#lines + 1] = { _tex = makeMockTex(math.min(max_w or 200, lw), self._h), w = lw, h = self._h }
	end
	if #lines == 0 then lines[1] = { _tex = makeMockTex(8, self._h), w = 8, h = self._h } end
	return lines, #lines, max_w or 200
end

local function makeMockFont(fh)
	return setmetatable({ [1] = "/data/font/DroidSansMono.ttf", [2] = fh or 16, _h = fh or 16 }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() drawn_strings = {} end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end
function surface_mt:drawStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	drawn_strings[#drawn_strings + 1] = { text = str, x = x, y = y, w = tw, h = th }
	return nil, nil, nil, tw, th, x, y
end
function surface_mt:drawColorStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	drawn_strings[#drawn_strings + 1] = { text = str, x = x, y = y, w = tw, h = th }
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
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
	game = { getTime = function() return 1000 end },
	key = { setClipboard = function() end, setCurrent = function() end },
	mouse = { set = function() end, getPos = function() return 0, 0 end, setCurrent = function() end },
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
local real_lpeg = pcall(require, "lpeg")
package.loaded["lpeg"] = _G.lpeg or package.loaded["lpeg"] or {
	P = dummy_pat, S = dummy_pat, R = dummy_pat, C = dummy_pat, Cs = dummy_pat,
	Ct = dummy_pat, Cg = dummy_pat, Cb = dummy_pat, V = dummy_pat, B = dummy_pat,
	locale = function() return setmetatable({}, { __index = function() return dummy_pat() end }) end,
	match = function() return nil end,
}

require "engine.utils"
if not real_lpeg then
	function string:toTString()
		local plain = tostring(self or ""):gsub("#[^#]*#", "")
		return tstring{ plain }
	end
end
function string:tformat(...)
	return self:format(...)
end
function string:bookCapitalize()
	return (tostring(self):gsub("^%l", string.upper))
end
font_mt.size = function(self, s) return utf8PxWidth(s), self._h end
surface_mt.drawColorStringBlended = function(self, font, str, x, y)
	local tw, th = font:size(str)
	drawn_strings[#drawn_strings + 1] = { text = str, x = x, y = y, w = tw, h = th }
	return nil, nil, nil, tw, th, x, y
end

util.isMobileUI = function() return config.settings.mobile_ui == true end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.max(1, math.floor(v * mock_scale + 0.5)) end
util.getMobileListDensityDp = function() return 36 end

package.loaded["engine.FontPackage"] = {
	getFont = function(_, name) return "/data/font/DroidSansMono.ttf", 16 end,
	get = function() return { list = {} } end,
}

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
local drawFontLine = Base.drawFontLine
Base.makeFrame = function(_, name, w, h)
	local seg = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 }
	return {
		w = w or 32, h = h or 32,
		ox1 = -4, ox2 = 4, oy1 = -4, oy2 = 4,
		b1 = seg, b2 = seg, b3 = seg, b4 = seg, b5 = seg, b6 = seg, b7 = seg, b8 = seg, b9 = seg,
	}
end
Base.sound = function() end

-- Mock DamageType, Stats, Talents, Birther, TooltipsData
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

package.loaded["engine.interface.ActorStats"] = {
	stats_def = {
		[1] = { name = "strength" }, [2] = { name = "dexterity" }, [3] = { name = "constitution" },
		[4] = { name = "magic" }, [5] = { name = "willpower" }, [6] = { name = "cunning" },
	},
}
package.loaded["engine.interface.ActorTalents"] = {
	damDesc = function(_, _, v) return v end,
}
package.loaded["mod.dialogs.Birther"] = {}
_G.mod = { class = { interface = { TooltipsData = {} }, Actor = {} } }
package.loaded["mod.class.interface.TooltipsData"] = _G.mod.class.interface.TooltipsData

-- Load REAL Actor.StatusTypes from Actor.lua
local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
local st_chunk = assert(actor_src:match("(_M%.StatusTypes = {.-for what, method in pairs%(_M%.StatusTypes%) do.-end)"))
local real_actor_env = setmetatable({ _M = {}, game = {}, pairs = pairs, type = type }, { __index = _G })
setfenv(assert(loadstring(st_chunk, "Actor_StatusTypes")), real_actor_env)()
_G.mod.class.Actor = real_actor_env._M

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local load_src = assert(io.open("game/modules/tome/load.lua")):read("*a")
local dolls = assert(loadstring("return " .. assert(load_src:match("ActorInventory.equipdolls = (.-)\n\n%-%- Ingredients"))))()

package.loaded["engine.Map"] = { ACTOR = 3, OBJECT = 2, TRAP = 1, TERRAIN = 0 }
local Map = package.loaded["engine.Map"]

local CharacterSheet = require "mod.dialogs.CharacterSheet"

-- =========================================================================
-- Fixture Builder (Player & Monster with Traps)
-- =========================================================================
local canbe_calls = 0
local force_id_seen = false

local function makeRichActor(is_player)
	local unid_blade = {
		identified = false,
		isIdentified = function(self) return self.identified end,
		getUnidentifiedName = function() return "unidentified steel longsword" end,
		getShortName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return t and t.force_id and "SPOILER Dragonbane" or "unidentified steel longsword"
		end,
		getName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return t and t.force_id and "SPOILER Dragonbane" or "unidentified steel longsword"
		end,
		getDesc = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return "Unidentified steel blade. No spoiler stats."
		end,
	}
	local id_staff = {
		identified = true,
		isIdentified = function() return true end,
		getShortName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return "#GOLD#Staff of Bones#LAST#"
		end,
		getName = function(self, t)
			if t and t.force_id then force_id_seen = true end
			return "#GOLD#Staff of Bones#LAST#"
		end,
		getDesc = function() return "+30% Blight damage, +15 Spellpower" end,
	}
	local off_bow = {
		identified = true,
		isIdentified = function() return true end,
		getShortName = function() return "#LIGHT_BLUE#Elm Longbow#LAST#" end,
		getDesc = function() return "Range 8, +20 Accuracy" end,
	}

	local a = {
		name = is_player and "Valiant Hero" or "Corrupted Archmage",
		player = is_player,
		x = is_player and 3 or 5,
		y = 5,
		dead = false,
		canSee = is_player and function() return true end or nil,
		level = is_player and 18 or 35,
		hide_level_tooltip = not is_player,
		rank = is_player and 2 or 4,
		exp = 450, money = 1234.5,
		type = "humanoid", subtype = "human",
		life = 720, max_life = 1000, life_regen = 6.5, healing_factor = 1.2, die_at = -50,
		damage_shield = 1, damage_shield_absorb = 280,
		global_speed = is_player and 1.0 or 1.30,
		movement_speed = 1.15,
		combat_physspeed = 1.0,
		combat_spellspeed = 1.20,
		combat_mindspeed = 1.0,
		combat_critical_power = 35,
		unused_stats = is_player and 3 or 0,
		unused_talents = is_player and 1 or 0,
		unused_generics = 0,
		unused_talents_types = 0,
		quickSwitchWeapons = true,
		STAT_STR = 1, STAT_DEX = 2, STAT_CON = 3, STAT_MAG = 4, STAT_WIL = 5, STAT_CUN = 6,
		stats = { 30, 22, 28, 45, 34, 26 },
		resists = { all = 10, FIRE = 55, COLD = -25, DARKNESS = 30 },
		resists_cap = { all = 70 },
		inc_damage = { all = 15, FIRE = 40, BLIGHT = 25 },
		resists_pen = { all = 10, FIRE = 30 },
		damage_affinity = { FIRE = 15 },
		flat_damage_armor = { PHYSICAL = 12 },
		melee_project = { FIRE = 24 },
		ranged_project = { COLD = 18 },
		on_melee_hit = { DARKNESS = 30 },
		stun_immune = 1.0,
		silence_immune = 0.75,
		levitation = 1,
		StatusTypes = mod.class.Actor.StatusTypes,
		StatusTypesIsEffect = mod.class.Actor.StatusTypesIsEffect,
		StatusTypesIsBad = mod.class.Actor.StatusTypesIsBad,
		INVEN_MAINHAND = 1, INVEN_OFFHAND = 2, INVEN_QS_MAINHAND = 3, INVEN_QS_OFFHAND = 4,
		inven_def = {
			[1] = { name = "Main hand", short_name = "MAINHAND", is_worn = true, is_shown_equip = true },
			[2] = { name = "Off hand", short_name = "OFFHAND", is_worn = true, is_shown_equip = true },
			[3] = { name = "QS Main", short_name = "QS_MAINHAND", is_worn = false },
			[4] = { name = "QS Off", short_name = "QS_OFFHAND", is_worn = false },
		},
		inven = {
			[1] = { unid_blade, worn = true },
			[2] = { id_staff, worn = true },
			[3] = { off_bow, worn = false },
			[4] = { worn = false },
		},
		T_BONE_SHIELD = "T_BONE_SHIELD",
		EFF_DAMAGE_SHIELD = "EFF_DAMAGE_SHIELD",
		sustain_talents = { T_BONE_SHIELD = { nb = 4 } },
		talents = { T_BONE_SHIELD = 5, T_FLAME = 5, T_LICH = 1, T_ARMOUR = 3 },
		talents_cd = { T_FLAME = 6 },
		talents_def = {
			T_BONE_SHIELD = { id = "T_BONE_SHIELD", name = "Bone Shield", mode = "sustained", type = { "corruption/bone", 1 } },
			T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated", type = { "spell/fire", 1 } },
			T_LICH = { id = "T_LICH", name = "Lichform", mode = "passive", uber = true, type = { "uber/magic", 1 } },
			T_ARMOUR = { id = "T_ARMOUR", name = "Armour Training", mode = "passive", type = { "technique/combat-training", 1 } },
		},
		tmp = {
			EFF_DAMAGE_SHIELD = { dur = 3, power = 300 },
			EFF_BURNING = { dur = 2 },
		},
		tempeffect_def = {
			EFF_DAMAGE_SHIELD = { desc = "Damage Shield", status = "beneficial", decrease = 1, long_desc = function() return "Absorbs 280 damage." end },
			EFF_BURNING = { desc = "Burning", status = "detrimental", type = "magical", decrease = 1, long_desc = function() return "Burns for 40 fire damage." end },
		},
		resources_def = {},
		inscriptions = {},
		max_inscriptions = 3,
		all_kills_kind = { creature = 42, elite = 7, rare = 3, boss = 2 },
		getName = function(s) return s.name end,
		TextRank = function(s) return s.rank >= 4 and "boss" or "normal", s.rank >= 4 and "#ORANGE#" or "#ANTIQUE_WHITE#" end,
		TextSizeCategory = function() return "medium" end,
		getExpChart = function() return 1000 end,
		getMaxFeedback = function() return 0 end,
		getStat = function(s, id, _, _, raw) return raw and (s.stats[id] - 4) or s.stats[id] end,
		getSpeed = function(s, k)
			if k == "movement" then return 1 / s.movement_speed end
			if k == "spell" then return 1 / s.combat_spellspeed end
			if k == "mind" then return 1 / s.combat_mindspeed end
			return 1 / s.combat_physspeed
		end,
		getInven = function(s, id) return s.inven[id] end,
		getCombatStats = function() return { atk = 48, dmg = 95, apr = 16, crit = 28, aspeed = 1.1 } end,
		combatArmor = function() return 32 end,
		combatArmorHardiness = function() return 55 end,
		combatDefense = function() return 40 end,
		combatDefenseRanged = function() return 38 end,
		combatAttack = function() return 48 end,
		combatFatigue = function() return 12 end,
		combatCritReduction = function() return 15 end,
		combatCrit = function() return 22 end,
		combatSpellCrit = function() return 35 end,
		combatMindCrit = function() return 18 end,
		combatPhysicalpower = function() return 42 end,
		combatSpellpower = function() return 68 end,
		combatMindpower = function() return 36 end,
		combatSpellSpeed = function(s) return 1 / s.combat_spellspeed end,
		combatMindSpeed = function(s) return 1 / s.combat_mindspeed end,
		combatPhysicalResist = function() return 44 end,
		combatSpellResist = function() return 58 end,
		combatMentalResist = function() return 39 end,
		combatSeeStealth = function() return 10 end,
		combatSeeInvisible = function() return 12 end,
		combatGetResist = function(s, dt)
			if dt == "all" then return s.resists.all end
			return math.min((s.resists[dt] or 0) + (s.resists.all or 0), s.resists_cap.all or 70)
		end,
		combatGetDamageIncrease = function(s, dt) return (s.inc_damage[dt] or 0) + (s.inc_damage.all or 0) end,
		combatGetResistPen = function(s, dt) return (s.resists_pen[dt] or 0) + (s.resists_pen.all or 0) end,
		combatGetFlatResist = function(s, dt) return (s.flat_damage_armor[dt] or 0) end,
		damDesc = function(_, _, v) return v end,
		hasHeavyArmor = function() return true end,
		hasMassiveArmor = function() return false end,
		knowTalent = function(s, id) return (s.talents[id] or 0) > 0 end,
		isTalentActive = function(s, id) return s.sustain_talents[id] ~= nil end,
		isTalentCoolingDown = function(s, t) return s.talents_cd[t.id] end,
		getTalentFromId = function(s, id) return s.talents_def[id] end,
		getTalentLevelRaw = function(s, t) return s.talents[type(t) == "table" and t.id or t] or 0 end,
		getTalentTypeFrom = function(_, tt) return { type = tt, name = tt:gsub(".*/", ""), description = "School desc" } end,
		getTalentTypeMastery = function() return 1.3 end,
		getTalentFullDescription = function(_, t) return tstring{ "Full description for " .. t.name } end,
		attr = function(s, k) local v = s[k]; return (v ~= 0 and v ~= false) and v or nil end,
		hasEffect = function(s, id) return s.tmp[id] end,
		toScreen = function() end,
		clone = function(s) return s end,
		triggerHook = function() end,
		canBe = function()
			canbe_calls = canbe_calls + 1
			if util.isMobileUI() then
				error("canBe() TRAP TRIGGERED on mobile CharacterSheet!")
			end
			return true, 50
		end,
	}
	a.equipdolls = dolls
	for id, inv in ipairs(a.inven) do
		inv.name, inv.max = id, 1
	end
	return a
end

local hero = makeRichActor(true)
local boss = makeRichActor(false)
local current_map_actor = boss
local default_live_map = setmetatable({
	w = 20, h = 20,
	seens = function() return true end,
	remembers = function() return true end,
}, {
	__call = function(_, x, y, layer)
		if layer == Map.ACTOR and current_map_actor and not current_map_actor.dead
			and current_map_actor.x == x and current_map_actor.y == y then
			return current_map_actor
		end
		return nil
	end,
})

_G.game = {
	w = 800, h = 400, turn = 5000,
	total_playtime = 3665, last_update = os.time(), real_starttime = os.time(),
	calendar = { DAY = 1000, getDayOfYear = function() return 5 end, getMonthName = function() return "Allure" end },
	player = hero,
	level = { map = default_live_map },
	dialogs = {},
	tooltip = {erase=function() end},
	key = KeyBind.new(),
	mouse = Mouse.new(),
	getPlayer = function() return hero end,
	saveSettings = function() end,
	logPlayer = function() end,
	tooltipDisplayAtMap = function() end,
	registerDialog = function() end,
	unregisterDialog = function() end,
}

-- =========================================================================
-- 1. Reclaimed Height (+49% to +77%+) & Monster vs Player Chrome Hiding
-- =========================================================================
do
	-- Run the production title rendering path for every initial tab.
	local original, name = CharacterSheet.drawFontLine, hero.name
	local rendered
	CharacterSheet.drawFontLine = function(self, font, text, ...)
		if text:find("TestHero", 1, true) then
			rendered = text
			return drawFontLine(self, font, text, ...)
		end
		return original(self, font, text, ...)
	end
	hero.name = "TestHero#42"
	for _, tab in ipairs{"general", "attack", "defence", "talents", "equipment"} do
		rendered = nil
		local sheet = CharacterSheet.new(hero, tab)
		check(sheet.last_tab == tab and rendered == sheet.title and rendered:find("42", 1, true)
			and not rendered:find("#", 1, true), "safe mobile title on " .. tab)
	end
	CharacterSheet.drawFontLine, hero.name = original, name
end
do
	config.settings.mobile_ui = true
	config.settings.locale = "zh_hans"
	mock_safe = { x = 0, y = 0, w = 640, h = 360 }
	game.w, game.h = 640, 360

	local cs_boss = CharacterSheet.new(boss)
	local cs_hero = CharacterSheet.new(hero)

	-- Compare against legacy chrome (c_tut/c_playtime >= 80px + 46px footer even on monsters)
	local legacy_header_h = math.max(cs_boss.c_tut.h, cs_boss.c_playtime.h, 80)
	local legacy_footer_h = 46
	local tab_row_h = math.max(cs_boss.c_general.h, cs_boss.c_attack.h, cs_boss.c_defence.h, cs_boss.c_talents.h, cs_boss.c_equipment.h)
	local legacy_desc_h = math.max(80, cs_boss.ih - (legacy_header_h + tab_row_h + cs_boss.vs.h + 4) - legacy_footer_h)
	local boss_gain = (cs_boss._mobile_desc_h - legacy_desc_h) / legacy_desc_h
	local hero_gain = (cs_hero._mobile_desc_h - legacy_desc_h) / legacy_desc_h

	check(cs_boss._mobile_header_h == 0, "no summary strip")
	check(cs_boss._mobile_footer_h >= (cs_boss.b_mobile_close.h + 4), "monster sheet reserves Close button footer height")
	check(cs_boss.ui_by_ui[cs_boss.c_tut] == nil and cs_boss.ui_by_ui[cs_boss.c_playtime] == nil,
		"mobile hides desktop c_tut and c_playtime from uis")
	check(cs_boss.ui_by_ui[cs_boss.b_show_equipment].hidden
		and cs_boss.ui_by_ui[cs_boss.b_levelup].hidden
		and not cs_boss.ui_by_ui[cs_boss.b_mobile_close].hidden
		and cs_boss.b_mobile_dump == nil,
		"monster sheet keeps Close button visible while hiding player-only footer buttons")
	check(boss_gain >= 0.45,
		("monster sheet reclaims >=45%% height (legacy=%d -> new=%d, +%.1f%%)"):format(legacy_desc_h, cs_boss._mobile_desc_h, boss_gain * 100))
	check(hero_gain >= 0.45,
		("player sheet reclaims >=45%% height (legacy=%d -> new=%d, +%.1f%%)"):format(legacy_desc_h, cs_hero._mobile_desc_h, hero_gain * 100))

end

-- =========================================================================
-- 2. Zero 2D Horizontal Panning Across All 5 Tabs & Multi-Resolution (4/2/1 Cols)
-- =========================================================================
do
	local resolutions = {
		{ w = 2400, h = 1080, scale = 1.71, expect_cols = 4 },
		{ w = 1280, h = 800,  scale = 1.0,  expect_cols = 4 },
		{ w = 960,  h = 440,  scale = 1.0,  expect_cols = 4 },
		{ w = 800,  h = 400,  scale = 1.0,  expect_cols = 4 },
		{ w = 640,  h = 360,  scale = 1.0,  expect_cols = 2 },
		{ w = 320,  h = 240,  scale = 1.0,  expect_cols = 1 },
	}
	for _, res in ipairs(resolutions) do
		mock_scale = res.scale or 1.0
		mock_safe = { x = 0, y = 0, w = res.w, h = res.h }
		game.w, game.h = res.w, res.h
		local cs = CharacterSheet.new(boss)
		for _, tab in ipairs({ "general", "attack", "defence" }) do
			cs:switchTo(tab)
			check((tab == "attack" and res.w >= 640 and cs._mobile_col_count >= 4) or cs._mobile_col_count == res.expect_cols,
				("adaptive col count on %s at %dx%d dp=%.2f (got %s, expect %d)"):format(
					tab, res.w, res.h, mock_scale, tostring(cs._mobile_col_count), res.expect_cols))
			check(cs.c_desc.content_w == cs.iw,
				("zero horizontal overflow on %s at %dx%d (content_w=%d vs iw=%d)"):format(tab, res.w, res.h, cs.c_desc.content_w, cs.iw))
			cs.c_desc:touchScroll(0, -200)
			check(cs.c_desc.scroll_x == 0,
				("horizontal touchScroll stays locked at 0 on %s at %dx%d"):format(tab, res.w, res.h))
			-- Check every drawn string stays strictly inside its column bounds with zero overlap
			local col_xs = cs._mobile_col_xs or { 0 }
			local col_w = cs._mobile_col_w or cs.iw
			local col_by_x = {}
			for ci, cx in ipairs(col_xs) do col_by_x[cx] = ci end
			for _, ds in ipairs(drawn_strings) do
				local ci = col_by_x[ds.x]
				check(ci ~= nil, ("string x=%d aligns to a valid column at %dx%d (%s)"):format(ds.x, res.w, res.h, ds.text))
				local next_x = (ci and col_xs[ci + 1]) or cs.iw
				check(ds.x + ds.w <= ds.x + col_w and ds.x + ds.w <= next_x and ds.x + ds.w <= cs.iw,
					("col %s text stays inside bounds at %dx%d (%s: %d > %d / %d)"):format(
						tostring(ci), res.w, res.h, ds.text, ds.x + ds.w, ds.x + col_w, next_x))
			end
		end
	end
	mock_scale = 1.0
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400
end

-- =========================================================================
-- 3. Player General Tab (Playtime at Bottom) + Defence Tab (0 RNG Immunities!)
-- =========================================================================
do
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400
	rng_calls = 0
	canbe_calls = 0

	local cs_h = CharacterSheet.new(hero)
	cs_h:switchTo("general")
	local saw_adv = false
	for _, ds in ipairs(drawn_strings) do
		if ds.text:find("冒险统计", 1, true) or ds.text:find("Time playing", 1, true) then saw_adv = true end
	end
	check(saw_adv, "player mobile General tab includes adventure/playtime stats at bottom")

	local cs_b = CharacterSheet.new(boss)
	cs_b:switchTo("defence")
	check(rng_calls == 0 and canbe_calls == 0, "mobile Defence tab computes immunities with ZERO canBe()/rng.percent() calls")
	local saw_stun_100, saw_pin_100, saw_retal = false, false, false
	for _, ds in ipairs(drawn_strings) do
		if ds.text:find("震慑", 1, true) and ds.text:find("100%", 1, true) then saw_stun_100 = true end
		if ds.text:find("定身", 1, true) and ds.text:find("100%", 1, true) then saw_pin_100 = true end
		if ds.text:find("近战反伤", 1, true) or ds.text:find("30.0", 1, true) then saw_retal = true end
	end
	check(saw_stun_100 and saw_pin_100, "mobile Defence tab displays deterministic Stun 100% and levitation Pin 100%")
	check(saw_retal, "mobile Defence tab displays melee retaliation")
end

-- =========================================================================
-- Grid and read-only equipment inspection
do
	local cs = CharacterSheet.new(boss, "talents")
	check(not cs.ui_by_ui[cs.c_desc].hidden, "full width grid")
	for _, row in ipairs(cs.mobile_talent_rows) do
		if row.item then
			row.action()
			local detail = cs._mobile_tooltip_dialog._tooltip_text
			check(not row.item.cd_text and not detail:find("Full description") and not detail:find("CD"), "public metadata only")
		end
	end
	local sheet = CharacterSheet.new(hero, "talents")
	local seen
	for _, row in ipairs(sheet.mobile_talent_rows) do
		if row.item and row.item.id == "T_FLAME" then seen = row.text:find("6回",1,true) end
	end
	check(seen, "player cooldown")
	cs:switchTo("equipment")
	local ef = cs.mobile_equip_frame
	check(not ef.doll.drag_enable and #ef.doll.uis == 2, "real read-only doll")
	check(ef.desc.text:find("unidentified steel longsword",1,true) and not ef.desc.text:find("SPOILER"), "unknown item")
	local spot = ef.doll.uis[2]
	ef.doll:mouseEvent("left", 0, 0, 0, 0, spot.x+1, spot.y+1, "button")
	check(ef.doll.focus_ui == spot, "slot focus follows tap")
	check(ef.desc.text:find("Blight damage",1,true), "identified staff")
	check(not cs.b_mobile_equip_swap and not force_id_seen, "no switch or identification")
	local first, alternate = hero.inven[1][1], hero.inven[3][1]
	local bow = {
		isIdentified = function() return true end,
		getShortName = function() return "Ash Longbow" end,
		getDesc = function() return "Active weapon" end,
	}
	hero.inven[1][1], hero.off_weapon_slots = bow, true
	local preview = CharacterSheet.new(hero, "equipment")
	local text = preview.mobile_equip_frame.desc.text
	check(preview.equip_set == "off" and text:find("Ash Longbow", 1, true) and not text:find("Elm Longbow", 1, true), "wielded weapon while alternate is active")
	check(hero.off_weapon_slots and hero.inven[1][1] == bow and hero.inven[3][1] == alternate, "no inventory changes")
	hero.inven[1][1], hero.off_weapon_slots = first, nil
	local saved = boss.inven[1][1]
	boss.inven[1][1], boss.off_weapon_slots = bow, true
	cs:switchTo("general")
	check(cs._mobile_model.equipment[1].display_name:find("Ash Longbow", 1, true), "monster preview follows active hand")
	boss.inven[1][1], boss.off_weapon_slots = saved, nil
	preview:switchTo("equipment")
	local mounted = preview.mobile_equip_frame
	check(mounted.desc.text:find("unidentified steel longsword",1,true), "refresh main slot after inventory change")
	hero.inven[1][1] = nil
	preview:switchTo("general")
	preview:switchTo("equipment")
	check(not mounted.doll.uis[1].ui:getItem() and mounted.desc.text:find("Blight damage",1,true), "removed slot clears on return")
	hero.inven[1][1] = first
end

-- =========================================================================
-- 6. Desktop (isMobileUI() == false) 100% Zero Regression
-- =========================================================================
do
	config.settings.mobile_ui = false
	config.settings.locale = "en_US"
	mock_safe = { x = 0, y = 0, w = 1280, h = 800 }
	game.w, game.h = 1280, 800

	local cs_desk = CharacterSheet.new(hero)
	check(cs_desk.is_mobile == false, "desktop is_mobile == false")
	check(cs_desk.ui_by_ui[cs_desk.c_tut] ~= nil and cs_desk.ui_by_ui[cs_desk.c_playtime] ~= nil,
		"desktop preserves c_tut and c_playtime in uis")
	check(cs_desk.c_desc.scrollable == false, "desktop c_desc is not mobile-scrollable")
	check(cs_desk.mobile_talents_frame == nil and cs_desk.mobile_equip_frame == nil,
		"desktop creates zero mobile sub-frames")
	cs_desk:switchTo("attack")
	cs_desk:switchTo("defence")
	cs_desk:switchTo("talents")
	cs_desk:switchTo("equipment")
	check(cs_desk.mobile_talents_frame == nil and cs_desk.mobile_equip_frame == nil,
		"switching all desktop tabs never creates mobile sub-frames")
	check(cs_desk.ui_by_ui[cs_desk.equip_frame.c_doll] ~= nil and not cs_desk.ui_by_ui[cs_desk.equip_frame.c_doll].hidden,
		"desktop Equipment tab still uses EquipDoll")
end

-- =========================================================================
-- 7. Round 1 Production-Fidelity Regression Tests (R1-B2, R1-M1/M3, R2-M3/M4/M5, R1-N1, R2-N1/N2/N3)
-- =========================================================================
do
	config.settings.mobile_ui = true
	config.settings.locale = "zh_hans"
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400

	-- 7a. Batch 106b: Compact bottom sort-cycle button (visible ONLY on Talents tab; zero top sort row!)
	local cs_p = CharacterSheet.new(hero)
	for _, tab in ipairs({ "general", "attack", "defence", "equipment" }) do
		cs_p:switchTo(tab)
		check(cs_p.b_talents_sorting.hide == true and cs_p.ui_by_ui[cs_p.b_talents_sorting].hidden == true,
			"Batch 106b: bottom sort button stays hidden on " .. tab)
	end
	cs_p:switchTo("talents")
	check(cs_p.b_talents_sorting.hide == false and cs_p.ui_by_ui[cs_p.b_talents_sorting].hidden == false,
		"Batch 106b: bottom sort button visible on Talents tab")
	check(cs_p.b_talents_sorting.text == "排序: 类别", "Batch 106b: default sort button label is 排序: 类别")
	check(cs_p.mobile_talent_rows[1].heading, "category sort by default")
	check(drawn_strings[1] and drawn_strings[1].y == 0
		and not drawn_strings[1].text:find("类别", 1, true),
		"Batch 106b: top sort header row removed; grid starts at y=0")
	local expected_labels = { [1] = "排序: 类别", [2] = "排序: 主/被动", [3] = "排序: 名称" }
	local sort_ui = cs_p.ui_by_ui[cs_p.b_talents_sorting]
	local orig_sort_w = cs_p.b_talents_sorting.w
	for _, mode in ipairs({ 2, 3, 1 }) do
		cs_p.b_talents_sorting.mouse:delegate("left", sort_ui.x + 2, sort_ui.y + 2, nil, nil, nil, nil, "button")
		check(cs_p._mobile_talent_sort_mode == mode and config.settings.tome.mobile_charsheet_sort == mode,
			"Batch 106b: bottom sort button cycles to mode " .. mode)
		check(cs_p.b_talents_sorting.text == expected_labels[mode],
			"Batch 106b: button label updates to " .. expected_labels[mode])
		check(cs_p.b_talents_sorting.w == orig_sort_w,
			"Batch 106b: sort button width stays stable across mode cycle")
		if mode == 2 then
			local saw_heading = false
			local last_rank = 0
			for _, row in ipairs(cs_p.mobile_talent_rows) do
				if row.heading then saw_heading = true end
				if row.item then
					check(row.item._mode_rank >= last_rank, "Batch 106b: mode 2 preserves vanilla Instant/Activated/Sustained/Passive order")
					last_rank = row.item._mode_rank
				end
			end
			check(saw_heading, "Batch 106b: mode 2 renders activation mode headings")
		elseif mode == 3 then
			local prev
			for _, row in ipairs(cs_p.mobile_talent_rows) do
				check(not row.heading, "Batch 106b: mode 3 flat alphabetical list has zero headings")
				if prev and row.item then check(prev.name <= row.item.name, "Batch 106b: mode 3 ascending names") end
				prev = row.item
			end
		else
			check(cs_p.mobile_talent_rows[1].heading, "Batch 106b: mode 1 restores category headings")
		end
	end
	cs_p:switchTo("general")
	check(cs_p.b_talents_sorting.hide == true and cs_p.ui_by_ui[cs_p.b_talents_sorting].hidden == true,
		"Batch 106b: bottom sort button hides again when leaving Talents tab")

	-- 7c. R2-M5: innerDisplay() makes ZERO MobileMonsterInfo.buildModel() calls across 10 frames!
	local MobileMonsterInfo = require "mod.class.uiset.MobileMonsterInfo"
	local orig_buildModel = MobileMonsterInfo.buildModel
	local bm_calls = 0
	MobileMonsterInfo.buildModel = function(...)
		bm_calls = bm_calls + 1
		return orig_buildModel(...)
	end
	for frame = 1, 10 do
		hero.life = 700 + frame
		cs_p:innerDisplay(0, 0, 1)
	end
	MobileMonsterInfo.buildModel = orig_buildModel
	check(bm_calls == 0, "R2-M5: 10 consecutive innerDisplay() frames trigger 0 buildModel() calls (got " .. tostring(bm_calls) .. ")")
	hero.life = 720

	-- 7d. R2-M4: Grid and doll layout across (640x360, 800x400, 960x440, 1280x800) x dp(1.0, 1.5, 2.0) x (en_US, zh_hans)
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		for _, sc in ipairs({ 1.0, 1.5, 2.0 }) do
			mock_scale = sc
			for _, sz in ipairs({ { 320, 240 }, { 640, 360 }, { 800, 440 }, { 2400, 1080 }, { 960, 440 }, { 1280, 800 } }) do
				mock_safe = { x = 0, y = 0, w = sz[1], h = sz[2] }
				game.w, game.h = sz[1], sz[2]
				local cs_t = CharacterSheet.new(hero)
				local footer_top = (cs_t.iy or 0) + cs_t.ih - (cs_t._mobile_footer_h or 0)

				cs_t:switchTo("talents")
				check(cs_t.c_desc.content_w == cs_t.iw, "grid width")
				cs_t:switchTo("equipment")
				local ef = cs_t.mobile_equip_frame
				local l, r = cs_t.ui_by_ui[ef.doll], cs_t.ui_by_ui[ef.desc]
				check(l.x+ef.doll.w <= r.x or l.y+ef.doll.h <= r.y, "disjoint doll and description")
				check(l.y+ef.doll.h <= footer_top and r.y+ef.desc.h <= footer_top, "footer clear")
			end
		end
	end
	mock_scale = 1.0
	mock_safe = { x = 0, y = 0, w = 800, h = 400 }
	game.w, game.h = 800, 400

	-- 7e. R1-M1 (Terminal invalidation) & R1-M2 (All 7 live-map / coord / tile transitions + player unaffected)
	local function makeMonsterSession()
		local m = makeRichActor(false)
		m.x, m.y, m.dead = 5, 5, false
		local state = { seen = true, on_map = true, can_see = true }
		local lmap = setmetatable({
			seens = function(x, y) return state.seen end,
		}, {
			__call = function(_, x, y, layer)
				if layer == Map.ACTOR and state.on_map and not m.dead and m.x == x and m.y == y then
					return m
				end
				return nil
			end,
		})
		game.level = { map = lmap }
		hero.canSee = function() return state.can_see end
		local cs_m = CharacterSheet.new(m, nil, { tx = 5, ty = 5 })
		return cs_m, m, state, lmap
	end

	-- Transition 1: Actor dead -> invalidated
	do
		local cs_m, m = makeMonsterSession()
		cs_m:switchTo("talents")
		check(#cs_m.mobile_talent_rows > 0 and not cs_m._mobile_inspect_actor_lost, "R1-M2(1): live monster populates")
		m.dead = true
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil and not cs_m.mobile_talent_rows,
			"R1-M2(1): dead monster invalidates sheet")
	end

	-- Transition 2: Tile unseen -> invalidated
	do
		local cs_m, _, st = makeMonsterSession()
		cs_m:switchTo("equipment")
		st.seen = false
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil and cs_m.ui_by_ui[cs_m.mobile_equip_frame.doll].hidden,
			"R1-M2(2): unseen tile invalidates sheet")
	end

	-- Transition 3: Actor removed from map with coords retained -> invalidated
	do
		local cs_m, _, st = makeMonsterSession()
		st.on_map = false
		cs_m:switchTo("attack")
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil,
			"R1-M2(3): actor removed from map (coords retained) invalidates sheet")
	end

	-- Transition 4: Actor removed with coords cleared (x=nil, y=nil) -> invalidated
	do
		local cs_m, m = makeMonsterSession()
		m.x, m.y = nil, nil
		cs_m:switchTo("defence")
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil,
			"R1-M2(4): cleared actor coordinates fail closed and invalidate sheet")
	end

	-- Transition 5: Actor moved off inspected tile (5,5) -> (6,5) -> invalidated even if (6,5) is seen!
	do
		local cs_m, m = makeMonsterSession()
		cs_m:switchTo("talents")
		m.x, m.y = 6, 5
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil and not cs_m.mobile_talent_rows,
			"R1-M2(5): actor moving off inspected tile invalidates sheet")
	end

	-- Transition 6: game.level removed -> invalidated (never falls back to stale cached map!)
	do
		local cs_m = makeMonsterSession()
		cs_m:switchTo("equipment")
		game.level = nil
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil and cs_m.ui_by_ui[cs_m.mobile_equip_frame.doll].hidden,
			"R1-M2(6): missing game.level fails closed without using stale cached map")
	end

	-- Transition 7: Player-owned sheet completely unaffected even when game.level == nil and coords cleared
	do
		local prev_x, prev_y = hero.x, hero.y
		game.level = nil
		hero.x, hero.y = nil, nil
		check(cs_p:isMobileInspectedActorValid() == true,
			"R1-M2(7): player-owned sheet remains valid when game.level==nil / coords cleared")
		hero.x, hero.y = prev_x, prev_y
	end

	-- R1-M1: Terminal invalidation — lose visibility -> restore visibility + switch tabs -> lose again -> NEVER repopulates!
	do
		local cs_m, m, st = makeMonsterSession()
		cs_m:switchTo("talents")
		cs_m:switchTo("equipment")
		st.seen = false
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost and cs_m._mobile_model == nil and not cs_m.mobile_talent_rows and cs_m.ui_by_ui[cs_m.mobile_equip_frame.doll].hidden,
			"R1-M1: initial visibility loss invalidates sheet")
		-- Restore visibility and try every tab
		st.seen = true
		cs_m:switchTo("general")
		cs_m:switchTo("attack")
		cs_m:switchTo("defence")
		cs_m:switchTo("talents")
		cs_m:switchTo("equipment")
		-- Lose visibility again
		st.seen = false
		cs_m:innerDisplay(0, 0, 1)
		check(cs_m._mobile_inspect_actor_lost == true and cs_m._mobile_model == nil
			and not cs_m.mobile_talent_rows and cs_m.ui_by_ui[cs_m.mobile_equip_frame.doll].hidden,
			"R1-M1: invalidation is terminal across restore + tab switches + repeated visibility loss")
	end

	-- Restore default live map for remaining tests
	current_map_actor = boss
	game.level = { map = default_live_map }
	hero.canSee = function() return true end

	-- 7f. R2-N2: C SDL_Surface userdata with s:getSize() (no .w/.h) does NOT reallocate on tab switch
	local surf_allocs = 0
	local orig_newSurf = core.display.newSurface
	core.display.newSurface = function(w, h)
		surf_allocs = surf_allocs + 1
		return setmetatable({ _sw = w, _sh = h }, {
			__index = {
				getSize = function(self) return self._sw, self._sh end,
				erase = function() drawn_strings = {} end,
				glTexture = function(self) return makeMockTex(self._sw, self._sh), self._sw, self._sh end,
				updateTexture = function() end,
				drawColorStringBlended = function(self, font, str, x, y)
					local tw, th = font:size(str)
					drawn_strings[#drawn_strings + 1] = { text = str, x = x, y = y, w = tw, h = th }
					return nil, nil, nil, tw, th, x, y
				end,
			},
		})
	end
	local cs_sz = CharacterSheet.new(hero)
	local allocs_after_init = surf_allocs
	cs_sz:switchTo("attack")
	cs_sz:switchTo("defence")
	cs_sz:switchTo("general")
	core.display.newSurface = orig_newSurf
	check(surf_allocs == allocs_after_init,
		("R2-N2: s:getSize() prevents surface reallocation on tab switch (%d == %d)"):format(surf_allocs, allocs_after_init))

	-- 7g. R1-N1 & R2-N3: Actor without getName or quickSwitchWeapons
	local minimal_mon = makeRichActor(false)
	minimal_mon.getName = nil
	minimal_mon.quickSwitchWeapons = false
	current_map_actor = minimal_mon
	local cs_min = CharacterSheet.new(minimal_mon)
	cs_min:switchTo("equipment")
	check(not cs_min.b_mobile_equip_swap, "no swap control")

	-- 7h. R1-B2: Real production Combat:combatMentalResistRaw with active Curse of Nightmares on mobile CharacterSheet -> 0 RNG!
	local combat_src = assert(io.open("game/modules/tome/class/interface/Combat.lua", "r")):read("*a")
	local cmr_chunk = assert(combat_src:match("(function _M:combatMentalResistRaw%(.-function _M:combatMentalResist%(.-end)"))
	local cmt_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(cmr_chunk, "Combat_mentalResist")), cmt_env)()
	local cursed_mon = makeRichActor(false)
	cursed_mon.combat_mentalresist = 25
	cursed_mon.EFF_CURSE_OF_NIGHTMARES = "EFF_CURSE_OF_NIGHTMARES"
	cursed_mon.tempeffect_def.EFF_CURSE_OF_NIGHTMARES = { getVisionsReduction = function() return 20 end }
	cursed_mon.tmp.EFF_CURSE_OF_NIGHTMARES = { level = 4 }
	cursed_mon.getCun = function() return 20 end
	cursed_mon.getWil = function() return 20 end
	cursed_mon.getLck = function() return 50 end
	cursed_mon.rescaleCombatStats = function(_, v) return v end
	cursed_mon.combatMentalResistRaw = cmt_env._M.combatMentalResistRaw
	cursed_mon.combatMentalResist = cmt_env._M.combatMentalResist
	current_map_actor = cursed_mon
	rng_calls = 0
	local cs_cursed = CharacterSheet.new(cursed_mon)
	cs_cursed:switchTo("defence")
	check(rng_calls == 0, "R1-B2: mobile CharacterSheet with real Combat:combatMentalResist + Curse of Nightmares makes 0 RNG calls")

	-- 7i. Round 2 R1-B2: Production Object:getName() with isIdentified()==false and getUnidentifiedName()==nil NEVER leaks SECRET_ITEM on Equipment tab!
	local obj_src = assert(io.open("game/modules/tome/class/Object.lua", "r")):read("*a")
	local obj_gn_chunk = assert(obj_src:match("(function _M:getName%(t%).-end)\n\n%-%-%- Gets the short name of the object"))
	local obj_env = setmetatable({ _M = {} }, { __index = _G })
	setfenv(assert(loadstring(obj_gn_chunk, "Object_getName")), obj_env)()
	local secret_nil_obj = {
		name = "SECRET_ITEM",
		unided_name = nil,
		getNumber = function() return 1 end,
		isIdentified = function() return false end,
		getUnidentifiedName = function(s) return s.unided_name end,
		descAttribute = function(_, a) return a end,
		getName = obj_env._M.getName,
		getShortName = obj_env._M.getName,
		getDesc = function() error("must not call getDesc on unidentified item") end,
	}
	local eq_mon = makeRichActor(false)
	eq_mon.inven[1][1] = secret_nil_obj
	current_map_actor = eq_mon
	local cs_eq = CharacterSheet.new(eq_mon)
	cs_eq:switchTo("equipment")
	check(not cs_eq.mobile_equip_frame.desc.text:find("SECRET_ITEM", 1, true),
		"R2/R1-B2: CharacterSheet Equipment tab never leaks SECRET_ITEM when getUnidentifiedName()==nil")
	current_map_actor = boss
end

print(("mobile_character_sheet_80_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then real_os_exit(1) end
