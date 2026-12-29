-- Reproduce the caller's construction order using the headless display fixture.
local reset, viewport = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
-- Supply whitespace tokens for splitLines without native LPeg.
function string:split()
	local tokens = {}
	for token in self:gmatch("%S+%s*") do tokens[#tokens+1] = token end
	return tokens
end

local Dialog = require "engine.ui.Dialog"
local ListColumns = require "engine.ui.ListColumns"
local VariableList = require "engine.ui.VariableList"
local TextzoneList = require "engine.ui.TextzoneList"
local Textzone = require "engine.ui.Textzone"
local Button = require "engine.ui.Button"
local Touch = require "engine.TouchManager"
local FontSacrifice = {_NAME="mod.dialogs.FontSacrifice"}
class.inherit(Dialog)(FontSacrifice)

local function size(d, w, h)
	assert(d.w == w and d.h == h, ("%s expected %dx%d, got %dx%d"):format(d.title, w, h, d.w, d.h))
end

local function columns(w, h, use, preview, rows)
	return ListColumns.new{width=w, height=h, scrollbar=true, sortable=true,
		columns={{name="Properties", width=100, display_prop="name", sort="name"}},
		list=rows or {{name="A", desc=("Short"):toTString()},
			{name="B", desc=string.rep("Damage bonus\n", 80):toTString()}},
		fct=use, select=preview}
end

local now = 1000
local function tap(d, widget, x, y)
	local ui = d.ui_by_ui[widget]
	x = d.display_x + ui.x + (x or math.floor(widget.w / 2))
	y = d.display_y + ui.y + (y or math.floor(widget.h / 2))
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now + 50)
	now = now + 500
end

local function tapRow(d, list, row, x)
	local top = list.max_h_columns + (row - 1) * list.row_height
	local visible = math.min(list.row_height, list.h - top)
	assert(visible > 0)
	tap(d, list, x or 12, top + math.floor(visible / 2))
end

local function checkPopup(d)
	assert(not d._mobile_click_select_lists and d.w < game.w * 2 / 3 and d.h < game.h / 2)
	game:unregisterDialog(d)
end

function FontSacrifice:init()
	Dialog.init(self, "Font of Sacrifice", game.w * 0.5, math.max(450, game.h * 0.4))
	self.initial_w, self.initial_h = self.w, self.h
	self.c_explain = Textzone.new{width=self.iw, auto_height=true, text=string.rep("Choose an item. ", 12)}
	local cw, ch = math.floor(self.iw * 0.5), self.ih - self.c_explain.h
	self.c_items_list = columns(cw, ch, function(item) self.item = item end)
	self.c_reroll = Button.new{text="Reroll", fct=function() self.rerolls = (self.rerolls or 0) + 1 end}
	self.c_egos_list = columns(cw, ch - self.c_reroll.h, function(ego) self.ego = ego end)
	self:loadUI{
		{left=0, top=0, ui=self.c_explain},
		{left=0, top=self.c_explain, ui=self.c_items_list},
		{left=self.c_items_list, top=self.c_explain, ui=self.c_egos_list},
		{right=0, bottom=0, ui=self.c_reroll},
	}
	self:setupUI(false, false)
	assert(not self:canMobileTapOutsideClose())
	self.key:addBind("EXIT", function() game:unregisterDialog(self) end)
end

local function checkSortedPicker()
	local picker = Dialog.new("Select a properties set", game.w * 0.4, game.h * 0.3)
	local desc = TextzoneList.new{width=picker.iw * 0.6, height=picker.ih, pingpong=20, no_color_bleed=true}
	local rows = {}
	for i, name in ipairs{"E", "D", "C", "B", "A"} do
		rows[i] = {name=name, desc=name:toTString()}
	end
	local a, b, e = rows[5], rows[4], rows[1]
	local chosen, confirm
	local list = columns(math.floor(picker.iw * 0.4), picker.ih, function(item)
		assert(not confirm and desc.cur_item == item, "Activated an item without previewing it")
		chosen = item
		confirm = Dialog:yesnoPopup("Confirm", "Apply?", function(answer)
			assert(answer == false)
			confirm = nil
		end)
	end, function(item) desc:switchItem(item, item.desc) end, rows)
	picker:loadUI{{left=0, top=0, ui=list}, {right=0, top=0, ui=desc}}
	picker:setupUI(false, false)
	game:registerDialog(picker)
	picker:toScreen(picker.display_x, picker.display_y, 1)

	local function acceptAndCancel(expected)
		list.key:triggerVirtual("ACCEPT")
		assert(chosen == expected and desc.cur_item == expected and confirm)
		assert(list.prevclick == nil and list.prevclick_item == nil, "Enter left a tap armed")
		local popup = confirm
		tap(popup, popup.uis[3].ui)
		assert(not confirm and not game:hasDialog(popup))
	end

	assert(list.sel == 1 and list.prev_sel == 1 and desc.cur_item == e)
	tapRow(picker, list, 1)
	tap(picker, list, 12, math.floor(list.max_h_columns / 2))
	assert(list.sel == 1 and list.list[1] == a and desc.cur_item == a, "Header sort left a stale preview")
	assert(list.prevclick == nil and list.prevclick_item == nil)
	assert(list.key:receiveKey(list.key._HOME, false, false, false, false))
	assert(desc.cur_item == a)
	acceptAndCancel(a)

	tapRow(picker, list, 2)
	assert(desc.cur_item == b and list.prevclick == 2 and not confirm)
	acceptAndCancel(b)
	tapRow(picker, list, 2)
	assert(desc.cur_item == b and list.prevclick == 2 and not confirm)

	-- Motion changes the highlighted row without a click. Enter must use that row.
	local ui = picker.ui_by_ui[list]
	picker.mouse:receiveMouseMotion("none", picker.display_x + ui.x + 12,
		picker.display_y + ui.y + list.max_h_columns + 5, 0, -list.row_height)
	assert(list.sel == 1)
	picker:toScreen(picker.display_x, picker.display_y, 1)
	assert(list.prev_sel == 1)
	acceptAndCancel(a)

	-- Rebuilding the same table can also sort a different item into row one.
	table.sort(list.list, function(left, right) return left.name > right.name end)
	tapRow(picker, list, 1)
	assert(desc.cur_item == e)
	list:setList(list.list, true)
	picker:toScreen(picker.display_x, picker.display_y, 1)
	assert(list.list[1] == a and desc.cur_item == a, "Forced rebuild left a stale preview")
	assert(list.prevclick == nil and list.prevclick_item == nil)

	-- An insertion can also reorder an already armed list.
	tapRow(picker, list, 1)
	local first = {name="0", desc=("First"):toTString()}
	list:generateRow(first)
	list:appendList(first)
	picker:toScreen(picker.display_x, picker.display_y, 1)
	assert(desc.cur_item == first and list.prevclick == nil and list.prevclick_item == nil)
	game:unregisterDialog(picker)
end

local function exercise(mobile, w, h, scale, mw, mh, pw, ph)
	reset(w, h, scale, mobile, "en_US")
	config.settings.mobile_edge_mode = "safe"
	-- Mirror Game:registerDialog before the fixture pushes the dialog.
	local register = game.registerDialog
	function game:registerDialog(d)
		if util.isMobileUI() then
			Touch:cancelAll("dialog_change")
			if d.setuped then d:reclampToSafeArea() end
		end
		register(self, d)
	end
	size(Dialog.new("Unrelated", 200, 120), 200, 120)
	local main = FontSacrifice.new()
	size(main, main.initial_w, main.initial_h)
	game:registerDialog(main)
	size(main, main.initial_w, main.initial_h)
	size(main, mw, mh)
	local items, egos, reroll = main.c_items_list, main.c_egos_list, main.c_reroll
	assert(items.click_select == false and egos.click_select == false)
	assert(main.c_explain.w == mw - 10)
	if mobile then
		assert(main:canMobileTapOutsideClose())
		local e, r = main.ui_by_ui[egos], main.ui_by_ui[reroll]
		assert(e.x + egos.w <= main.w and e.y + egos.h <= r.y, "Ego list crosses frame or Reroll")
		main:toScreen(main.display_x, main.display_y, 1)
		tapRow(main, items, 2)
		tap(main, reroll)
		assert(main.item == items.list[2] and main.rerolls == 1 and not main.ego)
		tapRow(main, egos, 2, egos.w - 1)
		assert(main.ego == egos.list[2] and main.rerolls == 1 and game:hasDialog(main))
	end

	checkPopup(Dialog:yesnoPopup("Confirm", "Continue?", function() end))
	checkPopup(Dialog:simplePopup("Error!", "Not enough money"))
	size(Dialog.new("Positioned", 200, 120, 0), 200, 120)
	size(Dialog.new("Positioned", 200, 120, nil, 0), 200, 120)
	size(Dialog.new("Auto", 1, 1), 1, 1)

	for _, dimensions in ipairs{
		{w * 0.75, h * 0.65},
		{math.floor(w * 0.55) + 1, h * 0.3},
		{w * 0.4, math.floor(h * 0.45) + 1},
	} do
		local gw, gh = unpack(dimensions)
		local guide = Dialog.new("Touch Controls", gw, gh)
		size(guide, math.floor(gw), math.floor(gh))
		assert(not guide._mobile_click_select_lists)
	end
	local other = Dialog.new("Other", w * 0.4, h * 0.3)
	local variable = VariableList.new{width=200, list={{name="Entry"}}, fct=function() end}
	other:loadUI{{left=0, top=0, ui=variable}}
	assert(not mobile or other._mobile_click_select_lists)
	assert(variable.click_select == false)

	if mobile then checkSortedPicker() end
	local picker = Dialog.new("Select a properties set", game.w * 0.4, game.h * 0.3)
	size(picker, pw, ph)
	local desc = TextzoneList.new{width=picker.iw * 0.6, height=picker.ih, pingpong=20, no_color_bleed=true}
	local confirm, chosen
	local list = columns(math.floor(picker.iw * 0.4), picker.ih,
		function(item)
			assert(not confirm and desc.cur_item == item)
			chosen = item
			confirm = Dialog:yesnoPopup("Confirm", "Apply?", function() end)
		end,
		function(item) desc:switchItem(item, item.desc) end)
	picker:loadUI{{left=0, top=0, ui=list}, {right=0, top=0, ui=desc}}
	picker:setupUI(false, false)
	game:registerDialog(picker)
	size(picker, pw, ph)
	assert(not picker:canMobileTapOutsideClose())
	assert(list.w == math.floor((pw - 10) * 0.4) and desc.w == (pw - 10) * 0.6)
	assert(desc.h == picker.ih and list.h == picker.ih and list.h >= 2.5 * list.row_height)
	assert(list.click_select == mobile and desc.cur_item == list.list[1])
	local zone = desc.mouse.areas[1]
	if not mobile then
		assert(desc.scrollbar == nil and not zone.touch_scroll)
		return
	end

	assert(list.prevclick == nil and list.prevclick_item == nil)
	local slider = assert(desc.scrollbar)
	local draws, display = 0, slider.display
	function slider:display(...)
		draws = draws + 1
		return display(self, ...)
	end
	assert(zone.widget == desc and zone.touch_scroll and slider.max == 0)
	zone.touch_scroll(-20)
	desc.key:triggerVirtual("MOVE_DOWN")
	picker:toScreen(picker.display_x, picker.display_y, 1)
	assert(slider.pos == 0 and draws == 0)
	local function confirmed(row)
		assert(chosen == list.list[row])
		checkPopup(assert(confirm))
		confirm, chosen = nil, nil
	end
	local function navigate(key, row)
		if key:sub(1, 1) == "_" then
			assert(list.key:receiveKey(list.key[key], false, false, false, false))
		else
			list.key:triggerVirtual(key)
		end
		assert(list.sel == row and list.prev_sel == row and desc.cur_item == list.list[row], key)
		assert(list.prevclick == nil and list.prevclick_item == nil and not confirm, key)
	end
	tapRow(picker, list, 1)
	assert(list.prevclick == 1 and not confirm)
	tapRow(picker, list, 1)
	confirmed(1)
	-- A navigation key breaks the tap sequence even at the first row.
	tapRow(picker, list, 1)
	navigate("MOVE_UP", 1)
	tapRow(picker, list, 1)
	assert(list.prevclick == 1 and not confirm)
	navigate("MOVE_DOWN", 2)
	tapRow(picker, list, 1)
	assert(not confirm and desc.cur_item == list.list[1])
	navigate("MOVE_DOWN", 2)
	list.key:triggerVirtual("ACCEPT")
	confirmed(2)
	navigate("MOVE_UP", 1)
	tapRow(picker, list, 1)
	navigate("_END", 2)
	tapRow(picker, list, 2)
	navigate("_HOME", 1)
	tapRow(picker, list, 1)
	navigate("_PAGEDOWN", 2)
	tapRow(picker, list, 2)
	navigate("_PAGEUP", 1)
	tapRow(picker, list, 2)
	assert(list.sel == 2 and desc.cur_item == list.list[2] and not confirm)
	assert(slider.max == desc.max_h - desc.h and slider.max > 50)
	desc:display(0, 0, 1)
	assert(draws == 1)
	local x = picker.display_x + picker.ui_by_ui[desc].x + 50
	local y = picker.display_y + picker.ui_by_ui[desc].y + 100
	Touch:onTouch(picker.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	Touch:onTouchMotion(picker.mouse, 1, x, y - 32, 0, -32, 1, 1, now + 50)
	Touch:onTouch(picker.mouse, 1, x, y - 32, 0, 0, 0, true, false, 1, now + 300)
	now = now + 500
	assert(slider.pos == 32 and not confirm)
	desc:touchScroll(-14)
	assert(slider.pos == 46)
	desc:touchScroll(-desc.max_h)
	assert(slider.pos == slider.max)
	desc.key:triggerVirtual("MOVE_UP")
	desc:display(0, 0, 1)
	assert(slider.pos < slider.max)
	tapRow(picker, list, 2)
	confirmed(2)
	desc:switchItem(list.list[1])
	assert(slider.pos == 0 and slider.max == 0 and desc.scroll_inertia == 0)

	-- Check page-sized movement with more than one screen of rows.
	local rows = {}
	for i = 1, 80 do rows[i] = {name=("%02d"):format(i), desc=("Entry " .. i):toTString()} end
	list:setList(rows)
	local per_page = math.floor((list.h - list.max_h_columns) / list.row_height)
	navigate("_HOME", 1)
	navigate("_PAGEDOWN", 1 + per_page)
	assert(list.scrollbar.pos == per_page * list.row_height)
	navigate("_PAGEUP", 1)
	assert(list.scrollbar.pos == 0)

	for _, d in ipairs{main, picker} do
		local dw, dh = d.w, d.h
		viewport(w + 100, h + 100)
		d:reclampToSafeArea()
		size(d, dw, dh)
		-- A smaller viewport temporarily clamps the frame without losing its desired size.
		viewport(480, 280)
		d:reclampToSafeArea()
		assert(d.w < dw and d.h < dh and d.display_x >= 0 and d.display_y >= 0)
		assert(d.display_x + d.w <= 480 and d.display_y + d.h <= 280)
		viewport(w, h)
		d:reclampToSafeArea()
		size(d, dw, dh)
	end
end

-- Viewport, density, expected parent size and expected picker size.
exercise(true, 800, 480, 1, 684, 448, 681, 396)
exercise(true, 800, 480, 1.5, 658, 432, 677, 393)
exercise(true, 960, 540, 1, 831, 457, 818, 446)
exercise(true, 960, 540, 2, 780, 450, 811, 440)
exercise(true, 960, 432, 3, 743, 382, 804, 342)
exercise(true, 640, 360, 1, 537, 328, 543, 295)
exercise(true, 1280, 720, 2.5, 1048, 576, 1083, 588)
exercise(true, 1280, 720, 3, 1023, 570, 1080, 584)
exercise(true, 2400, 1080, 2.625, 2071, 896, 2045, 888)
exercise(true, 2400, 1080, 1, 2156, 943, 2057, 900)
assert(TextzoneList.new{width=200, height=100, pingpong=20, scrollbar=false}.scrollbar == false)
assert(TextzoneList.new{width=200, height=100, pingpong=20, variable_height=true}.scrollbar == nil)
assert(TextzoneList.new{width=200, height=100}.scrollbar == nil)
exercise(false, 1920, 1080, 1, 960, 450, 768, 324)
print("Mobile Font of Sacrifice dialog tests passed")
