-- Local layout for the ZOmnibus 17.9.7 source and saved-plan pickers. Keep the original
-- widgets, callbacks, plan data and ListColumns single-tap dispatch.
local fitText = require("engine.ui.MobileDialogCompat").fitText

local function fitList(list, w, h, row, versionWidth)
	local sel, pos = list.sel, list.scrollbar.pos * row / list.row_height
	list.row_height = row
	list.w, list.h = w, h
	list.dest_area.w, list.dest_area.h = w, h
	if versionWidth then
		list.hide_columns = h < 3*row
		list.columns[1].width, list.columns[2].width = 100, {versionWidth, "fixed"}
	else
		-- The addon's direct draw uses the row height as the checkmark width.
		list.columns[1].width, list.columns[2].width = {row, "fixed"}, 100
	end
	list:setColumns(list.columns)
	list.scrollbar.h = h - list.max_h_columns
	list:setList(list.list, true)
	list:setupInput()
	list.sel = sel
	list.scrollbar.pos = math.min(pos, list.scrollbar.max)
	list.scroll_inertia, list._last_display_offset_y = 0, nil
end

local function cancelInput(d)
	local tm = package.loaded["engine.TouchManager"]
	if tm and tm._current_mouse == d.mouse then tm:cancelAll("planner resize") end
	d._last_mouse_ui = nil
end

-- The selector auto-sizes from a ten-row desktop list. Lay out after
-- setupUI's second resize, keeping the same list and selected row objects.
local function adaptSelector(d)
	local list, race, old = d.c_plans, d.c_ok_wrong_rc, d.c_ok_old
	local row, raceTitle, oldTitle = list.row_height, race.title, old.title
	local okPad, cancelPad = d.c_ok.w-d.c_ok.iw, d.c_cancel.w-d.c_cancel.iw
	if not d.key.virtuals.EXIT then d.key:addBind("EXIT", function() d:finish(false) end) end
	return function(self, reflow)
		if reflow then cancelInput(d) end
		local w, h, gap = d.iw, d.ih, 4
		local function place(widget, x, y)
			local e = d.ui_by_ui[widget]
			e.left, e.top, e.right, e.bottom = x, y, nil, nil
		end
		local half = math.floor((w-gap)/2)
		local bh = math.min(math.max(44, util.dp(36)), math.floor(h*.2))
		for _, b in ipairs{d.c_ok, d.c_cancel} do
			b.force_w = math.max(1, half - (b == d.c_ok and okPad or cancelPad))
			b.force_h = bh
			b:generate()
			place(b, b == d.c_ok and 0 or w-b.w, h-b.h)
		end

		race.title, old.title = raceTitle, oldTitle
		race:generate()
		old:generate()
		if race.w + gap + old.w > w then
			local zh = util.isZhHans()
			race.title = zh and "跨种族/职业" or "Race/class"
			old.title = zh and "旧版" or "Older"
			race:generate()
			old:generate()
		end
		local bottom = h - math.max(d.c_ok.h, d.c_cancel.h) - gap
		if race.w + gap + old.w > w then
			bottom = bottom - old.h
			place(old, 0, bottom)
			bottom = bottom - gap - race.h
		else
			bottom = bottom - math.max(race.h, old.h)
			place(old, w-old.w, bottom)
		end
		place(race, 0, bottom)
		bottom = bottom-gap
		local rh = math.min(row, math.max(list.font_h+8, math.floor(bottom/2)))
		local budget = math.min(math.floor(h*.18), bottom-3*rh-gap)
		local top = 0
		d.ui_by_ui[d.c_desc].hidden = budget < d.font_h
		if budget >= d.font_h then
			fitText(d.c_desc, w, budget, true)
			place(d.c_desc, 0, 0)
			top = d.c_desc.h+gap
		end
		local version = math.min(math.floor(w*.4), math.max(75, list.font:size("1.7.6")+20))
		fitList(list, w, math.max(1, bottom-top), rh, version)
		place(list, 0, top)
	end
end

local function adapt(d, entries)
	local buttons = {}
	local zh = util.isZhHans()
	local compact = {
		c_ok_new=zh and "创建" or "Create", c_ok_mod=zh and "修改" or "Edit",
		c_restart=zh and "重建" or "Reset", c_sel_vault=zh and "选择" or "Choose",
		c_load_vault=zh and "载入" or "Load", c_mark=zh and "标记" or "Seen",
		c_cancel=zh and "取消" or "Cancel",
	}
	for _, e in ipairs(entries) do
		local b = e.ui
		if b == d.vs or b == d.vs2 then e.hidden = true
		else
			for key, label in pairs(compact) do
				if b == d[key] then
					buttons[#buttons+1] = {widget=b, padding=b.w-b.iw, text=b.text, width=b.iw, short=label}
				end
			end
		end
	end
	local list, box, all = d.c_sources, d.c_clone_lev, d.c_show_all
	local boxTitle, allTitle = box.title, all.title
	local row = list.row_height
	-- Checkbox reads default, while the addon passes checked.
	all.checked = d.c_subtitle.cur_item == "all"
	-- The saved-plan callback rebuilds directly, bypassing the checkbox.
	-- Install after initial generation, once both controls exist.
	local generate = d.generateSourcesList
	function d:generateSourcesList(show, ...)
		local key = show and "all" or "known"
		if self.c_subtitle.cur_item ~= key then self.c_subtitle:switchItem(key) end
		return generate(self, show, ...)
	end

	return function(self, reflow)
		local w, h, gap = d.iw, d.ih, 4
		local function place(b, x, y)
			local e = d.ui_by_ui[b]
			e.left, e.top, e.bottom, e.right = x, y, nil, nil
		end
		if reflow then cancelInput(d) end

		-- Reserve the load button's cell even before a saved plan is selected.
		local cell = math.floor((w + gap) / #buttons)
		local bottom = h
		for i, spec in ipairs(buttons) do
			local b = spec.widget
			b.force_w = math.max(1, cell-gap-spec.padding)
			b.text = spec.width > b.force_w * 1.25 and spec.short or spec.text
			b.force_h = math.min(math.max(40, util.dp(36)), math.floor(h*.17))
			b:generate()
			bottom = math.min(bottom, h-b.h)
			place(b, (i-1)*cell, h-b.h)
		end

		local first = box.first
		box.max_height = math.floor(h*.20)
		box.title, box.size_title, box.title_w = boxTitle, boxTitle, nil
		box:generate()
		all.title = allTitle
		all:generate()
		if box.w + gap + all.w > w then
			all.title = zh and "全部" or "All"
			all:generate()
			box.title = zh and "等级" or "Lv."
			box.size_title, box.title_w = box.title, nil
			box:generate()
		end
		box.first = first
		bottom = bottom - gap - math.max(box.h, all.h)
		place(all, 0, bottom)
		place(box, w-box.w, bottom)
		bottom = bottom - gap

		local rh = math.min(row, math.max(list.font_h+8, math.floor(bottom/2)))
		local spare = bottom - rh
		local pane = d.c_vault_desc
		if d.ui_by_ui[pane] then
			local ph = math.min(2*d.font_h, spare-gap)
			d.ui_by_ui[pane].hidden = ph < d.font_h
			if ph >= d.font_h then
				pane.w, pane.h, pane.dest_area.h, pane.scrollbar = w, ph, ph, true
				pane:generate()
				if pane._plan_text then pane:switchItem(pane.cur_item, pane._plan_text, true) end
				place(pane, 0, bottom-ph)
				bottom = bottom-ph-gap
			end
		end

		local y = 0
		local intro, sub = d.c_tut, d.c_subtitle
		local room = bottom - 2*rh
		local budget = math.min(math.floor(h*.24), room-sub.h-2*gap)
		d.ui_by_ui[intro].hidden = budget < d.font_h
		if budget >= d.font_h then
			fitText(intro, w, budget, true)
			place(intro, 0, y)
			y = intro.h + gap
		end
		d.ui_by_ui[sub].hidden = room < sub.h+gap or w < sub.w
		if not d.ui_by_ui[sub].hidden then
			place(sub, 0, y)
			y = y + sub.h + gap
		end
		fitList(list, w, math.max(1, bottom-y), rh)
		place(list, 0, y)
	end
end

return function(planner, id, selector)
	local init = planner.init
	function planner:init(...)
		local addons = game and game.__mod_info and game.__mod_info.addons
		local add = addons and addons[id]
		local v = type(add) == "table" and add.addon_version
		if util.isMobileUI() and type(v) == "table" and v[1] == 17 and v[2] == 9 and v[3] == 7
			and add.short_name == id and add.overload and add.superload then
			self._mobileAdaptUI = selector and adaptSelector or adapt
			function self:_fitMobileTitle()
				self._planner_title = self._planner_title or self.title
				self.title = self._planner_title
				if selector then
					-- The description can collapse while both filters remain available.
					local zh, width = util.isZhHans(), self.w - 16
					local warning = zh and "旧版或不同种族、职业的计划可能不兼容"
						or "Plans from older versions or for another race or class may not work"
					self.title = self.title .. " — " .. warning
					self.font_bold:setStyle("bold")
					if self.font_bold:size(self.title) > width then self.title = warning end
					if self.font_bold:size(self.title) > width then
						self.title = zh and "计划可能不兼容" or "Plan may not work"
					end
					self.font_bold:setStyle("normal")
				elseif self.font_bold:size(self.title) > self.w - 16 then
					self.title = util.isZhHans() and "点数规划" or "Planner"
				end
			end
			local resize, describe = self.resize, self.describeVaultPlan
			function self:resize(_, _, ...)
				local w, h = self:getMobileOutsideCloseSize()
				-- The HUD may extend farther into the system insets than a modal.
				local safe = util.getSafeArea()
				w, h = math.min(w, safe.w), math.min(h, safe.h)
				self.force_x = safe.x + (safe.w-w)/2
				self.force_y = safe.y + (safe.h-h)/2
				return resize(self, w, h, ...)
			end
			if selector then return init(self, ...) end
			-- TextzoneList retains rendered lines only. Keep the original
			-- description for rewrapping after a change of safe area.
			function self:describeVaultPlan(...)
				local pane = self.c_vault_desc
				if not rawget(pane, "createItem") then
					local create = pane.createItem
					function pane:createItem(item, text)
						self._plan_text = text
						return create(self, item, text)
					end
				end
				return describe(self, ...)
			end
		end
		return init(self, ...)
	end
end
