-- A tap on a moving one-tap action list stops it. A subsequent drag must
-- still scroll normally, even if it starts during the previous fling.
return function(list, action_mouse)
	local stop = {}
	local function stopFling()
		local touch = package.loaded["engine.TouchManager"]
		local inertia = touch and touch.inertia
		local fling = inertia and (inertia[list] or inertia[stop])
		if not fling then return false end
		inertia[list], inertia[stop] = nil, nil
		-- VariableList scrolls in pixels. List starts at row one and its
		-- slider has a minimum max of one even when there is no travel.
		local pos, limit
		if list._total_h then
			pos, limit = list.scrollbar.pos, list._total_h - list.h
		else
			pos, limit = list.scroll - 1, list.max - list.max_display
		end
		return (fling.vy > 0 and pos > 0) or (fling.vy < 0 and pos < limit)
	end

	local hit = list.mobileHitTest
	local press, left
	local function onTrack(x)
		return list.scrollbar and x >= list.w - list.scrollbar.w - 2
	end
	local function actionAt(x, y)
		if x < 0 or y < 0 or x >= list.w or y >= list.h or onTrack(x) then return nil end
		return list.list[list.scroll + math.floor(y / list.fh)]
	end
	local function checkPress(x, y)
		local slop = util.dp(8)
		local dx, dy = x - press.x, y - press.y
		if actionAt(x, y) ~= press.action or dx * dx + dy * dy > slop * slop then press = nil end
	end

	if action_mouse then
		-- A press or release outside the list never reaches mobileHitTest.
		-- Bracket dispatch on this menu's Mouse, including the background.
		local receive = action_mouse.receiveMouse
		local function finish(up, ...)
			if left and up then press = nil end
			left = false
			return ...
		end
		function action_mouse:receiveMouse(button, x, y, up, ...)
			left = button == "left"
			if left and not up then press = nil end
			return finish(up, receive(self, button, x, y, up, ...))
		end

		-- Dialog skips widget hit tests outside the list. Convert every
		-- motion to list coordinates using the current dialog layout.
		local motion = action_mouse.receiveMouseMotion
		function action_mouse:receiveMouseMotion(button, x, y, ...)
			if press then
				local body = self:getZone("dialog_body")
				if body then
					checkPress((x - body.x1) / body.scale - list.mouse.delegate_offset_x,
						(y - body.y1) / body.scale - list.mouse.delegate_offset_y)
				else
					press = nil
				end
			end
			return motion(self, button, x, y, ...)
		end
	end

	function list:mobileHitTest(x, y, event)
		if event and action_mouse then
			if left and event == "button-down" then
				local action = actionAt(x, y)
				press = not stopFling() and action and {x=x, y=y, action=action}
			elseif press and event ~= "motion" then
				checkPress(x, y)
			end
			if left and event == "button" and not press then return false end
		end
		if event and onTrack(x) then return false end
		return not hit or hit(self, x, y, event)
	end

	function list:findTouchTarget(x, y)
		local moving = stopFling()
		if action_mouse then
			-- A synthesized click uses the release position. Match the actual
			-- action on both ends, reserving stop for the track and moving taps.
			local key = not moving and actionAt(x, y) or stop
			local target = {widget=self, capture_key=key}
			target.touch_scroll = function(dy)
				-- Once dragging, every row and the track share one fling owner.
				target.capture_key = self
				self:touchScroll(dy)
			end
			return target
		end
		if moving then
			return {widget=self, capture_key=stop, touch_scroll=function(dy) self:touchScroll(dy) end}
		end
	end
end
