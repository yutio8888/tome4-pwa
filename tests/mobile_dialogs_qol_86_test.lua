-- Pure LuaJIT regression tests for Batch 86:
--   1. ShowQuests.lua: sorting selection identity fix (desktop + mobile),
--      mobile safe-area 2-column 1-tap reading, empty-state message, 44dp Close button.
--   2. UnlockDialog.lua: ACCEPT="EXIT" & single-fire on_exit guard, mobile safe-area
--      clamping, short natural height vs long scrollable Textzone, 44dp OK button.
--   3. GetQuantity.lua: Chronomancy coroutine commit order contract, mobile steppers
--      by range, deduplicated value-labeled presets (never auto-submit), bounded no-auto-IME
--      vs on-demand Numberbox tap IME vs unbounded auto-IME, wrapping prompt Textzone,
--      legal zero handling, 1-tap full-stack default confirm, desktop zero regression.
-- Run with: /usr/bin/luajit tests/mobile_dialogs_qol_86_test.lua

local real_os_exit = os.exit
local real_loadfile = loadfile
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = real_loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

-- Redirect virtual /data/texts/unlock-*.lua paths for UnlockDialog
local virtual_unlock_files = {}
_G.loadfile = function(path, ...)
	if type(path) == "string" and virtual_unlock_files[path] then
		local entry = virtual_unlock_files[path]
		return function() return entry.name, entry.str end
	end
	if type(path) == "string" and path:sub(1, 6) == "/data/" then
		return real_loadfile("game/modules/tome" .. path, ...)
	end
	return real_loadfile(path, ...)
end

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function is_ascii_only(s)
	s = tostring(s or "")
	for i = 1, #s do
		if s:byte(i) >= 0x80 then return false end
	end
	return true
end

-- =========================================================================
-- Strict RNG Trap & Harness
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.percent() MUST NOT be called!")
	end,
	range = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.range() MUST NOT be called!")
	end,
	chance = function() return false end,
}

_G._t = function(s) return s end
_G.forceprint = function() end
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }
_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		screen_zoom = 1,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		tome = { ui_theme2 = "metal" },
	},
}
package.loaded["config"] = _G.config
package.loaded["engine.Particles"] = { new = function() return {} end }
package.loaded["engine.Module"] = {}
local fixture = ... == "popup_fixture"
package.loaded["engine.TouchManager"] = not fixture and {
	cancelAll = function() end,
	isSynthesizing = function() return false end,
	onPhysicalMouse = function() end,
}
package.loaded["engine.FontPackage"] = {
	getFont = function() return "/data/font/DroidSans.ttf", 16 end,
	get = function() return { list = {} } end,
}

local mock_now = 10000
local mock_win_w, mock_win_h = 800, 440
local mock_safe = { x = 0, y = 0, w = 800, h = 440 }
local mock_scale = 1.0

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s)
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + 14; i = i + 4
		elseif b >= 0xE0 then px = px + 14; i = i + 3
		elseif b >= 0xC0 then px = px + 10; i = i + 2
		else px = px + 8; i = i + 1
		end
	end
	return px
end

-- Word-wrapping mock font:draw so Textzone / TextzoneList accurately test line wrapping and height!
local font_mt = {}
font_mt.__index = font_mt
function font_mt:size(s)
	local width = utf8PxWidth(s)
	if fixture then width = math.floor(width * self._h / 16 + 0.5) end
	return width, self._h
end
function font_mt:height() return self._h end
function font_mt:lineSkip() return self._h end
function font_mt:getStyle() return "normal" end
function font_mt:setStyle() end
function font_mt:draw(text, max_w)
	local str = tostring(text or "")
	local limit = (type(max_w) == "number" and max_w > 0) and max_w or 99999
	local lines = {}
	local max_line_w = 0
	for raw in (str .. "\n"):gmatch("([^\n]*)\n") do
		local rw = utf8PxWidth(raw)
		if rw <= limit or limit <= 8 then
			lines[#lines + 1] = {
				_tex = makeMockTex(math.max(1, math.min(limit, rw)), self._h),
				w = math.min(limit, rw), h = self._h,
				_tex_w = math.max(8, rw), _tex_h = self._h,
				text = raw,
			}
			if rw > max_line_w then max_line_w = rw end
		else
			-- Wrap across lines by pixel width
			local nlines = math.max(1, math.ceil(rw / limit))
			for _ = 1, nlines do
				lines[#lines + 1] = {
					_tex = makeMockTex(limit, self._h),
					w = limit, h = self._h,
					_tex_w = limit, _tex_h = self._h,
					text = raw,
				}
			end
			if limit > max_line_w then max_line_w = limit end
		end
	end
	if #lines == 0 then
		lines[1] = { _tex = makeMockTex(8, self._h), w = 8, h = self._h, _tex_w = 8, _tex_h = self._h, text = "" }
	end
	return lines, #lines, math.min(limit, math.max(8, max_line_w))
end

local function makeMockFont(fh)
	return setmetatable({ _h = fh or 16 }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() end
function surface_mt:alpha() end
function surface_mt:getSize() return self.w, self.h end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end
function surface_mt:drawStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	return nil, nil, nil, tw, th, x, y
end

_G.core = {
	fov = {},
	display = {
		newFont = function(_, size) return makeMockFont(size or 16) end,
		size = function() return mock_win_w, mock_win_h, false, false, mock_win_w, mock_win_h end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function()
			return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0,
				mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h
		end,
		drawQuad = function() end,
		drawQuadPart = function() end,
		loadImage = function() return setmetatable({ w = 8, h = 8 }, surface_mt) end,
		newSurface = function(w, h) return setmetatable({ w = w or 8, h = h or 8 }, surface_mt) end,
		glTranslate = function() end,
		glScale = function() end,
		glScissor = function() return false, 0, 0, 0, 0 end,
	},
	game = {
		getTime = function() return mock_now end,
		getPlatform = function() return config.settings.mobile_ui and "Android" or "Linux" end,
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
for _, op in ipairs({"__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat"}) do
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

function string:tformat(...)
	return string.format(self, ...)
end

function string:toTString()
	local out = tstring{}
	local parts = {}
	for line in (tostring(self) .. "\n"):gmatch("([^\n]*)\n") do
		parts[#parts + 1] = line
	end
	for i = 1, #parts do
		if i > 1 then out[#out + 1] = true end
		out[#out + 1] = parts[i]
	end
	return out
end

-- Production Mouse & KeyBind lightweight harnesses preserving real Mouse:getZone / delegate / virtuals
local Mouse = require "engine.Mouse"
local KeyBind = require "engine.KeyBind"

-- Load production UI classes
local Base = require "engine.ui.Base"
Base.ui = "metal"
Base.ui_conf = {
	metal = {
		frame_shadow = { x = 4, y = 4, a = 0.5 },
		frame_alpha = 1,
		frame_darkness = 1,
		frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
		particles = {},
	},
}
Base.font = makeMockFont(16)
Base.font_h = 16
Base.font_bold = makeMockFont(16)
Base.font_bold_h = 16
Base.font_mono = makeMockFont(16)
Base.font_mono_w = 10
Base.font_mono_h = 16
function Base:getUITexture()
	return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 }
end
function Base:sound() end

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local Textzone = require "engine.ui.Textzone"
local TextzoneList = require "engine.ui.TextzoneList"
local ListColumns = require "engine.ui.ListColumns"
local Numberbox = require "engine.ui.Numberbox"
local MobileInputBar = require "engine.ui.MobileInputBar"

local ShowQuests = require "engine.dialogs.ShowQuests"
local UnlockDialog = require "mod.dialogs.UnlockDialog"
local GetQuantity = require "engine.dialogs.GetQuantity"

-- Mock Game stack tracking dialogs, unload, onTickEnd, logPlayer
local tick_end_queue = {}
local log_messages = {}
local unregister_events = {}

local function setFontScale(pct)
	local s = (pct or 100) / 100
	local fh = math.max(12, math.floor(16 * s + 0.5))
	local mw = math.max(8, math.floor(10 * s + 0.5))
	Base.font = makeMockFont(fh)
	Base.font_h = fh
	Base.font_bold = makeMockFont(fh)
	Base.font_bold_h = fh
	Base.font_mono = makeMockFont(fh)
	Base.font_mono_w = mw
	Base.font_mono_h = fh
	if fixture then
		-- Base.inherited copies font references when each widget class loads.
		for _, widget in pairs(package.loaded) do
			if type(widget) == "table" and widget.isClassName and widget:isClassName(Base._NAME) then
				Base.inherited(widget, Base)
			end
		end
	end
end

local function resetGame(w, h, scale, mobile, locale, font_scale_pct)
	if MobileInputBar.getActive() then
		MobileInputBar.closeActive("test_reset")
	end
	setFontScale(font_scale_pct or 100)
	mock_now = mock_now + 500
	mock_win_w = w or 800
	mock_win_h = h or 440
	mock_safe = { x = 0, y = 0, w = mock_win_w, h = mock_win_h }
	mock_scale = scale or 1.0
	config.settings.mobile_ui = (mobile ~= false)
	config.settings.locale = locale or "en_US"
	config.settings.screen_zoom = 1
	tick_end_queue = {}
	log_messages = {}
	unregister_events = {}

	_G.game = {
		w = mock_win_w,
		h = mock_win_h,
		turn = 100,
		player = { getName = function() return "Hero" end },
		dialogs = {},
		key = KeyBind.new(),
		mouse = Mouse.new(),
		logPlayer = function(who, fmt, ...)
			log_messages[#log_messages + 1] = string.format(fmt, ...)
		end,
		onTickEnd = function(_, fn)
			tick_end_queue[#tick_end_queue + 1] = fn
		end,
		hasDialog = function(self, d)
			for i = 1, #self.dialogs do
				if self.dialogs[i] == d then return true end
			end
			return false
		end,
		registerDialog = function(self, d)
			self.dialogs[#self.dialogs + 1] = d
			if d.on_register then d:on_register() end
		end,
		unregisterDialog = function(self, d)
			for i = #self.dialogs, 1, -1 do
				if self.dialogs[i] == d then
					table.remove(self.dialogs, i)
					unregister_events[#unregister_events + 1] = d
					-- Match production Game.lua:575-576 exact order: cleanup() BEFORE unload()
					if d.cleanup then d:cleanup() end
					if d.unload then d:unload() end
					return true
				end
			end
			return false
		end,
	}
end

local function flushTickEnd()
	local q = tick_end_queue
	tick_end_queue = {}
	for i = 1, #q do q[i]() end
end

-- Geometry validators (0 clipping inside safe area, 0 child overflow, 0 pairwise overlap)
local function checkDialogGeometry(d, label, opts)
	opts = opts or {}
	local safe = util.getHudSafeArea()
	check(d.display_x >= safe.x, label .. ": display_x >= safe.x (" .. tostring(d.display_x) .. " vs " .. tostring(safe.x) .. ")")
	check(d.display_y >= safe.y, label .. ": display_y >= safe.y (" .. tostring(d.display_y) .. " vs " .. tostring(safe.y) .. ")")
	check(d.display_x + d.w <= safe.x + safe.w + 1, label .. ": right edge <= safe right (" .. tostring(d.display_x + d.w) .. " vs " .. tostring(safe.x + safe.w) .. ")")
	check(d.display_y + d.h <= safe.y + safe.h + 1, label .. ": bottom edge <= safe bottom (" .. tostring(d.display_y + d.h) .. " vs " .. tostring(safe.y + safe.h) .. ")")

	local rects = {}
	for i = 1, #(d.uis or {}) do
		local u = d.uis[i]
		if u and not u.hidden and u.ui then
			local x1, y1 = u.x, u.y
			local x2, y2 = u.x + (u.ui.w or 0), u.y + (u.ui.h or 0)
			check(x1 >= d.ix - 1, label .. ": ui#" .. i .. " x1 >= ix (" .. tostring(x1) .. " vs " .. tostring(d.ix) .. ")")
			check(y1 >= d.iy - 1, label .. ": ui#" .. i .. " y1 >= iy (" .. tostring(y1) .. " vs " .. tostring(d.iy) .. ")")
			check(x2 <= d.ix + d.iw + 1, label .. ": ui#" .. i .. " x2 <= ix+iw (" .. tostring(x2) .. " vs " .. tostring(d.ix + d.iw) .. ")")
			check(y2 <= d.iy + d.ih + 1, label .. ": ui#" .. i .. " y2 <= iy+ih (" .. tostring(y2) .. " vs " .. tostring(d.iy + d.ih) .. ")")
			rects[#rects + 1] = { idx = i, x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
		end
	end
	for a = 1, #rects do
		for b = a + 1, #rects do
			local ra, rb = rects[a], rects[b]
			local overlap = (ra.x1 < rb.x2) and (rb.x1 < ra.x2) and (ra.y1 < rb.y2) and (rb.y1 < ra.y2)
			check(not overlap, string.format("%s: zero overlap ui#%d (%d,%d,%d,%d) vs ui#%d (%d,%d,%d,%d)",
				label, ra.idx, ra.x1, ra.y1, ra.x2, ra.y2, rb.idx, rb.x1, rb.y1, rb.x2, rb.y2))
		end
	end

	-- Verify real toScreen() renders without error
	local ok, err = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
	check(ok, label .. ": toScreen clean" .. (ok and "" or (": " .. tostring(err))))
end

-- Share the renderer stubs with the live touch and resize tests.
if fixture then
	return resetGame, function(w, h)
		mock_win_w, mock_win_h = w, h
		mock_safe.w, mock_safe.h = w, h
		game.w, game.h = w, h
	end
end

local VIEWPORTS = {
	{ name = "320x240",   w = 320,  h = 240, scale = 1.00 },
	{ name = "640x360",   w = 640,  h = 360, scale = 1.00 },
	{ name = "800x440",   w = 800,  h = 440, scale = 1.00 },
	{ name = "1371x617",  w = 1371, h = 617, scale = 1.71 },
	{ name = "1280x800",  w = 1280, h = 800, scale = 1.00 },
}
local LOCALES = { "en_US", "zh_hans" }

-- Helper to build realistic quests
local function makeQuest(id, name, status, gained_turn, desc_text)
	local q = {
		id = id,
		name = name,
		status = status,
		gained_turn = gained_turn,
		PENDING = 0,
		COMPLETED = 1,
		DONE = 2,
		FAILED = 3,
		status_text = {
			[0] = "Active",
			[1] = "Completed",
			[2] = "Done",
			[3] = "Failed",
		},
		isStatus = function(self, s) return self.status == s end,
		desc = function() return desc_text or ("Description for " .. name) end,
	}
	return q
end

-- =========================================================================
-- SECTION 1: ShowQuests (Sorting Fix + Mobile 2-Column 1-Tap + Empty + Desktop)
-- =========================================================================
do
	-- 1A. Pre-existing sorting selection bugfix on BOTH mobile and desktop
	for _, is_mob in ipairs({ true, false }) do
		local tag = is_mob and "ShowQuests[mobile]" or "ShowQuests[desktop]"
		resetGame(800, 440, 1.0, is_mob, "en_US")
		-- Deliberately craft quests whose gained_turn order, name order, and status_order ALL differ!
		local q_done   = makeQuest("q_done",   "Aardvark Hunt",    2, 10, "DESC_DONE_AARDVARK")
		local q_fail   = makeQuest("q_fail",   "Manticore Lair",   3, 20, "DESC_FAIL_MANTICORE")
		local q_active = makeQuest("q_active", "Zebra Escort",     0, 30, "DESC_ACTIVE_ZEBRA")
		local q_comp   = makeQuest("q_comp",   "Basilisk Den",     1, 40, "DESC_COMP_BASILISK")
		local actor = {
			getName = function() return "TestHero" end,
			quests = {
				q_done = q_done,
				q_fail = q_fail,
				q_active = q_active,
				q_comp = q_comp,
			},
		}

		-- Open WITHOUT select_id: after selectColumn(2) (status_order), list[1] MUST be q_active (status 0)
		local sq1 = ShowQuests.new(actor)
		check(sq1.c_list.sel == 1, tag .. ": default open highlights row 1 (got " .. tostring(sq1.c_list.sel) .. ")")
		check(sq1.c_list.list[sq1.c_list.sel].quest == q_active, tag .. ": default open row 1 is Active quest")
		check(sq1.c_desc.cur_item == sq1.c_list.list[1], tag .. ": default open detail matches highlighted row")
		check(sq1.c_list.list[sq1.c_list.sel].list_id == 1, tag .. ": list_id synced after initial sort")

		-- Open WITH select_id = "q_done" (status 2 -> index 3 after status sort, NOT gained_turn index 1!)
		local sq2 = ShowQuests.new(actor, "q_done")
		local sel_entry = sq2.c_list.list[sq2.c_list.sel]
		check(sel_entry and sel_entry.quest == q_done, tag .. ": select_id='q_done' highlights exact q_done row (idx=" .. tostring(sq2.c_list.sel) .. ")")
		check(sq2.c_desc.cur_item == sel_entry, tag .. ": select_id='q_done' detail pane matches q_done")

		-- Sort by Column 1 (Quest name): q_done ("Aardvark Hunt") moves to index 1!
		sq2.c_list:selectColumn(1)
		local after_col1 = sq2.c_list.list[sq2.c_list.sel]
		check(sq2.c_list.sel == 1, tag .. ": after sort by Name, q_done moves to sel=1 (got " .. tostring(sq2.c_list.sel) .. ")")
		check(after_col1 and after_col1.quest == q_done, tag .. ": after sort by Name, highlighted quest is still q_done")
		check(sq2.c_desc.cur_item == after_col1, tag .. ": after sort by Name, detail pane still matches q_done")

		-- Reverse sort by Column 1 (Quest name DESC): q_done ("Aardvark Hunt") moves to index 4!
		sq2.c_list:selectColumn(1, false, true)
		local after_rev = sq2.c_list.list[sq2.c_list.sel]
		check(sq2.c_list.sel == 4, tag .. ": after reverse Name sort, q_done moves to sel=4 (got " .. tostring(sq2.c_list.sel) .. ")")
		check(after_rev and after_rev.quest == q_done, tag .. ": after reverse Name sort, highlighted quest is still q_done")
		check(sq2.c_desc.cur_item == after_rev, tag .. ": after reverse Name sort, detail pane still matches q_done")

		-- Sort back by Column 2 (Status): q_done moves to index 3!
		sq2.c_list:selectColumn(2)
		local after_col2 = sq2.c_list.list[sq2.c_list.sel]
		check(after_col2 and after_col2.quest == q_done, tag .. ": after Status sort, highlighted quest is still q_done")
		check(sq2.c_desc.cur_item == after_col2, tag .. ": after Status sort, detail pane still matches q_done")

		-- Scroll visibility check with 20 quests (target quest at bottom of list)
		local many_quests = {}
		for i = 1, 20 do
			local qid = string.format("q_%02d", i)
			many_quests[qid] = makeQuest(qid, string.format("Quest %02d", i), (i == 20) and 3 or 0, i, "Desc " .. i)
		end
		local big_actor = { getName = function() return "Scroller" end, quests = many_quests }
		local sq3 = ShowQuests.new(big_actor, "q_20")
		check(sq3.c_list.list[sq3.c_list.sel].quest.id == "q_20", tag .. ": 20-quest select_id='q_20' highlights q_20")
		check(sq3.c_list.scrollbar and sq3.c_list.scrollbar.pos > 0, tag .. ": 20-quest select_id='q_20' scrolls bottom row into view")

		-- Desktop zero regression: no mobile close button on desktop
		if not is_mob then
			check(sq1.b_close == nil, "ShowQuests[desktop]: no mobile b_close button added")
		end
	end

	-- 1B. Mobile ShowQuests matrix across all 5 viewports x 2 locales
	for _, vp in ipairs(VIEWPORTS) do
		for _, loc in ipairs(LOCALES) do
			local label = string.format("ShowQuests[%s/%s]", vp.name, loc)
			resetGame(vp.w, vp.h, vp.scale, true, loc)
			local quests = {
				q1 = makeQuest("q1", "Into the Darkness", 0, 10, "Explore the deep dungeons.\n" .. string.rep("Detail line.\n", 12)),
				q2 = makeQuest("q2", "Staff of Absorption", 1, 20, "Recover the ancient staff."),
				q3 = makeQuest("q3", "Lost Escort", 3, 30, "The escort perished."),
			}
			local actor = { getName = function() return "Hero" end, quests = quests }
			local sq = ShowQuests.new(actor, "q2")
			game:registerDialog(sq)

			checkDialogGeometry(sq, label)
			check(sq:canMobileTapOutsideClose(), label .. ": tap-outside close enabled before setupUI")
			check(sq.b_close ~= nil, label .. ": explicit mobile close button present")
			local min_btn_h = math.min(math.max(44, math.floor(util.dp(44))), math.max(32, math.floor(sq.ih * 0.30)))
			check(sq.b_close.h >= min_btn_h, label .. ": close button height >= " .. min_btn_h .. " (got " .. tostring(sq.b_close.h) .. ")")
			if loc == "en_US" then
				check(is_ascii_only(sq.b_close.text), label .. ": Close button ASCII-only")
				check(sq.b_close.text == "Close", label .. ": Close label en_US")
			else
				check(sq.b_close.text == "关闭", label .. ": Close label zh_hans")
			end

			-- 2-column ratio (~44% list / ~56% desc), status preserves colored text
			check(sq.c_list.w < sq.c_desc.w, label .. ": left list narrower than right desc pane")
			check(sq.c_desc.scrollbar ~= nil, label .. ": right TextzoneList has scrollbar")
			check(sq.c_desc.dest_area and sq.c_desc.dest_area.h == sq.c_desc.h, label .. ": dest_area.h synced to body_h")
			check(sq.c_list.columns[1].name == "Quest" and sq.c_list.columns[2].name == "Status", label .. ": Quest & Status columns present")
			check(not sq.c_list.click_select, label .. ": 1-tap reading (click_select is false)")

			-- Verify colored status text preserved (never color-only!)
			local saw_completed_color, saw_failed_color = false, false
			for _, row in ipairs(sq.list) do
				check(type(row.status) == "string" and #row.status > 0, label .. ": non-empty status text")
				if row.quest.id == "q2" and row.color then saw_completed_color = true end
				if row.quest.id == "q3" and row.color then saw_failed_color = true end
			end
			check(saw_completed_color and saw_failed_color, label .. ": status colors preserved alongside text")

			-- 1-tap reading via real Dialog:mouseEvent -> ListColumns mouse delegate
			check(sq.c_list.sel == 2 and sq.c_list.list[2].quest.id == "q2", label .. ": initially on row 2 (q2) before 1-tap")
			sq.c_list:display(sq.display_x + sq.ix, sq.display_y + sq.iy, 1, sq.display_x + sq.ix, sq.display_y + sq.iy)
			local list_ui = sq.ui_by_ui[sq.c_list]
			local header_h = sq.c_list.max_h_columns or sq.c_list.row_height
			local tap_y = header_h + math.floor(sq.c_list.row_height * 0.5)
			sq:mouseEvent("left", 0, 0, 0, 0, list_ui.x + 10, list_ui.y + tap_y, "button-down")
			sq:mouseEvent("left", 0, 0, 0, 0, list_ui.x + 10, list_ui.y + tap_y, "button")
			check(sq.c_list.sel == 1, label .. ": 1-tap row 1 selects row 1")
			check(sq.c_desc.cur_item == sq.c_list.list[1], label .. ": 1-tap row 1 immediately updates detail pane")

			-- Bottom Close button unregisters dialog
			sq.b_close.fct()
			check(not game:hasDialog(sq), label .. ": Close button unregisters ShowQuests")

			-- Empty-state check (0 quests)
			local empty_actor = { getName = function() return "Newbie" end, quests = {} }
			local sq_empty = ShowQuests.new(empty_actor)
			game:registerDialog(sq_empty)
			checkDialogGeometry(sq_empty, label .. "[empty]")
			check(sq_empty.c_desc.cur_item == "__empty__", label .. "[empty]: friendly empty state displayed")
			check(sq_empty.c_desc.list and #sq_empty.c_desc.list > 0, label .. "[empty]: empty state rendered lines")
			if loc == "en_US" then
				check(is_ascii_only(sq_empty.c_desc.list[1].text), label .. "[empty]: ASCII-only English empty state")
			end
			sq_empty.b_close.fct()
		end
	end
end

-- =========================================================================
-- SECTION 2: UnlockDialog (Short vs Long Scroll + Single-Fire Exit + Desktop)
-- =========================================================================
do
	local short_path = "/data/texts/unlock-test_short.lua"
	local long_path  = "/data/texts/unlock-test_long.lua"
	virtual_unlock_files[short_path] = {
		name = "New Class: #LIGHT_GREEN#ShortTest",
		str  = "Congratulations!\nYou unlocked a new class.",
	}
	virtual_unlock_files[long_path] = {
		name = "New Class: #LIGHT_GREEN#LongTest",
		str  = "Congratulations on your epic achievement!\n\n" .. string.rep("Detailed lore and class mechanics explanation paragraph.\n", 45),
	}

	-- 2A. Mobile matrix across 5 viewports x 2 locales for BOTH short and long unlock texts
	for _, vp in ipairs(VIEWPORTS) do
		for _, loc in ipairs(LOCALES) do
			-- Short unlock text
			local slabel = string.format("UnlockDialog[short/%s/%s]", vp.name, loc)
			resetGame(vp.w, vp.h, vp.scale, true, loc)
			local ds = UnlockDialog.new("test_short")
			game:registerDialog(ds)
			checkDialogGeometry(ds, slabel)
			check(ds:canMobileTapOutsideClose(), slabel .. ": tap-outside close enabled")
			check(ds.c_desc.auto_height == true and not ds.c_desc.scrollbar, slabel .. ": short text keeps natural compact height without scrollbar")
			check(ds.b_ok ~= nil, slabel .. ": bottom OK button present")
			local expected_ok = (loc == "zh_hans") and "知道了" or "OK"
			check(ds.b_ok.text == expected_ok, slabel .. ": OK label matches locale (" .. tostring(ds.b_ok.text) .. ")")
			if loc == "en_US" then check(is_ascii_only(ds.b_ok.text), slabel .. ": ASCII-only OK button") end
			local min_ok_h = math.min(math.max(44, math.floor(util.dp(44))), math.max(32, math.floor((ds.ih or 200) * 0.30)))
			check(ds.b_ok.h >= min_ok_h, slabel .. ": OK button height >= " .. min_ok_h .. " (got " .. tostring(ds.b_ok.h) .. ")")

			-- Long unlock text
			local llabel = string.format("UnlockDialog[long/%s/%s]", vp.name, loc)
			resetGame(vp.w, vp.h, vp.scale, true, loc)
			local dl = UnlockDialog.new("test_long")
			game:registerDialog(dl)
			checkDialogGeometry(dl, llabel)
			check(dl.c_desc.scrollbar ~= nil, llabel .. ": long text enables scrollbar")
			check(dl.c_desc.scrollbar.max > 0, llabel .. ": long text scrollbar.max > 0 (" .. tostring(dl.c_desc.scrollbar.max) .. ")")
			check(dl.c_desc.dest_area and dl.c_desc.dest_area.h == dl.c_desc.h, llabel .. ": dest_area.h synced")
			check(dl.h >= ds.h, llabel .. ": long dialog >= short dialog height")
		end
	end

	-- 2B. Real production unlock file (/data/texts/unlock-adventurer.lua)
	resetGame(640, 360, 1.0, true, "en_US")
	local d_real = UnlockDialog.new("adventurer")
	game:registerDialog(d_real)
	checkDialogGeometry(d_real, "UnlockDialog[real-adventurer/640x360]")
	check(d_real.name and d_real.name:find("Adventurer", 1, true) ~= nil, "UnlockDialog[real]: loaded adventurer name")

	-- 2C. Single-fire exit contract across OK button, EXIT, ACCEPT, outside-tap, and nil on_exit
	local triggers = {
		{ name = "OK_button",   fire = function(d) d.b_ok.fct() end },
		{ name = "EXIT_key",    fire = function(d) d.key:triggerVirtual("EXIT") end },
		{ name = "ACCEPT_key",  fire = function(d) d.key:triggerVirtual("ACCEPT") end },
		{ name = "outside_tap", fire = function(d)
			-- Simulate tap on dialog_bg zone outside dialog bounds
			local bg = d.mouse:getZone("dialog_bg")
			check(bg ~= nil, "UnlockDialog[outside_tap]: dialog_bg zone registered")
			if bg then
				bg.fct("left", 1, 1, 0, 0, 1, 1, "button-down")
				bg.fct("left", 1, 1, 0, 0, 1, 1, "button")
			end
		end },
	}
	for _, trig in ipairs(triggers) do
		resetGame(800, 440, 1.0, true, "en_US")
		local d = UnlockDialog.new("test_short")
		local exit_count = 0
		d.on_exit = function() exit_count = exit_count + 1 end
		game:registerDialog(d)
		trig.fire(d)
		-- Attempt double-fires via all other channels!
		d.b_ok.fct()
		d.key:triggerVirtual("EXIT")
		d.key:triggerVirtual("ACCEPT")
		check(not game:hasDialog(d), "UnlockDialog[" .. trig.name .. "]: dialog unregistered")
		check(exit_count == 1, "UnlockDialog[" .. trig.name .. "]: on_exit fired strictly ONCE (got " .. exit_count .. ")")
		check(#unregister_events == 1, "UnlockDialog[" .. trig.name .. "]: unregisterDialog called strictly ONCE (got " .. #unregister_events .. ")")
	end

	-- Safe guard when self.on_exit is nil
	resetGame(800, 440, 1.0, true, "en_US")
	local d_nil = UnlockDialog.new("test_short")
	game:registerDialog(d_nil)
	local ok_nil, err_nil = pcall(function() d_nil.b_ok.fct() end)
	check(ok_nil, "UnlockDialog[nil on_exit]: closes cleanly without error" .. (ok_nil and "" or (": " .. tostring(err_nil))))

	-- 2D. Desktop zero regression
	resetGame(1280, 800, 1.0, false, "en_US")
	local d_desk = UnlockDialog.new("test_short")
	local desk_exit = 0
	d_desk.on_exit = function() desk_exit = desk_exit + 1 end
	game:registerDialog(d_desk)
	check(d_desk.b_ok == nil, "UnlockDialog[desktop]: no mobile OK button")
	check(d_desk.c_desc.auto_height == true, "UnlockDialog[desktop]: vanilla auto_height Textzone")
	d_desk.key:triggerVirtual("ACCEPT")
	d_desk.key:triggerVirtual("EXIT")
	check(not game:hasDialog(d_desk) and desk_exit == 1, "UnlockDialog[desktop]: ACCEPT='EXIT' and single-fire on_exit work on desktop")
end

-- =========================================================================
-- SECTION 3: GetQuantity (Chronomancy Coroutine + Steppers/Presets + Mobile/Desktop)
-- =========================================================================
do
	-- 3A. CRITICAL Chronomancy coroutine contract (chronomancy/other.lua:82-104)
	local function runChronomancyProbe(mode, default_val, max_val, min_val, step_fn)
		resetGame(800, 440, 1.0, true, "en_US")
		local trace = {}
		local resume_count = 0
		local dialog_ref = nil
		local returned_result = "UNSET"

		local co
		co = coroutine.create(function()
			local result
			local cur_co = coroutine.running()
			local dialog = GetQuantity.new(
				"Spacetime Tuning",
				"What's your preferred paradox level?",
				default_val,
				max_val,
				function(qty)
					trace[#trace + 1] = "action:" .. tostring(qty)
					check(not game:hasDialog(dialog_ref), "Chronomancy[" .. mode .. "]: dialog unregistered BEFORE action()")
					result = qty
					resume_count = resume_count + 1
					local ok, err = coroutine.resume(cur_co)
					check(ok, "Chronomancy[" .. mode .. "]: coroutine resume ok" .. (ok and "" or (": " .. tostring(err))))
				end,
				min_val
			)
			dialog_ref = dialog
			local base_cleanup = dialog.cleanup
			dialog.cleanup = function(d)
				trace[#trace + 1] = "cleanup:qty=" .. tostring(d.qty)
				if base_cleanup then base_cleanup(d) end
			end
			dialog.unload = function(d)
				trace[#trace + 1] = "unload:qty=" .. tostring(d.qty)
				if not d.qty then
					resume_count = resume_count + 1
					local ok, err = coroutine.resume(cur_co)
					check(ok, "Chronomancy[" .. mode .. "]: cancel coroutine resume ok" .. (ok and "" or (": " .. tostring(err))))
				end
			end
			game:registerDialog(dialog)
			coroutine.yield()
			returned_result = result
		end)

		local ok, err = coroutine.resume(co)
		check(ok, "Chronomancy[" .. mode .. "]: initial coroutine yield ok" .. (ok and "" or (": " .. tostring(err))))
		check(coroutine.status(co) == "suspended", "Chronomancy[" .. mode .. "]: coroutine suspended while dialog open")
		if step_fn then step_fn(dialog_ref) end
		check(coroutine.status(co) == "dead", "Chronomancy[" .. mode .. "]: coroutine finished cleanly")
		return returned_result, resume_count, trace, dialog_ref
	end

	-- Accept with non-zero qty (and double-click okclick must NOT double-resume!)
	local res1, rcnt1, tr1 = runChronomancyProbe("accept_250", 250, nil, nil, function(d)
		d:okclick()
		d:okclick() -- double-tap guard!
	end)
	check(res1 == 250, "Chronomancy[accept_250]: returned 250 (got " .. tostring(res1) .. ")")
	check(rcnt1 == 1, "Chronomancy[accept_250]: resumed strictly ONCE (got " .. rcnt1 .. ")")
	check(tr1[1] == "cleanup:qty=250" and tr1[2] == "unload:qty=250" and tr1[3] == "action:250" and #tr1 == 3,
		"Chronomancy[accept_250]: exact order qty->cleanup->unload->action (" .. table.concat(tr1, " -> ") .. ")")

	-- Accept with legal zero (0 is truthy in Lua, so unload must NOT resume!)
	local res0, rcnt0, tr0 = runChronomancyProbe("accept_zero", 0, 100, 0, function(d)
		d:okclick()
	end)
	check(res0 == 0, "Chronomancy[accept_zero]: returned 0 (got " .. tostring(res0) .. ")")
	check(rcnt0 == 1, "Chronomancy[accept_zero]: resumed strictly ONCE for qty=0 (got " .. rcnt0 .. ")")
	check(tr0[1] == "cleanup:qty=0" and tr0[2] == "unload:qty=0" and tr0[3] == "action:0" and #tr0 == 3,
		"Chronomancy[accept_zero]: exact order for qty=0 (" .. table.concat(tr0, " -> ") .. ")")

	-- Cancel via Cancel button -> qty nil, cleanup then unload resumes ONCE with result nil
	local resc, rcntc, trc = runChronomancyProbe("cancel", 250, 1000, 0, function(d)
		d:cancelclick()
	end)
	check(resc == nil, "Chronomancy[cancel]: returned nil (got " .. tostring(resc) .. ")")
	check(rcntc == 1, "Chronomancy[cancel]: resumed strictly ONCE (got " .. rcntc .. ")")
	check(trc[1] == "cleanup:qty=nil" and trc[2] == "unload:qty=nil" and #trc == 2,
		"Chronomancy[cancel]: cleanup->unload resumed with qty=nil and action not called (" .. table.concat(trc, " -> ") .. ")")

	-- 3B. Range steppers, deduplicated presets, legal zero, unbounded max=nil, no auto-submit, 1-tap default
	local function getStepperDeltas(d)
		local out = {}
		for _, b in ipairs(d.b_steppers or {}) do out[#out + 1] = b._step_delta end
		return table.concat(out, ",")
	end
	local function getPresetVals(d)
		local out = {}
		for _, b in ipairs(d.b_presets or {}) do out[#out + 1] = tostring(b._preset_val) end
		return table.concat(out, ",")
	end

	local range_cases = {
		{ name = "max1_nilmin",  def = 1,   max = 1,   min = nil, steps = "-1,1",          presets = "" },
		{ name = "max1_min1",    def = 1,   max = 1,   min = 1,   steps = "-1,1",          presets = "" },
		{ name = "max2_min1",    def = 2,   max = 2,   min = 1,   steps = "-1,1",          presets = "1,2" },
		{ name = "max2_nilmin",  def = 2,   max = 2,   min = nil, steps = "-1,1",          presets = "1,2" },
		{ name = "max4_min0",    def = 4,   max = 4,   min = 0,   steps = "-1,1",          presets = "0,2,4" },
		{ name = "max12_min1",   def = 12,  max = 12,  min = 1,   steps = "-5,-1,1,5",     presets = "1,6,12" },
		{ name = "max20_min0",   def = 0,   max = 20,  min = 0,   steps = "-10,-1,1,10",   presets = "0,10,20" },
		{ name = "max100_stack", def = 100, max = 100, min = nil, steps = "-10,-1,1,10",   presets = "1,50,100" },
		{ name = "max100_zero",  def = 0,   max = 100, min = nil, steps = "-10,-1,1,10",   presets = "0,50,100" },
		{ name = "unbounded",    def = 200, max = nil, min = nil, steps = "-10,-1,1,10",   presets = "" },
	}
	for _, rc in ipairs(range_cases) do
		resetGame(800, 440, 1.0, true, "en_US")
		local submitted = nil
		local gq = GetQuantity.new("Qty", "Enter count", rc.def, rc.max, function(q) submitted = q end, rc.min)
		game:registerDialog(gq)
		flushTickEnd()
		check(getStepperDeltas(gq) == rc.steps, "GetQuantity[" .. rc.name .. "]: steppers=" .. getStepperDeltas(gq) .. " expected=" .. rc.steps)
		check(getPresetVals(gq) == rc.presets, "GetQuantity[" .. rc.name .. "]: presets=" .. getPresetVals(gq) .. " expected=" .. rc.presets)
		check(gq.no_outside_close == true and not gq:canMobileTapOutsideClose(), "GetQuantity[" .. rc.name .. "]: no_outside_close preserved")

		if rc.max ~= nil then
			check(MobileInputBar.getActive() == nil, "GetQuantity[" .. rc.name .. "]: bounded does NOT auto-open IME on register")
		else
			check(MobileInputBar.getActive() ~= nil, "GetQuantity[" .. rc.name .. "]: unbounded auto-opens IME on register")
			MobileInputBar.closeActive("test")
		end

		-- Presets ONLY update c_box.number and NEVER auto-submit!
		for _, pb in ipairs(gq.b_presets or {}) do
			check(is_ascii_only(pb.text), "GetQuantity[" .. rc.name .. "]: preset label ASCII-only: " .. tostring(pb.text))
			pb.fct()
			check(gq.c_box.number == pb._preset_val, "GetQuantity[" .. rc.name .. "]: preset sets number=" .. tostring(pb._preset_val))
			check(submitted == nil and game:hasDialog(gq), "GetQuantity[" .. rc.name .. "]: preset MUST NOT auto-submit")
		end
	end

	-- Legal zero via -1 when min == nil (stack max=100, default=100 -> Min(1) -> -1 -> 0 -> -1 clamps at 0)
	resetGame(800, 440, 1.0, true, "en_US")
	local got_zero = nil
	local gq_z = GetQuantity.new("Drop how many?", "1 to 100", 100, 100, function(q) got_zero = q end)
	game:registerDialog(gq_z)
	gq_z.b_presets[1].fct() -- Min (1)
	check(gq_z.c_box.number == 1, "GetQuantity[legal0]: Min(1) sets 1")
	gq_z:stepQuantity(-1)
	check(gq_z.c_box.number == 0, "GetQuantity[legal0]: -1 from 1 reaches legal 0 when min==nil")
	gq_z:stepQuantity(-10)
	check(gq_z.c_box.number == 0, "GetQuantity[legal0]: -10 clamps at 0")
	gq_z:stepQuantity(500)
	check(gq_z.c_box.number == 100, "GetQuantity[legal0]: +500 clamps at max=100")
	gq_z:setQuantity(0)
	gq_z.b_ok.fct()
	check(got_zero == 0, "GetQuantity[legal0]: Accept submits legal 0")

	-- Whole-stack default confirms in 1 tap on Accept
	resetGame(800, 440, 1.0, true, "en_US")
	local got_full = nil
	local gq_full = GetQuantity.new("Drop how many?", "1 to 25", 25, 25, function(q) got_full = q end)
	game:registerDialog(gq_full)
	check(gq_full.c_box.number == 25, "GetQuantity[1tap]: default full stack 25 preserved")
	gq_full.b_ok.fct()
	check(got_full == 25, "GetQuantity[1tap]: 1 tap Accept submits full stack 25")

	-- On-demand IME tap on center Numberbox when bounded (routed through real Dialog:mouseEvent)
	resetGame(800, 440, 1.0, true, "en_US")
	local gq_ime = GetQuantity.new("Drop how many?", "1 to 50", 50, 50, function() end)
	game:registerDialog(gq_ime)
	flushTickEnd()
	check(MobileInputBar.getActive() == nil, "GetQuantity[ondemand_ime]: no IME bar before tapping Numberbox")
	local box_ui = gq_ime.ui_by_ui[gq_ime.c_box]
	check(box_ui ~= nil, "GetQuantity[ondemand_ime]: c_box registered in ui_by_ui")
	gq_ime:mouseEvent("left", 0, 0, 0, 0, box_ui.x + 10, box_ui.y + 10, "button")
	check(MobileInputBar.getActive() ~= nil, "GetQuantity[ondemand_ime]: tapping Numberbox opens MobileInputBar on demand")
	MobileInputBar.closeActive("test")

	-- 3C. R1-M1: Real Numberbox keyboard input validation (reject out-of-range/decimal/punctuation/empty)
	local function clearNumberboxViaBackspace(box)
		box.first = false
		box.cursor = #box.tmp + 1
		local bs_sym = box.key._BACKSPACE
		local bs_entry = bs_sym and box.key.commands and box.key.commands[bs_sym]
		for _ = 1, math.max(8, #box.tmp + 2) do
			if bs_entry and bs_entry.plain then
				bs_entry.plain()
			elseif bs_sym then
				box.key:receiveKey(bs_sym, false, false, false, false, nil, false)
			end
		end
	end
	local function typeIntoNumberbox(box, str)
		clearNumberboxViaBackspace(box)
		for i = 1, #str do
			local ch = str:sub(i, i)
			if type(box.key.on_input) == "function" then
				box.key.on_input(ch)
			end
		end
	end

	-- Reject "99" (> max=10), "-2" (< min=0), ".", "1.5", and "" via BOTH b_ok tap AND Numberbox ACCEPT key
	resetGame(800, 440, 1.0, true, "en_US")
	local bad_submissions = 0
	local last_submitted = nil
	local gq_val = GetQuantity.new("Qty", "Enter 1..10", 5, 10, function(q)
		bad_submissions = bad_submissions + 1
		last_submitted = q
	end, 1)
	game:registerDialog(gq_val)
	for _, bad_str in ipairs({ "99", "-2", ".", "1.5", "" }) do
		typeIntoNumberbox(gq_val.c_box, bad_str)
		check(gq_val.c_box.text == bad_str, "R1-M1[" .. bad_str .. "]: real Numberbox holds typed text '" .. bad_str .. "'")
		-- Try clicking Accept button
		gq_val.b_ok.fct()
		check(bad_submissions == 0 and game:hasDialog(gq_val) and gq_val.qty == nil,
			"R1-M1[" .. bad_str .. "]: Accept rejects invalid/out-of-range input (stays open, 0 submissions)")
		-- Try pressing Enter (ACCEPT key) on Numberbox
		gq_val.c_box.key:triggerVirtual("ACCEPT")
		check(bad_submissions == 0 and game:hasDialog(gq_val) and gq_val.qty == nil,
			"R1-M1[" .. bad_str .. "]: Numberbox ACCEPT key rejects invalid input (never converts to min)")
	end
	-- Now type valid "7" and submit via ACCEPT key
	typeIntoNumberbox(gq_val.c_box, "7")
	gq_val.c_box.key:triggerVirtual("ACCEPT")
	check(bad_submissions == 1 and last_submitted == 7 and not game:hasDialog(gq_val),
		"R1-M1[valid_7]: valid integer 7 submits cleanly after rejected inputs")

	-- Valid "0" when min == 0 and min == nil
	for _, mcase in ipairs({ { name = "min0", min = 0 }, { name = "minNil", min = nil } }) do
		resetGame(800, 440, 1.0, true, "en_US")
		local got = nil
		local gq0 = GetQuantity.new("Qty", "Enter", 5, 10, function(q) got = q end, mcase.min)
		game:registerDialog(gq0)
		typeIntoNumberbox(gq0.c_box, "-2")
		gq0.b_ok.fct()
		check(got == nil and game:hasDialog(gq0), "R1-M1[" .. mcase.name .. "]: -2 rejected")
		typeIntoNumberbox(gq0.c_box, "0")
		gq0.b_ok.fct()
		check(got == 0 and not game:hasDialog(gq0), "R1-M1[" .. mcase.name .. "]: legal 0 accepted")
	end

	-- Explicit negative min = -10, max = 10: "-11" rejected, "-5" accepted
	resetGame(800, 440, 1.0, true, "en_US")
	local neg_got = nil
	local gq_neg = GetQuantity.new("Offset", "From -10 to 10", 0, 10, function(q) neg_got = q end, -10)
	game:registerDialog(gq_neg)
	typeIntoNumberbox(gq_neg.c_box, "-11")
	gq_neg.b_ok.fct()
	check(neg_got == nil and game:hasDialog(gq_neg), "R1-M1[neg_min]: -11 below min=-10 rejected")
	typeIntoNumberbox(gq_neg.c_box, "-5")
	gq_neg.b_ok.fct()
	check(neg_got == -5 and not game:hasDialog(gq_neg), "R1-M1[neg_min]: -5 within [-10..10] accepted")

	-- Unbounded max == nil: "10000000" accepted (> Numberbox internal 9999999), "1.5" & "" rejected
	resetGame(800, 440, 1.0, true, "en_US")
	local unb_got = nil
	local gq_unb = GetQuantity.new("Paradox", "Enter value", 200, nil, function(q) unb_got = q end, 0)
	game:registerDialog(gq_unb)
	typeIntoNumberbox(gq_unb.c_box, "1.5")
	gq_unb.b_ok.fct()
	check(unb_got == nil and game:hasDialog(gq_unb), "R1-M1[unbounded]: decimal 1.5 rejected")
	typeIntoNumberbox(gq_unb.c_box, "10000000")
	gq_unb.b_ok.fct()
	check(unb_got == 10000000 and not game:hasDialog(gq_unb), "R1-M1[unbounded]: unbounded integer 10000000 accepted")

	-- Chronomancy coroutine survives rejected keyboard inputs and resumes ONCE on subsequent valid submit
	local res_rec, rcnt_rec, tr_rec = runChronomancyProbe("reject_then_valid", 250, 1000, 0, function(d)
		for _, bad in ipairs({ "1500", "-2", ".", "1.5", "" }) do
			typeIntoNumberbox(d.c_box, bad)
			d.b_ok.fct()
			check(game:hasDialog(d) and d.qty == nil, "Chronomancy[reject_then_valid]: stays open on '" .. bad .. "'")
		end
		typeIntoNumberbox(d.c_box, "350")
		d.b_ok.fct()
	end)
	check(res_rec == 350 and rcnt_rec == 1, "Chronomancy[reject_then_valid]: resumed strictly ONCE with 350")
	check(tr_rec[1] == "cleanup:qty=350" and tr_rec[2] == "unload:qty=350" and tr_rec[3] == "action:350" and #tr_rec == 3,
		"Chronomancy[reject_then_valid]: exact order (" .. table.concat(tr_rec, " -> ") .. ")")

	-- 3D. R2-M1 + R2-N1: Mobile layout matrix across 5 viewports x 2 locales x 3 font_scales (100/140/170)
	-- routing Accept & Cancel taps through REAL d.mouse:receiveMouse()!
	local long_prompt = "Set the maximum distance this creature can go from the party master"
	local FONT_SCALES = { 100, 140, 170 }
	local function tapDialogButton(d, btn)
		local u = d.ui_by_ui[btn]
		check(u ~= nil, "tapDialogButton: widget registered in ui_by_ui")
		if not u then return end
		local gx = d.display_x + u.x + math.floor((btn.w or 0) / 2)
		local gy = d.display_y + u.y + math.floor((btn.h or 0) / 2)
		d.mouse:receiveMouse("left", gx, gy, true, nil, nil, nil, nil)
		d.mouse:receiveMouse("left", gx, gy, false, nil, nil, nil, nil)
	end

	for _, vp in ipairs(VIEWPORTS) do
		for _, loc in ipairs(LOCALES) do
			for _, fscale in ipairs(FONT_SCALES) do
				local label = string.format("GetQuantity[%s/%s/fs%d]", vp.name, loc, fscale)
				resetGame(vp.w, vp.h, vp.scale, true, loc, fscale)
				local submitted_val = nil
				local gq = GetQuantity.new("Set action radius: Pet", long_prompt, 50, 100, function(q) submitted_val = q end, 1)
				game:registerDialog(gq)
				checkDialogGeometry(gq, label)
				if gq.c_prompt then
					check(gq.c_prompt.w <= gq.iw, label .. ": long prompt wraps cleanly inside iw")
				end
				check(gq.b_ok ~= nil and gq.b_cancel ~= nil, label .. ": Accept & Cancel buttons present")
				if loc == "en_US" then
					check(gq.b_ok.text == "Accept" and gq.b_cancel.text == "Cancel", label .. ": Accept/Cancel en_US labels")
					check(is_ascii_only(gq.b_ok.text) and is_ascii_only(gq.b_cancel.text), label .. ": ASCII-only action buttons")
				else
					check(gq.b_ok.text == "确定" and gq.b_cancel.text == "取消", label .. ": Accept/Cancel zh_hans labels")
				end
				if fscale == 100 then
					local dp44 = math.max(44, math.floor(util.dp(44)))
					local dp42 = math.max(42, math.floor(util.dp(42)))
					check(gq.b_ok.h >= dp44 and gq.b_cancel.h >= dp44, label .. ": Accept/Cancel height >= 44dp (" .. tostring(gq.b_ok.h) .. " vs " .. dp44 .. ")")
					for _, sb in ipairs(gq.b_steppers) do
						check(sb.h >= dp42, label .. ": stepper height >= 42dp (" .. tostring(sb.h) .. " vs " .. dp42 .. ")")
					end
					for _, pb in ipairs(gq.b_presets) do
						check(pb.h >= dp42, label .. ": preset height >= 42dp (" .. tostring(pb.h) .. " vs " .. dp42 .. ")")
					end
				end

				-- Verify Accept is 100% clickable via REAL d.mouse:receiveMouse() (proving zero bottom clipping!)
				tapDialogButton(gq, gq.b_ok)
				check(submitted_val == 50 and not game:hasDialog(gq),
					label .. ": Accept clickable via real Dialog.mouse:receiveMouse() and submits 50")

				-- Verify Cancel is 100% clickable via REAL d.mouse:receiveMouse()
				local cancel_called_action = false
				local gq_c = GetQuantity.new("Set action radius: Pet", long_prompt, 50, 100, function() cancel_called_action = true end, 1)
				game:registerDialog(gq_c)
				tapDialogButton(gq_c, gq_c.b_cancel)
				check(not cancel_called_action and not game:hasDialog(gq_c),
					label .. ": Cancel clickable via real Dialog.mouse:receiveMouse() and cancels cleanly")
			end
		end
	end

	-- 3E. Desktop zero regression
	resetGame(1280, 800, 1.0, false, "en_US")
	local desk_got = nil
	local gq_desk = GetQuantity.new("Quantity", "How many", 7, 20, function(q) desk_got = q end, 1)
	game:registerDialog(gq_desk)
	check(gq_desk.c_prompt == nil, "GetQuantity[desktop]: no separate c_prompt")
	check(gq_desk.b_steppers == nil, "GetQuantity[desktop]: no mobile steppers")
	check(gq_desk.b_presets == nil, "GetQuantity[desktop]: no mobile presets")
	check(gq_desk.c_box.title == "How many: ", "GetQuantity[desktop]: vanilla inline Numberbox title preserved")
	check(gq_desk.c_box.number == 7, "GetQuantity[desktop]: default number preserved")
	gq_desk:okclick()
	check(desk_got == 7 and not game:hasDialog(gq_desk), "GetQuantity[desktop]: okclick submits and unregisters")

	-- 3F. Batch 101c (P1 #14): Party leash prompt survival, unbounded prompt, touch-accessible popup,
	--     and localized inline validation feedback across {320x240, 640x360, 800x440, 1280x800}
	--     x {50, 100, 200, 300}% font scale x {en_US, zh_hans}
	local b101c_vps = {
		{ name = "320x240",  w = 320,  h = 240, scale = 1.0 },
		{ name = "640x360",  w = 640,  h = 360, scale = 1.0 },
		{ name = "800x440",  w = 800,  h = 440, scale = 1.0 },
		{ name = "1280x800", w = 1280, h = 800, scale = 1.0 },
	}
	local b101c_scales = { 50, 100, 200, 300 }
	for _, vp in ipairs(b101c_vps) do
		for _, loc in ipairs(LOCALES) do
			for _, fscale in ipairs(b101c_scales) do
				local tag = ("B101c_GetQuantity[%s/%s/fs%d]"):format(vp.name, loc, fscale)
				resetGame(vp.w, vp.h, vp.scale, true, loc, fscale)
				for _, cls in ipairs{ Button, Textzone, Numberbox, Dialog, GetQuantity } do
					for k, v in pairs(Base) do if k:match("^font") then cls[k] = v end end
				end
				local leash_title = (loc == "zh_hans") and "设置行动半径：魔像" or "Set action radius: Golem"
				local leash_prompt = (loc == "zh_hans")
					and "设置该随从可离开队伍首领的最大距离"
					or "Set the maximum distance this creature can go from the party master"
				local leash_needle = (loc == "zh_hans") and "队伍首领" or "party master"
				local got_q = nil
				local gq = GetQuantity.new(leash_title, leash_prompt, 50, 100, function(q) got_q = q end, 1)
				game:registerDialog(gq)
				checkDialogGeometry(gq, tag .. "[init]")

				if vp.w == 320 and fscale == 300 then
					-- Ultra-cramped 320x240 @ 300%: title preserves [1..100] and tapping title bar opens full prompt popup
					check(gq.title:find("[1..100]", 1, true) ~= nil, tag .. ": title retains [1..100] bounds")
					local pre_d = #game.dialogs
					local tx = gq.display_x + math.floor(gq.w / 2)
					local ty = gq.display_y + math.max(2, math.floor((gq.iy or 20) / 2))
					gq.mouse:receiveMouse("left", tx, ty, true)
					gq.mouse:receiveMouse("left", tx, ty, false)
					local pop = game.dialogs[#game.dialogs]
					check(#game.dialogs == pre_d + 1 and pop ~= gq, tag .. ": tapping title bar opens touch-accessible prompt popup")
					if pop and pop ~= gq then
						local ptxt = tostring(pop.uis and pop.uis[1] and pop.uis[1].ui and pop.uis[1].ui.text or "")
						check(ptxt:find(leash_needle, 1, true) ~= nil and ptxt:find("[1..100]", 1, true) ~= nil,
							tag .. ": prompt popup preserves party master context & bounds")
						game:unregisterDialog(pop)
					end
				else
					-- All other viewports & font scales (including 320x240 @ 200% and 640x360 @ 300%) keep visible c_prompt!
					check(gq.c_prompt ~= nil, tag .. ": reserves readable c_prompt context")
					check(tostring(gq.c_prompt.text):find(leash_needle, 1, true) ~= nil,
						tag .. ": c_prompt retains party master context")
				end

				-- Inline validation feedback on out-of-bounds input ("150" > 100) without breaking geometry!
				typeIntoNumberbox(gq.c_box, "150")
				gq.b_ok.fct()
				check(got_q == nil and game:hasDialog(gq), tag .. ": rejects out-of-bounds 150")
				check(type(gq._validation_error) == "string" and #gq._validation_error > 0,
					tag .. ": sets inline validation feedback message")
				if loc == "en_US" then
					check(is_ascii_only(gq._validation_error), tag .. ": en_US validation feedback is strictly ASCII")
					check(gq._validation_error:find("100", 1, true) ~= nil, tag .. ": feedback mentions bound 100")
				else
					check(gq._validation_error:find("100", 1, true) ~= nil and gq._validation_error:find("不能大于", 1, true) ~= nil,
						tag .. ": zh_hans validation feedback localized")
				end
				if gq.c_prompt then
					check(tostring(gq.c_prompt.text):find(gq._validation_error, 1, true) ~= nil
						and tostring(gq.c_prompt.text):find(leash_needle, 1, true) ~= nil,
						tag .. ": c_prompt shows inline validation feedback while keeping party master context")
				else
					check(tostring(gq.title):find(gq._validation_error, 1, true) ~= nil,
						tag .. ": compact fallback surfaces inline validation feedback in title")
				end
				-- Re-verify ZERO overlap & strict bounds AFTER validation feedback!
				checkDialogGeometry(gq, tag .. "[after_error]")

				-- R2-N2: Tapping c_prompt (even after setValidationFeedback switches an auto_height prompt to scrollable) opens prompt popup!
				if gq.c_prompt then
					check(type(gq.c_prompt.fct) == "function", tag .. ": c_prompt always has fct = openPromptPopup")
					local pre_p = #game.dialogs
					local pu = gq.ui_by_ui[gq.c_prompt]
					if pu then
						local px = gq.display_x + pu.x + math.max(2, math.floor((gq.c_prompt.w or 10) / 2))
						local py = gq.display_y + pu.y + math.max(2, math.floor((gq.c_prompt.h or 10) / 2))
						gq.mouse:receiveMouse("left", px, py, true)
						gq.mouse:receiveMouse("left", px, py, false)
						local ppop = game.dialogs[#game.dialogs]
						check(#game.dialogs == pre_p + 1 and ppop ~= gq, tag .. ": tapping c_prompt opens prompt popup")
						if ppop and ppop ~= gq then game:unregisterDialog(ppop) end
					end
				end

				-- Non-integer input ("1.5") and empty input ("") produce localized inline feedback
				typeIntoNumberbox(gq.c_box, "1.5")
				check(gq._validation_error == nil, tag .. ": editing input clears previous validation feedback")
				gq.b_ok.fct()
				check(type(gq._validation_error) == "string" and #gq._validation_error > 0, tag .. ": decimal 1.5 shows feedback")
				typeIntoNumberbox(gq.c_box, "")
				gq.b_ok.fct()
				check(type(gq._validation_error) == "string" and #gq._validation_error > 0, tag .. ": empty input shows feedback")

				-- Stepper or valid input clears feedback and submits cleanly
				gq:setQuantity(42)
				check(gq._validation_error == nil, tag .. ": setQuantity clears validation feedback")
				gq.b_ok.fct()
				check(got_q == 42 and not game:hasDialog(gq), tag .. ": valid value 42 submits cleanly after feedback")

				-- Unbounded quantity (max=nil, min=0): preserves prompt, rejects "-3" with feedback, accepts "500"
				local unb_got = nil
				local unb_prompt = (loc == "zh_hans") and "请输入您偏好的悖论值" or "What's your preferred paradox level?"
				local gq_u = GetQuantity.new("Spacetime Tuning", unb_prompt, 250, nil, function(q) unb_got = q end, 0)
				game:registerDialog(gq_u)
				if MobileInputBar.getActive() then MobileInputBar.closeActive("test") end
				checkDialogGeometry(gq_u, tag .. "[unbounded]")
				typeIntoNumberbox(gq_u.c_box, "-3")
				gq_u.b_ok.fct()
				check(unb_got == nil and type(gq_u._validation_error) == "string" and #gq_u._validation_error > 0,
					tag .. "[unbounded]: rejects -3 with inline feedback")
				typeIntoNumberbox(gq_u.c_box, "500")
				gq_u.b_ok.fct()
				check(unb_got == 500 and not game:hasDialog(gq_u), tag .. "[unbounded]: accepts 500 cleanly")
			end
		end
	end
	setFontScale(100)
	for _, cls in ipairs{ Button, Textzone, Numberbox, Dialog, GetQuantity } do
		for k, v in pairs(Base) do if k:match("^font") then cls[k] = v end end
	end
end

-- Final RNG check
check(rng_calls == 0, "Zero RNG consumption across all Batch 86 dialogs (rng_calls=" .. rng_calls .. ")")

print(string.format("\nBatch 86 tests: %d passed, %d failed", passed, failed))
if failed > 0 then real_os_exit(1) end
