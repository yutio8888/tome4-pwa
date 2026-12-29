-- Live controls and touch routing with the Batch 86 headless display fixture.
local reset, viewport = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
core.display.getBreakTextAllCharacter = function() return false end
-- The fixture has no native LPeg. Supply the whitespace tokens splitLines consumes.
function string:split()
	local tokens = {}
	for token in self:gmatch("%S+%s*") do tokens[#tokens+1] = token end
	return tokens
end
require("engine.ui.Base").ui_conf.metal.title_bar = {x=0, y=-18, w=4, h=25, no_gfx=true}
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
local Quantity = require "engine.dialogs.GetQuantity"
local Slider = require "engine.dialogs.GetQuantitySlider"
local Bar = require "engine.ui.MobileInputBar"
local message = string.rep("Choose carefully. ", 240)

local function resize(d, w, h)
	viewport(w, h)
	d:reclampToSafeArea()
	assert(d.display_x >= 0 and d.display_y >= 0 and d.display_x+d.w <= w and d.display_y+d.h <= h)
	for i, a in ipairs(d.uis) do
		if not a.hidden then
			assert(a.x >= d.ix and a.y >= d.iy and a.x+a.ui.w <= d.ix+d.iw and a.y+a.ui.h <= d.iy+d.ih,
				("Overflow at %dx%d, control %d"):format(w,h,i))
			for j = 1, i-1 do
				local b = d.uis[j]
				assert(b.hidden or a.x+a.ui.w <= b.x or b.x+b.ui.w <= a.x or
					a.y+a.ui.h <= b.y or b.y+b.ui.h <= a.y, "Overlapping controls")
			end
		end
	end
	d:toScreen(d.display_x, d.display_y, 1)
end

local function tap(d, b)
	local u = assert(d.ui_by_ui[b])
	local x = d.display_x + u.x + math.floor(b.w/2)
	local y = d.display_y + u.y + math.floor(b.h/2)
	Touch:onMouseHandlerChanged(d.mouse)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, 1000)
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, 1050)
	assert(not game:hasDialog(d))
end

for _, size in ipairs{{450,800},{360,640},{320,240}} do
	local function cycle(d, verify)
		for _, area in ipairs{size, {1200,540}, size} do
			resize(d, unpack(area))
			verify(area[1])
		end
	end
	for _, long in ipairs{false,true} do
		for _, labels in ipairs{{"Enter the tunnels","Leave carefully"},{"是","否"}} do
			reset(1200,540,1,true,"en_US",170)
			local prior, result
			local function done(v) assert(prior == v and result == nil) result = v end
			local function before(v) assert(game.dialogs[1]) prior = v end
			local d = long and Dialog:yesnoLongPopup("Encounter", message, 900, done, labels[1], labels[2], false, true, before)
				or Dialog:yesnoPopup("Encounter", message, done, labels[1], labels[2], false, true, before)
			local no = d.uis[3].ui
			d:setFocus(no)
			cycle(d, function()
				local a, b = d.uis[2], d.uis[3]
				assert(d:getFocus() == no and a.ui.w == no.w and no.w >= util.dp(88))
				assert(math.min(a.ui.h, no.h) >= util.dp(44))
				assert((a.y == b.y and b.x-a.x-a.ui.w >= util.dp(16)) or
					(a.x == b.x and b.y-a.y-a.ui.h >= 8))
			end)
			tap(d, no)
			assert(result == false)
		end
		reset(1200,540,1,true,"en_US",170)
		local d = long and Dialog:simpleLongPopup("Read", message, 900) or Dialog:simplePopup("Read", message)
		cycle(d, function() assert(d.uis[1].ui.scrollbar) end)
		tap(d, d.uis[2].ui)
	end
	reset(1200,540,1,true,"en_US",170)
	local submitted = 0
	local function submit() submitted = submitted + 1 end
	local q = Quantity.new("Count", message, 5, 100, submit, 1)
	game:registerDialog(q)
	local box = q.c_box
	box:setText("37")
	cycle(q, function() assert(q.c_box == box and box.text == "37" and q.c_prompt) end)
	tap(q, q.b_cancel)
	assert(submitted == 0)

	viewport(1200,540)
	local s = Slider.new("Count", message, 5, 1, 100, 1, submit)
	game:registerDialog(s)
	s.c_box.nbox:setText("37")
	cycle(s, function() assert(s.c_box.value == 37) end)
	local editor = Bar.open(s.c_box.nbox)
	editor.c_input:setText("42")
	resize(s, 1200, 540)
	resize(editor, 1200, 540)
	tap(editor, editor.c_done)
	assert(s.c_box.value == 42)
	tap(s, s.b_cancel)
	assert(submitted == 0)

	viewport(1200,540)
	local items = {}
	for i=1,20 do items[i] = {name="Option "..i} end
	local d = Dialog:listPopup("Pick", message, items, 800, 400, function(item) assert(not item) end)
	d.c_list.sel = 15
	cycle(d, function() assert(d.c_list.sel == 15) end)
	tap(d, d.uis[#d.uis].ui)

	viewport(1200,540)
	local bar = Bar.open(box, {title=message})
	local token, input = Bar.getActiveToken(), bar.c_input
	input:setText("12345")
	input.cursor = 3
	bar:setError("Check the number")
	cycle(bar, function(w)
		assert(bar.c_input == input and input.text == "12345" and input.cursor == 3)
		assert(Bar.getActiveToken() == token and bar.error_text)
		assert(w ~= 320 or bar._buttons_stacked)
		assert(w ~= 1200 or not bar._buttons_stacked)
		for _, b in ipairs{bar.c_clear,bar.c_done,bar.c_cancel} do assert(b.h >= util.dp(40)) end
	end)
	tap(bar, bar.c_cancel)
end
for _, pct in ipairs{170, 300} do
	reset(1200,540,1,true,"en_US",pct)
	local d = Dialog:yesnoPopup("Encounter", message, function(v) assert(v == false) end,
		"Enter the perilous ancient tunnels", "进入危险的古老地牢深处")
	resize(d, 360, 640)
	local a, b = d.uis[2], d.uis[3]
	assert(a.x == b.x and b.y-a.y-a.ui.h >= 8)
	assert(a.ui.w == b.ui.w and a.ui.w >= d.iw - 6 and a.ui.h >= util.dp(44))
	tap(d, b.ui)

	viewport(1200,540)
	local bar = Bar.open(Quantity.new("Qty", "", 1, 9, function() end).c_box, {title="Qty"})
	local expected = pct == 170 and 27 or 48
	assert(bar.c_clear.font:height() == expected and bar.c_input.font_mono:height() == expected)
	for _, h in ipairs(pct == 170 and {132,133,134} or {160}) do
		resize(bar, 360, h)
		assert(not bar._buttons_stacked)
	end
	tap(bar, bar.c_cancel)
end

for _, scale in ipairs{1, 1.5} do
	reset(1200,540,scale,true,"en_US",170)
	local d = Dialog:yesnoPopup("Test", message, function(v) assert(v == false) end, "是", "否")
	resize(d, 320, 240)
	assert(d.uis[3].ui.w >= util.dp(88))
	tap(d, d.uis[3].ui)
	viewport(1200,540)
	local bar = Bar.open(Quantity.new("Qty", "", 1, 9, function() end).c_box, {title="Qty"})
	bar:setError("Invalid")
	resize(bar, 320, 120)
	resize(bar, 320, 100)
	resize(bar, 1200, 540)
	assert(bar.error_text == "Invalid")
	tap(bar, bar.c_cancel)
end
reset(1200,540,1,true,"en_US",170)
local parent = Dialog.new("Parent", 600, 300)
game:registerDialog(parent)
local escaped
local popup = Dialog:yesnoPopup("Test", "Proceed?", function(v) escaped = v end, nil, nil, false, "back")
local draws, draw = 0, core.display.drawQuad
core.display.drawQuad = function(x,y,w,h,r,g,b,a)
	if x == 0 and y == 0 and w == game.w and h == game.h and a > 0 and a < 255 then draws = draws + 1 end
end
resize(popup, 320, 240)
assert(draws == 1)
popup.key:triggerVirtual("EXIT")
assert(escaped == "back")
game:unregisterDialog(parent)
popup = Dialog:yesnoPopup("Test", "Proceed?", function(v) assert(v == true) end, nil, nil, true)
resize(popup, 1200, 540)
assert(draws == 1 and not popup:canMobileTapOutsideClose())
tap(popup, popup.uis[2].ui)
core.display.drawQuad = draw
print("Batch 108 popup reflow passed")
