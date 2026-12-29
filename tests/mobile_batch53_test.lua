-- Batch 53 regression tests:
-- 1. Zone:getLevel xpcall guarantees popup:done() on newLevel() error;
--    engine.Game:tick() clears leaked core.wait hooks on Lua error.
-- 2. Starter equipment with o.no_drop = true is droppable and directly
--    transmutable ("立即转化"), while plot / __tagged / no_transmo / cost==0
--    stay blocked per vanilla rules.

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path

local function assert_eq(a, b, msg)
	if a ~= b then error("ASSERT EQ FAIL (" .. tostring(msg) .. "): got " .. tostring(a) .. ", expected " .. tostring(b), 2) end
end
local function assert_true(v, msg)
	if not v then error("ASSERT FAIL: " .. tostring(msg), 2) end
end
local function assert_false(v, msg)
	if v then error("ASSERT FALSE FAIL: " .. tostring(msg), 2) end
end

_G._t = function(s) return s end
_G.forceprint = function() end
_G.config = { settings = { mobile_ui = true, locale = "zh_hans" } }
_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return true end,
	isAndroid = function() return true end,
	uuid = function() return "u-1" end,
}

-- ============================================================================
-- 1. Zone:getLevel cleans up waiter popup on error
-- ============================================================================
do
	local popup_done_calls = 0
	local fake_dialog = {
		simpleWaiterTip = function()
			return { done = function() popup_done_calls = popup_done_calls + 1 end }
		end,
	}
	package.loaded["engine.ui.Dialog"] = fake_dialog
	_G.class = require("engine.class")
	package.loaded["engine.Astar"] = {}
	package.loaded["engine.Level"] = {}
	package.loaded["engine.Map"] = {}
	package.loaded["engine.Entity"] = {}
	package.loaded["engine.Object"] = {}
	package.loaded["engine.Actor"] = {}
	package.loaded["engine.Trap"] = {}
	package.loaded["engine.Grid"] = {}
	package.loaded["engine.Savefile"] = {}
	package.loaded["engine.NameGenerator"] = {}
	package.loaded["engine.NameGenerator2"] = {}
	package.loaded["engine.Particles"] = {}
	_G.core = {
		display = { forceRedraw = function() end, getModesList = function() return {} end },
		game = { checkError = function() return nil end },
		wait = {
			_depth = 0,
			_disable_calls = 0,
			_last_force_all = nil,
			isWaiting = function() return _G.core.wait._depth > 0 end,
			disable = function(force_all)
				_G.core.wait._disable_calls = _G.core.wait._disable_calls + 1
				_G.core.wait._last_force_all = force_all
				if force_all then
					_G.core.wait._depth = 0
				elseif _G.core.wait._depth > 0 then
					_G.core.wait._depth = _G.core.wait._depth - 1
				end
			end,
		},
	}

	local Zone = require("engine.Zone")
	local z = setmetatable({
		short_name = "test-zone",
		levels = {},
		getLoadTips = function() return "tip" end,
		getLevelData = function() return {} end,
		newLevel = function()
			error("simulated wild infusion crash")
		end,
	}, { __index = Zone })

	local ok, err = pcall(function()
		z:getLevel({ zone = z, level = nil }, 1, nil, true)
	end)
	assert_false(ok, "Zone:getLevel must still propagate newLevel error")
	assert_true(tostring(err):find("simulated wild infusion crash", 1, true) ~= nil, "original error message preserved: " .. tostring(err))
	assert_eq(popup_done_calls, 1, "Zone:getLevel must call popup:done() on error")
end

-- ============================================================================
-- 2. engine.Game:tick() clears leaked core.wait depth before ShowErrorStack
-- ============================================================================
do
	local registered = {}
	package.loaded["engine.dialogs.ShowErrorStack"] = {
		new = function(errs) return { _is_err_dlg = true, errs = errs } end,
	}
	package.loaded["engine.Key"] = {}
	package.loaded["engine.Mouse"] = {}
	package.loaded["engine.Target"] = {}
	package.loaded["engine.SavefilePipe"] = {}
	package.loaded["engine.LogDisplay"] = {}
	package.loaded["engine.Tooltip"] = {}
	package.loaded["engine.Particles"] = {}
	package.loaded["engine.Shader"] = { cleanup = function() end }
	package.loaded["engine.DebugConsole"] = {}
	package.loaded["config"] = _G.config
	package.loaded["tween"] = {}
	package.loaded["engine.ui.Base"] = {}

	local Game = require("engine.Game")
	-- Depth > 16 proves single core.wait.disable(true) clears arbitrary nesting in one call
	_G.core.wait._depth = 20
	_G.core.wait._disable_calls = 0
	_G.core.wait._last_force_all = nil
	_G.core.game.checkError = function() return "Lua Error: test crash" end
	local g = setmetatable({
		turn = 1,
		dialogs = {},
		__coroutines = {},
		__timed_effects = {},
		cleanup = function() end,
		registerDialog = function(self, d) registered[#registered + 1] = d end,
	}, { __index = Game })
	g:tick()
	assert_eq(_G.core.wait._depth, 0, "Game:tick must unwind nested (>16) core.wait depth on error")
	assert_eq(_G.core.wait._disable_calls, 1, "Game:tick clears core.wait in a single disable(true) call")
	assert_true(_G.core.wait._last_force_all == true, "Game:tick passes force_all=true to core.wait.disable")
	assert_false(_G.core.wait.isWaiting(), "core.wait.isWaiting() must be false after error cleanup")
	assert_eq(#registered, 1, "ShowErrorStack registered")
	assert_true(registered[1]._is_err_dlg, "registered dialog is ShowErrorStack")

	-- Also verify engine.Game:onExit() silences music & core.sound BEFORE core.game.exit_engine()
	local exit_events = {}
	_G.core.sound = { enable = function(v) exit_events[#exit_events + 1] = "sound:" .. tostring(v) end }
	_G.core.game.exit_engine = function() exit_events[#exit_events + 1] = "exit_engine" end
	local g_exit = setmetatable({
		playAndStopMusic = function() exit_events[#exit_events + 1] = "stop_music" end,
	}, { __index = Game })
	g_exit:onExit()
	assert_eq(exit_events[1], "stop_music", "engine.Game:onExit stops music first")
	assert_eq(exit_events[2], "sound:false", "engine.Game:onExit mutes core.sound before exit")
	assert_eq(exit_events[3], "exit_engine", "engine.Game:onExit exits engine after silencing audio")
end

-- ============================================================================
-- 3. Starter no_drop equipment: droppable + direct "立即转化" (no "移入转化箱")
-- ============================================================================
do
	package.loaded["mod.dialogs.ShowEquipInven"] = nil
	package.loaded["engine.ui.Dialog"] = setmetatable({}, { __index = function() return function() end end })
	package.loaded["engine.ui.EquipDoll"] = {}
	package.loaded["engine.ui.Inventory"] = {}
	package.loaded["engine.ui.Button"] = {}
	package.loaded["engine.ui.Separator"] = {}
	package.loaded["engine.ui.Textzone"] = {}
	package.loaded["engine.ui.Image"] = {}
	package.loaded["engine.ui.Empty"] = {}
	package.loaded["engine.ui.Checkbox"] = {}
	package.loaded["engine.dialogs.GetQuantity"] = {}
	package.loaded["engine.dialogs.GetText"] = {}
	package.loaded["mod.dialogs.UseItemDialog"] = {}

	local ShowEquipInven = require("dialogs.ShowEquipInven")

	-- Real Actor:transmoFilter contract from game/modules/tome/class/Actor.lua:8148
	local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
	local transmo_fn_src = assert(actor_src:match("(function _M:transmoFilter%(o%).-\n)"),
		"extract real Actor:transmoFilter")
	local actor_env = { _M = {} }
	setfenv(assert(loadstring(transmo_fn_src, "Actor:transmoFilter")), actor_env)()
	local real_transmoFilter = assert(actor_env._M.transmoFilter)

	local bag = { worn = false, name = "INVEN" }
	local actor = {
		INVEN_INVEN = 1,
		getInven = function(_, id) return (id == 1 or id == "MAINHAND") and bag or nil end,
		attr = function(_, k) return k == "has_transmo" and 1 or nil end,
		transmoFilter = real_transmoFilter,
	}

	local starter_sword = {
		name = "Iron Longsword",
		no_drop = true,
		cost = 10,
		getPrice = function(self) return self.cost end,
		check = function() return nil end,
		wornInven = function() return "MAINHAND" end,
	}
	local quest_item = { name = "Quest Relic", quest = true, cost = 10, getPrice = function(self) return self.cost end }
	local plot_item = { name = "Orb of Many Ways", plot = true, cost = 10, getPrice = function(self) return self.cost end }
	local tagged_item = { name = "Fav Sword", __tagged = "fav", cost = 10, getPrice = function(self) return self.cost end }
	local no_transmo_item = { name = "Special", no_transmo = true, cost = 10, getPrice = function(self) return self.cost end }
	local zero_price_item = { name = "Starter Junk", no_drop = true, cost = 0, getPrice = function(self) return self.cost end }

	-- canTransmoMobileObject with real Actor:transmoFilter
	assert_true(ShowEquipInven.canTransmoMobileObject(actor, starter_sword, bag, false),
		"starter no_drop item with getPrice()>0 must be transmutable")
	assert_false(ShowEquipInven.canTransmoMobileObject(actor, quest_item, bag, false),
		"quest item must be rejected by real Actor:transmoFilter")
	assert_false(ShowEquipInven.canTransmoMobileObject(actor, plot_item, bag, false),
		"plot item must not be transmutable")
	assert_false(ShowEquipInven.canTransmoMobileObject(actor, tagged_item, bag, false),
		"tagged item must not be transmutable")
	assert_false(ShowEquipInven.canTransmoMobileObject(actor, no_transmo_item, bag, false),
		"no_transmo item must not be transmutable")
	assert_false(ShowEquipInven.canTransmoMobileObject(actor, zero_price_item, bag, false),
		"price==0 item rejected by real Actor:transmoFilter")

	-- Verify real Actor:doDrop allows starter no_drop while blocking plot & __tagged
	local dodrop_src = assert(actor_src:match("(function _M:doDrop%(inven, item, on_done, nb%).-\nend)\n"),
		"extract real Actor:doDrop")
	local dropped_items = {}
	local drop_logs = {}
	local drop_env = setmetatable({
		_M = {},
		_t = _G._t,
		util = _G.util,
		game = {
			zone = { wilderness = false },
			logPlayer = function(_, msg) drop_logs[#drop_logs + 1] = msg end,
			playSound = function() end,
		},
		Dialog = {},
		engine = {
			interface = {
				ActorInventory = {
					doDrop = function(_, inven, item)
						dropped_items[#dropped_items + 1] = item
						return true
					end,
				},
			},
		},
	}, { __index = _G })
	setfenv(assert(loadstring(dodrop_src, "Actor:doDrop")), drop_env)()
	local real_doDrop = assert(drop_env._M.doDrop)
	local inv_items = {
		[1] = starter_sword,
		[2] = plot_item,
		[3] = tagged_item,
	}
	for _, it in ipairs(inv_items) do
		it.getName = function(self) return self.name end
	end
	local drop_actor = {
		x = 1, y = 1,
		attr = function() return nil end,
		getInven = function() return inv_items end,
		dropFloor = function(_, inven, item)
			dropped_items[#dropped_items + 1] = item
			return inv_items[item]
		end,
		sortInven = function() end,
		playSound = function() end,
		fireTalentCheck = function() end,
		useEnergy = function() end,
	}
	real_doDrop(drop_actor, 1, 1)
	assert_eq(#dropped_items, 1, "real Actor:doDrop allows starter no_drop item")
	real_doDrop(drop_actor, 1, 2)
	assert_eq(#dropped_items, 1, "real Actor:doDrop blocks plot item")
	real_doDrop(drop_actor, 1, 3)
	assert_eq(#dropped_items, 1, "real Actor:doDrop blocks __tagged item")

	-- Minor-Nit 2: wilderness branch of Actor:doDrop (Actor.lua:7986) also drops starter no_drop
	local wild_removed = 0
	drop_env.game.zone.wilderness = true
	drop_env.Dialog.yesnoLongPopup = function(_, _, _, _, cb)
		cb(false) -- reversed convention in Actor.lua:7971: false = confirm drop on world map
	end
	drop_actor.removeObject = function() wild_removed = wild_removed + 1; return starter_sword, true end
	real_doDrop(drop_actor, 1, 1)
	assert_eq(wild_removed, 1, "real Actor:doDrop on wilderness allows dropping starter no_drop item")
	drop_env.game.zone.wilderness = false

	-- _canDropMobileItem & getMobileActionSpecs
	local dlg = setmetatable({
		equip_actor = actor,
		inven_actor = actor,
		is_mobile_picker = false,
		_isItemWorn = function(_, inv) return type(inv) == "table" and inv.worn == true end,
	}, { __index = ShowEquipInven })

	assert_true(dlg:_canDropMobileItem({ inven = bag, object = starter_sword }),
		"starter no_drop item must be droppable on mobile")
	assert_false(dlg:_canDropMobileItem({ inven = bag, object = plot_item }),
		"plot item must not be droppable")
	assert_false(dlg:_canDropMobileItem({ inven = bag, object = tagged_item }),
		"tagged item must not be droppable")
	assert_true(dlg:_canDropMobileItem({ inven = bag, object = no_transmo_item }),
		"no_transmo item remains droppable")
	assert_true(dlg:_canDropMobileItem({ inven = bag, object = zero_price_item }),
		"cost==0 starter no_drop item remains droppable")

	local specs = dlg:getMobileActionSpecs({ inven = bag, object = starter_sword })
	local has_transmo, has_totransmo, transmo_label = false, false, nil
	for _, s in ipairs(specs) do
		if s.action == "transmo" then has_transmo = true; transmo_label = s.label end
		if s.action == "totransmo" then has_totransmo = true end
	end
	assert_true(has_transmo, "starter bag item must offer direct transmo")
	assert_false(has_totransmo, "bag item must NOT offer totransmo")
	assert_eq(transmo_label, "立即转化", "direct transmo label in zh_hans must be 立即转化")
end

-- ============================================================================
-- 4. tome/class/Game.lua:onExit() mutes before saveGame(), stops music after save,
--    restores audio if save fails, and leaves audio intact on cancel or onQuit()
-- ============================================================================
do
	local tome_game_src = assert(io.open("game/modules/tome/class/Game.lua", "r")):read("*a")
	local onexit_src = assert(tome_game_src:match("\n(function _M:onExit%(%).-\nend)\n"),
		"extract tome Game:onExit")
	local onquit_src = assert(tome_game_src:match("\n(function _M:onQuit%(%).-\nend)\n"),
		"extract tome Game:onQuit")
	local seq = {}
	local pending_cb = nil
	local popup_opened = 0
	local main_menu_shown = 0
	local env = setmetatable({
		_M = {},
		_t = _G._t,
		config = { settings = { audio = { enable = true } } },
		util = { showMainMenu = function() main_menu_shown = main_menu_shown + 1 end },
		core = { sound = { enable = function(v) seq[#seq + 1] = "sound:" .. tostring(v) end } },
		savefile_pipe = { forceWait = function() seq[#seq + 1] = "forceWait" end },
		engine = { GameTurnBased = { onExit = function() seq[#seq + 1] = "base_onExit" end } },
		Dialog = {
			yesnoPopup = function(_, _, _, cb)
				popup_opened = popup_opened + 1
				pending_cb = cb
				return { _popup_id = popup_opened }
			end,
		},
	}, { __index = _G })
	setfenv(assert(loadstring(onexit_src, "tome:Game:onExit")), env)()
	setfenv(assert(loadstring(onquit_src, "tome:Game:onQuit")), env)()

	local function make_tome_game(save_fn)
		return {
			player = { dead = false, runStop = function() end, restStop = function() end },
			hasDialogUp = function() return false end,
			playAndStopMusic = function() seq[#seq + 1] = "stop_music" end,
			saveGame = save_fn or function() seq[#seq + 1] = "saveGame" end,
		}
	end

	-- 4a. Confirm exit: mute before save -> saveGame -> forceWait -> stop_music -> base_onExit
	seq = {}
	popup_opened = 0
	pending_cb = nil
	local g1 = make_tome_game()
	env._M.onExit(g1)
	assert_eq(popup_opened, 1, "onExit opens confirmation popup")
	assert_true(g1.quit_dialog ~= nil, "quit_dialog set while popup open")
	pending_cb(true)
	assert_true(g1.quit_dialog == nil, "quit_dialog cleared after confirm")
	assert_eq(seq[1], "sound:false", "tome Game:onExit mutes core.sound BEFORE saveGame")
	assert_eq(seq[2], "saveGame", "tome Game:onExit saves game while muted")
	assert_eq(seq[3], "forceWait", "tome Game:onExit waits for savefile_pipe")
	assert_eq(seq[4], "stop_music", "tome Game:onExit stops music after save succeeds")
	assert_eq(seq[5], "base_onExit", "tome Game:onExit calls engine.GameTurnBased.onExit")

	-- 4b. Cancel exit popup: popup opens, callback runs with false, audio untouched, quit_dialog cleared
	seq = {}
	popup_opened = 0
	pending_cb = nil
	local g2 = make_tome_game()
	env._M.onExit(g2)
	assert_eq(popup_opened, 1, "cancel test: popup opened")
	assert_true(g2.quit_dialog ~= nil, "cancel test: quit_dialog active")
	pending_cb(false)
	assert_true(g2.quit_dialog == nil, "cancel test: quit_dialog cleared on cancel")
	assert_eq(#seq, 0, "cancelling onExit popup must not mute audio or save")

	-- 4c. saveGame() error: restores core.sound.enable(true) without calling stop_music, clears quit_dialog
	seq = {}
	pending_cb = nil
	local g3 = make_tome_game(function() seq[#seq + 1] = "saveGame_err"; error("disk full") end)
	env._M.onExit(g3)
	local ok_e, err_e = pcall(pending_cb, true)
	assert_false(ok_e, "saveGame error must still propagate")
	assert_true(tostring(err_e):find("disk full", 1, true) ~= nil, "original saveGame error preserved")
	assert_true(g3.quit_dialog == nil, "quit_dialog cleared on save error")
	assert_eq(seq[1], "sound:false", "muted before save attempt")
	assert_eq(seq[2], "saveGame_err", "saveGame attempted")
	assert_eq(seq[3], "sound:true", "sound restored when saveGame throws (BGM preserved)")
	assert_eq(#seq, 3, "stop_music NOT called when saveGame fails")

	-- 4d. Real Game:onQuit() (return to main menu) must NOT mute or stop BGM
	seq = {}
	main_menu_shown = 0
	pending_cb = nil
	local g4 = make_tome_game()
	env._M.onQuit(g4)
	assert_true(pending_cb ~= nil, "onQuit opened confirmation popup")
	pending_cb(true)
	assert_eq(main_menu_shown, 1, "onQuit returns to main menu")
	assert_eq(seq[1], "saveGame", "onQuit saves game without muting audio")
	assert_eq(seq[2], "forceWait", "onQuit waits for save completion before returning to main menu")
	assert_eq(#seq, 2, "onQuit never calls core.sound.enable(false) or playAndStopMusic()")

	-- 4e (Minor-1): savefile_pipe:forceWait() throwing restores audio & clears quit_dialog
	seq = {}
	pending_cb = nil
	local orig_force_wait = env.savefile_pipe.forceWait
	env.savefile_pipe.forceWait = function() seq[#seq + 1] = "forceWait_err"; error("pipe broken") end
	local g5 = make_tome_game()
	env._M.onExit(g5)
	local ok_fw, err_fw = pcall(pending_cb, true)
	env.savefile_pipe.forceWait = orig_force_wait
	assert_false(ok_fw, "forceWait error must propagate")
	assert_true(tostring(err_fw):find("pipe broken", 1, true) ~= nil, "original forceWait error preserved")
	assert_true(g5.quit_dialog == nil, "quit_dialog cleared on forceWait error")
	assert_eq(seq[1], "sound:false", "muted before save")
	assert_eq(seq[2], "saveGame", "saveGame ran")
	assert_eq(seq[3], "forceWait_err", "forceWait failed")
	assert_eq(seq[4], "sound:true", "audio restored after forceWait failure")
	assert_eq(#seq, 4, "no stop_music or base_onExit after forceWait failure")

	-- 4f (Minor-1): when config.settings.audio.enable == false, save failure keeps audio disabled
	seq = {}
	pending_cb = nil
	env.config.settings.audio.enable = false
	local g6 = make_tome_game(function() seq[#seq + 1] = "saveGame_err"; error("io error") end)
	env._M.onExit(g6)
	local ok_muted, err_muted = pcall(pending_cb, true)
	env.config.settings.audio.enable = true
	assert_false(ok_muted, "save error propagates when originally muted")
	assert_true(tostring(err_muted):find("io error", 1, true) ~= nil, "original io error preserved")
	assert_true(g6.quit_dialog == nil, "quit_dialog cleared when originally muted")
	assert_eq(seq[3], "sound:false", "audio stays disabled when config.settings.audio.enable == false")
	assert_eq(#seq, 3, "no stop_music or base_onExit when muted save fails")
end

print("mobile_batch53_test: PASS")
