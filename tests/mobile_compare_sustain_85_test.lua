-- Pure LuaJIT regression tests for Batch 85:
--   Part A: Unified Safe Bag + Store Compare & Static Inscription Comparison
--     (MobileCompare.lua + ShowEquipInven.lua + ShowStore.lua)
--   Part B: Accidental Sustain-Dropped Alert & Hotbar Pulse Border
--     (Mobile.lua + HotkeysIconsDisplay.lua + PlayerHotkeys.lua + UseTalents.lua)
-- Run with: /usr/bin/luajit tests/mobile_compare_sustain_85_test.lua

local real_os_exit = os.exit
package.path = "game/engines/default/?.lua;game/engines/default/?/init.lua;game/modules/tome/?.lua;" .. package.path
table.insert(package.loaders, 2, function(name)
	if name:sub(1, 4) == "mod." then
		local rel = name:sub(5):gsub("%.", "/") .. ".lua"
		local path = "game/modules/tome/" .. rel
		local f, err = loadfile(path)
		if f then return f end
		return "\n\tno file '" .. path .. "'"
	end
end)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("[FAIL] " .. tostring(msg) .. "\n")
	end
end

local function is_ascii_only(s)
	for i = 1, #s do
		if s:byte(i) >= 0x80 then return false end
	end
	return true
end

local function count_keys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function snapshot_keys(t)
	local s = {}
	for k in pairs(t) do s[k] = true end
	return s
end

-- =========================================================================
-- Shared Harness & Strict RNG / Log / Side-Effect Traps
-- =========================================================================
local rng_calls = 0
_G.rng = {
	percent = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.percent() MUST NOT be called!")
	end,
	range = function()
		rng_calls = rng_calls + 1
		error("RNG TRAP: rng.range() MUST NOT be called!")
	end,
}

_G._t = function(s)
	if s == "self" and config.settings.locale == "zh_hans" then return "自动装填" end
	return s
end
_G.forceprint = function() end
_G.fs = { exists = function() return false end }
_G.profile = { mod = {} }
_G.config = {
	settings = {
		locale = "en_US",
		mobile_ui = true,
		screen_zoom = 1,
		mobile_hud_layout = "floating",
		mobile_hud_scale = 1.0,
		mobile_dpad_visible = true,
		mobile_move_control = "joystick",
		tome = { log_fade = 3, life_lost_warning = 30 },
	},
}
package.loaded["config"] = _G.config
package.loaded["engine.FontPackage"] = {
	getFont = function() return "/data/font/DroidSans.ttf", 16 end,
	get = function() return { list = {} } end,
}

local mock_now = 10000
local mock_safe = { x = 0, y = 0, w = 800, h = 440 }
local mock_scale = 1.0
local draw_quads = {}

local function makeMockTex(w, h)
	return {
		w = w, h = h, tw = w, th = h,
		toScreenFull = function() end,
		toScreenPrecise = function() end,
	}
end

local function utf8PxWidth(s)
	local plain = tostring(s or ""):gsub("#[^#]*#", "")
	local px, i, n = 0, 1, #plain
	while i <= n do
		local b = plain:byte(i)
		if b >= 0xF0 then px = px + 14; i = i + 4
		elseif b >= 0xE0 then px = px + 14; i = i + 3
		elseif b >= 0xC0 then px = px + 10; i = i + 2
		else px = px + 8; i = i + 1
		end
	end
	return px
end

local font_mt = {}
font_mt.__index = font_mt
function font_mt:size(s) return utf8PxWidth(s), self._h end
function font_mt:lineSkip() return self._h end
function font_mt:getStyle() return "normal" end
function font_mt:setStyle() end
function font_mt:draw(text, max_w)
	local str = tostring(text or "")
	local lines = {}
	for line in (str .. "\n"):gmatch("([^\n]*)\n") do
		local w = utf8PxWidth(line)
		lines[#lines + 1] = {
			_tex = makeMockTex(math.min(max_w or 200, w), self._h),
			w = w, h = self._h,
			_tex_w = math.max(8, w), _tex_h = self._h,
			_dduids = {},
		}
	end
	if #lines == 0 then
		lines[1] = { _tex = makeMockTex(8, self._h), w = 8, h = self._h, _tex_w = 8, _tex_h = self._h, _dduids = {} }
	end
	return lines, #lines, max_w or 200
end

local function makeMockFont(fh)
	return setmetatable({ _h = fh or 16 }, font_mt)
end

local surface_mt = {}
surface_mt.__index = surface_mt
function surface_mt:erase() end
function surface_mt:merge() end
function surface_mt:glTexture() return makeMockTex(self.w, self.h), self.w, self.h end
function surface_mt:updateTexture() end
function surface_mt:drawStringBlended(font, str, x, y)
	local tw, th = font:size(str)
	return nil, nil, nil, tw, th, x, y
end

_G.core = {
	display = {
		newFont = function(_, size) return makeMockFont(size or 16) end,
		size = function() return mock_safe.w, mock_safe.h, false, false, mock_safe.w, mock_safe.h end,
		getDisplayScale = function() return mock_scale end,
		getSafeArea = function() return mock_safe.x, mock_safe.y, mock_safe.w, mock_safe.h, 0, 0, 0, 0 end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			draw_quads[#draw_quads + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		drawQuadPart = function() end,
		loadImage = function() return nil end,
		newSurface = function(w, h) return setmetatable({ w = w, h = h }, surface_mt) end,
		glTranslate = function() end,
		glScale = function() end,
		glScissor = function() return false, 0, 0, 0, 0 end,
	},
	fov = { distance = function(x1, y1, x2, y2) return math.max(math.abs(x1 - x2), math.abs(y1 - y2)) end },
	game = { getTime = function() return mock_now end },
	key = { setClipboard = function() end, setCurrent = function() end, set_current_handler = function() end, modState = function() return false end },
	mouse = { set = function() end, getPos = function() return 0, 0 end, setCurrent = function() end, set_current_handler = function() end, setTouchMouseEvents = function() return true end },
}

local dummy_lpeg_mt = {}
local function dummy_pat() return setmetatable({ match = function() return nil end }, dummy_lpeg_mt) end
dummy_lpeg_mt.__add = dummy_pat
dummy_lpeg_mt.__sub = dummy_pat
dummy_lpeg_mt.__mul = dummy_pat
dummy_lpeg_mt.__pow = dummy_pat
dummy_lpeg_mt.__div = dummy_pat
dummy_lpeg_mt.__unm = dummy_pat
_G.util = {}
_G.lpeg = {
	P = dummy_pat, S = dummy_pat, R = dummy_pat, C = dummy_pat, Cs = dummy_pat,
	Ct = dummy_pat, Cg = dummy_pat, Cb = dummy_pat, V = dummy_pat, B = dummy_pat,
	anywhere = dummy_pat,
	locale = function() return setmetatable({}, { __index = function() return dummy_pat() end }) end,
	match = function() return nil end,
}
package.loaded["lpeg"] = _G.lpeg

require "engine.utils"
-- Preserve string color tags cleanly in mock toTString so assertions can inspect color codes
function string:toTString()
	local out = tstring{}
	local parts = {}
	for line in (tostring(self) .. "\n"):gmatch("([^\n]*)\n") do
		parts[#parts + 1] = line
	end
	for i = 1, #parts do
		if i > 1 then out:add(true) end
		if parts[i] ~= "" then out:add(parts[i]) end
	end
	return out
end
function string:tformat(...) return self:format(...) end
function string:toString() return self end

util.isMobileUI = function() return config.settings.mobile_ui == true end
util.isZhHans = function() return config.settings.locale == "zh_hans" end
util.getSafeArea = function() return { x = mock_safe.x, y = mock_safe.y, w = mock_safe.w, h = mock_safe.h } end
util.getHudSafeArea = util.getSafeArea
util.dp = function(v) return math.max(1, math.floor(v * mock_scale + 0.5)) end
util.haptic = function() end

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	ANTIQUE_WHITE = { r = 250, g = 235, b = 215 },
}

local Base = require "engine.ui.Base"
Base.ui_conf = {
	minimalist = {
		frame_shadow = { x = 0, y = 0, a = 0 },
		frame_alpha = 1,
		frame_ox1 = -4, frame_ox2 = 4, frame_oy1 = -4, frame_oy2 = 4,
		title_bar = { x = 0, y = 0, w = 8, h = 24 },
	},
}
Base.ui = "minimalist"
Base.getUITexture = function() return { t = makeMockTex(8, 8), w = 8, h = 8, tw = 8, th = 8 } end
Base.drawFontLine = function(_, font, text)
	local w = utf8PxWidth(text)
	return { t = makeMockTex(w, 16), w = w, h = 16, tw = w, th = 16 }
end
Base.makeFrame = function(_, _, w, h)
	return { w = w, h = h, a = 1, b4 = { w = 4 }, b6 = { w = 4 }, b8 = { h = 4 }, b2 = { h = 4 } }
end
Base.drawFrame = function() end
Base.textureToScreen = function() end
Base.sound = function() end

package.loaded["engine.Shader"] = { default = {} }
package.loaded["engine.Tiles"] = {
	new = function() return { use_images = true } end,
	loadImage = function() return nil end,
}
package.loaded["engine.Map"] = { TERRAIN = 1, OBJECT = 2, ACTOR = 3, TRAP = 4 }
package.loaded["engine.Entity"] = {
	new = function(t)
		t = t or {}
		t.toScreen = function() end
		return t
	end,
}

-- =========================================================================
-- PART A: Unified Safe Bag + Store Compare & Static Inscription Comparison
-- =========================================================================
do
	local MobileCompare = require "mod.class.uiset.MobileCompare"

	-- A1. Fail-closed identification & anti-spoiler display name
	local obj_missing = { name = "SECRET ARTIFACT" }
	local obj_throwing = {
		name = "SECRET THROW",
		isIdentified = function() error("boom") end,
		getName = function() error("MUST NOT CALL getName on unidentified!") end,
		getShortName = function() error("MUST NOT CALL getShortName on unidentified!") end,
	}
	local obj_false_no_unid = {
		name = "SECRET FALSE",
		isIdentified = function() return false end,
		getName = function() error("MUST NOT CALL getName on unidentified!") end,
		getShortName = function() error("MUST NOT CALL getShortName on unidentified!") end,
	}
	local obj_false_with_unid = {
		name = "SECRET RING OF DOOM",
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "shiny ~gold~ ring" end,
		getName = function() error("MUST NOT CALL getName on unidentified!") end,
		getShortName = function() error("MUST NOT CALL getShortName on unidentified!") end,
	}
	local obj_nil_id = {
		name = "SECRET NIL",
		isIdentified = function() return nil end,
		getName = function() error("MUST NOT CALL getName on unidentified!") end,
	}
	local obj_identified = {
		name = "Ring of Power",
		isIdentified = function() return true end,
		getName = function(self) return self.name end,
	}

	check(MobileCompare.isObjectIdentifiedSafe(obj_missing) == false, "isIdentified missing fails closed to false")
	check(MobileCompare.isObjectIdentifiedSafe(obj_throwing) == false, "isIdentified throwing fails closed to false")
	check(MobileCompare.isObjectIdentifiedSafe(obj_false_no_unid) == false, "isIdentified false fails closed to false")
	check(MobileCompare.isObjectIdentifiedSafe(obj_nil_id) == false, "isIdentified nil fails closed to false")
	check(MobileCompare.isObjectIdentifiedSafe(obj_identified) == true, "isIdentified true returns true")

	config.settings.locale = "en_US"
	check(MobileCompare.getSafeObjectDisplayName(obj_missing) == "Unidentified item",
		"Missing isIdentified never leaks raw .name")
	check(MobileCompare.getSafeObjectDisplayName(obj_throwing) == "Unidentified item",
		"Throwing isIdentified never calls getName or leaks raw .name")
	check(MobileCompare.getSafeObjectDisplayName(obj_false_no_unid) == "Unidentified item",
		"Unidentified without getUnidentifiedName falls back cleanly without calling getName")
	local unid_disp = MobileCompare.getSafeObjectDisplayName(obj_false_with_unid)
	check(unid_disp == "shiny gold ring" and not unid_disp:find("DOOM", 1, true),
		"Unidentified uses sanitized getUnidentifiedName without calling getName (got " .. tostring(unid_disp) .. ")")
	config.settings.locale = "zh_hans"
	check(MobileCompare.getSafeObjectDisplayName(obj_false_no_unid) == "未鉴定物品",
		"Chinese fallback for unidentified item")
	config.settings.locale = "en_US"

	-- A2. Mixed identified/unidentified multi-slot wearable compare targets & summary
	local ring_id = {
		name = "Copper Ring",
		isIdentified = function() return true end,
		getName = function(self) return self.name end,
		wornInven = function() return "FINGER" end,
	}
	local ring_unid = {
		name = "SECRET ARTIFACT RING",
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "banded ring" end,
		getName = function() error("MUST NOT CALL getName on unidentified worn ring!") end,
		wornInven = function() return "FINGER" end,
	}
	local bag_ring_id = {
		name = "Steel Ring",
		isIdentified = function() return true end,
		getName = function(self) return self.name end,
		wornInven = function() return "FINGER" end,
	}
	local bag_ring_unid = {
		name = "SECRET BAG RING",
		isIdentified = function() return false end,
		getUnidentifiedName = function() return "dull ring" end,
		getName = function() error("MUST NOT CALL getName on unidentified bag ring!") end,
		wornInven = function() return "FINGER" end,
	}

	-- Trap actor.__inscription_data_fake writes and talent info()/preUseTalent() calls!
	local fake_mutations = 0
	local actor_backing = {
		name = "Hero",
		inven_def = {
			{ short_name = "FINGER", name = "Finger" },
		},
		inven = {
			FINGER = { worn = true, max = 2, [1] = ring_id, [2] = ring_unid },
		},
		getInven = function(self, slot) return self.inven[slot] end,
		max_inscriptions = 3,
		inscriptions = {
			[1] = "INFUSION:_HEALING_1",
			[2] = "RUNE:_SHIELDING_2",
			[3] = "INFUSION:_WILD_3",
		},
		inscriptions_data = {
			["INFUSION:_HEALING_1"] = { cooldown = 13, heal = 110, use_stat_mod = 2 },
			["RUNE:_SHIELDING_2"] = { cooldown = 15, power = 160, dur = 4, use_stat_mod = 3 },
			["INFUSION:_WILD_3"] = { cooldown = 14, dur = 3, power = 18 },
		},
		talents_def = {
			["T_INFUSION:_HEALING_1"] = {
				name = "Healing Infusion",
				info = function() error("TRAP: dynamic talent info() MUST NOT be called!") end,
			},
			["T_RUNE:_SHIELDING_2"] = {
				name = "Shielding Rune",
				info = function() error("TRAP: dynamic talent info() MUST NOT be called!") end,
			},
			["T_INFUSION:_WILD_3"] = {
				name = "Wild Infusion",
				info = function() error("TRAP: dynamic talent info() MUST NOT be called!") end,
			},
		},
		preUseTalent = function() error("TRAP: preUseTalent() MUST NOT be called!") end,
	}
	local actor = setmetatable(actor_backing, {
		__newindex = function(t, k, v)
			if k == "__inscription_data_fake" then
				fake_mutations = fake_mutations + 1
				error("TRAP: MUST NEVER mutate actor.__inscription_data_fake!")
			end
			rawset(t, k, v)
		end,
	})

	local targets_id = MobileCompare.getCompareTargets(actor, bag_ring_id, false)
	check(targets_id ~= nil and #targets_id == 1 and targets_id[1] == ring_id,
		"Mixed multi-slot rings compare ONLY against identified ring_id (excludes unidentified ring_unid)")
	check(MobileCompare.getCompareTargets(actor, bag_ring_unid, false) == nil,
		"Unidentified selected item returns nil compare target (never force_compare)")
	check(MobileCompare.getCompareTargets(actor, ring_id, true) == nil,
		"Worn ring excludes itself (and unidentified sibling) cleanly")

	config.settings.locale = "en_US"
	local wear_sum_en = MobileCompare.buildCompareSummary(actor, bag_ring_id, false)
	check(wear_sum_en == "Compare: Finger[1] Copper Ring | Finger (unid, skipped) banded ring",
		"Wearable summary numbers only actual targets and marks skipped unid slot (got: " .. tostring(wear_sum_en) .. ")")
	check(is_ascii_only(wear_sum_en), "English wearable summary is 100% ASCII")
	check(not wear_sum_en:find("SECRET", 1, true), "Wearable summary leaks zero secrets")
	check(MobileCompare.buildCompareSummary(actor, bag_ring_unid, false) == nil,
		"Unidentified selected item produces nil compare summary")

	config.settings.locale = "zh_hans"
	local wear_sum_zh = MobileCompare.buildCompareSummary(actor, bag_ring_id, false)
	check(wear_sum_zh ~= nil and wear_sum_zh:find("对比：", 1, true) ~= nil and not wear_sum_zh:find("SECRET", 1, true),
		"Chinese wearable summary formats safely without secret leak")

	-- A worn item needs another identified target for its summary to appear.
	actor.inven.FINGER[2] = bag_ring_id
	local self_zh = MobileCompare.buildCompareSummary(actor, ring_id, true)
	check(self_zh and self_zh:find("Finger (当前)", 1, true), "Chinese worn ring self label")
	config.settings.locale = "en_US"
	local self_en = MobileCompare.buildCompareSummary(actor, ring_id, true)
	check(self_en and self_en:find("Finger (self)", 1, true), "English worn ring self label")
	actor.inven.FINGER[2] = ring_unid

	-- A3. Static inscription comparison (Healing Infusion, Shielding Rune, non-matching, unusual, unid)
	local heal_scroll = {
		name = "healing infusion",
		isIdentified = function() return true end,
		inscription_talent = "INFUSION:_HEALING",
		inscription_data = { cooldown = 10, heal = 140, use_stat_mod = 2 },
	}
	local heal_sum = MobileCompare.buildCompareSummary(actor, heal_scroll, false)
	check(heal_sum ~= nil, "Healing Infusion produces static compare summary")
	check(heal_sum:find("Compare Inscription [1] Healing Infusion:", 1, true) ~= nil,
		"Matches same-talent slot [1] Healing Infusion: " .. tostring(heal_sum))
	check(heal_sum:find("CD 10(#LIGHT_GREEN#-3#LAST#)", 1, true) ~= nil,
		"Lower cooldown colored #LIGHT_GREEN# (-3): " .. tostring(heal_sum))
	check(heal_sum:find("Heal 140(#LIGHT_GREEN#+30#LAST#)", 1, true) ~= nil,
		"Higher heal colored #LIGHT_GREEN# (+30): " .. tostring(heal_sum))
	check(not heal_sum:find("Other slots:", 1, true)
		and not heal_sum:find("Shielding Rune", 1, true)
		and not heal_sum:find("Wild Infusion", 1, true),
		"Batch 105b: omits unrelated engraved slots from compare header: " .. tostring(heal_sum))
	check(is_ascii_only(heal_sum), "English inscription compare summary is 100% ASCII")

	-- Multiple matching same-kind engraved slots are both compared cleanly
	actor_backing.inscriptions[3] = "INFUSION:_HEALING_3"
	actor_backing.inscriptions_data["INFUSION:_HEALING_3"] = { cooldown = 12, heal = 160 }
	local multi_heal_sum = MobileCompare.buildCompareSummary(actor, heal_scroll, false)
	check(multi_heal_sum ~= nil
		and multi_heal_sum:find("Compare Inscription [1] Healing Infusion:", 1, true) ~= nil
		and multi_heal_sum:find("Compare Inscription [3] ", 1, true) ~= nil
		and not multi_heal_sum:find("Shielding Rune", 1, true),
		"Multiple same-kind engraved slots compared without unrelated slots: " .. tostring(multi_heal_sum))
	actor_backing.inscriptions[3] = "INFUSION:_WILD_3"
	actor_backing.inscriptions_data["INFUSION:_HEALING_3"] = nil

	-- Shielding Rune: worse CD (#LIGHT_RED#), higher power (#LIGHT_GREEN#), higher dur (neutral #LIGHT_BLUE#!)
	local shield_scroll = {
		name = "shielding rune",
		isIdentified = function() return true end,
		inscription_talent = "RUNE:_SHIELDING",
		inscription_data = { cooldown = 18, power = 210, dur = 5, use_stat_mod = 3 },
	}
	local shd_sum = MobileCompare.buildCompareSummary(actor, shield_scroll, false)
	check(shd_sum ~= nil, "Shielding Rune produces static compare summary")
	check(shd_sum:find("CD 18(#LIGHT_RED#+3#LAST#)", 1, true) ~= nil,
		"Higher cooldown colored #LIGHT_RED# (+3): " .. tostring(shd_sum))
	check(shd_sum:find("Shield 210(#LIGHT_GREEN#+50#LAST#)", 1, true) ~= nil,
		"Higher shield colored #LIGHT_GREEN# (+50): " .. tostring(shd_sum))
	check(shd_sum:find("Dur 5(#LIGHT_BLUE#+1#LAST#)", 1, true) ~= nil,
		"Ambiguous dur field uses neutral #LIGHT_BLUE# color: " .. tostring(shd_sum))

	-- Non-matching inscription (Blink Rune) returns nil (no unrelated engraved slot clutter)
	actor_backing.inscriptions[3] = nil
	local blink_scroll = {
		name = "blink rune",
		isIdentified = function() return true end,
		inscription_talent = "RUNE:_BLINK",
		inscription_data = { cooldown = 12, range = 7 },
	}
	local blink_sum = MobileCompare.buildCompareSummary(actor, blink_scroll, false)
	check(blink_sum == nil,
		"Batch 105b: non-matching inscription returns nil instead of dumping unrelated slots (got: " .. tostring(blink_sum) .. ")")
	actor_backing.inscriptions[3] = "INFUSION:_WILD_3"

	-- Unusual / non-numeric inscription_data degrades gracefully without errors
	local weird_scroll = {
		name = "weird infusion",
		isIdentified = function() return true end,
		inscription_talent = "INFUSION:_HEALING",
		inscription_data = { cooldown = "not-a-number", custom_tbl = {} },
	}
	local weird_sum = MobileCompare.buildCompareSummary(actor, weird_scroll, false)
	check(type(weird_sum) == "string" and weird_sum:find("Compare Inscription [1] Healing Infusion", 1, true) ~= nil,
		"Unusual inscription_data degrades gracefully to slot header without errors")

	-- Unidentified inscription scroll returns nil summary
	local unid_scroll = {
		name = "SECRET HEAL SCROLL",
		isIdentified = function() return false end,
		inscription_talent = "INFUSION:_HEALING",
		inscription_data = { cooldown = 8, heal = 999 },
	}
	check(MobileCompare.buildCompareSummary(actor, unid_scroll, false) == nil,
		"Unidentified inscription scroll returns nil compare summary")
	check(fake_mutations == 0, "ZERO mutations to actor.__inscription_data_fake")

	-- A4. Wire-through into REAL ShowStore:updateMobileDetail & ShowEquipInven:updateMobileDetail
	-- Stub minimal dialog UI dependencies so ShowStore and ShowEquipInven load cleanly
	package.loaded["engine.ui.Dialog"] = { init = function() end }
	package.loaded["engine.ui.Button"] = { new = function(t) return t end }
	package.loaded["engine.ui.Inventory"] = { new = function(t) return t end }
	package.loaded["engine.ui.Separator"] = { new = function(t) return t end }
	package.loaded["engine.ui.Textzone"] = { new = function(t) return t end }
	package.loaded["engine.ui.TextzoneList"] = { new = function(t) return t end }
	package.loaded["engine.ui.EquipDoll"] = { new = function(t) return t end }
	package.loaded["engine.ui.Tab"] = { new = function(t) return t end }
	package.loaded["engine.ui.ListColumns"] = { new = function(t) return t end }
	package.loaded["engine.dialogs.GetQuantity"] = {}

	local ShowStore = require "mod.dialogs.ShowStore"
	local ShowEquipInven = require "mod.dialogs.ShowEquipInven"

	local function makeDescSpyObj(base_tbl)
		local calls = {}
		base_tbl.getDesc = function(self, name_param, compare_with)
			calls[#calls + 1] = {
				force_compare = name_param and name_param.force_compare or false,
				compare_with = compare_with,
			}
			return tstring{ "BASE DESC" }
		end
		return base_tbl, calls
	end

	local function makeDescZone()
		local z = { switched = nil, last_force = nil, erased = 0, switch_calls = 0 }
		function z:erase() self.erased = self.erased + 1 end
		function z:switchItem(item, desc, force)
			self.switch_calls = self.switch_calls + 1
			self.switched = desc
			self.last_force = force
		end
		return z
	end

	_G.game = { player = actor }

	local store_dlg = setmetatable({ is_mobile = true, actor_actor = actor, c_desc = makeDescZone() }, { __index = ShowStore })
	local bag_dlg = setmetatable({
		is_mobile = true,
		mobile_compare = true,
		equip_actor = actor,
		inven_actor = actor,
		c_desc = makeDescZone(),
	}, { __index = ShowEquipInven })

	-- R1-M1: Fail-closed unidentified detail rendering in BOTH ShowStore and ShowEquipInven!
	-- Models production Object:getName()/getDesc() where missing/throwing isIdentified crashes
	-- and false/nil without unided_name leaks raw self.name!
	local function makeProdUnidObj(name, mode)
		local dyn_calls = { getDesc = 0, getName = 0, getShortName = 0 }
		local obj = {
			name = name,
			wornInven = function() return "FINGER" end,
			getName = function(self)
				dyn_calls.getName = dyn_calls.getName + 1
				if not self:isIdentified() then
					return self.unided_name or self.name -- production Object:getName fallback leak!
				end
				return self.name
			end,
			getShortName = function(self)
				dyn_calls.getShortName = dyn_calls.getShortName + 1
				return self:getName()
			end,
			getDesc = function(self)
				dyn_calls.getDesc = dyn_calls.getDesc + 1
				return tstring{ self:getName() }
			end,
		}
		if mode == "throwing" then
			obj.isIdentified = function() error("isIdentified exploded") end
		elseif mode == "false_no_unid" then
			obj.isIdentified = function() return false end
		elseif mode == "nil_no_unid" then
			obj.isIdentified = function() return nil end
		elseif mode == "false_with_unid" then
			obj.isIdentified = function() return false end
			obj.getUnidentifiedName = function() return "plain sword" end
		end
		return obj, dyn_calls
	end

	for _, mode in ipairs({ "missing", "throwing", "false_no_unid", "nil_no_unid", "false_with_unid" }) do
		local uo, ucalls = makeProdUnidObj("SECRET ARTIFACT " .. mode, mode)
		store_dlg:updateMobileDetail({ object = uo })
		local st_str = store_dlg.c_desc.switched:toString()
		check(ucalls.getDesc == 0 and ucalls.getName == 0 and ucalls.getShortName == 0,
			("ShowStore mobile (%s): NEVER calls getDesc/getName/getShortName"):format(mode))
		check(not st_str:find("SECRET", 1, true) and not st_str:find("Compare", 1, true),
			("ShowStore mobile (%s): zero SECRET leak & no compare header"):format(mode))
		check(store_dlg.c_desc.last_force == true,
			("ShowStore mobile (%s): switchItem passes force=true (R2-N1)"):format(mode))

		bag_dlg:updateMobileDetail({ object = uo, inven = nil })
		local bg_str = bag_dlg.c_desc.switched:toString()
		check(ucalls.getDesc == 0 and ucalls.getName == 0 and ucalls.getShortName == 0,
			("ShowEquipInven mobile (%s): NEVER calls getDesc/getName/getShortName"):format(mode))
		check(not bg_str:find("SECRET", 1, true) and not bg_str:find("Compare", 1, true),
			("ShowEquipInven mobile (%s): zero SECRET leak & no compare header"):format(mode))
		if mode == "false_with_unid" then
			check(st_str:find("plain sword", 1, true) ~= nil and bg_str:find("plain sword", 1, true) ~= nil,
				"Unidentified item with getUnidentifiedName displays safe unidentified name")
		end
	end

	-- ShowStore (mobile): identified shop ring -> filtered compare_with (only ring_id), safe multi-slot header, force=true
	local shop_ring, shop_ring_calls = makeDescSpyObj({
		name = "Gold Ring",
		isIdentified = function() return true end,
		getName = function(self) return self.name end,
		wornInven = function() return "FINGER" end,
	})
	store_dlg:updateMobileDetail({ object = shop_ring })
	check(#shop_ring_calls == 1 and shop_ring_calls[1].force_compare == true
		and #shop_ring_calls[1].compare_with == 1 and shop_ring_calls[1].compare_with[1] == ring_id,
		"ShowStore mobile: identified shop ring filters out unidentified worn ring from compare_with")
	check(store_dlg.c_desc.last_force == true, "ShowStore mobile: wearable switchItem passes force=true (R2-N1)")
	local store_ring_str = store_dlg.c_desc.switched:toString()
	check(store_ring_str:find("Compare: Finger[1] Copper Ring | Finger (unid, skipped) banded ring", 1, true) ~= nil,
		"ShowStore mobile: prepends safe multi-slot summary header")

	-- R2-N1: ShowStore string-desc item passes force=true on repeated selection
	store_dlg:updateMobileDetail({ data = { desc = "Store service description" } })
	check(store_dlg.c_desc.last_force == true, "ShowStore mobile: item.data.desc switchItem passes force=true (R2-N1)")

	-- R1-M2: Identified inscription scroll in BOTH ShowStore and ShowEquipInven MUST preserve
	-- pre-existing actor.__inscription_data_fake sentinel and call 0 dynamic short_info/info/preUseTalent/getDesc/getName!
	local SENTINEL = { sentinel = true }
	rawset(actor_backing, "__inscription_data_fake", SENTINEL)
	local inscr_dyn_calls = { getDesc = 0, getName = 0, short_info = 0, info = 0 }
	actor_backing.talents_def["T_INFUSION:_HEALING_1"].short_info = function()
		inscr_dyn_calls.short_info = inscr_dyn_calls.short_info + 1
		error("TRAP: short_info() MUST NOT be called!")
	end
	local shop_scroll = {
		name = "healing infusion",
		subtype = "infusion",
		encumber = 0.1,
		isIdentified = function() return true end,
		inscription_talent = "INFUSION:_HEALING",
		inscription_data = { cooldown = 11, heal = 150 },
		getName = function(self, opts)
			if not opts or not opts.no_add_name then
				inscr_dyn_calls.getName = inscr_dyn_calls.getName + 1
				actor.__inscription_data_fake = nil
				error("TRAP: Object:getName() without no_add_name MUST NOT be called on inscription scroll!")
			end
			return self.name
		end,
		getDesc = function()
			inscr_dyn_calls.getDesc = inscr_dyn_calls.getDesc + 1
			actor.__inscription_data_fake = nil
			error("TRAP: Object:getDesc() MUST NOT be called on inscription scroll!")
		end,
	}
	store_dlg:updateMobileDetail({ object = shop_scroll })
	check(rawget(actor_backing, "__inscription_data_fake") == SENTINEL,
		"ShowStore mobile: pre-set actor.__inscription_data_fake SENTINEL 100% preserved (R1-M2)")
	check(store_dlg.c_desc.last_force == true, "ShowStore mobile: inscription switchItem passes force=true")
	local store_scroll_str = store_dlg.c_desc.switched:toString()
	check(store_scroll_str:find("Compare Inscription [1] Healing Infusion:", 1, true) ~= nil
		and store_scroll_str:find("CD 11(#LIGHT_GREEN#-2#LAST#)", 1, true) ~= nil
		and store_scroll_str:find("Heal 150(#LIGHT_GREEN#+40#LAST#)", 1, true) ~= nil
		and store_scroll_str:find("Cooldown: 11", 1, true) ~= nil
		and store_scroll_str:find("Heal 150 life", 1, true) ~= nil
		and not store_scroll_str:find("Base:", 1, true)
		and not store_scroll_str:find("Fields:", 1, true),
		"ShowStore mobile: renders static inscription detail & comparison cleanly")

	bag_dlg.mobile_compare = true
	bag_dlg:updateMobileDetail({ object = shop_scroll, inven = nil })
	check(rawget(actor_backing, "__inscription_data_fake") == SENTINEL,
		"ShowEquipInven mobile (compare ON): pre-set actor.__inscription_data_fake SENTINEL 100% preserved (R1-M2)")
	local bag_scroll_str = bag_dlg.c_desc.switched:toString()
	check(bag_scroll_str:find("Compare Inscription [1] Healing Infusion:", 1, true) ~= nil
		and bag_scroll_str:find("Cooldown: 11", 1, true) ~= nil
		and bag_scroll_str:find("Heal 150 life", 1, true) ~= nil
		and not bag_scroll_str:find("Base:", 1, true),
		"ShowEquipInven mobile (compare ON): renders static inscription detail & comparison")

	bag_dlg.mobile_compare = false
	bag_dlg:updateMobileDetail({ object = shop_scroll, inven = nil })
	check(rawget(actor_backing, "__inscription_data_fake") == SENTINEL,
		"ShowEquipInven mobile (compare OFF): pre-set actor.__inscription_data_fake SENTINEL 100% preserved (R1-M2)")
	local bag_off_str = bag_dlg.c_desc.switched:toString()
	check(not bag_off_str:find("Compare Inscription", 1, true)
		and bag_off_str:find("Cooldown: 11", 1, true) ~= nil
		and bag_off_str:find("Heal 150 life", 1, true) ~= nil
		and not bag_off_str:find("Base:", 1, true),
		"ShowEquipInven mobile (compare OFF): omits comparison header while rendering static detail")
	check(inscr_dyn_calls.getDesc == 0 and inscr_dyn_calls.getName == 0 and inscr_dyn_calls.short_info == 0 and inscr_dyn_calls.info == 0,
		"R1-M2: ZERO calls to getDesc/getName/short_info/info on inscription scrolls")
	rawset(actor_backing, "__inscription_data_fake", nil)

	-- ShowStore (desktop): is_mobile=false is a complete no-op
	local desk_store = setmetatable({ is_mobile = false, actor_actor = actor, c_desc = makeDescZone() }, { __index = ShowStore })
	desk_store:updateMobileDetail({ object = shop_ring })
	check(desk_store.c_desc.erased == 0 and desk_store.c_desc.switched == nil,
		"ShowStore desktop (is_mobile=false): updateMobileDetail is 100% untouched no-op")

	-- Desktop ShowEquipInven (is_mobile=false): _getMobileCompareTarget & _buildMobileCompareSummary return nil
	bag_dlg.is_mobile = false
	bag_dlg.mobile_compare = true
	check(bag_dlg:_getMobileCompareTarget(bag_ring_id, false) == nil,
		"ShowEquipInven desktop: _getMobileCompareTarget returns nil")
	check(bag_dlg:_buildMobileCompareSummary(bag_ring_id, false) == nil,
		"ShowEquipInven desktop: _buildMobileCompareSummary returns nil")

	check(fake_mutations == 0 and rng_calls == 0, "Part A: ZERO actor.__inscription_data_fake mutation & ZERO RNG")
end

-- =========================================================================
-- PART B: Accidental Sustain-Dropped Alert & Hotbar Border Pulse
-- =========================================================================
do
	local MinimalistStub = {
		init = function(self)
			self.places = { gamelog = { x = 8, y = 200, w = 260, h = 96, a = 1 } }
			self.sizes = {}
			self.locked = true
		end,
		activate = function() end,
		setupMouse = function() end,
		display = function() end,
		displayHotkeys = function(self)
			local hk = self.layout and self.layout.hotkeys
			if hk and game and game.mouse and not game.mouse:getZone("hotkeys") then
				game.mouse:registerZone(hk.x, hk.y, hk.w, hk.h, function() end, nil, "hotkeys")
			end
		end,
		displayGameLog = function() end,
		resetPlaces = function(self)
			self.places = self.places or { gamelog = { x = 8, y = 200, w = 260, h = 96, a = 1 } }
		end,
	}
	package.loaded["mod.class.uiset.Minimalist"] = MinimalistStub
	package.loaded["engine.LogDisplay"] = {}
	package.loaded["engine.TouchManager"] = nil

	local Mouse = require "engine.Mouse"
	local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
	local PlayerHotkeys = require "engine.interface.PlayerHotkeys"
	local Mobile = require "mod.class.uiset.Mobile"

	local log_writes = 0
	local use_talent_calls = 0
	local pre_use_calls = 0

	local function makeSustainPlayer(name, sustains)
		local p = {
			name = name,
			life = 100, max_life = 100, die_at = 0, dead = false,
			x = 5, y = 5, level = 15, money = 50,
			changed = true,
			hotkey_page = 1,
			nb_hotkey_pages = 3,
			hotkey = {
				[1] = { "talent", "T_SHIELD_WALL" },
				[2] = { "talent", "T_ARCANE_POWER" },
				[3] = { "talent", "T_PREMONITION" },
			},
			sustain_talents = {},
			talents_cd = {},
			talents_def = {
				T_SHIELD_WALL = { id = "T_SHIELD_WALL", name = "Shield Wall", mode = "sustained", display_entity = { toScreen = function() end } },
				T_ARCANE_POWER = { id = "T_ARCANE_POWER", name = "Arcane Power", mode = "sustained", display_entity = { toScreen = function() end } },
				T_PREMONITION = { id = "T_PREMONITION", name = "Premonition", mode = "sustained", display_entity = { toScreen = function() end } },
				T_HIDDEN_POOL = { id = "T_HIDDEN_POOL", name = "Hidden Pool", mode = "sustained", hide = "always" },
			},
			getTalentFromId = function(self, tid) return self.talents_def[tid] end,
			isTalentCoolingDown = function() return false end,
			isTalentActive = function(self, tid) return self.sustain_talents[tid] ~= nil end,
			preUseTalent = function()
				pre_use_calls = pre_use_calls + 1
				return true
			end,
			useTalent = function(self, tid)
				use_talent_calls = use_talent_calls + 1
				-- Simulate manual toggle off
				if self.sustain_talents[tid] then
					self.sustain_talents[tid] = nil
				else
					self.sustain_talents[tid] = { active = true }
				end
				return true
			end,
			activateHotkey = PlayerHotkeys.activateHotkey,
			hotkeyTalent = PlayerHotkeys.hotkeyTalent,
		}
		for tid, v in pairs(sustains or {}) do p.sustain_talents[tid] = v end
		return p
	end

	config.settings.mobile_ui = true
	config.settings.locale = "en_US"
	mock_now = 50000

	local mouse = Mouse.new()
	local p1 = makeSustainPlayer("Hero", {
		T_SHIELD_WALL = { id = 1 },
		T_ARCANE_POWER = { id = 2 },
		T_PREMONITION = { id = 3 },
	})
	local golem = makeSustainPlayer("Golem", { T_SHIELD_WALL = { id = 1 } })

	local p1_keys_before = snapshot_keys(p1)
	local p1_count_before = count_keys(p1)

	local game_obj = {
		w = 800, h = 440, turn = 20,
		player = p1,
		dialogs = {},
		key = { triggerVirtual = function() end, formatKeyString = function() return "" end, findBoundKeys = function() return "" end },
		mouse = mouse,
		target = { target = {} },
		level = { map = nil },
		log = function() log_writes = log_writes + 1 end,
		registerDialog = function() end,
		unregisterDialog = function() end,
		saveSettings = function() return true end,
	}
	_G.game = game_obj
	local game_keys_before = snapshot_keys(game_obj)
	local game_count_before = count_keys(game_obj)

	local mob = Mobile.new()
	local hd = HotkeysIconsDisplay.new(p1, 0, 0, 320, 64, { 0, 0, 0 }, nil, 10, 40, 40)
	mob.hotkeys_display = hd
	mob.hotkeys_display_icons = hd
	game_obj.uiset = mob
	game_keys_before.uiset = true
	game_count_before = game_count_before + 1

	-- Build initial HotkeysIconsDisplay items once
	hd:display()
	local pre_use_after_hd_init = pre_use_calls

	-- B1. Initial load & actor switch with active sustains -> ZERO false alerts!
	local d0 = mob:updateSustainWatch(p1, mock_now)
	check(d0 == nil, "Initial load with active sustains emits 0 alerts")
	local toast_on, _ = mob:isSustainToastActive(mock_now, p1)
	check(toast_on == false and hd.mobile_dropped_sustains == nil,
		"No toast or hotbar pulse on initial load")

	-- Switch to golem (different active sustains) -> ZERO false alerts!
	game_obj.player = golem
	local d_sw = mob:updateSustainWatch(golem, mock_now + 100)
	check(d_sw == nil and not mob:isSustainToastActive(mock_now + 100, golem),
		"Actor switch (player -> golem) emits 0 false alerts")
	-- Switch back to p1 -> ZERO false alerts!
	game_obj.player = p1
	check(mob:updateSustainWatch(p1, mock_now + 200) == nil, "Switch back to p1 emits 0 false alerts")

	-- B2. Single unexpected dispel (T_SHIELD_WALL dropped directly) -> merged alert + hotbar pulse!
	p1.sustain_talents.T_SHIELD_WALL = nil
	local t_drop1 = mock_now + 300
	local dropped1 = mob:updateSustainWatch(p1, t_drop1)
	check(dropped1 ~= nil and #dropped1 == 1 and dropped1[1].id == "T_SHIELD_WALL",
		"Unexpected single dispel detected cleanly")
	local on1, txt1 = mob:isSustainToastActive(t_drop1 + 100, p1)
	check(on1 == true and txt1 == "Sustain off: Shield Wall",
		"Single dispel toast text accurate (got: " .. tostring(txt1) .. ")")
	check(is_ascii_only(txt1), "English sustain-dropped toast is 100% ASCII")
	check(hd.mobile_dropped_sustains ~= nil and hd.mobile_dropped_sustains.T_SHIELD_WALL == t_drop1 + Mobile.SUSTAIN_HOTBAR_PULSE_MS,
		"HotkeysIconsDisplay receives mobile_dropped_sustains for T_SHIELD_WALL")

	-- Verify real HotkeysIconsDisplay:toScreen() draws pulsing amber border quads for slot 1!
	mock_now = t_drop1 + 200
	p1.changed = false -- proves no mutation of p1.changed needed!
	draw_quads = {}
	hd:toScreen()
	local amber_quads = 0
	for _, q in ipairs(draw_quads) do
		if q.r == 245 and q.g == 145 and q.b == 38 and q.a > 0 then
			amber_quads = amber_quads + 1
		end
	end
	check(amber_quads == 4, "HotkeysIconsDisplay:toScreen() draws 4 pulsing amber border quads on dropped sustain slot (got " .. amber_quads .. ")")

	-- Re-activating the sustain immediately clears the hotbar highlight!
	p1.sustain_talents.T_SHIELD_WALL = { id = 11 }
	mob:updateSustainWatch(p1, t_drop1 + 400)
	check(hd.mobile_dropped_sustains == nil, "Re-activating sustain immediately clears mobile_dropped_sustains")
	draw_quads = {}
	hd:toScreen()
	local amber_after_react = 0
	for _, q in ipairs(draw_quads) do
		if q.r == 245 and q.g == 145 and q.b == 38 then amber_after_react = amber_after_react + 1 end
	end
	check(amber_after_react == 0, "HotkeysIconsDisplay draws 0 amber quads once sustain is reactivated")

	-- B3. Multi-sustain dispel (3 sustains dropped simultaneously) -> single merged alert in en_US & zh_hans!
	p1.sustain_talents.T_SHIELD_WALL = nil
	p1.sustain_talents.T_ARCANE_POWER = nil
	p1.sustain_talents.T_PREMONITION = nil
	local t_multi = t_drop1 + 1000
	local dropped3 = mob:updateSustainWatch(p1, t_multi)
	check(dropped3 ~= nil and #dropped3 == 3, "Multi-sustain dispel detects all 3 dropped sustains")
	local on3, txt3 = mob:isSustainToastActive(t_multi + 50, p1)
	check(on3 == true and txt3 == "3 sustains off: Arcane Power...",
		"Multi-sustain en_US merged toast accurate (got: " .. tostring(txt3) .. ")")
	check(is_ascii_only(txt3), "Multi-sustain en_US toast is 100% ASCII")

	-- Chinese multi-sustain format
	config.settings.locale = "zh_hans"
	p1.sustain_talents.T_SHIELD_WALL = { id = 1 }
	p1.sustain_talents.T_ARCANE_POWER = { id = 2 }
	mob:updateSustainWatch(p1, t_multi + 200)
	p1.sustain_talents.T_SHIELD_WALL = nil
	p1.sustain_talents.T_ARCANE_POWER = nil
	mob:updateSustainWatch(p1, t_multi + 300)
	local on_zh, txt_zh = mob:isSustainToastActive(t_multi + 350, p1)
	check(on_zh == true and txt_zh:find("2 个维持技失效：", 1, true) ~= nil,
		"Multi-sustain zh_hans merged toast accurate (got: " .. tostring(txt_zh) .. ")")
	config.settings.locale = "en_US"

	-- B4. Outcome-driven intentional sustain deactivation (R1-M3 + R2-M1 + R1-M4) with REAL ActorTalents:useTalent/forceUseTalent!
	p1.sustain_talents.T_SHIELD_WALL = { id = 1 }
	p1.sustain_talents.T_ARCANE_POWER = { id = 2 }
	p1.sustain_talents.T_PREMONITION = { id = 3 }
	local t_int = t_multi + 5000 -- past previous toast/pulse expiry
	mob:updateSustainWatch(p1, t_int)
	check(not mob:isSustainToastActive(t_int, p1) and hd.mobile_dropped_sustains == nil,
		"Previous alerts expired cleanly before intentional toggle tests")

	-- 4a: Real PlayerHotkeys:hotkeyTalent manual toggle off
	mock_now = t_int + 100
	p1:hotkeyTalent("T_ARCANE_POWER")
	local d_int2 = mob:updateSustainWatch(p1, mock_now + 10)
	check(d_int2 == nil and not mob:isSustainToastActive(mock_now + 10, p1) and hd.mobile_dropped_sustains == nil,
		"Manual toggle via real PlayerHotkeys:hotkeyTalent emits 0 alerts")

	-- 4b: Real Mobile hotbar slot tap (slot 3 = T_PREMONITION)
	mob:displayHotkeys(1, mob.layout.hotkeys.x, mob.layout.hotkeys.y)
	local hk = mob.layout.hotkeys
	local hz = mouse:getZone("hotkeys")
	local slot_s = hk.slot_s or 40
	local s3_x = hk.x + math.floor(slot_s * 2.5)
	local s3_y = hk.y + math.floor(slot_s * 0.5)
	mock_now = t_int + 200
	hz.on_press(true, s3_x, s3_y, nil, "hk_s3")
	hz.on_press(false, s3_x, s3_y, nil, "hk_s3")
	hz.fct("left", s3_x, s3_y, 0, 0, s3_x - hk.x, s3_y - hk.y, "button")
	local d_int3 = mob:updateSustainWatch(p1, mock_now + 10)
	check(p1.sustain_talents.T_PREMONITION == nil, "Hotbar tap toggled T_PREMONITION off")
	check(d_int3 == nil and not mob:isSustainToastActive(mock_now + 10, p1) and hd.mobile_dropped_sustains == nil,
		"Manual toggle via Mobile hotbar tap emits 0 alerts")

	-- 4c: Real ActorTalents:useTalent + forceUseTalent coroutine confirmation probes (R1-M4)
	--     PLUS Mobile buff-deactivation dialogs (R1-M3 + R2-M1) & UseTalents!
	do
		local ActorTalents = require "engine.interface.ActorTalents"
		local pending_confirm_cb = nil
		local popup_queue = {}
		local DialogMock = {
			yesnoPopup = function(_, title, msg, cb)
				pending_confirm_cb = cb
				popup_queue[#popup_queue + 1] = { kind = "yesno", title = title, msg = msg, cb = cb }
			end,
			yesnoLongPopup = function(_, title, msg, w, cb)
				popup_queue[#popup_queue + 1] = { kind = "yesnoLong", title = title, msg = msg, cb = cb }
			end,
			listPopup = function(_, title, msg, items, w, h, cb)
				popup_queue[#popup_queue + 1] = { kind = "list", title = title, items = items, cb = cb }
			end,
		}
		package.loaded["engine.ui.Dialog"] = DialogMock

		local t_sw_def = {
			id = "T_SHIELD_WALL", name = "Shield Wall", mode = "sustained",
			activate = function() return { active = true } end,
			deactivate = function() return true end,
		}
		local t_ap_def = {
			id = "T_ARCANE_POWER", name = "Arcane Power", mode = "sustained",
			activate = function() return { active = true } end,
			deactivate = function() return true end,
		}
		ActorTalents.talents_def = ActorTalents.talents_def or {}
		ActorTalents.talents_def.T_SHIELD_WALL = t_sw_def
		ActorTalents.talents_def.T_ARCANE_POWER = t_ap_def

		local confirm_enabled = true
		local real_p = {
			name = "RealHero", uid = 1,
			life = 100, max_life = 100, die_at = 0, dead = false,
			energy = { value = 1000 },
			changed = false,
			sustain_talents = { T_SHIELD_WALL = { active = true }, T_ARCANE_POWER = { active = true } },
			talents_cd = {},
			talents = { T_SHIELD_WALL = 5, T_ARCANE_POWER = 5 },
			talents_def = { T_SHIELD_WALL = t_sw_def, T_ARCANE_POWER = t_ap_def },
			hotkey_page = 1, nb_hotkey_pages = 3,
			hotkey = { [1] = { "talent", "T_SHIELD_WALL" }, [2] = { "talent", "T_ARCANE_POWER" } },
			getName = function(self) return self.name end,
			getTalentFromId = function(self, tid) return self.talents_def[tid] end,
			getTalentDisplayName = function(_, ab) return ab.name end,
			isTalentCoolingDown = function() return false end,
			isTalentConfirmable = function() return confirm_enabled end,
			isTalentActive = ActorTalents.isTalentActive,
			startTalentCooldown = function() end,
			preUseTalent = function() return true end,
			postUseTalent = function(_, ab, ret) return ret ~= nil and ret ~= false end,
			logTalentMessage = function() end,
			onTalentLuaError = function(_, _, err) error("Talent Lua error: " .. tostring(err)) end,
			setCurrentTalentMode = ActorTalents.setCurrentTalentMode,
			getCurrentTalentMode = ActorTalents.getCurrentTalentMode,
			getCurrentTalentModeLast = ActorTalents.getCurrentTalentModeLast,
			useTalent = ActorTalents.useTalent,
			forceUseTalent = ActorTalents.forceUseTalent,
			activateHotkey = PlayerHotkeys.activateHotkey,
			hotkeyTalent = PlayerHotkeys.hotkeyTalent,
			attr = function() return nil end,
		}
		game_obj.player = real_p
		game_obj.logNewest = function() return "", nil end
		game_obj.getGenericTextTiles = function() return "" end
		game_obj.logSeen = function() end
		game_obj.logPlayer = function() end
		game_obj.paused = true

		local t_co = mock_now + 1000
		mob:updateSustainWatch(real_p, t_co)

		-- Probe 1 (R1-M4): Request deactivation -> CANCEL confirmation -> genuine forceUseTalent dispel 300ms later -> 1 ALERT!
		confirm_enabled = true
		pending_confirm_cb = nil
		real_p:hotkeyTalent("T_SHIELD_WALL")
		check(pending_confirm_cb ~= nil and real_p.sustain_talents.T_SHIELD_WALL ~= nil,
			"R1-M4 Probe 1: confirmation popup opened while sustain stays active")
		pending_confirm_cb(true) -- quit=true == CANCEL in ActorTalents.lua:331!
		check(real_p.sustain_talents.T_SHIELD_WALL ~= nil, "R1-M4 Probe 1: cancelling confirmation keeps sustain active")
		-- 300ms later, genuine enemy dispel via forceUseTalent
		real_p:forceUseTalent("T_SHIELD_WALL", { ignore_energy = true, no_talent_fail = true, silent = true })
		check(real_p.sustain_talents.T_SHIELD_WALL == nil, "R1-M4 Probe 1: forceUseTalent dispelled T_SHIELD_WALL")
		local disp_drops = mob:updateSustainWatch(real_p, t_co + 300)
		check(disp_drops ~= nil and #disp_drops == 1 and disp_drops[1].id == "T_SHIELD_WALL",
			"R1-M4 Probe 1: genuine dispel 300ms after cancelled confirmation DOES alert (1 alert)")
		check(mob:isSustainToastActive(t_co + 350, real_p) == true and hd.mobile_dropped_sustains ~= nil,
			"R1-M4 Probe 1: toast & hotbar pulse active for genuine dispel")

		-- Probe 2 (R1-M4): Request deactivation -> wait 4,000ms on popup -> CONFIRM -> 0 ALERTS!
		real_p.sustain_talents.T_SHIELD_WALL = { active = true }
		local t_p2 = t_co + 6000 -- past previous toast/pulse expiry
		mob:updateSustainWatch(real_p, t_p2)
		pending_confirm_cb = nil
		real_p:hotkeyTalent("T_SHIELD_WALL")
		check(pending_confirm_cb ~= nil, "R1-M4 Probe 2: confirmation popup opened")
		mock_now = t_p2 + 4000 -- wait 4 full seconds (> old 2.5s TTL!)
		pending_confirm_cb(false) -- quit=false == CONTINUE/CONFIRM!
		check(real_p.sustain_talents.T_SHIELD_WALL == nil, "R1-M4 Probe 2: confirmed deactivation turned sustain off")
		local wait_drops = mob:updateSustainWatch(real_p, t_p2 + 4050)
		check(wait_drops == nil and not mob:isSustainToastActive(t_p2 + 4050, real_p) and hd.mobile_dropped_sustains == nil,
			"R1-M4 Probe 2: confirming deactivation after 4,000ms emits 0 false alerts & 0 hotbar pulse")

		-- Probe 3 (R1-M3 + R2-M1): openMobileSustainDetailDialog via real ActorTalents:useTalent -> 0 ALERTS!
		confirm_enabled = false
		real_p.sustain_talents.T_SHIELD_WALL = { active = true }
		local t_p3 = t_p2 + 5000
		mob:updateSustainWatch(real_p, t_p3)
		popup_queue = {}
		mob:openMobileSustainDetailDialog(real_p, "T_SHIELD_WALL", t_sw_def, "Shield Wall")
		check(#popup_queue == 1 and popup_queue[1].kind == "yesnoLong", "R1-M3: openMobileSustainDetailDialog opens detail popup")
		popup_queue[1].cb(true) -- click "Deactivate Sustain"
		check(#popup_queue == 2 and popup_queue[2].kind == "yesno", "R1-M3: opens confirmation yesnoPopup")
		popup_queue[2].cb(true) -- confirm deactivation
		check(real_p.sustain_talents.T_SHIELD_WALL == nil, "R1-M3: openMobileSustainDetailDialog deactivated sustain")
		local d_p3 = mob:updateSustainWatch(real_p, t_p3 + 100)
		check(d_p3 == nil and not mob:isSustainToastActive(t_p3 + 100, real_p) and hd.mobile_dropped_sustains == nil,
			"R1-M3: openMobileSustainDetailDialog deactivation emits 0 false alerts & 0 hotbar pulse")

		-- Probe 4 (R1-M3 + R2-M1): openAllStatusOverviewDialog via real ActorTalents:useTalent -> 0 ALERTS!
		real_p.sustain_talents.T_ARCANE_POWER = { active = true }
		local t_p4 = t_p3 + 500
		mob:updateSustainWatch(real_p, t_p4)
		popup_queue = {}
		mob:openAllStatusOverviewDialog()
		check(#popup_queue == 1 and popup_queue[1].kind == "list", "R2-M1: openAllStatusOverviewDialog opens listPopup")
		local ap_item = nil
		for _, it in ipairs(popup_queue[1].items or {}) do
			if it.kind == "sustain" and it.tid == "T_ARCANE_POWER" then ap_item = it break end
		end
		check(ap_item ~= nil, "R2-M1: listPopup includes T_ARCANE_POWER sustain entry")
		popup_queue[1].cb(ap_item) -- select Arcane Power -> opens yesnoLongPopup
		popup_queue[#popup_queue].cb(true) -- click Deactivate Sustain -> opens yesnoPopup
		popup_queue[#popup_queue].cb(true) -- confirm deactivation
		check(real_p.sustain_talents.T_ARCANE_POWER == nil, "R2-M1: openAllStatusOverviewDialog deactivated sustain")
		local d_p4 = mob:updateSustainWatch(real_p, t_p4 + 100)
		check(d_p4 == nil and not mob:isSustainToastActive(t_p4 + 100, real_p) and hd.mobile_dropped_sustains == nil,
			"R2-M1: openAllStatusOverviewDialog deactivation emits 0 false alerts & 0 hotbar pulse")

		-- Probe 5: Verify UseTalents.lua wires outcome-driven recordCompletedIntentionalSustainOff AFTER self.actor:useTalent
		local uf = assert(io.open("game/modules/tome/dialogs/UseTalents.lua", "r"))
		local usrc = uf:read("*a")
		uf:close()
		check(usrc:find("self%.actor:useTalent%(item%.talent%).-recordCompletedIntentionalSustainOff%(self%.actor, item%.talent%)") ~= nil,
			"UseTalents.lua calls outcome-driven recordCompletedIntentionalSustainOff after self.actor:useTalent")

		-- Restore game_obj cleanly for remaining checks
		game_obj.player = p1
		game_obj.logNewest = nil
		game_obj.getGenericTextTiles = nil
		game_obj.logSeen = nil
		game_obj.logPlayer = nil
		game_obj.paused = nil
		mock_now = t_p4 + 200
		mob:updateSustainWatch(p1, mock_now)
	end

	-- B5. Player death clears active alerts & highlights and emits 0 alerts
	p1.sustain_talents.T_SHIELD_WALL = { id = 1 }
	mob:updateSustainWatch(p1, mock_now + 300)
	p1.sustain_talents.T_SHIELD_WALL = nil
	mob:updateSustainWatch(p1, mock_now + 400)
	check(mob:isSustainToastActive(mock_now + 450, p1) == true, "Precondition: alert active before death")
	p1.dead = true
	check(mob:updateSustainWatch(p1, mock_now + 500) == nil, "Dead player emits 0 alerts")
	check(mob._sustain_watch == nil and hd.mobile_dropped_sustains == nil,
		"Player death clears _sustain_watch and hotbar highlights cleanly")
	p1.dead = false

	-- B6. Desktop isolation (isMobileUI() == false) -> 0 alerts, 0 highlights, 0 pulse quads!
	p1.sustain_talents.T_SHIELD_WALL = { id = 1 }
	mob:updateSustainWatch(p1, mock_now + 600)
	config.settings.mobile_ui = false
	p1.sustain_talents.T_SHIELD_WALL = nil
	check(mob:updateSustainWatch(p1, mock_now + 700) == nil, "Desktop mode: updateSustainWatch emits 0 alerts")
	check(mob._sustain_watch == nil and hd.mobile_dropped_sustains == nil,
		"Desktop mode: clears ephemeral _sustain_watch and hotbar highlights")
	-- Even if mobile_dropped_sustains were manually set, HotkeysIconsDisplay desktop path draws 0 amber quads
	hd.mobile_dropped_sustains = { T_SHIELD_WALL = mock_now + 99999 }
	draw_quads = {}
	hd:toScreen()
	local desk_amber = 0
	for _, q in ipairs(draw_quads) do
		if q.r == 245 and q.g == 145 and q.b == 38 then desk_amber = desk_amber + 1 end
	end
	check(desk_amber == 0, "Desktop HotkeysIconsDisplay:toScreen() draws 0 sustain-dropped quads")
	hd.mobile_dropped_sustains = nil
	config.settings.mobile_ui = true

	-- B7. 20-cell toast geometry matrix: strictly inside L.safe, 0 overlap with all HUD rects, ASCII in en_US
	local function rectEff(r)
		if type(r) ~= "table" then return nil end
		local rh = (type(r.h) == "number" and r.h > 0) and r.h
			or ((type(r.max_rows) == "number" and type(r.icon_px) == "number") and (r.max_rows * r.icon_px) or 0)
		if (r.w or 0) <= 0 or rh <= 0 then return nil end
		return { x = r.x or 0, y = r.y or 0, w = r.w, h = rh }
	end
	local function rectsOverlap(a, b)
		a, b = rectEff(a), rectEff(b)
		if not (a and b) then return false end
		return a.x < (b.x + b.w) and (a.x + a.w) > b.x and a.y < (b.y + b.h) and (a.y + a.h) > b.y
	end
	local function rectInside(inner, outer)
		if not (inner and outer) then return false end
		return inner.x >= outer.x and inner.y >= outer.y
			and (inner.x + inner.w) <= (outer.x + outer.w)
			and (inner.y + inner.h) <= (outer.y + outer.h)
	end
	local matrix = {
		{ w = 320,  h = 240, scale = 1.0 },
		{ w = 640,  h = 360, scale = 1.0 },
		{ w = 800,  h = 440, scale = 1.0 },
		{ w = 1371, h = 617, scale = 1.71 },
		{ w = 1280, h = 800, scale = 1.0 },
	}
	local rendered_non_tiny = 0
	for _, m in ipairs(matrix) do
		for _, lay_mode in ipairs({ "floating", "sidebar" }) do
			for _, loc in ipairs({ "en_US", "zh_hans" }) do
				mock_safe = { x = 0, y = 0, w = m.w, h = m.h }
				mock_scale = m.scale
				game_obj.w, game_obj.h = m.w, m.h
				config.settings.mobile_hud_layout = lay_mode
				config.settings.locale = loc
				local L = Mobile.computeLayout(mock_safe, { hud_layout = lay_mode, dpad_visible = true })
				p1.sustain_talents.T_SHIELD_WALL = { id = 1 }
				mob:updateSustainWatch(p1, mock_now + 1000)
				p1.sustain_talents.T_SHIELD_WALL = nil
				mob:updateSustainWatch(p1, mock_now + 1100)
				mock_now = mock_now + 1200
				mob:_drawSustainDroppedToast(L, mock_now, false)
				local r = mob._last_sustain_toast_rect
				local tag = ("%dx%d dp=%.2f %s %s"):format(m.w, m.h, m.scale, lay_mode, loc)
				if m.w >= 640 then
					check(r ~= nil, "Sustain toast placed cleanly on playable viewport (" .. tag .. ")")
					if r then rendered_non_tiny = rendered_non_tiny + 1 end
				end
				if r then
					check(rectInside(r, L.safe), "Sustain toast strictly inside L.safe (" .. tag .. ")")
					check(not rectsOverlap(r, L.tl_rect), "Sustain toast 0 overlap with tl_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.player_card), "Sustain toast 0 overlap with player_card (" .. tag .. ")")
					check(not rectsOverlap(r, L.tr_rect), "Sustain toast 0 overlap with tr_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.map_effects_rect), "Sustain toast 0 overlap with map_effects_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.bl_rect), "Sustain toast 0 overlap with bl_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.br_rect), "Sustain toast 0 overlap with br_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.party_rect), "Sustain toast 0 overlap with party_rect (" .. tag .. ")")
					check(not rectsOverlap(r, L.buffs_rect), "Sustain toast 0 overlap with buffs_rect (" .. tag .. ")")
					if L.targeting then
						check(not rectsOverlap(r, L.targeting.block_rect), "Sustain toast 0 overlap with targeting.block_rect (" .. tag .. ")")
						check(not rectsOverlap(r, L.targeting.info_rect), "Sustain toast 0 overlap with targeting.info_rect (" .. tag .. ")")
						check(not rectsOverlap(r, L.targeting.cancel_btn), "Sustain toast 0 overlap with targeting.cancel_btn (" .. tag .. ")")
						check(not rectsOverlap(r, L.targeting.cast_btn), "Sustain toast 0 overlap with targeting.cast_btn (" .. tag .. ")")
					end
				end
				if loc == "en_US" then
					local _, ttxt = mob:isSustainToastActive(mock_now, p1)
					check(ttxt ~= nil and is_ascii_only(ttxt), "English toast 100% ASCII (" .. tag .. ")")
				end
			end
		end
	end
	check(rendered_non_tiny == 16, "All 16 playable cells (>=640px) rendered non-overlapping sustain toast (got " .. rendered_non_tiny .. ")")

	-- R2-M2: Explicit regression for Sidebar map_effects_rect WITHOUT .h AND active targeting.block_rect!
	do
		local L_sb = {
			is_sidebar = true,
			safe = { x = 0, y = 0, w = 800, h = 440 },
			map_rect = { x = 180, y = 0, w = 440, h = 440 },
			left_rail = { x = 0, y = 0, w = 180, h = 440 },
			right_rail = { x = 620, y = 0, w = 180, h = 440 },
			-- Sidebar map_effects_rect has NO .h field (only max_rows=2, icon_px=30 -> effective h=60!)
			map_effects_rect = { x = 184, y = 4, w = 432, max_rows = 2, icon_px = 30 },
			-- Active targeting block_rect covering upper-middle right below map_effects_rect!
			targeting = {
				block_rect = { x = 184, y = 64, w = 432, h = 56 },
			},
		}
		local r_sb_idle = Mobile.computeSustainToastRect(L_sb, 140, function(v) return v end, { targeting = false })
		check(r_sb_idle ~= nil, "R2-M2: Sidebar toast placed cleanly when not targeting")
		check(not rectsOverlap(r_sb_idle, L_sb.map_effects_rect),
			"R2-M2: Sidebar toast has 0 overlap with map_effects_rect (effective h=60 without .h)")
		-- When NOT targeting, targeting.block_rect is NOT an obstacle so toast uses y=68!
		check(r_sb_idle.y >= 64 and r_sb_idle.y < 120,
			"R2-M2: opts.targeting=false does not treat inactive targeting.block_rect as obstacle (y=" .. tostring(r_sb_idle.y) .. ")")

		local r_sb_tgt = Mobile.computeSustainToastRect(L_sb, 140, function(v) return v end, { targeting = true })
		check(r_sb_tgt ~= nil, "R2-M2: Sidebar toast placed cleanly when targeting=true")
		check(not rectsOverlap(r_sb_tgt, L_sb.map_effects_rect),
			"R2-M2: Sidebar targeting toast has 0 overlap with map_effects_rect")
		check(not rectsOverlap(r_sb_tgt, L_sb.targeting.block_rect),
			"R2-M2: Sidebar targeting toast has 0 overlap with active targeting.block_rect (y=" .. tostring(r_sb_tgt.y) .. ")")
	end

	-- B8. Zero persistent fields added to player/game, zero watcher useTalent/preUseTalent/game.log/rng calls!
	check(count_keys(p1) == p1_count_before, "ZERO persistent fields added to player")
	for k in pairs(p1) do check(p1_keys_before[k], "No unexpected key on player: " .. tostring(k)) end
	check(count_keys(game_obj) == game_count_before, "ZERO persistent fields added to game")
	for k in pairs(game_obj) do check(game_keys_before[k], "No unexpected key on game: " .. tostring(k)) end
	-- Only the 2 explicit manual hotkey toggles in B4b/B4c called useTalent; watcher itself called useTalent 0 times
	check(use_talent_calls == 2, "Sustain watcher NEVER auto-recasts talents (only 2 explicit manual toggles ran; got " .. use_talent_calls .. ")")
	check(pre_use_calls == pre_use_after_hd_init, "Sustain watcher NEVER calls preUseTalent")
	check(log_writes == 0, "Sustain watcher writes ZERO messages to game.log")
	check(rng_calls == 0, "ZERO RNG calls across entire Batch 85 suite")
end

print(("=== Batch 85 Unified Safe Compare & Sustain-Dropped Alert Tests: %d passed, %d failed ==="):format(passed, failed))
if failed > 0 then real_os_exit(1) end
