-- Batch 30c-2 regression tests (offline mode, all-unlocked, zh_hans/chn-mod,
-- getHudSafeArea, TalentTrees break_line scroll, compact player card + cache,
-- slim auto-avoiding targeting HUD, long-press hotbar bind/unbind, PC parity).

local orig_exit = os.exit
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f, err = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local function assert_eq(a, b, msg)
	if a ~= b then error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end
local function assert_true(v, msg)
	if not v then error((msg or "assert_true") .. ": expected truthy, got " .. tostring(v), 2) end
end
local function assert_false(v, msg)
	if v then error((msg or "assert_false") .. ": expected falsy, got " .. tostring(v), 2) end
end
local function test(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		passed = passed + 1
		print("[PASS] " .. name)
	else
		failed = failed + 1
		print("[FAIL] " .. name .. "\n" .. tostring(err))
	end
end

-- Minimal engine mocks
_G._t = function(s) return s end
string.tformat = string.format
string.capitalize = function(s) return s:sub(1, 1):upper() .. s:sub(2) end
string.toTString = function(s) return s end
_G.tstring = function(t) return setmetatable(t or {}, { __index = { toString = function() return "1/5" end } }) end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	LIGHT_BLUE = { r = 128, g = 180, b = 255 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

local mock_platform = "Android"
local mock_scale = 2.625
local mock_win_w, mock_win_h = 1714, 771
local mock_safe_ret = { 87, 91, 1571, 620, 87, 91, 56, 60, 87, 0, 1627, 771 }
local push_orders = {}
local draw_quad_calls = {}
local draw_font_line_calls = 0

_G.config = { settings = { screen_zoom = 1.40, mobile_ui = true, tome = {} } }
_G.core = {
	game = {
		getPlatform = function() return mock_platform end,
		getTime = function() return 1000 end,
		disableConnectivity = function() end,
		resetLocale = function() end,
	},
	display = {
		size = function() return mock_win_w, mock_win_h, false, 0, mock_win_w * 1.4, mock_win_h * 1.4 end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function() return unpack(mock_safe_ret) end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quad_calls[#draw_quad_calls + 1] = { x=x, y=y, w=w, h=h, r=r, g=g, b=b, a=a }
		end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		newSurface = function(w, h)
			local mt = { __index = {} }
			return setmetatable({ w = w or 1, h = h or 1, glTexture = function() return {}, 1, 1 end, erase = function() end }, mt)
		end,
		newFont = function()
			local f = {
				_style = "normal",
				size = function(_, s) return #(s or "") * 8, 16 end,
				simplesize = function(_, s) return #(s or "") * 8, 16 end,
				lineSkip = function() return 18 end,
				getStyle = function(self) return self._style end,
				setStyle = function(self, st) self._style = st end,
				draw = function(_, s) return { { w = #(s or "") * 8, h = 16, _tex_w = 1, _tex_h = 1, _tex = { toScreenFull = function() end } } } end,
			}
			local mt = { __index = f }
			return setmetatable({}, mt)
		end,
	},
	profile = {
		pushOrder = function(o) push_orders[#push_orders + 1] = o end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
	},
}
_G.fs = {
	exists = function() return false end,
	list = function() return {} end,
	mount = function() end,
	umount = function() end,
	mkdir = function() end,
	getWritePath = function() return "/tmp/fake" end,
	setWritePath = function() end,
	getPathSeparator = function() return "/" end,
}
_G.util = {}
_G.engine = { homepath = "/tmp/fake" }
_G.rng = {}
_G.profile = { mod = {}, generic = {} }
_G.game = { w = mock_win_w, h = mock_win_h, dialogs = {}, tooltipDisplayAtMap = function() end }

-- Load real class & utils
local lpeg_pat = {}
setmetatable(lpeg_pat, {
	__add = function() return lpeg_pat end,
	__sub = function() return lpeg_pat end,
	__mul = function() return lpeg_pat end,
	__div = function() return lpeg_pat end,
	__pow = function() return lpeg_pat end,
	__unm = function() return lpeg_pat end,
	__mod = function() return lpeg_pat end,
})
package.loaded["lpeg"] = setmetatable({ match = function() return nil end }, {
	__index = function() return function() return lpeg_pat end end,
})
require "engine.class"
dofile("game/engines/default/engine/utils.lua")
if not table.serialize then
	table.serialize = function(t)
		local parts = {}
		for k, v in pairs(t) do parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
		return "{" .. table.concat(parts, ",") .. "}"
	end
end

local function make_mouse()
	local m = { areas = {} }
	function m:reset() self.areas = {} end
	function m:registerZone(x, y, w, h, fct, mode, name, head)
		local z = { x1=x, y1=y, x2=x+w, y2=y+h, fct=fct, mode=mode, name=name }
		if head then table.insert(self.areas, 1, z) else self.areas[#self.areas + 1] = z end
		return z
	end
	function m:unregisterZone(name)
		for i = #self.areas, 1, -1 do
			if self.areas[i].name == name then table.remove(self.areas, i) end
		end
	end
	function m:getZone(name)
		for i = 1, #self.areas do if self.areas[i].name == name then return self.areas[i] end end
		return nil
	end
	return m
end

local function make_key()
	local k = { triggered = {} }
	function k:reset() end
	function k:addBinds() end
	function k:addCommands() end
	function k:addBind() end
	function k:triggerVirtual(v) self.triggered[#self.triggered + 1] = v end
	return k
end

-- Stub UI modules before requiring TalentTrees / Mobile
package.loaded["socket.http"] = {}
package.loaded["socket.url"] = {}
package.loaded["ltn12"] = {}
package.loaded["zlib"] = { compress = function(s) return s end, decompress = function(s) return s end }
package.loaded["sha1"] = { sha1 = function(s) return s end }
package.loaded["Json2"] = {}
package.loaded["engine.UserChat"] = { new = function() return {} end }
package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/wqy-microhei.ttc", 16 end }
package.loaded["engine.Map"] = { ACTOR = 1, OBJECT = 2, TRAP = 3, TERRAIN = 4, viewport = { width = 1714, height = 771 } }
package.loaded["engine.Tiles"] = { new = function() return { loadImage = function() return { glTexture = function() return {} end } end } end }
package.loaded["engine.HotkeysIconsDisplay"] = { new = function() return { enableShadow = function() end, resize = function() end } end }
package.loaded["engine.ui.Slider"] = { new = function(t) return { size = t.size, max = t.max, pos = 0, w = 12, sel = { w = 12 }, display = function() end } end }
package.loaded["engine.ui.Focusable"] = {}
package.loaded["engine.ui.Base"] = {
	ui = "dark",
	font = core.display.newFont("default.ttf", 14),
	font_bold = core.display.newFont("default.ttf", 14),
	init = function(self)
		self.mouse = make_mouse()
		self.key = make_key()
		if self.generate then self:generate() end
	end,
	makeFrame = function() return {} end,
	drawFrame = function() end,
	getUITexture = function() return { w = 12, h = 12, tw = 1, th = 1, t = { toScreenFull = function() end } } end,
	drawFontLine = function(_, _, text)
		draw_font_line_calls = draw_font_line_calls + 1
		return { w = #(text or "") * 8, h = 16, tw = 1, th = 1, t = { toScreenFull = function() end } }
	end,
}
local last_popups = {}
local last_simple_popups = {}
package.loaded["engine.ui.Dialog"] = {
	init = function(self, title, w, h, x, y)
		self.title = title; self.w = w; self.h = h; self.ix = 5; self.iy = 30; self.iw = w - 10; self.ih = h - 40
		self.mouse = make_mouse(); self.key = make_key(); self.uis = {}
	end,
	resize = function() end,
	loadUI = function(self, uis) self.uis = uis end,
	setupUI = function() end,
	setFocus = function() end,
	generate = function() end,
	updateTitle = function(self, t) self.title = t end,
	triggerHook = function() end,
	listPopup = function(_, title, text, list, w, h, fct)
		local p = { title = title, text = text, list = list, w = w, h = h, fct = fct }
		last_popups[#last_popups + 1] = p
		return p
	end,
	simplePopup = function(_, title, text)
		local p = { title = title, text = text }
		last_simple_popups[#last_simple_popups + 1] = p
		return p
	end,
}
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self) self.sizes = {} end,
	activate = function() end,
	display = function() end,
	displayHotkeys = function() end,
	setupMouse = function() end,
}

-- =========================================================================
-- 1. util.getHudSafeArea (12 return values vs 8 return values fallback)
-- =========================================================================
test("util.getHudSafeArea consumes displayCutout (9..12) and preserves getSafeArea", function()
	mock_scale = 2.625
	config.settings.screen_zoom = 1.40
	mock_win_w, mock_win_h = 1714, 771
	mock_safe_ret = { 87, 91, 1571, 620, 87, 91, 56, 60, 87, 0, 1627, 771 }

	local s = util.getSafeArea()
	assert_eq(s.x, 87)
	assert_eq(s.y, 91)
	assert_eq(s.w, 1571)
	assert_eq(s.h, 620)

	local h = util.getHudSafeArea()
	assert_eq(h.x, 87, "left cutout preserved")
	assert_eq(h.y, util.dp(4), "top uses minimal dp(4)")
	assert_eq(h.right, util.dp(4), "right uses minimal dp(4)")
	assert_eq(h.bottom, util.dp(8), "bottom uses minimal dp(8)")
	assert_eq(h.w, 1714 - 87 - util.dp(4), "expanded width")
	assert_eq(h.h, 771 - util.dp(4) - util.dp(8), "expanded height")
	assert_true(h.h > s.h + 100, "reclaims > 100px vertical space")

	-- Fallback when only 8 return values are provided
	mock_safe_ret = { 40, 20, 1200, 680, 40, 20, 40, 20 }
	mock_win_w, mock_win_h = 1280, 720
	local fb = util.getHudSafeArea()
	assert_eq(fb.x, 40)
	assert_eq(fb.y, 20)
	assert_eq(fb.w, 1200)
	assert_eq(fb.h, 680)

	-- Restore
	mock_win_w, mock_win_h = 1714, 771
	mock_safe_ret = { 87, 91, 1571, 620, 87, 91, 56, 60, 87, 0, 1627, 771 }
end)

-- =========================================================================
-- 2. TalentTrees:recalcHeights() handles multi-row break_line & matches display()
-- =========================================================================
test("TalentTrees:recalcHeights accounts for break_line rows and enables scrolling", function()
	config.settings.mobile_ui = true
	mock_scale = 2.625
	config.settings.screen_zoom = 1.40
	local TalentTrees = require "mod.dialogs.elements.TalentTrees"

	local function make_node(name, brk)
		return {
			name = name,
			talent = name,
			break_line = brk,
			entity = { image = "x.png", toScreen = function() end },
			color = function() return { 255, 255, 255 } end,
			status = function() return { toString = function() return "1/5" end } end,
		}
	end
	local tree = {
		{
			name = "Combat training",
			type = "technique/combat-training",
			rawname = function() return "Combat training" end,
			color = function() return { 0, 200, 0 } end,
			shown = true,
			nodes = {
				make_node("T1", false),
				make_node("T2", false),
				make_node("T3", true), -- line break!
				make_node("T4", false),
				make_node("T5", false),
				make_node("T6", false),
			},
		},
		{
			name = "Survival",
			type = "cunning/survival",
			rawname = function() return "Survival" end,
			color = function() return { 0, 200, 0 } end,
			shown = true,
			nodes = {
				make_node("S1", false),
				make_node("S2", false),
			},
		},
	}

	local tt = TalentTrees.new{
		tiles = {},
		tree = tree,
		width = 280,
		height = 200,
		icon_size = 48,
		frame_size = 50,
		header_min_h = 32,
		row_gap = 16,
		scrollbar = true,
		select_only = true,
		no_tooltip = true,
		tooltip = function() return "" end,
		on_use = function() end,
	}
	-- Tree 1: hdr(32) + row1(50+16+4=70) + row2(50+16=66) + row_gap(16) = 184
	-- Tree 2: hdr(32) + row1(50+16=66) + row_gap(16) = 114
	-- Mobile bot_pad: dp(4)
	assert_eq(tree[1].h, 184, "2-row Combat training height")
	assert_eq(tree[2].h, 114, "1-row Survival height")
	assert_eq(tt.max_h, 184 + 114 + util.dp(4), "total max_h includes mobile bottom margin")
	assert_eq(tt.scrollbar.max, tt.max_h - 200, "scrollbar.max allows reaching bottom")
	assert_true(tt.scrollbar.max > 100, "scrollbar.max > 100")

	-- Scroll all the way down (finger drags UP => dy < 0)
	tt:touchScroll(-999)
	assert_eq(tt.scrollbar.pos, tt.scrollbar.max, "clamped to scrollbar.max")
	tt:display(0, 0, 1, 0, 0)
	-- Verify last item S2 is in mousezones and its y2 fits inside scrolled viewport
	local s2_mz
	for _, mz in ipairs(tt.mousezones) do
		if mz.name == "S2" then s2_mz = mz end
	end
	assert_true(s2_mz ~= nil, "S2 present in mousezones after scrolling")
	assert_true(s2_mz.y2 - tt.scrollbar.pos <= tt.h, "S2 fully visible at bottom of viewport")
end)

-- =========================================================================
-- 3. Offline PlayerProfile & All-Unlocked metatable (no serialization leak)
-- =========================================================================
test("PlayerProfile offline suppresses network orders and unlocks all builds cleanly", function()
	config.settings.mobile_ui = true
	mock_platform = "Android"
	push_orders = {}
	local PlayerProfile = require "engine.PlayerProfile"
	local p = PlayerProfile.new()
	p:start()
	p:getNews(function() end)
	p:tryAuth()
	p:performlogin("user", "pass")
	p:sendError("err", "trace")
	p:funFactsGrab("tome")
	assert_eq(#push_orders, 0, "zero network orders pushed on mobile offline")
	assert_true(p:isDonator(1), "isDonator true on mobile offline for cosmetics/exploration")

	local ab = {}
	PlayerProfile.applyAllUnlocked(ab)
	assert_true(ab.mage, "mage unlocked")
	assert_true(ab.difficulty_madness, "madness unlocked")
	assert_true(ab.undead_skeleton, "skeleton unlocked")
	assert_true(ab.adventurer, "adventurer unlocked")
	assert_true(ab.wilder_stone_warden, "stone warden unlocked")
	assert_eq(next(ab), nil, "no synthetic keys written to allow_build table")
end)

test("Web shares offline unlocks across both layouts and preserves earned progress", function()
	local PlayerProfile = require "engine.PlayerProfile"
	local platform, mobile = mock_platform, config.settings.mobile_ui
	mock_platform = "Emscripten"
	for _, touch in ipairs{false, true} do
		config.settings.mobile_ui = touch
		local p = PlayerProfile.new()
		local earned, achievements = {mage=true}, {existing=true}
		p.modules.tome = {allow_build=earned, achievements=achievements}
		p:loadModuleProfile("tome", {})
		assert_true(util.isOfflineBuild() and not util.isMobileOffline(), "browser keeps its own platform")
		assert_true(p:isDonator(1) and not p.auth, "offline Exploration without online login")
		assert_eq(p.mod.achievements, achievements, "achievement records are retained")
		assert_eq(p.mod.allow_build, earned, "existing profile is retained")
		assert_true(earned.campaign_arena and earned.undead_skeleton and earned.difficulty_insane)
		assert_eq(earned.construct, nil)
		assert_eq(earned.construct_runic_golem, nil)
		assert_eq(next(earned), "mage", "only earned progress is stored")
		assert_eq(next(earned, "mage"), nil)
		assert_eq(rawget(earned, "mage"), true)
	end
	mock_platform, config.settings.mobile_ui = platform, mobile
end)

-- =========================================================================
-- 4. Default locale zh_hans on mobile vs en_US on PC
-- =========================================================================
test("settings.lua defaults locale to zh_hans on mobile and en_US on PC", function()
	config.settings.tome_init_settings_ran = nil
	config.settings.locale = nil
	config.settings.tome = {}
	config.settings.mobile_ui = true
	mock_platform = "Android"
	dofile("game/modules/tome/settings.lua")
	assert_eq(config.settings.locale, "zh_hans", "mobile defaults to zh_hans")
	assert_eq(config.settings.tome.upload_charsheet, false, "mobile disables upload_charsheet")

	-- Explicit user locale preserved
	config.settings.tome_init_settings_ran = nil
	config.settings.locale = "en_US"
	dofile("game/modules/tome/settings.lua")
	assert_eq(config.settings.locale, "en_US", "explicit en_US preserved")

	-- PC desktop defaults to en_US
	config.settings.tome_init_settings_ran = nil
	config.settings.locale = nil
	config.settings.tome = {}
	config.settings.mobile_ui = false
	mock_platform = "Linux"
	dofile("game/modules/tome/settings.lua")
	assert_eq(config.settings.locale, "en_US", "PC defaults to en_US")
	assert_eq(config.settings.tome.upload_charsheet, true, "PC upload_charsheet unchanged")

	-- Restore
	config.settings.mobile_ui = true
	mock_platform = "Android"
end)

-- =========================================================================
-- 5. Module.lua silences Online profile disabled warning on mobile offline
-- =========================================================================
test("Module.lua silences offline profile warning on mobile only", function()
	local src = assert(io.open("game/engines/default/engine/Module.lua", "r")):read("*a")
	assert_true(src:find("isMobileOffline") ~= nil, "Module.lua checks util.isMobileOffline()")
	local init_src = assert(io.open("game/engines/default/engine/init.lua", "r")):read("*a")
	assert_true(init_src:find('config%.settings%.addons%.tome%["chn%-mod"%]') ~= nil, "init.lua auto-enables chn-mod")
	assert_true(init_src:find('config%.settings%.locale = "zh_hans"') ~= nil, "init.lua defaults locale to zh_hans")
end)

-- =========================================================================
-- 6. Compact player card + text texture caching + resource collection
-- =========================================================================
test("Mobile compact player card collects active resources and caches text textures", function()
	local Mobile = require "mod.class.uiset.Mobile"
	config.settings.locale = "zh_hans"
	local player = {
		name = "测试角色名非常长需要截断",
		level = 5,
		money = 123,
		life = 90,
		max_life = 120,
		exp = 250,
		getExpChart = function(_, lv) return 500 end,
		stamina = 80, max_stamina = 100,
		mana = 0, max_mana = 0, -- should be excluded
		vim = 30, max_vim = 60,
		hotkey_page = 1, nb_hotkey_pages = 7,
	}
	config.settings.locale = "zh_hans"
	local res = Mobile.collectPlayerResources(player, 4)
	assert_eq(#res, 2, "only resources with max > 0 collected")
	assert_eq(res[1].id, "stamina")
	assert_eq(res[2].id, "vim")
	assert_eq(res[1].text, "体力 80/100", "stamina resource bar includes zh_hans label")
	assert_eq(res[2].text, "活力 30/60", "vim resource bar includes zh_hans label")

	local ui = Mobile.new()
	ui:_ensureAssets()
	draw_font_line_calls = 0
	draw_quad_calls = {}
	local bar_calls = {}
	local orig_drawBar = ui._drawBar
	ui._drawBar = function(self, x, y, w, h, ratio, r, g, b, br, bg, bb, key, text)
		bar_calls[#bar_calls + 1] = { y = y, h = h, key = key, text = text }
		return orig_drawBar(self, x, y, w, h, ratio, r, g, b, br, bg, bb, key, text)
	end
	ui:_drawPlayerCard(ui.layout, player)
	local first_calls = draw_font_line_calls
	assert_true(first_calls >= 4, "renders name, meta, hp, and resources on first frame")
	assert_true(#draw_quad_calls > 0, "uses drawQuad for compact card & bars")
	assert_eq(ui.layout.portrait.h, ui.layout.player_card.h, "portrait click rect matches card height")
	-- Verify Batch 34e: XP bar above HP bar, HP & resource labels, and Gold text ("金币 45")
	assert_eq(#bar_calls, 4, "XP + HP + 2 resource bars drawn")
	assert_eq(bar_calls[1].key, nil, "1st bar is thin XP bar (above HP)")
	assert_eq(bar_calls[2].key, "hp", "2nd bar is HP bar (below XP)")
	assert_true(bar_calls[1].y < bar_calls[2].y, "XP bar Y strictly above HP bar Y")
	assert_eq(bar_calls[2].text, "生命 90/120", "HP bar includes zh_hans label")
	assert_eq(bar_calls[3].text, "体力 80/100", "stamina bar text matches")
	assert_eq(ui._card_text_cache["meta"].text, "Lv.5 金币 123", "gold uses '金币 123' instead of '123g'")
	assert_false(ui._card_text_cache["meta"].text:find("123g"), "no '123g' abbreviation")

	-- Second frame with identical values: 0 new drawFontLine calls
	ui:_drawPlayerCard(ui.layout, player)
	assert_eq(draw_font_line_calls, first_calls, "zero new font texture calls when values unchanged")

	-- Mutate HP: exactly 1 new drawFontLine call
	player.life = 85
	ui:_drawPlayerCard(ui.layout, player)
	assert_eq(draw_font_line_calls, first_calls + 1, "only changed HP text re-rendered")
end)

-- =========================================================================
-- 7. Targeting HUD: bottom-right cluster, passthrough strip, top-center pin, M3 fog
-- =========================================================================
test("Mobile targeting strip pins top-center regardless of focus Y and hides unseen enemy HP (M3)", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local safe = { x = 87, y = 8, w = 1619, h = 748 }
	local L = Mobile.computeLayout(safe, { dpad_visible = true })
	assert_eq(L.look_btn, nil, "look_btn removed")
	assert_eq(L.targeting.br_next_btn, nil, "br_next_btn removed")
	assert_true(L.targeting.cancel_btn.y + L.targeting.cancel_btn.h <= L.hotkeys.y, "Targeting bar sits strictly above hotkeys")
	assert_true(L.targeting.cancel_btn.x + L.targeting.cancel_btn.w < L.targeting.cast_btn.x, "Cancel separated left of CAST")
	assert_true(L.targeting.info_rect.h <= math.floor(util.dp(32)), "info strip is slim")

	-- Batch 76 Fix 4: Always pinned bottom-center regardless of upper/lower focus_screen_y
	local upper = Mobile.computeTargetingInfoRect(safe, L, safe.y + 100)
	assert_eq(upper.dock, "bottom", "pins bottom when focus is in upper half")
	assert_eq(upper.y, safe.y + safe.h - upper.h, "upper focus strip anchored at safe bottom")

	local lower = Mobile.computeTargetingInfoRect(safe, L, safe.y + 500)
	assert_eq(lower.dock, "bottom", "pins bottom when focus is in lower half")
	assert_eq(lower.y, safe.y + safe.h - lower.h, "lower focus strip anchored at safe bottom")
	assert_eq(upper.x, lower.x, "no horizontal jump between upper and lower focus")
	assert_eq(upper.w, lower.w, "consistent width between upper and lower focus")

	-- M3 fog-of-war: unseen enemy must NOT expose HP or name
	local hidden = { x = 15, y = 10, name = "Secret Boss", life = 10, max_life = 999 }
	local map = { seens = function() return false end, remembers = function() return false end }
	local player = { x = 10, y = 10, canSee = function() return false end }
	config.settings.locale = "zh_hans"
	local info = Mobile.evaluateTarget(player, { map = map }, {
		target = { x = 15, y = 10, entity = hidden },
		target_type = { type = "bolt", range = 10 },
	})
	assert_eq(info.entity, nil, "unseen entity hidden")
	assert_eq(info.life, nil, "unseen entity life hidden")
	assert_eq(info.max_life, nil, "unseen entity max_life hidden")
	assert_false(info.summary:find("Secret Boss"), "unseen name not leaked")
end)

-- =========================================================================
-- 8. Long-press hotbar slot resolution & bind/unbind popup
-- =========================================================================
test("Mobile resolveHotkeySlotAt and long-press bind/unbind menu work cleanly", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local hk6 = { x = 100, y = 200, w = 360, h = 120, cols = 6, rows = 2, slot_s = 60 }
	assert_eq(Mobile.resolveHotkeySlotAt(110, 210, hk6, 1, 0), 1)
	assert_eq(Mobile.resolveHotkeySlotAt(110 + 5 * 60, 210, hk6, 1, 0), 6)
	assert_eq(Mobile.resolveHotkeySlotAt(110, 210 + 60, hk6, 1, 0), 7)
	assert_eq(Mobile.resolveHotkeySlotAt(110 + 5 * 60, 210 + 60, hk6, 2, 0), 24)
	assert_eq(Mobile.resolveHotkeySlotAt(50, 210, hk6, 1, 0), nil)

	-- 2x5 with mobile_slot_offset = 2 (slots 3..12)
	local hk5 = { x = 100, y = 200, w = 300, h = 120, cols = 5, rows = 2, slot_s = 60 }
	assert_eq(Mobile.resolveHotkeySlotAt(110, 210, hk5, 1, 2), 3)
	assert_eq(Mobile.resolveHotkeySlotAt(110 + 4 * 60, 210 + 60, hk5, 1, 2), 12)

	local ui = Mobile.new()
	local player = {
		hotkey_page = 1, nb_hotkey_pages = 7,
		hotkey = { [1] = { "talent", "T_FLAME" } },
		talents = { T_FLAME = 1, T_SHIELD = 1, T_PASSIVE = 1 },
		getTalentFromId = function(_, tid)
			if tid == "T_FLAME" then return { id = tid, name = "Flame", mode = "activated" } end
			if tid == "T_SHIELD" then return { id = tid, name = "Shield", mode = "sustained" } end
			if tid == "T_PASSIVE" then return { id = tid, name = "Passive", mode = "passive" } end
		end,
	}
	game.player = player
	last_popups = {}
	ui:openHotkeySlotMenu(1, player)
	assert_eq(#last_popups, 1, "direct talent picker opened for occupied slot")
	assert_eq(#last_popups[1].list, 3, "occupied slot lists Unbind + 2 bindable talents (passive excluded)")
	assert_eq(last_popups[1].list[1].action, "unbind", "Unbind pinned as item 1")
	last_popups[1].fct(last_popups[1].list[1]) -- unbind
	assert_eq(player.hotkey[1], nil, "slot 1 cleared")

	last_popups = {}
	ui:openHotkeySlotMenu(2, player)
	assert_eq(#last_popups, 1, "direct talent picker opened for empty slot")
	assert_eq(#last_popups[1].list, 2, "empty slot lists only 2 bindable talents (passive excluded)")
	last_popups[1].fct(last_popups[1].list[2]) -- pick Shield
	assert_eq(player.hotkey[2][1], "talent")
	assert_eq(player.hotkey[2][2], "T_SHIELD")
end)

-- =========================================================================
-- 9. PC desktop mode invariant
-- =========================================================================
test("PC desktop mode leaves isMobileOffline and isAndroid false", function()
	config.settings.mobile_ui = nil
	mock_platform = "Linux"
	assert_false(util.isAndroid(), "Linux is not Android")
	assert_false(util.isMobileUI(), "Linux is not MobileUI")
	assert_false(util.isMobileOffline(), "Linux is not MobileOffline")
	local PlayerProfile = require "engine.PlayerProfile"
	local p = PlayerProfile.new()
	assert_false(p:isDonator(1), "PC unauthenticated isDonator is false")
end)

-- =========================================================================
-- 10. M1/N144: Linux desktop with mobile_ui=true does NOT enable offline/unlock/zh_hans
-- =========================================================================
test("M1/N144: Linux desktop with mobile_ui=true stays online, locked, and en_US", function()
	config.settings.mobile_ui = true
	config.settings.disable_all_connectivity = false
	mock_platform = "linux"
	assert_true(util.isMobileUI(), "mobile_ui=true enables mobile UI")
	assert_false(util.isAndroid(), "linux is not Android")
	assert_false(util.isMobileOffline(), "linux with mobile_ui=true is NOT mobile offline")

	push_orders = {}
	local PlayerProfile = require "engine.PlayerProfile"
	local p = PlayerProfile.new()
	p:funFactsGrab("tome")
	assert_eq(#push_orders, 1, "network order allowed on Linux even with mobile_ui=true")
	assert_false(p:isDonator(1), "isDonator remains false on Linux with mobile_ui=true")

	config.settings.tome_init_settings_ran = nil
	config.settings.locale = nil
	config.settings.tome = {}
	dofile("game/modules/tome/settings.lua")
	assert_eq(config.settings.locale, "en_US", "Linux with mobile_ui=true defaults to en_US")
	assert_eq(config.settings.tome.upload_charsheet, true, "Linux with mobile_ui=true keeps upload_charsheet")

	mock_platform = "Android"
end)

-- =========================================================================
-- 11. M2/N144: MobileInspectCard strict visibility clears HP & title on fog/move/death
-- =========================================================================
test("M2/N144: MobileInspectCard clears HP and title when actor leaves tile or enters fog", function()
	local Map = require "engine.Map"
	package.loaded["engine.ui.Button"] = { new = function(t) return { text = t.text, w = 80, h = 40 } end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return { w = t.width, h = t.height or 20, font_h = 16 } end }
	local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

	local enemy = { x = 10, y = 10, name = "Orc", life = 40, max_life = 80, dead = false }
	local seen_tile = true
	local can_see_enemy = true
	local tile_actor = enemy
	local map = setmetatable({
		w = 50, h = 50,
		seens = function(x, y) return seen_tile and x == 10 and y == 10 end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.ACTOR and x == 10 and y == 10 then return tile_actor end
			return nil
		end,
	})
	local player = { x = 9, y = 10, canSee = function(_, a) return a == enemy and can_see_enemy end, reactionToward = function() return -100 end }
	game.level = { map = map }
	game.player = player

	local function make_card()
		local c = setmetatable({
			tmx = 10, tmy = 10, ix = 5, iy = 30,
			title = "Orc",
			_hp_actor = enemy,
			_hp_bar_rect = { x = 8, y = 8, w = 100, h = 14 },
		}, { __index = MobileInspectCard })
		return c
	end

	-- Visible -> draws quads
	local c1 = make_card()
	draw_quad_calls = {}
	c1:innerDisplay(0, 0, 1)
	assert_true(#draw_quad_calls > 0, "visible actor draws HP bar")
	assert_eq(c1.title, "Orc", "visible actor keeps title")

	-- Moves out of inspected tile -> clears HP & title, draws 0 quads
	local c2 = make_card()
	enemy.x = 11
	tile_actor = nil
	draw_quad_calls = {}
	c2:innerDisplay(0, 0, 1)
	assert_eq(#draw_quad_calls, 0, "moved actor draws 0 quads")
	assert_eq(c2._hp_actor, nil, "moved actor cleared")
	assert_eq(c2.title, "Inspect", "moved actor title reset")

	-- Enters fog while still on tile -> clears HP & title
	enemy.x = 10; tile_actor = enemy; seen_tile = false
	local c3 = make_card()
	draw_quad_calls = {}
	c3:innerDisplay(0, 0, 1)
	assert_eq(#draw_quad_calls, 0, "fogged actor draws 0 quads")
	assert_eq(c3._hp_actor, nil, "fogged actor cleared")

	-- Loses canSee (telepathy only) -> clears HP & title
	seen_tile = true; can_see_enemy = false
	local c4 = make_card()
	draw_quad_calls = {}
	c4:innerDisplay(0, 0, 1)
	assert_eq(#draw_quad_calls, 0, "unseen telepathy actor draws 0 quads")
	assert_eq(c4._hp_actor, nil, "unseen telepathy actor cleared")
end)

-- =========================================================================
-- 12. M3/N144: Hotkey slot delayed callback live revalidation & empty list guard
-- =========================================================================
test("M3/N144: Hotkey bind/unbind aborts on player switch, slot mutation, lost talent, or empty list", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local ui = Mobile.new()
	local known = { T_FLAME = true, T_SHIELD = true }
	local p1 = {
		hotkey_page = 1, nb_hotkey_pages = 7,
		hotkey = { [1] = { "talent", "T_FLAME" } },
		talents = { T_FLAME = 1, T_SHIELD = 1 },
		knowTalent = function(_, tid) return known[tid] == true end,
		getTalentFromId = function(_, tid)
			if tid == "T_FLAME" then return { id = tid, name = "Flame", mode = "activated" } end
			if tid == "T_SHIELD" then return { id = tid, name = "Shield", mode = "sustained" } end
		end,
	}
	local p2 = { hotkey = {} }

	-- 1) Player switches before callback -> abort unbind
	game.player = p1
	last_popups = {}
	ui:openHotkeySlotMenu(1, p1)
	game.player = p2
	last_popups[1].fct(last_popups[1].list[1]) -- item 1 is Unbind
	assert_eq(p1.hotkey[1][2], "T_FLAME", "unbind aborted after player switch")

	-- 2) Slot mutated before callback -> abort unbind
	game.player = p1
	last_popups = {}
	ui:openHotkeySlotMenu(1, p1)
	p1.hotkey[1] = { "talent", "T_SHIELD" }
	last_popups[1].fct(last_popups[1].list[1]) -- item 1 is Unbind
	assert_eq(p1.hotkey[1][2], "T_SHIELD", "unbind aborted after slot changed")

	-- 3) Talent lost before direct bind callback -> abort bind
	p1.hotkey[2] = nil
	last_popups = {}
	ui:openHotkeySlotMenu(2, p1)
	known.T_SHIELD = false
	last_popups[1].fct({ name = "Shield", tid = "T_SHIELD", action = "bind" })
	assert_eq(p1.hotkey[2], nil, "bind aborted when talent no longer known")

	-- 4) Empty slot + no bindable talents -> does NOT open listPopup, opens simplePopup instead
	local p_empty = {
		hotkey = {},
		talents = { T_PASSIVE = 1 },
		getTalentFromId = function(_, tid) return { id = tid, name = "Passive", mode = "passive" } end,
	}
	game.player = p_empty
	last_popups = {}
	last_simple_popups = {}
	ui:openHotkeySlotMenu(1, p_empty)
	assert_eq(#last_popups, 0, "no empty listPopup opened")
	assert_eq(#last_simple_popups, 1, "simplePopup shown when no bindable talents")

	-- 5) N182: nb_hotkey_pages shrinks before unbind callback -> out-of-range unbind aborted
	local p_shrink = {
		nb_hotkey_pages = 3,
		hotkey = { [30] = { "talent", "T_FLAME" } },
		talents = { T_FLAME = 1 },
		getTalentFromId = function(_, tid) return { id = tid, name = "Flame", mode = "activated" } end,
	}
	game.player = p_shrink
	last_popups = {}
	ui:openHotkeySlotMenu(30, p_shrink)
	p_shrink.nb_hotkey_pages = 2 -- max_slots shrinks to 24 < 30
	last_popups[1].fct(last_popups[1].list[1]) -- attempt unbind
	assert_eq(p_shrink.hotkey[30][2], "T_FLAME", "N182: unbind aborted when orig_slot exceeds shrunk nb_hotkey_pages")
end)

-- =========================================================================
-- 13. N144: PlayerProfile applyAllUnlocked round-trip & reload
-- =========================================================================
test("N144: PlayerProfile applyAllUnlocked preserves empty pairs/serialize and persists on reload", function()
	mock_platform = "android"
	local PlayerProfile = require "engine.PlayerProfile"
	local ab = {}
	PlayerProfile.applyAllUnlocked(ab)
	assert_true(ab.mage and ab.adventurer, "all keys return true")
	local count = 0
	for _ in pairs(ab) do count = count + 1 end
	assert_eq(count, 0, "pairs() yields 0 synthetic keys")
	assert_eq(next(ab), nil, "next() is nil")
	local ser = table.serialize(ab)
	assert_false(ser:find("mage"), "serialized table contains no synthetic keys")
	local reloaded_fn = assert(loadstring("return " .. ser))
	local reloaded = reloaded_fn()
	assert_eq(type(reloaded), "table", "deserialized to table")
	assert_eq(next(reloaded), nil, "deserialized table has zero synthetic keys")

	PlayerProfile.applyAllUnlocked(reloaded)
	assert_true(reloaded.difficulty_insane, "re-applied reloaded table is all-unlocked")
	assert_eq(next(reloaded), nil, "re-applied table still has zero synthetic keys")

	local p = PlayerProfile.new()
	p:loadModuleProfile("tome", {})
	assert_true(p.mod.allow_build.difficulty_insane, "reloaded module profile is all-unlocked")
	assert_eq(next(p.mod.allow_build), nil, "reloaded allow_build has no synthetic keys")
end)

-- =========================================================================
-- 14. M4/N144: GameOptions hides Online tab only when offline
-- =========================================================================
test("M4/N144: GameOptions hides Online tab on Android offline and keeps it on Linux", function()
	local captured_tabs
	package.loaded["engine.ui.Tabs"] = {
		new = function(t) captured_tabs = t.tabs; return { h = 30 } end,
	}
	package.loaded["engine.ui.Separator"] = { new = function() return { w = 10, h = 10 } end }
	package.loaded["engine.ui.Textzone"] = { new = function() return { w = 100, h = 100 } end }
	package.loaded["engine.ui.List"] = { new = function() return { w = 100, h = 100 } end }
	package.loaded["engine.ui.ListColumns"] = { new = function() return { w = 100, h = 100 } end }
	package.loaded["engine.ui.Checkbox"] = { new = function() return { w = 100, h = 30 } end }
	package.loaded["engine.ui.NumberSlider"] = { new = function() return { w = 100, h = 30 } end }
	package.loaded["engine.ui.Button"] = { new = function() return { w = 100, h = 30 } end }
	package.loaded["engine.ui.Dialog"].switchTo = function() end
	local orig_dofile = _G.dofile
	_G.dofile = function(path) if path == "/mod/settings.lua" then return end return orig_dofile(path) end
	game.__mod_info = { short_name = "tome" }

	local GameOptions = require "mod.dialogs.GameOptions"
	local function has_online(tabs)
		for _, t in ipairs(tabs or {}) do if t.kind == "online" then return true end end
		return false
	end

	mock_platform = "android"
	config.settings.mobile_ui = true
	captured_tabs = nil
	GameOptions.new()
	assert_false(has_online(captured_tabs), "Online tab hidden on Android offline")

	mock_platform = "linux"
	config.settings.mobile_ui = true
	captured_tabs = nil
	GameOptions.new()
	assert_true(has_online(captured_tabs), "Online tab kept on Linux even with mobile_ui=true")

	_G.dofile = orig_dofile
end)

-- =========================================================================
-- 15. N142 & N143: TalentTrees desktop isolation & narrow targeting strip avoidance
-- =========================================================================
test("N142/N143: TalentTrees isolates break_line to mobile; narrow targeting strip avoids HUD", function()
	local Mobile = require "mod.class.uiset.Mobile"
	local safe = { x = 0, y = 0, w = 480, h = 360 }
	local L = {
		gap = 6,
		tl_rect = { x = 0, y = 0, w = 200, h = 70 },
		tr_rect = { x = 260, y = 0, w = 220, h = 90 },
		bl_rect = { x = 0, y = 200, w = 200, h = 160 },
		br_rect = { x = 260, y = 220, w = 220, h = 140 },
		targeting = { block_rect = { x = 260, y = 220, w = 220, h = 140 } },
	}
	local function overlaps(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end
	local upper = Mobile.computeTargetingInfoRect(safe, L, 40)
	assert_eq(upper.dock, "bottom", "narrow upper focus pins bottom")
	assert_false(overlaps(upper, L.bl_rect), "narrow strip avoids bl_rect")
	assert_false(overlaps(upper, L.br_rect), "narrow strip avoids br_rect")
	assert_false(overlaps(upper, L.tl_rect), "narrow strip avoids tl_rect")
	assert_false(overlaps(upper, L.tr_rect), "narrow strip avoids tr_rect")

	local lower = Mobile.computeTargetingInfoRect(safe, L, 300)
	assert_eq(lower.dock, "bottom", "narrow lower focus pins bottom")
	assert_eq(upper.y, lower.y, "narrow strip stays at consistent bottom y")
	assert_false(overlaps(lower, L.tl_rect), "narrow bottom strip avoids tl_rect")
	assert_false(overlaps(lower, L.tr_rect), "narrow bottom strip avoids tr_rect")
	assert_false(overlaps(lower, L.bl_rect), "narrow bottom strip avoids bl_rect")
	assert_false(overlaps(lower, L.br_rect), "narrow bottom strip avoids br_rect")

	-- N142: TalentTrees desktop mode preserves original recalcHeights, mobile adds break_line & hit_text_h+2
	local TalentTrees = require "mod.dialogs.elements.TalentTrees"
	local function mk(name, brk)
		return {
			name = name, talent = name, break_line = brk,
			entity = { image = "x.png", toScreen = function() end },
			color = function() return { 255, 255, 255 } end,
			status = function() return { toString = function() return "1/5" end } end,
		}
	end
	local t_desk = { { name = "C", type = "t/c", rawname = function() return "C" end, color = function() return {0,200,0} end, shown = true, nodes = { mk("A", true), mk("B", false) } } }
	config.settings.mobile_ui = false
	mock_platform = "linux"
	local tt_pc = TalentTrees.new{ tiles = {}, tree = t_desk, width = 200, height = 200, frame_size = 50, header_min_h = 32, row_gap = 16, scrollbar = true, no_tooltip = true, tooltip = function() return "" end, on_use = function() end }
	assert_eq(t_desk[1].h, 32 + 16 + 50 + 16, "PC recalcHeights matches original non-break_line formula")
	assert_eq(tt_pc.scrollbar.max, tt_pc.max_h, "PC scrollbar.max equals max_h")

	config.settings.mobile_ui = true
	local tt_m = TalentTrees.new{ tiles = {}, tree = t_desk, width = 200, height = 200, frame_size = 50, header_min_h = 32, row_gap = 16, scrollbar = true, no_tooltip = true, tooltip = function() return "" end, on_use = function() end }
	tt_m:display(0, 0, 1, 0, 0)
	assert_eq(t_desk[1].h, 32 + (50 + 16 + 4) + (50 + 16) + 16, "mobile recalcHeights counts break_line row")
	local mz_a
	for _, mz in ipairs(tt_m.mousezones) do if mz.name == "A" then mz_a = mz end end
	assert_eq(mz_a.y2, mz_a.y1 + 50 + 16 + 2, "mobile mz.y2 aligns with rendered text bottom (+2)")
end)

-- =========================================================================
-- 16. M2/N145/N146/N147: Occupancy identity, Inspect action guard, updateTitle spy, nil strip, hide/slot range
-- =========================================================================
test("M2/N147: strict occupancy rejects empty/moved-visible/replaced actors, allows multi-tile, blocks stale Inspect", function()
	local Map = require "engine.Map"
	local Mobile = require "mod.class.uiset.Mobile"
	local MobileInspectCard = require "mod.class.uiset.MobileInspectCard"

	local enemy = { x = 10, y = 10, name = "Orc", life = 40, max_life = 80, dead = false }
	local other = { x = 10, y = 10, name = "Troll", life = 100, max_life = 100, dead = false }
	local grid = { [10] = { [10] = { [Map.ACTOR] = enemy } }, [11] = { [10] = {} } }
	local map = setmetatable({
		w = 50, h = 50,
		seens = function() return true end, -- all tiles visible!
		remembers = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			return grid[x] and grid[x][y] and grid[x][y][layer]
		end,
	})
	local player = { x = 9, y = 10, canSee = function() return true end, reactionToward = function() return -100 end }
	game.level = { map = map }
	game.player = player

	-- 1) Moved to another VISIBLE tile (11,10) -> rejected at (10,10)
	enemy.x = 11
	grid[10][10][Map.ACTOR] = nil
	grid[11][10][Map.ACTOR] = enemy
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, map, player), "moved-to-visible-tile rejected at old tile")
	local ev_moved = Mobile.evaluateTarget(player, game.level, { target = { x = 10, y = 10, entity = enemy }, target_type = { type = "bolt", range = 10 } })
	assert_eq(ev_moved.entity, nil, "evaluateTarget rejects stale moved actor at old tile")

	-- 2) Replaced by another actor at (10,10) -> rejected for original enemy
	grid[10][10][Map.ACTOR] = other
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, map, player), "replaced actor rejected")
	assert_true(MobileInspectCard.isActorStrictlyVisible(other, 10, 10, map, player), "replacement actor accepted")

	-- 3) Original tile cleared (empty) -> rejected
	grid[10][10][Map.ACTOR] = nil
	assert_false(MobileInspectCard.isActorStrictlyVisible(enemy, 10, 10, map, player), "empty tile rejected")

	-- 4) Multi-tile actor occupying both (10,10) and (11,10) -> accepted at both
	local boss = { x = 10, y = 10, name = "Dragon", life = 500, max_life = 500 }
	grid[10][10][Map.ACTOR] = boss
	grid[11][10][Map.ACTOR] = boss
	assert_true(MobileInspectCard.isActorStrictlyVisible(boss, 11, 10, map, player), "multi-tile actor accepted on secondary tile")

	-- 5) Stale Inspect action does NOT open CharacterSheet and calls real updateTitle("Inspect")
	local cs_opened = 0
	package.loaded["mod.dialogs.CharacterSheet"] = {
		new = function() cs_opened = cs_opened + 1; return {} end,
	}
	local title_calls = {}
	local closed = false
	local card = setmetatable({
		tmx = 10, tmy = 10, ix = 5, iy = 30,
		title = "Orc",
		_hp_actor = enemy,
		_hp_bar_rect = { x = 8, y = 8, w = 100, h = 14 },
		updateTitle = function(self, t)
			title_calls[#title_calls + 1] = t
			self.title = t
		end,
		close = function(self) closed = true end,
	}, { __index = MobileInspectCard })
	card:runAction({ id = "inspect", actor = enemy })
	assert_eq(cs_opened, 0, "CharacterSheet NOT opened for stale actor")
	assert_true(closed, "card closed on stale Inspect")
	assert_eq(card._hp_actor, nil, "_hp_actor cleared on stale Inspect")
	assert_eq(#title_calls, 1, "updateTitle called exactly once")
	assert_eq(title_calls[1], "Inspect", "updateTitle received 'Inspect'")
end)

test("N145/N146: computeTargetingInfoRect returns nil when cramped; bind checks hide & slot range", function()
	local Mobile = require "mod.class.uiset.Mobile"
	-- N145: vertical space exhausted AND horizontal gap < 80 -> returns nil
	local cramped_safe = { x = 0, y = 0, w = 240, h = 180 }
	local cramped_L = {
		gap = 6,
		tl_rect = { x = 0, y = 0, w = 100, h = 100 },
		tr_rect = { x = 140, y = 0, w = 100, h = 100 },
		bl_rect = { x = 0, y = 90, w = 100, h = 90 },
		br_rect = { x = 140, y = 90, w = 100, h = 90 },
		targeting = { block_rect = { x = 140, y = 90, w = 100, h = 90 } },
	}
	assert_eq(Mobile.computeTargetingInfoRect(cramped_safe, cramped_L, 20), nil, "returns nil when cramped (upper focus)")
	assert_eq(Mobile.computeTargetingInfoRect(cramped_safe, cramped_L, 160), nil, "returns nil when cramped (lower focus)")

	-- N146 / Batch 39: bind allows hide == true (e.g. Chants/Hymns) while aborting on hide == "always" or orig_slot out of [1, 12*pages]
	local ui = Mobile.new()
	local is_hidden = false
	local p = {
		nb_hotkey_pages = 2,
		hotkey = {},
		talents = { T_FLAME = 1, T_CHANT_OF_FORTITUDE = 1 },
		knowTalent = function() return true end,
		getTalentFromId = function(_, tid)
			if tid == "T_CHANT_OF_FORTITUDE" then
				return { id = tid, name = "Chant of Fortitude", mode = "sustained", hide = true }
			end
			return { id = tid, name = "Flame", mode = "activated", hide = is_hidden }
		end,
	}
	game.player = p
	last_popups = {}
	ui:openBindTalentForSlot(1, p)
	local found_chant = false
	for _, it in ipairs(last_popups[1].list) do
		if it.tid == "T_CHANT_OF_FORTITUDE" then found_chant = true break end
	end
	assert_true(found_chant, "Batch 39: hide == true sustained Chant is listed for hotkey binding")
	last_popups[1].fct({ name = "Chant of Fortitude", tid = "T_CHANT_OF_FORTITUDE" })
	assert_eq(p.hotkey[1] and p.hotkey[1][2], "T_CHANT_OF_FORTITUDE", "Batch 39: hide == true Chant binds to slot 1")

	p.hotkey[1] = nil
	last_popups = {}
	ui:openBindTalentForSlot(1, p)
	is_hidden = "always"
	last_popups[1].fct({ name = "Flame", tid = "T_FLAME" })
	assert_eq(p.hotkey[1], nil, "bind aborted when talent becomes hide == 'always'")

	is_hidden = false
	last_popups = {}
	ui:openBindTalentForSlot(20, p)
	p.nb_hotkey_pages = 1 -- max_slots shrinks to 12
	last_popups[1].fct({ name = "Flame", tid = "T_FLAME" })
	assert_eq(p.hotkey[20], nil, "bind aborted when slot exceeds max_slots")
end)

print(("Batch 30c-2 tests: %d passed, %d failed"):format(passed, failed))
if failed > 0 then orig_exit(1) end
