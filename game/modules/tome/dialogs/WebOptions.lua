-- Browser-only rows for the native desktop and touch Game Options dialog.
-- Read the page's device preferences, never persist them in a character save.
local Dialog = require "engine.ui.Dialog"
local Textzone = require "engine.ui.Textzone"
local Slider = require "engine.dialogs.GetQuantitySlider"

return function(dialog, tr, pick)
	local web = core.browser
	local setting = web.webSetting
	local title = tr("Web Settings", "网页设置")
	local off, on = tr("Off", "关闭"), tr("On", "开启")
	local light = tr("Light", "轻量")
	local restart = tr("Restart to apply", "重启并应用")
	local boot = not dialog:isTome()
	local list = {}
	local function row(key, name, description, status, action)
		local zone = Textzone.new{width=dialog.c_desc.w, height=dialog.c_desc.h, text=description:toTString()}
		list[#list+1] = {id="web_"..key, zone=zone, name=("#GOLD##{bold}#"..name.."#WHITE##{normal}#"):toTString(),
			status=status, fct=action}
	end
	local function update(key, value)
		setting(key, value)
		-- A preset also changes fog and the restart indicator.
		for _, item in ipairs(list) do dialog.c_list:drawItem(item) end
	end
	local function panel(name)
		game:unregisterDialog(dialog)
		web.showPanel(name)
	end
	local function choice(key, name, description, values, labels)
		local items = {}
		for i, value in ipairs(values) do items[i] = {value=value, label=labels[i]} end
		row(key, name, description, function()
			local current = setting(key)
			for _, item in ipairs(items) do if current == item.value then return item.label end end
			return "-"
		end, function()
			local prompt = key == "quality" and tr("Current resolution", "当前渲染").." "..setting("width").." × "..setting("height")
				or tr("Select an option", "请选择档位")
			pick(name, prompt, items, setting(key), function(value) update(key, value) end)
		end)
	end

	local locked = setting("locked") == 1
	if locked then
		local hint = tr("Remove shaders=off from the URL and reopen the game to restore your settings.",
			"当前网址临时停用了着色器。去掉 shaders=off 后重新打开游戏，即可恢复已保存的设置。")
		row("shaders", tr("Shaders", "着色器"), hint, function() return off end,
			function() Dialog:simplePopup(title, hint) end)
	else
		choice("shaders", tr("Shaders", "着色器"),
			tr("Light keeps water, spells and health warnings. High adds distortion, blur and volumetric effects. Restart to apply.",
				"轻量保留水面、法术和低生命提示。高画质增加扭曲、模糊和体积特效，显卡负载更高。更改后需重启。"),
			{0,1,2}, {off, light, tr("High", "高画质")})
		choice("weather", tr("Fog", "雾效"),
			tr("Requires shaders. Light reduces only the fog layer. Native switches to light while resting or travelling.",
				"启用着色器后生效。轻量只降低雾层分辨率。原生雾效会在休息和自动移动时临时切换为轻量。"),
			{0,1,2}, {off, light, tr("Native", "原生")})
		local brightness = tr("Brightness", "亮度")
		row("gamma", brightness, tr("Requires shaders. Choose 60% to 180%. The default is 100%.",
			"启用着色器后生效。范围为 60% 至 180%，默认 100%。"),
			function() return setting("gamma").."%" end, function()
				game:registerDialog(Slider.new(brightness.." (%)", nil, setting("gamma"), 60, 180, 5,
					function(value) update("gamma", value) end))
			end)
		local hint = boot and tr("Reload the page to apply the saved shader, fog and brightness settings.",
			"在主菜单重新载入网页，应用已保存的着色器、雾效和亮度设置。")
			or tr("Save your character, return to the main menu, then choose Restart to apply in Web Settings.",
			"请先保存角色并返回主菜单，再打开“设置与管理 → 网页设置”，选择“重启并应用”。")
		row("restart", restart, hint, function()
			local state = setting("changed")
			if state < 0 then return tr("Save failed", "写入失败") end
			if state == 0 then return tr("Applied", "已生效") end
			return boot and tr("Pending", "待应用") or tr("At menu", "回主菜单")
		end, function()
			local state = setting("changed")
			if state < 0 then return Dialog:simplePopup(title, tr("Cannot save the settings in this browser.", "当前浏览器无法保存设置。")) end
			if state == 0 then return Dialog:simplePopup(title, tr("No restart needed.", "当前设置已生效，无需重启。")) end
			if not boot then return Dialog:simplePopup(title, hint) end
			Dialog:yesnoPopup(restart, tr("Restart the game now?", "现在重启游戏并应用画面设置吗？"), function(yes)
				if yes then panel("restart") end
			end)
		end)
	end

	for _, entry in ipairs{
		{"sound", tr("Sound effects", "音效"), tr("Toggle game sound effects for this session.", "立即开启或关闭游戏音效，重新载入页面后默认静音。")},
		{"music", tr("Music", "背景音乐"), tr("Import a local music pack in Manage Add-ons and restart before enabling music.",
			"请在主菜单的“扩展管理”中导入本地音乐包，重启后即可开启背景音乐。")},
	} do
		local key, name, hint = unpack(entry)
		row(key, name, hint, function()
			local value = setting(key)
			if value < 0 then return value == -1 and key == "music" and tr("No pack", "未导入") or tr("Unavailable", "不可用") end
			return value == 1 and on or off
		end, function()
			local value = setting(key)
			if value < 0 then
				if value == -1 and key == "music" then return panel("addons") end
				return Dialog:simplePopup(title, tr("Audio is unavailable.", "浏览器无法播放音效。"))
			end
			update(key, 1 - value)
		end)
	end

	if not web.touch then
		choice("quality", tr("Render resolution", "渲染分辨率"),
			tr("Native gives the sharpest image. Balanced and Fast request 80% or 65% per side. Small windows may use the same size.",
				"原生最清晰。均衡和流畅按每边约 80% 或 65% 渲染。小窗口中各档可能相同。弹窗放不下时，关闭后再生效。"),
			{100,80,65}, {tr("Native", "原生"),tr("Balanced", "均衡"),tr("Fast", "流畅")})
		choice("zoom", tr("Interface and map", "界面与地图"),
			tr("Enlarge text and tiles. Fewer tiles will fit on screen. Actual size depends on the viewport.",
				"放大文字和图块后，能看到的格子会减少。实际比例受窗口大小和渲染分辨率限制。"),
			{100,125,150,175,200}, {"100%","125%","150%","175%","200%"})
	end
	if setting("fullscreen") >= 0 then
		row("fullscreen", tr("Fullscreen", "全屏模式"),
			tr("Toggle fullscreen. On desktop, F11 toggles browser fullscreen and F9 opens the game menu.",
				"切换网页全屏。桌面也可按 F11 切换浏览器全屏，按 F9 打开菜单或返回。"),
			function() return setting("fullscreen") == 1 and on or off end, function() setting("fullscreen", 1) end)
	end
	if not web.touch or not locked then
		local reset = tr("Reset display", "恢复默认画面")
		local confirm = tr("Reset display preferences? Audio and game options are preserved.",
			"恢复网页默认画面设置吗？音效、音乐和游戏选项会保留。")
		row("reset", reset, confirm, function() return "" end, function()
			Dialog:yesnoPopup(reset, confirm, function(yes) if yes then update("reset", 1) end end)
		end)
	end
	row("tools", tr("Quick tools", "快捷工具"),
		tr("Open browser controls. The desktop shortcut is Ctrl + comma.", "打开浏览器操作面板。桌面快捷键为 Ctrl + 逗号。"),
		function() return web.touch and "" or "Ctrl + ," end, function() panel("tools") end)
	return list
end
