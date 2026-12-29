-- Exercise the real virtual joystick zones, repeat clock and both mobile settings writers.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;" .. package.path
local now, saved, count, last = 0, {}, 0
local function identity(v) return v end
_G._t = identity
string.toTString = identity
string.tformat = string.format
_G.core = {
	game = {getTime=function() return now end},
	display = {size=function() return 1440, 720 end},
}
_G.util = {
	isMobileUI=function() return true end,
	isZhHans=function() return config.settings.locale == "zh_hans" end,
	dp=identity, sp=identity,
	bound=function(v, lo, hi) return math.max(lo, math.min(v, hi)) end,
}
_G.profile = {mod={}}
for _, value in ipairs{false, 0, 1, 2, 3, 5} do
	_G.config = {settings={tome={smooth_move=value or nil}}}
	dofile("game/modules/tome/settings.lua")
	assert(config.settings.tome.smooth_move == (value or 1))
end

package.loaded["engine.class"] = true
_G.class = {make=function(m) m.__index = m end, inherit=function() return function(m) m.__index = m end end}
for _, name in ipairs{
	"engine.ui.Base", "mod.class.uiset.Minimalist", "engine.HotkeysIconsDisplay", "engine.Map",
	"engine.ui.TreeList", "engine.ui.Separator", "engine.dialogs.GetQuantity", "engine.dialogs.GetQuantitySlider",
	"engine.ui.Tabs", "mod.dialogs.GraphicMode", "engine.FontPackage", "engine.TouchManager",
} do package.loaded[name] = {} end
package.loaded["engine.ui.Dialog"] = {yesnoPopup=function(_, _, _, cb) cb(true) end}
package.loaded["engine.ui.Textzone"] = {new=identity}
local Mouse = require "engine.Mouse"
local Mobile = require "class.uiset.Mobile"
local Options = require "dialogs.GameOptions"
local mouse = setmetatable({}, Mouse)
mouse:init()
local function dispatch(_, action) count, last = count + 1, action end
local player = {life=100, max_life=100}
_G.game = {
	mouse=mouse, dialogs={}, player=player, key={triggerVirtual=dispatch}, targetmode_key={triggerVirtual=dispatch},
	saveSettings=function(_, name, data) saved[name] = data return true end,
}
local s = config.settings
local function checkSaved(ms)
	local env = {}
	setfenv(assert(loadstring(saved.mobile_settings)), env)()
	assert(env.mobile_joystick_repeat_ms == ms)
end
for _, locale in ipairs{"en_US", "zh_hans"} do
	s.locale = locale
	local zh = locale == "zh_hans"
	local dlg = setmetatable({c_desc={w=300,h=200}, c_list={drawItem=function() end}, switchTo=function() end}, Options)
	dlg:generateListMobile()
	local items = {}
	for _, it in ipairs(dlg.list) do items[it.id] = it end
	assert(not items.mobile_joystick_repeat_ms)
	local move = items.mobile_move_control
	local row
	function dlg.c_list:setList(list)
		for i, item in ipairs(list) do
			if item == move then row = list[i+1] end
		end
	end
	move.fct(move)
	assert(row.id == "mobile_joystick_repeat_ms" and row.zone.scrollbar == true)
	local size, original = #dlg.list, row
	-- An external settings change can leave the speed row visible in D-pad mode.
	s.mobile_move_control = "dpad"
	move.fct(move)
	assert(row == original and #dlg.list == size)
	move.fct(move)
	assert(row.id ~= "mobile_joystick_repeat_ms")
	move.fct(move)
	assert(row.name:find(zh and "摇杆连步速度" or "Joystick Repeat Speed", 1, true))
	s.mobile_joystick_repeat_ms = "95"
	assert(row.status() == (zh and "标准（145 毫秒）" or "Normal (145 ms)"))
	for _, preset in ipairs{{110,"Fast","快速"}, {95,"Turbo","极速"}, {145,"Normal","标准"}, {110,"Fast","快速"}} do
		row.fct(row)
		assert(row.status():find(preset[zh and 3 or 2], 1, true))
		assert(s.mobile_joystick_repeat_ms == preset[1])
		checkSaved(preset[1])
		s.mobile_map_tap_mode_migrated_v2 = nil
		assert(Mobile.migrateMapTapModeOnce())
		checkSaved(preset[1])
	end
	items.mobile_reset_defaults.fct()
	assert(s.mobile_joystick_repeat_ms == 145)
	checkSaved(145)
end

s.mobile_move_control = "joystick"
local ui = setmetatable({_mobile_zone_names={}, _btn_pressed={}, _btn_held={}}, Mobile)
ui.layout = Mobile.computeLayout({x=0,y=0,w=1440,h=720})
ui:syncMobileZones(mouse, true)
local z = assert(mouse:getZone("mobile_joystick"))
local dp = ui.layout.dpad
local x, y = dp.x + dp.w/2, dp.y + dp.h/2
local function press(at)
	now, count = at or 0, 0
	z.on_press(true, x + dp.w*0.4, y, nil, 1)
	assert(count == 1 and last == "MOVE_RIGHT")
end
local function tick(t)
	now = t
	return ui:_updateJoystickRepeat(t)
end
local function release()
	z.on_press(false, x + dp.w*0.4, y, nil, 1)
	local before = count
	assert(not tick(now + 5000) and count == before)
end

for _, bad in ipairs{false, "95", {}, 0, -1, 96, 9999, 0/0, math.huge} do
	s.mobile_joystick_repeat_ms = bad
	press()
	assert(tick(260) and not tick(404) and tick(405))
	release()
	s.mobile_map_tap_mode_migrated_v2 = nil
	assert(Mobile.migrateMapTapModeOnce())
	checkSaved(145)
end

local expected = {
	[145]={6, 6.67, 6.67, 6.67},
	[110]={7.5, 8.57, 9, 8.57},
	[95]={10, 10, 10, 10},
}
for _, ms in ipairs{145, 110, 95} do
	s.mobile_joystick_repeat_ms = ms
	for i, hz in ipairs{30, 60, 90, 120} do
		press()
		local first, previous
		for frame = 1, hz * 60 do
			local t = math.floor(frame * 1000 / hz)
			local before = count
			local due = t >= (previous and previous + ms or 260)
			assert(tick(t) == due and count == before + (due and 1 or 0))
			if due then first, previous = first or t, t end
		end
		local rate = (count - 2) * 1000 / (previous - first)
		assert(math.abs(rate - expected[ms][i]) < 0.01)
		print(("%d ms at %d Hz: %.2f dispatches/s"):format(ms, hz, rate))
		release()
	end

	press()
	assert(not tick(259) and tick(260) and count == 2)
	assert(tick(5000) and not tick(5000) and count == 3)
	assert(not tick(5000 + ms - 1) and tick(5000 + ms))
	game._tick_time_sliced = true
	assert(not tick(6000) and count == 4)
	game._tick_time_sliced = nil
	assert(not tick(6000 + ms - 1) and tick(6000 + ms))
	release()

	for _, phase in ipairs{"end", "cancel"} do
		press()
		now = 100
		z.on_press(false, x, y, nil, 1)
		z.on_touch_drag(x + dp.w*0.4, y, 0, 0, "start", nil, nil, 1)
		assert(count == 1)
		z.on_touch_drag(x, y + dp.h*0.4, 0, 0, "move", nil, nil, 1)
		assert(count == 2 and last == "MOVE_DOWN")
		assert(not tick(279) and tick(280) and count == 3)
		z.on_touch_drag(x, y, 0, 0, phase, nil, nil, 1)
		assert(not tick(5000) and count == 3)
	end

	for _, field in ipairs{"dead", "running", "resting"} do
		press()
		player[field] = true
		assert(not tick(260) and count == 1, field)
		player[field] = nil
		release()
	end
	press()
	game.dialogs[1] = {}
	assert(not tick(260) and count == 1)
	game.dialogs[1] = nil
	release()

	press()
	local key = game.key
	game.key, game.target = game.targetmode_key, {}
	assert(not tick(260) and count == 1)
	game.key, game.target = key, nil
	release()

	press()
	key.disable_until = 500
	assert(not tick(260) and not tick(501) and count == 1)
	key.disable_until = nil
	release()

	press()
	ui:updateLowHpGuard(player, 0)
	player.life = 30
	assert(ui:updateLowHpGuard(player, 260))
	assert(not tick(260) and count == 1)
	z.on_press(false, x, y, nil, 1)
	press(300)
	assert(ui:isLowHpGuardFlashActive(now, player))
	for t = 300, 1759 do
		assert(not tick(t) and count == 1)
	end
	assert(not ui:isLowHpGuardFlashActive(1760, player))
	assert(tick(1760) and not tick(1760) and count == 2)
	assert(not tick(1760 + ms - 1) and tick(1760 + ms) and count == 3)
	release()
	press(now)
	local start = now
	assert(not tick(start + 259) and tick(start + 260) and count == 2)
	release()
	player.life = 100
	ui:resetLowHpGuard()
end
