-- Batch 91 production-fidelity regression suite:
--   1. TalentTrees: onExpand last_mz logical-identity rebind (no stale highlight drift),
--      right-aligned mastery/locked badges with zero overlap/clipping, desktop untouched.
--   2. StatusBox: proportional toScreenFull downscaling strictly inside box bounds with
--      ZERO glScissor / GL calls.
--   3. LevelupDialog mobile adaptive 4-col (iw >= dp(700): 800x440, 1371x617@1.71, 1280x800)
--      vs persistent-stats 3-col (iw < dp(700): 640x360, 320x240) with scroll & selection
--      preservation across Class<->Generic tabs, NEVER auto-jumping tabs at 0 points,
--      numeric-only glow, single-row top summary bar, 5-button bottom bar with merged
--      contextual +1/Unlock/Enhance cost labels, transactional Commit/Cancel rollback,
--      TextzoneList:switchItem(..., true) fresh descriptions, fail-closed actor/party
--      liveness guards, full 36-cell geometry & Mouse:receiveMouse() sweep across
--      {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800@1.0, 1280x800@2.0} x
--      {en_US, zh_hans} x {font_scale=100, 140, 170}, and desktop 100% untouched.

package.path = "game/modules/tome/?.lua;game/engines/default/?.lua;game/thirdparty/?.lua;game/?.lua;" .. package.path
table.insert(package.loaders, 2, function(modname)
	local sub = modname:match("^mod%.(.+)$")
	if sub then
		local path = "game/modules/tome/" .. sub:gsub("%.", "/") .. ".lua"
		local f = loadfile(path)
		if f then return f end
	end
end)

local passed, failed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
	end
end

_G.print = function() end
_G.forceprint = function() end
_G.profile = { auth = false, hash_valid = false }
_G.__uids = {}
_G._t = function(s) return s end
function string:capitalize() return self:sub(1, 1):upper() .. self:sub(2) end
function string:removeColorCodes() return (self:gsub("#[^#]*#", "")) end
function string:toString() return self end
function string:toTString() return tstring{ self } end
function string:tformat(...) return self:format(...) end
function string:splitLines(max_w, font)
	local clean = self:gsub("#[^#]*#", "")
	local cw = 7
	local cpl = math.max(1, math.floor((max_w or 200) / cw))
	local out = {}
	for para in (clean .. "\n"):gmatch("(.-)\n") do
		if #para == 0 then
			out[#out + 1] = ""
		else
			local i = 1
			while i <= #para do
				out[#out + 1] = para:sub(i, i + cpl - 1)
				i = i + cpl
			end
		end
	end
	if #out == 0 then out[1] = "" end
	return out, math.min(max_w or 200, #clean * cw)
end
function table.clone(t, deep)
	if type(t) ~= "table" then return t end
	local r = {}
	for k, v in pairs(t) do r[k] = deep and table.clone(v, true) or v end
	return r
end
function table.merge(dst, src, deep)
	if type(src) ~= "table" then return dst end
	for k, v in pairs(src) do
		if deep and type(v) == "table" and type(dst[k]) == "table" then
			table.merge(dst[k], v, true)
		else
			dst[k] = v
		end
	end
	return dst
end

-- Minimal lpeg stub (LevelupDialog defines a top-level lpeg pattern)
_G.lpeg = {
	R = function() return setmetatable({}, { __add = function(a) return a end, __pow = function(a) return a end, __mul = function(a) return a end }) end,
	P = function() return setmetatable({}, { __add = function(a) return a end, __pow = function(a) return a end, __mul = function(a) return a end }) end,
	S = function() return setmetatable({}, { __add = function(a) return a end, __pow = function(a) return a end, __mul = function(a) return a end }) end,
}

local function new_tstring(t)
	t = t or {}
	return setmetatable(t, {
		__index = {
			is_tstring = true,
			add = function(self, ...)
				for i = 1, select("#", ...) do self[#self + 1] = select(i, ...) end
				return self
			end,
			merge = function(self, other)
				if type(other) == "table" then
					for i = 1, #other do self[#self + 1] = other[i] end
				elseif other ~= nil then
					self[#self + 1] = tostring(other)
				end
				return self
			end,
			toString = function(self)
				local p = {}
				for i = 1, #self do
					local v = self[i]
					if type(v) == "string" then p[#p + 1] = v
					elseif v == true then p[#p + 1] = "\n" end
				end
				return table.concat(p, "")
			end,
			toTString = function(self) return self end,
			tokenize = function(self) return self end,
			diffWith = function(self, other, fn)
				local res = new_tstring{}
				if fn then fn(self:toString(), other:toString(), res) else res:add(self:toString()) end
				return res
			end,
		},
		__tostring = function(self) return self:toString() end,
	})
end
_G.tstring = setmetatable({
	from = function(s)
		if type(s) == "table" and s.is_tstring then return s end
		return new_tstring{ tostring(s or "") }
	end,
	new = function(t) return new_tstring(t) end,
	diffMulti = function(_, list, fn)
		local res = new_tstring{}
		local diffs = {}
		for i = 1, #list do diffs[i] = { str = list[i]:toString() } end
		if fn then fn(diffs, res) end
		return res
	end,
}, { __call = function(_, t) return new_tstring(t) end })

_G.colors = {
	WHITE = { r = 255, g = 255, b = 255 },
	GOLD = { r = 255, g = 215, b = 0 },
	LIGHT_GREEN = { r = 0, g = 255, b = 0 },
	LIGHT_RED = { r = 255, g = 80, b = 80 },
	LIGHT_BLUE = { r = 100, g = 160, b = 255 },
	GREY = { r = 160, g = 160, b = 160 },
	simple = function(c) return { c.r, c.g, c.b } end,
}

_G.config = {
	settings = {
		locale = "en_US",
		screen_zoom = 1.0,
		font_scale = 100,
		mobile_ui = true,
		tome = {
			show_detailed_talents_desc = false,
		},
	},
}
package.loaded["config"] = _G.config

local env_mobile = true
local env_dp = 1.0
local env_w, env_h = 800, 440
local env_font_scale = 100
local scissor_calls = {}
local screen_draws = {}
local quad_draws = {}
local saved_settings = {}
local mock_time = 1000

_G.util = {
	isMobileUI = function() return env_mobile end,
	isAndroid = function() return env_mobile end,
	isMobileOffline = function() return env_mobile end,
	isZhHans = function() return config.settings.locale == "zh_hans" end,
	dp = function(v) return math.max(1, math.floor(v * env_dp + 0.5)) end,
	bound = function(v, lo, hi)
		if lo and v < lo then return lo end
		if hi and v > hi then return hi end
		return v
	end,
	minBound = function(v, lo, hi)
		if hi and v > hi then v = hi end
		if lo and v < lo then v = lo end
		return v
	end,
	boundWrap = function(v, lo, hi)
		if v < lo then return hi end
		if v > hi then return lo end
		return v
	end,
	getSafeArea = function() return { x = 0, y = 0, w = env_w, h = env_h } end,
	getHudSafeArea = function() return { x = 0, y = 0, w = env_w, h = env_h } end,
	haptic = function() end,
	getval = function(v, ...) if type(v) == "function" then return v(...) end return v end,
	clipTexture = function() return 0, 0, 0, 0 end,
}

local function utf8_char_count(s)
	local n, i, len = 0, 1, #s
	while i <= len do
		local b = s:byte(i)
		local step = (b < 0x80) and 1 or (b < 0xE0) and 2 or (b < 0xF0) and 3 or 4
		n = n + 1
		i = i + step
	end
	return n
end

local function makeFont(path, base_sz)
	local scale = (env_font_scale or 100) / 100
	local eff_sz = math.max(8, math.floor((base_sz or 12) * scale + 0.5))
	local ascii_w = math.max(5, math.floor(eff_sz * 0.58 + 0.5))
	local cjk_w = math.max(8, math.floor(eff_sz * 1.05 + 0.5))
	local lh = math.max(12, math.floor(eff_sz * 1.25 + 0.5))

	local function measure(s)
		local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
		local clean = str:gsub("#[^#]*#", "")
		local w = 0
		local i, len = 1, #clean
		while i <= len do
			local b = clean:byte(i)
			if b < 0x80 then
				w = w + ascii_w
				i = i + 1
			elseif b < 0xE0 then
				w = w + ascii_w
				i = i + 2
			elseif b < 0xF0 then
				w = w + cjk_w
				i = i + 3
			else
				w = w + cjk_w
				i = i + 4
			end
		end
		return w, lh
	end

	return {
		-- Base:init treats a table font as a path/size pair.
		[1] = path, [2] = base_sz, _path = path, _size = eff_sz,
		height = function() return lh end,
		lineSkip = function() return lh end,
		setStyle = function() end,
		getStyle = function() return "normal" end,
		size = function(_, s) return measure(s) end,
		draw = function(_, s, max_w)
			local str = (type(s) == "table" and s.toString) and s:toString() or tostring(s or "")
			local clean = str:gsub("#[^#]*#", "")
			local tw = measure(clean)
			local w_out = math.max(1, tw)
			if max_w and max_w > 0 and max_w < w_out and clean:find("\n", 1, true) then
				w_out = max_w
			end
			local tex = {
				toScreenFull = function(_, x, y, dw, dh, tw_arg, th_arg, r, g, b, a)
					screen_draws[#screen_draws + 1] = {
						text = clean, x = x, y = y, w = dw, h = dh,
						tw = tw_arg, th = th_arg, r = r, g = g, b = b, a = a,
					}
				end,
				toScreenPrecise = function() end,
				toScreen = function() end,
			}
			local lines = { { rendered_text = clean, w = w_out, h = lh, _tex = tex, _tex_w = w_out, _tex_h = lh, _dduids = {} } }
			return lines, 1, w_out
		end,
	}
end

local function makeMockTex(w, h)
	w = w or 16
	h = h or 16
	return {
		toScreenFull = function(_, x, y, dw, dh, tw, th, r, g, b, a)
			screen_draws[#screen_draws + 1] = { tex = true, x = x, y = y, w = dw, h = dh, tw = tw, th = th, r = r, g = g, b = b, a = a }
		end,
		toScreenPrecise = function() end,
		toScreen = function() end,
	}, w, h
end

_G.core = {
	display = {
		size = function() return env_w, env_h end,
		getSafeArea = function() return 0, 0, env_w, env_h end,
		newFont = function(path, sz) return makeFont(path, sz) end,
		loadImage = function(path)
			local iw, ih = 16, 16
			if path:find("scrollbar", 1, true) or path:find("slider", 1, true) then iw, ih = 12, 12
			elseif path:find("sep", 1, true) then iw, ih = 8, 8
			elseif path:find("dialogframe", 1, true) then iw, ih = 10, 10
			elseif path:find("button", 1, true) then iw, ih = 8, 8
			end
			return {
				alpha = function() end,
				getSize = function() return iw, ih end,
				glTexture = function() return makeMockTex(iw, ih) end,
			}
		end,
		newSurface = function(w, h)
			return {
				erase = function() end,
				drawColorStringBlended = function() end,
				glTexture = function() return makeMockTex(w, h) end,
				updateTexture = function() end,
				getSize = function() return w, h end,
			}
		end,
		drawQuad = function(x, y, w, h, r, g, b, a)
			quad_draws[#quad_draws + 1] = { x = x, y = y, w = w, h = h, r = r, g = g, b = b, a = a }
		end,
		glScissor = function(enable, x, y, w, h)
			scissor_calls[#scissor_calls + 1] = { enable = enable, x = x, y = y, w = w, h = h }
		end,
		glTranslate = function() end,
		glScale = function() end,
		glMatrix = function() end,
		glColor = function() end,
	},
	mouse = {
		get = function() return -100, -100, 0 end,
		setCursor = function() end,
	},
	key = {
		setUnicode = function() end,
	},
	game = {
		getTime = function() return mock_time end,
	},
}

_G.engine = {
	Entity = {
		new = function(t)
			t = t or {}
			t.getMapObjects = function() end
			t.toScreen = function() end
			return t
		end,
	},
	Birther = { birth_descriptor_def = {} },
}

package.loaded["engine.FontPackage"] = {
	getFont = function(_, name) return "/data/font/" .. tostring(name or "default") .. ".ttf", 14 end,
}
package.loaded["engine.Tiles"] = {
	new = function()
		return {
			loadImage = function()
				return {
					getSize = function() return 48, 48 end,
					glTexture = function() return makeMockTex(48, 48) end,
				}
			end,
		}
	end,
}
_G.mod = { class = { interface = { TooltipsData = {} } } }
package.loaded["mod.class.interface.TooltipsData"] = _G.mod.class.interface.TooltipsData
package.loaded["engine.DamageType"] = {}

local Base = require "engine.ui.Base"
Base.ui_conf = {
	dark = {
		frame_ox1 = -5, frame_ox2 = 5, frame_oy1 = -5, frame_oy2 = 5,
		dialog_h_middles = false,
	},
}
Base.ui = "dark"
Base.defaultui = "dark"
Base.sound = function() end

local Dialog = require "engine.ui.Dialog"
local Button = require "engine.ui.Button"
local StatusBox = require "mod.dialogs.elements.StatusBox"
local TalentTrees = require "mod.dialogs.elements.TalentTrees"
local LevelupDialog = require "mod.dialogs.LevelupDialog"

local function refreshBaseFonts(scale_pct, size)
	env_font_scale = scale_pct or 100
	config.settings.font_scale = env_font_scale
	Base.font = core.display.newFont("/data/font/DroidSans.ttf", size or 12)
	Base.font_h = Base.font:lineSkip()
	Base.font_bold = core.display.newFont("/data/font/DroidSans-Bold.ttf", size or 12)
	Base.font_bold_h = Base.font_bold:lineSkip()
	Base.font_mono = core.display.newFont("/data/font/DroidSansMono.ttf", 12)
	Base.font_mono_h = Base.font_mono:lineSkip()
	for _, cls in ipairs({ Button, Dialog, StatusBox, TalentTrees, LevelupDialog, require("engine.ui.Checkbox"), require("engine.ui.Textzone"), require("engine.ui.TextzoneList") }) do
		cls.font = Base.font
		cls.font_h = Base.font_h
		cls.font_bold = Base.font_bold
		cls.font_bold_h = Base.font_bold_h
		cls.font_mono = Base.font_mono
		cls.font_mono_h = Base.font_mono_h
	end
end

local function resetEnv(w, h, dp, mobile, locale, font_scale)
	env_w, env_h = w or 800, h or 440
	env_dp = dp or 1.0
	env_mobile = (mobile ~= false)
	config.settings.mobile_ui = env_mobile
	config.settings.locale = locale or "en_US"
	config.settings.tome.show_detailed_talents_desc = false
	refreshBaseFonts(font_scale or 100)
	scissor_calls = {}
	screen_draws = {}
	quad_draws = {}
	saved_settings = {}
	Base:clearCache()

	local g = {
		w = env_w, h = env_h,
		dialogs = {},
		registered = {},
		unregistered = {},
		logs = {},
		uiset = { hotkeys_display_icons = { tiles = {} } },
		tooltip = { max = 250 },
		key = { setCurrent = function() end },
		mouse = { setCurrent = function() end },
		tooltipDisplayAtMap = function() end,
		onTickEnd = function(_, fn) if fn then fn() end end,
		log = function(...) end,
		logPlayer = function(...) end,
		saveSettings = function(_, k, v) saved_settings[k] = v end,
		registerDialog = function(self, d)
			self.registered[#self.registered + 1] = d
			self.dialogs[#self.dialogs + 1] = d
			if d.on_register then d:on_register() end
		end,
		unregisterDialog = function(self, d)
			self.unregistered[#self.unregistered + 1] = d
			if d.cleanup then d:cleanup() end
			if d.unload then d:unload() end
		end,
	}
	_G.game = g
	return g
end

local function makeRichActor(opts)
	opts = opts or {}
	local function build()
		local a = {
			uid = opts.uid or 1,
			name = opts.name or "Hero",
			level = opts.level or 10,
			player = opts.player ~= false,
			dead = false,
			unused_stats = opts.unused_stats or 3,
			unused_talents = opts.unused_talents or 2,
			unused_generics = opts.unused_generics or 2,
			unused_talents_types = opts.unused_talents_types or 2,
			unused_prodigies = opts.unused_prodigies or 0,
			inscriptions_slots_added = opts.inscriptions_slots_added or 0,
			max_inscriptions = 3,
			STAT_STR = 1, STAT_DEX = 2, STAT_CON = 3, STAT_MAG = 4, STAT_WIL = 5, STAT_CUN = 6,
			stats = { [1]=12, [2]=11, [3]=14, [4]=10, [5]=10, [6]=10 },
			stats_def = {
				[1]={name="Strength", description="Physical might"},
				[2]={name="Dexterity", description="Agility and accuracy"},
				[3]={name="Constitution", description="Health and resilience"},
				[4]={name="Magic", description="Arcane affinity"},
				[5]={name="Willpower", description="Mental fortitude"},
				[6]={name="Cunning", description="Tactics and criticals"},
			},
			inc_resource_multi = {},
			talents = { T_SLASH = 1, T_BASH = 0, T_CHARGE = 0, T_FLURRY = 0, T_ARMOUR = 1, T_HEAL = 0 },
			talents_types = {
				["technique/combat-techniques"] = true,
				["technique/warcries"] = true,
				["technique/shield-offense"] = true,
				["technique/locked-mastery"] = false,
				["technique/combat-training"] = true,
				["cunning/survival"] = true,
				["wild-gift/harmony"] = false,
			},
			__hidden_talent_types = {},
			__increased_talent_types = {},
			last_learnt_talents = { class = {}, generic = {} },
			mastery = {
				["technique/combat-techniques"] = 1.30,
				["technique/warcries"] = 1.20,
				["technique/shield-offense"] = 1.10,
				["technique/locked-mastery"] = 1.30,
				["technique/combat-training"] = 1.30,
				["cunning/survival"] = 1.00,
				["wild-gift/harmony"] = 1.00,
			},
		}
		local function mkTal(id, name, tt, generic)
			return {
				id = id, name = name, points = 5, type = { tt, 1 }, generic = generic,
				display_entity = engine.Entity.new{ image = id:lower() .. ".png" },
			}
		end
		local t_slash  = mkTal("T_SLASH",  "Slash",  "technique/combat-techniques", false)
		local t_bash   = mkTal("T_BASH",   "Bash",   "technique/combat-techniques", false)
		local t_charge = mkTal("T_CHARGE", "Charge", "technique/combat-techniques", false)
		local t_flurry = mkTal("T_FLURRY", "Flurry", "technique/combat-techniques", false)
		local t_cry1   = mkTal("T_CRY1",   "Shattering Shout", "technique/warcries", false)
		local t_cry2   = mkTal("T_CRY2",   "Battle Cry",       "technique/warcries", false)
		local t_sh1    = mkTal("T_SH1",    "Shield Pummel",    "technique/shield-offense", false)
		local t_sh2    = mkTal("T_SH2",    "Riposte",          "technique/shield-offense", false)
		local t_lk1    = mkTal("T_LK1",    "Secret Strike",    "technique/locked-mastery", false)
		local t_arm    = mkTal("T_ARMOUR", "Thick Skin",       "technique/combat-training", true)
		local t_acc    = mkTal("T_ACC",    "Combat Accuracy",  "technique/combat-training", true)
		local t_weap   = mkTal("T_WEAP",   "Weapons Mastery",  "technique/combat-training", true)
		local t_dagg   = mkTal("T_DAGG",   "Dagger Mastery",   "technique/combat-training", true)
		local t_heal   = mkTal("T_HEAL",   "Heightened Senses","cunning/survival", true)
		local t_charm  = mkTal("T_CHARM",  "Device Mastery",   "cunning/survival", true)
		local t_harm1  = mkTal("T_HARM1",  "Waters of Life",   "wild-gift/harmony", true)

		a.talents_def = {
			T_SLASH = t_slash, T_BASH = t_bash, T_CHARGE = t_charge, T_FLURRY = t_flurry,
			T_CRY1 = t_cry1, T_CRY2 = t_cry2, T_SH1 = t_sh1, T_SH2 = t_sh2, T_LK1 = t_lk1,
			T_ARMOUR = t_arm, T_ACC = t_acc, T_WEAP = t_weap, T_DAGG = t_dagg,
			T_HEAL = t_heal, T_CHARM = t_charm, T_HARM1 = t_harm1,
		}
		local defs = {
			{ type="technique/combat-techniques", name="Combat techniques", generic=false, min_lev=1, description="Core martial techniques.", talents={ t_slash, t_bash, t_charge, t_flurry } },
			{ type="technique/warcries",          name="Warcries",          generic=false, min_lev=1, description="Inspiring battle shouts.",  talents={ t_cry1, t_cry2 } },
			{ type="technique/shield-offense",    name="Shield offense",    generic=false, min_lev=1, description="Offensive shield combat.",  talents={ t_sh1, t_sh2 } },
			{ type="technique/locked-mastery",    name="Locked mastery",    generic=false, min_lev=1, description="Unlockable martial tree.",  talents={ t_lk1 } },
			{ type="technique/combat-training",   name="Combat training",   generic=true,  min_lev=1, description="General combat training.",  talents={ t_arm, t_acc, t_weap, t_dagg } },
			{ type="cunning/survival",            name="Survival",          generic=true,  min_lev=1, description="Wilderness awareness.",     talents={ t_heal, t_charm } },
			{ type="wild-gift/harmony",           name="Harmony",           generic=true,  min_lev=1, description="Nature harmony tree.",      talents={ t_harm1 } },
		}
		a.talents_types_def = {}
		for i, d in ipairs(defs) do
			a.talents_types_def[i] = d
			a.talents_types_def[d.type] = d
		end

		function a:getName() return self.name end
		function a:getStat(sid) return self.stats[sid] end
		function a:isStatMax() return false end
		function a:incStat(sid, v) self.stats[sid] = self.stats[sid] + v end
		function a:combatStatLimit(_, mult) return mult * 0.1 end
		function a:attr() return nil end
		function a:knowTalentType(tt) return self.talents_types[tt] == true end
		function a:learnTalentType(tt) self.talents_types[tt] = true end
		function a:unlearnTalentType(tt) self.talents_types[tt] = false end
		function a:getTalentTypeMastery(tt) return self.mastery[tt] or 1.0 end
		function a:setTalentTypeMastery(tt, v) self.mastery[tt] = v end
		function a:getTalentTypeFrom(tt) return self.talents_types_def[tt] end
		function a:getTalentFromId(tid) return self.talents_def[tid] end
		function a:knowTalent(tid) return (self.talents[tid] or 0) > 0 end
		function a:getTalentLevelRaw(tid) return self.talents[tid] or 0 end
		function a:getTalentLevel(tid) return self.talents[tid] or 0 end
		function a:alterTalentLevelRaw(_, v) return v end
		function a:canLearnTalent(t) return self:knowTalentType(t.type[1]) end
		function a:learnTalent(tid, _, _, lopts)
			self.talents[tid] = (self.talents[tid] or 0) + 1
			if not (lopts and lopts.no_unlearn) then
				local lst = self.talents_def[tid].generic and self.last_learnt_talents.generic or self.last_learnt_talents.class
				lst[#lst + 1] = tid
			end
		end
		function a:unlearnTalent(tid) self.talents[tid] = math.max(0, (self.talents[tid] or 0) - 1) end
		function a:isTalentCoolingDown() return false end
		function a:startTalentCooldown() end
		function a:lastLearntTalentsMax() return 4 end
		function a:capLastLearntTalents() end
		function a:getTalentReqDesc(tid, add) return tstring{ "Req(" .. tostring(tid) .. ",+" .. tostring(add or 0) .. ")" } end
		function a:getTalentFullDescription(t, add) return tstring{ "Desc(" .. tostring(t.id) .. ",lvl=" .. tostring(self:getTalentLevelRaw(t.id) + (add or 0)) .. ")" } end
		function a:udpateSustains() return {} end
		function a:removeAllMOs() end
		function a:clone()
			local c = build()
			c.level = self.level
			c.unused_stats = self.unused_stats
			c.unused_talents = self.unused_talents
			c.unused_generics = self.unused_generics
			c.unused_talents_types = self.unused_talents_types
			c.unused_prodigies = self.unused_prodigies
			c.inscriptions_slots_added = self.inscriptions_slots_added
			c.max_inscriptions = self.max_inscriptions
			for k, v in pairs(self.stats) do c.stats[k] = v end
			for k, v in pairs(self.talents) do c.talents[k] = v end
			for k, v in pairs(self.talents_types) do c.talents_types[k] = v end
			for k, v in pairs(self.mastery) do c.mastery[k] = v end
			for k, v in pairs(self.__increased_talent_types) do c.__increased_talent_types[k] = v end
			c.last_learnt_talents = { class = table.clone(self.last_learnt_talents.class), generic = table.clone(self.last_learnt_talents.generic) }
			return c
		end
		function a:replaceWith(b)
			self.unused_stats = b.unused_stats
			self.unused_talents = b.unused_talents
			self.unused_generics = b.unused_generics
			self.unused_talents_types = b.unused_talents_types
			self.unused_prodigies = b.unused_prodigies
			self.inscriptions_slots_added = b.inscriptions_slots_added
			self.max_inscriptions = b.max_inscriptions
			for k, v in pairs(b.stats) do self.stats[k] = v end
			for k, v in pairs(b.talents) do self.talents[k] = v end
			for k, v in pairs(b.talents_types) do self.talents_types[k] = v end
			for k, v in pairs(b.mastery) do self.mastery[k] = v end
			self.__increased_talent_types = {}
			for k, v in pairs(b.__increased_talent_types) do self.__increased_talent_types[k] = v end
			self.last_learnt_talents = { class = table.clone(b.last_learnt_talents.class), generic = table.clone(b.last_learnt_talents.generic) }
		end
		return a
	end
	return build()
end

local function clickWidget(dlg, widget)
	local u = dlg.ui_by_ui and dlg.ui_by_ui[widget]
	assert(u, "widget not in dialog.ui_by_ui")
	local gx = (dlg.display_x or 0) + (u.x or 0) + math.floor((widget.w or 10) * 0.5)
	local gy = (dlg.display_y or 0) + (u.y or 0) + math.floor((widget.h or 10) * 0.5)
	dlg.mouse:receiveMouse("left", gx, gy, false)
	dlg.mouse:receiveMouse("left", gx, gy, true)
end

-- ============================================================================
-- 1. TalentTrees: onExpand last_mz drift fix & right-aligned badges
-- ============================================================================
do
	resetEnv(800, 440, 1.0, true, "en_US", 100)
	local function mkNode(id, name)
		return {
			name = name, talent = id,
			entity = engine.Entity.new{ image = "x.png" },
			color = function() return { 255, 255, 255 } end,
			status = function() return tstring{ "1/5" } end,
		}
	end
	local cat1 = {
		name = "Technique / Very Long Combat Category Name",
		type = "technique/long-cat",
		rawname = function() return "Technique / Very Long Combat Category Name (x1.30)" end,
		mobile_title = function() return "Technique / Very Long Combat Category Name" end,
		mobile_badge = function() return "x1.30" end,
		color = function() return { 0, 200, 0 } end,
		shown = true,
		nodes = { mkNode("T_A1", "A1"), mkNode("T_A2", "A2") },
	}
	local cat2 = {
		name = "Spell / Locked Arcane Mastery",
		type = "spell/locked-arcane",
		rawname = function() return "Spell / Locked Arcane Mastery (x1.00)" end,
		mobile_title = function() return "Spell / Locked Arcane Mastery" end,
		mobile_badge = function() return "x1.00" end,
		color = function() return { 175, 175, 175 } end,
		shown = true,
		nodes = { mkNode("T_B1", "B1"), mkNode("T_B2", "B2") },
	}

	local sync_display = false
	local tt
	tt = TalentTrees.new{
		tiles = {}, tree = { cat1, cat2 }, width = 202, height = 300,
		scrollbar = true, select_only = true, no_tooltip = true,
		icon_size = 38, frame_offset = 4, header_min_h = 22, row_gap = 6,
		tooltip = function() return "" end,
		on_use = function() end,
		on_expand = function()
			if sync_display then tt:display(0, 0, 1, 0, 0) end
		end,
	}
	tt:display(0, 0, 1, 0, 0)

	-- 1a. Right-aligned badges stay strictly inside [0, w - sb_w] with zero overlap against name
	local sb_w = (tt.scrollbar and tt.scrollbar.w) or 0
	for _, c in ipairs({ cat1, cat2 }) do
		local hl = c._last_header_layout
		check(hl ~= nil, "1a: mobile header layout recorded for " .. c.type)
		check(hl.badge_x ~= nil and hl.badge_w > 0, "1a: badge drawn for " .. c.type)
		check(hl.name_x + hl.name_w < hl.badge_x,
			("1a: %s name (%d..%d) does not overlap right-aligned badge (%d..%d)"):format(
				c.type, hl.name_x, hl.name_x + hl.name_w, hl.badge_x, hl.badge_x + hl.badge_w))
		check(hl.badge_x + hl.badge_w <= tt.w - sb_w,
			("1a: %s badge right edge (%d) <= w - scrollbar (%d)"):format(c.type, hl.badge_x + hl.badge_w, tt.w - sb_w))
	end

	-- 1b. Select T_B1 in cat2, collapse cat1 above it -> display() rebinds last_mz to T_B1's NEW y1/y2!
	local mz_b1_before
	for _, z in ipairs(tt.mousezones) do if z.item == cat2.nodes[1] then mz_b1_before = z end end
	check(mz_b1_before ~= nil, "1b: T_B1 mousezone present initially")
	tt.mouse:receiveMouse("left", math.floor((mz_b1_before.x1 + mz_b1_before.x2) / 2), math.floor((mz_b1_before.y1 + mz_b1_before.y2) / 2), true)
	check(tt.last_mz == mz_b1_before, "1b: clicking T_B1 selects it")
	check(tt.selected_kind == "talent" and tt.selected_id == "T_B1", "1b: logical identity recorded")
	local old_y1 = mz_b1_before.y1
	tt:onExpand(cat1, true) -- collapses cat1, moving cat2 and T_B1 UP!
	tt:display(0, 0, 1, 0, 0)
	check(tt.last_mz ~= nil and tt.last_mz ~= mz_b1_before, "1b: last_mz rebound to fresh mousezone table after onExpand")
	check(tt.last_mz.item == cat2.nodes[1], "1b: rebound last_mz matches T_B1")
	check(tt.last_mz.y1 < old_y1, ("1b: rebound last_mz.y1 moved up (%d < %d)"):format(tt.last_mz.y1, old_y1))
	local in_current = false
	for _, z in ipairs(tt.mousezones) do if z == tt.last_mz then in_current = true end end
	check(in_current, "1b: rebound last_mz is an active entry in self.mousezones")

	-- 1c. Click expand arrow on cat1 while on_expand synchronously invokes display() (direct repro of line 141 bug!)
	sync_display = true
	local mz_cat1_old
	for _, z in ipairs(tt.mousezones) do if z.item == cat1 then mz_cat1_old = z end end
	check(mz_cat1_old ~= nil, "1c: cat1 header zone exists")
	tt.mouse:receiveMouse("left", mz_cat1_old.x1 + 4, math.floor((mz_cat1_old.y1 + mz_cat1_old.y2) / 2), true)
	check(cat1.shown == true, "1c: clicking cat1 expand arrow expanded cat1")
	check(tt.last_mz ~= nil and tt.last_mz ~= mz_cat1_old, "1c: line-141 fix prevents overwriting fresh mz with stale pre-expand mz")
	check(tt.last_mz.item == cat1, "1c: last_mz points to cat1's fresh mousezone")
	local found_cat1_mz = false
	for _, z in ipairs(tt.mousezones) do if z == tt.last_mz then found_cat1_mz = true end end
	check(found_cat1_mz, "1c: last_mz belongs to newly rebuilt self.mousezones")
	sync_display = false

	-- 1d. Collapsing cat2 while its child T_B1 is selected clears stale highlight; re-expanding restores it!
	tt:selectByIdentity("talent", "T_B1")
	tt:display(0, 0, 1, 0, 0)
	check(tt.last_mz ~= nil and tt.last_mz.item == cat2.nodes[1], "1d: T_B1 selected before collapse")
	tt:onExpand(cat2, true) -- collapse cat2
	tt:display(0, 0, 1, 0, 0)
	check(tt.last_mz == nil, "1d: collapsing selected talent's parent clears stale last_mz highlight")
	tt:onExpand(cat2, true) -- re-expand cat2
	tt:display(0, 0, 1, 0, 0)
	check(tt.last_mz ~= nil and tt.last_mz.item == cat2.nodes[1], "1d: re-expanding parent restores last_mz onto T_B1")
end

-- ============================================================================
-- 2. StatusBox: proportional downscaling strictly inside bounds + ZERO GL calls
-- ============================================================================
do
	-- Source-level guarantee: StatusBox.lua has zero gl* / glScissor calls
	local f = assert(io.open("game/modules/tome/dialogs/elements/StatusBox.lua", "r"))
	local src = f:read("*a")
	f:close()
	check(not src:find("glScissor", 1, true) and not src:find("core%.display%.gl"),
		"2a: StatusBox.lua contains ZERO glScissor or core.display.gl* calls")

	resetEnv(320, 240, 1.0, true, "en_US", 170)
	local sb = StatusBox.new{ width = 140, delay = 1 }
	sb:setTextColor("You must be out of combat or in a quiet place like a town to unlearn this talent!", { r = 255, g = 100, b = 100 })
	scissor_calls = {}
	screen_draws = {}
	sb:display(10, 20, 1)
	check(#scissor_calls == 0, "2b: StatusBox:display invokes ZERO glScissor calls")
	check(#screen_draws == 1, "2b: StatusBox:display emits 1 scaled texture draw")
	local d0 = screen_draws[1]
	check(d0.x >= 13 and d0.x + d0.w <= 13 + sb.iw,
		("2b: oversized text X strictly inside box (%d..%d inside %d..%d)"):format(d0.x, d0.x + d0.w, 13, 13 + sb.iw))
	check(d0.y >= 23 and d0.y + d0.h <= 23 + sb.ih,
		("2b: oversized text Y strictly inside box (%d..%d inside %d..%d)"):format(d0.y, d0.y + d0.h, 23, 23 + sb.ih))
	check(d0.w <= sb.iw and d0.h <= sb.ih, "2b: scaled draw dimensions fit inside iw x ih")

	-- Chinese zh_hans oversized text at 170% font_scale
	resetEnv(320, 240, 1.0, true, "zh_hans", 170)
	local sb_zh = StatusBox.new{ width = 120, delay = 1 }
	sb_zh:setTextColor("你必须脱离战斗或处于城镇等安全区域才能遗忘该技能！", { r = 255, g = 215, b = 0 })
	scissor_calls = {}
	screen_draws = {}
	sb_zh:display(0, 0, 1)
	check(#scissor_calls == 0, "2c: zh_hans StatusBox uses ZERO glScissor calls")
	local dz = screen_draws[1]
	check(dz ~= nil and dz.x >= 3 and dz.x + dz.w <= 3 + sb_zh.iw and dz.y >= 3 and dz.y + dz.h <= 3 + sb_zh.ih,
		"2c: zh_hans oversized text stays strictly inside StatusBox bounds")
end

-- ============================================================================
-- 3. Adaptive 4-col vs Persistent-Stats 3-col + Tab Preservation & No Auto-Jump
-- ============================================================================
do
	-- 3a. 4-col active at 800x440@1.0, 1371x617@1.71, 1280x800@1.0
	for _, cfg in ipairs({
		{ name = "800x440@1.0", w = 800, h = 440, dp = 1.0 },
		{ name = "1371x617@1.71", w = 1371, h = 617, dp = 1.71 },
		{ name = "1280x800@1.0", w = 1280, h = 800, dp = 1.0 },
	}) do
		resetEnv(cfg.w, cfg.h, cfg.dp, true, "en_US", 100)
		local actor = makeRichActor()
		local d = LevelupDialog.new(actor)
		check(d.mobile_layout_mode == "4col", "3a(" .. cfg.name .. "): 4-col layout active")
		check(d.b_tab_class == nil and d.b_tab_generic == nil, "3a(" .. cfg.name .. "): 0 extra tab buttons in 4-col mode")
		check(not d.ui_by_ui[d.c_stat].hidden and not d.ui_by_ui[d.c_ctree].hidden and not d.ui_by_ui[d.c_gtree].hidden and not d.ui_by_ui[d.c_desc].hidden,
			"3a(" .. cfg.name .. "): all 4 columns visible simultaneously")
		check(d.mobile_layout.icon_s >= util.dp(30) and d.mobile_layout.icon_s <= util.dp(40) + 1,
			"3a: bounded four-column icon size")
		check(d.mobile_layout.bottom_button_count <= 5, "3a(" .. cfg.name .. "): bottom bar <= 5 buttons")
		check(d.mobile_layout.top_wrap == false, "3a(" .. cfg.name .. "): single-row top bar")
		local ok = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
		check(ok, "3a(" .. cfg.name .. "): toScreen() succeeds")
	end

	-- 3b. 3-col persistent-stats active at 640x360@1.0 and 320x240@1.0
	resetEnv(640, 360, 1.0, true, "en_US", 100)
	local actor = makeRichActor{ unused_talents = 1, unused_generics = 1, unused_stats = 2 }
	local d = LevelupDialog.new(actor)
	check(d.mobile_layout_mode == "3col", "3b(640x360): 3-col layout active")
	check(d.mobile_layout.icon_s >= 44 and d.mobile_layout.icon_s <= 48,
		("3b(640x360): 3-col icon size in 44-48px range (got %d)"):format(d.mobile_layout.icon_s))
	check(not d.ui_by_ui[d.c_stat].hidden, "3b: Stats column ALWAYS visible on Class tab")
	check(not d.ui_by_ui[d.c_ctree].hidden and d.ui_by_ui[d.c_gtree].hidden, "3b: Class tree visible, Generic tree hidden initially")
	check(type(d.b_tab_class.glow) == "number" and d.b_tab_class.glow == 0.55, "3b: active Class tab glow is numeric 0.55 (never boolean)")
	check(d.b_tab_generic.glow == nil, "3b: inactive Generic tab glow is nil (never boolean)")
	d:toScreen(d.display_x, d.display_y, 1)

	-- Scroll Class tree & select T_BASH, then switch to Generic via Mouse:receiveMouse()
	d.c_ctree:setScrollPos(40)
	local saved_c_scroll = d.c_ctree:getScrollPos()
	check(saved_c_scroll > 0, "3b: Class tree scrolled to " .. tostring(saved_c_scroll))
	local bash_item = d.ctree[1].nodes[2]
	d.c_ctree:selectItem(bash_item)
	d:mobileSelectItem(bash_item, d.c_ctree)
	check(d.b_mobile_primary.text == "+1 (1 Class)", "3b: contextual primary label shows +1 (1 Class)")

	-- Switch to Generic tab via real Mouse:receiveMouse() click
	clickWidget(d, d.b_tab_generic)
	check(d.mobile_active_tree_tab == "generic", "3b: clicking Generic tab switches to generic")
	check(not d.ui_by_ui[d.c_stat].hidden, "3b: Stats column stays ALWAYS visible on Generic tab")
	check(d.ui_by_ui[d.c_ctree].hidden and not d.ui_by_ui[d.c_gtree].hidden, "3b: Generic tree visible, Class tree hidden")
	check(d.b_tab_class.glow == nil and d.b_tab_generic.glow == 0.55, "3b: tab glows swap cleanly (numeric/nil)")
	d:toScreen(d.display_x, d.display_y, 1)

	-- Scroll Generic tree & select T_HEAL, spend last Generic point -> MUST NOT auto-jump to Class!
	d.c_gtree:setScrollPos(25)
	local saved_g_scroll = d.c_gtree:getScrollPos()
	local heal_item = d.gtree[2].nodes[1]
	d.c_gtree:selectItem(heal_item)
	d:mobileSelectItem(heal_item, d.c_gtree)
	check(d.b_mobile_primary.text == "+1 (1 Gen)", "3b: contextual primary label shows +1 (1 Gen)")
	clickWidget(d, d.b_mobile_primary)
	check(actor.talents.T_HEAL == 1 and actor.unused_generics == 0, "3b: spent last generic point on T_HEAL")
	check(d.mobile_active_tree_tab == "generic", "3b: spending last Generic point NEVER auto-jumps to Class tab!")

	-- Switch BACK to Class tab -> restores Class scroll position AND T_BASH selection!
	clickWidget(d, d.b_tab_class)
	check(d.mobile_active_tree_tab == "class", "3b: switched back to Class tab")
	check(d.c_ctree:getScrollPos() == saved_c_scroll, "3b: Class tree scroll position restored (" .. tostring(d.c_ctree:getScrollPos()) .. " == " .. tostring(saved_c_scroll) .. ")")
	check(d.selected_item == bash_item, "3b: Class tree selection T_BASH restored")
	check(d.b_mobile_primary.text == "+1 (1 Class)", "3b: primary button restored to +1 (1 Class)")

	-- Spend last Class point -> MUST NOT auto-jump to Generic!
	clickWidget(d, d.b_mobile_primary)
	check(actor.talents.T_BASH == 1 and actor.unused_talents == 0, "3b: spent last class point on T_BASH")
	check(d.mobile_active_tree_tab == "class", "3b: spending last Class point NEVER auto-jumps to Generic tab!")

	-- Switch back to Generic -> restores Generic scroll & T_HEAL selection
	clickWidget(d, d.b_tab_generic)
	check(d.c_gtree:getScrollPos() == saved_g_scroll, "3b: Generic tree scroll position restored")
	check(d.selected_item == heal_item, "3b: Generic tree selection T_HEAL restored")

	-- Select a Stat in persistent Stats column while on Generic tab & apply +1
	local str_item = d.tree_stats[1].nodes[1]
	d:mobileSelectItem(str_item, d.c_stat)
	check(d.b_mobile_primary.text == "+1 (1 Stat)", "3b: Stat selection updates primary button to +1 (1 Stat)")
	clickWidget(d, d.b_mobile_primary)
	check(actor.stats[1] == 13 and actor.unused_stats == 1, "3b: Stat increased from persistent Stats column")

	-- Toggle Hide Unlearned in 3-col mode preserves active tab visibility & ui_by_ui mapping
	local cats_before = #d.gtree
	clickWidget(d, d.b_hide_unknown)
	check(actor.levelup_hide_unknown_catgories == true, "3b: Hide Unlearned toggled ON")
	check(#d.gtree < cats_before, "3b: unlearnt generic category hidden")
	check(d.b_hide_unknown.glow == 0.55, "3b: Hide Unlearned active glow is numeric 0.55")
	check(d.ui_by_ui[d.c_ctree] ~= nil and d.ui_by_ui[d.c_gtree] ~= nil, "3b: syncReplaceUI keeps ui_by_ui valid after Hide Unlearned")
	check(d.ui_by_ui[d.c_ctree].hidden and not d.ui_by_ui[d.c_gtree].hidden, "3b: 3-col tab visibility preserved after Hide Unlearned")
	clickWidget(d, d.b_tab_class)
	check(not d.ui_by_ui[d.c_ctree].hidden and d.ui_by_ui[d.c_gtree].hidden, "3b: tab switching still works after Hide Unlearned")
end

-- ============================================================================
-- 4. Merged Contextual Primary (+1 / Unlock / Enhance), Refund, Commit & Rollback
-- ============================================================================
do
	local g = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local actor = makeRichActor{ unused_stats = 2, unused_talents = 2, unused_talents_types = 2 }
	local golem = makeRichActor{ name = "Golem", uid = 2, player = false, unused_stats = 1 }
	actor.alchemy_golem = golem
	local finished = false
	local d = LevelupDialog.new(actor, function() finished = true end)

	-- Track TextzoneList:switchItem force=true calls
	local force_flags = {}
	local orig_switch = d.c_desc.switchItem
	d.c_desc.switchItem = function(self, item, txt, force)
		force_flags[#force_flags + 1] = force
		return orig_switch(self, item, txt, force)
	end

	-- Locked category -> Unlock (1 Cat) -> Enhance (1 Cat) -> refund Enhance -> refund Unlock
	local locked_cat
	for _, c in ipairs(d.ctree) do if c.type == "technique/locked-mastery" then locked_cat = c end end
	check(locked_cat ~= nil, "4a: locked category present")
	check(locked_cat:mobile_badge() == "x1.30" and locked_cat:status():toString() == "x1.30"
		and locked_cat:rawname():find("x1.30", 1, true) and locked_cat:mobile_badge_color()[1] == 220, "106a: locked mastery")
	d:mobileSelectItem(locked_cat, d.c_ctree)
	check(force_flags[#force_flags] == true, "4a: mobileSelectItem calls TextzoneList:switchItem(..., true)")
	check(d.b_mobile_primary.text == "Unlock (1 Cat)" and not d.b_mobile_primary.disabled, "4a: locked category shows enabled Unlock (1 Cat)")
	check(d.b_mobile_minus.disabled, "4a: minus disabled for unlearned category")

	clickWidget(d, d.b_mobile_primary)
	check(actor:knowTalentType("technique/locked-mastery"), "4b: Unlock (1 Cat) unlocked category")
	check(locked_cat:mobile_badge() == "x1.30" and locked_cat:mobile_badge_color()[1] == 0, "106a: unlocked mastery")
	check(actor.unused_talents_types == 1, "4b: 1 category point spent on unlock")
	check(d.b_mobile_primary.text == "Enhance (1 Cat)" and not d.b_mobile_primary.disabled, "4b: known category switches primary label to Enhance (1 Cat)")
	check(not d.b_mobile_minus.disabled, "4b: minus enabled to refund unlock")

	clickWidget(d, d.b_mobile_primary)
	check(math.abs(actor:getTalentTypeMastery("technique/locked-mastery") - 1.50) < 0.001, "4c: Enhance (1 Cat) raised mastery +0.20")
	check(actor.unused_talents_types == 0, "4c: 2nd category point spent on enhance")
	check(d.b_mobile_primary.disabled, "4c: primary disabled once enhanced (and 0 cat pts)")

	clickWidget(d, d.b_mobile_minus)
	check(math.abs(actor:getTalentTypeMastery("technique/locked-mastery") - 1.30) < 0.001, "4d: minus refunded enhancement")
	check(actor.unused_talents_types == 1, "4d: category point refunded")
	clickWidget(d, d.b_mobile_minus)
	check(not actor:knowTalentType("technique/locked-mastery"), "4d: 2nd minus refunded category unlock")
	check(actor.unused_talents_types == 2, "4d: both category points restored")

	-- Detail toggle refreshes c_desc with force=true
	local slash_item = d.ctree[1].nodes[1]
	d:mobileSelectItem(slash_item, d.c_ctree)
	clickWidget(d, d.b_mobile_detail)
	check(config.settings.tome.show_detailed_talents_desc == true, "4e: Detail button toggles detailed desc ON")
	check(force_flags[#force_flags] == true, "4e: toggleDetailedTalentsDesc calls switchItem(..., true)")

	-- Make a pending change, test Cancel -> yesnocancelPopup -> Cancel (stays) -> No (rolls back!)
	clickWidget(d, d.b_mobile_primary)
	check(actor.talents.T_SLASH == 2 and actor.unused_talents == 1, "4f: T_SLASH increased to 2")
	local last_ync = nil
	d.yesnocancelPopup = function(_, title, msg, fct) last_ync = { title = title, msg = msg, fct = fct } end
	clickWidget(d, d.b_mobile_cancel)
	check(last_ync ~= nil and #g.unregistered == 0, "4f: Cancel with pending changes prompts yesnocancelPopup")
	last_ync.fct(false, true) -- cancel popup -> keep dialog open
	check(#g.unregistered == 0 and actor.talents.T_SLASH == 2, "4f: popup cancel keeps dialog open and changes intact")
	last_ync.fct(false, false) -- No -> transactional rollback!
	check(actor.talents.T_SLASH == 1 and actor.unused_talents == 2, "4f: Cancel->No transactionally reverts actor to actor_dup")
	check(finished and g.unregistered[1] == d, "4f: dialog unregistered and on_finish called")

	-- Clean Cancel (no pending changes) closes immediately without popup
	local g2 = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local d_clean = LevelupDialog.new(makeRichActor())
	local prompted = false
	d_clean.yesnocancelPopup = function() prompted = true end
	clickWidget(d_clean, d_clean.b_mobile_cancel)
	check(not prompted and g2.unregistered[1] == d_clean, "4g: Cancel with no pending changes closes immediately")

	-- Confirm commits changes
	local g3 = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local a3 = makeRichActor{ unused_stats = 2 }
	local fin3 = false
	local d3 = LevelupDialog.new(a3, function() fin3 = true end)
	d3:mobileSelectItem(d3.tree_stats[1].nodes[1], d3.c_stat)
	clickWidget(d3, d3.b_mobile_primary)
	clickWidget(d3, d3.b_mobile_confirm)
	check(a3.stats[1] == 13 and a3.unused_stats == 1 and fin3 and g3.unregistered[1] == d3,
		"4h: Confirm commits transactional changes and closes")
end

-- ============================================================================
-- 5. Fail-Closed Actor & Party Liveness Guards
-- ============================================================================
do
	-- 5a. Truthy Party:hasMember table accepted
	local g = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local hero = makeRichActor{ unused_stats = 2 }
	g.player = hero
	g.party = { hasMember = function(_, a) return (a == hero) and { control = "full" } or nil end }
	local d = LevelupDialog.new(hero)
	check(d:isActorLiveForMutation() == true, "5a: truthy Party:hasMember table accepted as live")
	d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
	clickWidget(d, d.b_mobile_primary)
	check(hero.stats[1] == 13, "5a: mutation allowed when actor is live party member (table)")

	-- 5b. Actor dies while dialog open -> fails closed on mutation and Confirm
	hero.dead = true
	check(d:isActorLiveForMutation() == false, "5b: dead actor fails closed")
	clickWidget(d, d.b_mobile_primary)
	check(hero.stats[1] == 13, "5b: +1 blocked for dead actor")
	local fin_called = false
	d.on_finish = function() fin_called = true end
	local ok_confirm = d:mobileConfirm()
	check(ok_confirm == false and not fin_called, "5b: mobileConfirm aborts cleanly for dead actor")
	check(hero.stats[1] == 12, "5b: dead actor pending edits rolled back instead of committed")

	-- 5c. Party:hasMember throws during initial capture -> permanently fails closed!
	local g2 = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local hero2 = makeRichActor{ unused_stats = 2 }
	g2.player = hero2
	local should_throw = true
	g2.party = {
		hasMember = function(_, a)
			if should_throw then error("party table corrupt") end
			return a == hero2 and { control = "full" } or nil
		end,
	}
	local d2 = LevelupDialog.new(hero2)
	should_throw = false -- even if hasMember stops throwing later, initial capture failure fails closed!
	check(d2:isActorLiveForMutation() == false, "5c: throwing Party:hasMember during init fails closed permanently")
	d2:mobileSelectItem(d2.tree_stats[1].nodes[1], d2.c_stat)
	clickWidget(d2, d2.b_mobile_primary)
	check(hero2.stats[1] == 12, "5c: mutation blocked after initial Party:hasMember throw")

	-- 5d. Live Party:hasMember throws at mutation time -> fails closed!
	local g3 = resetEnv(800, 440, 1.0, true, "en_US", 100)
	local hero3 = makeRichActor{ unused_stats = 2, unused_talents_types = 1, inscriptions_slots_added = 0 }
	g3.player = hero3
	local throw_now = false
	g3.party = {
		hasMember = function(_, a)
			if throw_now then error("runtime party error") end
			return a == hero3 and { control = "full" } or nil
		end,
	}
	local d3 = LevelupDialog.new(hero3)
	check(d3:isActorLiveForMutation() == true, "5d: live before runtime throw")
	-- Capture Inscriptions yesnoPopup callback, then break party before user confirms popup
	local pending_yn = nil
	local orig_yn = Dialog.yesnoPopup
	Dialog.yesnoPopup = function(_, title, msg, fct) pending_yn = fct end
	clickWidget(d3, d3.b_inscriptions)
	Dialog.yesnoPopup = orig_yn
	check(pending_yn ~= nil, "5d: Inscriptions yesnoPopup captured")
	throw_now = true
	check(d3:isActorLiveForMutation() == false, "5d: throwing Party:hasMember at mutation time fails closed")
	pending_yn(true)
	check(hero3.inscriptions_slots_added == 0 and hero3.unused_talents_types == 1,
		"5d: deferred Inscriptions confirmation callback fails closed when Party:hasMember throws")
end

-- ============================================================================
-- 6. Full Geometry & Mouse Click Sweep:
--    {320x240, 640x360, 800x440, 1371x617@1.71, 1280x800@1.0, 1280x800@2.0}
--    x {en_US, zh_hans} x {font_scale=100, 140, 170} = 36 cells!
-- ============================================================================
do
	local resolutions = {
		{ name = "320x240@1.0",   w = 320,  h = 240, dp = 1.0,  expect_mode = "3col" },
		{ name = "640x360@1.0",   w = 640,  h = 360, dp = 1.0,  expect_mode = "3col" },
		{ name = "800x440@1.0",   w = 800,  h = 440, dp = 1.0,  expect_mode = "4col" },
		{ name = "1371x617@1.71", w = 1371, h = 617, dp = 1.71, expect_mode = "4col" },
		{ name = "1280x800@1.0",  w = 1280, h = 800, dp = 1.0,  expect_mode = "4col" },
		{ name = "1280x800@2.0",  w = 1280, h = 800, dp = 2.0,  expect_mode = "3col" },
	}
	local locales = { "en_US", "zh_hans" }
	local font_scales = { 100, 140, 170 }

	local sweep_cells = 0
	for _, res in ipairs(resolutions) do
		for _, loc in ipairs(locales) do
			for _, fscale in ipairs(font_scales) do
				sweep_cells = sweep_cells + 1
				local tag = ("%s/%s/fs%d"):format(res.name, loc, fscale)
				resetEnv(res.w, res.h, res.dp, true, loc, fscale)
				-- Stress-test maximum top bar density (level 25, prodigy point + inscriptions available)
				local actor = makeRichActor{ level = 25, unused_prodigies = 1, inscriptions_slots_added = 0 }
				local d = LevelupDialog.new(actor)
				check(d.mobile_layout_mode == res.expect_mode, tag .. ": expected mode " .. res.expect_mode .. " (got " .. tostring(d.mobile_layout_mode) .. ")")
				check(d.mobile_layout.top_wrap == false, tag .. ": top bar is single row")
				check(d.mobile_layout.bottom_button_count <= 5, tag .. ": bottom bar <= 5 buttons")

				-- Collect all visible non-overlay widgets
				local rects = {}
				for idx, u in ipairs(d.uis or {}) do
					if u and not u.hidden and u.ui and not u.ui.hide then
						local rx = (u.x or 0) - (d.ix or 0)
						local ry = (u.y or 0) - (d.iy or 0)
						local rw = u.ui.w or 0
						local rh = u.ui.h or 0
						if u.ui == d.t_messages then
							-- Transient toast overlay must stay strictly within [0, iw] x [0, ih]
							check(rx >= 0 and rx + rw <= d.iw + 1,
								("%s: StatusBox X in bounds (%d..%d <= %d)"):format(tag, rx, rx + rw, d.iw))
							check(ry >= 0 and ry + rh <= d.ih + 1,
								("%s: StatusBox Y in bounds (%d..%d <= %d)"):format(tag, ry, ry + rh, d.ih))
						else
							local name = tostring(u.ui.text or ("ui#" .. idx))
							check(rx >= 0 and rx + rw <= d.iw + 1,
								("%s: %s X overflow (%d..%d > %d)"):format(tag, name, rx, rx + rw, d.iw))
							check(ry >= 0 and ry + rh <= d.ih + 1,
								("%s: %s Y overflow (%d..%d > %d)"):format(tag, name, ry, ry + rh, d.ih))
							rects[#rects + 1] = { name = name, x1 = rx, y1 = ry, x2 = rx + rw, y2 = ry + rh }
						end
					end
				end
				-- Zero pairwise overlap across ALL visible widgets (top bar, tabs, columns, separators, bottom bar)
				local overlap_err = nil
				for i = 1, #rects do
					for j = i + 1, #rects do
						local a, b = rects[i], rects[j]
						local sep = (a.x2 <= b.x1 + 1) or (b.x2 <= a.x1 + 1)
							or (a.y2 <= b.y1 + 1) or (b.y2 <= a.y1 + 1)
						if not sep then
							overlap_err = ("%s: overlap between %s (%d,%d,%d,%d) and %s (%d,%d,%d,%d)"):format(
								tag, a.name, a.x1, a.y1, a.x2, a.y2, b.name, b.x1, b.y1, b.x2, b.y2)
							break
						end
					end
					if overlap_err then break end
				end
				check(overlap_err == nil, overlap_err or (tag .. ": 0 pairwise overlaps"))

				-- Render frame via real toScreen()
				local ok_draw, draw_err = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
				check(ok_draw, tag .. ": toScreen() ok (" .. tostring(draw_err) .. ")")

				-- Verify real Mouse:receiveMouse() clicks reach bottom detail toggle & Hide Unlearned & 3-col tabs
				local before_dtl = config.settings.tome.show_detailed_talents_desc
				clickWidget(d, d.b_mobile_detail)
				check(config.settings.tome.show_detailed_talents_desc ~= before_dtl, tag .. ": b_mobile_detail clickable via Mouse:receiveMouse()")
				if d.mobile_layout_mode == "3col" then
					clickWidget(d, d.b_tab_generic)
					check(d.mobile_active_tree_tab == "generic", tag .. ": b_tab_generic clickable via Mouse:receiveMouse()")
					clickWidget(d, d.b_tab_class)
					check(d.mobile_active_tree_tab == "class", tag .. ": b_tab_class clickable via Mouse:receiveMouse()")
				end
				clickWidget(d, d.b_hide_unknown)
				check(actor.levelup_hide_unknown_catgories == true, tag .. ": b_hide_unknown clickable via Mouse:receiveMouse()")
			end
		end
	end
	check(sweep_cells == 36, "6: completed all 36 geometry/locale/font_scale sweep cells")
end

-- ============================================================================
-- 7. Desktop Isolation (isMobileUI() == false) 100% Untouched
-- ============================================================================
do
	resetEnv(1280, 800, 1.0, false, "en_US", 100)
	local actor = makeRichActor()
	local d = LevelupDialog.new(actor)
	check(d.is_mobile == false, "7a: desktop is_mobile == false")
	check(d.b_mobile_minus == nil and d.b_mobile_primary == nil and d.b_mobile_detail == nil, "7a: desktop creates no mobile bottom buttons")
	check(d.b_tab_class == nil and d.b_tab_generic == nil, "7a: desktop creates no mobile tabs")
	check(d.c_ctree.select_only == false and d.c_gtree.select_only == false, "7a: desktop trees are not select_only")
	check(d.b_hide_unknown == nil and d.c_hide_unknown ~= nil, "7a: desktop keeps Checkbox c_hide_unknown")
	check(d.title ~= nil, "7a: desktop keeps Dialog title")
	local desc_str = d:getTalentDesc(d.ctree[1].nodes[1]):toString()
	check(desc_str:find("Press 'x'", 1, true) ~= nil, "7b: desktop talent desc retains Press 'x' hint")
	local ok_draw = pcall(function() d:toScreen(d.display_x, d.display_y, 1) end)
	check(ok_draw, "7c: desktop toScreen() succeeds")
end

-- ============================================================================
-- 8. Round-1 Review Regressions (R1-M1, R1-M2, R2-M1/R1-N1, R2-M2/R1-N2,
--    R1-N3, R1-N4, R2-N1, R2-N2)
-- ============================================================================
do
	-- Helper: actor using REAL production engine.class:clone() / replaceWith() semantics
	-- (replaceWith deletes all keys and copies every key from backup, including dead/life/alchemy_golem)
	local engine_class = require "engine.class"
	local function makeRealClassActor(opts)
		local a = makeRichActor(opts)
		a.dead = false
		a.life = 100
		a.old_life = 100
		a.die_at = 0
		a.x, a.y = 5, 6
		a.changed = false
		a.clone = engine_class.clone
		a.replaceWith = engine_class.replaceWith
		return a
	end

	-- 8a. R1-M1: Stale Confirm & Deferred Stale Cancel->Yes/No NEVER resurrect dead actor/golem and NEVER invoke on_finish
	do
		-- Case 1: Direct stale Confirm
		local g = resetEnv(800, 440, 1.0, true, "en_US", 100)
		local hero = makeRealClassActor{ unused_stats = 2 }
		local golem = makeRealClassActor{ name = "Golem", uid = 2, player = false, unused_stats = 1 }
		hero.alchemy_golem = golem
		g.player = hero
		local fin_called = false
		local d = LevelupDialog.new(hero, function() fin_called = true end)
		d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
		clickWidget(d, d.b_mobile_primary)
		check(hero.stats[1] == 13, "8a1: STR raised to 13 before death")
		golem.stats[1] = 15
		hero.dead = true; hero.life = -100; hero.old_life = 35; hero.die_at = -10
		golem.dead = true; golem.life = -50; golem.old_life = 20; golem.die_at = -5
		local ok_c = d:mobileConfirm()
		check(ok_c == false and not fin_called, "8a1: stale Confirm returns false and never invokes on_finish")
		check(hero.dead == true and hero.life == -100 and hero.old_life == 35 and hero.die_at == -10,
			"8a1: stale Confirm preserves dead actor liveness/HP fields (no resurrection)")
		check(hero.stats[1] == 12 and hero.unused_stats == 2, "8a1: stale Confirm rolls back unsaved STR 13 -> 12")
		check(golem.dead == true and golem.life == -50 and golem.old_life == 20 and golem.die_at == -5,
			"8a1: stale Confirm preserves dead golem liveness/HP fields")
		check(golem.stats[1] == 12, "8a1: stale Confirm rolls back golem edits safely")

		-- Case 2: Deferred stale Cancel -> Yes
		local g2 = resetEnv(800, 440, 1.0, true, "en_US", 100)
		local hero2 = makeRealClassActor{ unused_stats = 2 }
		local golem2 = makeRealClassActor{ name = "Golem2", uid = 3, player = false }
		hero2.alchemy_golem = golem2
		g2.player = hero2
		local fin2 = false
		local d2 = LevelupDialog.new(hero2, function() fin2 = true end)
		d2:mobileSelectItem(d2.tree_stats[1].nodes[1], d2.c_stat)
		clickWidget(d2, d2.b_mobile_primary)
		local ync_cb = nil
		d2.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
		clickWidget(d2, d2.b_mobile_cancel)
		check(ync_cb ~= nil, "8a2: live Cancel opens yesnocancelPopup")
		hero2.dead = true; hero2.life = -100
		golem2.dead = true; golem2.life = -50
		ync_cb(true, false) -- user picks Yes after death
		check(hero2.dead == true and hero2.life == -100 and hero2.stats[1] == 12,
			"8a2: deferred stale Cancel->Yes rolls back STR without resurrecting hero")
		check(golem2.dead == true and golem2.life == -50,
			"8a2: deferred stale Cancel->Yes preserves dead golem")
		check(not fin2 and g2.unregistered[1] == d2, "8a2: deferred stale Cancel->Yes unregisters and never calls on_finish")

		-- Case 3: Deferred stale Cancel -> No
		local g3 = resetEnv(800, 440, 1.0, true, "en_US", 100)
		local hero3 = makeRealClassActor{ unused_stats = 2 }
		g3.player = hero3
		local fin3 = false
		local d3 = LevelupDialog.new(hero3, function() fin3 = true end)
		d3:mobileSelectItem(d3.tree_stats[1].nodes[1], d3.c_stat)
		clickWidget(d3, d3.b_mobile_primary)
		local ync_cb3 = nil
		d3.yesnocancelPopup = function(_, _, _, fct) ync_cb3 = fct end
		clickWidget(d3, d3.b_mobile_cancel)
		hero3.dead = true; hero3.life = -100
		ync_cb3(false, false) -- user picks No after death
		check(hero3.dead == true and hero3.life == -100 and hero3.stats[1] == 12,
			"8a3: deferred stale Cancel->No rolls back STR without resurrecting hero")
		check(not fin3 and g3.unregistered[1] == d3, "8a3: deferred stale Cancel->No unregisters and never calls on_finish")

		-- Case 4: Direct stale Cancel (actor already dead before pressing Cancel)
		local g4 = resetEnv(800, 440, 1.0, true, "en_US", 100)
		local hero4 = makeRealClassActor{ unused_stats = 2 }
		g4.player = hero4
		local fin4 = false
		local d4 = LevelupDialog.new(hero4, function() fin4 = true end)
		d4:mobileSelectItem(d4.tree_stats[1].nodes[1], d4.c_stat)
		clickWidget(d4, d4.b_mobile_primary)
		hero4.dead = true; hero4.life = -100
		clickWidget(d4, d4.b_mobile_cancel)
		check(hero4.dead == true and hero4.life == -100 and hero4.stats[1] == 12 and not fin4 and g4.unregistered[1] == d4,
			"8a4: direct stale Cancel rolls back safely, preserves dead/life, never invokes on_finish")
	end

	-- 8b. R1-M2: Fail closed when game.party becomes nil (or hasMember removed) after membership captured
	do
		for _, case in ipairs({
			{ name = "player_party_nil", is_player = true, drop_mode = "nil" },
			{ name = "golem_party_nil",  is_player = false, drop_mode = "nil" },
			{ name = "player_no_hasMember", is_player = true, drop_mode = "strip" },
		}) do
			local g = resetEnv(800, 440, 1.0, true, "en_US", 100)
			local hero = makeRealClassActor{ name = "Hero", uid = 1, player = true, unused_stats = 2, unused_talents_types = 2, unused_prodigies = 1, level = 25, inscriptions_slots_added = 0 }
			local target = case.is_player and hero or makeRealClassActor{ name = "Golem", uid = 2, player = false, unused_stats = 2, unused_talents_types = 2, unused_prodigies = 1, level = 25, inscriptions_slots_added = 0 }
			g.player = hero
			g.party = { hasMember = function(_, a) return (a == hero or a == target) and { control = "full" } or nil end }

			local uber_opened = false
			local orig_uber = package.loaded["mod.dialogs.UberTalent"]
			package.loaded["mod.dialogs.UberTalent"] = { new = function() uber_opened = true; return {} end }

			local fin_called = false
			local d = LevelupDialog.new(target, function() fin_called = true end)
			check(d:_isActorLiveForMutation() == true, "8b(" .. case.name .. "): live initially with truthy Party:hasMember table")

			-- Perform 1 legal +1 STR while live, capture deferred Inscriptions callback
			d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
			clickWidget(d, d.b_mobile_primary)
			check(target.stats[1] == 13, "8b(" .. case.name .. "): STR raised to 13 while live")
			local pending_inscr = nil
			local orig_yn = Dialog.yesnoPopup
			Dialog.yesnoPopup = function(_, _, _, fct) pending_inscr = fct end
			clickWidget(d, d.b_inscriptions)
			Dialog.yesnoPopup = orig_yn
			check(pending_inscr ~= nil, "8b(" .. case.name .. "): Inscriptions popup captured while live")
			check(d.selected_item == d.tree_stats[1].nodes[1], "101ar2: Inscriptions retains selected stat")

			-- Now party disappears!
			if case.drop_mode == "nil" then
				g.party = nil
			else
				g.party = {}
			end
			check(d:_isActorLiveForMutation() == false, "8b(" .. case.name .. "): fails closed after party disappears")
			-- +, -, Prodigies, deferred Inscriptions, Confirm all blocked
			clickWidget(d, d.b_mobile_primary)
			check(target.stats[1] == 13, "8b(" .. case.name .. "): +1 blocked")
			clickWidget(d, d.b_mobile_minus)
			check(target.stats[1] == 13, "8b(" .. case.name .. "): -1 blocked")
			clickWidget(d, d.b_prodigies)
			check(not uber_opened, "8b(" .. case.name .. "): Prodigies blocked")
			pending_inscr(true)
			check(target.inscriptions_slots_added == 0 and target.unused_talents_types == 2, "8b(" .. case.name .. "): deferred Inscriptions blocked")
			local ok_c = d:mobileConfirm()
			check(ok_c == false and not fin_called and target.stats[1] == 12,
				"8b(" .. case.name .. "): Confirm fails closed, rolls back STR 13 -> 12, never invokes on_finish")

			package.loaded["mod.dialogs.UberTalent"] = orig_uber
		end
	end

	-- 8c. R2-M1 / R1-N1: Hide Unlearned toggle preserves selected known talent T_SLASH in BOTH 4-col and 3-col modes
	for _, cfg in ipairs({
		{ name = "4col(800x440)", w = 800, h = 440, expect_mode = "4col" },
		{ name = "3col(640x360)", w = 640, h = 360, expect_mode = "3col" },
	}) do
		resetEnv(cfg.w, cfg.h, 1.0, true, "en_US", 100)
		local actor = makeRichActor{ unused_talents = 2 }
		local d = LevelupDialog.new(actor)
		check(d.mobile_layout_mode == cfg.expect_mode, "8c(" .. cfg.name .. "): mode verified")
		d:toScreen(d.display_x, d.display_y, 1)
		local slash_item = d.ctree[1].nodes[1]
		d.c_ctree:selectItem(slash_item)
		d:mobileSelectItem(slash_item, d.c_ctree)
		clickWidget(d, d.b_mobile_primary) -- raise T_SLASH 1 -> 2 so both + and - are enabled
		check(actor.talents.T_SLASH == 2 and not d.b_mobile_primary.disabled and not d.b_mobile_minus.disabled,
			"8c(" .. cfg.name .. "): T_SLASH selected with + and - both enabled before toggle")
		clickWidget(d, d.b_hide_unknown)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.selected_item ~= nil and d.selected_item.talent == "T_SLASH",
			"8c(" .. cfg.name .. "): Hide Unlearned preserves T_SLASH selection")
		check(d.c_ctree.last_mz ~= nil and d.c_ctree.last_mz.item.talent == "T_SLASH",
			"8c(" .. cfg.name .. "): Hide Unlearned preserves T_SLASH highlight on rebuilt c_ctree")
		check(not d.b_mobile_primary.disabled and not d.b_mobile_minus.disabled,
			"8c(" .. cfg.name .. "): + and - stay enabled for preserved T_SLASH")
	end

	-- 8d. R2-M2 / R1-N2: Zero dual-selection highlight in 3-col mode when Stat is selected
	do
		resetEnv(640, 360, 1.0, true, "en_US", 100)
		local actor = makeRichActor{ unused_stats = 3 }
		local d = LevelupDialog.new(actor)
		d:toScreen(d.display_x, d.display_y, 1)
		-- Select T_SLASH on Class tab
		local slash_item = d.ctree[1].nodes[1]
		d.c_ctree:selectItem(slash_item)
		d:mobileSelectItem(slash_item, d.c_ctree)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.c_ctree.last_mz ~= nil, "8d: T_SLASH highlighted initially")

		-- Also select T_HEAL on Generic tab so Generic has saved tab identity, then return to Class
		clickWidget(d, d.b_tab_generic)
		d:toScreen(d.display_x, d.display_y, 1)
		local heal_item = d.gtree[2].nodes[1]
		d.c_gtree:selectItem(heal_item)
		d:mobileSelectItem(heal_item, d.c_gtree)
		clickWidget(d, d.b_tab_class)
		d:toScreen(d.display_x, d.display_y, 1)

		-- Now select STR in persistent Stats column & click +1 (1 Stat)
		local str_item = d.tree_stats[1].nodes[1]
		d.c_stat:selectItem(str_item)
		d:mobileSelectItem(str_item, d.c_stat)
		clickWidget(d, d.b_mobile_primary)
		d:toScreen(d.display_x, d.display_y, 1)
		check(actor.stats[1] == 13, "8d: STR increased to 13")
		check(d.c_stat.last_mz ~= nil and d.c_stat.last_mz.item.stat == actor.STAT_STR, "8d: STR highlighted in c_stat")
		check(d.c_ctree.last_mz == nil, "8d: c_ctree has NO stale dual highlight after +1 STR")

		-- Switch to Generic tab while STR is selected -> Generic tree must NOT draw dual highlight!
		clickWidget(d, d.b_tab_generic)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.c_stat.last_mz ~= nil and d.c_stat.last_mz.item.stat == actor.STAT_STR, "8d: STR stays highlighted after tab switch")
		check(d.c_gtree.last_mz == nil, "8d: c_gtree has NO dual highlight when switching tabs while STR selected")

		-- Switch back to Class tab while STR is still selected -> Class tree must NOT draw dual highlight!
		clickWidget(d, d.b_tab_class)
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.c_ctree.last_mz == nil, "8d: c_ctree has NO dual highlight when switching back while STR selected")
	end

	-- 8e. R1-N3: StatusBox skips text draw when iw <= 0 or ih <= 0
	do
		resetEnv(320, 240, 1.0, true, "en_US", 100)
		local sb0 = StatusBox.new{ width = 0, delay = 1 }
		sb0:setTextColor("Should not draw", { r = 255, g = 255, b = 255 })
		screen_draws = {}
		sb0:display(0, 0, 1)
		check(#screen_draws == 0, "8e: StatusBox with iw == 0 emits 0 draws")
		sb0.iw = 100
		sb0.ih = 0
		screen_draws = {}
		sb0:display(0, 0, 1)
		check(#screen_draws == 0, "8e: StatusBox with ih == 0 emits 0 draws")
	end

	-- 8f. R1-N4: Strict desktop isolation in StatusBox & LevelupDialog:init
	do
		local g = resetEnv(1280, 800, 1.0, false, "en_US", 170)
		-- StatusBox desktop uses textureToScreen (unscaled) even for oversized text
		local sb_pc = StatusBox.new{ width = 80, delay = 1 }
		sb_pc:setTextColor("Very long desktop status message that exceeds 80px width", { r = 255, g = 255, b = 255 })
		local tex_to_screen_called = false
		local orig_tts = sb_pc.textureToScreen
		sb_pc.textureToScreen = function(...)
			tex_to_screen_called = true
			return orig_tts(...)
		end
		sb_pc:display(0, 0, 1)
		check(tex_to_screen_called, "8f: desktop StatusBox delegates to unscaled textureToScreen identically to parent")

		-- LevelupDialog desktop init makes 0 Party:hasMember queries
		local party_calls = 0
		g.party = { hasMember = function() party_calls = party_calls + 1; return true end }
		local hero_pc = makeRichActor()
		g.player = hero_pc
		local d_pc = LevelupDialog.new(hero_pc)
		check(d_pc.is_mobile == false and party_calls == 0,
			"8f: desktop LevelupDialog:init makes 0 Party:hasMember queries (got " .. tostring(party_calls) .. ")")
	end

	-- 8g. R2-N1: Ultra-narrow 320x240 @ fs=140/170% renders non-empty category title prefix
	for _, loc in ipairs({ "en_US", "zh_hans" }) do
		for _, fs in ipairs({ 140, 170 }) do
			resetEnv(320, 240, 1.0, true, loc, fs)
			local actor = makeRichActor()
			local d = LevelupDialog.new(actor)
			d:toScreen(d.display_x, d.display_y, 1)
			local hl = d.ctree[1]._last_header_layout
			check(hl ~= nil and hl.name_w > 0,
				("8g(320x240/%s/fs%d): non-empty category title drawn (name_w=%s)"):format(loc, fs, tostring(hl and hl.name_w)))
			if hl and hl.badge_x then
				check(hl.name_x + hl.name_w < hl.badge_x,
					("8g(320x240/%s/fs%d): title prefix does not overlap badge"):format(loc, fs))
			end
		end
	end

	-- 8h. R2-N2: 1280x800 @ dp=2.0 uses true dp-scaled 44-48dp 3-col icons (88-96px, not 48px)
	do
		resetEnv(1280, 800, 2.0, true, "en_US", 100)
		local actor = makeRichActor()
		local d = LevelupDialog.new(actor)
		check(d.mobile_layout_mode == "3col", "8h: 1280x800@2.0 uses 3-col mode")
		check(d.mobile_layout.icon_s >= util.dp(44) and d.mobile_layout.icon_s <= util.dp(48),
			("8h: 1280x800@2.0 icon_s is true 44-48dp (%d in [%d, %d])"):format(d.mobile_layout.icon_s, util.dp(44), util.dp(48)))
	end

	-- 8i. R1-M1 (batch91r2): Preserve replacement golem G2 (UID 99, STR 42) or cleared nil across ALL 3 rollback paths
	--     using REAL engine.class:clone() / replaceWith() semantics, while still rolling back original golem G1 when intact.
	do
		local paths = { "live_cancel_no", "stale_confirm", "deferred_stale_cancel_yes" }
		for _, path in ipairs(paths) do
			-- Case A: Original golem G1 replaced by new live golem G2 (UID 99, STR 42)
			local g = resetEnv(800, 440, 1.0, true, "en_US", 100)
			local hero = makeRealClassActor{ name = "Alchemist", uid = 1, unused_stats = 2 }
			local g1 = makeRealClassActor{ name = "Golem1", uid = 2, player = false, unused_stats = 1 }
			g1.stats[1] = 15
			hero.alchemy_golem = g1
			g.player = hero
			local fin = false
			local d = LevelupDialog.new(hero, function() fin = true end)
			d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
			clickWidget(d, d.b_mobile_primary) -- hero STR 12 -> 13
			check(hero.stats[1] == 13, "8i(" .. path .. "/G2): hero STR raised to 13")

			local g2 = makeRealClassActor{ name = "Golem2", uid = 99, player = false, unused_stats = 0 }
			g2.stats[1] = 42
			hero.alchemy_golem = g2

			if path == "live_cancel_no" then
				local ync_cb = nil
				d.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d, d.b_mobile_cancel)
				check(ync_cb ~= nil, "8i(live_cancel_no/G2): popup opened")
				ync_cb(false, false)
				check(fin == true, "8i(live_cancel_no/G2): live Cancel->No invokes on_finish")
			elseif path == "stale_confirm" then
				hero.dead = true; hero.life = -100
				local ok_c = d:mobileConfirm()
				check(ok_c == false and not fin and hero.dead == true and hero.life == -100,
					"8i(stale_confirm/G2): stale Confirm fails closed without resurrecting hero")
			else
				local ync_cb = nil
				d.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d, d.b_mobile_cancel)
				hero.dead = true; hero.life = -100
				ync_cb(true, false)
				check(not fin and hero.dead == true and hero.life == -100,
					"8i(deferred_stale_cancel_yes/G2): deferred stale Cancel->Yes fails closed without resurrecting hero")
			end
			check(hero.stats[1] == 12, "8i(" .. path .. "/G2): hero STR rolled back 13 -> 12")
			check(hero.alchemy_golem == g2, "8i(" .. path .. "/G2): replacement golem G2 stays attached")
			check(g2.uid == 99 and g2.stats[1] == 42 and g2.name == "Golem2",
				("8i(%s/G2): G2 untouched (uid=%s, str=%s)"):format(path, tostring(g2.uid), tostring(g2.stats[1])))

			-- Case B: Original golem G1 cleared to nil
			local g_nil = resetEnv(800, 440, 1.0, true, "en_US", 100)
			local hero_n = makeRealClassActor{ name = "Alchemist", uid = 1, unused_stats = 2 }
			local g1_n = makeRealClassActor{ name = "Golem1", uid = 2, player = false }
			hero_n.alchemy_golem = g1_n
			g_nil.player = hero_n
			local fin_n = false
			local d_n = LevelupDialog.new(hero_n, function() fin_n = true end)
			d_n:mobileSelectItem(d_n.tree_stats[1].nodes[1], d_n.c_stat)
			clickWidget(d_n, d_n.b_mobile_primary)
			hero_n.alchemy_golem = nil

			if path == "live_cancel_no" then
				local ync_cb = nil
				d_n.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d_n, d_n.b_mobile_cancel)
				ync_cb(false, false)
			elseif path == "stale_confirm" then
				hero_n.dead = true; hero_n.life = -100
				d_n:mobileConfirm()
			else
				local ync_cb = nil
				d_n.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d_n, d_n.b_mobile_cancel)
				hero_n.dead = true; hero_n.life = -100
				ync_cb(true, false)
			end
			check(hero_n.stats[1] == 12, "8i(" .. path .. "/nil): hero STR rolled back 13 -> 12")
			check(hero_n.alchemy_golem == nil, "8i(" .. path .. "/nil): cleared alchemy_golem stays nil (no stale snapshot reattached)")

			-- Case C: Original golem G1 still attached -> rolls back G1 unsaved edits while preserving G1 dead/life
			local g_same = resetEnv(800, 440, 1.0, true, "en_US", 100)
			local hero_s = makeRealClassActor{ name = "Alchemist", uid = 1, unused_stats = 2 }
			local g1_s = makeRealClassActor{ name = "Golem1", uid = 2, player = false }
			g1_s.stats[1] = 15
			hero_s.alchemy_golem = g1_s
			g_same.player = hero_s
			local d_s = LevelupDialog.new(hero_s)
			d_s:mobileSelectItem(d_s.tree_stats[1].nodes[1], d_s.c_stat)
			clickWidget(d_s, d_s.b_mobile_primary)
			g1_s.stats[1] = 19 -- simulated unsaved golem levelup edit
			g1_s.dead = true; g1_s.life = -55

			if path == "live_cancel_no" then
				local ync_cb = nil
				d_s.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d_s, d_s.b_mobile_cancel)
				ync_cb(false, false)
			elseif path == "stale_confirm" then
				hero_s.dead = true; hero_s.life = -100
				d_s:mobileConfirm()
			else
				local ync_cb = nil
				d_s.yesnocancelPopup = function(_, _, _, fct) ync_cb = fct end
				clickWidget(d_s, d_s.b_mobile_cancel)
				hero_s.dead = true; hero_s.life = -100
				ync_cb(true, false)
			end
			check(hero_s.alchemy_golem == g1_s, "8i(" .. path .. "/G1): live original golem G1 table remains attached")
			check(g1_s.stats[1] == 15, "8i(" .. path .. "/G1): original golem G1 unsaved STR rolled back 19 -> 15")
			check(g1_s.dead == true and g1_s.life == -55, "8i(" .. path .. "/G1): original golem G1 dead/life preserved")
		end
	end
end

-- Batch 101a. Inspect the rendered TextzoneList, since erase retains cur_item.
local function detail(d)
	local line = d.c_desc.list and d.c_desc.list[1]
	return line and line.rendered_text or ""
end

local function pointer(tree, talent, button)
	for _, zone in ipairs(tree.mousezones) do
		if zone.item.talent == talent then
			local pos = tree:getScrollPos()
			local x = math.floor((zone.x1 + zone.x2)/2)
			local y = math.floor((math.max(0, zone.y1 - pos) + math.min(tree.h, zone.y2 - pos))/2)
			if button then tree.mouse:receiveMouse(button, x, y, true)
			else tree.mouse:receiveMouseMotion(nil, x, y, 1, 0) end
			return
		end
	end
	error("Missing mousezone for " .. talent)
end

do
	local g = resetEnv(320, 240, 1, true, "en_US", 170)
	local a = makeRichActor()
	g.player = a
	local d = LevelupDialog.new(a)
	local tree = d.c_ctree
	local function visible(item)
		d:toScreen(d.display_x, d.display_y, 1)
		local mz, pos = tree.last_mz, tree:getScrollPos()
		return mz and mz.item == item and d.selected_item == item
			and mz.y2 > pos and mz.y1 < pos + tree.h
	end
	d:toScreen(d.display_x, d.display_y, 1)
	pointer(tree, "T_SLASH", "left")
	local header = tree.tree[1]
	check(d.selected_item == header.nodes[1] and header.h > tree.h, "101ar2: selected Slash in oversized category")
	tree.key:triggerVirtual("MOVE_UP")
	tree.key:triggerVirtual("ACCEPT")
	check(visible(header) and a.unused_talents_types == 2, "101ar2: header visible before footer spend")
	clickWidget(d, d.b_mobile_primary)
	check(a.unused_talents_types == 1 and a.__increased_talent_types[header.type] == 1,
		"101ar2: footer enhances visible category")
	header.nodes[2].break_line = true
	tree:redrawAllItems()
	tree.key:triggerVirtual("MOVE_DOWN")
	for j = 2, #header.nodes do tree.key:triggerVirtual("MOVE_RIGHT") end
	check(visible(header.nodes[#header.nodes]) and tree:getScrollPos() > 0,
		"101ar2: wrapped final talent scrolls into view")
	tree.tree = {header}
	tree:redrawAllItems()
	for _, key in ipairs{"MOVE_DOWN", "MOVE_UP"} do
		d:mobileSelectItem(nil)
		tree:setFocus(false)
		tree:setFocus(true)
		check(not tree.selected_item, "101ar2: focus alone leaves tree unselected")
		tree.key:triggerVirtual(key)
		check(visible(header), "101ar2: first " .. key .. " selects sole category")
	end
	tree.key:triggerVirtual("MOVE_DOWN")
	tree.key:triggerVirtual("MOVE_RIGHT")
	d:mobileSelectItem(nil)
	tree.key:triggerVirtual("MOVE_RIGHT")
	check(visible(header.nodes[1]), "101ar2: horizontal entry ignores previous column")
end

for _, w in ipairs{640, 800} do
	local g = resetEnv(w, 360, 1, true)
	local a = makeRichActor{level=25, unused_prodigies=1}
	g.player = a
	local d = LevelupDialog.new(a)
	d:toScreen(d.display_x, d.display_y, 1)
	local tree = d.c_ctree
	local function selected(tid)
		local item = d.selected_item
		local name = a.talents_def[tid].name
		check(item and item.talent == tid and tree.last_mz and tree.last_mz.item == item
			and detail(d):find(tid, 1, true) and d.b_mobile_primary.text == "+1 (1 Class)"
			and (not d.t_mobile_sel or tostring(d.t_mobile_sel.text):find(name, 1, true)),
			"101a: matching highlight, detail and footer for " .. tid)
	end
	local function cleared()
		check(not d.selected_item and not tree.last_mz and d.b_mobile_primary.disabled
			and d.b_mobile_minus.disabled and not detail(d):find("T_BASH")
			and not detail(d):find("Unlockable martial tree"), "101a: no stale actions or details")
	end
	pointer(tree, "T_SLASH", "left")
	selected("T_SLASH")
	pointer(tree, "T_BASH")
	selected("T_SLASH")
	pointer(tree, "T_BASH", "wheeldown")
	d:toScreen(d.display_x, d.display_y, 1)
	selected("T_SLASH")
	tree.key:triggerVirtual("MOVE_RIGHT")
	selected("T_BASH")
	if w == 640 then
		clickWidget(d, d.b_tab_generic)
		cleared()
		clickWidget(d, d.b_tab_class)
		selected("T_BASH")
	end
	clickWidget(d, d.b_mobile_primary)
	selected("T_BASH")
	check(a.talents.T_BASH == 1 and a.talents.T_SLASH == 1, "101a: keyboard target receives point")
	clickWidget(d, d.b_mobile_minus)
	selected("T_BASH")
	check(a.talents.T_BASH == 0 and a.unused_talents == 2, "101a: refund matches keyboard target")
	clickWidget(d, d.b_class)
	cleared()
	check(detail(d) ~= "" and not d:mobilePrimaryAction(), "101a: pool help disables spending")
	d:mobileSelectItem(d.ctree[1].nodes[2], tree)
	selected("T_BASH")
	d:mobileSelectItem(nil, tree)
	cleared()
	check(detail(d):find("Tap a stat", 1, true) and not detail(d):find("T_BASH", 1, true)
		and d.c_desc.scrollbar.pos == 0, "109r2: clearing selection restores the guide at the top")
	local locked
	for _, cat in ipairs(d.ctree) do if cat.type == "technique/locked-mastery" then locked = cat end end
	d:mobileSelectItem(locked, tree)
	check(detail(d):find("Unlockable martial tree"), "101a: locked category described")
	clickWidget(d, d.b_hide_unknown)
	tree = d.c_ctree
	cleared()
	check(not d.t_mobile_actor and d.title:find("Hero")
		and d.title:find("25"), "101a: persistent hero header")

	-- Simulate delayed footer events after a tree rebind or visibility change.
	d:mobileSelectItem(d.ctree[1].nodes[1], tree)
	tree:selectItem(d.ctree[1].nodes[2])
	check(not d:mobilePrimaryAction() and a.unused_talents == 2, "101a: stale talent identity rejected")
	d:mobileSelectItem(d.ctree[1].nodes[1], tree)
	d:toggleDisplay(tree, false)
	check(not d:mobilePrimaryAction() and a.unused_talents == 2, "101a: hidden source rejected")
	d:toggleDisplay(tree, true)

	local slash = d.ctree[1].nodes[1]
	d:toScreen(d.display_x, d.display_y, 1)
	d:mobileSelectItem(slash, tree)
	local pane, plus, minus = d.c_desc.cur_item, d.b_mobile_primary.disabled, d.b_mobile_minus.disabled
	for _, key in ipairs{"b_stat", "b_class", "b_generic", "b_types", "b_prodigies", "b_inscriptions"} do
		local button = d[key]
		local ui = d.ui_by_ui[button]
		local x, y = ui.x + math.floor(button.w / 2), ui.y + math.floor(button.h / 2)
		d:mouseEvent(nil, x, y, 1, 0, x, y, "motion")
		check(d._last_mouse_ui == ui and d.selected_item == slash and tree.last_mz and tree.last_mz.item == slash
			and d.c_desc.cur_item == pane and d.b_mobile_primary.disabled == plus and d.b_mobile_minus.disabled == minus,
			"101ar2: hover preserves selection over " .. key)
	end

	-- UberTalent builds one column for each core stat.
	for _, stat in ipairs{"strength", "dexterity", "constitution", "magic", "willpower", "cunning"} do
		local id = "T_UBER_" .. stat:upper()
		a.talents_def[id] = {id=id, name=stat, type={"uber/" .. stat, 1}, uber=true,
			display_entity=engine.Entity.new{image=stat .. ".png"}}
	end
	local pending = {}
	d.on_finish_prodigies = pending
	check(d.b_prodigies.text:find("1") and d.b_prodigies.glow, "101ar2: initial prodigy available")
	for _, count in ipairs{0, 1} do
		clickWidget(d, d.b_prodigies)
		local child = g.registered[#g.registered]
		check(child and child.levelup_end_prodigies == pending and d.selected_item == slash,
			"101ar2: opening Prodigies preserves parent selection")
		child:_selectMobileItem(child.list[1][1], child.c_list)
		clickWidget(child, count == 0 and child.b_learn or child.b_unlearn)
		clickWidget(child, child.b_close)
		a.unused_talents = count
		d:on_recover_focus()
		selected("T_SLASH")
		check(g.unregistered[#g.unregistered] == child and a.unused_prodigies == count
			and pending.T_UBER_STRENGTH == (count == 0)
			and d.on_finish_prodigies == pending and d.b_prodigies.text:find(tostring(count))
			and d.b_class.text == "Class: " .. count and d.b_mobile_minus.disabled == minus
			and (not not d.b_prodigies.glow) == (count > 0) and d.b_mobile_primary.disabled == (count == 0),
			"101ar2: live focus refresh at " .. count)
	end

	local golem = makeRichActor{uid=2, name="Golem" .. string.rep(" Long", 40), level=17, player=false}
	a.alchemy_golem = golem
	g.party = {hasMember=function(_, who) return who == golem or who == a end}
	local gd = LevelupDialog.new(golem)
	gd:mobileSelectItem(gd.tree_stats[1].nodes[1], gd.c_stat)
	check(not gd.t_mobile_actor and gd.title:find("17")
		and gd.title:find("Golem") and detail(gd):find(golem.name, 1, true),
		"101a: persistent golem header and full name in detail")
end

for _, locale in ipairs{"en_US", "zh_hans"} do
	resetEnv(800, 440, 1, true, locale)
	local a = makeRichActor()
	local d = LevelupDialog.new(a)
	local function blocked(item, tree, expected)
		d:mobileSelectItem(item, tree)
		local reason = d:getMobileSelectionCapabilities(item).reason
		check(reason and reason ~= "" and detail(d):find(reason, 1, true)
			and (not expected or reason:find(expected, 1, true))
			and (locale ~= "zh_hans" or reason:find("[\128-\255]"))
			and d.b_mobile_primary.disabled and not d:mobilePrimaryAction(), "101a: localized guard " .. tostring(reason))
	end
	local slash = d.ctree[1].nodes[1]
	local talent = a:getTalentFromId(slash.talent)
	local old_require, old_can, old_getval = talent.require, a.canLearnTalent, util.getval
	local requirements = {level=function(rank) return 30 + rank end}
	a.canLearnTalent = function() return false end
	util.getval = function(value, ...)
		assert(value ~= requirements, "getval would sample requirement tables")
		return old_getval(value, ...)
	end
	talent.require = requirements
	blocked(slash, d.c_ctree, "32")
	talent.require = function() return requirements end
	blocked(slash, d.c_ctree, "32")
	talent.require, a.canLearnTalent, util.getval = old_require, old_can, old_getval
	a.stats[1] = 34
	blocked(d.tree_stats[1].nodes[1], d.c_stat, "34")
	for _, cat in ipairs(d.ctree) do
		if cat.type == "technique/locked-mastery" then
			a.talents_types_def[cat.type].min_lev = 27
			blocked(cat, d.c_ctree, "27")
		end
	end
	local cat = d.ctree[1]
	a.__increased_talent_types[cat.type] = 1
	blocked(cat, d.c_ctree)
	a.__increased_talent_types[cat.type] = nil
	a.unused_talents_types, a.unused_talents, a.unused_generics = 0, 0, 0
	blocked(cat, d.c_ctree)
	blocked(cat.nodes[1], d.c_ctree)
	blocked(d.gtree[1].nodes[1], d.c_gtree)
end

do
	resetEnv(1280, 800, 1, false)
	local a = makeRichActor()
	local d = LevelupDialog.new(a)
	d:toScreen(d.display_x, d.display_y, 1)
	pointer(d.c_ctree, "T_SLASH")
	check(d.c_ctree.last_mz.item.talent == "T_SLASH" and d.last_drawn_talent == "T_SLASH", "101a: desktop hover previews")
	pointer(d.c_ctree, "T_BASH", "left")
	check(a.talents.T_BASH == 1 and a.talents.T_SLASH == 1, "101a: desktop click spends directly")
end

-- Use the production dark title offset and a 16pt base font.
Base.ui_conf.dark.title_bar = {x=0, y=-18, w=4, h=25}
for _, res in ipairs{{640,360,1}, {800,440,1,4}, {1000,480,1,4}, {1200,540,1,5},
		{1371,617,1.714,4}, {2400,1080,2,5}} do
	for _, scale in ipairs{100,140} do
		resetEnv(res[1], res[2], res[3], true, "en_US", scale)
		refreshBaseFonts(scale, 16)
		local d = LevelupDialog.new(makeRichActor{name="#RED#Isbig#LAST##", level=1})
		local tag = ("106ar: %d at %d%%"):format(res[1], scale)
		local m = d.mobile_layout
		check(d.title == "Levelup: Isbig (Lv.1)" and not d.t_mobile_actor and m.body_y == m.top_h + 4,
			tag .. " sanitized title and recovered body")
		-- The previous layout used a 5px inset and a one-line actor Textzone.
		local old_body = d.h - 10 - Base.font_h - m.top_h - m.btn_h - 8
		check(d.frame.title_y == math.max(-18, -d.display_y) and d.iy == 7 + Base.font_bold_h + d.frame.title_y
			and m.body_h > old_body, tag .. " positive body gain")
		if res[4] then
			check(d.ctree[1].h * res[4] <= d.c_ctree.h, tag .. " expanded rows")
			check(d.c_stat.max_h <= m.body_h, tag .. " all six stats visible")
		end
	end
end

local function changeArea(w, h)
	env_w, env_h, game.w, game.h = w, h, w, h
end

-- Exercise the root Mouse and the touch resolver without committing the dialog.
local function verifyGeometry(d)
	for i, u in ipairs(d.uis) do
		local b = u.ui
		if not u.hidden and b ~= d.t_messages then
			check(u.x >= d.ix and u.y >= d.iy and u.x+b.w <= d.ix+d.iw and u.y+b.h <= d.iy+d.ih,
				("109: bounds at %d, widget %d"):format(game.w, i))
			for j = 1, i-1 do
				local v = d.uis[j]
				check(v.hidden or v.ui == d.t_messages or u.x+b.w <= v.x or v.x+v.ui.w <= u.x
					or u.y+b.h <= v.y or v.y+v.ui.h <= u.y,
					("109: overlap at %d, widgets %d and %d"):format(game.w, i, j))
			end
		end
	end
end

local function verifyButtons(d, names)
	local tm = require "engine.TouchManager"
	for _, name in ipairs(names) do
		local b = assert(d[name], name)
		local u = assert(d.ui_by_ui[b])
		local x, y = d.display_x + u.x, d.display_y + u.y
		for _, offset in ipairs{0, 0.5, 1} do
			local hit = tm:_resolveTarget(d.mouse, x + math.floor(offset*(b.w-1)), y + math.floor(offset*(b.h-1)))
			check(hit.widget == b, "109: touch " .. name .. " at " .. game.w)
		end
		local callback, called = b.fct, false
		b.fct = function() called = true end
		clickWidget(d, b)
		b.fct = callback
		check(d._last_mouse_ui == u and (called or b.disabled), "109: Mouse " .. name .. " at " .. game.w)
	end
end

core.mouse = core.mouse or {}
core.mouse.setTouchMouseEvents = function(enabled) return enabled == false end
-- A fixed-size HUD area moves under a stationary pointer. Each direction
-- puts the opposite stat action under the original press.
do
	local g = resetEnv(1200, 540, 1, true, "en_US", 140)
	local a = makeRichActor()
	g.player = a
	local d = LevelupDialog.new(a)
	d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
	clickWidget(d, d.b_mobile_primary)
	local tree, hud = d.c_stat, util.getHudSafeArea
	local tm = require "engine.TouchManager"
	local x = d.display_x + d.ui_by_ui[d.b_mobile_minus].x + 130
	local y = d.display_y + d.ui_by_ui[d.b_mobile_minus].y + 10
	changeArea(1410, 540)
	for _, offset in ipairs{105, 0} do
		local from = offset == 105 and d.b_mobile_primary or d.b_mobile_minus
		local target = offset == 105 and d.b_mobile_minus or d.b_mobile_primary
		check(tm:_resolveTarget(d.mouse, x, y).widget == from and not target.disabled, "109r2: live stat action")
		d.mouse:receiveMouse("left", x, y, false)
		d.mouse:receiveTouch(2, x, y, 0, 0, 1, false, false, 1, 100)
		check(next(tm.fingers), "109r2: touch active before move")
		util.getHudSafeArea = function() return {x=offset, y=0, w=1200, h=540} end
		d:reclampToSafeArea()
		check(d.c_stat == tree and #tree.mouse.areas > 0 and not next(tm.fingers)
			and tm:_resolveTarget(d.mouse, x, y).widget == target, "109r2: move cancels input and keeps live widgets")
		d.mouse:receiveMouse("left", x, y, true)
		check(a.unused_stats == 2 and d.stats_increased[1] == 1, "109r2: no stationary release refund or spend")
	end
	util.getHudSafeArea = hud
	clickWidget(d, d.b_mobile_minus)
	check(a.unused_stats == 3, "109r2: fresh refund after move")
end

do
	local g = resetEnv(640, 320, 1, true, "en_US", 140)
	local a = makeRichActor()
	g.player = a
	local d = LevelupDialog.new(a)
	local initial = detail(d)
	d:mobileSelectItem(d.ctree[1].nodes[1], d.c_ctree)
	clickWidget(d, d.b_tab_generic)
	check(d.mobile_layout_mode == "3col" and detail(d) == initial and d.c_desc.scrollbar.pos == 0,
		"109r2: empty tab restores guide")
	changeArea(1200, 540)
	d:reclampToSafeArea()
	check(d.mobile_layout_mode == "4col" and d.w == 1144 and d.h == 508, "109r2: grow from narrow")
	-- Cross the exact 700dp threshold without changing either rounded inset.
	changeArea(766, 400)
	d:reclampToSafeArea()
	local iw, ih = d.iw, d.ih
	check(iw == 700 and d.mobile_layout_mode == "4col", "109r2: threshold before density change")
	env_dp = 1.002
	d:reclampToSafeArea()
	check(d.iw == iw and d.ih == ih and d.mobile_layout_mode == "3col", "109r2: density alone changes layout")
	env_dp = 1
	d:reclampToSafeArea()
	check(d.iw == iw and d.ih == ih and d.mobile_layout_mode == "4col", "109r2: density-only reclamp")
	changeArea(1200, 540)
	d:reclampToSafeArea()
	changeArea(1371, 617)
	env_dp = 1.714
	d:reclampToSafeArea()
	check(d.mobile_layout_mode == "4col" and d.w == 1275 and d.h == 563, "109r2: high-density growth")
	verifyGeometry(d)
end

local sizes = {{1200,540}, {640,320}, {568,320}, {320,240}, {1200,540}}
for _, locale in ipairs{"en_US", "zh_hans"} do
	local g = resetEnv(1200, 540, 1, true, locale, 140)
	local a = makeRichActor{level=25}
	g.player = a
	local clone, backups = a.clone, 0
	function a:clone() backups = backups + 1 return clone(self) end
	local d = LevelupDialog.new(a)
	local snapshot = d.actor_dup
	local guide = locale == "en_US" and "Tap a stat" or "点击属性"
	check(detail(d):find(guide, 1, true), "109: localized guide")
	d:mobileSelectItem(d.tree_stats[1].nodes[1], d.c_stat)
	check(not detail(d):find(guide, 1, true), "109: guide replaced")
	clickWidget(d, d.b_mobile_primary)
	clickWidget(d, d.b_hide_unknown)
	clickWidget(d, d.b_mobile_detail)
	local heal = d.c_gtree:selectByIdentity("talent", "T_HEAL")
	d:mobileSelectItem(heal, d.c_gtree)
	local preview = detail(d)
	check(heal and preview:find("T_HEAL"), "109: generic preview")
	d.c_desc.scrollbar.pos = 20
	d:mobileSelectItem(nil)
	check(detail(d):find(guide, 1, true) and not detail(d):find("T_HEAL") and d.c_desc.scrollbar.pos == 0,
		"109r2: localized guide restored")
	d:mobileSelectItem(heal, d.c_gtree)
	local tm = require "engine.TouchManager"
	for i, size in ipairs(sizes) do
		local old = d.c_gtree
		if i > 1 then
			local u = d.ui_by_ui[old]
			d.mouse:receiveMouse("left", d.display_x+u.x+6, d.display_y+u.y+6, false)
			d.mouse:receiveTouch(1, d.display_x+u.x+6, d.display_y+u.y+6, 0, 0, 1, false, false, 1, 100)
			check(next(tm.fingers), "109: captured touch")
		end
		changeArea(unpack(size))
		d:reclampToSafeArea()
		if i > 1 then
			check(not next(tm.fingers) and not d._last_mouse_ui and #old.mouse.areas == 0, "109: released input")
			local b = d.b_mobile_confirm
			local entry, callback, fired = d.ui_by_ui[b], b.fct, false
			b.fct = function() fired = true end
			d.mouse:receiveMouse("left", d.display_x+entry.x+5, d.display_y+entry.y+5, true)
			b.fct = callback
			check(not fired, "109: stale release cannot confirm")
		end
		d:toScreen(d.display_x, d.display_y, 1)
		check(d.mobile_layout_mode == (game.w == 1200 and "4col" or "3col"), "109: layout mode")
		check(d.actor_dup == snapshot and backups == 1 and a.unused_stats == 2 and d.stats_increased[1] == 1,
			"109: original transaction")
		check(d:mobileSelectionValid() and d.selected_item == heal and detail(d) == preview
			and d.b_hide_unknown.checked and config.settings.tome.show_detailed_talents_desc, "109: preserved preview and settings")
		verifyGeometry(d)
		verifyButtons(d, {"b_stat","b_class","b_generic","b_types","b_prodigies","b_inscriptions","b_hide_unknown",
			"b_mobile_minus","b_mobile_primary","b_mobile_detail","b_mobile_cancel","b_mobile_confirm"})
		if d.b_tab_class then
			verifyButtons(d, {"b_tab_class","b_tab_generic"})
			check(d.mobile_active_tree_tab == "generic", "109: generic tab")
			if i == 2 then
				d.c_ctree:setScrollPos(17)
				d.c_gtree:setScrollPos(12)
			elseif i == 3 then
				check(d.c_ctree:getScrollPos() == 17 and d.c_gtree:getScrollPos() == 12, "109: both scroll positions")
			end
		end
	end
	d:cancel()
	check(a.unused_stats == 3, "109: original rollback")
end

do
	local g = resetEnv(1200, 540, 1, true, "en_US", 140)
	refreshBaseFonts(170, 16)
	local a = makeRichActor{name="Hero#42", level=25}
	g.player = a
	for _, stat in ipairs{"strength","dexterity","constitution","magic","willpower","cunning"} do
		local id = "T_UBER_" .. stat:upper()
		a.talents_def[id] = {id=id, name=stat, type={"uber/" .. stat, 1}, uber=true,
			display_entity=engine.Entity.new{image=stat .. ".png"}}
	end
	changeArea(320, 240)
	local d = require("mod.dialogs.UberTalent").new(a, {})
	local function fitted()
		check(d.title ~= "" and d.font_bold:size(d.title) <= d.w - 16 and d.title_tex.w <= d.w - 16,
			"109r2: fitted prodigy title at " .. game.w)
	end
	fitted()
	local item = d.list[1][1]
	d:_selectMobileItem(item, d.c_list)
	for _, size in ipairs(sizes) do
		changeArea(unpack(size))
		d:reclampToSafeArea()
		fitted()
		if game.w == 1200 then check(d.title == "Prodigies: Hero＃42", "109r2: full title restored") end
		local visible, markup = "", false
		for byte in d.title:toTString():toString():gmatch(".") do
			if byte == "#" then markup = not markup
			elseif not markup then visible = visible .. byte end
		end
		check(not markup and visible:find("Hero＃42", 1, true) and a.name == "Hero#42", "109: literal prodigy name")
		check(d.selected_item == item and detail(d) ~= "", "109: prodigy detail")
		verifyGeometry(d)
		verifyButtons(d, {"b_learn","b_unlearn","b_close"})
	end
	changeArea(320, 240)
	a.name = string.rep("英雄#", 30)
	d = require("mod.dialogs.UberTalent").new(a, {})
	fitted()
	check(d.title:sub(-2) == ".."
		and string.rep("英雄＃", 30):sub(1, #d.title - 2) == d.title:sub(1, -3),
		"109r2: truncated long prodigy name")
end

for _, scale in ipairs{170,300} do
	local name = scale == 170 and string.rep("炼金魔像", 20) or "Hero#42"
	local function checkTitle(d)
		check(d.display_y + d.frame.title_y >= 0 and d.title ~= "" and not d.title:find("#", 1, true) and d.title:find("Lv.17", 1, true)
			and d.font_bold:size(d.title) <= d.w - 16 and d.title_tex.w <= d.w - 16, "106ar: fitted title " .. scale)
	end
	resetEnv(320, 240, 1, true, "zh_hans", scale)
	refreshBaseFonts(scale, 16)
	checkTitle(LevelupDialog.new(makeRichActor{name=name, level=17}))
	resetEnv(1200, 540, 1, true, "zh_hans", scale)
	refreshBaseFonts(scale, 16)
	local d = LevelupDialog.new(makeRichActor{name=name, level=17})
	local original = d.title
	changeArea(320, 240)
	d:reclampToSafeArea()
	checkTitle(d)
	changeArea(1200, 540)
	d:reclampToSafeArea()
	check(d.title == original, "106ar: title restored after expansion")
end

for _, long in ipairs{true, false} do
	resetEnv(1200, 540, 1, true, "en_US", 140)
	local message = string.rep("Save changes? ", 120)
	local labels = {string.rep("Accept ", 12), string.rep("Discard ", 12), string.rep("Return ", 12)}
	local function done() end
	local d = long and Dialog:yesnocancelLongPopup("Save", message, 1200, done, unpack(labels))
		or Dialog:yesnocancelPopup("Save", message, done, unpack(labels))
	local focus = d.uis[4].ui
	d:setFocus(focus)
	local original = d.uis[2].ui.w
	for _, size in ipairs{{320,240}, {1200,540}} do
		changeArea(unpack(size))
		d:reclampToSafeArea()
		local tz, yes, no, cancel = unpack(d.uis)
		check(d.display_y + d.frame.title_y >= 0, "106ar: popup title inside safe area")
		check(d:getFocus() == focus and tz.y + tz.ui.h <= yes.y, "106ar: restored focus and message height")
		for _, u in ipairs(d.uis) do
			check(u.x >= d.ix and u.x + u.ui.w <= d.ix + d.iw and u.y >= d.iy and u.y + u.ui.h <= d.iy + d.ih,
				"106ar: reflow within dialog")
		end
		check(no.x - yes.x - yes.ui.w >= 20 and cancel.x - no.x - no.ui.w >= 20, "106ar: reflow spacing")
	end
	check(d.uis[2].ui.w == original, "106ar: restore natural label widths")
end

Base.ui_conf.dark.title_bar = nil
resetEnv(800, 440, 1, true)
local inset_dialog = Dialog.new("Save", 300, 200)
check(inset_dialog.iy == 7 + inset_dialog.font_bold_h, "106ar: flush title retains full inset")
for _, res in ipairs{{320,240}, {640,360}, {800,440}, {1200,540}} do
	for _, scale in ipairs{100,150,200,300} do
		for _, locale in ipairs{"en_US","zh_hans"} do
			resetEnv(res[1], res[2], 1, true, locale, scale)
			local labels = locale == "en_US" and {"Yes","No","Cancel"} or {"是","否","取消"}
			local function done() end
			for _, d in ipairs{
				Dialog:yesnocancelPopup("Save", "Save?", done, unpack(labels)),
				Dialog:yesnocancelLongPopup("Save", string.rep("Save? ", 100), 600, done, unpack(labels)),
			} do
				local tag = ("106a: %d/%d/%s"):format(res[1],scale,locale)
				local tz, yes, no, cancel = unpack(d.uis)
				local left = no.x - yes.x - yes.ui.w
				local right = cancel.x - no.x - no.ui.w
				check(left >= 20 and right >= 20 and math.abs(left-right) <= 2, tag .. " gaps")
				for i, u in ipairs{yes,no,cancel} do
					check(u.ui.text == labels[i] and u.ui.w >= 84 and u.ui.h >= 44 and u.ui.w == yes.ui.w
						and u.x >= d.ix and u.x + u.ui.w <= d.ix + d.iw and u.y >= tz.y + tz.ui.h
						and u.y + u.ui.h <= d.iy + d.ih, tag .. " button " .. i)
				end
			end
		end
	end
end

print(string.format("mobile_levelup_ui_91_test: %d passed, %d failed", passed, failed))
io.stdout:write(string.format("mobile_levelup_ui_91_test: %d passed, %d failed\n", passed, failed))
if failed > 0 then os.exit(1) end
