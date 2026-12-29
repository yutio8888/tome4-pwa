-- Unit tests for Batch 51b:
--   Module A: MobileHotkeyPicker + Mobile hotkey binding
--     A1. Fix "灵能捆绑" localization collision & zh-first UI labels (Bind/Clear/Cur/Unbind/filters)
--     A2. Deterministic grouped sorting (cur_slot -> base actions -> active by tree+tier -> inscriptions
--         -> sustained by tree+tier -> usable items equipped-first) + single-row filter bar
--         (All/Active/Sustained/Items), empty-category handling, user_tapped_idx reset on tab switch
--     A3. T_ATTACK + usable equipment/backpack items (vanilla {"inventory", name}, dedup, no is_object_use
--         duplicates, real item icon + getDesc(), openHotkeySlotMenu & unbind & stale snapshot for inventory)
--   Module B: Player status card HP / resource bars
--     B1. Balanced hp_h=15 / res_h=13 (1-col) & 12 (2-col)
--     B2. Multi-resource 2-column compact grid (>= 4 resources, up to 8) + ultra-short clamping preserving air
--     B3. Per-turn life regen (life_regen * bound(healing_factor, 0, 2.5)) & resource regen (+0.3/-2.0, 0 omitted)
--   Module C: Opus 5.5 P0 + P1 UX upgrades
--     C1. Mobile GameMenu high-frequency grouping & conditional entries (desktop 100% unchanged)
--     C2. Built-in scrollable Touch Controls Guide dialog & dynamic bilingual text
--     C3. Hotkey matrix instant press-state highlight + release/out/zone_gen clear + cur_sel clear
--     C5. GameOptions UI Scale live logical canvas readout + expected layout mode

local os_exit = os.exit
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	if modname:sub(1, 4) == "mod." then
		local p = "game/modules/tome/" .. modname:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(p)
		if f then return f end
	end
end)

local total_pass, total_fail = 0, 0
local scenarios_pass, scenarios_fail = 0, 0

local function assert_true(cond, msg)
	if cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected truthy"), 2) end
end
local function assert_false(cond, msg)
	if not cond then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error("ASSERT FAIL: " .. tostring(msg or "expected falsy"), 2) end
end
local function assert_eq(a, b, msg)
	if a == b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT EQ FAIL (%s): got %s, expected %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end
local function assert_ge(a, b, msg)
	if a >= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT GE FAIL (%s): got %s < %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end
local function assert_le(a, b, msg)
	if a <= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT LE FAIL (%s): got %s > %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
end

local function run_scenario(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		scenarios_pass = scenarios_pass + 1
		print("PASS: " .. name)
	else
		scenarios_fail = scenarios_fail + 1
		print("FAIL: " .. name .. "\n" .. tostring(err))
	end
end

local function make_class(methods)
	local cls = methods or {}
	cls.__index = cls
	cls.new = function(...)
		local obj = setmetatable({}, cls)
		if obj.init then obj:init(...) end
		return obj
	end
	return cls
end

-- =========================================================================
-- Minimal Engine Mocks (including colliding _t dictionary!)
-- =========================================================================
local mock_tr_map = {
	Bind = "灵能捆绑",
	Clear = "清除迷雾",
	Cur = "诅咒野狗",
	Unbind = "灵能解绑",
	Off = "关闭光环",
	Auto = "自动射击",
}
_G._t = function(s) return mock_tr_map[s] or s end
function string:tformat(...) return self:format(...) end
function string:toTString()
	local s = self
	return setmetatable({ s }, { __tostring = function() return s end })
end
function string:capitalize()
	return self:sub(1, 1):upper() .. self:sub(2)
end

_G.config = {
	settings = {
		mobile_ui = true,
		locale = "zh_hans",
		screen_zoom = 1.75,
		screen_zoom_user_set = false,
		mobile_hud_layout = "sidebar",
		mobile_hud_scale = 1.0,
		mobile_move_control = "dpad",
		mobile_map_tap_mode = "confirm",
		mobile_long_press_ms = 380,
		tome = {},
		cheat = false,
	},
}
package.loaded["config"] = _G.config
_G.profile = { auth = nil }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 }, GOLD = { r = 255, g = 215, b = 0 } }
_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end }

local mock_mobile = true
local mock_dp_scale = 1.0
local mock_win_w, mock_win_h = 1371, 617
local mock_real_w, mock_real_h = 2400, 1080
local mock_safe = { x = 60, y = 0, w = 1311, h = 617 }
local mock_hud_safe = nil
local drawn_quads = {}

local function make_font(sz)
	local h = sz or 16
	return setmetatable({}, {
		__index = {
			lineSkip = function() return h end,
			size = function(_, s) return #(tostring(s or "")) * 8, h end,
			draw = function(_, s)
				return { { w = #(tostring(s or "")) * 8, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } }
			end,
			setStyle = function() end,
		},
	})
end

_G.core = {
	display = {
		size = function() return mock_win_w, mock_win_h, false, false, mock_real_w, mock_real_h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		FBOActive = function() return true end,
		glScissor = function() end,
		newFont = function(_, sz) return make_font(sz) end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			drawn_quads[#drawn_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function() end,
	},
	game = { getTime = function() return 1000 end, getFrameTime = function() return 1000 end },
	key = { modState = function() return false end, setTextInput = function() end },
	mouse = { get = function() return 0, 0, 0 end, setTouchMouseEvents = function() return true end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
}

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return false end,
	isMobileOffline = function() return false end,
	isZhHans = function() return _G.config.settings.locale == "zh_hans" end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return mock_hud_safe or mock_safe end,
	getDisplayScale = function() return 2.625 end,
	dp = function(v) return v * mock_dp_scale end,
	bound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	minBound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	haptic = function() end,
	computeMobileZoom = function(win_w, win_h, safe_w, safe_h, display_scale)
		local scale = math.max(display_scale or 1, 1)
		local short_dp = math.min(win_w, win_h) / scale
		local target_h, min_w = (short_dp < 600) and 616 or 720, (short_dp < 600) and 1000 or 960
		local raw = math.min((safe_h or win_h) / target_h, (safe_w or win_w) / min_w)
		local stepped = math.floor(raw * 20 + 0.5) / 20
		return math.max(1.0, math.min(2.75, stepped))
	end,
}

local MockMouse = make_class{
	init = function(self) self.areas = {} end,
	reset = function(self) self.areas = {} end,
	registerZone = function(self, x, y, w, h, fct, mode, name)
		local d = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, mode = mode, name = name }
		table.insert(self.areas, 1, d)
		return d
	end,
	unregisterZone = function(self, name)
		for i = #self.areas, 1, -1 do
			if self.areas[i].name == name or self.areas[i] == name then table.remove(self.areas, i) end
		end
	end,
	getZone = function(self, name)
		for i = 1, #self.areas do
			if self.areas[i].name == name then return self.areas[i] end
		end
		return nil
	end,
}
package.loaded["engine.Mouse"] = MockMouse
package.loaded["engine.KeyBind"] = make_class{
	init = function(self) self.binds = {} end,
	reset = function(self) self.binds = {} end,
	addBind = function(self, k, fn) self.binds[k] = fn end,
	addBinds = function(self, t) for k, v in pairs(t) do self.binds[k] = v end end,
	addCommands = function() end,
	triggerVirtual = function(self, k) if self.binds[k] then self.binds[k]() end end,
}
package.loaded["engine.KeyCommand"] = make_class{ init = function() end, addBinds = function() end, addCommands = function() end }
package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, TRAP = 3, ACTOR = 4 }
package.loaded["engine.Shader"] = { allow = false, new = function() return nil end }
package.loaded["engine.TouchManager"] = { isSynthesizing = function() return true end }
package.loaded["engine.Tiles"] = make_class{ init = function() end }
package.loaded["engine.HotkeysIconsDisplay"] = make_class{ init = function() end, enableShadow = function() end, resize = function() end }
package.loaded["engine.FontPackage"] = {}
package.loaded["mod.dialogs.GraphicMode"] = { tiles_packs = {} }

package.loaded["engine.ui.Base"] = make_class{
	ui = "metal",
	init = function(self, t)
		self.font = make_font(16)
		self.mouse = MockMouse.new()
		self.key = require("engine.KeyBind").new()
		if self.generate then self:generate() end
	end,
	getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
	makeFrame = function() return { b2 = { h = 8 }, b4 = { w = 8 }, b6 = { w = 8 }, b8 = { h = 8 } } end,
	drawFrame = function() end,
}
package.loaded["engine.ui.Focusable"] = nil
require "engine.ui.Focusable"

package.loaded["engine.ui.Slider"] = make_class{
	init = function(self, t)
		self.w = 16; self.h = (t and t.size) or 100; self.pos = 0; self.max = (t and t.max) or 0
	end,
	display = function() end,
}
package.loaded["engine.ui.Separator"] = make_class{
	init = function(self, t)
		self.w = (t and t.dir == "vertical") and 8 or (t and t.size or 100)
		self.h = (t and t.dir == "vertical") and (t and t.size or 100) or 8
	end,
}
package.loaded["engine.ui.Button"] = make_class{
	init = function(self, t)
		self.text = t.text or ""
		self.fct = t.fct
		local natural_w = math.max(40, #self.text * 8)
		self.w = (t.width or natural_w) + 16
		self.h = 34
	end,
}
package.loaded["engine.ui.Textzone"] = make_class{
	init = function(self, t)
		self.w = t.width or 200
		self.h = t.height or 24
		self.text = t.text or ""
		self.scrollbar = t.scrollbar and { w = 16, pos = 0, max = 100 } or nil
	end,
	generate = function() end,
	switchItem = function(self, _, text) self.text = text end,
}
package.loaded["engine.ui.List"] = make_class{
	init = function(self, t)
		for k, v in pairs(t or {}) do self[k] = v end
	end,
}
package.loaded["engine.ui.TreeList"] = make_class{
	init = function(self, t)
		for k, v in pairs(t or {}) do self[k] = v end
	end,
	drawItem = function() end,
}
package.loaded["engine.ui.Tabs"] = make_class{
	init = function(self, t) self.h = 32; self.w = (t and t.width) or 200 end,
}
package.loaded["engine.dialogs.GetQuantity"] = make_class{}
package.loaded["engine.dialogs.GetQuantitySlider"] = make_class{}

local StubDialog = make_class{
	init = function(self, title, w, h)
		self.title = title
		self.w = w or 400
		self.h = h or 300
		self.ix = 16
		self.iy = 32
		self.iw = math.max(60, self.w - 32)
		self.ih = math.max(60, self.h - 48)
		self.uis = {}
		self.key = require("engine.KeyBind").new()
		self.mouse = MockMouse.new()
	end,
	loadUI = function(self, uis)
		self.uis = uis
		for _, u in ipairs(uis) do
			if u.right ~= nil then u.x = self.ix + self.iw - (u.ui.w or 0) - u.right
			else u.x = self.ix + (u.left or 0) end
			u.y = self.iy + (u.top or 0)
		end
	end,
	setupUI = function() end,
	resize = function() end,
	setFocus = function() end,
	replaceUI = function() end,
	simplePopup = function() end,
	yesnoPopup = function() end,
}
package.loaded["engine.ui.Dialog"] = StubDialog

package.loaded["mod.class.uiset.Minimalist"] = make_class{
	init = function(self)
		self.init_font = "/data/font/DroidSans.ttf"
		self.init_size_font = 16
		self.init_font_h = 20
		self.places = {
			player = { x = 0, y = 0, w = 200, h = 100, a = 1 },
			party = { x = 0, y = 100, w = 200, h = 60, a = 1 },
			buffs = { x = 0, y = 160, w = 200, h = 80, a = 1 },
			gamelog = { x = 0, y = 240, w = 200, h = 100, a = 1 },
			hotkeys = { x = 0, y = 600, w = 400, h = 80, a = 1 },
			minimap = { x = 1100, y = 0, w = 180, h = 140, a = 1 },
			tooltips = { x = 1100, y = 140, w = 180, h = 100, a = 1 },
		}
		self.mouse = MockMouse.new()
	end,
	setupDisplayMode = function() end,
	resizeIconsHotkeysToolbar = function() end,
	resetPlaces = function() end,
	displayBuffs = function() end,
	displayParty = function() end,
	displayHotkeys = function() end,
	display = function() end,
	checkGameOption = function() end,
}

-- =========================================================================
-- Scenario 1: Module A - No "灵能捆绑", deterministic grouping/sorting,
--             filter bar, T_ATTACK, usable inventory items bind & unbind
-- =========================================================================
run_scenario("1. Module A: zh-first labels, grouped sorting, filter bar, T_ATTACK, and usable item bind/unbind", function()
	package.loaded["mod.dialogs.MobileHotkeyPicker"] = nil
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	local registered, unregistered = {}, {}
	local item_toscreen_calls = 0

	local talents = {
		T_ATTACK = { id = "T_ATTACK", name = "普通攻击", mode = "activated", hide = "always", type = { "base/class", 1 } },
		T_SHOOT = { id = "T_SHOOT", name = "射击", mode = "activated", hide = true, type = { "technique/archery-base", 1 } },
		T_CLASS_B2 = { id = "T_CLASS_B2", name = "烈焰冲击", mode = "activated", type = { "spell/fire", 2 } },
		T_CLASS_A2 = { id = "T_CLASS_A2", name = "盾牌猛击", mode = "activated", type = { "technique/shield-offense", 2 } },
		T_CLASS_A1 = { id = "T_CLASS_A1", name = "致残一击", mode = "activated", type = { "technique/shield-offense", 1 } },
		T_GEN_1 = { id = "T_GEN_1", name = "相位之门", mode = "activated", type = { "spell/conveyance", 1 } },
		T_INF_1 = { id = "T_INF_1", name = "再生纹身", mode = "activated", type = { "inscriptions/infusions", 1 } },
		T_RUNE_1 = { id = "T_RUNE_1", name = "护盾符文", mode = "activated", type = { "inscriptions/runes", 1 } },
		T_SUS_2 = { id = "T_SUS_2", name = "火焰光环", mode = "sustained", type = { "spell/fire", 3 } },
		T_SUS_1 = { id = "T_SUS_1", name = "精准姿态", mode = "sustained", type = { "technique/shield-offense", 1 } },
		T_PASSIVE = { id = "T_PASSIVE", name = "重甲专精", mode = "passive", type = { "technique/combat-training", 1 } },
		T_OBJ_WRAP = { id = "T_OBJ_WRAP", name = "激活：治疗魔杖", mode = "activated", hide = "always", is_object_use = true, type = { "misc/objects", 1 } },
		T_INTERNAL = { id = "T_INTERNAL", name = "内部检查", mode = "activated", hide = "always", type = { "spell/other", 1 } },
	}
	local player_talents = {}
	for tid in pairs(talents) do player_talents[tid] = 1 end

	local function makeObj(disp_name, usable, desc, transmo, true_name)
		return {
			name = disp_name,
			true_name = true_name or disp_name,
			__transmo = transmo,
			use_power = usable and { name = "use" } or nil,
			canUseObject = function(self) return (not self.__transmo) and usable end,
			getName = function(self, t)
				if t and t.force_id then return self.true_name end
				return self.name
			end,
			getDesc = function(self) return desc or ("物品说明：" .. self.name) end,
			toScreen = function() item_toscreen_calls = item_toscreen_calls + 1 end,
		}
	end

	local wand_eq = makeObj("治疗魔杖", true, "恢复 150 点生命值。")
	-- M1: Unidentified item has distinct display name ("shining rod") vs force_id bind key ("rod of recall")
	local rod_eq = makeObj("shining rod", true, "一根发光的法杖。", false, "rod of recall")
	rod_eq.getUnidentifiedName = function(self) return self.name end
	local wand_bag_dup = makeObj("治疗魔杖", true, "背包中的重复魔杖")
	local totem_bag = makeObj("净水图腾", true, "清除一项物理异常。")
	totem_bag.isIdentified = function() return true end
	local plain_sword = makeObj("铁长剑", false, "普通武器")
	local transmo_wand = makeObj("宝箱魔杖", true, "在转化之盒中", true)
	-- N1: Usable item inside non-worn quick-swap slot must NOT be treated as equipped
	local qs_wand = makeObj("副手备用魔杖", true, "备用栏魔杖")

	local player = {
		nb_hotkey_pages = 2,
		INVEN_INVEN = "INVEN",
		INVEN_TOOL = "TOOL",
		INVEN_MAINHAND = "MAINHAND",
		INVEN_QS_MAINHAND = "QS_MAINHAND",
		inven = {
			TOOL = { wand_eq, rod_eq, worn = true },
			MAINHAND = { plain_sword, worn = true },
			QS_MAINHAND = { qs_wand, worn = false },
			INVEN = { wand_bag_dup, totem_bag, transmo_wand },
		},
		talents_types_def = {
			-- N2: Put locked tree BEFORE unlocked tree in talents_types_def; unlocked tree must still sort first!
			{ type = "spell/fire", generic = false, talents = { { id = "T_CLASS_B2" }, { id = "T_SUS_2" } } },
			{ type = "technique/shield-offense", generic = false, talents = { { id = "T_CLASS_A1" }, { id = "T_CLASS_A2" }, { id = "T_SUS_1" } } },
			{ type = "spell/conveyance", generic = true, talents = { { id = "T_GEN_1" } } },
		},
		knowTalentType = function(_, tt)
			-- spell/fire is locked (false), shield-offense & conveyance are unlocked (true)
			return tt ~= "spell/fire"
		end,
		hotkey = {
			[1] = { "talent", "T_CLASS_B2" },
			[14] = { "inventory", "净水图腾" },
		},
		talents = player_talents,
		knowTalent = function(self, tid) return (self.talents[tid] or 0) > 0 end,
		getTalentFromId = function(_, tid) return talents[tid] end,
		getTalentFullDescription = function(_, t) return "技能描述：" .. t.name end,
	}

	config.settings.locale = "zh_hans"
	_G.game = {
		w = 1371, h = 617,
		player = player,
		registerDialog = function(_, d) registered[#registered + 1] = d end,
		unregisterDialog = function(_, d) unregistered[#unregistered + 1] = d end,
	}

	local ui = Mobile.new()
	local d = ui:openHotkeySlotMenu(1, player)
	assert_true(d ~= nil, "MobileHotkeyPicker opened")

	-- A1: Verify NO "灵能捆绑" / colliding _t words in Chinese UI buttons!
	assert_eq(d.b_bind.text, "绑定", "Bind button is 绑定, NEVER 灵能捆绑")
	assert_false(d.b_bind.text:find("灵能", 1, true) ~= nil, "No 灵能捆绑 collision")
	assert_eq(d.b_unbind.text, "解除绑定", "Unbind button is 解除绑定")
	assert_true(d.filter_btns and d.filter_btns.all ~= nil and d.filter_btns.active ~= nil and d.filter_btns.sustained ~= nil and d.filter_btns.item ~= nil, "All 4 filter buttons present")

	-- A2 & A3: Verify exact deterministic order & exclusions
	local ids = {}
	for i = 1, #d.items do ids[#ids + 1] = d.items[i].kind .. ":" .. d.items[i].id end
	-- Excluded: T_PASSIVE, T_OBJ_WRAP (is_object_use), T_INTERNAL, plain_sword, transmo_wand, duplicate 治疗魔杖
	-- Expected order:
	--  1. talent:T_CLASS_B2 (is_cur_slot!)
	--  2. talent:T_ATTACK (base action 1)
	--  3. talent:T_SHOOT (base action 2)
	--  4. talent:T_CLASS_A1 (unlocked shield-offense tier 1)
	--  5. talent:T_CLASS_A2 (unlocked shield-offense tier 2)
	--  6. talent:T_GEN_1 (unlocked generic tree conveyance tier 1)
	--  7. talent:T_INF_1 (inscriptions/infusions)
	--  8. talent:T_RUNE_1 (inscriptions/runes)
	--  9. talent:T_SUS_1 (unlocked sustained shield-offense -> precedes locked spell/fire!)
	-- 10. talent:T_SUS_2 (locked sustained spell/fire -> after unlocked sustained tree, N2!)
	-- 11. inventory:rod of recall (equipped, UI display = "shining rod", bind key = "rod of recall", M1!)
	-- 12. inventory:治疗魔杖 (equipped, deduplicated vs backpack)
	-- 13. inventory:净水图腾 (backpack, bound on slot 14)
	-- Note: qs_wand in QS_MAINHAND (worn=false) is excluded by N1!
	assert_eq(#d.items, 13, "exact count = 13 (excludes passive, is_object_use, internal, unusable, transmo, dup, non-worn QS)")
	assert_eq(ids[1], "talent:T_CLASS_B2", "#1 currently bound slot item pinned first")
	assert_eq(ids[2], "talent:T_ATTACK", "#2 T_ATTACK allowed and at head of active")
	assert_eq(ids[3], "talent:T_SHOOT", "#3 T_SHOOT second base action")
	assert_eq(ids[4], "talent:T_CLASS_A1", "#4 active tree tier 1")
	assert_eq(ids[5], "talent:T_CLASS_A2", "#5 active tree tier 2")
	assert_eq(ids[6], "talent:T_GEN_1", "#6 generic active after class active")
	assert_eq(ids[7], "talent:T_INF_1", "#7 infusion after active talents")
	assert_eq(ids[8], "talent:T_RUNE_1", "#8 rune after infusion")
	assert_eq(ids[9], "talent:T_SUS_1", "N2: unlocked sustained tree precedes locked spell/fire")
	assert_eq(ids[10], "talent:T_SUS_2", "N2: locked sustained tree sorts after unlocked")
	assert_eq(ids[11], "inventory:rod of recall", "M1: unidentified item uses force_id=true bind key 'rod of recall'")
	assert_eq(d.items[11].name, "shining rod", "M1: unidentified item displays non-spoiler 'shining rod'")
	assert_true(d.items[11].is_equipped and d.items[12].is_equipped, "N1: worn=true items marked equipped")
	assert_eq(ids[13], "inventory:净水图腾", "#13 backpack item after equipped items")
	assert_eq(d.items[13].bound_slot, 14, "backpack item reports bound_slot = 14")

	-- M1: Bind unidentified item -> hotkey stores force_id='rod of recall', UI shows 'shining rod' (zero spoiler!)
	d.filter_btns.item.fct()
	assert_eq(#d.items, 3, "item filter has 3 usable items")
	-- Render item icons via real obj:toScreen
	item_toscreen_calls = 0
	d.c_grid:display(0, 0, 1, 0, 0)
	assert_eq(item_toscreen_calls, 3, "all 3 usable items rendered via obj:toScreen")
	d:selectIndex(1) -- shining rod / rod of recall
	assert_true(d.c_desc.text:find("shining rod", 1, true) ~= nil, "M1: detail shows non-spoiler display name")
	assert_false(d.c_desc.text:find("rod of recall", 1, true) ~= nil, "M1: detail NEVER leaks force_id true name")
	d:commitBind()
	assert_eq(player.hotkey[1][1], "inventory", "M1: slot 1 bound as vanilla kind='inventory'")
	assert_eq(player.hotkey[1][2], "rod of recall", "M1: hotkey[1][2] stores force_id=true key 'rod of recall'")
	local d_unid = ui:openHotkeySlotMenu(1, player)
	assert_eq(d_unid.cur_name, "shining rod", "M1: reopened slot cur_name displays 'shining rod' (no spoiler)")
	assert_true(d_unid.items[1].is_cur_slot and d_unid.items[1].id == "rod of recall", "M1: force_id key matches is_cur_slot")

	-- Filter switching resets user_tapped_idx and filters strictly
	d_unid.user_tapped_idx = 2
	d_unid.filter_btns.sustained.fct()
	assert_eq(d_unid.user_tapped_idx, nil, "switching filter resets user_tapped_idx to prevent misbind")
	assert_eq(#d_unid.items, 2, "sustained filter has 2 items")
	assert_eq(d_unid.items[1].id, "T_SUS_1", "sustained #1")
	assert_eq(d_unid.items[2].id, "T_SUS_2", "sustained #2")

	-- N5: Ultra-narrow/short rebuild that hides filter bar auto-resets active_filter back to "all"
	d_unid.iw = 140
	d_unid.ih = 96
	d_unid:reclampToSafeArea()
	assert_eq(d_unid.filter_btns, nil, "N5: filter bar hidden at ultra-compact 140x96")
	assert_eq(d_unid.active_filter, "all", "N5: hiding filter bar resets active_filter to 'all'")
	assert_eq(#d_unid.items, #d_unid.all_items, "N5: all items restored when filter bar hidden")

	-- Select backpack item 净水图腾 and inspect detail text (getDesc), bind & clear slot 14
	local d_bag = ui:openHotkeySlotMenu(1, player)
	d_bag.filter_btns.item.fct()
	d_bag:selectIndex(3)
	assert_true(d_bag.c_desc.text:find("清除一项物理异常", 1, true) ~= nil, "item detail panel renders obj:getDesc()")
	assert_true(d_bag.c_desc.text:find("背包物品", 1, true) ~= nil, "item detail panel labels backpack item")
	d_bag:commitBind()
	assert_eq(player.hotkey[1][1], "inventory", "slot 1 bound as vanilla kind='inventory'")
	assert_eq(player.hotkey[1][2], "净水图腾", "slot 1 bound to item name")
	assert_eq(player.hotkey[14], nil, "cross-slot duplicate of inventory item cleared at slot 14")

	-- Re-open slot 1 (currently bound to inventory item): cur_name & is_cur_slot & Unbind work!
	local d2 = ui:openHotkeySlotMenu(1, player)
	assert_eq(d2.cur_name, "净水图腾", "openHotkeySlotMenu resolves inventory cur_name")
	assert_eq(d2.items[1].kind, "inventory", "currently bound inventory item pinned to #1")
	assert_eq(d2.items[1].id, "净水图腾", "currently bound inventory item is 净水图腾")
	assert_true(d2.items[1].is_cur_slot, "inventory item marked is_cur_slot")

	-- Stale snapshot check on inventory slot unbind
	player.hotkey[1] = { "inventory", "rod of recall" }
	d2:commitUnbind()
	assert_eq(player.hotkey[1][2], "rod of recall", "stale snapshot rejects inventory unbind")

	-- Fresh open & unbind inventory slot succeeds
	local d3 = ui:openHotkeySlotMenu(1, player)
	d3:commitUnbind()
	assert_eq(player.hotkey[1], nil, "inventory slot unbound cleanly")

	-- Empty category filter safety (no items at all -> clicking Items shows friendly message, commitBind returns false)
	player.inven = { INVEN = {} }
	local d4 = ui:openHotkeySlotMenu(2, player)
	d4.filter_btns.item.fct()
	assert_eq(#d4.items, 0, "empty item category has 0 items")
	assert_true(d4.c_desc.text:find("暂无可使用物品", 1, true) ~= nil, "empty item category displays friendly prompt")
	assert_false(d4:commitBind(), "commitBind safely returns false on empty filtered category")
	d4.c_grid:display(0, 0, 1, 0, 0) -- renders empty state cleanly without error
end)

-- =========================================================================
-- Scenario 2: Module B - Balanced HP/Res heights, 2-col multi-resource grid,
--             and HP + Resource per-turn regen display
-- =========================================================================
run_scenario("2. Module B: balanced bar heights, 2-column multi-resource grid, and HP/resource regen values", function()
	package.loaded["engine.interface.ActorResource"] = nil
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	mock_dp_scale = 1.0
	config.settings.locale = "zh_hans"

	-- B1 & B3: 2 resources -> 1-column (hp_h=15, res_h=13), regen displayed with Minimalist formula
	local p_2res = {
		name = "测试者", level = 12, money = 50,
		life = 120, max_life = 120, life_regen = 0.7, healing_factor = 2.0, -- 0.7 * 2.0 = +1.4
		exp = 100, getExpChart = function() return 400 end,
		stamina = 85, max_stamina = 85, stamina_regen = 0.3,
		mana = 60, max_mana = 100, mana_regen = 0, -- 0 must NOT show +0.0
	}
	local ui = Mobile.new()
	local L = { is_sidebar = true, gap = 6, player_card = { x = 0, y = 4, w = 240, h = 80 }, tl_rect = { x = 0, y = 4, w = 240, h = 80 }, bl_rect = { x = 0, y = 400, w = 240, h = 160 } }
	local ch2, res2, _, _, _, hp_h2, _, res_h2, cols2 = ui:_computePlayerCardHeight(p_2res, L)
	assert_eq(hp_h2, 15, "B1: hp_h balanced to 15dp")
	assert_eq(res_h2, 13, "B1: single-column res_h balanced to 13dp")
	assert_eq(cols2, 1, "B2: <= 3 resources uses 1 column")
	assert_eq(#res2, 2, "2 resources collected")
	assert_eq(res2[1].text, "体力 85/85 +0.3", "B3: stamina shows +0.3 regen")
	assert_eq(res2[2].text, "法力 60/100", "B3: zero mana regen omitted cleanly")

	local bars = {}
	ui._drawBar = function(_, x, y, w, h, ratio, r, g, b, br, bg, bb, key, text)
		bars[#bars + 1] = { x = x, y = y, w = w, h = h, key = key, text = text }
	end
	ui:_drawPlayerCard(L, p_2res)
	assert_eq(bars[2].key, "hp", "HP bar drawn")
	assert_eq(bars[2].text, "生命 120/120 +1.4", "B3: HP bar shows life_regen * healing_factor = +1.4")

	-- Negative HP regen & healing_factor clamped at 2.5
	bars = {}
	p_2res.life_regen = -1.0
	p_2res.healing_factor = 3.0 -- clamped to 2.5 -> -2.5
	ui:_drawPlayerCard(L, p_2res)
	assert_eq(bars[2].text, "生命 120/120 -2.5", "B3: negative HP regen respects healing_factor 2.5 clamp")

	-- B2: Multi-resource class (air + 5 class resources = 6 resources) -> 2-column compact grid (3 rows!)
	local p_6res = {
		name = "多资源职业", level = 20, money = 100,
		life = 200, max_life = 200, life_regen = 0,
		air = 60, max_air = 100, air_regen = -2.0,
		stamina = 80, max_stamina = 100, stamina_regen = 0.5,
		mana = 90, max_mana = 120, mana_regen = 1.2,
		vim = 40, max_vim = 80, vim_regen = -0.3,
		positive = 50, max_positive = 100, positive_regen = 0.2,
		negative = 50, max_negative = 100, negative_regen = 0.2,
	}
	local ch6, res6, _, _, _, hp_h6, _, res_h6, cols6 = ui:_computePlayerCardHeight(p_6res, L)
	assert_eq(#res6, 6, "B2: all 6 resources preserved (no 4-resource truncation!)")
	assert_eq(res6[1].id, "air", "B2: air prioritized at index 1")
	assert_eq(cols6, 2, "B2: >= 4 resources switches to 2 columns")
	assert_eq(res_h6, 12, "B1: 2-column compact res_h = 12dp")
	assert_eq(ch6, 50 + 3 * (3 + 12), "B2: 6 resources take only 3 rows instead of 6")

	bars = {}
	ui:_drawPlayerCard(L, p_6res)
	-- bars[1]=XP, bars[2]=HP, bars[3..8]=6 resource bars arranged in 3 rows x 2 cols
	assert_eq(#bars, 8, "XP + HP + 6 resource bars drawn")
	assert_eq(bars[3].y, bars[4].y, "Row 1 left & right resource bars share Y")
	assert_true(bars[3].x + bars[3].w < bars[4].x, "Row 1 left & right bars disjoint horizontally")
	assert_eq(bars[3].text, "气 60/100", "2-col compact air bar omits regen suffix for readability")
	assert_eq(bars[4].text, "体 80/100", "2-col compact stamina bar omits regen suffix for readability")
	assert_eq(bars[6].text, "活 40/80", "2-col compact vim bar omits regen suffix for readability")
	assert_le(L.player_card.y + ch6, L.bl_rect.y - L.gap, "2-col card stays strictly above bl_rect")

	-- M2: Feedback pseudo-resource via REAL ActorResource.resources_def + knowTalent + getFeedbackDecay
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{ short_name = "stamina", name = "Stamina", talent = "T_STAMINA_POOL", regen_prop = "stamina_regen", color = "#ffcc80#" },
			{ short_name = "psi", name = "Psi", talent = "T_PSI_POOL", regen_prop = "psi_regen", color = "#5ab9f5#" },
		},
	}
	local p_fb = {
		T_FEEDBACK_POOL = "T_FEEDBACK_POOL",
		air = 50, max_air = 100, air_regen = -1.0,
		stamina = 70, max_stamina = 100, stamina_regen = 0.5,
		psi = 80, max_psi = 100, psi_regen = 0.2,
		psionic_feedback = 42, psionic_feedback_max = 100,
		knowTalent = function(_, tid)
			return tid == "T_STAMINA_POOL" or tid == "T_PSI_POOL" or tid == "T_FEEDBACK_POOL"
		end,
		getFeedback = function(self) return self.psionic_feedback end,
		getMaxFeedback = function(self) return self.psionic_feedback_max end,
		getFeedbackDecay = function() return 1.5 end,
	}
	local res_fb = Mobile.collectPlayerResources(p_fb, 8)
	assert_eq(#res_fb, 4, "M2: air + stamina + psi + feedback all collected")
	assert_eq(res_fb[1].id, "air", "M2: air still prepended first")
	assert_eq(res_fb[4].id, "feedback", "M2: Feedback pseudo-resource collected")
	assert_eq(res_fb[4].regen, -1.5, "M2: Feedback regen equals -getFeedbackDecay()")
	assert_eq(res_fb[4].text, "反馈 42/100 -1.5", "M2: Feedback full text includes negative decay")
	assert_eq(res_fb[4].compact_text, "反 42/100", "M2: Feedback 2-col compact text omits decay suffix for readability")
	p_fb._hide_resource_feedback = true
	local res_fb_hidden = Mobile.collectPlayerResources(p_fb, 8)
	assert_eq(#res_fb_hidden, 3, "M2: _hide_resource_feedback hides Feedback bar")
	package.loaded["engine.interface.ActorResource"] = nil

	-- M3: Floating ultra-short screen (1000x260) with 8 resources -> zero overlap between card, log_rect, and bl_rect!
	local L_fl = Mobile.computeLayout({ x = 0, y = 0, w = 1000, h = 260 }, { hud_layout = "floating", dpad_visible = true, hud_scale = 1.0 })
	assert_eq(L_fl.layout_mode, "floating", "M3: floating layout active at 1000x260")
	assert_true(L_fl.log_rect ~= nil, "M3: floating layout exposes log_rect")
	local p_8res = {
		name = "满资源", level = 50, money = 999,
		life = 500, max_life = 500, life_regen = 2.0,
		air = 50, max_air = 100,
		stamina = 80, max_stamina = 100, mana = 80, max_mana = 100,
		vim = 50, max_vim = 100, psi = 60, max_psi = 100,
		positive = 50, max_positive = 100, negative = 50, max_negative = 100,
		hate = 50, max_hate = 100,
	}
	ui.places = L_fl.places
	ui:_drawPlayerCard(L_fl, p_8res)
	local card_bot = L_fl.player_card.y + L_fl.player_card.h
	assert_le(card_bot, L_fl.bl_rect.y - L_fl.gap, "M3: 1000x260 floating card stays strictly above bl_rect")
	if L_fl.log_rect.h > 0 then
		assert_le(card_bot + L_fl.gap, L_fl.log_rect.y, "M3: floating log_rect sits strictly below dynamic card")
		assert_le(L_fl.log_rect.y + L_fl.log_rect.h, L_fl.bl_rect.y - L_fl.gap, "M3: floating log_rect stays above bl_rect")
	else
		assert_eq(L_fl.log_rect.a, 0, "M3: hidden floating log_rect sets a=0 when space < 1 line")
	end

	-- M3b: Taller floating screen (1000x460) keeps log_rect visible and strictly below 8-resource card & above bl_rect
	local L_fl_tall = Mobile.computeLayout({ x = 0, y = 0, w = 1000, h = 460 }, { hud_layout = "floating", dpad_visible = true, hud_scale = 1.0 })
	ui.places = L_fl_tall.places
	ui:_drawPlayerCard(L_fl_tall, p_8res)
	local tall_bot = L_fl_tall.player_card.y + L_fl_tall.player_card.h
	assert_true(L_fl_tall.log_rect.h > 0, "M3: 1000x460 floating retains visible combat log")
	assert_le(tall_bot + L_fl_tall.gap, L_fl_tall.log_rect.y, "M3: 1000x460 floating log_rect strictly below 8-res card")
	assert_le(L_fl_tall.log_rect.y + L_fl_tall.log_rect.h, L_fl_tall.bl_rect.y - L_fl_tall.gap, "M3: 1000x460 floating log_rect strictly above bl_rect")
end)

-- =========================================================================
-- Scenario 3: Module C1 & C2 - Mobile GameMenu priority grouping + Touch Help
-- =========================================================================
run_scenario("3. Module C1 & C2: Mobile GameMenu priority grouping (PC unchanged) and dynamic Touch Help", function()
	package.loaded["engine.dialogs.GameMenu"] = nil
	package.loaded["mod.class.uiset.Mobile"] = nil
	local GameMenu = require "engine.dialogs.GameMenu"
	local Mobile = require "mod.class.uiset.Mobile"

	local ui = Mobile.new()
	local fired_virtuals = {}
	local opened_dialogs = {}
	local map_opened = 0
	ui.openFullMap = function() map_opened = map_opened + 1 end

	local p_no_swap = {
		INVEN_MAINHAND = "MH", INVEN_OFFHAND = "OH",
		INVEN_QS_MAINHAND = "QS_MH", INVEN_QS_OFFHAND = "QS_OH",
		inven = { MH = { {} }, OH = {}, QS_MH = {}, QS_OH = {} },
		quickSwitchWeapons = function() end,
	}
	_G.game = {
		w = 1371, h = 617,
		__mod_info = { short_name = "tome" },
		player = p_no_swap,
		party = { m_list = { p_no_swap }, members = { [p_no_swap] = { control = "full" } } },
		dialogs = {},
		key = { triggerVirtual = function(_, act) fired_virtuals[#fired_virtuals + 1] = act end },
		registerDialog = function(self, d)
			opened_dialogs[#opened_dialogs + 1] = d
			self.dialogs[#self.dialogs + 1] = d
		end,
		unregisterDialog = function(self, d)
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then table.remove(self.dialogs, i) end
			end
		end,
	}

	-- Without swap set and single party member -> Swap Weapons & Select Party Member omitted
	local items_no_swap = ui:getMainMenuItems()
	local keys_no_swap = {}
	for i = 1, #items_no_swap do keys_no_swap[items_no_swap[i].key] = true end
	assert_true(keys_no_swap.mobile_quests, "Quest Log included")
	assert_false(keys_no_swap.mobile_swap, "Swap Weapons hidden when secondary set is empty")
	assert_false(keys_no_swap.mobile_party, "Select Party hidden for solo player")
	assert_true(keys_no_swap.mobile_touch_help, "Touch Controls Guide included")
	assert_false(keys_no_swap.mobile_map, "Batch 53: redundant Full Map removed from mobile menu")
	assert_false(keys_no_swap.mobile_msglog, "Batch 53: redundant Message Log removed from mobile menu")

	-- With populated swap set and 2 controllable party members -> both shown!
	local ally = { dead = false }
	p_no_swap.inven.QS_MH = { { name = "长弓" } }
	_G.game.party = { m_list = { p_no_swap, ally }, members = { [p_no_swap] = { control = "full" }, [ally] = { control = "full" } } }
	local items_full = ui:getMainMenuItems()

	local actions = {
		"resume",
		{ "Show Achievements", function() end },
		{ "Show known Lore", function() end },
		{ "Show ingredients", function() end },
		{ "Inventory", function() end },
		{ "Character Sheet", function() end },
		{ "Game Options", function() end },
		"keybinds", "language", "video", "sound", "save", "quit", "exit",
	}
	for i = #items_full, 1, -1 do table.insert(actions, 7, items_full[i]) end

	-- Mobile GameMenu ordering (Batch 53)
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local gm = GameMenu.new(actions)
	local pos = {}
	for i, it in ipairs(gm.list) do pos[it._key or it.name] = i end
	assert_eq(pos.resume, 1, "Resume is #1")
	assert_eq(pos.save, 2, "Save is #2")
	assert_eq(pos.quit, 3, "Main Menu is #3")
	assert_eq(pos.exit, 4, "Exit is #4")
	assert_eq(pos.mobile_quests, 5, "Quest Log is #5")
	assert_eq(pos.mobile_swap, 6, "Swap Weapons is #6")
	assert_eq(pos.mobile_party, 7, "Select Party is #7")
	assert_true(pos.mobile_party < pos.mobile_settings, "Mobile Settings sits in mid-section after party")
	assert_true(pos.mobile_settings < pos.mobile_touch_help, "Touch Controls Guide sits after Mobile Settings")
	assert_true(pos.mobile_touch_help < pos.Inventory, "Inventory moved to bottom low-freq section")
	assert_true(pos.Inventory < pos["Character Sheet"], "Character Sheet in bottom section")
	assert_true(pos["Character Sheet"] < pos.mobile_talents, "Use Talents in bottom section")
	assert_true(pos.mobile_map == nil, "Full Map omitted")
	assert_true(pos.mobile_msglog == nil, "Message Log omitted")

	-- Invoking Quest Log closes GameMenu and dispatches SHOW_QUESTS
	_G.game.dialogs = { gm }
	gm:use(gm.list[pos.mobile_quests])
	assert_eq(#_G.game.dialogs, 0, "Quest Log item closed GameMenu")
	assert_eq(fired_virtuals[#fired_virtuals], "SHOW_QUESTS", "Quest Log triggered SHOW_QUESTS")

	-- Invoking Touch Controls Guide closes GameMenu and opens scrollable Touch Help dialog (deduped)
	_G.game.dialogs = { gm }
	gm:use(gm.list[pos.mobile_touch_help])
	assert_eq(#_G.game.dialogs, 1, "Touch Controls Guide replaced GameMenu with help dialog")
	local help_dlg = _G.game.dialogs[1]
	assert_true(help_dlg._mobile_touch_help_dialog == true, "Touch Help dialog marker set")
	assert_true(help_dlg.c_help_text and help_dlg.c_help_text.scrollbar ~= nil, "Touch Help uses scrollable Textzone")
	assert_eq(ui:openTouchHelp(), help_dlg, "Duplicate openTouchHelp returns existing dialog without opening second")

	-- Desktop GameMenu order 100% untouched
	mock_mobile = false
	local gm_pc = GameMenu.new({
		"resume",
		{ "Show Achievements", function() end },
		{ "Inventory", function() end },
		"save", "quit", "exit",
	})
	assert_eq(gm_pc.list[1].name, "Resume", "Desktop #1 Resume")
	assert_eq(gm_pc.list[2].name, "Show Achievements", "Desktop #2 Show Achievements unchanged")
	assert_eq(gm_pc.list[3].name, "Inventory", "Desktop #3 Inventory unchanged")
	mock_mobile = true

	-- C2: Dynamic Touch Help text updates with settings & locale
	local zh_joy = Mobile.buildTouchHelpText{ zh = true, move_control = "joystick", hud_layout = "floating", map_tap_mode = "direct", long_press_ms = 500 }
	assert_true(zh_joy:find("虚拟摇杆", 1, true) ~= nil, "zh help reflects virtual joystick")
	assert_true(zh_joy:find("悬浮全屏", 1, true) ~= nil, "zh help reflects floating layout")
	assert_true(zh_joy:find("单击直接移动", 1, true) ~= nil, "zh help reflects direct map tap")
	assert_true(zh_joy:find("500ms", 1, true) ~= nil, "zh help reflects 500ms long press")
	assert_true(zh_joy:find("悬停预览", 1, true) ~= nil, "zh help documents dialog long-press hover preview")
	assert_false(zh_joy:find("任意弹窗", 1, true) ~= nil, "N3: zh help avoids overstating '任意弹窗'")

	local en_dpad = Mobile.buildTouchHelpText{ zh = false, move_control = "dpad", hud_layout = "sidebar", map_tap_mode = "confirm", long_press_ms = 300 }
	assert_true(en_dpad:find("D-Pad", 1, true) ~= nil, "en help reflects D-Pad")
	assert_true(en_dpad:find("Sidebar", 1, true) ~= nil, "en help reflects Sidebar")
	assert_true(en_dpad:find("300ms", 1, true) ~= nil, "en help reflects 300ms")
	assert_true(en_dpad:find("preview tooltips without clicking", 1, true) ~= nil, "en help documents standard dialog long-press preview")
end)

-- =========================================================================
-- Scenario 4: Module C3 - Hotkey matrix press-state visual feedback
-- =========================================================================
run_scenario("4. Module C3: hotkey matrix instant press-state highlight and clean release/cancel", function()
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"

	local ui = Mobile.new()
	local mouse = MockMouse.new()
	local hk_rect = { x = 1000, y = 300, w = 180, h = 240, cols = 3, rows = 4, slot_s = 60 }
	ui.layout = { hotkeys = hk_rect }
	ui.sizes = {}
	ui.hotkeys_display = { cur_sel = 5, onMouse = function(self) self.cur_sel = 2 end }
	ui.hotkeys_display_icons = { mobile_slot_offset = 0 }
	mouse:registerZone(1000, 300, 180, 240, function() end, nil, "hotkeys")
	_G.game = {
		player = { hotkey_page = 1, hotkey = {} },
		mouse = mouse,
	}

	-- First displayHotkeys attaches guarded zone + on_press
	ui:displayHotkeys(1, 0, 0)
	local hz = mouse:getZone("hotkeys")
	assert_true(type(hz.on_press) == "function", "hotkeys zone registers on_press")

	-- Press cell (col=1, row=2 -> slot 8 at x=1070, y=430)
	hz.on_press(true, 1070, 430, hz, "finger1")
	assert_eq(ui._hk_pressed_slot, 8, "on_press(true) tracks exact pressed slot 8")
	assert_eq(ui._hk_pressed_page_slot, 8, "on_press(true) tracks page slot 8")

	drawn_quads = {}
	ui:displayHotkeys(1, 0, 0)
	assert_true(#drawn_quads >= 5, "displayHotkeys renders overlay + 4 border quads for pressed slot")
	assert_eq(drawn_quads[2].x, 1060, "border x aligns with col 1 (1000 + 60)")
	assert_eq(drawn_quads[2].y, 420, "border y aligns with row 2 (300 + 120)")

	-- Release clears immediately
	hz.on_press(false, 1070, 430, hz, "finger1")
	assert_eq(ui._hk_pressed_slot, nil, "on_press(false) clears pressed slot")
	drawn_quads = {}
	ui:displayHotkeys(1, 0, 0)
	assert_eq(#drawn_quads, 0, "no press highlight rendered after release")

	-- Slide-out ("out") and zone_gen invalidation also clear press state
	hz.on_press(true, 1010, 310, hz, "finger2")
	assert_eq(ui._hk_pressed_slot, 1, "pressed slot 1")
	hz.fct("none", 0, 0, 0, 0, 0, 0, "out")
	assert_eq(ui._hk_pressed_slot, nil, "event=='out' clears pressed slot")

	hz.on_press(true, 1010, 310, hz, "finger3")
	ui:unregisterMobileZones(mouse)
	assert_eq(ui._hk_pressed_slot, nil, "unregisterMobileZones clears pressed slot")

	-- Tap clears lingering cur_sel
	hz.fct("left", 1010, 310, 0, 0, 10, 10, "button")
	assert_eq(ui.hotkeys_display.cur_sel, nil, "tap clears lingering hotkeys_display.cur_sel")
end)

-- =========================================================================
-- Scenario 5: Module C5 - GameOptions UI Scale live logical canvas readout
-- =========================================================================
run_scenario("5. Module C5: GameOptions UI Scale live logical canvas readout & expected layout mode", function()
	package.loaded["mod.dialogs.GameOptions"] = nil
	package.loaded["mod.class.uiset.Mobile"] = nil
	local GameOptions = require "mod.dialogs.GameOptions"

	mock_mobile = true
	config.settings.locale = "zh_hans"
	config.settings.screen_zoom = 1.75
	config.settings.screen_zoom_user_set = false
	config._pending_screen_zoom_user_set = nil
	config._pending_screen_zoom = nil
	config.settings.mobile_hud_layout = "sidebar"
	config.settings.mobile_hud_scale = 1.0
	mock_real_w, mock_real_h = 2400, 1080
	mock_win_w, mock_win_h = 1371, 617
	mock_safe = { x = 60, y = 0, w = 1311, h = 617 }
	mock_hud_safe = mock_safe
	_G.game = {
		w = 1371, h = 617,
		uiset = { layout = { layout_mode = "sidebar" } },
		saveSettings = function() end,
	}

	local desc_zh = GameOptions.formatScreenZoomDescription()
	assert_true(desc_zh:find("2400×1080 → 1371×617", 1, true) ~= nil, "zh readout shows physical -> logical canvas 2400×1080 → 1371×617")
	assert_true(desc_zh:find("缩放 1.75", 1, true) ~= nil, "zh readout shows current scale 1.75")
	assert_true(desc_zh:find("侧边栏", 1, true) ~= nil, "zh readout shows current layout mode 侧边栏")
	assert_true(desc_zh:find("重启后生效", 1, true) ~= nil, "zh readout shows pending after-restart preview")

	-- Cycle pending screen_zoom to 1.50 -> readout updates live to 1600×720
	config._pending_screen_zoom_user_set = true
	config._pending_screen_zoom = 1.50
	local desc_next = GameOptions.formatScreenZoomDescription()
	assert_true(desc_next:find("1.50 → 1600×720", 1, true) ~= nil, "pending 1.50 readout computes 1600×720")

	-- English locale readout
	config.settings.locale = "en_US"
	local desc_en = GameOptions.formatScreenZoomDescription()
	assert_true(desc_en:find("2400×1080 → 1371×617", 1, true) ~= nil, "en readout shows physical -> logical canvas")
	assert_true(desc_en:find("1.50 → 1600×720", 1, true) ~= nil, "en readout shows pending 1600×720")
	assert_true(desc_en:find("Sidebar", 1, true) ~= nil, "en readout shows Sidebar layout")

	-- Verify live update on screen_zoom fct() inside generateListMobile()
	config.settings.locale = "zh_hans"
	config._pending_screen_zoom_user_set = false
	config._pending_screen_zoom = nil
	local opts_dlg = setmetatable({
		c_desc = { w = 400, h = 400 },
		c_list = { drawItem = function() end },
	}, { __index = GameOptions })
	opts_dlg:generateListMobile()
	local zoom_item
	for i = 1, #opts_dlg.list do
		if opts_dlg.list[i].id == "screen_zoom" then zoom_item = opts_dlg.list[i]; break end
	end
	assert_true(zoom_item ~= nil, "screen_zoom option present in Mobile tab")
	assert_eq(zoom_item.status(), "自动", "Auto status uses zh-first 自动 (never colliding 自动射击)")
	zoom_item.fct(zoom_item)
	assert_eq(zoom_item.status(), "1.20", "cycling from Auto moves to 1.20")
	assert_true(tostring(zoom_item.zone.text):find("1.20 → 2000×900", 1, true) ~= nil, "cycling screen_zoom refreshes zone readout live")

	-- N4: Verify predictLayoutMode passes opts.dp scaled to target next_zoom (not stuck at current zoom!)
	local Mobile = require "mod.class.uiset.Mobile"
	local captured_dps = {}
	local orig_compute = Mobile.computeLayout
	Mobile.computeLayout = function(safe, opts)
		captured_dps[#captured_dps + 1] = opts and opts.dp and opts.dp(100) or nil
		return orig_compute(safe, opts)
	end
	config._pending_screen_zoom_user_set = true
	config._pending_screen_zoom = 1.20
	GameOptions.formatScreenZoomDescription()
	local dp_at_120 = captured_dps[#captured_dps]
	config._pending_screen_zoom = 2.00
	GameOptions.formatScreenZoomDescription()
	local dp_at_200 = captured_dps[#captured_dps]
	Mobile.computeLayout = orig_compute
	-- display_scale = 2.625 -> dp(100) at 1.20 = 219, at 2.00 = 131
	assert_eq(dp_at_120, 219, "N4: next_zoom=1.20 passes dp(100)=219")
	assert_eq(dp_at_200, 131, "N4: next_zoom=2.00 passes dp(100)=131")
	assert_true(dp_at_120 > dp_at_200, "N4: opts.dp changes dynamically with target next_zoom")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
