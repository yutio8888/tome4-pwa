-- Regression tests for Batch 47:
-- HiDPI map FBO native-resolution sharpening (tome + boot) & timestop uniform scaling.

package.path = table.concat({
	"game/engines/default/?.lua",
	"game/modules/tome/?.lua",
	package.path,
}, ";")

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

local function approx(a, b, eps)
	eps = eps or 1e-6
	return math.abs(a - b) <= eps
end

-- Stub globals & engine/mod dependencies so we can load REAL tome/class/Game.lua and boot/class/Game.lua
_G._t = function(s) return s end
_G.config = { settings = { tome = {}, cheat = false } }
_G.util = {}
_G._2DNoise = { bind = function() end }

require "engine.class"

local MapStub = {
	viewport = { width = 1026, height = 771, mwidth = 16, mheight = 12 },
	display_x = 0,
	display_y = 0,
	tile_w = 64,
	tile_h = 64,
	enableFBORenderer = function() end,
}

local ShaderStub = {
	new = function(name)
		return {
			name = name,
			shad = {
				name = name,
				params = {},
				use = function() end,
				paramNumber = function(self, k, v) self.params[k] = { v } end,
				paramNumber2 = function(self, k, v1, v2) self.params[k] = { v1, v2 } end,
			},
			setUniform = function() end,
		}
	end,
}

local stub_names = {
	"engine.GameTurnBased",
	"engine.GameEnergyBased",
	"engine.interface.GameMusic",
	"engine.interface.GameSound",
	"engine.interface.GameTargeting",
	"engine.KeyBind",
	"engine.Savefile",
	"engine.DamageType",
	"engine.Tiles",
	"engine.Level",
	"engine.Astar",
	"engine.DirectPath",
	"engine.HighScores",
	"engine.FontPackage",
	"engine.Entity",
	"engine.DebugConsole",
	"engine.FlyingText",
	"engine.Tooltip",
	"engine.BigNews",
	"engine.Calendar",
	"engine.ui.Gestures",
	"engine.ui.Dialog",
	"engine.Module",
	"engine.Zone",
	"engine.LogDisplay",
	"engine.dialogs.Downloader",
	"mod.class.Zone",
	"mod.dialogs.Birther",
	"mod.dialogs.MainMenu",
	"mod.class.NicerTiles",
	"mod.class.GameState",
	"mod.class.Store",
	"mod.class.Trap",
	"mod.class.Grid",
	"mod.class.Actor",
	"mod.class.Party",
	"mod.class.Player",
	"mod.class.NPC",
	"mod.class.Tooltip",
	"mod.class.BigNews",
	"mod.dialogs.MapMenu",
}
for _, n in ipairs(stub_names) do
	package.loaded[n] = {}
end
package.loaded["engine.Map"] = MapStub
package.loaded["engine.Shader"] = ShaderStub

_G.engine = _G.engine or {}
_G.engine.GameTurnBased = {}
_G.engine.GameEnergyBased = {}
_G.engine.interface = {
	GameMusic = {},
	GameSound = {},
	GameTargeting = {},
}

-- Load REAL tome/class/Game.lua and boot/class/Game.lua
package.preload["mod.class.MobileCheckpoint"] = assert(loadfile("game/modules/tome/class/MobileCheckpoint.lua"))
local tome_chunk = assert(loadfile("game/modules/tome/class/Game.lua"))
tome_chunk("mod.class.Game")
local TomeGame = assert(package.loaded["mod.class.Game"])
local boot_chunk = assert(loadfile("game/engines/default/modules/boot/class/Game.lua"))
boot_chunk("boot.class.Game")
local BootGame = assert(package.loaded["boot.class.Game"])

-- Shared mock display/particles harness
local fbo_calls = {}
local defined_fb = "UNSET"
local mock_size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 }
local mock_max_tex = 4096
local new_fbo_hook = nil

local function makeMockFBO(args)
	return {
		args = args,
		argc = #args,
		w = args[1],
		h = args[2],
		coord_w = args[4] or args[1],
		coord_h = args[5] or args[2],
		use = function() end,
		toScreen = function() end,
		postEffects = function() end,
	}
end

local function resetDisplay(opts)
	fbo_calls = {}
	defined_fb = "UNSET"
	mock_size = opts.size or { 1714, 771, false, false, 2400, 1080, 2400, 1080 }
	mock_max_tex = opts.max_tex
	new_fbo_hook = opts.new_fbo_hook
	_G.core = {
		display = {
			size = function() return unpack(mock_size) end,
			glMaxTextureSize = mock_max_tex and function() return mock_max_tex end or nil,
			newFBO = function(...)
				local args = { ... }
				fbo_calls[#fbo_calls + 1] = args
				if new_fbo_hook then
					local res = new_fbo_hook(#fbo_calls, args)
					if res == false then return nil end
					if res ~= nil then return res end
				end
				return makeMockFBO(args)
			end,
		},
		particles = {
			defineFramebuffer = function(fb) defined_fb = fb end,
			drawAlterings = function() end,
		},
		game = {
			getTime = function() return 12345 end,
		},
	}
end

-- =========================================================================
-- Test 1: Android HiDPI (2400x1080 phys, 1714x771 logical, viewport 1026x771)
-- =========================================================================
do
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
	})
	MapStub.viewport.width = 1026
	MapStub.viewport.height = 771
	local g = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })
	g:createFBOs()

	check(g.fbo ~= nil and g.fbo2 ~= nil, "HiDPI tome fbo & fbo2 must both be created")
	check(g.fbo.argc == 5 and g.fbo2.argc == 5, "HiDPI map FBOs must use 5-arg newFBO")
	check(g.fbo.w == 1437 and g.fbo.h == 1080,
		("Expected map fbo 1437x1080, got %dx%d"):format(g.fbo.w, g.fbo.h))
	check(g.fbo2.w == 1437 and g.fbo2.h == 1080,
		("Expected map fbo2 1437x1080, got %dx%d"):format(g.fbo2.w, g.fbo2.h))
	check(g.fbo.coord_w == 1026 and g.fbo.coord_h == 771, "HiDPI map fbo logical coords must match viewport")
	check(g.fbo2.coord_w == 1026 and g.fbo2.coord_h == 771, "HiDPI map fbo2 logical coords must match viewport")
	check(approx(g._map_fbo_scale_x, 1437 / 1026), "_map_fbo_scale_x must equal phys_w / logical_w")
	check(approx(g._map_fbo_scale_y, 1080 / 771), "_map_fbo_scale_y must equal phys_h / logical_h")
	check(defined_fb == g.fbo, "particles framebuffer must be bound to self.fbo")
	check(g.full_fbo ~= nil and g.full_fbo.argc == 5 and g.full_fbo.w == 2400 and g.full_fbo.h == 1080,
		"full_fbo must remain 2400x1080 physical")
end

-- =========================================================================
-- Test 2: Atomic fallback when HiDPI fbo2 fails; and total cleanup when logical fbo2 fails
-- =========================================================================
do
	-- 2a. All HiDPI map fbo2 attempts fail -> discard partial HiDPI fbo1 and fall back to paired 2-arg logical FBOs
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
		new_fbo_hook = function(idx, args)
			-- idx == 1 is full_fbo; fail every 5-arg map fbo2 (odd idx > 1 when paired)
			if idx > 1 and #args == 5 and (idx % 2 == 1) then return false end
		end,
	})
	MapStub.viewport.width = 1026
	MapStub.viewport.height = 771
	local g = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })
	g:createFBOs()

	check(g.fbo ~= nil and g.fbo2 ~= nil, "Fallback logical fbo & fbo2 must both succeed")
	check(g.fbo.argc == 2 and g.fbo2.argc == 2, "Fallback map FBOs must use 2-arg logical newFBO")
	check(g.fbo.w == 1026 and g.fbo.h == 771 and g.fbo2.w == 1026 and g.fbo2.h == 771,
		"Fallback fbo & fbo2 must have identical logical dimensions")
	check(g._map_fbo_scale_x == 1 and g._map_fbo_scale_y == 1,
		"Fallback must reset _map_fbo_scale_x/y to 1")
	check(defined_fb == g.fbo, "particles framebuffer must be bound to fallback self.fbo")

	-- 2b. Both HiDPI map fbo2 and logical fbo2 fail -> both self.fbo and self.fbo2 must be nil
	local logical_count = 0
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
		new_fbo_hook = function(idx, args)
			if idx > 1 and #args == 5 and (idx % 2 == 1) then return false end
			if #args == 2 then
				logical_count = logical_count + 1
				if logical_count == 2 then return false end
			end
		end,
	})
	local g2 = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })
	g2:createFBOs()
	check(g2.fbo == nil and g2.fbo2 == nil, "When logical fbo2 fails, both fbo and fbo2 must be nil")
	check(g2._map_fbo_scale_x == 1 and g2._map_fbo_scale_y == 1, "Failed FBO creation must keep scale 1")
	check(defined_fb == nil, "particles framebuffer must be nil when FBOs fail")
end

-- =========================================================================
-- Test 3: glMaxTextureSize proportional clamping & fallback when clamped <= logical
-- =========================================================================
do
	-- 3a. Ultrawide 4096x1800 with max_tex=2048 -> proportional clamp <= 2048
	resetDisplay({
		size = { 2048, 900, false, false, 4096, 1800, 4096, 1800 },
		max_tex = 2048,
	})
	MapStub.viewport.width = 1600
	MapStub.viewport.height = 900
	local g = setmetatable({ w = 2048, h = 900 }, { __index = TomeGame })
	g:createFBOs()

	-- Raw phys = 3200x1800, clamped by 2048/3200 = 0.64 -> 2048x1152
	check(g.fbo ~= nil and g.fbo2 ~= nil, "Clamped HiDPI FBOs must succeed")
	check(g.fbo.argc == 5 and g.fbo2.argc == 5, "Clamped HiDPI FBOs must use 5-arg newFBO")
	check(g.fbo.w <= 2048 and g.fbo.h <= 2048, "Clamped FBO must not exceed max_tex")
	check(g.fbo.w == 2048 and g.fbo.h == 1152,
		("Expected clamped 2048x1152, got %dx%d"):format(g.fbo.w, g.fbo.h))
	check(g.fbo2.w == g.fbo.w and g.fbo2.h == g.fbo.h, "Clamped fbo & fbo2 must have identical dimensions")
	check(approx(g._map_fbo_scale_x, 2048 / 1600) and approx(g._map_fbo_scale_y, 1152 / 900),
		"Clamped scale must match clamped phys / logical")

	-- 3b. max_tex smaller than logical width -> clamped <= logical -> falls back to 2-arg logical
	resetDisplay({
		size = { 2048, 900, false, false, 4096, 1800, 4096, 1800 },
		max_tex = 1024,
	})
	MapStub.viewport.width = 1600
	MapStub.viewport.height = 900
	local g2 = setmetatable({ w = 2048, h = 900 }, { __index = TomeGame })
	g2:createFBOs()
	check(g2.fbo ~= nil and g2.fbo.argc == 2 and g2.fbo.w == 1600 and g2.fbo.h == 900,
		"When clamped <= logical, must fall back to 2-arg logical newFBO")
	check(g2._map_fbo_scale_x == 1 and g2._map_fbo_scale_y == 1,
		"Fallback after over-clamp must keep scale 1")
end

-- =========================================================================
-- Test 4: timestop uniform scaling (H4), H1 line grids (0,0), H2 weather (0,0), H7 prev_fbo guard
-- =========================================================================
do
	local function runDisplayMapCase(scale_x, scale_y, prev_fbo_arg)
		local ts_params = {}
		local ts_shad = {
			paramNumber = function(_, k, v) ts_params[k] = { v } end,
			paramNumber2 = function(_, k, v1, v2) ts_params[k] = { v1, v2 } end,
		}
		local grid_args = nil
		local weather_args = nil
		local post_effects_called = 0
		local get_tile_center_flag = nil
		local map_obj = {
			finished = true,
			changed = false,
			viewport = { width = 1026, height = 771 },
			display_x = 320,
			display_y = 48,
			tile_w = 64,
			tile_h = 64,
			getTileToScreen = function(_, x, y, center)
				get_tile_center_flag = center
				-- Returns screen-space center: display_x + local_center_x, display_y + local_center_y
				return 320 + 232, 48 + 332
			end,
			display = function() end,
			displayEmotes = function() end,
			_map = {
				getScroll = function() return -12, 18 end,
				toScreenLineGrids = function(_, gx, gy) grid_args = { gx, gy } end,
			},
		}
		local fake_fbo = makeMockFBO({ 1026, 771 })
		fake_fbo.postEffects = function() post_effects_called = post_effects_called + 1 end
		local g = setmetatable({
			level = { map = map_obj, data = { weather_shader = { {} } } },
			state = {
				displayWeatherShader = function(_, lvl, ps, wx, wy)
					weather_args = { wx, wy }
				end,
			},
			player = { x = 5, y = 6, attr = function(_, k) return k == "timestopping" end },
			posteffects = { timestop = { shad = ts_shad } },
			posteffects_use = { {} },
			fbo = fake_fbo,
			fbo2 = fake_fbo,
			shake_x = 0,
			shake_y = 0,
			gestures = { display = function() end, update = function() end },
			_map_fbo_scale_x = scale_x,
			_map_fbo_scale_y = scale_y,
		}, { __index = TomeGame })
		g:displayMap(1, prev_fbo_arg)
		return ts_params, grid_args, weather_args, post_effects_called, get_tile_center_flag
	end

	-- 4a. HiDPI with valid prev_fbo (H1, H2, H4)
	local sx_s, sy_s = 1437 / 1026, 1080 / 771
	local r_s = (sx_s + sy_s) * 0.5
	local dummy_prev = makeMockFBO({ 2400, 1080 })
	local p_hi, grid_fbo, weather_fbo, post_cnt, center_flag = runDisplayMapCase(sx_s, sy_s, dummy_prev)
	check(center_flag == true, "H4: timestop must call map:getTileToScreen(..., true) for center")
	check(approx(p_hi.texSize[1], 1437) and approx(p_hi.texSize[2], 1080),
		"HiDPI timestop texSize must be scaled to physical FBO dimensions")
	-- local_x = (320 + 232) - 320 + (-12) = 220; local_y = (48 + 332) - 48 + 18 = 350
	check(approx(p_hi.playerPos[1], 220 * sx_s) and approx(p_hi.playerPos[2], 350 * sy_s),
		"H4: HiDPI timestop playerPos must subtract display_x/y, add scroll, and scale")
	check(approx(p_hi.innerRadius[1], 70 * r_s) and approx(p_hi.outerRadius[1], 90 * r_s),
		"HiDPI timestop innerRadius/outerRadius must be scaled by average scale")
	check(grid_fbo[1] == 0 and grid_fbo[2] == 0, "H1: FBO path must pass (0, 0) to toScreenLineGrids")
	check(weather_fbo[1] == 0 and weather_fbo[2] == 0, "H2: FBO path must pass (0, 0) to displayWeatherShader")
	check(post_cnt == 1, "FBO path with prev_fbo must call postEffects once")

	-- 4b. PC 1.0x with valid prev_fbo
	local p_pc = runDisplayMapCase(1, 1, dummy_prev)
	check(p_pc.texSize[1] == 1026 and p_pc.texSize[2] == 771, "PC 1.0x timestop texSize unchanged")
	check(p_pc.playerPos[1] == 220 and p_pc.playerPos[2] == 350, "PC 1.0x timestop playerPos includes local+scroll")
	check(p_pc.innerRadius[1] == 70 and p_pc.outerRadius[1] == 90, "PC 1.0x timestop radii unchanged")

	-- 4c. H7: prev_fbo == nil must fall back to non-FBO direct path (no postEffects crash!)
	local _, grid_nofbo, weather_nofbo, post_nofbo = runDisplayMapCase(sx_s, sy_s, nil)
	check(post_nofbo == 0, "H7: prev_fbo == nil must NOT call fbo2:postEffects")
	check(grid_nofbo[1] == 320 and grid_nofbo[2] == 48, "H1: non-FBO path keeps (display_x, display_y) for grids")
	check(weather_nofbo[1] == 320 and weather_nofbo[2] == 48, "H2: non-FBO path keeps (display_x, display_y) for weather")
end

-- =========================================================================
-- Test 4d: H2 GameState:displayWeatherShader uses getZoomedTileSize()
-- =========================================================================
do
	local gs_src = assert(io.open("game/modules/tome/class/GameState.lua", "r")):read("*a")
	local fn_src = gs_src:match("(function _M:displayWeatherShader%(.-)\nend\n")
	check(fn_src ~= nil, "Must extract displayWeatherShader from GameState.lua")
	local captured_uniform = nil
	local captured_quad = nil
	local env = setmetatable({
		_M = {},
		core = {
			display = {
				drawQuad = function(x, y, w, h) captured_quad = { x, y, w, h } end,
			},
		},
	}, { __index = _G })
	setfenv(assert(loadstring(fn_src .. "\nend\n", "displayWeatherShader")), env)()

	local fake_level = {
		map = {
			mx = 10, my = 5,
			tile_w = 64, tile_h = 64,
			viewport = { width = 1000, height = 500 },
			getScreenUpperCorner = function() return 0, 0 end,
			getZoomedTileSize = function() return 48, 48 end,
			_map = { getScroll = function() return -20, 10 end },
		},
	}
	local fake_ps = {
		{
			shad = { use = function() end },
			setUniform = function(_, k, v) if k == "mapCoord" then captured_uniform = v end end,
		},
	}
	env._M.displayWeatherShader({}, fake_level, fake_ps, 0, 0, 1)
	check(captured_uniform ~= nil, "H2: displayWeatherShader must set mapCoord uniform")
	-- (-(-20) + 10 * 48) / 1000 = 500/1000 = 0.5; (-10 + 5 * 48) / 500 = 230/500 = 0.46
	check(approx(captured_uniform[1], 0.5) and approx(captured_uniform[2], 0.46),
		"H2: displayWeatherShader must use zoomed tile size (48x48), not base 64x64")
	check(captured_quad[1] == 0 and captured_quad[2] == 0, "H2: drawQuad uses passed (0, 0)")
end

-- =========================================================================
-- Test 4e: H7 createFBOs with failed full_fbo disables particles framebuffer
-- =========================================================================
do
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
		new_fbo_hook = function(idx, args)
			if idx <= 2 then return false end -- full_fbo (both HiDPI and fallback) fails
		end,
	})
	MapStub.viewport.width = 1026
	MapStub.viewport.height = 771
	local g = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })
	g:createFBOs()
	check(g.full_fbo == nil, "full_fbo should be nil when allocation fails")
	check(defined_fb == nil, "H7: particles framebuffer must be nil when full_fbo fails")
end

-- =========================================================================
-- Test 4e2: M35 displayMap non-FBO fallback forwards prev_fbo (full_fbo) to map:display
-- =========================================================================
do
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
	})
	local full_fbo_sentinel = { name = "full_fbo_sentinel" }
	local restored_fbo = nil
	local map_display_prev_fbo = nil
	local g = setmetatable({
		w = 1714, h = 771,
		full_fbo = full_fbo_sentinel,
		fbo = nil,
		fbo2 = nil,
		shake_x = 0, shake_y = 0,
		gestures = { display = function() end, update = function() end },
		fly = { display = function() end },
		state = { displayWeatherShader = function() end },
		level = {
			data = {},
			map = {
				finished = true,
				display_x = 0, display_y = 0,
				viewport = { width = 1026, height = 771 },
				fbo = {
					use = function(_, on, target_prev)
						if not on then restored_fbo = target_prev end
					end,
				},
				display = function(self, _, _, _, _, prev_fbo)
					map_display_prev_fbo = prev_fbo
					-- Simulate Map.fbo effect_shader restoring prev_fbo
					if self.fbo then self.fbo:use(false, prev_fbo) end
				end,
				displayEmotes = function() end,
				_map = { toScreenLineGrids = function() end },
			},
		},
	}, { __index = TomeGame })
	g:displayMap(1, full_fbo_sentinel)
	check(map_display_prev_fbo == full_fbo_sentinel,
		"M35: non-map-FBO branch must forward prev_fbo (full_fbo) to map:display")
	check(restored_fbo == full_fbo_sentinel,
		"M35: Map.fbo:use(false, prev_fbo) must restore full_fbo instead of nil")

	-- N273: Real engine.Map:displayEffects with Map.fbo + effect_shader restores full_fbo
	package.loaded["engine.Map"] = nil
	package.loaded["engine.Tiles"] = {
		loadImage = function() return { glTexture = function() return { bind = function() end } end } end,
	}
	package.loaded["engine.Object"] = {}
	local RealMap = require "engine.Map"
	local real_restored_fbo = nil
	local eff = {
		seen = true, x = 1, y = 1, radius = 1,
		seen_grids = { [1] = { [1] = true } },
		overlay = {
			zdepth = 1,
			effect_shader = "fx_tex.png",
			effect_shader_tex = { cur = 1, cnt = 0, max = 1, [1] = { bind = function() end } },
		},
	}
	local rm = setmetatable({
		display_x = 0, display_y = 0, mx = 0, my = 0,
		tile_w = 64, tile_h = 64, zoom = 1,
		viewport = { width = 1026, height = 771, mwidth = 16, mheight = 12 },
		_fbo_scale_x = 1.4, _fbo_scale_y = 1.4,
		fbo = {
			use = function(_, on, target_prev)
				if not on then real_restored_fbo = target_prev end
			end,
			toScreen = function() end,
		},
		fbo_shader = {
			shad = {
				use = function() end,
				uniTileSize = function() end,
				uniScrollOffset = function() end,
			},
		},
		tilesEffects = {
			get = function() return { toScreen = function() end } end,
		},
		_map = { getScroll = function() return 0, 0 end },
		z_effects = { [1] = { [eff] = true } },
	}, { __index = RealMap })
	local boot_src = assert(io.open("game/engines/default/modules/boot/class/Game.lua", "r")):read("*a")
	check(boot_src:find("self.level.map:display(nil, nil, nb_keyframes, true, self.fbo or self.full_fbo)", 1, true) ~= nil,
		"N273: boot/class/Game.lua forwards self.fbo or self.full_fbo to map:display")
	_G.util.boundWrap = function(v, lo, hi) return lo end
	rm:displayEffects(1, full_fbo_sentinel, 1)
	check(real_restored_fbo == full_fbo_sentinel,
		"N273: Real engine.Map:displayEffects calls self.fbo:use(false, full_fbo) when effect_shader is active")
end

-- =========================================================================
-- Test 4f: H6 engine/Game.lua:onResolutionChange rebuilds FBOs on pixel-only change
-- =========================================================================
do
	local eg_src = assert(io.open("game/engines/default/engine/Game.lua", "r")):read("*a")
	local onres_src = eg_src:match("(function _M:onResolutionChange%(%).-\nend)\n")
	check(onres_src ~= nil, "Must extract onResolutionChange from engine/Game.lua")
	local cur_pix_w, cur_pix_h = 1280, 720
	local env = setmetatable({
		_M = {},
		game = {},
		config = { settings = { window = {} } },
		print = function() end,
		core = {
			display = {
				size = function() return 1280, 720, false, false, 1280, 720, cur_pix_w, cur_pix_h end,
			},
		},
	}, { __index = _G })
	setfenv(assert(loadstring(onres_src .. "\n", "onResolutionChange")), env)()

	local create_fbo_calls = 0
	local g = {
		w = 1280, h = 720, fullscreen = false, borderless = false,
		_last_pixel_w = 1280, _last_pixel_h = 720,
		saveSettings = function() end,
		updateVideoDialogs = function() end,
		createFBOs = function() create_fbo_calls = create_fbo_calls + 1 end,
	}
	-- No pixel change -> no FBO rebuild
	env._M.onResolutionChange(g)
	check(create_fbo_calls == 0, "H6: unchanged logical & pixel size must not rebuild FBOs")

	-- Pixel-only change (1280x720 -> 2560x1440, logical still 1280x720) -> rebuild FBOs!
	cur_pix_w, cur_pix_h = 2560, 1440
	env._M.onResolutionChange(g)
	check(create_fbo_calls == 1, "H6: drawable pixel-only change must invoke createFBOs()")
	check(g._last_pixel_w == 2560 and g._last_pixel_h == 1440, "H6: _last_pixel_w/h must update")
end

-- =========================================================================
-- Test 5: PC non-HiDPI (1280x720 phys == logical) -> exact 2-arg newFBO in tome & boot
-- =========================================================================
do
	resetDisplay({
		size = { 1280, 720, false, false, 1280, 720, 1280, 720 },
		max_tex = 16384,
	})
	MapStub.viewport.width = 1280
	MapStub.viewport.height = 720
	local tg = setmetatable({ w = 1280, h = 720 }, { __index = TomeGame })
	tg:createFBOs()
	check(tg.fbo.argc == 2 and tg.fbo2.argc == 2 and tg.full_fbo.argc == 2,
		"PC 1.0x tome createFBOs must use 2-arg newFBO for fbo, fbo2, full_fbo")
	check(tg._map_fbo_scale_x == 1 and tg._map_fbo_scale_y == 1, "PC 1.0x scale must be 1")

	resetDisplay({
		size = { 1280, 720, false, false, 1280, 720, 1280, 720 },
		max_tex = 16384,
	})
	_G.game = { w = 1280, h = 720 }
	local bg = setmetatable({ w = 1280, h = 720 }, { __index = BootGame })
	bg:createFBOs()
	check(bg.fbo.argc == 2 and bg.full_fbo.argc == 2,
		"PC 1.0x boot createFBOs must use 2-arg newFBO for fbo and full_fbo")
end

-- =========================================================================
-- Test 6: boot/class/Game.lua HiDPI self.fbo upgrade & 2-arg fallback
-- =========================================================================
do
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
	})
	_G.game = { w = 1714, h = 771 }
	local bg = setmetatable({ w = 1714, h = 771 }, { __index = BootGame })
	bg:createFBOs()
	check(bg.fbo ~= nil and bg.fbo.argc == 5 and bg.fbo.w == 2400 and bg.fbo.h == 1080,
		"HiDPI boot self.fbo must use 5-arg physical 2400x1080")
	check(bg.fbo.coord_w == 1714 and bg.fbo.coord_h == 771,
		"HiDPI boot self.fbo logical coords must be 1714x771")

	-- Fallback when 5-arg returns nil
	resetDisplay({
		size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
		new_fbo_hook = function(idx, args)
			if #args == 5 then return false end
		end,
	})
	local bg2 = setmetatable({ w = 1714, h = 771 }, { __index = BootGame })
	bg2:createFBOs()
	check(bg2.fbo ~= nil and bg2.fbo.argc == 2 and bg2.fbo.w == 1714 and bg2.fbo.h == 771,
		"Boot self.fbo must fall back to 2-arg logical when HiDPI creation returns nil")
	check(bg2.full_fbo ~= nil and bg2.full_fbo.argc == 2 and bg2.full_fbo.w == 1714 and bg2.full_fbo.h == 771,
		"Boot full_fbo must fall back to 2-arg logical when HiDPI creation returns nil")
end

print(("mobile_map_fbo_47_test: ALL %d CHECKS PASSED"):format(passed))
