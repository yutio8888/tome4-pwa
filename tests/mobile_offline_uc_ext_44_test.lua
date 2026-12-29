-- Regression tests for Batch 44:
-- 1. PartyDeath.onPartyDeath when profile.chat.uc_ext is nil (mobile offline)
-- 2. UserChatExtension send*Link offline / disable_all_connectivity guard
-- 3. All 5 uc_ext call sites + Game.lua chronoRestore setupOnGame guard
-- 4. ShowErrorStack mobile safe-area layout and Textbox width clamping

package.path = table.concat({
	"game/engines/default/?.lua",
	"game/modules/tome/?.lua",
	package.path,
}, ";")

-- Map mod.* to game/modules/tome/*
table.insert(package.loaders, 2, function(name)
	if name:match("^mod%.") then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

-- Minimal global helpers used by ToME Lua modules
_G._t = function(s) return s end
function string:tformat(...)
	return self:format(...)
end
function string:a_an()
	return "a " .. self
end
function string:removeUIDCodes()
	return self
end
function table.listify(t)
	local l = {}
	for k, v in pairs(t) do l[#l + 1] = { k, v } end
	return l
end
function table.serialize(t)
	return tostring(t)
end

-- Stub engine.ui.Dialog and engine.DamageType before requiring PartyDeath
local DialogStub = {}
DialogStub.init = function(self, title, w, h)
	self.title = title
	self._desired_w = w
	self._desired_h = h
	self.w = w
	self.h = h
	self.ix = 16
	self.iy = 32
	self.iw = math.max(1, w - 32)
	self.ih = math.max(1, h - 48)
	self._has_exit_bind = false
	self.key = {
		addBinds = function(_, binds)
			if binds and binds.EXIT then self._has_exit_bind = true end
		end,
		addBind = function(_, name)
			if name == "EXIT" then self._has_exit_bind = true end
		end,
	}
end
DialogStub.reclampToSafeArea = function(self)
	if not (util and util.isMobileUI and util.isMobileUI()) then return end
	local sw, sh = (game and game.w) or self.w, (game and game.h) or self.h
	if util.getHudSafeArea then
		local safe = util.getHudSafeArea()
		if type(safe) == "table" and safe.w and safe.w > 0 and safe.h and safe.h > 0 then
			sw, sh = safe.w, safe.h
		end
	end
	local margin = self._has_exit_bind and 18 or 0
	local max_w = math.max(64, sw - margin)
	local max_h = math.max(64, sh - margin)
	self.w = math.min(self._desired_w or self.w, max_w)
	self.h = math.min(self._desired_h or self.h, max_h)
	self.iw = math.max(1, self.w - 32)
	self.ih = math.max(1, self.h - 48)
end
DialogStub.loadUI = function(self, uis)
	self._loaded_uis = uis
end
DialogStub.setFocus = function(self, ui)
	self._focused = ui
end
DialogStub.setupUI = function(self, rw, rh)
	self._setup_args = { rw, rh }
end
package.loaded["engine.ui.Dialog"] = DialogStub
package.loaded["engine.DamageType"] = {
	get = function() return nil end,
}

-- =========================================================================
-- Test 1: PartyDeath.onPartyDeath with profile.chat.uc_ext == nil
-- =========================================================================
do
	package.loaded["mod.dialogs.DeathDialog"] = {
		new = function() return { dont_show = true } end,
	}

	_G.mod = {
		class = {
			Actor = {
				die = function(self)
					self.dead = true
					return true
				end,
			},
		},
	}
	_G.rng = {
		table = function(t) return t[1] end,
	}
	_G.world = {
		gainAchievement = function() end,
	}

	local PartyDeath = require "mod.class.interface.PartyDeath"

	local function makePlayer()
		return {
			name = "Andinumi",
			level = 12,
			female = false,
			easy_mode_lifes = 0,
			infinite_lifes = false,
			energy = { value = 0 },
			died_times = {},
			descriptor = { subrace = "Cornac", subclass = "Sun Paladin" },
			registerDeath = function() end,
			saveUUID = function() end,
			onPartyDeath = PartyDeath.onPartyDeath,
		}
	end

	local function setupGame(player)
		_G.game = {
			turn = 1000,
			energy_to_act = 1000,
			player = player,
			level = { level = 3, hasEntity = function() return false end },
			zone = { name = "Trollmire" },
			party = {
				setDeathTurn = function() end,
				findSuitablePlayer = function() return nil end,
				findMember = function() return player end,
				setPlayer = function() end,
			},
			registerDialog = function() end,
			playSound = function() end,
		}
	end

	-- 1a. Offline: profile.chat = {} (uc_ext == nil)
	local p1 = makePlayer()
	setupGame(p1)
	_G.profile = { mod = {}, chat = {} }
	local ok, ret = pcall(function()
		return p1:onPartyDeath({ name = "Bill the Stone Troll" }, {})
	end)
	check(ok, "PartyDeath.onPartyDeath must not error when uc_ext is nil: " .. tostring(ret))
	check(ret == true, "PartyDeath.onPartyDeath must return true")
	check(type(game.delayed_death_message) == "string" and game.delayed_death_message:find("Andinumi", 1, true),
		"game.delayed_death_message must be generated")
	check(game.delayed_death_message:find("Bill the Stone Troll", 1, true),
		"game.delayed_death_message must include killer name")

	-- 1b. Online: profile.chat.uc_ext present -> sendKillerLink called
	local p2 = makePlayer()
	setupGame(p2)
	local killer_link_calls = 0
	_G.profile = {
		mod = {},
		chat = {
			uc_ext = {
				sendKillerLink = function(self, msg, short_msg, src)
					killer_link_calls = killer_link_calls + 1
				end,
			},
		},
	}
	local ok2, ret2 = pcall(function()
		return p2:onPartyDeath({ name = "Prox the Mighty" }, {})
	end)
	check(ok2 and ret2 == true, "PartyDeath.onPartyDeath online path must succeed")
	check(killer_link_calls == 1, "Online PartyDeath must invoke sendKillerLink once")
end

-- =========================================================================
-- Test 2: UserChatExtension offline & disable_all_connectivity guards
-- =========================================================================
do
	local push_calls = 0
	_G.core = {
		profile = {
			pushOrder = function()
				push_calls = push_calls + 1
			end,
		},
	}
	_G.zlib = {
		compress = function(s) return s end,
	}
	_G.config = { settings = { disable_all_connectivity = false } }
	_G.util = { isMobileOffline = function() return true end }

	local UserChatExtension = require "mod.class.UserChatExtension"
	local ext = UserChatExtension.new({
		cur_channel = "tome",
		enableShadow = function() end,
	})

	-- 2a. isMobileOffline() == true -> all 4 send*Link must be no-op
	ext:sendTalentLink("T_TEST")
	ext:sendObjectLink({})
	ext:sendActorLink({})
	ext:sendKillerLink("msg", "short", {})
	check(push_calls == 0, "UserChatExtension must not call pushOrder when isMobileOffline() is true")

	-- 2b. isMobileOffline() == false, disable_all_connectivity == true -> all 4 must be no-op
	_G.util = { isMobileOffline = function() return false end }
	_G.config.settings.disable_all_connectivity = true
	ext:sendTalentLink("T_TEST")
	ext:sendObjectLink({})
	ext:sendActorLink({})
	ext:sendKillerLink("msg", "short", {})
	check(push_calls == 0, "UserChatExtension must not call pushOrder when disable_all_connectivity is true")

	-- 2c. Online -> sendKillerLink calls pushOrder
	_G.config.settings.disable_all_connectivity = false
	ext:sendKillerLink("msg", "short", {})
	check(push_calls == 1, "UserChatExtension must call pushOrder when online")
end

-- =========================================================================
-- Test 3: Source guards across all 5 uc_ext call sites + Game.lua
-- =========================================================================
do
	local function readAll(path)
		local f = assert(io.open(path, "r"), "Cannot open " .. path)
		local s = f:read("*a")
		f:close()
		return s
	end

	local uc_files = {
		"game/modules/tome/class/interface/PartyDeath.lua",
		"game/modules/tome/dialogs/LevelupDialog.lua",
		"game/modules/tome/dialogs/MapMenu.lua",
		"game/modules/tome/dialogs/UseItemDialog.lua",
		"game/modules/tome/dialogs/UseTalents.lua",
	}
	for _, path in ipairs(uc_files) do
		local src = readAll(path)
		local lines = {}
		for line in (src .. "\n"):gmatch("(.-)\n") do
			lines[#lines + 1] = line
		end
		for i, line in ipairs(lines) do
			if line:find("profile%.chat%.uc_ext:") then
				local window = (lines[i - 1] or "") .. "\n" .. line
				check(window:find("profile%.chat%.uc_ext%s+then") ~= nil,
					path .. ":" .. i .. " has unguarded profile.chat.uc_ext:")
			end
		end
	end

	local mapmenu_src = readAll("game/modules/tome/dialogs/MapMenu.lua")
	check(mapmenu_src:find("game%.level%s+and%s+game%.level%.map") ~= nil,
		"MapMenu.lua chat-link must guard game.level and game.level.map")

	local game_src = readAll("game/modules/tome/class/Game.lua")
	local found_setup = false
	local glines = {}
	for line in (game_src .. "\n"):gmatch("(.-)\n") do
		glines[#glines + 1] = line
	end
	for i, line in ipairs(glines) do
		if line:find("profile%.chat:setupOnGame%(%)") then
			found_setup = true
			local prev = glines[i - 1] or ""
			check(prev:find("isMobileOffline") ~= nil,
				"Game.lua:" .. i .. " setupOnGame() must be guarded by isMobileOffline")
		end
	end
	check(found_setup, "Game.lua should contain guarded setupOnGame()")
end

-- =========================================================================
-- Test 4: ShowErrorStack mobile layout & Textbox width clamping
-- =========================================================================
do
	package.loaded["md5"] = {
		sumhexa = function() return "deadbeef" end,
	}
	package.loaded["engine.ui.Textzone"] = {
		new = function(t)
			local w = t.width or 100
			local h = t.height or (t.auto_height and 60 or 40)
			return { w = w, h = h, text = t.text, scrollbar = t.scrollbar }
		end,
	}
	package.loaded["engine.ui.Textbox"] = {
		new = function(t)
			local tb = {
				h = 30,
				chars = t.chars,
				title = t.title,
				size_title = t.size_title or t.title,
				title_w = nil,
				title_tex = nil,
				font_mono_w = 10,
				text = t.text or "",
			}
			function tb:generate()
				self.size_title = self.size_title or self.title
				if not self.title_w then
					self.title_w = (self.size_title and #self.size_title > 0) and (#self.size_title * 8) or 0
				end
				self.w = self.title_w + self.chars * self.font_mono_w + 16
			end
			tb:generate()
			return tb
		end,
	}
	package.loaded["engine.ui.Button"] = {
		new = function(t)
			return { w = (#(t.text or "") * 8) + 24, h = 32, text = t.text }
		end,
	}

	_G.engine = {
		version_hasbeta = function() return nil end,
		version_patch_same = function() return true end,
	}
	_G.fs = {
		mkdir = function() end,
		open = function()
			return {
				write = function() end,
				close = function() end,
			}
		end,
		getRealPath = function(p) return "/storage/emulated/0/tome" .. p end,
	}
	_G.truncate_printlog = function() end
	_G.get_printlog = function() return {} end
	_G.game = {
		w = 1714,
		h = 771,
		dialogs = {},
		__mod_info = { version_name = "tome-1.7.6", version = { 1, 7, 6 }, addons = {} },
		unregisterDialog = function() end,
	}

	local ShowErrorStack = require "engine.dialogs.ShowErrorStack"

	local function resolve_rect(d, entry)
		local u = entry.ui
		local x
		if entry.left ~= nil then
			x = entry.left
		elseif entry.right ~= nil then
			x = d.iw - entry.right - (u.w or 0)
		else
			x = 0
		end
		local y
		if entry.top ~= nil then
			y = entry.top
		elseif entry.bottom ~= nil then
			y = d.ih - entry.bottom - (u.h or 0)
		else
			y = 0
		end
		return { x1 = x, y1 = y, x2 = x + (u.w or 0), y2 = y + (u.h or 0), ui = u }
	end

	local function assert_all_widgets_in_bounds_and_disjoint(d, label)
		local rects = {}
		for idx, entry in ipairs(d._loaded_uis) do
			local r = resolve_rect(d, entry)
			check(r.x1 >= 0, ("%s widget[%d] x1=%d < 0"):format(label, idx, r.x1))
			check(r.y1 >= 0, ("%s widget[%d] y1=%d < 0"):format(label, idx, r.y1))
			check(r.x2 <= d.iw, ("%s widget[%d] x2=%d > iw=%d"):format(label, idx, r.x2, d.iw))
			check(r.y2 <= d.ih, ("%s widget[%d] y2=%d > ih=%d"):format(label, idx, r.y2, d.ih))
			rects[#rects + 1] = r
		end
		for i = 1, #rects do
			for j = i + 1, #rects do
				local a, b = rects[i], rects[j]
				local disjoint = (a.x2 <= b.x1) or (b.x2 <= a.x1) or (a.y2 <= b.y1) or (b.y2 <= a.y1)
				check(disjoint, ("%s widgets[%d] (%d,%d,%d,%d) and [%d] (%d,%d,%d,%d) overlap"):format(
					label, i, a.x1, a.y1, a.x2, a.y2, j, b.x1, b.y1, b.x2, b.y2))
			end
		end
	end

	local cases = {
		{ name = "Pixel 8a single", sw = 1714, sh = 771, many = false },
		{ name = "Compact 800x480 many", sw = 800, sh = 480, many = true },
		{ name = "Narrow 320x240 many", sw = 320, sh = 240, many = true },
		{ name = "Ultra-narrow 160x240 single", sw = 160, sh = 240, many = false },
		{ name = "Extreme 160x200 many", sw = 160, sh = 200, many = true },
	}
	for _, c in ipairs(cases) do
		_G.game.w = c.sw
		_G.game.h = c.sh
		_G.game.dialogs = c.many and { { __CLASSNAME = "engine.dialogs.ShowErrorStack" } } or {}
		_G.util = {
			isMobileUI = function() return true end,
			getHudSafeArea = function() return { x = 0, y = 0, w = c.sw, h = c.sh } end,
		}
		local d = ShowErrorStack.new({ "Lua Error: test stack trace line 1" })
		check(d._has_exit_bind == true, c.name .. ": EXIT must be bound before layout")
		local iw_before, ih_before = d.iw, d.ih
		-- Simulate registerDialog() invoking reclampToSafeArea() under unchanged safe area
		d:reclampToSafeArea()
		check(d.iw == iw_before and d.ih == ih_before,
			c.name .. ": registerDialog reclamp must not unexpectedly shrink dialog")
		check(d.w <= c.sw and d.h <= c.sh, c.name .. ": dialog must fit within safe area")
		if d._errmsg then
			check(d._errmsg.w <= d.iw, c.name .. ": errmsg.w must be <= iw")
		end
		if d._errzone then
			check(d._errzone.w <= d.iw, c.name .. ": errzone.w must be <= iw")
			check(d._errzone.scrollbar == true, c.name .. ": errzone must enable scrollbar on mobile")
		end
		check(d.what.w <= d.iw, c.name .. ": what.w (" .. tostring(d.what.w) .. ") must be <= iw (" .. tostring(d.iw) .. ")")
		if d._path_zone then
			check(d._path_zone.w <= d.iw, c.name .. ": path_zone.w must be <= iw")
		end
		check(d._setup_args[2] == false, c.name .. ": setupUI resize_h must be false on mobile")
		if c.many and c.sh >= 240 then
			check(#d._mobile_buttons == 3, c.name .. ": Close All button must be included when many_errs fits")
		end
		local has_close = false
		for _, entry in ipairs(d._loaded_uis) do
			if entry.ui and entry.ui.text == "Close" then has_close = true end
		end
		check(has_close, c.name .. ": Close button must always remain visible")
		if c.sw == 160 then
			check(d._mobile_button_rows >= 2, c.name .. ": buttons must wrap to >=2 rows when single row exceeds iw")
		end
		assert_all_widgets_in_bounds_and_disjoint(d, c.name)
	end

	-- Dynamic safe area shrink: 1714x771 -> 320x240 -> 160x200 while preserving same self.what instance & text
	local cur_sw, cur_sh = 1714, 771
	_G.game.w, _G.game.h = cur_sw, cur_sh
	_G.game.dialogs = { { __CLASSNAME = "engine.dialogs.ShowErrorStack" } }
	_G.util = {
		isMobileUI = function() return true end,
		getHudSafeArea = function() return { x = 0, y = 0, w = cur_sw, h = cur_sh } end,
	}
	local dyn = ShowErrorStack.new({ "Lua Error: dynamic shrink test" })
	local orig_what = dyn.what
	orig_what.text = "died in Trollmire"
	assert_all_widgets_in_bounds_and_disjoint(dyn, "Dynamic initial 1714x771")

	cur_sw, cur_sh = 320, 240
	_G.game.w, _G.game.h = cur_sw, cur_sh
	dyn:reclampToSafeArea()
	check(dyn.what == orig_what, "Dynamic 320x240 must reuse exact self.what instance (M25)")
	check(dyn.what.text == "died in Trollmire", "Dynamic 320x240 must preserve user input text")
	assert_all_widgets_in_bounds_and_disjoint(dyn, "Dynamic shrunk 320x240")

	-- Simulate MobileInputBar updating orig_what.text before another shrink
	orig_what.text = "died in Trollmire L3"
	cur_sw, cur_sh = 160, 200
	_G.game.w, _G.game.h = cur_sw, cur_sh
	dyn:reclampToSafeArea()
	check(dyn.what == orig_what, "Dynamic 160x200 must reuse exact self.what instance (M25)")
	check(dyn.what.text == "died in Trollmire L3", "Dynamic 160x200 must retain MobileInputBar text")
	check(dyn.what.title == "" and dyn.what.title_w == 0 and dyn.what.w <= dyn.iw,
		"Dynamic 160x200 must invalidate WithTitle cache and fit textbox within iw (M27)")
	check(dyn._mobile_button_rows >= 2, "Dynamic 160x200 must wrap buttons into multiple rows")
	assert_all_widgets_in_bounds_and_disjoint(dyn, "Dynamic shrunk 160x200")

	-- Re-expand back to wide screen: title must be restored cleanly (N249)
	cur_sw, cur_sh = 1714, 771
	_G.game.w, _G.game.h = cur_sw, cur_sh
	dyn:reclampToSafeArea()
	check(dyn.what == orig_what, "Dynamic re-expand 1714x771 must keep same self.what instance")
	check(dyn.what.title ~= "" and dyn.what.title_w > 0 and dyn.what.w <= dyn.iw,
		"Dynamic re-expand 1714x771 must restore title and recompute title_w (N249)")
	check(dyn.what.text == "died in Trollmire L3", "Dynamic re-expand must keep user text")
	assert_all_widgets_in_bounds_and_disjoint(dyn, "Dynamic re-expanded 1714x771")
end

-- =========================================================================
-- Test 5: PlayerProfile.applyAllUnlocked excludes unfinished construct race
-- =========================================================================
do
	package.loaded["socket.http"] = {}
	package.loaded["socket.url"] = {}
	package.loaded["ltn12"] = {}
	package.loaded["sha1"] = { sha1 = function(s) return s end }
	package.loaded["Json2"] = {}
	package.loaded["engine.UserChat"] = { new = function() return {} end }
	package.loaded["engine.Module"] = {}
	package.loaded["engine.dialogs.ShowErrorStack"] = package.loaded["engine.dialogs.ShowErrorStack"] or {}
	local PlayerProfile = require "engine.PlayerProfile"

	local ab = {}
	PlayerProfile.applyAllUnlocked(ab)
	check(ab.construct == nil, "allow_build.construct must be nil under applyAllUnlocked")
	check(ab.construct_runic_golem == nil, "allow_build.construct_runic_golem must be nil under applyAllUnlocked")
	check(ab.undead == true, "allow_build.undead must remain true")
	check(ab.adventurer == true, "allow_build.adventurer must remain true")
	check(ab.difficulty_insane == true, "allow_build.difficulty_insane must remain true")
	check(next(ab) == nil, "applyAllUnlocked must not pollute serialized table keys")

	-- Real construct.lua descriptor locked() evaluation
	local captured = {}
	local mobile_offline_flag = true
	local active_ab = ab
	local env = setmetatable({
		profile = { mod = { allow_build = active_ab } },
		util = { isOfflineBuild = function() return mobile_offline_flag end },
		_t = _G._t,
		ActorTalents = { T_MANA_POOL = "T_MANA_POOL", T_STAMINA_POOL = "T_STAMINA_POOL", T_GLOBAL_CD = "T_GLOBAL_CD" },
		resolvers = setmetatable({}, { __index = function() return function() return {} end end }),
		colors = setmetatable({}, { __index = function() return {} end }),
		newBirthDescriptor = function(def) captured[def.name] = def end,
	}, { __index = _G })
	local chunk = assert(loadfile("game/modules/tome/data/birth/races/construct.lua"))
	setfenv(chunk, env)
	chunk()
	check(captured["Construct"] and captured["Construct"].locked() == "hide",
		"Construct race locked() must return 'hide' under applyAllUnlocked")
	check(captured["Runic Golem"] and captured["Runic Golem"].locked() == "hide",
		"Runic Golem subrace locked() must return 'hide' under applyAllUnlocked")

	-- Legacy profile explicitly has construct=true / construct_runic_golem=true (N247)
	env.profile.mod.allow_build = { construct = true, construct_runic_golem = true }
	mobile_offline_flag = true
	check(captured["Construct"].locked() == "hide",
		"Construct must stay hidden on mobile offline even if legacy profile set construct=true")
	check(captured["Runic Golem"].locked() == "hide",
		"Runic Golem must stay hidden on mobile offline even if legacy profile set construct_runic_golem=true")

	mobile_offline_flag = false
	check(captured["Construct"].locked() == true,
		"Construct must remain unlocked on PC desktop if profile explicitly enabled construct=true")
	check(captured["Runic Golem"].locked() == true,
		"Runic Golem must remain unlocked on PC desktop if profile explicitly enabled construct_runic_golem=true")
end

print(("mobile_offline_uc_ext_44_test: ALL %d CHECKS PASSED"):format(passed))
