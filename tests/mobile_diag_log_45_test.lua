-- Regression tests for Batch 45:
-- Mobile diagnostic log export & share entries in GameMenu and GameOptions.

package.path = table.concat({
	"game/engines/default/?.lua",
	"game/modules/tome/?.lua",
	package.path,
}, ";")

table.insert(package.loaders, 2, function(name)
	if name:match("^mod%.") then
		local path = "game/modules/tome/" .. name:sub(5):gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

_G._t = function(s) return s end
function string:toTString() return self end
function string:tformat(...) return self:format(...) end

local popup_calls = 0
local last_popup_text = nil
local DialogStub = {
	init = function(self, title, w, h)
		self.title = title
		self.w = w
		self.h = h
		self.iw = math.max(1, w - 32)
		self.ih = math.max(1, h - 48)
		self.iy = 32
		self.font_h = 16
		self.key = { addBinds = function() end }
	end,
	loadUI = function() end,
	setFocus = function() end,
	setupUI = function() end,
	simplePopup = function(_, _, text)
		popup_calls = popup_calls + 1
		last_popup_text = text
	end,
}
package.loaded["engine.ui.Dialog"] = DialogStub
package.loaded["engine.ui.List"] = {
	new = function(t) return t end,
}
package.loaded["engine.ui.Textzone"] = {
	new = function(t) return { w = t.width or 100, h = t.height or 40, text = t.text } end,
}
package.loaded["engine.ui.TreeList"] = { new = function(t) return t end }
package.loaded["engine.ui.Tabs"] = { new = function(t) return t end }
package.loaded["engine.ui.Separator"] = { new = function(t) return t end }
package.loaded["engine.ui.NumberSlider"] = { new = function(t) return t end }
package.loaded["engine.dialogs.GetQuantity"] = { new = function(t) return t end }
package.loaded["engine.dialogs.GetQuantitySlider"] = { new = function(t) return t end }
package.loaded["engine.dialogs.GetText"] = { new = function(t) return t end }
package.loaded["engine.ui.Empty"] = { new = function(t) return t end }
package.loaded["mod.dialogs.GraphicMode"] = {}
package.loaded["mod.dialogs.UISet"] = {}
package.loaded["engine.ui.Button"] = { new = function(t) return t end }
package.loaded["engine.ui.Checkbox"] = { new = function(t) return t end }
package.loaded["engine.ui.Dropdown"] = { new = function(t) return t end }
package.loaded["engine.ui.ImageList"] = { new = function(t) return t end }
package.loaded["engine.ui.Textbox"] = { new = function(t) return t end }
package.loaded["config"] = { settings = { tome = {} } }

local export_calls = 0
local export_return = true
local saves_export_calls = 0
local saves_export_return = true
local call_order = {}
_G.savefile_pipe = {
	forceWait = function()
		call_order[#call_order + 1] = "forceWait"
	end,
}
_G.core = {
	steam = nil,
	game = {
		exportDiagnosticLog = function()
			export_calls = export_calls + 1
			return export_return
		end,
		exportSavesArchive = function()
			saves_export_calls = saves_export_calls + 1
			call_order[#call_order + 1] = "exportSavesArchive"
			return saves_export_return
		end,
	},
}
_G.config = {
	settings = {
		tome = {},
	},
}

local unregistered = 0
_G.game = {
	__mod_info = { short_name = "tome" },
	unregisterDialog = function() unregistered = unregistered + 1 end,
	registerDialog = function() end,
	saveSettings = function() end,
}

local mobile_flag = true
local android_flag = true
local zh_flag = true
_G.util = {
	isMobileUI = function() return mobile_flag end,
	isAndroid = function() return android_flag end,
	isZhHans = function() return zh_flag end,
	getSafeArea = function() return { x = 0, y = 0, w = 1714, h = 771 } end,
	dp = function(v) return v end,
}

-- =========================================================================
-- Test 1: GameMenu on mobile includes export_log next to mobile_settings
-- =========================================================================
local GameMenu = require "engine.dialogs.GameMenu"
do
	mobile_flag = true
	zh_flag = true
	local menu = GameMenu.new({ "resume", "video", "sound", "save", "quit", "exit" })
	local idx_mobile_settings, idx_export_log, idx_export_saves, export_item, saves_item
	for i, item in ipairs(menu.list) do
		if item._key == "mobile_settings" then idx_mobile_settings = i end
		if item._key == "export_log" then
			idx_export_log = i
			export_item = item
		end
		if item._key == "export_saves" then
			idx_export_saves = i
			saves_item = item
		end
	end
	check(idx_mobile_settings ~= nil, "Mobile GameMenu must include mobile_settings")
	check(idx_export_log ~= nil, "Mobile GameMenu must include export_log")
	check(idx_export_saves ~= nil, "Mobile GameMenu must include export_saves on Android")
	check(idx_mobile_settings < idx_export_saves and idx_export_saves < idx_export_log,
		"export_saves and export_log should sit in mid-section after mobile_settings in mobile GameMenu")
	check(export_item.name == "导出 / 分享日志",
		"export_log should display Chinese label when isZhHans() is true")
	check(saves_item.name == "打包导出存档",
		"export_saves should display Chinese label when isZhHans() is true")

	-- Click export_log -> calls core.game.exportDiagnosticLog() -> true -> no popup
	export_calls, popup_calls, unregistered = 0, 0, 0
	export_return = true
	menu:use(export_item)
	check(unregistered == 1, "Clicking export_log must unregister GameMenu")
	check(export_calls == 1, "Clicking export_log must call core.game.exportDiagnosticLog()")
	check(popup_calls == 0, "Successful exportDiagnosticLog() must not show error popup")

	-- Click export_log when exportDiagnosticLog() returns false -> shows accurate fallback popup (N256)
	export_calls, popup_calls, last_popup_text = 0, 0, nil
	export_return = false
	menu:use(export_item)
	check(export_calls == 1, "exportDiagnosticLog() must still be called")
	check(popup_calls == 1, "Failed exportDiagnosticLog() must show fallback popup")
	check(last_popup_text == "日志正在导出，或当前环境暂不支持导出日志。",
		"Fallback popup must accurately report in-progress or unavailable (N256)")

	-- Batch 46: Click export_saves -> calls savefile_pipe:forceWait() BEFORE exportSavesArchive()
	saves_export_calls, popup_calls, unregistered, last_popup_text = 0, 0, 0, nil
	call_order = {}
	saves_export_return = true
	menu:use(saves_item)
	check(unregistered == 1, "Clicking export_saves must unregister GameMenu")
	check(saves_export_calls == 1, "Clicking export_saves must call core.game.exportSavesArchive()")
	check(call_order[1] == "forceWait" and call_order[2] == "exportSavesArchive",
		"export_saves must wait on savefile_pipe:forceWait() before exportSavesArchive()")
	check(popup_calls == 0, "Successful exportSavesArchive() must not show error popup")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	saves_export_return = false
	menu:use(saves_item)
	check(saves_export_calls == 1 and popup_calls == 1, "Failed exportSavesArchive() must show fallback popup")
	check(last_popup_text == "存档正在导出，或当前环境暂不支持导出存档。",
		"export_saves fallback popup must match expected message")

	-- M32/N262: forceWait() error aborts export and keeps GameMenu open
	saves_export_calls, popup_calls, unregistered, last_popup_text = 0, 0, 0, nil
	_G.savefile_pipe = { forceWait = function() error("disk busy") end }
	menu:use(saves_item)
	check(saves_export_calls == 0, "forceWait() error must abort exportSavesArchive()")
	check(unregistered == 0, "forceWait() error must not unregister GameMenu before abort")
	check(popup_calls == 1 and last_popup_text == "存档仍在保存中，请稍候片刻再试。",
		"forceWait() error must show wait popup")

	-- M32/N263: non-empty savefile_pipe.pipe / saving / co after forceWait() aborts export
	saves_export_calls, popup_calls, unregistered, last_popup_text = 0, 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, pipe = { "pending_save" } }
	menu:use(saves_item)
	check(saves_export_calls == 0, "Non-empty savefile_pipe.pipe must abort exportSavesArchive()")
	check(popup_calls == 1 and last_popup_text == "存档仍在保存中，请稍候片刻再试。",
		"Non-empty pipe must show wait popup")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, saving = true }
	menu:use(saves_item)
	check(saves_export_calls == 0 and popup_calls == 1, "savefile_pipe.saving=true must abort exportSavesArchive()")

	-- N265: dead coroutine + empty waiton={} must allow export; suspended coroutine or non-empty waiton must reject
	local dead_co = coroutine.create(function() end)
	coroutine.resume(dead_co)
	check(coroutine.status(dead_co) == "dead", "dead_co must be dead")
	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	saves_export_return = true
	_G.savefile_pipe = { forceWait = function() end, co = dead_co, waiton = {}, pipe = {} }
	menu:use(saves_item)
	check(saves_export_calls == 1 and popup_calls == 0,
		"GameMenu: dead coroutine + empty waiton={} must allow export (N265)")

	local susp_co = coroutine.create(function() coroutine.yield() end)
	coroutine.resume(susp_co)
	check(coroutine.status(susp_co) == "suspended", "susp_co must be suspended")
	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, co = susp_co, waiton = {}, pipe = {} }
	menu:use(saves_item)
	check(saves_export_calls == 0 and popup_calls == 1,
		"GameMenu: suspended coroutine must reject export (N265)")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, co = dead_co, waiton = { a = true }, pipe = {} }
	menu:use(saves_item)
	check(saves_export_calls == 0 and popup_calls == 1,
		"GameMenu: non-empty waiton table must reject export (N265)")

	-- Restore normal savefile_pipe for subsequent tests
	_G.savefile_pipe = {
		forceWait = function()
			call_order[#call_order + 1] = "forceWait"
		end,
	}
end

-- =========================================================================
-- Test 2: GameMenu on desktop & non-Android TE4_MOBILE_UI=1 hides export_log/export_saves
-- =========================================================================
do
	mobile_flag = false
	android_flag = false
	local menu = GameMenu.new({ "resume", "export_log", "export_saves", "video", "sound", "save", "quit", "exit" })
	for _, item in ipairs(menu.list) do
		check(item._key ~= "export_log", "Desktop GameMenu must not include export_log")
		check(item._key ~= "export_saves", "Desktop GameMenu must not include export_saves")
	end

	-- N252: Linux PC with TE4_MOBILE_UI=1 (isMobileUI=true, isAndroid=false) must hide Android-only items
	mobile_flag = true
	android_flag = false
	local pc_mob_menu = GameMenu.new({ "resume", "export_log", "export_saves", "video", "sound", "save", "quit", "exit" })
	for _, item in ipairs(pc_mob_menu.list) do
		check(item._key ~= "export_log", "Non-Android mobile UI GameMenu must not include export_log (N252)")
		check(item._key ~= "export_saves", "Non-Android mobile UI GameMenu must not include export_saves")
	end
end

-- =========================================================================
-- Test 3: GameOptions mobile tab includes mobile_export_log & mobile_export_saves on Android only
-- =========================================================================
do
	mobile_flag = true
	android_flag = true
	zh_flag = true
	local GameOptions = require "mod.dialogs.GameOptions"
	local fake = setmetatable({
		c_desc = { w = 400, h = 300 },
		c_list = { drawItem = function() end },
		switchTo = function() end,
	}, { __index = GameOptions })
	fake:generateListMobile()
	local found_log, found_saves
	for _, item in ipairs(fake.list) do
		if item.id == "mobile_export_log" then found_log = item end
		if item.id == "mobile_export_saves" then found_saves = item end
	end
	check(found_log ~= nil, "GameOptions mobile tab must include mobile_export_log on Android")
	check(type(found_log.fct) == "function", "mobile_export_log must have fct handler")
	check(found_saves ~= nil, "GameOptions mobile tab must include mobile_export_saves on Android")
	check(type(found_saves.fct) == "function", "mobile_export_saves must have fct handler")

	export_calls, popup_calls = 0, 0
	export_return = true
	found_log.fct()
	check(export_calls == 1 and popup_calls == 0,
		"GameOptions mobile_export_log must invoke core.game.exportDiagnosticLog()")

	export_calls, popup_calls, last_popup_text = 0, 0, nil
	export_return = false
	found_log.fct()
	check(export_calls == 1 and popup_calls == 1,
		"GameOptions mobile_export_log must show fallback popup when busy/unsupported")
	check(last_popup_text == "日志正在导出，或当前环境暂不支持导出日志。",
		"GameOptions fallback popup must match N256 message")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	call_order = {}
	saves_export_return = true
	found_saves.fct()
	check(saves_export_calls == 1 and popup_calls == 0,
		"GameOptions mobile_export_saves must invoke core.game.exportSavesArchive()")
	check(call_order[1] == "forceWait" and call_order[2] == "exportSavesArchive",
		"GameOptions mobile_export_saves must wait on savefile_pipe:forceWait() first")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	saves_export_return = false
	found_saves.fct()
	check(saves_export_calls == 1 and popup_calls == 1,
		"GameOptions mobile_export_saves must show fallback popup when busy/unsupported")
	check(last_popup_text == "存档正在导出，或当前环境暂不支持导出存档。",
		"GameOptions mobile_export_saves fallback popup must match expected message")

	-- N263: GameOptions entry also aborts on forceWait() error and non-empty savefile_pipe.pipe
	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() error("io wait failed") end }
	found_saves.fct()
	check(saves_export_calls == 0 and popup_calls == 1 and last_popup_text == "存档仍在保存中，请稍候片刻再试。",
		"GameOptions mobile_export_saves must abort on forceWait() error (N263)")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, pipe = { "pending_save" } }
	found_saves.fct()
	check(saves_export_calls == 0 and popup_calls == 1 and last_popup_text == "存档仍在保存中，请稍候片刻再试。",
		"GameOptions mobile_export_saves must abort on non-empty savefile_pipe.pipe (N263)")

	-- N265: GameOptions coroutine / waiton parity checks
	local dead_co2 = coroutine.create(function() end)
	coroutine.resume(dead_co2)
	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	saves_export_return = true
	_G.savefile_pipe = { forceWait = function() end, co = dead_co2, waiton = {}, pipe = {} }
	found_saves.fct()
	check(saves_export_calls == 1 and popup_calls == 0,
		"GameOptions: dead coroutine + empty waiton={} must allow export (N265)")

	local susp_co2 = coroutine.create(function() coroutine.yield() end)
	coroutine.resume(susp_co2)
	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, co = susp_co2, waiton = {}, pipe = {} }
	found_saves.fct()
	check(saves_export_calls == 0 and popup_calls == 1,
		"GameOptions: suspended coroutine must reject export (N265)")

	saves_export_calls, popup_calls, last_popup_text = 0, 0, nil
	_G.savefile_pipe = { forceWait = function() end, co = dead_co2, waiton = { a = true }, pipe = {} }
	found_saves.fct()
	check(saves_export_calls == 0 and popup_calls == 1,
		"GameOptions: non-empty waiton table must reject export (N265)")

	_G.savefile_pipe = { forceWait = function() call_order[#call_order + 1] = "forceWait" end }

	-- Exercise the production translator and actual engine locale tables for the same row.
	local I18N = require "engine.I18N"
	package.loaded["engine.FontPackage"] = { forceId = function() end }
	fs = { exists = function() return true end }
	util.loadfilemods = function(path, env) return setfenv(assert(loadfile(path)), env) end
	local count = #fake.list
	local desc = "Review the most recent abnormal exit, if available. Choose whether to save or share the latest diagnostic log."
	for _, locale in ipairs{"en_US", "zh_hans", "zh_hant"} do
		if locale ~= "en_US" then I18N:loadLocale("game/engines/default/data/locales/engine/"..locale..".lua") end
		I18N:setLocale(locale)
		zh_flag = locale == "zh_hans"
		fake:generateListMobile()
		local row
		for _, item in ipairs(fake.list) do
			if item.id == "mobile_export_log" then row = item end
		end
		check(row and #fake.list == count and row.status() == _t("View"), "Single review entry: "..locale)
		check(row.zone.text == _t(desc) and (_t(desc) == desc) == (locale == "en_US"), "Review description: "..locale)
		check(row.name:find(_t("Export / Share Diagnostic Log"), 1, true), "Keep export label: "..locale)
		export_calls, export_return = 0, true
		row.fct()
		check(export_calls == 1, "One explicit diagnostic request: "..locale)
	end

	I18N:setLocale("en_US")
	zh_flag = true

	-- N252: Non-Android mobile UI must hide both Android-only export items in GameOptions
	android_flag = false
	fake:generateListMobile()
	for _, item in ipairs(fake.list) do
		check(item.id ~= "mobile_export_log", "Non-Android GameOptions mobile tab must not include mobile_export_log (N252)")
		check(item.id ~= "mobile_export_saves", "Non-Android GameOptions mobile tab must not include mobile_export_saves")
	end
end

print(("mobile_diag_log_45_test: ALL %d CHECKS PASSED"):format(passed))
