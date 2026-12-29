-- Regression test for Batch 48:
-- 1) Android SAF save import & rollback UI gating in GameMenu and GameOptions
-- 2) TouchManager legacy/third-party mod list wheel scroll fallback
-- Run with:
--   timeout -k 1 -s KILL 5 bash -c 'ulimit -v 1048576; /usr/bin/luajit tests/mobile_save_import_48_test.lua'

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

_G._t = function(s) return s end
_G.config = { settings = { tome = {}, mobile_ui = true, locale = "zh_hans" } }
local mock_mobile = true
local mock_android = true
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isAndroid = function() return mock_android end,
	isZhHans = function() return true end,
	dp = function(v) return v end,
	sp = function(v) return v end,
	bound = function(v, lo, hi) if v < lo then return lo elseif v > hi then return hi else return v end end,
	getSafeArea = function() return 0, 0, 1280, 720 end,
}

require "engine.class"

local popups = {}
local yesno_cb = nil
local DialogStub = {
	init = function() end,
	setupUI = function() end,
	simplePopup = function(_, title, text) popups[#popups + 1] = { title = title, text = text } end,
	yesnoPopup = function(_, title, text, cb)
		popups[#popups + 1] = { title = title, text = text, yesno = true }
		yesno_cb = cb
	end,
	__index = nil,
}
package.loaded["engine.ui.Dialog"] = DialogStub
package.loaded["engine.ui.List"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Textzone"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.TextzoneList"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.TreeList"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Tabs"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Separator"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Button"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Checkbox"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.NumberSlider"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Dropdown"] = { new = function(_, t) return t or {} end }
package.loaded["engine.ui.Base"] = { ui = "metal", font = {}, font_bold = {} }
package.loaded["engine.Module"] = {}
package.loaded["engine.Savefile"] = {}
package.loaded["engine.KeyBind"] = { formatKeyString = function(s) return s end }
package.loaded["mod.class.uiset.Mobile"] = {}
package.loaded["mod.dialogs.GraphicMode"] = {}
package.loaded["mod.dialogs.FontSelect"] = {}
package.loaded["engine.dialogs.GetQuantity"] = {}
package.loaded["engine.dialogs.GetText"] = {}
package.loaded["engine.dialogs.VideoOptions"] = {}
package.loaded["engine.ui.GetQuantity"] = {}
string.toTString = string.toTString or function(s) return s end

local import_calls = 0
local rollback_calls = 0
local mock_has_backup = false
_G.core = {
	game = {
		exportDiagnosticLog = function() return true end,
		exportSavesArchive = function() return true end,
		importSavesArchive = function() import_calls = import_calls + 1; return true end,
		hasImportBackup = function() return mock_has_backup end,
		rollbackSavesImport = function() rollback_calls = rollback_calls + 1; return true end,
	},
	display = {
		size = function() return 1280, 720, false, false, 1280, 720, 1280, 720 end,
	},
	mouse = {
		setTouchMouseEvents = function() return true end,
		get = function() return 0, 0, 0 end,
		set_current_handler = function() end,
	},
}
_G.game = {
	w = 1280, h = 720,
	dialogs = {},
	unregisterDialog = function() end,
	registerDialog = function() end,
	uiset = { applyMobileLayout = function() end },
}
_G.savefile_pipe = {
	pipe = {},
	saving = false,
	waiton = {},
	forceWait = function() end,
}

-- =========================================================================
-- 1. GameMenu: import_saves gating & savefile_pipe idle check
-- =========================================================================
do
	local GameMenu = require "engine.dialogs.GameMenu"
	local gm = setmetatable({ actions = { "resume", "save" } }, { __index = GameMenu })

	-- Android + Mobile -> import_saves present
	mock_mobile, mock_android = true, true
	gm:generateList({ "resume", "save" })
	local import_item = nil
	for _, it in ipairs(gm.list) do
		if it._key == "import_saves" then import_item = it end
	end
	check(import_item ~= nil, "GameMenu shows import_saves on Android mobile")

	-- M42: GameMenu import_saves shows trusted-source confirmation popup first
	_G.savefile_pipe.pipe = { "pending" }
	popups = {}
	yesno_cb = nil
	import_calls = 0
	import_item.fct()
	check(#popups == 1 and popups[1].yesno == true and import_calls == 0,
		"M42: GameMenu import_saves asks trusted-source confirmation first")
	-- Cancel -> does not call importSavesArchive
	yesno_cb(false)
	check(import_calls == 0, "M42: cancelling GameMenu import confirmation aborts")

	-- Confirm while savefile_pipe is busy -> blocked
	yesno_cb(true)
	check(import_calls == 0 and #popups == 2, "GameMenu blocks import_saves while savefile_pipe is busy")

	-- Confirm while idle -> invokes core.game.importSavesArchive
	_G.savefile_pipe.pipe = {}
	yesno_cb(true)
	check(import_calls == 1, "GameMenu invokes core.game.importSavesArchive after confirmation when idle")

	-- Non-Android mobile -> hidden
	mock_mobile, mock_android = true, false
	gm:generateList({ "resume", "save" })
	local found_non_android = false
	for _, it in ipairs(gm.list) do if it._key == "import_saves" then found_non_android = true end end
	check(not found_non_android, "GameMenu hides import_saves on non-Android mobile")

	-- Desktop -> hidden
	mock_mobile, mock_android = false, false
	gm:generateList({ "resume", "save" })
	local found_pc = false
	for _, it in ipairs(gm.list) do if it._key == "import_saves" then found_pc = true end end
	check(not found_pc, "GameMenu hides import_saves on desktop")
end

-- =========================================================================
-- 2. GameOptions: mobile_import_saves + dynamic mobile_rollback_saves with yesno confirmation
-- =========================================================================
do
	assert(loadfile("game/modules/tome/dialogs/GameOptions.lua"))("mod.dialogs.GameOptions")
	local GameOptions = package.loaded["mod.dialogs.GameOptions"]
	local go = setmetatable({
		c_desc = { w = 300, h = 200 },
		c_list = { drawItem = function() end },
	}, { __index = GameOptions })

	-- Android, no backup -> import shown, rollback hidden
	mock_mobile, mock_android, mock_has_backup = true, true, false
	go:generateListMobile()
	local by_id = {}
	for _, it in ipairs(go.list) do by_id[it.id] = it end
	check(by_id.mobile_import_saves ~= nil, "GameOptions shows mobile_import_saves on Android")
	check(by_id.mobile_rollback_saves == nil, "GameOptions hides mobile_rollback_saves when hasImportBackup() is false")

	-- M42: GameOptions mobile_import_saves asks trusted-source confirmation before import
	popups = {}
	yesno_cb = nil
	import_calls = 0
	by_id.mobile_import_saves.fct()
	check(#popups == 1 and popups[1].yesno == true and import_calls == 0,
		"M42: GameOptions mobile_import_saves asks trusted-source confirmation first")
	yesno_cb(false)
	check(import_calls == 0, "M42: cancelling GameOptions import confirmation aborts")
	_G.savefile_pipe.pipe = {}
	_G.savefile_pipe.saving = false
	yesno_cb(true)
	check(import_calls == 1, "M42: confirming GameOptions import invokes importSavesArchive")

	-- Android, backup exists -> rollback shown, requires yesno confirmation & idle savefile_pipe
	mock_has_backup = true
	go:generateListMobile()
	by_id = {}
	for _, it in ipairs(go.list) do by_id[it.id] = it end
	check(by_id.mobile_rollback_saves ~= nil, "GameOptions shows mobile_rollback_saves when hasImportBackup() is true")

	popups = {}
	yesno_cb = nil
	rollback_calls = 0
	by_id.mobile_rollback_saves.fct()
	check(#popups == 1 and popups[1].yesno == true and rollback_calls == 0,
		"mobile_rollback_saves asks yesno confirmation before calling rollback")

	-- Cancel does nothing
	yesno_cb(false)
	check(rollback_calls == 0, "cancelling rollback popup does not call rollbackSavesImport")

	-- Confirm with busy pipe aborts
	_G.savefile_pipe.saving = true
	yesno_cb(true)
	check(rollback_calls == 0, "confirming rollback while saving aborts")

	-- Confirm with idle pipe calls rollbackSavesImport
	_G.savefile_pipe.saving = false
	yesno_cb(true)
	check(rollback_calls == 1, "confirming rollback when idle calls rollbackSavesImport")

	-- Non-Android -> both hidden
	mock_mobile, mock_android, mock_has_backup = true, false, true
	go:generateListMobile()
	by_id = {}
	for _, it in ipairs(go.list) do by_id[it.id] = it end
	check(by_id.mobile_import_saves == nil and by_id.mobile_rollback_saves == nil,
		"GameOptions hides import and rollback on non-Android")
end

-- =========================================================================
-- 3. TouchManager: legacy/mod list vertical wheel scroll fallback
-- =========================================================================
do
	mock_mobile, mock_android = true, true
	local Mouse = require "engine.Mouse"
	local TouchManager = require "engine.TouchManager"
	TouchManager:reset()
	local now = 1000
	TouchManager:setClock(function() return now end)

	-- 3a. Large legacy list zone inside active dialog (no touch_scroll / no on_touch_drag) -> wheeldown/wheelup, 0 TAP
	_G.game.dialogs = { { name = "mod_list_dialog" } }
	local m = Mouse.new()
	m:setCurrent()
	local events = {}
	m:registerZone(50, 50, 400, 300, function(btn, x, y, xr, yr, bx, by, ev)
		events[#events + 1] = { btn = btn, ev = ev, bx = bx, by = by }
	end, nil, "legacy_mod_list")

	-- Swipe UP (dy = -60 -> >= 2 steps of 24px -> 2x wheeldown, 0 left tap)
	TouchManager:onTouch(m, 1, 200, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 1, 200, 190, 0, -30, 1, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 1, 200, 160, 0, -30, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 1, 200, 160, 0, 0, 0, true, false, 0, now)

	local wheel_down, left_clicks = 0, 0
	for _, e in ipairs(events) do
		if e.btn == "wheeldown" and e.ev == "button" then wheel_down = wheel_down + 1 end
		if e.btn == "left" and e.ev == "button" then left_clicks = left_clicks + 1 end
	end
	check(wheel_down == 2 and left_clicks == 0,
		("Wheel fallback swipe UP expected 2 wheeldown + 0 left, got %d/%d"):format(wheel_down, left_clicks))

	-- Swipe DOWN (dy = +54 -> 2x wheelup)
	events = {}
	TouchManager:onTouch(m, 2, 200, 150, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 2, 200, 204, 0, 54, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 2, 200, 204, 0, 0, 0, true, false, 0, now)
	local wheel_up = 0
	for _, e in ipairs(events) do
		if e.btn == "wheelup" and e.ev == "button" then wheel_up = wheel_up + 1 end
	end
	check(wheel_up == 2, ("Wheel fallback swipe DOWN expected 2 wheelup, got %d"):format(wheel_up))

	-- 3b. Horizontal drag on same zone must NOT trigger wheel fallback
	events = {}
	TouchManager:onTouch(m, 3, 200, 200, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 3, 280, 210, 80, 10, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 3, 280, 210, 0, 0, 0, true, false, 0, now)
	check(#events == 0, "Horizontal drag does not trigger wheel fallback")

	-- 3c. Small button zone (h = 40 < dp(80)) must NOT trigger wheel fallback
	local m_btn = Mouse.new()
	m_btn:setCurrent()
	local btn_events = {}
	m_btn:registerZone(50, 50, 160, 40, function(btn, x, y, xr, yr, bx, by, ev)
		btn_events[#btn_events + 1] = btn
	end, nil, "small_button")
	TouchManager:onTouch(m_btn, 4, 100, 70, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m_btn, 4, 100, 20, 0, -50, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m_btn, 4, 100, 20, 0, 0, 0, true, false, 0, now)
	check(#btn_events == 0, "Small button does not trigger wheel fallback")

	-- 3d. Non-dialog zone (game.dialogs empty) must NOT trigger automatic wheel fallback
	_G.game.dialogs = {}
	events = {}
	m:setCurrent()
	TouchManager:onTouch(m, 5, 200, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m, 5, 200, 150, 0, -70, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m, 5, 200, 150, 0, 0, 0, true, false, 0, now)
	check(#events == 0, "Non-dialog large zone does not trigger automatic wheel fallback")

	-- 3e. Zone with touch_scroll uses native touch_scroll and NEVER triggers wheel fallback
	_G.game.dialogs = { { name = "native_scroll_dialog" } }
	local m_ts = Mouse.new()
	m_ts:setCurrent()
	local native_scrolls, wheel_hits = 0, 0
	local z_ts = m_ts:registerZone(50, 50, 400, 300, function(btn)
		if btn == "wheeldown" or btn == "wheelup" then wheel_hits = wheel_hits + 1 end
	end, nil, "native_list")
	z_ts.touch_scroll = function() native_scrolls = native_scrolls + 1 end
	TouchManager:onTouch(m_ts, 6, 200, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m_ts, 6, 200, 150, 0, -70, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m_ts, 6, 200, 150, 0, 0, 0, true, false, 0, now)
	check(native_scrolls > 0 and wheel_hits == 0, "Native touch_scroll takes precedence over wheel fallback")

	-- 3f. Zone with on_touch_drag uses drag callback and NEVER triggers wheel fallback
	local m_dg = Mouse.new()
	m_dg:setCurrent()
	local drag_hits, dg_wheel_hits = 0, 0
	local z_dg = m_dg:registerZone(50, 50, 400, 300, function(btn)
		if btn == "wheeldown" or btn == "wheelup" then dg_wheel_hits = dg_wheel_hits + 1 end
	end, nil, "drag_zone")
	z_dg.on_touch_drag = function() drag_hits = drag_hits + 1 end
	TouchManager:onTouch(m_dg, 7, 200, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m_dg, 7, 200, 150, 0, -70, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m_dg, 7, 200, 150, 0, 0, 0, true, false, 0, now)
	check(drag_hits > 0 and dg_wheel_hits == 0, "on_touch_drag takes precedence over wheel fallback")

	-- 3g. M40 + N281: Real Dialog touch_resolver shape (no target.zone, has widget+mouse+to_local, zone.scale=2)
	_G.game.dialogs = { { name = "real_dialog_shape" } }
	local dlg_mouse = Mouse.new()
	dlg_mouse:setCurrent()
	local widget_mouse = Mouse.new()
	local dlg_events = {}
	-- Register zone inside widget_mouse with scale = 2 (local x=[10, 210), y=[20, 220))
	widget_mouse:registerZone(10, 20, 100, 100, function(btn, lx, ly, xr, yr, bx, by, ev)
		dlg_events[#dlg_events + 1] = { btn = btn, lx = lx, ly = ly, bx = bx, by = by, ev = ev }
	end, nil, "mod_widget_list", false, 2)
	local widget = { mouse = widget_mouse, w = 220, h = 240 }
	local body_zone = dlg_mouse:registerZone(100, 80, 400, 320, function() end, nil, "dialog_body")
	body_zone.touch_resolver = function(gx, gy)
		return {
			widget = widget,
			mouse = widget_mouse,
			to_local = function(px, py) return px - 100, py - 80 end,
			capture_key = widget,
			allow_down = false,
		}
	end
	-- Swipe UP inside dialog widget: global (170, 220) -> local (70, 140), move to global (170, 160) -> local (70, 80)
	TouchManager:onTouch(dlg_mouse, 8, 170, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(dlg_mouse, 8, 170, 160, 0, -60, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(dlg_mouse, 8, 170, 160, 0, 0, 0, true, false, 0, now)
	local d_wd, d_left = 0, 0
	for _, e in ipairs(dlg_events) do
		if e.btn == "wheeldown" and e.ev == "button" then d_wd = d_wd + 1 end
		if e.btn == "left" and e.ev == "button" then d_left = d_left + 1 end
	end
	check(d_wd == 2 and d_left == 0,
		("M40: Dialog touch_resolver widget expected 2 wheeldown + 0 left, got %d/%d"):format(d_wd, d_left))
	-- N281: Verify to_local (70, 80) and / scale (scale=2 -> bx=(70-10)/2=30, by=(80-20)/2=30)
	check(dlg_events[1].lx == 70 and dlg_events[1].ly == 80 and dlg_events[1].bx == 30 and dlg_events[1].by == 30,
		("N281: expected lx=70,ly=80,bx=30,by=30 got %s,%s,%s,%s"):format(
			tostring(dlg_events[1].lx), tostring(dlg_events[1].ly), tostring(dlg_events[1].bx), tostring(dlg_events[1].by)))

	-- 3h. N286: Inactive zone (is_active() == false) must NOT trigger wheel fallback
	local m_inact = Mouse.new()
	m_inact:setCurrent()
	local inact_events = {}
	local z_inact = m_inact:registerZone(50, 50, 400, 300, function(btn)
		inact_events[#inact_events + 1] = btn
	end, nil, "inactive_list")
	z_inact.is_active = function() return false end
	TouchManager:onTouch(m_inact, 9, 200, 220, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m_inact, 9, 200, 150, 0, -70, 1, 0, now)
	now = now + 20
	TouchManager:onTouch(m_inact, 9, 200, 150, 0, 0, 0, true, false, 0, now)
	check(#inact_events == 0, "N286: inactive zone (is_active()==false) must not trigger wheel fallback")

	-- 3i. N291: Zone becoming inactive mid-dispatch stops further wheel steps immediately
	local m_mid = Mouse.new()
	m_mid:setCurrent()
	local mid_active = true
	local mid_steps = 0
	local z_mid = m_mid:registerZone(50, 50, 400, 300, function(btn)
		if btn == "wheeldown" then
			mid_steps = mid_steps + 1
			mid_active = false -- deactivate after 1st step
		end
	end, nil, "mid_deactivate_list")
	z_mid.is_active = function() return mid_active end
	TouchManager:onTouch(m_mid, 10, 200, 260, 0, 0, 1, false, false, 0, now)
	now = now + 20
	TouchManager:onTouchMotion(m_mid, 10, 200, 160, 0, -100, 1, 0, now) -- 100px = 4 steps if not stopped
	now = now + 20
	TouchManager:onTouch(m_mid, 10, 200, 160, 0, 0, 0, true, false, 0, now)
	check(mid_steps == 1, ("N291: expected exactly 1 wheel step before deactivation, got %d"):format(mid_steps))

	-- 3j. M48: boot/class/Game.lua and tome/class/Game.lua wire explicit core.game.confirmImportHealthy()
	local boot_g_src = assert(io.open("game/engines/default/modules/boot/class/Game.lua", "r")):read("*a")
	local tome_g_src = assert(io.open("game/modules/tome/class/Game.lua", "r")):read("*a")
	check(boot_g_src:find("core.game.confirmImportHealthy", 1, true) ~= nil,
		"M48: boot/class/Game.lua invokes core.game.confirmImportHealthy")
	check(tome_g_src:find("core.game.confirmImportHealthy", 1, true) ~= nil,
		"M48: tome/class/Game.lua invokes core.game.confirmImportHealthy")
end

print(("mobile_save_import_48_test: ALL %d CHECKS PASSED"):format(passed))
