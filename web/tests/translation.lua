-- Local fixture installed through the same picker as a player's add-on.
-- Tap a row in a real translated skill dialog, then cancel its successor.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	assert(_t("terrain changed ahead") == "前方地形变化", "chn-mod supplement was not loaded")
	print("QA hook chn supplement loaded")
	local Player = require "mod.class.Player"
	local Dialog = require "engine.ui.Dialog"
	local wait = Player.waitTurn
	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		Player.waitTurn = wait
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
