-- Mobile HUD geometry, live transitions and localization.
local minimap_states = {}
local Mobile, resetGame, rectsOverlap, rectInside, quads, setScale, resize =
	assert(loadfile("tests/mobile_hud_declutter_77_test.lua"))("hud_fixture")

do
	for _, scale in ipairs{1, 2} do
		setScale(scale)
		for _, visible in ipairs{true, false} do
			local safe = {x=0, y=0, w=1200*scale, h=540*scale}
			local L = Mobile.computeLayout(safe, {hud_layout="floating", dpad_visible=visible})
			for _, b in ipairs{L.z_btn, L.r_btn, L.autofight_btn} do
				assert(rectInside(b, safe) and b.h >= 42*scale)
			end
			local r, a = L.r_btn, L.autofight_btn
			assert((visible and a.y-r.y-r.h or a.x-r.x-r.w) >= 8*scale)
		end
	end
	setScale(1)
	local safe = {x=16, y=16, w=288, h=224}
	for _, visible in ipairs{true,false} do
		local L = Mobile.computeLayout(safe, {dpad_visible=visible})
		for _, k in ipairs{"menu_btn","next_btn","prev_btn","z_btn","r_btn","autofight_btn","hotkeys","player_card"} do
			assert(rectInside(L[k], safe), k)
		end
	end
end

do
	resetGame(1200,599)
	local ui = Mobile.new()
	game.uiset = ui
	for _, mode in ipairs{"auto", true, false} do
		config.settings.mobile_show_minimap = mode
		if mode == "auto" then config.settings.mobile_show_minimap = nil end
		for _, height in ipairs{599,600,599,600,599} do
			local old = game.h
			resize(1200,height)
			ui:handleResolutionChange(1200,height,1200,old)
			local hidden = mode == false or (mode == "auto" and height < 600)
			assert(ui.no_minimap == hidden and ui.layout.no_minimap == hidden)
			minimap_states[#minimap_states+1] = {height, ui.no_minimap, config.settings.mobile_show_minimap}
			assert((game.mouse:getZone("mobile_map") ~= nil) == hidden)
			if mode == "auto" then assert(config.settings.mobile_show_minimap == nil) end
		end
	end
	config.settings.mobile_show_minimap = nil

	local hk, calls = ui.layout.hotkeys, 0
	ui.sizes = {}
	ui.hotkeys_display = {display_x=hk.x, display_y=hk.y, toScreen=function(grid)
		assert(grid.display_x == 0 and grid.display_y == 0 and grid.orient == "down")
		calls = calls + 1
	end}
	local start = #quads
	ui:displayHotkeys(1,hk.x,hk.y)
	assert(calls == 1 and ui.hotkeys_display.display_x == hk.x and ui.hotkeys_display.display_y == hk.y)
	assert(#quads >= start + 2 and game.mouse:getZone("hotkeys")._mobile_guarded)
	for i = start+1, #quads do
		assert(rectInside(quads[i], {x=-3,y=-3,w=hk.w+6,h=hk.h+6}))
	end
	game.target = {active=true}
	local mr, gl = ui.layout.map_rect, ui.places.gamelog
	local minimalist = require "mod.class.uiset.Minimalist"
	local logged = false
	minimalist.displayGameLog = function()
		local left, right = quads[#quads-3], quads[#quads-1]
		assert(left.a == 255 and right.a == 255 and left.y == -gl.y)
		assert(left.x == -gl.x and left.w == mr.x and right.x + gl.x == mr.x + mr.w)
		logged = true
	end
	-- Minimalist translates to the game log after drawing the map and cursor.
	ui:displayGameLog(1, gl.x, gl.y)
	assert(logged)
	game.targetmode_key = game.key
	game.level = {map={tile_w=64, tile_h=64, getDisplayedTileToScreen=function() return mr.x-13, mr.y+100 end}}
	ui._frame_target_eval = {layout=ui.layout, info={x=1,y=1,valid=true}}
	start = #quads
	ui:drawMobileOverlay()
	-- The leftmost 13 pixels of the targeting tile lie outside the map.
	local x, y, w, h = mr.x, mr.y+100, 64-13, 64
	local expected = {
		{x, y, w, h, 36},
		{x, y, w, 2, 240},
		{x, y+h-2, w, 2, 240},
		{x, y, 2, h, 240},
		{x+w-2, y, 2, h, 240},
	}
	local count = 0
	for i=start+1,#quads do
		local q = quads[i]
		if q.r == 64 and q.g == 144 and q.b == 255 then
			assert(rectInside(q,mr))
			count = count+1
			local rect = expected[count]
			assert(rect and q.x == rect[1] and q.y == rect[2] and q.w == rect[3] and q.h == rect[4] and q.a == rect[5])
		end
	end
	assert(count == 5)
	-- A native cursor already marks the selected tile. Never stack the
	-- fallback fill and outline on top of it.
	game.target.cursor = {toScreen=function() error("Target owns the cursor") end}
	start = #quads
	ui:drawMobileOverlay()
	for i=start+1,#quads do
		local q = quads[i]
		assert(not (q.r == 64 and q.g == 144 and q.b == 255 and (q.a == 36 or q.a == 240)))
	end

	-- A tap on a partially visible tile must draw both the clipped preview
	-- and the confirmation hint below it while outside targeting mode.
	game.target, game.targetmode_key = nil, nil
	game.player = {x=5, y=5, name="Hero", life=100, max_life=100}
	game.level.map.getDisplayedMouseTile = function() return 1, 1 end
	game.level.map.remembers = function() return true end
	local old_mode = config.settings.mobile_map_tap_mode
	config.settings.mobile_map_tap_mode = "confirm"
	ui:_syncPanContext(game.player, game.level)
	assert(ui:handleMobileMapTap(mr.x+2, mr.y+110))
	assert(ui._map_tap_preview.kind == "walk")
	start = #quads
	ui:drawMobileOverlay()
	config.settings.mobile_map_tap_mode = old_mode
	local tile, pill, edges = 0, nil, 0
	for i=start+1,#quads do
		local q = quads[i]
		if q.r == 12 and q.g == 16 and q.b == 26 and q.a == 200 then
			pill = q
			assert(rectInside(q,mr) and q.y > mr.y + mr.h * 0.8)
		elseif q.r == 65 and q.g == 225 and q.b == 195 then
			assert(rectInside(q,mr))
			if q.a == 220 then
				assert(pill and q.x == pill.x and q.w == pill.w and q.h == 1)
				assert(q.y == pill.y + edges * (pill.h - 1))
				edges = edges + 1
			else
				if q.a == 46 then assert(q.x == mr.x and q.w == 64-13) end
				tile = tile + 1
			end
		end
	end
	assert(tile == 5 and pill and edges == 2)
end

-- Reuse one live layout across both transitions. The hero's raw name is save data.
do
	setScale(1)
	resetGame(800, 360)
	local settings = config.settings
	settings.locale, settings.mobile_hud_scale, settings.mobile_hud_layout = "zh_hans", 1, "sidebar"
	local p = {name="Hero#42", level=50, money=12345, life=100, max_life=100, x=5, y=5}
	game.player = p
	local ui = Mobile.new()
	local L = ui.layout
	assert(L.is_sidebar)
	for i, key in ipairs({"stamina", "mana", "vim", "psi", "positive"}) do
		p[key], p["max_" .. key] = 100, 100
		if i >= 4 then
			for _, points in ipairs({0, 1, 0}) do
				p.unused_stats = points
				ui:_drawPlayerCard(L, p)
				ui:syncMobileZones(game.mouse)
				local card, badge = L.player_card, L.levelup_btn
				assert(card.w == L.portrait.w)
				assert((game.mouse:getZone("mobile_levelup") ~= nil) == (points > 0))
				if points == 0 then
					assert(card.w == L.tl_rect.w)
				else
					assert(badge.w >= 28 and badge.w <= 32 and not rectsOverlap(card, badge))
				end
				local cache = ui._card_text_cache
				local displayed = cache.name.text:toTString()[1]
				-- sdl_font_draw_pinned stops the current run at the first ASCII hash or newline.
				assert(displayed:match("^[^#\n]*") == "Hero＃42" and p.name == "Hero#42")
				assert(cache.meta.text == "L50 金12345")
				local count = 0
				for slot, item in pairs(cache) do
					if slot:match("^res_") then
						assert(item.text:match(" 100$") and not item.text:find("/"))
						count = count + 1
					end
				end
				assert(count == i)
			end
		end
	end
end
-- Use the existing options harness to exercise production Dialog, TreeList,
-- Tabs, Button and the actual reclamp hook on the same GameOptions instance.
do
	local function source(path)
		local f = assert(io.open(path))
		local s = f:read("*a")
		f:close()
		return s
	end
	local function ignore() end
	local resume, stone, kills
	local env = {locale=ignore, section=ignore, forceFontPackage=ignore, setFlag=ignore,
		t=function(key, value, context)
			if key == "Resume" and context == "_t" then resume = value end
			if key == "Stone" and context == "talent name" then stone = value end
			if value and value:find("击杀生物总数：", 1, true) then kills = value end
		end}
	for _, path in ipairs{"game/engines/default/data/locales/engine/zh_hans.lua",
		"game/modules/tome/data/locales/zh_hans.lua"} do
		setfenv(assert(loadfile(path)), env)()
	end
	assert(resume == "继续游戏" and stone == "石化")
	assert(source("game/engines/default/engine/dialogs/GameMenu.lua"):find('_t"Resume"', 1, true))
	assert(kills:find("击杀生物总数：#ANTIQUE_WHITE#%d", 1, true))

	for name in pairs(package.loaded) do
		if name:match("^engine%.") or name:match("^mod%.") then package.loaded[name] = nil end
	end
	local harness = source("tests/mobile_options_dialogs_89_test.lua")
	local setup = assert(harness:match("^(.-)%-%- 1%. TreeList Opt%-In"))
	assert(loadstring(setup .. [=[
	mock_mobile, mock_android, mock_offline, mock_zh = true, true, true, true
	applyFontsForScale(150)
	resetSettings()
	resetGame(1200, 540, 1)
	local go = GameOptions.new("mobile")
	game:registerDialog(go)
	local wide = go.w
	local old_ui, checked = game.uiset, false
	for _, item in ipairs(go.list) do
		if item.id == "mobile_show_minimap" then
			for _, state in ipairs(...) do
				mock_h, game.uiset, config.settings.mobile_show_minimap = state[1], {no_minimap=state[2]}, state[3]
				assert(item.status() == (state[2] and "关闭" or "开启"))
			end
			mock_h, game.uiset, checked = 540, old_ui, true
		end
	end
	assert(checked)
	go.c_list.sel = 4
	for _, size in ipairs{{320,240}, {1200,540}} do
		mock_w, mock_h = unpack(size)
		game.w, game.h = mock_w, mock_h
		mock_safe = {x=0, y=0, w=mock_w, h=mock_h}
		go:reclampToSafeArea()
		assert(go.current_tab == "mobile" and go.c_list.sel == 4 and go.b_close)
		assert(go.w <= mock_w and go.h <= mock_h)
		if mock_w == 320 then assert(go.b_tabs_overflow)
		else assert(go.w == wide and not go.b_tabs_overflow) end
		for i, a in ipairs(go.uis) do
			assert(a.x >= go.ix and a.y >= go.iy)
			assert(a.x + a.ui.w <= go.ix + go.iw and a.y + a.ui.h <= go.iy + go.ih)
			for j = 1, i - 1 do
				local b = go.uis[j]
				assert(a.x + a.ui.w <= b.x or b.x + b.ui.w <= a.x or
					a.y + a.ui.h <= b.y or b.y + b.ui.h <= a.y)
			end
		end
	end
	config.settings.tome.ui_theme3 = "stone"
	go:selectTab("ui")
	local style, choices
	for _, item in ipairs(go.list) do
		if tostring(item.name):find("Interface Style", 1, true) then style = item end
	end
	assert(style and style.status(style) == "石质")
	local popup = Dialog.listPopup
	Dialog.listPopup = function(self, title, prompt, items) choices = items end
	style.fct(style)
	Dialog.listPopup = popup
	assert(choices[3].ui == "stone" and choices[3].name == "石质")
	_G.print = orig_print
	_G.dofile = orig_dofile
	]=], "@options-reflow"))(minimap_states)
end
print("Batch 111 passed")
