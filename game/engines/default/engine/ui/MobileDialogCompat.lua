-- Mobile layouts for expansion dialogs. Keep the original widgets and actions.
local function is(widget, kind)
	return widget and widget.__CLASSNAME == "engine.ui." .. kind
end

-- Measure at the new width first. Adding a scrollbar can wrap more lines.
local function fitText(zone, w, h, shrink)
	local pos = zone.scrollbar and zone.scrollbar.pos or 0
	h = math.max(1, h)
	zone.w, zone.h, zone.dest_area.h = w, h, h
	zone.auto_height, zone.scrollbar = false, nil
	zone:generate()
	if zone.max_display > h then
		zone.scrollbar = true
		zone:generate()
		zone.scrollbar.pos = math.min(pos, zone.scrollbar.max)
	elseif shrink and zone.max_display < h then
		zone.h = math.max(1, zone.max_display)
		zone.dest_area.h = zone.h
		zone:generate()
	end
end

local function resizePane(pane, w, h, text)
	h = math.max(1, h)
	if pane.w == w and pane.h == h then return end
	local pos = pane.scrollbar and pane.scrollbar.pos or 0
	local rewrap = pane.w ~= w
	if rewrap then
		pane.sep.size = w
		pane.sep:generate()
	end
	pane.w, pane.h, pane.dest_area.h = w, h, h
	pane:generate()
	if rewrap then
		local item = pane.cur_item
		pane:erase()
		pane.cur_item = nil
		if text and item then pane:switchItem(item, text) end
	end
	if pane.scrollbar then
		pane.scrollbar.max = math.max(0, pane.max_h - h)
		pane.scrollbar.pos = math.min(pos, pane.scrollbar.max)
	end
end

local function rowHeight(list)
	return math.max(list.font_h + 8, util.dp(util.getMobileListDensityDp()))
end

local function fitRecipes(list, w, h)
	local row = rowHeight(list)
	if list.w == w and list.h == h and list.row_height == row then return end
	list.row_height = row
	local sel, col, reverse = list.sel, list.cur_col, list.sort_reverse
	local pos = list.scrollbar.pos
	-- setColumns consumes percentages, replacing them with pixel widths.
	local fixed = list.columns[1].width
	local available = list.w - fixed - list.scrollbar.w
	list.columns[1].width = {fixed, "fixed"}
	for i = 2, #list.columns do
		local c = list.columns[i]
		c.width = 100 * c.width / available
	end
	list.w, list.h = w, h
	list.dest_area.w, list.dest_area.h = w, h
	list:setColumns(list.columns)
	list:generate()
	list.sel, list.cur_col, list.sort_reverse = sel, col, reverse
	list.scrollbar.pos = math.min(pos, list.scrollbar.max)
	list.scroll = list.scrollbar.pos
end

local function tinker(d, entries)
	local list, search, create = d.c_list, d.c_search, d.c_create
	local name, desc, entity = d.c_cur_name, d.c_cur_desc, d.c_entity
	if not (is(list, "ListColumns") and list.scrollbar and #list.columns == 5
		and is(search, "Textbox") and is(create, "Button") and is(entity, "EntityDisplay")
		and is(name, "TextzoneList") and is(desc, "TextzoneList")) then return end
	local controls, byWidget = {}, {}
	for _, entry in ipairs(entries) do byWidget[entry.ui] = entry end
	if not (byWidget[entity] and byWidget[list] and byWidget[search] and byWidget[name] and byWidget[desc] and byWidget[create]) then return end
	for i = 1, 5 do
		local tier = d["c_cur_tier"..i]
		if not is(tier, "Checkbox") or not byWidget[tier] then return end
		controls[i] = tier
	end
	controls[6] = create
	local maxChars = search.chars

	return function(_, reclamp)
		local w = math.floor(d.iw / 2 - 10)
		if reclamp then
			for i = 1, 5 do controls[i]:generate() end
		end
		local chars = math.max(1, math.min(maxChars, search.chars + math.floor((w - search.w) / search.font_mono_w)))
		if reclamp or search.chars ~= chars then
			search.chars = chars
			search:generate()
		end
		fitRecipes(list, w, d.ih - search.h - 20)
		for _, entry in ipairs(entries) do
			local sep = entry.ui
			if is(sep, "Separator") then
				sep.size = sep.dir == "horizontal" and d.ih - 10 or w
				if sep.dir == "vertical" then entry.bottom = search.h - 4 end
				sep:generate()
			end
		end

		-- Give each tier a permanent slot, independent of the visibility of
		-- other tiers. Pack from the bottom right, ending with Create.
		local right, bottom, row = 0, 0, 0
		for i = #controls, 1, -1 do
			local widget = controls[i]
			if right + widget.w > w then
				right, bottom, row = 0, bottom + row + 4, 0
			end
			local entry = byWidget[widget]
			entry.right, entry.bottom = right, bottom
			right, row = right + widget.w + 4, math.max(row, widget.h)
		end
		local top = math.max(entity.h, name.h) + 4
		byWidget[name].right = entity.w + 8
		byWidget[desc].top, byWidget[desc].right = top, 0
		local item = d.current_item
		resizePane(name, w - entity.w - 8, name.h, item and "#LIGHT_BLUE#"..item.name)
		resizePane(desc, w, d.ih - top - bottom - row - 4, item and desc.cur_item)
	end
end

local function possession(d, entries)
	local list, desc, ok = d.c_list, d.c_desc, d.c_ok
	local bodies = d.__CLASSNAME == "mod.dialogs.AssumeForm"
	local other = d[bodies and "c_destroy" or "c_cancel"]
	local help = entries[2] and entries[2].ui
	if not (is(list, "List") and is(desc, "TextzoneList") and is(help, "Textzone")
		and is(ok, "Button") and is(other, "Button") and (not bodies or is(d.actorframe, "ActorFrame"))) then return end
	if #entries ~= (bodies and 6 or 5) or entries[1].ui ~= list or entries[#entries-2].ui ~= desc
		or entries[#entries-1].ui ~= ok or entries[#entries].ui ~= other
		or (bodies and entries[3].ui ~= d.actorframe) then return end
	list.mobile_preview_select = bodies
	return function()
		local limit = d.ih - math.max(ok.h, other.h) - 6
		local left = math.min(300, math.floor((d.iw - 20) / 2))
		local right = d.iw - left - 20
		list:resizeMobile(left, limit, true)
		local frame_h = bodies and d.actorframe.h + 3 or 0
		fitText(help, right, math.floor((limit - frame_h) / 2), true)
		local top = help.h + 3
		if bodies then
			local frame = d.ui_by_ui[d.actorframe]
			frame.top, frame.right = top, math.floor((right - d.actorframe.w) / 2)
			top = top + frame_h
		end
		d.ui_by_ui[desc].top = top
		resizePane(desc, right, limit - top, desc.cur_item ~= 0 and desc.cur_item)
	end
end

local function book(d, entries)
	if #entries ~= 4 or not is(entries[1].ui, "Image") or not is(entries[4].ui, "Button") then return end
	for i = 2, 3 do
		if not is(entries[i].ui, "Textzone") then return end
	end
	local frame, read = entries[1].ui, entries[4]
	local heights = { [2]=entries[2].ui.h, [3]=entries[3].ui.h }
	local margin, gutter = entries[2].left, entries[3].left - entries[2].left - entries[2].ui.w
	local width = entries[2].ui.w
	return function()
		frame.w, frame.h = d.iw, d.ih
		local w = math.max(1, math.min(width, math.floor((d.iw - 2 * margin - gutter) / 2)))
		entries[3].left = margin + w + gutter
		for i = 2, 3 do
			local h = math.max(1, math.min(heights[i], d.ih - entries[i].top - read.bottom - read.ui.h - 4))
			local page = entries[i].ui
			if page.w ~= w or page.h ~= h or (page.max_display > h and not page.scrollbar) then
				fitText(page, w, h)
			end
		end
	end
end

-- TreeList allocates per-column surfaces in init, not generate. Restore
-- the expansion's fixed key and proportional talent column specifications.
local function fitTree(tree, w, h)
	local row = rowHeight(tree)
	if tree.w == w and tree.h == h and tree.fh == row then return end
	local scroll = tree.scroll
	local visible = tree.sel >= scroll and tree.sel < scroll + tree.max_display
	if tree.w ~= w or tree.fh ~= row then
		local key, talent = tree.columns[1], tree.columns[2]
		local fixed = key.width
		talent.width = 100 * talent.width / (tree.w - fixed - tree.scrollbar.w)
		key.width = {fixed, "fixed"}
		tree:init{width=w, height=h, columns=tree.columns, tree=tree.tree, scrollbar=true,
			all_clicks=tree.all_clicks, mobile_preview_select=true, fct=tree.fct, select=tree.select}
	else
		tree.h, tree.scrollbar.h = h, h
		tree:generate()
	end
	tree.scrollbar.max = math.max(1, tree.max - tree.max_display)
	tree.scroll = math.min(scroll, math.max(1, tree.max - tree.max_display + 1))
	if visible then tree.scroll = util.scroll(tree.sel, tree.scroll, tree.max_display) end
	tree.scrollbar.pos = tree.scroll - 1
end

local function prophecy(d, entries)
	local tree = d.c_list
	if not (is(tree, "TreeList") and is(d.c_tut, "Textzone") and is(d.c_desc, "TextzoneList") and d.use) then return end
	if #entries ~= 4 or entries[1].ui ~= tree or entries[2].ui ~= d.c_desc or entries[3].ui ~= d.c_tut then return end
	local sep = entries[4].ui
	if not is(sep, "Separator") or #tree.columns ~= 2 or not tree.scrollbar then return end
	local legacy = tree.mobile_preview_select == nil
	tree.mobile_preview_select = true
	local function commit()
		local item = tree.list[tree.sel]
		if item and item.talent and not item.nodes then d:use(item) end
	end
	local button = require("engine.ui.Button").new{text=_t"Select", fct=commit}
	entries[#entries + 1] = {left=0, bottom=0, ui=button}
	return function()
		sep.size = d.ih - 10
		sep:generate()
		local w = math.floor((d.iw - sep.w) / 2)
		fitText(d.c_tut, w, math.floor(d.ih / 2), true)
		entries[2].top = d.c_tut.h + 20
		local item = tree.list[tree.sel]
		resizePane(d.c_desc, w, d.ih - entries[2].top, item and item.desc)
		fitTree(tree, w, d.ih - button.h - 6)
		-- Older trees dispatch use even on the first tap. Keep explicit
		-- keyboard and button confirmation until the tree supports preview.
		if legacy then
			tree.fct = function() end
			tree.key:addBind("ACCEPT", commit)
		end
	end
end

local adapters = {
	["mod.dialogs.CreateTinker"] = tinker,
	["mod.dialogs.AssumeForm"] = possession,
	["mod.dialogs.AssumeFormSelectTalents"] = possession,
	["mod.dialogs.ForbiddenTome"] = book,
	["mod.dialogs.ProphecyGrandOration"] = prophecy,
	["mod.dialogs.ProphecyRevelation"] = prophecy,
	["mod.dialogs.ProphecyTwofoldCurse"] = prophecy,
}

local function prepare(d, w, h)
	local adapt = adapters[d.__CLASSNAME]
	if not adapt then return w, h end
	d._mobileAdaptUI = adapt
	if adapt == prophecy then w, h = game.w * 0.90, game.h * 0.90 end
	return d:getMobileOutsideCloseSize(w, h)
end

return {prepare=prepare, fitText=fitText}
