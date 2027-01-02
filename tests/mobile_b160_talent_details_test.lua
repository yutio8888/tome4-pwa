-- B160: mobile character sheet talent details for inspected and party actors.
local function read(path)
	local f = assert(io.open(path))
	local src = f:read("*a")
	f:close()
	return src
end

local setup = assert(read("tests/mobile_character_sheet_80_test.lua"):match("^(.-)%-%- 1%. Reclaimed Height"))
local h = assert(loadstring(setup .. [[
-- The standalone fixture may have no LPeg. Keep the whole text as one token.
if not real_lpeg then function tstring:tokenize() return self end end
return {
	sheet = CharacterSheet, hero = hero, boss = boss,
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

-- Register real stock definitions with the engine info wrapper and use the
-- shipped locale entries for names and formatted descriptions.
game.last_update = nil
h.resize(2000, 901, 1, 100)
config.settings.locale = "zh_hans"
-- Reproduce the virtual paths used by the game loader for module chunks.
local function loadClass(name, file)
	local path = "/" .. name:gsub("%.", "/") .. ".lua"
	package.loaded[name] = nil
	package.preload[name] = assert(loadstring(read(file), "@" .. path))
	return require(name)
end
local Talents = loadClass("engine.interface.ActorTalents", "game/engines/default/engine/interface/ActorTalents.lua")
package.loaded["engine.Chat"], package.loaded["engine.Target"] = {}, {}
local Combat = loadClass("mod.class.interface.Combat", "game/modules/tome/class/interface/Combat.lua")
local I18N = require "engine.I18N"
fs = {exists=function() return true end}
util.loadfilemods = function(path, env) return setfenv(assert(loadfile(path)), env) end
package.loaded["engine.FontPackage"].forceId = function() end
I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
I18N:setLocale("zh_hans")
local function register(t)
	Talents.talents_types_def[t.type[1]] = Talents.talents_types_def[t.type[1]] or {talents={}}
	Talents:newTalent(t)
end
for _, file in ipairs{"2h-assault", "bloodthirst", "superiority", "combat-techniques"} do
	local path = "/data/talents/techniques/" .. file .. ".lua"
	setfenv(assert(loadstring(read("game/modules/tome" .. path), "@" .. path)), {newTalent=register, _t=_t})()
end

local boss, hero = h.boss, h.hero
for _, actor in ipairs{boss, hero} do
	for _, name in ipairs{"getTalentLevel", "getTalentLevelRaw", "getTalentMastery", "alterTalentLevelRaw"} do
		actor[name] = Talents[name]
	end
end
local cleave = "T_FEARLESS_CLEAVE"
local function learn(actor, id, level)
	actor.talents_def[id] = assert(Talents.talents_def[id], id)
	actor.talents[id] = level
end
for _, id in ipairs{cleave, "T_STUNNING_BLOW_ASSAULT", "T_DEATH_DANCE_ASSAULT", "T_MORTAL_TERROR", "T_ONSLAUGHT", "T_PRECISE_STRIKES"} do
	learn(boss, id, 5)
end
learn(hero, cleave, 5)
local function open(actor)
	local sheet = h.sheet.new(actor)
	sheet:switchTo("talents")
	return sheet
end
local function row(sheet, id)
	for _, r in ipairs(sheet.mobile_talent_rows) do
		if r.item and r.item.id == id then return r end
	end
	error("Missing row " .. id)
end
local function tip(sheet, id, expected)
	row(sheet, id).action()
	local text = sheet._mobile_tooltip_dialog._tooltip_text
	assert(text:find(expected, 1, true), "Missing " .. expected .. " in " .. text)
	return text
end
-- Run the module's actual tstring builder without initializing a game.
local actorSource = read("game/modules/tome/class/Actor.lua")
local actorClass = {resources_def={}}
setfenv(assert(loadstring(assert(actorSource:match("(function _M:getTalentFullDescription.-\nend)")))),
	setmetatable({_M=actorClass}, {__index=_G}))()
Talents.is_a_type = {}
hero.getTalentFullDescription = actorClass.getTalentFullDescription
hero.getTalentRange = Talents.getTalentRange
hero.combatTalentWeaponDamage = Combat.combatTalentWeaponDamage
hero.triggerHook = function() end
hero.getTalentCooldown = function() end
hero.getTalentProjectileSpeed = function() end
hero.getTalentSpeed = function() return 1 end
hero.getTalentSpeedType = function() return "weapon" end
local player = open(hero)
local originalRng = rng
assert(tip(player, cleave, "145% 武器伤害"):find(_t"Description: ", 1, true))
hero.getTalentFullDescription = function(self, t)
	self.talents[t.id], t.getDamage = 99, nil
	error("description failed")
end
tip(player, cleave, "145% 武器伤害")
assert(hero.talents[cleave] == 5 and rng == originalRng)
hero.getTalentFullDescription = actorClass.getTalentFullDescription
local full = boss.getTalentFullDescription
local reads = 0
boss.getTalentFullDescription = function() reads = reads + 1 return "PRIVATE" end
boss.talents_cd = setmetatable({}, {__index=function() reads = reads + 1 return 919 end})
local enemy = open(boss)
for _, draw in ipairs(h.draws()) do
	if draw.text:find("无畏跳斩", 1, true) then
		enemy.c_desc.mouse:receiveMouse("left", draw.x + 1, draw.y + 1, true)
		break
	end
end
assert(enemy._mobile_tooltip_dialog._tooltip_text:find("145% 武器伤害", 1, true))
local text = tip(enemy, cleave, "向前跳一步，用这股力量对周围的目标造成 145% 武器伤害。")
assert(text:find("无畏跳斩") and text:find("Lv.6.5", 1, true) and text:find("×1.30", 1, true))
tip(enemy, "T_STUNNING_BLOW_ASSAULT", "震慑目标 8 回合")
tip(enemy, "T_DEATH_DANCE_ASSAULT", "周围半径 2")
tip(enemy, "T_MORTAL_TERROR", "你的暴击率同时增加")
tip(enemy, "T_ONSLAUGHT", "采取一个猛攻姿态")
assert(reads == 0)
local unavailable = "仅凭公开的技能信息无法显示"
boss.getDex = function() reads = reads + 1 return 999 end
tip(enemy, "T_PRECISE_STRIKES", unavailable) -- requires Dexterity
local original = Talents.talents_def[cleave]
local damage = original.getDamage
local oldEnv = getfenv(damage)
-- Both reviewed chn-mod helpers wrap the definition before ActorTalents:newTalent.
-- Simulate only its closure shape. Calling the wrapper is always a failure.
for _, helperDigest in ipairs{
	"e96c0652ee96ce4eded78c7936fcb361", -- 0.3.22
	"2c20fb258b9101750e5204b0900b1260", -- 0.3.24
} do
	local helper = "/engine/i18nhelper.lua"
	local super = "/mod/addons/chn-mod/superload/engine/interface/ActorTalents.lua"
	local files = {
		[helper]=helperDigest,
		[super]="f97afa6ebc976b3d9a9771d3368c1a19",
	}
	local prevOpen, prevMd5 = fs.open, package.loaded.md5
	fs.open = function(path)
		if files[path] then return {read=function() return path end, close=function() end} end
	end
	package.loaded.md5 = {sumhexa=function(path) return files[path] end}
	local calls, format = 0, string.format
	local function wrap(func, source, capture, extra, lines, start)
		local chunk = "local " .. (capture or "func") .. ", extra = ..." .. ("\n"):rep((start or 5) - 1) .. "return function(...)\n"
			.. "unexpected()\nreturn " .. (capture or "func") .. "(..." .. (extra and ", extra" or "") .. ")"
			.. ("\n"):rep(lines or 16) .. "end"
		return setfenv(assert(loadstring(chunk, "@" .. (source or helper))), {
			unexpected=function() calls = calls + 1 end,
		})(func, 1)
	end
	local function install(def, fn)
		local registry = {talents_types_def={[def.type[1]]={talents={}}}, talents_def={}}
		local temp = {name=def.name, type=def.type, info=fn}
		Talents.newTalent(registry, temp)
		def.info = temp.info
	end
	local saved = original.info
	local key, base = debug.getupvalue(saved, 1)
	assert(key == "info")
	install(original, wrap(base))
	tip(enemy, cleave, "145% 武器伤害")
	for id, expected in pairs{
		T_STUNNING_BLOW_ASSAULT="震慑目标 8 回合", T_DEATH_DANCE_ASSAULT="周围半径 2",
		T_MORTAL_TERROR="你的暴击率同时增加", T_ONSLAUGHT="采取一个猛攻姿态",
		T_PRECISE_STRIKES=unavailable,
	} do
		local def = Talents.talents_def[id]
		local previous = def.info
		local _, fn = debug.getupvalue(previous, 1)
		install(def, wrap(fn))
		tip(enemy, id, expected)
		def.info = previous
	end
	local wrapped = original.info
	local superDigest = files[super]
	files[super] = helperDigest
	tip(enemy, cleave, unavailable)
	files[helper], files[super] = superDigest, helperDigest
	tip(enemy, cleave, unavailable)
	files[helper], files[super] = helperDigest, superDigest
	for _, path in ipairs{helper, super} do
		local digest = files[path]
		files[path] = nil
		tip(enemy, cleave, unavailable)
		files[path] = "different"
		tip(enemy, cleave, unavailable)
		files[path] = digest
	end
	original.getDamage = function() reads = reads + 1 return 919 end
	tip(enemy, cleave, unavailable)
	original.getDamage = damage
	assert(original.info == wrapped)
	for _, fn in ipairs{
		wrap(base, "/engine/other.lua"), wrap(base, nil, "other"), wrap(base, nil, nil, true),
		wrap(base, nil, nil, false, 15), wrap(base, nil, nil, false, 17),
		wrap(base, nil, nil, false, 15, 6), wrap(base, "/overload/engine/i18nhelper.lua"),
		wrap("PRIVATE"), wrap(function() reads = reads + 1 return "PRIVATE" end), wrap(wrap(base)),
	} do
		install(original, fn)
		tip(enemy, cleave, unavailable)
	end
	assert(calls == 0 and reads == 0 and string.format == format and rng == originalRng)
	original.info, fs.open, package.loaded.md5 = saved, prevOpen, prevMd5
end
local weaponDamage = Combat.combatTalentWeaponDamage
Combat.combatTalentWeaponDamage = function() reads = reads + 1 return 919 end
tip(enemy, cleave, unavailable)
Combat.combatTalentWeaponDamage = weaponDamage
original.getDamage = function() reads = reads + 1 return 919 end
tip(enemy, cleave, unavailable)
original.getDamage = damage
local function add(name, info, category)
	local t = {name=name, type={category or "technique/test", 1}, info=info}
	register(t)
	learn(boss, t.id, 1)
	return t
end
local long = add("Long", ("#GOLD#繁密中文#LAST#，持续数回合。\n\t"):rep(50) .. "末行。")
local missing = add("Missing", "Removed")
missing.info = nil
local extension = add("Extension", function() reads = reads + 1 return "PRIVATE" end)
-- Exercise the stock formula path with synthetic definitions. Only the
-- disposable arguments may change, even when a later read fails.
local function formula(code)
	return assert(loadstring("return function(self, t) " .. code .. " end", "@/data/talents/test.lua"))()
end
local isolated = add("Isolated", formula([[
	t.name = "changed"
	self.life = 0
	return ("%d/%0.1f"):format(self:getTalentLevelRaw(t.id), self:getTalentLevel(t))
]]))
local random = add("Random", formula("return rng.percent(50) and 'PRIVATE' or 'other'"))
local private = add("Private", formula("return game.player.name"))
local other = add("Other", formula("return tostring(self:getTalentLevel('T_HIDDEN_DETAIL'))"))
local inscription = add("Mark", "PRIVATE", "inscriptions/runes")
local item = add("Item", "PRIVATE", "technique/objects")
local hidden = add("Hidden Detail", "PRIVATE")
hidden.hide = true
boss.talents[cleave] = 1
boss.inscriptions_data = {RUNE_1={power=919}}
boss.reactionToward = function() return 0 end
enemy = open(boss)
assert(tip(enemy, cleave, "120% 武器伤害"):find("Lv.1.3", 1, true))
assert(not pcall(row, enemy, hidden.id))
local life = boss.life
tip(enemy, isolated.id, "1/1.3")
assert(isolated.name == "Isolated" and boss.life == life)
for _, t in ipairs{missing, extension, inscription, item, random, private, other} do
	assert(not tip(enemy, t.id, unavailable):find("PRIVATE"))
end
local longText = tip(enemy, long.id, "末行。")
assert(longText:find("#GOLD#繁密中文#LAST#") and not longText:find("\n\t"))
local zone = enemy._mobile_tooltip_dialog.uis[1].ui
assert(zone.scrollbar.max > 0)
zone:touchScroll(-10000)
assert(zone.scroll == zone.scrollbar.max)
zone:touchScroll(10000)
assert(zone.scroll == 0)

-- Web touch only: fit short talent details, reserve whole lines for long ones,
-- and leave the ordinary stat/status tooltip and native dialog size alone.
do
	local isBrowser = util.isBrowser
	local native = enemy._mobile_tooltip_dialog
	enemy:showMobileTooltip("Stat")
	assert(enemy._mobile_tooltip_dialog.w == native.w and enemy._mobile_tooltip_dialog.h == native.h)
	util.isBrowser = function() return true end
	enemy:showMobileTooltip("Stat")
	assert(enemy._mobile_tooltip_dialog.w == native.w and enemy._mobile_tooltip_dialog.h == native.h)
	for _, screen in ipairs{{320,240,1,125}, {640,360,1,100}, {1266,616,1.43,100}, {2400,1080,1.71,150}} do
		h.resize(unpack(screen))
		tip(enemy, long.id, "末行。")
		local d = enemy._mobile_tooltip_dialog
		local z = d.uis[1].ui
		assert(d.w <= game.w - 32 and d.h < game.h and d.h > game.h * 0.65)
		assert(d.display_x >= 0 and d.display_y >= 0 and d.display_x + d.w <= game.w and d.display_y + d.h <= game.h)
		assert(z.h == z.dest_area.h and z.h == z.scrollbar.h and z.h % z.font_h == 0)
		assert(z.scrollbar.max > 0 and z.h + z.scrollbar.max == z.max_display)
		z:touchScroll(-10000)
		assert(z.scroll == z.scrollbar.max)
		z:touchScroll(10000)
		assert(z.scroll == 0)
		tip(enemy, cleave, "120% 武器伤害")
		local short = enemy._mobile_tooltip_dialog
		local body = short.uis[1].ui
		assert(short.w == d.w and short.h <= d.h)
		if game.w >= 640 then
			assert(short.w > util.dp(340) and short.h < d.h)
			assert(body.scrollbar.max == 0 and body.h == body.max_display)
		end
	end
	h.resize(2000, 901, 1, 100)
	util.isBrowser = isBrowser
end
config.settings.locale = "en_US"
I18N:setLocale("en_US")
tip(enemy, cleave, "cleave all creatures adjacent to you for 120% weapon damage.")
tip(enemy, missing.id, "No description")
assert(reads == 0 and rng == originalRng and original.getDamage == damage and getfenv(damage) == oldEnv)

-- A verified party member keeps full details. Empty or broken results fall
-- back to the visible skill, while membership loss invalidates the sheet.
boss.talents_cd = {}
game.party = {hasMember=function(_, a) return a == boss and {} end}
boss.getTalentFullDescription = full
local ally = open(boss)
tip(ally, cleave, "Full description for")
boss.getTalentFullDescription = function() return "#WHITE#  #LAST#" end
tip(ally, cleave, "120% weapon damage")
boss.getTalentFullDescription = function() return {toString=function() error("conversion failed") end} end
tip(ally, cleave, "120% weapon damage")
game.party = nil
row(ally, cleave).action()
assert(ally._mobile_inspect_actor_lost and not ally._mobile_tooltip_dialog)
h.visible(false)
row(enemy, cleave).action()
assert(enemy._mobile_inspect_actor_lost and not enemy._mobile_tooltip_dialog)
h.checkSafety()
print("B160 mobile talent details: PASS")
