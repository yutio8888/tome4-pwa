-- Batch 70 regression & AI-5 equivalence test suite (pure Lua, real production modules):
--   1. P1-5: Tab/Textbox >=40-42dp touch height, Button narrow scaling, Dialog popups
--      (simple/yesno/yesnocancel/multiButton >=44dp + N4 no +20px overflow), GetText N5
--      hidden-title prompt forwarding, List/TreeList/ListColumns/VariableList scrollbar
--      visibility & exact max formula, SurfaceZone mobile scroll indicators, unified
--      bottom-bar heights (ShowEquipInven/ShowStore/ShowPickupFloor/LevelupDialog).
--   2. P1-6: GameOptions tab-height deduction + desc scrollbar, VideoOptions Android filtering,
--      LorePopup/ShowLore/QuestPopup safe-area + scrollbar + click_select + Close,
--      ShowEquipInven mobile Equipped list view (slots, tinkers, switchSets, live takeoff).
--   3. P2-1/P2-2: MobileInputBar draft preservation across keyboard_hidden/background,
--      GameMenu hides Key Bindings on Android, ShowChatLog touchScroll + scrollbar Y,
--      UseItemDialog/ShowAchievements/TrapsSelect/SwiftHands/ChronomancyContingency/
--      WandererSeed safe-area + scrollbar + >=44dp buttons, Addons .teaac sibling listing
--      & Restart Now prompt, zh_hans translations.
--   4. AI-5: 100% behavior-equivalent ActorAI:aiTalentTactics (skip deep clone only when
--      no hook & no callbackOnAITalentTactics; full clone + zero static-table pollution
--      when hook or callback exists) & aiTalentTargets -> project single Target:getType
--      normalization across hit/bolt/beam/ball/cone/wall with fixed RNG seed verification.

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/engines/default/modules/boot/?.lua;game/thirdparty/?.lua;game/?.lua;" .. package.path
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

_G.print = function() end
_G.forceprint = function() end
_G.profile = { auth = false, hash_valid = false }
_G.__uids = {}
_G.__module_extra_info = {}
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
function string:toTString() return tstring{ self } end
function string:tformat(...) return self:format(...) end
function string:splitLines(max_w, font)
	local clean = self:gsub("#[^#]*#", "")
	local cw = 7
	local cpl = math.max(1, math.floor((max_w or 200) / cw))
	local out = {}
	for para in (clean .. "\n"):gmatch("(.-)\n") do
		if #para == 0 then
			out[#out + 1] = ""
		else
			local i = 1
			while i <= #para do
				out[#out + 1] = para:sub(i, i + cpl - 1)
				i = i + cpl
			end
		end
	end
	if #out == 0 then out[1] = "" end
	return out, math.min(max_w or 200, #clean * cw)
end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.merge(dst, src, deep, kmap, _, add)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if deep and type(v) == "table" and type(dst[k]) == "table" then
			table.merge(dst[k], v, true, kmap, _, add)
		elseif add and type(v) == "number" and type(dst[k]) == "number" then
			dst[k] = dst[k] + v
		else
			dst[k] = v
		end
	end
	return dst
end
function table.update(dst, src)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if dst[k] == nil then dst[k] = v end
	end
	return dst
end
function table.equivalence(a, b) return a == b end
function table.keys(t) local r = {}; for k in pairs(t) do r[#r + 1] = k end return r end
function table.print() end
function string.fromTable() return "{}" end

local function new_tstring(t)
	t = t or {}
	return setmetatable(t, {
		__index = {
			is_tstring = true,
			add = function(self, ...) for i = 1, select("#", ...) do self[#self + 1] = select(i, ...) end return self end,
			merge = function(self, other)
				if type(other) == "table" then for i = 1, #other do self[#self + 1] = other[i] end
				elseif other ~= nil then self[#self + 1] = tostring(other) end
				return self
			end,
			toString = function(self)
				local p = {}
				for i = 1, #self do
					local v = self[i]
					if type(v) == "string" then p[#p + 1] = v elseif v == true then p[#p + 1] = "\n" end
				end
				return table.concat(p, "")
			end,
			maxWidth = function(self, font) return (font:size(self:toString())) end,
			drawOnSurface = function(self, s, max_w, max_lines, font, x, y, r, g, b) return x or 0, y or 0 end,
			toTString = function(self) return self end,
			splitLines = function(self, max_w, font)
				local raw = self:toString()
				local lines, mw = raw:splitLines(max_w, font)
				local out = {}
				for i = 1, #lines do out[i] = new_tstring{ lines[i] } end
				return out, mw
			end,
		},
		__tostring = function(self) return self:toString() end,
	})
end
_G.tstring = setmetatable({
	from = function(s)
		if type(s) == "table" and s.is_tstring then return s end
		return new_tstring{ tostring(s or "") }
	end,
	new = function(t) return new_tstring(t) end,
}, {
	__call = function(_, t) return new_tstring(t) end,
})
_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 80, b = 80 },
	LIGHT_BLUE = { r = 100, g = 160, b = 255 },
	AQUAMARINE = { r = 127, g = 255, b = 212 },
	SALMON = { r = 250, g = 128, b = 114 },
	GREY = { r = 160, g = 160, b = 160 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
	simple = function(c) return { c.r, c.g, c.b } end,
}
_G.colors_simple = {
	GOLD = { 255, 215, 0 }, LIGHT_GREEN = { 0, 255, 0 }, LIGHT_RED = { 255, 80, 80 },
	LIGHT_BLUE = { 100, 160, 255 }, AQUAMARINE = { 127, 255, 212 }, SALMON = { 250, 128, 114 }, GREY = { 160, 160, 160 },
}
_G.config = {
	settings = {
		locale = "en_US",
		screen_zoom = 1,
		font_scale = 100,
		display_fps = 30,
		particles_density = 100,
		fbo_active = true,
		shaders_active = true,
		shaders_kind_adv = true,
		shaders_kind_distort = true,
		shaders_kind_volumetric = true,
		mouse_cursor = true,
		gamma_correction = 100,
		disable_tilesets = false,
		window = { size = "1280x800", pos = { x = 0, y = 0 } },
		audio = { music_volume = 80, effects_volume = 80 },
		addons = {},
		tome = {
			gfx = { tiles = "shockbolt", size = "64x64" },
			fonts = { type = "fantasy", size = "normal" },
			smooth_move = 3,
			twitch_move = true,
			smooth_fov = true,
			ui_theme3 = "metal",
			uiset_mode = "Mobile",
			hotkey_icons = true,
			hotkey_icons_size = 48,
			hotkey_icons_rows = 1,
			log_lines = 10,
			log_fade = 3,
			lore_popup = true,
		},
	},
}
package.loaded["config"] = _G.config
package.loaded["engine.Config"] = _G.config

local mock_mobile = true
local mock_android = true
local mock_dp_scale = 1.0
local mock_safe = { x = 0, y = 0, w = 800, h = 360 }
local mock_time = 1000
local draw_quads = {}
local screen_draws = {}
local show_main_menu_calls = 0

_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_android end,
	isMobileOffline = function() return mock_android end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	isHex = function() return false end,
	dp = function(v) return v * mock_dp_scale end,
	getMobileListDensityDp = function() return 36 end,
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
		if sel > scroll + max_display - 1 then return sel - max_display + 1 end
		return scroll
	end,
	getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end,
	haptic = function() end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	lerp = function(a, b, t) return a + (b - a) * t end,
	showMainMenu = function() show_main_menu_calls = show_main_menu_calls + 1 end,
	loadfilemods = function(path, env) local f = assert(loadfile(path)); if env then setfenv(f, env) end; return f end,
	clipOffset = function() return 0, 0, 0, 0 end,
	clipTexture = function() end,
}

local function makeFont(path, sz)
	local cw = math.max(6, math.floor((sz or 14) * 0.55))
	local lh = math.max(14, math.floor((sz or 14) * 1.25))
	return {
		_path = path, _size = sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			return #clean * cw, lh
		end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			local cpl = math.max(1, math.floor((max_w or 400) / cw))
			local lines = {}
			local mw = 0
			for para in (clean .. "\n"):gmatch("(.-)\n") do
				if #para == 0 then
					local tex = { toScreenFull = function(_, x, y, dw, dh) screen_draws[#screen_draws + 1] = { text = "", x = x, y = y, w = dw, h = dh } end, toScreenPrecise = function() end, toScreen = function() end }
					lines[#lines + 1] = { w = 1, h = lh, _tex = tex, _tex_w = 1, _tex_h = lh, _dduids = {} }
				else
					local i = 1
					while i <= #para do
						local chunk = para:sub(i, i + cpl - 1)
						local tw = #chunk * cw
						if tw > mw then mw = tw end
						local tex = {
							toScreenFull = function(_, x, y, dw, dh)
								screen_draws[#screen_draws + 1] = { text = chunk, x = x, y = y, w = dw, h = dh }
							end,
							toScreenPrecise = function() end,
							toScreen = function() end,
						}
						lines[#lines + 1] = { w = tw, h = lh, _tex = tex, _tex_w = math.max(1, tw), _tex_h = lh, _dduids = {} }
						i = i + cpl
					end
				end
			end
			if #lines == 0 then
				local tex = { toScreenFull = function() end, toScreenPrecise = function() end, toScreen = function() end }
				lines[1] = { w = 1, h = lh, _tex = tex, _tex_w = 1, _tex_h = lh, _dduids = {} }
			end
			return lines, #lines, mw
		end,
	}
end

_G.core = {
	display = {
		size = function() return mock_safe.w, mock_safe.h end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h end,
		newFont = function(path, sz) return makeFont(path, sz) end,
		newSurface = function(w, h)
			return {
				w = w, h = h,
				erase = function() end,
				updateTexture = function() end,
				drawStringBlended = function() end,
				drawColorStringBlended = function() end,
				merge = function() end,
				glTexture = function(self)
					return {
						toScreenFull = function() end,
						toScreenPrecise = function() end,
						toScreen = function() end,
					}, math.max(1, self.w or 1), math.max(1, self.h or 1)
				end,
			}
		end,
		loadImage = function()
			return {
				getSize = function() return 16, 16 end,
				glTexture = function() return { toScreenFull = function() end, toScreenPrecise = function() end, toScreen = function() end }, 16, 16 end,
			}
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		glScissor = function() end,
		FBOActive = function() return false end,
		getTextBlended = function() return true end,
		setTextBlended = function() end,
		getBreakTextAllCharacter = function() return false end,
		breakTextAllCharacter = function() end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end,
		line = function(sx, sy, tx, ty)
			local x, y = sx, sy
			local dx = (tx > sx) and 1 or ((tx < sx) and -1 or 0)
			local dy = (ty > sy) and 1 or ((ty < sy) and -1 or 0)
			local done = false
			return {
				set_corner_block = function() end,
				step = function()
					if done then return nil end
					if x == tx and y == ty then done = true; return nil end
					if x ~= tx then x = x + dx end
					if y ~= ty then y = y + dy end
					return x, y
				end,
			}
		end,
		calc_circle = function(cx, cy, mw, mh, r, block, apply)
			for x = math.max(0, cx - r), math.min(mw - 1, cx + r) do
				for y = math.max(0, cy - r), math.min(mh - 1, cy + r) do
					if math.max(math.abs(x - cx), math.abs(y - cy)) <= r then
						if not block(nil, x, y) then apply(nil, x, y) end
					end
				end
			end
		end,
		calc_beam_any_angle = function(cx, cy, mw, mh, r, angle, sx, sy, dx, dy, block, apply)
			apply(nil, cx, cy)
			if cx + 1 < mw then apply(nil, cx + 1, cy) end
		end,
		calc_wall = function(cx, cy, mw, mh, len, halfmax, sx, sy, dx, dy, block, apply)
			for d = -len, len do
				local ny = cy + d
				if ny >= 0 and ny < mh then apply(nil, cx, ny) end
			end
		end,
	},
	game = {
		getTime = function() return mock_time end,
		setFPS = function() end,
	},
	key = {
		set_current_handler = function() end,
		modState = function() return false end,
		setTextInput = function() return true end,
		getClipboard = function() return "" end,
		setClipboard = function() end,
	},
	mouse = {
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
	},
}
_G.fs = {
	exists = function(p) local f = io.open(p, "r"); if f then f:close(); return true end return false end,
	list = function() return {} end,
}

local I18N = require "engine.I18N"
local FontPackage = require "engine.FontPackage"
FontPackage.getFont = function() return "/data/font/chinese.ttf", 14 end

local KeyBind = require "engine.KeyBind"
local Mouse = require "engine.Mouse"
local Base = require "engine.ui.Base"
local function makeSkinConf()
	return { frame_shadow = { x = 0, y = 0, a = 0 }, frame_ox1 = -8, frame_ox2 = 8, frame_oy1 = -8, frame_oy2 = 8 }
end
Base.ui_conf = {
	metal = makeSkinConf(), parchment = makeSkinConf(), quest = makeSkinConf(),
	["quest-fail"] = makeSkinConf(), simple = makeSkinConf(), dark = makeSkinConf(),
}
Base.getUITexture = function() return { w = 16, h = 16, tw = 16, th = 16, t = { toScreenFull = function() end } } end
Base.makeFrame = function(_, _, w, h, iw, ih)
	local fw = w or ((iw or 20) + 8)
	local fh = h or ((ih or 20) + 8)
	local b = { w = 4, h = 4, t = { toScreenFull = function() end }, tw = 4, th = 4 }
	return { w = fw, h = fh, a = 1, b1=b, b2=b, b3=b, b4=b, b5=b, b6=b, b7=b, b8=b, b9=b }
end
Base.drawFrame = function() end
Base.textureToScreen = function(_, tex, x, y)
	screen_draws[#screen_draws + 1] = { x = x, y = y, w = tex.w, h = tex.h, scaled = false }
end
Base.sound = function() end
Base.drawFontLine = function(_, font, text, w)
	local tw, th = font:size(text)
	-- Match real C font:draw(str, max_w) surface clipping when max_w < natural text width
	local clip_w = (type(w) == "number" and w > 0) and math.min(tw, w) or tw
	local tex_obj = {
		toScreenFull = function(_, x, y, dw, dh)
			screen_draws[#screen_draws + 1] = { x = x, y = y, w = dw, h = dh, src_w = clip_w, nat_w = tw, scaled = (dw < clip_w) }
		end,
	}
	return { w = clip_w, h = th, tw = math.max(1, clip_w), th = math.max(1, th), t = tex_obj }
end
Base.font = makeFont("/data/font/chinese.ttf", 14)
Base.font_h = Base.font:lineSkip()
Base.font_bold = Base.font
Base.font_bold_h = Base.font_h
Base.font_mono = Base.font
Base.font_mono_w = Base.font:size(" ")
Base.font_mono_h = Base.font_h

local Dialog = require "engine.ui.Dialog"
Dialog.font = Base.font
Dialog.font_h = Base.font_h
Dialog.font_bold = Base.font_bold
Dialog.font_bold_h = Base.font_bold_h
Dialog.font_mono = Base.font_mono
Dialog.font_mono_w = Base.font_mono_w
Dialog.font_mono_h = Base.font_mono_h

package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4, PROJECTILE = 5 }
package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.Tiles"] = { new = function() return { loadImage = function() return nil end } end, loadImage = function() return nil end }
package.loaded["engine.Savefile"] = {}
package.loaded["engine.Quest"] = { PENDING = 0, COMPLETED = 1, DONE = 2, FAILED = 3 }
package.loaded["engine.Module"] = {
	listModules = function() return {} end,
	listAddons = function() return {} end,
}
package.loaded["mod.dialogs.PartySendItem"] = {}
engine = engine or {}
engine.interface = engine.interface or {}
engine.interface.PlayerHotkeys = { bindAllHotkeys = function() end }
package.loaded["mod.dialogs.GraphicMode"] = { tiles_packs = { shockbolt = { name = "Shockbolt" } } }
package.loaded["engine.ui.Image"] = {
	new = function(t) return { w = t.width or 128, h = t.height or 128, display = function() end, mouse = Mouse.new(), key = KeyBind.new() } end,
}
package.loaded["engine.ui.EntityDisplay"] = {
	new = function(t) return { w = t.width or 64, h = t.height or 64, display = function() end, mouse = Mouse.new(), key = KeyBind.new() } end,
}
package.loaded["engine.ui.EquipDoll"] = {
	new = function(t)
		local sc = t.scale or 1
		return {
			w = math.floor(180 * sc), h = math.floor(240 * sc), uis = {},
			display = function() end, mouse = Mouse.new(), key = KeyBind.new(),
			getItem = function() return nil end,
		}
	end,
}

local Tab = require "engine.ui.Tab"
local Textbox = require "engine.ui.Textbox"
local Button = require "engine.ui.Button"
local List = require "engine.ui.List"
local TreeList = require "engine.ui.TreeList"
local ListColumns = require "engine.ui.ListColumns"
local VariableList = require "engine.ui.VariableList"
local SurfaceZone = require "engine.ui.SurfaceZone"
local MobileInputBar = require "engine.ui.MobileInputBar"
local GetText = require "engine.dialogs.GetText"
local GameMenu = require "engine.dialogs.GameMenu"
local VideoOptions = require "engine.dialogs.VideoOptions"
local ShowAchievements = require "engine.dialogs.ShowAchievements"

local GameOptions = require "mod.dialogs.GameOptions"
local LorePopup = require "mod.dialogs.LorePopup"
local ShowLore = require "mod.dialogs.ShowLore"
local QuestPopup = require "mod.dialogs.QuestPopup"
local ShowEquipInven = require "mod.dialogs.ShowEquipInven"
local ShowChatLog = require "mod.dialogs.ShowChatLog"
local UseItemDialog = require "mod.dialogs.UseItemDialog"
local TrapsSelect = require "mod.dialogs.TrapsSelect"
local SwiftHands = require "mod.dialogs.SwiftHands"
local ChronomancyContingency = require "mod.dialogs.talents.ChronomancyContingency"
local WandererSeed = require "mod.dialogs.WandererSeed"
local Addons = require "dialogs.Addons"

local registered_dialogs = {}
local function resetGame(w, h)
	mock_safe = { x = 0, y = 0, w = w or 800, h = h or 360 }
	registered_dialogs = {}
	_G.game = {
		w = mock_safe.w, h = mock_safe.h, turn = 100,
		__mod_info = { short_name = "tome" },
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		tooltip = { locked = false, empty = true, w = 200 },
		state = { unlockTalentCheck = function() return true end },
		party = { findMember = function() return {} end, countInventoryAble = function() return 1 end },
		uiset = { hotkeys_display_icons = { tiles = {} }, checkGameOption = function() return true end },
		onTickEnd = function(_, fn) fn() end,
		log = function() end,
		logPlayer = function() end,
		playSound = function() end,
		saveSettings = function() end,
		tooltipDisplayAtMap = function() end,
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
		replaceDialog = function(self, old, newd)
			self:unregisterDialog(old)
			self:registerDialog(newd)
		end,
		hasDialog = function(self, d) return self.dialogs[d] == true end,
	}
end
_G.world = { achiev_defs = {}, achieved = {} }
_G.dofile = function() end

local SIX_CFGS = { {320, 240, 1}, {320, 240, 2}, {800, 360, 1}, {800, 360, 2}, {1280, 800, 1}, {1280, 800, 2} }
local function assertDialogBounds(d, label, cfg, check_overlap)
	if d.reclampToSafeArea then d:reclampToSafeArea() end
	check(d.w <= cfg[1] and d.h <= cfg[2],
		("%s fits %dx%d dp=%d (got %dx%d)"):format(label, cfg[1], cfg[2], cfg[3], d.w, d.h))
	local vis = {}
	local ix, iy = d.ix or 0, d.iy or 0
	for _, u in ipairs(d.uis or {}) do
		if u.ui and not u.hidden and not u.ui.hide then
			local ux, uy = u.x or 0, u.y or 0
			local uw, uh = u.ui.w or 0, u.ui.h or 0
			check(ux >= ix - 1 and uy >= iy - 1,
				("%s child origin (%d,%d) >= (%d,%d) at %dx%d dp=%d"):format(label, ux, uy, ix, iy, cfg[1], cfg[2], cfg[3]))
			check(ux + uw <= ix + d.iw + 1,
				("%s child right %d <= ix+iw %d at %dx%d dp=%d"):format(label, ux + uw, ix + d.iw, cfg[1], cfg[2], cfg[3]))
			check(uy + uh <= iy + d.ih + 1,
				("%s child bottom %d <= iy+ih %d at %dx%d dp=%d"):format(label, uy + uh, iy + d.ih, cfg[1], cfg[2], cfg[3]))
			vis[#vis + 1] = { x = ux, y = uy, w = uw, h = uh, ui = u.ui }
		end
	end
	if check_overlap then
		for i = 1, #vis do
			for j = i + 1, #vis do
				local a, b = vis[i], vis[j]
				local ox = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
				local oy = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
				check(ox <= 0 or oy <= 0,
					("%s siblings #%d & #%d do not overlap (ox=%d, oy=%d) at %dx%d dp=%d"):format(label, i, j, ox, oy, cfg[1], cfg[2], cfg[3]))
			end
		end
	end
end

-- =========================================================================
-- 1. P1-5: Tab, Textbox, Button, Dialog popups (N4), GetText (N5), Scrollbars, SurfaceZone
-- =========================================================================
do
	-- 1a. Tab & Textbox >= 40-42dp on mobile, unchanged on desktop
	resetGame(800, 360)
	mock_mobile = true; mock_dp_scale = 1.0
	local tab_m = Tab.new{ title = "UI", fct = function() end }
	local tb_m = Textbox.new{ title = "Name: ", text = "", chars = 15, fct = function() end }
	check(tab_m.h >= 40, ("P1-5: Mobile Tab height >= 40dp (got %d)"):format(tab_m.h))
	check(tb_m.h >= 40, ("P1-5: Mobile Textbox height >= 40dp (got %d)"):format(tb_m.h))
	mock_mobile = false
	local tab_d = Tab.new{ title = "UI", fct = function() end }
	local tb_d = Textbox.new{ title = "Name: ", text = "", chars = 15, fct = function() end }
	check(tab_d.h < 40 and tb_d.h < 40, ("P1-5: Desktop Tab (%d) & Textbox (%d) unchanged"):format(tab_d.h, tb_d.h))
	mock_mobile = true

	-- 1b. Button narrow width scaling aligns with real C font:draw() clipping contract (R1-M6)
	screen_draws = {}
	local narrow_lbl = "Very Long Button Label Text"
	local nat_lbl_w = Base.font:size(narrow_lbl)
	local narrow_btn = Button.new{ text = narrow_lbl, width = 40, height = 44, fct = function() end }
	check(narrow_btn.tex.w == nat_lbl_w and narrow_btn.tex.w > narrow_btn.rw,
		("R1-M6: Narrow mobile Button requests unclipped texture width (%d == %d > rw %d)"):format(narrow_btn.tex.w, nat_lbl_w, narrow_btn.rw))
	narrow_btn:display(0, 0, 1, 0, 0)
	local scaled_fit = false
	for _, sd in ipairs(screen_draws) do
		if sd.scaled and sd.src_w == nat_lbl_w and sd.w and sd.w <= narrow_btn.rw + 0.01 then scaled_fit = true end
	end
	check(scaled_fit, "R1-M6: Narrow mobile Button scales full unclipped label into rw")

	-- N-B: Ultra-narrow Button edge bounds (0 < rw <= 8 scales proportionally; rw <= 0 skips text draw)
	screen_draws = {}
	local tiny_btn = Button.new{ text = "Very Long Label", width = 6, height = 44, fct = function() end }
	tiny_btn:display(0, 0, 1, 0, 0)
	local tiny_scaled = false
	for _, sd in ipairs(screen_draws) do
		if sd.scaled and sd.w and sd.w <= 6.01 then tiny_scaled = true end
	end
	check(tiny_scaled, "N-B: Mobile Button with 0 < force_w <= 8 still scales text proportionally into rw")
	screen_draws = {}
	local zero_btn = Button.new{ text = "Hidden", width = 0, height = 44, fct = function() end }
	zero_btn:display(0, 0, 1, 0, 0)
	check(#screen_draws == 0, ("N-B: Mobile Button with force_w <= 0 skips text draw (got %d draws)"):format(#screen_draws))

	-- 1c. Dialog popups at all 6 configs (N4 no +20px overflow, >=44dp buttons, scrollbar, R1-M3 multiButtonPopup never drops buttons)
	local long_msg = string.rep("Long mobile popup message line to wrap and scroll cleanly.\n", 60)
	for _, cfg in ipairs(SIX_CFGS) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		local d1 = Dialog:simplePopup("Notice", long_msg)
		local d2 = Dialog:simpleLongPopup("Long", long_msg, 600)
		local d3 = Dialog:yesnoPopup("Confirm", long_msg, function() end)
		local d4 = Dialog:yesnoLongPopup("Confirm Long", long_msg, 500, function() end)
		local d5 = Dialog:yesnocancelPopup("Choice", long_msg, function() end)
		local d6 = Dialog:yesnocancelLongPopup("Choice Long", long_msg, 500, function() end)
		local picked = nil
		local d7 = Dialog:multiButtonPopup("Pick", long_msg, {
			{ name = "Option Alpha Long", id = 1 },
			{ name = "Option Beta Long", id = 2 },
			{ name = "Option Gamma Long", id = 3 },
		}, nil, nil, function(c) picked = c and c.id end)
		-- R1-M3: All 3 buttons MUST exist & be reachable (either as Buttons or VariableList items)
		local reachable_n = 0
		if d7.c_choices_list then
			reachable_n = #(d7.c_choices_list.list or {})
			d7.c_choices_list.sel = 3
			d7.c_choices_list:onUse("left", "button")
		else
			local third_btn = nil
			for _, u in ipairs(d7.uis or {}) do
				if u.ui and u.ui.fct and u.ui.text then
					reachable_n = reachable_n + 1
					if reachable_n == 3 then third_btn = u.ui end
				end
			end
			if third_btn then third_btn.fct() end
		end
		check(reachable_n == 3 and picked == 3,
			("R1-M3: multiButtonPopup keeps 3/3 choices reachable at %dx%d dp=%d (got %d, picked=%s)"):format(cfg[1], cfg[2], cfg[3], reachable_n, tostring(picked)))
		for idx, d in ipairs({ d1, d2, d3, d4, d5, d6, d7 }) do
			assertDialogBounds(d, ("P1-5/N4 Popup #%d"):format(idx), cfg, true)
			if cfg[1] >= 800 and cfg[3] == 1 and not d.c_choices_list then
				for _, u in ipairs(d.uis or {}) do
					if u.ui and not u.hidden and u.ui.fct and u.ui.text then
						check(u.ui.h >= 44, ("P1-5: Popup #%d button height >= 44dp at %dx%d (got %d)"):format(idx, cfg[1], cfg[2], u.ui.h))
					end
				end
			end
			game:unregisterDialog(d)
		end
		check(d4.uis[1].ui.scrollbar ~= nil, ("P1-5: yesnoLongPopup enables scrollbar on tall text at %dx%d"):format(cfg[1], cfg[2]))
	end
	mock_dp_scale = 1.0

	-- N-A: Mobile multiButtonPopup scrollable VariableList keeps all >50 choices reachable (does not truncate at 50)
	resetGame(800, 360)
	local choices51 = {}
	for i = 1, 51 do choices51[i] = { name = "Choice #" .. i, id = i } end
	local picked51 = nil
	local d51 = Dialog:multiButtonPopup("Many Choices", "Pick one of 51 items", choices51, nil, nil, function(c) picked51 = c and c.id end)
	check(d51.c_choices_list ~= nil and #(d51.c_choices_list.list or {}) == 51,
		("N-A: Mobile multiButtonPopup retains all 51 items (got %d)"):format(d51.c_choices_list and #(d51.c_choices_list.list or {}) or -1))
	if d51.c_choices_list then
		d51.c_choices_list.sel = 51
		d51.c_choices_list:onUse("left", "button")
	end
	check(picked51 == 51, ("N-A: Mobile multiButtonPopup reaches item #51 (picked=%s)"):format(tostring(picked51)))
	game:unregisterDialog(d51)

	-- 1d. GetText N5: preserves original prompt title in MobileInputBar even when c_box.title is hidden on 320x240
	resetGame(320, 240)
	local gt = GetText.new("Character Name", "Enter a very long prompt description for your hero name", 2, 25, function() end)
	check(gt.c_box.title == "", "N5: Ultra-narrow GetText hides inline c_box.title to fit 320px")
	check(gt.c_box._mobile_input_title == "Enter a very long prompt description for your hero name",
		"N5: GetText preserves original prompt title on c_box._mobile_input_title")
	local bar = gt.c_box:openMobileInputBar()
	check(bar ~= nil and bar._label_text == "Enter a very long prompt description for your hero name",
		"N5: MobileInputBar receives original GetText prompt title")
	bar:cancel()

	-- 1e. Scrollbar visibility when unfocused & exact max formula (List, TreeList, ListColumns, VariableList, SurfaceZone)
	resetGame(800, 360)
	local items20 = {}
	for i = 1, 20 do items20[i] = { name = "Item " .. i } end
	local lst = List.new{ width = 200, height = 180, scrollbar = true, list = items20, fct = function() end }
	lst.focused = false
	local function checkUnfocusedThumb(widget, name)
		local bar = widget.scrollbar
		local texture = bar.sel.t
		local draw, drawn = texture.toScreenFull, 0
		texture.toScreenFull = function(self, x, y, w, h, ...)
			drawn = drawn + 1
			check(x >= widget.w-bar.w and x+w <= widget.w and w > 0 and h > 0
				and y+h == widget.h-bar.bottom.h, name.." thumb reaches the bottom inside its track")
			return draw(self, x, y, w, h, ...)
		end
		widget:touchScroll(-9999)
		widget:display(0, 0, 1)
		texture.toScreenFull = draw
		check(drawn == 1, "P1-5: Mobile "..name.." renders scrollbar when unfocused")
	end
	checkUnfocusedThumb(lst, "List")
	check(lst.scrollbar.max == lst.max - lst.max_display and lst.scrollbar.pos == lst.scrollbar.max,
		("P1-5: Mobile List scrollbar reaches 100%% at bottom (pos=%d, max=%d)"):format(lst.scrollbar.pos, lst.scrollbar.max))

	local tree20 = {}
	for i = 1, 20 do tree20[i] = { name = "Node " .. i } end
	local tl = TreeList.new{ width = 200, height = 180, scrollbar = true, columns = {{ width = 100, display_prop = "name" }}, tree = tree20, fct = function() end }
	tl.focused = false
	checkUnfocusedThumb(tl, "TreeList")
	check(tl.scrollbar.max == tl.max - tl.max_display and tl.scrollbar.pos == tl.scrollbar.max,
		("P1-5: Mobile TreeList scrollbar reaches 100%% at bottom (pos=%d, max=%d)"):format(tl.scrollbar.pos, tl.scrollbar.max))

	local lc = ListColumns.new{ width = 200, height = 180, scrollbar = true, columns = {{ name = "Name", width = 100, display_prop = "name" }}, list = items20, fct = function() end }
	lc.focused = false
	local lc_sb_drawn = 0
	lc.scrollbar.display = function() lc_sb_drawn = lc_sb_drawn + 1 end
	lc:display(0, 0, 1, 0, 0)
	check(lc_sb_drawn == 1, "P1-5: Mobile ListColumns renders scrollbar when unfocused")

	local vl = VariableList.new{ width = 200, max_height = 120, min_items_shown = 0, min_item_h = 40, list = items20, fct = function() end }
	vl.focused = false
	local vl_sb_drawn = 0
	vl.scrollbar.display = function() vl_sb_drawn = vl_sb_drawn + 1 end
	vl:touchScroll(-9999)
	vl:display(0, 0, 1, 0, 0)
	check(vl_sb_drawn == 1, "P1-5: Mobile VariableList renders scrollbar when unfocused")
	check(vl.scrollbar.max == vl._total_h - vl.h and vl.scrollbar.pos == vl.scrollbar.max,
		("P1-5: VariableList scrollbar.max == total_h - h and reaches 100%% (pos=%d, max=%d)"):format(vl.scrollbar.pos, vl.scrollbar.max))
	-- R1-N2: Desktop VariableList scrollbar.max remains completely unchanged
	mock_mobile = false
	local vl_d = VariableList.new{ width = 200, max_height = 120, min_items_shown = 0, list = items20, fct = function() end }
	check(vl_d.scrollbar.max == vl_d._total_h,
		("R1-N2: Desktop VariableList scrollbar.max unchanged (%d == %d)"):format(vl_d.scrollbar.max, vl_d._total_h))
	mock_mobile = true

	draw_quads = {}
	local sz = SurfaceZone.new{ width = 200, height = 150, content_w = 200, content_h = 450 }
	sz:display(0, 0, 1, 0, 0)
	check(#draw_quads >= 2, "P1-5: Mobile SurfaceZone draws subtle edge scroll indicator when content_h > h")
	mock_mobile = false
	draw_quads = {}
	sz:display(0, 0, 1, 0, 0)
	check(#draw_quads == 0, "P1-5: Desktop SurfaceZone draws 0 mobile scroll indicator quads")
	mock_mobile = true
end

-- =========================================================================
-- 2. P1-6: GameOptions, VideoOptions, LorePopup, ShowLore, QuestPopup, ShowEquipInven Equipped List
-- =========================================================================
do
	-- 2a. GameOptions deducts c_tabs.h and enables scrollbar on descriptions
	resetGame(800, 360)
	local go = GameOptions.new()
	check(go.c_tabs.h + go.c_list.h <= go.ih,
		("P1-6: GameOptions c_tabs.h (%d) + c_list.h (%d) <= ih (%d)"):format(go.c_tabs.h, go.c_list.h, go.ih))
	check(go.c_tabs.h + go.c_desc.h <= go.ih,
		("P1-6: GameOptions c_tabs.h (%d) + c_desc.h (%d) <= ih (%d)"):format(go.c_tabs.h, go.c_desc.h, go.ih))
	check(go.list[1] and go.list[1].zone and go.list[1].zone.scrollbar ~= nil,
		"P1-6: GameOptions item description Textzone has scrollbar enabled on mobile")

	-- 2b. VideoOptions hides desktop-only options on Android, keeps them on desktop
	mock_android = true
	local vo_a = VideoOptions.new()
	local vo_names_a = {}
	for _, it in ipairs(vo_a.list) do vo_names_a[tostring(it.name:toString()):removeColorCodes()] = true end
	check(not vo_names_a["Resolution"] and not vo_names_a["Mouse cursor"] and not vo_names_a["Requested Window Position"],
		"P1-6: VideoOptions hides Resolution, Mouse cursor, Requested Window Position on Android")
	check(vo_names_a["Screen Zoom"] and vo_names_a["Requested FPS"],
		"P1-6: VideoOptions keeps Screen Zoom & Requested FPS on Android")
	mock_android = false; mock_mobile = false
	local vo_d = VideoOptions.new()
	local vo_names_d = {}
	for _, it in ipairs(vo_d.list) do vo_names_d[tostring(it.name:toString()):removeColorCodes()] = true end
	check(vo_names_d["Resolution"] and vo_names_d["Mouse cursor"] and vo_names_d["Requested Window Position"],
		"P1-6: Desktop VideoOptions keeps all desktop options unchanged")
	mock_android = true; mock_mobile = true

	-- 2c. LorePopup, ShowLore, QuestPopup at 320x240 and 800x360
	resetGame(320, 240)
	local lore_obj = { name = "Ancient Tome", lore = string.rep("Long ancient lore entry text.\n", 25), order = 1, category = "History" }
	local lp = LorePopup.new(lore_obj, 600, 0.8)
	check(lp.w <= 320 and lp.h <= 240, ("P1-6: LorePopup clamped to 320x240 (got %dx%d)"):format(lp.w, lp.h))
	check(lp.b_close ~= nil and lp.c_text.scrollbar ~= nil, "P1-6: LorePopup mobile adds Close button & scrollbar")

	check(lp.c_text.color.r == 0x3a and lp.c_text.color.g == 0x35 and lp.c_text.color.b == 0x33,
		"LorePopup keeps dark ink on the original light parchment")
	-- Exercise the shipped skin without replacing other mock frame definitions.
	local skins = {}
	setfenv(assert(loadfile("game/engines/default/data/gfx/ui/definitions/default.lua")), skins)()
	local palette = assert(skins.parchment.lore_palette)
	Base.ui_conf.parchment.lore_palette = palette
	local note = {name="Scrap", lore="Before #FIREBRICK#pain#LAST# after"}
	local dark = LorePopup.new(note, 240)
	check(dark.c_text.color == palette.text and dark.c_text.color.r > 200 and dark.c_text.color.g > 200,
		"LorePopup uses light text on the dark Web parchment")
	check(dark.title:find(palette.title.."Scrap", 1, true) and
		dark.c_text.text:find(palette.firebrick.."pain#LAST# after", 1, true) and note.lore:find("#FIREBRICK#"),
		"LorePopup keeps translated title, emphasis reset and source lore intact")
	note.text_color = {r=255, g=255, b=255}
	local custom = LorePopup.new(note, 240)
	check(custom.c_text.color == note.text_color and custom.c_text.text:find("#FIREBRICK#"),
		"LorePopup respects explicit text colours")
	note.special_ui = "tombstone"
	Base.ui_conf.tombstone = makeSkinConf()
	local stone = LorePopup.new(note, 240)
	check(stone.c_text.color == note.text_color and stone.title:find("#0080FF#Scrap", 1, true),
		"LorePopup leaves other skins alone")
	Base.ui_conf.tombstone, Base.ui_conf.parchment.lore_palette = nil, nil

	local lore_actor = {
		lore_defs = { lore_obj }, additional_lore_nb = 0, lore_known = { [1] = true },
		getLore = function() return lore_obj end,
	}
	local sl = ShowLore.new("Lore", lore_actor)
	check(sl.c_list.click_select == true, "P1-6: ShowLore enables click_select on mobile")
	check(sl.c_search.w <= sl.c_list.w + 4, "P1-6: ShowLore search box fits half_w at 320x240")
	sl.c_list.prevclick = 1; sl.c_list.prevclick_item = sl.list[1]
	sl:search("Ancient")
	check(sl.c_list.prevclick == nil and sl.c_list.prevclick_item == nil, "P1-6: ShowLore search clears prevclick/prevclick_item")

	local qp = QuestPopup.new({ id = "q1", name = "Save Derth From Lightning", popup_text = { [-1] = string.rep("Details line.\n", 15) } }, -1)
	check(qp.w <= 320 and qp.h <= 240, ("P1-6: QuestPopup clamped from 666 to <=320x240 (got %dx%d)"):format(qp.w, qp.h))
	check(qp.b_close ~= nil and qp.b_journal ~= nil and qp.c_info.scrollbar ~= nil,
		"P1-6: QuestPopup mobile adds Close/Journal buttons & scrollbar")

	-- 2d. ShowEquipInven mobile Equipped list view + live tinker + switchSets + takeoff sync
	resetGame(800, 360)
	local function makeObj(name, slot, opts)
		opts = opts or {}
		return {
			name = name, type = opts.type or "armor", subtype = opts.subtype or "heavy",
			encumber = 1,
			wielded = opts.wielded, is_tinker = opts.is_tinker, tinkered = opts.tinkered,
			_tinker = opts.attached_tinker,
			getName = function(self) return self.name end,
			getDisplayString = function() return "" end,
			getDisplayColor = function() return { 255, 255, 255 } end,
			getDesc = function(self) return tstring{ "Desc: " .. self.name } end,
			getNumber = function() return 1 end,
			isIdentified = function() return true end,
			forAllStack = function(self, fn) fn(self) end,
			wornInven = function() return slot end,
			getTinker = function(self) return self._tinker end,
			canUseObject = function() return opts.usable == true end,
		}
	end
	local tinker_obj = makeObj("Focus Lens", nil, { is_tinker = true, tinkered = true, wielded = true })
	local main_sword = makeObj("Iron Longsword", "MAINHAND", { type = "weapon", wielded = true })
	local off_bow = makeObj("Ash Longbow", "MAINHAND", { type = "weapon", wielded = false })
	local ring1 = makeObj("Copper Ring", "FINGER", { wielded = true })
	local armor1 = makeObj("Iron Mail", "BODY", { wielded = true, attached_tinker = tinker_obj })
	local bag_potion = makeObj("Healing Infusion", nil, { usable = true })

	local inv_bag = { worn = false, max = 20, [1] = bag_potion }
	local inv_main = { worn = true, max = 1, [1] = main_sword }
	local inv_qs_main = { worn = true, max = 1, [1] = off_bow }
	local inv_finger = { worn = true, max = 2, [1] = ring1 }
	local inv_body = { worn = true, max = 1, [1] = armor1 }

	local eq_actor = {
		INVEN_INVEN = 1,
		off_weapon_slots = false,
		inven_def = {
			[1] = { short_name = "INVEN", name = "Inventory", is_worn = false },
			[2] = { short_name = "MAINHAND", name = "Main hand", is_worn = true },
			[3] = { short_name = "FINGER", name = "Finger", is_worn = true },
			[4] = { short_name = "BODY", name = "Body", is_worn = true },
			[5] = { short_name = "QS_MAINHAND", name = "Off-set Main", is_worn = true },
		},
		inven = { [1] = inv_bag, [2] = inv_main, [3] = inv_finger, [4] = inv_body, [5] = inv_qs_main },
		getInven = function(self, id)
			if type(id) == "table" then return id end
			if id == "INVEN" then return self.inven[1] end
			if id == "MAINHAND" then return self.inven[2] end
			if id == "FINGER" then return self.inven[3] end
			if id == "BODY" then return self.inven[4] end
			return self.inven[id]
		end,
		attr = function() return false end,
		getName = function() return "Hero" end,
		getEncumbrance = function() return 10 end,
		getMaxEncumbrance = function() return 100 end,
		quickSwitchWeapons = function(self)
			self.off_weapon_slots = not self.off_weapon_slots
			local tmp = self.inven[2][1]
			self.inven[2][1] = self.inven[5][1]
			self.inven[5][1] = tmp
		end,
		doTakeoff = function(self, inven, idx, o)
			local tbl = self:getInven(inven)
			if tbl and tbl[idx] == o then
				table.remove(tbl, idx)
				o.wielded = false
				inv_bag[#inv_bag + 1] = o
			end
		end,
		doTakeoffTinker = function(self, base_o, t_o)
			if base_o and base_o._tinker == t_o then
				base_o._tinker = nil
				t_o.tinkered = false
				inv_bag[#inv_bag + 1] = t_o
			end
		end,
		sortInven = function() end,
	}

	local sei = ShowEquipInven.new("Inventory", eq_actor, nil, function() end)
	check(sei._mobile_btn_h >= 40, ("P1-5: ShowEquipInven mobile bottom bar height >= 40dp (got %d)"):format(sei._mobile_btn_h))
	check(sei.c_equip_view_tab ~= nil and sei.c_equipped_list ~= nil, "P1-6: ShowEquipInven mobile creates Equipped list view tab & ListColumns")
	check(sei.c_equipped_list.row_height >= 36, ("P1-6: Equipped list row height >= 36dp (got %d)"):format(sei.c_equipped_list.row_height))

	-- Switch into Equipped list mode
	sei:setMobileEquipViewMode("equipped")
	check(sei.mobile_equip_view_mode == "equipped", "P1-6: setMobileEquipViewMode switches to 'equipped'")
	local found_sword, found_ring, found_tinker, found_qs = false, false, false, false
	local ring_row, tinker_row
	for _, r in ipairs(sei.c_equipped_list.list) do
		if r.object == main_sword then found_sword = true end
		if r.object == ring1 then found_ring = true; ring_row = r end
		if r.object == tinker_obj then found_tinker = true; tinker_row = r end
		if r.object == off_bow then found_qs = true end
	end
	check(found_sword and found_ring and found_tinker and not found_qs,
		"P1-6: Equipped list includes worn sword, ring, attached tinker, and excludes hidden QS_ set")

	-- Select sword, then switchSets("off") -> list refreshes to off_bow and clears stale main_sword selection!
	sei:select({ object = main_sword, inven = 2, item = 1 }, true)
	check(sei.selected_obj == main_sword, "P1-6: Selecting equipped sword updates selected_obj")
	sei:switchSets("off")
	check(sei.selected_obj == nil, "P1-6: switchSets clears stale main_sword selection")
	local has_bow_after = false
	for _, r in ipairs(sei.c_equipped_list.list) do if r.object == off_bow then has_bow_after = true end end
	check(has_bow_after, "P1-6: switchSets immediately refreshes Equipped list to show Ash Longbow")

	-- Select & detach tinker via bottom bar action -> synced immediately with zero stale reference
	sei:select({ object = tinker_row.object, inven = tinker_row.inven, item = tinker_row.item }, true)
	check(sei:mobileRunAction("tinker-remove") == true, "P1-6: Detach tinker succeeds from Equipped list")
	local still_tinker = false
	for _, r in ipairs(sei.c_equipped_list.list) do if r.object == tinker_obj then still_tinker = true end end
	check(not still_tinker and sei.selected_obj == nil, "P1-6: Detached tinker removed from Equipped list with zero stale ref")

	-- Select & take off ring via bottom bar action -> synced immediately
	sei:select({ object = ring_row.object, inven = ring_row.inven, item = ring_row.item }, true)
	check(sei:mobileRunAction("takeoff") == true, "P1-6: Take off ring succeeds from Equipped list")
	local still_ring = false
	for _, r in ipairs(sei.c_equipped_list.list) do if r.object == ring1 then still_ring = true end end
	check(not still_ring and sei.selected_obj == nil, "P1-6: Removed ring cleared from Equipped list with zero stale ref")

	-- R1-M4: Stale row in c_equipped_list & stale object during hotkey bind confirmation are rejected safely
	eq_actor.hotkey = {}
	eq_actor.nb_hotkey_pages = 2
	eq_actor.hotkey_page = 1
	game.player = eq_actor
	game.getPlayer = function() return eq_actor end
	local stale_row = { object = off_bow, inven = 2, item = 1 }
	inv_main[1] = nil -- externally remove item before tapping stale row
	sei.c_equipped_list.on_select(stale_row)
	check(sei.selected_obj == nil, "R1-M4: Selecting stale row in Equipped list clears selection instead of holding dead ref")
	sei.c_equipped_list.fct(stale_row)
	check(sei.selected_obj == nil, "R1-M4: Activating stale row in Equipped list clears selection instead of holding dead ref")
	inv_main[1] = off_bow
	sei:refreshMobileEquippedList()
	sei:select({ object = off_bow, inven = 2, item = 1 }, true)
	check(sei:mobileBindHotkeyDialog({ object = off_bow, inven = 2, item = 1 }) == true, "R1-M4: Hotkey bind dialog opens for live equipped item")
	local bind_dlg = sei._mobile_bind_dialog
	inv_main[1] = nil -- item vanishes before player taps slot 1
	if bind_dlg._slot_buttons and bind_dlg._slot_buttons[1] then
		bind_dlg._slot_buttons[1].fct()
	elseif bind_dlg.c_slots_list then
		bind_dlg.c_slots_list.sel = 1
		bind_dlg.c_slots_list:onUse("left", "button")
	end
	check(eq_actor.hotkey[1] == nil, "R1-M4: Hotkey bind confirmation refuses to bind externally removed item")
	inv_main[1] = off_bow

	-- R1-M4 & R2-M1: ShowEquipInven (doll & equipped views) + hotkey bind dialog fit all 6 configs with zero overlap
	for _, cfg in ipairs(SIX_CFGS) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		game.player = eq_actor
		game.getPlayer = function() return eq_actor end
		local d_eq = ShowEquipInven.new("Inventory", eq_actor, nil, function() end)
		assertDialogBounds(d_eq, "R2-M1 ShowEquipInven(doll)", cfg, true)
		d_eq:setMobileEquipViewMode("equipped")
		assertDialogBounds(d_eq, "R2-M1 ShowEquipInven(equipped)", cfg, true)
		d_eq:mobileBindHotkeyDialog({ object = off_bow, inven = 2, item = 1 })
		assertDialogBounds(d_eq._mobile_bind_dialog, "R1-M4 HotkeyBindDialog", cfg, true)
		game:unregisterDialog(d_eq._mobile_bind_dialog)
		game:unregisterDialog(d_eq)
	end
	mock_dp_scale = 1.0
end

-- =========================================================================
-- 3. P2-1 / P2-2: MobileInputBar draft, GameMenu, ShowChatLog, Long-tail dialogs, Addons, zh_hans
-- =========================================================================
do
	-- 3a. MobileInputBar preserves draft on keyboard_hidden & app_background, clears on cancel/done
	resetGame(800, 360)
	local src_tb = Textbox.new{ title = "Tag: ", text = "old", chars = 15, fct = function() end }
	local b1 = MobileInputBar.open(src_tb)
	b1.c_input:setText("draft_text")
	mock_time = mock_time + 500
	MobileInputBar.onScreenKeyboardHidden()
	check(src_tb.text == "old" and src_tb._mobile_ime_draft == "draft_text",
		"P2-1: MobileInputBar preserves draft on keyboard_hidden without overwriting source.text")
	local b2 = MobileInputBar.open(src_tb)
	check(b2.c_input.text == "draft_text", "P2-1: Reopening MobileInputBar restores preserved draft")
	MobileInputBar.closeActive("app_background")
	check(src_tb._mobile_ime_draft == "draft_text", "P2-1: App background preserves draft")
	local b3 = MobileInputBar.open(src_tb)
	b3:cancel()
	check(src_tb._mobile_ime_draft == nil, "P2-1: Explicit Cancel clears draft")
	local b4 = MobileInputBar.open(src_tb)
	b4.c_input:setText("final_val")
	b4:commit()
	check(src_tb.text == "final_val" and src_tb._mobile_ime_draft == nil, "P2-1: Commit applies text and clears draft")

	-- R2-M2 / R1-N3: External Textbox:setText() and direct .text mutation invalidate preserved draft
	local b5 = MobileInputBar.open(src_tb)
	b5.c_input:setText("Al")
	mock_time = mock_time + 500
	MobileInputBar.onScreenKeyboardHidden()
	check(src_tb._mobile_ime_draft == "Al", "R2-M2: Draft 'Al' preserved on keyboard hide")
	src_tb:setText("Elrond")
	check(src_tb._mobile_ime_draft == nil and src_tb._mobile_ime_draft_base == nil, "R2-M2: External setText() clears stale draft")
	local b6 = MobileInputBar.open(src_tb)
	check(b6.c_input.text == "Elrond", ("R2-M2: Reopened MobileInputBar reflects external setText ('%s')"):format(b6.c_input.text))
	b6.c_input:setText("HalfTyped")
	MobileInputBar.closeActive("app_background")
	src_tb.text = "DirectOverride"
	local b7 = MobileInputBar.open(src_tb)
	check(b7.c_input.text == "DirectOverride", ("R1-N3: Direct .text mutation invalidates stale draft via base check ('%s')"):format(b7.c_input.text))
	b7:cancel()

	-- 3b. GameMenu hides Key Bindings on Android, keeps on desktop
	mock_mobile = true; mock_android = true
	local gm_a = GameMenu.new({ "resume", "keybinds", "keybinds_all", "video", "quit" })
	local has_kb_a = false
	for _, it in ipairs(gm_a.list) do if it._key == "keybinds" or it._key == "keybinds_all" then has_kb_a = true end end
	check(not has_kb_a, "P2-1: GameMenu hides Key Bindings on Android")
	mock_mobile = false; mock_android = false
	local gm_d = GameMenu.new({ "resume", "keybinds", "video", "quit" })
	local has_kb_d = false
	for _, it in ipairs(gm_d.list) do if it._key == "keybinds" then has_kb_d = true end end
	check(has_kb_d, "P2-1: Desktop GameMenu retains Key Bindings")
	mock_mobile = true; mock_android = true

	-- 3c. ShowChatLog touchScroll + scrollbar positioned below title/tabs (no overlap)
	resetGame(800, 360)
	local log_lines = {}
	for i = 1, 40 do log_lines[i] = { str = "Combat log line #" .. i, src = {} } end
	local fake_log = {
		getLogLast = function() return 100 end,
		getLog = function() return log_lines end,
		getLines = function() return log_lines end,
	}
	local fake_chat = { channels = {}, registerTalkEvents = function() end, unregisterTalkEvents = function() end }
	local scl = ShowChatLog.new("Message Log", nil, fake_log, fake_chat)
	local sb_y_drawn = nil
	scl.scrollbar.display = function(self, sx, sy) sb_y_drawn = sy end
	scl:innerDisplay(10, 20, 1, 10, 20)
	check(sb_y_drawn == 20 + scl.iy + scl.start_y,
		("P2-1: ShowChatLog scrollbar starts below title & tabs (got %s vs %d)"):format(tostring(sb_y_drawn), 20 + scl.iy + scl.start_y))
	local tt = scl:findTouchTarget(100, scl.iy + scl.start_y + 20)
	check(tt ~= nil and type(tt.touch_scroll) == "function", "P2-1: ShowChatLog findTouchTarget returns scrollable target")
	local before_scroll = scl.scroll
	tt.touch_scroll(200) -- drag down -> scroll up toward older lines
	check(scl.scroll < before_scroll, ("P2-1: ShowChatLog touchScroll scrolls log (%d -> %d)"):format(before_scroll, scl.scroll))

	-- 3d. Long-tail dialogs across all 6 configs (320x240, 800x360, 1280x800 x dp=1/dp=2) with real reclampToSafeArea + non-overlap
	for _, cfg in ipairs(SIX_CFGS) do
		mock_dp_scale = cfg[3]
		resetGame(cfg[1], cfg[2])
		local u_obj = {
			getName = function() return "Very Long Potion Name" end,
			getNumber = function() return 1 end,
			isIdentified = function() return true end,
			isUnique = function() return false end,
			wornInven = function() return nil end,
			canUseObject = function() return true end,
			getDesc = function() return tstring{ "Potion desc" } end,
		}
		local u_act = {
			INVEN_INVEN = 1,
			getInven = function() return { worn = false, [1] = u_obj } end,
			attr = function() return false end,
			getName = function() return "Hero" end,
		}
		game.player = u_act
		local uid = UseItemDialog.new(true, u_act, u_obj, 1, 1, function() end)
		check(uid.b_close ~= nil, "P2-2: UseItemDialog has Close button")
		assertDialogBounds(uid, "P2-2 UseItemDialog", cfg, true)

		local sa = ShowAchievements.new("Achievements", { achievements = {} })
		check(sa.b_close ~= nil and sa.c_desc.h > 0, ("P2-2: ShowAchievements has Close & desc h (%d)"):format(sa.c_desc.h))
		assertDialogBounds(sa, "R1-M5 ShowAchievements", cfg, true)

		local trap_act = {
			turn_procs = {},
			getTalentLevelRaw = function() return 3 end,
			getTalentLevel = function() return 3 end,
			knowTalent = function() return false end,
			canLearnTalent = function() return true, false end,
			getTalentFromId = function(_, id) return { id = id, name = id } end,
			getTalentFullDescription = function() return "Trap desc" end,
			talentDialogReturn = function() end,
		}
		local ts = TrapsSelect.new("Select Traps", trap_act, "Pick traps", { id = "T_TRAP" }, 2, { T_BEAR = 1, T_POISON = 2 })
		check(ts.b_confirm ~= nil and ts.b_close ~= nil, "P2-2: TrapsSelect has Confirm/Close")
		assertDialogBounds(ts, "R1-M5 TrapsSelect", cfg, true)

		local sh_act = {
			INVEN_SWIFT_HANDS = 2, INVEN_INVEN = 1,
			getInven = function(_, id) return { max = 2 } end,
		}
		local sh = SwiftHands.new(sh_act)
		check(sh.b_close ~= nil and sh.c_desc.h > 0, "P2-2: SwiftHands has Close & desc h")
		assertDialogBounds(sh, "R1-M5 SwiftHands", cfg, true)

		local cc_act = {
			talents_def = {},
			knowTalent = function() return false end,
		}
		local cc = ChronomancyContingency.new(cc_act)
		check(cc.b_select ~= nil and cc.b_close ~= nil and cc.c_list.click_select == true, "P2-2: ChronomancyContingency has Select/Close/click_select")
		assertDialogBounds(cc, "P2-2 ChronomancyContingency", cfg, true)

		local ws = WandererSeed.new({}, {}, function() end)
		check(ws.b_play ~= nil, "P2-2: WandererSeed has Play!")
		assertDialogBounds(ws, "R1-M5/R2-M3 WandererSeed(random)", cfg, true)
		ws:swapMode("seed")
		assertDialogBounds(ws, "R1-M5/R2-M3 WandererSeed(seed)", cfg, true)
	end
	mock_dp_scale = 1.0

	-- 3e. Addons.lua: .teaac deletion lists sibling addons & offers Restart Now button
	resetGame(800, 360)
	core.game.listUserImportedAddons = function() return { "my_pack.teaac" } end
	core.game.deleteUserImportedAddon = function(bn) return bn == "my_pack.teaac" end
	core.game.getAddonImportGeneration = function() return 1 end
	local popups_seen = {}
	local orig_ynlp = Dialog.yesnoLongPopup
	Dialog.yesnoLongPopup = function(self, title, msg, w, cb, yes_t, no_t)
		popups_seen[#popups_seen + 1] = { title = title, msg = msg, cb = cb, yes_t = yes_t, no_t = no_t }
	end
	local fake_addons_dlg = setmetatable({
		_user_imported_set = { ["my_pack.teaac"] = true },
		list = {
			{
				adds = {
					{ short_name = "sub_a", long_name = "Addon Alpha", teaa = "/addons/my_pack.teaac", teaac = "tome-sub_a" },
					{ short_name = "sub_b", long_name = "Addon Beta", teaa = "/addons/my_pack.teaac", teaac = "tome-sub_b" },
				},
			},
		},
		getLiveSelectedAddon = function(self) return self.list[1].adds[1] end,
		regen = function() end,
	}, { __index = Addons })
	fake_addons_dlg:onMobileDeleteAddon()
	check(#popups_seen == 1 and popups_seen[1].msg:find("Addon Alpha", 1, true) and popups_seen[1].msg:find("Addon Beta", 1, true),
		"P2-2: Deleting .teaac bundle lists all sibling addons inside that bundle")
	show_main_menu_calls = 0
	popups_seen[1].cb(true)
	check(#popups_seen == 2 and popups_seen[2].yes_t == "Restart Now",
		"P2-2: Deleting addon offers quick Restart Now prompt")
	popups_seen[2].cb(true)
	check(show_main_menu_calls == 1, "P2-2: Confirming Restart Now invokes util.showMainMenu()")
	Dialog.yesnoLongPopup = orig_ynlp

	-- 3f. zh_hans locale loading & Batch 70 translations
	I18N:loadLocale("game/engines/default/data/locales/engine/zh_hans.lua")
	I18N:loadLocale("game/modules/tome/data/locales/zh_hans.lua")
	I18N:setLocale("zh_hans")
	for _, k in ipairs({ "Equipped", "Slot", "Tinker", "Empty", "Journal", "Select", "Addon Deleted", "Restart Now" }) do
		local tr = _t(k)
		check(type(tr) == "string" and tr ~= k, ("Batch 70 zh_hans translates %q -> %q"):format(k, tostring(tr)))
	end
	I18N:setLocale("en_US")
end

-- =========================================================================
-- 4. AI-5: 100% Behavior-Equivalent aiTalentTactics & aiTalentTargets -> project
-- =========================================================================
do
	local class_mod = require "engine.class"
	local DamageType = {
		FIRE = 1,
		exists = function() return nil end,
		projectingFor = function() end,
	}
	package.loaded["engine.DamageType"] = DamageType
	package.loaded["engine.interface.ActorResource"] = { resources_def = {} }
	package.loaded["engine.Astar"] = require "engine.Astar"
	local Target = require "engine.Target"
	_G.engine = { Target = Target, Map = package.loaded["engine.Map"] }
	local ActorProject = require "engine.interface.ActorProject"
	local EngActorAI = require "engine.interface.ActorAI"
	local TomeActorAI = require "mod.class.interface.ActorAI"

	-- Extract real Actor:hasTalentCheck & Actor:fireTalentCheck behavior on test actor
	local actor_src = assert(io.open("game/modules/tome/class/Actor.lua", "r")):read("*a")
	check(actor_src:find("function _M:hasTalentCheck%(event%)") ~= nil, "AI-5: Actor:hasTalentCheck exists in Actor.lua")

	-- 4a. Fixed-seed equivalence + zero clone when no hook & no callbackOnAITalentTactics
	local orig_clone = table.clone
	local deep_clone_calls = 0
	table.clone = function(t, deep)
		if deep then deep_clone_calls = deep_clone_calls + 1 end
		return orig_clone(t, deep)
	end

	local function makeTacticalActor(opts)
		opts = opts or {}
		local foe = opts.foe or {
			uid = 200, name = "Hero", x = 5, y = 5, dead = false, aiDHash = 1,
			attr = function() return nil end,
			combatGetResist = function() return 20 end,
			combatGetAffinity = function() return 0 end,
			canBe = function() return true, 100 end,
		}
		local act = {
			uid = 100, name = "Boss", x = 2, y = 5, dead = false, aiOHash = 1,
			AI_TACTICAL_CACHE_TURNS = 0,
			AI_TACTICS = TomeActorAI.AI_TACTICS,
			aiSubstDamtypes = {},
			ai_state = {},
			ai_target = { actor = foe },
			sustain_talents = {},
			_cb_active = opts.has_cb or false,
			hasHook = function(self, h) return class_mod.hasHook(self, h) end,
			triggerHook = function(self, hd) return class_mod.triggerHook(self, hd) end,
			hasTalentCheck = function(self, ev) return ev == "callbackOnAITalentTactics" and self._cb_active end,
			fireTalentCheck = function(self, ev, hd)
				if ev == "callbackOnAITalentTactics" and opts.cb_fn then
					opts.cb_fn(self, hd)
				end
			end,
			getTalentRequiresTarget = function() return true end,
			reactionToward = function(self, other) return other == self and 100 or -100 end,
			isTalentActive = function() return false end,
			attr = function() return nil end,
			getTalentTarget = function(_, t) return t.target end,
			combatGetDamageIncrease = function() return 10 end,
			combatGetResistPen = function() return 0 end,
			aiTalentTargets = function() return { foe }, 100, 100, nil end,
		}
		return act, foe
	end

	-- Single-key tactical with no hook & no callback -> safely skips deep clone (provably order-invariant!)
	local single_tactical = { attack = { FIRE = 2 } }
	local single_def = { id = "T_FLAME_SINGLE", mode = "activated", tactical = single_tactical }
	local boss, foe = makeTacticalActor()

	boss.hasHook = nil
	deep_clone_calls = 0
	local base_single = TomeActorAI.aiTalentTactics(boss, single_def, foe)
	local base_single_clones = deep_clone_calls

	boss._turn_ai_tactical = nil
	boss.hasHook = function(_, h) return class_mod:hasHook(h) end
	deep_clone_calls = 0
	local opt_single = TomeActorAI.aiTalentTactics(boss, single_def, foe)
	check(base_single_clones >= 1 and deep_clone_calls == 0,
		("R1-M1: Single-key tactical with no hook/callback skips deep clone (base=%d, opt=%d)"):format(base_single_clones, deep_clone_calls))
	check(opt_single.attack == base_single.attack,
		("R1-M1: Single-key tactical score 100%% identical (%.4f == %.4f)"):format(opt_single.attack, base_single.attack))
	check(single_tactical.attack.FIRE == 2, "R1-M1: Static single-key tactical table strictly untouched")

	-- Multi-key order-sensitive tactical -> MUST deep-clone to preserve exact LuaJIT pairs() traversal & RNG order!
	local rng_calls = 0
	local seed_state = 12345
	local eval_order = {}
	local function nextSeed(tag)
		rng_calls = rng_calls + 1
		eval_order[#eval_order + 1] = tag
		seed_state = (seed_state * 1103515245 + 12345) % 2147483648
		return (seed_state % 100) / 100
	end
	local multi_tactical = {
		attack = function(self, t, aitarget) return 1 + nextSeed("attack") end,
		disable = function(self, t, aitarget) return 2 + nextSeed("disable") end,
		buff = function(self, t, aitarget) return 0.5 + nextSeed("buff") end,
	}
	local multi_def = { id = "T_MULTI_ORDER", mode = "activated", tactical = multi_tactical }

	local b_base = makeTacticalActor()
	b_base.hasHook = nil
	seed_state = 98765; rng_calls = 0; eval_order = {}
	local r_base = TomeActorAI.aiTalentTactics(b_base, multi_def, foe)
	local rc_base, ord_base = rng_calls, table.concat(eval_order, ",")

	local b_opt = makeTacticalActor()
	seed_state = 98765; rng_calls = 0; eval_order = {}
	deep_clone_calls = 0
	local r_opt = TomeActorAI.aiTalentTactics(b_opt, multi_def, foe)
	local rc_opt, ord_opt = rng_calls, table.concat(eval_order, ",")
	check(deep_clone_calls >= 1, ("R1-M1: Multi-key tactical retains deep clone to preserve pairs() order (clones=%d)"):format(deep_clone_calls))
	check(rc_base == rc_opt and ord_base == ord_opt and r_base.attack == r_opt.attack and r_base.disable == r_opt.disable and r_base.buff == r_opt.buff,
		("R1-M1: Multi-key order-sensitive tactical 100%% identical (ord %s==%s, rng %d==%d)"):format(ord_base, ord_opt, rc_base, rc_opt))

	-- Multi-key nested subtable also deep-clones to preserve inner pairs() order
	local nested_multi = { attack = { FIRE = 2, COLD = 1 } }
	local nested_def = { id = "T_NESTED_MULTI", mode = "activated", tactical = nested_multi }
	local b_nest = makeTacticalActor()
	deep_clone_calls = 0
	TomeActorAI.aiTalentTactics(b_nest, nested_def, foe)
	check(deep_clone_calls >= 1, ("R1-M1: Multi-key nested subtable retains deep clone (clones=%d)"):format(deep_clone_calls))

	-- 70r2 M1: 3rd-level nested multi-status table ({ attack = { FIRE = { pin = 1, stun = 1 } } }) deep-clones & matches canBe/rng.percent order 100%
	local deep3_tactical = { attack = { FIRE = { pin = 1, stun = 1 } } }
	local deep3_def = { id = "T_DEEP3_STATUS", mode = "activated", tactical = deep3_tactical }
	local canbe_log = {}
	local function makeDeep3Foe()
		return {
			uid = 205, name = "HeroDeep3", x = 5, y = 5, dead = false, aiDHash = 1,
			attr = function() return nil end,
			combatGetResist = function() return 15 end,
			combatGetAffinity = function() return 0 end,
			canBe = function(_, eff)
				local p = nextSeed("canBe:" .. tostring(eff))
				canbe_log[#canbe_log + 1] = ("%s:%.2f"):format(tostring(eff), p)
				return true, 100
			end,
		}
	end
	local f3_base = makeDeep3Foe()
	local b3_base = makeTacticalActor({ foe = f3_base })
	b3_base.hasHook = nil
	seed_state = 24680; rng_calls = 0; eval_order = {}; canbe_log = {}
	local d3_base = TomeActorAI.aiTalentTactics(b3_base, deep3_def, f3_base)
	local d3_base_log, d3_base_rc = table.concat(canbe_log, ","), rng_calls

	local f3_opt = makeDeep3Foe()
	local b3_opt = makeTacticalActor({ foe = f3_opt })
	seed_state = 24680; rng_calls = 0; eval_order = {}; canbe_log = {}
	deep_clone_calls = 0
	local d3_opt = TomeActorAI.aiTalentTactics(b3_opt, deep3_def, f3_opt)
	local d3_opt_log, d3_opt_rc = table.concat(canbe_log, ","), rng_calls
	check(deep_clone_calls >= 1, ("70r2 M1: 3rd-level multi-key tactical retains deep clone (clones=%d)"):format(deep_clone_calls))
	check(d3_base_rc == 2 and d3_base_rc == d3_opt_rc and d3_base_log == d3_opt_log and d3_base.attack == d3_opt.attack,
		("70r2 M1: 3rd-level multi-status order & score 100%% identical (%s == %s, rc=%d)"):format(d3_base_log, d3_opt_log, d3_base_rc))

	-- 70r2 M1: Metatable tactical table & cyclic/over-depth table both fail closed to deep clone
	local mt_tactical = setmetatable({ attack = { FIRE = 2 } }, { __index = { extra = 1 } })
	local mt_def = { id = "T_MT_TACTICAL", mode = "activated", tactical = mt_tactical }
	local b_mt = makeTacticalActor()
	deep_clone_calls = 0
	TomeActorAI.aiTalentTactics(b_mt, mt_def, foe)
	check(deep_clone_calls >= 1, ("70r2 M1: Metatable tactical fails closed to deep clone (clones=%d)"):format(deep_clone_calls))

	local deep9 = { l1 = { l2 = { l3 = { l4 = { l5 = { l6 = { l7 = { l8 = { l9 = 1 } } } } } } } } }
	local deep9_def = { id = "T_DEEP9", mode = "activated", tactical = deep9 }
	local b_d9 = makeTacticalActor()
	deep_clone_calls = 0
	TomeActorAI.aiTalentTactics(b_d9, deep9_def, foe)
	check(deep_clone_calls >= 1, ("70r2 M1: Over-depth (>8) tactical fails closed to deep clone (clones=%d)"):format(deep_clone_calls))

	-- With callbackOnAITalentTactics mutating hd.tactical -> MUST deep-clone & never pollute static_tactical!
	local boss_cb, foe_cb = makeTacticalActor({
		has_cb = true,
		cb_fn = function(_, hd)
			hd.tactical.attack.FIRE = 6
		end,
	})
	deep_clone_calls = 0
	local cb_tacs = TomeActorAI.aiTalentTactics(boss_cb, single_def, foe_cb)
	check(deep_clone_calls >= 1, ("R1-M1: callbackOnAITalentTactics triggers deep clone (got %d)"):format(deep_clone_calls))
	check(single_tactical.attack.FIRE == 2, "R1-M1: callbackOnAITalentTactics mutation does NOT pollute static talent table")
	check(math.abs(cb_tacs.attack - base_single.attack * 3) < 1e-6,
		("R1-M1: callbackOnAITalentTactics mutation reflected in score (%.4f vs %.4f)"):format(cb_tacs.attack, base_single.attack * 3))

	-- R1-N1: Hook registering callbackOnAITalentTactics mid-dispatch STILL triggers fireTalentCheck!
	local late_cb_fired = false
	class_mod:bindHook("ActorAI:aiTalentTactics", function(self, hd)
		hd.tactical.attack.FIRE = 4
		if self._enable_cb_from_hook then
			self._cb_active = true
		end
	end)
	local boss_hk, foe_hk = makeTacticalActor({
		has_cb = false,
		cb_fn = function(_, hd)
			late_cb_fired = true
			hd.tactical.attack.FIRE = 8
		end,
	})
	boss_hk._enable_cb_from_hook = true
	deep_clone_calls = 0
	local hk_tacs = TomeActorAI.aiTalentTactics(boss_hk, single_def, foe_hk)
	check(deep_clone_calls >= 1, ("R1-M1: Bound ActorAI:aiTalentTactics hook triggers deep clone (got %d)"):format(deep_clone_calls))
	check(late_cb_fired == true, "R1-N1: callbackOnAITalentTactics registered by hook fires in same dispatch")
	check(single_tactical.attack.FIRE == 2, "R1-M1: Hook+callback mutation does NOT pollute static talent table")
	check(math.abs(hk_tacs.attack - base_single.attack * 4) < 1e-6,
		("R1-N1: Hook+late-callback mutation reflected in score (%.4f vs %.4f)"):format(hk_tacs.attack, base_single.attack * 4))
	table.clone = orig_clone

	-- 4b. R1-M2 & R1-N4: Exact original Target:getType() chain preserves unsorted actor order AND hex-mode wall halfmax_spots!
	local grid_actors = { ["5,5"] = foe, ["6,5"] = { uid = 201, name = "Ally", x = 6, y = 5, dead = false } }
	local proj_map = setmetatable({
		w = 12, h = 12,
		isBound = function(_, x, y) return x >= 0 and y >= 0 and x < 12 and y < 12 end,
		checkAllEntities = function() return false end,
		checkAllEntitiesCount = function() return 0 end,
		checkEntity = function() return false end,
		remembers = function() return true end,
		seens = function() return true end,
	}, {
		__call = function(_, x, y, layer)
			if layer == engine.Map.ACTOR then return grid_actors[x .. "," .. y] end
			return nil
		end,
	})
	game.level = { map = proj_map }

	local proj_actor = {
		uid = 100, name = "Boss", x = 2, y = 5, dead = false,
		ai_target = { actor = foe },
		getTalentRequiresTarget = function() return true end,
		getTalentTarget = function(_, t) return t.target end,
		aiSeeTargetPos = function(_, a) return a.x, a.y end,
		check = function() return nil end,
		project = ActorProject.project,
	}

	for _, tg_spec in ipairs({
		{ name = "hit", tg = { type = "hit", range = 10 } },
		{ name = "bolt", tg = { type = "bolt", range = 10 } },
		{ name = "beam", tg = { type = "beam", range = 10 } },
		{ name = "ball", tg = { type = "ball", range = 10, radius = 2 } },
		{ name = "cone", tg = { type = "cone", range = 10, radius = 3 } },
		{ name = "wall", tg = { type = "wall", range = 10, halflength = 2 } },
	}) do
		local t_mock = { id = "T_" .. tg_spec.name, target = tg_spec.tg }
		local tgts_opt = EngActorAI.aiTalentTargets(proj_actor, t_mock, foe, tg_spec.tg, true)
		local raw_uids = {}
		local base_typ = Target:getType(tg_spec.tg)
		base_typ.selffire, base_typ.friendlyfire = 100, 100
		ActorProject.project(proj_actor, base_typ, foe.x, foe.y, function(px, py)
			local a = proj_map(px, py, engine.Map.ACTOR)
			if a and not a.dead then raw_uids[#raw_uids + 1] = a.uid end
		end)
		local opt_uids = {}
		for i = 1, #tgts_opt do opt_uids[i] = tgts_opt[i].uid end
		-- R1-N4: Compare exact unsorted actor list order!
		check(table.concat(raw_uids, ",") == table.concat(opt_uids, ","),
			("R1-M2/R1-N4: aiTalentTargets->project (%s) preserves exact actor order (%s == %s)"):format(tg_spec.name, table.concat(opt_uids, ","), table.concat(raw_uids, ",")))
	end

	-- R1-M2: Hex-mode wall target preserves exact original halfmax_spots (4, NOT 2) through aiTalentTargets -> project
	util.isHex = function() return true end
	local seen_halfmax = nil
	local orig_project = proj_actor.project
	proj_actor.project = function(self, t, x, y, damtype, dam, particles)
		local typ = Target:getType(t)
		seen_halfmax = typ.halfmax_spots
		return orig_project(self, t, x, y, damtype, dam, particles)
	end
	EngActorAI.aiTalentTargets(proj_actor, { id = "T_HEX_WALL", target = { type = "wall", range = 10, halflength = 2 } }, foe, { type = "wall", range = 10, halflength = 2 }, true)
	util.isHex = function() return false end
	proj_actor.project = orig_project
	check(seen_halfmax == 4, ("R1-M2: Hex wall preserves exact original halfmax_spots == 4 (got %s)"):format(tostring(seen_halfmax)))
end

io.stdout:write(("mobile_dialogs_ai5_70_test: %d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
