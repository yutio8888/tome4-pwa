-- Local fixture installed through the same picker as a player's add-on.
-- Tap a row in a real translated skill dialog, then cancel its successor.
local class = require "engine.class"
-- Measure actual rendered lines. The split helper alone cannot detect a
-- renderer consuming the backed-up glyph again in its next iteration.
local function checkWebLineBreaks()
	local font = require("engine.ui.Base").font
	local function width(text)
		local rows = font:draw(text, 1024, 255, 255, 255)
		return rows[1].realw
	end
	local function check(prefix, suffix, last)
		local text = prefix .. suffix
		local rows, count = font:draw("#YELLOW#"..text.."#LAST#", width(prefix)+1, 255, 255, 255)
		assert(count == 2 and rows[1].line == rows[2].line, text)
		assert(math.abs(rows[2].realw - width(last)) <= 1, "Stranded punctuation in "..text)
		local left, _, right = text:splitAtSizeSimple(width(prefix)+1, font)
		assert(left .. right == text and right == last, "Lua and C split differently in "..text)
	end
	check("提示保存完成", "。", "成。")
	check("这里是地图（沼泽", "）。", "泽）。")
	check("激活消耗 0 能量（当前 1000/1000", "）。", "1000/1000）。")
	check("暴击伤害提高 25", "%", "25%")
	check("按名称选择（", "物品）", "（物品）")
	check("今天是烈火月第74天。", "」", "天。」")
	local explicit, n = font:draw("第一行\n第二行", 1024, 255, 255, 255)
	assert(n == 2 and explicit[1].line ~= explicit[2].line)
end

class:bindHook("ToME:load", function()
	assert(_t("terrain changed ahead") == "前方地形变化", "chn-mod supplement was not loaded")
	print("QA hook chn supplement loaded")
	local Player = require "mod.class.Player"
	local Dialog = require "engine.ui.Dialog"
	local wait = Player.waitTurn
	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		Player.waitTurn = wait
		checkWebLineBreaks()
		local function prompt(d, step)
			local x, y = 0, 0
			if util.isMobileUI() then
				local list = d.c_list
				local ui = step == 1 and d.ui_by_ui[list] or d.uis[#d.uis]
				x = (d.display_x + ui.x + ui.ui.w / 2) / game.w
				local row = list.list[2]
				local dy = step == 1 and (row.start_h + row.fh/2 - list.scroll) or ui.ui.h/2
				y = (d.display_y + ui.y + dy) / game.h
			end
			print("QA hook chn prompt", step, x, y)
		end
		local function action()
			local rows = {{name="One"}, {name="Two"}}
			local d = Dialog:listPopup("Choose", "Pick two", rows, 400, 400, function(item)
				assert(item == rows[2])
				self:talentDialogReturn(item, false, 7)
			end)
			prompt(d, 1)
			local row, flag, n = self:talentDialog(d)
			local cancel = Dialog:listPopup("Cancel", "Cancel", {{name="One"}}, 400, 400, function(...)
				assert(select("#", ...) == 0)
			end)
			prompt(cancel, 2)
			local result = self:talentDialog(cancel)
			assert(row == rows[2] and flag == false and n == 7 and result == nil)
			assert(not self:talentDialogGet())
			print("QA hook chn popup passed")
			game:onTickEnd(function()
				local options = require("mod.dialogs.GameOptions").new("web")
				game:registerDialog(options)
				assert(options.current_tab == "web" and #options.list >= 5)
				local found = false
				for _, tab in ipairs(options._all_tabs or options.c_tabs.tabs) do
					if tab.kind:find("^hooktab") then
						assert(options:selectTab(tab.kind) and #options.list >= 2)
						assert(options:selectTab("web") and options.current_tab == "web")
						found = true
						break
					end
				end
				assert(found and (not util.isMobileUI() or options.c_list.mobile_split_col == 2))
				print("QA hook chn tabs passed")
			end)
		end
		assert(coroutine.resume(coroutine.create(function() assert(util.callTalentAction(action)) end)))
	end
end)
