-- Unit tests for Batch 38:
--   1. CharacterSheet & UseTalents mobile zh_hans translations (zero untranslated short labels)
--   2. Game:changeLevel no_use_allowed = true + ShowEquipInven use guard + player-inscription live item relocation
--   3. VariableList:touchScroll + Dialog:findTouchTarget overlapping non-focusable passthrough + Chat mobile non-overlap
--   4. Dialog:resize tap-outside margins + bottom-right Close (关闭) button on 5 big dialogs with zero overlap
--   5. Inventory N205 (c_tabs == nil F1 safe) & N206 (scrollbar.max reaches last row)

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
local function assert_ge(a, b, msg)
	if a >= b then total_pass = total_pass + 1
	else total_fail = total_fail + 1; error(string.format("ASSERT GE FAIL (%s): got %s < %s", tostring(msg or ""), tostring(a), tostring(b)), 2) end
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
		glScissor = function() end,
		newFont = function(_, sz)
			local h = sz or 16
			return setmetatable({}, {
				__index = {
					lineSkip = function() return h end,
					size = function(_, s) return #(tostring(s or "")) * 8, h end,
					draw = function(_, s)
						return { { w = #(tostring(s or "")) * 8, h = h, _tex_w = 64, _tex_h = h, _tex = { toScreenFull = function() end } } }
					end,
					setStyle = function() end,
					getStyle = function() return "normal" end,
				},
			})
		end,
		newSurface = function(w, h)
			return setmetatable({
				w = w, h = h,
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return { toScreenFull = function() end }, w, h end,
			}, { __index = {} })
		end,
		drawQuad = function() end,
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
util.sp = function(v) return math.floor(v * mock_dp_scale + 0.5) end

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
function MouseMock:unregisterZone(name)
	for i = #self.areas, 1, -1 do if self.areas[i].name == name then table.remove(self.areas, i) end end
end
function MouseMock:getZone(name)
	for i = 1, #self.areas do if self.areas[i].name == name then return self.areas[i] end end
	return nil
end
package.loaded["engine.Mouse"] = MouseMock

local BaseStub = class.make({})
BaseStub.ui = "metal"
BaseStub.ui_conf = {
	metal = {
		frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
		frame_darkness = 0.6, frame_alpha = 1,
		dialog_frame = { b7="", b9="", b1="", b3="", b8="", b4="", b2="", b6="", b5="", ox1=-5, ox2=5, oy1=-5, oy2=5 },
	},
}
BaseStub.ui_conf.chat = BaseStub.ui_conf.metal
BaseStub.font = core.display.newFont("default", 16)
BaseStub.font_h = 16
BaseStub.font_bold = core.display.newFont("bold", 16)
BaseStub.font_bold_h = 16
BaseStub.font_mono = core.display.newFont("mono", 14)
BaseStub.font_mono_h = 14
function BaseStub:init(t)
	self.mouse = self.mouse or MouseMock.new()
	self.key = self.key or KeyBindMock.new()
	if t and t.font then
		self.font = t.font
		self.font_h = t.font:lineSkip()
	else
		self.font = self.font or BaseStub.font
		self.font_h = self.font_h or 16
	end
	self.font_bold = self.font_bold or BaseStub.font_bold
	self.font_bold_h = self.font_bold_h or 16
	if (self.w or self.h) and self.generate then self:generate() end
end
function BaseStub:makeKeyChar(i) return string.char(96 + ((i - 1) % 26) + 1) end
function BaseStub:makeFrame(_, w, h)
	return { w = w or 64, h = h or 64, b4 = { w = 4 }, b6 = { w = 4 }, b8 = { w = 6 } }
end
function BaseStub:drawFrame() end
function BaseStub:drawFontLine(_, text)
	return { w = #(tostring(text or "")) * 8, h = 16, tw = 64, th = 16, t = { toScreenFull = function() end } }
end
function BaseStub:sound() end
function BaseStub:getUITexture() return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end } } end
function BaseStub:changeDefault() end
package.loaded["engine.ui.Base"] = BaseStub
package.loaded["engine.ui.Focusable"] = class.make({})
package.loaded["engine.ui.UIGroup"] = class.make({})

local RealDialog = require "engine.ui.Dialog"

local ButtonMock = {
	new = function(t)
		local text = tostring(t.text or "")
		return {
			text = text,
			w = (t.width or math.max(52, #text * 7 + 12)) + 16,
			h = t.height or 36,
			disabled = t.disabled or false,
			hide = t.hide or false,
			fct = t.fct,
			can_focus = true,
			mouse = MouseMock.new(),
			key = KeyBindMock.new(),
			setFocus = function() end,
			generate = function() end,
		}
	end,
}
package.loaded["engine.ui.Button"] = ButtonMock
package.loaded["engine.ui.Tab"] = {
	new = function(t)
		local tab = {
			title = t.title or "", w = math.max(60, #(tostring(t.title or "")) * 7 + 16), h = 30,
			selected = t.default or false, can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(),
			setFocus = function() end, generate = function() end, select = function() end,
		}
		return tab
	end,
	generate = function() end,
}
package.loaded["engine.ui.Separator"] = { new = function(t) return { w = 8, h = t.size or 200, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end } end }
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		local txt = tostring(t.text or "")
		local lines = 1
		for _ in txt:gmatch("\n") do lines = lines + 1 end
		local h = t.auto_height and math.max(24, lines * 20) or (t.height or 40)
		return {
			w = t.width or 200, h = h, text = txt, scrollbar = t.scrollbar,
			can_focus = t.can_focus ~= nil and t.can_focus or false,
			mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end, generate = function() end,
		}
	end,
}
package.loaded["engine.ui.TextzoneList"] = {
	new = function(t)
		return {
			w = t.width or 200, h = t.height or 200, scrollbar = t.scrollbar, can_focus = true,
			mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end,
			erase = function() end, switchItem = function() end, createItem = function() end,
		}
	end,
}
package.loaded["engine.ui.SurfaceZone"] = {
	new = function(t)
		return {
			w = t.width or 200, h = t.height or 200, s = core.display.newSurface(t.width or 200, t.height or 200),
			can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(),
			setFocus = function() end, update = function() end,
		}
	end,
}
package.loaded["engine.ui.EquipDoll"] = { new = function(t) return { w = math.floor(260 * (t.scale or 1)), h = math.floor(380 * (t.scale or 1)), uis = {}, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end } end }
package.loaded["engine.ui.TreeList"] = {
	new = function(t)
		local flat = {}
		for _, grp in ipairs(t.tree or {}) do
			flat[#flat + 1] = grp
			for _, n in ipairs(grp.nodes or {}) do flat[#flat + 1] = n end
		end
		return {
			w = t.width or 200, h = t.height or 200, columns = t.columns, tree = t.tree or {}, list = flat,
			can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(),
			setFocus = function() end, generate = function() end,
		}
	end,
}
package.loaded["engine.ui.ListColumns"] = {
	new = function(t)
		return {
			w = t.width or 200, h = t.height or 200, columns = t.columns, list = t.list or {}, sel = 1,
			can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(),
			setFocus = function() end, setList = function(self, l) self.list = l or {} end,
			generate = function() end, display = function() end, onSelect = function() end,
			scrollbar = { pos = 0, max = 100 },
		}
	end,
}
package.loaded["engine.ui.Inventory"] = {
	new = function(t)
		local inv = {
			w = t.width, h = t.height, columns = t.columns, inven = t.inven,
			fct = t.fct, on_select = t.select, inven_list = {},
			can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end,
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
package.loaded["engine.ui.Slider"] = require "engine.ui.Slider"
package.loaded["engine.FontPackage"] = { getFont = function() return "mono", 16 end }
package.loaded["engine.interface.ActorTalents"] = { talents_types_def = {}, talents_def = {} }
package.loaded["engine.interface.ActorStats"] = {}
package.loaded["mod.class.interface.TooltipsData"] = class.make({})
_G.mod = { class = { Actor = { resources_def = {}, StatusTypes = {} }, interface = { TooltipsData = package.loaded["mod.class.interface.TooltipsData"] } } }
package.loaded["engine.Map"] = { tiles = { loadImage = function() return nil end } }
package.loaded["engine.Entity"] = { new = function(t) return t end }
package.loaded["mod.dialogs.Birther"] = { birth_descriptor_def = {} }
package.loaded["engine.dialogs.GetQuantity"] = { new = function(_, _, _, _, cb) return { cb = cb } end }
package.loaded["engine.dialogs.GetText"] = { new = function(_, _, _, _, cb) return { cb = cb } end }
_G.engine = { ui = { Dialog = RealDialog }, interface = { PlayerHotkeys = { bindAllHotkeys = function() end } } }

-- =========================================================================
-- 1. CharacterSheet & UseTalents zh_hans translations + Close button layout
-- =========================================================================
run_scenario("CharacterSheet & UseTalents: zh_hans mobile translations + bottom-right Close button", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local unregistered = {}
	local registered = {}
	local actor = {
		name = "Hero", player = true, level = 10, unused_stats = 1, unused_talents = 0, unused_generics = 0, unused_talents_types = 0,
		quickSwitchWeapons = true, off_weapon_slots = false, all_kills_kind = {},
		hotkey = {}, nb_hotkey_pages = 3, hotkey_page = 1, inven = {},
		talents = { T_FLAME = 1 },
		talents_def = { T_FLAME = { id = "T_FLAME", name = "Flame", type = { "spell/fire", 1 }, mode = "activated" } },
		talents_types = { ["spell/fire"] = true },
		talents_types_def = { ["spell/fire"] = { name = "Fire", description = "Fire" } },
		getName = function(self) return self.name end,
		getTalentFromId = function(_, id) return { id = id, name = "Flame", type = { "spell/fire", 1 }, mode = "activated" } end,
		getTalentTypeFrom = function(_, tt) return { name = tt } end,
		getTalentFullDescription = function() return "desc" end,
		isTalentActive = function() return false end,
		isTalentCoolingDown = function() return false end,
		isTalentAuto = function() return false end,
		isTalentConfirmable = function() return false end,
		getTalentDisplayName = function(_, t) return t.name end,
		preUseTalent = function() return true end,
		knowTalent = function() return true end,
		attr = function() return nil end,
		getInven = function() return {} end,
		clone = function(self) return self end,
	}
	_G.game = {
		w = 1707, h = 771, player = actor, total_playtime = 10, last_update = os.time(), real_starttime = os.time(),
		turn = 1, calendar = { DAY = 1000, getTimeDate = function() return "1st" end, getDayOfYear = function() return 1 end, getMonthName = function() return "Allure" end },
		tooltip = {}, dialogs = {},
		getPlayer = function() return actor end,
		registerDialog = function(_, d) registered[#registered + 1] = d end,
		unregisterDialog = function(_, d) unregistered[#unregistered + 1] = d end,
		saveSettings = function() end,
		key = KeyBindMock.new(),
		party = { countInventoryAble = function() return 1 end },
	}

	local CharacterSheet = require "mod.dialogs.CharacterSheet"
	local orig_drawDialog = CharacterSheet.drawDialog
	CharacterSheet.drawDialog = function() end
	local cs = CharacterSheet.new(actor)
	assert_eq(cs.c_general.title, "常规", "CharacterSheet mobile c_general -> 常规")
	assert_eq(cs.c_attack.title, "攻击", "CharacterSheet mobile c_attack -> 攻击")
	assert_eq(cs.c_defence.title, "防御", "CharacterSheet mobile c_defence -> 防御")
	assert_eq(cs.c_talents.title, "技能", "CharacterSheet mobile c_talents -> 技能")
	assert_eq(cs.equip_set, "main", "N208: equip_set remains canonical 'main'")
	assert_eq(cs.c_equipment.title, "装备", "Equipment tab has no set suffix")
	cs.c_equipment:generate()
	assert_eq(cs.c_equipment.title, "装备", "Redrawing retains the short label")
	assert_true(not cs.b_mobile_equip_swap, "No set toggle on mobile")
	assert_eq(cs.b_show_equipment.text, "物品栏", "CharacterSheet b_show_equipment -> 物品栏")
	assert_eq(cs.b_levelup.text, "升级", "CharacterSheet b_levelup -> 升级")
	assert_eq(cs.b_mobile_close.text, "关闭", "CharacterSheet b_mobile_close -> 关闭")
	assert_true(cs.c_tut.text:find("点击任意属性查看详情", 1, true) ~= nil, "CharacterSheet c_tut mobile hint in zh")

	-- Close button does not overlap b_talents_sorting on talents tab
	local u_sort = cs.ui_by_ui[cs.b_talents_sorting]
	local u_close = cs.ui_by_ui[cs.b_mobile_close]
	assert_true(u_sort ~= nil and u_close ~= nil, "both b_talents_sorting and b_mobile_close in uis")
	assert_le(u_sort.x + cs.b_talents_sorting.w, u_close.x, "b_talents_sorting sits left of b_mobile_close (zero overlap)")

	-- showMobileTooltip uses 详情 title
	cs:showMobileTooltip("Stat details")
	assert_true(cs._mobile_tooltip_dialog ~= nil, "mobile tooltip dialog created")
	assert_eq(cs._mobile_tooltip_dialog.title, "详情", "showMobileTooltip title -> 详情")

	-- Clicking b_mobile_close closes CharacterSheet
	local before_unreg = #unregistered
	cs.b_mobile_close.fct()
	assert_true(#unregistered > before_unreg, "CharacterSheet b_mobile_close closes dialog")
	CharacterSheet.drawDialog = orig_drawDialog

	-- UseTalents mobile zh_hans labels + Close button + Bind popup title
	local UseTalents = require "mod.dialogs.UseTalents"
	local ut = UseTalents.new(actor)
	assert_eq(ut.c_list.columns[3].name, "键位", "UseTalents Key column -> 键位")
	assert_eq(ut.b_mobile_use.text, "使用", "UseTalents Use -> 使用")
	assert_eq(ut.b_mobile_bind.text, "绑定", "UseTalents Bind -> 绑定")
	assert_eq(ut.b_mobile_auto.text, "自动/确认", "UseTalents Auto / Confirm -> 自动/确认")
	assert_eq(ut.b_mobile_levelup.text, "升级", "UseTalents Levelup -> 升级")
	assert_eq(ut.b_mobile_close.text, "关闭", "UseTalents Close -> 关闭")
	assert_le(ut.ui_by_ui[ut.b_mobile_levelup].x + ut.b_mobile_levelup.w, ut.ui_by_ui[ut.b_mobile_close].x, "UseTalents levelup does not overlap Close")
	ut.cur_item = { talent = "T_FLAME", name = "Flame" }
	ut.selected_talent_id = "T_FLAME"
	ut:mobileBindSelected()
	local bind_dlg = registered[#registered]
	assert_true(bind_dlg and bind_dlg.title:find("绑定：Flame", 1, true) ~= nil, "UseTalents Bind popup title translated in zh")
	local before_ut = #unregistered
	ut.b_mobile_close.fct()
	assert_eq(#unregistered, before_ut + 1, "UseTalents b_mobile_close closes dialog")
end)

-- =========================================================================
-- 2. Map-change no_use_allowed + player-inscription live item resolution
-- =========================================================================
run_scenario("Map-change transmo disables Use in ShowEquipInven + player-inscription resolves live bag index", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	local use_calls = 0
	local rune = {
		name = "Rune: Shielding", type = "scroll", __transmo = false,
		getName = function(self) return self.name end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getNumber = function() return 1 end,
		wornInven = function() return nil end,
		canUseObject = function() return true end,
		isIdentified = function() return true end,
		getDesc = function() return "rune" end,
		forAllStack = function(self, fn) fn(self) end,
	}
	local bag = { rune }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function(_, k) return k == "has_transmo" and true or nil end,
		transmoFilter = function() return true end,
		playerUseItem = function() use_calls = use_calls + 1; return true end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = { w = 1707, h = 771, tooltip = {}, dialogs = {}, registerDialog = function() end, unregisterDialog = function() end, party = { countInventoryAble = function() return 1 end } }
	local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
	local d = ShowEquipInven.new("Transmo", actor, nil, function() end)
	d.no_use_allowed = true
	d:select(d.c_inven.inven_list[1])
	local specs = d:getMobileActionSpecs(d.c_inven.inven_list[1])
	for _, s in ipairs(specs) do
		assert_true(s.action ~= "use", "no_use_allowed omits 'use' from mobile action bar")
	end
	assert_false(d:mobileRunAction("use"), "mobileRunAction('use') rejected when no_use_allowed == true")
	assert_eq(use_calls, 0, "playerUseItem not called when no_use_allowed == true")

	-- Verify Game.lua changeLevel sets d.no_use_allowed = true
	local gf = assert(io.open("game/modules/tome/class/Game.lua", "r"))
	local gsrc = gf:read("*a"); gf:close()
	assert_true(gsrc:find("d.no_use_allowed = true", 1, true) ~= nil, "Game.lua changeLevel sets d.no_use_allowed = true")

	-- Test real player-inscription.lua with bag shift and missing object
	local other = { name = "Potion" }
	local insc_obj = { name = "Infusion: Wild" }
	local p_bag = { other, insc_obj }
	local removed_calls = {}
	local set_calls = 0
	local set_ret = true
	local fake_player = {
		max_inscriptions = 3,
		inscriptions = { "INFUSION:_REGENERATION_1", "INFUSION:_WILD_2", "RUNE:_SHIELDING_3" },
		inscriptions_slots_added = 0,
		unused_talents_types = 1,
		inven = { [1] = p_bag },
		getInven = function() return p_bag end,
		getTalentFromId = function(_, id) return { name = id } end,
		getTalentFullDescription = function() return "desc" end,
		setInscription = function() set_calls = set_calls + 1; return set_ret end,
		removeObject = function(_, inv, idx) removed_calls[#removed_calls + 1] = { inv = inv, idx = idx, obj = p_bag[idx] }; table.remove(p_bag, idx) end,
	}
	local captured_chat = nil
	local insc_fn = assert(loadfile("game/modules/tome/data/chats/player-inscription.lua"))
	setfenv(insc_fn, setmetatable({
		iname = "INFUSION:_WILD", idata = {}, obj = insc_obj, inven = "INVEN", item = 2, replace_same = nil,
		player = fake_player, _t = _G._t, game = _G.game,
		newChat = function(t) captured_chat = t end,
	}, { __index = _G }))
	insc_fn()
	assert_true(captured_chat ~= nil and #captured_chat.answers >= 5, "player-inscription generated answers including Buy new slot & Cancel")

	-- Bag shifts (other removed, insc_obj moves from index 2 -> 1) before answering "Buy a new slot"
	table.remove(p_bag, 1)
	local buy_ans = captured_chat.answers[4]
	buy_ans.action(nil, fake_player)
	assert_eq(set_calls, 1, "live inscription applied after bag shift")
	assert_eq(removed_calls[1].idx, 1, "removed at live index 1 (not stale index 2)")
	assert_eq(removed_calls[1].obj, insc_obj, "removed exact insc_obj")
	assert_eq(fake_player.unused_talents_types, 0, "category point spent once")

	-- If insc_obj is already gone from bag, answering again aborts safely without spending points or overwriting
	fake_player.unused_talents_types = 1
	buy_ans.action(nil, fake_player)
	assert_eq(set_calls, 1, "missing object aborts setInscription")
	assert_eq(fake_player.unused_talents_types, 1, "missing object does NOT deduct category point")

	-- M14: setInscription returning false rolls back Buy-new-slot counters and does NOT remove item
	local insc_obj2 = { name = "Rune: Blink" }
	p_bag[1] = insc_obj2
	fake_player.max_inscriptions = 3
	fake_player.inscriptions_slots_added = 0
	fake_player.unused_talents_types = 2
	set_ret = false
	local captured_fail = nil
	local insc_fn2 = assert(loadfile("game/modules/tome/data/chats/player-inscription.lua"))
	setfenv(insc_fn2, setmetatable({
		iname = "RUNE:_BLINK", idata = {}, obj = insc_obj2, inven = p_bag, item = 1, replace_same = nil,
		player = fake_player, _t = _G._t, game = _G.game,
		newChat = function(t) captured_fail = t end,
	}, { __index = _G }))
	insc_fn2()
	local before_rem = #removed_calls
	captured_fail.answers[1].action(nil, fake_player) -- replace branch
	assert_eq(#removed_calls, before_rem, "M14: replace branch does not remove item when setInscription returns false")
	captured_fail.answers[4].action(nil, fake_player) -- buy new slot branch
	assert_eq(#removed_calls, before_rem, "M14: buy-slot branch does not remove item when setInscription returns false")
	assert_eq(fake_player.unused_talents_types, 2, "M14: unused_talents_types rolled back on failure")
	assert_eq(fake_player.max_inscriptions, 3, "M14: max_inscriptions rolled back on failure")
	assert_eq(fake_player.inscriptions_slots_added, 0, "M14: inscriptions_slots_added rolled back on failure")

	-- M14: Foreign/stale raw inventory table (not owned by player) is rejected
	set_ret = true
	local foreign_bag = { insc_obj2 }
	local captured_foreign = nil
	local insc_fn3 = assert(loadfile("game/modules/tome/data/chats/player-inscription.lua"))
	setfenv(insc_fn3, setmetatable({
		iname = "RUNE:_BLINK", idata = {}, obj = insc_obj2, inven = foreign_bag, item = 1, replace_same = nil,
		player = fake_player, _t = _G._t, game = _G.game,
		newChat = function(t) captured_foreign = t end,
	}, { __index = _G }))
	insc_fn3()
	local before_set = set_calls
	captured_foreign.answers[1].action(nil, fake_player)
	assert_eq(set_calls, before_set, "M14: foreign raw inventory table rejected")
end)

-- =========================================================================
-- 3. VariableList:touchScroll + Dialog:findTouchTarget + Chat mobile layout
-- =========================================================================
run_scenario("VariableList:touchScroll, Dialog:findTouchTarget passthrough, and Chat mobile layout", function()
	mock_mobile = true
	local VariableList = require "engine.ui.VariableList"
	local items = {}
	for i = 1, 8 do items[i] = { name = "Answer option " .. i } end
	local vl = VariableList.new{ width = 300, max_height = 80, min_items_shown = 2, list = items, fct = function() end }
	assert_true(vl.scrollbar ~= nil, "VariableList creates scrollbar when items overflow max_height")
	assert_eq(vl.scroll, 0, "initial scroll == 0")
	vl.scroll_inertia = 12
	vl:touchScroll(-50)
	assert_eq(vl.scroll, 50, "touchScroll(-50) scrolls down by 50px")
	assert_eq(vl.scrollbar.pos, 50, "scrollbar.pos synced")
	assert_eq(vl.scroll_inertia, 0, "scroll_inertia zeroed on touchScroll")
	vl:touchScroll(-5000)
	local expected_max = math.max(0, vl._total_h - vl.h)
	assert_eq(vl.scroll, expected_max, "touchScroll clamps cleanly at bottom (" .. expected_max .. ")")
	vl:touchScroll(5000)
	assert_eq(vl.scroll, 0, "touchScroll clamps cleanly at top (0)")

	-- Dialog:findTouchTarget skips overlapping non-focusable non-scrollable widget (c_desc) to hit c_list
	local dlg = RealDialog.new("Overlap", 400, 300)
	local non_focus = { w = 300, h = 150, can_focus = false, mouse = MouseMock.new() }
	local focusable_list = { w = 300, h = 150, can_focus = true, scrollbar = true, touchScroll = function() end, mouse = MouseMock.new() }
	dlg.uis = {
		{ x = 10, y = 10, ui = non_focus },
		{ x = 10, y = 60, ui = focusable_list },
	}
	local hit_overlap = dlg:findTouchTarget(50, 80)
	assert_eq(hit_overlap.widget, focusable_list, "findTouchTarget prefers overlapping focusable/scrollable c_list over non-focusable c_desc")
	local hit_only_desc = dlg:findTouchTarget(50, 20)
	assert_eq(hit_only_desc.widget, non_focus, "findTouchTarget falls back to non-focusable widget when no interactive widget overlaps")

	-- mod.dialogs.Chat mobile layout: long text + 6 answers never overlap and list gets >= 120px
	local EngineChatStub = class.inherit(RealDialog)({})
	function EngineChatStub:init(chat, id, width)
		self.chat = chat
		self.npc = chat.npc
		self.player = chat.player
		self.text = chat.text
		self.list = chat.answers
		RealDialog.init(self, "", width, 500)
		self:makeUI()
	end
	package.loaded["engine.dialogs.Chat"] = EngineChatStub
	package.loaded["mod.dialogs.elements.ChatPortrait"] = {
		new = function() return { w = 64, h = 64, adjustHeight = function() end, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end } end,
	}
	package.loaded["mod.dialogs.Chat"] = nil
	local ModChat = require "mod.dialogs.Chat"
	local long_text = string.rep("Long inscription description line.\n", 25)
	local answers = {}
	for i = 1, 6 do answers[i] = { name = "Slot " .. i } end
	local chat_dlg = ModChat.new({
		npc = { name = "Player", image = "portrait/unknown.png" },
		player = { name = "Player", image = "portrait/unknown.png" },
		text = long_text,
		answers = answers,
	}, "welcome", 500)
	assert_true(chat_dlg.c_desc.scrollbar == true, "Chat mobile caps tall c_desc with scrollbar=true")
	assert_ge(chat_dlg.c_list.max_h, 120, "Chat mobile guarantees c_list max_h >= 120")
	local desc_entry = chat_dlg.ui_by_ui[chat_dlg.c_desc]
	local list_entry = chat_dlg.ui_by_ui[chat_dlg.c_list]
	assert_ge(list_entry.y, desc_entry.y + chat_dlg.c_desc.h, "Chat mobile c_list sits strictly below c_desc (zero overlap)")

	-- M13: Multi-line wrapped answers (5 items, each 3 lines tall) still obey c_list.h <= max_h & touchScroll reaches 5th item
	local orig_draw = BaseStub.font.draw
	local tall_font = setmetatable({}, {
		__index = {
			lineSkip = function() return 24 end,
			size = function(_, s) return #(tostring(s or "")) * 8, 24 end,
			draw = function()
				-- Simulate 3 wrapped lines per answer (76px each -> 3 items would be 228px > list_max_h if min_items_shown=3!)
				local line = { w = 120, h = 24, _tex_w = 128, _tex_h = 24, _tex = { toScreenFull = function() end } }
				return { line, line, line }
			end,
		},
	})
	local orig_safe = mock_safe
	mock_safe = { x = 0, y = 0, w = 480, h = 260 }
	local chat_tall = ModChat.new({
		npc = { name = "Player", image = "portrait/unknown.png" },
		player = { name = "Player", image = "portrait/unknown.png" },
		dialog_answer_font = tall_font,
		text = long_text,
		answers = { { name = "A1" }, { name = "A2" }, { name = "A3" }, { name = "A4" }, { name = "A5_BOTTOM" } },
	}, "welcome", 400)
	assert_le(chat_tall.c_list.h, chat_tall._mobile_list_max_h, "M13: multi-line answers strictly obey c_list.h <= list_max_h (min_items_shown=0)")
	assert_true(chat_tall.c_list.scrollbar ~= nil, "M13: scrollbar enabled for overflowing multi-line answers")
	chat_tall.c_list:touchScroll(-1000)
	local item5 = chat_tall.c_list.list[5]
	assert_true(item5.start_h - chat_tall.c_list.scroll < chat_tall.c_list.h, "M13: touchScroll reaches 5th bottom answer")

	-- M13: Dynamic safe-area shrink + reclampToSafeArea keeps c_desc and c_list non-overlapping
	mock_safe = { x = 0, y = 0, w = 360, h = 210 }
	chat_tall:reclampToSafeArea()
	local d2 = chat_tall.ui_by_ui[chat_tall.c_desc]
	local l2 = chat_tall.ui_by_ui[chat_tall.c_list]
	assert_ge(l2.y, d2.y + chat_tall.c_desc.h, "M13: after reclampToSafeArea, c_list still sits strictly below c_desc")
	assert_le(chat_tall.c_list.h, chat_tall._mobile_list_max_h, "M13: after reclampToSafeArea, c_list.h <= list_max_h")
	mock_safe = orig_safe
end)

-- =========================================================================
-- 4. Dialog:resize tap-outside margins + Close buttons on ShowEquipInven / ShowStore / ShowPickupFloor
-- =========================================================================
run_scenario("Dialog:resize tap-outside margins & Close buttons on ShowEquipInven / ShowStore / ShowPickupFloor", function()
	mock_mobile = true
	config.settings.locale = "zh_hans"
	-- Tap-outside eligible dialog gets clear margins (pad_x=40, pad_y=23 on 1627x771 @ 1.44dp)
	local d_out = RealDialog.new("Big", 1627, 771)
	d_out.key:addBind("EXIT", function() end)
	d_out:resize(1627, 771, true)
	assert_le(d_out.w, mock_safe.w - 40, "tap-outside dialog leaves >= 20px left+right margin (got w=" .. d_out.w .. ")")
	assert_le(d_out.h, mock_safe.h - 24, "tap-outside dialog leaves >= 12px top+bottom margin (got h=" .. d_out.h .. ")")

	-- Non-tap-outside dialog keeps compact pad = dp(4)
	local d_lock = RealDialog.new("Locked", 1627, 771)
	d_lock.no_exit = true
	d_lock:resize(1627, 771, true)
	assert_true(d_lock.w > d_out.w, "non-tap-outside dialog keeps tighter compact padding")

	-- ShowEquipInven, ShowStore, ShowPickupFloor all have Close (关闭) on bottom-right without overlap
	local unregistered = 0
	local obj = {
		name = "Iron Sword", type = "weapon", encumber = 2,
		getName = function(self) return self.name end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getNumber = function() return 1 end,
		wornInven = function() return "MAINHAND" end,
		canUseObject = function() return false end,
		isIdentified = function() return true end,
		getDesc = function() return "sword" end,
		forAllStack = function(self, fn) fn(self) end,
	}
	local bag = { obj }
	local actor = {
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} }, money = 100,
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		attr = function() return nil end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = {
		w = 1707, h = 771, tooltip = {}, dialogs = {},
		registerDialog = function() end,
		unregisterDialog = function() unregistered = unregistered + 1 end,
		onTickEnd = function() end,
		party = { countInventoryAble = function() return 1 end },
		level = { map = { getObjectTotal = function() return 1 end, getObject = function(_, _, _, i) return i == 1 and obj or nil end } },
	}

	local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
	local dei = ShowEquipInven.new("Inventory", actor, nil, function() end)
	assert_eq(dei.b_mobile_close.text, "关闭", "ShowEquipInven Close -> 关闭")
	assert_le(dei.ui_by_ui[dei.b_mobile_drop].x + dei.b_mobile_drop.w, dei.ui_by_ui[dei.b_mobile_close].x, "ShowEquipInven Drop sits left of Close")
	dei.b_mobile_close.fct()
	assert_eq(unregistered, 1, "ShowEquipInven Close triggers EXIT")

	local ShowStore = require "mod.dialogs.ShowStore"
	local ds = ShowStore.new("Store", { obj }, bag, nil, nil, function() end, function() return "" end, function() return 10 end, true, true, nil, { INVEN_INVEN = 1, store = { purse = 100 } }, actor)
	assert_eq(ds.b_mobile_close.text, "关闭", "ShowStore Close -> 关闭")
	assert_le(ds.ui_by_ui[ds.b_mobile_trade].x + ds.b_mobile_trade.w, ds.ui_by_ui[ds.b_mobile_close].x, "ShowStore Trade sits left of Close")
	ds.b_mobile_close.fct()
	assert_eq(unregistered, 2, "ShowStore Close triggers EXIT")

	local ShowPickupFloor = require "engine.dialogs.ShowPickupFloor"
	local dpf = ShowPickupFloor.new("Pickup", 1, 1, nil, function() end, nil, actor)
	assert_eq(dpf.b_mobile_close.text, "关闭", "ShowPickupFloor Close -> 关闭")
	assert_le(dpf.ui_by_ui[dpf.b_mobile_takeall].x + dpf.b_mobile_takeall.w, dpf.ui_by_ui[dpf.b_mobile_close].x, "ShowPickupFloor TakeAll sits left of Close")
	dpf.b_mobile_close.fct()
	assert_eq(unregistered, 3, "ShowPickupFloor Close triggers EXIT")
end)

-- =========================================================================
-- 5. Inventory N205 (c_tabs == nil F1 safe) & N206 (scrollbar.max last row reachable)
-- =========================================================================
run_scenario("Inventory N205 (c_tabs == nil F1 guard) & N206 (scrollbar.max reaches last row)", function()
	mock_mobile = true
	local orig_dp = mock_dp_scale
	mock_dp_scale = 1.0
	package.loaded["engine.Tiles"] = {
		loadImage = function()
			return {
				getSize = function() return 32, 32 end,
				glTexture = function() return { toScreenFull = function() end }, 32, 32 end,
			}
		end,
	}
	package.loaded["engine.ui.ImageList"] = nil
	package.loaded["engine.ui.Inventory"] = nil
	local RealInventory = require "engine.ui.Inventory"

	local tabs = {}
	for i = 1, 30 do tabs[i] = { image = "t_" .. i .. ".png", kind = "k" .. i, filter = "all" } end
	local actor = { INVEN_INVEN = 1, getInven = function() return {} end }

	-- N205: Tiny height (h = 70) -> max_tabs_h < tab_row_step -> c_tabs == nil -> no F1 crash!
	local inv_tiny = RealInventory.new{ actor = actor, inven = {}, width = 120, height = 70, tabslist = tabs }
	assert_eq(inv_tiny.c_tabs, nil, "N205: c_tabs omitted when height too small")
	assert_eq(inv_tiny.key.commands["_F1"], nil, "N205: _F1 command not registered when c_tabs == nil")

	-- N206: 30 tabs in w=120 (nb_w=3 -> 10 rows), h=140 (visible_rows=2) -> scrollbar.max = 10 - 2 + 1 = 9
	local inv_scroll = RealInventory.new{ actor = actor, inven = {}, width = 120, height = 140, tabslist = tabs }
	assert_true(inv_scroll.c_tabs ~= nil and inv_scroll.c_tabs.scrollbar ~= nil, "N206: scrollbar created for overflow tabs")
	assert_eq(inv_scroll.c_tabs.nb_h, 1, "N206: visible_rows=2 -> nb_h=1")
	assert_eq(inv_scroll.c_tabs.scrollbar.max, 9, "N206: scrollbar.max = actual_rows - visible_rows + 1 = 9 (last row 10 reachable)")

	mock_dp_scale = orig_dp
end)

-- =========================================================================
-- 6. M12 + N209: 320x240 (dp=1.0, iw=260) zero-overlap bottom bars & ShowStore columns
-- =========================================================================
run_scenario("M12/N209: 320x240 (dp=1.0) bottom bars in UseTalents, ShowPickupFloor, LevelupDialog, ShowStore have zero overlap", function()
	mock_mobile = true
	local orig_safe, orig_dp = mock_safe, mock_dp_scale
	local orig_size = core.display.size
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }
	mock_dp_scale = 1.0
	core.display.size = function() return 320, 240 end
	-- Re-install Inventory stub for ShowStore
	package.loaded["engine.ui.Inventory"] = {
		new = function(t)
			return {
				w = t.width, h = t.height, columns = t.columns, inven = t.inven,
				inven_list = {}, can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(),
				setFocus = function() end, generateList = function() end,
				c_inven = { list = {}, sel = 1, scrollbar = { pos = 0, max = 100 } },
			}
		end,
	}

	local function assert_buttons_disjoint(dlg, btns, label, body_widgets)
		local rects = {}
		for _, b in ipairs(btns) do
			if b and not b.hide then
				local u = dlg.ui_by_ui[b]
				assert_true(u ~= nil, label .. ": button registered in ui_by_ui")
				local rx = u.x - (dlg.ix or 0)
				local ry = u.y - (dlg.iy or 0)
				assert_ge(rx, 0, label .. ": " .. tostring(b.text) .. " x >= 0 (got " .. rx .. ")")
				assert_le(rx + b.w, dlg.iw + 1, label .. ": " .. tostring(b.text) .. " x+w <= iw (" .. (rx + b.w) .. " <= " .. dlg.iw .. ")")
				assert_ge(ry, 0, label .. ": " .. tostring(b.text) .. " y >= 0 (got " .. ry .. ")")
				assert_le(ry + b.h, dlg.ih + 1, label .. ": " .. tostring(b.text) .. " y+h <= ih (" .. (ry + b.h) .. " <= " .. dlg.ih .. ")")
				-- N211: real Dialog:findTouchTarget at button center hits this exact button
				local hit = dlg:findTouchTarget(u.x + math.floor(b.w * 0.5), u.y + math.floor(b.h * 0.5))
				assert_eq(hit and hit.widget, b, label .. ": findTouchTarget hits button " .. tostring(b.text))
				rects[#rects + 1] = { name = tostring(b.text), x = rx, y = ry, w = b.w, h = b.h }
			end
		end
		for i = 1, #rects do
			for j = i + 1, #rects do
				local a, b = rects[i], rects[j]
				local sep = (a.x + a.w <= b.x + 1) or (b.x + b.w <= a.x + 1)
					or (a.y + a.h <= b.y + 1) or (b.y + b.h <= a.y + 1)
				assert_true(sep, string.format("%s: no overlap between %s (%d,%d,%dx%d) and %s (%d,%d,%dx%d)",
					label, a.name, a.x, a.y, a.w, a.h, b.name, b.x, b.y, b.w, b.h))
			end
		end
		-- N211: verify all visible body widgets stay within [0, iw] and never overlap any bottom button
		for _, bw in ipairs(body_widgets or {}) do
			if bw and not bw.hide then
				local bu = dlg.ui_by_ui[bw]
				if bu and not bu.hidden then
					local bx = bu.x - (dlg.ix or 0)
					local by = bu.y - (dlg.iy or 0)
					assert_ge(bx, 0, label .. ": body widget x >= 0")
					assert_le(bx + bw.w, dlg.iw + 1, label .. ": body widget x+w <= iw (" .. (bx + bw.w) .. " <= " .. dlg.iw .. ")")
					for _, br in ipairs(rects) do
						local sep = (bx + bw.w <= br.x + 1) or (br.x + br.w <= bx + 1)
							or (by + bw.h <= br.y + 1) or (br.y + br.h <= by + 1)
						assert_true(sep, string.format("%s: body widget (%d,%d,%dx%d) must not overlap button %s (%d,%d,%dx%d)",
							label, bx, by, bw.w, bw.h, br.name, br.x, br.y, br.w, br.h))
					end
				end
			end
		end
	end

	local obj = {
		name = "Sword", type = "weapon", encumber = 2,
		getName = function(self) return self.name end,
		getDisplayColor = function() return { 255, 255, 255 } end,
		getNumber = function() return 1 end,
		wornInven = function() return "MAINHAND" end,
		canUseObject = function() return false end,
		isIdentified = function() return true end,
		getDesc = function() return "sword" end,
		forAllStack = function(self, fn) fn(self) end,
	}
	local bag = { obj }
	local actor = {
		name = "Hero", level = 5, money = 50,
		INVEN_INVEN = 1, inven = { [1] = bag }, inven_def = { [1] = {} },
		hotkey = {}, nb_hotkey_pages = 1, hotkey_page = 1,
		talents = {}, talents_def = {}, talents_types = {}, talents_types_def = {}, talents_types_mastery = {},
		stats_def = { { name = "Str", short_name = "STR", description = "" } },
		stats = { 10 }, inc_stats = { 0 },
		unused_stats = 1, unused_talents = 1, unused_generics = 0, unused_talents_types = 0, unused_prodigies = 0,
		inscriptions_slots_added = 0,
		getName = function(self) return self.name end,
		getInven = function(_, id) return (id == "INVEN" or id == 1) and bag or { worn = true } end,
		getStat = function() return 10 end,
		isStatMax = function() return false end,
		getTalentFromId = function() return nil end,
		clone = function() return { stats = { 10 }, inc_stats = { 0 }, talents = {}, talents_types = {}, talents_types_mastery = {}, last_learnt_talents = { class = {}, generic = {} } } end,
		attr = function() return nil end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
	}
	_G.game = {
		w = 320, h = 240, tooltip = {}, dialogs = {},
		registerDialog = function() end, unregisterDialog = function() end, onTickEnd = function() end,
		party = { countInventoryAble = function() return 1 end },
		uiset = { hotkeys_display_icons = {} },
		level = { map = { getObjectTotal = function() return 1 end, getObject = function(_, _, _, i) return i == 1 and obj or nil end } },
	}

	-- 6a. UseTalents @ 320x240
	package.loaded["mod.dialogs.UseTalents"] = nil
	local UseTalents = require "mod.dialogs.UseTalents"
	local ut = UseTalents.new(actor)
	assert_buttons_disjoint(ut, { ut.b_mobile_use, ut.b_mobile_bind, ut.b_mobile_auto, ut.b_mobile_levelup, ut.b_mobile_close }, "UseTalents 320x240", { ut.c_list, ut.c_desc })

	-- 6b. ShowPickupFloor @ 320x240
	package.loaded["engine.dialogs.ShowPickupFloor"] = nil
	local ShowPickupFloor = require "engine.dialogs.ShowPickupFloor"
	local dpf = ShowPickupFloor.new("Pickup", 1, 1, nil, function() end, nil, actor)
	assert_buttons_disjoint(dpf, { dpf.b_mobile_pickup, dpf.b_mobile_takeall, dpf.b_mobile_close }, "ShowPickupFloor 320x240", { dpf.c_list, dpf.c_desc })

	-- 6c. ShowStore @ 320x240 (bottom bar + Batch 90 adaptive 2-pane memory layout <= iw)
	package.loaded["mod.dialogs.ShowStore"] = nil
	local ShowStore = require "mod.dialogs.ShowStore"
	local ds = ShowStore.new("Store", { obj }, bag, nil, nil, function() end, function() return "" end, function() return 10 end, true, true, nil, { INVEN_INVEN = 1, store = { purse = 100 } }, actor)
	assert_buttons_disjoint(ds, { ds.b_mobile_trade, ds.b_mobile_close }, "ShowStore 320x240", { ds.c_store, ds.c_inven, ds.c_desc })
	assert_true(ds.b_mobile_tab_store ~= nil and ds.b_mobile_tab_inven ~= nil, "Batch 90: ShowStore uses 2-pane memory layout @ 320x240")
	assert_le(math.max(ds.c_store.w, ds.c_inven.w) + ds.c_desc.w, ds.iw, "N209/Batch 90: ShowStore 2-pane columns fit inside iw @ 320x240")

	-- 6d. LevelupDialog @ 320x240
	package.loaded["engine.ui.Checkbox"] = { new = function(t) return { w = 70, h = 28, checked = t.default, can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end } end }
	package.loaded["engine.ui.Empty"] = { new = function(t) return { w = t.width or 0, h = t.height or 0, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end } end }
	package.loaded["engine.Birther"] = { birth_descriptor_def = {} }
	package.loaded["mod.dialogs.elements.TalentTrees"] = { new = function(t) return { w = t.width, h = t.height, tree = t.tree, can_focus = true, mouse = MouseMock.new(), key = KeyBindMock.new(), setFocus = function() end, redrawAllItems = function() end } end }
	package.loaded["mod.dialogs.LevelupDialog"] = nil
	local LevelupDialog = require "mod.dialogs.LevelupDialog"
	LevelupDialog.generateList = function(self)
		self.tree_stats = { { shown = true, nodes = { { stat = 1, name = "Str" } } } }
		self.ctree, self.gtree = {}, {}
	end
	local ld = LevelupDialog.new(actor)
	assert_buttons_disjoint(ld, { ld.b_mobile_minus, ld.b_mobile_primary, ld.b_mobile_detail, ld.b_mobile_cancel, ld.b_mobile_confirm }, "LevelupDialog 320x240", { ld.c_stat, ld.c_ctree, ld.c_gtree, ld.c_desc })

	mock_safe, mock_dp_scale = orig_safe, orig_dp
	core.display.size = orig_size
end)

-- =========================================================================
-- 7. M15 / N212: Real TalentTrees auto-wraps icons on narrow mobile width (w=66) & stays 1 row on wide (w=240)
-- =========================================================================
run_scenario("M15/N212: real TalentTrees auto-wraps 4 icons in w=66 with exact mousezones & keeps 1 row in w=240", function()
	mock_mobile = true
	local orig_dp = mock_dp_scale
	mock_dp_scale = 1.0
	local orig_tt = package.loaded["mod.dialogs.elements.TalentTrees"]
	package.loaded["engine.Tiles"] = {
		new = function()
			return {
				loadImage = function()
					return { getSize = function() return 16, 16 end, glTexture = function() return { toScreenFull = function() end }, 16, 16 end }
				end,
			}
		end,
	}
	package.loaded["mod.dialogs.elements.TalentTrees"] = nil
	local RealTalentTrees = require "mod.dialogs.elements.TalentTrees"

	local function makeTree(n)
		local nodes = {}
		for i = 1, n do
			nodes[i] = {
				name = "Tal" .. i,
				talent = "T_" .. i,
				status = function() return "1/5" end,
				color = function() return { 255, 255, 255 } end,
				do_shadow = false,
				entity = { toScreen = function() end },
			}
		end
		return {
			{
				name = "Spell / Fire",
				type = "spell/fire",
				shown = true,
				rawname = function() return { toString = function() return "Spell / Fire" end } end,
				status = function() return "Spell / Fire" end,
				color = function() return { 255, 215, 0 } end,
				nodes = nodes,
			},
		}
	end

	-- 7a. Narrow mobile width w=66 with 4 icons (icon_size=16 -> frame_size=18, frame_offset=5, scrollbar=16 -> avail_w=50)
	local selected_item = nil
	local tt_narrow = RealTalentTrees.new{
		width = 66, height = 180, scrollbar = true, select_only = true, tiles = {},
		icon_size = 16, frame_offset = 5, header_min_h = 22, row_gap = 6,
		tree = makeTree(4),
		on_use = function() end, tooltip = function() end,
		on_select = function(item) selected_item = item end,
	}
	local single_row_h = 22 + 18 + 16 + 6 + 4 -- header + 1 row + row_gap + bot_pad
	assert_true(tt_narrow.max_h > single_row_h, "M15: recalcHeights() reports multi-row height > single-row height (" .. tt_narrow.max_h .. " > " .. single_row_h .. ")")
	tt_narrow:display(0, 0, 1, 0, 0)

	local tal_zones = {}
	for _, z in ipairs(tt_narrow.mousezones) do
		if z.item and z.item.name and z.item.name:sub(1, 3) == "Tal" then
			tal_zones[#tal_zones + 1] = z
		end
	end
	assert_eq(#tal_zones, 4, "M15: all 4 talent mousezones registered")
	local avail_narrow_w = tt_narrow.w - (tt_narrow.scrollbar and tt_narrow.scrollbar.w or 0)
	for _, z in ipairs(tal_zones) do
		assert_ge(z.x1, 0, "M15: " .. z.name .. " x1 >= 0")
		assert_le(z.x2, avail_narrow_w, "N213: " .. z.name .. " x2 <= w - scrollbar.w (" .. z.x2 .. " <= " .. avail_narrow_w .. ")")
	end
	-- Verify zero pairwise overlap among all 4 talent zones
	for i = 1, #tal_zones do
		for j = i + 1, #tal_zones do
			local a, b = tal_zones[i], tal_zones[j]
			local sep = (a.x2 <= b.x1) or (b.x2 <= a.x1) or (a.y2 <= b.y1) or (b.y2 <= a.y1)
			assert_true(sep, "M15: no overlap between " .. a.name .. " and " .. b.name)
		end
	end
	-- 4th talent wrapped onto a lower row (y1 > 1st talent y1) and is clickable via mouse
	assert_true(tal_zones[4].y1 > tal_zones[1].y1, "M15: 4th talent wrapped onto a lower row")
	local z4 = tal_zones[4]
	local cx4, cy4 = math.floor((z4.x1 + z4.x2) * 0.5), math.floor((z4.y1 + z4.y2) * 0.5)
	_G.game.tooltipDisplayAtMap = function() end
	tt_narrow.mouse.areas[1].fct("left", cx4, cy4, nil, nil, cx4, cy4, "button")
	assert_eq(selected_item and selected_item.name, "Tal4", "M15: 4th wrapped talent clickable via mouse")

	-- 7c. N213: short height requires touchScroll() to bring 4th wrapped talent into visible viewport and click it
	local short_selected = nil
	local tt_short = RealTalentTrees.new{
		width = 66, height = 72, scrollbar = true, select_only = true, tiles = {},
		icon_size = 16, frame_offset = 5, header_min_h = 22, row_gap = 6,
		tree = makeTree(4),
		on_use = function() end, tooltip = function() end,
		on_select = function(item) short_selected = item end,
	}
	tt_short:display(0, 0, 1, 0, 0)
	local z4s = nil
	for _, z in ipairs(tt_short.mousezones) do
		if z.item and z.item.name == "Tal4" then z4s = z break end
	end
	assert_true(z4s ~= nil, "N213: Tal4 mousezone exists in short-height TalentTrees")
	assert_true(z4s.y2 > tt_short.h, "N213: Tal4 starts below visible height before touchScroll (" .. z4s.y2 .. " > " .. tt_short.h .. ")")
	tt_short:touchScroll(-200)
	assert_true(tt_short.scrollbar.pos > 0, "N213: touchScroll advances scrollbar.pos (" .. tt_short.scrollbar.pos .. ")")
	tt_short:display(0, 0, 1, 0, 0)
	local cx4s = math.floor((z4s.x1 + z4s.x2) * 0.5)
	local cy4s_vis = math.floor((z4s.y1 + z4s.y2) * 0.5) - tt_short.scrollbar.pos
	assert_ge(cy4s_vis, 0, "N213: scrolled Tal4 visible y >= 0 (" .. cy4s_vis .. ")")
	assert_true(cy4s_vis < tt_short.h, "N213: scrolled Tal4 visible y < h (" .. cy4s_vis .. " < " .. tt_short.h .. ")")
	tt_short.mouse.areas[1].fct("left", cx4s, cy4s_vis, nil, nil, cx4s, cy4s_vis, "button")
	assert_eq(short_selected and short_selected.name, "Tal4", "N213: 4th wrapped talent clickable at scrolled screen-local coordinates")

	-- 7b. Normal wide width w=240 keeps all 4 icons on a single row (no false wrapping)
	local tt_wide = RealTalentTrees.new{
		width = 240, height = 200, scrollbar = true, select_only = true, tiles = {},
		icon_size = 36, frame_offset = 5, header_min_h = 22, row_gap = 6,
		tree = makeTree(4),
		on_use = function() end, tooltip = function() end,
	}
	tt_wide:display(0, 0, 1, 0, 0)
	local wide_zones = {}
	for _, z in ipairs(tt_wide.mousezones) do
		if z.item and z.item.name and z.item.name:sub(1, 3) == "Tal" then
			wide_zones[#wide_zones + 1] = z
		end
	end
	assert_eq(#wide_zones, 4, "N212: all 4 wide talent zones registered")
	assert_eq(wide_zones[4].y1, wide_zones[1].y1, "N212: normal wide screen (w=240) keeps all 4 icons on 1 row")

	mock_dp_scale = orig_dp
	package.loaded["mod.dialogs.elements.TalentTrees"] = orig_tt
end)

print(string.format("\nSummary: %d scenarios passed, %d failed (%d assertions passed, %d failed)",
	scenarios_pass, scenarios_fail, total_pass, total_fail))
if scenarios_fail > 0 or total_fail > 0 then os_exit(1) end
