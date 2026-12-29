-- Batch 95 mobile information parity and static inscription regression tests.
local finish = os.exit
-- Reuse the existing engine fixtures. Each installs incompatible global game,
-- package and class state, so run each prefix in a fresh guarded interpreter.
local fixture_id = 0
local function runFixture(name, marker, checks)
	fixture_id = fixture_id + 1
	if not arg[1] then
		assert(os.execute("/usr/bin/luajit tests/mobile_info_parity_95_test.lua " .. fixture_id) == 0, name)
	elseif tonumber(arg[1]) == fixture_id then
		local file = assert(io.open("tests/" .. name .. ".lua"))
		local source = file:read("*a")
		file:close()
		local start = assert(source:find(marker, 1, true), name)
		assert(loadstring(source:sub(1, start - 1) .. "\n" .. checks, "@" .. name))()
		finish(0)
	end
end

runFixture("mobile_dialogs_qol_86_test", "-- Helper to build realistic quests", [[
for _, loc in ipairs(LOCALES) do
	resetGame(320, 240, 1, true, loc, 300)
	mock_safe = {x=0, y=10, w=320, h=220}
	for _, cls in ipairs{Button, Textzone, Numberbox, Dialog, GetQuantity} do
		for k, v in pairs(Base) do if k:match("^font") then cls[k] = v end end
	end
	local d = GetQuantity.new("Set action radius", "Choose a radius", 50, 100, function() end, 1)
	game:registerDialog(d)
	assert(not d.c_prompt and d.title:find("[1..100]", 1, true), d.title)
	checkDialogGeometry(d, "quantity")
	assert(failed == 0)
end
resetGame(800, 600, 1, false, "en_US", 100)
local desktop = GetQuantity.new("Quantity", "Choose", 50, 100, function() end, 1)
assert(desktop.title == "Quantity" and desktop.c_box.title == "Choose: ")
]])

runFixture("mobile_options_dialogs_89_test", "-- 1. TreeList Opt-In", [[
mock_mobile, mock_android, mock_offline = true, true, true
for _, zh in ipairs{true, false} do
	mock_zh = zh
	applyFontsForScale(300)
	resetSettings()
	resetGame(320, 240, 1, {x=0, y=0, w=320, h=240})
	local d = GetQuantitySlider.new("Font Scale %", "A very long range prompt from 50 to 300", 150, 50, 300, 5, function() end)
	game:registerDialog(d)
	assert(d.title:find("[50..300]", 1, true) and d.font_bold:size(d.title) <= d.iw)
	local box, ok, cancel = unpack(d.uis)
	assert(box.y + box.ui.h <= math.min(ok.y, cancel.y))
	assert(ok.x + ok.ui.w <= cancel.x and cancel.x + cancel.ui.w <= d.w)
end
mock_mobile, mock_android = false, false
applyFontsForScale(100)
resetGame(800, 600, 1, {x=0, y=0, w=800, h=600})
local desktop = GetQuantitySlider.new("Scale", "Choose", 100, 50, 300, 5, function() end)
assert(desktop.title == "Scale" and desktop.c_box.title == "Choose: ")
]])

runFixture("mobile_chat_dialogs_87_test", "-- 2a. 1-tap instant execution", [[
	setEnv(320, 240, 1, true, false)
	makeGame()
	local chat = makeNormalChat()
	local d = ModChat.new(chat, "welcome", 300)
	local original = d.text
	for _, height in ipairs{125, 120} do
		local rows = d:_buildMobileChatUIs(height)
		assert(d.c_desc.text == "Sun Paladin\n" .. original and d.text == original)
		assert(rows[1].top + d.c_desc.h <= rows[2].top and rows[2].top + d.c_list.h <= height)
	end
	d:_buildMobileChatUIs(190)
	assert(d.c_mobile_header and d.c_desc.text == original)
	setEnv(800, 600, 1, false, false)
	makeGame()
	local desktop = ModChat.new(chat, "welcome", 500)
	assert(desktop.c_desc.text == original and not desktop.c_mobile_header)
end
]])
do
	local geometry = [=[
local function checkLayout(d)
	local rects = {}
	for _, u in ipairs(d.uis) do
		if not u.hidden and not u.ui.hide and u.ui ~= d.t_messages then
			local x, y = u.x - d.ix, u.y - d.iy
			local r, b = x + u.ui.w, y + u.ui.h
			assert(x >= 0 and y >= 0 and r <= d.iw and b <= d.ih, "widget out of bounds")
			for _, v in ipairs(rects) do
				assert(x >= v.r or y >= v.b or r <= v.x or b <= v.y, "overlapping controls")
			end
			rects[#rects+1] = {x=x, y=y, r=r, b=b}
		end
	end
end
]=]
	runFixture("mobile_levelup_ui_91_test", "-- 1. TalentTrees:", geometry .. [=[
for _, res in ipairs{{320,240,1}, {640,360,1}, {1280,800,2}} do
	for _, locale in ipairs{"en_US","zh_hans"} do
		for _, fs in ipairs{100,140,170} do
			resetEnv(res[1], res[2], res[3], true, locale, fs)
			local actor = makeRichActor{level=5, unused_prodigies=0}
			game.player = actor
			local d = LevelupDialog.new(actor)
			assert(d.mobile_layout_mode == "3col" and not d.b_prodigies.hide)
			checkLayout(d)
			package.loaded["mod.dialogs.UberTalent"] = {new=function(a) return {actor=a} end}
			clickWidget(d, d.b_prodigies)
			assert(game.registered[1].actor == actor and actor.unused_prodigies == 0)
		end
	end
end
resetEnv(1280,800,1,false,"en_US",100)
assert(not LevelupDialog.new(makeRichActor()).mobile_layout_mode)
]=])
	runFixture("mobile_talents_hotkeys_88_test", "-- SECTION 1:", geometry .. [=[
for _, res in ipairs{{320,240,1}, {640,360,1.5}, {640,360,1}} do
	for _, zh in ipairs{false,true} do
		for _, fs in ipairs{100,140,170} do
			setFontScale(fs)
			resetGame(res[1], res[2], res[3], zh)
			local actor = makeActor(7)
			game.player = actor
			actor.getTalentFullDescription = function() return ("Full talent text\n"):rep(50) end
			local calls = 0
			local items = {
				{id="T_FLAME", kind="talent", name="Flame", talent=actor.talents_def.T_FLAME},
				{id="SECRET", kind="inventory", name="SECRET", use_talent={name="SECRET"},
					object={isIdentified=function() return false end, desc="SECRET",
						getDesc=function() calls=calls+1 return "SECRET" end}},
			}
			local d = MobileHotkeyPicker.new{player=actor, items=items, has_cur=true, cur_kind="talent"}
			checkLayout(d)
			if res[1] == 640 and res[3] == 1 then
				assert(d.c_desc and not d.b_details)
			else
				assert(not d.c_desc and d.b_details.text == (zh and "详情" or "Details"))
				d:selectIndex(1)
				d.b_details.fct()
				local popup = game.dialogs[1]
				local tz = popup.uis[1].ui
				assert(tz.scrollbar and tostring(tz.text):find("Full talent text",1,true))
				checkLayout(popup)
				d:selectIndex(2)
				d.b_details.fct()
				assert(not tostring(game.dialogs[2].uis[1].ui.text):find("SECRET") and calls == 0)
				local obj = items[2].object
				obj.getName = function(_, opts)
					calls = calls + 1
					return opts.force_id and "SECRET key" or "SECRET display"
				end
				local fallback = zh and "未鉴定物品" or "Unidentified item"
				for _, field in ipairs{"object", "obj"} do
					items[2].object, items[2].obj = nil, nil
					items[2][field] = obj
					for _, method in ipairs{false, function() error("SECRET") end, function() return nil end} do
						obj.isIdentified = method or nil
						obj.getUnidentifiedName = method or nil
						d.b_details.fct()
						local text = tostring(game.dialogs[#game.dialogs].uis[1].ui.text)
						assert(text:find(fallback, 1, true) and not text:find("SECRET"), text)
						assert(not d:_formatNarrowHeader(items[2]):find("SECRET") and calls == 0)
					end
					obj.getUnidentifiedName = function() return "safe rod" end
					assert(d:_formatDetailText(items[2]):find("safe rod", 1, true) and calls == 0)
				end
				local count = #game.dialogs
				game.player = nil
				d.b_details.fct()
				assert(#game.dialogs == count)
			end
		end
	end
end
is_mobile_flag = false
resetGame(320,240,1,false)
game.player = makeActor(7)
local desktop = MobileHotkeyPicker.new{player=game.player,items={{id="T_FLAME",kind="talent"}}}
assert(not desktop.b_details)
local legacy = {kind="inventory", use_talent={name="Legacy activation"}, object={
	getName=function(_, opts) return opts.force_id and "Legacy key" or "Legacy label" end,
	getDesc=function() return "Legacy description" end,
}}
local detail = desktop:_formatDetailText(legacy)
assert(detail:find("Legacy label") and detail:find("Legacy activation") and detail:find("Legacy description"))
assert(desktop:_formatNarrowHeader(legacy):find("Legacy activation"))
]=])
end
do
	local inspect = [=[
local sentinel, calls = {}, 0
actor.__inscription_data_fake = sentinel
local function trap() calls = calls + 1; error("Dynamic inspection") end
_G.rng = setmetatable({}, {__index = function() return trap end})
local scroll = {
	name = "Healing Infusion", type = "scroll", subtype = "infusion",
	isIdentified = function() return true end, encumber = 0.1,
	inscription_talent = "INFUSION:_HEALING", inscription_data = {cooldown=10, heal=145},
	getName = trap, getDesc = trap, _price_buy = 30,
}
-- List generation must skip the dynamic #INSCRIPTION# suffix and keep
-- the original object identity for selection, pricing and trading.
local inv = d.c_store or d.c_inven
local original = inv.inven
scroll.forAllStack = function(self, f) f(self) end
scroll.getDisplayColor = function() return {255,255,255} end
scroll.getName = function(self, opts)
	if not opts or not opts.no_add_name then return trap() end
	return self.name
end
inv.inven = {scroll}
inv:generateList(true)
assert(inv.inven_list[1].object == scroll and inv.inven_list[1].sortname == scroll.name)
assert(inv.inven_list[1].name:find("(heal 145; cd 10)", 1, true), inv.inven_list[1].name)
local rendered
local switch = d.c_desc.switchItem
d.c_desc.switchItem = function(self, key, text, force)
	assert(force)
	rendered = tostring(text)
	return switch(self, key, text, force)
end
d:updateMobileDetail({object=scroll})
assert(rendered:find("Category: infusion", 1, true) and rendered:find("Weight: 0.1", 1, true), rendered)
assert(rendered:lower():find("poison") and rendered:lower():find("disease"), rendered)
if d.c_store then assert(rendered:find("Price: 30", 1, true), rendered) end
for key, effect in pairs{
	["INFUSION:_WILD"]="resist all", ["INFUSION:_MOVEMENT"]="immunity",
	["INFUSION:_HEROISM"]="Die at", ["INFUSION:_REGENERATION"]="Regenerate",
	["RUNE:_SHATTER_AFFLICTIONS"]="cross-tier", ["RUNE:_SHIELDING"]="absorbs",
	["RUNE:_TELEPORTATION"]="minimum distance", ["RUNE:_MANASURGE"]="regeneration",
	["TAINT:_DEVOURER"]="per removal", ["ADDON:_EXTRA"]="Heal: 145",
} do
	scroll.inscription_talent = key
	scroll.inscription_data.custom = "value"
	d:updateMobileDetail({object=scroll})
	assert(rendered:find(effect, 1, true), rendered)
	assert(not rendered:find("custom", 1, true), "internal field must not leak: " .. rendered)
end
scroll.name, scroll.subtype, scroll.inscription_data.extra = "SECRET", "SECRET", "SECRET"
scroll.unid_name = "SECRET"
local function broken() error("SECRET") end
local function empty() return nil end
scroll.wornInven = broken
if not d.c_store then
	assert(d.c_desc_header)
	assert(not d:getMobileDetailHeaderText({object=scroll}):find("SECRET"))
end
for _, identify in ipairs{false, broken, empty, function() return false end} do
	scroll.isIdentified = identify or nil
	for _, lookup in ipairs{false, broken, empty} do
		scroll.getUnidentifiedName = lookup or nil
		d:updateMobileDetail({object=scroll})
		inv:generateList(true)
		local row = inv.inven_list[1]
		assert(row.sortname == "Unidentified item", row.sortname)
		assert(rendered:find("Unidentified item", 1, true), rendered)
		assert(not (row.name .. row.sortname .. row.cat .. rendered):find("SECRET"))
	end
end
inv.inven = original
assert(not rendered:find("SECRET") and not rendered:lower():find("poison"), rendered)
assert(rendered:find("Category: scroll", 1, true), rendered)
assert(actor.__inscription_data_fake == sentinel and calls == 0)
]=]
	runFixture("mobile_store_ui_90_test", "-- 1. 3-Col Simultaneous Layout", [=[
mock_mobile = true
local g = resetEnv(320, 240, 1, "en_US", 170)
local actor, store, shop, bag, price = makeActorAndStore({money=12345.67})
g.player = actor
local d = ShowStore.new("Shop", shop, bag, nil, nil, function() end, function() return "" end, price, true, true, nil, store, actor)
g:registerDialog(d)
verifyDialogGeometry(d, "Narrow price and purse")
assert(failed == 0)
local cols = d.c_store.columns
assert(#cols == 2 and cols[1].display_prop == "name" and cols[2].name == "Price", #cols)
local info = d.c_mobile_info
assert(info.h >= info.font_h * 2 and info._mobile_second_tex and info.text:find("\n"))
assert(info.text:find("150") and info.text:find("22/110", 1, true) and info.text:find("12345.67", 1, true))
]=] .. inspect .. [=[
assert(rng_calls == 0)
local function invalidDraw() error("Invalid texture rendered") end
local texture = {toScreenFull=invalidDraw}
info._mobile_single_tex = {}
for _, bad in ipairs{{w=10,h=10}, {t=texture,w=0,h=5}, {t=texture,w=5,h=0}, {t=texture}} do
	info._mobile_second_tex = bad
	info:display(0, 0)
end
for _, case in ipairs{{"store",-1,"-"}, {"store",0,"0"}, {"inven",-1,"-"}, {"inven",0,"-"}, {"inven",10,"10"}} do
	d.selected_side = case[1]
	d._getMobileItemPrice = function(_, mode)
		assert(mode == (case[1] == "store" and "buy" or "sell"))
		return case[2]
	end
	d:updateMobileDetail({object=scroll})
	assert(rendered:find("Price: " .. case[3] .. " |", 1, true), rendered)
end
-- Batch 100: ShowStore c_store uses actor_actor (player) stats rather than
-- store_actor (shopkeeper) stats, differentiates identical-name inscriptions
-- with different rolls directly in shop rows, and keeps unidentified fail-closed.
assert(d.c_store.stat_actor == actor and d.c_inven.stat_actor == actor)
actor.getStat = function(_, st) return st == "cun" and 50 or 20 end
store.getStat = function() return 999 end
local function makeShopScroll(name, tal, idata, identified, unid_name)
	return {
		name = name, type = "scroll", subtype = "infusion", encumber = 0.1,
		isIdentified = function() return identified ~= false end,
		getUnidentifiedName = function() return unid_name or "mysterious infusion" end,
		inscription_talent = tal, inscription_data = idata,
		forAllStack = function(self, f) f(self) end,
		getDisplayColor = function() return {255,255,255} end,
		getEntityFinalTexture = function() return nil end,
		getName = function(self, opts)
			if not opts or not opts.no_add_name then error("TRAP: must pass no_add_name=true") end
			return self.name
		end,
		_price_buy = 25,
	}
end
local mov_a = makeShopScroll("Movement Infusion of the Sneak", "INFUSION:_MOVEMENT",
	{ speed = 500, cooldown = 12, use_stat = "cun", use_stat_mod = 2 })
local mov_b = makeShopScroll("Movement Infusion of the Sneak", "INFUSION:_MOVEMENT",
	{ speed = 420, cooldown = 16, use_stat = "cun", use_stat_mod = 2 })
local reg_a = makeShopScroll("Regeneration Infusion", "INFUSION:_REGENERATION",
	{ heal = 120, dur = 5, cooldown = 13 })
local reg_b = makeShopScroll("Regeneration Infusion", "INFUSION:_REGENERATION",
	{ heal = 80, dur = 5, cooldown = 17 })
local unid_mov = makeShopScroll("SECRET Movement Infusion", "INFUSION:_MOVEMENT",
	{ speed = 777, cooldown = 9 }, false, "strange green infusion")
d.c_store.inven = { mov_a, mov_b, reg_a, reg_b, unid_mov }
for _, loc in ipairs{ "en_US", "zh_hans" } do
	config.settings.locale = loc
	d.c_store:generateList(true)
	local r1, r2, r3, r4, r5 = d.c_store.inven_list[1], d.c_store.inven_list[2], d.c_store.inven_list[3], d.c_store.inven_list[4], d.c_store.inven_list[5]
	assert(r1.name ~= r2.name and r1.sortname == r2.sortname, loc .. " movement rows must differ while sortname stays clean")
	assert(r3.name ~= r4.name and r3.sortname == r4.sortname, loc .. " regen rows must differ while sortname stays clean")
	if loc == "zh_hans" then
		assert(r1.name:find("(600%移速; 冷却12)", 1, true), r1.name)
		assert(r2.name:find("(520%移速; 冷却16)", 1, true), r2.name)
		assert(r3.name:find("(回复 120; 冷却 13)", 1, true) and not r3.name:find("/5回", 1, true), r3.name)
		assert(r4.name:find("(回复 80; 冷却 17)", 1, true) and not r4.name:find("/5回", 1, true), r4.name)
	else
		assert(r1.name:find("(600% speed; cd 12)", 1, true), r1.name)
		assert(r2.name:find("(520% speed; cd 16)", 1, true), r2.name)
		assert(r3.name:find("(heal 120; 13 cd)", 1, true) and not r3.name:find("/5t", 1, true), r3.name)
		assert(r4.name:find("(heal 80; 17 cd)", 1, true) and not r4.name:find("/5t", 1, true), r4.name)
	end
	assert(not r1.name:find("2498", 1, true), "must not use shopkeeper stats: " .. r1.name)
	assert(r5.name == "strange green infusion" and not r5.name:find("777", 1, true) and not r5.name:find("SECRET", 1, true), r5.name)
end
-- Batch 101d: Verify BOTH narrow 2-pane (320x240) and wide 3-pane (900x480)
-- ShowStore widths render scaled inscription comparison (-90 red, NOT +10 green!),
-- tagged inscription scroll rows, and unidentified public fields cleanly.
for _, dims in ipairs({ {320, 240, 1}, {900, 480, 1} }) do
	local gw = resetEnv(dims[1], dims[2], dims[3], "en_US", 100)
	local act2, st2, shp2, bg2, pr2 = makeActorAndStore({ money = 500 })
	act2.getStat = function(_, st) return st == "str" and 50 or 20 end
	act2.inscriptions_data["INFUSION:_HEALING_1"] = { cooldown = 12, heal = 100, use_stat = "str", use_stat_mod = 2 }
	local plain_heal = makeShopScroll("Healing Infusion", "INFUSION:_HEALING", { cooldown = 12, heal = 110 })
	plain_heal.__tagged = "keep #1"
	plain_heal.__transmo = true
	plain_heal.power_source = { nature = true }
	local unid_stack = makeShopScroll("SECRET BOW", nil, nil, false, "rough yew bow")
	unid_stack.inscription_talent = nil
	unid_stack.stacked = { { encumber = 0.1 }, { encumber = 0.1 } }
	unid_stack.__tagged = "loot #2"
	unid_stack.slot_forbid = "OFFHAND"
	shp2 = { plain_heal, unid_stack }
	gw.player = act2
	local d2 = ShowStore.new("Shop", shp2, bg2, nil, nil, function() end, function() return "" end, pr2, true, true, nil, st2, act2)
	gw:registerDialog(d2)
	assert((dims[1] >= 680) == (d2._mobile_three_pane == true))
	-- Shop list row has short value AND sanitized tag once (zero '#' inside tag)
	local r_heal = d2.c_store.inven_list[1].name
	assert(r_heal:find("(heal 110; cd 12)", 1, true) and r_heal:find("#ORANGE#=keep 1=#LAST#", 1, true), r_heal)
	local _, tag_cnt = r_heal:gsub("=keep 1=", "")
	assert(tag_cnt == 1, "no duplicate tag suffix: " .. r_heal)
	-- Unidentified stacked + tagged item shows x3 and sanitized tag, zero SECRET
	local r_unid = d2.c_store.inven_list[2].name
	assert(r_unid:find("rough yew bow x3", 1, true) and r_unid:find("#ORANGE#=loot 2=#LAST#", 1, true) and not r_unid:find("SECRET", 1, true), r_unid)
	-- Select plain_heal -> detail shows RED -90 (200 -> 110), transmo leave-level warning, and nature power source
	local out_desc = nil
	local orig_sw2 = d2.c_desc.switchItem
	d2.c_desc.switchItem = function(self, k, txt, f)
		out_desc = tostring(txt)
		return orig_sw2(self, k, txt, f)
	end
	d2:updateMobileDetail({ object = plain_heal })
	assert(out_desc:find("Heal 110(#LIGHT_RED#-90#LAST#)", 1, true), "P0 #01 store detail must show RED -90: " .. tostring(out_desc))
	assert(not out_desc:find("+10", 1, true), "P0 #01 must NOT show misleading +10: " .. tostring(out_desc))
	assert(out_desc:find("automatically be transmogrified", 1, true) and out_desc:find("nature", 1, true), out_desc)
	d2:updateMobileDetail({ object = unid_stack })
	assert(out_desc:find("rough yew bow x3", 1, true) and out_desc:find("both hands", 1, true) and not out_desc:find("SECRET", 1, true), out_desc)
end
config.settings.locale = "en_US"
assert(actor.__inscription_data_fake == sentinel and rng_calls == 0)
]=])
	runFixture("mobile_inventory_3pane_82_test", "-- 1. Full 3-pane layout matrix", [=[
mock_mobile = true
Inventory.default_tabslist = makeTabs
config.settings.locale = "en_US"
resetGame(800, 400)
local actor = makeFullActor({equipdoll="alchemist_golem", no_quick_switch=true})
actor.name = "Iron Golem"
game.player = makeFullActor()
local d = ShowEquipInven.new(function() return "Equipment" end, actor, nil, function() end)
assert(d.title():find("Iron Golem", 1, true) and d.title():find("Equipment", 1, true))
]=] .. inspect .. [=[
scroll.isIdentified = function() return true end
scroll.subtype = "infusion"
scroll.stacked = {{encumber=1.2}, {encumber=2}}
d:updateMobileDetail({object=scroll})
assert(rendered:find("Weight: 0.1", 1, true) and rendered:find("Total: 3.3", 1, true), rendered)
-- Batch 100: ShowEquipInven uses self.actor (inspected ally/golem, NOT overriding with game.player)
-- for inscription scaling, and preserves [3] hotkey badges alongside short numerical suffixes.
actor.getStat = function(_, st) return st == "dex" and 40 or 10 end
game.player.getStat = function() return 999 end
local ally_heal = {
	name = "Healing Infusion", type = "scroll", subtype = "infusion", encumber = 0.1,
	isIdentified = function() return true end,
	inscription_talent = "INFUSION:_HEALING",
	inscription_data = { heal = 105, cooldown = 11, use_stat = "dex", use_stat_mod = 2 },
	forAllStack = function(self, f) f(self) end,
	getDisplayColor = function() return {255,255,255} end,
	getName = function(self, opts)
		if not opts or not opts.no_add_name then error("TRAP: must pass no_add_name=true") end
		return self.name
	end,
}
local ally_unid = {
	name = "SECRET Rune", type = "scroll", subtype = "rune", encumber = 0.1,
	isIdentified = function() return false end,
	getUnidentifiedName = function() return "glowing rune" end,
	inscription_talent = "RUNE:_SHIELDING",
	inscription_data = { power = 300, dur = 5, cooldown = 14 },
	forAllStack = function(self, f) f(self) end,
	getDisplayColor = function() return {255,255,255} end,
	getName = function() error("TRAP: unidentified getName") end,
}
d.c_inven.inven = { ally_heal, ally_unid }
d.c_inven:generateList(true)
-- Ally dex=40 * mod=2 = +80 -> 105 + 80 = 185 (NOT game.player's 999*2+105 = 2103!)
assert(d.c_inven.inven_list[1].name:find("(heal 185; cd 11)", 1, true), d.c_inven.inven_list[1].name)
assert(not d.c_inven.inven_list[1].name:find("2103", 1, true), d.c_inven.inven_list[1].name)
assert(d.c_inven.inven_list[1].sortname == "Healing Infusion", d.c_inven.inven_list[1].sortname)
assert(not d.c_inven.inven_list[2].name:find("300", 1, true) and not d.c_inven.inven_list[2].name:find("SECRET", 1, true), d.c_inven.inven_list[2].name)
-- Now verify hotkey [3] badge coexists cleanly when inspecting player's own bag
game.player = actor
actor.hotkey = { [3] = { "inventory", "Healing Infusion" } }
actor.nb_hotkey_pages = 1
actor.hotkey_page = 1
d.c_inven:generateList(true)
local hk_row_name = d.c_inven.inven_list[1].name
assert(hk_row_name:find("Healing Infusion (heal 185; cd 11)", 1, true) and hk_row_name:find("[3]", 1, true), hk_row_name)
assert(actor.__inscription_data_fake == sentinel)
]=])
end
-- Register all production inscription talents with their real short names,
-- range and action speeds. Trap every dynamic description path.
if not arg[1] then
	local calls, count = 0, 0
	local function forbidden()
		calls = calls + 1
		error("Dynamic inscription callback")
	end
	local sentinel = {}
	local actor = {
		talents_def = {}, life = 50, max_life = 100, mana_regen = 2,
		getStat = function(_, id) return id == "wil" and 40 or 10 end,
		inscriptions_stat_multiplier = 0.25, shield_factor = 10, shield_dur = 1,
		preUseTalent = forbidden, getInscriptionData = forbidden, getTalentFullDescription = forbidden,
	}
	setmetatable(actor, {
		__index = {__inscription_data_fake = sentinel},
		__newindex = forbidden,
	})
	local function load(path, env)
		env = setmetatable(env or {}, {__index = _G})
		env._t = function(s) return s end
		env.util = {isZhHans = function() return false end}
		env.rng = setmetatable({}, {__index = function() return forbidden end})
		env.math = setmetatable({random = forbidden}, {__index = math})
		return setfenv(assert(loadfile("game/modules/tome/" .. path)), env)()
	end
	load("data/talents/misc/inscriptions.lua", {
		table = setmetatable({clone = function(t)
			local copy = {}
			for k, v in pairs(t) do copy[k] = v end
			return copy
		end}, {__index = table}),
		newTalent = function(t)
			t.short_info, t.info, t.old_info, t.action = forbidden, forbidden, forbidden, forbidden
			actor.talents_def["T_" .. t.short_name] = t
		end,
	})
	local compare = load("class/uiset/MobileCompare.lua")
	local data = {
		cooldown = 13, heal = 100, shield = 40, power = 70, die_at = 200, effects = 2,
		speed = 500, range = 20, mana = 200, dur = 6, use_stat = "wil", use_stat_mod = 0.2,
		what = {physical = true, mental = true, magical = true}, wards = {COLD = 3},
	}
	local item = {
		isIdentified = function() return true end, getName = forbidden, getDesc = forbidden,
		inscription_data = data,
	}
	local expected = {
		["INFUSION:_WILD_GROWTH"] = {"Radius: 5"},
		["INFUSION:_SUN"] = {"Radius: 20"},
		["RUNE:_BITING_GALE"] = {"Radius: 6"},
		["RUNE:_ACID_WAVE"] = {"Radius: 6"},
		["RUNE:_MIRROR_IMAGE"] = {"randomly selected enemy"},
		["INFUSION:_HEALING"] = {"Use Speed: Instant", "Heal 110", "wound", "poison", "disease"},
		["INFUSION:_WILD"] = {"Use Speed: Instant", "magical, mental, physical", "cross-tier", "80% resist all"},
		["INFUSION:_REGENERATION"] = {"110 life over 6 turns"},
		["INFUSION:_HEROISM"] = {"Use Speed: Instant", "-500 life", "-750 for 9 turns"},
		["INFUSION:_MOVEMENT"] = {"Use Speed: Instant", "510%", "stun, pin and daze immunity"},
		["RUNE:_SHATTER_AFFLICTIONS"] = {"Use Speed: Instant", "1 physical, 1 mental and 1 magical", "55 per", "4 turns", "75%"},
		["RUNE:_SHIELDING"] = {"Use Speed: Instant", "88 damage for 7 turns"},
		["RUNE:_TELEPORTATION"] = {"range of 30", "minimum distance 15"},
		["RUNE:_BLINK"] = {"Range: 30"},
		["RUNE:_HEAT_BEAM"] = {"Use Speed: Instant", "Range: 20"},
		["RUNE:_MANASURGE"] = {"10.5 mana", "210%", "25.2 extra"},
		["RUNE:_PRISMATIC"] = {"3 cold"},
		["TAINT:_DEVOURER"] = {"Use Speed: Instant", "Range: 5", "up to 2", "Heal 110 per removal"},
		["TAINT:_PURGING"] = {"16 turns", "physical debuff"},
	}
	local ranged_keys = {
		["RUNE_OF_THE_RIFT"] = true, ["RUNE:_BLINK"] = true, ["RUNE:_DISSIPATION"] = true,
		["TAINT:_DEVOURER"] = true, ["TAINT:_TELEPATHY"] = true, ["RUNE:_FROZEN_SPEAR"] = true,
		["RUNE:_HEAT_BEAM"] = true, ["RUNE:_LIGHTNING"] = true, ["INFUSION:_INSIDIOUS_POISON"] = true,
	}
	local function detail()
		local result = assert(compare.buildStaticInscriptionDetail(actor, item, true))
		return type(result) == "table" and result:toString() or result
	end
	for _, talent in pairs(actor.talents_def) do
		local key = talent.short_name:match("^(.+)_1$")
		if key then
			count = count + 1
			item.inscription_talent = key
			local text = detail()
			if talent.no_energy then
				assert(text:find("Use Speed: Instant", 1, true), key .. " missing Use Speed: Instant in " .. text)
			else
				assert(not text:find("Use Speed:", 1, true) and not text:find("\n1 turn\n", 1, true) and not text:find("1 turn ·", 1, true),
					key .. " must omit standard 1-turn speed in " .. text)
			end
			assert(text:find("Cooldown: 13", 1, true), key .. " missing Cooldown: 13 in " .. text)
			assert(not text:find("Range: self", 1, true) and not text:find(" · ", 1, true), key .. " must not show Range: self or middots in " .. text)
			if ranged_keys[key] then
				assert(text:find("Range: ", 1, true), key .. " missing Range: in " .. text)
			else
				assert(not text:find("Range: ", 1, true), key .. " self-only must omit Range: in " .. text)
			end
			for _, fragment in ipairs(expected[key] or {}) do
				assert(text:find(fragment, 1, true), key .. " missing " .. fragment .. " in " .. text)
			end
			for _, leak in ipairs({ "use stat mod", "use stat", "Fields:", "Base:", "Stat bonus", "Clears:", "Slot 1", "Inscription / " }) do
				assert(not text:find(leak, 1, true), key .. " leaked " .. leak .. " in " .. text)
			end
		end
	end
	assert(count == 34)
	item.inscription_talent = "INFUSION:_SUN"
	local sun = detail()
	assert(not sun:find("Range: #WHITE#", 1, true))
	local comparison = compare.buildInscriptionCompareSummary({
		inscriptions={"INFUSION:_SUN_1"}, inscriptions_data={["INFUSION:_SUN_1"]={range=10}},
	}, item)
	assert(comparison:find("Radius 20", 1, true), comparison)
	item.inscription_talent, item.inscription_kind = "INFUSION:_HEALING", "heal"
	assert(not detail():find(" / heal", 1, true), "inscription_kind must not leak onto type line")
	item.inscription_kind = nil
	item.inscription_talent = "RUNE:_CUSTOM_3"
	item.inscription_data = {
		cooldown = 12, power = 85, dur = 4, use_stat = "wil", use_stat_mod = 2.5,
		inc_stat = 10, __id = 3, custom_rate = 2.125, element = "SECRET",
		what = { magical = true }, callback = forbidden,
	}
	local extra = detail()
	assert(extra:find("Cooldown: 12", 1, true) and extra:find("Duration: 4", 1, true) and extra:find("Power: 210", 1, true), extra)
	for _, leak in ipairs({ "custom rate", "SECRET", "Slot 3", "use stat", "use_stat", "inc_stat", "magical", "Fields:", "Base:", "Stat bonus", "Clears:", "Inscription / " }) do
		assert(not extra:find(leak, 1, true), "addon fallback leaked " .. leak .. " in " .. extra)
	end
	item.isIdentified = function() return false end
	assert(compare.buildStaticInscriptionDetail(actor, item, true) == nil)
	assert(actor.__inscription_data_fake == sentinel and next(sentinel) == nil)
	assert(data.inc_stat == nil and calls == 0)
	assert(os.execute("/usr/bin/luajit tests/mobile_info_parity_95_test.lua batch98") == 0, "batch98")
	assert(os.execute("/usr/bin/luajit tests/mobile_info_parity_95_test.lua batch105b") == 0, "batch105b")
elseif arg[1] == "batch98" then
	-- Batch 98 production-fidelity regression:
	--   1. Load REAL production string:toTString() + string.split() + tstring from
	--      game/engines/default/engine/utils.lua using a real PEG lpeg implementation (NOT a stub).
	--   2. Also mirror C sdl_font_draw() (#...# tag scanner in src/core_lua.c) on tstr:toString().
	--   3. Verify 1, 2, AND 3 engraved inscriptions across MobileCompare, ShowEquipInven, ShowStore
	--      in BOTH en_US and zh_hans (with real zh_hans.lua _t("Weight") priority-weight collision).
	package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
	table.insert(package.loaders, 2, function(name)
		if name:sub(1, 4) == "mod." then
			local rel = name:sub(5):gsub("%.", "/") .. ".lua"
			local f, err = loadfile("game/modules/tome/" .. rel)
			if f then return f end
			return "\n\tno file 'game/modules/tome/" .. rel .. "'"
		end
	end)

	-- Real PEG matcher supporting the lpeg subset used by game/engines/default/engine/utils.lua.
	local pat_mt = {}
	local function mkpat(fn) return setmetatable({ _fn = fn }, pat_mt) end
	local function to_pat(x)
		if type(x) == "table" and getmetatable(x) == pat_mt then return x end
		if type(x) == "string" then
			local n = #x
			return mkpat(function(s, i, caps)
				if s:sub(i, i + n - 1) == x then return i + n end
				return nil
			end)
		elseif type(x) == "number" then
			return mkpat(function(s, i, caps)
				if x >= 0 then
					if i + x - 1 <= #s then return i + x end
					return nil
				else
					if i + (-x) - 1 > #s then return i end
					return nil
				end
			end)
		elseif type(x) == "table" then
			return mkpat(function(s, i, caps) return nil end)
		end
		error("unsupported lpeg.P arg: " .. type(x))
	end
	function pat_mt.__add(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r = pa._fn(s, i, caps)
			if r then return r end
			for k = #caps, saved + 1, -1 do caps[k] = nil end
			return pb._fn(s, i, caps)
		end)
	end
	function pat_mt.__mul(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r1 = pa._fn(s, i, caps)
			if not r1 then
				for k = #caps, saved + 1, -1 do caps[k] = nil end
				return nil
			end
			local r2 = pb._fn(s, r1, caps)
			if not r2 then
				for k = #caps, saved + 1, -1 do caps[k] = nil end
				return nil
			end
			return r2
		end)
	end
	function pat_mt.__sub(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			local probe = {}
			if pb._fn(s, i, probe) then return nil end
			return pa._fn(s, i, caps)
		end)
	end
	function pat_mt.__pow(a, n)
		local pa = to_pat(a)
		return mkpat(function(s, i, caps)
			local count = 0
			local pos = i
			while true do
				local saved = #caps
				local nxt = pa._fn(s, pos, caps)
				if not nxt or nxt == pos then
					for k = #caps, saved + 1, -1 do caps[k] = nil end
					break
				end
				pos = nxt
				count = count + 1
				if n < 0 and count >= -n then break end
			end
			if n >= 0 and count < n then return nil end
			return pos
		end)
	end
	function pat_mt.__div(a, repl)
		local pa = to_pat(a)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r = pa._fn(s, i, caps)
			if not r then return nil end
			for k = #caps, saved + 1, -1 do caps[k] = nil end
			local val = (type(repl) == "function") and repl(s:sub(i, r - 1)) or repl
			if caps._subst then
				caps[#caps + 1] = { _sub = true, s = i, e = r, v = val }
			else
				caps[#caps + 1] = val
			end
			return r
		end)
	end
	local real_lpeg = {
		P = to_pat,
		R = function(...)
			local ranges = { ... }
			return mkpat(function(s, i, caps)
				if i > #s then return nil end
				local b = s:byte(i)
				for _, r in ipairs(ranges) do
					if b >= r:byte(1) and b <= r:byte(2) then return i + 1 end
				end
				return nil
			end)
		end,
		S = function(set)
			return mkpat(function(s, i, caps)
				if i > #s then return nil end
				if set:find(s:sub(i, i), 1, true) then return i + 1 end
				return nil
			end)
		end,
		C = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local saved = #caps
				local r = pp._fn(s, i, caps)
				if not r then
					for k = #caps, saved + 1, -1 do caps[k] = nil end
					return nil
				end
				table.insert(caps, saved + 1, s:sub(i, r - 1))
				return r
			end)
		end,
		Ct = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local inner = {}
				local r = pp._fn(s, i, inner)
				if not r then return nil end
				caps[#caps + 1] = inner
				return r
			end)
		end,
		Cs = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local inner = { _subst = true }
				local r = pp._fn(s, i, inner)
				if not r then return nil end
				local out, pos = {}, i
				for k = 1, #inner do
					local entry = inner[k]
					if type(entry) == "table" and entry._sub then
						if entry.s > pos then out[#out + 1] = s:sub(pos, entry.s - 1) end
						out[#out + 1] = tostring(entry.v or "")
						pos = entry.e
					end
				end
				if pos < r then out[#out + 1] = s:sub(pos, r - 1) end
				caps[#caps + 1] = table.concat(out)
				return r
			end)
		end,
		V = function() return mkpat(function() return nil end) end,
		match = function(p, s, init)
			local pp = to_pat(p)
			local caps = {}
			local r = pp._fn(s, init or 1, caps)
			if not r then return nil end
			if #caps == 0 then return r end
			return unpack(caps)
		end,
	}
	package.loaded["lpeg"] = real_lpeg
	_G.lpeg = real_lpeg

	-- Minimal engine globals needed to load REAL game/engines/default/engine/utils.lua unmodified.
	local surf_mt = { __index = {} }
	local font_mt = { __index = {
		size = function(_, s) return #(tostring(s or "")) * 8, 16 end,
		getStyle = function() return "normal" end,
		setStyle = function() end,
		lineSkip = function() return 16 end,
	} }
	_G.core = {
		game = { stdout_write = function() end, getTime = function() return 0 end },
		fov = {},
		display = {
			newSurface = function() return setmetatable({}, surf_mt) end,
			newFont = function() return setmetatable({}, font_mt) end,
			loadImage = function() return nil end,
			breakTextAllCharacter = function() end,
			getBreakTextAllCharacter = function() return false end,
		},
	}
	_G.fs = {
		exists = function() return false end,
		getRealPath = function(p) return p end,
		getPathSeparator = function() return "/" end,
		list = function() return {} end,
		open = function() return nil end,
	}
	_G.util = {}
	_G.rng = {}
	_G.config = { settings = { locale = "en_US", mobile_ui = true } }
	package.loaded["config"] = _G.config

	-- Load REAL production engine.utils (defines REAL string.toTString, string.split, tstring).
	require "engine.utils"
	assert(type(string.toTString) == "function" and type(tstring) == "table")

	-- Confirm real zh_hans.lua translates "Weight" to AI priority weight (the exact production collision).
	local zh_file = assert(io.open("game/modules/tome/data/locales/zh_hans.lua", "r"))
	local zh_src = zh_file:read("*a")
	zh_file:close()
	local zh_weight_val = zh_src:match('t%("Weight",%s*"([^"]+)",%s*"_t"%)')
	assert(zh_weight_val == "权重", "expected zh_hans.lua Weight -> 权重, got " .. tostring(zh_weight_val))

	local current_zh = false
	_G.util.isZhHans = function() return current_zh end
	_G.util.isMobileUI = function() return true end
	local zh_overrides = {
		["Weight"] = zh_weight_val, -- Real zh_hans.lua AI-weight collision
		["Category"] = "分类",
		["Unknown"] = "未知",
		["Price"] = "价格",
		["Instant"] = "瞬发技能",
		["Empty"] = "空",
	}
	_G._t = function(s)
		if current_zh and zh_overrides[s] then return zh_overrides[s] end
		return s
	end

	-- Mirror C sdl_font_draw() (#...# greedy pair scanner from src/core_lua.c:3416-3545).
	local function simulateSdlFontDraw(str)
		local drawn = {}
		local i, len = 1, #str
		while i <= len do
			local pos = str:find("#", i, true)
			if not pos then
				drawn[#drawn + 1] = str:sub(i)
				break
			end
			if pos > i then
				drawn[#drawn + 1] = str:sub(i, pos - 1)
			end
			local close = str:find("#", pos + 1, true)
			if not close then
				break
			end
			i = close + 1
		end
		return table.concat(drawn)
	end

	local function extractTStringText(ts)
		assert(type(ts) == "table" and ts.is_tstring == true, "expected real tstring")
		local parts = {}
		for idx = 1, #ts do
			local seg = ts[idx]
			if type(seg) == "string" then
				assert(not seg:find("#", 1, true), "stray '#' survived into toTString() text segment: " .. seg)
				parts[#parts + 1] = seg
			elseif seg == true then
				parts[#parts + 1] = "\n"
			end
		end
		return table.concat(parts)
	end

	local FORBIDDEN_TOKENS = { "LAST", "GOLD", "GREY", "WHITE", "LIGHT_RED", "LIGHT_GREEN", "LIGHT_BLUE", "SLATE" }
	local function assertNoCorruptColorTokens(text, label)
		for _, tok in ipairs(FORBIDDEN_TOKENS) do
			assert(not text:find(tok, 1, true),
				("%s leaked literal color token %q in: %s"):format(label, tok, text))
		end
	end

	-- Self-check: prove real engine.utils toTString() + sdl_font_draw() catches the old #1/#2/#3 bug!
	do
		local buggy = "#LIGHT_BLUE#Engraved: #1 Healing | #2 Wild | #3 Regen#LAST#\n\n#GOLD#Healing Infusion#LAST#\n#GREY#Inscription#LAST#"
		local buggy_ts = buggy:toTString()
		local saw_stray_hash = false
		for idx = 1, #buggy_ts do
			if type(buggy_ts[idx]) == "string" and buggy_ts[idx]:find("#", 1, true) then
				saw_stray_hash = true
			end
		end
		assert(saw_stray_hash, "self-check: real toTString() must expose stray '#' from buggy '#1' text")
		local buggy_drawn = simulateSdlFontDraw(buggy_ts:toString())
		assert(buggy_drawn:find("LAST", 1, true) and buggy_drawn:find("GOLD", 1, true) and buggy_drawn:find("GREY", 1, true),
			"self-check: C sdl_font_draw() reproduces LASTGOLDLASTGREY corruption on odd '#%d': " .. buggy_drawn)
	end

	-- Load real MobileCompare, ShowEquipInven, ShowStore, and production inscription talents.
	local MobileCompare = require "mod.class.uiset.MobileCompare"
	package.loaded["engine.ui.Dialog"] = { init = function() end }
	package.loaded["engine.ui.Button"] = { new = function(t) return t end }
	package.loaded["engine.ui.Inventory"] = { new = function(t) return t end }
	package.loaded["engine.ui.Separator"] = { new = function(t) return t end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return t end }
	package.loaded["engine.ui.TextzoneList"] = { new = function(t) return t end }
	package.loaded["engine.ui.EquipDoll"] = { new = function(t) return t end }
	package.loaded["engine.ui.Tab"] = { new = function(t) return t end }
	package.loaded["engine.ui.ListColumns"] = { new = function(t) return t end }
	package.loaded["engine.dialogs.GetQuantity"] = {}
	package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
	package.loaded["engine.Shader"] = { default = {} }
	package.loaded["engine.Entity"] = { new = function(t) return t or {} end }
	local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
	local ShowStore = require "mod.dialogs.ShowStore"

	local talents_def = {}
	local function forbidden() error("Dynamic inscription callback must not run") end
	local insc_env = setmetatable({
		_t = function(s) return s end,
		table = setmetatable({ clone = function(t)
			local c = {}
			for k, v in pairs(t) do c[k] = v end
			return c
		end }, { __index = table }),
		newTalent = function(t)
			t.short_info, t.info, t.old_info, t.action = forbidden, forbidden, forbidden, forbidden
			talents_def["T_" .. t.short_name] = t
		end,
	}, { __index = _G })
	setfenv(assert(loadfile("game/modules/tome/data/talents/misc/inscriptions.lua")), insc_env)()

	local function makeActor(n_slots)
		local inscrs = {}
		local idata = {}
		local presets = {
			{ "INFUSION:_HEALING_1", { cooldown = 13, heal = 110 } },
			{ "INFUSION:_WILD_2", { cooldown = 14, power = 18, dur = 3 } },
			{ "INFUSION:_REGENERATION_3", { cooldown = 16, heal = 120, dur = 5 } },
		}
		for i = 1, n_slots do
			inscrs[i] = presets[i][1]
			idata[presets[i][1]] = presets[i][2]
		end
		return {
			name = "Hero",
			life = 80, max_life = 100, mana_regen = 2,
			inscriptions_stat_multiplier = 0, shield_factor = 0, shield_dur = 0,
			getStat = function() return 20 end,
			max_inscriptions = 3,
			inscriptions = inscrs,
			inscriptions_data = idata,
			talents_def = talents_def,
			inven_def = { { short_name = "FINGER", name = "Finger" } },
			inven = { FINGER = { worn = true, max = 3 } },
			getInven = function(self, slot) return self.inven[slot] end,
		}
	end

	local function makeDescZone()
		local z = {}
		function z:erase() self.switched = nil end
		function z:switchItem(_, desc, force)
			assert(force == true)
			self.switched = desc
		end
		return z
	end

	local scrolls = {
		{
			label = "Healing",
			match_slot = 1,
			obj = {
				name = "healing infusion", type = "scroll", subtype = "infusion",
				encumber = 0.1, isIdentified = function() return true end,
				inscription_talent = "INFUSION:_HEALING",
				inscription_data = { cooldown = 10, heal = 145 },
				getName = forbidden, getDesc = forbidden,
			},
			en_expect = { "Infusion: Healing", "Use Speed: Instant", "Cooldown: 10", "Heal 145", "wound", "poison", "disease" },
			zh_expect = { "Infusion: Healing", "使用时间：瞬发", "冷却时间：10", "恢复 145 生命", "伤口", "中毒", "疾病" },
		},
		{
			label = "Wild",
			match_slot = 2,
			obj = {
				name = "wild infusion", type = "scroll", subtype = "infusion",
				encumber = 0.1, isIdentified = function() return true end,
				inscription_talent = "INFUSION:_WILD",
				inscription_data = { cooldown = 12, power = 22, dur = 4, what = { physical = true, magical = true } },
				getName = forbidden, getDesc = forbidden,
			},
			en_expect = { "Infusion: Wild", "Use Speed: Instant", "Cooldown: 12", "22% resist all", "4 turns", "magical, physical" },
			zh_expect = { "Infusion: Wild", "使用时间：瞬发", "冷却时间：12", "全抗提高 22%", "4 回合", "魔法、物理" },
		},
		{
			label = "Manasurge",
			match_slot = nil,
			obj = {
				name = "manasurge rune", type = "scroll", subtype = "rune",
				encumber = 0.1, isIdentified = function() return true end,
				inscription_talent = "RUNE:_MANASURGE",
				inscription_data = { cooldown = 14, mana = 200, dur = 10 },
				getName = forbidden, getDesc = forbidden,
			},
			en_expect = { "Rune: Manasurge", "Cooldown: 14", "10 mana now", "+200%", "10 turns" },
			zh_expect = { "Rune: Manasurge", "冷却时间：14", "立即恢复 10 法力", "+200%", "10 回合" },
		},
		{
			label = "Shielding",
			match_slot = nil,
			obj = {
				name = "shielding rune", type = "scroll", subtype = "rune",
				encumber = 0.1, isIdentified = function() return true end,
				inscription_talent = "RUNE:_SHIELDING",
				inscription_data = { cooldown = 15, power = 180, dur = 5 },
				getName = forbidden, getDesc = forbidden,
			},
			en_expect = { "Rune: Shielding", "Use Speed: Instant", "Cooldown: 15", "Shield absorbs 180 damage for 5 turns" },
			zh_expect = { "Rune: Shielding", "使用时间：瞬发", "冷却时间：15", "护盾吸收 180 伤害，持续 5 回合" },
		},
	}

	local function verifyOutput(ts, expected_list, n_slots, match_slot, has_top_meta, is_zh, ctx)
		local parsed_text = extractTStringText(ts)
		local drawn_text = simulateSdlFontDraw(ts:toString())
		assertNoCorruptColorTokens(parsed_text, ctx .. " [toTString]")
		assertNoCorruptColorTokens(drawn_text, ctx .. " [sdl_font_draw]")
		for _, text in ipairs({ parsed_text, drawn_text }) do
			for _, frag in ipairs(expected_list) do
				assert(text:find(frag, 1, true), ("%s missing %q in:\n%s"):format(ctx, frag, text))
			end
			-- Same-kind-only comparison: show ONLY matching slot when engraved, NEVER unrelated slots
			for s = 1, 3 do
				local slot_tok = ("[%d]"):format(s)
				if match_slot == s and s <= n_slots then
					assert(text:find(slot_tok, 1, true), ("%s missing matching slot %s in:\n%s"):format(ctx, slot_tok, text))
				else
					assert(not text:find(slot_tok, 1, true), ("%s must NOT dump unrelated slot %s in:\n%s"):format(ctx, slot_tok, text))
				end
			end
			assert(not text:find("其他槽位", 1, true) and not text:find("Other slots:", 1, true)
				and not text:find("已铭刻：", 1, true) and not text:find("Engraved:", 1, true)
				and not text:find("铭文 / ", 1, true) and not text:find("Inscription / ", 1, true),
				("%s leaked removed inscription clutter in:\n%s"):format(ctx, text))
			if has_top_meta then
				if is_zh then
					assert(text:find("重量: 0.1", 1, true), ("%s missing zh Weight '重量: 0.1' in:\n%s"):format(ctx, text))
					assert(not text:find("权重", 1, true), ("%s MUST NOT contain '权重' in:\n%s"):format(ctx, text))
				else
					assert(text:find("Weight: 0.1", 1, true), ("%s missing en Weight 'Weight: 0.1' in:\n%s"):format(ctx, text))
				end
			else
				assert(not text:find("(重量:", 1, true) and not text:find("(Weight:", 1, true),
					("%s direct detail must NOT have redundant weight line:\n%s"):format(ctx, text))
			end
		end
	end

	for _, is_zh in ipairs({ false, true }) do
		current_zh = is_zh
		config.settings.locale = is_zh and "zh_hans" or "en_US"
		local loc_lbl = is_zh and "zh_hans" or "en_US"

		for _, n_slots in ipairs({ 1, 2, 3 }) do
			local actor = makeActor(n_slots)
			_G.game = { player = actor }

			local bag_dlg = setmetatable({
				is_mobile = true, mobile_compare = true,
				equip_actor = actor, inven_actor = actor,
				c_desc = makeDescZone(),
			}, { __index = ShowEquipInven })
			local store_dlg = setmetatable({
				is_mobile = true, actor_actor = actor,
				selected_side = "store",
				_getMobileItemPrice = function() return 45 end,
				c_desc = makeDescZone(),
			}, { __index = ShowStore })

			for _, sc in ipairs(scrolls) do
				local expect = is_zh and sc.zh_expect or sc.en_expect
				local ctx_base = ("%s/%d-slots/%s"):format(loc_lbl, n_slots, sc.label)

				-- 1) MobileCompare.buildStaticInscriptionDetail directly
				local direct_ts = MobileCompare.buildStaticInscriptionDetail(actor, sc.obj, true)
				verifyOutput(direct_ts, expect, n_slots, sc.match_slot, false, is_zh, ctx_base .. "/direct")

				-- 2) ShowEquipInven:updateMobileDetail (includes metadata header + detail)
				bag_dlg:updateMobileDetail({ object = sc.obj, inven = nil })
				verifyOutput(bag_dlg.c_desc.switched, expect, n_slots, sc.match_slot, true, is_zh, ctx_base .. "/ShowEquipInven")

				-- 3) ShowStore:updateMobileDetail (includes Price + metadata header + detail)
				store_dlg:updateMobileDetail({ object = sc.obj })
				verifyOutput(store_dlg.c_desc.switched, expect, n_slots, sc.match_slot, true, is_zh, ctx_base .. "/ShowStore")
			end
		end

		-- Adversarial stray '#' sanitization across MobileCompare & ShowEquipInven/ShowStore headers
		local actor = makeActor(3)
		actor.inven_def = { { short_name = "FINGER", name = "Finger #A" } }
		local worn1 = { name = "Ring #1", isIdentified = function() return true end, getName = function(s) return s.name end, wornInven = function() return "FINGER" end }
		local worn2 = { name = "Ring #2 #GOLD#Gleam#LAST#", isIdentified = function() return true end, getName = function(s) return s.name end, wornInven = function() return "FINGER" end }
		local worn3 = { name = "SECRET", isIdentified = function() return false end, getUnidentifiedName = function() return "odd #3 ring" end, wornInven = function() return "FINGER" end }
		actor.inven.FINGER = { worn = true, max = 3, [1] = worn1, [2] = worn2, [3] = worn3 }
		_G.game = { player = actor }

		local bag_ring = {
			name = "Test #Ring", type = "jewelry", subtype = "#ring#bad", encumber = 0.2,
			isIdentified = function() return true end,
			wornInven = function() return "FINGER" end,
			getDesc = function() return ("#WHITE#Armor +5#LAST#"):toTString() end,
		}
		local bag_dlg = setmetatable({
			is_mobile = true, mobile_compare = true,
			equip_actor = actor, inven_actor = actor,
			c_desc = makeDescZone(),
		}, { __index = ShowEquipInven })
		bag_dlg:updateMobileDetail({ object = bag_ring, inven = nil })
		local ring_parsed = extractTStringText(bag_dlg.c_desc.switched)
		local ring_drawn = simulateSdlFontDraw(bag_dlg.c_desc.switched:toString())
		assertNoCorruptColorTokens(ring_parsed, loc_lbl .. "/wearable-3slot [toTString]")
		assertNoCorruptColorTokens(ring_drawn, loc_lbl .. "/wearable-3slot [sdl_font_draw]")
		assert(ring_drawn:find("Armor +5", 1, true), "3-slot ring body preserved: " .. ring_drawn)
		assert(ring_drawn:find("[1]", 1, true) and ring_drawn:find("[2]", 1, true)
			and not ring_drawn:find("[3]", 1, true)
			and ring_drawn:find(is_zh and "未鉴定已跳过" or "unid, skipped", 1, true),
			"3-slot ring compare numbers only identified targets [1], [2] and marks skipped unid slot: " .. ring_drawn)
		if is_zh then
			assert(ring_drawn:find("重量: 0.2", 1, true) and not ring_drawn:find("权重", 1, true), ring_drawn)
		else
			assert(ring_drawn:find("Weight: 0.2", 1, true), ring_drawn)
		end

		-- Unidentified object with stray '#' in getUnidentifiedName()
		local unid_hash = {
			name = "SECRET #9", type = "scroll", subtype = "infusion", encumber = 0.1,
			isIdentified = function() return false end,
			getUnidentifiedName = function() return "strange #1 scroll" end,
		}
		local unid_ts = MobileCompare.buildUnidentifiedDesc(unid_hash)
		local unid_parsed = extractTStringText(unid_ts)
		local unid_drawn = simulateSdlFontDraw(unid_ts:toString())
		assertNoCorruptColorTokens(unid_parsed, loc_lbl .. "/unid-hash [toTString]")
		assertNoCorruptColorTokens(unid_drawn, loc_lbl .. "/unid-hash [sdl_font_draw]")
		assert(unid_drawn:find("strange 1 scroll", 1, true), unid_drawn)

		-- Inscription with stray '#' in name, subtype, inscription_kind, extra fields, and what keys
		local dirty_scroll = {
			name = "dirty #1 scroll", type = "scroll", subtype = "infusion #2",
			inscription_kind = "heal#3", encumber = 0.1,
			isIdentified = function() return true end,
			inscription_talent = "RUNE:_DIRTY_1",
			inscription_data = { cooldown = 11, note = "#4 #GOLD#val#LAST#", what = { ["#phys#"] = true } },
		}
		local dirty_ts = MobileCompare.buildStaticInscriptionDetail(actor, dirty_scroll, true)
		local dirty_parsed = extractTStringText(dirty_ts)
		local dirty_drawn = simulateSdlFontDraw(dirty_ts:toString())
		assertNoCorruptColorTokens(dirty_parsed, loc_lbl .. "/dirty-scroll [toTString]")
		assertNoCorruptColorTokens(dirty_drawn, loc_lbl .. "/dirty-scroll [sdl_font_draw]")
		assert(dirty_drawn:find("11", 1, true), dirty_drawn)
		assert(not dirty_drawn:find("note", 1, true) and not dirty_drawn:find("heal", 1, true) and not dirty_drawn:find("phys", 1, true), dirty_drawn)

		-- Known inscriptions with stray '#' inside what / esp / wards also sanitize cleanly
		for _, hcase in ipairs({
			{ tal = "INFUSION:_WILD", data = { cooldown = 12, power = 20, dur = 3, what = { ["#GOLD#custom#1"] = true } } },
			{ tal = "RUNE:_VISION", data = { cooldown = 15, power = 30, range = 12, dur = 5, esp = "beast #2" } },
			{ tal = "RUNE:_PRISMATIC", data = { cooldown = 18, dur = 5, wards = { ["#ARC#1"] = 2 } } },
		}) do
			local h_obj = {
				name = "scroll #9", type = "scroll", subtype = "infusion", encumber = 0.1,
				isIdentified = function() return true end,
				inscription_talent = hcase.tal, inscription_data = hcase.data,
			}
			local h_ts = MobileCompare.buildStaticInscriptionDetail(actor, h_obj, true)
			assertNoCorruptColorTokens(extractTStringText(h_ts), loc_lbl .. "/" .. hcase.tal .. " hash [toTString]")
			assertNoCorruptColorTokens(simulateSdlFontDraw(h_ts:toString()), loc_lbl .. "/" .. hcase.tal .. " hash [sdl_font_draw]")
		end

		-- ShowEquipInven detail header & empty slot with '#' in slot name
		local hdr_ts = bag_dlg:getMobileDetailHeaderText({ object = bag_ring }):toTString()
		assertNoCorruptColorTokens(simulateSdlFontDraw(hdr_ts:toString()), loc_lbl .. "/header-hash")
		assert(extractTStringText(hdr_ts):find("Finger A", 1, true))
		bag_dlg:updateMobileDetail({ inven = actor.inven.FINGER })
		local empty_drawn = simulateSdlFontDraw(bag_dlg.c_desc.switched:toString())
		assertNoCorruptColorTokens(extractTStringText(bag_dlg.c_desc.switched), loc_lbl .. "/empty-slot [toTString]")
		assertNoCorruptColorTokens(empty_drawn, loc_lbl .. "/empty-slot [sdl_font_draw]")
	end

	-- =========================================================================
	-- Batch 98r regression gates (R1-M1, R1-M2, R1-N1, R2-M1, R2-M2, R2-N1, R2-N2)
	-- =========================================================================
	current_zh = false
	config.settings.locale = "en_US"

	-- 1) R1-N1: sanitizePlainText vs sanitizeMarkup on unknown #XYZ# and adjacent #ABC#GOLD#
	do
		local p1 = MobileCompare.sanitizePlainText("Foo #XYZ# baz")
		assert(p1 == "Foo XYZ baz" and not p1:find("#", 1, true), "R1-N1 plain unknown tag: " .. tostring(p1))
		local p2 = MobileCompare.sanitizePlainText("Foo #GOLD#bar#LAST#")
		assert(p2 == "Foo bar" and not p2:find("#", 1, true), "R1-N1 plain known tag stripped: " .. tostring(p2))
		local m1 = MobileCompare.sanitizeMarkup("ID #ABC#GOLD#Name#LAST#")
		assert(m1 == "ID ABC#GOLD#Name#LAST#", "R1-N1 markup preserves #GOLD# after #ABC#: " .. tostring(m1))
		local m1_ts = m1:toTString()
		local m1_parsed = extractTStringText(m1_ts)
		local m1_drawn = simulateSdlFontDraw(m1_ts:toString())
		assert(m1_parsed == "ID ABCName" and m1_drawn == "ID ABCName", "R1-N1 parsed/drawn intact: " .. m1_drawn)
		assertNoCorruptColorTokens(m1_drawn, "R1-N1 markup")
	end

	-- 2) R2-N2: 1-slot sdl_font_draw color-stack simulator verifies mechanics body is WHITE
	do
		local function simulateSdlFontDrawWithColors(str)
			local cur_col, saved_col = "WHITE", "WHITE"
			local runs = {}
			local i, len = 1, #str
			while i <= len do
				local pos = str:find("#", i, true)
				if not pos then
					runs[#runs + 1] = { color = cur_col, text = str:sub(i) }
					break
				end
				if pos > i then
					runs[#runs + 1] = { color = cur_col, text = str:sub(i, pos - 1) }
				end
				local close = str:find("#", pos + 1, true)
				if not close then break end
				local tag = str:sub(pos + 1, close - 1)
				if tag == "LAST" then
					cur_col = saved_col
				elseif tag:match("^[A-Z_][A-Z_][A-Z_]+$") then
					saved_col = cur_col
					cur_col = tag
				end
				i = close + 1
			end
			return runs
		end

		local actor3 = makeActor(3)
		_G.game = { player = actor3 }
		local heal_ts = MobileCompare.buildStaticInscriptionDetail(actor3, scrolls[1].obj, true)
		local runs = simulateSdlFontDrawWithColors(heal_ts:toString())
		local saw_body_white, saw_delta_green = false, false
		for _, r in ipairs(runs) do
			if r.text:find("-3", 1, true) and r.color == "LIGHT_GREEN" then
				saw_delta_green = true
			end
			if r.text:find("Heal 145 life", 1, true) then
				assert(r.color == "WHITE", "R2-N2 mechanics body must be WHITE, got: " .. tostring(r.color))
				saw_body_white = true
			end
		end
		assert(saw_delta_green and saw_body_white, "R2-N2 verified delta GREEN and mechanics body WHITE")
	end

	-- 3) R1-M2 + R2-M1 + R2-M2: ShowEquipInven badge/button, raw string item.data.desc,
	--    prependCompareSummary raw string, generateMobileList & mobileItemMetadata '#' sanitization
	do
		local actor = makeActor(2)
		actor.INVEN_INVEN = 1
		actor.hotkey = { [3] = { "inventory", "rod of recall" } }
		actor.nb_hotkey_pages = 1
		actor.hotkey_page = 1
		_G.game = { player = actor, registerDialog = function() end, unregisterDialog = function() end }

		local rod = {
			name = "rod of recall", type = "tool", subtype = "rod #2", encumber = 0.5,
			isIdentified = function() return true end,
			getName = function(self, opts)
				if opts and opts.force_id then return "rod of recall" end
				return "rod of recall #1"
			end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			forAllStack = function(self, f) f(self) end,
		}
		local bag_dlg = setmetatable({
			is_mobile = true, mobile_compare = true,
			equip_actor = actor, inven_actor = actor,
			c_desc = makeDescZone(),
		}, { __index = ShowEquipInven })
		local store_dlg = setmetatable({
			is_mobile = true, actor_actor = actor,
			selected_side = "store",
			_getMobileItemPrice = function() return 10 end,
			c_desc = makeDescZone(),
		}, { __index = ShowStore })

		-- ShowEquipInven hotkey badge: [3] (no literal '#' inside #AQUAMARINE#...#LAST#)
		bag_dlg:_rebuildMobileHotkeyMap()
		local decorated = bag_dlg:_decorateMobileItemName(rod, "rod of recall")
		local dec_ts = decorated:toTString()
		local dec_drawn = simulateSdlFontDraw(dec_ts:toString())
		assert(dec_drawn == "rod of recall [3]", "R1-M2 hotkey badge rendered cleanly: " .. dec_drawn)
		assertNoCorruptColorTokens(extractTStringText(dec_ts), "R1-M2 hotkey badge [toTString]")
		assertNoCorruptColorTokens(dec_drawn, "R1-M2 hotkey badge [sdl_font_draw]")

		-- ShowEquipInven mobileBindHotkeyDialog bound button label: "[3] *" (non-empty in sdl_font_draw)
		local orig_dlg = package.loaded["engine.ui.Dialog"]
		local captured_bind_dlg = nil
		orig_dlg.new = function(title, w, h)
			return {
				title = title, w = w, h = h, iw = w - 10, ih = h - 24,
				key = { addBind = function() end },
				loadUI = function(self, uis) self.uis = uis end,
				setupUI = function() end,
			}
		end
		_G.game.registerDialog = function(_, d) captured_bind_dlg = d end
		_G.util.bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end
		assert(bag_dlg:mobileBindHotkeyDialog({ object = rod, inven = actor.INVEN_INVEN }) == true)
		assert(captured_bind_dlg and captured_bind_dlg._slot_buttons and captured_bind_dlg._slot_buttons[3])
		local bound_btn_text = captured_bind_dlg._slot_buttons[3].text
		assert(bound_btn_text == "[3] *", "R1-M2 bound button label: " .. tostring(bound_btn_text))
		assert(simulateSdlFontDraw(bound_btn_text) == "[3] *", "R1-M2 bound button not swallowed by sdl_font_draw")

		-- Raw string item.data.desc = "Slot #1 and #2" in BOTH ShowEquipInven and ShowStore
		local raw_item = { data = { desc = "Slot #1 and #2" } }
		bag_dlg:updateMobileDetail(raw_item)
		local bag_raw_drawn = simulateSdlFontDraw(bag_dlg.c_desc.switched:toString())
		assert(bag_raw_drawn == "Slot 1 and 2", "R2-M1 ShowEquipInven raw string desc: " .. bag_raw_drawn)
		store_dlg:updateMobileDetail(raw_item)
		local store_raw_drawn = simulateSdlFontDraw(store_dlg.c_desc.switched:toString())
		assert(store_raw_drawn == "Slot 1 and 2", "R2-M1 ShowStore raw string desc: " .. store_raw_drawn)

		-- Structured tstring in item.data.desc remains intact
		local struct_ts = tstring{ { "color", "GOLD" }, "Service", { "color", "LAST" } }
		bag_dlg:updateMobileDetail({ data = { desc = struct_ts } })
		assert(bag_dlg.c_desc.switched == struct_ts, "R2-M1 ShowEquipInven preserves structured tstring")
		store_dlg:updateMobileDetail({ data = { desc = struct_ts } })
		assert(store_dlg.c_desc.switched == struct_ts, "R2-M1 ShowStore preserves structured tstring")

		-- prependCompareSummary with raw string desc sanitizes stray '#' while keeping valid tags
		local prep_raw = MobileCompare.prependCompareSummary("Bonus #1 and #2 #GOLD#Gold#LAST#", "Compare: Slot[1]")
		local prep_ts = prep_raw:toTString()
		local prep_drawn = simulateSdlFontDraw(prep_ts:toString())
		assert(prep_drawn:find("Bonus 1 and 2 Gold", 1, true), "R2-M2 prepend raw string: " .. prep_drawn)
		assertNoCorruptColorTokens(extractTStringText(prep_ts), "R2-M2 prepend [toTString]")
		assertNoCorruptColorTokens(prep_drawn, "R2-M2 prepend [sdl_font_draw]")
		-- Structured tstring desc is merged cleanly without flattening
		local prep_struct = MobileCompare.prependCompareSummary(tstring{ "Structured body" }, "Compare: Slot[1]")
		assert(type(prep_struct) == "table" and prep_struct.is_tstring == true, "R2-M2 preserves tstring")

		-- generateMobileList & mobileItemMetadata sanitize '#' in identified item name and category,
		-- while preserving genuine inline markup (#ORANGE#...#LAST#, #{italic}#...#{normal}#) for identified rows (R2-N1).
		local tagged_sword = {
			name = "sword", type = "weapon", subtype = "sword #4", encumber = 1,
			isIdentified = function() return true end,
			getName = function() return "#ORANGE#=tag=#LAST# sword #2" end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			forAllStack = function(self, f) f(self) end,
		}
		local captured_list = nil
		package.loaded["engine.ui.Inventory"] = {
			castAs = function(t)
				t.init = function(self, opts)
					self.actor = opts.actor
					self.inven = opts.inven
					self.c_inven = { setList = function(_, l) captured_list = l end }
					self.updateTabFilter = function() end
					self.makeKeyChar = function(_, id) return string.char(96 + id) end
					self:generateList()
				end
				return t
			end,
		}
		MobileCompare.newMobileInventory{ actor = actor, inven = { rod, tagged_sword } }
		assert(captured_list and captured_list[1] and captured_list[2])
		assert(captured_list[1].name == "rod of recall 1", "R2-N1 stray '#' stripped: " .. tostring(captured_list[1].name))
		assert(not captured_list[1].cat:find("#", 1, true), "R2-M2 generateMobileList cat sanitized: " .. captured_list[1].cat)
		assert(captured_list[2].name == "#ORANGE#=tag=#LAST# sword 2", "R2-N1 valid markup preserved & stray '#' stripped: " .. tostring(captured_list[2].name))
		local tagged_drawn = simulateSdlFontDraw(captured_list[2].name:toTString():toString())
		assert(tagged_drawn == "=tag= sword 2", "R2-N1 tagged sword renders cleanly: " .. tagged_drawn)
		assertNoCorruptColorTokens(extractTStringText(captured_list[2].name:toTString()), "R2-N1 tagged sword [toTString]")
		local meta_str = MobileCompare.mobileItemMetadata(rod, true)
		assert(not meta_str:find("#", 1, true) and meta_str:find("rod 2", 1, true), "R2-M2 metadata sanitized: " .. meta_str)
	end

	-- 4) R1-M1: Unidentified item fail-closed display & zero mutation in ShowEquipInven
	do
		local sentinel = { sentinel = true }
		local fake_mutated = 0
		local player = setmetatable({
			name = "Hero",
			INVEN_INVEN = 1,
			hotkey = {},
			nb_hotkey_pages = 1,
			hotkey_page = 1,
			inven_def = { { short_name = "MAINHAND", name = "Main hand", is_worn = true } },
			inven = { [1] = { worn = false } },
		}, {
			__index = { __inscription_data_fake = sentinel },
			__newindex = function(t, k, v)
				if k == "__inscription_data_fake" then
					fake_mutated = fake_mutated + 1
					error("TRAP: __inscription_data_fake must NEVER be mutated!")
				end
				rawset(t, k, v)
			end,
		})
		_G.game = {
			player = player,
			registerDialog = function(_, d) player._last_dlg = d end,
			unregisterDialog = function() end,
		}
		local bag_dlg = setmetatable({
			is_mobile = true, mobile_compare = true,
			equip_actor = player, inven_actor = player,
			c_desc = makeDescZone(),
		}, { __index = ShowEquipInven })

		local unid_cases = {
			{
				label = "missing_getUnidentifiedName",
				obj = {
					name = "SECRET #1",
					isIdentified = function() return false end,
					getName = function(_, opts)
						if opts and opts.force_id then return "SECRET #1" end
						player.__inscription_data_fake = {}
						error("TRAP: getName() must NEVER be called for unidentified display!")
					end,
				},
				expect_disp = "Unidentified item",
			},
			{
				label = "nil_getUnidentifiedName",
				obj = {
					name = "SECRET #2",
					isIdentified = function() return false end,
					getUnidentifiedName = function() return nil end,
					getName = function(_, opts)
						if opts and opts.force_id then return "SECRET #2" end
						player.__inscription_data_fake = {}
						error("TRAP: getName() must NEVER be called for unidentified display!")
					end,
				},
				expect_disp = "Unidentified item",
			},
			{
				label = "hash_INSCRIPTION_in_getUnidentifiedName",
				obj = {
					name = "SECRET #3",
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "strange #INSCRIPTION# scroll" end,
					getName = function(_, opts)
						if opts and opts.force_id then return "SECRET #3" end
						player.__inscription_data_fake = {}
						error("TRAP: getName() must NEVER be called for unidentified display!")
					end,
				},
				expect_disp = "strange INSCRIPTION scroll",
			},
		}

		for _, uc in ipairs(unid_cases) do
			player.inven[1] = { worn = true, max = 1, [1] = uc.obj }
			local rows = bag_dlg:buildMobileEquippedRows()
			assert(#rows == 1, uc.label)
			local rname = tostring(rows[1].name)
			assert(rname == uc.expect_disp, ("%s row name=%q want=%q"):format(uc.label, rname, uc.expect_disp))
			assert(not rname:find("SECRET", 1, true) and not rname:find("#", 1, true), uc.label .. " leak: " .. rname)

			-- Canonical hotkey key stays separate from fail-closed display text
			local hk_key = bag_dlg:_getMobileHotkeyItemKey(uc.obj)
			local hk_disp = bag_dlg:_getMobileHotkeyDisplayName(uc.obj)
			assert(hk_key == uc.obj.name, uc.label .. " canonical hotkey key preserved")
			assert(hk_disp == uc.expect_disp, ("%s hotkey disp=%q want=%q"):format(uc.label, tostring(hk_disp), uc.expect_disp))
			assert(not hk_disp:find("SECRET", 1, true) and not hk_disp:find("#", 1, true), uc.label)

			-- mobileBindHotkeyDialog title uses fail-closed display name, never SECRET
			player._last_dlg = nil
			assert(bag_dlg:mobileBindHotkeyDialog({ object = uc.obj, inven = 1 }) == true)
			assert(player._last_dlg and player._last_dlg.title:find(uc.expect_disp, 1, true), uc.label .. " bind title")
			assert(not player._last_dlg.title:find("SECRET", 1, true) and not player._last_dlg.title:find("#", 1, true), uc.label)
		end
		assert(fake_mutated == 0 and player.__inscription_data_fake == sentinel, "R1-M1 zero __inscription_data_fake mutation")

		-- Batch 98r2 R1-M1: _getMobileHotkeyItemKey() fails closed on o.name containing #INSCRIPTION#
		-- using real Object:getName / Object:descAttribute semantics, preserving game.player.__inscription_data_fake.
		local dyn_calls = 0
		local orig_player = _G.game.player
		local fake_guard_player = { __inscription_data_fake = "original" }
		_G.game.player = fake_guard_player
		local poison_inscr_obj = {
			name = "SECRET #INSCRIPTION#",
			inscription_talent = "INFUSION:_HEALING",
			inscription_data = { cooldown = 10, heal = 150 },
			isIdentified = function() return false end,
			getTalentFromId = function()
				dyn_calls = dyn_calls + 1
				return { short_info = function() dyn_calls = dyn_calls + 1; return "dynamic" end }
			end,
			descAttribute = function(self, attr)
				dyn_calls = dyn_calls + 1
				if attr == "INSCRIPTION" then
					game.player.__inscription_data_fake = self.inscription_data
					local t = self:getTalentFromId("T_" .. self.inscription_talent .. "_1")
					local desc = t and t.short_info(game.player, t) or "--"
					game.player.__inscription_data_fake = nil
					return desc
				end
				return ""
			end,
			getName = function(self, t)
				dyn_calls = dyn_calls + 1
				local nm = self.name
				nm = nm:gsub("~", ""):gsub("&", "a"):gsub("#([^#]+)#", function(attr)
					return self:descAttribute(attr)
				end)
				return nm
			end,
		}
		assert(bag_dlg:_getMobileHotkeyItemKey(poison_inscr_obj) == nil,
			"batch98r2 R1-M1: _getMobileHotkeyItemKey must return nil when o.name contains #INSCRIPTION#")
		assert(dyn_calls == 0, "batch98r2 R1-M1: zero dynamic callbacks fired (got " .. dyn_calls .. ")")
		assert(game.player.__inscription_data_fake == "original",
			"batch98r2 R1-M1: game.player.__inscription_data_fake sentinel must remain 'original'")

		-- Batch 98r3 R1-M1: tilde/ampersand normalization before #INSCRIPTION# guard
		-- (raw o.name, localized _t(raw_name, "entity name"), and nil-name _t("object") fallback,
		-- for both identified and unidentified objects).
		local orig_tr = _G._t
		for _, is_id in ipairs({ false, true }) do
			poison_inscr_obj.isIdentified = function() return is_id end
			poison_inscr_obj.name = "SECRET #INSCRIP~TION#"
			assert(bag_dlg:_getMobileHotkeyItemKey(poison_inscr_obj) == nil,
				"batch98r3 R1-M1: raw #INSCRIP~TION# blocked (id=" .. tostring(is_id) .. ")")

			poison_inscr_obj.name = "localized_poison_key"
			_G._t = function(s, tag)
				if s == "localized_poison_key" and tag == "entity name" then return "LOC #INSCRIP~TION#" end
				return orig_tr(s, tag)
			end
			assert(bag_dlg:_getMobileHotkeyItemKey(poison_inscr_obj) == nil,
				"batch98r3 R1-M1: localized #INSCRIP~TION# blocked (id=" .. tostring(is_id) .. ")")

			poison_inscr_obj.name = nil
			_G._t = function(s, tag)
				if s == "object" then return "FALLBACK #INSCRIP~TION#" end
				return orig_tr(s, tag)
			end
			assert(bag_dlg:_getMobileHotkeyItemKey(poison_inscr_obj) == nil,
				"batch98r3 R1-M1: nil-name _t('object') #INSCRIP~TION# blocked (id=" .. tostring(is_id) .. ")")
			_G._t = orig_tr
		end
		assert(dyn_calls == 0, "batch98r3 R1-M1: zero dynamic callbacks fired (got " .. dyn_calls .. ")")
		assert(game.player.__inscription_data_fake == "original",
			"batch98r3 R1-M1: game.player.__inscription_data_fake sentinel must remain 'original'")

		-- Stock inscription scroll (where #INSCRIPTION# lives in add_name, not name) keeps canonical key!
		local stock_scroll_obj = {
			name = "healing infusion",
			add_name = " (#INSCRIPTION#)",
			isIdentified = function() return true end,
			getName = function(self, t)
				assert(t and t.no_add_name == true and t.force_id == true and t.no_count == true)
				return self.name
			end,
		}
		assert(bag_dlg:_getMobileHotkeyItemKey(stock_scroll_obj) == "healing infusion",
			"batch98r2 R1-M1: stock inscription scroll keeps canonical hotkey key")
		_G.game.player = orig_player
	end

	-- 5) R2-N1: MobileTalentConfig & UseTalents hotkey labels free of literal '#'
	do
		local MobileTalentConfig = require "mod.class.uiset.MobileTalentConfig"
		package.loaded["engine.ui.TreeList"] = { new = function(t) return t end }
		package.loaded["engine.ui.Checkbox"] = { new = function(t) return t end }
		package.loaded["engine.ui.Image"] = { new = function(t) return t end }
		package.loaded["engine.ui.Numberbox"] = { new = function(t) return t end }
		local UseTalents = require "mod.dialogs.UseTalents"

		local fake_player = { nb_hotkey_pages = 3, hotkey_page = 1, hotkey = { [1] = { "talent", "T_FLAME" } } }
		for _, expanded in ipairs({ false, true }) do
			local orig_info = MobileTalentConfig.getHotbarViewInfo
			MobileTalentConfig.getHotbarViewInfo = function() return expanded and 16 or 12, expanded end
			for _, zh in ipairs({ false, true }) do
				current_zh = zh
				for _, slot in ipairs({ 1, 17, 120 }) do
					local badge = MobileTalentConfig.formatSlotBadge(slot, fake_player)
					local hdr = MobileTalentConfig.formatSlotHeader(slot, fake_player)
					local ptitle = MobileTalentConfig.formatPickerTitle(slot, fake_player, "Hotkey Slot " .. slot)
					assert(not badge:find("#", 1, true), "MobileTalentConfig badge has '#': " .. badge)
					assert(not hdr:find("#", 1, true), "MobileTalentConfig header has '#': " .. hdr)
					assert(not ptitle:find("#", 1, true), "MobileTalentConfig picker title has '#': " .. ptitle)
					assert(simulateSdlFontDraw(badge) == badge, "badge intact in sdl_font_draw: " .. badge)
					assert(simulateSdlFontDraw(hdr) == hdr, "header intact in sdl_font_draw: " .. hdr)
				end

				-- Exercise UseTalents:mobileBindSelected() dialog title & slot button labels
				-- across both narrow 6-col (320x240) and wide 4-col (800x440) layouts.
				if not string.tformat then
					function string:tformat(...) return self:format(...) end
				end
				for _, dims in ipairs({ { 320, 240 }, { 800, 440 } }) do
					local captured_ut_dlg = nil
					_G.game = {
						w = dims[1], h = dims[2], player = fake_player,
						registerDialog = function(_, d) captured_ut_dlg = d end,
						unregisterDialog = function() end,
					}
					_G.util.getHudSafeArea = function() return { x = 0, y = 0, w = dims[1], h = dims[2] } end
					_G.util.dp = function(v) return v end
					package.loaded["engine.ui.Button"].new = function(t)
						t.w = t.width or 40
						t.h = t.height or 24
						return t
					end
					local ut = setmetatable({
						is_mobile = true, actor = fake_player, font_h = 16,
						_isActorLiveForMutation = function() return true end,
						canBindSelectedTalent = function() return true end,
						getSelectedTalent = function()
							return { talent = "T_FLAME" }, { id = "T_FLAME", name = "Flame" }
						end,
						updateMobileActionBar = function() end,
					}, { __index = UseTalents })
					ut:mobileBindSelected()
					assert(captured_ut_dlg and captured_ut_dlg.title, "UseTalents bind dialog created")
					assert(not captured_ut_dlg.title:find("#", 1, true), "UseTalents bind title has '#': " .. captured_ut_dlg.title)
					assert(simulateSdlFontDraw(captured_ut_dlg.title) == captured_ut_dlg.title)
					local checked_btns = 0
					for _, u in ipairs(captured_ut_dlg.uis or {}) do
						if u.ui and type(u.ui.text) == "string" and u.ui._slot then
							checked_btns = checked_btns + 1
							assert(not u.ui.text:find("#", 1, true), "UseTalents slot btn has '#': " .. u.ui.text)
							assert(simulateSdlFontDraw(u.ui.text) == u.ui.text, "UseTalents slot btn intact: " .. u.ui.text)
						end
					end
					assert(checked_btns == 12, "UseTalents checked all 12 slot buttons")
				end
			end
			MobileTalentConfig.getHotbarViewInfo = orig_info
		end
	end

	-- =========================================================================
	-- Batch 100 regression gates: read-only inscription short numerical values
	-- across ALL 34 vanilla inscriptions + unknown addon/DLC fallback + ShowStore
	-- + ShowEquipInven in BOTH en_US and zh_hans, validated through REAL utils.lua
	-- toTString() AND C sdl_font_draw() parity scanner.
	-- =========================================================================
	do
		local dyn_calls = 0
		local function trap_dyn()
			dyn_calls = dyn_calls + 1
			error("TRAP: dynamic inscription callback / RNG must NEVER run!")
		end
		local orig_rng = _G.rng
		_G.rng = setmetatable({}, { __index = function() return trap_dyn end })

		local player_backing = {
			name = "Hero",
			INVEN_INVEN = 1,
			life = 80, max_life = 100, mana_regen = 2,
			inscriptions_stat_multiplier = 0.25,
			shield_factor = 10,
			shield_dur = 1,
			getStat = function(_, id)
				if id == "wil" then return 40 end
				if id == "mag" then return 30 end
				if id == "cun" then return 50 end
				return 20
			end,
			hotkey = { [3] = { "inventory", "healing infusion" } },
			nb_hotkey_pages = 1,
			hotkey_page = 1,
		}
		local player_proxy = setmetatable({}, {
			__index = function(_, k)
				if k == "__inscription_data_fake" then return "original" end
				return player_backing[k]
			end,
			__newindex = function(_, k, v)
				if k == "__inscription_data_fake" then
					error("TRAP: __inscription_data_fake mutated!")
				end
				player_backing[k] = v
			end,
		})
		_G.game = { player = player_proxy }

		-- Shared sample inscription_data exercising stat scaling (wil=40 * mod=0.2 * 1.25 = +10 bonus)
		local full_data = {
			cooldown = 13, heal = 100, shield = 40, power = 70, die_at = 200,
			effects = 2, speed = 500, range = 20, mana = 600, dur = 5, turns = 4,
			reduce = 2, heal_factor = 40, resist = 20, move = 40, blocks = 3,
			threshold = 60, esp = "demon",
			use_stat = "wil", use_stat_mod = 0.2,
			what = { physical = true, magical = true },
			wards = { COLD = 3, PHYSICAL = 2 },
		}
		local expected_en = {
			["INFUSION:_HEALING"]          = "heal 110; cd 13",
			["INFUSION:_REGENERATION"]     = "heal 110; 13 cd",
			["INFUSION:_WILD"]             = "cure mag/phys 80%/5t; cd 13",
			["INFUSION:_PRIMAL"]           = "aff 170% -22/5t; cd 13",
			["INFUSION:_MOVEMENT"]         = "510% speed; cd 13",
			["INFUSION:_HEROISM"]          = "die -500/5t; cd 13",
			["INFUSION:_WILD_GROWTH"]      = "rad 5/5t; cd 13",
			["INFUSION:_SUN"]              = "rad 20; blind 46/4t; dispel; cd 13",
			["INFUSION:_INSIDIOUS_POISON"] = "nature 11/t, -40% heal; cd 13",
			["RUNE:_TELEPORTATION"]        = "range 30; cd 13",
			["RUNE:_SHIELDING"]            = "shield 88/6t; cd 13",
			["RUNE:_REFLECTION_SHIELD"]    = "reflect 88/6t; cd 13",
			["RUNE:_SHATTER_AFFLICTIONS"]  = "shield 55; cd 13",
			["RUNE:_BLINK"]                = "range 30; phase 100; cd 13",
			["RUNE:_PHASE_DOOR"]           = "range 30; phase 100/5t; cd 13",
			["RUNE:_CONTROLLED_PHASE_DOOR"]= "range 30; cd 13",
			["RUNE:_BITING_GALE"]          = "cold 80/5t; cd 13",
			["RUNE:_ACID_WAVE"]            = "acid 80/5t; cd 13",
			["RUNE:_FROZEN_SPEAR"]         = "cold 80; cd 13",
			["RUNE:_HEAT_BEAM"]            = "fire 80; cd 13",
			["RUNE:_LIGHTNING"]            = "lightning 80; cd 13",
			["RUNE:_MANASURGE"]            = "mana +30, 610%/5t; cd 13",
			["RUNE_OF_THE_RIFT"]           = "temporal 310/4t; cd 13",
			["RUNE:_ETHEREAL"]             = "invis 90; res 40%; move 50%/5t; cd 13",
			["RUNE:_STORMSHIELD"]          = "blk 13 >60/5t; cd 13",
			["RUNE:_PRISMATIC"]            = "5t: cold/physical; cd 13",
			["RUNE:_MIRROR_IMAGE"]         = "dur 5t; cd 13",
			["RUNE:_DISSIPATION"]          = "dispel 8; cd 13",
			["RUNE:_SPEED"]                = "speed 80%/5t; cd 13",
			["RUNE:_VISION"]               = "rad 20/5t demon; cd 13",
			["RUNE:_INVISIBILITY"]         = "invis 80/5t; cd 13",
			["TAINT:_DEVOURER"]            = "2 eff / heal 110; cd 13",
			["TAINT:_PURGING"]             = "purge 15t; cd 13",
			["TAINT:_TELEPATHY"]           = "range 10/5t; cd 13",
		}
		local expected_zh = {
			["INFUSION:_HEALING"]          = "治疗110; 冷却13",
			["INFUSION:_REGENERATION"]     = "回复 110; 冷却 13",
			["INFUSION:_WILD"]             = "解魔法/物理 减伤80%/5回; 冷却13",
			["INFUSION:_PRIMAL"]           = "吸收170% 减22/5回; 冷却13",
			["INFUSION:_MOVEMENT"]         = "510%移速; 冷却13",
			["INFUSION:_HEROISM"]          = "死线-500/5回; 冷却13",
			["INFUSION:_WILD_GROWTH"]      = "半径5/5回; 冷却13",
			["INFUSION:_SUN"]              = "半径20 致盲46/4回 驱暗; 冷却13",
			["INFUSION:_INSIDIOUS_POISON"] = "自然11/回 -40%治疗; 冷却13",
			["RUNE:_TELEPORTATION"]        = "范围30; 冷却13",
			["RUNE:_SHIELDING"]            = "护盾88/6回; 冷却13",
			["RUNE:_REFLECTION_SHIELD"]    = "反伤盾88/6回; 冷却13",
			["RUNE:_SHATTER_AFFLICTIONS"]  = "护盾55; 冷却13",
			["RUNE:_BLINK"]                = "范围30 相位100; 冷却13",
			["RUNE:_PHASE_DOOR"]           = "范围30 相位100/5回; 冷却13",
			["RUNE:_CONTROLLED_PHASE_DOOR"]= "范围30; 冷却13",
			["RUNE:_BITING_GALE"]          = "冰伤80/5回; 冷却13",
			["RUNE:_ACID_WAVE"]            = "酸伤80/5回; 冷却13",
			["RUNE:_FROZEN_SPEAR"]         = "寒冰80; 冷却13",
			["RUNE:_HEAT_BEAM"]            = "火焰80; 冷却13",
			["RUNE:_LIGHTNING"]            = "闪电80; 冷却13",
			["RUNE:_MANASURGE"]            = "法力+30 610%/5回; 冷却13",
			["RUNE_OF_THE_RIFT"]           = "时空310/4回; 冷却13",
			["RUNE:_ETHEREAL"]             = "隐形90 抗40% 移50%/5回; 冷却13",
			["RUNE:_STORMSHIELD"]          = "格挡13 >60/5回; 冷却13",
			["RUNE:_PRISMATIC"]            = "防护5回 寒冷/物理; 冷却13",
			["RUNE:_MIRROR_IMAGE"]         = "持续5回; 冷却13",
			["RUNE:_DISSIPATION"]          = "驱散8; 冷却13",
			["RUNE:_SPEED"]                = "提速80%/5回; 冷却13",
			["RUNE:_VISION"]               = "范围20/5回 恶魔; 冷却13",
			["RUNE:_INVISIBILITY"]         = "隐形80/5回; 冷却13",
			["TAINT:_DEVOURER"]            = "2效果/治疗110; 冷却13",
			["TAINT:_PURGING"]             = "净化15回; 冷却13",
			["TAINT:_TELEPATHY"]           = "感应10格/5回; 冷却13",
		}

		for _, is_zh in ipairs({ false, true }) do
			current_zh = is_zh
			config.settings.locale = is_zh and "zh_hans" or "en_US"
			local loc = is_zh and "zh_hans" or "en_US"
			local expect_map = is_zh and expected_zh or expected_en

			-- Check ALL 34 vanilla inscriptions loaded from production inscriptions.lua
			local count34 = 0
			for _, talent in pairs(talents_def) do
				local base_key = talent.short_name:match("^(.+)_1$")
				if base_key then
					count34 = count34 + 1
					local scroll_obj = {
						name = talent.name,
						isIdentified = function() return true end,
						inscription_talent = base_key,
						inscription_data = full_data,
						getName = trap_dyn,
						getDesc = trap_dyn,
					}
					local got = MobileCompare.buildInscriptionShortInfo(player_proxy, scroll_obj)
					local want = assert(expect_map[base_key], "missing expectation for " .. base_key)
					assert(got == want, ("%s %s: got=%q want=%q"):format(loc, base_key, tostring(got), want))
					assert(not got:find("#", 1, true), ("%s %s contains '#': %s"):format(loc, base_key, got))
					local row_str = ("#ORANGE#=tag=#LAST# %s (%s)"):format(talent.name, got)
					local row_ts = row_str:toTString()
					local parsed = extractTStringText(row_ts)
					local drawn = simulateSdlFontDraw(row_ts:toString())
					assertNoCorruptColorTokens(parsed, loc .. "/" .. base_key .. " [toTString]")
					assertNoCorruptColorTokens(drawn, loc .. "/" .. base_key .. " [sdl_font_draw]")
					assert(drawn:find(want, 1, true), ("%s %s drawn lost short info: %s"):format(loc, base_key, drawn))
				end
			end
			assert(count34 == 34, "expected all 34 vanilla inscriptions, got " .. count34)

			-- Reflection Shield without d.power uses 100 + 5*mag (mag=30 -> 250 * 1.1 = 275) and d.cd alias
			local refl_fallback = {
				isIdentified = function() return true end,
				inscription_talent = "RUNE:_REFLECTION_SHIELD",
				inscription_data = { cd = 15 },
			}
			local refl_s = MobileCompare.buildInscriptionShortInfo(player_proxy, refl_fallback)
			assert(refl_s == (is_zh and "反伤盾275/6回; 冷却15" or "reflect 275/6t; cd 15"), loc .. " refl fallback: " .. tostring(refl_s))

			-- R1-N3: Reflection Shield prefers d.cd over d.cooldown when both are set, and falls back to d.cooldown
			local refl_both = {
				isIdentified = function() return true end,
				inscription_talent = "RUNE:_REFLECTION_SHIELD",
				inscription_data = { power = 100, dur = 5, cd = 9, cooldown = 13 },
			}
			local refl_both_s = MobileCompare.buildInscriptionShortInfo(player_proxy, refl_both)
			assert(refl_both_s == (is_zh and "反伤盾110/6回; 冷却9" or "reflect 110/6t; cd 9"), loc .. " R1-N3 refl cd precedence: " .. tostring(refl_both_s))

			-- R1-N2: Ethereal Rune always reports dur=5 even when d.dur=7 (matching production getDur())
			local eth_dur7 = {
				isIdentified = function() return true end,
				inscription_talent = "RUNE:_ETHEREAL",
				inscription_data = { power = 20, resist = 30, move = 40, dur = 7, cooldown = 18 },
			}
			local eth_s = MobileCompare.buildInscriptionShortInfo(player_proxy, eth_dur7)
			assert(eth_s == (is_zh and "隐形20 抗30% 移40%/5回; 冷却18" or "invis 20; res 30%; move 40%/5t; cd 18"),
				loc .. " R1-N2 ethereal fixed dur=5: " .. tostring(eth_s))

			-- R1-N4: Throwing actor.__index metamethod degrades safely without escaping
			local throwing_actor = setmetatable({}, {
				__index = function() error("TRAP: throwing actor.__index") end,
			})
			for _, tc in ipairs({
				{ tal = "INFUSION:_HEALING", data = { heal = 90, cooldown = 11, use_stat = "wil", use_stat_mod = 2 }, en = "heal 90; cd 11", zh = "治疗90; 冷却11" },
				{ tal = "RUNE:_SHIELDING", data = { power = 100, dur = 5, cooldown = 14 }, en = "shield 100/5t; cd 14", zh = "护盾100/5回; 冷却14" },
				{ tal = "RUNE:_BITING_GALE", data = { power = 80, dur = 4, cooldown = 15 }, en = "cold 80/4t; cd 15", zh = "冰伤80/4回; 冷却15" },
				{ tal = "RUNE_OF_THE_RIFT", data = { cooldown = 14 }, en = "temporal 150/4t; cd 14", zh = "时空150/4回; 冷却14" },
			}) do
				local o = { isIdentified = function() return true end, inscription_talent = tc.tal, inscription_data = tc.data }
				local got_t = MobileCompare.buildInscriptionShortInfo(throwing_actor, o)
				assert(got_t == (is_zh and tc.zh or tc.en), loc .. " R1-N4 throwing __index " .. tc.tal .. ": " .. tostring(got_t))
			end

			-- Unknown addon / DLC inscription fallback (with numeric fields + use_any_stat)
			local addon_obj = {
				isIdentified = function() return true end,
				inscription_talent = "RUNE:_VOID_PULSE",
				inscription_data = { dam = 120, range = 8, dur = 4, cooldown = 16, use_any_stat = 0.5, use_stat_mod = 1 },
			}
			-- max stat = cun(50) * 0.5 * 1 * 1.25 = 31.25 -> dam = 151.25 -> "151.2"
			local addon_s = MobileCompare.buildInscriptionShortInfo(player_proxy, addon_obj)
			assert(type(addon_s) == "string" and addon_s:find("151", 1, true) and addon_s:find("8", 1, true) and addon_s:find("16", 1, true),
				loc .. " addon fallback: " .. tostring(addon_s))
			assert(not addon_s:find("#", 1, true), loc .. " addon fallback '#'")

			-- Dirty '#' in Wild what / Vision esp / Prismatic wards are stripped cleanly
			local dirty_wild = {
				isIdentified = function() return true end,
				inscription_talent = "INFUSION:_WILD",
				inscription_data = { power = 20, cooldown = 12, what = { ["#GOLD#poison#1"] = true } },
			}
			local dw_s = MobileCompare.buildInscriptionShortInfo(player_proxy, dirty_wild)
			assert(type(dw_s) == "string" and not dw_s:find("#", 1, true) and dw_s:find("20%", 1, true), loc .. " dirty wild: " .. tostring(dw_s))
			assertNoCorruptColorTokens(simulateSdlFontDraw(dw_s:toTString():toString()), loc .. " dirty wild")

			-- Graceful degradation: missing/nil actor, throwing getStat, empty/NaN/inf data, unidentified
			local broken_actor = { getStat = function() error("boom") end }
			local minimal_heal = {
				isIdentified = function() return true end,
				inscription_talent = "INFUSION:_HEALING",
				inscription_data = { heal = 90, cooldown = 11, use_stat = "wil", use_stat_mod = 2 },
			}
			assert(MobileCompare.buildInscriptionShortInfo(nil, minimal_heal) == (is_zh and "治疗90; 冷却11" or "heal 90; cd 11"))
			assert(MobileCompare.buildInscriptionShortInfo(broken_actor, minimal_heal) == (is_zh and "治疗90; 冷却11" or "heal 90; cd 11"))

			local empty_addon = {
				isIdentified = function() return true end,
				inscription_talent = "ADDON:_NO_NUMS",
				inscription_data = { label = "only text", nan_v = 0 / 0, inf_v = math.huge, cooldown = 0 / 0 },
			}
			assert(MobileCompare.buildInscriptionShortInfo(player_proxy, empty_addon) == nil, loc .. " empty/NaN addon must return nil")
			assert(MobileCompare.buildInscriptionShortInfo(player_proxy, { isIdentified = function() return true end, inscription_talent = "INFUSION:_HEALING" }) == nil)

			local unid_scroll = {
				name = "SECRET HEAL",
				isIdentified = function() return false end,
				inscription_talent = "INFUSION:_HEALING",
				inscription_data = { heal = 999, cooldown = 5 },
			}
			assert(MobileCompare.buildInscriptionShortInfo(player_proxy, unid_scroll) == nil, loc .. " unidentified must return nil")

			-- Verify ShowEquipInven bag row with hotkey [3] + inscription short value through real toTString + sdl_font_draw
			local captured_bag = nil
			package.loaded["engine.ui.Inventory"] = {
				castAs = function(t)
					t.init = function(self, opts)
						self.actor = opts.actor
						self.inven = opts.inven
						self.item_name_decorator = opts.item_name_decorator
						self.c_inven = { setList = function(_, l) captured_bag = l end }
						self.updateTabFilter = function() end
						self.makeKeyChar = function(_, id) return string.char(96 + id) end
						self:generateList()
					end
					return t
				end,
			}
			local bag_dlg = setmetatable({
				is_mobile = true, mobile_compare = true,
				equip_actor = player_proxy, inven_actor = player_proxy,
				c_desc = makeDescZone(),
			}, { __index = ShowEquipInven })
			bag_dlg:_rebuildMobileHotkeyMap()
			local hk_scroll = {
				name = "healing infusion", type = "scroll", subtype = "infusion", encumber = 0.1,
				isIdentified = function() return true end,
				inscription_talent = "INFUSION:_HEALING",
				inscription_data = { heal = 145, cooldown = 12 },
				forAllStack = function(self, f) f(self) end,
				getDisplayColor = function() return { 255, 255, 255 } end,
				getName = function(self, opts)
					if not opts or not opts.no_add_name then trap_dyn() end
					return self.name
				end,
			}
			MobileCompare.newMobileInventory{
				actor = player_proxy,
				inven = { hk_scroll },
				item_name_decorator = function(o, base_name) return bag_dlg:_decorateMobileItemName(o, base_name) end,
			}
			local row_name = captured_bag[1].name
			local want_short = is_zh and "(治疗145; 冷却12)" or "(heal 145; cd 12)"
			local row_ts = row_name:toTString()
			local row_parsed = extractTStringText(row_ts)
			local row_drawn = simulateSdlFontDraw(row_ts:toString())
			assert(row_drawn == ("healing infusion %s [3]"):format(want_short), loc .. " bag row drawn: " .. row_drawn)
			assert(captured_bag[1].sortname == "healing infusion", loc .. " bag sortname clean: " .. captured_bag[1].sortname)
			assertNoCorruptColorTokens(row_parsed, loc .. " bag hotkey row [toTString]")
			assertNoCorruptColorTokens(row_drawn, loc .. " bag hotkey row [sdl_font_draw]")
		end

		assert(full_data.inc_stat == nil, "inscription_data must NEVER be mutated")
		assert(game.player.__inscription_data_fake == "original", "sentinel must remain 'original'")
		assert(dyn_calls == 0, "zero dynamic callbacks / RNG calls (got " .. dyn_calls .. ")")

		-- =====================================================================
		-- Batch 100r R1-M1: Base name / localized name / add_name containing
		-- #INSCRIPTION# or #INSCRIP~TION# MUST NEVER invoke o:getName() in
		-- ShowStore, ShowEquipInven, or MobileCompare.getSafeObjectDisplayName.
		-- =====================================================================
		do
			local gn_calls, fake_writes, rng_hits = 0, 0, 0
			local orig_rng_r = _G.rng
			_G.rng = setmetatable({}, { __index = function()
				return function() rng_hits = rng_hits + 1; error("RNG hit!") end
			end })
			local guard_backing = {
				name = "Hero", INVEN_INVEN = 1,
				getStat = function() return 20 end,
				hotkey = {}, nb_hotkey_pages = 1, hotkey_page = 1,
			}
			local guard_player = setmetatable({}, {
				__index = function(_, k)
					if k == "__inscription_data_fake" then return "original" end
					return guard_backing[k]
				end,
				__newindex = function(_, k, v)
					if k == "__inscription_data_fake" then
						fake_writes = fake_writes + 1
						error("TRAP: __inscription_data_fake written!")
					end
					guard_backing[k] = v
				end,
			})
			local orig_game_r = _G.game
			_G.game = { player = guard_player }

			local function makePoisonObj(opts)
				return {
					name = opts.name,
					add_name = opts.add_name,
					been_reshaped = opts.been_reshaped,
					been_imbued = opts.been_imbued,
					shimmer_suffix = opts.shimmer_suffix,
					unided_name = opts.unided_name,
					tinker = opts.tinker,
					type = "scroll", subtype = "infusion", encumber = 0.1,
					isIdentified = function() return opts.identified ~= false end,
					getUnidentifiedName = function(self) return self.unided_name end,
					inscription_talent = opts.tal,
					inscription_data = opts.data,
					forAllStack = function(self, f) f(self) end,
					getDisplayColor = function() return { 255, 255, 255 } end,
					descAttribute = function(self, attr)
						gn_calls = gn_calls + 1
						if attr == "INSCRIPTION" then
							game.player.__inscription_data_fake = self.inscription_data
							local _ = rng.range(1, 10)
							game.player.__inscription_data_fake = nil
							return "DYNAMIC"
						end
						return ""
					end,
					getName = function(self, t)
						gn_calls = gn_calls + 1
						t = t or {}
						local nm = (_t and self.name and _t(self.name, "entity name")) or (_t and _t("object")) or "object"
						if not t.no_add_name and (self.been_reshaped or self.been_imbued) then
							nm = (type(self.been_reshaped) == "string" and self.been_reshaped or "") .. nm .. (type(self.been_imbued) == "string" and self.been_imbued or "")
						end
						if t.use_shimmer_suffix and self.shimmer_suffix then
							nm = nm .. " " .. self.shimmer_suffix
						end
						if not self:isIdentified() and not t.force_id and self:getUnidentifiedName() then
							nm = self:getUnidentifiedName()
						end
						nm = nm:gsub("~", ""):gsub("&", "a"):gsub("#([^#]+)#", function(a) return self:descAttribute(a) end)
						if not t.no_add_name and self.add_name and self:isIdentified() then
							nm = nm .. self.add_name:gsub("#([^#]+)#", function(a) return self:descAttribute(a) end)
						end
						if not t.no_add_name and self.tinker then
							nm = nm .. " #{italic}#<" .. self.tinker:getName(t) .. ">#{normal}#"
						end
						return nm
					end,
				}
			end

			local captured_rows = nil
			package.loaded["engine.ui.Inventory"] = {
				castAs = function(t)
					t.init = function(self, opts)
						self.actor = opts.actor
						self.inven = opts.inven
						self.item_name_decorator = opts.item_name_decorator
						self.c_inven = { setList = function(_, l) captured_rows = l end }
						self.updateTabFilter = function() end
						self.makeKeyChar = function(_, id) return string.char(96 + id) end
						self:generateList()
					end
					return t
				end,
			}

			local p_inscr_1 = makePoisonObj{ name = "test #INSCRIPTION#", tal = "INFUSION:_HEALING", data = { heal = 120, cooldown = 11 } }
			local p_inscr_2 = makePoisonObj{ name = "test #INSCRIP~TION#", tal = "INFUSION:_HEALING", data = { heal = 130, cooldown = 10 } }
			local p_plain_1 = makePoisonObj{ name = "sword #INSCRIPTION#" }
			local p_plain_2 = makePoisonObj{ name = "sword #INSCRIP~TION#" }
			local p_add_1   = makePoisonObj{ name = "strange scroll", add_name = " (#INSCRIPTION#)" }

			-- Test via ShowStore c_store path (stat_actor = player, actor = shopkeeper)
			local shopkeeper = { name = "Shopkeeper", INVEN_INVEN = 1, getStat = function() return 999 end }
			current_zh = false
			config.settings.locale = "en_US"
			MobileCompare.newMobileInventory{
				actor = shopkeeper,
				stat_actor = guard_player,
				inven = { p_inscr_1, p_inscr_2, p_plain_1, p_plain_2, p_add_1 },
			}
			assert(#captured_rows == 5)
			assert(captured_rows[1].name == "test (heal 120; cd 11)", "R1-M1 store row 1: " .. captured_rows[1].name)
			assert(captured_rows[2].name == "test (heal 130; cd 10)", "R1-M1 store row 2: " .. captured_rows[2].name)
			assert(captured_rows[3].name == "sword", "R1-M1 store row 3: " .. captured_rows[3].name)
			assert(captured_rows[4].name == "sword", "R1-M1 store row 4: " .. captured_rows[4].name)
			assert(captured_rows[5].name == "strange scroll", "R1-M1 store row 5: " .. captured_rows[5].name)
			for i = 1, 5 do
				assert(not captured_rows[i].name:find("#", 1, true), "R1-M1 no stray '#': " .. captured_rows[i].name)
				assertNoCorruptColorTokens(simulateSdlFontDraw(captured_rows[i].name:toTString():toString()), "R1-M1 store row " .. i)
			end

			-- Test via ShowEquipInven bag path + localized _t() injection + nil name _t("object") injection
			local bag_dlg = setmetatable({
				is_mobile = true, mobile_compare = true,
				equip_actor = guard_player, inven_actor = guard_player,
				c_desc = makeDescZone(),
			}, { __index = ShowEquipInven })
			local orig_tr_r = _G._t
			_G._t = function(s, tag)
				if s == "loc_poison" and tag == "entity name" then return "loc #INSCRIP~TION# vial" end
				if s == "object" then return "obj #INSCRIP~TION#" end
				return orig_tr_r(s, tag)
			end
			local p_loc = makePoisonObj{ name = "loc_poison", tal = "INFUSION:_HEALING", data = { heal = 95, cooldown = 12 } }
			local p_nil = makePoisonObj{ name = nil, tal = "INFUSION:_HEALING", data = { heal = 85, cooldown = 14 } }
			MobileCompare.newMobileInventory{
				actor = guard_player,
				inven = { p_inscr_1, p_inscr_2, p_loc, p_nil },
				item_name_decorator = function(o, base_name) return bag_dlg:_decorateMobileItemName(o, base_name) end,
			}
			assert(captured_rows[1].name == "test (heal 120; cd 11)", "R1-M1 bag row 1: " .. captured_rows[1].name)
			assert(captured_rows[2].name == "test (heal 130; cd 10)", "R1-M1 bag row 2: " .. captured_rows[2].name)
			assert(captured_rows[3].name == "loc vial (heal 95; cd 12)", "R1-M1 bag row 3: " .. captured_rows[3].name)
			assert(captured_rows[4].name == "obj (heal 85; cd 14)", "R1-M1 bag row 4: " .. captured_rows[4].name)
			-- Also check getSafeObjectDisplayName directly
			assert(MobileCompare.getSafeObjectDisplayName(p_inscr_2, { no_add_name = true }) == "test")
			assert(MobileCompare.getSafeObjectDisplayName(p_add_1, { do_color = false }) == "strange scroll")
			_G._t = orig_tr_r

			-- Batch 100r2: split tokens across been_reshaped/name/been_imbued,
			-- unidentified poisoned tinker, deep tinker beyond recursion limit, and cyclic tinker
			local p_split_pre = makePoisonObj{ been_reshaped = "iron #INSCRIP", name = "TION#" }
			local p_split_post = makePoisonObj{ name = "blade #INSCRIP", been_imbued = "TION#" }
			local unid_poison_tinker = makePoisonObj{
				name = "harmless tinker", identified = false, unided_name = "odd #INSCRIP~TION#",
			}
			local p_unid_tinker_host = makePoisonObj{ name = "steel helm", tinker = unid_poison_tinker }

			-- Build a 6-deep tinker chain (exceeds recursion limit 4) with poisoned leaf
			local deep_leaf = makePoisonObj{ name = "leaf #INSCRIPTION#" }
			local deep_node = deep_leaf
			for lv = 1, 6 do
				deep_node = makePoisonObj{ name = "layer " .. lv, tinker = deep_node }
			end
			local p_deep_host = makePoisonObj{ name = "deep mail", tinker = deep_node }

			-- Cyclic tinker reference must also fail closed without stack overflow
			local cyc_tinker = makePoisonObj{ name = "loop tinker" }
			cyc_tinker.tinker = cyc_tinker
			local p_cyc_host = makePoisonObj{ name = "cyclic boots", tinker = cyc_tinker }

			MobileCompare.newMobileInventory{
				actor = shopkeeper,
				stat_actor = guard_player,
				inven = { p_split_pre, p_split_post, p_unid_tinker_host, p_deep_host, p_cyc_host },
			}
			assert(#captured_rows == 5)
			assert(captured_rows[1].name == "iron", "batch100r2 split reshaped+name: " .. captured_rows[1].name)
			assert(captured_rows[2].name == "blade", "batch100r2 split name+imbued: " .. captured_rows[2].name)
			assert(captured_rows[3].name == "steel helm", "batch100r2 unid tinker host: " .. captured_rows[3].name)
			assert(captured_rows[4].name == "deep mail", "batch100r2 deep tinker host: " .. captured_rows[4].name)
			assert(captured_rows[5].name == "cyclic boots", "batch100r2 cyclic tinker host: " .. captured_rows[5].name)
			for i = 1, 5 do
				assert(not captured_rows[i].name:find("#", 1, true), "batch100r2 no stray '#': " .. captured_rows[i].name)
				assertNoCorruptColorTokens(simulateSdlFontDraw(captured_rows[i].name:toTString():toString()), "batch100r2 row " .. i)
			end
			-- Also check getSafeObjectDisplayName directly on all 5 adversarial objects
			assert(MobileCompare.getSafeObjectDisplayName(p_split_pre) == "iron")
			assert(MobileCompare.getSafeObjectDisplayName(p_split_post) == "blade")
			assert(MobileCompare.getSafeObjectDisplayName(p_unid_tinker_host) == "steel helm")
			assert(MobileCompare.getSafeObjectDisplayName(p_deep_host) == "deep mail")
			assert(MobileCompare.getSafeObjectDisplayName(p_cyc_host) == "cyclic boots")

			assert(gn_calls == 0, "R1-M1: o:getName() MUST NEVER be called (got " .. gn_calls .. ")")
			assert(fake_writes == 0, "R1-M1: __inscription_data_fake MUST NEVER be written (got " .. fake_writes .. ")")
			assert(rng_hits == 0, "R1-M1: ZERO RNG calls (got " .. rng_hits .. ")")
			assert(game.player.__inscription_data_fake == "original", "R1-M1: sentinel 'original' untouched")
			_G.game = orig_game_r
			_G.rng = orig_rng_r
		end

		-- =====================================================================
		-- Batch 100r R1-M2: Verify ALL 6 damage inscriptions match production
		-- talents.lua:100-142 damDesc() + Combat.lua:2362-2387 math across
		-- inc_damage, dazed, stunned, numbed, invisible_damage_penalty,
		-- generic_damage_penalty, auto_highest_inc_damage, and level penalty!
		-- =====================================================================
		do
			-- Extract and execute REAL damDesc from game/modules/tome/data/talents.lua
			-- and REAL combatGetDamageIncrease from game/modules/tome/class/interface/Combat.lua
			local tf = assert(io.open("game/modules/tome/data/talents.lua", "r"))
			local tsrc = tf:read("*a")
			tf:close()
			local dd_start = assert(tsrc:find("damDesc = function(self, type, dam)", 1, true))
			local dd_end = assert(tsrc:find("Talents.is_a_type =", dd_start, true))
			local dd_chunk = tsrc:sub(dd_start, dd_end - 1)

			local cf = assert(io.open("game/modules/tome/class/interface/Combat.lua", "r"))
			local csrc = cf:read("*a")
			cf:close()
			local cg_start = assert(csrc:find("function _M:combatGetDamageIncrease(type, straight)", 1, true))
			local cg_end = assert(csrc:find("\nend\n", cg_start, true))
			local cg_chunk = csrc:sub(cg_start, cg_end + 3)

			local prod_env = setmetatable({
				_M = {},
				_G = _G,
				DamageType = {
					COLD = "COLD", ACID = "ACID", FIRE = "FIRE",
					LIGHTNING = "LIGHTNING", NATURE = "NATURE",
					get = function(_, k) return { type = k } end,
				},
				util = { bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end },
			}, { __index = _G })
			local real_damDesc, real_combatGetDamageIncrease = setfenv(assert(loadstring(dd_chunk .. "\n" .. cg_chunk .. "\nreturn damDesc, _M.combatGetDamageIncrease")), prod_env)()

			-- Also load REAL production short_info functions from inscriptions.lua
			local prod_talents = {}
			local prod_insc_env = setmetatable({
				_t = function(s) return s end,
				damDesc = real_damDesc,
				DamageType = prod_env.DamageType,
				table = setmetatable({ clone = function(t)
					local c = {}
					for k, v in pairs(t) do c[k] = v end
					return c
				end }, { __index = table }),
				newTalent = function(t)
					prod_talents["T_" .. t.short_name] = t
				end,
			}, { __index = _G })
			setfenv(assert(loadfile("game/modules/tome/data/talents/misc/inscriptions.lua")), prod_insc_env)()

			local function makeProdActor(fields)
				local a = {
					getStat = function(_, id) return id == "wil" and 40 or 20 end,
					inscriptions_stat_multiplier = 0.25,
					attr = function(self, prop)
						if self[prop] and self[prop] ~= 0 then return self[prop] end
						return nil
					end,
					combatGetDamageIncrease = real_combatGetDamageIncrease,
					getInscriptionData = function(self)
						local d = {}
						for k, v in pairs(self._test_data) do d[k] = v end
						d.inc_stat = self:getStat(d.use_stat) * d.use_stat_mod * (1 + (self.inscriptions_stat_multiplier or 0))
						return d
					end,
				}
				for k, v in pairs(fields) do a[k] = v end
				return a
			end

			local dam_specs = {
				{ key = "RUNE:_BITING_GALE",          dt = "COLD",      div = 1, en_pat = "cold (%d+)/",       zh_pat = "冰伤(%d+)/" },
				{ key = "RUNE:_ACID_WAVE",            dt = "ACID",      div = 1, en_pat = "acid (%d+)/",       zh_pat = "酸伤(%d+)/" },
				{ key = "RUNE:_FROZEN_SPEAR",         dt = "COLD",      div = 1, en_pat = "cold (%d+);",       zh_pat = "寒冰(%d+);" },
				{ key = "RUNE:_HEAT_BEAM",            dt = "FIRE",      div = 1, en_pat = "fire (%d+);",       zh_pat = "火焰(%d+);" },
				{ key = "RUNE:_LIGHTNING",            dt = "LIGHTNING", div = 1, en_pat = "lightning (%d+);",  zh_pat = "闪电(%d+);" },
				{ key = "INFUSION:_INSIDIOUS_POISON", dt = "NATURE",    div = 7, en_pat = "nature (%d+)/t",    zh_pat = "自然(%d+)/回" },
			}

			local actor_scenarios = {
				{
					label = "inc_damage_boosted",
					fields = { inc_damage = { all = 10, COLD = 25, ACID = 30, FIRE = 40, LIGHTNING = 15, NATURE = 20 } },
				},
				{
					label = "dazed_and_inc_damage",
					fields = { dazed = true, inc_damage = { all = 20, COLD = 50, ACID = 10, FIRE = 30, LIGHTNING = 40, NATURE = 60 } },
				},
				{
					label = "stunned_numbed_invis_genpen",
					fields = {
						stunned = 1, numbed = 20, invisible_damage_penalty = 0.4, invisible_damage_penalty_divisor = 1,
						generic_damage_penalty = 15, inc_damage = { all = 50, FIRE = 50, COLD = 25, ACID = 10, LIGHTNING = 30, NATURE = 40 },
					},
				},
				{
					label = "auto_highest_and_level_penalty",
					fields = {
						level = 5,
						inc_damage = { all = 10, COLD = 80, FIRE = 20 },
						auto_highest_inc_damage = { FIRE = 15 },
						inc_damage_level_penalty = { end_level = 10, start_at = -40 },
					},
				},
			}

			local base_d = { power = 210, dur = 4, cooldown = 15, heal_factor = 40, use_stat = "wil", use_stat_mod = 0.2 }
			-- power=210, bonus = 40*0.2*1.25 = 10 -> raw = 220
			for _, sc in ipairs(actor_scenarios) do
				local a = makeProdActor(sc.fields)
				a._test_data = base_d
				for _, is_zh in ipairs({ false, true }) do
					current_zh = is_zh
					config.settings.locale = is_zh and "zh_hans" or "en_US"
					for _, sp in ipairs(dam_specs) do
						local prod_t = assert(prod_talents["T_" .. sp.key .. "_1"])
						local prod_str = prod_t.short_info(a, prod_t)
						local prod_num = assert(tonumber(prod_str:match("(%d+)")), sp.key .. " prod_str: " .. prod_str)
						local direct_num = math.floor(real_damDesc(a, sp.dt, 220) / sp.div + 1e-9)
						assert(prod_num == direct_num, ("%s %s prod_num=%d direct=%d"):format(sc.label, sp.key, prod_num, direct_num))

						local obj = { isIdentified = function() return true end, inscription_talent = sp.key, inscription_data = base_d }
						local short = MobileCompare.buildInscriptionShortInfo(a, obj)
						local pat = is_zh and sp.zh_pat or sp.en_pat
						local got_num = assert(tonumber(short:match(pat)), ("%s %s (%s) failed match %q in %q"):format(sc.label, sp.key, tostring(is_zh), pat, tostring(short)))
						assert(got_num == prod_num, ("%s %s (%s): got=%d want=%d (short=%q prod=%q)"):format(
							sc.label, sp.key, is_zh and "zh" or "en", got_num, prod_num, short, prod_str))
					end
				end
			end
			current_zh = false
			config.settings.locale = "en_US"
		end

		-- =====================================================================
		-- Batch 101d regression gates (P0 #01, P1 #04, P1 #05, P1 #06, P1 #07)
		-- =====================================================================
		do
			local d101_calls = 0
			local function trap101()
				d101_calls = d101_calls + 1
				error("TRAP: dynamic callback / RNG / mutation forbidden in Batch 101d!")
			end
			local orig_rng_101 = _G.rng
			_G.rng = setmetatable({}, { __index = function() return trap101 end })

			-- P0 #01: Scaled inscription comparison projection
			-- Exact 200 -> 110 fixture (50 STR, mult=0): equipped 100 + 2*50 = 200 vs plain 110 -> RED -90 (NOT GREEN +10!)
			local eq_heal_data = { cooldown = 12, heal = 100, use_stat = "str", use_stat_mod = 2 }
			local cand_heal_data = { cooldown = 12, heal = 110 }
			local p101_backing = {
				name = "Hero", INVEN_INVEN = 1, level = 20,
				inscriptions_stat_multiplier = 0, shield_factor = 0, shield_dur = 0,
				getStat = function(_, s)
					if s == "str" then return 50 end
					if s == "dex" then return 20 end
					if s == "mag" then return 30 end
					if s == "wil" then return 40 end
					return 15
				end,
				max_inscriptions = 3,
				inscriptions = { [1] = "INFUSION:_HEALING_1", [2] = "RUNE:_SHIELDING_2", [3] = "ADDON:_AETHER_BOLT_3" },
				inscriptions_data = {
					["INFUSION:_HEALING_1"] = eq_heal_data,
					["RUNE:_SHIELDING_2"] = { cooldown = 15, power = 100, dur = 4, use_stat = "mag", use_stat_mod = 2 },
					["ADDON:_AETHER_BOLT_3"] = { cooldown = 12, power = 100, use_stat = "mag", use_stat_mod = 5 },
				},
				talents_def = talents_def,
				inven_def = { { short_name = "FINGER", name = "Finger" }, { short_name = "HEAD", name = "Head" } },
				inven = {},
				getInven = function(self, slot) return self.inven[slot] end,
			}
			local p101 = setmetatable({}, {
				__index = function(_, k)
					if k == "__inscription_data_fake" then return "original" end
					return p101_backing[k]
				end,
				__newindex = function(_, k, v)
					if k == "__inscription_data_fake" then error("TRAP: __inscription_data_fake mutated!") end
					p101_backing[k] = v
				end,
			})
			local orig_game_101 = _G.game
			_G.game = { player = p101 }

			local cand_heal = {
				name = "healing infusion", isIdentified = function() return true end,
				inscription_talent = "INFUSION:_HEALING", inscription_data = cand_heal_data,
				getName = trap101, getDesc = trap101,
			}
			for _, is_zh in ipairs({ false, true }) do
				current_zh = is_zh
				config.settings.locale = is_zh and "zh_hans" or "en_US"
				local loc = is_zh and "zh_hans" or "en_US"

				-- 200 -> 110 must show RED -90, NEVER GREEN +10
				local sum_200_110 = MobileCompare.buildInscriptionCompareSummary(p101, cand_heal)
				assert(sum_200_110:find("#LIGHT_RED#-90#LAST#", 1, true), loc .. " P0 #01 200->110 must be RED -90: " .. tostring(sum_200_110))
				assert(not sum_200_110:find("#LIGHT_GREEN#+10#LAST#", 1, true), loc .. " P0 #01 must not show GREEN +10: " .. tostring(sum_200_110))
				assert(sum_200_110:find("#WHITE#0#LAST#", 1, true), loc .. " P0 #01 same CD=0: " .. tostring(sum_200_110))

				-- Unlike scaling stats: equipped STR(50)*2+100=200 vs candidate DEX(20)*2+110=150 -> RED -50
				local cand_dex = {
					name = "healing infusion", isIdentified = function() return true end,
					inscription_talent = "INFUSION:_HEALING",
					inscription_data = { cooldown = 12, heal = 110, use_stat = "dex", use_stat_mod = 2 },
				}
				local sum_unlike = MobileCompare.buildInscriptionCompareSummary(p101, cand_dex)
				assert(sum_unlike:find("150(#LIGHT_RED#-50#LAST#)", 1, true), loc .. " P0 #01 unlike stats: " .. tostring(sum_unlike))

				-- inscriptions_stat_multiplier=0.5: equipped 100 + 100*1.5 = 250 vs plain 150 -> RED -100
				p101_backing.inscriptions_stat_multiplier = 0.5
				local cand_150 = {
					name = "healing infusion", isIdentified = function() return true end,
					inscription_talent = "INFUSION:_HEALING",
					inscription_data = { cooldown = 12, heal = 150 },
				}
				local sum_mult = MobileCompare.buildInscriptionCompareSummary(p101, cand_150)
				assert(sum_mult:find("150(#LIGHT_RED#-100#LAST#)", 1, true), loc .. " P0 #01 stat multiplier: " .. tostring(sum_mult))
				p101_backing.inscriptions_stat_multiplier = 0

				-- Shield factor (20%) + shield dur (+2): equipped (100+60)*1.2=192, dur 4+2=6 vs candidate plain 150*1.2=180, dur 5+2=7
				p101_backing.shield_factor = 20
				p101_backing.shield_dur = 2
				local cand_shd = {
					name = "shielding rune", isIdentified = function() return true end,
					inscription_talent = "RUNE:_SHIELDING",
					inscription_data = { cooldown = 15, power = 150, dur = 5 },
				}
				local sum_shd = MobileCompare.buildInscriptionCompareSummary(p101, cand_shd)
				assert(sum_shd:find("180(#LIGHT_RED#-12#LAST#)", 1, true), loc .. " P0 #01 shield factor: " .. tostring(sum_shd))
				assert(sum_shd:find("7(#LIGHT_BLUE#+1#LAST#)", 1, true), loc .. " P0 #01 shield dur: " .. tostring(sum_shd))
				p101_backing.shield_factor = 0
				p101_backing.shield_dur = 0

				-- Unsupported / addon formula: suppress green/red directional color & label Base only / 仅基础值
				local cand_addon = {
					name = "aether bolt", isIdentified = function() return true end,
					inscription_talent = "ADDON:_AETHER_BOLT",
					inscription_data = { cooldown = 10, power = 130 },
				}
				local sum_addon = MobileCompare.buildInscriptionCompareSummary(p101, cand_addon)
				assert(sum_addon:find(is_zh and "仅基础值" or "Base only", 1, true), loc .. " P0 #01 addon Base only: " .. tostring(sum_addon))
				assert(not sum_addon:find("#LIGHT_GREEN#", 1, true) and not sum_addon:find("#LIGHT_RED#", 1, true),
					loc .. " P0 #01 addon must suppress green/red color: " .. tostring(sum_addon))
				assert(sum_addon:find("#LIGHT_BLUE#-2#LAST#", 1, true) and sum_addon:find("#LIGHT_BLUE#+30#LAST#", 1, true),
					loc .. " P0 #01 addon neutral blue delta: " .. tostring(sum_addon))

				-- P1 #04: Stunned/dazed actor damage inscription static detail parity
				p101_backing.stunned = 1
				p101_backing.inc_damage = nil
				local gale_scroll = {
					name = "biting gale rune", isIdentified = function() return true end,
					inscription_talent = "RUNE:_BITING_GALE",
					inscription_data = { cooldown = 15, power = 100, dur = 4 },
				}
				local gale_ts = MobileCompare.buildStaticInscriptionDetail(p101, gale_scroll, false)
				local gale_drawn = simulateSdlFontDraw(gale_ts:toString())
				assertNoCorruptColorTokens(extractTStringText(gale_ts), loc .. " P1 #04 gale [toTString]")
				assertNoCorruptColorTokens(gale_drawn, loc .. " P1 #04 gale [sdl_font_draw]")
				assert(gale_drawn:find(is_zh and "50（修正后，原始伤害 100）" or "50 (adjusted from 100 base)", 1, true),
					loc .. " P1 #04 stunned gale halves 100->50: " .. gale_drawn)

				-- Wild Growth explicitly marked as before actor modifiers in both languages
				local wg_scroll = {
					name = "wild growth", isIdentified = function() return true end,
					inscription_talent = "INFUSION:_WILD_GROWTH",
					inscription_data = { cooldown = 15, dur = 10, armor = 50, hard = 30 },
				}
				local wg_drawn = simulateSdlFontDraw(MobileCompare.buildStaticInscriptionDetail(p101, wg_scroll, false):toString())
				assert(wg_drawn:find(is_zh and "角色修正前" or "before actor modifiers", 1, true), loc .. " P1 #04 wild growth: " .. wg_drawn)

				-- Unmodified actor explicitly labels pre-modifier baseline
				p101_backing.stunned = nil
				local gale_base_drawn = simulateSdlFontDraw(MobileCompare.buildStaticInscriptionDetail(p101, gale_scroll, false):toString())
				assert(gale_base_drawn:find(is_zh and "100（角色修正前）" or "100 (before actor modifiers)", 1, true),
					loc .. " P1 #04 baseline gale: " .. gale_base_drawn)

				-- P1 #05: Tagged known inscription scroll (# inside tag sanitized), pickup/transmo notices, power_source
				local tagged_inscr = {
					name = "healing infusion", type = "scroll", subtype = "infusion", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "INFUSION:_HEALING",
					inscription_data = { cooldown = 12, heal = 145 },
					__tagged = "keep #1 #GOLD#best",
					__new_pickup = true,
					__transmo = true,
					power_source = { nature = true, arcane = true, antimagic = true, technique = true, psionic = true, unknown = true },
					forAllStack = function(self, f) f(self) end,
					getDisplayColor = function() return { 255, 255, 255 } end,
					getName = function(self, opts)
						if not opts or not opts.no_add_name then trap101() end
						return self.name
					end,
				}
				local det_ts = MobileCompare.buildStaticInscriptionDetail(p101, tagged_inscr, false)
				local det_parsed = extractTStringText(det_ts)
				local det_drawn = simulateSdlFontDraw(det_ts:toString())
				assertNoCorruptColorTokens(det_parsed, loc .. " P1 #05 detail [toTString]")
				assertNoCorruptColorTokens(det_drawn, loc .. " P1 #05 detail [sdl_font_draw]")
				assert(det_drawn:find("=keep 1 best=", 1, true), loc .. " P1 #05 sanitized tag in detail: " .. det_drawn)
				assert(det_drawn:find(is_zh and "新拾取" or "Newly picked up", 1, true), loc .. " P1 #05 pickup: " .. det_drawn)
				assert(det_drawn:find(is_zh and "自动转化" or "automatically be transmogrified", 1, true), loc .. " P1 #05 transmo: " .. det_drawn)
				assert(det_drawn:find(is_zh and "自然力量" or "nature", 1, true)
					and det_drawn:find(is_zh and "奥术力量" or "arcane forces", 1, true)
					and det_drawn:find(is_zh and "超能力量" or "psionic forces", 1, true), loc .. " P1 #05 power_source: " .. det_drawn)

				-- P1 #06: Safe public fields on unidentified items + strict actor gates for shields/gloves + ZERO secret leaks
				local unid_2h = {
					name = "SECRET GREATBLADE", type = "weapon", subtype = "SECRET_GREATSWORD", encumber = 6,
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "heavy steel greatsword" end,
					getName = trap101, getDesc = trap101,
					stacked = { { encumber = 6 }, { encumber = 6 } },
					__tagged = "stash #7",
					__new_pickup = true,
					__transmo = true,
					slot_forbid = "OFFHAND",
					double_weapon = true,
					require = { stat = { str = 24 }, level = 12 },
					combat = {
						dam = 9999, apr = 777, damtype = "PHYSICAL",
						melee_project = { FIRE = 888, COLD = 666 },
						special_on_hit = { desc = "SECRET ON HIT" },
						wil_attack = true,
					},
					on_block = function() end,
					wielder = { lite = 3, inc_stats = { str = 555 } },
					wielded = true,
					use_power = { name = "SECRET POWER", power = 50 },
				}
				local u2h_ts = MobileCompare.buildUnidentifiedDesc(unid_2h, p101)
				local u2h_parsed = extractTStringText(u2h_ts)
				local u2h_drawn = simulateSdlFontDraw(u2h_ts:toString())
				assertNoCorruptColorTokens(u2h_parsed, loc .. " P1 #06 unid 2h [toTString]")
				assertNoCorruptColorTokens(u2h_drawn, loc .. " P1 #06 unid 2h [sdl_font_draw]")
				assert(u2h_drawn:find("heavy steel greatsword x3", 1, true), loc .. " P1 #06 stack count: " .. u2h_drawn)
				assert(u2h_drawn:find("=stash 7=", 1, true), loc .. " P1 #06 escaped tag: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "必须双手持握" or "both hands", 1, true), loc .. " P1 #06 2h: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "主手和副手" or "weapon and offhand", 1, true), loc .. " P1 #06 double: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "力量 24" or "Strength 24", 1, true)
					and u2h_drawn:find(is_zh and "等级 12" or "Level 12", 1, true), loc .. " P1 #06 reqs: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "物理" or "PHYSICAL", 1, true)
					and u2h_drawn:find(is_zh and "火焰" or "fire", 1, true)
					and u2h_drawn:find(is_zh and "寒冷" or "cold", 1, true), loc .. " P1 #06 damtypes: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "特殊效果" or "special effects when it strikes", 1, true), loc .. " P1 #06 on-hit: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "格挡近战" or "blocked", 1, true), loc .. " P1 #06 on-block: " .. u2h_drawn)
				assert(u2h_drawn:find("+3", 1, true), loc .. " P1 #06 lite: " .. u2h_drawn)
				assert(u2h_drawn:find(is_zh and "可激活的能力" or "activatable power", 1, true), loc .. " P1 #06 wielded activatable: " .. u2h_drawn)
				-- ZERO secret leaks or hidden numeric amounts!
				for _, secret in ipairs({ "SECRET", "9999", "777", "888", "666", "555" }) do
					assert(not u2h_drawn:find(secret, 1, true), loc .. " P1 #06 leaked " .. secret .. ": " .. u2h_drawn)
				end

				-- Unwielded item must NOT expose activatable power clue
				unid_2h.wielded = false
				local u2h_bag_drawn = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_2h, p101):toString())
				assert(not u2h_bag_drawn:find(is_zh and "可激活的能力" or "activatable power", 1, true),
					loc .. " P1 #06 unwielded must hide activatable clue: " .. u2h_bag_drawn)

				-- Shield & Glove desktop actor gates (Object.lua:1224-1234)
				local unid_shield = {
					name = "SECRET SHIELD", type = "armor", subtype = "shield", wielded = true,
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "iron shield" end,
					special_combat = { dam = 500, damtype = "ACID" },
				}
				local unid_gloves = {
					name = "SECRET GLOVES", type = "armor", subtype = "hands", wielded = true,
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "leather gloves" end,
					wielder = { combat = { dam = 400, damtype = "LIGHTNING" } },
				}
				-- Without talent/attr/setting: shield & glove combat MUST stay hidden
				local sh_hide = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_shield, p101):toString())
				local gl_hide = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_gloves, p101):toString())
				assert(not sh_hide:find(is_zh and "酸性" or "ACID", 1, true) and not sh_hide:find("500", 1, true), loc .. " P1 #06 shield gated off: " .. sh_hide)
				assert(not gl_hide:find(is_zh and "闪电" or "LIGHTNING", 1, true) and not gl_hide:find("400", 1, true), loc .. " P1 #06 gloves gated off: " .. gl_hide)
				-- With talent gate enabled: damage TYPE shown, numeric dam STILL hidden!
				p101_backing.talents_types = { ["technique/shield-offense"] = true }
				p101_backing.talents = { T_EMPTY_HAND = 1 }
				local sh_show = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_shield, p101):toString())
				local gl_show = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_gloves, p101):toString())
				assert(sh_show:find(is_zh and "酸性" or "ACID", 1, true) and not sh_show:find("500", 1, true), loc .. " P1 #06 shield gated on: " .. sh_show)
				assert(gl_show:find(is_zh and "闪电" or "LIGHTNING", 1, true) and not gl_show:find("400", 1, true), loc .. " P1 #06 gloves gated on: " .. gl_show)
				p101_backing.talents_types = nil
				p101_backing.talents = nil

				-- P1 #07: Unified indexed comparison targets, decorated same-name rings, skipped unid, and worn Ring 1 vs Ring 2
				local ring_a = {
					name = "Copper Ring", type = "jewelry", subtype = "ring", encumber = 0.1,
					isIdentified = function() return true end,
					wornInven = function() return "FINGER" end,
					getName = function(_, opts)
						if opts and opts.no_add_name then return "Copper Ring" end
						return "Copper Ring #{italic}#<spiked>#{normal}# #ORANGE#=fire=#LAST# (3/3)"
					end,
					getDesc = function(_, np, cmp)
						return ("#WHITE#Ring A Body (targets=%d)#LAST#"):format(cmp and #cmp or 0):toTString()
					end,
				}
				local ring_b = {
					name = "Copper Ring", type = "jewelry", subtype = "ring", encumber = 0.1,
					isIdentified = function() return true end,
					wornInven = function() return "FINGER" end,
					getName = function(_, opts)
						if opts and opts.no_add_name then return "Copper Ring" end
						return "Copper Ring #ORANGE#=cold=#LAST# (1/3)"
					end,
					getDesc = function(_, np, cmp)
						return ("#WHITE#Ring B Body (targets=%d)#LAST#"):format(cmp and #cmp or 0):toTString()
					end,
				}
				local ring_unid = {
					name = "SECRET RING", type = "jewelry", subtype = "ring", encumber = 0.1,
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "banded ring" end,
					wornInven = function() return "FINGER" end,
					getName = trap101,
				}
				local ring_bag = {
					name = "Gold Ring", type = "jewelry", subtype = "ring", encumber = 0.1,
					isIdentified = function() return true end,
					wornInven = function() return "FINGER" end,
					getName = function() return "Gold Ring" end,
					getDesc = function(_, np, cmp)
						return ("#WHITE#Bag Ring (targets=%d)#LAST#"):format(cmp and #cmp or 0):toTString()
					end,
				}

				-- Case 1: Slot 1 = unid, Slot 2 = ring_b -> getCompareTargets={ring_b}, summary marks slot 1 skipped and slot 2 Finger[1]!
				p101_backing.inven.FINGER = { worn = true, max = 2, [1] = ring_unid, [2] = ring_b }
				local cmp_targets = MobileCompare.getCompareTargets(p101, ring_bag, false)
				assert(cmp_targets and #cmp_targets == 1 and cmp_targets[1] == ring_b, loc .. " P1 #07 target list")
				local sum_skip = MobileCompare.buildCompareSummary(p101, ring_bag, false)
				assert(sum_skip:find(is_zh and "未鉴定已跳过" or "unid, skipped", 1, true), loc .. " P1 #07 skipped label: " .. sum_skip)
				assert(sum_skip:find("Finger[1] Copper Ring =cold= (1/3)", 1, true), loc .. " P1 #07 target index [1] not shifted: " .. sum_skip)
				assert(not sum_skip:find("[2]", 1, true) and not sum_skip:find("SECRET", 1, true), loc .. " P1 #07 no [2] or SECRET: " .. sum_skip)

				-- Case 2: Two same-name rings with distinct decorations are distinguishable
				p101_backing.inven.FINGER = { worn = true, max = 2, [1] = ring_a, [2] = ring_b }
				local sum_same = MobileCompare.buildCompareSummary(p101, ring_bag, false)
				assert(sum_same:find("Finger[1] Copper Ring <spiked> =fire= (3/3)", 1, true)
					and sum_same:find("Finger[2] Copper Ring =cold= (1/3)", 1, true),
					loc .. " P1 #07 decorated same-name rings: " .. sum_same)

				-- Case 3: Inspecting WORN Ring 1 in ShowEquipInven compares against WORN Ring 2 (NOT suppressed!)
				local inv_dlg_101 = setmetatable({
					is_mobile = true, mobile_compare = true,
					equip_actor = p101, inven_actor = p101,
					c_desc = makeDescZone(),
					_isItemWorn = function(_, inv_id) return inv_id == "FINGER" or inv_id == "HEAD" end,
					_getMobileSlotDisplayName = function(_, sl) return MobileCompare.getSlotDisplayName(p101, sl) end,
				}, { __index = ShowEquipInven })
				inv_dlg_101:updateMobileDetail({ object = ring_a, inven = "FINGER", item = 1 })
				local worn_parsed = extractTStringText(inv_dlg_101.c_desc.switched)
				local worn_drawn = simulateSdlFontDraw(inv_dlg_101.c_desc.switched:toString())
				assertNoCorruptColorTokens(worn_parsed, loc .. " P1 #07 worn ring [toTString]")
				assertNoCorruptColorTokens(worn_drawn, loc .. " P1 #07 worn ring [sdl_font_draw]")
				assert(worn_drawn:find(is_zh and "Finger (当前)" or "Finger (self)", 1, true)
					and worn_drawn:find("Finger[1] Copper Ring =cold= (1/3)", 1, true)
					and worn_drawn:find("Ring A Body (targets=1)", 1, true),
					loc .. " P1 #07 worn ring compares against other ring: " .. worn_drawn)

				-- Case 4: Lone worn ring (slot 2 empty) -> no spurious compare header
				p101_backing.inven.FINGER = { worn = true, max = 2, [1] = ring_a }
				assert(MobileCompare.getCompareTargets(p101, ring_a, true) == nil)
				assert(MobileCompare.buildCompareSummary(p101, ring_a, true) == nil)

				-- =============================================================
				-- Batch 101dr regression gates (R1-B1/R2-M1, R1-M1/R2-N1, R1-N1..N3)
				-- =============================================================

				-- R1-B1 + R2-M1: _G.DamageType == nil; both with engine.DamageType populated
				-- and with NO DamageType registry at all, ITEM_* / tdesc / unresolved types
				-- MUST fail closed to the generic special-effects clue with ZERO raw ID leaks.
				local orig_g_dt = _G.DamageType
				local orig_g_eng = _G.engine
				local orig_pl_dt = package.loaded["engine.DamageType"]
				_G.DamageType = nil
				_G.engine = nil

				local unid_proc_wep = {
					name = "SECRET EGO BLADE", type = "weapon", subtype = "longsword",
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "steel longsword" end,
					combat = {
						dam = 999, damtype = "PHYSICAL",
						melee_project = {
							FIRE = 45,
							ITEM_DARKNESS_NUMBING = 25,
							ITEM_ANTIMAGIC_MANABURN = 30,
							CUSTOM_SECRET_TDESC = 15,
						},
					},
				}

				-- Subcase A: populated engine.DamageType (real ToME4 runtime where _G.DamageType == nil)
				local dt_defs = {
					PHYSICAL = { name = "physical" },
					FIRE = { name = "fire" },
					ITEM_DARKNESS_NUMBING = { name = "numbing darkness", tdesc = function() return "numbs" end },
					ITEM_ANTIMAGIC_MANABURN = { name = "manaburn", tdesc = function() return "burns mana" end },
					CUSTOM_SECRET_TDESC = { name = "secret proc", tdesc = function() return "secret" end },
				}
				package.loaded["engine.DamageType"] = {
					dam_def = dt_defs,
					get = function(self, id)
						return assert(self.dam_def[id], "unknown dt " .. tostring(id))
					end,
				}
				local proc_a = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_proc_wep, p101):toString())
				assert(proc_a:find(is_zh and "火焰" or "fire", 1, true), loc .. " R1-B1 populated DT keeps fire: " .. proc_a)
				assert(proc_a:find(is_zh and "特殊效果" or "special effects when it strikes", 1, true),
					loc .. " R1-B1 populated DT shows special-effect warning: " .. proc_a)
				for _, leak in ipairs({ "ITEM_DARKNESS_NUMBING", "item_darkness_numbing", "ITEM_ANTIMAGIC_MANABURN", "item_antimagic_manaburn", "CUSTOM_SECRET_TDESC", "custom_secret_tdesc", "secret proc" }) do
					assert(not proc_a:find(leak, 1, true), loc .. " R1-B1 populated DT leaked " .. leak .. ": " .. proc_a)
				end

				-- Subcase B: NO DamageType registry at all (fail closed on unresolved & ITEM_*)
				package.loaded["engine.DamageType"] = nil
				local proc_b = simulateSdlFontDraw(MobileCompare.buildUnidentifiedDesc(unid_proc_wep, p101):toString())
				assert(proc_b:find(is_zh and "火焰" or "fire", 1, true), loc .. " R1-B1 no-DT keeps core fire: " .. proc_b)
				assert(proc_b:find(is_zh and "特殊效果" or "special effects when it strikes", 1, true),
					loc .. " R1-B1 no-DT shows special-effect warning: " .. proc_b)
				for _, leak in ipairs({ "ITEM_DARKNESS_NUMBING", "item_darkness_numbing", "ITEM_ANTIMAGIC_MANABURN", "item_antimagic_manaburn", "CUSTOM_SECRET_TDESC", "custom_secret_tdesc" }) do
					assert(not proc_b:find(leak, 1, true), loc .. " R1-B1 no-DT leaked " .. leak .. ": " .. proc_b)
				end

				_G.DamageType = orig_g_dt
				_G.engine = orig_g_eng
				package.loaded["engine.DamageType"] = orig_pl_dt

				-- R1-M1 + R2-N1: Read-only mirror of Actor:updateObjectRequirements()
				local swap_actor = {
					level = 20,
					getStat = function(_, s)
						if s == "str" then return 50 end
						if s == "dex" then return 12 end
						if s == "mag" then return 12 end
						if s == "cun" then return 12 end
						return 10
					end,
					talents = {},
				}
				-- 1) T_AGILE_DEFENSE: STR 50 / DEX 12 shield requiring STR 40 -> RED Dexterity 40 (NOT green Strength 40!)
				swap_actor.talents = { T_AGILE_DEFENSE = 1 }
				local agile_sh = {
					name = "SECRET SHIELD", type = "armor", subtype = "shield",
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "iron shield" end,
					require = { stat = { str = 40 } },
				}
				local agile_raw = MobileCompare.buildUnidentifiedDesc(agile_sh, swap_actor):toString()
				assert(agile_raw:find(is_zh and "#LIGHT_RED#- 敏捷 40#WHITE#" or "#LIGHT_RED#- Dexterity 40#WHITE#", 1, true),
					loc .. " R1-M1 T_AGILE_DEFENSE must show RED Dex 40: " .. agile_raw)
				assert(not agile_raw:find(is_zh and "力量" or "Strength", 1, true),
					loc .. " R1-M1 T_AGILE_DEFENSE must not show Strength: " .. agile_raw)
				assert(agile_sh.require.stat.str == 40 and agile_sh.require.stat.dex == nil, "R1-M1 zero mutation on agile_sh")

				-- 2) T_STRENGTH_OF_PURPOSE: weapon & ammo str -> mag
				swap_actor.talents = { T_STRENGTH_OF_PURPOSE = 1 }
				for _, wtype in ipairs({ "weapon", "ammo" }) do
					local sop_obj = {
						name = "SECRET " .. wtype, type = wtype, subtype = "longsword",
						isIdentified = function() return false end,
						getUnidentifiedName = function() return "steel " .. wtype end,
						require = { stat = { str = 40 } },
					}
					local sop_raw = MobileCompare.buildUnidentifiedDesc(sop_obj, swap_actor):toString()
					assert(sop_raw:find(is_zh and "#LIGHT_RED#- 魔法 40#WHITE#" or "#LIGHT_RED#- Magic 40#WHITE#", 1, true),
						loc .. " R1-M1 T_STRENGTH_OF_PURPOSE " .. wtype .. ": " .. sop_raw)
					assert(sop_obj.require.stat.str == 40 and sop_obj.require.stat.mag == nil, "R1-M1 zero mutation on " .. wtype)
				end

				-- 3) T_SKIRMISHER_BUCKLER_EXPERTISE: shield str -> cun
				swap_actor.talents = { T_SKIRMISHER_BUCKLER_EXPERTISE = 1 }
				local buckler_sh = {
					name = "SECRET BUCKLER", type = "armor", subtype = "shield",
					isIdentified = function() return false end,
					getUnidentifiedName = function() return "rough buckler" end,
					require = { stat = { str = 40 } },
				}
				local buckler_raw = MobileCompare.buildUnidentifiedDesc(buckler_sh, swap_actor):toString()
				assert(buckler_raw:find(is_zh and "#LIGHT_RED#- 灵巧 40#WHITE#" or "#LIGHT_RED#- Cunning 40#WHITE#", 1, true),
					loc .. " R1-M1 T_SKIRMISHER_BUCKLER_EXPERTISE: " .. buckler_raw)
				assert(buckler_sh.require.stat.str == 40 and buckler_sh.require.stat.cun == nil, "R1-M1 zero mutation on buckler")

				-- Batch 105b: redundant inscription type+weight line is removed from inscription detail
				if is_zh then
					for _, sub_case in ipairs({
						{ sub = "infusion", tal = "INFUSION:_HEALING", data = { heal = 100, cooldown = 12 } },
						{ sub = "rune",     tal = "RUNE:_SHIELDING",   data = { power = 100, dur = 5, cooldown = 15 } },
						{ sub = "taint",    tal = "TAINT:_PURGING",    data = { dur = 5, cooldown = 20 } },
					}) do
						local sub_obj = {
							name = "test", type = "scroll", subtype = sub_case.sub, encumber = 0.1,
							isIdentified = function() return true end,
							inscription_talent = sub_case.tal, inscription_data = sub_case.data,
						}
						local sub_drawn = simulateSdlFontDraw(MobileCompare.buildStaticInscriptionDetail(p101, sub_obj, false):toString())
						assert(not sub_drawn:find("铭文 / ", 1, true) and not sub_drawn:find("(重量:", 1, true),
							"Batch 105b must omit redundant type+weight line in:\n" .. sub_drawn)
					end
				end

				-- R2-N3: RUNE_OF_THE_RIFT applies projectPureDamDesc in projectInscriptionMetrics (consistent with appendMechanics)
				p101_backing.dazed = true
				p101_backing.inscriptions[3] = "RUNE_OF_THE_RIFT_3"
				p101_backing.inscriptions_data["RUNE_OF_THE_RIFT_3"] = { cooldown = 14 }
				local rift_cand = {
					name = "Rune of the Rift", isIdentified = function() return true end,
					inscription_talent = "RUNE_OF_THE_RIFT", inscription_data = { cooldown = 12 },
				}
				-- wil=40 -> base=310, dazed 0.5x -> 155 in BOTH compare summary and static detail!
				local rift_cmp = MobileCompare.buildInscriptionCompareSummary(p101, rift_cand)
				local rift_det = simulateSdlFontDraw(MobileCompare.buildStaticInscriptionDetail(p101, rift_cand, true):toString())
				assert(rift_cmp:find("155(#WHITE#0#LAST#)", 1, true), loc .. " R2-N3 Rift compare dazed=155: " .. tostring(rift_cmp))
				assert(rift_det:find(is_zh and "155（修正后，原始伤害 310）" or "155 (adjusted from 310 base)", 1, true),
					loc .. " R2-N3 Rift detail dazed=155: " .. rift_det)
				p101_backing.dazed = nil
				p101_backing.inscriptions[3] = "ADDON:_AETHER_BOLT_3"
			end

			-- R1-N1: isObjectIdentifiedSafe avoids ObjectIdentify:isIdentified() cache write on o.identified
			do
				local orig_oi = package.loaded["engine.interface.ObjectIdentify"]
				local stock_oi_fn = function(self)
					if game.object_known_types and game.object_known_types[self.type]
						and game.object_known_types[self.type][self.subtype]
						and game.object_known_types[self.type][self.subtype][self.name] then
						self.identified = game.object_known_types[self.type][self.subtype][self.name]
					end
					if self.auto_id then self.identified = self.auto_id end
					return self.identified
				end
				package.loaded["engine.interface.ObjectIdentify"] = { isIdentified = stock_oi_fn }
				_G.game = {
					player = p101,
					object_known_types = { scroll = { infusion = { ["healing infusion"] = true } } },
				}
				local auto_obj = { type = "misc", subtype = "misc", name = "orb", auto_id = true, isIdentified = stock_oi_fn }
				local known_type_obj = { type = "scroll", subtype = "infusion", name = "healing infusion", isIdentified = stock_oi_fn }
				local unid_stock_obj = { type = "scroll", subtype = "infusion", name = "unknown infusion", isIdentified = stock_oi_fn }
				assert(MobileCompare.isObjectIdentifiedSafe(auto_obj) == true and rawget(auto_obj, "identified") == nil,
					"R1-N1 auto_id object must NOT cache-write o.identified")
				assert(MobileCompare.isObjectIdentifiedSafe(known_type_obj) == true and rawget(known_type_obj, "identified") == nil,
					"R1-N1 known-type object must NOT cache-write o.identified")
				assert(MobileCompare.isObjectIdentifiedSafe(unid_stock_obj) == false and rawget(unid_stock_obj, "identified") == nil,
					"R1-N1 unidentified stock object stays false with nil o.identified")
				package.loaded["engine.interface.ObjectIdentify"] = orig_oi
				_G.game = { player = p101 }
			end

			assert(eq_heal_data.inc_stat == nil and cand_heal_data.inc_stat == nil, "Batch 101d: zero inscription_data mutation")
			assert(game.player.__inscription_data_fake == "original", "Batch 101d: sentinel 'original' untouched")
			assert(d101_calls == 0, "Batch 101d: ZERO dynamic callbacks / RNG (got " .. d101_calls .. ")")
			current_zh = false
			config.settings.locale = "en_US"
			_G.game = orig_game_101
			_G.rng = orig_rng_101
		end

		-- =====================================================================
		-- Batch 102b regression gates: Clean player-facing inscription detail
		-- across ALL 34 vanilla inscriptions + unknown addon fallback in BOTH
		-- en_US and zh_hans, verified through real toTString() + sdl_font_draw().
		-- =====================================================================
		do
			local d102_calls = 0
			local function trap102()
				d102_calls = d102_calls + 1
				error("TRAP: dynamic callback / RNG / mutation forbidden in Batch 102b!")
			end
			local orig_rng_102 = _G.rng
			_G.rng = setmetatable({}, { __index = function() return trap102 end })

			local p102_backing = {
				name = "Hero", INVEN_INVEN = 1, level = 20,
				life = 80, max_life = 100, mana_regen = 2, sight = 10,
				inscriptions_stat_multiplier = 0, shield_factor = 0, shield_dur = 0,
				getStat = function(_, s)
					if s == "wil" then return 10 end
					if s == "mag" then return 30 end
					if s == "str" then return 50 end
					return 20
				end,
				max_inscriptions = 3,
				inscriptions = { [1] = "INFUSION:_REGENERATION_1", [2] = "INFUSION:_WILD_2" },
				inscriptions_data = {
					["INFUSION:_REGENERATION_1"] = { cooldown = 10, heal = 100, dur = 5 },
					["INFUSION:_WILD_2"] = { cooldown = 14, power = 16, dur = 3, what = { physical = true } },
				},
				talents_def = talents_def,
			}
			local p102 = setmetatable({}, {
				__index = function(_, k)
					if k == "__inscription_data_fake" then return "original" end
					return p102_backing[k]
				end,
				__newindex = function(_, k, v)
					if k == "__inscription_data_fake" then error("TRAP: __inscription_data_fake mutated!") end
					p102_backing[k] = v
				end,
			})
			local orig_game_102 = _G.game
			_G.game = { player = p102 }

			local shared_b102_data = {
				__id = 1,
				cooldown = 13, heal = 60, shield = 40, power = 70, die_at = 200,
				effects = 2, speed = 500, range = 20, mana = 200, dur = 5, turns = 4,
				reduce = 2, heal_factor = 40, resist = 20, move = 40, blocks = 3,
				threshold = 60, reduction = 0.25, esp = "demon",
				use_stat = "wil", use_stat_mod = 3.4,
				what = { magical = true },
				wards = { COLD = 3, PHYSICAL = 2 },
			}
			-- Note: wil=10 * mod=3.4 = +34 bonus (regen heal = 94, wild power = 104, etc.)

			local FORBIDDEN_BOTH = {
				"use stat mod", "use_stat_mod", "use stat", "use_stat",
				"use any stat", "use_any_stat", "inc stat", "inc_stat",
				"__id", "Fields:", "字段：", "Base:", "基础：",
				"Stat bonus", "属性加成", "Clears:", "清除效果",
				"/ heal", "/ utility", "/ attack", "Slot 1", "槽位 1",
				"瞬发技能", "权重",
				"铭文 / ", "Inscription / ", "(重量:", "(Weight:",
				"1 回合 ·", "1 turn ·", "· 冷却", "· Cooldown",
				"距离：自身", "Range: self", "其他槽位", "Other slots:",
				"已铭刻：", "Engraved:", "自然治愈",
			}
			local FORBIDDEN_ZH_ONLY = {
				"基础", "magical", "physical", "mental", "humanoid", "demon",
				"COLD:", "PHYSICAL:", "Instant", "Range:", "Cooldown:",
			}

			local function assertCleanDetail(ts, is_zh, ctx)
				local parsed = extractTStringText(ts)
				local drawn = simulateSdlFontDraw(ts:toString())
				assertNoCorruptColorTokens(parsed, ctx .. " [toTString]")
				assertNoCorruptColorTokens(drawn, ctx .. " [sdl_font_draw]")
				for _, text in ipairs({ parsed, drawn }) do
					for _, bad in ipairs(FORBIDDEN_BOTH) do
						assert(not text:find(bad, 1, true), ("%s leaked %q in:\n%s"):format(ctx, bad, text))
					end
					if is_zh then
						for _, bad in ipairs(FORBIDDEN_ZH_ONLY) do
							assert(not text:find(bad, 1, true), ("%s (zh_hans) leaked %q in:\n%s"):format(ctx, bad, text))
						end
					end
				end
				return drawn
			end

			local kinds_cycle = { "heal", "utility", "attack" }
			for _, is_zh in ipairs({ false, true }) do
				current_zh = is_zh
				config.settings.locale = is_zh and "zh_hans" or "en_US"
				local loc = is_zh and "zh_hans" or "en_US"

				-- 1) Audit ALL 34 vanilla inscriptions in BOTH locales
				local cnt34 = 0
				for _, talent in pairs(talents_def) do
					local base_key = talent.short_name:match("^(.+)_1$")
					if base_key then
						cnt34 = cnt34 + 1
						local sub = base_key:find("^INFUSION:") and "infusion"
							or (base_key:find("^TAINT:") and "taint" or "rune")
						local obj = {
							name = talent.name, type = "scroll", subtype = sub,
							inscription_kind = kinds_cycle[(cnt34 % 3) + 1],
							encumber = 0.1,
							isIdentified = function() return true end,
							inscription_talent = base_key .. "_1",
							inscription_data = shared_b102_data,
							power_source = { nature = true },
							__tagged = "keep #1",
							__new_pickup = true,
							__transmo = true,
							getName = function(self, opts) if not opts or not opts.no_add_name then return trap102() end return self.name end, getDesc = trap102,
						}
						local ts = MobileCompare.buildStaticInscriptionDetail(p102, obj, true)
						local drawn = assertCleanDetail(ts, is_zh, loc .. "/" .. base_key)
						-- Batch 105b: clean separate metadata lines (NO redundant type+weight line, NO middots, NO 1-turn, NO self-range)
						if is_zh then
							assert(drawn:find("冷却时间：13", 1, true), loc .. "/" .. base_key .. " cooldown:\n" .. drawn)
							if talent.no_energy then
								assert(drawn:find("使用时间：瞬发", 1, true), loc .. "/" .. base_key .. " instant:\n" .. drawn)
							else
								assert(not drawn:find("使用时间：", 1, true) and not drawn:find("\n1 回合\n", 1, true) and not drawn:find("1 回合 ·", 1, true),
									loc .. "/" .. base_key .. " non-instant:\n" .. drawn)
							end
						else
							assert(drawn:find("Cooldown: 13", 1, true), loc .. "/" .. base_key .. " cooldown:\n" .. drawn)
							if talent.no_energy then
								assert(drawn:find("Use Speed: Instant", 1, true), loc .. "/" .. base_key .. " instant:\n" .. drawn)
							else
								assert(not drawn:find("Use Speed:", 1, true) and not drawn:find("\n1 turn\n", 1, true) and not drawn:find("1 turn ·", 1, true),
									loc .. "/" .. base_key .. " non-instant:\n" .. drawn)
							end
						end
						-- Check preserved notices, tag, and power_source
						assert(drawn:find("=keep 1=", 1, true), loc .. "/" .. base_key .. " tag")
						assert(drawn:find(is_zh and "新拾取" or "Newly picked up", 1, true), loc .. "/" .. base_key .. " pickup")
						assert(drawn:find(is_zh and "自动转化" or "automatically be transmogrified", 1, true), loc .. "/" .. base_key .. " transmo")
						assert(drawn:find(is_zh and "自然力量" or "nature", 1, true), loc .. "/" .. base_key .. " power_source")
					end
				end
				assert(cnt34 == 34, "expected 34 vanilla inscriptions, got " .. cnt34)

				-- 2) RUNE:_REFLECTION_SHIELD cooldown precedence: d.cd > d.cooldown
				for _, rcase in ipairs({
					{ data = { cd = 9, cooldown = 13, power = 120, dur = 5 }, want_en = "Cooldown: 9", want_zh = "冷却时间：9" },
					{ data = { cd = 15 }, want_en = "Cooldown: 15", want_zh = "冷却时间：15" },
					{ data = { cooldown = 14, power = 120, dur = 5 }, want_en = "Cooldown: 14", want_zh = "冷却时间：14" },
				}) do
					local r_obj = {
						name = "reflection shield", type = "scroll", subtype = "rune", encumber = 0.1,
						isIdentified = function() return true end,
						inscription_talent = "RUNE:_REFLECTION_SHIELD",
						inscription_data = rcase.data,
					}
					local r_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, r_obj, false), is_zh, loc .. "/reflection_cd")
					assert(r_drawn:find(is_zh and rcase.want_zh or rcase.want_en, 1, true), loc .. " reflection cd:\n" .. r_drawn)
				end

				-- 3) INFUSION:_WILD single / dual / triple / other localized cleanse categories woven cleanly
				for _, wcase in ipairs({
					{
						what = { magical = true }, power = 19.2, dur = 2,
						en = "Cures 1 random magical detrimental effect (plus matching cross-tier effect) and grants 19.2% resist all for 2 turns.",
						zh = "随机解除 1 个魔法负面效果，额外清除对应的跨阶效果，并使全抗提高 19.2%，持续 2 回合。",
					},
					{
						what = { physical = true, mental = true }, power = 22, dur = 4,
						en = "Cures 1 random mental, physical detrimental effect of each type (plus matching cross-tier effects) and grants 22% resist all for 4 turns.",
						zh = "随机解除精神、物理负面效果各 1 个，额外清除对应的跨阶效果，并使全抗提高 22%，持续 4 回合。",
					},
					{
						what = { other = true }, power = 15, dur = 3,
						en = "Cures 1 random other detrimental effect (plus matching cross-tier effect) and grants 15% resist all for 3 turns.",
						zh = "随机解除 1 个其他负面效果，额外清除对应的跨阶效果，并使全抗提高 15%，持续 3 回合。",
					},
				}) do
					local w_obj = {
						name = "wild infusion", type = "scroll", subtype = "infusion",
						inscription_kind = "utility", encumber = 0.1,
						isIdentified = function() return true end,
						inscription_talent = "INFUSION:_WILD_1",
						inscription_data = { cooldown = 14, power = wcase.power, dur = wcase.dur, what = wcase.what, __id = 1 },
					}
					local w_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, w_obj, false), is_zh, loc .. "/wild_what")
					assert(w_drawn:find(is_zh and wcase.zh or wcase.en, 1, true), loc .. " wild wording:\n" .. w_drawn)
				end

				-- 4) RUNE:_PRISMATIC & RUNE:_VISION localize wards & ESP in zh_hans
				local pris_obj = {
					name = "prismatic rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "RUNE:_PRISMATIC",
					inscription_data = { cooldown = 20, dur = 5, wards = { COLD = 3, PHYSICAL = 2 } },
				}
				local pris_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, pris_obj, false), is_zh, loc .. "/prismatic")
				assert(pris_drawn:find(is_zh and "寒冷 3 次、物理 2 次" or "3 cold, 2 physical", 1, true), loc .. " prismatic wards:\n" .. pris_drawn)

				local vis_default = {
					name = "vision rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "RUNE:_VISION",
					inscription_data = { cooldown = 20, power = 30, range = 12, dur = 5 },
				}
				local vis_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, vis_default, false), is_zh, loc .. "/vision_default")
				assert(vis_drawn:find(is_zh and "并感知人形" or "sense humanoid", 1, true), loc .. " vision esp default:\n" .. vis_drawn)
				local vis_demon = {
					name = "vision rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "RUNE:_VISION",
					inscription_data = { cooldown = 20, power = 30, range = 12, dur = 5, esp = "demon" },
				}
				local vis_demon_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, vis_demon, false), is_zh, loc .. "/vision_demon")
				assert(vis_demon_drawn:find(is_zh and "并感知恶魔" or "sense demon", 1, true), loc .. " vision esp demon:\n" .. vis_demon_drawn)

				-- 4b) R1-N1: RUNE:_PHASE_DOOR without d.power substitutes 0 (not d.range), matching inscriptions.lua action
				-- str=50 * use_stat_mod=1 = bonus 50 -> 0 + 3*50 = 150 defense (NOT 20 + 150 = 170)
				local pd_no_pow = {
					name = "phase door rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "RUNE:_PHASE_DOOR",
					inscription_data = { cooldown = 12, range = 20, dur = 3, use_stat = "str", use_stat_mod = 1 },
				}
				local pd_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, pd_no_pow, false), is_zh, loc .. "/phase_door_no_power")
				assert(pd_drawn:find(is_zh and "增加 150 闪避" or "gain 150 defense", 1, true), loc .. " R1-N1 phase door 150 defense:\n" .. pd_drawn)
				assert(not pd_drawn:find("170", 1, true), loc .. " R1-N1 phase door must not use d.range (170):\n" .. pd_drawn)

				-- 4c) R1-M1: Adjusted damage in zh_hans uses "原始伤害" and zero bare "基础"
				p102_backing.stunned = 1
				local gale_adj = {
					name = "biting gale rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "RUNE:_BITING_GALE",
					inscription_data = { cooldown = 15, power = 100, dur = 4 },
				}
				local gale_adj_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, gale_adj, false), is_zh, loc .. "/gale_adj")
				assert(gale_adj_drawn:find(is_zh and "50（修正后，原始伤害 100）" or "50 (adjusted from 100 base)", 1, true), loc .. " R1-M1 gale adj:\n" .. gale_adj_drawn)
				p102_backing.stunned = nil

				-- 4d) R2-N2: INSCR_STAT_FIELDS omits internal inc_stat so addon compare header never exposes it
				p102_backing.inscriptions[3] = "ADDON:_VOID_PULSE_3"
				p102_backing.inscriptions_data["ADDON:_VOID_PULSE_3"] = { cooldown = 16, power = 60, inc_stat = 25 }
				local addon_cmp_obj = {
					name = "void pulse rune", type = "scroll", subtype = "rune", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "ADDON:_VOID_PULSE",
					inscription_data = { cooldown = 14, power = 80, inc_stat = 40 },
				}
				local addon_cmp_sum = MobileCompare.buildInscriptionCompareSummary(p102, addon_cmp_obj)
				assert(addon_cmp_sum and addon_cmp_sum:find("14", 1, true) and addon_cmp_sum:find("80", 1, true), loc .. " R2-N2 addon compare:\n" .. tostring(addon_cmp_sum))
				assert(not addon_cmp_sum:find("Stat ", 1, true) and not addon_cmp_sum:find("属性 ", 1, true), loc .. " R2-N2 addon compare must not expose inc_stat:\n" .. tostring(addon_cmp_sum))
				p102_backing.inscriptions[3] = nil
				p102_backing.inscriptions_data["ADDON:_VOID_PULSE_3"] = nil

				-- 5) Unknown / third-party addon inscription fallback: clean localized gameplay values ONLY,
				--    strictly excluding use_stat, use_stat_mod, use_any_stat, inc_stat, __id, what, custom keys.
				local addon_obj = {
					name = "void pulse rune", type = "scroll", subtype = "rune",
					inscription_kind = "utility", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "ADDON:_VOID_PULSE_3",
					inscription_data = {
						__id = 3, cooldown = 14, dur = 4, power = 80, range = 8,
						dam = 120, heal = 50, shield = 60,
						use_stat = "wil", use_stat_mod = 2, use_any_stat = 0.5, inc_stat = 99,
						what = { magical = true }, custom_secret = "internal_leak",
					},
					getName = function(self, opts) if not opts or not opts.no_add_name then return trap102() end return self.name end, getDesc = trap102,
				}
				-- use_any_stat=0.5 with max stat str=50 -> bonus = 50 * 0.5 * 2 = 50
				local addon_ts = MobileCompare.buildStaticInscriptionDetail(p102, addon_obj, false)
				local addon_drawn = assertCleanDetail(addon_ts, is_zh, loc .. "/addon_fallback")
				for _, leak in ipairs({ "Slot 3", "槽位 3", "custom_secret", "custom secret", "internal_leak", "magical" }) do
					assert(not addon_drawn:find(leak, 1, true), loc .. " addon leaked " .. leak .. ":\n" .. addon_drawn)
				end
				local want_addon = is_zh
					and { "冷却时间：14", "持续：4 回合", "效果：130", "施放距离：8", "伤害：170", "治疗：100", "护盾：110" }
					or  { "Cooldown: 14", "Duration: 4", "Power: 130", "Range: 8", "Damage: 170", "Heal: 100", "Shield: 110" }
				for _, frag in ipairs(want_addon) do
					assert(addon_drawn:find(frag, 1, true), loc .. " addon missing " .. frag .. ":\n" .. addon_drawn)
				end

				-- Addon with ONLY internal keys emits clean title/type line and zero leaks
				local addon_empty = {
					name = "mystery taint", type = "scroll", subtype = "taint", encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = "ADDON:_MYSTERY_2",
					inscription_data = { __id = 2, use_stat = "wil", use_stat_mod = 3, inc_stat = 12, what = { physical = true } },
				}
				local empty_drawn = assertCleanDetail(MobileCompare.buildStaticInscriptionDetail(p102, addon_empty, false), is_zh, loc .. "/addon_empty")
				assert(not empty_drawn:find("Slot 2", 1, true) and not empty_drawn:find("槽位 2", 1, true) and not empty_drawn:find("physical", 1, true), empty_drawn)
			end

			assert(shared_b102_data.inc_stat == nil, "Batch 102b: zero inscription_data mutation")
			assert(game.player.__inscription_data_fake == "original", "Batch 102b: sentinel untouched")
			assert(d102_calls == 0, "Batch 102b: ZERO dynamic callbacks / RNG (got " .. d102_calls .. ")")
			current_zh = false
			config.settings.locale = "en_US"
			_G.game = orig_game_102
			_G.rng = orig_rng_102
		end

		_G.rng = orig_rng
	end

	finish(0)
elseif arg[1] == "batch105b" then
	-- =========================================================================
	-- Batch 105b production-fidelity regression suite:
	-- Loads REAL engine/I18N.lua + REAL zh_hans.lua + REAL engine/utils.lua +
	-- REAL ActorInscriptions:getInscriptionData + REAL ActorTalents:getTalentRange/Radius +
	-- REAL talents.lua damDesc + REAL Combat.lua combatGetDamageIncrease +
	-- REAL data/talents/misc/inscriptions.lua (all 34 vanilla inscriptions with
	-- live t.info & t.short_info) + REAL MobileCompare + ShowStore + ShowEquipInven!
	-- =========================================================================
	package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
	table.insert(package.loaders, 2, function(name)
		if name:sub(1, 4) == "mod." then
			local rel = name:sub(5):gsub("%.", "/") .. ".lua"
			local f, err = loadfile("game/modules/tome/" .. rel)
			if f then return f end
			return "\n\tno file 'game/modules/tome/" .. rel .. "'"
		end
	end)

	-- Real PEG matcher supporting lpeg subset used by engine/utils.lua
	local pat_mt = {}
	local function mkpat(fn) return setmetatable({ _fn = fn }, pat_mt) end
	local function to_pat(x)
		if type(x) == "table" and getmetatable(x) == pat_mt then return x end
		if type(x) == "string" then
			local n = #x
			return mkpat(function(s, i) return s:sub(i, i + n - 1) == x and (i + n) or nil end)
		elseif type(x) == "number" then
			return mkpat(function(s, i)
				if x >= 0 then return (i + x - 1 <= #s) and (i + x) or nil
				else return (i + (-x) - 1 > #s) and i or nil end
			end)
		elseif type(x) == "table" then
			return mkpat(function() return nil end)
		end
		error("unsupported lpeg.P arg: " .. type(x))
	end
	function pat_mt.__add(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r = pa._fn(s, i, caps)
			if r then return r end
			for k = #caps, saved + 1, -1 do caps[k] = nil end
			return pb._fn(s, i, caps)
		end)
	end
	function pat_mt.__mul(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r1 = pa._fn(s, i, caps)
			if not r1 then for k = #caps, saved + 1, -1 do caps[k] = nil end return nil end
			local r2 = pb._fn(s, r1, caps)
			if not r2 then for k = #caps, saved + 1, -1 do caps[k] = nil end return nil end
			return r2
		end)
	end
	function pat_mt.__sub(a, b)
		local pa, pb = to_pat(a), to_pat(b)
		return mkpat(function(s, i, caps)
			if pb._fn(s, i, {}) then return nil end
			return pa._fn(s, i, caps)
		end)
	end
	function pat_mt.__pow(a, n)
		local pa = to_pat(a)
		return mkpat(function(s, i, caps)
			local count, pos = 0, i
			while true do
				local saved = #caps
				local nxt = pa._fn(s, pos, caps)
				if not nxt or nxt == pos then
					for k = #caps, saved + 1, -1 do caps[k] = nil end
					break
				end
				pos, count = nxt, count + 1
				if n < 0 and count >= -n then break end
			end
			if n >= 0 and count < n then return nil end
			return pos
		end)
	end
	function pat_mt.__div(a, repl)
		local pa = to_pat(a)
		return mkpat(function(s, i, caps)
			local saved = #caps
			local r = pa._fn(s, i, caps)
			if not r then return nil end
			for k = #caps, saved + 1, -1 do caps[k] = nil end
			local val = (type(repl) == "function") and repl(s:sub(i, r - 1)) or repl
			if caps._subst then caps[#caps + 1] = { _sub = true, s = i, e = r, v = val }
			else caps[#caps + 1] = val end
			return r
		end)
	end
	local real_lpeg = {
		P = to_pat,
		R = function(...)
			local ranges = { ... }
			return mkpat(function(s, i)
				if i > #s then return nil end
				local b = s:byte(i)
				for _, r in ipairs(ranges) do
					if b >= r:byte(1) and b <= r:byte(2) then return i + 1 end
				end
				return nil
			end)
		end,
		S = function(set)
			return mkpat(function(s, i)
				if i > #s then return nil end
				return set:find(s:sub(i, i), 1, true) and (i + 1) or nil
			end)
		end,
		C = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local saved = #caps
				local r = pp._fn(s, i, caps)
				if not r then for k = #caps, saved + 1, -1 do caps[k] = nil end return nil end
				table.insert(caps, saved + 1, s:sub(i, r - 1))
				return r
			end)
		end,
		Ct = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local inner = {}
				local r = pp._fn(s, i, inner)
				if not r then return nil end
				caps[#caps + 1] = inner
				return r
			end)
		end,
		Cs = function(p)
			local pp = to_pat(p)
			return mkpat(function(s, i, caps)
				local inner = { _subst = true }
				local r = pp._fn(s, i, inner)
				if not r then return nil end
				local out, pos = {}, i
				for k = 1, #inner do
					local e = inner[k]
					if type(e) == "table" and e._sub then
						if e.s > pos then out[#out + 1] = s:sub(pos, e.s - 1) end
						out[#out + 1] = tostring(e.v or "")
						pos = e.e
					end
				end
				if pos < r then out[#out + 1] = s:sub(pos, r - 1) end
				caps[#caps + 1] = table.concat(out)
				return r
			end)
		end,
		V = function() return mkpat(function() return nil end) end,
		match = function(p, s, init)
			local caps = {}
			local r = to_pat(p)._fn(s, init or 1, caps)
			if not r then return nil end
			if #caps == 0 then return r end
			return unpack(caps)
		end,
	}
	package.loaded["lpeg"] = real_lpeg
	_G.lpeg = real_lpeg

	local surf_mt = { __index = {} }
	local font_mt = { __index = {
		size = function(_, s) return #(tostring(s or "")) * 8, 16 end,
		getStyle = function() return "normal" end, setStyle = function() end,
		lineSkip = function() return 16 end,
	} }
	_G.core = {
		game = { stdout_write = function() end, getTime = function() return 0 end },
		fov = {},
		display = {
			newSurface = function() return setmetatable({}, surf_mt) end,
			newFont = function() return setmetatable({}, font_mt) end,
			loadImage = function() return nil end,
			breakTextAllCharacter = function() end,
			getBreakTextAllCharacter = function() return false end,
		},
	}
	_G.fs = {
		exists = function(p)
			local f = io.open(p, "r")
			if f then f:close(); return true end
			return false
		end,
		getRealPath = function(p) return p end,
		getPathSeparator = function() return "/" end,
		list = function() return {} end,
		open = function() return nil end,
	}
	_G.util = {}
	_G.rng = {}
	_G.config = { settings = { locale = "en_US", mobile_ui = true } }
	package.loaded["config"] = _G.config

	require "engine.utils"
	local I18N = require "engine.I18N"
	-- Load REAL zh_hans.lua locale (including real Heal/Weight/Instant collisions and all 34 inscriptions)
	util.loadfilemods = function(path, env)
		local f, err = loadfile(path)
		if not f then return nil, err end
		setfenv(f, env)
		return f
	end
	package.loaded["engine.FontPackage"] = { forceId = function() end }
	I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
	I18N:setLocale("zh_hans")
	assert(_t("Heal") == "自然治愈", "verify real zh_hans.lua Heal -> 自然治愈 collision is live!")
	assert(_t("Weight") == "权重", "verify real zh_hans.lua Weight -> 权重 collision is live!")
	assert(_t("Instant") == "瞬发技能", "verify real zh_hans.lua Instant -> 瞬发技能 collision is live!")
	I18N:setLocale("en_US")

	_G.util.isZhHans = function() return config.settings.locale == "zh_hans" end
	_G.util.isMobileUI = function() return true end

	-- Mirror C sdl_font_draw() (#...# greedy pair scanner)
	local function simulateSdlFontDraw(str)
		local drawn = {}
		local i, len = 1, #str
		while i <= len do
			local pos = str:find("#", i, true)
			if not pos then drawn[#drawn + 1] = str:sub(i); break end
			if pos > i then drawn[#drawn + 1] = str:sub(i, pos - 1) end
			local close = str:find("#", pos + 1, true)
			if not close then break end
			i = close + 1
		end
		return table.concat(drawn)
	end

	local function extractTStringText(ts)
		assert(type(ts) == "table" and ts.is_tstring == true, "expected real tstring")
		local parts = {}
		for idx = 1, #ts do
			local seg = ts[idx]
			if type(seg) == "string" then
				assert(not seg:find("#", 1, true), "stray '#' survived into toTString() text segment: " .. seg)
				parts[#parts + 1] = seg
			elseif seg == true then
				parts[#parts + 1] = "\n"
			end
		end
		return table.concat(parts)
	end

	local FORBIDDEN_COLOR_TOKENS = { "LAST", "GOLD", "GREY", "WHITE", "LIGHT_RED", "LIGHT_GREEN", "LIGHT_BLUE", "SLATE" }
	local function assertZeroHashAndColorLeak(ts, label)
		local parsed = extractTStringText(ts)
		local drawn = simulateSdlFontDraw(ts:toString())
		for _, tok in ipairs(FORBIDDEN_COLOR_TOKENS) do
			assert(not parsed:find(tok, 1, true), label .. " [toTString] leaked " .. tok .. " in:\n" .. parsed)
			assert(not drawn:find(tok, 1, true), label .. " [sdl_font_draw] leaked " .. tok .. " in:\n" .. drawn)
		end
		return drawn
	end

	-- Load REAL ActorInscriptions:getInscriptionData, REAL damDesc, REAL combatGetDamageIncrease
	package.loaded["engine.Chat"] = {}
	package.loaded["engine.ui.Dialog"] = { init = function() end }
	package.loaded["engine.ui.Button"] = { new = function(t) return t end }
	package.loaded["engine.ui.Inventory"] = { new = function(t) return t end }
	package.loaded["engine.ui.Separator"] = { new = function(t) return t end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return t end }
	package.loaded["engine.ui.TextzoneList"] = { new = function(t) return t end }
	package.loaded["engine.ui.EquipDoll"] = { new = function(t) return t end }
	package.loaded["engine.ui.Tab"] = { new = function(t) return t end }
	package.loaded["engine.ui.ListColumns"] = { new = function(t) return t end }
	package.loaded["engine.dialogs.GetQuantity"] = {}
	package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
	package.loaded["engine.Shader"] = { default = {} }
	package.loaded["engine.Entity"] = { new = function(t) return t or {} end }

	local ActorInscriptions = require "mod.class.interface.ActorInscriptions"
	local ActorTalents = require "engine.interface.ActorTalents"
	local MobileCompare = require "mod.class.uiset.MobileCompare"
	local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
	local ShowStore = require "mod.dialogs.ShowStore"

	local tf = assert(io.open("game/modules/tome/data/talents.lua", "r"))
	local tsrc = tf:read("*a"); tf:close()
	local dd_chunk = tsrc:sub(assert(tsrc:find("damDesc = function(self, type, dam)", 1, true)), assert(tsrc:find("Talents.is_a_type =", 1, true)) - 1)
	local cf = assert(io.open("game/modules/tome/class/interface/Combat.lua", "r"))
	local csrc = cf:read("*a"); cf:close()
	local cg_start = assert(csrc:find("function _M:combatGetDamageIncrease(type, straight)", 1, true))
	local cg_chunk = csrc:sub(cg_start, assert(csrc:find("\nend\n", cg_start, true)) + 3)

	local DamageTypeStub = {
		PHYSICAL = "PHYSICAL", FIRE = "FIRE", COLD = "COLD", LIGHTNING = "LIGHTNING",
		ACID = "ACID", NATURE = "NATURE", TEMPORAL = "TEMPORAL",
		get = function(_, k) return { type = k } end,
	}
	local prod_env = setmetatable({
		_M = {}, _G = _G, DamageType = DamageTypeStub,
		util = { bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end },
	}, { __index = _G })
	local real_damDesc, real_combatGetDamageIncrease = setfenv(assert(loadstring(dd_chunk .. "\n" .. cg_chunk .. "\nreturn damDesc, _M.combatGetDamageIncrease")), prod_env)()

	-- Load ALL 34 real inscriptions for a given locale (matching real ToME4 where newTalent translates t.name)
	local function loadRealInscriptionsForLocale(loc)
		config.settings.locale = loc
		I18N:setLocale(loc)
		local defs = {}
		local env = setmetatable({
			_t = _G._t,
			damDesc = real_damDesc,
			DamageType = DamageTypeStub,
			newTalent = function(t)
				t.id = "T_" .. t.short_name
				t.name = _t(t.name, "talent name")
				defs[t.id] = t
			end,
		}, { __index = _G })
		setfenv(assert(loadfile("game/modules/tome/data/talents/misc/inscriptions.lua")), env)()
		return defs
	end

	local function makeRealActor(talents_def, is_zh)
		local stats_vals = { str = 20, dex = 20, con = 20, mag = 30, wil = 10, cun = 25 }
		local stats_def = {
			str = { name = is_zh and "力量" or "Strength" },
			dex = { name = is_zh and "敏捷" or "Dexterity" },
			con = { name = is_zh and "体质" or "Constitution" },
			mag = { name = is_zh and "魔法" or "Magic" },
			wil = { name = is_zh and "意志" or "Willpower" },
			cun = { name = is_zh and "灵巧" or "Cunning" },
		}
		local a = {
			name = "Hero",
			INVEN_INVEN = 1,
			life = 80, max_life = 100, mana_regen = 2, sight = 10,
			inscriptions_stat_multiplier = 0, shield_factor = 0, shield_dur = 0,
			stats_def = stats_def,
			talents_def = talents_def,
			max_inscriptions = 3,
			inscriptions = {
				[1] = "INFUSION:_REGENERATION_1",
				[2] = "INFUSION:_WILD_2",
				[3] = "RUNE:_SHIELDING_3",
			},
			inscriptions_data = {
				["INFUSION:_REGENERATION_1"] = { cooldown = 16, heal = 100, dur = 5 },
				["INFUSION:_WILD_2"] = { cooldown = 14, power = 16, dur = 3, what = { physical = true } },
				["RUNE:_SHIELDING_3"] = { cooldown = 15, power = 140, dur = 5 },
			},
			getStat = function(_, st) return stats_vals[st] or 10 end,
			getStr = function() return stats_vals.str end,
			getDex = function() return stats_vals.dex end,
			getCon = function() return stats_vals.con end,
			getMag = function() return stats_vals.mag end,
			getWil = function() return stats_vals.wil end,
			getCun = function() return stats_vals.cun end,
			attr = function(self, k) return self[k] end,
			combatMindpower = function() return 20 end,
			combatGetDamageIncrease = real_combatGetDamageIncrease,
			getShieldAmount = function(self, v) return v * (1 + (self.shield_factor or 0) / 100) end,
			getShieldDuration = function(self, v) return v + (self.shield_dur or 0) end,
			rescaleCombatStats = function(_, power)
				local p = math.max(0, power)
				local tier = math.floor((math.sqrt(1 + p * 0.4) - 1) / 2)
				return math.floor(20 * tier + (p - 10 * tier * (tier + 1)) / (tier + 1))
			end,
			getInscriptionData = ActorInscriptions.getInscriptionData,
			getTalentFromId = function(self, id) return self.talents_def[id] end,
			getTalentRange = ActorTalents.getTalentRange,
			getTalentRadius = ActorTalents.getTalentRadius,
			getTalentCooldown = function(self, t, base)
				if not t or not t.cooldown then return nil end
				if type(t.cooldown) == "function" then return t.cooldown(self, t) end
				return t.cooldown
			end,
			getTalentSpeed = function() return 1.0 end,
		}
		return a
	end

	local function makeDescZone()
		local z = {}
		function z:erase() self.switched = nil end
		function z:switchItem(_, desc, force) assert(force == true); self.switched = desc end
		return z
	end

	local full_data = {
		cooldown = 13, cd = 13, heal = 60, shield = 40, power = 70, die_at = 200,
		effects = 2, speed = 500, range = 10, mana = 200, dur = 5, turns = 4,
		reduce = 2, heal_factor = 40, resist = 20, move = 40, blocks = 3,
		threshold = 60, reduction = 0.25, inheritance = 1.0, esp = "humanoid",
		use_stat = "wil", use_stat_mod = 3.4,
		what = { magical = true },
		wards = { COLD = 3, PHYSICAL = 2 },
	}
	-- Note: wil=10 * 3.4 = +34 -> Regen heal = 60 + 34 = 94!

	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		local is_zh = (loc == "zh_hans")
		local tdefs = loadRealInscriptionsForLocale(loc)
		local actor = makeRealActor(tdefs, is_zh)
		_G.game = { player = actor }

		local bag_dlg = setmetatable({
			is_mobile = true, mobile_compare = true,
			equip_actor = actor, inven_actor = actor,
			c_desc = makeDescZone(),
		}, { __index = ShowEquipInven })
		local store_dlg = setmetatable({
			is_mobile = true, actor_actor = actor,
			selected_side = "store",
			_getMobileItemPrice = function() return 30 end,
			c_desc = makeDescZone(),
		}, { __index = ShowStore })

		-- 1) Regeneration Infusion: list row, compare header, Store & Inventory detail panes
		local regen_scroll = {
			name = is_zh and "回复纹身" or "regeneration infusion",
			type = "scroll", subtype = "infusion", encumber = 0.1,
			power_source = { nature = true },
			isIdentified = function() return true end,
			inscription_talent = "INFUSION:_REGENERATION",
			inscription_data = { cooldown = 13, dur = 5, heal = 60, use_stat = "wil", use_stat_mod = 3.4 },
			forAllStack = function(self, f) f(self) end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			getName = function(self) return self.name end,
		}

		-- 1a) List row via authentic vanilla t.short_info (no 5-turn duration suffix)
		local regen_short = MobileCompare.buildInscriptionShortInfo(actor, regen_scroll)
		assert(regen_short == (is_zh and "治疗 94; 冷却 13" or "heal 94; 13 cd"),
			loc .. " regen vanilla short_info: " .. tostring(regen_short))
		assert(not regen_short:find("/5回", 1, true) and not regen_short:find("/5t", 1, true),
			loc .. " regen short_info must NOT contain /5回 or /5t: " .. regen_short)
		assert(actor.__inscription_data_fake == nil, loc .. " __inscription_data_fake cleaned up after short_info")

		-- 1b) Static fallback for Regeneration Infusion (actor without getTalentFromId) also omits 5-turn suffix
		local min_actor = { getStat = function(_, s) return s == "wil" and 10 or 10 end }
		local regen_static_short = MobileCompare.buildInscriptionShortInfo(min_actor, regen_scroll)
		assert(regen_static_short == (is_zh and "回复 94; 冷却 13" or "heal 94; 13 cd"),
			loc .. " regen static fallback short_info: " .. tostring(regen_static_short))
		assert(not regen_static_short:find("/5回", 1, true) and not regen_static_short:find("/5t", 1, true))

		-- 1c) Compare header: Regeneration uses localized regen heal label (never Nature Heal talent name) and omits unrelated slots
		local regen_cmp = MobileCompare.buildInscriptionCompareSummary(actor, regen_scroll)
		assert(regen_cmp ~= nil, loc .. " regen compare summary")
		if is_zh then
			assert(regen_cmp:find("对比 [1] 纹身：回复：", 1, true), "zh regen cmp prefix: " .. regen_cmp)
			assert(regen_cmp:find("回复 94(#LIGHT_RED#-6#LAST#)", 1, true), "zh regen cmp 回复: " .. regen_cmp)
			assert(regen_cmp:find("冷却 13(#LIGHT_GREEN#-3#LAST#)", 1, true), "zh regen cmp 冷却: " .. regen_cmp)
			assert(not regen_cmp:find("自然治愈", 1, true), "zh regen cmp MUST NEVER say 自然治愈: " .. regen_cmp)
			assert(not regen_cmp:find("其他槽位", 1, true) and not regen_cmp:find("狂暴", 1, true) and not regen_cmp:find("护盾", 1, true),
				"zh regen cmp must NOT dump unrelated slots: " .. regen_cmp)
			assert(not regen_cmp:find("持续 5", 1, true), "zh regen cmp omits unchanged fixed 5t dur: " .. regen_cmp)
		else
			assert(regen_cmp:find("Compare Inscription [1] Infusion: Regeneration:", 1, true), "en regen cmp: " .. regen_cmp)
			assert(regen_cmp:find("Heal 94(#LIGHT_RED#-6#LAST#)", 1, true), "en regen cmp heal: " .. regen_cmp)
			assert(regen_cmp:find("CD 13(#LIGHT_GREEN#-3#LAST#)", 1, true), "en regen cmp cd: " .. regen_cmp)
			assert(not regen_cmp:find("Other slots", 1, true) and not regen_cmp:find("Wild", 1, true) and not regen_cmp:find("Shielding", 1, true),
				"en regen cmp must NOT dump unrelated slots: " .. regen_cmp)
		end

		-- Healing Infusion compare header keeps localized heal label (never Nature Heal talent name)
		actor.inscriptions[3] = "INFUSION:_HEALING_3"
		actor.inscriptions_data["INFUSION:_HEALING_3"] = { cooldown = 12, heal = 80 }
		local heal_cmp_scroll = {
			name = "healing infusion", isIdentified = function() return true end,
			inscription_talent = "INFUSION:_HEALING", inscription_data = { cooldown = 10, heal = 110 },
		}
		local heal_cmp = MobileCompare.buildInscriptionCompareSummary(actor, heal_cmp_scroll)
		if is_zh then
			assert(heal_cmp:find("治疗 110(#LIGHT_GREEN#+30#LAST#)", 1, true) and not heal_cmp:find("自然治愈", 1, true),
				"zh healing cmp must say 治疗, NEVER 自然治愈: " .. tostring(heal_cmp))
		end
		actor.inscriptions[3] = "RUNE:_SHIELDING_3"
		actor.inscriptions_data["INFUSION:_HEALING_3"] = nil

		-- Non-matching scroll (Blink Rune) has nil compare summary (zero unrelated engraved slot dump)
		local blink_scroll = {
			name = "blink rune", type = "scroll", subtype = "rune", encumber = 0.1,
			power_source = { arcane = true },
			isIdentified = function() return true end,
			inscription_talent = "RUNE:_BLINK",
			inscription_data = { cooldown = 12, range = 6, power = 15, dur = 3, use_stat = "wil", use_stat_mod = 0.2 },
		}
		assert(MobileCompare.buildInscriptionCompareSummary(actor, blink_scroll) == nil,
			loc .. " non-matching inscription must return nil compare summary")

		-- 1d) Store & Inventory detail panes for Regeneration Infusion
		for _, pair in ipairs({
			{ name = "ShowStore", run = function() store_dlg:updateMobileDetail({ object = regen_scroll }); return store_dlg.c_desc.switched end },
			{ name = "ShowEquipInven", run = function() bag_dlg:updateMobileDetail({ object = regen_scroll, inven = nil }); return bag_dlg.c_desc.switched end },
		}) do
			local ts = pair.run()
			local drawn = assertZeroHashAndColorLeak(ts, loc .. "/" .. pair.name .. "/regen")
			assert(not drawn:find("铭文 / ", 1, true) and not drawn:find("Inscription / ", 1, true)
				and not drawn:find("(重量:", 1, true) and not drawn:find("(Weight:", 1, true),
				loc .. "/" .. pair.name .. " must NOT show Line 3 type+weight:\n" .. drawn)
			assert(not drawn:find("1 回合", 1, true) and not drawn:find("1 turn", 1, true)
				and not drawn:find("· 冷却", 1, true) and not drawn:find("· Cooldown", 1, true)
				and not drawn:find("距离：自身", 1, true) and not drawn:find("Range: self", 1, true)
				and not drawn:find("其他槽位", 1, true) and not drawn:find("Other slots", 1, true)
				and not drawn:find("自然治愈", 1, true),
				loc .. "/" .. pair.name .. " leaked forbidden metadata:\n" .. drawn)
			if is_zh then
				assert(drawn:find("纹身：回复", 1, true), pair.name .. " zh title:\n" .. drawn)
				assert(drawn:find("注入了自然力量。", 1, true), pair.name .. " zh power source:\n" .. drawn)
				assert(drawn:find("冷却时间：13", 1, true), pair.name .. " zh cooldown:\n" .. drawn)
				assert(drawn:find("激活纹身治疗你自己 94 生命值，持续 5 回合。", 1, true), pair.name .. " zh vanilla t.info:\n" .. drawn)
				assert(drawn:find("效果随你的意志属性提升。", 1, true), pair.name .. " zh vanilla stat scaling:\n" .. drawn)
				assert(not drawn:find("使用时间：", 1, true) and not drawn:find("施放距离：", 1, true), pair.name .. " zh regen omits speed/range:\n" .. drawn)
			else
				assert(drawn:find("Infusion: Regeneration", 1, true), pair.name .. " en title:\n" .. drawn)
				assert(drawn:find("Infused by nature.", 1, true), pair.name .. " en power source:\n" .. drawn)
				assert(drawn:find("Cooldown: 13", 1, true), pair.name .. " en cooldown:\n" .. drawn)
				assert(drawn:find("Activate the infusion to heal yourself for 94 life over 5 turns.", 1, true), pair.name .. " en vanilla t.info:\n" .. drawn)
				assert(drawn:find("Its effects scale with your Willpower stat.", 1, true), pair.name .. " en vanilla stat scaling:\n" .. drawn)
				assert(not drawn:find("Use Speed:", 1, true) and not drawn:find("Range:", 1, true), pair.name .. " en regen omits speed/range:\n" .. drawn)
			end
		end

		-- 2) Instant inscription (Movement & Wild): shows Instant use speed and omits self-only range
		local mov_scroll = {
			name = "movement infusion", type = "scroll", subtype = "infusion", encumber = 0.1,
			power_source = { nature = true },
			isIdentified = function() return true end,
			inscription_talent = "INFUSION:_MOVEMENT",
			inscription_data = { cooldown = 12, speed = 500, use_stat = "wil", use_stat_mod = 2 },
		}
		local mov_drawn = assertZeroHashAndColorLeak(MobileCompare.buildStaticInscriptionDetail(actor, mov_scroll, true), loc .. "/movement")
		assert(mov_drawn:find(is_zh and "使用时间：瞬发" or "Use Speed: Instant", 1, true), loc .. " movement instant:\n" .. mov_drawn)
		assert(mov_drawn:find(is_zh and "冷却时间：12" or "Cooldown: 12", 1, true), loc .. " movement cd:\n" .. mov_drawn)
		assert(not mov_drawn:find(is_zh and "施放距离：" or "Range:", 1, true) and not mov_drawn:find("距离：自身", 1, true),
			loc .. " movement omits range:\n" .. mov_drawn)
		assert(mov_drawn:find(is_zh and "提升移动速度 520%" or "increase movement speed by 520%", 1, true),
			loc .. " movement vanilla t.info:\n" .. mov_drawn)

		-- 3) Ranged & Radius inscriptions: Blink (range), Heat Beam (instant + range), Biting Gale (instant + radius)
		local blink_drawn = assertZeroHashAndColorLeak(MobileCompare.buildStaticInscriptionDetail(actor, blink_scroll, true), loc .. "/blink")
		assert(blink_drawn:find(is_zh and "施放距离：8" or "Range: 8", 1, true), loc .. " blink range:\n" .. blink_drawn)
		assert(blink_drawn:find(is_zh and "冷却时间：12" or "Cooldown: 12", 1, true), loc .. " blink cd:\n" .. blink_drawn)
		assert(not blink_drawn:find(is_zh and "使用时间：" or "Use Speed:", 1, true), loc .. " blink non-instant:\n" .. blink_drawn)
		assert(blink_drawn:find(is_zh and "传送到视野内 8 格内的指定位置" or "teleport up to 8 spaces within line of sight", 1, true),
			loc .. " blink vanilla t.info:\n" .. blink_drawn)

		local heat_scroll = {
			name = "heat beam rune", type = "scroll", subtype = "rune", encumber = 0.1,
			isIdentified = function() return true end,
			inscription_talent = "RUNE:_HEAT_BEAM",
			inscription_data = { cooldown = 14, range = 9, power = 80 },
		}
		local heat_drawn = assertZeroHashAndColorLeak(MobileCompare.buildStaticInscriptionDetail(actor, heat_scroll, true), loc .. "/heat_beam")
		assert(heat_drawn:find(is_zh and "使用时间：瞬发" or "Use Speed: Instant", 1, true), loc .. " heat instant:\n" .. heat_drawn)
		assert(heat_drawn:find(is_zh and "施放距离：9" or "Range: 9", 1, true), loc .. " heat range:\n" .. heat_drawn)
		assert(heat_drawn:find(is_zh and "冷却时间：14" or "Cooldown: 14", 1, true), loc .. " heat cd:\n" .. heat_drawn)

		local gale_scroll = {
			name = "biting gale rune", type = "scroll", subtype = "rune", encumber = 0.1,
			isIdentified = function() return true end,
			inscription_talent = "RUNE:_BITING_GALE",
			inscription_data = { cooldown = 15, power = 90, dur = 4 },
		}
		local gale_drawn = assertZeroHashAndColorLeak(MobileCompare.buildStaticInscriptionDetail(actor, gale_scroll, true), loc .. "/biting_gale")
		assert(gale_drawn:find(is_zh and "使用时间：瞬发" or "Use Speed: Instant", 1, true), loc .. " gale instant:\n" .. gale_drawn)
		assert(gale_drawn:find(is_zh and "作用半径：6" or "Radius: 6", 1, true), loc .. " gale radius:\n" .. gale_drawn)
		assert(gale_drawn:find(is_zh and "冷却时间：15" or "Cooldown: 15", 1, true), loc .. " gale cd:\n" .. gale_drawn)
		assert(not gale_drawn:find("距离：自身", 1, true) and not gale_drawn:find("Range:", 1, true), loc .. " gale omits Range: self:\n" .. gale_drawn)

		-- 4) ALL 34 real vanilla inscriptions: authentic vanilla t.info, zero stray '#', zero internal field leaks!
		local cnt34 = 0
		for _, talent in pairs(tdefs) do
			local base_key = talent.short_name:match("^(.+)_1$")
			if base_key then
				cnt34 = cnt34 + 1
				local obj = {
					name = talent.name, type = "scroll",
					subtype = base_key:find("^INFUSION:") and "infusion" or (base_key:find("^TAINT:") and "taint" or "rune"),
					encumber = 0.1,
					isIdentified = function() return true end,
					inscription_talent = base_key,
					inscription_data = full_data,
				}
				local short_s = MobileCompare.buildInscriptionShortInfo(actor, obj)
				assert(type(short_s) == "string" and short_s ~= "" and not short_s:find("#", 1, true),
					loc .. "/" .. base_key .. " short_info invalid: " .. tostring(short_s))
				local ts = MobileCompare.buildStaticInscriptionDetail(actor, obj, true)
				local drawn = assertZeroHashAndColorLeak(ts, loc .. "/all34/" .. base_key)
				for _, bad in ipairs({ "inc_stat", "use_stat", "inscription_kind", "属性加成", "基础：", "字段：", "铭文 / ", "Inscription / ", "距离：自身", "Range: self", "其他槽位", "Other slots:", "已铭刻：", "Engraved:", "自然治愈", "瞬发技能" }) do
					assert(not drawn:find(bad, 1, true), ("%s/%s leaked %q in:\n%s"):format(loc, base_key, bad, drawn))
				end
				assert(actor.__inscription_data_fake == nil, loc .. "/" .. base_key .. " left __inscription_data_fake dirty!")
			end
		end
		assert(cnt34 == 34, loc .. " expected 34 vanilla inscriptions, got " .. cnt34)

		-- 5) Exception inside t.info and t.short_info ALWAYS restores actor.__inscription_data_fake!
		local SENTINEL = { sentinel = "prior" }
		actor.__inscription_data_fake = SENTINEL
		local orig_t = tdefs["T_INFUSION:_REGENERATION_1"]
		local boom_t = {}
		for k, v in pairs(orig_t) do boom_t[k] = v end
		boom_t.info = function() error("boom in info!") end
		boom_t.short_info = function() error("boom in short_info!") end
		tdefs["T_INFUSION:_REGENERATION_1"] = boom_t

		local fb_short = MobileCompare.buildInscriptionShortInfo(actor, regen_scroll)
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " throwing short_info MUST restore sentinel!")
		assert(fb_short == (is_zh and "回复 94; 冷却 13" or "heal 94; 13 cd"), loc .. " throwing short_info fallback: " .. tostring(fb_short))

		local fb_ts = MobileCompare.buildStaticInscriptionDetail(actor, regen_scroll, true)
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " throwing info MUST restore sentinel!")
		local fb_drawn = assertZeroHashAndColorLeak(fb_ts, loc .. "/throwing_info_fallback")
		assert(fb_drawn:find(is_zh and "冷却时间：13" or "Cooldown: 13", 1, true) and fb_drawn:find("94", 1, true),
			loc .. " throwing info falls back cleanly:\n" .. fb_drawn)

		tdefs["T_INFUSION:_REGENERATION_1"] = orig_t
		-- Normal call also preserves prior non-nil SENTINEL!
		local ok_short = MobileCompare.buildInscriptionShortInfo(actor, regen_scroll)
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " normal short_info MUST restore prior sentinel!")
		assert(ok_short == (is_zh and "治疗 94; 冷却 13" or "heal 94; 13 cd"))
		MobileCompare.buildStaticInscriptionDetail(actor, regen_scroll, true)
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " normal info MUST restore prior sentinel!")

		-- Reflection Shield with cooldown=15 and cd=nil (real RUNE_REFLECT artifact!) falls back gracefully
		local refl_art = {
			name = "reflection shield rune", type = "scroll", subtype = "rune", encumber = 0.1,
			isIdentified = function() return true end,
			inscription_talent = "RUNE:_REFLECTION_SHIELD",
			inscription_data = { cooldown = 15, dur = 5, power = 100, use_stat = "mag", use_stat_mod = 5 },
		}
		local refl_short = MobileCompare.buildInscriptionShortInfo(actor, refl_art)
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " Reflection Shield short_info error restores sentinel!")
		assert(type(refl_short) == "string" and refl_short:find("250", 1, true) and refl_short:find("15", 1, true),
			loc .. " Reflection Shield fallback short_info: " .. tostring(refl_short))

		-- 6) Unidentified inscription scroll NEVER calls t.info, t.short_info, or o:getDesc(),
		--    NEVER touches actor.__inscription_data_fake, and leaks ZERO hidden stats!
		local unid_trap_calls = 0
		local orig_regen = tdefs["T_INFUSION:_REGENERATION_1"]
		tdefs["T_INFUSION:_REGENERATION_1"] = {
			short_name = orig_regen.short_name, name = orig_regen.name,
			info = function() unid_trap_calls = unid_trap_calls + 1; error("TRAP: unid info") end,
			short_info = function() unid_trap_calls = unid_trap_calls + 1; error("TRAP: unid short_info") end,
		}
		local unid_scroll = {
			name = "SECRET REGEN", type = "scroll", subtype = "infusion", encumber = 0.1,
			isIdentified = function() return false end,
			getUnidentifiedName = function() return "glowing infusion" end,
			inscription_talent = "INFUSION:_REGENERATION",
			inscription_data = { cooldown = 7, dur = 5, heal = 999 },
			getDesc = function() unid_trap_calls = unid_trap_calls + 1; error("TRAP: unid getDesc") end,
			getName = function() unid_trap_calls = unid_trap_calls + 1; error("TRAP: unid getName") end,
		}
		assert(MobileCompare.buildInscriptionShortInfo(actor, unid_scroll) == nil)
		assert(MobileCompare.buildInscriptionCompareSummary(actor, unid_scroll) == nil)
		assert(MobileCompare.buildStaticInscriptionDetail(actor, unid_scroll, true) == nil)
		store_dlg:updateMobileDetail({ object = unid_scroll })
		local unid_store_drawn = assertZeroHashAndColorLeak(store_dlg.c_desc.switched, loc .. "/unid_store")
		bag_dlg:updateMobileDetail({ object = unid_scroll, inven = nil })
		local unid_bag_drawn = assertZeroHashAndColorLeak(bag_dlg.c_desc.switched, loc .. "/unid_bag")
		for _, txt in ipairs({ unid_store_drawn, unid_bag_drawn }) do
			assert(txt:find("glowing infusion", 1, true), loc .. " unid name:\n" .. txt)
			assert(not txt:find("SECRET", 1, true) and not txt:find("999", 1, true), loc .. " unid leaked:\n" .. txt)
		end
		assert(unid_trap_calls == 0, loc .. " unidentified must trigger 0 callbacks (got " .. unid_trap_calls .. ")")
		assert(actor.__inscription_data_fake == SENTINEL, loc .. " unidentified preserved sentinel")
		tdefs["T_INFUSION:_REGENERATION_1"] = orig_regen
		actor.__inscription_data_fake = nil
	end

	finish(0)
end

io.write("Batch 95 mobile information parity passed\n")
