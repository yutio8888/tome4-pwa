-- Batch 94. Reuse Batch 80's engine setup and draw recorder without running
-- its assertions twice. Keep using the real dialog, controls and inspect model.
local function read(path)
	local f = assert(io.open(path))
	local src = f:read("*a")
	f:close()
	return src
end

local setup = assert(read("tests/mobile_character_sheet_80_test.lua"):match("^(.-)%-%- 1%. Reclaimed Height"))
local h = assert(loadstring(setup .. [[
return {
	sheet = CharacterSheet, hero = hero, boss = boss, makeActor = makeRichActor,
	draws = function() return drawn_strings end,
	visible = function(v) current_map_actor = v and boss or nil end,
	checkSafety = function() assert(rng_calls == 0 and canbe_calls == 0 and not force_id_seen) end,
	resize = function(w, height, scale, fs)
		mock_safe.w, mock_safe.h, mock_scale = w, height, scale
		game.w, game.h, config.settings.font_scale = w, height, fs
		package.loaded["engine.FontPackage"].getFont = function()
			return "mock.ttf", math.ceil(16 * fs / 100)
		end
		font_mt.size = function(self, s) return math.ceil(utf8PxWidth(s) * fs / 100), self._h end
	end,
}
]], "Batch80Fixtures"))()

game.last_update = nil
local Sheet, hero, prev = h.sheet, h.hero, h.makeActor(true)
config.settings.locale = "en_US"
local function contains(s, value)
	assert(s:find(value, 1, true), "missing " .. value .. " in " .. s)
end

-- Execute the real Resource callbacks, including their compare_fields API.
local talents = require "engine.interface.ActorTalents"
for _, id in ipairs{"T_EQUILIBRIUM_POOL", "T_PARADOX_POOL", "T_MANA_POOL"} do talents[id] = id end
local resources = require "engine.interface.ActorResource"
dofile("game/modules/tome/data/resources.lua")
local defs = resources.resources_def
assert(defs.mana and defs.paradox and defs.equilibrium)
local methods = {}
local function loadMethod(source, name)
	local src = assert(source:match("(function _M:"..name.."%(.-\nend)"))
	setfenv(assert(loadstring(src)), setmetatable({_M=methods}, {__index=_G}))()
end
local actor = read("game/modules/tome/class/Actor.lua")
loadMethod(actor, "getCombatStats")
loadMethod(actor, "equilibriumChance")
loadMethod(read("game/engines/default/engine/Entity.lua"), "attr")

local function setupActor(a, current)
	a.attr = methods.attr
	a.resources_def = defs
	for _, r in ipairs(defs) do
		if r.talent then a.talents[r.talent] = 1 end
		for _, key in ipairs{r.getFunction, r.getMaxFunction, r.getMinFunction} do a[key] = resources[key] end
	end
	a.getWil = function() return 45 end
	a.equilibrium = current and 270 or 81
	a.equilibriumChance = methods.equilibriumChance
	a.getModifiedParadox = function() return 419 end
	a.paradox = 509
	a.paradoxFailChance = function() return current and 47 or 51 end
	a.mana, a.max_mana = 123, current and 789 or 733
	a.mana_regen, a.equilibrium_regen = current and 0 or 3.25, -1.75
	a.psionic_feedback_max, a.T_FEEDBACK_POOL = current and 117 or 100, "T_FEEDBACK_POOL"
	a.getMaxFeedback = function(self) return self.psionic_feedback_max end
	a.getFeedback = function() return 64 end
	a.getFeedbackDecay = function() return 2.5 end
	a.callTalent = function(self, id, key)
		if id == self.T_FEEDBACK_POOL and key == "getFeedbackRatio" then return 0.37 end
	end
	a.combat = {}
	a.inven[1] = {{identified=true, isIdentified=function() return true end, archery="bow", combat={crit_power=13}}}
	a.inven[2] = {}
	a.inven.QUIVER = {{archery_ammo="bow", combat={crit_power=current and 29 or 7, apr=2}}}
	a.getCombatStats = methods.getCombatStats
	a.getObjectCombat = function(_, obj) return obj.combat end
	a.combatAttackRanged = function() return current and 234 or 203 end
	a.combatDamage = function() return current and 748 or 716 end
	a.combatAPR = function() return current and 85 or 52 end
	a.combatCrit = function() return current and 74 or 40 end
	a.combatSpeed = function() return current and 1/1.35 or 1 end
	a.getOffHandMult = function() return 0.5 end
end
setupActor(hero, true)
setupActor(prev, false)
hero.descriptor = {sex="Female", subrace="Cornac", subclass="Wanderer", class_evolution="EvolutionTest"}
hero.descriptorDisplayName = function(self, k) return self.descriptor[k] end
hero.forbid_arcane, hero.faction, hero.randventurer_seed = 1, "zigur", "seed987"
hero.blood_life, hero.died_times, hero.easy_mode_lifes, hero.die_at = 1, {1,2}, 4, 19
hero.esp_all, hero.esp_range, hero.esp = 1, 17, {horror=1, demon=1}
hero.lite, hero.sight, hero.heightened_senses, hero.infravision, hero.see_traps = 7, 21, 16, 9, 81
hero.stealth, hero.inc_stealth, hero.invisible = 51, 11, 93
hero.inscriptions = {[1]="RUNE_1", [3]="INFUSION_3"}
hero.talents_def.T_RUNE_1, hero.talents_def.T_INFUSION_3 = {name="RuneTest"}, {name="InfusionTest"}
prev.max_life, prev.healing_factor, prev.sight = 826, 1.08, 8
prev.stats = {29,20,25,41,29,20}
prev.global_speed, prev.movement_speed, prev.combat_physspeed, prev.combat_spellspeed, prev.combat_mindspeed = .79,.92,.76,.95,.74
hero.spell_cooldown_reduction = .18
hero.inc_damage_actor_type, prev.inc_damage_actor_type = {giant=49}, {giant=11, dragon=53}
prev.inc_damage.FIRE, prev.resists_pen.FIRE = 4, 2
hero.ignore_direct_crits = 67
hero.resists_actor_type, hero.resists_cap_actor_type = {undead=46}, 89
prev.resists_actor_type, prev.resists_cap_actor_type = {undead=12, wyrm=54}, 80
hero.speed_resist, hero.speed_resist_cap = 1, 77
prev.combatFatigue = function() return 7 end
prev.silence_immune, hero.silence_immune = .75, 0
prev.resists.FIRE, prev.resists_cap.all = 14, 64
for i, key in ipairs{"Physicalpower", "Spellpower", "Mindpower", "SpellCrit", "MindCrit", "Armor", "ArmorHardiness",
	"Defense", "DefenseRanged", "CritReduction", "PhysicalResist", "SpellResist", "MentalResist"} do
	local value = hero["combat"..key]() + 10 + i
	prev["combat"..key] = function() return value end
end
Sheet.cs_player_dup = prev

local function draw(cs, tab)
	cs:switchTo(tab)
	local lines, ends = {}, {}
	for _, row in ipairs(h.draws()) do
		assert(not row.text:gsub("#[^#]+#", ""):find("#",1,true), row.text)
		for _, token in ipairs(row.text:toTString()) do
			assert(type(token) ~= "string" or not token:find("#",1,true), row.text)
		end
		assert(row.x >= 0 and row.x + row.w <= cs.c_desc.content_w, "horizontal overflow " .. row.text)
		assert(row.y + row.h <= cs.c_desc.content_h, "vertical overflow " .. row.text)
		assert(row.x >= (ends[row.y] or 0), "column overlap " .. row.text)
		ends[row.y] = row.x + row.w
		lines[#lines+1] = row.text
	end
	local raw = table.concat(lines):gsub("%s+", "")
	return raw:gsub("#[^#]+#", ""):lower(), raw
end

h.resize(1280,800,1,100)
local cs = Sheet.new(hero)
assert(cs.b_mobile_dump)
local general, g = draw(cs, "general")
do
	local key, copied = core.key
	core.key = {setClipboard = function(seed) copied = seed end}
	for _, row in ipairs(h.draws()) do
		if row.text:find("seed987", 1, true) then
			cs.c_desc.mouse:delegate("left", row.x+1+cs.c_desc.mouse.delegate_offset_x, row.y+1+cs.c_desc.mouse.delegate_offset_y, nil, nil, nil, nil, "button")
		end
	end
	core.key = key
	assert(copied == "seed987" and cs._mobile_tooltip_dialog)
	local tr = _G._t
	config.settings.locale = "zh_hans"
	local dict = {}
	local function ignore() end
	setfenv(assert(loadfile("game/modules/tome/data/locales/zh_hans.lua")), {
		locale=ignore, section=ignore, setFlag=ignore,
		t=function(key, value, context)
			if context == "talent category" or context == "talent type" or key == "Gold" or key == "Decay" then
				dict[(context or "") .. key] = value
			end
		end,
	})()
	_G._t = function(key, context)
		return dict[(context or "") .. key] or dict["calendar allied" .. key] or dict["calendar dwarf" .. key] or tr(key)
	end
	assert(_t("Gold") == "赤金月" and _t("Decay") == "霜至月")
	local original, regen = hero.getTalentTypeFrom, hero.life_regen
	hero.getTalentTypeFrom = function(_, tt) return {name=_t(tt:match("/(.+)$"), "talent type")} end
	hero.talents.T_LIGHT = 1
	hero.talents_def.T_LIGHT = {id="T_LIGHT", name="Glow#9", type={"celestial/light",1}, mode="activated", points=5}
	local grid = draw(cs, "talents")
	contains(grid, "天空/光系(1.30)")
	contains(grid, "glow91.3")
	assert(not grid:find("1/5", 1, true) and not grid:find("就绪") and not grid:find("celestial"))
	hero.talents.T_LIGHT, hero.talents_def.T_LIGHT, hero.getTalentTypeFrom = nil, nil, original
	hero.life_regen = .3
	local localized = draw(cs, "general")
	assert(localized:find("金币", 1, true) and not localized:find("赤金月", 1, true))
	assert(localized:find("反馈:64/117(+17)-2.5", 1, true) and not localized:find("霜至月", 1, true))
	contains(localized, "生命:720/1000(+174)+0.3")
	assert(not localized:find("/回合") and not localized:find("生命回复") and not localized:find("衰减"))
	assert(not localized:find("红外视觉") and not localized:find("生命回复%(基础") and not localized:find("+0.300",1,true))
	assert(not localized:find("1.runetest",1,true) and not localized:find("3.infusiontest",1,true))
	hero.life_regen = regen
	contains(draw(cs, "defence"), "近战反伤")
	cs.c_equipment:generate()
	assert(not cs.c_equipment.title:find("主用"))
	local massive = hero.hasMassiveArmor
	hero.hasMassiveArmor = function() return true end
	assert(hero:hasHeavyArmor())
	contains(draw(cs, "defence"), "板甲")
	config.settings.locale = "en_US"
	contains(draw(cs, "defence"), "massivearmor")
	hero.hasMassiveArmor = massive
	config.settings.locale, _G._t = "en_US", tr
end
local money = hero.money
hero.money = 42
contains(draw(cs, "general"), "gold:42life:")
hero.money = 555.25
contains(draw(cs, "general"), "gold:555.25life:")
hero.money = money
local attack, a = draw(cs, "attack")
local defence, d = draw(cs, "defence")
local function checkAll(s, values)
	for _, value in ipairs(values) do contains(s, value) end
end
checkAll(general, {
	"female", "cornac", "wanderer(evolutiontest)", "zigur", "seed987", "size:medium", "gold:1234.5life:",
	"720/1000(+174)", "dieat:+19", "123/789(+56max)", "(-3.25", "270(fail:25%(+15%)", "-1.75",
	"419/509(anom:47%(-4%)", "feedback:64/117(+17)-2.5", "37.0%", "life:720/1000(+174)+6.5", "(+12%)",
	"deaths:2", "bloodoflife", "livesleft:4", "lightradius:7", "sightrange:21(+13)", "heightenedsenses:16",
	"traps:81", "stealth:62", "seestealth:10", "invisibility:93", "seeinvisible:12", "telepathyrange:17",
	"esp:all", "esp:demon", "esp:horror", "inscriptions(2/3)", "runetest", "infusiontest",
	"(+21.0%)", "(+23.0%)", "(+24.0%)", "(+25.0%)", "(+26.0%)",
})
for i, n in ipairs(hero.stats) do contains(general, ("%d(+%d)/%d(+%d)"):format(n-4,i,n,i)) end
checkAll(g, {"#RED#+15%", "#LIGHT_GREEN#-4%", "#RED#-3.25"})
checkAll(attack, {
	"acc:234(+31)", "dmg:748(+32)", "apr:87(+33)", "crit:74%(+34%)", "critmult:227%(+22%)",
	"atkspeed:135%(+35%)", "physpower:42(-11)", "physcrit:74%(+34%)", "spellpower:68(-12)",
	"spellcrit:35%(-14%)", "spellcooldown:82%(-18%)", "mindpower:36(-13)", "mindcrit:18%(-15%)",
	"fire:+55%(+36%)", "dragon:0%(-53%)", "giant:+49%(+38%)", "fire:40%(+28%)",
})
contains(a, "#LIGHT_GREEN#-18%")
checkAll(defence, {
	"armor:32(-16)", "hardiness:55%(-17%)", "def:40(-18)", "r.def:38(-19)", "fatigue:12%(+5%)",
	"critreduction:15%(-20%)", "critshrugoff:67%(+67%)", "phys:44(-21)", "spell:58(-22)", "mental:39(-23)",
	"speedres:0%/77%(+7%)", "fire:65%(+41%)/70%(+6%)", "undead:46%(+34%)/89%(+9%)",
	"wyrm:0%(-54%)", "silence:0%(-75%)",
})
contains(d, "#RED#+5%")

-- Every digit, sign and decimal point must survive resizing. Compare the
-- rendered streams within each locale, with scaled mock font metrics.
-- Keep the displayed playtime identical across the layout matrix.
local realTime, fixedTime = os.time, os.time()
os.time = function() return fixedTime end
for _, locale in ipairs{"en_US", "zh_hans"} do
	config.settings.locale = locale
	local expected = {}
	for _, size in ipairs{{1280,800}, {320,240}, {640,360}, {800,440}, {1371,617,1.71}} do
		for _, fs in ipairs{100,140,170} do
			h.resize(size[1],size[2],size[3] or 1,fs)
			local sheet = Sheet.new(hero)
			for _, tab in ipairs{"general", "attack", "defence"} do
				local rendered = draw(sheet, tab)
				-- Column folding changes the reading order. Compare signed values as a multiset.
				local tokens = {}
				for n in rendered:gmatch("[+-]?%d+%.?%d*%%?") do tokens[#tokens+1] = n end
				table.sort(tokens)
				local numbers = table.concat(tokens, ",")
				expected[tab] = expected[tab] or numbers
				assert(numbers == expected[tab], ("%s %dx%d %s %d%%: %s vs %s"):format(
					tab, size[1], size[2], locale, fs, numbers, expected[tab]))
			end
		end
	end
end
os.time = realTime
config.settings.locale = "en_US"
h.resize(1280,800,1,100)
hero.talents.T_MANA_POOL = nil
contains(draw(cs, "general"), "mana:0/0(-733max)")
hero.talents.T_MANA_POOL = 1
-- Inline rates share the value's tap target, including comparison-only rates.
do
	h.resize(2400,1080,1,100)
	local sheet = Sheet.new(hero)
	sheet.TOOLTIP_LIFE, sheet.TOOLTIP_LIFE_REGEN, sheet.TOOLTIP_MANA = "Life info", "Recovery info", "Mana info"
	local plain, raw = draw(sheet, "general")
	assert(not plain:find("/turn") and not plain:find("liferegen:") and not plain:find("decay:"))
	checkAll(raw, {"#LIGHT_GREEN#-1.75#", "#LIGHT_RED#-2.5#"})
	local function tap(label, suffix)
		for _, row in ipairs(h.draws()) do
			if row.text:find(label, 1, true) then
				contains(row.text, suffix)
				local mouse = sheet.c_desc.mouse
				mouse:delegate("left", row.x+1+mouse.delegate_offset_x, row.y+1+mouse.delegate_offset_y, nil, nil, nil, nil, "button")
				local tip = sheet._mobile_tooltip_dialog._tooltip_text
				sheet:hideMobileTooltip()
				return tip
			end
		end
		error("Missing row " .. label)
	end
	checkAll(tap("Life:", "+6.5"), {"Life info", "Recovery info"})
	checkAll(tap("Mana:", "-3.25"), {"Mana info", "each turn"})
	local decay = hero.getFeedbackDecay
	hero.getFeedbackDecay, prev.getFeedbackDecay = function() return 0 end, function() return 0 end
	hero.life_regen, prev.life_regen = 0, 0
	checkAll(draw(sheet, "general"), {"life:720/1000(+174)[dieat:", "feedback:64/117(+17)gainfromdamagetaken:"})
	prev.life_regen = 2
	contains(draw(sheet, "general"), "life:720/1000(+174)0(-2)")
	hero.life_regen = -1.5
	plain, raw = draw(sheet, "general")
	contains(raw, "#LIGHT_RED#-1.5#")
	hero.life_regen, prev.life_regen = 6.5, 6.5
	hero.getFeedbackDecay, prev.getFeedbackDecay = decay, decay
	h.resize(1280,800,1,100)
end
-- Exercise both snapshots with the production temporary psionic increment.
local function checkFocus(initial, fail)
	local observed, originalDamage = {}, {}
	local focus = {crit_power=17}
	for _, who in ipairs{hero, prev} do
		who.INVEN_PSIONIC_FOCUS = 99
		who.inven[99] = {{combat=focus}}
		who.psi_focus_combat = 1
		who.use_psi_combat = initial
		originalDamage[who] = who.combatDamage
		who.combatDamage = function(self, mean, ...)
			if mean and mean.crit_power == focus.crit_power then
				assert(self ~= who and mean ~= focus)
				observed[who] = rawget(self, "use_psi_combat")
				if fail then error("Injected psionic damage failure") end
			end
			return originalDamage[who](self, mean, ...)
		end
	end
	local rendered = draw(cs, "attack")
	for _, who in ipairs{hero, prev} do
		assert(observed[who] == (initial or 0) + 1, "psionic calculation was not reached")
		assert(rawget(who, "use_psi_combat") == initial, "psionic state leaked from Attack")
		who.combatDamage = originalDamage[who]
		who.inven[99], who.psi_focus_combat, who.use_psi_combat = nil, nil, nil
	end
	assert(not rendered:find("psionicfocus1"))
	assert((rendered:find("psionicfocus", 1, true) ~= nil) == not fail)
end
checkFocus(nil, false)
checkFocus(3, false)
checkFocus(nil, true)
checkFocus(3, true)

local weapon = hero.inven[1][1]
weapon.archery, weapon.double_weapon = nil, true
weapon.slot_forbid, weapon.combat.talented = "OFFHAND", "staff"
prev.inven[1][2] = {slot_forbid="OFFHAND", combat={talented="axe"}, isIdentified=function() return true end}
prev.inven[1][3] = {slot_forbid="OFFHAND", combat={talented="secret"}, isIdentified=function() error("unknown") end}
local oldStats = prev.getCombatStats
prev.getCombatStats = function(self, ...)
	local stats = oldStats(self, ...)
	if stats then stats.talented = nil end
	return stats
end
local headers = draw(cs, "attack")
checkAll(headers, {"mainhand(two-handed,staff)", "mainhand2(two-handed,axe)(removed)", "mainhand3(removed)"})
assert(not headers:find("secret"))
prev.inven[1][2], prev.inven[1][3], prev.getCombatStats = nil, nil, oldStats
local dual = draw(cs, "attack")
contains(dual, "offhand-dualweapon")
assert(not dual:find("offhand%-dualweapon1"))
contains(dual, "374")
hero.disarmed = 1
hero.inven[2][1] = weapon
contains(draw(cs, "attack"), "disabled")

local function addTalents(who)
	for _, id in ipairs{"T_ATTACK", "T_MANA_POOL", "T_HIDDEN", "T_NEVER"} do
		who.talents[id] = 1
		who.talents_def[id] = {id=id, name=id, mode="activated", type={"spell/fire",1},
			hide=id == "T_NEVER" and "always" or id == "T_HIDDEN"}
	end
end
addTalents(hero)
addTalents(h.boss)
local function inspectTalents(sheet, player)
	sheet:switchTo("talents")
	local seen = {}
	for _, row in ipairs(sheet.mobile_talent_rows) do
		if row.item then
			seen[row.item.id] = true
			sheet:updateMobileTalentDesc(row)
			if player then
				local tip = sheet._mobile_tooltip_dialog._tooltip_text
				if row.item.is_prodigy or row.item.is_inscription then
					assert(not tip:find("×", 1, true), "special talent should omit mastery: " .. tip)
				else
					contains(tip, "×1.30")
				end
			end
		end
	end
	assert(not seen.T_NEVER and seen.T_FLAME)
	for _, id in ipairs{"T_ATTACK", "T_MANA_POOL", "T_HIDDEN"} do assert((seen[id] or false) == player, id) end
end
inspectTalents(cs, true)
local cd_reads = 0
h.boss.player = true
assert(not Sheet.new(h.boss).b_mobile_dump)
h.boss.player = false
h.boss.talents_cd = setmetatable({}, {__index=function() cd_reads = cd_reads + 1 return 919 end})
local enemy = Sheet.new(h.boss)
h.boss.reactionToward = function() return -1 end
inspectTalents(enemy, false)
h.boss.reactionToward = function() return 0 end
inspectTalents(enemy, false)
assert(cd_reads == 0)
-- Verified membership returns the party record. It grants inspected rows,
-- never player counters or a bypass around map occupancy.
local ally = h.boss
setupActor(ally, true)
ally.mana, ally.stats[1] = 88, 52
ally.died_times, ally.randventurer_seed, ally.easy_mode_lifes = {1}, "private", 2
ally.inscriptions = {"RUNE_1", "RUNE_2"}
ally.reactionToward = function() return -100 end
-- ActorInscriptions learns a distinct talent for each installed slot.
for _, name in ipairs(ally.inscriptions) do
	local id = "T_" .. name
	ally[id], ally.talents[id] = id, 1
	ally.talents_def[id] = {id=id, name="Ward", mode="activated", type={"inscriptions/runes",1}}
end
local tips = {}
enemy.mouseTooltip = function(_, tip) tips[tostring(tip)] = true end
hero.talents.T_RUNE_1 = 1
hero.talents_def.T_RUNE_1 = {id="T_RUNE_1", name="RuneTest", mode="activated", type={"inscriptions/runes",1}}
local heroTips = {}
cs.mouseTooltip = function(_, tip) heroTips[tostring(tip)] = true end
draw(cs, "general")
assert(heroTips["Full description for RuneTest"] and heroTips["Full description for Bone Shield"])
local privateReads = 0
local defaultDescription = ally.getTalentFullDescription
ally.getTalentFullDescription = function(self, talent)
	if talent.id == "T_RUNE_1" or talent.id == "T_RUNE_2" or talent.id == "T_BONE_SHIELD" then
		privateReads = privateReads + 1
		if self ~= ally then
			self.talents[talent.id] = 999
			self.turn_procs.test = true
			return tstring{"installed " .. talent.id .. " " .. self.mana}
		end
	end
	return defaultDescription(self, talent)
end
game.party = {}
for _, lookup in ipairs{function() return false end, function() error("party unavailable") end} do
	game.party.hasMember = lookup
	local hostile = draw(enemy, "general")
	checkAll(hostile, {"keytalents", "ward", "boneshield"})
	assert(not hostile:find("1.ward", 1, true) and tips.Ward)
	enemy:switchTo("talents")
	local checked = 0
	for _, row in ipairs(enemy.mobile_talent_rows) do
		local item = row.item
		if item and (item.is_inscription or item.is_active) then
			enemy:updateMobileTalentDesc(row)
			checked = checked + 1
		end
	end
	assert(checked == 3 and privateReads == 0 and cd_reads == 0)
end
game.party.hasMember = function(_, a) return a == ally and {} end
tips = {}
-- Use a registered effect as in game. Lua 5.1 cannot inspect the bytecode of
-- an unregistered callback, and must not run it to find out what it returns.
local inspected
do
	local old = package.loaded["engine.interface.ActorTemporaryEffects"]
	local effects = {tempeffect_def=ally.tempeffect_def}
	local burn = effects.tempeffect_def.EFF_BURNING
	local original = burn.long_desc
	burn.name, burn.id = "BURNING", "EFF_BURNING"
	burn.long_desc = setfenv(assert(loadstring('return "Burns for 40 fire damage."', "@/data/timed_effects/physical.lua")), {TemporaryEffects=effects})
	package.loaded["engine.interface.ActorTemporaryEffects"] = effects
	inspected = draw(enemy, "general")
	package.loaded["engine.interface.ActorTemporaryEffects"] = old
	burn.name, burn.id, burn.long_desc = nil, nil, original
end
checkAll(inspected, {"48/52", "88/789", "wardward"})
for _, key in ipairs{"private","deaths","livesleft","adventurestats","gold:","exp:"} do assert(not inspected:find(key)) end
for _, id in ipairs{"T_RUNE_1","T_RUNE_2","T_BONE_SHIELD"} do
	assert(tips["installed " .. id .. " 88"], id)
	assert(ally.talents[id] ~= 999)
end
assert(tips["Burns for 40 fire damage."] and not (ally.turn_procs and ally.turn_procs.test))
assert(cd_reads == 0)
enemy:showMobileTooltip("Visibility probe")
local popup = assert(enemy._mobile_tooltip_dialog)
local unregister, closed = game.unregisterDialog
game.unregisterDialog = function(_, d) closed = d end
h.visible(false)
enemy:innerDisplay(0, 0, 1)
assert(closed == popup and not enemy._mobile_tooltip_dialog)
game.unregisterDialog = unregister
enemy:switchTo("defence")
h.visible(true)
enemy:switchTo("general")
assert(enemy._mobile_inspect_actor_lost and not enemy._mobile_model and not enemy:isMobileInspectedActorValid())
game.party = nil

-- High-scale talent rows retain full names across wrapped lines.
do
	local before, tr = game.player, _G._t
	local p = h.makeActor(true)
	game.player = p
	p.talents.T_READY = 5
	p.talents_def.T_READY = {id="T_READY", mode="activated", type={"spell/fire",1}}
	p.talents_cd.T_FLAME = 123
	local info = require "mod.class.uiset.MobileMonsterInfo"
	for _, locale in ipairs{"en_US", "zh_hans"} do
		config.settings.locale = locale
		local zh = locale == "zh_hans"
		_G._t = function(key, ...) if zh and key == "Ready" then return "准备完成" end return tr(key, ...) end
		p.talents_def.T_READY.name = (zh and "烈焰风暴" or "Firestorm"):rep(10)
		for _, size in ipairs{{640,360,100}, {640,360,150}, {640,360,200}, {800,440,100}, {800,440,150}, {800,440,200},
			{1200,540,100}, {1200,540,150}, {1200,540,200}, {460,320,150}, {460,320,200}, {320,240,200}} do
			h.resize(size[1], size[2], 1, size[3])
			local sheet = Sheet.new(p, "talents")
			for mode = 1, 3 do
				sheet._mobile_talent_sort_mode = mode
				local text = draw(sheet, "talents")
				assert(sheet._mobile_col_count == (size[1] >= 850 and 4 or size[1] >= 640 and 3 or size[1] >= 400 and 2 or 1))
				assert(not text:find("ready",1,true) and not text:find("就绪",1,true))
				local seen = {}
				for _, row in ipairs(sheet.mobile_talent_rows) do
					if row.item then seen[row.item.id] = row.item end
				end
				assert(not seen.T_READY.cd_text and seen.T_FLAME.cd_text and seen.T_BONE_SHIELD.is_active)
				contains(text, zh and "烈焰风暴" or "firestorm")
			end
		end
	end
	game.player, config.settings.locale, _G._t = before, "en_US", tr
end

-- Exercise the real Tab, EquipDollFrame and Textzone callbacks.
do
	local before = game.player
	local p = h.makeActor(true)
	game.player = p
	p.talents_def.T_FLAME.name = ("Blazing "):rep(50)
	local nested = { n = 1 }
	p.turn_procs = { nested = nested }
	local calls, fail = 0, false
	p.getTalentFullDescription = function(self, t)
		calls = calls + 1
		self.talents[t.id] = 999
		self.turn_procs.nested.n = 0
		if fail then error("description failure") end
		return "Isolated description"
	end
	local info = require "mod.class.uiset.MobileMonsterInfo"
	local checks = 0
	p.talents_def.T_FLAME.no_energy = function(view, t)
		checks = checks + 1
		local level = view.talents[t.id]
		view.talents[t.id], t.name = 0, "changed"
		return level >= 5
	end
	for level = 4, 5 do
		p.talents.T_FLAME = level
		for _, talent in ipairs(info.extractTalents(p, p, true).list) do
			if talent.id == "T_FLAME" then assert(talent.is_instant == (level == 5)) end
		end
		assert(p.talents.T_FLAME == level and p.talents_def.T_FLAME.name ~= "changed")
	end
	info.extractTalents(p, before, true)
	assert(checks == 2)
	local host = p.inven[2][1]
	host.tinker = {
		isIdentified=function() return true end,
		getShortName=function() return "Coil" end,
		getDesc=function() return "Coil details" end,
	}
	for _, w in ipairs{379,380,381,639,640,641,2400} do
		h.resize(w, w == 2400 and 1080 or 440, 1, 100)
		local s = Sheet.new(p, "defense")
		assert(s.last_tab == "defence" and s.c_defence.selected)
		if w ~= 2400 then s.iw = w end
		s:switchTo("talents")
		local flame, lich
		for _, row in ipairs(s.mobile_talent_rows) do
			if row.item and row.item.id == "T_FLAME" then flame = row end
			if row.item and row.item.id == "T_LICH" then lich = row end
		end
		contains(flame.text, "6.5 [6t]")
		assert(not flame.text:find("/", 1, true))
		local last = calls
		flame.action()
		assert(calls == last + 1 and p.talents.T_FLAME == 5 and nested.n == 1)
		contains(s._mobile_tooltip_dialog._tooltip_text, "Isolated description")
		fail = true
		lich.action()
		assert(calls == last + 2 and p.talents.T_LICH == 1 and nested.n == 1)
		fail = false
		s.c_equipment:select()
		local ef = s.mobile_equip_frame
		ef.doll.uis[2].ui:onUse("left","button")
		contains(ef.desc.text, "Coil details")
		s.c_equipment:select()
		assert(s.equip_set == "main" and p.inven[2][1] == host and not p.off_weapon_slots)
	end
	game.player = before
	h.checkSafety()
end

-- Batch 102a: Adaptive 4-col / 2-col / 1-col desktop-parity layout, column placement,
-- Steam power support, empty-section headers, tooltip hit rects, and '#' markup parity.
do
	config.settings.mobile_ui = true
	config.settings.locale = "en_US"
	local orig_player = game.player
	local p102 = h.makeActor(true)
	local p102_prev = h.makeActor(true)
	setupActor(p102, true)
	setupActor(p102_prev, false)
	game.player = p102
	p102_prev.combat_spellspeed, p102_prev.combat_mindspeed = 0.95, 0.74
	p102_prev.global_speed, p102_prev.movement_speed = 0.79, 0.92
	p102.inc_damage_actor_type = { giant = 49 }
	p102.combatSteampower = function() return 54 end
	p102.combatSteamCrit = function() return 27 end
	p102.combatSteamSpeed = function() return 1 / 1.15 end
	p102_prev.combatSteampower = function() return 40 end
	p102_prev.combatSteamCrit = function() return 20 end
	p102_prev.combatSteamSpeed = function() return 1.0 end
	Sheet.cs_player_dup = p102_prev

	local function drawByCol(sheet, tab)
		local rects = {}
		local orig_tt = sheet.mouseTooltip
		sheet.mouseTooltip = function(self, tip, r1, r2, r3, w, hh, x, y)
			rects[#rects + 1] = { tip = tip, x = x, y = y, w = w, h = hh }
			return orig_tt(self, tip, r1, r2, r3, w, hh, x, y)
		end
		sheet:switchTo(tab)
		sheet.mouseTooltip = orig_tt

		local col_xs = sheet._mobile_col_xs
		local col_w = sheet._mobile_col_w
		local col_by_x = {}
		local by_col = {}
		for ci, cx in ipairs(col_xs) do
			col_by_x[cx] = ci
			by_col[ci] = {}
		end
		local ends = {}
		for _, row in ipairs(h.draws()) do
			local ci = assert(col_by_x[row.x], ("unexpected x=%d on %s"):format(row.x, tab))
			local next_x = col_xs[ci + 1] or sheet.iw
			assert(row.x >= 0 and row.x + row.w <= row.x + col_w and row.x + row.w <= next_x and row.x + row.w <= sheet.iw,
				("col %d overflow on %s: %s"):format(ci, tab, row.text))
			assert(row.y + row.h <= sheet.c_desc.content_h, "vertical overflow " .. row.text)
			assert(row.x >= (ends[row.y] or 0), "column overlap " .. row.text)
			ends[row.y] = row.x + row.w
			-- Verify zero stray '#' remains after stripping valid #TAG# markup
			local stripped = row.text:gsub("#[^#]+#", "")
			assert(not stripped:find("#", 1, true), "stray '#' in rendered line: " .. row.text)
			by_col[ci][#by_col[ci] + 1] = stripped
		end
		for _, r in ipairs(rects) do
			local ci = assert(col_by_x[r.x], ("tooltip rect x=%d not aligned to col"):format(r.x))
			local next_x = col_xs[ci + 1] or sheet.iw
			assert(r.w > 0 and r.h > 0 and r.x + r.w <= r.x + col_w and r.x + r.w <= next_x,
				("tooltip rect overflow col %d on %s"):format(ci, tab))
		end
		local joined = {}
		for ci = 1, #col_xs do
			joined[ci] = table.concat(by_col[ci], "\n"):gsub("%s+", ""):lower()
		end
		return joined
	end

	-- Adaptive column count matrix across 4-col, 2-col, and 1-col breakpoints
	local layouts = {
		{ 2400, 1080, 1.71, 4 },
		{ 1371, 617,  1.71, 4 },
		{ 1280, 800,  1.0,  4 },
		{ 800,  440,  1.0,  4 },
		{ 640,  360,  1.0,  2 },
		{ 320,  240,  1.0,  1 },
	}
	for _, cfg in ipairs(layouts) do
		h.resize(cfg[1], cfg[2], cfg[3], 100)
		local s = Sheet.new(p102)
		for _, tab in ipairs{"general", "attack", "defence"} do
			local cols = drawByCol(s, tab)
			assert(tab == "attack" and cfg[1] >= 640 and (#cols == 4 or #cols == 5) or s._mobile_col_count == cfg[4] and #cols == cfg[4],
				("%s at %dx%d dp=%.2f expected %d cols, got %d"):format(tab, cfg[1], cfg[2], cfg[3], cfg[4], s._mobile_col_count))
		end
	end

	-- Verify exact 4-column desktop-parity content placement at 2400x1080 @ dp=1.71
	h.resize(2400, 1080, 1.71, 100)
	local s4 = Sheet.new(p102)
	for _, w in ipairs{379,380,381,639,640,641} do
		local saved = s4.iw
		s4.iw = math.floor(util.dp(w))
		for _, tab in ipairs{"general","attack","defence"} do
			local count = #drawByCol(s4, tab)
			if tab == "attack" then assert(count == 4 or count == 5)
			else assert(count == (w >= 640 and 4 or w >= 380 and 2 or 1)) end
		end
		s4.iw = saved
	end
	local tips = {"SPEED_GLOBAL","SPEED_MOVEMENT","SPEED_ATTACK","SPEED_SPELL","SPEED_MENTAL",
		"PHYSICAL_CRIT","SPELL_SPEED","MIND_SPEED","INC_DAMAGE_ALL","RESISTS_PEN_ALL"}
	for _, k in ipairs(tips) do s4["TOOLTIP_" .. k] = k end
	local seen, original = {}, s4.mouseTooltip
	s4.mouseTooltip = function(self, tip, ...)
		seen[tip] = true
		return original(self, tip, ...)
	end
	local save_speed = p102_prev.global_speed
	p102_prev.global_speed = 1.0001
	assert(not drawByCol(s4, "general")[2]:find("global:100.0%%%(%-0.0%%%)"))
	p102_prev.global_speed = save_speed
	local atk4 = drawByCol(s4, "attack")
	checkAll(atk4[1], { "mainhand", "acc:234(+31)", "dmg:748(+32)", "apr:87(+33)", "atkspeed:135%(+35%)" })
	checkAll(atk4[2], {
		"physical", "physpower:42", "physcrit:74%",
		"magical", "spellpower:68", "spellcrit:35%", "spellspeed:120.0%(+25.0%)", "spellcooldown:",
		"mental", "mindpower:36", "mindcrit:18%", "mindspeed:100.0%(+26.0%)",
		"steam", "steampower:54(+14)", "steamcrit:27%(+7%)", "steamspeed:115.0%(+15.0%)",

	})
	checkAll(atk4[3], { "global:100.0%(+21.0%)", "movement:115.0%(+23.0%)",  "damagemodifiers", "critmult:185%", "alldamage:15%", "fire:+55%", "vsgiant:+49%" })
	checkAll(atk4[4], { "damagepenetration", "all:10%", "fire:40%", "additionalmeleedamage", "fire:24", "additionalrangeddamage", "cold:18" })

	for i = 1, 80 do
		p102.inc_damage["element"..i], p102.resists_pen["element"..i] = i, i
	end
	local heavy = drawByCol(s4, "attack")
	assert(#heavy == 5)
	checkAll(heavy[5], {"on-hit", "additionalmeleedamage", "additionalrangeddamage"})
	contains(heavy[3], "element80")
	contains(heavy[4], "element80")
	for i = 1, 80 do
		p102.inc_damage["element"..i], p102.resists_pen["element"..i] = nil, nil
	end
	local gen4 = drawByCol(s4, "general")
	assert(s4.c_desc.content_h == s4._mobile_desc_h)
	checkAll(gen4[1], { "character&resources", "life:720/1000", "healmod:120%" })
	checkAll(gen4[2], { "speeds", "global:100.0%" })
	checkAll(gen4[3], { "stats(base/cur)", "strength:", "inscriptions(0/3)" })
	checkAll(gen4[4], { "activeeffects", "adventurestats", "senses&stealth", "seestealth:10.0" })

	for _, k in ipairs(tips) do assert(seen[k], k) end
	s4.mouseTooltip = original
	local def4 = drawByCol(s4, "defence")
	checkAll(def4[1], { "armor:32", "hardiness:55%", "saves", "phys:44", "spell:58", "mental:39" })
	checkAll(def4[2], { "resistances(cur/cap)", "all:10%/70%", "fire:65%/70%" })
	checkAll(def4[4], { "damageaffinities", "fire:15%", "flatarmor", "physical:12", "meleeretaliation", "darkness:30" })
	checkAll(def4[3], { "statusimmunities", "pin:100%", "stun:100%", "silence:75%" })

	do
		local current, previous = h.makeActor(true), h.makeActor(true)
		game.player, Sheet.cs_player_dup = current, previous
		current.damage_affinity, previous.damage_affinity = {all=10, COLD=-21}, {all=10, FIRE=5}
		current.flat_damage_armor, previous.flat_damage_armor = {all=-4, FIRE=-7}, {all=-4, PHYSICAL=8}
		current.resists.absolute, previous.resists.absolute, current.speed_resist = 20.25, 20.5, 1
		current.combatPhysicalResist = function() return 43.99 end
		current.negative_status_effect_immune, current.mental_negative_status_effect_immune = .1, .25
		current.on_melee_hit = {ITEM_LIGHT_BLIND=25, DARKNESS={dam=-12}}
		local sheet = Sheet.new(current)
		local seen = {}
		local tips = {"ARMOR_HARDINESS", "PHYS_SAVE", "SPELL_SAVE", "MENTAL_SAVE", "AFFINITY_ALL",
			"RESIST_ABSOLUTE", "RESIST_SPEED", "ON_HIT_DAMAGE", "STUN_IMMUNE", "NEGATIVE_MENTAL_STATUS_IMMUNE"}
		for _, key in ipairs(tips) do sheet["TOOLTIP_" .. key] = key end
		sheet.mouseTooltip = function(_, tip) if tip then seen[tip] = true end end
		local defence = drawByCol(sheet, "defence")
		for _, key in ipairs(tips) do assert(seen[key], "missing defence tooltip " .. key) end
		contains(defence[1], "phys:43(")
		contains(defence[2], "absolute:20%(-1%)")
		checkAll(defence[3], {"allstatus:10%", "mentalstatus:25%"})
		checkAll(defence[4], {"cold:-11%(-21%)", "fire:10%(-5%)", "physical:-4(-8)", "fire:-11(-7)", "25%(+25%)chancetoblind", "darkness:-12"})
		local markup = {}
		for _, row in ipairs(h.draws()) do markup[#markup+1] = row.text end
		checkAll(table.concat(markup), {"#SALMON#Absolute", "#SALMON#Speed Res", "#GOLD#All Status", "#ORANGE#Mental Status"})
		for _, snapshot in ipairs{current, previous} do
			snapshot.damage_affinity, snapshot.flat_damage_armor, snapshot.on_melee_hit = {}, {}, {}
		end
		current.combatArmor = function() return 11.52 end
		current.combatArmorHardiness = function() return 62.33 end
		current.combatCritReduction = function() return 7.45 end
		local sparse = drawByCol(sheet, "defence")
		checkAll(sparse[1], {"armor:12(", "hardiness:62%", "critreduction:7%"})
		contains(sparse[4], "meleeretaliationnone")
		previous.on_melee_hit = {FIRE=25}
		contains(drawByCol(sheet, "defence")[4], "meleeretaliationfire:0(-25)")
		previous.on_melee_hit = {}
		contains(sparse[3], "allstatus")
		contains(sparse[4], "specificimmunities")
		contains(sparse[4], "stun:100%")
		for _, snapshot in ipairs{current, previous} do
			snapshot.negative_status_effect_immune, snapshot.mental_negative_status_effect_immune = nil, nil
			snapshot.stun_immune, snapshot.silence_immune, snapshot.levitation = nil, nil, nil
		end
		local minimal = drawByCol(sheet, "defence")
		contains(minimal[3], "saves")
		checkAll(minimal[4], {"typedresistances", "fire:65%/70%", "cold:"})
		game.player, Sheet.cs_player_dup = p102, p102_prev
	end

	-- 2-col merges Col 1+3 left and Col 2+4 right cleanly (600x360)
	h.resize(600, 360, 1.0, 100)
	local s2 = Sheet.new(p102)
	local atk2 = drawByCol(s2, "attack")
	assert(#atk2 == 2)
	checkAll(atk2[1], { "mainhand", "damagemodifiers" })
	checkAll(atk2[2], { "spellspeed:120.0%", "mindspeed:100.0%", "damagepenetration", "additionalmeleedamage" })

	-- 1-col merges Col 1+2+3+4 vertically (320x240)
	h.resize(320, 240, 1.0, 100)
	local s1 = Sheet.new(p102)
	local atk1 = drawByCol(s1, "attack")
	assert(#atk1 == 1)
	checkAll(atk1[1], { "mainhand", "spellspeed:120.0%", "damagemodifiers", "damagepenetration" })

	-- Empty damage modifiers & empty penetration still populate Col 3 and Col 4 headers!
	h.resize(1280, 800, 1.0, 100)
	Sheet.cs_player_dup = nil
	local bare = h.makeActor(true)
	bare.inc_damage, bare.inc_damage_actor_type, bare.resists_pen = {}, {}, {}
	bare.melee_project, bare.ranged_project = {}, {}
	game.player = bare
	bare.inc_damage.LIGHT = 18
	for _, size in ipairs{{640,360}, {800,440}, {1200,540}} do
		for _, scale in ipairs{100,150,200} do
			h.resize(size[1],size[2],1,scale)
			local early = Sheet.new(bare)
			local cols = drawByCol(early, "attack")
			assert(#cols == 4)
			contains(cols[3], "light:+18%")
		end
	end
	for i=1,40 do
		bare.inc_damage["element"..i], bare.resists_pen["element"..i] = i,i
	end
	for _, w in ipairs{640,800,1200} do
		h.resize(w,440,1,100)
		local late = Sheet.new(bare)
		local split = drawByCol(late, "attack")
		if w == 640 then assert(#split == 4)
		else assert(#split == 5 and split[5]:find("element40",1,true)) end
		bare.melee_project.FIRE = 32
		local with_project = drawByCol(late, "attack")
		if w == 640 then assert(#with_project == 4)
		else
			assert(#with_project == 5 and late._mobile_col_w >= 138)
			checkAll(with_project[5], {"on-hit","fire:32"})
		end
		bare.melee_project.FIRE = nil
	end
	bare.inc_damage, bare.resists_pen = {}, {}
	h.resize(1280,800,1,100)
	local s_bare = Sheet.new(bare)
	local bare_atk = drawByCol(s_bare, "attack")
	assert(#bare_atk == 4)
	checkAll(bare_atk[1], {"mainhand", "acc:48"})
	checkAll(bare_atk[2], {"offhand", "dmg:95"})
	assert(not bare_atk[1]:find("mainhand1") and not bare_atk[2]:find("offhand1"))
	bare.inven[1][2], bare.inven[2][2] = bare.inven[1][1], bare.inven[2][1]
	checkAll(draw(s_bare, "attack"), {"mainhand1", "mainhand2", "offhand1", "offhand2"})
	bare.inven[1][2] = nil
	checkAll(bare_atk[3], {"physical", "magical", "mental"})
	checkAll(bare_atk[4], {"damagemodifiers", "critmult:185%", "global:100.0%", "damagepenetration", "none"})
	bare.inven[2] = {}
	bare_atk = drawByCol(s_bare, "attack")
	checkAll(bare_atk[2], {"physical", "magical"})
	checkAll(bare_atk[3], {"mental", "global:100.0%"})
	checkAll(bare_atk[4], {"damagemodifiers", "damagepenetration"})
	local prior = h.makeActor(true)
	prior.inc_damage, prior.resists_pen, prior.ranged_project = {}, {}, {}
	Sheet.cs_player_dup = prior
	local lost = drawByCol(s_bare, "attack")
	checkAll(lost[4], {"additionalmeleedamage","fire:0(-24)"})
	Sheet.cs_player_dup = nil
	game.player = orig_player
end

-- Exercise Dialog's real resize and safe-area reclamp on a mounted doll.
do
	h.resize(1000,540,1,100)
	local sheet = Sheet.new(game.player, "equipment")
	local count = #sheet.uis
	local function bounds(stacked)
		local ef = assert(sheet.mobile_equip_frame)
		local l, r = sheet.ui_by_ui[ef.doll], sheet.ui_by_ui[ef.desc]
		assert(#sheet.uis == count and not l.hidden and not r.hidden)
		for _, entry in ipairs(sheet.uis) do
			if not entry.hidden then
				assert(entry.x >= sheet.ix and entry.x + entry.ui.w <= sheet.ix + sheet.iw, entry.ui.title or entry.ui.text or "control")
			end
		end
		for _, entry in ipairs{l,r} do
			assert(entry.x >= sheet.ix and entry.x + entry.ui.w <= sheet.ix + sheet.iw)
			assert(entry.y >= sheet.iy + sheet._mobile_body_top)
			assert(entry.y + entry.ui.h <= sheet.iy + sheet.ih - sheet._mobile_footer_h)
			assert(entry.ui.mouse.delegate_offset_x == entry.x and entry.ui.mouse.delegate_offset_y == entry.y)
		end
		if stacked then assert(l.y + ef.doll.h < r.y) else assert(l.x + ef.doll.w < r.x) end
	end
	bounds(false)
	local old = sheet.mobile_equip_frame
	sheet:setFocus(old.doll)
	h.resize(360,360,1,100)
	sheet:reclampToSafeArea()
	assert(not sheet.ui_by_ui[old.doll] and not sheet.ui_by_ui[old.desc])
	bounds(true)
	sheet:switchTo("general")
	sheet:switchTo("equipment")
	bounds(true)
	h.resize(1000,540,1,100)
	sheet:reclampToSafeArea()
	bounds(false)
	sheet:resize(330,320)
	bounds(true)
	local original = game.player
	local actor = h.makeActor(true)
	game.player = actor
	actor.inven[1].name = nil
	assert(#Sheet.new(actor, "equipment").mobile_equip_frame.doll.uis == 2)
	actor.equipdolls = nil
	local fallback = Sheet.new(actor, "equipment")
	contains(draw(fallback, "equipment"), "unidentifiedsteellongsword")
	local saved = config.settings.tome.mobile_charsheet_sort
	for _, invalid in ipairs{-1,0,1.5,4,77,"name"} do
		config.settings.tome.mobile_charsheet_sort = invalid
		assert(Sheet.new(actor,"talents")._mobile_talent_sort_mode == 1)
	end
	config.settings.tome.mobile_charsheet_sort = saved
	game.player = original
end

-- Batch 106b: Vanilla-parity multi-column Talents tab (effective levels,
-- 3 vanilla grouping modes, real zh_hans.lua categories, vanilla colors,
-- compact bottom sort-cycle button with zero overlap, hit-testing & enemy safety).
do
	local orig_player, orig_get_player, orig_tr = game.player, game.getPlayer, _G._t
	local saved_sort = config.settings.tome.mobile_charsheet_sort
	local zh_dict = {}
	local function noop() end
	setfenv(assert(loadfile("game/modules/tome/data/locales/zh_hans.lua")), {
		locale = noop, section = noop, setFlag = noop,
		t = function(key, value, context)
			if context == "talent category" or context == "talent type" then
				zh_dict[context .. "\0" .. key] = value
			end
		end,
	})()

	local p106 = h.makeActor(true)
	local masteries = {
		["celestial/light"] = 1.30,
		["celestial/sun"] = 1.30,
		["technique/shield-offense"] = 1.30,
		["race/higher"] = 1.00,
		["inscriptions/infusions"] = 1.00,
		["uber/magic"] = 1.00,
		["misc/objects"] = 1.00,
	}
	p106.talents = {
		T_BATHE = 1,
		T_SEARING = 3,
		T_SHIELD_PUMMEL = 4,
		T_CHANT = 2,
		T_RACE_BORN = 5,
		T_HEAL_INF = 1,
		T_PRODIGY_A = 1,
		T_ITEM_CHARM = 1,
		T_PASSIVE_A = 5,
	}
	p106.sustain_talents = { T_CHANT = true }
	p106.talents_cd = {}
	p106.talents_def = {
		T_BATHE = { id = "T_BATHE", name = "Bathe in Light", mode = "activated", points = 5, type = { "celestial/light", 1 } },
		T_SEARING = { id = "T_SEARING", name = "Searing Light", mode = "activated", points = 5, type = { "celestial/sun", 1 } },
		T_SHIELD_PUMMEL = { id = "T_SHIELD_PUMMEL", name = "Shield Pummel", mode = "activated", points = 5, type = { "technique/shield-offense", 1 } },
		T_CHANT = { id = "T_CHANT", name = "Chant of Fortress", mode = "sustained", points = 5, type = { "celestial/light", 1 } },
		T_RACE_BORN = { id = "T_RACE_BORN", name = "Highborn's Bloom", mode = "activated", no_energy = true, points = 5, type = { "race/higher", 1 } },
		T_HEAL_INF = { id = "T_HEAL_INF", name = "Infusion: Regeneration", mode = "activated", no_energy = true, points = 1, type = { "inscriptions/infusions", 1 } },
		T_PRODIGY_A = { id = "T_PRODIGY_A", name = "Arcane Might", mode = "passive", uber = true, points = 1, type = { "uber/magic", 1 } },
		T_ITEM_CHARM = { id = "T_ITEM_CHARM", name = "Charm: Ward", mode = "activated", points = 1, type = { "misc/objects", 1 } },
		T_PASSIVE_A = { id = "T_PASSIVE_A", name = "Armour Mastery", mode = "passive", points = 5, type = { "technique/shield-offense", 1 } },
	}
	p106.getTalentTypeMastery = function(_, tt) return masteries[tt] or 1.0 end
	p106.getTalentLevel = function(self, t)
		local id = type(t) == "table" and t.id or t
		local def = type(t) == "table" and t or self.talents_def[id]
		local raw = self.talents[id] or 0
		local m = def and def.type and masteries[def.type[1]] or 1.0
		if id == "T_PASSIVE_A" then return 5.0 end
		return raw * m
	end
	p106.getTalentTypeFrom = function(_, tt)
		local sub = tt:match("/(.+)$") or tt
		return { type = tt, name = _t(sub, "talent type"), description = "Desc " .. tt }
	end
	game.player = p106
	game.getPlayer = function() return p106 end
	config.settings.tome.mobile_charsheet_sort = 1

	-- 1. Real zh_hans.lua category translations, priority order, mastery headers,
	-- effective levels (1.3 / 2.6 / 3.9 / 5.2 / 5 / 1), zero '/5' or '/1' or '[就绪]',
	-- vanilla color coding, and all 3 grouping modes.
	config.settings.locale = "zh_hans"
	_G._t = function(key, context)
		if context and zh_dict[context .. "\0" .. key] then return zh_dict[context .. "\0" .. key] end
		return orig_tr(key, context)
	end
	h.resize(1200, 540, 1, 100)
	local s106 = Sheet.new(p106, "talents")
	local m1_plain, m1_raw = draw(s106, "talents")
	assert(not m1_plain:find("类别等级名称", 1, true) and not m1_plain:find("celestial", 1, true))
	assert(not m1_plain:find("/5", 1, true) and not m1_plain:find("/1", 1, true))
	assert(not m1_plain:find("就绪", 1, true) and not m1_plain:find("ready", 1, true))
	checkAll(m1_plain, {
		"种族技能/", "(1.00)", "纹身和符文", "觉醒", "物品技能", "天空/光系(1.30)",
		"batheinlight1.3", "chantoffortress2.6[开启]", "searinglight3.9",
		"shieldpummel5.2", "armourmastery5", "infusion:regeneration1", "arcanemight1",
	})
	-- Priority order of Mode 1 headings: Race -> Inscriptions -> Prodigies -> Item Talents -> regular
	local headings1 = {}
	for _, row in ipairs(s106.mobile_talent_rows) do
		if row.heading then headings1[#headings1 + 1] = row.text:gsub("#[^#]+#", "") end
	end
	assert(headings1[1]:find("种族技能/", 1, true) and headings1[1]:find("(1.00)", 1, true), headings1[1])
	assert(headings1[2] == "纹身和符文", headings1[2])
	assert(headings1[3] == "觉醒", headings1[3])
	assert(headings1[4] == "物品技能", headings1[4])
	assert(not headings1[2]:find("(", 1, true) and not headings1[3]:find("(", 1, true) and not headings1[4]:find("(", 1, true))
	-- Vanilla color tags on talent rows
	local by_id = {}
	for _, row in ipairs(s106.mobile_talent_rows) do
		if row.item then by_id[row.item.id] = row end
	end
	assert(by_id.T_PRODIGY_A.text:find("^#GOLD#"))
	assert(by_id.T_BATHE.text:find("^#00c91b#"))
	assert(by_id.T_CHANT.text:find("^#GOLD#") and by_id.T_CHANT.text:find("[开启]", 1, true))
	assert(by_id.T_PASSIVE_A.text:find("^#LIGHT_STEEL_BLUE#"))
	p106.sustain_talents = {}
	draw(s106, "talents")
	for _, row in ipairs(s106.mobile_talent_rows) do
		if row.item and row.item.id == "T_CHANT" then
			assert(row.text:find("^#C49600#") and not row.text:find("开启", 1, true))
		end
	end
	p106.sustain_talents = { T_CHANT = true }

	-- R2-N1: Inscription, Prodigy, and Item Talent popups omit mastery multiplier while regular talents keep it.
	for _, tid in ipairs({ "T_HEAL_INF", "T_PRODIGY_A", "T_ITEM_CHARM" }) do
		s106:updateMobileTalentDesc(by_id[tid])
		assert(not s106._mobile_tooltip_dialog._tooltip_text:find("×", 1, true),
			"R2-N1: special talent popup must omit mastery: " .. tid)
	end
	s106:updateMobileTalentDesc(by_id.T_SHIELD_PUMMEL)
	contains(s106._mobile_tooltip_dialog._tooltip_text, "×1.30")

	-- Tap bottom sort button -> Mode 2 (Instant / Activated / Sustained / Passive)
	local sort_ui = s106.ui_by_ui[s106.b_talents_sorting]
	s106.b_talents_sorting.mouse:delegate("left", sort_ui.x + 2, sort_ui.y + 2, nil, nil, nil, nil, "button")
	assert(s106._mobile_talent_sort_mode == 2 and s106.b_talents_sorting.text == "排序: 主/被动")
	local headings2 = {}
	for _, row in ipairs(s106.mobile_talent_rows) do
		if row.heading then headings2[#headings2 + 1] = row.text:gsub("#[^#]+#", "") end
	end
	assert(#headings2 == 4 and headings2[1] == "瞬发" and headings2[2] == "主动"
		and headings2[3] == "持续" and headings2[4] == "被动", table.concat(headings2, ","))

	-- Tap bottom sort button -> Mode 3 (Flat alphabetical, zero headings)
	s106.b_talents_sorting.mouse:delegate("left", sort_ui.x + 2, sort_ui.y + 2, nil, nil, nil, nil, "button")
	assert(s106._mobile_talent_sort_mode == 3 and s106.b_talents_sorting.text == "排序: 名称")
	local prev_name
	for _, row in ipairs(s106.mobile_talent_rows) do
		assert(not row.heading and row.item)
		if prev_name then assert(prev_name <= row.item.name) end
		prev_name = row.item.name
	end

	-- Verify tap-to-inspect hit-testing across all 3 modes via real SurfaceZone mouse coords
	for mode = 1, 3 do
		s106._mobile_talent_sort_mode = mode
		s106:switchTo("talents")
		local target_draw
		for _, ds in ipairs(h.draws()) do
			if ds.text:find("Shield Pummel", 1, true) then target_draw = ds break end
		end
		assert(target_draw, "missing Shield Pummel in mode " .. mode)
		s106:hideMobileTooltip()
		s106.c_desc.mouse:delegate("left",
			s106.c_desc.mouse.delegate_offset_x + target_draw.x + 2,
			s106.c_desc.mouse.delegate_offset_y + target_draw.y + 2,
			nil, nil, nil, nil, "button")
		assert(s106._mobile_tooltip_dialog and s106._mobile_tooltip_dialog._tooltip_text:find("Lv.5.2", 1, true),
			"hit-test failed in mode " .. mode)
	end

	-- 2. Bottom bar zero-overlap & bounds audit across {320x240, 640x360, 800x440, 1200x540} x {100%, 150%, 200%} x {en_US, zh_hans}
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		for _, size in ipairs({ {320, 240}, {640, 360}, {800, 440}, {1200, 540} }) do
			for _, fs in ipairs({ 100, 150, 200 }) do
				h.resize(size[1], size[2], 1, fs)
				config.settings.tome.mobile_charsheet_sort = 1
				local sh = Sheet.new(p106, "talents")
				local vis_footer = {}
				for _, b in ipairs({ sh.b_show_equipment, sh.b_levelup, sh.b_mobile_dump, sh.b_talents_sorting, sh.b_mobile_close }) do
					local entry = sh.ui_by_ui[b]
					assert(entry and not entry.hidden and not b.hide, loc .. " missing footer button")
					assert(entry.x >= sh.ix and entry.x + b.w <= sh.ix + sh.iw,
						("footer overflow %s %dx%d %d%%: %s (%d+%d > %d+%d)"):format(loc, size[1], size[2], fs, b.text, entry.x, b.w, sh.ix, sh.iw))
					vis_footer[#vis_footer + 1] = { x1 = entry.x, x2 = entry.x + b.w, name = b.text }
				end
				table.sort(vis_footer, function(a, b) return a.x1 < b.x1 end)
				for i = 2, #vis_footer do
					assert(vis_footer[i - 1].x2 <= vis_footer[i].x1,
						("footer overlap %s %dx%d %d%%: %s (%d) vs %s (%d)"):format(
							loc, size[1], size[2], fs, vis_footer[i - 1].name, vis_footer[i - 1].x2, vis_footer[i].name, vis_footer[i].x1))
				end
				-- Cycle all 3 modes and verify width invariance & English/Chinese labels
				local w0 = sh.b_talents_sorting.w
				local expected = loc == "zh_hans"
					and { "排序: 主/被动", "排序: 名称", "排序: 类别" }
					or { "Sort: Mode", "Sort: Name", "Sort: Type" }
				for step = 1, 3 do
					sh.b_talents_sorting.fct()
					assert(sh.b_talents_sorting.text == expected[step] and sh.b_talents_sorting.w == w0)
				end
				-- Switch away from Talents: sort button must hide cleanly
				sh:switchTo("general")
				assert(sh.b_talents_sorting.hide and sh.ui_by_ui[sh.b_talents_sorting].hidden)
			end
		end
	end

	-- 3. Monster sheet: sort button hidden on non-talents, visible on talents without overlapping c_desc,
	-- and enemy authorization boundaries remain 100% enforced across all 3 modes.
	h.resize(800, 440, 1, 100)
	config.settings.locale = "en_US"
	local m106 = h.makeActor(false)
	m106.talents_def.T_INSTANT_FOE = { id = "T_INSTANT_FOE", name = "Quick Hex", mode = "activated", no_energy = true, points = 5, type = { "corruption/hexes", 1 } }
	m106.talents.T_INSTANT_FOE = 3
	m106.getTalentLevel = function(self, t) return (self.talents[type(t) == "table" and t.id or t] or 0) * 1.3 end
	m106.talents_cd = setmetatable({}, { __index = function() error("enemy cooldown leak") end })
	m106.getTalentFullDescription = function() error("enemy description leak") end
	h.visible(false)
	local real_boss = h.boss
	-- Reuse live map actor slot temporarily
	local orig_level = game.level
	game.level = { map = setmetatable({ seens = function() return true end }, {
		__call = function(_, x, y, layer)
			if layer == package.loaded["engine.Map"].ACTOR and x == m106.x and y == m106.y then return m106 end
		end,
	}) }
	local ms = Sheet.new(m106, "general")
	assert(ms.b_talents_sorting.hide and ms.ui_by_ui[ms.b_talents_sorting].hidden)
	assert(ms.c_desc.h == ms._mobile_desc_h)

	-- Batch 106br: Monster General tab uses Option A actor-perspective colors (matching MobileInspectCard).
	m106.resists = { all = 10, absolute = 15, FIRE = 55, COLD = -25 }
	m106.global_speed = 1.30
	m106.movement_speed = 0.75
	m106.stun_immune = 1.0
	m106.silence_immune = 0.75
	local _, mgen_raw = draw(ms, "general")
	checkAll(mgen_raw, {
		"#LIGHT_GREEN#Buffs&Sustains#LAST#",
		"#GOLD#•BoneShield",
		"#LIGHT_GREEN#•DamageShield",
		"#LIGHT_RED#Debuffs#LAST#",
		"#LIGHT_RED#•Burning",
		"#LIGHT_BLUE#All:+10%#LAST#",
		"#LIGHT_BLUE#Absolute:15%#LAST#",
		"#LIGHT_RED#Cold:-15%#LAST#",
		"#LIGHT_GREEN#Fire:65%#LAST#",
		"#LIGHT_GREEN#Stun:100%#LAST#",
		"#AQUAMARINE#Silence:75%#LAST#",
		"#LIGHT_GREEN#Global:130%#LAST#",
		"#LIGHT_RED#Movement:75%#LAST#",
	})
	m106.resists.all = -20
	local _, mgen_neg_raw = draw(ms, "general")
	contains(mgen_neg_raw, "#LIGHT_RED#All:-20%#LAST#")
	m106.resists.all = 10

	ms:switchTo("talents")
	assert(not ms.b_talents_sorting.hide and not ms.ui_by_ui[ms.b_talents_sorting].hidden)
	assert(not ms.ui_by_ui[ms.b_mobile_close].hidden)
	assert(ms.c_desc.h == ms._mobile_desc_h and ms._mobile_footer_h >= ms.b_mobile_close.h + 4)
	assert(ms.ui_by_ui[ms.b_talents_sorting].x + ms.b_talents_sorting.w <= ms.ui_by_ui[ms.b_mobile_close].x)
	for step = 1, 3 do
		ms.b_talents_sorting.fct()
		for _, row in ipairs(ms.mobile_talent_rows) do
			if row.item then
				row.action()
				assert(not row.item.cd_text and not row.text:find("/", 1, true))
			end
		end
	end
	ms:switchTo("defence")
	assert(ms.b_talents_sorting.hide and ms.ui_by_ui[ms.b_talents_sorting].hidden and ms.c_desc.h == ms._mobile_desc_h)
	game.level = orig_level
	h.visible(true)

	config.settings.tome.mobile_charsheet_sort = saved_sort
	config.settings.locale, _G._t, game.player, game.getPlayer = "en_US", orig_tr, orig_player, orig_get_player
end

h.checkSafety()

config.settings.mobile_ui = false
Sheet.cs_player_dup = nil
local desk = Sheet.new(h.makeActor(true))
desk.drawMobileDialog = function() error("desktop entered mobile renderer") end
for _, tab in ipairs{"general","attack","defence","talents","equipment"} do desk:switchTo(tab) end
assert(not desk.is_mobile and not desk.c_desc.scrollable and desk.equip_frame.c_doll)
print("mobile_character_sheet_94_test: PASS")
