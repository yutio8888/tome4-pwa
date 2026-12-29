-- Android save flow snapshots belong to the Activity. Request acceptance
-- alone never changes the labels or clears an outstanding task.
local Dialog = require "engine.ui.Dialog"
local M = {}

function M.hasSnapshot()
	local api = core and core.game
	return util.isMobileUI() and util.isAndroid and util.isAndroid() and api
		and type(api.hasPendingSaveImport) == "function"
end

function M.available()
	return M.hasSnapshot() and type(core.game.hasPendingSaveRollback) == "function"
		and type(core.game.hasSaveImportPreview) == "function" and type(core.game.requestReviewSaveImport) == "function"
end

local function snapshot()
	local api = core.game
	local pending = api.hasPendingSaveImport()
	if pending == true then
		local rollback = api.hasPendingSaveRollback()
		if rollback == true then return "rollback" end
		if rollback == false then return "import" end
	elseif pending == false then
		local preview = api.hasSaveImportPreview()
		if preview == true then return "preview" end
		if preview == false then return false end
	end
end

local function read()
	local ok, state = pcall(snapshot)
	if ok then return state end
end

local function review()
	-- The native review page can restart the application immediately.
	if not require("engine.dialogs.GameMenu").waitForSavefilePipeIdle() then
		Dialog:simplePopup(_t"Import Saves", _t"Save is still in progress. Please wait a moment and try again.")
		return
	end
	local ok, accepted = pcall(core.game.requestReviewSaveImport)
	if not ok or not accepted then
		Dialog:simplePopup(_t"Import Saves", _t"Review unavailable. Please try again.")
	end
end

function M.reviewIfOccupied()
	if not M.hasSnapshot() or read() == false then return false end
	review()
	return true
end

-- Bind the displayed intent. Even an expired review must never start a
-- picker. Recheck idle actions in case a task arrived since the last draw.
local function guarded(action)
	return function(...)
		if read() ~= false then return review() end
		return action(...)
	end
end

local function saveHit(list, bx, by)
	if not list or not list._saveImportRows then return end
	local x, y = bx - list.mouse.delegate_offset_x, by - list.mouse.delegate_offset_y
	if x < 0 or y < 0 or y >= list.h or x >= list.w - (list.scrollbar and list.scrollbar.w or 0) then return end
	local row = list.list[list.scroll + math.floor(y / list.fh)]
	if not list._saveImportRows[row] then return end
	local split = list.getMobileSplitX and list:getMobileSplitX()
	return row, split and x >= split
end

-- Dialog receives both halves of a physical click, even when the widget
-- handles releases only. The body zone changes when Dialog reflows.
local function guardMouse(d)
	local dispatch = d.mouseEvent
	function d:mouseEvent(button, x, y, xr, yr, bx, by, event, ...)
		if button == "left" and (event == "button-down" or event == "button") then
			local row, right = saveHit(self.c_list, bx, by)
			local press = self._saveImportPress
			self._saveImportPress = nil
			if event == "button-down" then
				if row then
					self._saveImportPress = {row=row, right=right, mouse=self.c_list.mouse, body=self.mouse:getZone("dialog_body")}
				end
			elseif press or row then
				-- A cancelled drag can also be rejected before widget dispatch.
				local mouse = press and press.mouse or self.c_list.mouse
				mouse.status.left = false
				if not press or press.invalid or press.row ~= row or press.right ~= right
					or press.body ~= self.mouse:getZone("dialog_body") then return end
			end
		end
		return dispatch(self, button, x, y, xr, yr, bx, by, event, ...)
	end
end

-- A tap is synthesized on release. Cancel only pending presses on the
-- changing entries, leaving drags, inertia and other controls alone.
local function cancelSavePress(d, primary, backup)
	if d._saveImportPress then d._saveImportPress.invalid = true end
	local list = d.c_list
	local armed = list._mobile_split_armed_item
	if armed and (armed == primary or armed == backup) then list._mobile_split_armed_item = nil end
	local touch = package.loaded["engine.TouchManager"]
	if not touch then return end
	for _, f in pairs(touch.fingers) do
		local target = f.target
		if f.mouse == d.mouse and f.state == "PENDING_TAP" and target.widget == list then
			-- The offline game menu captures the row. Boot and settings
			-- capture the widget and provide the local coordinate transform.
			local row = target.capture_key
			if row == list and target.to_local then
				local x, y = target.to_local(f.start_x, f.start_y)
				if not list.scrollbar or x < list.w - list.scrollbar.w then
					row = list.list[list.scroll + math.floor(y / list.fh)]
				end
			end
			if row and (row == primary or row == backup) then
				touch:onTouch(d.mouse, f.fingerId, f.x, f.y, 0, 0, 0, true, true, f.touchId)
			end
		end
	end
end

function M.watch(d, settings, update)
	d._refreshSaveImport = nil
	if not M.hasSnapshot() then return end
	local primary, backup
	for _, item in ipairs(d.list) do
		local id = item[settings and "id" or "_key"]
		if id == (settings and "mobile_import_saves" or "import_saves") then primary = item end
		if id == (settings and "mobile_rollback_saves" or "rollback_saves") then backup = item end
	end
	if not primary then return end
	d.c_list._saveImportRows = {[primary]=true}
	if backup then d.c_list._saveImportRows[backup] = true end
	local start = guarded(primary.fct)
	local rollback = backup and guarded(backup.fct)
	local original = {name=primary.name, status=primary.status, text=primary.zone and primary.zone.text}
	local shown, last = false
	primary.fct = start
	if backup then backup.fct = rollback end
	d._refreshSaveImport = function(force)
		local now = core.game.getTime()
		if not force and last and now >= last and now - last < 500 then return end
		last = now
		local state = read()
		-- Keep the last good snapshot through settings tab rebuilds.
		if state == nil then state = d._saveImportSnapshot end
		d._saveImportSnapshot = state
		if state == nil or state == shown then return end
		cancelSavePress(d, primary, backup)
		shown = state
		primary.fct = state and review or start
		if backup then backup.fct = state and review or rollback end
		local label, title
		if state == "import" then
			label, title = _t"Import on restart", _t"Import pending"
		elseif state == "rollback" then
			label, title = _t"Rollback on restart", _t"Rollback pending"
		elseif state == "preview" then
			label = _t"Review preview"
		end
		update(d, primary, original, state, label, title)
	end
	d._refreshSaveImport(true)
	if d._watchingSaveImport then return end
	d._watchingSaveImport = true
	guardMouse(d)
	local display, recover = d.innerDisplayBack, d.on_recover_focus
	d.innerDisplayBack = function(self, ...)
		if self._refreshSaveImport and game.dialogs[#game.dialogs] == self then self._refreshSaveImport(false) end
		return display(self, ...)
	end
	d.on_recover_focus = function(self, ...)
		if self._refreshSaveImport then self._refreshSaveImport(true) end
		if recover then return recover(self, ...) end
	end
end

return M
