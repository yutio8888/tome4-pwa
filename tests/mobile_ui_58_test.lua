-- Batch 58 regression tests: M1 (sticky Shift), L1 (Warshout range=0 cone), L2 (nil sound source), U1-U5
package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

_G._t = function(s) return s end
_G.ipairs_value = function(t) local i = 0 return function() i = i + 1 return t[i] end end
_G.forceprint = function() end
_G.config = {
	settings = {
		locale = "zh_hans",
		audio = { effects_volume = 100, music_volume = 100 },
		mobile_hud_layout = "sidebar",
		mobile_hud_scale = 1.0,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
	},
}

local mock_mobile = true
local mock_zh = true
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isZhHans = function() return mock_zh end,
	dp = function(v) return v end,
	bound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
	getSafeArea = function() return { x = 0, y = 0, w = 800, h = 480 } end,
	getHudSafeArea = function() return { x = 0, y = 0, w = 800, h = 480 } end,
	haptic = function() end,
	getval = function(v) return v end,
}

local mock_shift = false
local scissor_log = {}
local scissor_state = { en = false, x = 0, y = 0, w = 0, h = 0 }
local translate_log = {}
local scale_depth = 0
local mock_safe_area = { x = 0, y = 0, w = 800, h = 480 }
_G.util.getSafeArea = function() return mock_safe_area end
_G.core = {
	key = {
		modState = function(m) return m == "shift" and mock_shift or false end,
		setTextInput = function() return true end,
	},
	display = {
		size = function() return 800, 480 end,
		getSafeArea = function() return mock_safe_area.x, mock_safe_area.y, mock_safe_area.w, mock_safe_area.h end,
		newFont = function()
			return {
				lineSkip = function() return 16 end,
				size = function(_, s) return #tostring(s) * 8, 16 end,
				setStyle = function() end,
				draw = function(_, s) return { { w = #tostring(s) * 8, h = 16, _tex = { toScreenFull = function() end }, _tex_w = 64, _tex_h = 16 } } end,
			}
		end,
		drawQuad = function() end,
		glScissor = function(en, x, y, w, h)
			local prev_en, prev_x, prev_y, prev_w, prev_h = scissor_state.en, scissor_state.x, scissor_state.y, scissor_state.w, scissor_state.h
			scissor_log[#scissor_log + 1] = { en = en, x = x, y = y, w = w, h = h }
			if en then
				scissor_state = { en = true, x = x or 0, y = y or 0, w = w or 0, h = h or 0 }
			else
				scissor_state = { en = false, x = 0, y = 0, w = 0, h = 0 }
			end
			return prev_en, prev_x, prev_y, prev_w, prev_h
		end,
		glTranslate = function(x, y, z) translate_log[#translate_log + 1] = { x = x, y = y, z = z } end,
		glScale = function(sx) if sx ~= nil then scale_depth = scale_depth + 1 else scale_depth = scale_depth - 1 end end,
	},
	game = {
		getTime = function() return 1000 end,
		setTouchMouseEvents = function() return true end,
	},
	mouse = {
		get = function() return 0, 0, 0 end,
	},
}

local unregistered_dialogs = {}
_G.game = {
	w = 800, h = 480, turn = 100,
	dialogs = {},
	log = function() end,
	registerDialog = function() end,
	unregisterDialog = function(_, d) unregistered_dialogs[#unregistered_dialogs + 1] = d end,
	saveSettings = function() return true end,
	uiset = nil,
}

local Map = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
package.loaded["engine.Map"] = Map
package.loaded["engine.Tiles"] = { loadImage = function() return nil end }
package.loaded["engine.ui.ActorFrame"] = { new = function(t) return t end }
package.loaded["engine.ui.Base"] = {
	init = function(self, t)
		self.mouse = { reset = function() end, allowDownEvent = function() end, registerZone = function() end }
		self.key = { reset = function() end, addBind = function() end, addBinds = function() end }
		self.font = core.display.newFont()
		self.font_h = 16
		self.ui_conf = {}
		if self.generate then self:generate() end
	end,
	makeFrame = function(_, _, w, h) return { w = w, h = h, a = 1, b4 = { w = 4 } } end,
	drawFrame = function() end,
	getUITexture = function() return { w = 160, h = 256, tw = 160, th = 256, t = { toScreenFull = function() end } } end,
	drawFontLine = function(_, font, text) return { w = #tostring(text) * 8, h = 16, t = { toScreenFull = function() end }, tw = #tostring(text) * 8, th = 16 } end,
	textureToScreen = function() end,
	sound = function() end,
}
package.loaded["engine.ui.Focusable"] = {}
package.loaded["engine.ui.Button"] = {
	new = function(t) return { text = t.text, fct = t.fct, w = 80, h = t.height or 32 } end,
}
package.loaded["engine.ui.Textbox"] = {
	new = function(t) return { text = t.text or "", w = 120, h = 32, key = { unicodeInput = function() end } } end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t) return { text = t.text or "", w = t.width or 200, h = 120, generate = function() end } end,
}
package.loaded["engine.ui.List"] = {
	new = function(t) return { list = t.list, sel = 1, w = t.width or 100, h = 100, fh = 32, font_h = 16 } end,
}
package.loaded["engine.ui.Tab"] = {
	new = function(t) return { title = t.title, w = 80, h = 32, key = { addBind = function() end } } end,
}
package.loaded["engine.ui.Slider"] = {
	new = function(t) return { size = t.size, max = t.max or 0, pos = 0 } end,
}
package.loaded["engine.Mouse"] = {}
package.loaded["engine.ui.Dialog"] = {
	init = function(self, title, w, h)
		self.title = title
		self.w, self.h = w or 400, h or 300
		self.iw, self.ih = (w or 400) - 20, (h or 300) - 20
		self.ix, self.iy = 10, 10
		self.font = core.display.newFont()
		self.font_h = 16
		self.frame = { a = 1 }
		local binds = {}
		self.key = {
			virtuals = binds,
			addBind = function(_, k, fn) binds[k] = fn end,
			addBinds = function(_, tbl) for k, v in pairs(tbl) do binds[k] = v end end,
			addCommands = function() end,
			triggerVirtual = function(_, k) if type(binds[k]) == "function" then binds[k]() end end,
		}
	end,
	new = function(title, w, h)
		local d = {}
		package.loaded["engine.ui.Dialog"].init(d, title, w, h)
		d.loadUI = function(self, uis) self._loaded_uis = uis end
		d.setupUI = function(self) self._setup_done = true end
		return d
	end,
	getMobileCloseTopInset = function() return 44 end,
	loadUI = function(self, uis) self._loaded_uis = uis end,
	setupUI = function(self)
		self._had_exit_at_setup = (self.key and self.key.virtuals and self.key.virtuals.EXIT ~= nil)
		if self.generate then self:generate() end
	end,
	generate = function() end,
	resize = function() end,
	setFocus = function() end,
	mouseEvent = function() end,
	listPopup = function(_, title, text, list, w, h, fct)
		_G._last_list_popup = { title = title, text = text, list = list, fct = fct }
		return _G._last_list_popup
	end,
}
package.loaded["mod.class.uiset.Minimalist"] = {
	init = function(self) self.places = {} end,
	setupMinimap = function() end,
}
package.loaded["engine.HotkeysIconsDisplay"] = {}

require "engine.class"

--------------------------------------------------------------------------------
-- 1. M1: PlayerMouse ignores sticky Shift on touch-synthesized taps; preserves Shift on desktop
--------------------------------------------------------------------------------
do
	local synth = false
	package.loaded["engine.TouchManager"] = {
		isSynthesizing = function() return synth end,
	}
	local PlayerMouse = require "engine.interface.PlayerMouse"
	local moved, scrolled, key_rx = 0, 0, 0
	local last_key_shift = nil
	local pm = setmetatable({
		mouseMove = function() moved = moved + 1 end,
		mouseScrollMap = function() scrolled = scrolled + 1 end,
	}, { __index = PlayerMouse })
	local key = { receiveKey = function(_, btn, ctrl, shift) key_rx = key_rx + 1; last_key_shift = shift end }
	game.level = { map = { getDisplayedMouseTile = function() return 5, 5 end } }

	-- Touch tap with sticky Shift=true MUST still call mouseMove!
	mock_shift = true
	synth = true
	pm:mouseHandleDefault(key, true, "left", 100, 100, nil, nil, "button")
	check(moved == 1 and key_rx == 0, "M1: touch-synthesized left tap ignores sticky Shift and calls mouseMove")

	-- N3: Touch-synthesized non-left button also passes shift=false to keybinder
	pm:mouseHandleDefault(key, true, "right", 100, 100, nil, nil, "button")
	check(key_rx == 1 and last_key_shift == false, "N3: touch-synthesized right tap passes shift=false to keybinder")

	-- Desktop physical mouse with Shift=true MUST NOT call mouseMove (preserves desktop behavior)
	synth = false
	pm:mouseHandleDefault(key, true, "left", 100, 100, nil, nil, "button")
	check(moved == 1 and key_rx == 2 and last_key_shift == true, "M1: desktop physical mouse left click with Shift preserves keybinder pass-through")
	pm:mouseHandleDefault(key, true, "left", 100, 100, 10, 5, "motion")
	check(scrolled == 1, "M1: desktop physical mouse Shift+drag still scrolls map")
	mock_shift = false
end

--------------------------------------------------------------------------------
-- 2. L1: Warshout (type="cone", range=0, radius=6) no false [OUT OF RANGE] within radius
--------------------------------------------------------------------------------
do
	local MobileInspectCard = require "class.uiset.MobileInspectCard"
	package.loaded["mod.class.uiset.MobileInspectCard"] = MobileInspectCard
	local Mobile = require "class.uiset.Mobile"
	local map = setmetatable({
		w = 20, h = 20,
		isBound = function(_, x, y) return x >= 0 and y >= 0 and x < 20 and y < 20 end,
		seens = function() return true end,
		remembers = function() return true end,
	}, { __call = function() return nil end })
	local player = { x = 5, y = 5, canSee = function() return true end }
	local level = { map = map }
	local tgt = {
		target = { x = 8, y = 5 }, -- dist = 3 <= radius 6
		target_type = { type = "cone", range = 0, radius = 6, selffire = false },
	}
	local info_in = Mobile.evaluateTarget(player, level, tgt)
	check(info_in.valid == true and info_in.warning_text == nil,
		"L1: Warshout (cone, range=0, radius=6) at dist=3 has NO [OUT OF RANGE] warning (got " .. tostring(info_in.warning_text) .. ")")

	tgt.target = { x = 13, y = 5 } -- dist = 8 > radius 6
	local info_out = Mobile.evaluateTarget(player, level, tgt)
	check(info_out.warning_text and info_out.warning_text:find("射程外", 1, true) ~= nil,
		"L1: Warshout at dist=8 (> radius 6) correctly reports [射程外]")

	-- Batch 58r Major-2: true zero-range hit vs self-centered cone vs positive-range widebeam
	local info_zero_hit = Mobile.evaluateTarget(player, level, {
		target = { x = 6, y = 5 }, -- dist = 1 > range 0
		target_type = { type = "hit", range = 0 },
	})
	check(info_zero_hit.valid == true and info_zero_hit.warning_text and info_zero_hit.warning_text:find("射程外", 1, true) ~= nil,
		"M2: true zero-range hit at dist=1 reports [射程外] and permits explicit confirmation")

	local info_cone_in = Mobile.evaluateTarget(player, level, {
		target = { x = 6, y = 5 }, -- dist = 1 <= radius 4
		target_type = { type = "cone", range = 0, radius = 4 },
	})
	check(info_cone_in.valid == true and info_cone_in.warning_text == nil,
		"M2: cone(range=0, radius=4) at dist=1 is valid with no warning")

	local info_cone_out = Mobile.evaluateTarget(player, level, {
		target = { x = 10, y = 5 }, -- dist = 5 > radius 4
		target_type = { type = "cone", range = 0, radius = 4 },
	})
	check(info_cone_out.warning_text and info_cone_out.warning_text:find("射程外", 1, true) ~= nil,
		"M2: cone(range=0, radius=4) at dist=5 reports [射程外]")

	local info_widebeam_out = Mobile.evaluateTarget(player, level, {
		target = { x = 9, y = 5 }, -- dist = 4 > positive range 3 (must NOT widen to widebeam=5!)
		target_type = { type = "widebeam", range = 3, widebeam = 5 },
	})
	check(info_widebeam_out.warning_text and info_widebeam_out.warning_text:find("射程外", 1, true) ~= nil,
		"M2: widebeam(range=3, widebeam=5) at dist=4 still enforces range=3 and reports [射程外]")

	-- Batch 58r N2: _drawBar with 4-way outline submits exactly 5 texture draws (not 10)
	local bar_tex_draws = 0
	local bar_ui = Mobile.new()
	bar_ui._card_text_cache = {
		hp = { text = "100/100", tex = { t = { toScreenFull = function() bar_tex_draws = bar_tex_draws + 1 end }, w = 40, h = 12, tw = 64, th = 16 } },
	}
	bar_ui:_drawBar(10, 10, 100, 16, 1, 200, 40, 40, 20, 20, 20, "hp", "100/100")
	check(bar_tex_draws == 5, "N2: _drawBar outline uses exactly 5 texture draws (got " .. tostring(bar_tex_draws) .. ")")

	-- U5: psi short label is "灵" (not "超")
	local res = Mobile.collectPlayerResources({
		psi = 50, max_psi = 100,
	}, 4)
	check(#res == 1 and res[1].short_label == "灵", "U5: psi compact short_label is '灵' (got " .. tostring(res[1] and res[1].short_label) .. ")")

	-- U5: worldmap Go To strips duplicate （城镇） / (Town) suffix
	game.zone = { wilderness = true, short_name = "wilderness" }
	local wmap = setmetatable({
		w = 5, h = 5,
		seens = function() return true end,
		remembers = function() return true end,
		checkEntity = function() return false end,
	}, {
		__call = function(_, x, y, layer)
			if layer == Map.TERRAIN and x == 2 and y == 1 then
				return { name = "德斯镇（城镇）", change_zone = "town-derth", is_town = true }
			end
			if layer == Map.TERRAIN then return { name = "Plains" } end
			return nil
		end,
	})
	game.level = { map = wmap, entities = {} }
	game.player = { x = 1, y = 1, dead = false, attr = function() return nil end, spotHostiles = function() return {} end }
	local ui = Mobile.new()
	_G._last_list_popup = nil
	package.loaded["engine.ui.VariableList"] = {
		new = function(t) _G._last_list_popup = { list = t.list }; return { w = 200, h = 100 } end,
	}
	ui:openWorldmapGotoDialog()
	check(_G._last_list_popup and _G._last_list_popup.list[1]
		and _G._last_list_popup.list[1].name:find("[城镇] 德斯镇 ·", 1, true) ~= nil
		and _G._last_list_popup.list[1].name:find("（城镇）", 1, true) == nil,
		"U5: worldmap Go To strips duplicate （城镇） suffix (got " .. tostring(_G._last_list_popup and _G._last_list_popup.list[1] and _G._last_list_popup.list[1].name) .. ")")
end

--------------------------------------------------------------------------------
-- 3. L2: GameSound & GameMusic handle nil from sample:use() cleanly
--------------------------------------------------------------------------------
do
	local GameSound = require "engine.interface.GameSound"
	local GameMusic = require "engine.interface.GameMusic"
	local gs = setmetatable({
		loaded_sounds = { boom = { sample = { use = function() return nil end } } },
		playing_sounds = {},
	}, { __index = GameSound })
	local ok_s, res_s = pcall(GameSound.playSound, gs, "boom")
	check(ok_s and res_s == nil, "L2: GameSound:playSound safely returns nil when sample:use() returns nil")

	core.sound = { load = function() return { use = function() return nil end } end }
	local gm = setmetatable({ loaded_musics = {}, playing_musics = {} }, { __index = GameMusic })
	local ok_m = pcall(GameMusic.playMusic, gm, "theme.ogg")
	check(ok_m and gm.loaded_musics["theme.ogg"] == nil, "L2: GameMusic:playMusic safely aborts when m:use() returns nil")
end

--------------------------------------------------------------------------------
-- 4. U1: Dropdown mobile popup frame alpha >= 0.90 (desktop remains 0.7)
--------------------------------------------------------------------------------
do
	local Dropdown = require "engine.ui.Dropdown"
	mock_mobile = true
	local dd_m = Dropdown.new{ width = 200, fct = function() end, list = { { name = "A" } }, nb_items = 1 }
	dd_m:positioned(0, 0, 10, 10)
	check(dd_m.popup and dd_m.popup.frame and dd_m.popup.frame.a >= 0.9, "U1: mobile Dropdown popup alpha >= 0.9")

	mock_mobile = false
	local dd_pc = Dropdown.new{ width = 200, fct = function() end, list = { { name = "A" } }, nb_items = 1 }
	dd_pc:positioned(0, 0, 10, 10)
	check(dd_pc.popup and dd_pc.popup.frame and dd_pc.popup.frame.a == 0.7, "U1: desktop Dropdown popup alpha unchanged (0.7)")
	mock_mobile = true
end

--------------------------------------------------------------------------------
-- 5. U2: MobileInputBar localized Done/Clear/Cancel
--------------------------------------------------------------------------------
do
	local MobileInputBar = require "engine.ui.MobileInputBar"
	mock_zh = true
	config.settings.locale = "zh_hans"
	local bar_zh = MobileInputBar.new({ text = "", title = "姓名" }, {}, 1)
	check(bar_zh.c_done.text == "完成" and bar_zh.c_clear.text == "清空" and bar_zh.c_cancel.text == "取消",
		"U2: MobileInputBar zh labels are 完成/清空/取消")

	mock_zh = false
	config.settings.locale = "en_US"
	local bar_en = MobileInputBar.new({ text = "", title = "Name" }, {}, 2)
	check(bar_en.c_done.text == "Done" and bar_en.c_clear.text == "Clear" and bar_en.c_cancel.text == "Cancel",
		"U2: MobileInputBar en labels stay Done/Clear/Cancel")
	mock_zh = true
	config.settings.locale = "zh_hans"
end

--------------------------------------------------------------------------------
-- 6. U3: FlyingText clips & clamps inside mobile map_rect
--------------------------------------------------------------------------------
do
	local FlyingText = require "engine.FlyingText"
	local ft = FlyingText.new()
	ft.flyers = {
		[{ x = 50, y = 30, w = 40, h = 16, xvel = 0, yvel = 0, duration = 20, popout_dur = 5,
		   item = { w = 40, h = 16, _tex = { toScreenFull = function() end }, _tex_w = 40, _tex_h = 16 } }] = true,
	}
	game.uiset = { layout = { is_sidebar = true, map_rect = { x = 180, y = 10, w = 440, h = 460 } } }
	scissor_state = { en = false, x = 0, y = 0, w = 0, h = 0 }
	scissor_log = {}
	translate_log = {}
	ft:display(1)
	check(#scissor_log == 2 and scissor_log[1].en == true and scissor_log[1].x == 180 and scissor_log[2].en == false,
		"U3: FlyingText applies and restores glScissor(map_rect) on mobile sidebar")
	check(#translate_log >= 1 and translate_log[1].x >= 180 + 20,
		"U3: FlyingText clamps flyer X inside map_rect (x=" .. tostring(translate_log[1] and translate_log[1].x) .. ")")

	-- Batch 58r Major-4: outer active scissor is restored accurately
	scissor_state = { en = true, x = 10, y = 20, w = 300, h = 200 }
	scissor_log = {}
	ft:display(1)
	check(scissor_state.en == true and scissor_state.x == 10 and scissor_state.y == 20 and scissor_state.w == 300 and scissor_state.h == 200,
		"M4: FlyingText restores outer active glScissor rectangle")

	-- Batch 58r / 58r2 Major-4/Major-1: throwing mid-draw during popout scaling restores scale, translate, and outer scissor
	local ft_err = FlyingText.new()
	ft_err.flyers = {
		[{ x = 200, y = 100, w = 40, h = 16, xvel = 0, yvel = 0, duration = 3, popout_dur = 5,
		   item = { w = 40, h = 16, _tex = { toScreenFull = function() error("boom-draw") end }, _tex_w = 40, _tex_h = 16 } }] = true,
	}
	scissor_state = { en = true, x = 15, y = 25, w = 250, h = 180 }
	translate_log = {}
	scale_depth = 0
	local ok_err, err_msg = pcall(ft_err.display, ft_err, 1)
	local net_dx, net_dy = 0, 0
	for _, t in ipairs(translate_log) do net_dx = net_dx + (t.x or 0); net_dy = net_dy + (t.y or 0) end
	check(not ok_err and tostring(err_msg):find("boom-draw", 1, true) ~= nil
		and scale_depth == 0 and math.abs(net_dx) < 1e-6 and math.abs(net_dy) < 1e-6
		and scissor_state.en == true and scissor_state.x == 15 and scissor_state.y == 25 and scissor_state.w == 250 and scissor_state.h == 180,
		"M4/58r2: FlyingText restores glScale, glTranslate, and outer scissor when popout flyer draw throws")
	scissor_state = { en = false, x = 0, y = 0, w = 0, h = 0 }

	-- Batch 58r Major-4: floating mode on short screen clamps pushed-down flyer inside safe_bottom
	local ft_float = FlyingText.new()
	ft_float.flyers = {
		[{ x = 50, y = 30, w = 40, h = 20, xvel = 0, yvel = 0, duration = 20, popout_dur = 5,
		   item = { w = 40, h = 20, _tex = { toScreenFull = function() end }, _tex_w = 40, _tex_h = 20 } }] = true,
	}
	mock_safe_area = { x = 0, y = 0, w = 800, h = 120 }
	game.uiset = { layout = { is_sidebar = false, player_card = { x = 0, y = 0, w = 200, h = 115 } } }
	translate_log = {}
	ft_float:display(1)
	check(#translate_log >= 1 and translate_log[1].y + 10 <= 120,
		"M4: floating mode clamps flyer Y within safe_bottom on short screen (ty=" .. tostring(translate_log[1] and translate_log[1].y) .. ")")
	mock_safe_area = { x = 0, y = 0, w = 800, h = 480 }
end

--------------------------------------------------------------------------------
-- 7. U4: ShowText & ShowChatLog mobile Close button + EXIT bind before setupUI
--------------------------------------------------------------------------------
do
	local ShowText = require "engine.dialogs.ShowText"
	local orig_loadfile = _G.loadfile
	_G.loadfile = function() return function() return "Welcome hero!" end end
	local st = ShowText.new("Welcome", "intro-test", {})
	-- Batch 58r N1: explicit small h constrains c_desc.h inside self.ih - close_reserve
	local st_small = ShowText.new("Small", "intro-test", {}, 300, 160)
	_G.loadfile = orig_loadfile
	check(st.b_close ~= nil and st.b_close.text == "关闭" and st.b_close.h >= 44,
		"U4: ShowText has visible >=44dp 关闭 button on mobile")
	check(st_small.c_desc.h <= st_small.ih - ((st_small.b_close.h or 44) + 8),
		"N1: ShowText with explicit small h constrains c_desc.h below close button reserve (c_desc.h=" .. tostring(st_small.c_desc.h) .. ", ih=" .. tostring(st_small.ih) .. ")")
	unregistered_dialogs = {}
	st.b_close.fct()
	check(#unregistered_dialogs == 1 and unregistered_dialogs[1] == st, "U4: ShowText Close button triggers EXIT")

	local ShowChatLog = require "dialogs.ShowChatLog"
	local many_lines = {}
	for i = 1, 60 do many_lines[i] = { str = "Line " .. i, src = { url = "https://example.com/" .. i } } end
	local fake_log = { getLogLast = function() return 0 end, getLog = function() return many_lines end }
	local fake_chat = { channels = {}, registerTalkEvents = function() end, unregisterTalkEvents = function() end }
	local scl = ShowChatLog.new("Message Log", 0.6, fake_log, fake_chat)
	check(scl._had_exit_at_setup == true, "U4: ShowChatLog binds EXIT before setupUI (enables Back & x button)")
	check(scl.b_close ~= nil and scl.b_close.text == "关闭" and scl.b_close.h >= 44,
		"U4: ShowChatLog has visible >=44dp 关闭 button on mobile")
	check(#scl.dlist <= scl.max_display,
		"N1: ShowChatLog caps dlist at <= max_display (" .. tostring(#scl.dlist) .. " <= " .. tostring(scl.max_display) .. ")")
	-- N1: clicking in close button area must not trigger last line URL
	local url_opened = nil
	util.browserOpenUrl = function(u) url_opened = u end
	scl.dlist[#scl.dlist].dh = scl.iy + scl.start_y + (#scl.dlist - 1) * scl.font_h
	scl:mouseEvent("left", 10, 10, nil, nil, 10, scl.iy + scl.ih - 10, "button")
	check(url_opened == nil, "N1: ShowChatLog click in close button reserve does not trigger log URL")
	unregistered_dialogs = {}
	scl.key:triggerVirtual("EXIT")
	check(#unregistered_dialogs == 1 and unregistered_dialogs[1] == scl, "U4: ShowChatLog EXIT closes dialog")
end

--------------------------------------------------------------------------------
-- 8. U5 / M5: ChatPortrait long nameplate scales with real drawFontLine fields (.t/.tw/.th)
--------------------------------------------------------------------------------
do
	local ChatPortrait = require "dialogs.elements.ChatPortrait"
	local drawn = nil
	local cp = ChatPortrait.new{ side = "right", actor = { name = "高阶太阳骑士艾琳" } }
	cp.name_tex = {
		w = 200, h = 18, tw = 256, th = 32,
		t = { toScreenFull = function(_, x, y, dw, dh, tw, th)
			drawn = { x = x, y = y, dw = dw, dh = dh, tw = tw, th = th }
		end },
	}
	cp:display(10, 20, 1, 10, 20)
	local expected_scale = math.min(152 / 200, 22 / 18)
	local expected_dw = math.floor(200 * expected_scale + 0.5)
	local expected_dh = math.floor(18 * expected_scale + 0.5)
	check(drawn ~= nil and drawn.dw == expected_dw and drawn.dw <= 152 and drawn.dh == expected_dh
		and drawn.y == math.floor(20 + 240 - expected_dh / 2)
		and math.abs(drawn.tw - 256 * expected_scale) < 1e-6
		and math.abs(drawn.th - 32 * expected_scale) < 1e-6,
		"M5: ChatPortrait uses real .t/.tw/.th and scales dw/dh/tw/th + Y-centering accurately")

	local MobileInspectCard = require "class.uiset.MobileInspectCard"
	local msg_unseen = MobileInspectCard.collectTileTooltip(1, 1, { level = { map = {} } })
	check(msg_unseen == "此处视野之外。", "U5: MobileInspectCard unseen tile localized to 此处视野之外。 (got " .. tostring(msg_unseen) .. ")")
end

print(("mobile_ui_58_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
