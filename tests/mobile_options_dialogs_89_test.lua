-- Batch 89 regression tests: Mobile GameOptions & VideoOptions UX + Opt-In TreeList Split Column
-- Exercises REAL production TreeList, GameOptions, VideoOptions, Dialog, Button, TextzoneList,
-- Textzone, Tabs, Tab, Separator, Slider, VariableList, GetQuantity, GetQuantitySlider,
-- NumberSlider, Numberbox, Mouse:receiveMouse(), KeyBind, and TouchManager.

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

-- Core Lua/T-Engine helpers
local orig_print = print
_G.forceprint = function() end
_G.print = function() end
_G._t = function(s) return s end
function string:tformat(...) return self:format(...) end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes()
	return (self:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", ""))
end
function string:split(sep)
	local out = {}
	for part in self:gmatch("([^" .. sep .. "]+)") do out[#out + 1] = part end
	return out
end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.merge(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do dst[k] = v end
	return dst
end
function table.keys(t)
	local r = {}
	for k in pairs(t) do r[#r + 1] = k end
	return r
end
_G.ripairs = function(t)
	local i = #t + 1
	return function()
		i = i - 1
		if i > 0 then return i, t[i] end
	end
end
function math.find_closest_lower(val, list)
	local best = nil
	for _, v in ipairs(list) do
		if v <= val and (not best or v > best) then best = v end
	end
	return best
end

local tstring_mt
tstring_mt = {
	__tostring = function(self) return self:toString() end,
	__index = {
		is_tstring = true,
		add = function(self, ...)
			for i = 1, select("#", ...) do self[#self + 1] = select(i, ...) end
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
		toTString = function(self) return self end,
		drawOnSurface = function() end,
		maxWidth = function(self, font)
			return select(1, font:size(self:toString()))
		end,
		splitLines = function(self, max_w, font)
			local lines, _, mw = font:draw(self:toString(), max_w)
			local out = {}
			for i = 1, #lines do out[i] = tstring{ lines[i]._text or "" } end
			return out, mw
		end,
	},
}
_G.tstring = setmetatable({
	from = function(s)
		if type(s) == "table" and s.is_tstring then return s end
		return setmetatable({ tostring(s or "") }, tstring_mt)
	end,
}, {
	__call = function(_, t)
		return setmetatable(t or {}, tstring_mt)
	end,
})
function string:toTString()
	return tstring{ self }
end
function string:toString()
	return self
end
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	BLACK = { r = 0, g = 0, b = 0 },
	GOLD = { r = 255, g = 215, b = 0 },
	GREY = { r = 160, g = 160, b = 160 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 100, b = 100 },
	LIGHT_BLUE = { r = 100, g = 180, b = 255 },
	YELLOW = { r = 255, g = 255, b = 0 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

-- Dynamic test environment state
local mock_mobile = true
local mock_android = true
local mock_offline = true
local mock_zh = false
local mock_dp_scale = 1.0
local mock_font_scale = 100
local mock_w, mock_h = 800, 440
local mock_safe = { x = 0, y = 0, w = 800, h = 440 }
local mock_time_ms = 1000
local mock_aa_text = true
local mock_max_hz = 120

_G.config = {
	settings = {},
}
package.loaded["config"] = _G.config

local function resetSettings()
	_G.config._pending_screen_zoom = nil
	_G.config._pending_screen_zoom_user_set = nil
	_G.config.settings = {
		locale = mock_zh and "zh_hans" or "en_US",
		font_scale = mock_font_scale,
		mobile_ui = mock_mobile,
		screen_zoom = 1.40,
		screen_zoom_user_set = false,
		display_fps = 60,
		particles_density = 100,
		fbo_active = true,
		shaders_active = true,
		shaders_kind_adv = true,
		shaders_kind_distort = true,
		shaders_kind_volumetric = false,
		mouse_cursor = true,
		gamma_correction = 120,
		disable_tilesets = false,
		window = { size = "1280x720 Windowed", pos = { x = 0, y = 0 } },
		mobile_hud_scale = 1.0,
		mobile_dpad_visible = true,
		mobile_show_minimap = false,
		mobile_hotbar_layout = "standard",
		mobile_hotkey_pages = 7,
		mobile_move_control = "dpad",
		mobile_autofight_hp = 60,
		mobile_long_press_ms = 380,
		mobile_edge_mode = "cutout",
		mobile_hud_layout = "auto",
		mobile_map_tap_mode = "smart",
		mobile_map_tap_mode_migrated_v2 = true,
		mobile_list_density = "standard",
		mobile_haptics = false,
		mobile_map_quality = "native",
		background_saves = true,
		censor_boot = false,
		mouse_move = true,
		auto_accept_target = false,
		hide_gestures = false,
		open_links_external = false,
		disable_discord = false,
		upload_charsheet = false,
		allow_online_events = true,
		disable_all_connectivity = false,
		tome = {
			gfx = { tiles = "shockbolt", size = "64x64" },
			smooth_move = 3,
			twitch_move = true,
			smooth_fov = true,
			ui_theme3 = "metal",
			uiset_mode = "Mobile",
			log_lines = 15,
			show_grid_lines = false,
			fonts = { type = "fantasy", size = "normal" },
			log_fade = 5,
			flyers_fade_time = 10,
			effects_icons = true,
			hotkey_icons = true,
			hotkey_icons_rows = 2,
			hotkey_icons_size = 48,
			visual_hotkeys = true,
			talents_flyers = true,
			lore_popup = false,
			auto_hotkey_object = true,
			flagpost_tactical = false,
			small_frame_side = false,
			fullscreen_stun = true,
			fullscreen_confusion = true,
			advanced_weapon_stats = false,
			display_glove_stats = false,
			display_shield_stats = false,
			quest_popup = true,
			use_wasd = false,
			sharpen_display = 0,
			scroll_dist = 20,
			life_lost_warning = 100,
			weather_effects = true,
			daynight = true,
			immediate_melee_keys = true,
			immediate_melee_keys_auto = false,
			disable_mouse_targeting = false,
			autoassign_talents_on_birth = true,
			rest_before_explore = true,
			tinker_auto_switch = true,
			save_zone_levels = true,
			show_cloak_hoods = true,
			mobile_map_quality = "native",
		},
	}
end
resetSettings()

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_android end,
	isMobileOffline = function() return mock_offline end,
	isOfflineBuild = function() return mock_offline end,
	isZhHans = function() return mock_zh end,
	getDisplayScale = function() return mock_dp_scale end,
	getMobileListDensityDp = function() return 36 end,
	dp = function(v) return v * mock_dp_scale end,
	sp = function(v) return v * mock_dp_scale end,
	getval = function(v, ...)
		if type(v) == "function" then return v(...) end
		return v
	end,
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
		if sel >= scroll + max_display then return math.max(1, sel - max_display + 1) end
		return scroll
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	clipTexture = function() return 0, 0, 0, 0 end,
}

local function makeTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
		clipTexture = function() end,
		getSize = function() return w, h end,
		glTexture = function(self) return self, w, h end,
		alpha = function() end,
	}
end

local function makeFont(sz)
	local eff_sz = math.max(10, math.floor((sz or 14) * (mock_font_scale / 100) + 0.5))
	local lh = math.max(14, math.floor(eff_sz * 1.25))
	local cw = math.max(6, math.floor(eff_sz * 0.56))
	return {
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		size = function(_, s)
			local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
			return #clean * cw, lh
		end,
		simplesize = function(_, s)
			local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
			return #clean * cw, lh
		end,
		draw = function(_, s, max_w)
			local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
			local per_line = math.max(6, math.floor((max_w or 240) / cw))
			local lines = {}
			local max_seen_w = 0
			for part in (clean .. "\n"):gmatch("(.-)\n") do
				if #part <= per_line then
					local lw = math.max(cw, #part * cw)
					if lw > max_seen_w then max_seen_w = lw end
					lines[#lines + 1] = { _text = part, _tex = makeTex(lw, lh), _tex_w = lw, _tex_h = lh, w = lw, h = lh }
				else
					local idx = 1
					while idx <= #part do
						local seg = part:sub(idx, idx + per_line - 1)
						local lw = math.max(cw, #seg * cw)
						if lw > max_seen_w then max_seen_w = lw end
						lines[#lines + 1] = { _text = seg, _tex = makeTex(lw, lh), _tex_w = lw, _tex_h = lh, w = lw, h = lh }
						idx = idx + per_line
					end
				end
			end
			if #lines == 0 then
				lines[1] = { _text = "", _tex = makeTex(cw, lh), _tex_w = cw, _tex_h = lh, w = cw, h = lh }
				max_seen_w = cw
			end
			return lines, #lines, max_seen_w
		end,
	}
end

local recorded_quads = {}
local set_fps_calls = {}
_G.core = {
	display = {
		size = function() return mock_w, mock_h, false, 0, mock_w, mock_h end,
		glScissor = function() end,
		clipTexture = function() end,
		glTranslate = function() end,
		glScale = function() end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			recorded_quads[#recorded_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		newFont = function(_, sz) return makeFont(sz) end,
		loadImage = function(_, path)
			if path and path:find("border_hor") then return makeTex(12, 12) end
			if path and (path:find("plus") or path:find("minus")) then return makeTex(12, 12) end
			return makeTex(8, 8)
		end,
		newSurface = function(w, h)
			return {
				w = w, h = h,
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return makeTex(w, h), w, h end,
			}
		end,
		getTextBlended = function() return mock_aa_text end,
		setTextBlended = function(v) mock_aa_text = v and true or false end,
		getMaxRefreshRate = function() return mock_max_hz end,
		setWindowPos = function() end,
	},
	game = {
		getTime = function() return mock_time_ms end,
		setFPS = function(v) set_fps_calls[#set_fps_calls + 1] = v end,
	},
	mouse = {
		get = function() return 0, 0, 0 end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
	},
	key = {
		set_current_handler = function() end,
		setTextInput = function() end,
		modState = function() return false end,
	},
}

_G.fs = { exists = function() return false end }
_G.engine = { Map = { smooth_scroll = 3 } }
_G.profile = { chat = { enableFading = function() end } }

local orig_dofile = _G.dofile
_G.dofile = function(path)
	if path == "/mod/settings.lua" then return end
	return orig_dofile(path)
end

-- Minimal stubs for non-UI engine modules required by Dialog/GameOptions
package.loaded["engine.Particles"] = { new = function() return { ps = { isAlive = function() return false end } } end }
package.loaded["engine.Module"] = {}
package.loaded["engine.FontPackage"] = {
	list = function() return { { name = "Fantasy", id = "fantasy" }, { name = "Basic", id = "basic" } } end,
}
package.loaded["mod.dialogs.GraphicMode"] = {
	tiles_packs = { shockbolt = { name = "Modern" } },
	new = function() return { _tag = "GraphicMode" } end,
}
package.loaded["engine.dialogs.DisplayResolution"] = {
	new = function(cb) return { _tag = "DisplayResolution", cb = cb } end,
}

-- Load REAL production UI & input classes
local Base = require "engine.ui.Base"
Base.ui_conf = {
	dark = { frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5 },
	metal = { frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5 },
	simple = { frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5 },
}
local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local TreeList = require "engine.ui.TreeList"
local VariableList = require "engine.ui.VariableList"
local List = require "engine.ui.List"
local Tabs = require "engine.ui.Tabs"
local Tab = require "engine.ui.Tab"
local Separator = require "engine.ui.Separator"
local Slider = require "engine.ui.Slider"
local Numberbox = require "engine.ui.Numberbox"
local NumberSlider = require "engine.ui.NumberSlider"
local GetQuantity = require "engine.dialogs.GetQuantity"
local GetQuantitySlider = require "engine.dialogs.GetQuantitySlider"
local TouchManager = require "engine.TouchManager"
local GameOptions = require "mod.dialogs.GameOptions"
local VideoOptions = require "engine.dialogs.VideoOptions"

local FONT_CLASSES = {
	Base, Dialog, Button, Textzone, TextzoneList, TreeList, VariableList, List,
	Tabs, Tab, Separator, Slider, Numberbox, NumberSlider,
	GetQuantity, GetQuantitySlider, GameOptions, VideoOptions,
}

local function applyFontsForScale(font_scale)
	mock_font_scale = font_scale
	if _G.config and _G.config.settings then
		_G.config.settings.font_scale = font_scale
	end
	local f = makeFont(14)
	local fm = makeFont(14)
	local fb = makeFont(15)
	for _, cls in ipairs(FONT_CLASSES) do
		cls.font = f
		cls.font_h = f:lineSkip()
		cls.font_mono = fm
		cls.font_mono_w = fm:size("  ") - fm:size(" ")
		cls.font_mono_h = fm:lineSkip()
		cls.font_bold = fb
		cls.font_bold_h = fb:lineSkip()
	end
end

-- Mock game object supporting real dialog stack + saveSettings capture
local saved_settings = {}
local fbo_recreate_calls = 0
local layout_refresh_calls = 0
local hotkeys_resize_calls = 0
local map_tap_clear_calls = 0
local log_fade_arg = nil
local log_resize_calls = 0

local function resetGame(w, h, dp_scale, safe_area)
	mock_w = w or 800
	mock_h = h or 440
	mock_dp_scale = dp_scale or 1.0
	mock_safe = safe_area or { x = 0, y = 0, w = mock_w, h = mock_h }
	saved_settings = {}
	fbo_recreate_calls = 0
	layout_refresh_calls = 0
	hotkeys_resize_calls = 0
	map_tap_clear_calls = 0
	set_fps_calls = {}
	log_fade_arg = nil
	log_resize_calls = 0
	recorded_quads = {}
	TouchManager:reset()
	_G.game = {
		w = mock_w,
		h = mock_h,
		__mod_info = { short_name = "tome" },
		dialogs = {},
		always_target = true,
		player = { changed = false, updateMainShader = function() end },
		uiset = {
			dpad_visible = true,
			no_minimap = true,
			layout = { is_sidebar = false, layout_mode = "floating" },
			logdisplay = {
				resizeToLines = function() log_resize_calls = log_resize_calls + 1 end,
				enableFading = function(_, v) log_fade_arg = v end,
			},
			checkGameOption = function() return true end,
			applyMobileLayout = function() layout_refresh_calls = layout_refresh_calls + 1 end,
			resizeIconsHotkeysToolbar = function() hotkeys_resize_calls = hotkeys_resize_calls + 1 end,
			clearMapTapPreview = function() map_tap_clear_calls = map_tap_clear_calls + 1 end,
			resetJoystickState = function() end,
		},
		registerDialog = function(self, d)
			self.dialogs[#self.dialogs + 1] = d
			if d.reclampToSafeArea then d:reclampToSafeArea() end
			if d.mouse and d.mouse.setCurrent then d.mouse:setCurrent() end
			if d.on_register then d:on_register() end
		end,
		unregisterDialog = function(self, d)
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then
					table.remove(self.dialogs, i)
					if d.cleanup then d:cleanup() end
					if d.unload then d:unload() end
					break
				end
			end
			local top = self.dialogs[#self.dialogs]
			if top and top.mouse and top.mouse.setCurrent then top.mouse:setCurrent() end
		end,
		hasDialog = function(self, d)
			for i = 1, #self.dialogs do
				if self.dialogs[i] == d then return true end
			end
			return false
		end,
		saveSettings = function(_, name, data)
			saved_settings[name] = data
		end,
		createFBOs = function() fbo_recreate_calls = fbo_recreate_calls + 1 end,
		resizeIconsHotkeysToolbar = function() hotkeys_resize_calls = hotkeys_resize_calls + 1 end,
		createMapGridLines = function() end,
		setupWASD = function() end,
		setTacticalMode = function(self, m) self.always_target = m end,
		setGamma = function() end,
		updateMouseCursor = function() end,
		playSound = function() end,
		onTickEnd = function(_, fn) if fn then fn() end end,
	}
end

-- Real mouse click helper using Mouse:receiveMouse() on a dialog
local function clickDialog(dlg, gx, gy, button)
	button = button or "left"
	dlg.mouse:receiveMouse(button, gx, gy, true)
	dlg.mouse:receiveMouse(button, gx, gy, false)
end

-- Find a UI entry's screen-space center inside a dialog
local function uiCenter(dlg, widget)
	for i = 1, #dlg.uis do
		local u = dlg.uis[i]
		if u.ui == widget then
			return dlg.display_x + u.x + math.floor(widget.w / 2),
				dlg.display_y + u.y + math.floor(widget.h / 2)
		end
	end
	error("widget not found in dialog uis")
end

-- Find screen coordinates of a TreeList row (col_side = "left" or "right")
local function treeRowCoords(dlg, tl, row_idx, col_side)
	local ux, uy
	for i = 1, #dlg.uis do
		if dlg.uis[i].ui == tl then
			ux, uy = dlg.uis[i].x, dlg.uis[i].y
			break
		end
	end
	assert(ux and uy, "TreeList not found in dialog uis")
	local vis_row = row_idx - (tl.scroll or 1)
	local split_x = tl:getMobileSplitX() or math.floor(tl.w * 0.6)
	local lx = (col_side == "right") and (split_x + math.max(4, math.floor((tl.columns[2].width or 30) / 2)))
		or math.max(4, math.floor(split_x / 2))
	local ly = vis_row * tl.fh + math.floor(tl.fh / 2)
	return dlg.display_x + ux + lx, dlg.display_y + uy + ly
end

-- =========================================================================
-- 1. TreeList Opt-In mobile_split_col Contract Tests
-- =========================================================================
do
	applyFontsForScale(100)
	mock_mobile = true
	resetGame(800, 440, 1.0)

	local selects, uses = {}, {}
	local function makeTree()
		return {
			{
				name = "Category A", status = "",
				shown = false,
				nodes = {
					{ name = "Child 1", status = "off", fct = function(it) uses[#uses + 1] = it.name end },
				},
			},
			{ name = "Opt 1", status = "enabled", fct = function(it) uses[#uses + 1] = it.name end },
			{ name = "Opt 2", status = "disabled", fct = function(it) uses[#uses + 1] = it.name end },
			{ name = "Opt 3", status = "low", fct = function(it) uses[#uses + 1] = it.name end },
			{ name = "Opt 4", status = "high", fct = function(it) uses[#uses + 1] = it.name end },
			{ name = "Opt 5", status = "auto", fct = function(it) uses[#uses + 1] = it.name end },
		}
	end

	-- 1a. Opt-in disabled (default nil): legacy 1-tap behavior untouched
	selects, uses = {}, {}
	local tl_default = TreeList.new{
		width = 300, height = 160, scrollbar = true,
		columns = { { width = 62, display_prop = "name" }, { width = 38, display_prop = "status" } },
		tree = makeTree(),
		fct = function(it) uses[#uses + 1] = it.name end,
		select = function(it) selects[#selects + 1] = it.name end,
	}
	check(tl_default.mobile_split_col == nil, "TreeList default mobile_split_col is nil")
	check(tl_default:getMobileSplitX() == nil, "TreeList default getMobileSplitX() is nil")
	-- Tap left side of row 2 ("Opt 1"): legacy path fires fct immediately on 1st tap
	local y_row2 = tl_default.fh + math.floor(tl_default.fh / 2)
	tl_default.mouse:receiveMouse("left", 30, y_row2, true)
	tl_default.mouse:receiveMouse("left", 30, y_row2, false)
	check(#uses == 1 and uses[1] == "Opt 1", "TreeList default (no mobile_split_col) keeps legacy 1-tap anywhere")

	-- 1b. Desktop (isMobileUI() == false) even with mobile_split_col=2: 100% untouched
	mock_mobile = false
	selects, uses = {}, {}
	local tl_desk = TreeList.new{
		width = 300, height = 160, scrollbar = true, mobile_split_col = 2,
		columns = { { width = 62, display_prop = "name" }, { width = 38, display_prop = "status" } },
		tree = makeTree(),
		fct = function(it) uses[#uses + 1] = it.name end,
		select = function(it) selects[#selects + 1] = it.name end,
	}
	check(tl_desk:getMobileSplitX() == nil, "Desktop TreeList ignores mobile_split_col")
	recorded_quads = {}
	tl_desk:display(0, 0, 1)
	check(#recorded_quads == 0, "Desktop TreeList draws 0 split-column divider quads")
	local y_desk_row2 = tl_desk.fh + math.floor(tl_desk.fh / 2)
	tl_desk.mouse:receiveMouse("left", 30, y_desk_row2, true)
	tl_desk.mouse:receiveMouse("left", 30, y_desk_row2, false)
	check(#uses == 1 and uses[1] == "Opt 1", "Desktop TreeList 1-clicks left column immediately")

	-- 1c. Mobile with mobile_split_col=2 inside a real Dialog + TouchManager
	mock_mobile = true
	resetGame(800, 440, 1.0)
	selects, uses = {}, {}
	local dlg = Dialog.new("SplitTest", 400, 260)
	dlg.key:addBinds{ EXIT = function() game:unregisterDialog(dlg) end }
	local tl = TreeList.new{
		width = 360, height = 150, scrollbar = true, mobile_split_col = 2,
		columns = { { width = 62, display_prop = "name" }, { width = 38, display_prop = "status" } },
		tree = makeTree(),
		fct = function(it) uses[#uses + 1] = it.name end,
		select = function(it) selects[#selects + 1] = it.name end,
	}
	dlg:loadUI{ { left = 0, top = 0, ui = tl } }
	dlg:setFocus(tl)
	dlg:setupUI()
	game:registerDialog(dlg)

	local split_x = tl:getMobileSplitX()
	check(split_x ~= nil and math.abs(split_x - tl.columns[1].width) < 1,
		"Mobile split_x matches column 1 width (~62%)")

	-- Left-tap row 2 ("Opt 1"): selects & triggers select callback WITHOUT invoking fct
	selects, uses = {}, {}
	local lx2, ly2 = treeRowCoords(dlg, tl, 2, "left")
	clickDialog(dlg, lx2, ly2)
	check(tl.sel == 2 and #selects == 1 and selects[1] == "Opt 1",
		"Left-tap on leaf row selects item & triggers description preview")
	check(#uses == 0, "1st left-tap on leaf row does NOT invoke fct")

	-- Second left-tap on same armed row 2: invokes fct and disarms
	clickDialog(dlg, lx2, ly2)
	check(#uses == 1 and uses[1] == "Opt 1", "2nd left-tap on armed leaf row invokes fct")
	-- Third left-tap re-arms without double-firing
	clickDialog(dlg, lx2, ly2)
	check(#uses == 1, "3rd left-tap after firing re-arms instead of double-firing")

	-- Right-tap on row 3 ("Opt 2"): selects AND invokes fct in 1 SINGLE TAP!
	selects, uses = {}, {}
	local rx3, ry3 = treeRowCoords(dlg, tl, 3, "right")
	clickDialog(dlg, rx3, ry3)
	check(tl.sel == 3 and #selects == 1 and selects[1] == "Opt 2",
		"Right-tap on leaf row selects item & previews description")
	check(#uses == 1 and uses[1] == "Opt 2",
		"Right-tap on leaf row invokes fct immediately in 1 single tap")

	-- Horizontal touch drag via real TouchManager disarms 2nd-tap
	uses = {}
	local lx3, ly3 = treeRowCoords(dlg, tl, 3, "left")
	clickDialog(dlg, lx3, ly3) -- arm row 3
	check(#uses == 0, "Arm row 3 on left-tap before horizontal drag")
	TouchManager:setClock(function() return mock_time_ms end)
	TouchManager:onMouseHandlerChanged(dlg.mouse)
	mock_time_ms = 2000
	TouchManager:onTouch(dlg.mouse, 1, lx3, ly3, 0, 0, 1.0, false, false, 1, mock_time_ms)
	mock_time_ms = 2040
	TouchManager:onTouchMotion(dlg.mouse, 1, lx3 + 30, ly3, 30, 0, 1.0, 1, mock_time_ms) -- pure horizontal drag
	mock_time_ms = 2080
	TouchManager:onTouch(dlg.mouse, 1, lx3 + 30, ly3, 0, 0, 0.0, true, false, 1, mock_time_ms)
	clickDialog(dlg, lx3, ly3) -- should NOT fire because horizontal drag disarmed!
	check(#uses == 0, "Horizontal TouchManager drag disarms left-tap 2nd-tap")

	-- Vertical touch drag via real TouchManager disarms 2nd-tap (even if scroll clamps)
	mock_time_ms = 3000
	TouchManager:onTouch(dlg.mouse, 2, lx3, ly3, 0, 0, 1.0, false, false, 1, mock_time_ms)
	mock_time_ms = 3040
	TouchManager:onTouchMotion(dlg.mouse, 2, lx3, ly3 - 45, 0, -45, 1.0, 1, mock_time_ms)
	mock_time_ms = 3080
	TouchManager:onTouch(dlg.mouse, 2, lx3, ly3 - 45, 0, 0, 0.0, true, false, 1, mock_time_ms)
	-- Scroll back to top so row 3 is visible at original coords
	tl.scroll = 1
	clickDialog(dlg, lx3, ly3) -- re-arm (must NOT fire)
	check(#uses == 0, "Vertical TouchManager drag disarms left-tap 2nd-tap")

	-- Inertial scroll via real TouchManager:update() disarms 2nd-tap
	TouchManager:reset()
	TouchManager:setClock(function() return mock_time_ms end)
	TouchManager:onMouseHandlerChanged(dlg.mouse)
	tl.key:triggerVirtual("MOVE_DOWN") -- disarms and moves to 4
	tl.key:triggerVirtual("MOVE_UP") -- disarms and moves back to 3
	uses = {}
	clickDialog(dlg, lx3, ly3) -- arm row 3
	check(#uses == 0, "Re-armed row 3 before inertia test")
	-- Start a fast flick to trigger TouchManager inertia, then update
	mock_time_ms = 4000
	TouchManager:onTouch(dlg.mouse, 3, lx3, ly3, 0, 0, 1.0, false, false, 1, mock_time_ms)
	mock_time_ms = 4020
	TouchManager:onTouchMotion(dlg.mouse, 3, lx3, ly3 - 25, 0, -25, 1.0, 1, mock_time_ms)
	mock_time_ms = 4030
	TouchManager:onTouch(dlg.mouse, 3, lx3, ly3 - 25, 0, 0, 0.0, true, false, 1, mock_time_ms)
	-- Re-arm while inertia is active, then tick inertia
	tl._mobile_split_armed_item = tl.list[3]
	mock_time_ms = 4060
	TouchManager:update(mock_time_ms)
	check(tl._mobile_split_armed_item == nil, "TouchManager inertial scroll disarms armed item")
	TouchManager:reset()

	-- Wheel scroll disarms 2nd-tap
	tl.scroll = 1
	uses = {}
	clickDialog(dlg, lx3, ly3) -- arm row 3
	dlg.mouse:receiveMouse("wheeldown", lx3, ly3, true)
	dlg.mouse:receiveMouse("wheeldown", lx3, ly3, false)
	check(tl._mobile_split_armed_item == nil, "Wheel scroll disarms armed item")

	-- Keyboard move disarms 2nd-tap
	tl.scroll = 1
	clickDialog(dlg, lx3, ly3) -- arm row 3
	check(tl._mobile_split_armed_item ~= nil, "Armed before keyboard move")
	tl.key:triggerVirtual("MOVE_DOWN")
	check(tl._mobile_split_armed_item == nil, "Keyboard MOVE_DOWN disarms armed item")

	-- drawTree() and setList() disarm 2nd-tap
	tl.sel = 3
	clickDialog(dlg, lx3, ly3)
	check(tl._mobile_split_armed_item ~= nil, "Armed before drawTree")
	tl:drawTree()
	check(tl._mobile_split_armed_item == nil, "drawTree() disarms armed item")

	clickDialog(dlg, lx3, ly3)
	check(tl._mobile_split_armed_item ~= nil, "Armed before setList")
	tl:setList(makeTree())
	check(tl._mobile_split_armed_item == nil, "setList() disarms armed item")

	-- Expandable category row ("Category A" at row 1) expands & collapses in 1 tap ANYWHERE (left or right)
	tl.scroll = 1
	check(tl.list[1].nodes ~= nil and tl.list[1].shown == false, "Category A starts collapsed")
	local rx1, ry1 = treeRowCoords(dlg, tl, 1, "right")
	clickDialog(dlg, rx1, ry1)
	check(tl.list[1].shown == true and tl.list[2].name == "Child 1",
		"Expandable row expands in 1 tap on right column")
	local lx1, ly1 = treeRowCoords(dlg, tl, 1, "left")
	clickDialog(dlg, lx1, ly1)
	check(tl.list[1].shown == false and tl.list[2].name == "Opt 1",
		"Expandable row collapses in 1 tap on left column")

	-- R1-N2: Right-tap on already-previewed row consistently fires select before fct
	selects, uses = {}, {}
	local lx2b, ly2b = treeRowCoords(dlg, tl, 2, "left")
	clickDialog(dlg, lx2b, ly2b) -- preview row 2
	check(#selects == 1 and #uses == 0, "R1-N2: left-tap previews row 2")
	selects, uses = {}, {}
	local rx2b, ry2b = treeRowCoords(dlg, tl, 2, "right")
	clickDialog(dlg, rx2b, ry2b) -- right-tap already-previewed row 2
	check(#selects == 1 and selects[1] == "Opt 1" and #uses == 1 and uses[1] == "Opt 1",
		"R1-N2: right-tap on already-previewed row consistently fires select before fct")

	-- R1-M1 + R2-M1: Guard scrollbar column (359, 40) and blank bottom sliver (260, 149) in 360x150 fh=36 list
	tl.scroll = 1
	uses = {}
	selects = {}
	-- Arm row 2 first to verify scrollbar/sliver taps disarm it
	clickDialog(dlg, lx2b, ly2b)
	check(tl._mobile_split_armed_item ~= nil, "Armed before scrollbar/sliver tap test")
	local tl_ux, tl_uy
	for i = 1, #dlg.uis do
		if dlg.uis[i].ui == tl then tl_ux, tl_uy = dlg.uis[i].x, dlg.uis[i].y break end
	end
	check(tl.w == 360 and tl.h == 150 and tl.fh == 36 and tl.max_display == 4,
		("R1-M1 setup: 360x150 fh=36 max_display=4 (got %dx%d fh=%d md=%d)"):format(tl.w, tl.h, tl.fh, tl.max_display))
	-- Tap inside scrollbar column at local (359, 40)
	clickDialog(dlg, dlg.display_x + tl_ux + 359, dlg.display_y + tl_uy + 40)
	check(#uses == 0 and tl._mobile_split_armed_item == nil,
		"R1-M1: tapping scrollbar column (359, 40) causes 0 activations and disarms")
	-- Re-arm row 2, then tap blank bottom sliver at local (260, 149) (would index invisible row 5!)
	clickDialog(dlg, lx2b, ly2b)
	check(tl._mobile_split_armed_item ~= nil, "Re-armed before bottom sliver tap")
	clickDialog(dlg, dlg.display_x + tl_ux + 260, dlg.display_y + tl_uy + 149)
	check(#uses == 0 and tl._mobile_split_armed_item == nil,
		"R1-M1/R2-M1: tapping blank bottom sliver (260, 149) causes 0 activations and disarms")

	-- R1-N1: setList() clamps self.scroll when replacing a scrolled 6-row list with 1 item
	tl.scroll = 3
	uses = {}
	tl:setList({ { name = "Only Item", status = "on", fct = function(it) uses[#uses + 1] = it.name end } })
	check(tl.scroll == 1, "R1-N1: setList() clamps scroll from 3 back to 1 for 1-item list")
	check(tl.scrollbar == nil or tl.scrollbar.pos == 0, "R1-N1: setList() resets scrollbar.pos to 0")
	local rx_only, ry_only = treeRowCoords(dlg, tl, 1, "right")
	clickDialog(dlg, rx_only, ry_only)
	check(#uses == 1 and uses[1] == "Only Item", "R1-N1: row 1 is visible and tappable after setList() scroll clamp")

	-- Tapping empty blank space below last row does NOT invoke fct on last row
	uses = {}
	local rx_blank, ry_blank = treeRowCoords(dlg, tl, 3, "right")
	clickDialog(dlg, rx_blank, ry_blank)
	check(#uses == 0, "Tapping blank space below last row does not invoke fct")

	-- Row selection also draws quads. Identify both split cues independently.
	local function checkSplitCues(tree, expected)
		recorded_quads = {}
		tree:display(0, 0, 1)
		local x, w = tree.columns[1].width, tree.columns[2].width
		local dividers, pills = 0, 0
		for _, q in ipairs(recorded_quads) do
			if q.h == tree.fh-4 and (q.y-2)%tree.fh == 0 then
				if q.x == x and q.w == 1 and q.a == 70 then dividers = dividers+1 end
				if q.x == x+1 and q.w == w-2 and (q.a == 42 or q.a == 22) then pills = pills+1 end
			end
		end
		check(dividers == expected, "Mobile TreeList split divider count: "..expected)
		check(pills == expected, "Mobile TreeList split pill count: "..expected)
	end
	checkSplitCues(tl, 1)
	checkSplitCues(tl_default, 0)

	game:unregisterDialog(dlg)
end

-- =========================================================================
-- 2. GameOptions: Split Column, >=4-Choice listPopup, 8 Bounded Numeric Sliders,
--    Offline Android Scope, Close Button, Desktop Parity
-- =========================================================================
do
	applyFontsForScale(100)
	mock_mobile = true
	mock_android = true
	mock_offline = true
	mock_zh = false
	resetSettings()
	resetGame(800, 440, 1.0)

	local go = GameOptions.new()
	check(go.key and go.key.virtuals and go.key.virtuals["EXIT"] ~= nil,
		"GameOptions binds EXIT before setupUI/registerDialog")
	local pre_w, pre_h, pre_x, pre_y = go.w, go.h, go.display_x, go.display_y
	game:registerDialog(go)
	check(go.w == pre_w and go.h == pre_h and go.display_x == pre_x and go.display_y == pre_y,
		"GameOptions reclampToSafeArea() is idempotent (no shrink/overflow after registerDialog)")
	check(go.c_list.mobile_split_col == 2, "GameOptions mobile enables TreeList mobile_split_col = 2")
	check(go._mobile_desc_list == true and go.c_desc.switchItem ~= nil,
		"GameOptions mobile uses scrollable TextzoneList for c_desc")
	check(go.b_close ~= nil and go.b_close.glow == nil,
		"GameOptions mobile adds explicit Close button with non-boolean glow")

	-- Offline Android hides Online tab & redirects switchTo("online")
	local has_online = false
	for _, t in ipairs(go.c_tabs.tabs) do
		if t.kind == "online" then has_online = true end
	end
	check(not has_online, "GameOptions offline Android hides Online tab")
	go:switchTo("online")
	check(go.current_tab == "ui", "GameOptions offline Android redirects switchTo('online') to ui")

	-- R2-M1: Tapping bottom sliver on GameOptions UI tab at 800x440 causes 0 activations
	do
		local sliver_h = go.c_list.h - (go.c_list.max_display * go.c_list.fh)
		if sliver_h > 0 then
			local pre_dialogs = #game.dialogs
			local pre_sel = go.c_list.sel
			local go_lx, go_ly = go.uis[2].x, go.uis[2].y
			local split_x = go.c_list:getMobileSplitX()
			clickDialog(go, go.display_x + go_lx + split_x + 10, go.display_y + go_ly + go.c_list.h - 1)
			check(#game.dialogs == pre_dialogs and go.c_list.sel == pre_sel,
				"R2-M1: GameOptions UI tab bottom sliver tap causes 0 activations")
		end
	end

	-- 2a. Split column on UI tab via real Mouse:receiveMouse(): left-tap previews, right-tap toggles in 1 tap
	local twitch_idx
	for i, it in ipairs(go.list) do
		if it.name:toString():find("Twitch creatures", 1, true) then twitch_idx = i break end
	end
	check(twitch_idx ~= nil, "Found Twitch creatures option on UI tab")
	local orig_twitch = config.settings.tome.twitch_move
	local lx_t, ly_t = treeRowCoords(go, go.c_list, twitch_idx, "left")
	clickDialog(go, lx_t, ly_t)
	check(config.settings.tome.twitch_move == orig_twitch,
		"GameOptions left-tap previews description without toggling setting")
	check(go.c_desc.cur_item == go.list[twitch_idx],
		"GameOptions left-tap updates TextzoneList c_desc to tapped item")
	local rx_t, ry_t = treeRowCoords(go, go.c_list, twitch_idx, "right")
	clickDialog(go, rx_t, ry_t)
	check(config.settings.tome.twitch_move == (not orig_twitch),
		"GameOptions right-tap toggles setting immediately in 1 single tap")
	check(saved_settings["tome.twitch_move"] ~= nil,
		"GameOptions right-tap persists setting via game:saveSettings")

	-- 2b. All 8 bounded numeric options open GetQuantitySlider with exact bounds & disabled 0/100 semantics
	local function testNumericOption(tab_kind, name_substr, expected_min, expected_max, test_val, setting_key)
		go:switchTo(tab_kind)
		local idx
		for i, it in ipairs(go.list) do
			if it.name:toString():find(name_substr, 1, true) then idx = i break end
		end
		check(idx ~= nil, "Numeric option present: " .. name_substr)
		if not idx then return end
		go.c_list.scroll = math.max(1, idx)
		saved_settings = {}
		local rx, ry = treeRowCoords(go, go.c_list, idx, "right")
		clickDialog(go, rx, ry)
		local top = game.dialogs[#game.dialogs]
		check(top ~= nil and top ~= go and top.c_box ~= nil and top.c_box.min == expected_min and top.c_box.max == expected_max,
			("Mobile numeric '%s' opens GetQuantitySlider with exact bounds [%d, %d] (got [%s, %s])"):format(
				name_substr, expected_min, expected_max,
				tostring(top and top.c_box and top.c_box.min), tostring(top and top.c_box and top.c_box.max)))
		if top and top ~= go then
			top.c_box.value = test_val
			top:okclick()
			check(config.settings.tome[setting_key] == test_val,
				("Numeric '%s' applied exact value %d"):format(name_substr, test_val))
			check(saved_settings["tome." .. setting_key] ~= nil
				and saved_settings["tome." .. setting_key]:find("= " .. tostring(test_val), 1, true) ~= nil,
				("Numeric '%s' persisted exact value %d"):format(name_substr, test_val))
		end
	end

	testNumericOption("ui", "Smooth creatures movement", 0, 60, 0, "smooth_move") -- 0 = instantaneous
	testNumericOption("ui", "Log lines", 5, 50, 25, "log_lines")
	check(log_resize_calls == 1, "Log lines updates logdisplay.resizeToLines()")
	testNumericOption("ui", "Log fade time", 0, 20, 0, "log_fade") -- 0 = never fade
	check(log_fade_arg == 0, "Log fade time preserves disabled 0")
	testNumericOption("ui", "Duration of flying text", 1, 100, 35, "flyers_fade_time")
	testNumericOption("ui", "Icons hotkey toolbar rows", 1, 4, 3, "hotkey_icons_rows")
	testNumericOption("ui", "Icons hotkey toolbar icon size", 32, 64, 56, "hotkey_icons_size")
	testNumericOption("gameplay", "Scroll distance", 1, 50, 12, "scroll_dist")
	testNumericOption("gameplay", "Life Lost Warning", 1, 100, 100, "life_lost_warning") -- 100 = disabled
	testNumericOption("gameplay", "Life Lost Warning", 1, 100, 35, "life_lost_warning")

	-- 2c. Tab switch via real Mouse:receiveMouse() to Mobile tab
	local mob_tab_ui
	for i, tu in ipairs(go.c_tabs.uis) do
		if go.c_tabs.tabs[i].kind == "mobile" then mob_tab_ui = tu break end
	end
	check(mob_tab_ui ~= nil, "Found Mobile tab UI entry in c_tabs")
	local tab_gx = go.display_x + go.uis[1].x + mob_tab_ui.x + math.floor(mob_tab_ui.ui.w / 2)
	local tab_gy = go.display_y + go.uis[1].y + mob_tab_ui.y + math.floor(mob_tab_ui.ui.h / 2)
	clickDialog(go, tab_gx, tab_gy)
	check(go.current_tab == "mobile", "Clicking Mobile tab via Mouse:receiveMouse() switches tab")
	check(go.c_list.mobile_split_col == 2 and go.c_desc.cur_item == go.list[1],
		"Tab switch keeps mobile_split_col=2 and updates TextzoneList c_desc to item 1")
	local function findMobileIdx(id)
		for i, it in ipairs(go.list) do
			if it.id == id then return i, it end
		end
	end

	-- 3-choice option (mobile_hud_scale) stays 1-tap toggle (no listPopup)
	local hs_idx = findMobileIdx("mobile_hud_scale")
	go.c_list.scroll = hs_idx
	local rx_hs, ry_hs = treeRowCoords(go, go.c_list, hs_idx, "right")
	clickDialog(go, rx_hs, ry_hs)
	check(game.dialogs[#game.dialogs] == go and config.settings.mobile_hud_scale == 1.12,
		"3-choice mobile_hud_scale toggles directly in 1 tap (no listPopup)")

	-- 6-choice option (mobile_hotbar_layout) opens listPopup; Cancel leaves unchanged; Pick applies exact value
	local hl_idx = findMobileIdx("mobile_hotbar_layout")
	go.c_list.scroll = hl_idx
	saved_settings = {}
	local rx_hl, ry_hl = treeRowCoords(go, go.c_list, hl_idx, "right")
	clickDialog(go, rx_hl, ry_hl)
	local lp = game.dialogs[#game.dialogs]
	check(lp ~= go and lp.c_list ~= nil and #lp.c_list.list == 6,
		"6-choice mobile_hotbar_layout opens Dialog:listPopup with 6 choices")
	lp.key:triggerVirtual("EXIT") -- cancel
	check(game.dialogs[#game.dialogs] == go and config.settings.mobile_hotbar_layout == "standard" and saved_settings.mobile_settings == nil,
		"Cancelling mobile_hotbar_layout listPopup leaves setting untouched")
	clickDialog(go, rx_hl, ry_hl)
	lp = game.dialogs[#game.dialogs]
	lp.c_list.sel = 4 -- "max"
	lp.key:triggerVirtual("ACCEPT")
	check(config.settings.mobile_hotbar_layout == "max",
		"Picking 'max' from mobile_hotbar_layout listPopup jumps directly without cycling")
	check(saved_settings.mobile_settings and saved_settings.mobile_settings:find('mobile_hotbar_layout = "max"', 1, true) ~= nil,
		"mobile_hotbar_layout listPopup persists choice")

	-- 5-choice option (mobile_autofight_hp) opens listPopup with Off (0) + 40/50/60/75
	local af_idx = findMobileIdx("mobile_autofight_hp")
	go.c_list.scroll = af_idx
	local rx_af, ry_af = treeRowCoords(go, go.c_list, af_idx, "right")
	clickDialog(go, rx_af, ry_af)
	lp = game.dialogs[#game.dialogs]
	check(lp ~= go and lp.c_list ~= nil and #lp.c_list.list == 5,
		"5-choice mobile_autofight_hp opens Dialog:listPopup with 5 choices")
	lp.c_list.sel = 1 -- 0 (Off)
	lp.key:triggerVirtual("ACCEPT")
	check(config.settings.mobile_autofight_hp == 0,
		"Picking Off (0) in mobile_autofight_hp listPopup preserves disabled 0 semantics")

	-- 4-choice option (mobile_map_tap_mode) opens listPopup
	local mt_idx = findMobileIdx("mobile_map_tap_mode")
	go.c_list.scroll = mt_idx
	local rx_mt, ry_mt = treeRowCoords(go, go.c_list, mt_idx, "right")
	clickDialog(go, rx_mt, ry_mt)
	lp = game.dialogs[#game.dialogs]
	check(lp ~= go and lp.c_list ~= nil and #lp.c_list.list == 4,
		"4-choice mobile_map_tap_mode opens Dialog:listPopup with 4 choices")
	lp.c_list.sel = 3 -- "direct"
	lp.key:triggerVirtual("ACCEPT")
	check(config.settings.mobile_map_tap_mode == "direct" and map_tap_clear_calls >= 1,
		"Picking 'direct' in mobile_map_tap_mode applies setting and clears preview")

	-- 8-choice option (screen_zoom) opens listPopup & refreshes live readout
	local sz_idx, sz_item = findMobileIdx("screen_zoom")
	go.c_list.scroll = sz_idx
	local rx_sz, ry_sz = treeRowCoords(go, go.c_list, sz_idx, "right")
	clickDialog(go, rx_sz, ry_sz)
	lp = game.dialogs[#game.dialogs]
	check(lp ~= go and lp.c_list ~= nil and #lp.c_list.list == 8,
		"8-choice screen_zoom opens Dialog:listPopup with 8 choices")
	lp.c_list.sel = 6 -- 1.60
	lp.key:triggerVirtual("ACCEPT")
	check(config._pending_screen_zoom_user_set == true and math.abs(config._pending_screen_zoom - 1.60) < 0.001,
		"Picking 1.60 in screen_zoom listPopup updates pending zoom directly")
	check(sz_item.status() == "1.60", "screen_zoom status reflects 1.60")
	check(sz_item.zone.text:toString():find("1.60", 1, true) ~= nil and go.c_desc.cur_item == sz_item,
		"screen_zoom listPopup refreshes live canvas readout in zone and c_desc")

	-- R2-M2: Changing mobile_hud_layout while screen_zoom is NOT selected invalidates TextzoneList cache
	do
		local hl_mode_idx = findMobileIdx("mobile_hud_layout")
		check(hl_mode_idx ~= nil, "R2-M2: found mobile_hud_layout item")
		-- Set to sidebar first and preview screen_zoom so TextzoneList caches "Expected: Sidebar"
		config.settings.mobile_hud_layout = "sidebar"
		sz_item.zone.text = GameOptions.formatScreenZoomDescription():toTString()
		go.c_desc.items[sz_item] = nil
		go.c_desc.cur_item = 0
		go.c_list.scroll = sz_idx
		local lx_sz, ly_sz = treeRowCoords(go, go.c_list, sz_idx, "left")
		clickDialog(go, lx_sz, ly_sz)
		local function cdescText(tzl)
			local parts = {}
			for i = 1, #(tzl.list or {}) do parts[#parts + 1] = tzl.list[i]._text or "" end
			return table.concat(parts, "")
		end
		check(cdescText(go.c_desc):find("Expected: Sidebar", 1, true) ~= nil
			and cdescText(go.c_desc):find("Expected: Floating", 1, true) == nil,
			"R2-M2: initial screen_zoom preview caches Expected: Sidebar")
		-- Now right-tap mobile_hud_layout (sidebar -> floating) while screen_zoom is NOT cur_item
		go.c_list.scroll = hl_mode_idx
		local rx_hlm, ry_hlm = treeRowCoords(go, go.c_list, hl_mode_idx, "right")
		clickDialog(go, rx_hlm, ry_hlm)
		check(config.settings.mobile_hud_layout == "floating", "R2-M2: mobile_hud_layout switched to floating")
		check(go.c_desc.items[sz_item] == nil, "R2-M2: refreshScreenZoomDesc invalidated stale c_desc cache for screen_zoom")
		-- Left-tap screen_zoom again -> must render fresh "Expected: Floating"
		go.c_list.scroll = sz_idx
		local lx_sz2, ly_sz2 = treeRowCoords(go, go.c_list, sz_idx, "left")
		clickDialog(go, lx_sz2, ly_sz2)
		check(cdescText(go.c_desc):find("Expected: Floating", 1, true) ~= nil
			and cdescText(go.c_desc):find("Expected: Sidebar", 1, true) == nil,
			"R2-M2: revisiting screen_zoom renders fresh Expected: Floating instead of stale Sidebar")
	end

	-- 4-choice option (mobile_map_quality) opens listPopup & recreates FBOs
	local mq_idx = findMobileIdx("mobile_map_quality")
	go.c_list.scroll = mq_idx
	local rx_mq, ry_mq = treeRowCoords(go, go.c_list, mq_idx, "right")
	clickDialog(go, rx_mq, ry_mq)
	lp = game.dialogs[#game.dialogs]
	check(lp ~= go and lp.c_list ~= nil and #lp.c_list.list == 4,
		"4-choice mobile_map_quality opens Dialog:listPopup with 4 choices")
	lp.c_list.sel = 3 -- "performance"
	lp.key:triggerVirtual("ACCEPT")
	check(config.settings.tome.mobile_map_quality == "performance" and fbo_recreate_calls >= 1,
		"Picking 'performance' in mobile_map_quality updates setting and recreates FBOs")

	-- 2d. Clickable Close button via real Mouse:receiveMouse() unregisters GameOptions
	local cx, cy = uiCenter(go, go.b_close)
	clickDialog(go, cx, cy)
	check(not game:hasDialog(go), "Clicking GameOptions Close button via real Mouse:receiveMouse() closes dialog")

	-- Browser touch mode has local saves and no Android vibration API.
	mock_android = false
	mock_offline = false
	util.isBrowser = function() return true end
	util.isOfflineBuild = function() return true end
	local web = GameOptions.new("mobile")
	local browser_rows = {}
	for _, item in ipairs(web.list) do
		if item.id then browser_rows[item.id] = true end
	end
	check(browser_rows.mobile_hotbar_layout and not browser_rows.mobile_haptics,
		"Browser shows the hotbar grid setting without an ineffective vibration switch")
	for _, tab in ipairs(web.c_tabs.tabs) do
		check(tab.kind ~= "online", "Browser omits the online tab without Android unlocks")
	end
	util.isBrowser = nil
	util.isOfflineBuild = util.isMobileOffline

	-- 2e. Desktop GameOptions 100% untouched
	mock_mobile = false
	mock_android = false
	mock_offline = false
	resetSettings()
	resetGame(1280, 800, 1.0)
	local go_d = GameOptions.new()
	game:registerDialog(go_d)
	check(go_d.b_close == nil, "Desktop GameOptions has no mobile Close button")
	check(go_d.c_list.mobile_split_col == nil, "Desktop GameOptions does not enable mobile_split_col")
	check(go_d._mobile_desc_list == false, "Desktop GameOptions keeps Textzone c_desc")
	local has_online_d, has_mobile_d = false, false
	for _, t in ipairs(go_d.c_tabs.tabs) do
		if t.kind == "online" then has_online_d = true end
		if t.kind == "mobile" then has_mobile_d = true end
	end
	check(has_online_d and not has_mobile_d, "Desktop GameOptions keeps Online tab and hides Mobile tab")
	-- Desktop numeric option opens GetQuantity (not GetQuantitySlider)
	local sm_idx
	for i, it in ipairs(go_d.list) do
		if it.name:toString():find("Smooth creatures", 1, true) then sm_idx = i break end
	end
	go_d.list[sm_idx].fct(go_d.list[sm_idx])
	local top_d = game.dialogs[#game.dialogs]
	check(top_d ~= go_d and top_d.c_box ~= nil and top_d.c_box.number ~= nil and top_d.c_box.nbox == nil,
		"Desktop GameOptions numeric option still opens GetQuantity (not GetQuantitySlider)")
	game:unregisterDialog(top_d)
	-- R1-N3: Desktop switchTo("gameplay") preserves exact parent focus behavior (does not force c_list focused)
	go_d:switchTo("gameplay")
	check(go_d.c_list.focused ~= true,
		"R1-N3: Desktop GameOptions switchTo() preserves parent focus behavior")
	game:unregisterDialog(go_d)
end

-- Hotbar presets are display preferences, independent of binding capacity.
do
	local function option(go, id)
		for _, it in ipairs(go.list) do
			if it.id == id then return it end
		end
		error("missing option "..id)
	end
	local function saved()
		local settings = {}
		setfenv(assert(loadstring(assert(saved_settings.mobile_settings))), settings)()
		return settings
	end
	local function label(en, zh) return mock_zh and zh or en end
	local keys = {"standard", "large", "xlarge", "max", "compact", "dense"}
	local function picker(go, row)
		row.fct(row, 1, "left")
		local popup = game.dialogs[#game.dialogs]
		assert(popup ~= go and popup.c_list)
		return popup, popup.c_list.list
	end
	mock_mobile, mock_android, mock_offline = true, true, true
	for _, zh in ipairs{false, true} do
		mock_zh = zh
		for _, sidebar in ipairs{false, true} do
			resetSettings()
			resetGame(800, 440, 1)
			local hand = sidebar and "left" or "right"
			local pages = zh and 10 or 8
			config.settings.mobile_hud_handedness = hand
			config.settings.mobile_hotkey_pages = pages
			game.uiset.layout.is_sidebar = sidebar
			local go = GameOptions.new("mobile")
			game:registerDialog(go)
			local row = option(go, "mobile_hotbar_layout")
			local popup, items = picker(go, row)
			local names = {label("Standard", "标准"), label("Large", "大格数"), label("XL", "超大"),
				label("Grid 24", "24 格"), label("Compact", "紧凑"), label("Dense", "密集")}
			local grids = sidebar and {"3x4","4x4","4x5","4x6","5x6","6x6"} or {"2x6","2x8","3x6","3x8","3x10","3x12"}
			local counts = {12, 16, sidebar and 20 or 18, 24, 30, 36}
			for i, key in ipairs(keys) do
				local it = items[i]
				check(it and it.value == key and it.name:find(names[i], 1, true)
					and it.name:find(grids[i], 1, true) and it.name:find(tostring(counts[i]), 1, true),
					"Localized hotbar choice, grid and count: "..key)
			end
			popup.key:triggerVirtual("EXIT")
			check(row.zone.text:toString():find(label("smaller", "更小"), 1, true), "Smaller touch targets explained")
			for i = 2, 7 do
				row.fct(row)
				local expected = keys[i] or "standard"
				check(config.settings.mobile_hotbar_layout == expected and saved().mobile_hotbar_layout == expected,
					"Legacy hotbar cycle and persistence: "..expected)
			end
			for i = 5, 6 do
				local key = keys[i]
				local before, resized = layout_refresh_calls, hotkeys_resize_calls
				popup = picker(go, row)
				popup.c_list.sel = i
				popup.key:triggerVirtual("ACCEPT")
				check(config.settings.mobile_hotbar_layout == key and saved().mobile_hotbar_layout == key
					and layout_refresh_calls == before + 1 and hotkeys_resize_calls == resized + 1,
					"Direct selection saves and refreshes "..key)
				local hk = {preset=key, rows=4, cols=6}
				game.uiset.layout.hotkeys = hk
				check(row.status() == counts[i].."→24", "Show requested and effective slots for "..key)
				hk.preset = "max"
				check(row.status() == names[i].." "..counts[i], "Ignore stale geometry for "..key)
				hk.preset, hk.rows, hk.cols = key, 3, counts[i]/3
				check(row.status() == names[i].." "..counts[i], "Full-size status for "..key)
				local scale = option(go, "mobile_hud_scale")
				scale.fct(scale)
				local restored = saved()
				check(restored.mobile_hotbar_layout == key and restored.mobile_hotkey_pages == pages
					and restored.mobile_hud_handedness == hand, "Independent HUD setting preserves hotbar, pages and side")
				game:unregisterDialog(go)
				resetSettings()
				for k, v in pairs(restored) do config.settings[k] = v end
				resetGame(800, 440, 1)
				game.uiset.layout.is_sidebar = sidebar
				go = GameOptions.new("mobile")
				game:registerDialog(go)
				row = option(go, "mobile_hotbar_layout")
				popup, items = picker(go, row)
				check(items[i] and items[i].name:find(label("(Current)", "（当前）"), 1, true), "Restored current choice "..key)
				popup.key:triggerVirtual("EXIT")
				check(config.settings.mobile_hotbar_layout == key and not saved_settings.mobile_settings,
					"Cancel preserves restored choice "..key)
			end
			local reset = option(go, "mobile_reset_defaults")
			reset.fct(reset)
			game.dialogs[#game.dialogs].uis[3].ui.fct()
			check(config.settings.mobile_hotbar_layout == "dense" and not saved_settings.mobile_settings, "Cancel reset")
			reset.fct(reset)
			game.dialogs[#game.dialogs].uis[2].ui.fct()
			check(saved().mobile_hotbar_layout == "standard" and saved().mobile_hotkey_pages == 7
				and config.settings.mobile_hotbar_layout == "standard", "Default hotbar and page count restored")
			config.settings.mobile_hotbar_layout = "unknown"
			local scale = option(go, "mobile_hud_scale")
			scale.fct(scale)
			check(saved().mobile_hotbar_layout == "standard", "Unknown layout safely serializes as standard")
			game:unregisterDialog(go)
		end
	end
	mock_zh, mock_mobile, mock_android, mock_offline = false, false, false, false
	resetSettings()
	config.settings.mobile_hotbar_layout = "dense"
	resetGame(1280, 800, 1)
	local desktop = GameOptions.new()
	desktop:switchTo("mobile")
	check(desktop.current_tab == "ui" and not desktop._mobile_list_picker_enabled
		and config.settings.mobile_hotbar_layout == "dense" and not saved_settings.mobile_settings,
		"Desktop ignores mobile hotbar options without overwriting them")
end

-- =========================================================================
-- 3. VideoOptions: Split Column, Full Font Scale 50-300%, FBO/Shaders Confirm,
--    Close Button, Desktop Parity
-- =========================================================================
do
	applyFontsForScale(100)
	mock_mobile = true
	mock_android = true
	mock_offline = true
	mock_zh = false
	resetSettings()
	resetGame(800, 440, 1.0)

	local vo = VideoOptions.new()
	check(vo.key and vo.key.virtuals and vo.key.virtuals["EXIT"] ~= nil,
		"VideoOptions binds EXIT before setupUI/registerDialog")
	local pre_w, pre_h, pre_x, pre_y = vo.w, vo.h, vo.display_x, vo.display_y
	game:registerDialog(vo)
	check(vo.w == pre_w and vo.h == pre_h and vo.display_x == pre_x and vo.display_y == pre_y,
		"VideoOptions reclampToSafeArea() is idempotent")
	check(vo.c_list.mobile_split_col == 2, "VideoOptions mobile enables TreeList mobile_split_col = 2")
	check(vo._mobile_desc_list == true and vo.c_desc.switchItem ~= nil,
		"VideoOptions mobile uses scrollable TextzoneList for c_desc")
	check(vo.b_close ~= nil and vo.b_close.glow == nil,
		"VideoOptions mobile adds explicit Close button with non-boolean glow")

	local function findVideoIdx(substr)
		for i, it in ipairs(vo.list) do
			if it.name:toString():find(substr, 1, true) then return i, it end
		end
	end

	-- 3a. Left-tap previews description without toggling; right-tap toggles 1-tap
	local adv_idx = findVideoIdx("OpenGL Shaders: Advanced")
	check(adv_idx ~= nil, "Found OpenGL Shaders: Advanced in VideoOptions")
	vo.c_list.scroll = adv_idx
	local orig_adv = config.settings.shaders_kind_adv
	local lx_a, ly_a = treeRowCoords(vo, vo.c_list, adv_idx, "left")
	clickDialog(vo, lx_a, ly_a)
	check(config.settings.shaders_kind_adv == orig_adv and vo.c_desc.cur_item == vo.list[adv_idx],
		"VideoOptions left-tap previews description without toggling")
	local rx_a, ry_a = treeRowCoords(vo, vo.c_list, adv_idx, "right")
	clickDialog(vo, rx_a, ry_a)
	check(config.settings.shaders_kind_adv == (not orig_adv),
		"VideoOptions right-tap toggles regular shader flag in 1 single tap")

	-- 3b. Font Scale preserves FULL 50-300% range (never narrowed/capped)
	local fs_idx, fs_item = findVideoIdx("Font Scale")
	check(fs_idx ~= nil, "Found Font Scale in VideoOptions")
	vo.c_list.scroll = fs_idx
	local rx_fs, ry_fs = treeRowCoords(vo, vo.c_list, fs_idx, "right")
	clickDialog(vo, rx_fs, ry_fs)
	local fs_dlg = game.dialogs[#game.dialogs]
	check(fs_dlg ~= vo and fs_dlg.c_box ~= nil and fs_dlg.c_box.min == 50 and fs_dlg.c_box.max == 300,
		"VideoOptions preserves FULL Font Scale 50-300% range")
	fs_dlg.c_box.value = 300
	fs_dlg:okclick()
	check(config.settings.font_scale == 300 and fs_item.status(fs_item) == "300%"
		and saved_settings.font_scale == "font_scale = 300\n",
		"VideoOptions Font Scale accepts and persists upper bound 300%")
	clickDialog(vo, rx_fs, ry_fs)
	fs_dlg = game.dialogs[#game.dialogs]
	fs_dlg.c_box.value = 50
	fs_dlg:okclick()
	check(config.settings.font_scale == 50 and fs_item.status(fs_item) == "50%"
		and saved_settings.font_scale == "font_scale = 50\n",
		"VideoOptions Font Scale accepts and persists lower bound 50%")

	-- 3c. FBO disable confirmation: Cancel leaves untouched, Confirm disables, Re-enable is 1-tap
	local fbo_idx, fbo_item = findVideoIdx("Framebuffers")
	check(fbo_idx ~= nil, "Found Framebuffers in VideoOptions")
	vo.c_list.scroll = fbo_idx
	config.settings.fbo_active = true
	saved_settings = {}
	local rx_fbo, ry_fbo = treeRowCoords(vo, vo.c_list, fbo_idx, "right")
	clickDialog(vo, rx_fbo, ry_fbo)
	local yn = game.dialogs[#game.dialogs]
	check(yn ~= vo and #yn.uis == 3, "Disabling FBO on mobile opens Dialog:yesnoPopup warning")
	-- Click Cancel button (uis[3].ui) via real Mouse:receiveMouse()
	local no_x, no_y = uiCenter(yn, yn.uis[3].ui)
	clickDialog(yn, no_x, no_y)
	check(game.dialogs[#game.dialogs] == vo and config.settings.fbo_active == true and saved_settings.fbo_active == nil,
		"Cancelling FBO disable warning leaves fbo_active=true and unsaved")
	-- Trigger again and click Confirm button (uis[2].ui) via real Mouse:receiveMouse()
	clickDialog(vo, rx_fbo, ry_fbo)
	yn = game.dialogs[#game.dialogs]
	local yes_x, yes_y = uiCenter(yn, yn.uis[2].ui)
	clickDialog(yn, yes_x, yes_y)
	check(game.dialogs[#game.dialogs] == vo and config.settings.fbo_active == false
		and saved_settings.fbo_active == "fbo_active = false\n",
		"Confirming FBO disable warning sets fbo_active=false and saves setting")
	-- Re-enabling FBO is 1-tap without warning popup
	saved_settings = {}
	clickDialog(vo, rx_fbo, ry_fbo)
	check(game.dialogs[#game.dialogs] == vo and config.settings.fbo_active == true
		and saved_settings.fbo_active == "fbo_active = true\n",
		"Re-enabling FBO on mobile applies in 1 tap without popup")

	-- 3d. Shaders disable confirmation: Cancel leaves untouched, Confirm disables, Re-enable is 1-tap
	local sh_idx = findVideoIdx("OpenGL Shaders#")
	check(sh_idx ~= nil, "Found OpenGL Shaders in VideoOptions")
	vo.c_list.scroll = sh_idx
	config.settings.shaders_active = true
	saved_settings = {}
	local rx_sh, ry_sh = treeRowCoords(vo, vo.c_list, sh_idx, "right")
	clickDialog(vo, rx_sh, ry_sh)
	yn = game.dialogs[#game.dialogs]
	check(yn ~= vo and #yn.uis == 3, "Disabling Shaders on mobile opens Dialog:yesnoPopup warning")
	local sno_x, sno_y = uiCenter(yn, yn.uis[3].ui)
	clickDialog(yn, sno_x, sno_y)
	check(game.dialogs[#game.dialogs] == vo and config.settings.shaders_active == true and saved_settings.shaders_active == nil,
		"Cancelling Shaders disable warning leaves shaders_active=true and unsaved")
	clickDialog(vo, rx_sh, ry_sh)
	yn = game.dialogs[#game.dialogs]
	local syes_x, syes_y = uiCenter(yn, yn.uis[2].ui)
	clickDialog(yn, syes_x, syes_y)
	check(game.dialogs[#game.dialogs] == vo and config.settings.shaders_active == false
		and saved_settings.shaders_active == "shaders_active = false\n",
		"Confirming Shaders disable warning sets shaders_active=false and saves setting")
	saved_settings = {}
	clickDialog(vo, rx_sh, ry_sh)
	check(game.dialogs[#game.dialogs] == vo and config.settings.shaders_active == true
		and saved_settings.shaders_active == "shaders_active = true\n",
		"Re-enabling Shaders on mobile applies in 1 tap without popup")

	-- 3e. Clickable Close button via real Mouse:receiveMouse() unregisters VideoOptions
	local vcx, vcy = uiCenter(vo, vo.b_close)
	clickDialog(vo, vcx, vcy)
	check(not game:hasDialog(vo), "Clicking VideoOptions Close button closes dialog")

	-- 3f. Desktop VideoOptions 100% untouched
	mock_mobile = false
	mock_android = false
	mock_offline = false
	resetSettings()
	resetGame(1280, 800, 1.0)
	local vo_d = VideoOptions.new()
	game:registerDialog(vo_d)
	check(vo_d.b_close == nil, "Desktop VideoOptions has no mobile Close button")
	check(vo_d.c_list.mobile_split_col == nil, "Desktop VideoOptions does not enable mobile_split_col")
	check(vo_d._mobile_desc_list == false, "Desktop VideoOptions keeps Textzone c_desc")
	local desk_fbo, desk_sh, desk_fs, desk_res
	for _, it in ipairs(vo_d.list) do
		local nm = it.name:toString():removeColorCodes()
		if nm == "Framebuffers" then desk_fbo = it
		elseif nm == "OpenGL Shaders" then desk_sh = it
		elseif nm == "Font Scale" then desk_fs = it
		elseif nm == "Resolution" then desk_res = it end
	end
	check(desk_res ~= nil, "Desktop VideoOptions keeps Resolution")
	desk_fbo.fct(desk_fbo)
	check(game.dialogs[#game.dialogs] == vo_d and config.settings.fbo_active == false,
		"Desktop VideoOptions toggles FBO directly without mobile confirmation popup")
	desk_sh.fct(desk_sh)
	check(game.dialogs[#game.dialogs] == vo_d and config.settings.shaders_active == false,
		"Desktop VideoOptions toggles Shaders directly without mobile confirmation popup")
	desk_fs.fct(desk_fs)
	local fs_desk = game.dialogs[#game.dialogs]
	check(fs_desk ~= vo_d and fs_desk.c_box ~= nil and fs_desk.c_box.min == 50 and fs_desk.c_box.max == 300 and fs_desk.c_box.nbox == nil,
		"Desktop VideoOptions Font Scale still opens GetQuantity [50, 300]")
	game:unregisterDialog(fs_desk)
	game:unregisterDialog(vo_d)
end

-- =========================================================================
-- 4. Full Layout & Clickability Sweep:
--    {320x240, 640x360, 800x440, 1371x617@dp=1.71, 1280x800}
--    x {en_US, zh_hans} x {font_scale = 100, 140, 170}
-- =========================================================================
do
	local viewports = {
		{ name = "320x240", w = 320, h = 240, dp = 1.0, safe = { x = 0, y = 0, w = 320, h = 240 } },
		{ name = "640x360", w = 640, h = 360, dp = 1.0, safe = { x = 8, y = 4, w = 624, h = 352 } },
		{ name = "800x440", w = 800, h = 440, dp = 1.0, safe = { x = 16, y = 8, w = 768, h = 424 } },
		{ name = "1371x617@dp1.71", w = 1371, h = 617, dp = 1.71, safe = { x = 40, y = 12, w = 1291, h = 593 } },
		{ name = "1280x800", w = 1280, h = 800, dp = 1.0, safe = { x = 0, y = 0, w = 1280, h = 800 } },
	}
	local locales = {
		{ name = "en_US", zh = false },
		{ name = "zh_hans", zh = true },
	}
	local font_scales = { 100, 140, 170 }

	local function rectsOverlap(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end

	local function verifyDialogLayout(dlg, tag, safe)
		-- Reclamp idempotence across all viewports/scales
		local rw, rh, rx0, ry0 = dlg.w, dlg.h, dlg.display_x, dlg.display_y
		dlg:reclampToSafeArea()
		check(dlg.w == rw and dlg.h == rh and dlg.display_x == rx0 and dlg.display_y == ry0,
			tag .. " reclampToSafeArea() is idempotent")

		-- Strictly inside safe area
		check(dlg.display_x >= safe.x and dlg.display_y >= safe.y
			and dlg.display_x + dlg.w <= safe.x + safe.w
			and dlg.display_y + dlg.h <= safe.y + safe.h,
			("%s fits inside safe area (%d,%d %dx%d vs safe %d,%d %dx%d)"):format(
				tag, dlg.display_x, dlg.display_y, dlg.w, dlg.h, safe.x, safe.y, safe.w, safe.h))

		-- Zero overflow & zero pairwise overlap of all dialog UIs
		local rects = {}
		for i = 1, #dlg.uis do
			local u = dlg.uis[i]
			local w, h = u.ui.w or 0, u.ui.h or 0
			check(w > 0 and h > 0, ("%s ui[%d] has positive size (%dx%d)"):format(tag, i, w, h))
			check(u.x >= dlg.ix and u.y >= dlg.iy
				and u.x + w <= dlg.ix + dlg.iw + 1
				and u.y + h <= dlg.iy + dlg.ih + 1,
				("%s ui[%d] inside inner rect (%d,%d %dx%d vs ix=%d iy=%d iw=%d ih=%d)"):format(
					tag, i, u.x, u.y, w, h, dlg.ix, dlg.iy, dlg.iw, dlg.ih))
			rects[i] = { x = u.x, y = u.y, w = w, h = h }
		end
		for i = 1, #rects do
			for j = i + 1, #rects do
				check(not rectsOverlap(rects[i], rects[j]),
					("%s ui[%d] (%d,%d %dx%d) does not overlap ui[%d] (%d,%d %dx%d)"):format(
						tag, i, rects[i].x, rects[i].y, rects[i].w, rects[i].h,
						j, rects[j].x, rects[j].y, rects[j].w, rects[j].h))
			end
		end

		-- Real toScreen() succeeds without error
		local ok_draw, err_draw = pcall(dlg.toScreen, dlg, dlg.display_x, dlg.display_y, 1)
		check(ok_draw, tag .. " toScreen() error: " .. tostring(err_draw))

		-- Verify split-column left-tap previews without firing and Close button clicks cleanly
		local pre_dialogs = #game.dialogs
		local lx1, ly1 = treeRowCoords(dlg, dlg.c_list, 1, "left")
		clickDialog(dlg, lx1, ly1)
		check(#game.dialogs == pre_dialogs, tag .. " left-tap on row 1 does not open popup")

		-- Verify Close button is clickable via real Mouse:receiveMouse()
		local cx, cy = uiCenter(dlg, dlg.b_close)
		clickDialog(dlg, cx, cy)
		check(not game:hasDialog(dlg), tag .. " Close button clickable via Mouse:receiveMouse()")
	end

	mock_mobile = true
	mock_android = true
	mock_offline = true
	for _, vp in ipairs(viewports) do
		for _, loc in ipairs(locales) do
			for _, fs in ipairs(font_scales) do
				mock_zh = loc.zh
				applyFontsForScale(fs)
				resetSettings()
				resetGame(vp.w, vp.h, vp.dp, vp.safe)

				local tag_go = ("GameOptions[%s %s fs=%d]"):format(vp.name, loc.name, fs)
				local go = GameOptions.new()
				game:registerDialog(go)
				verifyDialogLayout(go, tag_go, vp.safe)

				resetSettings()
				resetGame(vp.w, vp.h, vp.dp, vp.safe)
				local tag_vo = ("VideoOptions[%s %s fs=%d]"):format(vp.name, loc.name, fs)
				local vo = VideoOptions.new()
				game:registerDialog(vo)
				verifyDialogLayout(vo, tag_vo, vp.safe)
			end
		end
	end
end

-- =========================================================================
-- 5. R1-M2: GetQuantitySlider Mobile Layout & Cancel/Accept Hit Accuracy
--    across {320x240, 640x360, 800x440, 1371x617@1.71} x {en_US, zh_hans}
--    x {font_scale = 100, 140, 170, 300} + Desktop Parity
-- =========================================================================
do
	local gqs_viewports = {
		{ name = "320x240", w = 320, h = 240, dp = 1.0, safe = { x = 0, y = 0, w = 320, h = 240 } },
		{ name = "640x360", w = 640, h = 360, dp = 1.0, safe = { x = 8, y = 4, w = 624, h = 352 } },
		{ name = "800x440", w = 800, h = 440, dp = 1.0, safe = { x = 16, y = 8, w = 768, h = 424 } },
		{ name = "1371x617@dp1.71", w = 1371, h = 617, dp = 1.71, safe = { x = 40, y = 12, w = 1291, h = 593 } },
	}
	local gqs_locales = {
		{ name = "en_US", zh = false },
		{ name = "zh_hans", zh = true },
	}
	local gqs_scales = { 100, 140, 170, 300 }

	local function rectsOverlap(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end

	mock_mobile = true
	mock_android = true
	mock_offline = true
	for _, vp in ipairs(gqs_viewports) do
		for _, loc in ipairs(gqs_locales) do
			for _, fs in ipairs(gqs_scales) do
				mock_zh = loc.zh
				applyFontsForScale(fs)
				resetSettings()
				resetGame(vp.w, vp.h, vp.dp, vp.safe)

				local tag = ("GetQuantitySlider[%s %s fs=%d]"):format(vp.name, loc.name, fs)
				local accepted_val = nil
				local gqs = GetQuantitySlider.new("Font Scale %", "From 50 to 300", 150, 50, 300, 5, function(qty)
					accepted_val = qty
				end)
				local pre_w, pre_h, pre_x, pre_y = gqs.w, gqs.h, gqs.display_x, gqs.display_y
				game:registerDialog(gqs)
				check(gqs.w == pre_w and gqs.h == pre_h and gqs.display_x == pre_x and gqs.display_y == pre_y,
					tag .. " reclampToSafeArea() is idempotent")
				check(gqs.display_x >= vp.safe.x and gqs.display_y >= vp.safe.y
					and gqs.display_x + gqs.w <= vp.safe.x + vp.safe.w
					and gqs.display_y + gqs.h <= vp.safe.y + vp.safe.h,
					tag .. " fits strictly inside safe area")

				local slider_u, ok_u, cancel_u = gqs.uis[1], gqs.uis[2], gqs.uis[3]
				local rects = {
					{ x = slider_u.x, y = slider_u.y, w = slider_u.ui.w, h = slider_u.ui.h },
					{ x = ok_u.x, y = ok_u.y, w = ok_u.ui.w, h = ok_u.ui.h },
					{ x = cancel_u.x, y = cancel_u.y, w = cancel_u.ui.w, h = cancel_u.ui.h },
				}
				for i = 1, #rects do
					check(rects[i].x >= gqs.ix and rects[i].y >= gqs.iy
						and rects[i].x + rects[i].w <= gqs.ix + gqs.iw + 1
						and rects[i].y + rects[i].h <= gqs.iy + gqs.ih + 1,
						("%s ui[%d] inside inner rect (%d,%d %dx%d vs ix=%d iy=%d iw=%d ih=%d)"):format(
							tag, i, rects[i].x, rects[i].y, rects[i].w, rects[i].h, gqs.ix, gqs.iy, gqs.iw, gqs.ih))
				end
				for i = 1, #rects do
					for j = i + 1, #rects do
						check(not rectsOverlap(rects[i], rects[j]),
							("%s ui[%d] (%d,%d %dx%d) does not overlap ui[%d] (%d,%d %dx%d)"):format(
								tag, i, rects[i].x, rects[i].y, rects[i].w, rects[i].h,
								j, rects[j].x, rects[j].y, rects[j].w, rects[j].h))
					end
				end
				check(ok_u.x + ok_u.ui.w <= cancel_u.x,
					("%s Accept right (%d) <= Cancel left (%d)"):format(tag, ok_u.x + ok_u.ui.w, cancel_u.x))

				local ok_draw, err_draw = pcall(gqs.toScreen, gqs, gqs.display_x, gqs.display_y, 1)
				check(ok_draw, tag .. " toScreen() error: " .. tostring(err_draw))

				-- Click Cancel inner-left edge (where R1-M2 previously overlapped Accept!)
				local cancel_left_gx = gqs.display_x + cancel_u.x + 4
				local cancel_mid_gy = gqs.display_y + cancel_u.y + math.floor(cancel_u.ui.h / 2)
				clickDialog(gqs, cancel_left_gx, cancel_mid_gy)
				check(not game:hasDialog(gqs) and accepted_val == nil,
					tag .. " clicking Cancel inner-left edge closes WITHOUT invoking Accept")

				-- Re-open and click Cancel center
				local gqs2 = GetQuantitySlider.new("Font Scale %", "From 50 to 300", 150, 50, 300, 5, function(qty)
					accepted_val = qty
				end)
				game:registerDialog(gqs2)
				local ccx, ccy = uiCenter(gqs2, gqs2.uis[3].ui)
				clickDialog(gqs2, ccx, ccy)
				check(not game:hasDialog(gqs2) and accepted_val == nil,
					tag .. " clicking Cancel center closes WITHOUT invoking Accept")

				-- Re-open and click Accept center -> invokes callback with exact value
				local gqs3 = GetQuantitySlider.new("Font Scale %", "From 50 to 300", 225, 50, 300, 5, function(qty)
					accepted_val = qty
				end)
				game:registerDialog(gqs3)
				local acx, acy = uiCenter(gqs3, gqs3.uis[2].ui)
				clickDialog(gqs3, acx, acy)
				check(not game:hasDialog(gqs3) and accepted_val == 225,
					tag .. " clicking Accept center invokes callback with exact value 225")
			end
		end
	end

	-- Desktop GetQuantitySlider untouched
	mock_mobile = false
	mock_zh = false
	applyFontsForScale(100)
	resetSettings()
	resetGame(1280, 800, 1.0)
	local desk_val = nil
	local gqs_d = GetQuantitySlider.new("Font Scale %", "From 50 to 300", 180, 50, 300, 5, function(qty)
		desk_val = qty
	end)
	game:registerDialog(gqs_d)
	check(gqs_d.c_box.min == 50 and gqs_d.c_box.max == 300, "Desktop GetQuantitySlider preserves range")
	local dacx, dacy = uiCenter(gqs_d, gqs_d.uis[2].ui)
	clickDialog(gqs_d, dacx, dacy)
	check(not game:hasDialog(gqs_d) and desk_val == 180, "Desktop GetQuantitySlider Accept works identically")
end

-- =========================================================================
-- 6. Batch 101c (P1 #13 & P1 #15):
--    - GetQuantitySlider always-visible wrapped/scrollable prompt ("100 to disable")
--      & setting title survival across {320x240, 640x360, 800x440, 1280x800}
--      x {50, 100, 200, 300}% font scale x {en_US, zh_hans} + +/- reachability
--    - GameOptions mobile overflow tab picker with hook-injected tabs,
--      offline exclusion, selected-state sync, and desktop zero regression
-- =========================================================================
do
	local b101c_vps = {
		{ name = "320x240",  w = 320,  h = 240, dp = 1.0, safe = { x = 0, y = 0, w = 320, h = 240 } },
		{ name = "640x360",  w = 640,  h = 360, dp = 1.0, safe = { x = 8, y = 4, w = 624, h = 352 } },
		{ name = "800x440",  w = 800,  h = 440, dp = 1.0, safe = { x = 16, y = 8, w = 768, h = 424 } },
		{ name = "1280x800", w = 1280, h = 800, dp = 1.0, safe = { x = 0, y = 0, w = 1280, h = 800 } },
	}
	local b101c_scales = { 50, 100, 200, 300 }
	local b101c_locales = {
		{ name = "en_US", zh = false },
		{ name = "zh_hans", zh = true },
	}
	local function rectsOverlap(a, b)
		return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
	end

	-- 6a. P1 #13: GetQuantitySlider prompt ("100 to disable") & title survival + 50-300% +/- reachability
	mock_mobile = true
	mock_android = true
	mock_offline = true
	for _, vp in ipairs(b101c_vps) do
		for _, loc in ipairs(b101c_locales) do
			for _, fs in ipairs(b101c_scales) do
				mock_zh = loc.zh
				applyFontsForScale(fs)
				resetSettings()
				resetGame(vp.w, vp.h, vp.dp, vp.safe)

				local tag = ("B101c_Slider[%s %s fs=%d]"):format(vp.name, loc.name, fs)
				local title_txt = loc.zh and "生命骤降警报阈值（最大生命百分比）" or "Life lost percentage (out of max life)"
				local prompt_txt = loc.zh and "1 至 99（100 为关闭）" or "From 1 to 99 (100 to disable)"
				local needle = loc.zh and "100 为关闭" or "100 to disable"
				local got_val = nil
				local gqs = GetQuantitySlider.new(title_txt, prompt_txt, 100, 1, 100, 1, function(qty)
					got_val = qty
				end)
				local pre_w, pre_h, pre_x, pre_y = gqs.w, gqs.h, gqs.display_x, gqs.display_y
				game:registerDialog(gqs)
				check(gqs.w == pre_w and gqs.h == pre_h and gqs.display_x == pre_x and gqs.display_y == pre_y,
					tag .. " reclampToSafeArea idempotent")
				check(gqs.no_outside_close == true, tag .. " sets no_outside_close=true for compact padding")
				if gqs.c_prompt then
					check(gqs.c_prompt.h >= gqs.font_h, tag .. " c_prompt has readable height >= font_h (no unusable sliver)")
					local combined_visible = tostring(gqs.title or "") .. "\n" .. tostring(gqs.c_prompt.text or "")
					check(combined_visible:find(needle, 1, true) ~= nil,
						tag .. " preserves sentinel explanation ('" .. needle .. "')")
					check(combined_visible:find(title_txt, 1, true) ~= nil,
						tag .. " preserves full setting title")
				else
					check(vp.w == 320 and fs == 300, tag .. " omits inline c_prompt only on ultra-cramped 320x240 @ 300%")
					check(tostring(gqs.title or ""):find("[1..100]", 1, true) ~= nil,
						tag .. " retains [1..100] bounds in title when prompt moves to popup")
				end

				-- Zero overlap & strict inner bounds across ALL widgets including c_prompt!
				local rects = {}
				for i = 1, #gqs.uis do
					local u = gqs.uis[i]
					local r = { x = u.x, y = u.y, w = u.ui.w or 0, h = u.ui.h or 0 }
					check(r.w > 0 and r.h > 0, ("%s ui[%d] positive size"):format(tag, i))
					check(r.x >= gqs.ix and r.y >= gqs.iy
						and r.x + r.w <= gqs.ix + gqs.iw + 1
						and r.y + r.h <= gqs.iy + gqs.ih + 1,
						("%s ui[%d] inside inner rect"):format(tag, i))
					rects[i] = r
				end
				for i = 1, #rects do
					for j = i + 1, #rects do
						check(not rectsOverlap(rects[i], rects[j]),
							("%s ui[%d] does not overlap ui[%d]"):format(tag, i, j))
					end
				end

				-- Test real -/+ button reachability on NumberSlider via Mouse:receiveMouse()
				local slider_u = gqs.uis[1]
				local dec = gqs.c_box._mobile_dec_rect
				local inc = gqs.c_box._mobile_inc_rect
				check(dec ~= nil and inc ~= nil, tag .. " slider exposes -/+ mobile rects")
				clickDialog(gqs, gqs.display_x + slider_u.x + dec.x + math.floor(dec.w / 2),
					gqs.display_y + slider_u.y + dec.y + math.floor(dec.h / 2))
				check(gqs.c_box.value == 99, tag .. " tapping '-' decrements 100 -> 99")
				clickDialog(gqs, gqs.display_x + slider_u.x + inc.x + math.floor(inc.w / 2),
					gqs.display_y + slider_u.y + inc.y + math.floor(inc.h / 2))
				check(gqs.c_box.value == 100, tag .. " tapping '+' increments 99 -> 100")

				-- Tapping title bar opens touch-accessible full prompt popup
				local pre_cnt = #game.dialogs
				clickDialog(gqs, gqs.display_x + math.floor(gqs.w / 2), gqs.display_y + math.max(2, math.floor((gqs.iy or 20) / 2)))
				local pop = game.dialogs[#game.dialogs]
				check(#game.dialogs == pre_cnt + 1 and pop ~= gqs, tag .. " tapping title bar opens full prompt popup")
				if pop and pop ~= gqs then
					local ptxt = tostring(pop.uis and pop.uis[1] and pop.uis[1].ui and pop.uis[1].ui.text or "")
					check(ptxt:find(needle, 1, true) ~= nil and ptxt:find(title_txt, 1, true) ~= nil,
						tag .. " prompt popup contains complete title and sentinel explanation")
					game:unregisterDialog(pop)
				end

				-- EXIT cancels cleanly without invoking Accept
				gqs.key:triggerVirtual("EXIT")
				check(not game:hasDialog(gqs) and got_val == nil, tag .. " EXIT cancels cleanly")
			end
		end
	end

	-- Also verify full 50-300% reachability via -/+ on Font Scale slider at 320x240 @ 300%
	mock_zh = false
	applyFontsForScale(300)
	resetSettings()
	resetGame(320, 240, 1.0, { x = 0, y = 0, w = 320, h = 240 })
	local fs_got = nil
	local gqs_fs = GetQuantitySlider.new("Font Scale %", "From 50 to 300", 51, 50, 300, 5, function(q) fs_got = q end)
	game:registerDialog(gqs_fs)
	local su = gqs_fs.uis[1]
	clickDialog(gqs_fs, gqs_fs.display_x + su.x + gqs_fs.c_box._mobile_dec_rect.x + 8,
		gqs_fs.display_y + su.y + gqs_fs.c_box._mobile_dec_rect.y + 8)
	check(gqs_fs.c_box.value == 50, "B101c_Slider[320x240 fs=300]: '-' reaches lower bound 50%")
	gqs_fs.c_box.nbox:setText("299")
	gqs_fs.c_box:onChange()
	clickDialog(gqs_fs, gqs_fs.display_x + su.x + gqs_fs.c_box._mobile_inc_rect.x + 8,
		gqs_fs.display_y + su.y + gqs_fs.c_box._mobile_inc_rect.y + 8)
	check(gqs_fs.c_box.value == 300, "B101c_Slider[320x240 fs=300]: '+' reaches upper bound 300%")
	local acx, acy = uiCenter(gqs_fs, gqs_fs.b_ok)
	clickDialog(gqs_fs, acx, acy)
	check(fs_got == 300 and not game:hasDialog(gqs_fs), "B101c_Slider[320x240 fs=300]: Accept submits 300%")

	-- R2-M1: Realistic 300% TTF metrics (font_h=59 & 67, font_mono_h=64) at 320x240 in en_US & zh_hans
	local function makeExactFont(lh, cw)
		return {
			height = function() return lh end,
			lineSkip = function() return lh end,
			setStyle = function() end,
			size = function(_, s)
				local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
				local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
				return #clean * cw, lh
			end,
			simplesize = function(_, s)
				local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
				local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
				return #clean * cw, lh
			end,
			draw = function(_, s, max_w)
				local raw = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
				local clean = raw:gsub("#[^#]*#", ""):gsub("#{[^}]*}#", "")
				local per_line = math.max(4, math.floor((max_w or 240) / cw))
				local lines = {}
				local max_seen_w = 0
				for part in (clean .. "\n"):gmatch("(.-)\n") do
					local idx = 1
					repeat
						local seg = part:sub(idx, idx + per_line - 1)
						local lw = math.max(cw, #seg * cw)
						if lw > max_seen_w then max_seen_w = lw end
						lines[#lines + 1] = { _text = seg, _tex = makeTex(lw, lh), _tex_w = lw, _tex_h = lh, w = lw, h = lh }
						idx = idx + per_line
					until idx > #part
				end
				return lines, #lines, max_seen_w
			end,
		}
	end
	local function applyExactTtfFonts(fh, fmh)
		local f = makeExactFont(fh, math.max(12, math.floor(fh * 0.48)))
		local fm = makeExactFont(fmh, math.max(12, math.floor(fmh * 0.50)))
		for _, cls in ipairs(FONT_CLASSES) do
			cls.font = f
			cls.font_h = fh
			cls.font_bold = f
			cls.font_bold_h = fh
			cls.font_mono = fm
			cls.font_mono_h = fmh
			cls.font_mono_w = fm:size("  ") - fm:size(" ")
		end
	end

	for _, ttf_case in ipairs({ { fh = 59, fmh = 64, label = "ttf59_64" }, { fh = 67, fmh = 64, label = "ttf67_64" } }) do
		for _, loc in ipairs(b101c_locales) do
			mock_mobile = true
			mock_android = true
			mock_offline = true
			mock_zh = loc.zh
			applyExactTtfFonts(ttf_case.fh, ttf_case.fmh)
			resetSettings()
			resetGame(320, 240, 1.0, { x = 0, y = 0, w = 320, h = 240 })

			local tag = ("R2-M1_Slider[%s %s]"):format(ttf_case.label, loc.name)
			local t_txt = loc.zh and "生命骤降警报阈值" or "Life lost percentage (out of max life)"
			local p_txt = loc.zh and "1 至 99（100 为关闭）" or "From 1 to 99 (100 to disable)"
			local needle = loc.zh and "100 为关闭" or "100 to disable"
			local gqs_t = GetQuantitySlider.new(t_txt, p_txt, 100, 1, 100, 1, function() end)
			local pw, ph, px, py = gqs_t.w, gqs_t.h, gqs_t.display_x, gqs_t.display_y
			game:registerDialog(gqs_t)
			check(gqs_t.w == pw and gqs_t.h == ph and gqs_t.display_x == px and gqs_t.display_y == py,
				tag .. " reclampToSafeArea idempotent")
			check(gqs_t.c_prompt == nil or gqs_t.c_prompt.h >= ttf_case.fh,
				tag .. " never creates unusable c_prompt sliver")
			local rects = {}
			for i = 1, #gqs_t.uis do
				local u = gqs_t.uis[i]
				local r = { x = u.x, y = u.y, w = u.ui.w or 0, h = u.ui.h or 0 }
				check(r.x >= gqs_t.ix and r.y >= gqs_t.iy
					and r.x + r.w <= gqs_t.ix + gqs_t.iw + 1
					and r.y + r.h <= gqs_t.iy + gqs_t.ih + 1,
					("%s ui[%d] strictly inside inner rect (%d,%d %dx%d vs ih=%d)"):format(tag, i, r.x, r.y, r.w, r.h, gqs_t.ih))
				rects[i] = r
			end
			for i = 1, #rects do
				for j = i + 1, #rects do
					check(not rectsOverlap(rects[i], rects[j]),
						("%s ui[%d] (%d,%d %dx%d) does not overlap ui[%d] (%d,%d %dx%d)"):format(
							tag, i, rects[i].x, rects[i].y, rects[i].w, rects[i].h,
							j, rects[j].x, rects[j].y, rects[j].w, rects[j].h))
				end
			end
			-- Tapping title bar opens full prompt popup with "100 to disable"
			local pre_n = #game.dialogs
			clickDialog(gqs_t, gqs_t.display_x + math.floor(gqs_t.w / 2), gqs_t.display_y + math.max(2, math.floor(gqs_t.iy / 2)))
			local pop = game.dialogs[#game.dialogs]
			check(#game.dialogs == pre_n + 1 and pop ~= gqs_t, tag .. " title tap opens full prompt popup")
			if pop and pop ~= gqs_t then
				local pbody = tostring(pop.uis and pop.uis[1] and pop.uis[1].ui and pop.uis[1].ui.text or "")
				check(pbody:find(needle, 1, true) ~= nil and pbody:find(t_txt, 1, true) ~= nil,
					tag .. " popup preserves full title and '" .. needle .. "'")
				game:unregisterDialog(pop)
			end
			game:unregisterDialog(gqs_t)
		end
	end
	applyFontsForScale(100)

	-- 6b. P1 #15: GameOptions overflow tab picker with hook-injected tabs across resolutions & font scales
	local orig_trigger_hook = GameOptions.triggerHook
	local hook_tabs_spec = {
		{ title = "Addon Combat",    marker = "Addon Combat Opt" },
		{ title = "Addon Inventory", marker = "Addon Inventory Opt" },
		{ title = "Addon Audio+",    marker = "Addon Audio+ Opt" },
		{ title = "Addon Tactics",   marker = "Addon Tactics Opt" },
	}
	GameOptions.triggerHook = function(self, hd)
		if type(hd) == "table" and hd[1] == "GameOptions:tabs" and type(hd.tab) == "function" then
			for _, spec in ipairs(hook_tabs_spec) do
				local m = spec.marker
				hd.tab(spec.title, function(dself)
					local z = Textzone.new{ width = dself.c_desc.w, height = dself.c_desc.h, text = ("Desc for " .. m):toTString() }
					dself.list = {
						{ zone = z, name = ("#GOLD##{bold}#" .. m .. "#WHITE##{normal}#"):toTString(), status = function() return "ok" end, fct = function() end },
					}
				end)
			end
		end
		if orig_trigger_hook then return orig_trigger_hook(self, hd) end
	end

	mock_mobile = true
	mock_android = true
	mock_offline = true
	for _, vp in ipairs(b101c_vps) do
		for _, loc in ipairs(b101c_locales) do
			for _, fs in ipairs(b101c_scales) do
				mock_zh = loc.zh
				applyFontsForScale(fs)
				resetSettings()
				resetGame(vp.w, vp.h, vp.dp, vp.safe)

				local tag = ("B101c_GameOptionsTabs[%s %s fs=%d]"):format(vp.name, loc.name, fs)
				local go = GameOptions.new()
				game:registerDialog(go)

				-- All 8 tabs present in _all_tabs (UI, Gameplay, Misc, Mobile + 4 hooks), Online strictly excluded!
				check(go._all_tabs and #go._all_tabs == 8, tag .. " retains all 8 tabs (4 core + 4 hooks)")
				for _, td in ipairs(go._all_tabs) do
					check(td.kind ~= "online", tag .. " offline excludes online tab")
				end

				-- Every visible tab in c_tabs (if shown) fits strictly within c_tabs.w (touch-reachable!)
				if go.c_tabs then
					for ti, tu in ipairs(go.c_tabs.uis) do
						check(tu.x + tu.ui.w <= go.c_tabs.w,
							("%s visible tab[%d] (%d..%d) <= c_tabs.w (%d)"):format(tag, ti, tu.x, tu.x + tu.ui.w, go.c_tabs.w))
					end
				end

				-- Zero overflow & zero pairwise overlap across ALL UIs including overflow button
				local rects = {}
				for i = 1, #go.uis do
					local u = go.uis[i]
					local r = { x = u.x, y = u.y, w = u.ui.w or 0, h = u.ui.h or 0 }
					check(r.w > 0 and r.h > 0, ("%s ui[%d] positive size"):format(tag, i))
					check(r.x >= go.ix and r.y >= go.iy
						and r.x + r.w <= go.ix + go.iw + 1
						and r.y + r.h <= go.iy + go.ih + 1,
						("%s ui[%d] inside inner rect"):format(tag, i))
					rects[i] = r
				end
				for i = 1, #rects do
					for j = i + 1, #rects do
						check(not rectsOverlap(rects[i], rects[j]),
							("%s ui[%d] does not overlap ui[%d]"):format(tag, i, j))
					end
				end

				-- Whenever overflow mode is active (all narrow screens / large fonts / 8 tabs on <=800w),
				-- verify real touch click on b_tabs_overflow reaches the rightmost hook tab & Mobile tab!
				if go._tabs_overflow_mode then
					check(go.b_tabs_overflow ~= nil, tag .. " exposes touch-reachable b_tabs_overflow")
					if not loc.zh then
						local plain = tostring(go.b_tabs_overflow.text or ""):gsub("#[^#]*#", "")
						check(not plain:find("[\128-\255]"), tag .. " en_US overflow button strictly ASCII")
					end
					local bx, by = uiCenter(go, go.b_tabs_overflow)
					clickDialog(go, bx, by)
					local pop = game.dialogs[#game.dialogs]
					check(pop ~= nil and pop ~= go and pop.c_list and #pop.c_list.list == 8,
						tag .. " clicking overflow button opens listPopup with all 8 tabs")
					-- Select last hook tab (hooktab8: Addon Tactics)
					pop.c_list.sel = 8
					pop.key:triggerVirtual("ACCEPT")
					check(go.current_tab == "hooktab8", tag .. " overflow picker switches to rightmost hooktab8")
					check(go.list and go.list[1] and go.list[1].name:toString():find("Addon Tactics Opt", 1, true) ~= nil,
						tag .. " hooktab8 renders its injected option list")
					-- Re-open overflow picker and verify hooktab8 is marked current, then switch to Mobile
					clickDialog(go, bx, by)
					pop = game.dialogs[#game.dialogs]
					local cur_lbl = tostring(pop.c_list.list[8].name or "")
					check(cur_lbl:find(loc.zh and "当前" or "Current", 1, true) ~= nil,
						tag .. " overflow picker marks active hooktab8 as current")
					pop.c_list.sel = 4 -- Mobile
					pop.key:triggerVirtual("ACCEPT")
					check(go.current_tab == "mobile", tag .. " overflow picker switches cleanly to Mobile tab")
					-- Offline guard still blocks online via selectTab
					go:selectTab("online")
					check(go.current_tab == "ui", tag .. " selectTab('online') redirects to ui when offline")
				end

				game:unregisterDialog(go)
			end
		end
	end

	-- Verify initial_tab targeting an overflowed hook tab on 320x240
	mock_zh = false
	applyFontsForScale(100)
	resetSettings()
	resetGame(320, 240, 1.0, { x = 0, y = 0, w = 320, h = 240 })
	local go_init_hook = GameOptions.new("hooktab8")
	game:registerDialog(go_init_hook)
	check(go_init_hook._tabs_overflow_mode == true and go_init_hook.current_tab == "hooktab8",
		"B101c_GameOptionsTabs: initial_tab='hooktab8' opens directly on overflowed hook tab")
	game:unregisterDialog(go_init_hook)

	-- R2-M2: GameOptions at 320x240 @ 300% real 59px TTF metrics (with & without hook tabs, en_US & zh_hans)
	-- Inline b_close beside b_tabs_overflow on top row, zero overlap, body_h >= 36!
	for _, with_hooks in ipairs({ false, true }) do
		if not with_hooks then GameOptions.triggerHook = orig_trigger_hook end
		for _, loc in ipairs(b101c_locales) do
			mock_mobile = true
			mock_android = true
			mock_offline = true
			mock_zh = loc.zh
			applyExactTtfFonts(59, 64)
			resetSettings()
			resetGame(320, 240, 1.0, { x = 0, y = 0, w = 320, h = 240 })

			local tag = ("R2-M2_GameOptions[ttf59 hooks=%s %s]"):format(tostring(with_hooks), loc.name)
			local go_t = GameOptions.new()
			game:registerDialog(go_t)
			check(go_t._mobile_inline_close == true, tag .. " moves Close inline onto top row")
			check(go_t.c_list.h >= 36 and go_t.c_desc.h >= 36,
				("%s keeps usable body_h >= 36 (list=%d, desc=%d)"):format(tag, go_t.c_list.h, go_t.c_desc.h))
			check(go_t.b_tabs_overflow ~= nil and go_t.b_close ~= nil, tag .. " has both tab switcher and inline Close")

			local rects = {}
			for i = 1, #go_t.uis do
				local u = go_t.uis[i]
				local r = { x = u.x, y = u.y, w = u.ui.w or 0, h = u.ui.h or 0 }
				check(r.w > 0 and r.h > 0, ("%s ui[%d] positive size"):format(tag, i))
				check(r.x >= go_t.ix and r.y >= go_t.iy
					and r.x + r.w <= go_t.ix + go_t.iw + 1
					and r.y + r.h <= go_t.iy + go_t.ih + 1,
					("%s ui[%d] strictly inside inner rect"):format(tag, i))
				rects[i] = r
			end
			for i = 1, #rects do
				for j = i + 1, #rects do
					check(not rectsOverlap(rects[i], rects[j]),
						("%s ui[%d] (%d,%d %dx%d) does not overlap ui[%d] (%d,%d %dx%d)"):format(
							tag, i, rects[i].x, rects[i].y, rects[i].w, rects[i].h,
							j, rects[j].x, rects[j].y, rects[j].w, rects[j].h))
				end
			end

			-- Both top-row switcher and inline Close are clickable via real Mouse:receiveMouse()
			local sbx, sby = uiCenter(go_t, go_t.b_tabs_overflow)
			clickDialog(go_t, sbx, sby)
			local tpop = game.dialogs[#game.dialogs]
			check(tpop ~= nil and tpop ~= go_t and tpop.c_list and #tpop.c_list.list == #go_t._all_tabs,
				tag .. " top-row switcher opens full tab listPopup")
			if tpop and tpop ~= go_t then
				tpop.c_list.sel = #go_t._all_tabs
				tpop.key:triggerVirtual("ACCEPT")
				check(go_t.current_tab == go_t._all_tabs[#go_t._all_tabs].kind,
					tag .. " switches cleanly to last tab")
			end
			local cbx, cby = uiCenter(go_t, go_t.b_close)
			clickDialog(go_t, cbx, cby)
			check(not game:hasDialog(go_t), tag .. " inline Close closes dialog via Mouse:receiveMouse()")
		end
		if not with_hooks then
			GameOptions.triggerHook = function(self, hd)
				if type(hd) == "table" and hd[1] == "GameOptions:tabs" and type(hd.tab) == "function" then
					for _, spec in ipairs(hook_tabs_spec) do
						local m = spec.marker
						hd.tab(spec.title, function(dself)
							local z = Textzone.new{ width = dself.c_desc.w, height = dself.c_desc.h, text = ("Desc for " .. m):toTString() }
							dself.list = {
								{ zone = z, name = ("#GOLD##{bold}#" .. m .. "#WHITE##{normal}#"):toTString(), status = function() return "ok" end, fct = function() end },
							}
						end)
					end
				end
				if orig_trigger_hook then return orig_trigger_hook(self, hd) end
			end
		end
	end

	-- R2-N1: 50% font scale narrow font never lets locked more_btn expand into c_tabs
	mock_mobile = true
	mock_android = true
	mock_offline = true
	mock_zh = false
	applyExactTtfFonts(10, 10)
	resetSettings()
	resetGame(320, 240, 1.0, { x = 0, y = 0, w = 320, h = 240 })
	local go_50 = GameOptions.new()
	game:registerDialog(go_50)
	if go_50.c_tabs and go_50.b_tabs_overflow then
		local tabs_u = go_50.ui_by_ui[go_50.c_tabs]
		local more_u = go_50.ui_by_ui[go_50.b_tabs_overflow]
		check(tabs_u.x + go_50.c_tabs.w <= more_u.x,
			("R2-N1: c_tabs right (%d) <= more_btn left (%d) at 50%% narrow font"):format(tabs_u.x + go_50.c_tabs.w, more_u.x))
	end
	game:unregisterDialog(go_50)
	applyFontsForScale(100)

	-- Verify Desktop GameOptions stays 100% untouched with hook tabs (no mobile overflow button)
	mock_mobile = false
	mock_android = false
	mock_offline = false
	applyFontsForScale(100)
	resetSettings()
	resetGame(1280, 800, 1.0)
	local go_desk_hook = GameOptions.new()
	game:registerDialog(go_desk_hook)
	check(go_desk_hook.b_tabs_overflow == nil and go_desk_hook._tabs_overflow_mode == nil,
		"B101c_GameOptionsTabs[desktop]: desktop GameOptions untouched with hook tabs")
	game:unregisterDialog(go_desk_hook)

	GameOptions.triggerHook = orig_trigger_hook
end

orig_print(string.format("mobile_options_dialogs_89_test: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
