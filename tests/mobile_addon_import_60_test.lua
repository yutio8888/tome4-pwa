-- Regression tests for mobile addon/DLC import & management in boot/dialogs/Addons.lua
-- and resilient addon loading in engine/Module.lua
package.path = "game/engines/default/?.lua;game/?.lua;" .. package.path

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

_G._t = function(s) return s end
_G.tstring = function(t) return t end
_G.config = {
	settings = {
		no_auto_update_addons = false,
		cheat = false,
		addons = {},
	},
}

local mock_mobile = false
local mock_offline = false
local mock_zh = true
local mock_dp_scale = 1.0
local mock_safe_area = { x = 10, y = 10, w = 780, h = 460 }
_G.util = {
	isMobileUI = function() return mock_mobile end,
	isMobileOffline = function() return mock_offline end,
	isZhHans = function() return mock_zh end,
	dp = function(v) return math.floor(v * mock_dp_scale + 0.5) end,
	getMobileListDensityDp = function()
		local d = config.settings.mobile_list_density
		if d == "compact" then return 32
		elseif d == "comfortable" then return 42
		else return 36 end
	end,
	minBound = function(v, lo, hi) return math.max(lo, math.min(hi, v)) end,
	getHudSafeArea = function() return mock_safe_area end,
	browserOpenUrl = function() return "browser", nil end,
}

local import_calls = 0
local import_return = true
local imported_list = { "tome-custom.teaa", "tome-orcs.teaac" }
local deleted_files = {}
local import_gen = 1

_G.core = {
	game = {
		importAddons = function()
			import_calls = import_calls + 1
			return import_return
		end,
		listUserImportedAddons = function()
			local copy = {}
			for i, v in ipairs(imported_list) do copy[i] = v end
			return copy
		end,
		deleteUserImportedAddon = function(fn)
			deleted_files[#deleted_files + 1] = fn
			for i, v in ipairs(imported_list) do
				if v == fn then
					table.remove(imported_list, i)
					import_gen = import_gen + 1
					return true
				end
			end
			return false
		end,
		getAddonImportGeneration = function()
			return import_gen
		end,
	},
}

local replaced_dialogs = 0
local unregistered_dialogs = 0
_G.game = {
	w = 800,
	h = 480,
	replaceDialog = function() replaced_dialogs = replaced_dialogs + 1 end,
	unregisterDialog = function() unregistered_dialogs = unregistered_dialogs + 1 end,
	saveSettings = function() return true end,
	grabAddons = function() end,
}

local addon_user = {
	for_module = "tome",
	short_name = "custom",
	long_name = "Custom Mod",
	teaa = "/addons/tome-custom.teaa",
	natural_compatible = true,
	addon_version_txt = "1.0.0",
	version_txt = "1.7.6",
}
local addon_bundled = {
	for_module = "tome",
	short_name = "chn-mod",
	long_name = "Chinese Translation",
	teaa = "/addons/tome-chn-mod.teaa",
	natural_compatible = true,
	addon_version_txt = "1.0.0",
	version_txt = "1.7.6",
}
local addon_other_mod = {
	for_module = "other",
	short_name = "extra",
	long_name = "Other Mod Addon",
	teaa = "/addons/other-extra.teaa",
	natural_compatible = true,
	addon_version_txt = "1.0.0",
	version_txt = "1.7.6",
}
local addon_other_mod2 = {
	for_module = "other",
	short_name = "extra2",
	long_name = "Other Mod Addon 2",
	teaa = "/addons/other-extra2.teaa",
	natural_compatible = true,
	addon_version_txt = "1.0.0",
	version_txt = "1.7.6",
}

package.loaded["engine.Module"] = {
	listModules = function()
		return {
			{
				versions = {
					{ name = "Tales of Maj'Eyal", short_name = "tome", version = { 1, 7, 6 }, is_boot = false },
				},
			},
			{
				versions = {
					{ name = "Other Module", short_name = "other", version = { 1, 7, 6 }, is_boot = false },
				},
			},
		}
	end,
	listAddons = function(_, mod)
		if mod.short_name == "other" then
			return { addon_other_mod, addon_other_mod2 }
		end
		return { addon_user, addon_bundled }
	end,
}

local last_popup = nil
local last_yesno = nil
package.loaded["engine.ui.Dialog"] = {
	init = function(self, title, w, h)
		self.title = title
		self.w, self.h = w, h
		-- Realistic inner bounds accounting for dialog frame and title bar height (N2)
		self.iw, self.ih = math.max(1, w - 20), math.max(1, h - 42)
		local binds = {}
		self.key = {
			virtuals = binds,
			addBinds = function(_, t) for k, v in pairs(t) do binds[k] = v end end,
		}
	end,
	loadUI = function(self, uis) self._uis = uis end,
	setFocus = function(self, ui) self._focus = ui end,
	setupUI = function(self) self._setup_done = true end,
	simplePopup = function(_, title, text) last_popup = { title = title, text = text } end,
	yesnoPopup = function(_, title, text, fct) last_yesno = { title = title, text = text, fct = fct } end,
}

-- Replicate REAL engine/ui/ListColumns.lua:436-460 setList(list, force) behavior (M4 / N2):
-- when list is non-empty and (self.list ~= list or force), ListColumns retains & clamps sel
-- via util.minBound(self.sel, 1, #list), so Addons:select() itself must reset sel = 1!
package.loaded["engine.ui.ListColumns"] = {
	new = function(t)
		return {
			w = t.width, h = t.height, scrollbar = t.scrollbar, columns = t.columns, list = t.list or {},
			sel = 1, scroll = 1,
			fct = t.fct, select = t.select,
			setList = function(self, list, force)
				if list and #list > 0 and (self.list ~= list or force) then
					self.list = list
					self.sel = util.minBound(self.sel or 1, 1, #self.list)
				else
					self.list = {}
					self.sel = 1
				end
			end,
			generateRow = function() end,
		}
	end,
}
-- Replicate realistic multi-line wrapped Textzone height from #text and width (N1)
package.loaded["engine.ui.Textzone"] = {
	new = function(t)
		local w = t.width or 120
		local lines = math.max(1, math.ceil((#tostring(t.text or "") * 7) / math.max(24, w)))
		return { text = t.text, w = w, h = lines * 18, fct = t.fct }
	end,
}
package.loaded["engine.ui.Separator"] = {
	new = function(t) return { w = 4, h = t.size or 100 } end,
}
-- Replicate real Checkbox.lua sizing (w = max(title_w, requested width), height = max(24, floor(dp(34))))
package.loaded["engine.ui.Checkbox"] = {
	new = function(t)
		local title_w = math.min(120, #tostring(t.title or "") * 6)
		local ch = mock_mobile and math.max(24, math.floor(util.dp(34))) or 24
		return { checked = t.default, w = math.max(title_w, t.width or 0), h = ch, title = t.title }
	end,
}
-- Replicate real Button.lua:55-56,99 sizing: self.w = (t.width or text_w) + 16
package.loaded["engine.ui.Button"] = {
	new = function(t)
		local text_w = math.max(24, #tostring(t.text or "") * 4)
		return { text = t.text, w = (t.width or text_w) + 16, h = t.height or 32, fct = t.fct }
	end,
}

require "engine.class"
local Addons = require "modules.boot.dialogs.Addons"

--------------------------------------------------------------------------------
-- 1. Desktop mode remains 100% unchanged
--------------------------------------------------------------------------------
do
	mock_mobile = false
	mock_offline = false
	local d_pc = Addons.new()
	check(d_pc.b_import == nil and d_pc.b_delete == nil and d_pc.b_close == nil,
		"desktop Addons dialog does not create mobile toolbar buttons")
	check(d_pc.w == math.floor(game.w * 0.8) or d_pc.w == game.w * 0.8,
		"desktop Addons dialog preserves 0.8 * game.w width")
end

--------------------------------------------------------------------------------
-- 2. Mobile offline mode: toolbar, M4 ListColumns setList(force=true), stale selection, N6 narrow clamp
--------------------------------------------------------------------------------
do
	mock_mobile = true
	mock_offline = true
	local d = Addons.new()
	check(d.b_import ~= nil and d.b_delete ~= nil and d.b_close ~= nil,
		"mobile offline Addons dialog creates Import / Delete / Close buttons")
	check(d.b_import.h >= 44 and d.b_delete.h >= 44 and d.b_close.h >= 44,
		"mobile toolbar buttons have >= 44dp height")
	check(d.w <= 780 and d.h <= 460,
		"mobile Addons dialog fits within HudSafeArea")

	-- M4: repeated select(self.list[1]) (as triggered by first display / focus) MUST keep c_adds populated!
	check(#d.c_adds.list == 2, "M4: initial c_adds.list has 2 addons")
	d:select(d.list[1])
	check(#d.c_adds.list == 2 and d.c_adds.sel == 1 and d._selected_addon == addon_user,
		"M4: repeated select(list[1]) with force=true keeps right column populated (got #" .. tostring(#d.c_adds.list) .. ")")

	-- N2: switching from modA (2 addons, sel=2) to modB (2 addons) MUST reset sel=1 via Addons:select()
	d.c_adds.sel = 2
	d:select(d.list[2])
	check(#d.c_adds.list == 2 and d.c_adds.sel == 1 and d._selected_addon == addon_other_mod,
		"N2: switching from 2-addon mod (sel=2) to 2-addon mod resets c_adds.sel=1")
	d:select(d.list[1])

	-- Verify imported tag appears only on user-imported addon
	local name_fn = d.c_adds.columns[1].display_prop
	check(tostring(name_fn(addon_user)):find("[已导入]", 1, true) ~= nil,
		"user-imported addon displays [已导入] indicator")
	check(tostring(name_fn(addon_bundled)):find("[已导入]", 1, true) == nil,
		"bundled addon does not display [已导入] indicator")

	-- Import button triggers core.game.importAddons()
	import_calls = 0
	import_return = true
	last_popup = nil
	d.b_import.fct()
	check(import_calls == 1 and last_popup == nil,
		"Import button calls core.game.importAddons() without error popup when available")

	-- Fallback popup when picker unavailable/busy
	import_return = false
	d.b_import.fct()
	check(import_calls == 2 and last_popup ~= nil,
		"Import button shows fallback popup when core.game.importAddons() returns false")

	-- Selecting bundled addon -> Delete button rejects with popup, does not call yesnoPopup
	d.c_adds.sel = 2
	d:select(addon_bundled)
	last_popup = nil
	last_yesno = nil
	d.b_delete.fct()
	check(last_popup ~= nil and last_yesno == nil,
		"Delete button rejects bundled addon with informational popup")

	-- M4: Stale-selection rejection if live selection changes before user confirms yesnoPopup
	d.c_adds.sel = 1
	d:select(addon_user)
	last_popup = nil
	last_yesno = nil
	deleted_files = {}
	d.b_delete.fct()
	check(last_yesno ~= nil, "Delete button opens yesnoPopup for user-imported addon")
	d.c_adds.sel = 2 -- selection changed while popup was open
	last_yesno.fct(true)
	check(#deleted_files == 0 and last_popup ~= nil,
		"M4: stale selection before confirmation aborts delete cleanly")

	-- Valid live selection -> confirm deletes and regens
	d.c_adds.sel = 1
	d:select(addon_user)
	last_popup = nil
	last_yesno = nil
	replaced_dialogs = 0
	deleted_files = {}
	d.b_delete.fct()
	last_yesno.fct(true)
	check(#deleted_files == 1 and deleted_files[1] == "tome-custom.teaa",
		"confirming delete calls core.game.deleteUserImportedAddon('tome-custom.teaa')")
	check(replaced_dialogs == 1, "successful delete triggers self:regen()")

	-- Auto-refresh in innerDisplayBack when generation advances
	replaced_dialogs = 0
	d:innerDisplayBack(0, 0, 1)
	check(replaced_dialogs == 0, "innerDisplayBack does not regen when generation unchanged")
	import_gen = import_gen + 1
	d:innerDisplayBack(0, 0, 1)
	check(replaced_dialogs == 1, "innerDisplayBack automatically triggers regen when generation increments")

	-- Close button unregisters dialog
	unregistered_dialogs = 0
	d.b_close.fct()
	check(unregistered_dialogs == 1, "Close button unregisters Addons dialog")

	-- N1: getLiveSelectedAddon() returns nil when c_adds.list is empty even if _selected_addon is stale
	d._selected_addon = addon_user
	d.c_adds.list = {}
	d.c_adds.sel = 1
	check(d:getLiveSelectedAddon() == nil,
		"N1: getLiveSelectedAddon() returns nil when c_adds.list is empty (no stale fallback)")

	-- M4: Helper checking strict containment and zero sibling overlap across all child UI widgets
	local function verifyNoOverlapAndContained(dlg, label)
		local rects = {}
		local all_fit = true
		for _, u in ipairs(dlg._uis or {}) do
			local ui = u.ui
			local x = type(u.left) == "number" and u.left or 0
			local w = ui.w or 0
			local h = ui.h or 0
			local y = type(u.top) == "number" and u.top or (dlg.ih - (u.bottom or 0) - h)
			if x < 0 or y < 0 or x + w > dlg.iw or y + h > dlg.ih then
				all_fit = false
			end
			rects[#rects + 1] = { x = x, y = y, w = w, h = h }
		end
		local no_overlap = true
		for i = 1, #rects do
			for j = i + 1, #rects do
				local a, b = rects[i], rects[j]
				if a.w > 0 and a.h > 0 and b.w > 0 and b.h > 0 then
					if a.x < b.x + b.w and a.x + a.w > b.x and a.y < b.y + b.h and a.y + a.h > b.y then
						no_overlap = false
					end
				end
			end
		end
		check(all_fit, "M4: every widget contained in iw/ih on " .. label)
		check(no_overlap, "M4: zero widget overlap on " .. label)
	end

	-- Normal mobile resolution (1627x771, dp=1.44) offline
	mock_dp_scale = 1.44
	config.settings.mobile_list_density = nil
	mock_safe_area = { x = 0, y = 0, w = 1627, h = 771 }
	local d_norm = Addons.new()
	verifyNoOverlapAndContained(d_norm, "1627x771 dp=1.44 mobile offline")
	local est_norm = math.max(24, math.floor(util.dp(36)))
	check(d_norm.c_adds.h > est_norm and d_norm.c_adds.scrollbar == true,
		"M1: 1627x771 dp=1.44 retains positive body/scrollbar height")

	-- Ultra-narrow resolution (240x180, dp=1.0) offline & online
	mock_dp_scale = 1.0
	config.settings.mobile_list_density = nil
	mock_safe_area = { x = 0, y = 0, w = 240, h = 180 }
	local est_1x = math.max(24, math.floor(util.dp(36)))
	local d_small = Addons.new()
	check(d_small.w <= 240 and d_small.h <= 180,
		"N6: narrow/short safe area clamps mobile Addons dialog within safe.w/safe.h")
	verifyNoOverlapAndContained(d_small, "240x180 dp=1.0 offline")
	check(d_small.c_adds.h >= est_1x * 2 and d_small.c_adds.scrollbar == true,
		"M1: offline 240x180 dp=1.0 retains >= 2*est_row_h (h=" .. tostring(d_small.c_adds.h) .. ")")

	mock_offline = false
	local d_small_online = Addons.new()
	verifyNoOverlapAndContained(d_small_online, "240x180 dp=1.0 online")
	check(d_small_online.c_adds.h >= est_1x * 2 and d_small_online.c_adds.scrollbar == true,
		"M1/N1: online 240x180 dp=1.0 drops wrapped URL banner & retains >= 2*est_row_h (h=" .. tostring(d_small_online.c_adds.h) .. ")")

	-- 320x240, dp=1.44 across ALL 3 list densities (compact=32, default=36, comfortable=42)
	mock_dp_scale = 1.44
	mock_safe_area = { x = 0, y = 0, w = 320, h = 240 }
	for _, dens in ipairs({ "compact", "default", "comfortable" }) do
		config.settings.mobile_list_density = (dens ~= "default") and dens or nil
		local est_h = math.max(24, math.floor(util.dp(util.getMobileListDensityDp())))
		mock_offline = true
		local d_off = Addons.new()
		verifyNoOverlapAndContained(d_off, "320x240 dp=1.44 offline (" .. dens .. ")")
		check(d_off.c_adds.h > est_h and d_off.c_adds.scrollbar == true,
			"M1: 320x240 dp=1.44 offline (" .. dens .. ") has positive body/scrollbar height (h=" .. tostring(d_off.c_adds.h) .. ", est=" .. tostring(est_h) .. ")")
		if dens ~= "comfortable" then
			check(d_off.c_adds.h >= est_h * 2,
				"M1: 320x240 dp=1.44 offline (" .. dens .. ") retains >= 2*est_row_h (h=" .. tostring(d_off.c_adds.h) .. ")")
		end
		mock_offline = false
		local d_on = Addons.new()
		verifyNoOverlapAndContained(d_on, "320x240 dp=1.44 online (" .. dens .. ")")
		check(d_on.c_adds.h > est_h and d_on.c_adds.scrollbar == true,
			"M1/N1: 320x240 dp=1.44 online (" .. dens .. ") has positive body/scrollbar height (h=" .. tostring(d_on.c_adds.h) .. ")")
	end

	-- 240x180, dp=1.44 offline & online (default density -> est_row_h=52)
	config.settings.mobile_list_density = nil
	mock_safe_area = { x = 0, y = 0, w = 240, h = 180 }
	local est_hi = math.max(24, math.floor(util.dp(36)))
	mock_offline = true
	local d_tiny_off = Addons.new()
	verifyNoOverlapAndContained(d_tiny_off, "240x180 dp=1.44 offline")
	check(d_tiny_off.c_adds.h > est_hi and d_tiny_off.c_adds.scrollbar == true,
		"M1: 240x180 dp=1.44 offline retains positive body/scrollbar height (h=" .. tostring(d_tiny_off.c_adds.h) .. ", est=" .. tostring(est_hi) .. ")")
	mock_offline = false
	local d_tiny_on = Addons.new()
	verifyNoOverlapAndContained(d_tiny_on, "240x180 dp=1.44 online")
	check(d_tiny_on.c_adds.h > est_hi and d_tiny_on.c_adds.scrollbar == true,
		"M1/N1: 240x180 dp=1.44 online retains positive body/scrollbar height (h=" .. tostring(d_tiny_on.c_adds.h) .. ")")

	mock_dp_scale = 1.0
	config.settings.mobile_list_density = nil
	mock_offline = true
	mock_safe_area = { x = 10, y = 10, w = 780, h = 460 }
end

--------------------------------------------------------------------------------
-- 3. M1 + N7: Real engine.Module:listAddons() survives malformed/throwing init.lua & mount failure
--------------------------------------------------------------------------------
do
	package.loaded["engine.Module"] = nil
	package.loaded["engine.I18N"] = {}
	package.loaded["engine.Savefile"] = {}
	package.loaded["engine.ui.Base"] = {}
	package.loaded["engine.FontPackage"] = {}
	package.loaded["engine.PlayerProfile"] = {}
	package.loaded["config"] = config
	_G.engine = {
		version_nearly_same = function(a, b) return a[1] == b[1] and a[2] == b[2] end,
	}
	_G.profile = {
		isDonator = function() return true end,
		allowDLC = function() return true end,
	}
	local umount_calls = {}
	local mounted_file = nil
	_G.fs = {
		list = function(basedir)
			if basedir == "/addons/" then
				return { "tome-broken.teaa", "tome-nover.teaa", "tome-unmountable.teaa", "tome-good.teaa" }
			end
			return {}
		end,
		exists = function(p)
			return p == "/testload/init.lua"
		end,
		getRealPath = function(p) return "/real" .. p end,
		mount = function(real)
			if real == "/real/addons/tome-unmountable.teaa" then return false end
			mounted_file = real
			return true
		end,
		umount = function(real)
			umount_calls[#umount_calls + 1] = real
			mounted_file = nil
		end,
		iterate = function() return function() return nil end end,
	}
	local orig_loadfile = _G.loadfile
	_G.loadfile = function(path)
		if path == "/testload/init.lua" then
			if mounted_file == "/real/addons/tome-broken.teaa" then
				return function() error("malformed init.lua runtime error") end
			elseif mounted_file == "/real/addons/tome-nover.teaa" then
				return function() for_module = "tome"; short_name = "nover" end
			elseif mounted_file == "/real/addons/tome-good.teaa" then
				return function() for_module = "tome"; short_name = "good"; version = { 1, 7, 6 } end
			end
		end
		return orig_loadfile(path)
	end

	local RealModule = require "engine.Module"
	local ok, adds = pcall(RealModule.listAddons, RealModule, { short_name = "tome", version = { 1, 7, 6 } }, true)
	_G.loadfile = orig_loadfile

	check(ok and type(adds) == "table" and #adds == 1 and adds[1].short_name == "good",
		"M1: Module:listAddons() skips throwing/invalid init.lua and loads valid addon cleanly")
	check(ok and adds[1] and adds[1].weight == 100 and adds[1].long_name == "good",
		"M1: Module:listAddons() defaults missing weight=100 and long_name=short_name")
	local unmounted_bad = false
	for _, r in ipairs(umount_calls) do
		if r == "/real/addons/tome-unmountable.teaa" then unmounted_bad = true end
	end
	check(not unmounted_bad, "N7: Module:listAddons() does not call fs.umount when fs.mount fails")
end

print(("mobile_addon_import_60_test: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
