-- Use the shared headless display, real UI classes and the production input path.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
function string:split()
	local words = {}
	for token in self:gmatch("%S+%s*") do words[#words+1] = token end
	return words
end

-- The fixture has no game map, save system, talent registry or tile renderer.
package.loaded["engine.Map"] = {}
package.loaded["engine.Savefile"] = {}
package.loaded["engine.interface.ActorTalents"] = {}
package.loaded["engine.Tiles"] = {new=function() return {} end}

local Dialog = require "engine.ui.Dialog"
local TreeList = require "engine.ui.TreeList"
local ListColumns = require "engine.ui.ListColumns"
local TextzoneList = require "engine.ui.TextzoneList"
local Touch = require "engine.TouchManager"
local now = 1000

local function open(d)
	assert(d:isClassName(Dialog._NAME))
	if util.isMobileUI() then
		Touch:cancelAll("dialog_change")
		local iw, ih, w, h = d.iw, d.ih, d.w, d.h
		d:reclampToSafeArea()
		assert(d.w == w and d.h == h and d.iw == iw and d.ih == ih, d.title .. " changed on registration")
		assert(d:canMobileTapOutsideClose())
		local safe = util.getHudSafeArea()
		assert(d.display_x >= safe.x and d.display_y >= safe.y)
		assert(d.display_x + w <= safe.x + safe.w and d.display_y + h <= safe.y + safe.h)
		for i, u in ipairs(d.uis) do
			local x, y = u.x - d.ix, u.y - d.iy
			local r, b = x + u.ui.w, y + u.ui.h
			assert(x >= 0 and y >= 0 and r <= iw and b <= ih and x < r and y < b,
				("%s #%d (%d,%d)-(%d,%d) outside %dx%d"):format(d.title,i,x,y,r,b,iw,ih))
			for j = 1, i-1 do
				local v = d.uis[j]
				assert(u.x >= v.x + v.ui.w or v.x >= u.x + u.ui.w or
					u.y >= v.y + v.ui.h or v.y >= u.y + u.ui.h,
					("%s overlap #%d and #%d"):format(d.title,i,j))
			end
		end
	end
	game:registerDialog(d)
	d:toScreen(d.display_x, d.display_y, 1)
	return d
end

local function click(d, widget, x, y)
	local u = assert(d.ui_by_ui[widget])
	x = d.display_x + u.x + (x or math.floor(widget.w / 2))
	y = d.display_y + u.y + (y or math.floor(widget.h / 2))
	if util.isMobileUI() then
		Touch:onMouseHandlerChanged(d.mouse)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
		Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 50)
		now = now + 500
	else
		d.mouse:receiveMouseMotion("none", x, y, 0, 0)
		d:toScreen(d.display_x, d.display_y, 1)
		d.mouse:receiveMouse("left", x, y, false)
		d.mouse:receiveMouse("left", x, y, true)
	end
end

local function row(d, list, i, x)
	local columns = list:isClassName(ListColumns._NAME)
	local top = columns and (list.hide_columns and 0 or list.max_h_columns) or 0
	local h = columns and list.row_height or list.fh
	local y = top + math.floor((i - 0.5) * h)
	assert(y < list.h)
	click(d, list, x or 16, y)
end

local function scrollDesc(d, item)
	local desc = d.c_desc
	assert(desc:isClassName(TextzoneList._NAME) and desc.cur_item == item and desc.dest_area.h == desc.h)
	assert(desc.scrollbar and desc.scrollbar.max > 0 and desc.scrollbar.pos == 0)
	local x = d.display_x + d.ui_by_ui[desc].x + 50
	local y = d.display_y + d.ui_by_ui[desc].y + 100
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	Touch:onTouchMotion(d.mouse, 1, x, y - 48, 0, -48, 1, 1, now + 50)
	Touch:onTouch(d.mouse, 1, x, y - 48, 0, 0, 0, true, false, 1, now + 300)
	now = now + 500
	assert(desc.scrollbar.pos == 48 and desc.cur_item == item and game:hasDialog(d))
	local zone = desc.mouse.areas[1]
	zone.touch_scroll(-10000)
	assert(desc.scrollbar.pos == desc.max_h - desc.h)
	zone.touch_scroll(10000)
	assert(desc.scrollbar.pos == 0)
end

local function testTree(mobile)
	local d = Dialog.new("Tree", 560, 380)
	d.key:addBind("EXIT", function() game:unregisterDialog(d) end)
	local leaves = {}
	for i=1, 20 do leaves[i] = {name="Leaf "..i} end
	local group = {name="Group", nodes=leaves, shown=true}
	local selected, used
	local tree = TreeList.new{width=500, height=320, tree={group}, scrollbar=true,
		columns={{width=60, display_prop="name"}, {width=40, display_prop="name"}},
		select=function(item) selected=item end, fct=function(item) used=item end}
	d:loadUI{{left=0, top=0, ui=tree}}
	d:setFocus(tree)
	d:setupUI()
	open(d)
	assert(tree.mobile_preview_select == false)
	row(d, tree, 2)
	assert(used == leaves[1])
	local numeric = TreeList.new{width=200, height=200, tree={}, mobile_preview_select=0,
		columns={{width=100, display_prop="name"}}}
	assert(numeric.mobile_preview_select == false)
	tree.mobile_preview_select = 0
	row(d, tree, 3)
	assert(used == leaves[2])
	used = nil
	tree.mobile_preview_select = true
	if mobile then
		row(d, tree, 1, 400)
		assert(not group.shown and not used and selected == group)
		row(d, tree, 1)
		assert(group.shown and not used)
		row(d, tree, 2)
		row(d, tree, 2)
		assert(selected == leaves[1] and not used)
		tree:touchScroll(-tree.fh)
		assert(tree.scroll == 2 and selected == leaves[1])
		row(d, tree, 2)
		assert(selected == leaves[2] and not used)
		local function key(k, i)
			if k:sub(1,1) == "_" then
				assert(tree.key:receiveKey(tree.key[k], false, false, false, false))
			else
				tree.key:triggerVirtual(k)
			end
			assert(tree.sel == i and selected == tree.list[i] and not used, k)
		end
		key("MOVE_UP", 2)
		key("MOVE_DOWN", 3)
		key("_END", tree.max)
		key("_PAGEUP", tree.max - tree.max_display)
		key("_HOME", 1)
		key("_PAGEDOWN", 1 + tree.max_display)
		tree.key:triggerVirtual("ACCEPT")
		assert(used == selected)
		used = nil
		key("_HOME", 1)
		tree.mobile_split_col = 2
		row(d, tree, 2)
		assert(not used)
		row(d, tree, 2)
		assert(used == leaves[1])
		row(d, tree, 3, 400)
		assert(used == leaves[2])
		tree.mobile_split_col = nil
		tree.tree = {}
		tree:generate()
		assert(not selected and not tree.cur_item and not tree.old_sel)
		tree:setList({leaves[1]})
		assert(selected == leaves[1] and tree.cur_item == selected)
		tree:setList({leaves[2]})
		assert(selected == leaves[2] and tree.cur_item == selected)
	else
		row(d, tree, 3)
		assert(used == leaves[2])
	end
	game:unregisterDialog(d)
end

local function actor()
	local a = {name="Hero", talents_def={}, talents={}, sustain_talents={}, turn_procs={}}
	for i=1,2 do
		a.talents_def[i] = {id=i, name="Spell "..i, type={"chronomancy/time",1}, mode="activated",
			is_spell=true, allow_for_arcane_combat=true, cooldown=5, getDuration=function() return 1 end}
		a.talents[i] = 1
	end
	function a:getName() return self.name end
	function a:knowTalent() return true end
	function a:getTalentFromId(id) return self.talents_def[id] end
	function a:getTalentFullDescription(t) return string.rep(t.name.." details\n", 80):toTString() end
	function a:talentDialogReturn(value, extra)
		assert(not self.returned)
		self.returned, self.value, self.extra = true, value, extra
	end
	return a
end

local function testSelector(name, mobile)
	local cls = require("mod.dialogs.talents."..name)
	local a = actor()
	local icon = {}
	function icon:getMapObjects() end
	function icon:getDisplayString() return "" end
	function icon:toScreen(tiles, x, y, w, h)
		self.x, self.y, self.w, self.h = x, y, w, h
	end
	a.talents_def[1].display_entity = icon
	local d = open(cls.new(a))
	local list = d.c_list
	assert(list:isClassName(TreeList._NAME))
	if mobile then
		assert(list.mobile_preview_select and list.w >= 340)
		assert(d.b_select.w >= util.dp(88) and d.b_close.w >= util.dp(88))
		assert(d.b_select.w == d.b_close.w and d.iw - d.b_select.w - d.b_close.w >= 80)
		click(d, d.b_select)
		assert(not a.returned and game:hasDialog(d))
		row(d, list, 1)
		assert(not list.list[1].shown)
		row(d, list, 1)
		row(d, list, 2)
		row(d, list, 2)
		assert(not a.returned and d.cur_item.talent == 1 and game:hasDialog(d))
		d:toScreen(d.display_x, d.display_y, 1)
		-- Dialog draws in coordinates relative to its center.
		local x = icon.x + math.floor(d.w / 2) - d.ix
		local y = icon.y + math.floor(d.h / 2) - d.iy
		assert(x >= d.b_select.w and x + icon.w <= d.iw - d.b_close.w)
		assert(y >= list.h and y + icon.h <= d.ih)
		scrollDesc(d, list.list[2])
		click(d, d.b_select)
	else
		assert(d.w == 1152 and d.h == 864 and not d.b_select and list.h == 819)
		row(d, list, 2)
	end
	assert(a.value == 1 and not game:hasDialog(d))
	if mobile then
		a = actor()
		d = open(cls.new(a))
		d.c_list.key:triggerVirtual("MOVE_DOWN")
		assert(d.c_desc.cur_item.talent == 1 and not a.returned)
		d.c_list.key:triggerVirtual("ACCEPT")
		assert(a.value == 1 and not game:hasDialog(d))

		-- The row index survives regeneration, but the talent at that index changed.
		a = actor()
		d = open(cls.new(a))
		list = d.c_list
		row(d, list, 2)
		assert(d.cur_item.talent == 1)
		local replacement = list.list[3]
		list.tree = {{name="Group", char="", nodes={replacement}, shown=true}}
		list:generate()
		assert(list.sel == 2 and list.cur_item == replacement and d.cur_item == replacement)
		scrollDesc(d, replacement)
		click(d, d.b_select)
		assert(a.value == 2 and not game:hasDialog(d))

		a = actor()
		d = open(cls.new(a))
		list = d.c_list
		row(d, list, 2)
		local old = d.cur_item
		assert(old.talent == 1)
		list:setList({})
		assert(not list.cur_item and not d.cur_item and not d.c_desc.cur_item)
		assert(#d.c_desc.list == 0 and d.c_desc.scrollbar.max == 0)
		d.key.on_input(old.char)
		d.key.on_input("~")
		list.key:triggerVirtual("ACCEPT")
		click(d, d.b_select)
		assert(not a.returned and game:hasDialog(d))
		list:setList({old})
		assert(d.cur_item == old and d.c_desc.cur_item == old and #d.c_desc.list > 0)
		d.key:triggerVirtual("EXIT")
		if name == "MagicalCombatArcaneCombat" then
			a = actor()
			d = open(cls.new(a))
			row(d, d.c_list, 4)
			assert(d.cur_item.use_random and not a.returned)
			click(d, d.b_select)
			assert(a.returned and a.extra and not a.value)
			a = actor()
			d = open(cls.new(a))
			d.key.on_input(d.c_list.list[3].char)
			assert(a.value == 2)
		end
	end
end

local function testCurse(mobile)
	local a = actor()
	a.tempeffect_def = {}
	for i=1,5 do a.tempeffect_def[i] = {desc="Curse "..i} end
	a.T_DEFILING_TOUCH = 3
	a.talents_def[3] = {
		getCurses=function() return {1,2,3,4,5} end,
		setCursedAura=function(who, t, id) who.curse = id end,
	}
	local d = open(require("mod.dialogs.CursedAuraSelect").new(a))
	local list = d.uis[2].ui
	if mobile then
		assert(list.scrollbar and list.h >= list.fh)
		list:touchScroll(-10000)
		assert(not a.curse and list.scroll + list.max_display == 6)
	else
		assert(d.w == 363 and d.h == 481 and not list.scrollbar)
	end
	row(d, list, list.max_display)
	assert(a.curse == list.list[5].curse and not game:hasDialog(d))
end

-- Native string processing and field-name table sorting are absent in the fixture.
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
local sort = table.sort
function table.sort(t, key)
	if type(key) == "string" then return sort(t, function(a,b) return a[key] < b[key] end) end
	return sort(t, key)
end

local function testSwift(mobile)
	local a, inven = actor(), {}
	function a:attr() return nil end
	for i=1,3 do
		local o = {encumber=1, name="Tool "..i}
		function o:forAllStack(f) f(self) end
		function o:getName() return self.name:toTString() end
		function o:getDisplayColor() return {255,255,255} end
		function o:getDesc() return string.rep(self.name.."\n", 80):toTString() end
		function o:toScreen() end
		inven[i] = o
	end
	local used, index
	local d = open(require("mod.dialogs.SwiftHandsUse").new(nil, inven,
		function(o) return o ~= inven[1] end,
		function(o, i) assert(not used) used, index = o, i end, a))
	local list = d.c_list
	assert(list.click_select == mobile)
	if mobile then
		row(d, list, 1)
		row(d, list, 2)
		assert(not used and game:hasDialog(d))
		scrollDesc(d, list.list[2])
	else
		assert(d.w == 1536 and d.h == 864 and list.w == 753 and not d.c_desc.scrollbar)
	end
	row(d, list, 2)
	assert(used == inven[3] and index == 3 and not game:hasDialog(d))
end

local function testOrders(mobile)
	local a = actor()
	a.summoner = {}
	local d = open(require("mod.dialogs.orders.Talents").new(a))
	local list = d.c_list
	assert(list.click_select == mobile)
	if mobile then
		assert(d.c_tut.h <= d.ih/3)
		row(d, list, 2)
		assert(#game.dialogs == 1 and not a.ai_talents)
		scrollDesc(d, list.list[2])
	else
		assert(d.w == 1536 and d.h == 864 and list.w == 759 and d.c_desc.h == d.ih and not d.c_desc.scrollbar)
	end
	local id = list.list[2].tid
	row(d, list, 2)
	local q = assert(game.dialogs[2])
	assert(q:isClassName("engine.dialogs.GetQuantity"))
	if mobile then
		q:setQuantity(3)
		q:okclick()
		assert(a.ai_talents[id] == 3 and not list.prevclick)
	else
		q:cancelclick()
	end
	d.key:triggerVirtual("EXIT")
	assert(a.summoner.stored_ai_talents[a.name] == a.ai_talents)
end

local function testTraps(mobile)
	local a = actor()
	function a:getTalentLevelRaw() return 4 end
	function a:knowTalent() return false end
	function a:canLearnTalent() return true end
	a.turn_procs.trap_mastery_tid = "previous"
	local descriptions = 0
	function a:getTalentFullDescription(t, level, opts)
		descriptions = descriptions + 1
		assert(self.turn_procs.trap_mastery_tid == "mastery" and level == 1 and opts.force_level == 1)
		return string.rep(t.name.."\n", 80)
	end
	game.state = {unlockTalentCheck=function() return true end}
	game.log = function() end
	game.tooltipDisplayAtMap = function() assert(not mobile) end
	local function create()
		return open(require("mod.dialogs.TrapsSelect").new(nil, a, "Choose traps", {id="mastery"}, 1, {1,2}))
	end
	local d = create()
	local list = d.c_list
	row(d, list, 2)
	if mobile then
		row(d, list, 2)
		assert(d.num_sel == 0 and not a.returned and a.turn_procs.trap_mastery_tid == "previous")
		scrollDesc(d, list.list[2])
		click(d, d.b_toggle)
		assert(d.num_sel == 1 and d.traps_selected[1])
		assert(d.c_desc.list[1].text:find("(preparing)", 1, true))
		row(d, list, 3)
		assert(d.num_sel == 1 and d.c_desc.cur_item == list.list[3])
		row(d, list, 2)
		assert(descriptions == 2 and d.c_desc.list[1].text:find("(preparing)", 1, true))
		row(d, list, 3)
		click(d, d.b_toggle)
		click(d, d.b_confirm)
		assert(d.num_sel == 2 and not a.returned and game:hasDialog(d))
		click(d, d.b_toggle)
		assert(not d.c_desc.list[1].text:find("(preparing)", 1, true))
		click(d, d.b_confirm)
		assert(a.value[1] and not a.value[2] and not next(a.extra) and not game:hasDialog(d))
		a.returned = false
		d = create()
		local failure = {}
		function a:getTalentFullDescription()
			assert(self.turn_procs.trap_mastery_tid == "mastery")
			error(failure)
		end
		local ok, err = pcall(d.c_list.select, d.c_list, 2)
		assert(not ok and err == failure and a.turn_procs.trap_mastery_tid == "previous")
		d.key:triggerVirtual("EXIT")
		assert(not game:hasDialog(d) and not a.returned)
	else
		assert(list.w == 400 and not d.b_toggle and not d.c_desc and d.num_sel == 1)
		row(d, list, 1)
		assert(a.value[1] and not game:hasDialog(d))
	end
end

local function testShimmer(name, mobile, allowed)
	local a = actor()
	world = {
		unlocked_shimmers={
			BODY={Mail={type="armor", moddables={}}},
			SHIMMER_HAIR={Gold={moddables={moddable_tile="gold"}}},
		},
		shimmer_sets={Set={SHIMMER_HAIR="Gold"}},
	}
	function profile:isDonator() return allowed end
	a.body = {{slot="BODY", type="armor", getName=function() return "Armor" end}}
	a.shimmer_current_outfit = {}
	function a:cloneFull() return table.clone(self, true) end
	function a:removeAllMOs() end
	function a:getInven(id) if id == "BODY" then return self.body end end
	function a:updateModdableTile() end
	function a:removeParticles() end
	function a:addParticles(p) return p end
	a.sustain_talents[1] = {particle={isClassName=function(_,cls) return cls=="engine.Particles" end}}
	local slot = name == "Shimmer" and "BODY" or "SHIMMER_HAIR"
	local cls = require("mod.dialogs.shimmer."..name)
	local d = open(cls.new(a, slot))
	local list = d.c_list
	local remove = name == "ShimmerRemoveSustains"
	if not allowed then
		if not remove then
			row(d, list, 2)
			assert(d.actor.shimmer_current_outfit[slot] and #game.dialogs == 1)
		end
		row(d, list, remove and 1 or 2)
		local popup = game.dialogs[#game.dialogs]
		assert(popup ~= d and popup.title == "Donator Cosmetic Feature")
		assert(not next(a.shimmer_current_outfit) and not next(a.shimmer_sustains_hide or {}))
		popup.key:triggerVirtual("EXIT")
		if remove then d.key:triggerVirtual("EXIT") end
		return
	end
	if not mobile then
		assert(d.w == 680 and d.h == (remove and 509 or 512))
		assert(list.h == (remove and 460 or 432))
	end
	if remove then
		assert(not list.click_select)
		row(d, list, 1)
		assert(a.shimmer_sustains_hide[1] and game:hasDialog(d))
		d.key:triggerVirtual("EXIT")
		return
	end
	local expected = slot == "BODY" and "Mail" or "Gold"
	assert(list.click_select == mobile)
	if mobile then
		row(d, list, 1)
		assert(game:hasDialog(d) and #game.dialogs == 1 and not next(a.shimmer_current_outfit))
		row(d, list, 2)
		assert(d.actor.shimmer_current_outfit[slot] == expected and not next(a.shimmer_current_outfit))
		d:search("")
		assert(not list.prevclick)
		row(d, list, 2)
		assert(game:hasDialog(d) and not next(a.shimmer_current_outfit))
	end
	row(d, list, 2)
	assert(a.shimmer_current_outfit[slot] == expected and not game:hasDialog(d))

	if mobile and name == "Shimmer" then
		d = open(cls.new(a, slot))
		assert(d.actor.shimmer_current_outfit.BODY == "invisible")
		d:search("missing")
		assert(#d.c_list.list == 0 and d.actor.shimmer_current_outfit.BODY == "Mail")
		assert(d.actor.body[1].shimmer_moddable.name == "Mail")
		d.key:triggerVirtual("EXIT")
	elseif mobile and name == "ShimmerOutfits" then
		a.shimmer_current_outfit = nil
		a.moddable_tile_base_shimmer_hair = nil
		d = open(cls.new(a))
		row(d, d.c_list, 2)
		assert(d.actor.moddable_tile_base_shimmer_hair == "gold")
		row(d, d.c_list, 1)
		assert(not d.actor.shimmer_current_outfit and not d.actor.moddable_tile_base_shimmer_hair)
		row(d, d.c_list, 1)
		local prompt = game.dialogs[#game.dialogs]
		assert(prompt:isClassName("engine.dialogs.GetText") and not a.shimmer_current_outfit)
		prompt.key:triggerVirtual("EXIT")

		-- Start with existing cosmetics, including an override outside the outfit map.
		a.shimmer_current_outfit = {SHIMMER_HAIR="Brown"}
		a.moddable_tile_base_shimmer_hair = "brown"
		a.body[1].shimmer_moddable = {name="Cloth"}
		world.shimmer_sets = {Hair={SHIMMER_HAIR="Gold"}, Armor={BODY="Mail"}}
		d = open(cls.new(a))
		local clone = d.actor
		local function appearance(hair, armor)
			assert(clone.moddable_tile_base_shimmer_hair == hair:lower())
			assert(clone.shimmer_current_outfit.SHIMMER_HAIR == hair)
			assert(clone.body[1].shimmer_moddable.name == armor)
			assert(clone.shimmer_current_outfit.BODY == (armor == "Mail" and "Mail" or nil))
			assert(a.moddable_tile_base_shimmer_hair == "brown" and a.body[1].shimmer_moddable.name == "Cloth")
		end
		row(d, d.c_list, 3)
		appearance("Gold", "Cloth")
		row(d, d.c_list, 2)
		appearance("Brown", "Mail")
		d:search("Hair")
		appearance("Gold", "Cloth")
		d:search("current")
		appearance("Brown", "Cloth")
		d:search("Hair")
		d:search("missing")
		assert(#d.c_list.list == 0)
		appearance("Brown", "Cloth")
		d:search("Hair")
		d:search("Armor")
		appearance("Brown", "Mail")
		row(d, d.c_list, 1)
		row(d, d.c_list, 1)
		assert(not game:hasDialog(d))
		assert(a.moddable_tile_base_shimmer_hair == clone.moddable_tile_base_shimmer_hair)
		assert(a.body[1].shimmer_moddable.name == clone.body[1].shimmer_moddable.name)
	end
end

local function exercise(w,h,scale,mode,font)
	local mobile = mode ~= "desktop"
	reset(w,h,scale,mobile,"en_US",font)
	game.uiset = {hotkeys_display_icons={tiles={}}}
	config.settings.mobile_edge_mode = mode
	testTree(mobile)
	for _, name in ipairs{"ChronomancyContingency", "ChronomancyEmpower", "ChronomancyExtension",
		"ChronomancyMatrix", "ChronomancyQuicken", "MagicalCombatArcaneCombat"} do
		testSelector(name, mobile)
	end
	testCurse(mobile)
	testSwift(mobile)
	testOrders(mobile)
	testTraps(mobile)
	for _, name in ipairs{"Shimmer", "ShimmerOther", "ShimmerOutfits", "ShimmerRemoveSustains"} do
		testShimmer(name, mobile, true)
		if mobile then testShimmer(name, mobile, false) end
	end
	assert(#game.dialogs == 0)
	print(("PASS TreeList and 14 dialogs at %dx%d @ %g %s font %d%%"):format(w,h,scale,mode,font))
end

for _, mode in ipairs{"cutout", "safe"} do
	for _, font in ipairs{100,150} do
		exercise(2400,1080,2.625,mode,font)
		exercise(1280,720,2.5,mode,font)
		exercise(960,540,2,mode,font)
		exercise(800,480,1.5,mode,font)
	end
end
exercise(1920,1080,1,"desktop",100)
