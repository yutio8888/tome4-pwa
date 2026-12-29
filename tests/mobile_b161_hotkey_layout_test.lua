-- Reuse B88's real UI classes and deterministic font/texture fixtures.
local file = assert(io.open("tests/mobile_talents_hotkeys_88_test.lua"))
local src = file:read("*a")
file:close()
local setup = assert(src:match("^(.-)%-%- SECTION 1:"))
local fixture = assert(src:match("(local function makePickerFixture.-\nend)"))
local h = assert(loadstring(setup .. fixture .. "\n" .. [[
return {
	reset=resetGame, actor=makeActor, items=makePickerFixture, picker=MobileHotkeyPicker,
	text=Textzone, rect=uiRect, overlap=rectsOverlap, font=setFontScale,
	resize=function(w, height, scale)
		safe_area.w, safe_area.h, dp_scale = w, height, scale
	end,
}
]], "B88 picker fixtures"))()

local function open(w, height, scale, count, zh, current)
	h.reset(w, height, scale, zh)
	local actor = h.actor(10)
	game.player = actor
	local items = h.items(actor)
	for i = 4, count do
		items[i] = {id="T_EXTRA_" .. i, name="Extra " .. i, kind="talent", category="active"}
	end
	if current then items[1].is_cur_slot, items[current].is_cur_slot = false, true end
	actor.getTalentFullDescription = function(_, t)
		if t.id == "T_SHIELD" then return "Shield" end
		return ("\u{5bf9}\u{5468}\u{56f4}\u{6240}\u{6709}\u{654c}\u{4eba}\u{9020}\u{6210}\u{4f24}\u{5bb3}\u{ff0c}\u{6301}\u{7eed}\u{4e09}\u{4e2a}\u{56de}\u{5408}\u{3002}"):rep(12)
	end
	local events = {}
	local d = h.picker.new{
		player=actor, slot=1, items=items, has_cur=true, cur_kind="talent", cur_id=items[current or 1].id,
		on_bind=function(id, kind) events[#events+1] = kind .. "/" .. id end,
		on_unbind=function() events[#events+1] = "clear" end,
	}
	return d, events
end

local function geometry(d)
	local g, desc = d.c_grid, d.c_desc
	local gap = math.max(4, math.floor(util.dp(6)))
	local legacy = require("engine.ui.Separator").new{dir="vertical", size=desc.h}
	local space = d.iw - legacy.w - 2 * gap
	local old = h.text.new{width=math.max(100, space - math.max(120, math.floor(space * 0.62))), height=desc.h, scrollbar=true, text=desc.text}
	assert(desc.w >= 0.46 * (desc.w + g.w))
	assert(g.tile == math.floor(util.dp(48)))
	local divider
	for _, entry in ipairs(d.uis) do
		if entry.ui.dir == "horizontal" then divider = entry.ui end
	end
	assert(divider and divider.h == desc.h and divider.w < g.tile)
	assert(g.w + divider.w + gap * 2 + desc.w == d.iw)
	print(("iw=%d n=%d grid=%dx%d tile=%d cols=%d desc=%d->%d lines=%d->%d"):format(
		d.iw, #d.items, g.w, g.h, g.tile, g.cols, old.w, desc.w, old.max, desc.max))
	assert(desc.w > old.w and desc.max < old.max)
end

local function bounds(d)
	for i, entry in ipairs(d.uis) do
		local x, y, w, height = h.rect(d, entry.ui)
		assert(x >= 0 and y >= 0 and x+w <= d.iw and y+height <= d.ih)
		for j=1,i-1 do
			assert(not h.overlap(x,y,w,height,h.rect(d,d.uis[j].ui)))
		end
	end
	if d.filter_btns then
		for _, button in pairs(d.filter_btns) do
			assert(button.w >= 44 and button.h >= 35.5 * util.dp(1))
			if d.c_desc then assert(button.font:size(button.text) <= button.force_w) end
		end
	end
end

for _, size in ipairs{{640,360,1},{800,440,1},{1371,617,1.71},{1280,800,1}} do
	local sparse
	for _, n in ipairs{3,72} do
		local dialog = open(size[1], size[2], size[3], n, true)
		geometry(dialog)
		bounds(dialog)
		if sparse then
			assert(dialog.c_grid.cols > sparse)
			assert((dialog.c_grid.scrollbar.max > 0) == (size[1] ~= 1280))
		else
			sparse = dialog.c_grid.cols
			assert(sparse == n and dialog.c_grid.scrollbar.max == 0)
		end
	end
end
local short = open(800,360,1,16,true)
local tall = open(800,520,1,16,true)
assert(short.c_grid.cols > tall.c_grid.cols)
h.font(140)
bounds(open(800,440,1,72,false))
bounds(open(640,360,1,3,true))
h.font(100)

local function tap(widget, x)
	widget.mouse:receiveMouse("left", x or 2, 2, true)
end
local d, events = open(640,360,1,72,false)
bounds(d)
local grid, desc = d.c_grid, d.c_desc
desc:touchScroll(-400)
assert(desc.scrollbar.pos > 0)
tap(grid, grid.tile + grid.gap + 2)
assert(d.selected_idx == 2 and desc.text:find("Shield") and desc.scrollbar.pos == 0)
tap(d.filter_btns.sustained)
assert(d.selected_idx == 1 and not d.user_tapped_idx and #d.items == 1)
d.on_configure = function(id) events[#events+1] = id end
tap(d.b_config)
assert(events[1] == "T_SHIELD")
tap(d.filter_btns.item)
assert(d.b_config.disabled and desc.text:find("shining rod"))
assert(d.c_grid == grid and d.c_desc == desc)
tap(grid)
assert(#events == 1)
tap(grid)
assert(events[2] == "inventory/rod of recall" and #events == 2)
d, events = open(800,440,1,72,true)
tap(d.c_grid)
d.c_grid:touchScroll(-200)
assert(not d.user_tapped_idx and d.c_grid.scrollbar.pos > 0)
tap(d.filter_btns.active)
assert(d.c_grid.scrollbar.pos == 0)
tap(d.b_bind)
assert(events[1] == "talent/T_FLAME")
d, events = open(320,240,1,3,true)
assert(not d.c_desc and d.b_details and d.c_narrow_hdr)
bounds(d)
local Dialog = require "engine.ui.Dialog"
local previous, details = Dialog.simpleLongPopup
Dialog.simpleLongPopup = function(_, title, text) details = text end
tap(d.b_details)
Dialog.simpleLongPopup = previous
assert(details:find("\u{5bf9}\u{5468}\u{56f4}\u{6240}\u{6709}\u{654c}\u{4eba}\u{9020}\u{6210}\u{4f24}\u{5bb3}", 1, true) and #events == 0)
tap(d.b_unbind)
assert(events[1] == "clear")

-- 84% of safe width minus Dialog's ten pixels of insets.
for _, w in ipairs{559,560} do
	d = open(w,320,1,3,true)
	assert(d.iw == (w == 559 and 459 or 460))
	assert((d.c_desc ~= nil) == (w == 560))
	bounds(d)
end
d = open(1024,520,1,72,true)
tap(d.c_grid, d.c_grid.tile + d.c_grid.gap + 2)
h.resize(1024,520,1.25)
d:reclampToSafeArea()
assert(d.c_grid.tile == 60 and d.selected_idx == 2 and not d.user_tapped_idx)
bounds(d)
h.resize(360,260,1)
d:reclampToSafeArea()
assert(d.b_details and not d.c_desc and d.selected_idx == 2)
bounds(d)
h.resize(1024,520,1)
d:reclampToSafeArea()
assert(not d.b_details and d.c_desc.text:find("Shield") and d.selected_idx == 2)
bounds(d)
-- The dark skin uses two 48-pixel end caps. Exercise the actual Separator
-- with a shorter viewport and then vary the caps without changing the body.
local Separator = require "engine.ui.Separator"
local texture, cap = Separator.getUITexture, 48
Separator.getUITexture = function(self, path)
	local image = texture(self, path)
	if path == "ui/border_vert_top.png" or path == "ui/border_vert_bottom.png" then image.h = cap end
	return image
end
local function divider(dialog)
	for _, entry in ipairs(dialog.uis) do
		if entry.ui.dir == "horizontal" then return entry.ui end
	end
end
d = open(640,360,1,72,true)
h.resize(640,156,1)
d:reclampToSafeArea()
local body = d.c_desc.h
assert(body > 32 and body < 96, body)
assert(not divider(d), "negative separator middle height: " .. (body - 2 * cap))
assert(d.c_grid.w + d.c_desc.w + 12 == d.iw)
bounds(d)
cap = 16
h.resize(641,156,1)
d:reclampToSafeArea()
assert(divider(d).h == body)
Separator.getUITexture = texture

local function selection(dialog, index)
	local g = dialog.c_grid
	assert(dialog.selected_idx == index and g.selected_idx == index)
	local step = g.tile + g.gap
	local x = (index - 1) % g.cols * step
	local y = math.floor((index - 1) / g.cols) * step - g.scrollbar.pos
	assert(g.scrollbar.pos >= 0 and g.scrollbar.pos <= g.scrollbar.max)
	assert(math.min(g.h, y + g.tile) - math.max(0, y) == math.min(g.h, g.tile),
		("selected tile y=%d outside height=%d"):format(y, g.h))
	return x + 2, math.max(0, y) + 2
end

d, events = open(800,440,1,72,true)
local g = d.c_grid
g:touchScroll(-10000)
local step = g.tile + g.gap
g.mouse:receiveMouse("left", 71 % g.cols * step + 2, math.floor(71 / g.cols) * step - g.scrollbar.pos + 2, true)
assert(d.user_tapped_idx == 72)
h.resize(640,360,1.25)
d:reclampToSafeArea()
local x, y = selection(d, 72)
assert(not d.user_tapped_idx and #events == 0)
d.c_grid.mouse:receiveMouse("left", x, y, true)
assert(d.user_tapped_idx == 72 and #events == 0)
d.c_grid.mouse:receiveMouse("left", x, y, true)
assert(#events == 1 and events[1] == "talent/T_EXTRA_72")

d = open(640,360,1,72,true,72)
selection(d, 72)
tap(d.filter_btns.active)
selection(d, 70)
tap(d.filter_btns.all)
selection(d, 72)
h.resize(640,114,1)
d:reclampToSafeArea()
assert(d.c_grid.h < d.c_grid.tile)
selection(d, 72)
print("B161 hotkey layout: PASS")
