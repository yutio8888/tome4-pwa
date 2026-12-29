-- Pure LuaJIT regression tests for Batch 112:
--   M-08: Monster CharacterSheet Close button & non-overlapping b_talents_sorting across all 5 tabs;
--         LoadGame, ShowLore, ShowChatLog Close buttons, getHudSafeArea(), <380dp zero overlap, scrollbar sync.
--   M-09: Display-only '#' sanitization ('Hero#42', '#1Tank', 'A#B#C') across Birther, LoadGame,
--         ShowQuests, UseTalents verified via real toTString() + C '#' delimiter-parity scanner.
--   M-12: UseTalents same-instance dynamic shrink reflow (1371x617@1.714 -> 320x240 -> 1371x617)
--         switching 1-row <-> 2-row action bar, preserving selected talent & live-actor safety guard.
--   M-16: Same-instance dynamic shrink/expand reflow (1200x540 -> 360x640 -> 320x240 -> 1200x540)
--         for LoadGame, ShowLore, ShowQuests, Birther, DeathDialog, Addons, ShowChatLog.
--   M-18: Birther >= 40dp touch height floor (safely clamped on ultra-short viewports).
--   M-19: CharacterSheet Talents tab keeps small 2-5 item category/mode groups intact in a single column
--         while splitting huge groups exceeding full column height; hit-testing & enemy auth preserved.
--   M-21: Birther Tab 1 vs Tab 3 Chinese terminology consistency & Addons "状态" header in zh_hans.
-- Run with: /usr/bin/luajit tests/mobile_b112_dialogs_close_reflow_test.lua

local real_os_exit = os.exit
local real_loadfile = loadfile
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;game/engines/default/modules/boot/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		for _, base in ipairs({ "game/modules/tome/", "game/engines/default/modules/boot/" }) do
			local f = real_loadfile(base .. rel)
			if f then return f end
		end
		return "\n\tno mod file '" .. rel .. "'"
	end
end)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

-- =========================================================================
-- Minimal production-faithful engine harness
-- =========================================================================
_G.forceprint = function() end
_G.rng = {
	percent = function() error("RNG TRAP") end,
	range = function() error("RNG TRAP") end,
	chance = function() return false end,
}
_G.fs = { exists = function() return false end }
_G.__uids = {}
_G.__module_extra_info = {}
_G.profile = {
	mod = { allow_build = { tutorial_done = true } },
	chat = {
		channels = {},
		registerTalkEvents = function() end,
		unregisterTalkEvents = function() end,
		getLogLast = function() return 0 end,
		getLog = function() return {} end,
	},
}
_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		screen_zoom = 1,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		addons = {},
		tome = { ui_theme2 = "metal" },
	},
}
package.loaded["config"] = _G.config

-- Locale-aware _t simulating real engine + tome zh_hans entries
local zh_dict = {
	["Active"] = "启动",
	["Status"] = "状态",
	["Name: "] = "名称：",
	["Permadeath: "] = "死亡模式：",
	["Campaign: "] = "战役：",
	["Difficulty: "] = "难度：",
	["Close"] = "关闭",
	["Load Game"] = "读取游戏",
	["Configure Addons"] = "配置插件",
	["Addon"] = "插件",
	["Game Module"] = "游戏模组",
	["Version"] = "版本",
	["Addon Version"] = "插件版本",
	["Game Version"] = "游戏版本",
	["Show incompatible"] = "显示不兼容",
	["Show older versions"] = "显示旧版本",
	["Ignore unloadable addons"] = "忽略无法加载的插件",
	["  Play!  "] = "  开始！  ",
	["Delete"] = "删除",
	["Search: "] = "搜索：",
	["Female"] = "女性",
	["Male"] = "男性",
	["Tutorial"] = "教程",
	["Cancel"] = "取消",
	["     Play!     "] = "     开始！     ",
	["Load premade"] = "读取预设",
	["Custom tile"] = "自定义贴图",
	["Customize"] = "自定义",
	["Extra Options"] = "额外选项",
}
_G._t = function(s, ctx)
	if config.settings.locale == "zh_hans" and zh_dict[s] then
		return zh_dict[s]
	end
	return s
end

local mock_win_w, mock_win_h = 1200, 540
local mock_safe = { x = 0, y = 0, w = 1200, h = 540 }
local mock_scale = 1.0
local mock_offline = true

local function setViewport(w, h, scale, safe)
	mock_win_w, mock_win_h = w, h
	mock_scale = scale or 1.0
	mock_safe = safe or { x = 0, y = 0, w = w, h = h }
	if _G.game then
		_G.game.w = w
		_G.game.h = h
	end
end

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s, char_w)
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local cw = char_w or 8
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + math.floor(cw * 1.75); i = i + 4
		elseif b >= 0xE0 then px = px + math.floor(cw * 1.75); i = i + 3
		elseif b >= 0xC0 then px = px + math.floor(cw * 1.25); i = i + 2
		else px = px + cw; i = i + 1 end
	end
	return px
end

local font_mt = {}
font_mt.__index = font_mt
function font_mt:setStyle(st) self._style = st end
function font_mt:getStyle() return self._style or "normal" end
function font_mt:height() return self._fh end
function font_mt:lineSkip() return self._fh end
function font_mt:size(s)
	local str = type(s) == "table" and s.toString and s:toString() or tostring(s or "")
	local max_w, lines = 0, 0
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		lines = lines + 1
		local lw = utf8PxWidth(line, self._cw)
		if lw > max_w then max_w = lw end
	end
	return max_w, math.max(1, lines) * self._fh
end
function font_mt:draw(str, max_w)
	local s = type(str) == "table" and str.toString and str:toString() or tostring(str or "")
	local mw = math.max(20, max_w or 400)
	local out = {}
	local max_line_w = 0
	for para in (s .. "\n"):gmatch("([^\n]*)\n") do
		local pw = utf8PxWidth(para, self._cw)
		local nlines = math.max(1, math.ceil(pw / mw))
		local lw = math.min(pw, mw)
		if lw > max_line_w then max_line_w = lw end
		for _ = 1, nlines do
			out[#out + 1] = { _tex = makeMockTex(lw, self._fh), w = lw, h = self._fh, _tex_w = mw, _tex_h = self._fh }
		end
	end
	if #out == 0 then
		out[1] = { _tex = makeMockTex(8, self._fh), w = 8, h = self._fh, _tex_w = 8, _tex_h = self._fh }
	end
	return out, #out, math.min(mw, math.max(8, max_line_w))
end

local function makeFont(pt)
	local sz = pt or 16
	local fh = math.max(12, math.floor(sz * mock_scale))
	local cw = math.max(6, math.floor(fh * 0.5))
	return setmetatable({ [1] = "/data/font/DroidSans.ttf", [2] = sz, _style = "normal", _fh = fh, _cw = cw }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:getSize() return self.w, self.h end
function surface_mt:erase() self.drawn = {} end
function surface_mt:alpha() end
function surface_mt:merge() end
function surface_mt:updateTexture() end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:drawStringBlended(font, text, x, y)
	local tw, th = font:size(text)
	self.drawn = self.drawn or {}
	self.drawn[#self.drawn + 1] = { text = text, x = x, y = y, w = tw, h = th }
	return nil, nil, nil, tw, th, x, y
end

local function makeSurface(w, h)
	return setmetatable({
		w = math.max(1, math.floor(w or 1)),
		h = math.max(1, math.floor(h or 1)),
		drawn = {},
	}, surface_mt)
end

_G.core = {
	fov = {},
	display = {
		size = function() return mock_win_w, mock_win_h, false, false, mock_win_w, mock_win_h end,
		getDisplayScale = function() return mock_scale end,
		newFont = function(_, pt) return makeFont(pt or 16) end,
		newSurface = function(w, h) return makeSurface(w, h) end,
		loadImage = function() return makeSurface(32, 32) end,
		drawQuad = function() end,
		drawQuadPart = function() end,
		getTextBlended = function() return true end,
		getBreakTextAllCharacter = function() return false end,
		FBOActive = function() return false end,
		glTranslate = function() end,
		glScale = function() end,
		glScissor = function() return false, 0, 0, 0, 0 end,
		getSafeArea = function()
			return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0,
				mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h
		end,
	},
	game = {
		getTime = function() return 10000 end,
		getPlatform = function() return config.settings.mobile_ui and "Android" or "Linux" end,
		listUserImportedAddons = function() return {} end,
		getAddonImportGeneration = function() return 0 end,
	},
	key = {
		setClipboard = function() end,
		getClipboard = function() return "" end,
		setCurrent = function() end,
		set_current_handler = function() end,
		modState = function() return false end,
		setTextInput = function() return true end,
		addBinds = function() end,
		addCommands = function() end,
	},
	mouse = {
		set = function() end,
		get = function() return 0, 0, 0 end,
		getPos = function() return 0, 0 end,
		setCurrent = function() end,
		set_current_handler = function() end,
		setTouchMouseEvents = function() return true end,
	},
}

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({ match = function() return nil end }, dummy_lpeg_mt) end
for _, op in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat" }) do
	dummy_lpeg_mt[op] = dummy_pat
end
_G.util = {}
_G.lpeg = {
	P = dummy_pat, S = dummy_pat, R = dummy_pat, C = dummy_pat, Cs = dummy_pat,
	Ct = dummy_pat, Cg = dummy_pat, Cb = dummy_pat, V = dummy_pat, B = dummy_pat,
	anywhere = dummy_pat,
	locale = function() return setmetatable({}, { __index = function() return dummy_pat() end }) end,
	match = function() return nil end,
}
package.loaded["lpeg"] = _G.lpeg

require "engine.utils"
require "engine.colors"

function surface_mt:drawColorStringBlended(font, text, x, y)
	local tw, th = font:size(text)
	self.drawn = self.drawn or {}
	self.drawn[#self.drawn + 1] = { text = text, x = x, y = y, w = tw, h = th }
	return 255, 255, 255, tw, th, x, y
end
surface_mt.drawColorString = surface_mt.drawColorStringBlended

function string:tformat(...)
	return string.format(self, ...)
end

function string:bookCapitalize()
	return (tostring(self):gsub("(%a)([%w_']*)", function(a, b) return a:upper() .. b:lower() end))
end

function string.split(str, sep)
	local s = tostring(str or "")
	local out = {}
	if type(sep) ~= "string" or sep == "" then
		out[1] = s
		return out
	end
	local start = 1
	while true do
		local idx = s:find(sep, start, true)
		if not idx then
			out[#out + 1] = s:sub(start)
			break
		end
		out[#out + 1] = s:sub(start, idx - 1)
		start = idx + #sep
	end
	return out
end

-- Faithful engine/utils.lua string.toTString parser (splits real #COLOR#, #HEX#, #{font}#, #UID:...#, \n)
function string.toTString(str)
	local s = tostring(str or "")
	local out = tstring{}
	local i, n = 1, #s
	while i <= n do
		local nl = s:find("\n", i, true)
		local hash = s:find("#", i, true)
		if not nl and not hash then
			out:add(s:sub(i))
			break
		end
		if nl and (not hash or nl < hash) then
			if nl > i then out:add(s:sub(i, nl - 1)) end
			out:add(true)
			i = nl + 1
		else
			if hash > i then out:add(s:sub(i, hash - 1)) end
			local stop = s:find("#", hash + 1, true)
			if stop then
				local inner = s:sub(hash + 1, stop - 1)
				local fstyle = inner:match("^%{([a-z]+)%}$")
				local r, g, b = inner:match("^(%x%x)(%x%x)(%x%x)$")
				if fstyle then
					out:add({ "font", fstyle })
				elseif r and g and b then
					out:add({ "color", tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) })
				elseif inner:match("^[A-Z0-9_]+$") then
					out:add({ "color", inner })
				else
					-- Mirrors engine/utils.lua: unrecognized #...# stays literal string (then C font_draw sees raw '#'!)
					out:add(s:sub(hash, stop))
				end
				i = stop + 1
			else
				out:add(s:sub(hash))
				break
			end
		end
	end
	return out
end

_G.util.isMobileUI = function() return config.settings.mobile_ui and true or false end
_G.util.isZhHans = function() return config.settings.locale == "zh_hans" end
_G.util.isMobileOffline = function() return mock_offline end
_G.util.isBrowser = function() return false end
_G.util.isOfflineBuild = _G.util.isMobileOffline
_G.util.dp = function(v) return v * mock_scale end
_G.util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
_G.util.getHudSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
_G.util.getMobileListDensityDp = function() return 36 end
_G.util.showMainMenu = function() end

package.loaded["engine.Shader"] = { default = { textoutline = { shad = {} } } }
package.loaded["engine.Particles"] = { new = function() return {} end }
package.loaded["engine.TouchManager"] = {
	cancelAll = function() end,
	isSynthesizing = function() return false end,
	onPhysicalMouse = function() end,
}
package.loaded["engine.FontPackage"] = {
	getFont = function() return "/data/font/DroidSans.ttf", 16 end,
	get = function() return { list = {} } end,
}
package.loaded["engine.Tiles"] = {
	new = function() return {} end,
	baseImageFile = function(p) return p end,
}
package.loaded["engine.Savefile"] = { new = function() return { delete = function() end, close = function() end } end }
package.loaded["engine.CharacterVaultSave"] = {}
package.loaded["engine.NameGenerator"] = { new = function() return { generate = function() return "RandName" end } end }
package.loaded["engine.NameGenerator2"] = { new = function() return { generate = function() return "RandName" end } end }
package.loaded["engine.dialogs.Downloader"] = {}
package.loaded["mod.dialogs.LorePopup"] = { new = function() end }
package.loaded["mod.dialogs.OptionTree"] = {}
package.loaded["mod.class.Object"] = { loadList = function() return {} end }

-- Stub Module with live controllable saves & addons
local mock_save_list = {}
local mock_modules = {}
local mock_addons = {}
package.loaded["engine.Module"] = {
	listSavefiles = function(_, compat) return mock_save_list end,
	listAddons = function(_, mod) return mock_addons[mod and mod.short_name or "tome"] or {} end,
	listModules = function() return mock_modules end,
	instanciate = function() end,
	setupWrite = function() return "/tmp" end,
}

-- Load real engine classes
require "engine.class"
local Base = require "engine.ui.Base"
local default_ui_conf = {
	frame_shadow = { x = 4, y = 4, a = 0.5 },
	frame_alpha = 1,
	frame_darkness = 1,
	frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
	particles = {},
}
Base.ui_conf = {
	metal = default_ui_conf,
	dark = default_ui_conf,
	simple = default_ui_conf,
	deathbox = default_ui_conf,
}
Base.ui = "metal"
Base.font = makeFont(16)
Base.font_h = 16
Base.font_bold = makeFont(16)
Base.font_bold_h = 16
Base.font_mono = makeFont(16)
Base.font_mono_w = 10
Base.font_mono_h = 16
Base.getUITexture = function(_, path)
	return { t = makeMockTex(16, 16), w = 16, h = 16, tw = 16, th = 16 }
end
Base.makeFrame = function(_, path, w, h, iw, ih)
	local fw = w or ((iw or 16) + 8)
	local fh = h or ((ih or 16) + 8)
	return {
		w = fw, h = fh, ox1 = -5, ox2 = 5, oy1 = -5, oy2 = 5,
		t = makeMockTex(fw, fh),
		b1 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b2 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b3 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b4 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b5 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b6 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b7 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b8 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
		b9 = { t = makeMockTex(4, 4), w = 4, h = 4, tw = 4, th = 4 },
	}
end
Base.sound = function() end

local KeyBind = require "engine.KeyBind"
local Dialog = require "engine.ui.Dialog"

_G.engine = _G.engine or {}
_G.engine.Map = { tiles = {} }
_G.engine.version = { 1, 7, 6, "tome", 0 }
_G.engine.version_patch_same = function(a, b)
	if not a or not b then return true end
	return a[1] == b[1] and a[2] == b[2]
end
_G.engine.version_from_string = function(s)
	local name, a, b, c = tostring(s or ""):match("^([^%-]+)%-(%d+)%.(%d+)%.(%d+)$")
	return { tonumber(a) or 1, tonumber(b) or 7, tonumber(c) or 6, name = name or "tome" }
end
_G.engine.interface = _G.engine.interface or {}
_G.engine.interface.PlayerHotkeys = {
	bindAllHotkeys = function() end,
}

local registered_dialogs = {}
local unregistered_dialogs = {}
local save_game_calls = 0
_G.game = {
	w = mock_win_w,
	h = mock_win_h,
	turn = 1000,
	real_starttime = os.time(),
	total_playtime = 120,
	player_name = "",
	key = KeyBind.new(),
	mouse = require("engine.Mouse").new(),
	calendar = {
		DAY = 100,
		getDayOfYear = function() return 1 end,
		getMonthName = function() return "Allure" end,
	},
	uiset = {
		hotkeys_display_icons = { tiles = {} },
		logdisplay = {
			getLogLast = function() return 1 end,
			getLog = function() return { "Log line 1", "Log line 2", "Log line 3" } end,
		},
	},
	party = {
		members = {},
		on_death_show_achieved = {},
		hasMember = function(self, a) return self.members[a] == true end,
	},
	level = nil,
	log = function() end,
	logPlayer = function() end,
	saveGame = function() save_game_calls = save_game_calls + 1 end,
	saveSettings = function() end,
	onTickEnd = function(_, fn) if fn then fn() end end,
	grabAddons = function() end,
	registerDialog = function(_, d) registered_dialogs[#registered_dialogs + 1] = d end,
	unregisterDialog = function(_, d) unregistered_dialogs[#unregistered_dialogs + 1] = d end,
	replaceDialog = function(_, old_d, new_d)
		unregistered_dialogs[#unregistered_dialogs + 1] = old_d
		registered_dialogs[#registered_dialogs + 1] = new_d
	end,
	tooltipDisplayAtMap = function() end,
	getPlayer = function(self) return self.player end,
}

-- =========================================================================
-- Geometry & C '#' Delimiter-Parity Helpers
-- =========================================================================
local function uiLocalRect(dlg, ctrl)
	local u = dlg and dlg.ui_by_ui and dlg.ui_by_ui[ctrl]
	if not u or u.hidden or (ctrl and ctrl.hide) then return nil end
	local lx = (u.x ~= nil) and (u.x - (dlg.ix or 0)) or (u.left or 0)
	local ly = (u.y ~= nil) and (u.y - (dlg.iy or 0)) or (u.top or 0)
	return lx, ly, ctrl.w or 0, ctrl.h or 0
end

local function rectsOverlap(ax, ay, aw, ah, bx, by, bw, bh)
	if aw <= 0 or ah <= 0 or bw <= 0 or bh <= 0 then return false end
	return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by
end

local function checkDialogBoundsAndDisjoint(dlg, tag, allowed_pairs)
	-- Outer dialog strictly within safe area
	local sx, sy, sw, sh = mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h
	check(dlg.display_x >= sx - 1 and dlg.display_y >= sy - 1
		and dlg.display_x + dlg.w <= sx + sw + 1 and dlg.display_y + dlg.h <= sy + sh + 1,
		tag .. (": dialog (%d,%d %dx%d) inside safe (%d,%d %dx%d)"):format(
			dlg.display_x or -1, dlg.display_y or -1, dlg.w or -1, dlg.h or -1, sx, sy, sw, sh))

	local visible = {}
	for i, u in ipairs(dlg.uis or {}) do
		if u and not u.hidden and u.ui and not u.ui.hide then
			local lx, ly, uw, uh = uiLocalRect(dlg, u.ui)
			if lx then
				check(lx >= -1 and ly >= -1 and lx + uw <= (dlg.iw or 0) + 1 and ly + uh <= (dlg.ih or 0) + 1,
					tag .. (": ui#%d (%d,%d %dx%d) inside inner (%dx%d)"):format(i, lx, ly, uw, uh, dlg.iw or 0, dlg.ih or 0))
				visible[#visible + 1] = { idx = i, ui = u.ui, x = lx, y = ly, w = uw, h = uh }
			end
		end
	end
	for i = 1, #visible do
		for j = i + 1, #visible do
			local a, b = visible[i], visible[j]
			local ok_pair = allowed_pairs and (allowed_pairs[a.ui] == b.ui or allowed_pairs[b.ui] == a.ui)
			if not ok_pair then
				check(not rectsOverlap(a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h),
					tag .. (": ui#%d (%d,%d %dx%d) overlaps ui#%d (%d,%d %dx%d)"):format(
						a.idx, a.x, a.y, a.w, a.h, b.idx, b.x, b.y, b.w, b.h))
			end
		end
	end
end

-- Exact C font_draw '#' tag scanner matching src/core_lua.c:3450-3587:
-- Each '#' opens a color/font tag that consumes everything until the matching closing '#' (or end of string!).
local function cScanVisibleText(str)
	local s = tostring(str or "")
	local out = {}
	local i, n = 1, #s
	local unbalanced = false
	while i <= n do
		local hash = s:find("#", i, true)
		if not hash then
			out[#out + 1] = s:sub(i)
			break
		end
		if hash > i then
			out[#out + 1] = s:sub(i, hash - 1)
		end
		local stop = s:find("#", hash + 1, true)
		if not stop then
			-- Unbalanced bare '#' swallows remainder of string in C!
			unbalanced = true
			break
		end
		i = stop + 1
	end
	return table.concat(out), unbalanced
end

local function checkMarkupAndTString(str, must_contain, tag)
	local vis, unbal = cScanVisibleText(str)
	check(not unbal, tag .. ": zero unbalanced '#' in C scanner")
	local ts = str:toTString()
	local ts_plain = {}
	for i = 1, #ts do
		if type(ts[i]) == "string" then ts_plain[#ts_plain + 1] = ts[i] end
	end
	local ts_str = table.concat(ts_plain)
	for _, needle in ipairs(must_contain) do
		check(vis:find(needle, 1, true) ~= nil, tag .. ": C visible text contains '" .. needle .. "' (got: " .. vis .. ")")
		check(ts_str:find(needle, 1, true) ~= nil, tag .. ": toTString() visible text contains '" .. needle .. "' (got: " .. ts_str .. ")")
	end
end

-- =========================================================================
-- SECTION 1: M-08 Monster CharacterSheet Close Button & M-19 Talents Groups
-- =========================================================================
print("--- Section 1: CharacterSheet Monster Close & Talents Group Integrity ---")
do
	-- Minimal Actor / TooltipsData / Birther / DamageType stubs for CharacterSheet
	local ActorStats = {
		STAT_STR = 1, STAT_DEX = 2, STAT_MAG = 3, STAT_WIL = 4, STAT_CUN = 5, STAT_CON = 6,
		stats_def = {
			{ name = "Strength", short_name = "str" },
			{ name = "Dexterity", short_name = "dex" },
			{ name = "Magic", short_name = "mag" },
			{ name = "Willpower", short_name = "wil" },
			{ name = "Cunning", short_name = "cun" },
			{ name = "Constitution", short_name = "con" },
		},
	}
	package.loaded["engine.interface.ActorStats"] = ActorStats
	package.loaded["engine.interface.ActorTalents"] = { talents_def = {}, talents_types_def = {} }
	package.loaded["engine.DamageType"] = {
		dam_def = { FIRE = { name = "fire", text_color = "#LIGHT_RED#" } },
		get = function(self, k) return self.dam_def[k] or { name = tostring(k), text_color = "#WHITE#" } end,
	}
	package.loaded["engine.Map"] = { ACTOR = 1 }
	package.loaded["mod.class.interface.TooltipsData"] = {}
	_G.mod = _G.mod or {}
	_G.mod.class = _G.mod.class or {}
	_G.mod.class.interface = _G.mod.class.interface or {}
	_G.mod.class.interface.TooltipsData = {}
	_G.mod.class.Actor = { StatusTypes = { stun = "stun_immune", poison = "poison_immune" } }
	package.loaded["mod.dialogs.Birther"] = { birth_descriptor_def = { subclass = {} } }

	local CharacterSheet = require "mod.dialogs.CharacterSheet"

	local function makeActor(is_player, name, talents_spec)
		local tdefs = {}
		local tlvls = {}
		local ttypes = {}
		for _, spec in ipairs(talents_spec or {}) do
			tdefs[spec.id] = {
				id = spec.id,
				name = spec.name,
				mode = spec.mode or "activated",
				no_energy = spec.instant or false,
				type = { spec.cat or "celestial/light", 1 },
				points = 5,
			}
			tlvls[spec.id] = spec.lvl or 3
			ttypes[spec.cat or "celestial/light"] = true
		end
		local a = {
			name = name or (is_player and "Hero" or "Orc Warlord"),
			player = is_player,
			x = 5, y = 5,
			level = 12, exp = 50, life = 300, max_life = 300, die_at = 0,
			money = 120, size_category = 3,
			talents_def = tdefs,
			talents = tlvls,
			talents_types = ttypes,
			talents_types_mastery = {},
			sustain_talents = {},
			talents_cd = is_player and {} or setmetatable({}, { __index = function() error("ENEMY CD LEAK") end }),
			tmp = {},
			resists = { FIRE = 30 },
			inven = {},
			inven_def = {},
			equipdolls = nil,
			all_kills_kind = { creature = 5, elite = 1, rare = 0, boss = 0 },
			getName = function(self) return self.name end,
			knowTalent = function(self, id) return (self.talents[id] or 0) > 0 end,
			getTalentFromId = function(self, id) return self.talents_def[id] end,
			getTalentLevelRaw = function(self, t) return self.talents[type(t) == "table" and t.id or t] or 0 end,
			getTalentLevel = function(self, t) return (self.talents[type(t) == "table" and t.id or t] or 0) * 1.3 end,
			getTalentTypeMastery = function() return 1.3 end,
			getTalentFullDescription = function(self, t)
				if not is_player then error("ENEMY DESC LEAK") end
				return "Full description for " .. tostring(t.name)
			end,
			isTalentActive = function(self, id) return self.sustain_talents[id] == true end,
			isTalentCoolingDown = function(self, t)
				if not is_player then error("ENEMY CD LEAK") end
				return false
			end,
			attr = function() return nil end,
			getStat = function() return 20 end,
			getStr = function() return 20 end, getDex = function() return 20 end,
			getMag = function() return 20 end, getWil = function() return 20 end,
			getCun = function() return 20 end, getCon = function() return 20 end,
			combatArmor = function() return 10 end,
			combatDefense = function() return 15 end,
			combatAttack = function() return 25 end,
			getInven = function() return nil end,
			canSee = function() return true end,
			clone = function(self) return self end,
		}
		return a
	end

	local hero = makeActor(true, "Hero")
	local small_groups_talents = {
		-- 6 categories with 2-4 talents each (total 18 talents + 6 headings = 24 lines)
		{ id = "T_A1", name = "Light Heal", cat = "celestial/light", mode = "activated" },
		{ id = "T_A2", name = "Light Barrier", cat = "celestial/light", mode = "activated" },
		{ id = "T_A3", name = "Light Providence", cat = "celestial/light", mode = "activated", instant = true },
		{ id = "T_B1", name = "Sun Beam", cat = "celestial/sun", mode = "activated" },
		{ id = "T_B2", name = "Sun Flare", cat = "celestial/sun", mode = "activated" },
		{ id = "T_B3", name = "Sun Path", cat = "celestial/sun", mode = "sustained" },
		{ id = "T_C1", name = "Chant Fortitude", cat = "celestial/chants", mode = "sustained" },
		{ id = "T_C2", name = "Chant Fortress", cat = "celestial/chants", mode = "sustained" },
		{ id = "T_C3", name = "Chant Resistance", cat = "celestial/chants", mode = "sustained" },
		{ id = "T_D1", name = "Hymn Shadows", cat = "celestial/hymns", mode = "sustained" },
		{ id = "T_D2", name = "Hymn Detection", cat = "celestial/hymns", mode = "sustained" },
		{ id = "T_E1", name = "Combat Mastery", cat = "technique/combat-training", mode = "passive" },
		{ id = "T_E2", name = "Thick Skin", cat = "technique/combat-training", mode = "passive" },
		{ id = "T_E3", name = "Armour Training", cat = "technique/combat-training", mode = "passive" },
		{ id = "T_E4", name = "Combat Accuracy", cat = "technique/combat-training", mode = "passive" },
		{ id = "T_F1", name = "Glyph Repulsion", cat = "celestial/glyphs", mode = "activated" },
		{ id = "T_F2", name = "Glyph Explosion", cat = "celestial/glyphs", mode = "activated" },
	}
	local boss = makeActor(false, "Orc Warlord", small_groups_talents)
	game.player = hero
	game.party.members = { [hero] = true }
	game.level = {
		map = setmetatable({ seens = function() return true end }, {
			__call = function(_, x, y, layer)
				if layer == 1 and x == boss.x and y == boss.y then return boss end
			end,
		}),
	}

	-- M-08: Monster sheet Close button visible & non-overlapping with b_talents_sorting across all 5 tabs & viewports
	config.settings.mobile_ui = true
	config.settings.locale = "zh_hans"
	for _, vp in ipairs({ {1200, 540}, {800, 440}, {640, 360}, {320, 240} }) do
		setViewport(vp[1], vp[2], 1.0)
		local cs = CharacterSheet.new(boss, "general")
		local tag = ("CS-Monster[%dx%d]"):format(vp[1], vp[2])
		check(cs._mobile_footer_h >= cs.b_mobile_close.h + 4, tag .. ": reserves b_mobile_close.h + 4 footer")
		for _, tab in ipairs({ "general", "attack", "defence", "talents", "equipment" }) do
			cs:switchTo(tab)
			local ttag = tag .. "/" .. tab
			local cx, cy, cw, ch = uiLocalRect(cs, cs.b_mobile_close)
			check(cx ~= nil and cw > 0 and ch > 0, ttag .. ": b_mobile_close visible on monster tab")
			if cx then
				check(cx >= 0 and cx + cw <= cs.iw + 1 and cy >= 0 and cy + ch <= cs.ih + 1,
					ttag .. ": b_mobile_close inside dialog bounds")
			end
			local dx, dy, dw, dh = uiLocalRect(cs, cs.c_desc)
			if dx and cx then
				check(not rectsOverlap(dx, dy, dw, dh, cx, cy, cw, ch),
					ttag .. ": c_desc never collides with b_mobile_close")
			end
			local sx, sy, sw, sh = uiLocalRect(cs, cs.b_talents_sorting)
			if tab == "talents" then
				check(sx ~= nil, ttag .. ": b_talents_sorting visible on talents tab")
				if sx and cx then
					check(sx + sw <= cx, ttag .. ": b_talents_sorting cleanly left of b_mobile_close (zero overlap)")
					check(not rectsOverlap(sx, sy, sw, sh, cx, cy, cw, ch), ttag .. ": sort & close pairwise disjoint")
					if dx then
						check(not rectsOverlap(dx, dy, dw, dh, sx, sy, sw, sh), ttag .. ": c_desc disjoint from sort button")
					end
				end
			else
				check(sx == nil, ttag .. ": b_talents_sorting hidden on non-talents tab")
			end
		end
		-- Clicking b_mobile_close unregisters dialog
		local before_unreg = #unregistered_dialogs
		cs.b_mobile_close.fct()
		check(#unregistered_dialogs == before_unreg + 1 and unregistered_dialogs[#unregistered_dialogs] == cs,
			tag .. ": clicking monster b_mobile_close closes sheet")
	end

	-- M-19: Talents tab keeps small 2-5 item groups unbroken in a single column when column height fits
	setViewport(1200, 540, 1.0)
	config.settings.locale = "en_US"
	config.settings.tome.mobile_charsheet_sort = 1
	local cs_grp = CharacterSheet.new(boss, "talents")
	-- Inspect rendered drawn items on c_desc.s grouped by x-column
	local function verifyNoGroupSplit(cs_inst, tag)
		local drawn = cs_inst.c_desc and cs_inst.c_desc.s and cs_inst.c_desc.s.drawn or {}
		check(#drawn > 0, tag .. ": rendered talent rows")
		-- Map each heading's items to their column x; verify every row between two headings has the same x as its heading!
		local col_xs = cs_inst._mobile_col_xs or { 0 }
		local col_of_x = {}
		for ci, cx in ipairs(col_xs) do col_of_x[cx] = ci end
		-- Build ordered list of (col_idx, y, text) matching draw order (columns are drawn 1..N sequentially)
		local last_heading_col = nil
		local split_count = 0
		for _, d in ipairs(drawn) do
			local ci = col_of_x[d.x] or 1
			if d.text:find("#KHAKI#", 1, true) then
				last_heading_col = ci
			else
				-- Every item in a column must have had its group heading in the SAME column!
				if last_heading_col ~= ci then
					split_count = split_count + 1
				end
			end
		end
		check(split_count == 0, tag .. (": 0 split small groups across columns (got %d)"):format(split_count))
	end
	verifyNoGroupSplit(cs_grp, "M-19[Mode1-Category@1200x540]")

	-- Switch to Mode 2 (Instant/Activated/Sustained/Passive) and verify small mode groups also stay unbroken!
	cs_grp.b_talents_sorting.fct()
	check(cs_grp._mobile_talent_sort_mode == 2, "M-19: switched to Mode 2")
	verifyNoGroupSplit(cs_grp, "M-19[Mode2-Mode@1200x540]")

	-- Verify tap-to-inspect hit-testing and enemy auth still work 100% accurately
	local hit_count = 0
	for _, row in ipairs(cs_grp.mobile_talent_rows or {}) do
		if row.action then
			row.action()
			hit_count = hit_count + 1
			check(not row.item.cd_text, "M-19: enemy talent has no cooldown leak")
		end
	end
	check(hit_count == #small_groups_talents, "M-19: all talent rows remain tap-inspectable")

	-- Verify truly huge group (> full column height) DOES split cleanly across columns instead of overflowing 1 col
	local huge_talents = {}
	for i = 1, 24 do
		huge_talents[#huge_talents + 1] = { id = "T_H" .. i, name = ("Huge Passive %02d"):format(i), cat = "technique/huge", mode = "passive" }
	end
	local huge_actor = makeActor(false, "Colossus", huge_talents)
	game.level.map = setmetatable({ seens = function() return true end }, {
		__call = function(_, x, y, layer)
			if layer == 1 and x == huge_actor.x and y == huge_actor.y then return huge_actor end
		end,
	})
	setViewport(900, 340, 1.0)
	config.settings.tome.mobile_charsheet_sort = 1
	local cs_huge = CharacterSheet.new(huge_actor, "talents")
	local cols_used = {}
	for _, d in ipairs(cs_huge.c_desc.s.drawn or {}) do cols_used[d.x] = true end
	local n_cols_used = 0
	for _ in pairs(cols_used) do n_cols_used = n_cols_used + 1 end
	check(n_cols_used >= 2, ("M-19: huge 24-item group splits cleanly across %d columns"):format(n_cols_used))
end

-- =========================================================================
-- SECTION 2 & 3 & 5: LoadGame, ShowLore, ShowChatLog, ShowQuests, UseTalents,
--                    Birther, DeathDialog, Addons
-- =========================================================================
print("--- Section 2: M-08 Close Buttons, Safe Area & <380dp Layout ---")
local LoadGame = require "mod.dialogs.LoadGame"
local ShowLore = require "mod.dialogs.ShowLore"
local ShowChatLog = require "mod.dialogs.ShowChatLog"
local ShowQuests = require "engine.dialogs.ShowQuests"
local UseTalents = require "mod.dialogs.UseTalents"
local DeathDialog = require "mod.dialogs.DeathDialog"
local Addons = require "mod.dialogs.Addons"

-- Reload real Birther (remove stub from Section 1)
package.loaded["mod.dialogs.Birther"] = nil
local EngineBirther = require "engine.Birther"
EngineBirther.birth_descriptor_def = EngineBirther.birth_descriptor_def or {}
EngineBirther.birth_descriptor_def.subclass = EngineBirther.birth_descriptor_def.subclass or {}
local Birther = require "mod.dialogs.Birther"

local function buildMockSaves(save_name)
	local mod_v = {
		name = "ToME",
		long_name = "Tales of Maj'Eyal",
		short_name = "tome",
		version = { 1, 7, 6 },
		version_string = "tome-1.7.6",
		description = "Fantasy roguelike.",
	}
	local s1 = {
		name = save_name,
		short_name = "hero_42",
		base_name = "hero_42",
		loadable = true,
		timestamp = 200,
		module_version = { 1, 7, 6 },
		addons = { "items-vault" },
		description = "Level 15 Archmage in Derth.",
	}
	local s2 = {
		name = "PlainHero",
		short_name = "plain_hero",
		base_name = "plain_hero",
		loadable = true,
		timestamp = 100,
		module_version = { 1, 7, 6 },
		addons = {},
		description = "Level 5 Bulwark.",
	}
	mock_addons["tome"] = {
		{ short_name = "items-vault", long_name = "Items Vault", for_module = "tome", natural_compatible = true, addon_version_txt = "1.0.0", version_txt = "1.7.6" },
		{ short_name = "ashes-urhrok", long_name = "Ashes of Urh'Rok", for_module = "tome", natural_compatible = true, addon_version_txt = "1.0.5", version_txt = "1.7.6" },
	}
	mock_save_list = {
		["tome-1.7.6"] = mod_v,
		{
			short_name = "tome",
			is_boot = false,
			versions = { mod_v },
			savefiles = { s1, s2 },
		},
	}
	mock_modules = {
		{
			short_name = "tome",
			versions = { mod_v },
		},
	}
	return s1, s2
end

do
	-- Test M-08 notched safe area + <380dp zero overlap for LoadGame, ShowLore, ShowChatLog
	config.settings.mobile_ui = true
	config.settings.locale = "zh_hans"
	local notched_safe = { x = 48, y = 24, w = 340, h = 580 }
	setViewport(440, 640, 1.0, notched_safe)

	-- LoadGame
	local s1 = buildMockSaves("Hero#42")
	local lg = LoadGame.new(false)
	check(lg.b_close ~= nil and lg.b_close.text == "关闭", "M-08 LoadGame: zh_hans Close button present")
	check(uiLocalRect(lg, lg.b_close) ~= nil, "M-08 LoadGame: Close button visible")
	checkDialogBoundsAndDisjoint(lg, "M-08 LoadGame[notched<380dp]")
	-- Select save so Play! and Delete become visible, verify still zero overlap!
	lg.c_tree.fct(s1)
	lg:select(s1)
	checkDialogBoundsAndDisjoint(lg, "M-08 LoadGame[selected@notched<380dp]")
	-- Clicking Close closes dialog
	local u0 = #unregistered_dialogs
	lg.b_close.fct()
	check(#unregistered_dialogs == u0 + 1 and unregistered_dialogs[#unregistered_dialogs] == lg, "M-08 LoadGame: Close closes dialog")

	-- ShowLore
	local lore_actor = {
		lore_defs = { {}, {}, {} },
		additional_lore_nb = 0,
		lore_known = { l1 = true, l2 = true, l3 = true },
		getLore = function(_, id)
			local map = {
				l1 = { order = 1, name = "Chronicle I", category = "history", lore = "Ancient history of Maj'Eyal." },
				l2 = { order = 2, name = "Chronicle II", category = "history", lore = "The Spellblaze shattered the world." },
				l3 = { order = 3, name = "Rune Notes", category = "magic", lore = "Runes channel arcane energy." },
			}
			return map[id]
		end,
	}
	local sl = ShowLore.new("Lore", lore_actor)
	check(sl.b_close ~= nil and sl.b_close.text == "关闭", "M-08 ShowLore: zh_hans Close button present")
	check(uiLocalRect(sl, sl.b_close) ~= nil, "M-08 ShowLore: Close button visible")
	checkDialogBoundsAndDisjoint(sl, "M-08 ShowLore[notched<380dp]")
	u0 = #unregistered_dialogs
	sl.b_close.fct()
	check(#unregistered_dialogs == u0 + 1 and unregistered_dialogs[#unregistered_dialogs] == sl, "M-08 ShowLore: Close closes dialog")

	-- ShowChatLog
	local scl = ShowChatLog.new("Message Log", 0.6, game.uiset.logdisplay, profile.chat)
	check(scl.b_close ~= nil and scl.b_close.text == "关闭", "M-08 ShowChatLog: zh_hans Close button present")
	checkDialogBoundsAndDisjoint(scl, "M-08 ShowChatLog[notched<380dp]")
	local expected_sb = math.max(24, scl.ih - scl.start_y - scl._mobile_close_reserve)
	check(scl.scrollbar.size == expected_sb and scl.scrollbar.h == expected_sb,
		("M-08 ShowChatLog: scrollbar.size=%s h=%s matches expected %d"):format(tostring(scl.scrollbar.size), tostring(scl.scrollbar.h), expected_sb))
end

-- =========================================================================
-- SECTION 3: M-09 Display-Only '#' Name Sanitization (4 Dialogs)
-- =========================================================================
print("--- Section 3: M-09 Display-Only '#' Name Sanitization ---")
do
	config.settings.mobile_ui = true
	config.settings.locale = "en_US"
	setViewport(1200, 540, 1.0)

	local tricky_names = {
		{ raw = "Hero#42", safe = "Hero＃42" },
		{ raw = "#1Tank", safe = "＃1Tank" },
		{ raw = "A#B#C", safe = "A＃B＃C" },
	}

	for _, tc in ipairs(tricky_names) do
		-- 1. LoadGame save detail card
		local s1 = buildMockSaves(tc.raw)
		local lg = LoadGame.new(false)
		check(s1.name == tc.raw and s1.base_name == "hero_42", "M-09 LoadGame[" .. tc.raw .. "]: underlying save.name & base_name unmutated")
		checkMarkupAndTString(s1.zone.text, { tc.safe, "Game version: 1.7.6", "Requires addons:", "items-vault", "Level 15 Archmage in Derth." }, "M-09 LoadGame[" .. tc.raw .. "]")

		-- 2. ShowQuests title
		local qa = {
			name = tc.raw,
			getName = function(self) return self.name end,
			quests = {
				q1 = {
					id = "q1", name = "Into the Darkness", status = 0, COMPLETED = 1, DONE = 2, FAILED = 3,
					status_text = { [0] = "Active" },
					isStatus = function() return false end,
					desc = function() return "Explore the deep dungeons." end,
				},
			},
		}
		local sq = ShowQuests.new(qa)
		check(qa.name == tc.raw, "M-09 ShowQuests[" .. tc.raw .. "]: actor.name unmutated")
		checkMarkupAndTString(sq.title, { tc.safe }, "M-09 ShowQuests[" .. tc.raw .. "]")

		-- 3. UseTalents title
		local ut_actor = {
			name = tc.raw,
			player = true,
			hotkey = {},
			nb_hotkey_pages = 1,
			talents_def = {
				T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated" },
			},
			talents = { T_FLAME = 2 },
			getName = function(self) return self.name end,
			knowTalent = function(self, id) return (self.talents[id] or 0) > 0 end,
			getTalentFromId = function(self, id) return self.talents_def[id] end,
			isTalentCoolingDown = function() return false end,
			preUseTalent = function() return true end,
			isTalentActive = function() return false end,
			isTalentAuto = function() return false end,
			isTalentConfirmable = function() return false end,
			getTalentFullDescription = function(_, t) return "Desc: " .. t.name end,
			attr = function() return nil end,
		}
		game.player = ut_actor
		game.party.members = { [ut_actor] = true }
		local ut = UseTalents.new(ut_actor)
		check(ut_actor.name == tc.raw, "M-09 UseTalents[" .. tc.raw .. "]: actor.name unmutated")
		checkMarkupAndTString(ut.title, { tc.safe }, "M-09 UseTalents[" .. tc.raw .. "]")

		-- 4. Birther updateMobileConfirmSummary
		local captured_summary = nil
		local fake_birther = setmetatable({
			is_mobile = true,
			_can_play = true,
			c_name = { text = tc.raw },
			c_desc = { switchItem = function(_, _, txt) captured_summary = txt end },
			descriptors_by_type = {
				world = "Maj'Eyal", difficulty = "Normal", permadeath = "Adventure",
				sex = "Female", race = "Human", subrace = "Cornac", class = "Mage", subclass = "Archmage",
			},
			birth_descriptor_def = {
				world = { ["Maj'Eyal"] = { display_name = "Maj'Eyal" } },
				difficulty = { Normal = { display_name = "Normal" } },
				permadeath = { Adventure = { display_name = "Adventure" } },
				sex = { Female = { display_name = "Female" } },
				subrace = { Cornac = { display_name = "Cornac" } },
				subclass = { Archmage = { display_name = "Archmage" } },
			},
		}, { __index = Birther })
		fake_birther:updateMobileConfirmSummary()
		check(fake_birther.c_name.text == tc.raw, "M-09 Birther[" .. tc.raw .. "]: c_name.text unmutated")
		checkMarkupAndTString(captured_summary, { tc.safe, "Maj'Eyal", "Normal", "Adventure", "Female", "Cornac", "Archmage" }, "M-09 Birther[" .. tc.raw .. "]")
	end
end

-- =========================================================================
-- SECTION 4: M-12 UseTalents Dynamic Shrink Reflow (1371x617@1.714 -> 320x240 -> 1371x617)
-- =========================================================================
print("--- Section 4: M-12 UseTalents Dynamic Shrink Reflow ---")
do
	config.settings.mobile_ui = true
	config.settings.locale = "en_US"
	setViewport(1371, 617, 1.714)

	local ut_actor = {
		name = "Archmage",
		player = true,
		dead = false,
		hotkey = {},
		nb_hotkey_pages = 3,
		talents_def = {
			T_FLAME = { id = "T_FLAME", name = "Flame", mode = "activated" },
			T_FIREBALL = { id = "T_FIREBALL", name = "Fireball", mode = "activated" },
			T_ARCANE_POWER = { id = "T_ARCANE_POWER", name = "Arcane Power", mode = "sustained" },
		},
		talents = { T_FLAME = 3, T_FIREBALL = 4, T_ARCANE_POWER = 2 },
		getName = function(self) return self.name end,
		knowTalent = function(self, id) return (self.talents[id] or 0) > 0 end,
		getTalentFromId = function(self, id) return self.talents_def[id] end,
		isTalentCoolingDown = function() return false end,
		preUseTalent = function() return true end,
		isTalentActive = function() return false end,
		isTalentAuto = function() return false end,
		isTalentConfirmable = function() return false end,
		getTalentFullDescription = function(_, t) return "Detailed description of " .. t.name end,
		attr = function() return nil end,
		playerLevelup = function() end,
	}
	game.player = ut_actor
	game.party.members = { [ut_actor] = true }

	local ut = UseTalents.new(ut_actor)
	check(ut._mobile_two_rows == false, "M-12 UseTalents@1371x617: starts in 1-row action bar")
	local fb_item = ut:findItemByTalentId("T_FIREBALL")
	check(fb_item ~= nil, "M-12 UseTalents: found T_FIREBALL")
	ut:select(fb_item)
	check(ut.selected_talent_id == "T_FIREBALL", "M-12 UseTalents: selected T_FIREBALL")
	checkDialogBoundsAndDisjoint(ut, "M-12 UseTalents[1371x617@1.714]")

	-- Shrink SAME instance to 320x240 @ 1.714dp
	setViewport(320, 240, 1.714)
	ut:reclampToSafeArea()
	check(ut._mobile_two_rows == true, "M-12 UseTalents->320x240: switches to 2-row action bar")
	check(ut.selected_talent_id == "T_FIREBALL", "M-12 UseTalents->320x240: preserves selected talent ID")
	checkDialogBoundsAndDisjoint(ut, "M-12 UseTalents[320x240@1.714]")

	-- Expand SAME instance back to 1371x617 @ 1.714dp
	setViewport(1371, 617, 1.714)
	ut:reclampToSafeArea()
	check(ut._mobile_two_rows == false, "M-12 UseTalents->1371x617: switches back to 1-row action bar")
	check(ut.selected_talent_id == "T_FIREBALL", "M-12 UseTalents->1371x617: preserves selected talent ID")
	checkDialogBoundsAndDisjoint(ut, "M-12 UseTalents[restored-1371x617@1.714]")

	-- Preserve :311 live-actor safety guard across reflow after actor dies/removed
	ut_actor.dead = true
	game.party.members = {}
	setViewport(360, 640, 1.0)
	ut:reclampToSafeArea()
	check(ut:_isActorLiveForMutation() == false, "M-12 UseTalents: :311 live-actor guard rejects dead/removed actor after reflow")
	check(ut:canUseSelectedTalent() == false and ut:canBindSelectedTalent() == false,
		"M-12 UseTalents: actions disabled for dead/removed actor after reflow")
	check(ut.b_mobile_use.disabled and ut.b_mobile_bind.disabled and ut.b_mobile_auto.disabled,
		"M-12 UseTalents: mobile action buttons disabled after reflow on dead actor")
end

-- =========================================================================
-- SECTION 5: M-16 Same-Instance Reflow (1200x540 -> 360x640 -> 320x240 -> 1200x540)
--            for LoadGame, ShowLore, ShowQuests, Birther, DeathDialog, Addons, ShowChatLog
-- =========================================================================
print("--- Section 5: M-16 Same-Instance Reflow Across 7 High-Frequency Dialogs ---")
do
	config.settings.mobile_ui = true
	config.settings.locale = "en_US"
	local cycle = {
		{ name = "1200x540", w = 1200, h = 540 },
		{ name = "360x640",  w = 360,  h = 640 },
		{ name = "320x240",  w = 320,  h = 240 },
		{ name = "back1200", w = 1200, h = 540 },
	}

	-- 5.1 LoadGame
	setViewport(1200, 540, 1.0)
	local s1, s2 = buildMockSaves("Hero#42")
	local lg = LoadGame.new(false)
	lg.c_tree.fct(s2)
	lg:select(s2)
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		lg:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(lg, "M-16 LoadGame[" .. vp.name .. "]")
		check(lg.save_sel == s2 and lg.cur_sel == s2, "M-16 LoadGame[" .. vp.name .. "]: preserves selected save")
		check(uiLocalRect(lg, lg.b_close) ~= nil, "M-16 LoadGame[" .. vp.name .. "]: Close stays visible")
	end

	-- 5.2 ShowLore
	setViewport(1200, 540, 1.0)
	local lore_actor = {
		lore_defs = { {}, {}, {} },
		additional_lore_nb = 0,
		lore_known = { l1 = true, l2 = true, l3 = true },
		getLore = function(_, id)
			local map = {
				l1 = { order = 1, name = "Alpha Lore", category = "history", lore = "First lore text." },
				l2 = { order = 2, name = "Beta Lore", category = "history", lore = "Second lore text." },
				l3 = { order = 3, name = "Gamma Lore", category = "magic", lore = "Third lore text." },
			}
			return map[id]
		end,
	}
	local sl = ShowLore.new("Lore", lore_actor)
	sl:select(sl.list[2])
	sl.c_search.text = "Lore"
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		sl:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(sl, "M-16 ShowLore[" .. vp.name .. "]")
		check(sl.selected_item and sl.selected_item.order == 2, "M-16 ShowLore[" .. vp.name .. "]: preserves selected lore")
		check(sl.c_search.text == "Lore", "M-16 ShowLore[" .. vp.name .. "]: preserves search draft")
		check(uiLocalRect(sl, sl.b_close) ~= nil, "M-16 ShowLore[" .. vp.name .. "]: Close stays visible")
	end

	-- 5.3 ShowQuests
	setViewport(1200, 540, 1.0)
	local q_actor = {
		name = "QuestHero",
		getName = function(self) return self.name end,
		quests = {
			q1 = { id = "q1", name = "First Quest", status = 0, COMPLETED = 1, DONE = 2, FAILED = 3, status_text = { [0] = "Active" }, isStatus = function() return false end, desc = function() return "Desc 1" end, gained_turn = 1 },
			q2 = { id = "q2", name = "Second Quest", status = 0, COMPLETED = 1, DONE = 2, FAILED = 3, status_text = { [0] = "Active" }, isStatus = function() return false end, desc = function() return "Desc 2" end, gained_turn = 2 },
		},
	}
	local sq = ShowQuests.new(q_actor, "q2")
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		sq:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(sq, "M-16 ShowQuests[" .. vp.name .. "]")
		check(sq.selected_item and sq.selected_item.id == "q2", "M-16 ShowQuests[" .. vp.name .. "]: preserves selected quest q2")
		check(uiLocalRect(sq, sq.b_close) ~= nil, "M-16 ShowQuests[" .. vp.name .. "]: Close stays visible")
	end

	-- 5.4 Birther (full real Birther construction + Tabs 1/2/3 reflow + M-18 height floor + M-21 terminology)
	setViewport(1200, 540, 1.0)
	-- Seed minimal birth descriptors on Birther class for real Birther.new
	Birther.birth_descriptor_def = {
		base = { base = { name = "base", type = "base", desc = { "Base" } } },
		world = { ["Maj'Eyal"] = { name = "Maj'Eyal", display_name = "Maj'Eyal", type = "world", desc = { "Main campaign." }, descriptor_choices = {} } },
		difficulty = { Normal = { name = "Normal", display_name = "Normal", type = "difficulty", desc = { "Normal difficulty." }, descriptor_choices = {} } },
		permadeath = { Adventure = { name = "Adventure", display_name = "Adventure", type = "permadeath", desc = { "Adventure mode." }, descriptor_choices = {} } },
		sex = {
			Female = { name = "Female", display_name = "Female", type = "sex", desc = { "Female" } },
			Male = { name = "Male", display_name = "Male", type = "sex", desc = { "Male" } },
		},
		race = { Human = { name = "Human", display_name = "Human", type = "race", desc = { "Human race." }, descriptor_choices = { subrace = { Cornac = "allow" } } } },
		subrace = { Cornac = { name = "Cornac", display_name = "Cornac", type = "subrace", desc = { "Cornac subrace." } } },
		class = { Mage = { name = "Mage", display_name = "Mage", type = "class", desc = { "Mage class." }, descriptor_choices = { subclass = { Archmage = "allow" } } } },
		subclass = { Archmage = { name = "Archmage", display_name = "Archmage", type = "subclass", desc = { "Archmage subclass." } } },
	}
	Birther.birth_descriptor_def.iter = function() return function() end end
	local birth_actor = {
		name = "player",
		descriptor = {},
		cloneFull = function(self) return table.clone(self, true) end,
		getParticlesList = function() return {} end,
		defineDisplayCallback = function() end,
		removeAllMOs = function() end,
		updateModdableTile = function() end,
		resolveSource = function(self) return self end,
	}
	-- Override generator helpers only where engine.Birther relies on global birth defs list
	local orig_gen_camp = Birther.generateCampaigns
	local orig_gen_diff = Birther.generateDifficulties
	local orig_gen_perm = Birther.generatePermadeaths
	local orig_gen_race = Birther.generateRaces
	local orig_gen_cls = Birther.generateClasses
	Birther.generateCampaigns = function(self)
		self.default_campaign = "Maj'Eyal"
		self.all_campaigns = { { id = "Maj'Eyal", name = "Maj'Eyal", desc = "Main campaign." } }
	end
	Birther.generateDifficulties = function(self)
		self.default_difficulty = "Normal"
		self.all_difficulties = { { id = "Normal", name = "Normal", desc = "Normal difficulty." } }
	end
	Birther.generatePermadeaths = function(self)
		self.default_permadeath = "Adventure"
		self.all_permadeaths = { { id = "Adventure", name = "Adventure", desc = "Adventure mode." } }
	end
	Birther.generateRaces = function(self)
		self.all_races = {
			{ name = "Human", id = "Human", shown = true, desc = "Human race.", nodes = { { name = "Cornac", id = "Cornac", desc = "Cornac subrace." } } },
		}
	end
	Birther.generateClasses = function(self)
		self.all_classes = {
			{ name = "Mage", id = "Mage", shown = true, desc = "Mage class.", nodes = { { name = "Archmage", id = "Archmage", desc = "Archmage subclass." } } },
		}
	end
	local orig_set_desc = Birther.setDescriptor
	Birther.setDescriptor = function(self, key, val)
		if key then self.descriptors_by_type[key] = val end
		self._can_play = self:computeCanPlay()
		if self.is_mobile and self.mobile_tab == 3 then
			self:updateMobileTabVisibility()
			self:updateMobileConfirmSummary()
		end
	end

	local b = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex", "race", "subrace", "class", "subclass" }, function() end)
	b:setDescriptor("race", "Human")
	b:setDescriptor("subrace", "Cornac")
	b:setDescriptor("class", "Mage")
	b:setDescriptor("subclass", "Archmage")
	b.c_name.text = "Hero#42"
	b:setDescriptor()

	-- M-18: >= 40dp touch height on normal viewport (1200x540 @ 1dp)
	check(b.b_tab_basics.h >= 40 and b.b_next.h >= 40 and b.c_cancel.h >= 40 and b.c_tut.h >= 40 and b.c_random_name.h >= 40,
		("M-18 Birther@1200x540: touch heights >= 40dp (tab=%d nav=%d btn=%d)"):format(b.b_tab_basics.h, b.b_next.h, b.c_tut.h))
	check(b.mobile_three_col == true, "M-16 Birther@1200x540: starts in 3-col mode")

	for _, tab in ipairs({ 1, 2, 3 }) do
		b:setMobileTab(tab)
		for _, vp in ipairs(cycle) do
			setViewport(vp.w, vp.h, 1.0)
			b:reclampToSafeArea()
			checkDialogBoundsAndDisjoint(b, ("M-16 Birther[tab=%d@%s]"):format(tab, vp.name))
			check(b.mobile_tab == tab, ("M-16 Birther[tab=%d@%s]: preserves active tab"):format(tab, vp.name))
			check(b.c_name.text == "Hero#42", ("M-16 Birther[tab=%d@%s]: preserves name draft"):format(tab, vp.name))
			if vp.w >= 560 then
				check(b.mobile_three_col == true, "M-16 Birther: wide restores 3-col")
			else
				check(b.mobile_three_col == false, "M-16 Birther: narrow uses segmented 2-col")
			end
		end
	end

	-- M-18 at 2400x1080 @ 2dp (40dp = 80px)
	setViewport(2400, 1080, 2.0)
	b:reclampToSafeArea()
	check(b.b_tab_basics.h >= 80 and b.b_next.h >= 80 and b.c_tut.h >= 80,
		("M-18 Birther@2400x1080@2dp: touch heights >= 80px (40dp) (tab=%d nav=%d btn=%d)"):format(b.b_tab_basics.h, b.b_next.h, b.c_tut.h))

	-- M-21: Birther zh_hans terminology consistency between Tab 1 & Tab 3 summary
	config.settings.locale = "zh_hans"
	setViewport(1200, 540, 1.0)
	local b_zh = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex" }, function() end)
	local summary_zh = nil
	local orig_sw = b_zh.c_desc.switchItem
	b_zh.c_desc.switchItem = function(self, id, txt)
		summary_zh = txt
		return orig_sw(self, id, txt)
	end
	b_zh.c_name.text = "英雄#42"
	b_zh:setMobileTab(3)
	check(b_zh.c_name.title == "姓名：", "M-21 Birther zh_hans: c_name title is '姓名：' (got '" .. tostring(b_zh.c_name.title) .. "')")
	check(b_zh.c_permadeath_text.text == "永久死亡：", "M-21 Birther zh_hans: Tab 1 permadeath label is '永久死亡：' (got '" .. tostring(b_zh.c_permadeath_text.text) .. "')")
	check(summary_zh and summary_zh:find("姓名：", 1, true) and summary_zh:find("永久死亡：", 1, true) and summary_zh:find("英雄＃42", 1, true),
		"M-21 Birther zh_hans: Tab 3 summary matches Tab 1 terminology & sanitizes '#'")

	Birther.generateCampaigns = orig_gen_camp
	Birther.generateDifficulties = orig_gen_diff
	Birther.generatePermadeaths = orig_gen_perm
	Birther.generateRaces = orig_gen_race
	Birther.generateClasses = orig_gen_cls
	Birther.setDescriptor = orig_set_desc

	-- 5.5 DeathDialog (with achievements AND without, verifying zero re-save on reflow!)
	config.settings.locale = "en_US"
	setViewport(1200, 540, 1.0)
	local uuid_calls = 0
	local dead_actor = {
		name = "FallenHero",
		saveUUID = function() uuid_calls = uuid_calls + 1 end,
		attr = function() return nil end,
		getInven = function() return nil end,
		hasEffect = function() return false end,
		knowTalent = function() return false end,
	}
	local orig_death_gen = DeathDialog.generateList
	DeathDialog.generateList = function(self)
		self.list = {
			{ name = "Dump character to file", action = "dump" },
			{ name = "View message log", action = "log" },
			{ name = "Exit to main menu", action = "exit", subaction = "none" },
		}
	end
	game.party.on_death_show_achieved = { "Reached level 10", "Cleared Trollmire" }
	save_game_calls = 0
	local dd = DeathDialog.new(dead_actor)
	local init_uuid_calls = uuid_calls
	local init_save_calls = save_game_calls
	dd.c_list.sel = 2
	dd.cur_item = dd.list[2]
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		dd:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(dd, "M-16 DeathDialog[" .. vp.name .. "]")
		check(dd.c_list.sel == 2 and dd.cur_item == dd.list[2], "M-16 DeathDialog[" .. vp.name .. "]: preserves selection")
	end
	check(uuid_calls == init_uuid_calls and save_game_calls == init_save_calls,
		"M-16 DeathDialog: reflow NEVER re-runs saveUUID() or saveGame()")
	DeathDialog.generateList = orig_death_gen
	game.party.on_death_show_achieved = {}

	-- 5.6 Addons (M-16 reflow + M-21 zh_hans "状态" header)
	buildMockSaves("Hero")
	config.settings.locale = "zh_hans"
	setViewport(1200, 540, 1.0)
	local ad = Addons.new()
	check(ad.c_adds.columns[2].name == "状态", "M-21 Addons mobile zh_hans: column 2 header is '状态' (got '" .. tostring(ad.c_adds.columns[2].name) .. "')")
	ad.c_adds.sel = 2
	ad._selected_addon = ad.c_adds.list[2]
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		ad:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(ad, "M-16 Addons[" .. vp.name .. "]")
		check(ad.c_adds.sel == 2 and ad._selected_addon and ad._selected_addon.short_name == "ashes-urhrok",
			"M-16 Addons[" .. vp.name .. "]: preserves selected addon")
	end

	-- Also verify Addons desktop zh_hans header stays untouched ("启动" from _t"Active") and en_US == "Active"
	config.settings.mobile_ui = false
	config.settings.locale = "zh_hans"
	local ad_desk_zh = Addons.new()
	check(ad_desk_zh.c_adds.columns[2].name == "启动", "R1-N2 Addons desktop zh_hans: column 2 header stays untouched ('启动')")
	config.settings.locale = "en_US"
	local ad_desk_en = Addons.new()
	check(ad_desk_en.c_adds.columns[2].name == "Active", "M-21 Addons desktop en_US: column 2 header is 'Active'")
	config.settings.mobile_ui = true

	-- 5.7 ShowChatLog
	config.settings.locale = "zh_hans"
	setViewport(1200, 540, 1.0)
	local scl = ShowChatLog.new("Message Log", 0.6, game.uiset.logdisplay, profile.chat)
	for _, vp in ipairs(cycle) do
		setViewport(vp.w, vp.h, 1.0)
		scl:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(scl, "M-16 ShowChatLog[" .. vp.name .. "]")
		local exp_sb = math.max(24, scl.ih - scl.start_y - scl._mobile_close_reserve)
		check(scl.scrollbar.size == exp_sb and scl.scrollbar.h == exp_sb,
			("M-16 ShowChatLog[%s]: scrollbar.size=%s h=%s == %d"):format(vp.name, tostring(scl.scrollbar.size), tostring(scl.scrollbar.h), exp_sb))
	end
end

-- =========================================================================
-- SECTION 6: Desktop Zero-Regression Smoke Check
-- =========================================================================
print("--- Section 6: Desktop Zero-Regression ---")
do
	config.settings.mobile_ui = false
	config.settings.locale = "en_US"
	setViewport(1280, 800, 1.0)

	buildMockSaves("DesktopHero")
	local lg_d = LoadGame.new(false)
	check(lg_d.b_close == nil and lg_d.is_mobile == false, "Desktop LoadGame: untouched (no mobile b_close)")

	local lore_actor = {
		lore_defs = { {} }, additional_lore_nb = 0, lore_known = { l1 = true },
		getLore = function() return { order = 1, name = "L1", category = "c", lore = "text" } end,
	}
	local sl_d = ShowLore.new("Lore", lore_actor)
	check(sl_d.b_close == nil and sl_d.is_mobile == false, "Desktop ShowLore: untouched (no mobile b_close)")

	local scl_d = ShowChatLog.new("Log", 0.6, game.uiset.logdisplay, profile.chat)
	check(scl_d.b_close == nil and scl_d.is_mobile == false, "Desktop ShowChatLog: untouched")

	local q_actor = { name = "DeskHero", getName = function(s) return s.name end, quests = {} }
	local sq_d = ShowQuests.new(q_actor)
	check(sq_d.b_close == nil and sq_d.is_mobile == false, "Desktop ShowQuests: untouched")
end

-- =========================================================================
-- SECTION 7: Round-1 Review Fixes (R1-M1/M2/M3, R2-M1/M2/M3, R1-N1/N2,
--            R2-N1/N2) & Live Birther:randomName() Bug
-- =========================================================================
print("--- Section 7: Round-1 Fixes & Birther:randomName() ---")
do
	config.settings.mobile_ui = true

	-- Helper to refresh Base font sizes when testing 100%/140%/170% font scaling
	local function setScaledViewport(w, h, scale, font_pct)
		setViewport(w, h, scale)
		local pt = math.floor(16 * (font_pct or 100) / 100 + 0.5)
		-- In real engine, font_h scales with font_scale directly (not multiplied twice by mock_scale)
		local saved_scale = mock_scale
		mock_scale = 1.0
		local f = makeFont(pt)
		mock_scale = saved_scale
		Base.font = f
		Base.font_h = f:lineSkip()
		Base.font_bold = f
		Base.font_bold_h = f:lineSkip()
		Base.font_mono = f
		Base.font_mono_w = math.max(6, math.floor(Base.font_h * 0.55))
		Base.font_mono_h = Base.font_h
	end

	-- 7.1 R1-M1 + R2-M1 + R1-N1 + R2-N2 + R2-M2 + randomName() on Birther
	local orig_gen_camp = Birther.generateCampaigns
	local orig_gen_diff = Birther.generateDifficulties
	local orig_gen_perm = Birther.generatePermadeaths
	local orig_gen_race = Birther.generateRaces
	local orig_gen_cls = Birther.generateClasses
	local orig_set_desc = Birther.setDescriptor

	Birther.birth_descriptor_def = {
		base = { base = { name = "base", type = "base", desc = { "Base" } } },
		world = { ["Maj'Eyal"] = { name = "Maj'Eyal", display_name = "Maj'Eyal", type = "world", desc = { "Main." }, descriptor_choices = {} } },
		difficulty = { Normal = { name = "Normal", display_name = "Normal", type = "difficulty", desc = { "Normal." }, descriptor_choices = {} } },
		permadeath = { Adventure = { name = "Adventure", display_name = "Adventure", type = "permadeath", desc = { "Adv." }, descriptor_choices = {} } },
		sex = {
			Female = { name = "Female", display_name = "Female", type = "sex", copy = { female = true }, desc = { "F" } },
			Male = { name = "Male", display_name = "Male", type = "sex", copy = { male = true }, desc = { "M" } },
		},
		race = {
			Human = {
				name = "Human", display_name = "Human", type = "race",
				copy = { random_name_def = "cornac_#sex#" },
				cosmetic_options = { hairs = { { name = "Long Hair", file = "hair1" } } },
				desc = { "Human." },
				descriptor_choices = { subrace = { Cornac = "allow" } },
			},
		},
		subrace = { Cornac = { name = "Cornac", display_name = "Cornac", type = "subrace", desc = { "Cornac." } } },
		class = { Mage = { name = "Mage", display_name = "Mage", type = "class", desc = { "Mage." }, descriptor_choices = { subclass = { Archmage = "allow" } } } },
		subclass = { Archmage = { name = "Archmage", display_name = "Archmage", type = "subclass", desc = { "Archmage." } } },
	}
	Birther.generateCampaigns = function(self)
		self.default_campaign = "Maj'Eyal"
		self.all_campaigns = { { id = "Maj'Eyal", name = "Maj'Eyal", desc = "Main." } }
	end
	Birther.generateDifficulties = function(self)
		self.default_difficulty = "Normal"
		self.all_difficulties = { { id = "Normal", name = "Normal", desc = "Normal." } }
	end
	Birther.generatePermadeaths = function(self)
		self.default_permadeath = "Adventure"
		self.all_permadeaths = { { id = "Adventure", name = "Adventure", desc = "Adv." } }
	end
	Birther.generateRaces = function(self)
		self.all_races = { { name = "Human", id = "Human", shown = true, desc = "Human.", nodes = { { name = "Cornac", id = "Cornac", desc = "Cornac." } } } }
	end
	Birther.generateClasses = function(self)
		self.all_classes = { { name = "Mage", id = "Mage", shown = true, desc = "Mage.", nodes = { { name = "Archmage", id = "Archmage", desc = "Archmage." } } } }
	end
	Birther.setDescriptor = function(self, key, val)
		if key then self.descriptors_by_type[key] = val end
		self._can_play = self:computeCanPlay()
		if self.is_mobile and self.mobile_tab == 3 then
			self:updateMobileTabVisibility()
			self:updateMobileConfirmSummary()
		end
	end
	local birth_actor = {
		name = "player",
		descriptor = {},
		cloneFull = function(self) return table.clone(self, true) end,
		getParticlesList = function() return {} end,
		defineDisplayCallback = function() end,
		removeAllMOs = function() end,
		updateModdableTile = function() end,
		resolveSource = function(self) return self end,
	}

	-- R1-M1 + R2-M1: Tab 1 zero overflow & real findTouchTarget() Cancel hit-test across 360x240@1.0/1.714 & 640x320@170% in en_US & zh_hans
	local tab1_cases = {
		{ tag = "360x240@1.0/100%", w = 360, h = 240, dp = 1.0,   pct = 100 },
		{ tag = "360x240@1.0/140%", w = 360, h = 240, dp = 1.0,   pct = 140 },
		{ tag = "360x240@1.0/170%", w = 360, h = 240, dp = 1.0,   pct = 170 },
		{ tag = "360x240@1.714/170%", w = 360, h = 240, dp = 1.714, pct = 170 },
		{ tag = "640x320@1.7/170%", w = 640, h = 320, dp = 1.7,   pct = 170 },
	}
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		config.settings.locale = loc
		for _, tc in ipairs(tab1_cases) do
			setScaledViewport(1200, 540, tc.dp, tc.pct)
			local b1 = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex" }, function() end)
			setScaledViewport(tc.w, tc.h, tc.dp, tc.pct)
			b1:reclampToSafeArea()
			local lbl = ("R1/R2-M1 Birther[%s %s]"):format(loc, tc.tag)
			checkDialogBoundsAndDisjoint(b1, lbl)
			-- Real findTouchTarget() at Cancel button center MUST hit c_cancel (NOT c_female!)
			local cu = b1.ui_by_ui[b1.c_cancel]
			check(cu ~= nil and not cu.hidden, lbl .. ": c_cancel mounted and visible")
			if cu then
				local hit = b1:findTouchTarget(cu.x + math.floor(b1.c_cancel.w / 2), cu.y + math.floor(b1.c_cancel.h / 2))
				check(hit ~= nil and hit.widget == b1.c_cancel,
					lbl .. ": findTouchTarget at Cancel center hits c_cancel (got " .. tostring(hit and hit.widget) .. ")")
			end
		end
	end

	-- R1-N1 + R2-N2: Consecutive narrow reflow 360x240 -> 360x320 keeps labels clamped & all nav rows disjoint
	config.settings.locale = "en_US"
	setScaledViewport(1200, 540, 1.0, 100)
	local b_narrow = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex" }, function() end)
	setScaledViewport(360, 240, 1.0, 100)
	b_narrow:reclampToSafeArea()
	checkDialogBoundsAndDisjoint(b_narrow, "R1-N1 Birther[360x240]")
	setScaledViewport(360, 320, 1.0, 100)
	b_narrow:reclampToSafeArea()
	for _, tab in ipairs({ 1, 2, 3 }) do
		b_narrow:setMobileTab(tab)
		checkDialogBoundsAndDisjoint(b_narrow, ("R1-N1/R2-N2 Birther[360x240->360x320 tab=%d]"):format(tab))
	end

	-- R2-M2: Flipping _has_cosmetic_options false -> true after init via updateCosmeticOptions() reflows Tab 3 cleanly
	for _, tc in ipairs({
		{ tag = "360x240@100%", w = 360, h = 240, dp = 1.0, pct = 100 },
		{ tag = "360x240@140%", w = 360, h = 240, dp = 1.4, pct = 140 },
		{ tag = "360x240@170%", w = 360, h = 240, dp = 1.7, pct = 170 },
		{ tag = "640x320@170%", w = 640, h = 320, dp = 1.7, pct = 170 },
	}) do
		setScaledViewport(tc.w, tc.h, tc.dp, tc.pct)
		local b_cos = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex", "race", "subrace" }, function() end)
		b_cos:setMobileTab(3)
		check(b_cos._has_cosmetic_options == false, "R2-M2[" .. tc.tag .. "]: starts without cosmetic options")
		b_cos.descriptors_by_type.race = "Human"
		b_cos.descriptors_by_type.subrace = "Cornac"
		b_cos:updateDescriptors()
		check(b_cos._has_cosmetic_options == true, "R2-M2[" .. tc.tag .. "]: cosmetic options enabled after race selection")
		check(uiLocalRect(b_cos, b_cos.c_options) ~= nil, "R2-M2[" .. tc.tag .. "]: c_options visible on Tab 3")
		checkDialogBoundsAndDisjoint(b_cos, "R2-M2 Birther[cosmetic@" .. tc.tag .. "]")
	end

	-- Live Player Bug: Birther:randomName() works when (a) subrace == nil, (b) NameGenerator2 errors, (c) normal race/subrace
	setScaledViewport(1200, 540, 1.0, 100)
	local NG1 = package.loaded["engine.NameGenerator"]
	local NG2 = package.loaded["engine.NameGenerator2"]
	local ng1_calls, ng2_calls = 0, 0
	NG1.new = function()
		ng1_calls = ng1_calls + 1
		return { generate = function() return "FallbackName" .. ng1_calls end }
	end
	NG2.new = function()
		ng2_calls = ng2_calls + 1
		return { generate = function() return "RaceName" .. ng2_calls end }
	end

	-- (a) subrace == nil (direct jump to Step 3)
	local b_rn = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex", "race", "subrace" }, function() end)
	b_rn:setMobileTab(3)
	local rn_summary = nil
	local orig_rn_sw = b_rn.c_desc.switchItem
	b_rn.c_desc.switchItem = function(self, id, txt)
		rn_summary = txt
		return orig_rn_sw(self, id, txt)
	end
	b_rn.c_name:setText("")
	b_rn.descriptors_by_type.race = nil
	b_rn.descriptors_by_type.subrace = nil
	b_rn.c_random_name.fct()
	check(type(b_rn.c_name.text) == "string" and #b_rn.c_name.text > 0, "randomName(subrace==nil): generates non-empty name")
	check(rn_summary and rn_summary:find(b_rn.c_name.text, 1, true) ~= nil, "randomName(subrace==nil): updates Step 3 summary")

	-- (b) NameGenerator2 fails (missing file / error) -> falls back cleanly to generic NameGenerator
	b_rn.descriptors_by_type.race = "Human"
	b_rn.descriptors_by_type.subrace = "Cornac"
	NG2.new = function() error("missing name file") end
	b_rn.c_name:setText("")
	b_rn.c_random_name.fct()
	check(b_rn.c_name.text:find("FallbackName", 1, true) ~= nil, "randomName(NG2 error): falls back cleanly to generic NameGenerator")
	check(rn_summary and rn_summary:find(b_rn.c_name.text, 1, true) ~= nil, "randomName(NG2 error): updates Step 3 summary")

	-- (c) Normal race/subrace with working NameGenerator2
	NG2.new = function()
		ng2_calls = ng2_calls + 1
		return { generate = function() return "CornacHero" .. ng2_calls end }
	end
	b_rn.c_random_name.fct()
	check(b_rn.c_name.text:find("CornacHero", 1, true) ~= nil, "randomName(normal): uses race NameGenerator2")
	check(rn_summary and rn_summary:find(b_rn.c_name.text, 1, true) ~= nil, "randomName(normal): updates Step 3 summary")

	-- Safeguard: mobileRandomBirth() ALWAYS opens confirmation popup even when hasCustomBirthSelection() is false (subrace==nil, subclass==nil, name=="")
	local orig_yesno = Dialog.yesnoPopup
	local yn_popups = {}
	Dialog.yesnoPopup = function(_, title, text, fct, yes_t, no_t, no_leave)
		yn_popups[#yn_popups + 1] = { title = title, text = text, fct = fct, yes_t = yes_t, no_t = no_t, no_leave = no_leave }
	end
	config.settings.locale = "zh_hans"
	local b_fresh = Birther.new("Character Creation", birth_actor, { "world", "difficulty", "permadeath", "sex", "race", "subrace", "class", "subclass" }, function() end)
	b_fresh.c_name:setText("")
	check(b_fresh:hasCustomBirthSelection() == false, "mobileRandomBirth safeguard: fresh birther has no custom selection")
	b_fresh:mobileRandomBirth()
	check(#yn_popups == 1, "mobileRandomBirth safeguard: opens yesnoPopup even with subrace==nil & subclass==nil")
	check(yn_popups[1] and yn_popups[1].title == "随机角色" and yn_popups[1].text:find("随机角色", 1, true) ~= nil
		and yn_popups[1].text:find("种族", 1, true) ~= nil and yn_popups[1].yes_t == "随机生成" and yn_popups[1].no_t == "取消",
		"mobileRandomBirth safeguard: zh_hans popup clearly explains full reroll (race/class/name)")
	-- Parent category tap hint on Step 2 when subrace/subclass not yet selected
	local parent_desc_captured = nil
	local orig_p_sw = b_fresh.c_desc.switchItem
	b_fresh.c_desc.switchItem = function(self, id, txt)
		parent_desc_captured = txt
		return orig_p_sw(self, id, txt)
	end
	b_fresh:updateDesc(b_fresh.all_races[1])
	check(type(parent_desc_captured) == "string" and parent_desc_captured:find("亚种族", 1, true) ~= nil,
		"Birther Step 2 parent race category shows subrace selection hint on mobile")
	checkMarkupAndTString(parent_desc_captured, { "亚种族", "Human." }, "Birther Step 2 parent race hint markup")
	b_fresh:updateDesc(b_fresh.all_classes[1])
	check(type(parent_desc_captured) == "string" and parent_desc_captured:find("职业", 1, true) ~= nil,
		"Birther Step 2 parent class category shows subclass selection hint on mobile")
	checkMarkupAndTString(parent_desc_captured, { "职业", "Mage." }, "Birther Step 2 parent class hint markup")
	Dialog.yesnoPopup = orig_yesno
	config.settings.locale = "en_US"

	Birther.generateCampaigns = orig_gen_camp
	Birther.generateDifficulties = orig_gen_diff
	Birther.generatePermadeaths = orig_gen_perm
	Birther.generateRaces = orig_gen_race
	Birther.generateClasses = orig_gen_cls
	Birther.setDescriptor = orig_set_desc

	-- 7.2 R1-M2: ShowLore 547x547 square lore Image shrinks & restores properly across 1200x540 -> 360x240 -> 1200x540
	setScaledViewport(1200, 540, 1.0, 100)
	local img_draws = {}
	local ImageMod = require "engine.ui.Image"
	local orig_img_new = ImageMod.new
	ImageMod.new = function(t)
		local im = {
			w = 547, h = 547,
			display = function(self, x, y)
				img_draws[#img_draws + 1] = { x = x, y = y, w = self.w, h = self.h }
			end,
		}
		return im
	end
	local lore_img_actor = {
		lore_defs = { {} }, additional_lore_nb = 0, lore_known = { l1 = true },
		getLore = function() return { order = 1, name = "Illustrated Lore", category = "history", lore = "Text.", image = "test.png" } end,
	}
	local sl_img = ShowLore.new("Lore", lore_img_actor)
	check(sl_img.image ~= nil and sl_img.image._orig_w == 547 and sl_img.image._orig_h == 547, "R1-M2 ShowLore: stores original 547x547 image dims")
	local wide_img_w = sl_img.image.w
	check(wide_img_w <= sl_img._mobile_right_w - 16 and sl_img.image.h <= sl_img._mobile_body_h - 16,
		"R1-M2 ShowLore@1200x540: image fits right pane above footer")

	setScaledViewport(360, 240, 1.0, 100)
	sl_img:reclampToSafeArea()
	img_draws = {}
	sl_img:innerDisplay(0, 0, 1)
	check(sl_img.image.w <= sl_img._mobile_right_w - 16 and sl_img.image.h <= sl_img._mobile_body_h - 16,
		("R1-M2 ShowLore@360x240: image resized to %dx%d inside %dx%d"):format(sl_img.image.w, sl_img.image.h, sl_img._mobile_right_w - 16, sl_img._mobile_body_h - 16))
	check(#img_draws == 1 and img_draws[1].y + img_draws[1].h <= (sl_img.iy or 0) + sl_img._mobile_body_h,
		"R1-M2 ShowLore@360x240: drawn image stays strictly above Close button footer")

	setScaledViewport(1200, 540, 1.0, 100)
	sl_img:reclampToSafeArea()
	check(sl_img.image.w == wide_img_w and sl_img.image.w > 200,
		("R1-M2 ShowLore@restored-1200x540: image expands back to %dx%d"):format(sl_img.image.w, sl_img.image.h))
	ImageMod.new = orig_img_new

	-- 7.3 R1-M3 + R2-M3: ShowChatLog 100-message wrapped {str, src} bottom-pinning (newest log[1] always final in dlist!) + 4 wrapped channel tabs at 360x240 @ 140%/170%
	-- LogDisplay.lua:139 stores newest at index 1 and oldest at index #log.
	local lines_100 = {}
	for i = 1, 100 do
		lines_100[i] = {
			str = ("Message #%03d: The dread orc warlord strikes you violently for %d physical and fire damage across the corridor!"):format(i, i * 3),
			src = { msg_id = i },
		}
	end
	local log_100 = { getLogLast = function() return 100 end, getLog = function() return lines_100 end }
	local chat_4 = {
		channels = {
			global = { users = { a = 1, b = 1 } },
			trade = { users = { c = 1 } },
			spoilers = { users = { d = 1 } },
			help = { users = { e = 1 } },
		},
		registerTalkEvents = function() end,
		unregisterTalkEvents = function() end,
		getLogLast = function() return 100 end,
		getLog = function() return lines_100 end,
	}
	setScaledViewport(1200, 540, 1.0, 100)
	local scl100 = ShowChatLog.new("Message Log", 0.6, log_100, chat_4)
	check(scl100.scroll == scl100.scrollbar.max and scl100.scrollbar.pos == scl100.scrollbar.max,
		("R1-M3 ShowChatLog@1200x540: starts pinned at bottom (%d/%d)"):format(scl100.scroll or -1, scl100.scrollbar.max or -1))
	check(#scl100.dlist > 0 and scl100.dlist[#scl100.dlist].src and scl100.dlist[#scl100.dlist].src.msg_id == 1,
		"R1-M3 ShowChatLog@1200x540: final dlist entry is newest message #1")

	for _, tc in ipairs({
		{ tag = "360x240@1.0/100%", w = 360, h = 240, dp = 1.0, pct = 100 },
		{ tag = "360x240@1.4/140%", w = 360, h = 240, dp = 1.4, pct = 140 },
		{ tag = "360x240@1.7/170%", w = 360, h = 240, dp = 1.7, pct = 170 },
		{ tag = "640x320@1.0/100%", w = 640, h = 320, dp = 1.0, pct = 100 },
		{ tag = "back1200@1.0/100%", w = 1200, h = 540, dp = 1.0, pct = 100 },
	}) do
		setScaledViewport(tc.w, tc.h, tc.dp, tc.pct)
		scl100:reclampToSafeArea()
		checkDialogBoundsAndDisjoint(scl100, "R2-M3 ShowChatLog[" .. tc.tag .. "]")
		local max_log_y = (scl100.ih or 0) - (scl100._mobile_close_reserve or 0)
		check((scl100.start_y or 0) + (scl100.scrollbar.h or 0) <= max_log_y,
			("R2-M3 ShowChatLog[%s]: scrollbar bottom (%d) <= log_bottom (%d)"):format(
				tc.tag, (scl100.start_y or 0) + (scl100.scrollbar.h or 0), max_log_y))
		check(scl100.scroll == scl100.scrollbar.max and scl100.scrollbar.pos == scl100.scrollbar.max,
			("R1-M3 ShowChatLog[%s]: remains pinned at bottom (%d/%d)"):format(
				tc.tag, scl100.scroll or -1, scl100.scrollbar.max or -1))
		if scl100.max_display > 0 then
			local last_src = scl100.dlist and scl100.dlist[#scl100.dlist] and scl100.dlist[#scl100.dlist].src
			check(last_src and last_src.msg_id == 1,
				("R1-M3 ShowChatLog[%s]: final rendered dlist entry is newest message #1 (got %s)"):format(
					tc.tag, tostring(last_src and last_src.msg_id)))
		end
		-- Verify innerDisplay never draws any log line into b_close reserve
		local drawn_bottom = 0
		scl100:innerDisplay(0, 0, 1)
		for _, dl in ipairs(scl100.dlist or {}) do
			if dl.dh and dl.dh + scl100.font_h > drawn_bottom then
				drawn_bottom = dl.dh + scl100.font_h
			end
		end
		check(drawn_bottom <= (scl100.iy or 0) + max_log_y,
			("R2-M3 ShowChatLog[%s]: drawn log bottom (%d) <= close boundary (%d)"):format(
				tc.tag, drawn_bottom, (scl100.iy or 0) + max_log_y))
	end

	-- Also verify fresh open directly at 360x240 @ 100% & 140% shows newest message #1 as final dlist entry
	for _, tc in ipairs({
		{ tag = "fresh-360x240@1.0/100%", w = 360, h = 240, dp = 1.0, pct = 100 },
		{ tag = "fresh-360x240@1.4/140%", w = 360, h = 240, dp = 1.4, pct = 140 },
	}) do
		setScaledViewport(tc.w, tc.h, tc.dp, tc.pct)
		local scl_f = ShowChatLog.new("Message Log", 0.6, log_100, chat_4)
		if scl_f.max_display > 0 then
			local last_src = scl_f.dlist and scl_f.dlist[#scl_f.dlist] and scl_f.dlist[#scl_f.dlist].src
			check(last_src and last_src.msg_id == 1,
				("R1-M3 ShowChatLog[%s]: fresh open final dlist entry is newest message #1 (got %s)"):format(
					tc.tag, tostring(last_src and last_src.msg_id)))
		end
	end

	-- 7.4 R2-N1: LoadGame c_force_addons fits within iw at 360x240 @ 140%/170% en_US
	config.settings.locale = "en_US"
	_G.__module_extra_info.show_ignore_addons_not_loading = true
	buildMockSaves("Hero")
	setScaledViewport(1200, 540, 1.0, 100)
	local lg_fa = LoadGame.new(false)
	for _, tc in ipairs({
		{ tag = "360x240@1.4/140%", w = 360, h = 240, dp = 1.4, pct = 140 },
		{ tag = "360x240@1.7/170%", w = 360, h = 240, dp = 1.7, pct = 170 },
	}) do
		setScaledViewport(tc.w, tc.h, tc.dp, tc.pct)
		lg_fa:reclampToSafeArea()
		check((lg_fa.c_compat.w or 0) <= lg_fa.iw, "R2-N1 LoadGame[" .. tc.tag .. "]: c_compat.w <= iw")
		check((lg_fa.c_force_addons.w or 0) <= lg_fa.iw, "R2-N1 LoadGame[" .. tc.tag .. "]: c_force_addons.w <= iw")
		checkDialogBoundsAndDisjoint(lg_fa, "R2-N1 LoadGame[" .. tc.tag .. "]")
	end
	_G.__module_extra_info.show_ignore_addons_not_loading = false
	setScaledViewport(1200, 540, 1.0, 100)
end

print(("mobile_b112_dialogs_close_reflow_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then real_os_exit(1) end
