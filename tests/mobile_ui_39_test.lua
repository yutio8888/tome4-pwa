-- Unit tests for Batch 39:
--   1. Birther Page 3 mobile confirm summary zh_hans localization + Tab 3 c_name focus + mobileRandomBirth
--   2. Mobile hotkey bind allows hide == true active/sustained talents (Chants/Hymns) while rejecting hide == "always" & passive
--   3. Mobile sidebar gamelog expansion (0-buff space reclamation, 2-row buff non-overlap, compact font) + LogDisplay:resize cache clear
--   4. Mobile.collectPlayerResources prepends air bar when air < max_air without displacing class resources
--   5. Chat 3-line escort dialog displays without scrollbar truncation after makeUI + reclampToSafeArea, while still clamping on safe-area shrink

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
function string:splitLines(max_w, font)
	local lines = {}
	local char_w = 8
	local max_chars = math.max(8, math.floor((max_w or 200) / char_w))
	for para in (self .. "\n"):gmatch("(.-)\n") do
		if #para == 0 then
			lines[#lines + 1] = ""
		else
			local i = 1
			while i <= #para do
				lines[#lines + 1] = para:sub(i, i + max_chars - 1)
				i = i + max_chars
			end
		end
	end
	return lines
end
function string:extractColorCodes() return self end
function string:removeColorCodes() return self:gsub("#[^#]+#", "") end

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

_G.config = { settings = { mobile_ui = true, locale = "zh_hans", tome = {}, cheat = false } }
package.loaded["config"] = _G.config
package.loaded["engine.Map"] = { tiles = {} }
package.loaded["engine.Module"] = {}
package.loaded["engine.Entity"] = make_class{}
package.loaded["mod.class.Object"] = {}
package.loaded["engine.HotkeysIconsDisplay"] = make_class{}
package.loaded["mod.dialogs.elements.ChatPortrait"] = make_class{
	init = function(self) self.w = 64; self.h = 64 end,
	adjustHeight = function() end,
}
package.loaded["engine.KeyBind"] = {
	init = function() end,
	new = function() return { addBinds = function() end, addCommands = function() end } end,
	formatKeyString = function(s) return s end,
}
package.loaded["engine.KeyCommand"] = {
	new = function() return { addBinds = function() end, addCommands = function() end } end,
}
_G.profile = { auth = nil }
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 0, b = 0 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	SIMPLE_WHITE = { 255, 255, 255 },
}
_G.fs = { exists = function() return false end }
_G.rng = { range = function(a) return a end, percent = function() return false end }

local mock_mobile = true
local mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
local mock_dp_scale = 1.44
local mock_display_w, mock_display_h = 1707, 771

local function make_font(sz)
	local h = sz or 16
	return setmetatable({ _sz = h }, {
		__index = {
			lineSkip = function() return h end,
			height = function() return h end,
			size = function(_, s) return #(tostring(s or "")) * 8, h end,
			draw = function(_, s, max_w)
				local str = tostring(s or "")
				local lines = str:splitLines(max_w or 400)
				local out = {}
				for i, line in ipairs(lines) do
					out[i] = { w = #line * 8, h = h, _tex_w = math.max(8, #line * 8), _tex_h = h, _tex = { toScreenFull = function() end } }
				end
				return out
			end,
			setStyle = function() end,
			getStyle = function() return "normal" end,
		},
	})
end

_G.core = {
	display = {
		size = function() return mock_display_w, mock_display_h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		getScale = function() return mock_dp_scale end,
		FBOActive = function() return true end,
		glScissor = function() end,
		newFont = function(_, sz) return make_font(sz) end,
		newSurface = function(w, h)
			return setmetatable({
				w = w, h = h,
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return { toScreenFull = function() end }, w, h end,
			}, { __index = {} })
		end,
		drawQuad = function() end,
		drawQuadPart = function() end,
	},
	game = { getTime = function() return 1000 end, getFrameTime = function() return 1000 end },
	key = { modState = function() return false end, setTextInput = function() end },
	mouse = { get = function() return 0, 0, 0 end, setTouchMouseEvents = function() return true end },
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
local lpeg_mock = setmetatable({
	P = function() return setmetatable({}, lpeg_mt) end,
	S = function() return setmetatable({}, lpeg_mt) end,
	R = function() return setmetatable({}, lpeg_mt) end,
	C = function() return setmetatable({}, lpeg_mt) end,
	Cs = function() return setmetatable({}, lpeg_mt) end,
	Ct = function() return setmetatable({}, lpeg_mt) end,
	Cc = function() return setmetatable({}, lpeg_mt) end,
	Cg = function() return setmetatable({}, lpeg_mt) end,
	Cf = function() return setmetatable({}, lpeg_mt) end,
	V = function() return setmetatable({}, lpeg_mt) end,
	anywhere = function() return setmetatable({}, lpeg_mt) end,
	match = function(_, s) return s end,
}, lpeg_mt)
package.loaded["lpeg"] = lpeg_mock
_G.lpeg = lpeg_mock

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isZhHans = function() return _G.config.settings.locale == "zh_hans" end,
	dp = function(v) return v * mock_dp_scale end,
	bound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	minBound = function(v, min, max) return math.max(min, math.min(max, v)) end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	tableReverse = function(t) local r = {} for i = #t, 1, -1 do r[#r + 1] = t[i] end return r end,
}
_G.tstring = setmetatable({}, {
	__call = function(_, t)
		local parts = {}
		for _, v in ipairs(t or {}) do
			if type(v) == "string" then parts[#parts + 1] = v end
		end
		local s = table.concat(parts)
		return setmetatable({ _s = s }, {
			__index = { toString = function(self) return self._s end },
			__tostring = function(self) return self._s end,
		})
	end,
})

package.loaded["engine.TouchManager"] = {
	isSynthesizing = function() return false end,
}
package.loaded["engine.Shader"] = {
	allow = false,
	new = function() return nil end,
}

-- Stub Dialog popups capture
local captured_yesno = {}
local captured_list = {}

-- =========================================================================
-- Scenario 1: Birther Page 3 confirm summary zh_hans localization & focus
-- =========================================================================
run_scenario("1. Birther Page 3 summary zh_hans localization + Tab 3 c_name focus + random prompt", function()
	local orig_dialog = package.loaded["engine.ui.Dialog"]
	local orig_base_birther = package.loaded["engine.Birther"]

	local StubDialog = make_class{}
	function StubDialog:init() end
	function StubDialog:yesnoPopup(title, text, fct, yes_text, no_text)
		captured_yesno[#captured_yesno + 1] = { title = title, text = text, fct = fct, yes_text = yes_text, no_text = no_text }
	end
	package.loaded["engine.ui.Dialog"] = StubDialog
	package.loaded["engine.Birther"] = make_class{
		yesnoPopup = StubDialog.yesnoPopup,
		birth_descriptor_def = { world = {}, difficulty = {}, permadeath = {}, sex = {}, race = {}, subrace = {}, class = {}, subclass = {} },
	}
	package.loaded["engine.ui.Base"] = make_class{
		ui = "metal",
		getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
		makeFrame = function() return { b2 = { h = 8 }, b4 = { w = 8 }, b6 = { w = 8 }, b8 = { h = 8 } } end,
		drawFrame = function() end,
	}
	package.loaded["engine.ui.Textzone"] = make_class{}
	package.loaded["engine.ui.Textbox"] = make_class{}
	package.loaded["engine.ui.Button"] = make_class{}
	package.loaded["engine.ui.List"] = make_class{}
	package.loaded["engine.ui.ListColumns"] = make_class{}
	package.loaded["engine.ui.TreeList"] = make_class{}
	package.loaded["engine.ui.Separator"] = make_class{}
	package.loaded["engine.ui.Checkbox"] = make_class{}
	package.loaded["engine.ui.ImageList"] = make_class{}
	package.loaded["engine.ui.ActorFrame"] = make_class{}
	package.loaded["engine.ui.Empty"] = make_class{}
	package.loaded["engine.ui.Waiter"] = make_class{}
	package.loaded["engine.ui.Dropdown"] = make_class{}
	package.loaded["engine.ui.Numberbox"] = make_class{}
	package.loaded["engine.ui.Image"] = make_class{}
	package.loaded["engine.ui.Tab"] = make_class{}
	package.loaded["mod.dialogs.Birther"] = nil

	local Birther = require "mod.dialogs.Birther"
	local last_desc_text = nil
	local desc_set_count = 0
	local fake_birther = setmetatable({
		is_mobile = true,
		mobile_tab = 3,
		c_name = { text = "艾莉亚" },
		c_desc = {
			switchItem = function(_, _, text)
				last_desc_text = text
				desc_set_count = desc_set_count + 1
			end,
		},
		descriptors_by_type = {
			world = "Maj'Eyal",
			difficulty = "Normal",
			permadeath = "Adventure",
			sex = "Female",
			race = "Human",
			subrace = "Cornac",
			class = "Celestial",
			subclass = "Anorithil",
		},
		birth_descriptor_def = {
			world = { ["Maj'Eyal"] = { display_name = "马基·埃亚尔：觉醒时代" } },
			difficulty = { Normal = { display_name = "普通" } },
			permadeath = { Adventure = { display_name = "冒险模式" } },
			sex = { Female = { display_name = "女性" } },
			subrace = { Cornac = { display_name = { toString = function() return "科纳克人" end } } },
			subclass = { Anorithil = { display_name = "星月术士" } },
		},
	}, { __index = Birther })

	fake_birther:updateMobileConfirmSummary()
	assert_true(type(last_desc_text) == "string", "summary text generated")
	assert_true(last_desc_text:find("角色摘要", 1, true) ~= nil, "summary header localized")
	assert_true(last_desc_text:find("姓名：", 1, true) ~= nil, "Name label localized")
	assert_true(last_desc_text:find("战役：", 1, true) ~= nil, "Campaign label localized")
	assert_true(last_desc_text:find("难度：", 1, true) ~= nil, "Difficulty label localized")
	assert_true(last_desc_text:find("永久死亡：", 1, true) ~= nil, "Permadeath label localized")
	assert_true(last_desc_text:find("性别：", 1, true) ~= nil, "Sex label localized")
	assert_true(last_desc_text:find("种族：", 1, true) ~= nil, "Race label localized")
	assert_true(last_desc_text:find("职业：", 1, true) ~= nil, "Class label localized")
	assert_true(last_desc_text:find("马基·埃亚尔：觉醒时代", 1, true) ~= nil, "world display_name used")
	assert_true(last_desc_text:find("普通", 1, true) ~= nil, "difficulty display_name used")
	assert_true(last_desc_text:find("冒险模式", 1, true) ~= nil, "permadeath display_name used")
	assert_true(last_desc_text:find("女性", 1, true) ~= nil, "sex display_name used")
	assert_true(last_desc_text:find("科纳克人", 1, true) ~= nil, "subrace table display_name:toString() used")
	assert_true(last_desc_text:find("星月术士", 1, true) ~= nil, "subclass display_name used")

	-- Zero English label/descriptor remnants
	for _, eng in ipairs({ "Character Summary", "Name:", "Campaign:", "Difficulty:", "Permadeath:", "Sex:", "Race:", "Class:", "Maj'Eyal", "Cornac", "Anorithil" }) do
		assert_false(last_desc_text:find(eng, 1, true) ~= nil, "no English remnant: " .. eng)
	end

	-- Empty name / missing choices use Chinese placeholders and prompt
	fake_birther.c_name.text = ""
	fake_birther.descriptors_by_type.subclass = nil
	fake_birther.descriptors_by_type.class = nil
	fake_birther:updateMobileConfirmSummary()
	assert_true(last_desc_text:find("（请输入姓名）", 1, true) ~= nil, "empty name prompt localized")
	assert_true(last_desc_text:find("（未选择）", 1, true) ~= nil, "missing choice placeholder localized")
	assert_true(last_desc_text:find("请完成全部选择并输入至少 2 个字符的角色名后开始游戏。", 1, true) ~= nil, "incomplete hint localized")

	-- Tab 3 focusing c_name keeps confirm summary instead of desktop right-click hint
	last_desc_text = nil
	fake_birther.focus_ui = { ui = fake_birther.c_name }
	fake_birther:on_focus(1, fake_birther.focus_ui)
	assert_true(last_desc_text and last_desc_text:find("角色摘要", 1, true) ~= nil, "Tab 3 c_name focus preserves summary")

	-- mobileRandomBirth uses Chinese confirmation text
	captured_yesno = {}
	fake_birther:mobileRandomBirth()
	assert_eq(#captured_yesno, 1, "mobileRandomBirth opened yesnoPopup")
	assert_eq(captured_yesno[1].title, "随机角色", "random popup title localized")
	assert_true(captured_yesno[1].text:find("随机角色", 1, true) ~= nil, "random popup body localized")
	assert_eq(captured_yesno[1].yes_text, "随机生成", "random popup yes button localized")
	assert_eq(captured_yesno[1].no_text, "取消", "random popup no button localized")

	package.loaded["engine.ui.Dialog"] = orig_dialog
	package.loaded["engine.Birther"] = orig_base_birther
end)

-- =========================================================================
-- Scenarios 2, 3, 4: Mobile.lua (hotkey bind, gamelog expansion, air bar) + LogDisplay:resize
-- =========================================================================
local function load_real_mobile()
	local orig_dialog = package.loaded["engine.ui.Dialog"]
	local StubDialog = {
		listPopup = function(_, title, text, list, w, h, fct)
			captured_list[#captured_list + 1] = { title = title, text = text, list = list, fct = fct }
		end,
		yesnoPopup = function(_, title, text, fct, yes_text, no_text)
			captured_yesno[#captured_yesno + 1] = { title = title, text = text, fct = fct, yes_text = yes_text, no_text = no_text }
		end,
	}
	package.loaded["engine.ui.Dialog"] = StubDialog
	package.loaded["engine.Mouse"] = make_class{
		init = function(self) self.areas = {} end,
		registerZone = function(self, x, y, w, h, fct, mode, name)
			local d = { x1 = x, y1 = y, x2 = x + w, y2 = y + h, fct = fct, mode = mode, name = name }
			table.insert(self.areas, 1, d)
			return d
		end,
		unregisterZone = function(self, name)
			for i = #self.areas, 1, -1 do
				if self.areas[i].name == name or self.areas[i] == name then
					table.remove(self.areas, i)
				end
			end
		end,
	}
	package.loaded["engine.ui.Slider"] = make_class{
		init = function(self, t)
			self.w = 16
			self.h = (t and t.size) or 100
			self.pos = 0
			self.max = (t and t.max) or 0
		end,
		display = function() end,
	}
	package.loaded["engine.LogDisplay"] = nil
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
				minimap = { x = 1400, y = 0, w = 180, h = 140, a = 1 },
				tooltips = { x = 1400, y = 140, w = 180, h = 100, a = 1 },
			}
			self.buffs_zones = {}
			self.mouse = require("engine.Mouse").new()
		end,
		setupDisplayMode = function() end,
		resizeIconsHotkeysToolbar = function() end,
		resetPlaces = function() end,
		displayBuffs = function() end,
		displayParty = function() end,
		display = function() end,
		checkGameOption = function() end,
	}
	package.loaded["engine.interface.ActorResource"] = {
		resources_def = {
			{ short_name = "mana", name = "Mana", talent = "T_MANA_POOL", color = "#7fffd4#" },
			{ short_name = "positive", name = "Positive", talent = "T_POSITIVE_POOL", color = "#ffd700#" },
			{ short_name = "negative", name = "Negative", talent = "T_NEGATIVE_POOL", color = "#a0a0ff#" },
			{ short_name = "stamina", name = "Stamina", talent = "T_STAMINA_POOL", color = "#ffcc80#" },
		},
	}
	package.loaded["mod.class.uiset.Mobile"] = nil
	local Mobile = require "mod.class.uiset.Mobile"
	return Mobile, orig_dialog
end

run_scenario("2. Mobile hotkey bind allows hide == true Chants/Hymns, rejects hide == 'always' and passive", function()
	local Mobile, orig_dialog = load_real_mobile()
	local ui = Mobile.new()
	local talents = {
		T_CHANT_FORTITUDE = { id = "T_CHANT_FORTITUDE", name = "Chant of Fortitude", mode = "sustained", hide = true },
		T_HYMN_SHADOWS = { id = "T_HYMN_SHADOWS", name = "Hymn of Shadows", mode = "sustained", hide = true },
		T_HIDDEN_ALWAYS = { id = "T_HIDDEN_ALWAYS", name = "Internal", mode = "activated", hide = "always" },
		T_PASSIVE_SKILL = { id = "T_PASSIVE_SKILL", name = "Armor Training", mode = "passive", hide = false },
		T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated", hide = false },
	}
	local player = {
		nb_hotkey_pages = 1,
		hotkey = {},
		talents = {
			T_CHANT_FORTITUDE = 1,
			T_HYMN_SHADOWS = 1,
			T_HIDDEN_ALWAYS = 1,
			T_PASSIVE_SKILL = 1,
			T_FLAME = 1,
		},
		knowTalent = function(self, tid) return self.talents[tid] ~= nil end,
		getTalentFromId = function(_, tid) return talents[tid] end,
	}
	_G.game = {
		w = mock_display_w, h = mock_display_h,
		player = player,
		uiset = ui,
		registerDialog = function() end,
	}

	-- openBindTalentForSlot lists Chants & Hymns, omits hide=="always" and passive
	captured_list = {}
	ui:openBindTalentForSlot(1, player)
	assert_eq(#captured_list, 1, "openBindTalentForSlot opened popup")
	local listed = {}
	for _, it in ipairs(captured_list[1].list) do listed[it.tid] = true end
	assert_true(listed.T_CHANT_FORTITUDE, "Chant of Fortitude (hide=true) is listed")
	assert_true(listed.T_HYMN_SHADOWS, "Hymn of Shadows (hide=true) is listed")
	assert_true(listed.T_FLAME, "Flame (hide=false) is listed")
	assert_false(listed.T_HIDDEN_ALWAYS, "hide=='always' excluded from bind list")
	assert_false(listed.T_PASSIVE_SKILL, "passive excluded from bind list")

	-- Selecting Chant binds it
	captured_list[1].fct({ name = "Chant of Fortitude", tid = "T_CHANT_FORTITUDE" })
	assert_eq(player.hotkey[1] and player.hotkey[1][2], "T_CHANT_FORTITUDE", "Chant bound to slot 1")

	-- Selecting hide=="always" in callback is rejected
	captured_list[1].fct({ name = "Internal", tid = "T_HIDDEN_ALWAYS" })
	assert_eq(player.hotkey[1] and player.hotkey[1][2], "T_CHANT_FORTITUDE", "hide=='always' rejected in callback")

	-- openHotkeySlotMenu on occupied slot lists unbind + bindable talents directly (including Hymn, excluding hide=="always")
	captured_list = {}
	ui:openHotkeySlotMenu(1, player)
	assert_eq(#captured_list, 1, "openHotkeySlotMenu opened direct talent picker")
	local listed2 = {}
	local hymn_item = nil
	for _, it in ipairs(captured_list[1].list) do
		if it.tid then listed2[it.tid] = true end
		if it.tid == "T_HYMN_SHADOWS" then hymn_item = it end
	end
	assert_true(listed2.T_HYMN_SHADOWS, "Hymn listed in openHotkeySlotMenu")
	assert_false(listed2.T_HIDDEN_ALWAYS, "hide=='always' excluded in openHotkeySlotMenu")
	assert_false(listed2.T_PASSIVE_SKILL, "passive excluded in openHotkeySlotMenu")
	captured_list[1].fct(hymn_item)
	assert_eq(player.hotkey[1] and player.hotkey[1][2], "T_HYMN_SHADOWS", "Hymn bound to slot 1 via slot menu")

	package.loaded["engine.ui.Dialog"] = orig_dialog
end)

run_scenario("3. Mobile sidebar gamelog expands to fill free space + compact font + LogDisplay:resize clears cache", function()
	local Mobile, orig_dialog = load_real_mobile()
	local LogDisplay = require "engine.LogDisplay"

	-- Real LogDisplay:resize clears cache on width change and preserves on height-only change
	local ld = LogDisplay.new(0, 0, 200, 100, nil, nil, 16)
	-- Cache values are weak. Keep the entry alive so this tests resize, not GC.
	local entry = { dummy = true }
	ld.cache["k1"] = entry
	ld:resize(0, 0, 200, 180)
	assert_eq(ld.cache["k1"], entry, "LogDisplay:resize height-only preserves cache")
	ld:resize(0, 0, 260, 180)
	assert_eq(ld.cache["k1"], nil, "LogDisplay:resize width change resets cache")

	-- Mobile sidebar layout on Pixel 8a (1627x771, dp=1.44)
	mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
	mock_dp_scale = 1.44
	mock_display_w, mock_display_h = 1707, 771

	local ui = Mobile.new()
	ui.logdisplay = ld
	local p_zero = {
		sustain_talents = {},
		tmp = {},
		life = 100, max_life = 100,
		knowTalent = function() return false end,
	}
	_G.game = {
		w = mock_display_w, h = mock_display_h,
		player = p_zero,
		uiset = ui,
		mouse = ui.mouse,
		party = { members = { [p_zero] = true } },
	}

	-- applyMobileLayout compacts logdisplay font
	ui:applyMobileLayout()
	assert_true(ui.logdisplay.fsize < 16, "applyMobileLayout compacted logdisplay font (" .. tostring(ui.logdisplay.fsize) .. " < 16)")
	assert_eq(ui.logdisplay.fh, ui.logdisplay.font:lineSkip(), "logdisplay.fh synced with compact font")

	-- 0 active buffs -> buffs_rect.h == 0, buff zones unregistered, gamelog >= 150px
	ui.pbuff = { T_OLD = { nil, "pbuffT_OLD" } }
	ui.mouse:registerZone(80, 200, 40, 40, function() end, nil, "pbuffT_OLD")
	ui:_syncLeftRailVerticalLayout(ui.layout, ui.layout.tl_rect.y + 130)
	local gl0 = ui.places.gamelog
	assert_eq(ui.layout.buffs_rect.h, 0, "0 buffs -> buffs_rect.h == 0")
	local found_old_buff = false
	for _, a in ipairs(ui.mouse.areas) do
		if a.name == "pbuffT_OLD" then found_old_buff = true end
	end
	assert_false(found_old_buff, "0 buffs -> old buff zones unregistered")
	assert_ge(gl0.h, 150, "0 buffs on Pixel 8a -> gamelog.h >= 150 (got " .. tostring(gl0.h) .. ")")

	-- 2 rows of active buffs (8 buffs) -> gamelog still >= 100px and strictly non-overlapping
	local p_buffs = {
		sustain_talents = { T1 = true, T2 = true, T3 = true, T4 = true },
		tmp = { E1 = {}, E2 = {}, E3 = {}, E4 = {} },
		life = 100, max_life = 100,
		knowTalent = function() return false end,
	}
	_G.game.player = p_buffs
	ui:_syncLeftRailVerticalLayout(ui.layout, ui.layout.tl_rect.y + 130)
	local L = ui.layout
	local gl2 = ui.places.gamelog
	assert_true(L.buffs_rect.h > 0, "8 buffs -> buffs_rect.h > 0")
	assert_ge(gl2.h, 100, "2 rows of buffs on Pixel 8a -> gamelog.h >= 100 (got " .. tostring(gl2.h) .. ")")
	-- Strict vertical non-overlap: player -> party -> buffs -> gamelog -> bl_rect
	assert_le(L.buffs_rect.y + L.buffs_rect.h, gl2.y, "buffs above gamelog with zero overlap")
	assert_le(gl2.y + gl2.h, L.bl_rect.y, "gamelog above bl_rect with zero overlap")

	package.loaded["engine.ui.Dialog"] = orig_dialog
end)

run_scenario("4. Mobile.collectPlayerResources prepends air bar when air < max_air without displacing class resources", function()
	local Mobile, orig_dialog = load_real_mobile()
	local function make_player(air, max_air)
		return {
			air = air, max_air = max_air,
			mana = 80, max_mana = 100,
			positive = 40, max_positive = 100,
			negative = 50, max_negative = 100,
			stamina = 90, max_stamina = 100,
			knowTalent = function() return true end,
		}
	end

	-- air < max_air (normal blue) + 4 class resources -> clamped to max_count=4, air first
	local res_normal = Mobile.collectPlayerResources(make_player(75, 100), 4)
	assert_eq(#res_normal, 4, "air prepended and total clamped strictly to max_count=4")
	assert_eq(res_normal[1].id, "air", "air is at index 1")
	assert_eq(res_normal[1].text, "空气 75/100", "air text localized in zh_hans")
	assert_eq(res_normal[1].color[1], 110, "normal air color R=110")
	assert_eq(res_normal[1].color[2], 205, "normal air color G=205")
	assert_eq(res_normal[1].color[3], 255, "normal air color B=255")

	-- low air (< 35%) switches to warning color
	local res_low = Mobile.collectPlayerResources(make_player(20, 100), 4)
	assert_eq(res_low[1].id, "air", "low air is at index 1")
	assert_eq(res_low[1].color[1], 235, "low air warning R=235")
	assert_eq(res_low[1].color[2], 105, "low air warning G=105")
	assert_eq(res_low[1].color[3], 70, "low air warning B=70")

	-- full air == max_air -> omitted
	local res_full = Mobile.collectPlayerResources(make_player(100, 100), 4)
	assert_eq(#res_full, 4, "full air omitted; 4 class resources remain")
	assert_true(res_full[1].id ~= "air", "air not present when air == max_air")

	package.loaded["engine.ui.Dialog"] = orig_dialog
end)

-- =========================================================================
-- Scenario 5: Chat 3-line escort text without scrollbar truncation + M13 clamp
-- =========================================================================
run_scenario("5. Chat 3-line escort dialog avoids scrollbar truncation after makeUI + reclampToSafeArea", function()
	-- Restore real engine UI modules for Chat
	package.loaded["engine.ui.Dialog"] = nil
	package.loaded["engine.ui.Base"] = nil
	package.loaded["engine.ui.Textzone"] = nil
	package.loaded["engine.ui.VariableList"] = nil
	package.loaded["engine.ui.Slider"] = nil
	package.loaded["engine.ui.Separator"] = nil
	package.loaded["engine.Mouse"] = nil
	package.loaded["mod.dialogs.Chat"] = nil

	-- Minimal UI Base & Dialog support
	package.loaded["engine.ui.Base"] = make_class{
		ui = "metal",
		init = function(self, t)
			self.font = make_font(16)
			self.font_h = 16
			self.w = (t and t.w) or 100
			self.h = (t and t.h) or 24
			self.mouse = { registerZone = function() return {} end, reset = function() end }
			self.key = { addBinds = function() end, addCommands = function() end }
		end,
		getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
		makeFrame = function() return { b2 = { h = 8 }, b4 = { w = 8 }, b6 = { w = 8 }, b8 = { h = 8 } } end,
		drawFrame = function() end,
		generate = function() end,
	}
	package.loaded["engine.ui.Slider"] = make_class{
		init = function(self, t)
			self.w = 16
			self.h = t.size or 100
			self.pos = 0
			self.max = t.max or 0
		end,
		display = function() end,
	}
	package.loaded["engine.ui.Textzone"] = make_class{
		init = function(self, t)
			self.w = t.width or 300
			self.scrollbar = t.scrollbar and { w = 16, pos = 0, max = 100 } or nil
			local text = tostring(t.text or "")
			local lines = text:splitLines(self.w - (self.scrollbar and 16 or 0))
			local natural_h = math.max(16, #lines * 20)
			if t.auto_height then
				self.h = natural_h
			else
				self.h = t.height or natural_h
			end
			self.max_h = natural_h
		end,
		adjustHeight = function() end,
	}
	package.loaded["engine.ui.VariableList"] = make_class{
		init = function(self, t)
			self.w = t.width or 300
			self.list = t.list or {}
			self.min_items_shown = t.min_items_shown
			local total_h = 0
			for _, it in ipairs(self.list) do
				local lines = tostring(it.name or ""):splitLines(self.w - 20)
				total_h = total_h + math.max(24, #lines * 20 + 6)
			end
			if t.max_height and total_h > t.max_height then
				self.h = t.max_height
				self.scrollbar = { w = 16, pos = 0, max = total_h - t.max_height }
			else
				self.h = total_h
				self.scrollbar = nil
			end
		end,
		adjustHeight = function() end,
	}

	local RealDialog = make_class{
		init = function(self, title, w, h)
			self.title = title
			self.w = w or 500
			self.h = h or 400
			self.iw = self.w - 20
			self.ih = self.h - 40
			self.ix = 10
			self.iy = 30
			self.frame = { ox1 = -10, ox2 = 10, oy1 = -30, oy2 = 10 }
			self.display_x = 100
			self.display_y = 100
			self.uis = {}
			self.key = { addBinds = function() end, addCommands = function() end }
			self.mouse = { registerZone = function() return {} end, reset = function() end }
		end,
		loadUI = function(self, uis)
			self.uis = uis
			local y = 0
			for _, u in ipairs(uis) do
				u.x = u.left or 0
				u.y = u.top or y
				y = u.y + (u.ui.h or 0)
			end
		end,
		setupUI = function(self, resize_w, resize_h)
			if resize_h then
				local max_y = 0
				for _, u in ipairs(self.uis) do
					local bot = (u.y or 0) + (u.ui and u.ui.h or 0)
					if bot > max_y then max_y = bot end
				end
				self.ih = max_y
				self.h = max_y + 40
			end
		end,
		setFocus = function() end,
		getUITexture = function() return { w = 8, h = 8, t = { toScreenFull = function() end } } end,
		reclampToSafeArea = function(self)
			local _, _, sw, sh = core.display.getSafeArea()
			local max_w = math.max(120, sw - 40)
			local max_h = math.max(120, sh - 24)
			if self.w > max_w then
				self.w = max_w
				self.iw = max_w - 20
			end
			if self.h > max_h then
				self.h = max_h
				self.ih = max_h - 40
			end
		end,
	}
	package.loaded["engine.ui.Dialog"] = RealDialog
	package.loaded["mod.dialogs.Chat"] = nil

	mock_safe = { x = 80, y = 0, w = 1627, h = 771 }
	mock_display_w, mock_display_h = 1707, 771
	_G.game = { w = mock_display_w, h = mock_display_h, unregisterDialog = function() end }

	local Chat = require "mod.dialogs.Chat"
	local chat_obj = {
		npc = { getName = function() return "受伤的先知" end },
		player = {},
		chats = {
			welcome = {
				text = "感谢你救了我！请护送我穿过这片危险的废墟。\n只要到达传送门我就会报答你。\n我们出发吧。",
				answers = {
					{ "跟我来，我会保护你。" },
					{ "抱歉，我现在没空。" },
				},
			},
		},
		replace = function(_, s) return s end,
		get = function(self, id) return self.chats[id] end,
	}

	local d = Chat.new(chat_obj, "welcome", 500)
	-- Landscape width widened to ~45% of 1707 (~768px)
	assert_ge(d.w, 700, "Chat landscape width widened (" .. tostring(d.w) .. " >= 700)")
	-- Call reclampToSafeArea() just like game:registerDialog() does right after Chat.new()
	d:reclampToSafeArea()
	assert_eq(d.c_desc.scrollbar, nil, "3-line escort Chat does NOT enable scrollbar after makeUI + reclampToSafeArea")
	assert_eq(d.c_list.min_items_shown, 0, "M13 preserved: VariableList uses min_items_shown = 0")
	-- c_desc and c_list do not overlap
	local desc_u, list_u = d.uis[1], d.uis[2]
	assert_le(desc_u.y + desc_u.ui.h, list_u.y, "c_desc strictly above c_list with zero overlap")

	-- Dynamically shrink safe area (e.g. split screen / soft keyboard) -> reclampToSafeArea clamps cleanly
	mock_safe = { x = 0, y = 0, w = 480, h = 160 }
	d:reclampToSafeArea()
	assert_le(d.c_desc.h + 8 + d.c_list.h, d.ih + 24, "shrunk safe area clamps Chat content cleanly")
	assert_le(d.uis[1].y + d.uis[1].ui.h, d.uis[2].y, "shrunk safe area still has zero overlap between c_desc and c_list")
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
