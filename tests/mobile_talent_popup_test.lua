-- Exercise real input, dialog stack and talent coroutines without booting a game.
local reset = assert(loadfile("tests/mobile_dialogs_qol_86_test.lua"))("popup_fixture")
local Dialog = require "engine.ui.Dialog"
local Touch = require "engine.TouchManager"
local Talents = require "engine.interface.ActorTalents"
package.loaded["engine.DebugConsole"] = {}
package.loaded["tween"] = {}
package.loaded["engine.Shader"] = {}
core.display.getModesList = function() return {} end
local Game = require "engine.Game"
local actor = setmetatable({}, {__index=Talents})
local function setup(mobile)
	reset(1920, 864, 2.26, mobile)
	for _, name in ipairs{"registerDialog", "unregisterDialog", "hasDialog"} do game[name] = Game[name] end
end

local rows = {}
for i=1,7 do rows[i] = {name="Choice "..i} end
local function popup(callback, items)
	return Dialog:listPopup("Choices", "Select one", items or rows, 400, 400, callback)
end

local now = 10000
local function gesture(d, cancel)
	d:toScreen(d.display_x, d.display_y, 1)
	local l = d.c_list
	local u = cancel and d.uis[#d.uis] or d.ui_by_ui[l]
	local x, y = d.display_x+u.x+20, d.display_y+u.y
	local function touch(yy, up)
		now = now+40
		Touch:onTouch(d.mouse, 1, x, yy, 0, 0, up and 0 or 1, up, false, 1, now)
	end
	local yy = y+20
	if not cancel then
		touch(y+l.h-10, false)
		now = now+40
		Touch:onTouchMotion(d.mouse, 1, x, y+10, 0, 20-l.h, 1, 1, now)
		now = now+240
		touch(y+10, true)
		assert(game:hasDialog(d) and l.scroll > 0 and l.scroll == l.scrollbar.max)
		yy = y+l.list[4].start_h+40-l.scroll
		assert(yy >= y and yy < y+l.h)
	end
	touch(yy, false)
	touch(yy, true)
	assert(not game:hasDialog(d))
end

local function start(fn)
	local co = coroutine.create(fn)
	assert(coroutine.resume(co))
	return co
end
setup(true)
local first, second, selected, result, cancelled, captured
local calls = 0
local chain = start(function()
	first = popup(function(it)
		calls = calls + 1
		assert(it == rows[4])
		selected = it
		actor:talentDialogReturn(it, false, 7)
	end)
	result = {actor:talentDialog(first)}
	captured = selected
	second = popup(function(...)
		calls = calls + 1
		assert(select("#", ...) == 0)
	end)
	cancelled = {actor:talentDialog(second)}
end)
gesture(first, false)
assert(actor:talentDialogGet() == second)
gesture(second, true)
assert(result[1] == rows[4] and result[2] == false and result[3] == 7,
	"lost row 4, leaked into cancellation: "..tostring(cancelled[1] == rows[4]))
assert(captured == rows[4] and calls == 2 and #cancelled == 0 and coroutine.status(chain) == "dead")

local function key(d, action)
	d.key:triggerVirtual(action)
end
local function stale(d)
	key(d, "ACCEPT")
	key(d, "EXIT")
end
local function done(co)
	assert(coroutine.status(co) == "dead" and not actor:talentDialogGet() and #game.dialogs == 0)
end
done(chain)

-- An explicit close inside the callback must not resume the next wait
-- until both the local assignment and the result publication are complete.
for _,action in ipairs{"ACCEPT", "EXIT"} do
	local d, nextPopup, value, resumed
	local count = 0
	local co = start(function()
		d = popup(function(...)
			count = count + 1
			assert(select("#", ...) == (action == "EXIT" and 0 or 1))
			stale(d)
			game:unregisterDialog(d)
			assert(not resumed and actor:talentDialogGet() == d)
			value = action
			actor:talentDialogReturn(false, action)
		end)
		local ok, which = actor:talentDialog(d)
		resumed = true
		assert(ok == false and which == action and value == action)
		nextPopup = popup(function(...) assert(select("#", ...) == 0) end)
		assert(actor:talentDialog(nextPopup) == nil)
	end)
	key(d, action)
	stale(d)
	assert(count == 1 and actor:talentDialogGet() == nextPopup)
	key(nextPopup, "EXIT")
	done(co)
end

-- An unrelated menu above a waiting popup still closes before its callback.
local d, menu, localResult, observed
local co = start(function()
	d = popup(function(it) localResult = it end)
	assert(actor:talentDialog(d) == nil)
	observed = localResult
end)
for _,action in ipairs{"ACCEPT", "EXIT"} do
	local events = {}
	menu = popup(function(...)
		assert(not game:hasDialog(menu) and actor:talentDialogGet() == d)
		assert(select("#", ...) == (action == "EXIT" and 0 or 1))
		events[#events+1] = "callback"
	end)
	menu.unload = function() events[#events+1] = "unload" end
	stale(d)
	key(menu, action)
	stale(menu)
	assert(table.concat(events, ",") == "unload,callback")
end
d.c_list.sel = nil
key(d, "ACCEPT")
assert(game:hasDialog(d) and not localResult)
d.c_list.sel = 2
key(d, "ACCEPT")
assert(observed == rows[2])
done(co)

-- A custom item can stay open for another selection or dismiss itself.
local item = {name="Custom"}
local attempts = 0
function item.fct(it)
	assert(it == item)
	attempts = attempts + 1
	key(d, "ACCEPT")
	if attempts == 2 then
		actor:talentDialogReturn(it)
		game:unregisterDialog(d)
	end
end
co = start(function()
	d = popup(function() error("unexpected common handler") end, {item})
	assert(actor:talentDialog(d) == item)
end)
key(d, "ACCEPT")
assert(attempts == 1 and game:hasDialog(d))
key(d, "ACCEPT")
stale(d)
assert(attempts == 2)
done(co)

-- VariableList dispatches touch directly to the item, bypassing dialog ACCEPT.
local tapped = {name="Tap twice"}
local taps = 0
function tapped.fct(it, button, event)
	assert(it == tapped and it == d.c_list.list[d.c_list.sel])
	assert(button == "left" and event == "button")
	taps = taps + 1
	if taps == 2 then
		actor:talentDialogReturn(it)
		game:unregisterDialog(d)
	end
end
co = start(function()
	d = popup(function() error("unexpected common handler") end, {rows[1], tapped})
	assert(actor:talentDialog(d) == tapped)
end)
d:toScreen(d.display_x, d.display_y, 1)
local u = d.ui_by_ui[d.c_list]
local x = d.display_x + u.x + 20
local y = d.display_y + u.y + tapped.start_h + math.floor(tapped.fh / 2)
for i=1,2 do
	now = now + 500
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 1, false, false, 1, now)
	now = now + 40
	Touch:onTouch(d.mouse, 1, x, y, 0, 0, 0, true, false, 1, now)
	assert(taps == i)
	if i == 1 then assert(game:hasDialog(d) and actor:talentDialogGet() == d) end
end
done(co)

-- A keyboard item may request normal cancellation while handling ACCEPT.
local exits, accepts = 0, 0
co = start(function()
	d = popup(function(...)
		assert(select("#", ...) == 0)
		exits = exits + 1
		stale(d)
	end, {{name="Close", fct=function()
		accepts = accepts + 1
		if accepts == 1 then key(d, "ACCEPT") end
		key(d, "EXIT")
	end}})
	assert(actor:talentDialog(d) == nil and exits == 1)
end)
key(d, "ACCEPT")
assert(accepts == 1 and exits == 1 and not game:hasDialog(d), "item EXIT did not cancel exactly once")
stale(d)
assert(accepts == 1 and exits == 1)
done(co)

-- External close bypasses both callbacks. Errors must propagate after cleanup.
for _,mode in ipairs{"external", "error", "close-error"} do
	local count = 0
	co = start(function()
		d = popup(function()
			count = count + 1
			if mode == "close-error" then game:unregisterDialog(d) end
			error("popup failed")
		end)
		assert(actor:talentDialog(d) == nil)
	end)
	if mode == "external" then
		game:unregisterDialog(d)
	else
		local ok, err = pcall(key, d, "ACCEPT")
		assert(not ok and tostring(err):find("popup failed", 1, true))
	end
	stale(d)
	assert(count == (mode == "external" and 0 or 1))
	done(co)
end

-- A callback can open another wait before the outer popup is dismissed.
local nested, inner
co = start(function()
	d = popup(function(it)
		actor:talentDialogReturn(it)
		inner = start(function()
			nested = popup(nil)
			assert(actor:talentDialog(nested) == nil)
		end)
	end)
	assert(actor:talentDialog(d) == rows[1])
end)
key(d, "ACCEPT")
stale(d)
assert(coroutine.status(co) == "dead" and actor:talentDialogGet() == nested)
key(nested, "EXIT")
done(inner)

setup(false)
for _,action in ipairs{"ACCEPT", "EXIT"} do
	local count = 0
	d = popup(function(...)
		assert(game:hasDialog(d) and select("#", ...) == (action == "EXIT" and 0 or 1))
		count = count + 1
	end)
	key(d, action)
	assert(count == 1 and not game:hasDialog(d))
end
print("Mobile talent popup ordering: PASS")
