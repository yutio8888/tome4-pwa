-- TE4 - T-Engine 4
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

require "engine.class"
local Dialog = require "engine.ui.Dialog"
local List = require "engine.ui.List"
local SaveImport = require "engine.dialogs.SaveImport"

--- Main game menu
-- @classmod engine.dialogs.GameMenu
module(..., package.seeall, class.inherit(Dialog))

local function mtr(en, zh)
	local s = _t and _t(en) or en
	if s == en and zh and util and util.isZhHans and util.isZhHans() then
		return zh
	end
	return s
end

function _M.waitForSavefilePipeIdle()
	if not savefile_pipe then return true end
	if savefile_pipe.forceWait then
		local ok, wait_ok = pcall(savefile_pipe.forceWait, savefile_pipe)
		if not ok or wait_ok == false then return false end
	end
	local waiton = savefile_pipe.waiton
	local waiton_busy = (type(waiton) == "table") and (next(waiton) ~= nil)
		or (waiton ~= nil and waiton ~= false and type(waiton) ~= "table")
	local unresolved = savefile_pipe.unresolved_waiton
	local unresolved_busy = (type(unresolved) == "table") and (next(unresolved) ~= nil)
	local retry = savefile_pipe.retry_batch
	local retry_busy = (type(retry) == "table") and (#retry > 0)
	local co = savefile_pipe.co
	local co_busy = (type(co) == "thread") and (coroutine.status(co) ~= "dead")
		or (co ~= nil and co ~= false and type(co) ~= "thread")
	if savefile_pipe.saving or waiton_busy or unresolved_busy or retry_busy or co_busy then
		return false
	end
	if type(savefile_pipe.pipe) == "table" and #savefile_pipe.pipe > 0 then
		return false
	end
	return true
end

function _M.confirmSaveImport(menu)
	local message = table.concat({
		_t"Only choose a trusted ZIP. On restart, each included folder (saves, settings or profiles) replaces its local copy entirely. Characters never merge.",
		_t"Example: If you have Ren and Aya and the ZIP saves contain only Noah, only Noah remains after restart.",
		_t"If saves are included, restarting later still replaces new progress. An automatic backup before import lets you roll back.",
	}, "\n\n")
	return Dialog:yesnoPopup(_t"Confirm Save Import", message, function(choose)
		if not choose then return end
		if SaveImport.reviewIfOccupied() then return end
		if not _M.waitForSavefilePipeIdle() then
			Dialog:simplePopup(_t"Import Saves", _t"Save is still in progress. Please wait a moment and try again.")
			return
		end
		if menu then game:unregisterDialog(menu) end
		local picker = core and core.game and core.game.importSavesArchive
		if not picker or not picker() then
			Dialog:simplePopup(_t"Import Saves", _t"Save archive import is already in progress or unavailable in this environment.")
		end
	end, _t"Choose File", _t"Cancel", false, false, nil, true)
end

-- Only the offline in-game menu opts in. Boot and other modules retain
-- their own ordering, including legacy entries without action IDs.
local offline_rank = {}
for i, key in ipairs{
	"resume", "save", "web_settings", "mobile_charsheet", "mobile_quests", "mobile_swap", "mobile_party",
	"mobile_settings", "mobile_touch_help", "mobile_dpad", "quit", "exit",
	"lore", "ingredients", "achievements", "mobile_inventory", "mobile_talents",
	"mobile_minimap", "mobile_map_zoom", "mobile_hotbar_config",
	"game_options", "web_files", "web_addons", "web_help", "video", "sound", "language",
	"export_saves", "import_saves", "rollback_saves", "export_log",
} do offline_rank[key] = i end

local function layoutOfflineMenu(d)
	local list = d.c_list
	local row = list:mobileRowHeight()
	local visible = list.sel >= list.scroll and list.sel < list.scroll + list.max_display
	local footer = d.font_h + 4
	-- Let the range use a smaller line if it saves the ninth full row.
	local spare = d.ih - 9 * row
	if spare >= math.ceil(d.font_h * 0.75) + 2 then footer = math.min(footer, spare) end
	local rows = math.max(1, math.min(#list.list, math.floor((d.ih - footer) / row)))
	list:resizeMobile(d.iw, rows * row, rows < #list.list)
	if visible and list.scrollbar then
		list.scroll = util.scroll(list.sel, list.scroll, list.max_display)
		list.scrollbar.pos = list.scroll - 1
	end
end

local function drawOfflineRange(d, x, y)
	local list = d.c_list
	local first, last = list.scroll, math.min(list.max, list.scroll + list.max_display - 1)
	local room = d.ih - list.h
	if room < 3 then return end
	if first ~= d._rangeFirst or last ~= d._rangeLast or list.max ~= d._rangeTotal then
		d._rangeFirst, d._rangeLast, d._rangeTotal = first, last, list.max
		d._rangeTex = d:drawFontLine(d.font, ("%d-%d / %d"):format(first, last, list.max))
	end
	local tex = d._rangeTex
	local scale = math.min(1, d.iw / tex.w, (room - 2) / tex.h)
	local w, h = math.max(1, math.floor(tex.w * scale)), math.max(1, math.floor(tex.h * scale))
	tex.t:toScreenFull(x + d.ix + math.floor((d.iw - w) / 2), y + d.iy + list.h + math.floor((room - h) / 2),
		w, h, tex.tw * w / tex.w, tex.th * h / tex.h, 0.80, 0.86, 0.93, 1)
end

local function fitLine(tex, width)
	width = math.max(1, width)
	if tex.w <= width then return end
	local h = math.max(1, math.floor(tex.h * width / tex.w))
	tex.tw, tex.th = tex.tw * width / tex.w, tex.th * h / tex.h
	tex.w, tex.h = width, h
end

local function watchImport(d)
	if not SaveImport.hasSnapshot() then return end
	local list = d.c_list
	local draw, update = list.drawItem, d.updateTitle
	local active, pending
	list.drawItem = function(self, item)
		if item ~= active then return draw(self, item) end
		item._tex = self:drawFontLine(self.font, item.name)
		fitLine(item._tex, self.fw - self.frame_sel.b4.w - (self.scrollbar and self.scrollbar.w or 0) - 2)
	end
	d.updateTitle = function(self, title)
		update(self, title)
		if pending then fitLine(self.title_tex, self.iw) end
	end
	SaveImport.watch(d, false, function(self, item, original, state, label, title)
		active, pending = state and item, title
		item.name = label or original.name
		list:drawItem(item)
		self.title = title and (_t"Game Menu" .. "  " .. title) or _t"Game Menu"
		self:updateTitle(self.title)
	end)
end

function _M:init(actions, offline_game)
	self:generateList(actions, offline_game)

	local w = 300
	local list_opts = {width=nil, nb_items=#self.list, list=self.list, fct=function(item) self:use(item) end}
	local mobile = util.isMobileUI()
	if mobile then
		local safe = util.getSafeArea()
		local sw = (safe.w and safe.w > 0) and safe.w or 800
		local max_w = math.max(160, math.floor(sw - 16))
		local target_w = math.max(240, math.floor(util.dp(240)))
		w = math.min(max_w, target_w)
	end

	local web_boot = self.__web_tools and game.__mod_info.short_name == "boot"
	Dialog.init(self, web_boot and mtr("Settings & Tools", "设置与管理") or _t"Game Menu", w, 20)

	self.key:addBinds{
		EXIT = function() game:unregisterDialog(self) end,
	}
	if mobile and self.resize then
		self:resize(self.w, self.h, true, true)
	end

	list_opts.width = self.iw
	if mobile then
		local density = util.getMobileListDensityDp and util.getMobileListDensityDp() or 36
		local row_h = math.max((self.font_h or 16) + 8, math.floor(util.dp(density)))
		local ih = self.getMobileOutsideCloseSize and select(4, self:getMobileOutsideCloseSize()) or util.getSafeArea().h
		local max_list_h = math.max(1, math.floor(ih / row_h)) * row_h
		if #self.list * row_h > max_list_h then
			list_opts.height = max_list_h
			list_opts.scrollbar = true
		end
	end
	self.c_list = List.new(list_opts)
	if self.__web_tools and not mobile then
		local rows = math.max(1, math.floor((game.h - self.iy - self.font_h - 24) / self.c_list.fh))
		if rows < #self.list then
			list_opts.height, list_opts.scrollbar = rows * self.c_list.fh, true
			self.c_list = List.new(list_opts)
		end
	end

	self:loadUI{
		{left=0, top=0, ui=self.c_list},
	}
	self:setFocus(self.c_list)
	if mobile and offline_game then
		self._mobileLayout = layoutOfflineMenu
		self.innerDisplay = drawOfflineRange
		-- Keep the natural height so a larger safe area can reveal more rows.
		self:resize(w, self.iy + #self.list * self.c_list:mobileRowHeight() + self.font_h + 9, true)
		self:setupUI(false, false)
		watchImport(self)
		return
	elseif mobile then
		self._mobileLayout = function(d)
			local list = d.c_list
			local row = list:mobileRowHeight()
			local rows = math.max(1, math.min(#list.list, math.floor(d.ih / row)))
			list:resizeMobile(d.iw, rows * row, rows < #list.list)
		end
	end
	self:setupUI(false, true)
	if mobile then watchImport(self) end
end

function _M:use(item)
	item.fct()
end

local function webEntries(self, list, open_options)
	local function panel(key, label)
		list[#list+1] = {name=label, _key="web_"..key, fct=function()
			game:unregisterDialog(self)
			core.browser.showPanel(key)
		end}
	end
	list[#list+1] = {name=mtr("Web Settings", "网页设置"), _key="web_settings", fct=function()
		open_options("web")
	end}
	panel("files", mtr("Manage Saves", "存档管理"))
	panel("addons", mtr("Manage Add-ons", "扩展管理"))
	if game.__mod_info.short_name == "boot" then
		if core.browser.webSetting("offline") == 1 then panel("offline", mtr("Offline & Updates", "离线与更新")) end
		if core.browser.webSetting("install") == 1 then panel("install", mtr("Install Game", "安装游戏")) end
	end
	panel("help", mtr("Controls", "操作指南"))
	self.__web_tools = true
end

function _M:generateList(actions, offline_game)
	local default_actions = {
		resume = { _t"Resume", function() game:unregisterDialog(self) end },
		language = { _t"Language", function()
			game:unregisterDialog(self)
			package.loaded["engine.dialogs.LanguageSelect"] = nil
			local menu = require("engine.dialogs.LanguageSelect").new()
			game:registerDialog(menu)
		end },
		keybinds = { _t"Key Bindings", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.KeyBinder").new(game.normal_key, nil, game.gestures)
			game:registerDialog(menu)
		end },
		keybinds_all = { _t"Key Bindings", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.KeyBinder").new(game.normal_key, true, game.gestures)
			game:registerDialog(menu)
		end },
		video = { _t"Video Options", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.VideoOptions").new()
			game:registerDialog(menu)
		end },
		mobile_settings = { mtr("Mobile Settings", "移动端设置"), function()
			game:unregisterDialog(self)
			local menu = require("mod.dialogs.GameOptions").new("mobile")
			game:registerDialog(menu)
		end },
		export_log = { mtr("Export / Share Log", "导出 / 分享日志"), function()
			game:unregisterDialog(self)
			local ok = core and core.game and core.game.exportDiagnosticLog and core.game.exportDiagnosticLog()
			if not ok then
				Dialog:simplePopup(
					mtr("Diagnostic Log", "诊断日志"),
					mtr("Log export is already in progress or unavailable in this environment.", "日志正在导出，或当前环境暂不支持导出日志。")
				)
			end
		end },
		export_saves = { mtr("Export / Share Saves", "打包导出存档"), function()
			if not _M.waitForSavefilePipeIdle() then
				Dialog:simplePopup(
					mtr("Export Saves", "导出存档"),
					mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。")
				)
				return
			end
			game:unregisterDialog(self)
			local ok = core and core.game and core.game.exportSavesArchive and core.game.exportSavesArchive()
			if not ok then
				Dialog:simplePopup(
					mtr("Export Saves", "导出存档"),
					mtr("Save archive export is already in progress or unavailable in this environment.", "存档正在导出，或当前环境暂不支持导出存档。")
				)
			end
		end },
		import_saves = { _t"Import Saves (.zip)", function()
			_M.confirmSaveImport(self)
		end },
		rollback_saves = { mtr("Rollback Last Save Import", "回滚上次导入的存档"), function()
			local safe = (util and util.getHudSafeArea and util.getHudSafeArea())
				or (util and util.getSafeArea and util.getSafeArea())
			local sw = (type(safe) == "table" and safe.w and safe.w > 0) and safe.w or (game and game.w) or 800
			local pw = math.min(400, math.max(220, math.floor(sw) - 48))
			local do_rollback = function(ret)
				if not ret then return end
				if not _M.waitForSavefilePipeIdle() then
					if Dialog.simpleLongPopup then
						Dialog:simpleLongPopup(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。"),
							pw
						)
					else
						Dialog:simplePopup(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。")
						)
					end
					return
				end
				game:unregisterDialog(self)
				local ok = core and core.game and core.game.rollbackSavesImport and core.game.rollbackSavesImport()
				if not ok then
					if Dialog.simpleLongPopup then
						Dialog:simpleLongPopup(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save rollback is already in progress or unavailable in this environment.", "存档回滚正在进行，或当前环境暂不支持回滚。"),
							pw
						)
					else
						Dialog:simplePopup(
							mtr("Rollback Saves", "回滚存档"),
							mtr("Save rollback is already in progress or unavailable in this environment.", "存档回滚正在进行，或当前环境暂不支持回滚。")
						)
					end
				end
			end
			if SaveImport.available() then return do_rollback(true) end
			if Dialog.yesnoLongPopup then
				Dialog:yesnoLongPopup(
					mtr("Rollback Saves", "回滚存档"),
					mtr("Restore the automatic pre-import backup on next restart?", "确定要恢复导入前自动备份的存档吗？（将在重启游戏后生效）"),
					pw,
					do_rollback
				)
			else
				Dialog:yesnoPopup(
					mtr("Rollback Saves", "回滚存档"),
					mtr("Restore the automatic pre-import backup on next restart?", "确定要恢复导入前自动备份的存档吗？（将在重启游戏后生效）"),
					do_rollback
				)
			end
		end },
		patch_manager = { mtr("Hotfix Patch / Assets", "热更补丁 / 资源包"), function()
			if not _M.waitForSavefilePipeIdle() then
				Dialog:simplePopup(
					mtr("Hotfix Patch / Assets", "热更补丁 / 资源包"),
					mtr("Save is still in progress. Please wait a moment and try again.", "存档仍在保存中，请稍候片刻再试。")
				)
				return
			end
			game:unregisterDialog(self)
			local ok = core and core.game and core.game.openPatchManager and core.game.openPatchManager()
			if not ok then
				Dialog:simplePopup(
					mtr("Hotfix Patch / Assets", "热更补丁 / 资源包"),
					mtr("Patch manager is unavailable in this environment.", "当前环境暂不支持补丁管理。")
				)
			end
		end },
		resolution = { _t"Display Resolution", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.DisplayResolution").new()
			game:registerDialog(menu)
		end },
		achievements = { _t"Show Achievements", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.ShowAchievements").new(nil, game:getPlayer())
			game:registerDialog(menu)
		end },
		sound = { _t"Audio Options", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.AudioOptions").new()
			game:registerDialog(menu)
		end },
		-- highscores = { "View High Scores", function()
		-- 	game:unregisterDialog(self)
		-- 	local menu = require("engine.dialogs.ViewHighScores").new()
		-- 	game:registerDialog(menu)
		-- end },
		steam = { "Steam", function()
			game:unregisterDialog(self)
			local menu = require("engine.dialogs.SteamOptions").new()
			game:registerDialog(menu)
		end },
		cheatmode = { _t"#GREY#Developer Mode", function()
			game:unregisterDialog(self)
			if config.settings.cheat then
				Dialog:yesnoPopup(_t"Developer Mode", _t"Disable developer mode?", function(ret) if ret then
					config.settings.cheat = false
					game:saveSettings("cheat", "cheat = nil\n")
					util.showMainMenu()
				end end, nil, nil, true)
			else
				Dialog:yesnoLongPopup(_t"Developer Mode", _t[[Enable developer mode?
Developer Mode is a special game mode used to debug and create addons.
Using it will #CRIMSON#invalidate#LAST# any savefiles loaded.
When activated you will have access to special commands:
- CTRL+L: bring up a lua console that lets you explore and alter all the game objects, enter arbitrary lua commands, ...
- CTRL+A: bring up a menu to easily do many tasks (create NPCs, teleport to zones, ...)
- CTRL+left click: teleport to the clicked location
]], 500, function(ret) if not ret then
					config.settings.cheat = true
					game:saveSettings("cheat", "cheat = true\n")
					util.showMainMenu()
				end end, _t"No", _t"Yes", true)
		
			end
		end },
		save = { _t"Save Game", function() game:unregisterDialog(self) game:saveGame() end },
		quit = { _t"Main Menu", function() game:unregisterDialog(self) game:onQuit() end },
		exit = { _t"Exit Game", function() game:unregisterDialog(self) game:onExit() end },
	}

	-- Makes up the list
	local mobile = (util and util.isMobileUI and util.isMobileUI()) or false
	local is_android = (util and util.isAndroid and util.isAndroid()) or false
	local android_mobile = mobile and is_android
	local android_has_import_backup = android_mobile and core and core.game and core.game.hasImportBackup and core.game.hasImportBackup()
	local android_boot_menu = android_mobile and game and game.__mod_info and game.__mod_info.short_name == "boot"
	local browser = util and util.isBrowser and util.isBrowser()
	local list = {}
	local has_mobile_settings = false
	local has_export_log = false
	local has_export_saves = false
	local has_import_saves = false
	local has_rollback_saves = false
	local has_patch_manager = false
	-- Reuse the game's options factory, including the temporary ToME mount
	-- and its unload hook when these actions are invoked from the title.
	local web_options
	if browser and core.browser and core.browser.webSetting then
		if game.__mod_info.short_name == "boot" then
			default_actions.resume[1] = mtr("Back", "返回主菜单")
		end
		for _, act in ipairs(actions) do
			if type(act) == "table" and act.key == "game_options" then web_options = act[2] end
		end
	end
	for _, act in ipairs(actions) do
		if type(act) == "string" then
			if web_options and act == "video" then
				webEntries(self, list, web_options)
			elseif browser and not mobile and act == "video" and core.browser and core.browser.showDisplayOptions then
				list[#list+1] = { name=mtr("Display settings", "画面设置"), _key=act, fct=function()
					game:unregisterDialog(self)
					core.browser.showDisplayOptions()
				end }
			elseif (not browser or (act ~= "sound" and act ~= "video" and act ~= "resolution"))
					and (act ~= "steam" or core.steam)
					and (act ~= "keybinds" or not (is_android or (browser and mobile)))
					and (act ~= "keybinds_all" or not (is_android or (browser and mobile)))
					and (act ~= "mobile_settings" or mobile)
					and (act ~= "export_log" or android_mobile)
					and (act ~= "export_saves" or android_mobile)
					and (act ~= "import_saves" or android_mobile)
					and (act ~= "rollback_saves" or android_has_import_backup)
					and (act ~= "patch_manager" or android_boot_menu) then
				local a = default_actions[act]
				if a then
					list[#list+1] = { name=a[1], fct=a[2], _key=act }
					if act == "mobile_settings" then has_mobile_settings = true end
					if act == "export_log" then has_export_log = true end
					if act == "export_saves" then has_export_saves = true end
					if act == "import_saves" then has_import_saves = true end
					if act == "rollback_saves" then has_rollback_saves = true end
					if act == "patch_manager" then has_patch_manager = true end
				end
			end
		else
			local a = act
			list[#list+1] = { name=a[1], fct=a[2], _key=a.key }
		end
	end
	if mobile and not has_mobile_settings and game and game.__mod_info and game.__mod_info.short_name == "tome" then
		local a = default_actions.mobile_settings
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="mobile_settings" })
	end
	if android_mobile and not has_export_log then
		local a = default_actions.export_log
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="export_log" })
	end
	if android_mobile and not has_export_saves then
		local a = default_actions.export_saves
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="export_saves" })
	end
	if android_mobile and not has_import_saves then
		local a = default_actions.import_saves
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="import_saves" })
	end
	if android_has_import_backup and not has_rollback_saves then
		local a = default_actions.rollback_saves
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="rollback_saves" })
	end
	if android_boot_menu and not has_patch_manager then
		local a = default_actions.patch_manager
		local insert_at = (#list >= 1 and actions[1] == "resume") and 2 or 1
		table.insert(list, insert_at, { name=a[1], fct=a[2], _key="patch_manager" })
	end
	if mobile and #list > 1 then
		local KEY_RANK = {
			resume = 10,
			save = 12,
			quit = 14,
			exit = 16,
			mobile_quests = 20,
			mobile_swap = 22,
			mobile_party = 24,
			mobile_settings = 30,
			web_settings = 43,
			web_files = 44,
			web_addons = 45,
			web_offline = 46,
			web_install = 47,
			web_help = 47.5,
			mobile_touch_help = 32,
			mobile_dpad = 34,
			mobile_minimap = 34.2,
			mobile_map_zoom = 34.6,
			mobile_hotbar_config = 34.8,
			export_saves = 36,
			import_saves = 38,
			rollback_saves = 39,
			export_log = 40,
			patch_manager = 42,
			video = 44,
			sound = 46,
			language = 48,
			keybinds = 50,
			keybinds_all = 50,
			mobile_inventory = 70,
			mobile_charsheet = 72,
			mobile_talents = 74,
			achievements = 80,
			resolution = 88,
			steam = 89,
			cheatmode = 90,
		}
		local function matchName(name, en_key, zh_fallback)
			if not name then return false end
			if name == en_key then return true end
			if _t and name == _t(en_key) then return true end
			if zh_fallback and name == zh_fallback then return true end
			return false
		end
		local function itemRank(item)
			-- Preserve the existing Quit and Exit positions on the touch HUD.
			if web_options and offline_game and item._key == "mobile_dpad" then return offline_rank.exit + 0.5 end
			if offline_game then return offline_rank[item._key] or math.huge end
			if item._key and KEY_RANK[item._key] then return KEY_RANK[item._key] end
			local n = tostring(item.name or ""):gsub("#[^#]*#", "")
			if matchName(n, "Game Options", "游戏选项") then return 42 end
			if matchName(n, "Inventory", "背包") or matchName(n, "Inventory", "物品栏") or matchName(n, "Inventory", "背包与装备") then return 70 end
			if matchName(n, "Character Sheet", "角色属性") or matchName(n, "Character Sheet", "角色面板") or matchName(n, "Character Sheet", "人物面板") then return 72 end
			if matchName(n, "Show known Lore", "手札") or matchName(n, "Show known Lore", "已知手札") then return 76 end
			if matchName(n, "Show ingredients", "材料") or matchName(n, "Show ingredients", "炼金材料") then return 78 end
			if matchName(n, "Show Achievements", "成就") then return 80 end
			return 60
		end
		for i = 1, #list do
			list[i]._orig_idx = i
			list[i]._mobile_rank = itemRank(list[i])
		end
		table.sort(list, function(a, b)
			if a._mobile_rank ~= b._mobile_rank then
				return a._mobile_rank < b._mobile_rank
			end
			return a._orig_idx < b._orig_idx
		end)
		for i = 1, #list do
			list[i]._orig_idx = nil
			list[i]._mobile_rank = nil
		end
	end
	self.list = list
end
