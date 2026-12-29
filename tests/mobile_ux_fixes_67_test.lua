-- Batch 67 regression tests:
--   1. P0-4: MobileHotkeyPicker resolves FontPackage:getFont("default") instead of DroidSans.ttf
--            and invalidates/rebuilds _badge_font & cache when active font path changes.
--   2. P0-5: TalentGrid click_select (first-tap preview, second-tap confirm, stale-grid guard,
--            touchScroll, mobile scrollbar visibility) + UberTalent mobile safe-area layout,
--            has_evos listsep.h subtraction, Learn/Unlearn/Close >=44dp bar, zero overlap at
--            320x240 / 800x360 / 1280x800, desktop 100% unchanged.
--   3. P0-6: Mobile joystick/D-pad repeat & press/drag aborted + resetJoystickState() called
--            when game.key.disable_until or game.mouse.disable_until is in the future.
--   4. P0-9:
--      - NumberSlider box click delegates "button" (not "left") -> opens MobileInputBar,
--        mobile safe-area width clamping + >=44dp -/+ +/-1 step buttons, AudioOptions & GetQuantitySlider.
--      - GetText UTF-8 codepoint length validation (10..25 CJK chars accepted, 26 rejected, 1 rejected)
--        + MobileInputBar non-overlapping error banner & long prompt layout.
--      - ShowMap mobile smart/confirm >=44dp "Go Here" button + <=dp(18) second-tap tolerance.
--      - MapMenu preserves touch_resolver across mouse:reset() (verified via real TouchManager +
--        Dialog:findTouchTarget) + safe-area height clamping with scrollbar.
--      - DeathDialog mobile safe-area height clamping + scrollbar + yesnoPopup confirmation for
--        irreversible exit/restart actions (without blocking resurrection).
--   5. P1-3 & P1-4:
--      - ShowErrorStack Android offline layout (Export/Share Diagnostic Log -> exportDiagnosticLog,
--        Copy Stack, Close, >=44dp, no online Send / /data/user/0 path).
--      - PlayerRest mobile tap-to-stop copy, Mobile.lua localized Unknown/HP, ShowEquipInven/UseTalents Slot %d.
--      - GameOptions 32/36/42dp list-density description matching util.getMobileListDensityDp().
--      - Engine & ToME zh_hans.lua syntax/loading via real engine.I18N and key translation checks.

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	local sub = modname:match("^mod%.(.+)$")
	if sub then
		local path = "game/modules/tome/" .. sub:gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

-- Real Lua string/table helpers expected by engine modules
_G.ipairs_value = function(t) local i = 0 return function() i = i + 1 return t[i] end end
_G.forceprint = function() end
_G.print = function() end
function string:capitalize()
	return self:sub(1, 1):upper() .. self:sub(2)
end
function string:split(sep)
	local out = {}
	for part in self:gmatch("([^" .. sep .. "]+)") do out[#out + 1] = part end
	return out
end
function string:toTString()
	return tstring{ self }
end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do
		r[k] = deep and table.clone(v, true) or v
	end
	return r
end
function table.keys(t)
	local r = {}
	for k in pairs(t) do r[#r + 1] = k end
	return r
end
function table.reverse(t)
	local r = {}
	for i = #t, 1, -1 do r[#r + 1] = t[i] end
	return r
end
_G.ripairs = function(t)
	local i = #t + 1
	return function()
		i = i - 1
		if i > 0 then return i, t[i] end
	end
end
_G.tstring = function(t)
	t = t or {}
	return setmetatable(t, {
		__index = {
			add = function(self, ...)
				for i = 1, select("#", ...) do
					self[#self + 1] = select(i, ...)
				end
				return self
			end,
			merge = function(self, other)
				if type(other) == "table" then
					for i = 1, #other do self[#self + 1] = other[i] end
				elseif other ~= nil then
					self[#self + 1] = tostring(other)
				end
				return self
			end,
			toString = function(self)
				local parts = {}
				for i = 1, #self do
					local v = self[i]
					if type(v) == "string" then parts[#parts + 1] = v
					elseif v == true then parts[#parts + 1] = "\n" end
				end
				return table.concat(parts, "")
			end,
			format = function(self, ...)
				return self:toString():format(...)
			end,
			maxWidth = function(self, font)
				local w = font:size(self:toString())
				return w
			end,
			draw = function(self, font, max_w, r, g, b, ...)
				return font:draw(self:toString(), max_w, r, g, b, ...)
			end,
			splitLines = function(self, max_w, font)
				local lines, _, mw = font:draw(self:toString(), max_w)
				local out = {}
				for i = 1, #lines do out[i] = tstring{ lines[i]._text or "" } end
				return out, mw
			end,
			extractLines = function(self)
				return { self }
			end,
			makeTexture = function(self, font, max_w)
				local lines, n, mw = font:draw(self:toString(), max_w)
				return lines, n, mw
			end,
		},
	})
end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
	RED = { r = 255, g = 0, b = 0 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	VIOLET = { r = 180, g = 100, b = 255 },
	TEAL = { r = 0, g = 180, b = 180 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

-- Load real I18N first so _t and string.tformat work identically to production
_G.config = {
	settings = {
		locale = "en_US",
		font_scale = 100,
		cheat = false,
		audio = { enable = true, music_volume = 50, effects_volume = 70 },
		mobile_ui = true,
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		mobile_hud_layout = "sidebar",
		mobile_hud_scale = 1.0,
		mobile_list_density = "standard",
		tome = { ui_theme3 = "metal" },
	},
}
package.loaded["config"] = _G.config

local mock_mobile = true
local mock_android = false
local mock_zh = false
local mock_time = 1000
local mock_safe = { x = 0, y = 0, w = 800, h = 480 }
local mock_dp_scale = 1.0
local mock_clipboard = nil
local export_log_calls = 0
local export_log_return = true
local show_main_menu_calls = {}
local new_font_calls = {}

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_android end,
	isMobileOffline = function() return mock_android end,
	isZhHans = function() return mock_zh end,
	dp = function(v) return v * mock_dp_scale end,
	sp = function(v) return v * mock_dp_scale end,
	bound = function(v, lo, hi)
		if lo and v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if hi and v > hi then v = hi end
		if lo and v < lo then v = lo end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	scroll = function(sel, scroll, max_display)
		if sel < scroll then return sel end
		if sel >= scroll + max_display then return sel - max_display + 1 end
		return scroll
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getMobileListDensityDp = function()
		local d = config.settings.mobile_list_density
		if d == "compact" then return 32 end
		if d == "comfortable" then return 42 end
		return 36
	end,
	haptic = function() end,
	getval = function(v, ...)
		if type(v) == "function" then return v(...) end
		return v
	end,
	showMainMenu = function(...)
		show_main_menu_calls[#show_main_menu_calls + 1] = { ... }
	end,
	loadfilemods = function(file, env)
		local f, err = loadfile(file)
		if not f then return nil, err end
		if env then setfenv(f, env) end
		return f
	end,
}

local function makeFont(path, sz)
	local char_w = math.max(6, math.floor((sz or 14) * 0.6))
	local line_h = math.max(12, math.floor((sz or 14) * 1.25))
	return {
		_path = path,
		_size = sz,
		height = function() return line_h end,
		lineSkip = function() return line_h end,
		setStyle = function() end,
		size = function(_, s)
			local clean = tostring(s or ""):gsub("#[^#]*#", "")
			return #clean * char_w, line_h
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			max_w = math.max(char_w, max_w or 400)
			local cpl = math.max(1, math.floor(max_w / char_w))
			local lines = {}
			local best_w = 0
			if #clean == 0 then
				lines[1] = { w = 0, h = line_h, _text = "", _tex = { toScreenFull = function() end }, _tex_w = 1, _tex_h = line_h }
				return lines, 1, 0
			end
			for seg in (clean .. "\n"):gmatch("([^\n]*)\n") do
				if #seg == 0 then
					lines[#lines + 1] = { w = 0, h = line_h, _text = "", _tex = { toScreenFull = function() end }, _tex_w = 1, _tex_h = line_h }
				else
					local pos = 1
					while pos <= #seg do
						local chunk = seg:sub(pos, pos + cpl - 1)
						local cw = #chunk * char_w
						if cw > best_w then best_w = cw end
						lines[#lines + 1] = {
							w = cw,
							h = line_h,
							_text = chunk,
							_tex = { toScreenFull = function() end },
							_tex_w = math.max(1, cw),
							_tex_h = line_h,
						}
						pos = pos + cpl
					end
				end
			end
			return lines, #lines, best_w
		end,
	}
end

local set_text_input_calls = {}
_G.core = {
	display = {
		size = function() return mock_safe.w, mock_safe.h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		newFont = function(path, sz)
			new_font_calls[#new_font_calls + 1] = { path = path, size = sz }
			return makeFont(path, sz)
		end,
		drawQuad = function() end,
		glScissor = function() end,
		glTranslate = function() end,
		glScale = function() end,
		loadImage = function()
			return {
				getSize = function() return 16, 16 end,
				glTexture = function() return { toScreenFull = function() end }, 16, 16 end,
			}
		end,
		newSurface = function(w, h)
			return {
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return { toScreenFull = function() end }, w, h end,
			}
		end,
		breakTextAllCharacter = function() end,
		setMouseDrag = function() end,
	},
	game = {
		getTime = function() return mock_time end,
		exportDiagnosticLog = function()
			export_log_calls = export_log_calls + 1
			return export_log_return
		end,
	},
	key = {
		set_current_handler = function() end,
		modState = function() return false end,
		setTextInput = function(en, x, y, w, h, itype)
			set_text_input_calls[#set_text_input_calls + 1] = { en = en, x = x, y = y, w = w, h = h, itype = itype }
			return true
		end,
		setClipboard = function(s) mock_clipboard = s end,
		getClipboard = function() return mock_clipboard end,
	},
	mouse = {
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
	},
	sound = {
		enable = function() end,
	},
}
package.loaded["config"] = _G.config

_G.fs = {
	exists = function(p)
		local f = io.open(p, "r")
		if f then f:close(); return true end
		return false
	end,
	mkdir = function() end,
	open = function()
		return { write = function() end, close = function() end }
	end,
	getRealPath = function(p) return "/data/user/0/org.te4.tome/files" .. tostring(p) end,
	getPathSeparator = function() return "/" end,
}
_G.truncate_printlog = function() end
_G.get_printlog = function() return {} end
_G.loadfile_orig = loadfile
_G.engine = { version = { 1, 7, 6, "te4" }, version_hasbeta = function() return nil end, version_patch_same = function() return true end }

-- Load real core engine classes
local I18N = require "engine.I18N"
local FontPackage = require "engine.FontPackage"
local active_font_path = "/data/font/chinese.ttf"
FontPackage.getFont = function(_, name)
	return active_font_path, 14
end
FontPackage.forceId = function() end

local Key = require "engine.Key"
local KeyCommand = require "engine.KeyCommand"
local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local TouchManager = require "engine.TouchManager"

-- Set up game singleton with real Mouse and KeyBind
local registered_dialogs = {}
local log_messages = {}
_G.game = {
	w = 800,
	h = 480,
	turn = 100,
	dialogs = {},
	key = KeyBind.new(),
	mouse = Mouse.new(),
	tooltip_x = nil,
	tooltip_y = nil,
	tooltip = {
		max = 200,
		getTooltipAtMap = function() return nil end,
		set = function() end,
		display = function() end,
		erase = function() end,
	},
	old_zone_name = "Trollmire",
	save_name = "Hero",
	__mod_info = { version_name = "tome-1.7.6", short_name = "tome", version = { 1, 7, 6 }, addons = {} },
	log = function(fmt, ...)
		log_messages[#log_messages + 1] = select("#", ...) > 0 and fmt:format(...) or tostring(fmt)
	end,
	logPlayer = function(_, fmt, ...)
		log_messages[#log_messages + 1] = select("#", ...) > 0 and fmt:format(...) or tostring(fmt)
	end,
	onTickEnd = function(_, fn) fn() end,
	registerDialog = function(self, d)
		self.dialogs[#self.dialogs + 1] = d
		self.dialogs[d] = true
		registered_dialogs[#registered_dialogs + 1] = d
		if d.reclampToSafeArea then d:reclampToSafeArea() end
		if d.on_register then d:on_register() end
	end,
	unregisterDialog = function(self, d)
		for i = #self.dialogs, 1, -1 do
			if self.dialogs[i] == d then table.remove(self.dialogs, i) break end
		end
		self.dialogs[d] = nil
		if d.unload then d:unload() end
	end,
	hasDialog = function(self, d) return self.dialogs[d] == true end,
	saveGame = function() end,
	targetMode = function() end,
	target = { setSpot = function() end },
	audioSaveSettings = function() end,
	volumeMusic = function() end,
	volumeSoundEffects = function() end,
	saveSettings = function() end,
	getPlayer = function() return game.player end,
	uiset = {
		hotkeys_display_icons = { tiles = {} },
	},
	party = {
		on_death_show_achieved = {},
		members = {},
		canControl = function() return false end,
		canOrder = function() return false end,
	},
	state = {},
}
_G.profile = { auth = nil, hash_valid = false, mod = { allow_build = {} }, sendError = function() end }
_G.world = { gainAchievement = function() end }

-- Stub minimal UI textures/Base helpers while loading REAL Base, Dialog, Button, List, Textbox, Numberbox, NumberSlider, etc.
local Base = require "engine.ui.Base"
local function makeSkinConf()
	return {
		frame_shadow = { x = 0, y = 0, a = 0 },
		frame_ox1 = -8, frame_ox2 = 8, frame_oy1 = -8, frame_oy2 = 8,
	}
end
Base.ui_conf = {
	metal = makeSkinConf(),
	parchment = makeSkinConf(),
	deathbox = makeSkinConf(),
}
Base.getUITexture = function(_, file)
	return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end } }
end
Base.makeFrame = function(_, _, w, h, iw, ih)
	local fw = w or ((iw or 20) + 8)
	local fh = h or ((ih or 20) + 8)
	return {
		w = fw, h = fh, a = 1,
		b1 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b2 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b3 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b4 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b5 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b6 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b7 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b8 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
		b9 = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 },
	}
end
Base.drawFrame = function() end
Base.textureToScreen = function() end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	return { w = math.min(tw, w or tw), h = th, tw = math.max(1, tw), th = math.max(1, th), t = { toScreenFull = function() end } }
end
Base.font = makeFont("/data/font/chinese.ttf", 14)
Base.font_h = Base.font:lineSkip()
Base.font_bold = makeFont("/data/font/chinese.ttf", 14)
Base.font_bold_h = Base.font_bold:lineSkip()
Base.font_mono = makeFont("/data/font/chinese.ttf", 14)
Base.font_mono_w = Base.font_mono:size(" ")
Base.font_mono_h = Base.font_mono:lineSkip()

package.loaded["engine.Tiles"] = {
	new = function() return { use_images = true } end,
	loadImage = function() return nil end,
}
package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.Savefile"] = {}
package.loaded["engine.DamageType"] = {}
package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Module"] = {}
package.loaded["md5"] = { sumhexa = function(s) return "deadbeef" .. tostring(#tostring(s)) end }
package.loaded["mod.class.interface.TooltipsData"] = {}
_G.mod = { class = { interface = { TooltipsData = {} } } }

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h

local Button = require "engine.ui.Button"
local List = require "engine.ui.List"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local Textbox = require "engine.ui.Textbox"
local Numberbox = require "engine.ui.Numberbox"
local NumberSlider = require "engine.ui.NumberSlider"
local MobileInputBar = require "engine.ui.MobileInputBar"
local GetText = require "engine.dialogs.GetText"
local GetQuantitySlider = require "engine.dialogs.GetQuantitySlider"
local AudioOptions = require "engine.dialogs.AudioOptions"
local ShowErrorStack = require "engine.dialogs.ShowErrorStack"
local PlayerRest = require "engine.interface.PlayerRest"
local TalentGrid = require "mod.dialogs.elements.TalentGrid"
local UberTalent = require "mod.dialogs.UberTalent"
local MobileHotkeyPicker = require "mod.dialogs.MobileHotkeyPicker"
local ShowMap = require "mod.dialogs.ShowMap"
local MapMenu = require "mod.dialogs.MapMenu"
local DeathDialog = require "mod.dialogs.DeathDialog"

-- =========================================================================
-- 1. P0-4: MobileHotkeyPicker resolves FontPackage:getFont("default")
-- =========================================================================
do
	mock_mobile = true
	mock_zh = true
	active_font_path = "/data/font/chinese.ttf"
	new_font_calls = {}
	local picker = MobileHotkeyPicker.new{
		slot = 1,
		items = {
			{ kind = "talent", id = "T_FLAME", name = "火焰弹", is_cur_slot = true },
			{ kind = "talent", id = "T_SHIELD", name = "护盾", bound_slot = 3 },
		},
	}
	local grid = picker.c_grid
	check(grid ~= nil, "P0-4: MobileHotkeyPicker creates TalentIconGrid")
	check(grid._badge_font ~= nil, "P0-4: _badge_font created")
	check(grid._badge_font._path == "/data/font/chinese.ttf", "P0-4: _badge_font uses FontPackage default CJK font, not DroidSans.ttf (got " .. tostring(grid._badge_font and grid._badge_font._path) .. ")")
	local used_droid = false
	for _, c in ipairs(new_font_calls) do
		if c.path == "/data/font/DroidSans.ttf" then used_droid = true end
	end
	check(not used_droid, "P0-4: DroidSans.ttf never requested when FontPackage returns CJK font")

	-- Populate cache, then switch active font path and verify invalidation & rebuild
	grid:_getCachedText("当前")
	check(grid._badge_cache["当前"] ~= nil, "P0-4: badge text cached")
	active_font_path = "/data/font/NotoSansCJK.ttf"
	grid:_getCachedText("当前")
	check(grid._badge_font._path == "/data/font/NotoSansCJK.ttf", "P0-4: _badge_font rebuilt on font path change")
	check(grid._badge_font_path == "/data/font/NotoSansCJK.ttf", "P0-4: _badge_font_path updated")
	-- Also check cache was cleared (only the newly queried key exists)
	grid:_getCachedText("测试")
	active_font_path = "/data/font/chinese.ttf"
	grid:_drawWrappedText("暂无可绑定技能", 0, 0, 120, 40)
	check(grid._badge_font._path == "/data/font/chinese.ttf", "P0-4: _drawWrappedText refreshes _badge_font after switch")
	check(grid._badge_cache["测试"] == nil, "P0-4: stale text cache invalidated on font switch")
end

-- =========================================================================
-- 2. P0-5: TalentGrid click_select + touchScroll + UberTalent mobile/desktop
-- =========================================================================
do
	local function makeMockActor(with_evo)
		local talents_def = {
			T_P1 = { id = "T_P1", name = "Arcane Might", uber = true, type = { "uber/magic" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P2 = { id = "T_P2", name = "Cauterize", uber = true, type = { "uber/magic" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P3 = { id = "T_P3", name = "Flexible Combat", uber = true, type = { "uber/strength" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P4 = { id = "T_P4", name = "Irresistible Sun", uber = true, type = { "uber/strength" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P5 = { id = "T_P5", name = "Windblade", uber = true, type = { "uber/dexterity" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P6 = { id = "T_P6", name = "Draconic Body", uber = true, type = { "uber/constitution" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P7 = { id = "T_P7", name = "Spine of the World", uber = true, type = { "uber/willpower" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
			T_P8 = { id = "T_P8", name = "Tricks of the Trade", uber = true, type = { "uber/cunning" }, display_entity = { getMapObjects = function() end, toScreen = function() end } },
		}
		if with_evo then
			talents_def.T_EVO1 = {
				id = "T_EVO1", name = "Lich", uber = true, type = { "uber/magic" },
				is_class_evolution = "Necromancer",
				display_entity = { getMapObjects = function() end, toScreen = function() end },
			}
		end
		local known = {}
		local attrs = {}
		local actor = {
			uid = 1,
			unused_prodigies = 1,
			talents_def = talents_def,
			getName = function() return "Tester" end,
			clone = function(self) return { uid = self.uid } end,
			learnTalentType = function() end,
			hasDescriptor = function(_, k, v) return k == "subclass" and v == "Necromancer" end,
			getTalentFromId = function(self, id) return self.talents_def[id] end,
			knowTalent = function(_, t)
				local id = type(t) == "table" and t.id or t
				return known[id] == true
			end,
			canLearnTalent = function(_, t) return true end,
			getTalentReqDesc = function() return tstring{ "Requires 50 stat" } end,
			getTalentFullDescription = function(_, t) return tstring{ "Description for " .. tostring(t.name) } end,
			attr = function(_, k, v)
				if v ~= nil then attrs[k] = (attrs[k] or 0) + v end
				return attrs[k] or 0
			end,
		}
		return actor
	end

	-- 2a. Standalone TalentGrid click_select, stale-grid guard, touchScroll, scrollbar visibility
	mock_mobile = true
	local used_items = {}
	local tooltip_items = {}
	local grid_data = {
		{
			{ talent = "T_A", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end },
			{ talent = "T_B", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end },
			{ talent = "T_C", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end },
			{ talent = "T_D", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end },
		},
		max = 4,
	}
	local tg = TalentGrid.new{
		tiles = {},
		grid = grid_data,
		width = 200,
		height = 100,
		scrollbar = true,
		click_select = true,
		tooltip = function(item) tooltip_items[#tooltip_items + 1] = item.talent return tstring{ item.talent } end,
		on_use = function(item, inc) used_items[#used_items + 1] = { talent = item.talent, inc = inc } end,
	}
	-- Populate mousezones via real display()
	local sb_displayed = false
	local orig_sb_disp = tg.scrollbar.display
	tg.scrollbar.display = function(self, ...) sb_displayed = true; return orig_sb_disp(self, ...) end
	tg.focused = false
	tg:display(0, 0, 1, 0, 0)
	check(sb_displayed == true, "P0-5: TalentGrid scrollbar displayed on mobile even when not focused")
	check(#tg.mousezones >= 2, "P0-5: TalentGrid populated mousezones")

	local mz1 = tg.mousezones[1]
	local cx1, cy1 = math.floor((mz1.x1 + mz1.x2) / 2), math.floor((mz1.y1 + mz1.y2) / 2)
	-- First tap on T_A -> selects & shows tooltip, does NOT call onUse!
	tg.mouse:receiveMouse("left", cx1, cy1, true)
	check(#used_items == 0, "P0-5: TalentGrid click_select first tap does NOT invoke onUse")
	check(tooltip_items[#tooltip_items] == "T_A", "P0-5: TalentGrid first tap triggers tooltip")
	-- Stale grid guard: replace item at (1,1) without clearing prevclick -> must NOT fire onUse!
	local old_item = grid_data[1][1]
	grid_data[1][1] = { talent = "T_NEW", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end }
	tg:display(0, 0, 1, 0, 0)
	tg.mouse:receiveMouse("left", cx1, cy1, true)
	check(#used_items == 0, "P0-5: TalentGrid stale grid item at same (i,j) does NOT invoke onUse")
	-- Second tap on the SAME new item T_NEW -> invokes onUse!
	tg.mouse:receiveMouse("left", cx1, cy1, true)
	check(#used_items == 1 and used_items[1].talent == "T_NEW" and used_items[1].inc == true, "P0-5: TalentGrid second tap on same item invokes onUse")

	-- R1-N1: Replace cell with brand-new table sharing the SAME talent ID -> must NOT trigger 2nd tap!
	tg.mouse:receiveMouse("left", cx1, cy1, true) -- 1st tap on T_NEW (table #1)
	check(#used_items == 1, "R1-N1: First tap on T_NEW table #1 does not invoke onUse")
	grid_data[1][1] = { talent = "T_NEW", entity = { toScreen = function() end }, color = function() return { 175, 175, 175 } end }
	tg:display(0, 0, 1, 0, 0)
	tg.mouse:receiveMouse("left", cx1, cy1, true) -- 1st tap on T_NEW (table #2, same ID, different ref!)
	check(#used_items == 1, "R1-N1: TalentGrid new object ref with same talent ID requires fresh first tap")
	tg.mouse:receiveMouse("left", cx1, cy1, true) -- 2nd tap on table #2 -> now invokes onUse
	check(#used_items == 2, "R1-N1: TalentGrid second tap on new object ref invokes onUse")
	grid_data[1][1] = old_item

	-- touchScroll(dy)
	tg:touchScroll(-40)
	check(tg.scrollbar.pos == 40, "P0-5: TalentGrid touchScroll(-40) scrolls down to pos=40 (got " .. tostring(tg.scrollbar.pos) .. ")")
	tg:touchScroll(20)
	check(tg.scrollbar.pos == 20, "P0-5: TalentGrid touchScroll(20) scrolls up to pos=20")

	-- 2b. UberTalent mobile layout at 320x240, 800x360, 1280x800 (with has_evos = true!)
	local sizes = { { 320, 240 }, { 800, 360 }, { 1280, 800 } }
	for _, sz in ipairs(sizes) do
		mock_mobile = true
		mock_safe = { x = 0, y = 0, w = sz[1], h = sz[2] }
		game.w, game.h = sz[1], sz[2]
		local actor = makeMockActor(true)
		local end_p = {}
		local d = UberTalent.new(actor, end_p)
		check(d.has_evos == true, "P0-5: UberTalent has_evos detected at " .. sz[1] .. "x" .. sz[2])
		check(d.c_list.click_select == true, "P0-5: UberTalent enables click_select on c_list at " .. sz[1] .. "x" .. sz[2])
		check(d.c_evo and d.c_evo.click_select == true, "P0-5: UberTalent enables click_select on c_evo at " .. sz[1] .. "x" .. sz[2])
		check(d.b_learn and d.b_learn.h >= 44, "P0-5: UberTalent Learn button >=44dp at " .. sz[1] .. "x" .. sz[2])
		check(d.b_unlearn and d.b_unlearn.h >= 44, "P0-5: UberTalent Unlearn button >=44dp at " .. sz[1] .. "x" .. sz[2])
		check(d.b_close and d.b_close.h >= 44, "P0-5: UberTalent Close button >=44dp at " .. sz[1] .. "x" .. sz[2])
		check(d.w <= sz[1] and d.h <= sz[2], "P0-5: UberTalent fits safe area at " .. sz[1] .. "x" .. sz[2])

		-- Verify zero vertical overlap between c_evo bottom and bottom action bar (listsep.h subtracted!)
		local evo_entry, learn_entry, unlearn_entry, close_entry, desc_entry, list_entry
		for _, u in ipairs(d.uis) do
			if u.ui == d.c_evo then evo_entry = u end
			if u.ui == d.c_list then list_entry = u end
			if u.ui == d.c_desc then desc_entry = u end
			if u.ui == d.b_learn then learn_entry = u end
			if u.ui == d.b_unlearn then unlearn_entry = u end
			if u.ui == d.b_close then close_entry = u end
		end
		check(evo_entry and learn_entry and unlearn_entry and close_entry and desc_entry and list_entry,
			"P0-5: UberTalent UI entries present at " .. sz[1] .. "x" .. sz[2])
		check(evo_entry.y + d.c_evo.h <= learn_entry.y,
			("P0-5: UberTalent c_evo bottom (%d) <= action bar top (%d) at %dx%d"):format(evo_entry.y + d.c_evo.h, learn_entry.y, sz[1], sz[2]))
		check(desc_entry.y + d.c_desc.h <= learn_entry.y,
			("P0-5: UberTalent c_desc bottom (%d) <= action bar top (%d) at %dx%d"):format(desc_entry.y + d.c_desc.h, learn_entry.y, sz[1], sz[2]))
		check(list_entry.x + d.c_list.w <= desc_entry.x,
			("P0-5: UberTalent c_list right (%d) <= c_desc left (%d) at %dx%d"):format(list_entry.x + d.c_list.w, desc_entry.x, sz[1], sz[2]))
		check(learn_entry.x + d.b_learn.w <= unlearn_entry.x,
			("P0-5: UberTalent Learn right (%d) <= Unlearn left (%d) at %dx%d"):format(learn_entry.x + d.b_learn.w, unlearn_entry.x, sz[1], sz[2]))
		check(unlearn_entry.x + d.b_unlearn.w <= close_entry.x,
			("P0-5: UberTalent Unlearn right (%d) <= Close left (%d) at %dx%d"):format(unlearn_entry.x + d.b_unlearn.w, close_entry.x, sz[1], sz[2]))

		-- Test first tap previews without learning; Learn button learns; Unlearn button unlearns!
		if sz[1] == 800 then
			d.c_list:display(0, 0, 1, 0, 0)
			local first_mz = d.c_list.mousezones[1]
			local fx, fy = math.floor((first_mz.x1 + first_mz.x2) / 2), math.floor((first_mz.y1 + first_mz.y2) / 2)
			d.c_list.mouse:receiveMouse("left", fx, fy, true)
			check(end_p[first_mz.item.talent] == nil, "P0-5: UberTalent first tap does NOT learn prodigy")
			check(d.selected_item == first_mz.item, "P0-5: UberTalent first tap selects prodigy")
			check(d.b_learn.disabled == false, "P0-5: UberTalent Learn button enabled after selecting learnable prodigy")
			check(d.b_unlearn.disabled == true, "P0-5: UberTalent Unlearn button disabled before learning")
			-- Tap Learn button
			d.b_learn.fct()
			check(end_p[first_mz.item.talent] == true, "P0-5: UberTalent Learn button learns selected prodigy")
			check(actor.unused_prodigies == 0, "P0-5: UberTalent decremented unused_prodigies")
			check(d.b_learn.disabled == true and d.b_unlearn.disabled == false, "P0-5: UberTalent toggled Learn->disabled, Unlearn->enabled")
			-- R2-M1: Single tap on same prodigy right after Learn button must NOT immediately undo!
			d.c_list.mouse:receiveMouse("left", fx, fy, true)
			check(end_p[first_mz.item.talent] == true, "R2-M1: Single tap on same prodigy after Learn button previews without undoing")
			-- Tap Unlearn button
			d.b_unlearn.fct()
			check(end_p[first_mz.item.talent] == false, "P0-5: UberTalent Unlearn button unlearns queued prodigy")
			check(actor.unused_prodigies == 1, "P0-5: UberTalent refunded unused_prodigies")
			-- R2-M1: Single tap on same prodigy right after Unlearn button must NOT immediately re-learn!
			d.c_list.mouse:receiveMouse("left", fx, fy, true)
			check(end_p[first_mz.item.talent] == false, "R2-M1: Single tap on same prodigy after Unlearn button previews without re-learning")
		end

		-- R2-M2 + R2-Nit-1: Check 6-column grid width fits c_list.w at 320x240 AND expanding to 1280x800 grows dialog!
		if sz[1] == 320 then
			local grid_span = 3 + 6 * d.c_list.frame_size + 5 * d.c_list.col_gap
			check(grid_span <= d.c_list.w,
				("R2-Nit-1: UberTalent 6-col grid span (%d) <= c_list.w (%d) at 320x240"):format(grid_span, d.c_list.w))
			local small_w, small_h = d.w, d.h
			mock_safe = { x = 0, y = 0, w = 1280, h = 800 }
			game.w, game.h = 1280, 800
			d:reclampToSafeArea()
			check(d.w > small_w * 2 and d.h > small_h * 2,
				("R2-M2: UberTalent expands from %dx%d to %dx%d on reclampToSafeArea()"):format(small_w, small_h, d.w, d.h))
		end
	end

	-- 2c. Desktop UberTalent unchanged (no click_select, single click learns immediately)
	mock_mobile = false
	mock_safe = { x = 0, y = 0, w = 1280, h = 800 }
	game.w, game.h = 1280, 800
	local d_actor = makeMockActor(false)
	local d_end = {}
	local dd = UberTalent.new(d_actor, d_end)
	check(dd.c_list.click_select == false, "P0-5: Desktop UberTalent keeps click_select=false")
	check(dd.b_learn == nil, "P0-5: Desktop UberTalent does not add mobile action bar")
	dd.c_list:display(0, 0, 1, 0, 0)
	local dmz = dd.c_list.mousezones[1]
	dd.c_list.mouse:receiveMouse("left", math.floor((dmz.x1 + dmz.x2) / 2), math.floor((dmz.y1 + dmz.y2) / 2), true)
	check(d_end[dmz.item.talent] == true, "P0-5: Desktop UberTalent single click still learns immediately")
	mock_mobile = true
end

-- =========================================================================
-- 3. P0-6: Mobile joystick/D-pad respects life_lost_warning disable_until
-- =========================================================================
do
	-- Load real Mobile UI class
	_G.__uids = {}
package.loaded["engine.HotkeysIconsDisplay"] = { new = function() return {} end }
package.loaded["engine.LogDisplay"] = { new = function() return {} end }
package.loaded["engine.LogFlasher"] = { new = function() return {} end }
package.loaded["engine.FlyingText"] = { new = function() return {} end }
package.loaded["engine.Tooltip"] = { new = function() return {} end }
package.loaded["engine.Target"] = { new = function() return {} end }
package.loaded["mod.class.uiset.UISet"] = { init = function() end }
	package.loaded["mod.class.uiset.Minimalist"] = { init = function() end }
	package.loaded["engine.ui.ActorFrame"] = { new = function(t) return t end }
	local Mobile = require "mod.class.uiset.Mobile"

	local fired_virtuals = {}
	game.key = KeyBind.new()
	game.key:addBinds{
		MOVE_RIGHT = function() fired_virtuals[#fired_virtuals + 1] = "MOVE_RIGHT" end,
		MOVE_LEFT = function() fired_virtuals[#fired_virtuals + 1] = "MOVE_LEFT" end,
		MOVE_STAY = function() fired_virtuals[#fired_virtuals + 1] = "MOVE_STAY" end,
	}
	game.mouse = Mouse.new()
	game.dialogs = {}
	game.player = { dead = false, running = false, resting = false }

	local ui = setmetatable({}, { __index = Mobile })
	ui:resetJoystickState()
	ui.isTargeting = function() return false end
	ui.clearMapTapPreview = function() end

	-- Case A: game.key.disable_until in the future -> _updateJoystickRepeat aborts & resets joystick
	mock_time = 2000
	game.key.disable_until = 4000
	game.mouse.disable_until = nil
	ui._joystick.active = true
	ui._joystick.dir = "MOVE_RIGHT"
	ui._joystick.next_repeat_t = 1900
	local res_a = ui:_updateJoystickRepeat(2000)
	check(res_a == false, "P0-6: _updateJoystickRepeat returns false when game.key.disable_until is in future")
	check(ui._joystick.active == false and ui._joystick.dir == nil, "P0-6: resetJoystickState() called on game.key.disable_until freeze")
	check(#fired_virtuals == 0, "P0-6: zero triggerVirtual fired during game.key.disable_until freeze")

	-- Case B: game.mouse.disable_until in the future -> _updateJoystickRepeat & _dispatchJoystickDir abort & reset
	game.key.disable_until = nil
	game.mouse.disable_until = 4000
	ui._joystick.active = true
	ui._joystick.dir = "MOVE_LEFT"
	ui._joystick.next_repeat_t = 1900
	local res_b = ui:_updateJoystickRepeat(2000)
	check(res_b == false, "P0-6: _updateJoystickRepeat returns false when game.mouse.disable_until is in future")
	check(ui._joystick.active == false, "P0-6: resetJoystickState() called on game.mouse.disable_until freeze")
	local res_d = ui:_dispatchJoystickDir("MOVE_LEFT")
	check(res_d == false and #fired_virtuals == 0, "P0-6: _dispatchJoystickDir refuses to fire while frozen")

	-- Case C: after disable_until expires -> joystick repeat resumes normally
	mock_time = 4500
	ui._joystick.active = true
	ui._joystick.dir = "MOVE_RIGHT"
	ui._joystick.next_repeat_t = 4400
	local res_c = ui:_updateJoystickRepeat(4500)
	check(res_c == true, "P0-6: _updateJoystickRepeat fires once freeze expires")
	check(#fired_virtuals == 1 and fired_virtuals[1] == "MOVE_RIGHT", "P0-6: MOVE_RIGHT triggered after freeze expires")
	game.key.disable_until = nil
	game.mouse.disable_until = nil

	-- Also check Mobile.lua localized target banner ("Unknown" / "HP %d/%d")
	mock_zh = true
	config.settings.locale = "zh_hans"
	local anon_ent = { x = 5, y = 5, life = 45, max_life = 100 }
	local seen_map = setmetatable({
		seens = function() return true end,
		remembers = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			if x == 5 and y == 5 and layer == 3 then return anon_ent end
			return nil
		end,
	})
	local banner_zh = Mobile.evaluateTarget(
		{ x = 1, y = 1, canSee = function() return true end },
		{ map = seen_map },
		{ target = { x = 5, y = 5, entity = anon_ent }, target_type = { range = 10 } }
	)
	check(banner_zh.target_name == "未知", "P1-4: Mobile target banner localizes Unknown -> 未知 (got " .. tostring(banner_zh.target_name) .. ")")
	check(banner_zh.summary:find("生命 45/100", 1, true) ~= nil, "P1-4: Mobile target banner localizes HP -> 生命 (got " .. tostring(banner_zh.summary) .. ")")
	mock_zh = false
	config.settings.locale = "en_US"
end

-- =========================================================================
-- 4A. P0-9: NumberSlider c_box tap -> MobileInputBar + mobile -/+ controls
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }
	game.w, game.h = 320, 240
	MobileInputBar.closeActive("test_reset")
	set_text_input_calls = {}

	local changed_vals = {}
	local ns = NumberSlider.new{
		title = "Music: ",
		w = 400,
		min = 0,
		max = 100,
		step = 10,
		value = 50,
		on_change = function(v) changed_vals[#changed_vals + 1] = v end,
	}
	check(ns.w <= 320, "P0-9: NumberSlider clamps width to safe area on 320px screen (got " .. tostring(ns.w) .. ")")
	check(ns._mobile_dec_rect and ns._mobile_dec_rect.w >= 44 and ns._mobile_dec_rect.h >= 44, "P0-9: NumberSlider mobile '-' button >=44dp")
	check(ns._mobile_inc_rect and ns._mobile_inc_rect.w >= 44 and ns._mobile_inc_rect.h >= 44, "P0-9: NumberSlider mobile '+' button >=44dp")

	-- Tap mobile '-' button -> steps by -1 (fine step without right-click!)
	local dec_cx = ns._mobile_dec_rect.x + math.floor(ns._mobile_dec_rect.w / 2)
	local dec_cy = ns._mobile_dec_rect.y + math.floor(ns._mobile_dec_rect.h / 2)
	ns.mouse:receiveMouse("left", dec_cx, dec_cy, true)
	check(ns.value == 49, "P0-9: NumberSlider mobile '-' tap steps by -1 (got " .. tostring(ns.value) .. ")")

	-- Tap mobile '+' button -> steps by +1
	local inc_cx = ns._mobile_inc_rect.x + math.floor(ns._mobile_inc_rect.w / 2)
	local inc_cy = ns._mobile_inc_rect.y + math.floor(ns._mobile_inc_rect.h / 2)
	ns.mouse:receiveMouse("left", inc_cx, inc_cy, true)
	check(ns.value == 50, "P0-9: NumberSlider mobile '+' tap steps by +1 (got " .. tostring(ns.value) .. ")")

	-- Tap inside nbox (range) -> must delegate "button" (not "left") and open MobileInputBar!
	local box_cx = math.floor((ns.range[1] + ns.range[2]) / 2)
	local box_cy = ns._track_y + math.floor(ns._track_h / 2)
	ns.mouse:receiveMouse("left", box_cx, box_cy, false) -- button-down
	ns.mouse:receiveMouse("left", box_cx, box_cy, true)  -- button-up ("button")
	local bar = MobileInputBar.getActive()
	check(bar ~= nil, "P0-9: Tapping NumberSlider nbox opens MobileInputBar (event='button' fix)")
	if bar then
		bar.c_input:setText("73")
		bar:commit()
		check(ns.value == 73, "P0-9: Committing MobileInputBar updates NumberSlider value to 73 (got " .. tostring(ns.value) .. ")")
	end
	MobileInputBar.closeActive("cleanup")

	-- R1-M2 / R2-M3: Stacked title sets title_y = 0 strictly above _track_y; non-stacked leaves title_y = nil
	local ns_stacked = NumberSlider.new{
		title = "Very Long Slider Title Label: ",
		w = 400, min = 0, max = 100, step = 10, value = 50,
	}
	check(ns_stacked._mobile_stacked_title == true, "R1-M2: Long-title NumberSlider stacks title on 320px")
	check(ns_stacked.title_y == 0 and (ns_stacked.title_h or 16) <= ns_stacked._track_y,
		("R1-M2: Stacked NumberSlider sets title_y=0 above _track_y (%d)"):format(ns_stacked._track_y or -1))
	mock_safe = { x = 0, y = 0, w = 800, h = 480 }
	game.w, game.h = 800, 480
	local ns_inline = NumberSlider.new{
		title = "Vol: ", w = 400, min = 0, max = 100, step = 10, value = 50,
	}
	check(ns_inline._mobile_stacked_title == false and ns_inline.title_y == nil,
		"R1-M2: Non-stacked NumberSlider leaves title_y=nil")

	-- R1-M1 / R2-M3: AudioOptions and GetQuantitySlider after real reclampToSafeArea() at 320x240 (dp=1 and dp=2)
	for _, dp_val in ipairs({ 1, 2 }) do
		mock_dp_scale = dp_val
		mock_safe = { x = 0, y = 0, w = 320, h = 240 }
		game.w, game.h = 320, 240

		local ao = AudioOptions.new()
		game:registerDialog(ao) -- triggers real reclampToSafeArea()!
		check(ao.c_music_vol.w <= ao.iw and ao.c_effects_vol.w <= ao.iw,
			("R1-M1: AudioOptions sliders (%d, %d) <= iw (%d) at 320x240 dp=%d"):format(ao.c_music_vol.w, ao.c_effects_vol.w, ao.iw, dp_val))
		for _, u in ipairs(ao.uis) do
			local rel_y = u.y - ao.iy
			check(rel_y >= 0 and rel_y + u.ui.h <= ao.ih,
				("R1-M1: AudioOptions widget fits ih (%d..%d <= %d) at 320x240 dp=%d"):format(rel_y, rel_y + u.ui.h, ao.ih, dp_val))
		end
		game:unregisterDialog(ao)

		local gqs = GetQuantitySlider.new("Zoom", "From 50 to 400", 100, 50, 400, 5, function() end)
		game:registerDialog(gqs) -- triggers real reclampToSafeArea()!
		check(gqs.c_box.w <= gqs.iw,
			("R1-M1: GetQuantitySlider c_box.w (%d) <= iw (%d) at 320x240 dp=%d"):format(gqs.c_box.w, gqs.iw, dp_val))
		local slider_u, ok_u, cancel_u
		for _, u in ipairs(gqs.uis) do
			local rel_y = u.y - gqs.iy
			check(rel_y >= 0 and rel_y + u.ui.h <= gqs.ih,
				("R1-M1: GetQuantitySlider widget fits ih (%d..%d <= %d) at 320x240 dp=%d"):format(rel_y, rel_y + u.ui.h, gqs.ih, dp_val))
			if u.ui == gqs.c_box then slider_u = u
			elseif u.ui.text == "Accept" then ok_u = u
			elseif u.ui.text == "Cancel" then cancel_u = u end
		end
		check(slider_u and ok_u and cancel_u, "R1-M1: GetQuantitySlider has slider + Accept + Cancel at dp=" .. dp_val)
		check(slider_u.y + gqs.c_box.h <= ok_u.y,
			("R1-M1: GetQuantitySlider slider bottom (%d) <= Accept top (%d) at 320x240 dp=%d"):format(slider_u.y + gqs.c_box.h, ok_u.y, dp_val))
		game:unregisterDialog(gqs)
	end
	mock_dp_scale = 1.0

	-- R1-N3: Desktop NumberSlider does NOT fire intermediate on_change when typing into nbox
	mock_mobile = false
	mock_safe = { x = 0, y = 0, w = 1280, h = 800 }
	game.w, game.h = 1280, 800
	local desktop_changes = 0
	local ns_desk = NumberSlider.new{
		title = "Music: ", w = 400, min = 0, max = 100, step = 10, value = 50,
		on_change = function() desktop_changes = desktop_changes + 1 end,
	}
	local init_changes = desktop_changes
	ns_desk.nbox:setText("65")
	check(desktop_changes == init_changes, "R1-N3: Desktop NumberSlider does NOT fire intermediate on_change on nbox:setText")
	mock_mobile = true
end

-- =========================================================================
-- 4B. P0-9: GetText UTF-8 codepoint count + MobileInputBar layout
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 480, h = 320 }
	game.w, game.h = 480, 320

	local accepted_names = {}
	local popups = {}
	local orig_simple = Dialog.simplePopup
	Dialog.simplePopup = function(self, title, text, fct)
		popups[#popups + 1] = { title = title, text = text }
		return orig_simple(self, title, text, fct)
	end

	-- 10 Chinese characters (30 bytes) with min=2, max=25 -> MUST be accepted!
	local gt1 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	local zh10 = "马基埃亚尔的传说英雄" -- 10 CJK chars = 30 bytes
	gt1:setText(zh10)
	gt1:okclick()
	check(#accepted_names == 1 and accepted_names[1] == zh10, "P0-9: GetText accepts 10 Chinese characters (30 bytes) when max=25")

	-- 25 Chinese characters (75 bytes) with min=2, max=25 -> MUST be accepted!
	local gt2 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	local zh25 = string.rep("汉", 25) -- 25 CJK chars = 75 bytes
	gt2:setText(zh25)
	gt2:okclick()
	check(#accepted_names == 2 and accepted_names[2] == zh25, "P0-9: GetText accepts 25 Chinese characters (75 bytes) when max=25")

	-- 26 Chinese characters (78 bytes) with min=2, max=25 -> MUST be rejected!
	popups = {}
	local gt3 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	gt3.c_box.text = string.rep("汉", 26)
	gt3:okclick()
	check(#accepted_names == 2 and #popups == 1, "P0-9: GetText rejects 26 Chinese characters when max=25")

	-- 1 Chinese character (3 bytes) with min=2, max=25 -> MUST be rejected!
	popups = {}
	local gt4 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	gt4:setText("汉")
	gt4:okclick()
	check(#accepted_names == 2 and #popups == 1, "P0-9: GetText rejects 1 Chinese character (3 bytes) when min=2")

	-- R1-N2: Malformed / truncated UTF-8 bytes must be rejected!
	popups = {}
	local gt5 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	gt5.c_box.text = "A\255B"
	gt5:okclick()
	check(#accepted_names == 2 and #popups == 1, "R1-N2: GetText rejects malformed UTF-8 'A\\xffB'")
	popups = {}
	local gt6 = GetText.new("Name", "Enter name", 2, 25, function(name) accepted_names[#accepted_names + 1] = name end)
	gt6.c_box.text = "AB\228\184"
	gt6:okclick()
	check(#accepted_names == 2 and #popups == 1, "R1-N2: GetText rejects truncated UTF-8 sequence")

	-- R2-Nit-2: GetText clamps c_box width and uses >=44dp buttons at 320x240 after reclampToSafeArea()
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }
	game.w, game.h = 320, 240
	local gt_narrow = GetText.new("Name", "Enter your character name", 2, 25, function() end)
	game:registerDialog(gt_narrow)
	check(gt_narrow.c_box.w <= gt_narrow.iw,
		("R2-Nit-2: GetText c_box.w (%d) <= iw (%d) at 320x240"):format(gt_narrow.c_box.w, gt_narrow.iw))
	local gt_ok_u, gt_box_u
	for _, u in ipairs(gt_narrow.uis) do
		local rel_y = u.y - gt_narrow.iy
		check(rel_y >= 0 and rel_y + u.ui.h <= gt_narrow.ih,
			("R2-Nit-2: GetText widget fits ih (%d..%d <= %d) at 320x240"):format(rel_y, rel_y + u.ui.h, gt_narrow.ih))
		if u.ui == gt_narrow.c_box then gt_box_u = u end
		if u.ui.text == "Accept" then gt_ok_u = u end
	end
	check(gt_ok_u and gt_ok_u.ui.h >= 44, "R2-Nit-2: GetText mobile Accept button >=44dp")
	check(gt_box_u and gt_ok_u and gt_box_u.y + gt_narrow.c_box.h <= gt_ok_u.y, "R2-Nit-2: GetText c_box does not overlap Accept")
	game:unregisterDialog(gt_narrow)
	MobileInputBar.closeActive("cleanup")
	mock_safe = { x = 0, y = 0, w = 480, h = 320 }
	game.w, game.h = 480, 320

	Dialog.simplePopup = orig_simple

	-- MobileInputBar: long prompt label wraps above input and error banner expands bar height without overlap!
	MobileInputBar.closeActive("test_reset")
	local src_num = Numberbox.new{
		title = "Enter a very long prompt label for testing mobile input bar wrapping behavior: ",
		min = 10, max = 50, number = 20, chars = 6,
		fct = function() end,
	}
	local bar = MobileInputBar.open(src_num)
	check(bar ~= nil, "P0-9: MobileInputBar opened for long-label source")
	local initial_h = bar.h
	local label_u, input_u, clear_u, cancel_u, done_u, err_u
	local function findBarUIs(b)
		label_u, input_u, clear_u, cancel_u, done_u, err_u = nil, nil, nil, nil, nil, nil
		for _, u in ipairs(b.uis) do
			if u.ui == b.c_label then label_u = u end
			if u.ui == b.c_input then input_u = u end
			if u.ui == b.c_clear then clear_u = u end
			if u.ui == b.c_cancel then cancel_u = u end
			if u.ui == b.c_done then done_u = u end
			if u.ui == b.c_error then err_u = u end
		end
	end
	findBarUIs(bar)
	check(bar._label_stacked == true, "P0-9: MobileInputBar stacks long prompt label above input row")
	check(label_u.y + bar.c_label.h <= input_u.y,
		("P0-9: MobileInputBar label bottom (%d) <= input top (%d)"):format(label_u.y + bar.c_label.h, input_u.y))
	check(input_u.x + bar.c_input.w <= clear_u.x or input_u.y + bar.c_input.h <= clear_u.y,
		"P0-9: MobileInputBar input does not overlap action buttons")

	-- Trigger numeric validation error (localized) -> error banner placed below input/buttons, bar expands!
	mock_zh = true
	bar.c_input:setText("999")
	local committed = bar:commit()
	check(committed == false, "P0-9: MobileInputBar rejects out-of-range 999")
	check(bar.error_text and bar.error_text:find("无效数字", 1, true) ~= nil, "P1-4: MobileInputBar localizes Invalid number error in zh_hans")
	findBarUIs(bar)
	local controls_bottom = math.max(input_u.y + bar.c_input.h, done_u.y + bar.c_done.h)
	check(err_u and not err_u.hidden, "P0-9: MobileInputBar error banner visible")
	check(err_u.y >= controls_bottom,
		("P0-9: MobileInputBar error top (%d) >= controls bottom (%d) (no overlap)"):format(err_u.y, controls_bottom))
	check(bar.h > initial_h, ("P0-9: MobileInputBar expanded height (%d > %d) for error banner"):format(bar.h, initial_h))
	bar:setError(nil)
	check(bar.h == initial_h, "P0-9: MobileInputBar shrinks back when error cleared")
	MobileInputBar.closeActive("cleanup")

	-- R1-M3: MobileInputBar at 320x240 with very long multi-line prompt + multi-line error stays strictly inside ih!
	for _, dp_val in ipairs({ 1, 2 }) do
		mock_dp_scale = dp_val
		mock_safe = { x = 0, y = 0, w = 320, h = 240 }
		game.w, game.h = 320, 240
		local long_src = Numberbox.new{
			title = string.rep("Very long prompt label text that wraps across many lines on small screens. ", 5),
			min = 10, max = 50, number = 20, chars = 6,
			fct = function() end,
		}
		local bar2 = MobileInputBar.open(long_src)
		bar2.c_input:setText("999")
		bar2:commit()
		findBarUIs(bar2)
		local err_rel_bottom = (err_u.y - bar2.iy) + bar2.c_error.h
		local done_rel_bottom = (done_u.y - bar2.iy) + bar2.c_done.h
		check(err_u and not err_u.hidden and err_rel_bottom <= bar2.ih,
			("R1-M3: MobileInputBar error bottom (%d) <= ih (%d) at 320x240 dp=%d"):format(err_rel_bottom, bar2.ih, dp_val))
		check(done_rel_bottom <= bar2.ih and err_u.y >= done_u.y + bar2.c_done.h,
			("R1-M3: MobileInputBar buttons & error non-overlapping inside ih at 320x240 dp=%d"):format(dp_val))
		MobileInputBar.closeActive("cleanup")
	end
	mock_dp_scale = 1.0
	mock_zh = false
end

-- =========================================================================
-- 4C. P0-9: ShowMap "Go Here" button + <=dp(18) second-tap tolerance
-- =========================================================================
do
	mock_mobile = true
	mock_dp_scale = 1.0
	mock_safe = { x = 0, y = 0, w = 800, h = 480 }
	game.w, game.h = 800, 480
	config.settings.mobile_map_tap_mode = "smart"

	local move_targets = {}
	game.player = {
		mouseMove = function(_, tx, ty) move_targets[#move_targets + 1] = { x = tx, y = ty } end,
	}
	game.level = {
		map = {
			w = 80, h = 50,
			moveViewSurround = function() end,
			_map = { setupMiniMapGridSize = function() end },
		},
	}
	game.minimap_scroll_x = 0
	game.minimap_scroll_y = 0

	-- Synthesize touch tap state via real TouchManager
	local orig_synth = TouchManager.isSynthesizing
	TouchManager.isSynthesizing = function() return true end

	-- Test 1: "Go Here" button enables on preview and triggers travel on click
	local sm = ShowMap.new()
	check(sm.b_mobile_go ~= nil, "P0-9: ShowMap creates 'Go Here' button in mobile smart mode")
	check(sm.b_mobile_go.h >= 44, "P0-9: ShowMap 'Go Here' button height >=44dp")
	check(sm.b_mobile_go.disabled == true, "P0-9: ShowMap 'Go Here' initially disabled before preview")
	local bs = sm.bsize
	-- Tap tile (20, 15)
	sm.c_map.mouse:receiveMouse("left", 20 * bs + 2, 15 * bs + 2, true)
	check(#move_targets == 0, "P0-9: ShowMap first tap previews without moving")
	check(sm._mobile_preview and sm._mobile_preview.x == 20 and sm._mobile_preview.y == 15, "P0-9: ShowMap preview set to (20,15)")
	check(sm.b_mobile_go.disabled == false, "P0-9: ShowMap 'Go Here' button enabled when tile previewed")
	-- Tap "Go Here"
	sm.b_mobile_go.fct()
	check(#move_targets == 1 and move_targets[1].x == 20 and move_targets[1].y == 15, "P0-9: ShowMap 'Go Here' travels to previewed tile (20,15)")

	-- Test 2: Second tap within <= dp(18) pixels confirms previewed tile even if tile coord differs!
	move_targets = {}
	local sm2 = ShowMap.new()
	local bs2 = sm2.bsize
	local px1 = 20 * bs2 + math.floor(bs2 / 2)
	local py1 = 15 * bs2 + math.floor(bs2 / 2)
	sm2.c_map.mouse:receiveMouse("left", px1, py1, true)
	check(sm2._mobile_preview and sm2._mobile_preview.x == 20 and sm2._mobile_preview.y == 15, "P0-9: ShowMap2 preview set")
	-- Tap 12px away (different tile when bsize <= 10, but <= 18dp!)
	sm2.c_map.mouse:receiveMouse("left", px1 + 12, py1, true)
	check(#move_targets == 1 and move_targets[1].x == 20 and move_targets[1].y == 15,
		"P0-9: ShowMap second tap within <=dp(18) confirms original previewed tile (20,15)")

	-- Test 3: Second tap > dp(18) pixels away moves preview instead of confirming
	move_targets = {}
	local sm3 = ShowMap.new()
	local bs3 = sm3.bsize
	local p3x = 10 * bs3 + math.floor(bs3 / 2)
	local p3y = 10 * bs3 + math.floor(bs3 / 2)
	sm3.c_map.mouse:receiveMouse("left", p3x, p3y, true)
	sm3.c_map.mouse:receiveMouse("left", p3x + 30, p3y, true)
	check(#move_targets == 0, "P0-9: ShowMap second tap >dp(18) away updates preview instead of moving")
	check(sm3._mobile_preview and sm3._mobile_preview.x ~= 10, "P0-9: ShowMap preview updated to new tile")

	TouchManager.isSynthesizing = orig_synth
end

-- =========================================================================
-- 4D. P0-9: MapMenu preserves touch_resolver across mouse:reset() + scrollbar
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 800, h = 360 }
	game.w, game.h = 800, 360
	config.settings.cheat = true
	game.zone = { wilderness = false }
	local fake_actor = {
		uid = 2, dead = false,
		getName = function() return "Orc" end,
	}
	game.player = {
		x = 5, y = 5,
		unused_stats = 1, unused_talents = 0, unused_generics = 0, unused_talents_types = 0,
		canSee = function() return true end,
		talents = {},
		nb_hotkey_pages = 1,
		hotkey = {},
	}
	local fake_map = setmetatable({ w = 40, h = 40 }, {
		__call = function(_, x, y, layer)
			if layer == 1 then return { name = "floor", change_level = true } end
			if layer == 2 then return { name = "sword" } end
			if layer == 3 then return fake_actor end
			if layer == 4 then return { name = "trap" } end
			if layer == 5 then return { name = "bolt" } end
			return nil
		end,
	})
	game.level = { map = fake_map }
	local mm = MapMenu.new(200, 180, 5, 5)
	check(mm.h <= 360, "P0-9: MapMenu clamped to short 360px safe area height (got " .. tostring(mm.h) .. ")")
	check(#mm.list > mm.c_list.nb_items, "P0-9: MapMenu caps visible rows below #list on short screen")
	check(mm.c_list.scrollbar ~= nil, "P0-9: MapMenu enables scrollbar when items exceed safe-area height")

	-- Verify touch_resolver preserved after mouse:reset() through REAL TouchManager:_resolveTarget -> Dialog:findTouchTarget!
	local body_zone = mm.mouse:getZone("dialog_body")
	check(body_zone ~= nil and type(body_zone.touch_resolver) == "function",
		"P0-9: MapMenu preserves touch_resolver on dialog_body after mouse:reset()")
	local resolved = TouchManager:_resolveTarget(mm.mouse, mm.display_x + math.floor(mm.w / 2), mm.display_y + mm.iy + 10)
	check(resolved and resolved.widget == mm.c_list and type(resolved.touch_scroll) == "function",
		"P0-9: TouchManager resolves MapMenu body to real List widget with touch_scroll")
	local before_scroll = mm.c_list.scroll
	resolved.touch_scroll(-80)
	check(mm.c_list.scroll > before_scroll, "P0-9: MapMenu List actually scrolls via resolved touch_scroll")
	config.settings.cheat = false
end

-- =========================================================================
-- 4E. P0-9: DeathDialog safe-area scrollbar + mobile yes/no exit confirm
-- =========================================================================
do
	mock_mobile = true
	mock_safe = { x = 0, y = 0, w = 800, h = 360 }
	game.w, game.h = 800, 360
	game.party.on_death_show_achieved = { "Killed Bill", "Cleared Trollmire", "Reached Level 10" }
	show_main_menu_calls = {}

	local resurrected = false
	local dead_actor = {
		blood_life = true,
		saveUUID = function() end,
		attr = function(_, k) return k == "blood_life" and true or false end,
		hasEffect = function() return false end,
		fireTalentCheck = function() return false end,
		getTalentLevel = function() return 0 end,
		inventoryApplyAll = function() end,
		tmp = {},
		sustain_talents = {},
		energy = { value = 0 },
		move = function() end,
		checkTwoHandedPenalty = function() end,
		check = function() end,
		triggerHook = function() resurrected = true end,
		resetToFull = function() end,
	}
	game.level = { addEntity = function() end, map = { redisplay = function() end } }
	game.party.findLastDeath = function() return { x = 5, y = 5 } end
	util.findFreeGrid = function(x, y) return x, y end
	game.chronoCancel = function() end
	game.energy_to_act = 1000
	game.player = dead_actor

	local dd = DeathDialog.new(dead_actor)
	check(dd.h <= 360, "P0-9: DeathDialog clamped to 360px safe area height (got " .. tostring(dd.h) .. ")")
	check(dd.c_list and dd.c_list.scrollbar ~= nil, "P0-9: DeathDialog enables scrollbar on mobile")

	-- R1-M4: Verify DeathDialog at extreme 320x240 with c_achv keeps c_list strictly inside ih!
	mock_safe = { x = 0, y = 0, w = 320, h = 240 }
	game.w, game.h = 320, 240
	local dd_small = DeathDialog.new(dead_actor)
	game:registerDialog(dd_small)
	local list_u_small
	for _, u in ipairs(dd_small.uis) do
		if u.ui == dd_small.c_list then list_u_small = u end
	end
	check(list_u_small ~= nil, "R1-M4: DeathDialog has c_list UI entry at 320x240")
	local list_rel_bottom = (list_u_small.y - dd_small.iy) + dd_small.c_list.h
	check(list_rel_bottom <= dd_small.ih,
		("R1-M4: DeathDialog c_list bottom (%d) <= ih (%d) at 320x240 with c_achv"):format(list_rel_bottom, dd_small.ih))
	game:unregisterDialog(dd_small)

	-- R2-M4: Capture yesnoLongPopup calls for irreversible exit actions (and ensure yesnoPopup is NOT called!)
	local ynl_calls = {}
	local yn_calls = {}
	local orig_yn = Dialog.yesnoPopup
	local orig_ynl = Dialog.yesnoLongPopup
	Dialog.yesnoPopup = function(self, title, text, fct)
		yn_calls[#yn_calls + 1] = { title = title, text = text, fct = fct }
	end
	Dialog.yesnoLongPopup = function(self, title, text, w, fct)
		ynl_calls[#ynl_calls + 1] = { title = title, text = text, w = w, fct = fct }
	end

	-- Mobile exit -> requires wrapping yesnoLongPopup confirmation with bounded width <= sw - 48!
	dd_small:use({ action = "exit", subaction = "none" })
	check(#yn_calls == 0 and #ynl_calls == 1, "R2-M4: DeathDialog mobile 'Exit to main menu' uses yesnoLongPopup (not unbounded yesnoPopup)")
	check(ynl_calls[1].w <= 320 - 48, ("R2-M4: DeathDialog yesnoLongPopup width (%d) <= sw - 48 (272)"):format(ynl_calls[1].w or -1))
	check(#show_main_menu_calls == 0, "P0-9: DeathDialog does NOT exit before confirmation")
	ynl_calls[1].fct(false)
	check(#show_main_menu_calls == 0, "P0-9: DeathDialog declines exit when user picks No")
	ynl_calls[1].fct(true)
	check(#show_main_menu_calls == 1, "P0-9: DeathDialog exits when user confirms Yes")

	-- Mobile restart -> also requires yesnoLongPopup confirmation!
	dd_small:use({ action = "exit", subaction = "restart" })
	check(#ynl_calls == 2, "P0-9: DeathDialog mobile 'Restart same character' shows yesnoLongPopup confirmation")
	dd_small:use({ action = "exit", subaction = "restart-new" })
	check(#ynl_calls == 3, "P0-9: DeathDialog mobile 'Restart new character' shows yesnoLongPopup confirmation")

	-- Normal resurrection (blood_life) -> does NOT prompt extra confirmation friction!
	dd_small:use({ action = "blood_life" })
	check(#ynl_calls == 3, "P0-9: DeathDialog resurrection (blood_life) does not show extra exit confirmation")
	check(resurrected == true, "P0-9: DeathDialog resurrection executes immediately")

	-- Desktop exit -> direct, no popup
	mock_mobile = false
	show_main_menu_calls = {}
	dd_small:use({ action = "exit", subaction = "none" })
	check(#ynl_calls == 3 and #show_main_menu_calls == 1, "P0-9: Desktop DeathDialog exits directly without extra popup")

	Dialog.yesnoPopup = orig_yn
	Dialog.yesnoLongPopup = orig_ynl
	mock_mobile = true
end

-- =========================================================================
-- 5. P1-3 & P1-4: ShowErrorStack Android offline + PlayerRest + GameOptions + zh_hans.lua
-- =========================================================================
do
	-- 5a. ShowErrorStack Android offline mode
	mock_mobile = true
	mock_android = true
	mock_safe = { x = 0, y = 0, w = 800, h = 480 }
	game.w, game.h = 800, 480
	game.dialogs = {}
	export_log_calls = 0
	mock_clipboard = nil

	local ses = ShowErrorStack.new({ "Lua Error: attempt to index nil value", "  at /mod/class/Game.lua:123" })
	check(ses._is_android == true, "P1-3: ShowErrorStack detects Android offline mode")
	check(ses.what == nil, "P1-3: ShowErrorStack Android omits online 'What happened?' textbox")
	check(ses._path_zone == nil, "P1-3: ShowErrorStack Android omits inaccessible /data/user/0 path text")
	check(ses.b_export_log ~= nil and ses.b_export_log.h >= 44, "P1-3: ShowErrorStack Android has >=44dp Export/Share Diagnostic Log button")
	check(ses.b_copy_stack ~= nil and ses.b_copy_stack.h >= 44, "P1-3: ShowErrorStack Android has >=44dp Copy Stack button")
	check(ses.b_close ~= nil and ses.b_close.h >= 44, "P1-3: ShowErrorStack Android has >=44dp Close button")
	local has_send_btn = false
	for _, b in ipairs(ses._mobile_buttons or {}) do
		if b.text == "Send" then has_send_btn = true end
	end
	check(not has_send_btn, "P1-3: ShowErrorStack Android has NO online 'Send' button")
	check(not (ses._errmsg_text or ""):find("Send", 1, true), "P1-3: ShowErrorStack Android prompt does not mention online 'Send'")

	ses.b_export_log.fct()
	check(export_log_calls == 1, "P1-3: Export / Share Diagnostic Log invokes core.game.exportDiagnosticLog()")
	ses.b_copy_stack.fct()
	check(type(mock_clipboard) == "string" and mock_clipboard:find("attempt to index nil value", 1, true) ~= nil,
		"P1-3: Copy Stack copies full error stack to clipboard")
	check(ses.b_copy_stack.text == "Copied!", "R2-Nit-3: Copy Stack updates button label to 'Copied!' for visible feedback")
	mock_android = false

	-- 5b. PlayerRest mobile vs desktop stop copy
	local rest_popups = {}
	local orig_sp = Dialog.simplePopup
	Dialog.simplePopup = function(self, title, text, fct)
		rest_popups[#rest_popups + 1] = text
		return { __showup = true }
	end
	local rest_actor = setmetatable({
		restCheck = function() return true end,
		useEnergy = function() end,
	}, { __index = PlayerRest })
	mock_mobile = true
	rest_actor:restInit(5, "resting", "rested")
	check(rest_popups[1] and rest_popups[1]:find("tap anywhere to stop", 1, true) ~= nil,
		"P1-4: PlayerRest mobile shows 'tap anywhere to stop' (got " .. tostring(rest_popups[1]) .. ")")
	mock_mobile = false
	rest_actor:restInit(5, "resting", "rested")
	check(rest_popups[2] and rest_popups[2]:find("press Enter to stop", 1, true) ~= nil,
		"P1-4: PlayerRest desktop keeps 'press Enter to stop' (got " .. tostring(rest_popups[2]) .. ")")
	Dialog.simplePopup = orig_sp
	mock_mobile = true

	-- 5c. GameOptions 32/36/42dp list-density copy matches util.getMobileListDensityDp()
	local go_src = assert(io.open("game/modules/tome/dialogs/GameOptions.lua", "r")):read("*a")
	check(go_src:find("Compact 32dp / Standard 36dp / Comfortable 42dp", 1, true) ~= nil,
		"P1-4: GameOptions English list-density copy matches 32/36/42dp")
	check(go_src:find("紧凑 32dp / 标准 36dp / 宽松 42dp", 1, true) ~= nil,
		"P1-4: GameOptions Chinese list-density copy matches 32/36/42dp")
	check(go_src:find("Compact 36dp / Standard 42dp / Comfortable 48dp", 1, true) == nil,
		"P1-4: GameOptions no longer has stale 36/42/48dp copy")

	-- 5d. ShowEquipInven & UseTalents wrap "Slot %d" with _t
	local sei_src = assert(io.open("game/modules/tome/dialogs/ShowEquipInven.lua", "r")):read("*a")
	local ut_src = assert(io.open("game/modules/tome/dialogs/UseTalents.lua", "r")):read("*a")
	check(sei_src:find('(_t"Slot %d"):format', 1, true) ~= nil, "P1-4: ShowEquipInven wraps 'Slot %d' with _t")
	check(ut_src:find('(_t"Slot %d"):format', 1, true) ~= nil, "P1-4: UseTalents wraps 'Slot %d' with _t")

	-- 5e. Load BOTH real zh_hans.lua locale files via real engine.I18N and verify translations!
	I18N:loadLocale("game/engines/default/data/locales/engine/zh_hans.lua")
	I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
	I18N:setLocale("zh_hans")

	local expected_keys = {
		"Auto",
		"interrupted",
		"You are %s, tap anywhere to stop.",
		"Export / Share Diagnostic Log",
		"Copy Stack",
		"Copied!",
		"Invalid number",
		"Mobile",
		"Tap a stat row to select it, then use - / + below to adjust.",
		"Tap to inspect.",
		"Select a creature to inspect:",
		"Saving failed",
		"Slot %d",
		"Go Here",
		"Learn",
		"Unlearn",
		"Confirm",
		"Exit to main menu? Your current dead character will be abandoned.",
		"That savefile is no longer available or compatible.",
		"The selected savefile is no longer available.",
		"Equip: %s",
		"Unknown",
		"HP %d/%d",
	}
	for _, k in ipairs(expected_keys) do
		local tr = _t(k)
		check(type(tr) == "string" and tr ~= k and #tr > 0,
			("P1-4: zh_hans translates %q -> %q"):format(k, tostring(tr)))
	end
	local rest_zh = ("You are %s, tap anywhere to stop."):tformat("休息")
	check(rest_zh:find("点击屏幕任意位置停止", 1, true) ~= nil, "P1-4: tformat translates mobile PlayerRest prompt: " .. tostring(rest_zh))
	I18N:setLocale("en_US")
end

print(("mobile_ux_fixes_67_test: %d passed, %d failed"):format(passed, failed))
io.stdout:write(("mobile_ux_fixes_67_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
