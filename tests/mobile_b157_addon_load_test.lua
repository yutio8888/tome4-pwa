-- Run the real superload chain against synthetic chunks, never installed addons.
local function read(path)
	local f = assert(io.open(path))
	local data = f:read("*a")
	f:close()
	return data
end
local source = read("game/loader/init.lua")
local loader = assert(loadstring(assert(source:match("(__addons_superload_order = {}.-)table.insert%(package.loaders")) .. "return te4_loader"))
local files, digest, mobile = {}, nil, true
local env = setmetatable({
	__load_module = "tome-1.7.6", package = {loaded={}}, print=function() end,
	util = {isMobileUI=function() return mobile end},
	fs = {exists=function(path) return files[path] ~= nil end,
		open=function(path) return {read=function() return files[path] end, close=function() end} end},
	require=function(name)
		if name == "engine.ui.Button" then return require(name) end
		assert(name == "md5")
		return {sumhexa=function() return digest end}
	end,
}, {__index=_G})
env._G = env
env.loadfile = function(path) return setfenv(assert(loadstring(files[path], "@"..path)), env) end
local loadModule = setfenv(loader, env)()
local function chain(name, id, chunk, base)
	local path = name:gsub("%.", "/")..".lua"
	files = {["/"..path] = base}
	env.__addons_superload_order = {"early", id, "late"}
	local function add(key, code) files["/mod/addons/"..key.."/superload/"..path] = code end
	add("early", [[
		local m = loadPrevious(...)
		assert(config == _G.config)
		m.early = true
		if m.createDisplay then
			local before = m.createDisplay
			function m:createDisplay(...)
				self.before = true
				return before(self, ...)
			end
		end
	]])
	add(id, chunk)
	add("late", [[
		local m = loadPrevious(...)
		assert(config == _G.config and m.early)
		m.late = true
		if m.createDisplay then
			local after = m.createDisplay
			function m:createDisplay(...)
				local rows = after(self, ...)
				assert(type(rows[5].left) == "number")
				self.after = true
				return rows
			end
		end
		return m
	]])
	return loadModule(name)(name)
end

local function object()
	local tome = {uiset_mode="Mobile", fonts={size="big", type="localized"}}
	env.config = {settings={tome=tome, locale="zh_hans"}}
	digest = "3d455770a69dcbdc989d7a943bfab4c5"
	env.size, env.face = "big", "fantasy"
	local function run(outermost)
		local result = chain("mod.class.Object", "better_item_desc", [[
			local m = loadPrevious(...)
			local t = config.settings.tome
			assert(t.uiset_mode == "Minimalist", "unsupported mode")
			assert(t.fonts.size == size and t.fonts.type == face)
			assert(config.settings.locale == "zh_hans" and _G.config.settings.tome.uiset_mode == "Mobile")
			m.live = function() return config end
			if fail then error(fail) end
			return m, nil, "tail"
		]], "package.loaded[...] = {}")
		if outermost then
			env.__addons_superload_order[3] = nil
			return loadModule("mod.class.Object")("mod.class.Object")
		end
		return result
	end
	local top, hole, tail = run(true)
	assert(top.early and not top.late and hole == nil and tail == "tail")
	local m = run()
	assert(m.late and m.live() == env.config and tome.fonts.type == "localized")
	tome.fonts = {size="oversized", type="basic"}
	env.size, env.face = "normal", "basic"
	assert(run().live() == env.config and tome.fonts.size == "oversized")
	tome.fonts = nil
	env.face = "fantasy"
	assert(run().live() == env.config and tome.fonts == nil)
	env.fail = {}
	local ok, err = pcall(run)
	assert(not ok and err == env.fail and env.package.loaded["mod.class.Object"].live() == env.config)
	env.fail = nil
	mobile = false
	assert(not pcall(run))
	mobile, digest = true, "other revision"
	assert(not pcall(run))
end

-- Reuse only the production UI setup, actor and input fixtures from batch 91.
local setup = read("tests/mobile_levelup_ui_91_test.lua"):match("^(.-)\n%-%- ===")
local reset, actor, click, dialog = assert(loadstring(setup.."\nreturn resetEnv, makeRichActor, clickWidget, LevelupDialog"))()
local function levelup(id)
	local g = reset(640, 360, 1, true, "zh_hans", 140)
	local a = actor{unused_talents=2}
	g.player = a
	env.dialog = dialog
	digest = "e21d2b9f524a6a5b04daee4c638350db"
	local finish, cancel = dialog.finish, dialog.cancel
	local original, use, update, save = dialog.createDisplay, dialog.onUseTalent, dialog.updateButtonsText, dialog.saveBtnCallback
	local cls = chain("mod.dialogs.LevelupDialog", id, [[
		local cls = loadPrevious(...)
		local layout, spend = cls.createDisplay, cls.onUseTalent
		local accept, discard = cls.finish, cls.cancel
		function cls:finish()
			if not self.actor.planning then return accept(self) end
			self.actor.apply_plan = true
			return true
		end
		function cls:cancel()
			if not self.actor.planning then return discard(self) end
			self.actor.apply_plan = false
		end
		function cls:updateButtonsText()
			local saved = self.actor.addon and self.actor.addon.savepoints
			if saved then saved.talents_types = math.min(saved.talents_types, self.actor.unused_talents_types) end
			self.updated = true
			self.b_class.text = "desktop"
			self.b_class:generate()
		end
		function cls:saveBtnCallback(key)
			self.saved = key
			if key == "talents_types" then
				self.actor.addon = {savepoints={talents_types=self.actor.unused_talents_types}}
				self:updateButtonsText()
			end
		end
		function cls:createDisplay()
			local rows = layout(self)
			self.c_stat.w = 80
			self.c_stat.display = false
			if self.actor.planning then
				self.b_go_back = require("engine.ui.Button").new{text="Sources", fct=function() self.sources = self.restart_actor end}
				table.insert(rows, {ui=self.b_go_back, bottom=self.b_prodigies})
				return rows
			end
			self:updateButtonsText()
			self.b_class.fct = function() self:saveBtnCallback("talents") end
			rows[5].left = rows[5].left.w + 90
			return rows
		end
		function cls:onUseTalent(...)
			spend(self, ...)
			self:updateButtonsText()
		end
	]], "package.loaded[...] = dialog")
	local done = 0
	local d = cls.new(a, function() done = done+1 end, true)
	assert(d.before and d.after and cls.late and d.c_stat.display and d.c_stat.w == d.mobile_layout.stat_w)
	click(d, d.b_class)
	assert(d.saved == "talents")
	d:mobileSelectItem(d.ctree[1].nodes[1], d.c_ctree)
	click(d, d.b_mobile_primary)
	assert(a.talents.T_SLASH == 2 and a.unused_talents == 1 and d.updated)
	assert(d.b_class.text == d:getMobileTopLabels().class)
	click(d, d.b_hide_unknown)
	local old = d.b_class
	d:resize(d.w - 30, d.h)
	assert(d.b_class ~= old and d.b_class.text == d:getMobileTopLabels().class)
	d.saved = nil
	click(d, d.b_class)
	assert(d.saved == "talents")
	d:toScreen(d.display_x, d.display_y, 1)
	click(d, d.b_mobile_confirm)
	assert(done == 1 and a.talents.T_SLASH == 2 and g.unregistered[#g.unregistered] == d)
	local failures = {}
	local function probe(fn)
		local ok, err = pcall(fn)
		if not ok then failures[#failures+1] = tostring(err) end
	end
	local Dialog = require "engine.ui.Dialog"
	probe(function()
		local hero = actor{unused_talents_types=1}
		local game = reset(320,240,1,true,"zh_hans",140)
		game.player = hero
		local d = cls.new(hero)
		click(d,d.b_types)
		hero.unused_talents_types = 2
		d:updateMobileTopSummary()
		assert(d.b_types.text:find("1+1",1,true), "saved and new points")
	end)
	probe(function()
		local game = reset(640,360,1,true,"zh_hans",140)
		local hero = actor{unused_talents_types=1}
		game.player = hero
		local d = cls.new(hero)
		click(d,d.b_types)
		local popup = Dialog.yesnoPopup
		Dialog.yesnoPopup = function(_,_,_,yes) yes(true) end
		click(d,d.b_inscriptions)
		Dialog.yesnoPopup = popup
		assert(hero.unused_talents_types == 0 and hero.addon.savepoints.talents_types == 0, "saved threshold")
		click(d,d.b_mobile_confirm)
		assert(hero.inscriptions_slots_added == 1 and hero.addon.savepoints.talents_types == 0)
	end)
	local class = require "engine.class"
	probe(function()
		local game = reset(640,360,1,true,"zh_hans",140)
		local hero = actor{unused_talents_types=1}
		hero.clone, hero.replaceWith = class.clone, class.replaceWith
		hero.addon = {savepoints={talents_types=1}}
		game.player = hero
		local d = cls.new(hero)
		local popup = Dialog.yesnoPopup
		Dialog.yesnoPopup = function(_,_,_,yes) yes(true) end
		click(d,d.b_inscriptions)
		Dialog.yesnoPopup = popup
		assert(hero.addon.savepoints.talents_types == 0)
		d.yesnocancelPopup = function(_,_,_,cb) cb(false,false) end
		click(d,d.b_mobile_cancel)
		assert(hero.unused_talents_types == 1 and hero.inscriptions_slots_added == 0 and hero.addon.savepoints.talents_types == 1)
	end)
	local planner = {_NAME="mod.dialogs.PointPlanDialog"}
	class.make(planner)
	package.loaded[planner._NAME] = planner
	for _, accept in ipairs{true,false} do
		probe(function()
			local game = reset(640,360,1,true,"zh_hans",140)
			local hero = actor{unused_talents=2}
			game.player = hero
			game.party = {hasMember=function(_,a) return a == hero end}
			local clone = hero:clone()
			clone.planning, clone.silent_levelup = true,true
			local source = planner.new()
			source.actor, source.plyr_baseline = hero, clone:clone()
			source:triggerHook{"TalentPointPlanner:postProcess",dialog=source,actor=hero,actor_dup=clone}
			local birth
			local d = cls.new(clone, function() birth=cls.new(hero,nil,true) end,false)
			d.restart_actor, d.actor_dup = hero, source.plyr_baseline
			assert(d:isActorLiveForMutation(), "planner rejected")
			assert(d.c_stat.display and d.c_stat.w == d.mobile_layout.stat_w)
			d:resize(d.w-30,d.h)
			click(d,d.b_go_back)
			assert(d.sources == hero)
			d:mobileSelectItem(d.ctree[1].nodes[1],d.c_ctree)
			click(d,d.b_mobile_primary)
			assert(clone.talents.T_SLASH == 2 and hero.talents.T_SLASH == 1)
			game.player = clone
			assert(not d:isActorLiveForMutation())
			game.player, hero.dead = hero,true
			assert(not d:isActorLiveForMutation())
			hero.dead = false
			local party = game.party
			game.party = nil
			assert(not d:isActorLiveForMutation())
			game.party = party
			d.restart_actor = clone
			assert(not d:isActorLiveForMutation())
			d.restart_actor = hero
			d.yesnocancelPopup = function(_,_,_,cb) cb(false,false) end
			click(d,accept and d.b_mobile_confirm or d.b_mobile_cancel)
			assert(clone.apply_plan == accept and birth and birth.actor == hero and hero.talents.T_SLASH == 1)
			local other = cls.new(clone)
			other.restart_actor, other.actor_dup = hero, source.plyr_baseline
			assert(not other:isActorLiveForMutation())
		end)
	end
	assert(#failures == 0, table.concat(failures," / "))
	dialog.finish, dialog.cancel = finish, cancel
	dialog.createDisplay, dialog.onUseTalent, dialog.updateButtonsText, dialog.saveBtnCallback = original, use, update, save
end
object()
levelup("zomnibus")
levelup("zomnibus_lite")
io.stdout:write("B157a addon load and levelup passed\n")
