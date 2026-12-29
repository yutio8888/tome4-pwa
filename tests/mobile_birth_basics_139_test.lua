-- Use the shared headless display, real UI classes and the production input path.
local reset, resize = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end

-- The fixture has no game map, save system, talent registry or tile renderer.
package.loaded["engine.Map"] = {zdepth=4, tiles={no_moddable_tiles=true}}
engine.Map = package.loaded["engine.Map"]
package.loaded["engine.Tiles"] = {}
for _, name in ipairs{"engine.NameGenerator", "engine.NameGenerator2", "engine.Savefile", "engine.Module",
	"engine.CharacterVaultSave", "mod.class.Object", "mod.dialogs.OptionTree", "engine.Shader"} do
	package.loaded[name] = {}
end
_G.__uids = {}
require "engine.Entity"
table.serialize = function() return "" end
require("engine.Birther").birth_descriptor_def.subclass = {}
local Birther = require "mod.dialogs.Birther"
local Touch = require "engine.TouchManager"
package.loaded["engine.Tiles"].new = function() return {} end
package.loaded["mod.class.Object"].loadList = function() return {} end
Birther.setTile = function() end
local function options(names)
	local list = {}
	for i, name in ipairs(names) do
		local item = {name=name, display_name=name, desc=name.." description"}
		list[i], list[name] = item, item
	end
	return list
end
local now = 1000
local function tap(d, w, y, drag, blank)
	local u = assert(d.ui_by_ui[w])
	local x = u.x + (blank and w.w + 2 or math.floor(w.w/2))
	y = u.y + math.floor(y or w.h/2)
	local hit = d:findTouchTarget(x,y).widget
	if blank then assert(not hit) else assert(hit == w) end
	assert(d.mouse:getZone("dialog_body").touch_resolver)
	x, y = x + d.display_x, y + d.display_y
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	if drag then
		y = y + drag
		Touch:onTouchMotion(d.mouse, 1, x, y, 0, drag, 1, 1, now + 30)
	end
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 60)
	now = now + 500
end

local function check(d, dd, id)
	local item = dd.c_list.list[dd.c_list.sel]
	assert(item.id == id and d.c_desc.cur_item == item, id)
	assert(d.c_desc.list == d.c_desc.items[item].list)
end

local function layout(d)
	for _,b in ipairs{d.c_cancel,d.c_tut,d.b_next} do
		local u = d.ui_by_ui[b]
		assert(b.w >= util.dp(88) and (b.rw > b.iw or #b.text > 50), b.text)
		assert(u.x >= d.ix and u.y >= d.iy and u.x+b.w <= d.ix+d.iw and u.y+b.h <= d.iy+d.ih)
		for _,v in ipairs(d.uis) do
			if v.ui ~= b and not v.hidden and not v.ui.hide then
				assert(u.x+b.w <= v.x or v.x+v.ui.w <= u.x or u.y+b.h <= v.y or v.y+v.ui.h <= u.y, b.text)
			end
		end
		for _,x in ipairs{u.x+1,u.x+b.w-1} do
			for _,y in ipairs{u.y+1,u.y+b.h-1} do
				assert(d:findTouchTarget(x,y).widget == b)
			end
		end
	end
end

local function tutorial(d, defs, selected, answer, conflict)
	local originalExists = fs.exists
	local checks, created, deleted = 0, false, false
	-- Keep the real atEnd path, replacing the actor and all persistence with memory-only doubles.
	local save = package.loaded["engine.Savefile"]
	local generator = package.loaded["engine.NameGenerator"]
	local oldSave, oldGenerator = save.new, generator.new
	save.new = function(name)
		assert(name=="Test_Hero")
		return {delete=function() deleted=true end, close=function() end}
	end
	game.setPlayerName = function(self, name)
		assert(name=="Test Hero")
		self.save_name = "Test_Hero"
	end
	game.state = {birth={always_learn_birth_talents=true}}
	d.actor.getParticlesList = function() return {} end
	d.actor.defineDisplayCallback = function() end
	d.actor.removeAllMOs = function() end
	d.apply = function(self) self.actor.descriptor = self.descriptors_by_type end
	d.applyCosmeticActor = function() end
	d.at_end = function(loaded) assert(not loaded and not created) created=true end
	fs.exists = function(path)
		assert(path=="/save/Test_Hero/game.teag", path)
		checks = checks+1
		return answer ~= "free"
	end
	generator.new = function()
		return {generate=function() return "Test Hero" end}
	end
	defs.race["Tutorial Human"] = {}
	defs.subrace["Tutorial Basic"] = {}
	defs.class["Tutorial Adventurer"] = {}
	defs.subclass["Tutorial Adventurer"] = conflict and {copy={forbid_arcane=true}, talents_types={spell=true}} or {}
	d.actor.getTalentTypeFrom = function() return {is_spell=true} end
	d.order = {"world","difficulty","permadeath","sex","race","subrace","class","subclass"}
	if selected then
		defs.subrace.Cornac, defs.subclass.Berserker = {}, {}
		d:setDescriptor("race","Human")
		d:setDescriptor("subrace","Cornac")
		d:setDescriptor("class","Warrior")
		d:setDescriptor("subclass","Berserker")
	end
	d.c_male.checked, d.c_female.checked = true, false
	d:setDescriptor("sex","Male")
	local name = selected and (conflict and "Test Hero" or "Original") or ""
	d.c_name:setText(name)
	d.c_name.cursor = selected and 3 or 1
	local cosmetics = {hairs={name="Original hair"}}
	d.selected_cosmetic_options = cosmetics
	local before = table.clone(d.descriptors_by_type, false)
	local shrink = selected and not conflict and (answer=="No" or answer=="EXIT")
	if shrink then
		assert(before.world=="Arena" and game.w==1280 and game.h==720)
		d:setFocus(d.c_campaign)
		check(d,d.c_campaign,before.world)
	end
	assert(d._can_play == selected)
	tap(d,d.c_tut)
	local picker = game.dialogs[#game.dialogs]
	assert(picker.title=="Tutorials")
	picker:toScreen(picker.display_x,picker.display_y,1)
	tap(picker,picker.uis[1].ui)
	assert(not game:hasDialog(picker))
	local function respond(title, label)
		local popup = game.dialogs[#game.dialogs]
		assert(popup.title==title and popup:getFocus().text=="No")
		popup:toScreen(popup.display_x,popup.display_y,1)
		if label=="EXIT" then popup.key:triggerVirtual("EXIT")
		else
			for _,u in ipairs(popup.uis) do
				if u.ui.text==label then tap(popup,u.ui) break end
			end
		end
		assert(not game:hasDialog(popup))
	end
	if conflict then
		assert(checks==0)
		respond("Antimagic Magic combo",answer=="Yes" and "Yes I'm sure" or answer)
	end
	local reachedSave = not conflict or answer=="Yes"
	if reachedSave and answer~="free" then
		assert(not created and not deleted)
		if shrink then
			local popup = game.dialogs[#game.dialogs]
			assert(popup.title=="Overwrite character?" and d.descriptors_by_type.difficulty=="Tutorial")
			resize(960,540)
			d:reclampToSafeArea()
			popup:reclampToSafeArea()
		end
		respond("Overwrite character?",answer)
	end
	fs.exists = originalExists
	save.new, generator.new = oldSave, oldGenerator
	assert(checks==(reachedSave and 1 or 0))
	if answer=="Yes" or answer=="free" then
		assert(created and deleted and not game:hasDialog(d))
		local result = d.actor.descriptor
		assert(result.world=="Maj'Eyal" and result.difficulty=="Tutorial" and result.permadeath=="Adventure")
		assert(result.sex=="Female" and result.subrace=="Tutorial Basic" and result.subclass=="Tutorial Adventurer")
		return
	end
	assert(not created and not deleted)
	assert(game:hasDialog(d) and d._can_play==selected)
	for _,key in ipairs(d.order) do assert(d.descriptors_by_type[key]==before[key], key) end
	assert(d.c_name.text==name and d.c_name.cursor==(selected and 3 or 1))
	assert(d.selected_cosmetic_options==cosmetics)
	assert(d.descriptors[2]==defs.world[before.world] and d.descriptors[3]==defs.difficulty[before.difficulty])
	assert(d.c_campaign.c_list.list[d.c_campaign.c_list.sel].id==before.world)
	assert(d.c_difficulty.c_list.list[d.c_difficulty.c_list.sel].id==before.difficulty)
	assert(d.c_permadeath.c_list.list[d.c_permadeath.c_list.sel].id==before.permadeath)
	if shrink then
		check(d,d.c_campaign,before.world)
		resize(1280,720)
		d:reclampToSafeArea()
	end
	d:setMobileTab(3)
	assert(not d.c_desc.cur_item:find("Tutorial",1,true) and d.c_ok.hide==(not selected))
	d:setMobileTab(1)
	assert(d.c_male.checked and not d.c_female.checked)
end

local translate, safeArea = _t, core.display.getSafeArea
local function run(w,h,scale,mobile,locale,font,remember)
	reset(w,h,scale,mobile,locale,font)
	_G.__module_extra_info = {}
	core.display.getSafeArea = safeArea
	_t = function(text,...)
		if locale == "zh_hans" then
			if text == "Cancel" then return "\229\143\150\230\182\136" end
			if text == "Tutorial" then return string.rep("\230\149\153\231\168\139", w == 800 and 12 or 1) end
		elseif w == 960 and text == "Tutorial" then
			return string.rep("Long tutorial ", 5)
		end
		return translate(text,...)
	end
	if w == 1714 then
		config.settings.screen_zoom = 1.4
		core.display.getSafeArea = function() return 87,91,1571,620,87,91,56,60,87,0,1627,771 end
		assert(util.getHudSafeArea().w == 1619)
	end
	game.player_name = "player"
	_G.profile = {mod={allow_build={campaign_arena=true}}}
	config.settings.tome = {default_birth=remember and {permadeath="Roguelike"}}
	local defs = {sex=options{"Female","Male"}, subclass={}}
	defs.race, defs.subrace = options{"Human"}, {}
	defs.class = options{"Warrior"}
	Birther.birth_descriptor_def = defs
	profile.isDonator = function() return w ~= 800 end
	local function noop() end
	-- Evaluate the real defaults, descriptions and locks without loading other data packs.
	local env = setmetatable({
		Birther=Birther,
		load=noop, setAuto=noop, setStepNames=noop, resolvers={equip=noop,generic=noop},
		ActorTalents={T_HUNTED_PLAYER=1},
		newBirthDescriptor=function(row)
			local list = defs[row.type] or {}
			defs[row.type] = list
			row.display_name = row.display_name or row.name
			list[#list+1], list[row.name] = row, row
		end,
	}, {__index=_G})
	local function loadRules()
		defs.world, defs.difficulty, defs.permadeath, defs.base = nil, nil, nil, nil
		for _, file in ipairs{"descriptors", "worlds"} do
			setfenv(assert(loadfile("game/modules/tome/data/birth/"..file..".lua")), env)()
		end
	end
	loadRules()
	for i=4,24 do env.newBirthDescriptor{type="world", name="World"..i, desc="Campaign "..i} end
	local function create()
		return Birther.new(nil, {cloneFull=function() return {} end}, {"world","difficulty","permadeath"}, function() end, nil, 1100,680)
	end
	local d = create()
	local dd = d.c_permadeath
	assert(dd.c_list.sel == (remember or 2))
	if not mobile then
		assert(not d.c_cancel.force_w and not d.b_next)
		return
	end
	local id = remember and "Roguelike" or "Adventure"
	check(d, dd, id)
	game:registerDialog(d)
	d:toScreen(d.display_x,d.display_y,1)
	layout(d)
	d:setFocus(d.c_difficulty)
	check(d,d.c_difficulty,"Normal")
	d:setFocus(dd)
	check(d,dd,id)
	dd.key:triggerVirtual("ACCEPT")
	local list = dd.c_list
	list.key:triggerVirtual("MOVE_UP")
	check(d, dd, list.list[list.sel].id)
	assert(d.descriptors_by_type.permadeath == id)
	if w == 960 then
		resize(800,480)
		d:_mobileReflow()
		check(d,dd,"Exploration")
	end
	dd.popup.key:triggerVirtual("EXIT")
	check(d,dd,id)
	if w == 960 then
		resize(w,h)
		d:_mobileReflow()
		layout(d)
		check(d,dd,id)
	end
	local diff = d.c_difficulty
	tap(d,diff)
	assert(game:hasDialog(diff.popup))
	diff.c_list.key:triggerVirtual("MOVE_DOWN")
	diff.c_list.key:triggerVirtual("ACCEPT")
	check(d,diff,"Nightmare")
	assert(d.descriptors_by_type.difficulty=="Nightmare" and d.descriptors_by_type.permadeath==id)
	local camp = d.c_campaign
	tap(d,camp)
	local popup,l = camp.popup,camp.c_list
	popup:toScreen(popup.display_x,popup.display_y,1)
	for i=1,30 do
		if l.scroll + l.max_display > #l.list then break end
		tap(popup,l,l.h*0.85,-math.floor(l.h*0.7))
	end
	assert(l.scroll + l.max_display == #l.list+1 and game:hasDialog(popup))
	tap(popup,l,l.h-l.fh/2)
	check(d,camp,"World24")
	assert(d.descriptors_by_type.world=="World24" and diff.c_list.sel==3)
	tap(d,dd)
	dd.popup:toScreen(dd.popup.display_x,dd.popup.display_y,1)
	local locked
	d.selectExplorationNoDonations = function() locked=true end
	tap(dd.popup,list,list.fh/2)
	assert((w==800) == (locked==true))
	local chosen = locked and id or "Exploration"
	check(d,dd,chosen)
	assert(d.descriptors_by_type.permadeath==chosen)
	tap(d,d.b_next)
	assert(d.mobile_tab==2)
	tap(d,d.b_prev)
	check(d,dd,chosen)
	d:_mobileReflow(true)
	layout(d)
	check(d,dd,chosen)
	local function campaign(index, cancel)
		camp.key:triggerVirtual("ACCEPT")
		camp.c_list:select(index)
		if cancel then camp.popup.key:triggerVirtual("EXIT") else camp.c_list.key:triggerVirtual("ACCEPT") end
	end
	local function actual(expected)
		assert(dd.c_list.list[dd.c_list.sel].id == expected)
		assert(d.descriptors_by_type.permadeath == expected, d.descriptors_by_type.permadeath)
		assert(d.descriptors[4] == defs.permadeath[expected])
		assert(not dd.c_list.list[dd.c_list.sel].locked)
	end
	campaign(2) -- Infinite Dungeon is still locked.
	assert(d.descriptors_by_type.world=="World24")
	actual(chosen)
	local before = dd.c_list.list
	campaign(3, true)
	assert(d.descriptors_by_type.world=="World24" and dd.c_list.list==before)
	actual(chosen)
	campaign(3)
	assert(d.descriptors_by_type.world=="Arena" and #dd.c_list.list==1)
	actual("Roguelike")
	assert(d.descriptors_by_type.difficulty=="Nightmare")
	d:setFocus(dd)
	check(d,dd,"Roguelike")
	d:_mobileReflow(true)
	actual("Roguelike")
	d:setMobileTab(3)
	assert(d.c_desc.cur_item:find("Roguelike",1,true) and d.c_desc.cur_item:find("The Arena",1,true))
	d:setMobileTab(1)
	campaign(1)
	assert(d.descriptors_by_type.world=="Maj'Eyal" and #dd.c_list.list==3)
	actual("Roguelike")
	dd.key:triggerVirtual("ACCEPT")
	dd.c_list.key:triggerVirtual("MOVE_UP")
	check(d,dd,"Adventure")
	assert(d.descriptors_by_type.permadeath=="Roguelike")
	dd.popup.key:triggerVirtual("EXIT")
	check(d,dd,"Roguelike")
	actual("Roguelike")
	campaign(3)
	actual("Roguelike")
	campaign(1)
	actual("Roguelike")
	if w == 800 then
		-- Synthetic campaign to exercise both filters in one change. Exploration is locked.
		defs.world.World23.descriptor_choices = {difficulty={Nightmare="never"}}
		defs.difficulty.Normal.descriptor_choices.permadeath = {Roguelike="never"}
		campaign(23)
		assert(d.descriptors_by_type.difficulty=="Normal" and diff.c_list.list[diff.c_list.sel].id=="Normal")
		actual("Adventure")
		assert(#dd.c_list.list==2 and dd.c_list.list[1].locked)
	end
	if w == 1280 then
		campaign(3)
		tutorial(d,defs,false,"No")
		tutorial(d,defs,false,"EXIT")
		tutorial(d,defs,true,"EXIT")
		tutorial(d,defs,true,"No")
		tutorial(d,defs,true,"No",true)
		tutorial(d,defs,true,"EXIT",true)
	end
	local action
	d.tutorial = function() action="tutorial" end
	d.atEnd = function(_,why) action=why end
	tap(d,d.c_cancel,nil,nil,true)
	assert(not action and d.mobile_tab==1 and game:hasDialog(d))
	tap(d,d.c_tut)
	assert(action=="tutorial")
	tap(d,d.c_cancel)
	assert(action=="quit")
	if w==1280 then
		d.tutorial, d.atEnd = nil, nil
		tutorial(d,defs,true,"Yes",true)
		local fresh = create()
		game:registerDialog(fresh)
		fresh:toScreen(fresh.display_x,fresh.display_y,1)
		tutorial(fresh,defs,false,"free")
	end

	-- A remembered campaign must constrain the very first list, before any popup opens.
	if w == 800 or w == 960 then
		config.settings.tome.default_birth = {campaign="Arena", difficulty="Insane", permadeath="Adventure"}
		loadRules()
		local saved = create()
		assert(saved.descriptors_by_type.world=="Arena" and #saved.c_permadeath.c_list.list==1)
		assert(saved.descriptors_by_type.permadeath=="Roguelike")
		check(saved,saved.c_permadeath,"Roguelike")
		local row = saved.c_difficulty.c_list.list[saved.c_difficulty.c_list.sel]
		assert(not row.locked and row.id == saved.descriptors_by_type.difficulty)
		assert(config.settings.tome.default_birth.permadeath=="Adventure")
	end
end
run(800,480,1.5,true,"en_US",100)
run(800,480,1.5,true,"zh_hans",150)
run(960,540,2,true,"en_US",150)
run(1280,720,2.5,true,"en_US",140,3)
run(2400,1080,2.625,true,"en_US",140)
run(1714,771,2.625,true,"zh_hans",140)
run(1280,720,1,false,"en_US",100)
print("Birth basics passed")
