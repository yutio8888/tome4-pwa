-- Unit tests for Batch 37:
--   1. direct_draw icon bounded to min(w-4, h-4) with exact clipping & no char column on mobile
--   2. Complete Chinese button labels (zh_hans) with zero English fallback
--   3. Flattened bottom action bar, transmo chest direct equip + To Bag + Transmogrify,
--      hide More... when no extra actions, Drop pinned far right, picker mode Select only
--   4. Stale object-reference rejection on flattened actions (M1/M2/N114)
--   5. AndroidManifest.xml label="ToME4" & launcher icon present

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

-- =========================================================================
-- Minimal Engine Mocks
-- =========================================================================
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:toTString()
	local s = self
	return setmetatable({ s }, { __tostring = function() return s end })
end

_G.config = { settings = { mobile_ui = true, locale = "zh_hans", tome = {}, cheat = false } }
_G.profile = { auth = nil }
_G.colors = { WHITE = { r = 255, g = 255, b = 255 }, GOLD = { r = 255, g = 215, b = 0 }, LIGHT_GREEN = { r = 0, g = 255, b = 0 }, LIGHT_RED = { r = 255, g = 0, b = 0 } }
_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end, percent = function() return false end }

local mock_mobile = true
local mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
local mock_dp_scale = 1.44

_G.core = {
	display = {
		size = function() return 1707, 771 end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		FBOActive = function() return true end,
		newFont = function(_, sz)
			local h = sz or 16
			return setmetatable({}, {
				__index = {
					lineSkip = function() return h end,
					size = function(_, s) return #(tostring(s or "")) * 8, h end,
					draw = function() return { { w = 40, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } } end,
					setStyle = function() end,
					getStyle = function() return "normal" end,
				},
			})
		end,
		newSurface = function(w, h)
			return setmetatable({ w = w, h = h, erase = function() end, glTexture = function() return { toScreenFull = function() end }, w, h end }, { __index = {} })
		end,
		drawQuad = function() end,
	},
	game = { getTime = function() return 1000 end, getFrameTime = function() return 1000 end },
	key = { modState = function() return false end, setTextInput = function() end },
	mouse = { get = function() return 0, 0, 0 end },
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
}

local lpeg_mt
lpeg_mt = {
	__add = function() return setmetatable({}, lpeg_mt) end,
	__sub = function() return setmetatable({}, lpeg_mt) end,
	__mul = function() return setmetatable({}, lpeg_mt) end,
	__pow = function() return setmetatable({}, lpeg_mt) end,
	__div = function() return setmetatable({}, lpeg_mt) end,
	__mod = function() return setmetatable({}, lpeg_mt) end,
	__unm = function() return setmetatable({}, lpeg_mt) end,
	__call = function() return setmetatable({}, lpeg_mt) end,
}
local lpeg_fn = function() return setmetatable({}, lpeg_mt) end
package.loaded["lpeg"] = setmetatable({}, { __index = function() return lpeg_fn end })
_G.lpeg = package.loaded["lpeg"]

require "engine.class"
require "engine.utils"
util.isMobileUI = function() return mock_mobile end
util.isAndroid = function() return mock_mobile end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h, l = mock_safe.x, t = mock_safe.y, r = 0, b = 0 } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end

-- Lightweight UI mocks
local KeyBindMock = class.make({})
function KeyBindMock:init() self.virtuals = {}; self.actions = {}; self.commands = {} end
function KeyBindMock:reset() self.virtuals = {}; self.actions = {}; self.commands = {} end
function KeyBindMock:addBind(v, fn) self.virtuals[v] = fn end
function KeyBindMock:addBinds(t) for k, v in pairs(t) do self.virtuals[k] = v end end
function KeyBindMock:addCommands(t) for k, v in pairs(t) do self.commands[k] = v end end
function KeyBindMock:triggerVirtual(v) if self.virtuals[v] then self.virtuals[v](); return true end; return false end
function KeyBindMock:unicodeInput() end
package.loaded["engine.KeyBind"] = KeyBindMock

local MouseMock = class.make({})
function MouseMock:init() self.areas = {} end
function MouseMock:reset() self.areas = {} end
function MouseMock:allowDownEvent() end
function MouseMock:registerZone(x, y, w, h, fct, mode, name)
	local z = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, name = name }
	self.areas[#self.areas + 1] = z
	return z
end
function MouseMock:unregisterZone() end
package.loaded["engine.Mouse"] = MouseMock

local DialogStub = class.make({})
DialogStub.font = core.display.newFont("default", 16)
DialogStub.font_h = 16
DialogStub.font_bold = DialogStub.font
DialogStub.font_bold_h = 16
function DialogStub:init(title, w, h)
	self.title, self.w, self.h = title, w, h
	self.ix, self.iy, self.iw, self.ih = 5, 24, w - 10, h - 30
	self.key = KeyBindMock.new()
	self.mouse = MouseMock.new()
	self.font = core.display.newFont("default", 16)
	self.font_h = 16
	self.uis = {}
	self.ui_by_ui = {}
end
function DialogStub:resize(w, h) self.w, self.h, self.iw, self.ih = w, h, w - 10, h - 30 end
function DialogStub:generate() end
function DialogStub:loadUI(t)
	self.uis = t
	self.ui_by_ui = {}
	for _, entry in ipairs(t) do
		if entry.ui then
			entry.x = entry.left and (self.ix + (type(entry.left) == "number" and entry.left or 0))
				or (entry.right and (self.ix + self.iw - (entry.ui.w or 0) - entry.right) or self.ix)
			entry.hidden = entry.ui.hide and true or false
			self.ui_by_ui[entry.ui] = entry
		end
	end
end
function DialogStub:toggleDisplay(ui, show)
	if self.ui_by_ui and self.ui_by_ui[ui] then
		self.ui_by_ui[ui].hidden = not show
	end
end
function DialogStub:setFocus() end
function DialogStub:setupUI() end
function DialogStub:triggerHook() end
function DialogStub:updateTitle() end
function DialogStub:simplePopup(_, msg) self._last_popup = msg end
function DialogStub:yesnoPopup(_, msg, fct) self._last_yesno = { msg = msg, fct = fct } end
function DialogStub:listPopup(title, text, list, w, h, fct) DialogStub._last_list_popup = { title = title, text = text, list = list, fct = fct } end
function DialogStub:makeKeyChar(i) return string.char(96 + ((i - 1) % 26) + 1) end
package.loaded["engine.ui.Dialog"] = DialogStub
package.loaded["engine.ui.Base"] = { ui = "metal", font = core.display.newFont("default", 16), font_h = 16 }
package.loaded["engine.ui.Button"] = {
	new = function(t)
		local btn = {
			text = t.text or "",
			w = (t.width or 80) + 16,
			h = t.height or 34,
			disabled = t.disabled or false,
			hide = t.hide or false,
			fct = t.fct,
			generate = function() end,
		}
		return btn
	end,
}
package.loaded["engine.ui.Tab"] = { new = function(t) return { w = 70, h = 28, title = t.title, selected = t.default } end }
package.loaded["engine.ui.Separator"] = { new = function() return { w = 8, h = 200 } end }
package.loaded["engine.ui.Textzone"] = { new = function(t) return { w = t.width or 200, h = t.height or 24 } end }
package.loaded["engine.ui.TextzoneList"] = { new = function(t) return { w = t.width or 200, h = t.height or 200, erase = function() end, switchItem = function() end, createItem = function() end } end }
package.loaded["engine.ui.EquipDoll"] = { new = function(t) return { w = math.floor(300 * (t.scale or 1)), h = math.floor(420 * (t.scale or 1)), drag_enable = t.drag_enable, uis = {} } end }
package.loaded["engine.ui.ListColumns"] = {
	new = function(t)
		return {
			w = t.width, h = t.height, columns = t.columns, list = t.list or {}, sel = 1,
			fct = t.fct, on_select = t.select, generate = function() end,
			setList = function(self, l) self.list = l or {} end,
			scrollbar = { pos = 0, max = 100 },
		}
	end,
}
package.loaded["engine.ui.Inventory"] = {
	new = function(t)
		local inv = {
			w = t.width, h = t.height, columns = t.columns, inven = t.inven,
			special_bg = t.special_bg,
			fct = t.fct, on_select = t.select, inven_list = {},
			c_inven = { list = {}, sel = 1, scrollbar = { pos = 0, max = 100 } },
		}
		function inv:generateList()
			self.inven_list = {}
			for i, o in ipairs(self.inven or {}) do
				self.inven_list[i] = { object = o, inven = t.actor.INVEN_INVEN, item = i }
			end
			self.c_inven.list = self.inven_list
		end
		inv:generateList()
		return inv
	end,
}
package.loaded["engine.dialogs.GetQuantity"] = { new = function(_, _, _, _, cb) return { cb = cb } end }
package.loaded["engine.dialogs.GetText"] = { new = function(_, _, _, _, cb) return { cb = cb } end }
package.loaded["engine.Map"] = { tiles = { loadImage = function() return nil end } }
_G.engine = { interface = { PlayerHotkeys = { bindAllHotkeys = function() end } } }

local function makeObj(name, opts)
	opts = opts or {}
	local draw_calls = {}
	return {
		name = name,
		type = opts.type or "misc",
		encumber = opts.encumber or 1,
		__transmo = opts.transmo or false,
		__tagged = opts.tagged or nil,
		plot = opts.plot or false,
		no_drop = opts.no_drop or false,
		is_tinker = opts.is_tinker or false,
		tinkered = opts.tinkered or false,
		tinker = opts.tinker or nil,
		wielded = opts.wielded or false,
		draw_calls = draw_calls,
		getName = function(self) return self.name end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getNumber = function() return opts.count or 1 end,
		wornInven = function() return opts.slot end,
		canUseObject = function() return opts.usable == true end,
		isIdentified = function() return opts.unidentified ~= true end,
		getDesc = function(self) return self.name .. " desc" end,
		forAllStack = function(self, fn) fn(self) end,
		getEntityFinalTexture = function(_, _, req_w, req_h)
			return {
				toScreenPrecise = function(_, dx, dy, dw, dh, u0, u1, v0, v1)
					draw_calls[#draw_calls + 1] = { req_w = req_w, req_h = req_h, dx = dx, dy = dy, dw = dw, dh = dh, v0 = v0, v1 = v1 }
				end,
			}
		end,
		toScreen = function(_, _, dx, dy, dw, dh)
			draw_calls[#draw_calls + 1] = { dx = dx, dy = dy, dw = dw, dh = dh }
		end,
	}
end

local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
local ShowPickupFloor = require "engine.dialogs.ShowPickupFloor"
local ShowStore = require "mod.dialogs.ShowStore"

-- =========================================================================
-- 1. Icon overflow fix & no char column on mobile
-- =========================================================================
run_scenario("ShowEquipInven / ShowPickupFloor / ShowStore: bounded centered icon draw & no char column on mobile", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local sword = makeObj("Iron Longsword", { slot = "MAINHAND", type = "weapon" })
	local bag = { sword }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function() return nil end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = { w = 1707, h = 771, tooltip = {}, dialogs = {}, registerDialog = function() end, unregisterDialog = function() end, onTickEnd = function() end, party = { countInventoryAble = function() return 1 end } }

	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	local cols = d.c_inven.columns
	for _, c in ipairs(cols) do
		assert_true(c.display_prop ~= "char", "ShowEquipInven mobile removes char column")
	end
	local icon_col = cols[1]
	assert_eq(icon_col.display_prop, "object", "first column is object icon")
	local col_w = icon_col.width[1]
	assert_true(col_w >= 36, "icon column width >= 36 (" .. col_w .. ")")

	-- Simulate a tall row (h = 60) with narrower column (w = col_w = 52)
	local ret_w, ret_h = icon_col.direct_draw({ object = sword }, 10, 20, col_w, 60, 0, 0, 0, 0, { h = 400 })
	assert_le(ret_w, col_w - 4, "drawn icon width <= col_w - 4 (never overflows into name)")
	assert_le(ret_h, 60 - 4, "drawn icon height <= row_h - 4")
	local dc = sword.draw_calls[#sword.draw_calls]
	assert_true(dc ~= nil, "texture:toScreenPrecise called")
	assert_le(dc.dw, col_w - 4, "rendered quad width <= col_w - 4")
	assert_true(dc.dx >= 10 and dc.dx + dc.dw <= 10 + col_w, "rendered quad horizontally centered inside cell")
	assert_eq(dc.v0, 0, "unclipped v0 = 0")
	assert_eq(dc.v1, 1, "unclipped v1 = 1")

	-- ShowPickupFloor mobile: no char column & Chinese button labels
	local floor_list = { sword }
	_G.game.level = { map = { getObjectTotal = function() return #floor_list end, getObject = function(_, _, _, i) return floor_list[i] end } }
	local dp = ShowPickupFloor.new("Pickup", 1, 1, nil, function() end, nil, actor)
	for _, c in ipairs(dp.c_list.columns) do
		assert_true(c.display_prop ~= "char", "ShowPickupFloor mobile removes char column")
	end
	assert_eq(dp.b_mobile_pickup.text, "拾取", "ShowPickupFloor zh Pick Up -> 拾取")
	assert_eq(dp.b_mobile_takeall.text, "全部拾取", "ShowPickupFloor zh Pick Up All -> 全部拾取")

	-- ShowStore mobile: no char column & Chinese button labels
	actor.money = 50
	local function openStore()
		return ShowStore.new("Store", { sword }, bag, nil, nil, function() end, function() return "" end, function() return 10 end, true, true, nil, { INVEN_INVEN = 1, store = { purse = 100 } }, actor)
	end
	local ds = openStore()
	for _, c in ipairs(ds.c_inven.columns) do assert_true(c.display_prop ~= "char", "ShowStore inven removes char col") end
	for _, c in ipairs(ds.c_store.columns) do assert_true(c.display_prop ~= "char", "ShowStore store removes char col") end
	local original_w = mock_safe.w
	-- Two-pane mode gives the active list more room. At 620 it still fits
	-- the item icon, and at 464 the price takes priority over the icon.
	for _, case in ipairs{{original_w, 4}, {830, 3}, {620, 3}, {464, 2}} do
		mock_safe.w = case[1]
		local dialog = mock_safe.w == original_w and ds or openStore()
		for _, list in ipairs{dialog.c_store, dialog.c_inven} do
			assert_eq(#list.columns, case[2], "drop category then icon as space decreases")
			local price = list.columns[#list.columns]
			assert_eq(price.width[2], "fixed", "reserve space for the price")
			assert_true(price.width[1] >= dialog.font:size("9999.99") + 16, "prices must fit between cell borders")
		end
	end
	mock_safe.w = original_w
	assert_eq(ds.b_mobile_trade.text, "购买", "ShowStore zh Buy -> 购买")
	assert_eq(ds.b_mobile_close.text, "关闭", "ShowStore zh Close -> 关闭")
	ds.selected_side = "inven"
	ds:updateMobileActionBar()
	assert_eq(ds.b_mobile_trade.text, "出售", "ShowStore zh Sell -> 出售")
end)

-- =========================================================================
-- 2. Flattened bottom bar, transmo chest direct equip, Chinese labels, More hidden, Drop far right
-- =========================================================================
run_scenario("ShowEquipInven: flattened bar, transmo weapon direct equip + To Bag + Transmo, zh labels, hide More, Drop right", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local transmo_sword = makeObj("Dwarven-steel Greatsword", { slot = "MAINHAND", type = "weapon", transmo = true })
	local normal_armor = makeObj("Leather Armour", { slot = "BODY", type = "armor" })
	local worn_helm = makeObj("Iron Helm", { slot = "HEAD", type = "armor", wielded = true })
	local bag = { transmo_sword, normal_armor }
	local head_tbl = { worn = true, worn_helm }
	local calls = { wear = 0, transmo = 0 }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id)
			if id == "INVEN" or id == 1 then return bag end
			if id == "HEAD" then return head_tbl end
			return { worn = true }
		end,
		attr = function(_, k) return k == "has_transmo" and true or nil end,
		transmoFilter = function() return true end,
		transmoGetWord = function() return "转化" end,
		transmoInven = function(_, _, idx) calls.transmo = calls.transmo + 1; table.remove(bag, idx) end,
		checkEncumbrance = function() end,
		doWear = function(_, _, idx, o) calls.wear = calls.wear + 1; o.__transmo = false end,
		doTakeoff = function() end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = {
		w = 1707, h = 771, tooltip = {}, dialogs = {},
		registerDialog = function(self, dlg) self.dialogs[#self.dialogs + 1] = dlg end,
		unregisterDialog = function() end,
		party = { countInventoryAble = function() return 1 end },
	}

	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)

	local bg = d.c_inven.special_bg
	local browser = core.browser
	core.browser = {}
	local tint = bg(d.c_inven.inven_list[1])
	local normal = bg(d.c_inven.inven_list[2])
	local empty = bg({})
	core.browser = browser
	assert_true(tint.r <= 1 and tint.r > tint.g and tint.g > tint.b and tint.b >= 0, "normalized amber tint")
	assert_true(tint.a > 0 and tint.a < 1, "show selection underneath chest items")
	assert_false(normal or empty, "no chest tint for ordinary or absent items")
	assert_eq(bg(d.c_inven.inven_list[1]), colors.GOLD, "preserve native chest tint")
	assert_eq(colors.GOLD.r, 255, "never change global gold")

	-- Select transmo chest weapon -> primary is Wield (NOT blocked by To Bag!), plus To Bag, Transmogrify; Tag moved to More!
	d:select(d.c_inven.inven_list[1])
	assert_eq(d.b_mobile_actions[1].text, "装备", "transmo weapon #1 is 装备")
	assert_eq(d.b_mobile_actions[2].text, "移入背包", "transmo weapon #2 is 移入背包")
	assert_eq(d.b_mobile_actions[3].text, "立即转化", "transmo weapon #3 is 立即转化")
	assert_false(d.b_mobile_more.hide, "More visible because Tag/Untag lives in More")
	assert_eq(d.b_mobile_drop.text, "丢弃", "Drop button in zh is 丢弃")
	assert_true(d.ui_by_ui[d.b_mobile_drop].x > d.ui_by_ui[d.b_mobile_more].x, "Drop pinned to the far right")

	-- Direct equip from transmo chest works!
	d:mobileActionSlot(1)
	assert_eq(calls.wear, 1, "transmo weapon equipped directly")
	assert_false(transmo_sword.__transmo, "__transmo cleared after wear")

	-- Normal bag armor -> Wear, Transmogrify (Batch 53: direct transmogrify without To Chest; Batch 81: Tag in More)
	d:select(d.c_inven.inven_list[2])
	assert_eq(d.b_mobile_actions[1].text, "装备", "normal armor #1 装备")
	assert_eq(d.b_mobile_actions[2].text, "立即转化", "normal armor #2 立即转化")
	d._last_yesno = nil
	d:mobileActionSlot(2)
	assert_true(d._last_yesno ~= nil, "normal bag 立即转化 opens confirmation popup")
	d._last_yesno.fct(true)
	assert_eq(calls.transmo, 1, "normal bag 立即转化 executes transmoInven directly")

	-- Worn item -> Take off (Tag in More); Drop disabled
	d.c_doll.uis = { { ui = { inven = head_tbl, item = 1, getItem = function() return worn_helm end } } }
	d:select({ inven = head_tbl, item = 1, object = worn_helm })
	assert_eq(d.b_mobile_actions[1].text, "卸下", "worn helm #1 卸下")
	assert_true(d.b_mobile_drop.disabled, "Drop disabled for worn item")

	-- Stale object rejection in async transmo confirmation callback (M1/M2)
	calls.transmo = 0
	d._last_yesno = nil
	table.insert(bag, 2, normal_armor)
	d.c_inven:generateList()
	d:select(d.c_inven.inven_list[2])
	d:mobileActionSlot(2) -- Transmogrify opens yesnoPopup
	assert_true(d._last_yesno ~= nil, "transmo opened confirmation popup")
	table.remove(bag, 2) -- remove item before user confirms
	d._last_yesno.fct(true)
	assert_eq(calls.transmo, 0, "stale transmo confirmation safely rejected")

	-- External picker mode shows ONLY 选择
	local d_pick = ShowEquipInven.new("Pick", actor, function() return true end, function() return true end)
	d_pick:select(d_pick.c_inven.inven_list[1])
	assert_eq(d_pick.b_mobile_primary.text, "选择", "picker mode label is 选择")
	assert_true(d_pick.b_mobile_more.hide, "picker hides More")
	assert_true(d_pick.b_mobile_drop.hide, "picker hides Drop")
	assert_true(d_pick.b_mobile_actions[2].hide, "picker hides secondary slots")
end)

-- =========================================================================
-- 3. AndroidManifest.xml ToME4 label & launcher icon
-- =========================================================================
run_scenario("AndroidManifest.xml uses label=ToME4 and mipmap ic_launcher exists", function()
	local f = assert(io.open("android/app/src/main/AndroidManifest.xml", "r"))
	local xml = f:read("*a"); f:close()
	assert_true(xml:find('android:label="ToME4"', 1, true) ~= nil, "AndroidManifest has android:label=ToME4")
	assert_eq(xml:find('android:label="T-Engine4"', 1, true), nil, "no leftover T-Engine4 label")
	assert_true(xml:find('android:icon="@mipmap/ic_launcher"', 1, true) ~= nil, "AndroidManifest sets ic_launcher icon")
	local ic = io.open("android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png", "rb")
	assert_true(ic ~= nil, "mipmap-xxxhdpi/ic_launcher.png exists")
	local hdr = ic:read(8); ic:close()
	assert_eq(hdr, "\137PNG\r\n\026\n", "ic_launcher.png is valid PNG")
end)

-- =========================================================================
-- 4. N196 / N199: Icon top/bottom clip UV & avail <= 0 skip
-- =========================================================================
run_scenario("N196: direct_draw top/bottom UV clipping, small cell sizing, and avail <= 0 skip", function()
	mock_mobile = true
	local sword = makeObj("Clipped Sword", { slot = "MAINHAND", type = "weapon" })
	local bag = { sword }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function() return nil end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = { w = 1707, h = 771, tooltip = {}, dialogs = {}, registerDialog = function() end, unregisterDialog = function() end, party = { countInventoryAble = function() return 1 end } }
	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	local dd = d.c_inven.columns[1].direct_draw

	-- avail <= 0 (e.g. w=4 or h=3) skips draw cleanly without calling toScreenPrecise
	local before = #sword.draw_calls
	local rw, rh = dd({ object = sword }, 0, 0, 4, 20, 0, 0, 0, 0, { h = 200 })
	assert_eq(rw, 0, "avail <= 0 returns 0 width")
	assert_eq(rh, 0, "avail <= 0 returns 0 height")
	assert_eq(#sword.draw_calls, before, "avail <= 0 skips drawing")

	-- Small cell (h = 14 -> avail = 10 < 16) does NOT blow up to 16px
	local sw, sh = dd({ object = sword }, 0, 0, 40, 14, 0, 0, 0, 0, { h = 200 })
	assert_eq(sw, 10, "small cell icon_s == avail (10), not forced to 16")
	assert_eq(sh, 10, "small cell icon height == 10")

	-- Top clip: row total_h = 0, h = 40, icon_s = 36 (pad_y = 2, icon_top = 2, icon_bot = 38), loffset_y = 20 -> clip_top = 18 -> v0 = 0.5, v1 = 1.0
	dd({ object = sword }, 10, 0, 40, 40, 0, 0, 0, 20, { h = 200 })
	local dc_top = sword.draw_calls[#sword.draw_calls]
	assert_eq(dc_top.dh, 18, "top-clipped draw_h = 18")
	assert_eq(dc_top.v0, 0.5, "top-clipped v0 = 0.5")
	assert_eq(dc_top.v1, 1.0, "top-clipped v1 = 1.0")

	-- Bottom clip: row total_h = 180, h = 40, icon_s = 36 (icon_top = 182, icon_bot = 218), dest_area.h = 200 -> clip_bot = 18 -> v0 = 0, v1 = 0.5
	dd({ object = sword }, 10, 180, 40, 40, 0, 180, 0, 0, { h = 200 })
	local dc_bot = sword.draw_calls[#sword.draw_calls]
	assert_eq(dc_bot.dh, 18, "bottom-clipped draw_h = 18")
	assert_eq(dc_bot.v0, 0, "bottom-clipped v0 = 0")
	assert_eq(dc_bot.v1, 0.5, "bottom-clipped v1 = 0.5")
end)

-- =========================================================================
-- 5. M10: Transmo confirmation re-checks full eligibility (ShowEquipInven + UseItemDialog)
-- =========================================================================
run_scenario("M10: ShowEquipInven & UseItemDialog transmo confirmation re-checks eligibility & live index", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local itemA = makeObj("Item A", { slot = "MAINHAND", type = "weapon", transmo = true })
	local itemB = makeObj("Item B", { slot = "BODY", type = "armor", transmo = true })
	local bag = { itemA, itemB }
	local has_transmo_flag = true
	local transmo_log = {}
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function(_, k) return k == "has_transmo" and has_transmo_flag or nil end,
		transmoFilter = function(_, o) return not o.no_transmo end,
		transmoGetWord = function() return "转化" end,
		transmoInven = function(_, inv, idx, o) transmo_log[#transmo_log + 1] = { idx = idx, obj = o } end,
		checkEncumbrance = function() end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = { w = 1707, h = 771, tooltip = {}, dialogs = {}, registerDialog = function() end, unregisterDialog = function() end, party = { countInventoryAble = function() return 1 end } }

	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	d:select(d.c_inven.inven_list[1]) -- itemA

	-- 5a. Lose has_transmo before confirming -> aborted
	d:mobileRunAction("transmo")
	assert_true(d._last_yesno ~= nil, "M10: yesnoPopup opened")
	has_transmo_flag = false
	d._last_yesno.fct(true)
	assert_eq(#transmo_log, 0, "M10: losing has_transmo before confirm aborts transmoInven")
	has_transmo_flag = true

	-- 5b. Object gains no_transmo before confirming -> aborted
	d:mobileRunAction("transmo")
	itemA.no_transmo = true
	d._last_yesno.fct(true)
	assert_eq(#transmo_log, 0, "M10: gaining no_transmo before confirm aborts transmoInven")
	itemA.no_transmo = nil

	-- 5c. Object moved out of transmo chest (__transmo = false) before confirming -> aborted
	d:mobileRunAction("transmo")
	itemA.__transmo = false
	d._last_yesno.fct(true)
	assert_eq(#transmo_log, 0, "M10: moving out of transmo chest before confirm aborts transmoInven")
	itemA.__transmo = true

	-- 5d. UseItemDialog: list shifts (itemA removed, itemB moves from index 2 -> 1) -> relocates live index 1!
	_G.engine.ui = { Dialog = DialogStub }
	package.loaded["engine.ui.List"] = { new = function(t) return { w = t.width or 100, h = t.height or 100, list = t.list } end }
	package.loaded["mod.dialogs.PartySendItem"] = {}
	package.loaded["mod.dialogs.UseItemDialog"] = nil
	local UseItemDialog = require "mod.dialogs.UseItemDialog"
	local onuse_calls = 0
	local uid = UseItemDialog.new(false, actor, itemB, 2, actor.INVEN_INVEN, function() onuse_calls = onuse_calls + 1 end)
	uid:use({ action = "transmo" })
	assert_true(uid._last_yesno ~= nil, "M10 UseItemDialog: yesnoPopup opened")
	table.remove(bag, 1) -- bag is now { itemB }, so itemB shifted from index 2 to 1
	uid._last_yesno.fct(true)
	assert_eq(#transmo_log, 1, "M10 UseItemDialog: relocated itemB and called transmoInven")
	assert_eq(transmo_log[1].idx, 1, "M10 UseItemDialog: passed live index 1 instead of stale index 2")
	assert_eq(transmo_log[1].obj, itemB, "M10 UseItemDialog: transmogrified original itemB")

	-- 5e. UseItemDialog: itemB moved out of transmo chest before confirm -> REJECTED (M10 residual)
	uid:use({ action = "transmo" })
	itemB.__transmo = false
	uid._last_yesno.fct(true)
	assert_eq(#transmo_log, 1, "M10 residual: UseItemDialog rejects transmo if chest item moved back to normal bag")

	-- 5f. UseItemDialog: item that started in normal bag (was_in_chest == false) still allowed to transmo directly
	local itemC = makeObj("Item C", { slot = "BODY", type = "armor", transmo = false })
	bag[#bag + 1] = itemC
	local uid_bag = UseItemDialog.new(false, actor, itemC, #bag, actor.INVEN_INVEN, function() onuse_calls = onuse_calls + 1 end)
	uid_bag:use({ action = "transmo" })
	uid_bag._last_yesno.fct(true)
	assert_eq(#transmo_log, 2, "M10 residual: UseItemDialog preserves direct transmo for normal bag item (was_in_chest == false)")
	assert_eq(transmo_log[2].obj, itemC, "M10 residual: transmogrified normal bag itemC")

	-- 5g. UseItemDialog: itemB removed before confirm -> safely aborted (no transmoInven)
	uid:use({ action = "transmo" })
	table.remove(bag, 1)
	uid._last_yesno.fct(true)
	assert_eq(#transmo_log, 2, "M10 UseItemDialog: removed item aborts transmoInven")
end)

-- =========================================================================
-- 6. M11 + N197 + N198: Narrow overflow into More... listPopup, 3-col fit, .left sync
-- =========================================================================
run_scenario("M11/N197/N198: narrow bar overflows actions into More listPopup, 3-col fits iw, .left & reclamp synced", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local armor = makeObj("Steel Mail", { slot = "BODY", type = "armor" })
	local bag = { armor }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function(_, k) return k == "has_transmo" and true or nil end,
		transmoFilter = function() return true end,
		checkEncumbrance = function() end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	-- Ultra-narrow safe area so 3 columns & bottom bar are tight
	local orig_safe = mock_safe
	mock_safe = { x = 0, y = 0, w = 440, h = 400 }
	_G.game = { w = 440, h = 400, tooltip = {}, dialogs = {}, registerDialog = function() end, unregisterDialog = function() end, party = { countInventoryAble = function() return 1 end } }

	local d = ShowEquipInven.new("Inventory", actor, nil, function() end)
	-- N197 / Batch 81: 2-pane total width fits inside self.iw and c_doll fits inside left pane
	local total_cols_w = d.c_inven.w + 8 + d.c_desc.w
	assert_le(total_cols_w, d.iw, "N197: 2-pane c_inven + sep + c_desc <= self.iw (" .. total_cols_w .. " <= " .. d.iw .. ")")
	assert_le(d.c_doll.w, d.c_inven.w, "Batch 81: c_doll fits inside left pane (" .. d.c_doll.w .. " <= " .. d.c_inven.w .. ")")

	-- Force ultra-narrow iw for bottom bar so actions overflow (including totransmo) and first btn never overlaps More/Drop
	d.iw = 260
	d:select(d.c_inven.inven_list[1])
	assert_false(d.b_mobile_more.hide, "M11: More shown when actions overflow on narrow screen")
	assert_true(#(d._mobile_overflow_actions or {}) > 0, "M11: overflow actions recorded")

	-- Check zero overlap between visible action buttons, More, and Drop
	local drop_x = d.iw - d.b_mobile_drop.w
	if not d.b_mobile_actions[1].hide then
		local b1 = d.ui_by_ui[d.b_mobile_actions[1]]
		local bm = d.ui_by_ui[d.b_mobile_more]
		assert_eq(b1.left, 0, "N198: b_mobile_actions[1].left synced")
		assert_le(b1.left + d.b_mobile_actions[1].w, bm.left, "M11: first action does not overlap More")
		assert_le(bm.left + d.b_mobile_more.w, drop_x, "M11: More does not overlap Drop")
	end

	-- Even on extreme narrow iw = 170 where even 1st action + More + Drop wouldn't fit: 1st action overflows cleanly!
	d.iw = 170
	d:updateMobileActionBar()
	assert_true(d.b_mobile_actions[1].hide, "M11: first button hides into overflow when it would collide with More/Drop")
	assert_false(d.b_mobile_more.hide, "M11: More visible on extreme narrow screen")
	assert_eq(d.ui_by_ui[d.b_mobile_more].left, 0, "N198: More.left updated to 0")

	-- Invoke mobileMoreAction() on armor (item A), then switch selection to item B before confirming -> operates on A, NEVER B! (M11 residual)
	local itemB = makeObj("Other Shield", { slot = "OFFHAND", type = "armor" })
	bag[2] = itemB
	d.c_inven:generateList()
	d:select(d.c_inven.inven_list[1]) -- select armor (A)
	d.iw = 170
	d:updateMobileActionBar()
	DialogStub._last_list_popup = nil
	d:mobileMoreAction()
	assert_true(DialogStub._last_list_popup ~= nil, "M11: mobileMoreAction opened listPopup for overflow actions")
	local found_transmo = nil
	for _, item in ipairs(DialogStub._last_list_popup.list) do
		if item.spec and item.spec.action == "transmo" then found_transmo = item end
	end
	assert_true(found_transmo ~= nil, "M11: overflow listPopup contains direct transmo")
	-- Switch selection to itemB while popup is open!
	local transmo_target = nil
	actor.transmoInven = function(_, _, _, obj) transmo_target = obj end
	d._last_yesno = nil
	d:select(d.c_inven.inven_list[2])
	DialogStub._last_list_popup.fct(found_transmo)
	assert_true(d._last_yesno ~= nil, "M11 residual: overflow transmo opened yesnoPopup")
	d._last_yesno.fct(true)
	assert_eq(transmo_target, armor, "M11 residual: overflow callback operated on captured item A")

	-- M11 residual: if captured item becomes ineligible (tagged) while popup is open, action aborts cleanly
	transmo_target = nil
	d._last_yesno = nil
	d:select(d.c_inven.inven_list[1])
	d.iw = 170
	d:updateMobileActionBar()
	DialogStub._last_list_popup = nil
	d:mobileMoreAction()
	local tt_item = nil
	for _, item in ipairs(DialogStub._last_list_popup.list) do
		if item.spec and item.spec.action == "transmo" then tt_item = item end
	end
	armor.__tagged = "keep"
	DialogStub._last_list_popup.fct(tt_item)
	assert_true(d._last_yesno == nil and transmo_target == nil, "M11 residual: ineligible overflow action aborted after item tagged")
	armor.__tagged = nil

	-- N202: Ultra-narrow ShowEquipInven drops optional columns so pct widths >= 0 and sum <= 100
	mock_safe = { x = 0, y = 0, w = 320, h = 300 }
	local d_narrow = ShowEquipInven.new("Inventory", actor, nil, function() end)
	local pct_sum, fixed_sum = 0, 0
	for _, col in ipairs(d_narrow.c_inven.columns) do
		if type(col.width) == "table" then
			assert_true(col.width[1] >= 0, "N202: fixed col width >= 0")
			fixed_sum = fixed_sum + col.width[1]
		else
			assert_true(col.width >= 0, "N202: pct col width >= 0")
			pct_sum = pct_sum + col.width
		end
	end
	assert_le(pct_sum, 100, "N202: percentage column sum <= 100 (" .. pct_sum .. ")")
	assert_le(fixed_sum, d_narrow.c_inven.w, "N202: fixed columns fit within inven_w (" .. fixed_sum .. " <= " .. d_narrow.c_inven.w .. ")")

	-- N198: reclampToSafeArea re-runs updateMobileActionBar
	d.iw = 900
	d:reclampToSafeArea()
	assert_false(d.b_mobile_actions[1].hide, "N198: reclampToSafeArea refreshes bottom bar for wider iw")

	mock_safe = orig_safe
end)

-- =========================================================================
-- 7. M12: Inventory mobile tabs wrap cleanly without overlapping c_inven header
-- =========================================================================
run_scenario("M12: real Inventory + ImageList wrapped tabs reserve exact height and never overlap c_inven header", function()
	mock_mobile = true
	local orig_dp = mock_dp_scale
	mock_dp_scale = 1.0
	local orig_inv = package.loaded["engine.ui.Inventory"]
	local orig_base = package.loaded["engine.ui.Base"]
	local orig_lc = package.loaded["engine.ui.ListColumns"]
	local orig_tiles = package.loaded["engine.Tiles"]

	local BaseRealStub = class.make({})
	function BaseRealStub:init()
		self.mouse = MouseMock.new()
		self.key = KeyBindMock.new()
		self.font = core.display.newFont("default", 16)
		self.font_h = 16
		if self.generate then self:generate() end
	end
	function BaseRealStub:makeFrame() return {} end
	function BaseRealStub:drawFrame() end
	function BaseRealStub:sound() end
	package.loaded["engine.ui.Base"] = BaseRealStub
	package.loaded["engine.ui.Focusable"] = class.make({})
	package.loaded["engine.ui.UIGroup"] = class.make({})
	package.loaded["engine.ui.Slider"] = { new = function(t) return t end }
	package.loaded["engine.Tiles"] = {
		loadImage = function()
			return {
				getSize = function() return 32, 32 end,
				glTexture = function() return { toScreenFull = function() end }, 32, 32 end,
			}
		end,
	}
	package.loaded["engine.ui.ListColumns"] = {
		new = function(t)
			return {
				w = t.width, h = t.height, columns = t.columns, list = {},
				mouse = MouseMock.new(), key = KeyBindMock.new(),
				setList = function(self, l) self.list = l or {} end,
				generate = function() end,
				display = function() end,
				onSelect = function() end,
			}
		end,
	}
	package.loaded["engine.ui.ImageList"] = nil
	package.loaded["engine.ui.Inventory"] = nil
	local RealInventory = require "engine.ui.Inventory"

	-- 8 tabs in narrow width 180px at dp=1.0: tab_tile=30, tab_pad=6 -> step=36 -> nb_w=5 -> 2 rows (5+3)
	local tabs = {}
	for i = 1, 8 do tabs[i] = { image = "tab_" .. i .. ".png", kind = "k" .. i, filter = "all" } end
	local actor = { INVEN_INVEN = 1, getInven = function() return {} end }
	local inv = RealInventory.new{ actor = actor, inven = {}, width = 180, height = 300, tabslist = tabs }

	assert_eq(inv.c_tabs.nb_w, 5, "M12: 5 tabs fit per row in 180px")
	assert_eq(inv.c_tabs.nb_h, 1, "M12: nb_h = rows - 1 = 1 so ImageList draws exactly 2 rows (1..1+1)")
	assert_eq(inv.c_tabs.h, 72, "M12: c_tabs.h reserves exact 2 rows * 36px = 72px")
	assert_eq(inv.c_inven.h, 300 - 72, "M12: c_inven height excludes full wrapped c_tabs height")
	assert_eq(inv.c_inven.mouse.delegate_offset_y, 72, "M12: c_inven delegate_offset_y starts strictly below wrapped tabs")
	assert_eq(inv.uis[2].y, 72, "M12: c_inven y == 72 (zero overlap with 2nd tab row)")

	-- Also verify single row (width 360px -> nb_w=10 -> 1 row of 8 tabs)
	local inv1 = RealInventory.new{ actor = actor, inven = {}, width = 360, height = 300, tabslist = tabs }
	assert_eq(inv1.c_tabs.nb_h, 0, "M12: 1-row tabs sets nb_h = 0 so ImageList draws exactly 1 row")
	assert_eq(inv1.c_tabs.h, 36, "M12: 1-row c_tabs.h == 36px")
	assert_eq(inv1.uis[2].y, 36, "M12: 1-row c_inven starts at y == 36")

	-- N203: Huge number of tabs in short height (30 tabs, w=120, h=110) clamps c_tabs.h so c_inven.h > 0
	local many_tabs = {}
	for i = 1, 30 do many_tabs[i] = { image = "tab_" .. i .. ".png", kind = "k" .. i, filter = "all" } end
	local inv_many = RealInventory.new{ actor = actor, inven = {}, width = 120, height = 110, tabslist = many_tabs }
	assert_true(inv_many.c_inven.h >= 64, "N203: c_inven retains >= 64px even with 30 wrapped tabs (got " .. inv_many.c_inven.h .. ")")
	assert_le(inv_many.c_tabs.h, 110 - 64, "N203: c_tabs.h clamped to leave room for c_inven")
	assert_eq(inv_many.c_tabs.nb_h, 0, "N203: c_tabs.nb_h matches clamped visible rows - 1")

	mock_dp_scale = orig_dp
	package.loaded["engine.ui.Inventory"] = orig_inv
	package.loaded["engine.ui.Base"] = orig_base
	package.loaded["engine.ui.ListColumns"] = orig_lc
	package.loaded["engine.Tiles"] = orig_tiles
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
