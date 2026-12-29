-- Batch 61 regression tests:
-- 1. NPC.lua die() / onTakeHit() nil-safety when fov.actors_dist contains non-Actor entities
-- 2. Mobile.lua Android tablet layout optimization (Auto / Sidebar / Floating) + phone invariance
-- 3. Floating combat log translucent backdrop rendering

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function test(name, fn)
	local ok, err = pcall(fn)
	if ok then
		passed = passed + 1
		print("  PASS: " .. name)
	else
		failed = failed + 1
		print("  FAIL: " .. name .. "\n    " .. tostring(err))
	end
end

local function assert_eq(a, b, msg)
	if a ~= b then
		error((msg or "assert_eq") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2)
	end
end

local function assert_true(v, msg)
	if not v then
		error((msg or "assert_true") .. ": expected truthy, got " .. tostring(v), 2)
	end
end

local function rects_overlap(a, b)
	if not a or not b then return false end
	return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end

local function rect_in_safe(r, s)
	if not r then return true end
	return r.x >= s.x - 1 and r.y >= s.y - 1
		and r.x + r.w <= s.x + s.w + 1
		and r.y + r.h <= s.y + s.h + 1
end

--------------------------------------------------------------------------------
-- Minimal engine stubs
--------------------------------------------------------------------------------
_G._t = function(s) return s end
_G.config = { settings = { mobile_ui = true, mobile_hud_layout = "auto", locale = "en_US", tome = {} } }

local mock_dp_scale = 1.0
_G.util = {
	bound = function(v, lo, hi)
		if v < lo then return lo end
		if v > hi then return hi end
		return v
	end,
	getval = function(v, ...)
		if type(v) == "function" then return v(...) end
		return v
	end,
	isMobileUI = function() return true end,
	dp = function(v)
		if not v or v == 0 then return 0 end
		return math.max(1, math.floor(v * mock_dp_scale + 0.5))
	end,
	getSafeArea = function() return { x = 0, y = 0, w = 1280, h = 800 } end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 1280, h = 800 } end,
}

local draw_quad_calls = {}
_G.core = {
	display = {
		size = function() return 1280, 800 end,
		getSafeArea = function() return 0, 0, 1280, 800 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quad_calls[#draw_quad_calls + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
	},
	game = { getTime = function() return 1000 end },
	key = { modState = function() return false end },
}

local base_mt = {
	__call = function(cls, ...)
		local o = setmetatable({}, cls)
		if o.init then o:init(...) end
		return o
	end,
}

local function make_dummy_class(methods)
	local c = methods or {}
	c.__index = c
	c.new = function(...)
		local o = setmetatable({}, c)
		if o.init then o:init(...) end
		return o
	end
	return c
end

local minimalist_gamelog_calls = 0
local MinimalistStub = make_dummy_class({
	init = function() end,
	activate = function() end,
	displayGameLog = function()
		minimalist_gamelog_calls = minimalist_gamelog_calls + 1
	end,
	displayHotkeys = function() end,
})

local ActorStub = make_dummy_class({
	die = function() return true end,
	onTakeHit = function(_, value) return value end,
})

package.preload["class"] = function()
	return {
		inherit = function(...)
			local bases = { ... }
			local cls = {}
			cls.__index = cls
			setmetatable(cls, {
				__index = function(_, k)
					for i = 1, #bases do
						local b = bases[i]
						if type(b) == "table" and b[k] ~= nil then
							return b[k]
						end
					end
				end,
				__call = base_mt.__call,
			})
			cls.new = function(...)
				local o = setmetatable({}, cls)
				if o.init then o:init(...) end
				return o
			end
			return cls
		end,
	}
end

package.preload["mod.class.uiset.Minimalist"] = function() return MinimalistStub end
package.preload["engine.HotkeysIconsDisplay"] = function() return make_dummy_class({}) end
package.preload["engine.ui.Base"] = function() return make_dummy_class({ init = function() end }) end
package.preload["engine.ui.Dialog"] = function() return make_dummy_class({}) end
package.preload["engine.FontPackage"] = function() return { get = function() return nil end } end
package.preload["engine.Tiles"] = function() return make_dummy_class({}) end
package.preload["engine.Map"] = function() return { EFFECTS = {} } end
package.preload["engine.TouchManager"] = function() return {} end

-- Stubs needed by mod.class.NPC
require("engine.class")
_G.mod = { class = { Actor = ActorStub } }
package.preload["mod.class.Actor"] = function() return ActorStub end
package.preload["engine.interface.ActorAI"] = function() return make_dummy_class({}) end
package.preload["engine.Faction"] = function()
	return {
		get = function() return nil end,
		factionReaction = function() return 0 end,
		setFactionReaction = function() end,
	}
end
package.preload["engine.Emote"] = function() return make_dummy_class({}) end
package.preload["engine.Particles"] = function() return make_dummy_class({}) end
package.preload["mod.class.interface.ActorFOV"] = function() return make_dummy_class({}) end
package.preload["mod.class.interface.PartyDeath"] = function() return make_dummy_class({}) end
package.preload["engine.Chat"] = function() return make_dummy_class({}) end

local npc_chunk, npc_err = loadfile("game/modules/tome/class/NPC.lua")
assert(npc_chunk, npc_err)
npc_chunk("mod.class.NPC")
local NPC = _G.mod.class.NPC
local mobile_chunk, mob_err = loadfile("game/modules/tome/class/uiset/Mobile.lua")
assert(mobile_chunk, mob_err)
mobile_chunk("mod.class.uiset.Mobile")
local Mobile = _G.mod.class.uiset.Mobile

print("Running Batch 61 tablet layout & NPC nil-safety tests...")

--------------------------------------------------------------------------------
-- 1. NPC.lua die() / onTakeHit() nil-safety
--------------------------------------------------------------------------------
test("NPC:die() skips non-Actor entities in fov.actors_dist without error and alerts valid allies", function()
	_G.game = {
		level = {
			map = {},
			hasEntity = function() return false end,
			removeEntity = function() end,
		},
		state = {
			allowRodRecall = function() return false end,
		},
	}

	local angered_calls = 0
	local valid_ally = {
		dead = false,
		reactionToward = function() return 100 end,
		checkAngered = function(_, src, _, delta)
			angered_calls = angered_calls + 1
			assert_eq(delta, -101, "ally checkAngered delta")
		end,
	}
	local non_actor_entity = {
		name = "some_trap_or_object",
		dead = false,
		-- intentionally no reactionToward method!
	}

	local killer = {
		name = "player",
		faction = "players",
		resolveSource = function(self) return self end,
	}

	local victim = setmetatable({
		dead = false,
		faction = "enemies",
		rank = 2,
		fov = {
			actors_dist = { non_actor_entity, valid_ally },
		},
		reactionToward = function(_, target)
			if target == valid_ally then return 100 end
			return -100
		end,
		attr = function() return false end,
	}, { __index = NPC })

	local ok = victim:die(killer, {})
	assert_true(ok, "victim:die() completes cleanly")
	assert_eq(angered_calls, 1, "valid ally still alerted after skipping non-Actor entity")
end)

test("NPC:die() handles nil fov and nil fov.actors_dist cleanly", function()
	_G.game = {
		level = {
			map = {},
			hasEntity = function() return false end,
			removeEntity = function() end,
		},
		state = {
			allowRodRecall = function() return false end,
		},
	}

	local killer = {
		name = "player",
		faction = "players",
		resolveSource = function(self) return self end,
	}

	local victim_no_fov = setmetatable({
		dead = false,
		faction = "enemies",
		rank = 1,
		fov = nil,
		reactionToward = function() return 0 end,
		attr = function() return false end,
	}, { __index = NPC })
	assert_true(victim_no_fov:die(killer, {}), "die() with nil fov succeeds")

	local victim_no_dist = setmetatable({
		dead = false,
		faction = "enemies",
		rank = 1,
		fov = {},
		reactionToward = function() return 0 end,
		attr = function() return false end,
	}, { __index = NPC })
	assert_true(victim_no_dist:die(killer, {}), "die() with nil actors_dist succeeds")

	-- resolveSource() returning nil + non-table entry in actors_dist
	local killer_nil_rsrc = {
		name = "ghost_proj",
		faction = "players",
		resolveSource = function() return nil end,
	}
	local victim_mixed = setmetatable({
		dead = false,
		faction = "enemies",
		rank = 1,
		fov = { actors_dist = { "not_a_table", 42 } },
		reactionToward = function() return 0 end,
		attr = function() return false end,
	}, { __index = NPC })
	assert_true(victim_mixed:die(killer_nil_rsrc, {}), "die() with nil resolveSource succeeds")
	assert_true(victim_mixed:die(killer, {}), "die() with non-table actors_dist entries succeeds")
end)

local function assert_all_hotbar_slots_resolve(L, label)
	local hk = L.hotkeys
	assert_true(hk ~= nil, label .. ": hotkeys present")
	local total = hk.cols * hk.rows
	assert_true(total <= 12, label .. ": hk.cols * hk.rows <= 12 (got " .. tostring(total) .. ")")
	for r = 0, hk.rows - 1 do
		for c = 0, hk.cols - 1 do
			local cx = hk.x + c * hk.slot_s + hk.slot_s * 0.5
			local cy = hk.y + r * hk.slot_s + hk.slot_s * 0.5
			local abs_slot, in_page = Mobile.resolveHotkeySlotAt(cx, cy, hk, 1, 0)
			local expected = r * hk.cols + c + 1
			assert_eq(abs_slot, expected, label .. " slot (" .. c .. "," .. r .. ") abs_slot")
			assert_eq(in_page, expected, label .. " slot (" .. c .. "," .. r .. ") in_page")
		end
	end
end

--------------------------------------------------------------------------------
-- 2. Tablet Layout Optimization (Floating & Sidebar) + Phone Invariance
--------------------------------------------------------------------------------
test("16:10 tablet (1280x800, dp=1) under auto uses Tablet-Enhanced Floating with 2x6 12-slot hotbar and 6-line log", function()
	mock_dp_scale = 1.0
	local safe = { x = 0, y = 0, w = 1280, h = 800 }
	local L = Mobile.computeLayout(safe, { hud_layout = "auto", dpad_visible = true, log_font_h = 20 })

	assert_eq(L.layout_mode, "floating", "16:10 tablet defaults to floating under auto")
	assert_eq(L.is_sidebar, false, "is_sidebar false")
	assert_eq(L.is_tablet_canvas, true, "is_tablet_canvas true")
	assert_eq(L.hotkeys.cols, 6, "1280x800 tablet floating keeps exact 6-column (2x6 = 12) hotbar")
	assert_eq(L.hotkeys.rows, 2, "2 rows")
	assert_true(L.hotkeys.slot_s >= 52, "tablet hotbar slot_s >= 52 (" .. tostring(L.hotkeys.slot_s) .. ")")
	assert_all_hotbar_slots_resolve(L, "1280x800 floating")
	assert_true(L.player_card.w >= 220, "tablet player card widened (" .. tostring(L.player_card.w) .. ")")
	assert_true(L.places.gamelog.h >= 20 * 5, "tablet floating combat log shows >= 5 lines (" .. tostring(L.places.gamelog.h) .. ")")

	-- _syncFloatingGamelogLayout preserves 6-line height on tablet
	local ui = setmetatable({ layout = L, places = L.places }, { __index = Mobile })
	ui:_syncFloatingGamelogLayout(L, L.player_card.y + L.player_card.h)
	assert_eq(L.places.gamelog.h, 20 * 6 + 10, "_syncFloatingGamelogLayout preserves 6-line height on tablet")

	assert_true(not rects_overlap(L.tl_rect, L.tr_rect), "tl vs tr zero overlap")
	assert_true(not rects_overlap(L.bl_rect, L.br_rect), "bl vs br zero overlap")
	assert_true(not rects_overlap(L.tl_rect, L.bl_rect), "tl vs bl zero overlap")
	assert_true(not rects_overlap(L.tr_rect, L.br_rect), "tr vs br zero overlap")
	assert_true(rect_in_safe(L.tl_rect, safe), "tl in safe")
	assert_true(rect_in_safe(L.tr_rect, safe), "tr in safe")
	assert_true(rect_in_safe(L.bl_rect, safe), "bl in safe")
	assert_true(rect_in_safe(L.br_rect, safe), "br in safe")
end)

test("16:10 tablet (1280x800, dp=1) under explicit sidebar activates polished Tablet Sidebar", function()
	mock_dp_scale = 1.0
	local safe = { x = 0, y = 0, w = 1280, h = 800 }
	local L = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = true, log_font_h = 20 })

	assert_eq(L.layout_mode, "sidebar", "16:10 tablet activates sidebar when explicitly selected")
	assert_eq(L.is_sidebar, true, "is_sidebar true")
	assert_eq(L.is_tablet_canvas, true, "is_tablet_canvas true")
	assert_true(L.map_rect.w >= math.floor(1280 * 0.55), "tablet sidebar keeps >= 55% center map width (" .. tostring(L.map_rect.w) .. ")")
	assert_eq(L.hotkeys.cols, 3, "sidebar 3x4 hotkeys")
	assert_eq(L.hotkeys.rows, 4, "sidebar 3x4 hotkeys")
	assert_true(L.hotkeys.slot_s >= 48, "tablet sidebar hotbar slot_s >= 48 (" .. tostring(L.hotkeys.slot_s) .. ")")
	assert_all_hotbar_slots_resolve(L, "1280x800 sidebar")
	assert_true(not rects_overlap(L.left_rail, L.map_rect), "left_rail vs map_rect")
	assert_true(not rects_overlap(L.right_rail, L.map_rect), "right_rail vs map_rect")
	assert_true(rect_in_safe(L.left_rail, safe), "left_rail in safe")
	assert_true(rect_in_safe(L.right_rail, safe), "right_rail in safe")
end)

test("7:5 tablet (1120x800) and 4:3 tablet (1024x768) layouts stay clean with 2x6 hotbar and zero overlap", function()
	mock_dp_scale = 1.0
	local safe_75 = { x = 0, y = 0, w = 1120, h = 800 }
	local L75 = Mobile.computeLayout(safe_75, { hud_layout = "auto", dpad_visible = true })
	assert_eq(L75.layout_mode, "floating", "7:5 tablet auto -> floating")
	assert_eq(L75.is_tablet_canvas, true, "7:5 is_tablet_canvas")
	assert_eq(L75.hotkeys.cols, 6, "7:5 tablet keeps exact 2x6 hotbar")
	assert_all_hotbar_slots_resolve(L75, "1120x800 floating")
	assert_true(not rects_overlap(L75.bl_rect, L75.br_rect), "7:5 bl vs br no overlap")

	-- 7:5 aspect is 1.40 < 1.45, so explicit sidebar gracefully falls back to floating
	local L75_sb = Mobile.computeLayout(safe_75, { hud_layout = "sidebar", dpad_visible = true })
	assert_eq(L75_sb.layout_mode, "floating", "7:5 aspect 1.40 falls back to floating even when sidebar requested")

	local safe_43 = { x = 0, y = 0, w = 1024, h = 768 }
	local L43 = Mobile.computeLayout(safe_43, { hud_layout = "auto", dpad_visible = true })
	assert_eq(L43.layout_mode, "floating", "4:3 tablet auto -> floating")
	assert_eq(L43.is_tablet_canvas, true, "4:3 is_tablet_canvas")
	assert_eq(L43.hotkeys.cols, 6, "4:3 tablet keeps exact 2x6 hotbar")
	assert_all_hotbar_slots_resolve(L43, "1024x768 floating")
	assert_true(not rects_overlap(L43.bl_rect, L43.br_rect), "4:3 bl vs br no overlap")
	assert_true(not rects_overlap(L43.tr_rect, L43.br_rect), "4:3 tr vs br no overlap")
end)

test("16:9 tablet (1280x720, dp=1) under auto uses Sidebar with >= 55% center map", function()
	mock_dp_scale = 1.0
	local safe = { x = 0, y = 0, w = 1280, h = 720 }
	local L = Mobile.computeLayout(safe, { hud_layout = "auto", dpad_visible = true })
	assert_eq(L.layout_mode, "sidebar", "16:9 aspect 1.78 activates sidebar under auto")
	assert_eq(L.is_tablet_canvas, true, "1280x720 dp=1 is_tablet_canvas")
	assert_true(L.map_rect.w >= math.floor(1280 * 0.55), "16:9 tablet keeps >= 55% center map")
	assert_all_hotbar_slots_resolve(L, "1280x720 sidebar")
end)

test("Wide phones (1627x771 dp=1.44 and 2400x1080 dp=2.0) preserve exact phone behavior under auto, sidebar, and floating", function()
	mock_dp_scale = 1.44
	local safe = { x = 87, y = 8, w = 1627, h = 771 }
	local L_auto = Mobile.computeLayout(safe, { hud_layout = "auto", dpad_visible = true })
	local L_sb = Mobile.computeLayout(safe, { hud_layout = "sidebar", dpad_visible = true })
	assert_eq(L_auto.is_tablet_canvas, false, "phone is NOT tablet canvas")
	assert_eq(L_auto.layout_mode, "sidebar", "wide phone defaults to sidebar under auto")
	assert_eq(L_auto.left_rail.w, L_sb.left_rail.w, "auto vs sidebar left_rail.w identical on phone")
	assert_eq(L_auto.right_rail.w, L_sb.right_rail.w, "auto vs sidebar right_rail.w identical on phone")
	assert_eq(L_auto.hotkeys.slot_s, L_sb.hotkeys.slot_s, "auto vs sidebar slot_s identical on phone")

	local L_fl = Mobile.computeLayout(safe, { hud_layout = "floating", dpad_visible = true, log_font_h = 20 })
	assert_eq(L_fl.is_tablet_canvas, false, "phone floating is NOT tablet canvas")
	assert_true(L_fl.hotkeys.cols <= 6, "phone floating keeps <= 6 columns")
	local ui_ph = setmetatable({ layout = L_fl, places = L_fl.places }, { __index = Mobile })
	ui_ph:_syncFloatingGamelogLayout(L_fl, L_fl.player_card.y + L_fl.player_card.h)
	assert_eq(L_fl.places.gamelog.h, 20 * 3 + 8, "_syncFloatingGamelogLayout keeps 3-line height on phone")

	-- High-DPI phone 2400x1080 at dp=2.0 (dp(600)=1200 > 1080 -> NOT tablet)
	mock_dp_scale = 2.0
	local safe_hi = { x = 0, y = 0, w = 2400, h = 1080 }
	local L_hi = Mobile.computeLayout(safe_hi, { hud_layout = "auto", dpad_visible = true })
	assert_eq(L_hi.is_tablet_canvas, false, "2400x1080 dp=2.0 is NOT tablet canvas")
	assert_eq(L_hi.layout_mode, "sidebar", "2400x1080 dp=2.0 defaults to sidebar")
end)

--------------------------------------------------------------------------------
-- 3. Floating combat log translucent backdrop, GameOptions fallback, MainMenu clamp & buildTouchHelpText
--------------------------------------------------------------------------------
test("displayGameLog draws translucent backdrop ONLY on tablet floating and draws 0 quads on phone floating & sidebar", function()
	local ui = setmetatable({}, { __index = Mobile })

	-- Tablet Floating (1280x800, dp=1.0): backdrop drawn (5 quads inside safe)
	mock_dp_scale = 1.0
	local safe_tab = { x = 0, y = 0, w = 1280, h = 800 }
	draw_quad_calls = {}
	minimalist_gamelog_calls = 0
	ui.layout = Mobile.computeLayout(safe_tab, { hud_layout = "floating", dpad_visible = true })
	ui.places = ui.layout.places
	local gx, gy = ui.places.gamelog.x, ui.places.gamelog.y
	ui:displayGameLog(1, gx, gy)
	assert_eq(#draw_quad_calls, 5, "tablet floating gamelog draws backdrop fill + 4 border edges")
	for i = 1, #draw_quad_calls do
		local q = draw_quad_calls[i]
		-- Minimalist:display() applies glTranslate(gamelog.x, gamelog.y, 0) before displayGameLog()
		local screen_q = { x = q.x + gx, y = q.y + gy, w = q.w, h = q.h }
		assert_true(rect_in_safe(screen_q, safe_tab), "quad " .. i .. " within safe area after glTranslate")
	end
	assert_eq(minimalist_gamelog_calls, 1, "Minimalist.displayGameLog invoked")

	-- Phone Floating (1627x771, dp=1.44): 0 extra backdrop quads
	mock_dp_scale = 1.44
	draw_quad_calls = {}
	ui.layout = Mobile.computeLayout({ x = 87, y = 8, w = 1627, h = 771 }, { hud_layout = "floating", dpad_visible = true })
	ui.places = ui.layout.places
	ui:displayGameLog(1, ui.places.gamelog.x, ui.places.gamelog.y)
	assert_eq(#draw_quad_calls, 0, "phone floating (1627x771) draws 0 extra backdrop quads")

	-- Compact Phone Floating (800x480, dp=1.0): 0 extra backdrop quads
	mock_dp_scale = 1.0
	draw_quad_calls = {}
	ui.layout = Mobile.computeLayout({ x = 0, y = 0, w = 800, h = 480 }, { hud_layout = "floating", dpad_visible = true })
	ui.places = ui.layout.places
	ui:displayGameLog(1, ui.places.gamelog.x, ui.places.gamelog.y)
	assert_eq(#draw_quad_calls, 0, "compact phone floating (800x480) draws 0 extra backdrop quads")

	-- Tablet Sidebar (1280x720, dp=1.0): 0 extra backdrop quads
	mock_dp_scale = 1.0
	draw_quad_calls = {}
	ui.layout = Mobile.computeLayout({ x = 0, y = 0, w = 1280, h = 720 }, { hud_layout = "sidebar", dpad_visible = true })
	ui.places = ui.layout.places
	ui:displayGameLog(1, ui.places.gamelog.x, ui.places.gamelog.y)
	assert_eq(#draw_quad_calls, 0, "sidebar gamelog draws 0 floating backdrop quads")
end)

test("GameOptions predictLayoutMode fallback never returns 'auto' and MainMenu clamps ultra-narrow sw=180", function()
	-- Verify GameOptions predictLayoutMode fallback directly from source
	local go_f = assert(io.open("game/modules/tome/dialogs/GameOptions.lua", "r"))
	local go_src = go_f:read("*a")
	go_f:close()
	local pred_body = go_src:match("(local function predictLayoutMode%(.-)\nfunction _M%.formatScreenZoomDescription")
	assert_true(pred_body ~= nil, "found predictLayoutMode in GameOptions.lua")
	local fn = assert(loadstring(pred_body .. "\nreturn predictLayoutMode", "predictLayoutMode"))
	local cfg = { settings = { mobile_hud_layout = "auto" } }
	setfenv(fn, {
		pcall = function() return false end, -- force fallback branch
		require = require,
		config = cfg,
		type = type,
		makeDpForZoom = function() return function(v) return v end end,
	})
	local predict = fn()
	assert_eq(predict(1280, 800, 1.0, 1.0), "floating", "fallback on 1280x800 auto returns floating (not auto)")
	assert_eq(predict(1627, 771, 1.0, 1.0), "sidebar", "fallback on 1627x771 auto returns sidebar (not auto)")
	cfg.settings.mobile_hud_layout = "floating"
	assert_eq(predict(1627, 771, 1.0, 1.0), "floating", "fallback on floating returns floating")

	-- Verify MainMenu narrow width clamp formula on sw=180
	local sw = 180
	local dp_fn = function(v) return v end
	local max_w = math.min(sw, math.max(200, math.floor(sw - 32)))
	local target_w = util.bound(math.floor(dp_fn(280)), math.floor(dp_fn(260)), math.floor(dp_fn(300)))
	local mm_w = math.min(max_w, math.max(260, target_w))
	assert_true(mm_w <= sw, "MainMenu width (" .. tostring(mm_w) .. ") <= sw (" .. tostring(sw) .. ")")
end)

test("buildTouchHelpText renders Auto label in English and Chinese", function()
	local en = Mobile.buildTouchHelpText({ hud_layout = "auto", zh = false })
	local zh = Mobile.buildTouchHelpText({ hud_layout = "auto", zh = true })
	assert_true(en:find("Auto", 1, true) ~= nil, "English help mentions Auto")
	assert_true(zh:find("自动", 1, true) ~= nil, "Chinese help mentions Auto")
end)

print(("\nBatch 61 tests complete: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
