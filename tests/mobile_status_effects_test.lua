-- Use the real mobile sheet and registered stock effects with the B80/B160 UI harness.
local function read(path)
	local f = assert(io.open(path))
	local s = f:read("*a")
	f:close()
	return s
end
local setup = assert(read("tests/mobile_b160_talent_details_test.lua"):match("^(.-)for _, file in ipairs"))
local h, i18n, loadClass, Talents, Combat, registerTalent = assert(loadstring(setup ..
	"return h,I18N,loadClass,Talents,Combat,register", "B160 harness"))()
local Info = require "mod.class.uiset.MobileMonsterInfo"
local tips, calls = {}, 0
local original = h.sheet.mouseTooltip
function h.sheet:mouseTooltip(text, ...)
	if type(text) == "string" then tips[text] = true end
	return original(self, text, ...)
end
local Touch = require "engine.TouchManager"
core.mouse.setTouchMouseEvents = function() return true end
local now = 10000
local function tapStatus(sheet, draws, entry)
	local line
	for _, draw in ipairs(draws) do
		if draw.text:find(entry.label, 1, true) then
			assert(not line, "Ambiguous status row: "..entry.label)
			line = draw
		end
	end
	assert(line, "Missing status row: "..entry.label)
	local zone = sheet.c_desc
	local pos = sheet.ui_by_ui[zone]
	zone:touchScroll(zone.scroll_y - math.max(0, line.y - 30), zone.scroll_x - math.max(0, line.x - 30))
	local x = sheet.display_x + pos.x + line.x - zone.scroll_x + 4
	local y = sheet.display_y + pos.y + line.y - zone.scroll_y + 4
	game.dialogs = {sheet}
	assert(not sheet._mobile_tooltip_dialog)
	now = now + 500
	Touch:onTouch(sheet.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	Touch:onTouch(sheet.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 40)
	local popup = sheet._mobile_tooltip_dialog
	if util.isBrowser() then
		assert(popup.w > util.dp(340) and popup.w < game.w and popup.title == entry.label)
		local body = popup.uis[1].ui
		assert(body.h % body.font_h == 0 and body.h <= popup.ih)
	end
	sheet:hideMobileTooltip()
	game.dialogs = {}
	return popup and popup._tooltip_text
end
local function poison()
	calls = calls + 1
	error("Private state accessed")
end
local function row(model, id)
	for _, list in ipairs{model.effects.buffs, model.effects.debuffs} do
		for _, e in ipairs(list) do if e.id == id then return e end end
	end
end

local damageEnv = setmetatable({DamageType=require "engine.DamageType"}, {__index=_G})
local src = assert(read("game/modules/tome/data/talents.lua"):match("(damDesc = function.-\nend)"))
setfenv(assert(loadstring(src, "@/data/talents.lua")), damageEnv)()
Talents.damDesc = damageEnv.damDesc
local source = {__CLASSNAME="mod.class.NPC", name="SECRET", getName=poison, attr=h.hero.attr,
	damDesc=Talents.damDesc, generic_damage_penalty=50, talents_cd={T_FLAME=99887}, inven={{identify=poison}}}
local function setupActor(a, defs)
	a.tempeffect_def = defs
	a.tmp = {
		EFF_CELERITY={dur=2,speed=.12,charges=3},
		EFF_BEAR_TRAP={dur=2,pinid=1,slowid=2,power=.2,dam=4},
		EFF_PARRY={dur=1,deflects=1.5,chance=50,dam=20},
		EFF_BURNING={dur=2,power=17.75,src=source},
		EFF_DAMAGE_SHIELD={dur=3,power=300},
		EFF_PANICKED={dur=2,chance=43,src=source},
		EFF_PARASITIC_LEECHES={dur=5,nb=2,dam=20,gestation=5,src=source},
	}
	a.damage_shield_absorb = 280
	a.damDesc = Talents.damDesc
	a.inc_damage = nil
	for _, k in ipairs{"hide","internal","no_display"} do
		defs[k] = {desc=k,[k]=true,long_desc=poison,charges=poison,display_desc=poison}
		a.tmp[k] = {dur=9}
	end
end
local DT = damageEnv.DamageType
DT.MIND, DT.NATURE, DT.TEMPORAL, DT.LIGHT = "MIND","NATURE","TEMPORAL","LIGHT"
local Resources = loadClass("engine.interface.ActorResource", "game/engines/default/engine/interface/ActorResource.lua")
Resources:defineResource("Equilibrium", "equilibrium", "T_EQUILIBRIUM_POOL", "equilibrium_regen", "", 0, false)
local getTemporaryValue = assert(read("game/engines/default/engine/Entity.lua"):match("(function _M:getTemporaryValue.-\nend)"))
local Entity = {}
setfenv(assert(loadstring(getTemporaryValue, "@/engine/Entity.lua")), {_M=Entity})()
local Stats = loadClass("engine.interface.ActorStats","game/engines/default/engine/interface/ActorStats.lua")
for _, key in ipairs{"str","dex","cun","wil","lck","mag"} do Stats:defineStat(key,key) end
local talentsEnv = setmetatable({newTalent=registerTalent,engine={interface={ActorStats=Stats}}},{__index=_G})
Talents.main_env = talentsEnv
local function talent(file, name, prefix)
	local path = "/data/talents/"..file..".lua"
	local text = read("game/modules/tome"..path)
	local body = assert(text:match('(newTalent{%s*name = "'..name..'".-\n})'),name)
	setfenv(assert(loadstring((prefix and assert(text:match(prefix)) or "").."\n"..body,"@"..path)),talentsEnv)()
end
talent("techniques/throwing-knives","Throwing Knives","(local function knives.-\nend)")
talent("techniques/throwing-knives","Precise Aim")
talent("techniques/combat-training","Combat Accuracy")
talent("gifts/harmony","Elemental Harmony")
talent("cursed/endless-hunt","Stalk")
local Quests = loadClass("mod.class.interface.ActorPartyQuest","game/modules/tome/class/interface/ActorPartyQuest.lua")
local function combatActor()
	local class = {attr=h.boss.attr,triggerHook=function() end,fireTalentCheck=function() end}
	for _, interface in ipairs{Stats,Combat,Talents} do
		for k, v in pairs(interface) do if type(v)=="function" or k:match("^T_") then class[k]=v end end
	end
	local a = setmetatable({
		stats={29,41,23,27,52,32},inc_stats={0,2,0,0,0,0},combat_atk=20,combat_dam=7,combat_apr=9,
		combat_physcrit=15,combat_critical_power=17,combat={},sustain_talents={},talents_types_mastery={},
		talents={T_THROWING_KNIVES=4,T_PRECISE_AIM=2,T_WEAPON_COMBAT=3,T_ELEMENTAL_HARMONY=5,T_STALK=3},
		inven={{},{}},INVEN_MAINHAND=1,INVEN_OFFHAND=2,talents_cd={T_THROWING_KNIVES=99887},
	}, {__index=class})
	function a:getInven(name) return self.inven[self["INVEN_"..name]] end
	return a
end
local function matches(actual, expected, alternate)
	return actual == expected or (alternate ~= nil and actual == alternate)
end

-- Resolve enumerates table.keys. Only the order of this exact pair may differ.
local function resolveAlternative(expected)
	local fire, cold = DT:get("FIRE").name, DT:get("COLD").name
	local function description(...)
		local types = table.concatNice({...}, ", ", _t" and ")
		return Info.sanitizeMarkup(("You gain %d%% resistance against %s."):tformat(24, types))
	end
	local first, second = description(fire, cold), description(cold, fire)
	assert(first~=second and matches(expected, first, second))
	assert(not matches(second, first))
	for _, invalid in ipairs{description(fire), description(fire, fire), description(fire, "lightning"),
		description(fire, cold, "lightning"), first.."!", (second:gsub("24", "25"))} do
		assert(not matches(invalid, first, second))
	end
	return expected==first and second or first
end

local function extended(a, Eff)
	a.getTemporaryValue, a.compute_vals = Entity.getTemporaryValue, {[71]=-.25}
	a.hasEffect, a.EFF_SPIN_FATE = Eff.hasEffect, Eff.EFF_SPIN_FATE
	a.equilibrium, a.min_equilibrium = 97, 15
	a.getEquilibrium, a.getMinEquilibrium = Resources.getEquilibrium, Resources.getMinEquilibrium
	a.knowTalent, a.getTalentLevelRaw = Talents.knowTalent, Talents.getTalentLevelRaw
	a.talents.T_EQUILIBRIUM_POOL = 1
	a.spell_failure, a.no_evasion = 37, 1
	a.tmp = {
		EFF_ANTIMAGIC_DISRUPTION={dur=1},
		EFF_RESOLVE={dur=4,types={FIRE=true,COLD=true},res=24},
		EFF_CHROMATIC_RESONANCE={dur=5,power=17,type_descs={"#LIGHT_RED#Fire#LAST#","#LIGHT_BLUE#Cold#LAST#"}},
		EFF_CHROMATIC_RESISTANCE={dur=4,power=17,type="FIRE",dtype=DT:get("FIRE")},
		EFF_EVASION={dur=3,chance=36,defense=10},
		EFF_PRISMATIC_SHIELD={dur=2,wards={COLD=3}},
		EFF_VULNERABILITY_POISON={dur=2,power=21,src=source,__tmpvals={[2]={"poison_immune",71}}},
		EFF_SEAL_FATE={dur=2,chance=30},
		EFF_SPIN_FATE={dur=1,spin=2,save_bonus=3},
		EFF_ELDRITCH_STONE={dur=5,power=92,max=140,maxdam=220,radius=3},
		EFF_COUNTER_ATTACKING={dur=1,chance=50,counterattacks=.5},
	}
end
local function checkTooltipWidth(sheet, detail_title)
	local function popup(text)
		sheet:showMobileTooltip(text, detail_title)
		local d = assert(sheet._mobile_tooltip_dialog)
		local tz = d.uis[1].ui
		assert(tz.text == text and tz.scrollbar)
		sheet:hideMobileTooltip()
		return d, tz
	end
	local base, zone = popup("Short")
	local room = zone.w - zone.scrollbar.w
	local mark = string.char(227, 128, 130) -- U+3002
	local prefix = string.rep("A", math.floor(room / zone.font:size("A")))
	local near = prefix .. mark
	local width = zone.font:size(near)
	assert(zone.font:size(prefix) <= room and width > room)
	-- B80 measures UTF-8 but only splits explicit newlines. Model native wrapping for this line.
	local font = getmetatable(zone.font)
	local draw = font.draw
	function font:draw(text, limit, ...)
		if text == near and self:size(text) > limit then text = prefix .. "\n" .. mark end
		if text == "#RED#" .. near .. "#LAST#" then text = "#RED#" .. prefix .. "\n" .. mark .. "#LAST#" end
		if text == prefix .. prefix then text = prefix .. "\n" .. prefix end
		local lines, count, w = draw(self, text, limit, ...)
		for _, line in ipairs(lines) do line.realw, line.w = line.w, limit end
		return lines, count, w
	end
	local d, tz = popup(near)
	assert(tz.max == 1 and tz.w - tz.scrollbar.w >= width, "Final punctuation wrapped alone")
	assert(d.w == base.w + width - room and d.h == base.h and tz.h == zone.h)
	assert(popup(prefix).w == base.w and popup(prefix .. prefix).w == base.w)
	assert(popup(prefix .. "\n" .. mark).w == base.w)
	assert(popup("#RED#" .. near .. "#LAST#").w == base.w)
	h.resize(base.w + 32, 901, 1, 100)
	local limited = popup("Short")
	local narrow, wrapped = popup(near)
	assert(narrow.w == limited.w and narrow.w <= base.w and wrapped.max == 2)
	h.resize(2000, 901, 1, 100)
	font.draw = draw
end

local failures = 0
for _, locale in ipairs{"en_US","zh_hans"} do
	i18n:setLocale(locale)
	config.settings.locale = locale
	local Eff = loadClass("engine.interface.ActorTemporaryEffects","game/engines/default/engine/interface/ActorTemporaryEffects.lua")
	local env = setmetatable({TemporaryEffects=Eff,Combat=Combat,DamageType=DT,
		newEffect=function(t) Eff:newEffect(t) end}, {__index=_G})
	env.colors = {}
	env.resolvers = setmetatable({}, {__index=function() return function() return {} end end})
	-- Install the module registration wrapper in the shared definition environment.
	local wrapper = assert(read("game/modules/tome/data/timed_effects.lua"):match("(local resolveSource = function.-return oldNewEffect%(self, t%)%s*end)"))
	env.fs = {exists=function() return false end}
	-- Web checks the tileset through hasImage before creating display entities.
	env.Tiles = {hasImage=function() return true end}
	env.Entity = {new=function() return {} end}
	env.print = function() end
	setfenv(assert(loadstring(wrapper, "@/data/timed_effects.lua")), env)()
	local function register(file, name)
		local path = "/data/timed_effects/"..file..".lua"
		local body = assert(read("game/modules/tome"..path):match('(newEffect%s*{[^\n]*\n%s*name = "'..name..'".-\n})'), name)
		setfenv(assert(loadstring(body,"@"..path)), env)()
	end
	register("magical","CELERITY")
	register("magical","DAMAGE_SHIELD")
	register("physical","BURNING")
	register("physical","PARRY")
	register("physical","BEAR_TRAP")
	register("other","PREDATOR")
	register("physical","PARASITIC_LEECHES")
	register("mental","PANICKED")
	register("other","TIME_STOP")
	for _, name in ipairs{"RESOLVE","CHROMATIC_RESONANCE","CHROMATIC_RESISTANCE","EVASION","COUNTER_ATTACKING"} do register("physical",name) end
	for _, name in ipairs{"SEAL_FATE","SPIN_FATE","ELDRITCH_STONE","PRISMATIC_SHIELD","VULNERABILITY_POISON"} do register("magical",name) end
	register("other","ANTIMAGIC_DISRUPTION")
	register("other","THROWING_KNIVES")
	register("other","ZONE_AURA_CHALLENGE")
	register("mental","STALKER")
	register("mental","STALKED")
	register("magical","STARLIGHT_FATIGUE")
	for _, name in ipairs{"WARD","BEN_TETHER","DET_TETHER","RECEPTIVE_MIND","OVERSEER_OF_NATIONS"} do register("magical",name) end
	for _, name in ipairs{"SKIRMISHER_DIRECTED_SPEED","ELEMENTAL_HARMONY","DEFENSIVE_GRAPPLING"} do register("physical",name) end
	for _, name in ipairs{"PSIONIC_SHIELD","CRYSTAL_BUFF"} do register("mental",name) end
	local curses = {"MADNESS","MISFORTUNE","NIGHTMARES","CORPSES","SHROUDS"}
	for _, name in ipairs(curses) do register("other","CURSE_OF_"..name) end
	local defs = Eff.tempeffect_def
	local removals, pauses = 0, 0
	local pause = core.display.pauseAnims
	core.display.pauseAnims = function() pauses = pauses + 1 end
	local clock = {tmp={EFF_TIME_STOP={dur=1,power=50}}, EFF_TIME_STOP="EFF_TIME_STOP",
		tempeffect_def=defs, energy={value=1000}, removeEffect=function(self,id)
			removals = removals + 1
			defs[id].deactivate(self, self.tmp[id])
		end}
	assert(defs.EFF_TIME_STOP.charges(clock, clock.tmp.EFF_TIME_STOP)==0 and removals==1 and pauses==1)
	for _, sheet in ipairs{false,true} do
		for _, trusted in ipairs{false,true} do
			for _, value in ipairs{500,1000,3000} do
				clock.energy.value=value
				local entry=Info.extractEffects(clock,sheet,trusted).debuffs[1]
				assert(removals==1 and pauses==1, "Inspection removed Time Stop")
				assert(entry and entry.charges==(value==3000 and "2" or nil))
				assert(clock.tmp.EFF_TIME_STOP.dur==1 and clock.energy.value==value)
			end
		end
	end
	core.display.pauseAnims = pause
	for _, a in ipairs{h.boss,h.hero} do
		setupActor(a, defs)
		a.callEffect, a.EFF_PARRY = Eff.callEffect, Eff.EFF_PARRY
	end
	for _, case in ipairs{"enemy","friendly","party","self"} do
		local a = case=="self" and h.hero or h.boss
		a.reactionToward = function() return case=="enemy" and -100 or 100 end
		game.party = {hasMember=function(_,who) return who==h.hero or case=="party" and who==h.boss end}
		tips = {}
		local fmt, turn, rolls = string.format, game.turn, rng
		local sheet = h.sheet.new(a,"general")
		local model = assert(sheet._mobile_model)
		local draws = h.draws()
		if case=="enemy" then
			checkTooltipWidth(sheet)
			local wasBrowser = util.isBrowser
			util.isBrowser = function() return true end
			checkTooltipWidth(sheet, "Web")
			util.isBrowser = wasBrowser
		end
		local authorized = case=="party" or case=="self"
		for id, p in pairs(a.tmp) do
			local d, r = defs[id], row(model,id)
			if d.hide or d.internal or d.no_display then
				assert(not r)
			else
				local ref = p
				if id == "EFF_PANICKED" then ref = {chance=p.chance,src={getName=function() return _t"something" end}} end
				local expected = d.long_desc(a,ref)
				local name = d.display_desc and d.display_desc(a,p) or d.desc
				local charges = d.charges and tostring(d.charges(a,p)) or nil
				assert(r and r.dur == (d.decrease>0 and p.dur+1 or nil))
				-- Party rows use mouseTooltip. Other actors resolve the action at tap time.
				if authorized then assert(tips[r.desc or r.label]) end
				local text = tapStatus(sheet, draws, r)
				assert(text == Info.sanitizeMarkup(expected), locale.." "..case.." "..id.." tooltip: "..tostring(text))
				if id == "EFF_DAMAGE_SHIELD" then
					local isBrowser = util.isBrowser
					util.isBrowser = function() return true end
					assert(tapStatus(sheet, draws, r) == text)
					util.isBrowser = isBrowser
				end
				if r.desc~=expected or r.charges~=charges or r.name~=name then
					print(locale,case,id,r.label,r.desc or "<missing>",expected)
					failures = failures + 1
				end
				assert(not (r.desc or ""):find("SECRET") and not (r.desc or ""):find("99887"))
			end
		end
		assert(fmt==string.format and rolls==rng and game.turn==turn and calls==0)
		assert(a.tmp.EFF_CELERITY.charges==3 and a.tmp.EFF_BURNING.src==source and source.generic_damage_penalty==50)
		h.checkSafety()
	end
	for _, case in ipairs{"enemy","party","self"} do
		local a = case=="self" and h.hero or h.boss
		game.party = {hasMember=function(_,who) return who==h.hero or case=="party" and who==h.boss end}
		local old = a.tmp
		extended(a, Eff)
		local sheet = h.sheet.new(a,"general")
		local draws = h.draws()
		local card = {effects=Info.extractEffects(a,false)}
		for id, params in pairs(a.tmp) do
			local d, r = defs[id], assert(row(sheet._mobile_model,id),id)
			local expected = Info.sanitizeMarkup(d.long_desc(a,params))
			local charges = d.charges and tostring(d.charges(a,params)) or nil
			local text = tapStatus(sheet,draws,r)
			local entry = assert(row(card,id))
			local alternate
			if id=="EFF_RESOLVE" then
				assert(params.types.FIRE and params.types.COLD and table.count(params.types)==2 and charges=="2")
				alternate = resolveAlternative(expected)
			end
			if not matches(r.desc, expected, alternate) or not matches(text, expected, alternate) or r.charges~=charges
				or not matches(entry.desc, expected, alternate) or entry.charges~=charges then
				print(locale,case,id,r.desc or "<missing>",expected,r.charges,charges)
				failures = failures+1
			end
		end
		assert(a.compute_vals[71]==-.25 and a.tmp.EFF_SPIN_FATE.spin==2 and a.equilibrium==97 and calls==0)
		a.tmp=old
		h.checkSafety()
	end
	local a = combatActor()
	a.tempeffect_def = defs
	local samples = {
		EFF_STARLIGHT_FATIGUE={dam=52,src={summoner=source}},
		EFF_WARD={particles={{identify=poison},{}},d_type="FIRE",nb=8},
		EFF_BEN_TETHER={x=8,y=7,dam=90,chance=12},EFF_DET_TETHER={x=9,y=7,dam=120,chance=9},
		EFF_PSIONIC_SHIELD={kind="all",what="all",power=42},EFF_RECEPTIVE_MIND={what="humanoid"},
		EFF_OVERSEER_OF_NATIONS={type="undead",subtype="skeleton"},
		EFF_SKIRMISHER_DIRECTED_SPEED={move_speed_bonus=.5,compass="north"},
		EFF_ELEMENTAL_HARMONY={type="FIRE"},EFF_THROWING_KNIVES={stacks=4},
		EFF_DEFENSIVE_GRAPPLING={throws=1.5,chance=40},EFF_CRYSTAL_BUFF={name="SECRET"},
	}
	a.x, a.y = 13,7
	for _, name in ipairs(curses) do
		local id = "EFF_CURSE_OF_"..name
		a[id], samples[id] = id,{level=3,unlockLevel=4}
	end
	for id, params in pairs(samples) do
		params.dur = 3
		a.tmp = {[id]=params}
		local d = defs[id]
		local expected = Info.sanitizeMarkup(d.long_desc(a,params))
		local charges = d.charges and Info.stripColorCodes(tostring(d.charges(a,params))) or nil
		for _, authorized in ipairs{false,true} do
			local r = assert(row({effects=Info.extractEffects(a,true,authorized)},id))
			if id=="EFF_CRYSTAL_BUFF" and not authorized then
				assert(not (r.desc or ""):find("SECRET"))
			elseif r.desc~=expected or r.charges~=charges then
				print(locale,id,authorized,r.desc or "<missing>",expected,r.charges,charges)
				failures = failures+1
			end
		end
	end
	assert(calls==0 and a.talents_cd.T_THROWING_KNIVES==99887)
	local function actorRow(id, params, trusted)
		a.tmp = {[id]=params}
		return assert(row({effects=Info.extractEffects(a,true,trusted)},id))
	end
	local chromatic = actorRow("EFF_CHROMATIC_RESISTANCE",{type="COLD",power=11,dtype={name="SECRET"}},false)
	assert(not chromatic.charges and not chromatic.desc:find("SECRET"))
	local block = samples.EFF_DEFENSIVE_GRAPPLING
	a.inven[1][1] = {name="SECRET",identified=false,identify=poison}
	assert(actorRow("EFF_DEFENSIVE_GRAPPLING",block,false).desc==defs.EFF_DEFENSIVE_GRAPPLING.long_desc(a,block))
	assert(not a.inven[1][1].identified and calls==0)
	a.inven[1][1] = nil
	for _, element in ipairs{"FIRE","ACID","LIGHTNING","NATURE","COLD"} do
		local params = {type=element,dur=5}
		assert(actorRow("EFF_ELEMENTAL_HARMONY",params,false).desc==defs.EFF_ELEMENTAL_HARMONY.long_desc(a,params))
	end
	local other = combatActor()
	other.__CLASSNAME, other.name = "mod.class.NPC", "SECRET"
	other.tmp = {EFF_STALKED={damageChange=13},EFF_STALKER={bonus=2}}
	other.hasEffect, other.EFF_STALKED, other.EFF_STALKER = Eff.hasEffect, "EFF_STALKED", "EFF_STALKER"
	other.getName, other.getInven = poison, poison
	for _, id in ipairs{"EFF_STALKER","EFF_STALKED"} do
		local r = actorRow(id,{dur=3,src=other,target=other,bonus=2},false)
		assert(r.desc and not r.desc:find("SECRET") and not r.desc:find("99887") and calls==0,id)
	end
	game.party.findMember = function() return a end
	a.quests, a.hasQuest = {test={name="Private Challenge"}}, Quests.hasQuest
	local q = {id_challenge_quest="test",dur=2}
	assert(actorRow("EFF_ZONE_AURA_CHALLENGE",q,true).desc==defs.EFF_ZONE_AURA_CHALLENGE.long_desc(a,q))
	assert(not actorRow("EFF_ZONE_AURA_CHALLENGE",q,false).desc)
	local knives = Talents.talents_def.T_THROWING_KNIVES
	local method = knives.knivesInfo
	knives.knivesInfo = poison
	local rejected = actorRow("EFF_THROWING_KNIVES",{dur=1,stacks=4},false)
	assert(not rejected.desc and rejected.charges=="4" and calls==0)
	knives.knivesInfo = method
	local function inspect(id, sheet)
		return row({effects=Info.extractEffects(h.boss, sheet, false)}, id)
	end
	local level = game.level
	game.level = setmetatable({}, {__index=poison})
	h.boss.tmp.EFF_PREDATOR = {power=30}
	for _, sheet in ipairs{true,false} do
		local text = inspect("EFF_PREDATOR",sheet).desc
		assert(text and text:find("30",1,true) and not text:find("SECRET") and calls==0)
	end
	h.boss.tmp.EFF_PREDATOR, game.level = nil, level
	for _, id in ipairs{"EFF_PRESSURE_SUIT", "EFF_AUTOMATED_REPAIR_SYSTEM"} do
		defs[id] = {id=id,name=id:sub(5),desc=id,long_desc=poison}
		h.boss.tmp[id] = {dur=1}
		assert(not inspect(id,true).desc and calls==0)
		defs[id], h.boss.tmp[id] = nil, nil
	end
	local d = defs.EFF_CELERITY
	local fn, charges, display = d.long_desc, d.charges, d.display_desc
	local params = h.boss.tmp[d.id]
	local fmt, rolls = string.format, rng
	params.speed = nil
	local broken = inspect(d.id, true)
	assert(not broken.desc and broken.charges=="3" and broken.name==display(h.boss,params))
	assert(fmt==string.format and rolls==rng)
	params.speed = .12
	for _, sheet in ipairs{true,false} do
		assert(inspect(d.id,sheet).desc==fn(h.boss,params))
		d.long_desc, d.charges, d.display_desc = poison, poison, poison
		local rejected = inspect(d.id,sheet)
		assert(rejected and not rejected.desc and not rejected.charges and rejected.name==d.desc and calls==0)
		local fake = assert(loadstring("return function() return poison() end","@/data/timed_effects/magical.lua"))
		d.long_desc = setfenv(fake,{poison=poison,TemporaryEffects=Eff})()
		assert(not inspect(d.id,sheet).desc and calls==0)
		d.long_desc, d.charges, d.display_desc = fn, charges, display
		h.boss.tempeffect_def = {[d.id]={name=d.name,id=d.id,desc=d.desc,long_desc=poison}}
		assert(not inspect(d.id,sheet).desc and calls==0)
		h.boss.tempeffect_def = defs
	end
	local panic = h.boss.tmp.EFF_PANICKED
	panic.src = nil
	assert(inspect("EFF_PANICKED",true).desc:find(_t"something",1,true))
	panic.src = source
	local known = row({effects=Info.extractEffects(h.boss,true,false,h.boss,source)}, "EFF_PANICKED")
	assert(known.desc:find(source.name,1,true) and calls==0)
	source.__CLASSNAME = "mod.class.Object"
	assert(not inspect("EFF_PARASITIC_LEECHES",true).desc and calls==0)
	source.__CLASSNAME = "mod.class.NPC"
	source.inc_damage, source.combatGetDamageIncrease = {all=20}, Combat.combatGetDamageIncrease
	local leeches = defs.EFF_PARASITIC_LEECHES
	assert(inspect(leeches.id,true).desc==leeches.long_desc(h.boss,h.boss.tmp[leeches.id]))
	assert(source.inc_damage.all==20 and calls==0)
	source.inc_damage = nil
end
assert(failures==0, failures.." effect mismatches")
print("Mobile status effects: PASS")
