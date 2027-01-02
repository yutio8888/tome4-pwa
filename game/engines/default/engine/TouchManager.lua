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

--- Pure-Lua global touch state machine singleton.
-- Handles per-finger capture ownership, strict CANCELLED/CONSUMED terminal states,
-- fixed-target passthrough drag with cancellation propagation, generation-guarded
-- synthesized input, widget-level touch_scroll with dt-based exponential inertia,
-- independent multi-finger captures, same-device pinch-zoom lifecycle, and the
-- core.mouse.get() compatibility shim.
-- @module engine.TouchManager

local TouchManager = {
	long_press_ms = 380,
	tap_max_ms = 380,
	inertia_decay = 6.0, -- 1/s
	inertia_min_velocity = 10.0, -- logical px/s
	inertia_stale_ms = 120,
	max_dt = 0.1, -- seconds

	fingers = {},
	inertia = {},
	pinch = nil,
	last_update_t = nil,

	using_touch = false,
	cursor_x = 0,
	cursor_y = 0,
	cursor_buttons = 0,
	_synth_depth = 0,
	_synthesizing = false,
	_gen = 0,
	_current_mouse = nil,
	_mouse_shim_installed = false,
	_mobile_input_ready = false,
	_mobile_input_failed_logged = false,
	_orig_mouse_get = nil,
	_clock = nil,
}

local function isMobile()
	return util and util.isMobileUI and util.isMobileUI() or false
end

local function fingerKey(touchId, fingerId)
	return tostring(touchId or 0) .. ":" .. tostring(fingerId)
end

local function hypot(dx, dy)
	return math.sqrt(dx * dx + dy * dy)
end

local function snapshotKeys(tbl)
	local keys = {}
	for k in pairs(tbl) do
		keys[#keys + 1] = k
	end
	return keys
end

local function toLocalCoords(target, gx, gy)
	if target and type(target.to_local) == "function" then
		return target.to_local(gx, gy)
	end
	return gx, gy
end

--- Inject a clock function returning monotonic milliseconds (for unit tests).
function TouchManager:setClock(fn)
	self._clock = fn
end

--- Returns current monotonic time in milliseconds.
function TouchManager:now()
	if self._clock then return self._clock() end
	if type(core) == "table" and type(core.game) == "table" and core.game.getTime then
		return core.game.getTime()
	end
	return 0
end

--- Returns touch slop threshold in logical pixels (>= 8).
function TouchManager:getSlop()
	local dp8 = (util and util.dp) and util.dp(8) or 8
	return math.max(8, dp8)
end

--- Returns true while inside any (possibly nested) synthesized mouse dispatch.
function TouchManager:isSynthesizing()
	return (self._synth_depth or 0) > 0
end

--- Track current active Mouse handler (called from Mouse:setCurrent).
function TouchManager:onMouseHandlerChanged(mouse)
	self._current_mouse = mouse
end

function TouchManager:_isCurrentMouse(mouse)
	if not mouse then return false end
	if self._current_mouse ~= nil and self._current_mouse ~= mouse then
		return false
	end
	return true
end

--- Reset all transient state (primarily for unit tests).
function TouchManager:reset()
	self.fingers = {}
	self.inertia = {}
	self.pinch = nil
	self.last_update_t = nil
	self.using_touch = false
	self.cursor_x = 0
	self.cursor_y = 0
	self.cursor_buttons = 0
	self._synth_depth = 0
	self._synthesizing = false
	self._gen = self._gen + 1
	self._current_mouse = nil
	self._mobile_input_ready = false
	self._mobile_input_failed_logged = false
	self._clock = nil
end

--- Install core.mouse.get() wrapper returning virtual touch cursor when last input was touch.
function TouchManager:installMouseShim()
	if self._mouse_shim_installed then return end
	if type(core) ~= "table" or type(core.mouse) ~= "table" or type(core.mouse.get) ~= "function" then
		return
	end
	local orig_get = core.mouse.get
	self._orig_mouse_get = orig_get
	self._mouse_shim_installed = true
	core.mouse.get = function()
		if isMobile() and self.using_touch then
			return self.cursor_x, self.cursor_y, self.cursor_buttons
		end
		return orig_get()
	end
end

--- Restore original core.mouse.get() (primarily for unit tests).
function TouchManager:uninstallMouseShim()
	if not self._mouse_shim_installed then return end
	if type(core) == "table" and type(core.mouse) == "table" and self._orig_mouse_get then
		core.mouse.get = self._orig_mouse_get
	end
	self._orig_mouse_get = nil
	self._mouse_shim_installed = false
end

--- One-time setup when running in mobile UI mode: disable SDL touch-to-mouse synthesis and install shim.
-- Only marks _mobile_input_ready = true when SDL confirms synthesis is disabled (avoids duplicate clicks).
function TouchManager:ensureMobileInput()
	if self._mobile_input_ready then return true end
	if not isMobile() then return false end
	if type(core) ~= "table" or type(core.mouse) ~= "table" then return false end
	if type(core.mouse.setTouchMouseEvents) ~= "function" then
		if not self._mobile_input_failed_logged then
			self._mobile_input_failed_logged = true
			print("[TOUCH] WARNING: core.mouse.setTouchMouseEvents missing; keeping TouchManager disabled to avoid duplicate input")
		end
		return false
	end
	local ok = core.mouse.setTouchMouseEvents(false)
	if ok ~= true then
		if not self._mobile_input_failed_logged then
			self._mobile_input_failed_logged = true
			print("[TOUCH] WARNING: setTouchMouseEvents(false) returned " .. tostring(ok) .. "; keeping TouchManager disabled to avoid duplicate input")
		end
		return false
	end
	print("[TOUCH] mobile input active; setTouchMouseEvents(false) -> true")
	self:installMouseShim()
	self._mobile_input_ready = true
	self._mobile_input_failed_logged = false
	return true
end

--- Called when a genuine (non-synthesized) physical mouse event is observed.
function TouchManager:onPhysicalMouse(x, y)
	if self:isSynthesizing() then return end
	self.using_touch = false
	if type(x) == "number" then self.cursor_x = x end
	if type(y) == "number" then self.cursor_y = y end
end

--- Returns number of currently tracked fingers.
function TouchManager:getActiveCount()
	local n = 0
	for _ in pairs(self.fingers) do n = n + 1 end
	return n
end

--- Returns true if any inertia scroll is active.
function TouchManager:hasInertia()
	return next(self.inertia) ~= nil
end

--- Returns true if pinch gesture is currently active or waiting for all fingers to lift.
function TouchManager:isPinching()
	return self.pinch ~= nil
end

--- Hit-test top-most active zone on a Mouse handler.
function TouchManager:_hitTestZone(mouse, x, y)
	if not mouse or not mouse.areas then return nil end
	for i = 1, #mouse.areas do
		local m = mouse.areas[i]
		if x >= m.x1 and x < m.x2 and y >= m.y1 and y < m.y2 then
			if not m.is_active or m.is_active() then
				return m
			end
		end
	end
	return nil
end

--- Resolve capture target descriptor for a point (x, y) on a Mouse handler.
function TouchManager:_resolveTarget(mouse, x, y)
	local zone = self:_hitTestZone(mouse, x, y)
	if not zone then
		return {
			zone = nil,
			mouse = mouse,
			capture_key = mouse or "default",
		}
	end
	if type(zone.touch_resolver) == "function" then
		local resolved = zone.touch_resolver(x, y)
		if resolved then
			if not resolved.capture_key then
				resolved.capture_key = resolved.zone or resolved.widget or zone
			end
			if not resolved.mouse then
				resolved.mouse = (resolved.widget and resolved.widget.mouse) or mouse
			end
			resolved.root_zone = zone
			return resolved
		end
	end
	local w = zone.widget
	local ts = zone.touch_scroll
	if type(ts) ~= "function" and w then
		if type(w.touch_scroll) == "function" then
			ts = w.touch_scroll
		elseif type(w.touchScroll) == "function" then
			ts = function(dy, dx) return w:touchScroll(dy, dx) end
		end
	end
	local allow_down = zone.allow_down
	if allow_down == nil then
		if w and w.mouse then
			allow_down = w.mouse.allow_down and true or false
		elseif mouse then
			allow_down = mouse.allow_down and true or false
		else
			allow_down = false
		end
	end
	return {
		zone = zone,
		root_zone = zone,
		widget = w,
		mouse = mouse,
		capture_key = zone.capture_key or zone,
		touch_scroll = (type(ts) == "function") and ts or nil,
		on_long_press = zone.on_long_press or (w and w.on_long_press) or nil,
		on_press = zone.on_press or (w and w.on_press) or nil,
		pinchable = zone.pinchable or (type(zone.on_pinch) == "function") or (w and (w.pinchable or type(w.on_pinch) == "function")) or false,
		on_pinch = zone.on_pinch or (w and w.on_pinch) or nil,
		on_touch_drag = zone.on_touch_drag or (w and w.on_touch_drag) or nil,
		touch_drag = zone.touch_drag or (w and w.touch_drag) or false,
		hold_no_long_press = (zone.hold_no_long_press == true) or (w and w.hold_no_long_press == true) or false,
		wheel_scroll_fallback = (zone.wheel_scroll_fallback == true) or (w and w.wheel_scroll_fallback == true) or false,
		no_wheel_fallback = (zone.no_wheel_fallback == true) or (w and w.no_wheel_fallback == true) or false,
		allow_down = allow_down,
	}
end

function TouchManager:_resolveWheelFallbackZone(target, sx, sy)
	if not target then return nil, nil end
	if target.no_wheel_fallback then return nil, nil end
	if target.touch_scroll or type(target.on_touch_drag) == "function" or target.touch_drag or target.allow_down then
		return nil, nil
	end
	local wheel_mouse = target.mouse or (target.widget and target.widget.mouse)
	local zone = target.zone
	-- Real Dialog:findTouchTarget() returns { widget, mouse, to_local, ... } without target.zone (M40).
	if not zone and wheel_mouse and type(wheel_mouse.areas) == "table" then
		local lx, ly = toLocalCoords(target, sx or 0, sy or 0)
		for i = 1, #wheel_mouse.areas do
			local m = wheel_mouse.areas[i]
			if m and type(m.fct) == "function"
					and (not m.is_active or m.is_active())
					and (not m.mode or m.mode.button)
					and lx >= m.x1 and lx < m.x2 and ly >= m.y1 and ly < m.y2 then
				zone = m
				break
			end
		end
	end
	if not zone or type(zone.fct) ~= "function" then return nil, nil end
	if zone.is_active and not zone.is_active() then return nil, nil end
	if zone.no_wheel_fallback or zone.touch_scroll or type(zone.on_touch_drag) == "function"
			or zone.touch_drag or zone.allow_down then
		return nil, nil
	end
	if zone.name == "dialog_bg" or zone.name == "dialog_frame" or zone.name == "playmap" then
		return nil, nil
	end

	if target.wheel_scroll_fallback or zone.wheel_scroll_fallback then
		return wheel_mouse, zone
	end

	-- Automatic fallback only inside an active dialog and on a large non-button area
	if not (type(game) == "table" and type(game.dialogs) == "table" and #game.dialogs > 0) then
		return nil, nil
	end
	local dp80 = (util and util.dp) and util.dp(80) or 80
	local min_h = math.max(64, math.floor(dp80 + 0.5))
	local zh = (type(zone.y2) == "number" and type(zone.y1) == "number") and (zone.y2 - zone.y1) or zone.h
	if type(zh) == "number" and zh >= min_h then
		return wheel_mouse, zone
	end
	return nil, nil
end

function TouchManager:_dispatchWheelFallback(f, x, y)
	local target = f and f.target
	local zone = f and f.wheel_zone
	local wheel_mouse = f and f.wheel_mouse
	if not zone or type(zone.fct) ~= "function" then return end
	local dp24 = (util and util.dp) and util.dp(24) or 24
	local step_px = math.max(18, math.floor(dp24 + 0.5))
	local gen = self._gen
	local max_steps = 16
	local steps = 0
	while steps < max_steps and math.abs(f.wheel_accum or 0) >= step_px do
		-- N291: Re-check zone and mouse activity before every wheel step.
		if (wheel_mouse and wheel_mouse.is_active and not wheel_mouse.is_active())
				or (zone.is_active and not zone.is_active()) then
			f.wheel_scroll_mode = false
			f.wheel_accum = 0
			break
		end
		local btn
		if f.wheel_accum < 0 then
			btn = "wheeldown"
			f.wheel_accum = f.wheel_accum + step_px
		else
			btn = "wheelup"
			f.wheel_accum = f.wheel_accum - step_px
		end
		steps = steps + 1
		local lx, ly = toLocalCoords(target, x, y)
		self:_emitSynthesized(function()
			if wheel_mouse and type(wheel_mouse.dispatchToZone) == "function" then
				wheel_mouse:dispatchToZone(zone, btn, lx, ly, nil, nil, "button")
			else
				local scale = zone.scale or 1
				local zx = zone.x1 or zone.x or 0
				local zy = zone.y1 or zone.y or 0
				zone.fct(btn, lx, ly, nil, nil, (lx - zx) / scale, (ly - zy) / scale, "button")
			end
		end)
		if self._gen ~= gen then
			break
		end
	end
end

function TouchManager:_emitSynthesized(fn, on_error)
	self._synth_depth = (self._synth_depth or 0) + 1
	self._synthesizing = true
	local ok, err = xpcall(fn, debug.traceback)
	self._synth_depth = math.max(0, (self._synth_depth or 1) - 1)
	self._synthesizing = self._synth_depth > 0
	if not ok then
		self.cursor_buttons = 0
		if on_error then on_error(err) end
		error(err, 0)
	end
end

--- Clear pressed state on Mouse/captured zone/widget without firing click/onUse.
function TouchManager:_cancelTarget(root_mouse, target, gx, gy, captured_mouse, captured_zone)
	if captured_mouse == nil and target then
		captured_mouse = target.mouse or (target.widget and target.widget.mouse)
	end
	if captured_zone == nil and target then
		captured_zone = target.zone
	end
	local lx, ly = toLocalCoords(target, gx or 0, gy or 0)
	local notified_widget = false
	if captured_mouse and captured_mouse ~= root_mouse then
		if captured_mouse.cancelTouchCapture then
			captured_mouse:cancelTouchCapture(captured_zone, lx, ly)
			if captured_zone and target and captured_zone.widget == target.widget and target.widget then
				notified_widget = true
			end
		elseif captured_mouse.status then
			captured_mouse.status["left"] = false
		end
	end
	if root_mouse then
		local rzone = (captured_mouse == root_mouse and captured_zone) or (target and target.zone)
		if root_mouse.cancelTouchCapture then
			root_mouse:cancelTouchCapture(rzone, gx or 0, gy or 0)
			if rzone and target and rzone.widget == target.widget and target.widget then
				notified_widget = true
			end
		elseif root_mouse.status then
			root_mouse.status["left"] = false
		end
	end
	if target and target.widget and target.widget.mouse and
			target.widget.mouse ~= captured_mouse and target.widget.mouse ~= root_mouse then
		local wm = target.widget.mouse
		if wm.cancelTouchCapture then
			wm:cancelTouchCapture(nil, lx, ly)
		elseif wm.status then
			wm.status["left"] = false
		end
	end
	if not notified_widget and target and target.widget and type(target.widget.onTouchCancel) == "function" then
		target.widget:onTouchCancel(lx, ly)
	end
end

function TouchManager:_cancelFingerPassthrough(f, gx, gy)
	if not f or not f.passthrough_down then return end
	f.passthrough_down = false
	local root_mouse = f.mouse
	local target = f.target
	local cap_mouse = f.captured_mouse
	local cap_zone = f.captured_zone
	f.captured_zone = nil
	f.captured_mouse = nil
	self.cursor_buttons = 0
	self:_cancelTarget(root_mouse, target, gx or f.x, gy or f.y, cap_mouse, cap_zone)
end

local function isHoldNoLongPress(target)
	if not target then return false end
	if target.hold_no_long_press == true then return true end
	if target.zone and target.zone.hold_no_long_press == true then return true end
	if target.widget and target.widget.hold_no_long_press == true then return true end
	return false
end

--- Synthesize a hover-only preview (single motion event, no click) for dialog widgets on long-press.
function TouchManager:_emitHoverPreview(mouse, x, y, target)
	if not mouse or not target then return end
	if not (target.widget and (target.widget.can_focus or target.widget.can_focus_mouse)) then return end
	if not self:_isCurrentMouse(mouse) then return end
	local gen = self._gen
	self.using_touch = true
	self.cursor_x = x
	self.cursor_y = y
	self:_emitSynthesized(function()
		if gen ~= self._gen or not self:_isCurrentMouse(mouse) then return end
		self.cursor_buttons = 0
		if mouse.receiveMouseMotion then
			mouse:receiveMouseMotion("none", x, y, 0, 0)
		end
	end)
	if util and util.haptic then util.haptic(0) end
end

-- Disarm same-tile confirmation independently of any zone callbacks.
local function clearTargetingTap()
	local ui = game and game.uiset
	if ui and ui.supports_mobile_target_confirmation and ui.clearTargetingLastTapTile
		and game.targetmode_key and game.key == game.targetmode_key then
		ui:clearTargetingLastTapTile()
		return true
	end
end

function TouchManager:_emitLongPress(mouse, x, y, target)
	if target and type(target.on_long_press) == "function" then
		target.on_long_press(x, y, target.zone or target.widget)
	elseif target and target.widget ~= nil and mouse then
		self:_emitHoverPreview(mouse, x, y, target)
	end
end

-- Keep the widget capture key for scrolling and inertia. Only a tap must
-- also match the pressed row, including the object behind a reused row.
local function choiceAt(target, x, y)
	local w = target.widget or (target.zone and target.zone.choice_list)
	if not (w and w.touchChoiceAt) then return end
	if not target.to_local and not target.zone then return end -- custom action resolver
	local index, row = w:touchChoiceAt(toLocalCoords(target, x, y))
	return {widget=w, list=w.list, count=#w.list, index=index, row=row,
		object=row and row.object, action=row and row.action, callback=row and row.fct}
end

local function disarmChoice(choice)
	if choice then choice.widget.prevclick, choice.widget.prevclick_item = nil, nil end
end

local function matchesChoice(choice, target, x, y)
	if not choice then return true end
	local w = choice.widget
	local hit = choiceAt(target, x, y)
	if hit and hit.widget == w and hit.list == choice.list and hit.index == choice.index
		and hit.count == choice.count and hit.row and hit.row == choice.row
		and hit.object == choice.object and hit.action == choice.action and hit.callback == choice.callback then
		return true
	end
	disarmChoice(choice)
	return false
end

--- Synthesize a TAP as motion -> left down -> left up with per-step generation & handler guards.
function TouchManager:_emitTap(mouse, x, y, target, choice)
	if not mouse then return end
	if not self:_isCurrentMouse(mouse) then return end
	local gen = self._gen
	local down_sent = false
	self.using_touch = true
	self.cursor_x = x
	self.cursor_y = y
	self:_emitSynthesized(function()
		if gen ~= self._gen or not self:_isCurrentMouse(mouse) then return end
		self.cursor_buttons = 0
		if mouse.receiveMouseMotion then
			mouse:receiveMouseMotion("none", x, y, 0, 0)
		end
		if gen ~= self._gen or not self:_isCurrentMouse(mouse) then return end
		-- Preview callbacks can rebuild or move a list during synthesized input.
		if choice and not matchesChoice(choice, self:_resolveTarget(mouse, x, y), x, y) then return end
		self.cursor_buttons = 1
		down_sent = true
		if mouse.receiveMouse then
			mouse:receiveMouse("left", x, y, false)
		end
		if gen ~= self._gen or not self:_isCurrentMouse(mouse)
			or (choice and not matchesChoice(choice, self:_resolveTarget(mouse, x, y), x, y)) then
			down_sent = false
			self.cursor_buttons = 0
			self:_cancelTarget(mouse, target, x, y)
			return
		end
		self.cursor_buttons = 0
		down_sent = false
		if mouse.receiveMouse then
			mouse:receiveMouse("left", x, y, true)
		end
	end, function()
		if down_sent then
			down_sent = false
			self:_cancelTarget(mouse, target, x, y)
		end
	end)
end

--- Begin passthrough drag pinned strictly to the captured widget/zone (no cross-widget re-hit-testing).
function TouchManager:_startPassthroughDrag(f, x, y, total_dx, total_dy)
	local root_mouse = f.mouse
	local target = f.target
	if not root_mouse or not target then return end
	if not self:_isCurrentMouse(root_mouse) then return end

	local cap_mouse = target.mouse or root_mouse
	local cap_zone = target.zone
	local sx, sy = f.start_x, f.start_y
	local lsx, lsy = toLocalCoords(target, sx, sy)
	local lx, ly = toLocalCoords(target, x, y)
	local gen = self._gen

	f.captured_mouse = cap_mouse
	f.captured_zone = cap_zone

	self:_emitSynthesized(function()
		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then return end
		self.cursor_x, self.cursor_y = sx, sy
		self.cursor_buttons = 0

		if target.owner and type(target.owner.setFocus) == "function" and target.ui_index then
			target.owner:setFocus(target.ui_index, "mouse")
		end
		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then return end

		if cap_zone and cap_mouse.dispatchToZone then
			cap_mouse:dispatchToZone(cap_zone, "none", lsx, lsy, 0, 0, "motion")
		elseif cap_mouse.receiveMouseMotion then
			cap_mouse:receiveMouseMotion("none", lsx, lsy, 0, 0)
		end
		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then return end

		self.cursor_buttons = 1
		f.passthrough_down = true
		if root_mouse ~= cap_mouse and root_mouse.status then
			root_mouse.status["left"] = true
		end

		local down_accepted = false
		if cap_zone and cap_mouse.dispatchToZone then
			local r = cap_mouse:dispatchToZone(cap_zone, "left", lsx, lsy, 0, 0, "button-down")
			if r ~= false then
				down_accepted = true
			elseif cap_mouse.dispatchFirstMatching then
				local accepted = cap_mouse:dispatchFirstMatching("left", lsx, lsy, 0, 0, "button-down")
				if accepted then
					cap_zone = accepted
					f.captured_zone = accepted
					if f.target then f.target.zone = accepted end
					down_accepted = true
				end
			end
		elseif cap_mouse.dispatchFirstMatching then
			local accepted = cap_mouse:dispatchFirstMatching("left", lsx, lsy, 0, 0, "button-down")
			if accepted then
				cap_zone = accepted
				f.captured_zone = accepted
				down_accepted = true
			end
		elseif cap_mouse.receiveMouse then
			cap_mouse:receiveMouse("left", lsx, lsy, false)
			down_accepted = true
		end
		if not down_accepted then
			self:_cancelFingerPassthrough(f, sx, sy)
			f.state = "CANCELLED"
			return
		end

		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then
			self:_cancelFingerPassthrough(f, sx, sy)
			return
		end

		self.cursor_x, self.cursor_y = x, y
		if cap_zone and cap_mouse.dispatchToZone then
			local r = cap_mouse:dispatchToZone(cap_zone, "left", lx, ly, total_dx, total_dy, "motion")
			if r == false and cap_mouse ~= root_mouse and cap_mouse.receiveMouseMotion then
				cap_mouse:receiveMouseMotion("left", lx, ly, total_dx, total_dy)
			end
		elseif cap_mouse.receiveMouseMotion then
			cap_mouse:receiveMouseMotion("left", lx, ly, total_dx, total_dy)
		end

		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then
			self:_cancelFingerPassthrough(f, x, y)
		end
	end, function()
		self:_cancelFingerPassthrough(f, x, y)
	end)
end

--- Dispatch a passthrough drag motion or up strictly to the captured widget/zone.
function TouchManager:_dispatchPassthroughStep(f, x, y, step_dx, step_dy, is_up)
	if not f or not f.passthrough_down then return end
	local root_mouse = f.mouse
	local target = f.target
	local cap_mouse = f.captured_mouse or root_mouse
	local cap_zone = f.captured_zone
	if not root_mouse or not cap_mouse then return end
	if not self:_isCurrentMouse(root_mouse) then
		self:_cancelFingerPassthrough(f, x, y)
		return
	end

	local lx, ly = toLocalCoords(target, x, y)
	local gen = self._gen

	self:_emitSynthesized(function()
		if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then
			self:_cancelFingerPassthrough(f, x, y)
			return
		end
		if is_up then
			f.passthrough_down = false
			self.cursor_buttons = 0
			if root_mouse ~= cap_mouse and root_mouse.status then
				root_mouse.status["left"] = false
			end
			local r
			if cap_zone and cap_mouse.dispatchToZone then
				r = cap_mouse:dispatchToZone(cap_zone, "left", lx, ly, 0, 0, "button")
			elseif cap_mouse.receiveMouse then
				cap_mouse:receiveMouse("left", lx, ly, true)
			end
			if r == false then
				self:_cancelTarget(root_mouse, target, x, y, cap_mouse, cap_zone)
			elseif cap_mouse.status then
				cap_mouse.status["left"] = false
			end
		else
			self.cursor_buttons = 1
			if cap_zone and cap_mouse.dispatchToZone then
				local r = cap_mouse:dispatchToZone(cap_zone, "left", lx, ly, step_dx, step_dy, "motion")
				if r == false and cap_mouse ~= root_mouse and cap_mouse.receiveMouseMotion then
					cap_mouse:receiveMouseMotion("left", lx, ly, step_dx, step_dy)
				end
			elseif cap_mouse.receiveMouseMotion then
				cap_mouse:receiveMouseMotion("left", lx, ly, step_dx, step_dy)
			end
			if gen ~= self._gen or not self:_isCurrentMouse(root_mouse) then
				self:_cancelFingerPassthrough(f, x, y)
			end
		end
	end, function()
		self:_cancelFingerPassthrough(f, x, y)
	end)
end

function TouchManager:_updatePinchOnLeave(key)
	if not self.pinch then return end
	if self.pinch.fingers[key] then
		self.pinch.fingers[key] = nil
		self.pinch.remaining = self.pinch.remaining - 1
		self.pinch.active = false
		if self.pinch.remaining <= 0 then
			self.pinch = nil
		end
	end
end

function TouchManager:_isSameTargetAt(f_mouse, target, x, y)
	if not (f_mouse and target and self:_isCurrentMouse(f_mouse)) then return false end
	local cur_target = self:_resolveTarget(f_mouse, x, y)
	return cur_target ~= nil and cur_target.capture_key == target.capture_key, cur_target
end

function TouchManager:_setFingerPressed(f, pressed, x, y)
	if not f or not f.target or type(f.target.on_press) ~= "function" then return end
	if pressed then
		if f.pressed_active then return end
		f.pressed_active = true
	else
		if not f.pressed_active then return end
		f.pressed_active = false
	end
	local ok, err = xpcall(function()
		f.target.on_press(pressed, x or f.x, y or f.y, f.target.zone or f.target.widget, f.key)
	end, debug.traceback)
	if not ok then
		print("[TOUCH] on_press error: " .. tostring(err))
	end
end

function TouchManager:_tryStartPinch(new_finger)
	if not new_finger.target or not new_finger.target.pinchable then return false end
	if self.pinch then return false end
	local cap = new_finger.target.capture_key
	local dev_id = new_finger.touchId or 0
	local total = 0
	local matching = {}
	for _, f in pairs(self.fingers) do
		total = total + 1
		if f.state ~= "CANCELLED" and f.state ~= "CONSUMED"
			and f.target and f.target.capture_key == cap
			and (f.touchId or 0) == dev_id then
			matching[#matching + 1] = f
		end
	end
	if total == 2 and #matching == 2 then
		local f1, f2 = matching[1], matching[2]
		local gen = self._gen
		local mouse = self._current_mouse
		self:_setFingerPressed(f1, false, f1.x, f1.y)
		self:_setFingerPressed(f2, false, f2.x, f2.y)
		if self._gen ~= gen or self._current_mouse ~= mouse
			or (f1.mouse and not self:_isCurrentMouse(f1.mouse))
			or (f2.mouse and not self:_isCurrentMouse(f2.mouse))
			or self.fingers[f1.key] ~= f1 or self.fingers[f2.key] ~= f2
			or f1.state == "CANCELLED" or f2.state == "CANCELLED"
			or f1.state == "CONSUMED" or f2.state == "CONSUMED" then
			return false
		end
		self:_cancelFingerPassthrough(f1, f1.x, f1.y)
		self:_cancelFingerPassthrough(f2, f2.x, f2.y)
		if f1.drag_cb then
			f1.drag_cb = false
			if f1.target and type(f1.target.on_touch_drag) == "function" then
				f1.target.on_touch_drag(f1.x, f1.y, 0, 0, "cancel", f1.start_x, f1.start_y, f1.key)
			end
		end
		if f2.drag_cb then
			f2.drag_cb = false
			if f2.target and type(f2.target.on_touch_drag) == "function" then
				f2.target.on_touch_drag(f2.x, f2.y, 0, 0, "cancel", f2.start_x, f2.start_y, f2.key)
			end
		end
		-- M2/N190: re-check generation, _current_mouse, and finger liveness after external cancel callbacks
		if self._gen ~= gen or self._current_mouse ~= mouse
			or (f1.mouse and not self:_isCurrentMouse(f1.mouse))
			or (f2.mouse and not self:_isCurrentMouse(f2.mouse))
			or self.fingers[f1.key] ~= f1 or self.fingers[f2.key] ~= f2
			or f1.state == "CANCELLED" or f2.state == "CANCELLED"
			or f1.state == "CONSUMED" or f2.state == "CONSUMED" then
			return false
		end
		f1.state = "PINCH"
		f2.state = "PINCH"
		self.pinch = {
			active = true,
			capture_key = cap,
			touchId = dev_id,
			target = new_finger.target,
			fingers = { [f1.key] = true, [f2.key] = true },
			remaining = 2,
		}
		return true
	end
	return false
end

--- Cancel all active fingers, pinch state, and inertia scrolling without triggering any tap.
function TouchManager:cancelAll(reason)
	if next(self.fingers) or reason == "focus_lost" then clearTargetingTap() end
	self._gen = self._gen + 1
	local to_cancel = {}
	local drag_cancel = {}
	local press_cancel = {}
	for _, f in pairs(self.fingers) do
		if f.pressed_active then
			press_cancel[#press_cancel + 1] = f
		end
		if f.passthrough_down then
			to_cancel[#to_cancel + 1] = f
		end
		if f.drag_cb then
			f.drag_cb = false
			drag_cancel[#drag_cancel + 1] = f
		end
		disarmChoice(f.choice)
		f.state = "CANCELLED"
	end
	self.fingers = {}
	self.inertia = {}
	self.pinch = nil
	self.cursor_buttons = 0
	self.last_cancel_reason = reason
	for i = 1, #press_cancel do
		self:_setFingerPressed(press_cancel[i], false, press_cancel[i].x, press_cancel[i].y)
	end
	for i = 1, #to_cancel do
		self:_cancelFingerPassthrough(to_cancel[i])
	end
	for i = 1, #drag_cancel do
		local df = drag_cancel[i]
		if df.target and type(df.target.on_touch_drag) == "function" then
			df.target.on_touch_drag(df.x, df.y, 0, 0, "cancel", df.start_x, df.start_y, df.key)
		end
	end
end

--- Handle touch down / up / canceled event (Batch 28a signature).
function TouchManager:onTouch(mouse, fingerId, x, y, dx, dy, pressure, isup, iscanceled, touchId, timestamp_ms)
	if not isMobile() then return end
	if not self:ensureMobileInput() then return end
	local t = (type(timestamp_ms) == "number") and timestamp_ms or self:now()
	local key = fingerKey(touchId, fingerId)

	self.using_touch = true
	self.cursor_x = x
	self.cursor_y = y

	if iscanceled then
		local f = self.fingers[key]
		if f then
			clearTargetingTap()
			disarmChoice(f.choice)
			self.fingers[key] = nil
			f.state = "CANCELLED"
			self:_setFingerPressed(f, false, x, y)
			self:_cancelFingerPassthrough(f, x, y)
			if f.drag_cb then
				f.drag_cb = false
				if f.target and type(f.target.on_touch_drag) == "function" then
					f.target.on_touch_drag(x or f.x, y or f.y, 0, 0, "cancel", f.start_x, f.start_y, f.key)
				end
			end
			self:_updatePinchOnLeave(key)
		end
		return
	end

	if not isup then
		-- Finger down
		local target = self:_resolveTarget(mouse, x, y)
		if target.capture_key and self.inertia[target.capture_key] then
			self.inertia[target.capture_key] = nil
		end
		local f = {
			key = key,
			touchId = touchId,
			fingerId = fingerId,
			mouse = mouse,
			start_x = x,
			start_y = y,
			x = x,
			y = y,
			last_x = x,
			last_y = y,
			start_t = t,
			last_t = t,
			state = "PENDING_TAP",
			target = target,
			choice = choiceAt(target, x, y),
			scroll_mode = false,
			drag_cb = false,
			pressed_active = false,
			passthrough = false,
			passthrough_down = false,
			captured_mouse = nil,
			captured_zone = nil,
			vy = 0,
			has_vel = false,
		}
		-- Overlapping contacts may land on different zones and never
		-- become a pinch. Keep their actions, but not a confirmation pair.
		if next(self.fingers) and clearTargetingTap() then
			f.targeting_overlap = true
			for _, other in pairs(self.fingers) do other.targeting_overlap = true end
		end
		self.fingers[key] = f

		if self.pinch then
			-- Wait until all participating pinch fingers leave before allowing new taps
			f.state = "PINCH"
			self.pinch.fingers[key] = true
			self.pinch.remaining = self.pinch.remaining + 1
			self.pinch.active = false
		else
			-- Major-1: single-finger-only zones (e.g. mobile hotkeys) ignore any 2nd finger
			-- for its entire lifecycle (no press, no tap, no long-press) while 1st owns the zone.
			local single_busy = false
			if target and target.zone and target.zone.single_finger_only and target.capture_key then
				for okey, other in pairs(self.fingers) do
					if okey ~= key and other.target and other.target.capture_key == target.capture_key
						and other.state ~= "CANCELLED" and other.state ~= "CONSUMED" then
						single_busy = true
						break
					end
				end
			end
			if single_busy then
				f.state = "CONSUMED"
			elseif not self:_tryStartPinch(f) and f.state == "PENDING_TAP" then
				self:_setFingerPressed(f, true, x, y)
			end
		end
		return
	end

	-- Finger up (isup == true and not iscanceled)
	local f = self.fingers[key]
	if not f then return end

	local state = f.state
	local target = f.target
	local f_mouse = f.mouse
	local passthrough_down = f.passthrough_down
	local scroll_mode = f.scroll_mode
	local vy = f.vy
	local last_t = f.last_t
	local start_x, start_y, start_t = f.start_x, f.start_y, f.start_t

	local gen = self._gen
	self.fingers[key] = nil
	self:_setFingerPressed(f, false, x, y)
	if self._gen ~= gen then return end

	if state == "PINCH" then
		self:_updatePinchOnLeave(key)
		return
	end

	if state == "CONSUMED" or state == "CANCELLED" then
		return
	end

	if state == "DRAGGING" then
		if scroll_mode then
			if target and target.touch_scroll and math.abs(vy or 0) > self.inertia_min_velocity and (t - last_t) < self.inertia_stale_ms then
				local was_empty = (next(self.inertia) == nil)
				self.inertia[target.capture_key] = {
					touch_scroll = target.touch_scroll,
					vy = vy,
					target = target,
				}
				if was_empty then
					self.last_update_t = t
				end
			end
		elseif f.drag_cb then
			f.drag_cb = false
			if target and type(target.on_touch_drag) == "function" then
				target.on_touch_drag(x, y, 0, 0, "end", start_x, start_y, f.key)
			end
		elseif passthrough_down then
			self:_dispatchPassthroughStep(f, x, y, 0, 0, true)
		end
		return
	end

	-- state == "PENDING_TAP"
	-- Unify TAP/LONG_PRESS threshold with getLongPressMs() so no dead gap exists.
	-- If display()/update() did not run before UP and elapsed >= long_press_ms,
	-- fire on_long_press on UP instead of dropping the gesture.
	local dist = hypot(x - start_x, y - start_y)
	local long_press_ms = self:getLongPressMs()
	local same, released
	if dist <= self:getSlop() and mouse == f_mouse then
		same, released = self:_isSameTargetAt(f_mouse, target, x, y)
	end
	if not same then
		-- Some platforms deliver the last movement only on release.
		disarmChoice(f.choice)
		clearTargetingTap()
	elseif not isHoldNoLongPress(target) and (t - start_t) >= long_press_ms then
		clearTargetingTap()
		self:_emitLongPress(f_mouse, x, y, target)
	else
		if matchesChoice(f.choice, released, x, y) then
			self:_emitTap(f_mouse, x, y, target, f.choice)
		end
		if f.targeting_overlap then clearTargetingTap() end
	end
end

--- Handle touch motion event (Batch 28a signature).
function TouchManager:onTouchMotion(mouse, fingerId, x, y, dx, dy, pressure, touchId, timestamp_ms)
	if not isMobile() then return end
	if not self:ensureMobileInput() then return end
	local t = (type(timestamp_ms) == "number") and timestamp_ms or self:now()
	local key = fingerKey(touchId, fingerId)
	local f = self.fingers[key]
	if not f then return end

	self.using_touch = true
	self.cursor_x = x
	self.cursor_y = y

	local step_dx = x - f.last_x
	local step_dy = y - f.last_y
	local dt_ms = t - f.last_t

	if f.state == "CANCELLED" or f.state == "CONSUMED" or f.state == "PINCH" then
		f.x, f.y = x, y
		f.last_x, f.last_y = x, y
		f.last_t = t
		return
	end

	if f.state == "PENDING_TAP" then
		local total_dx = x - f.start_x
		local total_dy = y - f.start_y
		if hypot(total_dx, total_dy) > self:getSlop() then
			local gen = self._gen
			f.state = "DRAGGING"
			clearTargetingTap()
			self:_setFingerPressed(f, false, x, y)
			if self._gen ~= gen or self.fingers[key] ~= f or f.state ~= "DRAGGING" then
				return
			end
			if f.target and f.target.touch_scroll then
				f.scroll_mode = true
				local total_dt_ms = t - f.start_t
				if total_dt_ms > 0 then
					f.vy = total_dy / (total_dt_ms / 1000.0)
					f.has_vel = true
				end
				f.target.touch_scroll(total_dy, total_dx)
			elseif f.target and type(f.target.on_touch_drag) == "function" then
				f.drag_cb = true
				f.target.on_touch_drag(x, y, total_dx, total_dy, "start", f.start_x, f.start_y, f.key)
			elseif f.target and (f.target.touch_drag or f.target.allow_down) then
				f.passthrough = true
				self:_startPassthroughDrag(f, x, y, total_dx, total_dy)
			elseif total_dy ~= 0 and math.abs(total_dy) >= math.abs(total_dx) * 1.2 then
				local wm, wz = self:_resolveWheelFallbackZone(f.target, f.start_x, f.start_y)
				if wz then
					f.wheel_scroll_mode = true
					f.wheel_mouse = wm
					f.wheel_zone = wz
					f.wheel_accum = total_dy
					self:_dispatchWheelFallback(f, x, y)
				end
			end
		end
		f.x, f.y = x, y
		f.last_x, f.last_y = x, y
		f.last_t = t
		return
	end

	-- f.state == "DRAGGING"
	if f.scroll_mode then
		if dt_ms > 0 then
			local inst_vy = step_dy / (dt_ms / 1000.0)
			if f.has_vel then
				f.vy = f.vy * 0.4 + inst_vy * 0.6
			else
				f.vy = inst_vy
				f.has_vel = true
			end
		end
		if f.target and f.target.touch_scroll and (step_dy ~= 0 or step_dx ~= 0) then
			f.target.touch_scroll(step_dy, step_dx)
		end
	elseif f.drag_cb then
		if f.target and type(f.target.on_touch_drag) == "function" then
			f.target.on_touch_drag(x, y, step_dx, step_dy, "move", f.start_x, f.start_y, f.key)
		end
	elseif f.passthrough_down then
		self:_dispatchPassthroughStep(f, x, y, step_dx, step_dy, false)
	elseif f.wheel_scroll_mode then
		f.wheel_accum = (f.wheel_accum or 0) + step_dy
		self:_dispatchWheelFallback(f, x, y)
	end

	f.x, f.y = x, y
	f.last_x, f.last_y = x, y
	f.last_t = t
end

--- Handle multi-finger touch gesture event (Batch 28a signature).
-- Note: double-finger tap is intentionally NOT mapped to EXIT.
function TouchManager:onTouchGesture(mouse, nb_fingers, x, y, d_rot, d_pinch)
	if not isMobile() then return end
	if not self:ensureMobileInput() then return end
	if self.pinch and self.pinch.active and self.pinch.target and type(self.pinch.target.on_pinch) == "function" then
		self.pinch.target.on_pinch(nb_fingers, x, y, d_rot, d_pinch)
	end
end

--- Return the active long-press threshold in milliseconds.
function TouchManager:getLongPressMs()
	if type(config) == "table" and type(config.settings) == "table" then
		local v = config.settings.mobile_long_press_ms
		if type(v) == "number" and v >= 150 and v <= 2000 and v == v then
			return v
		end
	end
	return self.long_press_ms or 380
end

--- Advance timers for long-press and dt-based exponential inertia scrolling.
function TouchManager:update(now_ms)
	if not isMobile() then return end
	local now = (type(now_ms) == "number") and now_ms or self:now()
	local long_press_ms = self:getLongPressMs()

	-- 1. Long-press detection (snapshot keys in case callback cancels or opens a dialog)
	local fkeys = snapshotKeys(self.fingers)
	for i = 1, #fkeys do
		local k = fkeys[i]
		local f = self.fingers[k]
		if f and f.state == "PENDING_TAP" and (now - f.start_t) >= long_press_ms
			and not isHoldNoLongPress(f.target) then
			local gen = self._gen
			f.state = "CONSUMED"
			-- A hold can leave its zone without exceeding drag slop.
			clearTargetingTap()
			self:_setFingerPressed(f, false, f.x, f.y)
			if self._gen == gen and self.fingers[k] == f and f.state == "CONSUMED"
				and (not f.mouse or self:_isSameTargetAt(f.mouse, f.target, f.x, f.y))
				and f.target then
				self:_emitLongPress(f.mouse, f.x, f.y, f.target)
			end
		end
	end

	-- 2. dt-based inertia scrolling
	local dt = 0
	if self.last_update_t ~= nil then
		dt = math.min(self.max_dt, math.max(0, (now - self.last_update_t) / 1000.0))
	end
	self.last_update_t = now

	if dt > 0 and next(self.inertia) ~= nil then
		local decay_rate = self.inertia_decay
		local decay = math.exp(-decay_rate * dt)
		local factor = (1 - decay) / decay_rate
		local ikeys = snapshotKeys(self.inertia)
		for i = 1, #ikeys do
			local k = ikeys[i]
			local item = self.inertia[k]
			if item then
				local disp = item.vy * factor
				item.vy = item.vy * decay
				if math.abs(disp) > 1e-4 then
					item.touch_scroll(disp, 0)
				end
				if self.inertia[k] == item and math.abs(item.vy) < self.inertia_min_velocity then
					self.inertia[k] = nil
				end
			end
		end
	end
end

if _G.engine then
	_G.engine.TouchManager = TouchManager
end

return TouchManager
