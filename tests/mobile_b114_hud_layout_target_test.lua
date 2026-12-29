-- Batch 114: party target confirmation and mobile HUD layout.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
_G._t = function(s) return s end
_G.config = { settings = { mobile_ui = true, locale = "en_US" } }
_G.util = {
	isMobileUI = function() return true end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(v) return math.floor(v + 0.5) end,
}
_G.core = {}
local class = require "engine.class"
for _, name in ipairs {
	"engine.ui.Base", "engine.ui.Dialog", "engine.HotkeysIconsDisplay", "engine.Shader",
	"engine.dialogs.GetQuantity", "mod.dialogs.PartyOrder", "mod.dialogs.PartyRewardSelector",
	"engine.KeyBind",
} do package.loaded[name] = {} end
for _, name in ipairs {
	"mod.class.uiset.Minimalist", "engine.Entity", "mod.class.interface.PartyIngredients", "mod.class.interface.PartyLore",
} do
	local base = {}
	class.make(base)
	package.loaded[name] = base
end
_G.engine = {}
engine.Entity = package.loaded["engine.Entity"]
engine.Map = { ACTOR = 2, TERRAIN = 1, OBJECT = 3 }
package.loaded["engine.Map"] = engine.Map
local Mobile = require "class.uiset.Mobile"

do
	local Party = require "class.Party"
	local Target = require "engine.Target"
	local GameTargeting = require "engine.interface.GameTargeting"
	local ui = setmetatable({}, { __index = Mobile })
	local player = { name = "Player", x = 2, y = 4, esp_all = 1, can_see_cache = {}, reactionToward = function(_, e) return e == game.player and 1 or -1 end }
	local near = { x = 5, y = 4, __is_actor = true, name = "Nearby" }
	local far = { x = 27, y = 4, __is_actor = true, name = "Tracked" }
	local hidden = { x = 12, y = 4, __is_actor = true, name = "Hidden" }
	local seen = 0.6
	local map = setmetatable({
		w = 50, h = 50,
		seens = function(x, y) return x == near.x or (x == far.x and seen) end,
		getMouseTile = function(_, x, y) return x, y end,
		isBound = function(_, x, y) return x >= 0 and x < 50 and y >= 0 and y < 50 end,
	}, { __call = function(_, x, y, layer)
		if layer == engine.Map.ACTOR and y == 4 then return x == near.x and near or x == far.x and far or nil end
	end })
	local key = {}
	local target = setmetatable({ target = {} }, { __index = Target })
	game = { uiset = ui, player = player, level = { map = map, entities = { near, hidden, far } },
		target = target, targetmode_key = key, key = key, logPlayer = function() end }
	local pet = { ai_state = {}, getName = function() return { capitalize = function() return "Minion" end } end,
		setTarget = function(self, e) self.assigned = assert(e) end }
	local party = { members = { [pet] = {} }, canOrder = function() return true end }
	local loggedActor, loggedAnchor
	function player:logCombat(act) loggedActor = assert(act) end
	function game.logPlayer(_, _, _, anchor) loggedAnchor = anchor end
	function player:getTarget(tt)
		assert(tt.type == "hit" and tt.range == 10)
		target.target_type = tt
		game.target_co = coroutine.running()
		return coroutine.yield()
	end
	function key:triggerVirtual(action)
		assert(action == "ACCEPT")
		local t = target.target
		assert(coroutine.resume(game.target_co, t.x, t.y, t.entity))
	end
	Party.giveOrder(party, pet, "target")
	ui._last_combat_target = far
	assert(ui:selectMobileInitialTarget(game) and target.target.entity == far, "tracked enemy belongs to first tier")
	assert(ui:cycleTarget(-1) and target.target.entity == near)
	assert(ui:cycleTarget(1) and target.target.entity == far)
	local info = Mobile.evaluateTarget(player, game.level, target)
	assert(info.entity == far and info.valid and not info.warning_text and ui:canConfirmMobileTarget())
	assert(ui:cycleTarget(1) and target.target.entity == near)
	assert(GameTargeting.targetMouse(game, "left", far.x, far.y, nil, nil, "button"))
	assert(target.target.entity == far and not pet.assigned)
	assert(GameTargeting.targetMouse(game, "left", far.x, far.y, nil, nil, "button"))
	assert(pet.assigned == far)
	Party.giveOrder(party, pet, "anchor")
	assert(target.target_type.nowarning and ui:canConfirmMobileTarget())
	key:triggerVirtual("ACCEPT")
	assert(pet.ai_state.tactic_leash_anchor == far)
	target:setSpot(-1, 4)
	assert(not ui:canConfirmMobileTarget(), "orders must respect map bounds")
	target:setSpot(far.x, far.y)
	target.target_type.range = 0
	assert(ui:canConfirmMobileTarget(), "Player:getTarget enforces encasement after submission")
	assert(ui:selectMobileInitialTarget(game) and target.target.entity == player and not ui:cycleTarget(1))

	-- Party must validate the raw actor even when the HUD permits submission.
	local function probe(order, visible)
		pet.assigned, pet.ai_state.tactic_leash_anchor, loggedActor, loggedAnchor = nil, nil, nil, nil
		Party.giveOrder(party, pet, order)
		assert(target.target_type.mobile_allow_out_of_range)
		target:setSpot(far.x, far.y)
		assert(target.target.entity == far)
		local preview = Mobile.evaluateTarget(player, game.level, target)
		assert(preview.valid and ui:canConfirmMobileTarget())
		assert(not (preview.warning_text or ""):find("OUT OF RANGE", 1, true))
		if not visible then
			assert(not preview.entity and not preview.summary:find(far.name, 1, true))
		end
		key:triggerVirtual("ACCEPT")
		if order == "target" then
			assert(pet.assigned == (visible and far or nil) and loggedActor == pet.assigned)
		else
			local anchor = pet.ai_state.tactic_leash_anchor
			if visible then
				assert(anchor == far and loggedAnchor == far.name)
			else
				assert(anchor ~= far and anchor.x == far.x and anchor.y == far.y)
				assert(anchor.name == "that location" and loggedAnchor == anchor.name)
			end
		end
	end
	for _, distance in ipairs({15, 25}) do
		far.x = player.x + distance
		for _, order in ipairs({"target", "anchor"}) do
			seen, player.can_see_cache[far] = 0.6, nil
			probe(order, true)
			seen = false
			probe(order, false)
			seen, player.can_see_cache[far] = 1, {["nil/nil"] = {false}}
			probe(order, false)

			-- A visible preview can go stale before the coroutine resumes.
			seen, player.can_see_cache[far] = 0.6, nil
			Party.giveOrder(party, pet, order)
			target:setSpot(far.x, far.y)
			assert(ui:canConfirmMobileTarget())
			seen = false
			key:triggerVirtual("ACCEPT")
			assert(not pet.assigned and not loggedActor)
			if order == "anchor" then assert(pet.ai_state.tactic_leash_anchor.name == "that location") end

			Party.giveOrder(party, pet, order)
			target.target_type.range = 0
			assert(ui:selectMobileInitialTarget(game) and ui:canConfirmMobileTarget())
			key:triggerVirtual("ACCEPT")
			if order == "target" then assert(pet.assigned == player)
			else assert(pet.ai_state.tactic_leash_anchor == player) end
		end
	end

	-- The player's own identity is known even if the tile is unseen.
	Party.giveOrder(party, pet, "target")
	target.target = {x=player.x, y=player.y, entity=player}
	assert(not map.seens(player.x, player.y) and ui:canConfirmMobileTarget())
	key:triggerVirtual("ACCEPT")
	assert(pet.assigned == player)

	-- Desktop uses the engine's original actor result regardless of mobile visibility.
	util.isMobileUI = function() return false end
	Party.giveOrder(party, pet, "target")
	target:setSpot(far.x, far.y)
	key:triggerVirtual("ACCEPT")
	assert(pet.assigned == far)
	util.isMobileUI = function() return true end

	-- An ordinary vanilla or addon hit request needs no opt-in flag.
	far.x, seen, player.can_see_cache[far] = player.x + 15, 0.6, nil
	local accepted
	local co = coroutine.create(function()
		accepted = {player:getTarget({type="hit", range=10})}
	end)
	assert(coroutine.resume(co))
	target:setSpot(far.x, far.y)
	info = Mobile.evaluateTarget(player, game.level, target)
	assert(info.valid and info.warning_text:find("[OUT OF RANGE]", 1, true) and ui:canConfirmMobileTarget())
	key:triggerVirtual("ACCEPT")
	assert(accepted[1] == far.x and accepted[2] == far.y and accepted[3] == far)
	assert(ui:selectMobileInitialTarget(game) and target.target.entity == near)
end

util.bound = function(v, lo, hi) return math.max(lo, math.min(v, hi)) end
local function overlap(a, b)
	return a and b and a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local settings = config.settings
game = { player = { x = 4, y = 4, sustain_talents = {} }, level = {} }
do
	local saved
	function game:saveSettings(name, data)
		assert(name == "mobile_settings")
		saved = {}
		setfenv(assert(loadstring(data)), saved)()
		return true
	end
	for _, valid in ipairs({false, true}) do
		settings.mobile_hud_handedness = valid and "left" or "invalid"
		settings.mobile_hud_zra_anchor = valid and "top_right" or {}
		settings.mobile_hud_context_anchor = valid and "map_bottom_center" or false
		settings.mobile_map_tap_mode_migrated_v2 = nil
		Mobile.migrateMapTapModeOnce()
		assert(saved.mobile_hud_handedness == (valid and "left" or "right"))
		assert(saved.mobile_hud_zra_anchor == (valid and "top_right" or "auto"))
		assert(saved.mobile_hud_context_anchor == (valid and "map_bottom_center" or "auto"))
	end
end

local safe = {x=17, y=9, w=1280, h=720}
do
	settings.mobile_hud_handedness, settings.mobile_hud_context_anchor = "right", "auto"
	local L = Mobile.computeLayout(safe, {hud_layout="sidebar"})
	local ui = setmetatable({layout=L, places=L.places}, {__index=Mobile})
	local bottom = L.player_card.y + L.player_card.h
	ui:_syncLeftRailVerticalLayout(L, bottom)
	local log = L.places.gamelog
	local y, h = log.y, log.h
	ui.logdisplay = {resize=function() error("Context change resized the log") end}
	local actions = {{id="pickup", label="Pick Up"}, {id="enter", label="Enter"},
		{id="recenter", label="Recenter"}, {id="town_stores", label="Stores"}}
	for _, count in ipairs({0, 1, 2, 3, 4, 1, 0}) do
		local row = ui:_placeContextPills({unpack(actions, 1, count)})
		ui:_syncLeftRailVerticalLayout(L, bottom)
		assert(log.h == h and log.y == y and log.y + h == L.bl_rect.y - L.gap)
		assert(#row == math.min(2, count))
		if count > 0 then
			assert(row[1].x + row[1].w == L.map_rect.x + L.map_rect.w - 8 and row[1].h >= 44)
		end
		if count >= 2 then assert(row[2].x + row[2].w + 6 == row[1].x and row[2].y == row[1].y) end
		if count > 2 then assert(row[1].id == "recenter" and row[2].label == "More("..(count-1)..")") end
	end
	local tile = Mobile.layoutContextPills(actions, L.pill_bounds)[1]
	local alt = Mobile.layoutContextPills(actions, L.pill_bounds, {}, tile)
	assert(#alt == 2 and not overlap(alt[1], tile) and not overlap(alt[2], tile))
	assert(#Mobile.layoutContextPills(actions, L.pill_bounds, {L.map_rect}) == 0)
	settings.mobile_hud_context_anchor = "map_bottom_left"
	assert(Mobile.layoutContextPills(actions, L.pill_bounds)[1].x == L.map_rect.x + 8)
end

for _, screen in ipairs({safe, {x=8,y=14,w=640,h=360}, {x=0,y=0,w=1024,h=768}}) do
	for _, mode in ipairs({"sidebar", "floating"}) do
		for _, hand in ipairs({"left", "right"}) do
			settings.mobile_hud_handedness = hand
			settings.mobile_hotbar_layout = "max"
			for _, anchor in ipairs({"auto", "top_left", "top_right", "bottom_left", "bottom_right"}) do
				settings.mobile_hud_zra_anchor = anchor
				local L = Mobile.computeLayout(screen, {hud_layout=mode})
				local context = table.concat({screen.w,mode,hand,anchor}, " ")
				assert((L.hotkeys.x < L.dpad.x) == (hand == "left"), context)
				assert(L.prev_btn.x < L.next_btn.x and settings.mobile_hotbar_layout == "max", context)
				if L.is_sidebar then
					assert(L.map_rect.x == screen.x + L.left_rail.w and L.map_rect.x + L.map_rect.w == L.right_rail.x)
					assert(L.places.gamelog.x == L.player_card.x)
				end
				local auto = "bottom_" .. (L.is_sidebar and hand or (hand == "left" and "right" or "left"))
				assert(L.effective_zra_anchor == auto or (anchor ~= "auto" and L.effective_zra_anchor == anchor), context)
				local keys = {L.z_btn, L.r_btn, L.autofight_btn}
				for i, key in ipairs(keys) do
					assert(key.w >= 40 and key.h >= 40 and key.x >= screen.x and key.y >= screen.y
						and key.x + key.w <= screen.x + screen.w and key.y + key.h <= screen.y + screen.h, context)
					for j = 1, i - 1 do assert(not overlap(keys[j], key), context) end
					for _, name in ipairs({"player_card","levelup_btn","minimap_rect","hotkeys","dpad","prev_btn","next_btn","map_btn","menu_btn","bag_btn","skills_btn"}) do
						assert(not overlap(key, L[name]), context.." "..name)
					end
					for _, name in ipairs({"cancel_btn","prev_btn","next_btn","cast_btn","info_rect"}) do
						assert(not overlap(key, L.targeting[name]), context.." targeting "..name)
					end
				end
			end
		end
	end
end

do
	settings.mobile_hud_handedness = "left"
	local L = Mobile.computeLayout({x=0,y=0,w=640,h=360}, {hud_layout="floating"})
	local ui = setmetatable({layout=L, places=L.places}, {__index=Mobile})
	local base = package.loaded["mod.class.uiset.Minimalist"]
	local party, log = L.places.party, L.places.gamelog
	local checked
	base.displayParty = function(self, scale, bx, by)
		assert(by + self._party_max_local_y * scale <= log.y - L.gap + 0.01)
		checked = true
	end
	ui:displayParty(party.scale, party.x, party.y)
	assert(checked and not ui._party_max_local_y)
	base.displayParty = nil
end

do
	local Mouse = require "engine.Mouse"
	local touch = require "engine.TouchManager"
	local mouse = Mouse.new()
	local terrain, item, calls, popup, phase = {}, {}, {}, nil, nil
	local map = setmetatable({
		mx=20, my=20, w=50, h=50, viewport={mwidth=12,mheight=8},
		getObject=function() return item end, checkEntity=function() return 1 end,
	}, {__call=function() return terrain end})
	game.mouse, game.level.map = mouse, map
	game.key = {triggerVirtual=function(_, action) calls[#calls+1] = action end}
	package.loaded["engine.ui.Dialog"].listPopup = function(_, title, prompt, list, w, h, accept, select)
		assert(not select or type(select) == "function")
		popup = {list=list, accept=accept}
	end
	settings.mobile_hud_context_anchor = "auto"
	local ui = setmetatable({
		layout=Mobile.computeLayout(safe, {hud_layout="sidebar"}), _map_panned=true,
		_mobile_zone_names={}, _btn_pressed={}, _btn_held={},
		getSmartMapAlertState=function() return true end,
		onPlaymapTouchDrag=function(_, x, y, dx, dy, event) phase = event end,
	}, {__index=Mobile})
	game.uiset = ui
	mouse:registerZone(0,0,1300,740,function() end,nil,"playmap")
	local function refresh()
		local actions = Mobile.getContextPills(game.player, game.level, {map_panned=true, alert_active=true})
		ui:_placeContextPills(actions)
		ui:syncMobileZones(mouse)
		return mouse:getZone("mobile_pill_more")
	end
	local more = assert(refresh())
	assert(refresh().capture_key == more.capture_key)
	local function click(zone)
		zone.fct("left", 0, 0, 0, 0, 1, 1, "button")
	end
	click(more)
	assert(popup and #popup.list == 2)
	popup.accept(popup.list[1])
	assert(calls[1] == "PICKUP_FLOOR")
	game.level = {map=map}
	popup.accept(popup.list[2])
	assert(#calls == 1)
	local next_more = refresh()
	assert(next_more.capture_key ~= more.capture_key)
	popup, terrain = nil, {}
	click(next_more)
	assert(not popup)
	more = refresh()
	game.target, game.targetmode_key = {}, game.key
	click(more)
	assert(not popup)
	game.target, game.targetmode_key = nil, nil
	local x, y = more.x1 + 10, more.y1 + 10
	touch:reset()
	core.mouse = {setTouchMouseEvents=function() return true end}
	touch:onMouseHandlerChanged(mouse)
	local function finger(px, dx, up, time)
		touch:onTouch(mouse, 1, px, y, dx, 0, up and 0 or 1, up, false, 0, time)
	end
	finger(x, 0, false, 100)
	item = {}
	assert(refresh().capture_key ~= more.capture_key)
	finger(x, 0, true, 150)
	assert(not popup)
	finger(640, 0, false, 200)
	touch:onTouchMotion(mouse, 1, x, y, x - 640, 0, 1, 0, 240)
	finger(x, 0, true, 280)
	assert(phase == "end" and not popup, "map drag crossing a pill stays captured")
	local held = refresh()
	held.on_press(true)
	ui:resetPlaces()
	assert(not ui._btn_held.mobile_pill_more and not mouse:getZone("mobile_pill_more"))
	click(held)
	assert(not popup)
	ui.layout.pill_bounds.area = {x=0,y=0,w=32,h=32}
	assert(not refresh())
	local pickup
	for _, entry in ipairs(ui:getMainMenuItems()) do
		if entry.key == "mobile_context_pickup" then pickup = entry[2] end
	end
	assert(pickup)()
	assert(#calls == 2 and calls[2] == "PICKUP_FLOOR")
	ui:_placeContextPills({})
	ui:syncMobileZones(mouse)
	assert(not mouse:getZone("mobile_pill_more") and not mouse:getZone("mobile_pill_recenter"))
end
print("Batch 114 HUD and targeting tests passed")
