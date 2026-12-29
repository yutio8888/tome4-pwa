-- Regression test for Batch 47c: Medium-priority HiDPI fixes (M1-M10) + mobile_map_quality tiers.
-- Run with:
--   timeout -k 1 -s KILL 5 bash -c 'ulimit -v 1048576; /usr/bin/luajit tests/mobile_hidpi_47c_test.lua'

package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/?.lua;" .. package.path

local passed = 0
local function check(cond, msg)
	if not cond then
		error("FAIL: " .. tostring(msg), 2)
	end
	passed = passed + 1
end

local function approx(a, b, eps)
	eps = eps or 1e-4
	return math.abs(a - b) <= eps
end

-- Minimal globals
_G._t = function(s) return s end
_G.config = { settings = { tome = {}, cheat = false, screen_zoom = 1.4 } }
_G.util = {
	bound = function(v, lo, hi) if v < lo then return lo elseif v > hi then return hi else return v end end,
	isMobileUI = function() return true end,
	isZhHans = function() return true end,
	dp = function(v) return v end,
	sp = function(v) return v end,
	hexOffset = function() return 0, 0 end,
}
_G.colors = { BLACK = { r = 0, g = 0, b = 0 }, WHITE = { r = 255, g = 255, b = 255 } }
_G._2DNoise = { bind = function() end }

require "engine.class"

-- Stub dependencies for TomeGame
local MapStub = {
	viewport = { width = 1026, height = 771, mwidth = 16, mheight = 12 },
	display_x = 243,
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
	"engine.GameTurnBased", "engine.GameEnergyBased",
	"engine.interface.GameMusic", "engine.interface.GameSound", "engine.interface.GameTargeting",
	"engine.KeyBind", "engine.KeyCommand", "engine.Mouse", "engine.Tiles",
	"engine.FontPackage", "engine.Entity", "engine.DebugConsole", "engine.FlyingText",
	"engine.Tooltip", "engine.BigNews", "engine.Calendar", "engine.ui.Gestures",
	"engine.ui.Dialog", "engine.Module", "engine.Zone", "engine.LogDisplay",
	"engine.dialogs.Downloader", "mod.class.Zone", "mod.dialogs.Birther",
	"mod.dialogs.MainMenu", "mod.class.NicerTiles", "mod.class.GameState",
	"mod.class.Store", "mod.class.Trap", "mod.class.Grid", "mod.class.Actor",
	"mod.class.Party", "mod.class.Player", "mod.class.NPC", "mod.class.Tooltip",
	"mod.class.BigNews", "mod.dialogs.MapMenu",
}
for _, n in ipairs(stub_names) do package.loaded[n] = {} end
package.loaded["engine.Map"] = MapStub
package.loaded["engine.Shader"] = ShaderStub

_G.engine = {
	GameTurnBased = {},
	GameEnergyBased = {},
	interface = { GameMusic = {}, GameSound = {}, GameTargeting = {} },
}

package.preload["mod.class.MobileCheckpoint"] = assert(loadfile("game/modules/tome/class/MobileCheckpoint.lua"))
assert(loadfile("game/modules/tome/class/Game.lua"))("mod.class.Game")
local TomeGame = package.loaded["mod.class.Game"]

local fbo_calls = {}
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
	mock_size = opts.size or { 1714, 771, false, false, 2400, 1080, 2400, 1080 }
	mock_max_tex = opts.max_tex or 4096
	new_fbo_hook = opts.new_fbo_hook
	_G.core = {
		display = {
			fboSupportsTransparency = true,
			size = function() return unpack(mock_size) end,
			glMaxTextureSize = function() return mock_max_tex end,
			newFBO = function(...)
				local args = { ... }
				fbo_calls[#fbo_calls + 1] = args
				if new_fbo_hook then
					local res = new_fbo_hook(#fbo_calls, args)
					if res == false then return nil end
				end
				return makeMockFBO(args)
			end,
		},
		particles = { defineFramebuffer = function() end, drawAlterings = function() end },
		game = { getTime = function() return 1000 end },
	}
end

-- =========================================================================
-- 1. M10 + mobile_map_quality: endpoint snapping, 4 tiers, 4K cap, progressive fallback
-- =========================================================================
do
	resetDisplay({ size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 }, max_tex = 4096 })
	local g = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })

	-- Endpoint snapping at dx=243, vw=1026
	config.settings.tome.mobile_map_quality = "native"
	local pw, ph, snap = g:computeMapFBOSize(1026, 771, 243, 0)
	local sx = 2400 / 1714
	local px0 = math.floor(243 * sx + 0.5)
	local px1 = math.floor((243 + 1026) * sx + 0.5)
	check(pw ~= nil and ph ~= nil, "M10: native tier is HiDPI")
	check(pw == (px1 - px0), "M10: endpoint-snapped phys_w matches px1 - px0")
	check(snap ~= nil and approx(snap.x, px0 / sx), "M10: snapped draw_x == px0 / sx")
	check(snap ~= nil and approx(snap.w, (px1 - px0) / sx), "M10: snapped draw_w == phys_w / sx")

	-- Balanced (85%)
	config.settings.tome.mobile_map_quality = "balanced"
	g:createFBOs()
	check(g.fbo.argc == 5, "M10: balanced tier uses 5-arg FBO")
	check(g.fbo.w == math.floor((px1 - px0) * 0.85 + 0.5), "M10: balanced tier scales phys_w by 0.85")
	check(g._map_fbo_snap == nil, "M10: non-native tier does not enable 1:1 native snap")

	-- Performance (70% on 2.0x display -> 1.4x effective)
	resetDisplay({ size = { 1200, 540, false, false, 2400, 1080, 2400, 1080 }, max_tex = 4096 })
	local g2 = setmetatable({ w = 1200, h = 540 }, { __index = TomeGame })
	config.settings.tome.mobile_map_quality = "performance"
	MapStub.viewport.width = 900
	MapStub.viewport.height = 540
	MapStub.display_x = 150
	g2:createFBOs()
	check(g2.fbo.argc == 5, "M10: performance tier on 2x stays 5-arg HiDPI")
	check(g2.fbo.w == math.floor(1800 * 0.70 + 0.5), "M10: performance tier scales by 0.70")

	-- Compat tier -> 2-arg logical FBO
	config.settings.tome.mobile_map_quality = "compat"
	g2:createFBOs()
	check(g2.fbo.argc == 2 and g2.fbo2.argc == 2, "M10: compat tier uses 2-arg logical FBOs")
	check(g2.fbo.w == 900 and g2.fbo.h == 540, "M10: compat tier uses logical viewport dims")
	check(g2.full_fbo.argc == 5 and g2.full_fbo.w == 2400, "M10: full_fbo stays native physical in compat tier")

	-- Progressive fallback ladder: 1.0x fails -> succeeds at 0.85x
	config.settings.tome.mobile_map_quality = "native"
	resetDisplay({
		size = { 1200, 540, false, false, 2400, 1080, 2400, 1080 },
		max_tex = 4096,
		new_fbo_hook = function(idx, args)
			if idx == 3 then return false end -- 1.0x fbo2 fails
		end,
	})
	g2:createFBOs()
	check(g2.fbo.argc == 5 and g2.fbo2.argc == 5, "M10: progressive fallback succeeds at 0.85x")
	check(g2.fbo.w == math.floor(1800 * 0.85 + 0.5), "M10: progressive fallback landed on 0.85x")

	-- 4K pixel budget clamp (e.g. 5000x3000 = 15M > 8.38M)
	resetDisplay({ size = { 1250, 750, false, false, 5000, 3000, 5000, 3000 }, max_tex = 8192 })
	local g4k = setmetatable({ w = 1250, h = 750 }, { __index = TomeGame })
	local pw4k, ph4k = g4k:computeMapFBOSize(1250, 750, 0, 0)
	check(pw4k and ph4k and pw4k * ph4k <= 8388608 + 10000, "M10: 4K pixel budget clamps phys_w * phys_h")
end

-- =========================================================================
-- 2. M2: starfield_shader dynamic physical iResolution in displayMap
-- =========================================================================
do
	resetDisplay({ size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 }, max_tex = 4096 })
	config.settings.tome.mobile_map_quality = "native"
	MapStub.viewport.width = 1026
	MapStub.viewport.height = 771
	MapStub.display_x = 243
	MapStub.display_y = 0

	local g = setmetatable({
		w = 1714, h = 771,
		state = { displayWeatherShader = function() end },
		shake = nil,
		shake_x = 0, shake_y = 0,
		gestures = { display = function() end, update = function() end },
		fly = { display = function() end },
		posteffects_use = {},
	}, { __index = TomeGame })
	g:createFBOs()

	local post_args = nil
	g.fbo2.postEffects = function(self, fbo, prev_fbo, x, y, w, h)
		post_args = { x, y, w, h }
	end

	local sf_res = nil
	local bg_called = false
	g.level = {
		data = {
			background = function() bg_called = true end,
		},
		starfield_shader = {
			shad = {
				paramNumber2 = function(_, k, a, b)
					if k == "iResolution" then sf_res = { a, b } end
				end,
			},
		},
		map = {
			finished = true,
			display_x = 243, display_y = 0,
			viewport = { width = 1026, height = 771 },
			display = function() end,
			displayEmotes = function() end,
			_map = { toScreenLineGrids = function() end },
		},
	}
	g:displayMap(0, g.full_fbo)
	check(bg_called, "M2: level.data.background called")
	check(sf_res and sf_res[1] == g._map_fbo_phys_w and sf_res[2] == g._map_fbo_phys_h,
		"M2: starfield iResolution updated to physical map FBO dims")
	check(post_args and approx(post_args[1], g._map_fbo_snap.x) and approx(post_args[3], g._map_fbo_snap.w),
		"M10: displayMap passes endpoint-snapped float coords to postEffects when not shaking")
end

-- =========================================================================
-- 3. M1 + M4 + M5: Real engine/Map.lua & engine/Target.lua
-- =========================================================================
do
	-- Load real Map.lua and Target.lua with clean stubs
	package.loaded["engine.Map"] = nil
	package.loaded["engine.Target"] = nil
	package.loaded["engine.Tiles"] = nil
	package.loaded["engine.Object"] = {}
	package.loaded["engine.Entity"] = {}
	package.loaded["engine.FontPackage"] = { getFont = function() return "/data/font/DroidSans.ttf", 12 end }

	local RealMap = require "engine.Map"
	local RealTarget = require "engine.Target"

	-- M5: getDisplayedTileToScreen & getDisplayedMouseTile round-trip with smooth scroll offset
	local m = setmetatable({
		display_x = 243, display_y = 0,
		mx = 10, my = 8,
		tile_w = 64, tile_h = 64,
		zoom = 1.25,
		_map = {
			getScroll = function() return -18, 12 end,
		},
	}, { __index = RealMap })

	local sx, sy = m:getDisplayedTileToScreen(15, 12, true)
	local ztw, zth = m:getZoomedTileSize()
	check(approx(sx, (15.5 - 10) * ztw + 243 - 18), "M5: getDisplayedTileToScreen adds getScroll() X offset")
	check(approx(sy, (12.5 - 8) * zth + 0 + 12), "M5: getDisplayedTileToScreen adds getScroll() Y offset")
	local tx, ty = m:getDisplayedMouseTile(sx, sy)
	check(tx == 15 and ty == 12, ("M5: getDisplayedMouseTile round-trip expected (15,12) got (%s,%s)"):format(tostring(tx), tostring(ty)))

	-- M4: displayParticles passes identical eff_zoom on both nb_keyframes==0 and nb_keyframes>0
	local emitter_calls = {}
	local p_ent = {
		x = 2, y = 3, zoom = 0.5, radius = 1,
		ps = {
			toScreen = function(_, x, y, show, zoom)
				emitter_calls[#emitter_calls + 1] = { x = x, y = y, show = show, zoom = zoom }
				return true
			end,
			isAlive = function() return true end,
		},
	}
	local p_map = setmetatable({
		zoom = 1.5,
		tile_w = 64, tile_h = 64,
		display_x = 0, display_y = 0,
		w = 16, h = 12,
		mx = 0, my = 0,
		viewport = { mwidth = 16, mheight = 12 },
		map = {},
		z_particles = { [1] = { [p_ent] = true } },
		_map = { getScroll = function() return 0, 0 end },
		seens = function() return true end,
	}, { __index = RealMap })
	p_map:displayParticles(1, 0)
	p_map:displayParticles(1, 1)
	check(#emitter_calls == 2, "M4: both nb_keyframes==0 and >0 called emitter:toScreen")
	check(approx(emitter_calls[1].zoom, emitter_calls[2].zoom) and approx(emitter_calls[1].zoom, 1.5),
		"M4: both branches pass identical eff_zoom without double-multiplying e.zoom")

	-- M1: Map.enableFBORenderer & Target.enableFBORenderer use physical FBO and scale uniTileSize
	resetDisplay({ size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 }, max_tex = 4096 })
	config.settings.tome.mobile_map_quality = "native"
	_G.game = setmetatable({ w = 1714, h = 771 }, { __index = TomeGame })
	RealMap.viewport = { width = 1026, height = 771 }
	RealMap.display_x = 243
	RealMap.display_y = 0
	RealMap.fbo = nil
	RealMap:enableFBORenderer("map_fbo")
	check(RealMap.fbo and RealMap.fbo.argc == 5, "M1: Map.fbo created with 5-arg physical newFBO")
	check(RealMap._fbo_scale_x > 1.3 and RealMap._fbo_scale_y > 1.3, "M1: Map._fbo_scale_x/y > 1")

	RealTarget.fbo = nil
	RealTarget.createTextures = function() end
	_G.core.display.loadImage = function() return { glTexture = function() return {} end } end
	RealTarget:enableFBORenderer("ui/target.png", "target_fbo")
	check(RealTarget.fbo and RealTarget.fbo.argc == 5, "M1: Target.fbo created with 5-arg physical newFBO")
	check(RealTarget._fbo_scale_x > 1.3 and RealTarget._fbo_scale_y > 1.3, "M1: Target._fbo_scale_x/y > 1")
end

-- =========================================================================
-- 4. M7: Emote & LogFlasher pass screen_zoom to newSurface when > 1, 2-arg at 1x
-- =========================================================================
do
	local surf_calls = {}
	_G.core.display.newSurface = function(w, h, sc)
		surf_calls[#surf_calls + 1] = { w = w, h = h, sc = sc }
		return {
			drawColorStringBlended = function() end,
			erase = function() end,
			updateTexture = function() end,
			glTexture = function() return {}, w, h end,
		}
	end
	_G.core.display.newFont = function()
		return {
			size = function() return 80, 20 end,
			lineSkip = function() return 20 end,
			getStyle = function() return "normal" end,
			setStyle = function() end,
		}
	end

	package.loaded["engine.ui.Base"] = {
		init = function(self) self.font = _G.core.display.newFont() end,
		makeFrame = function() return {} end,
	}
	local Emote = require "engine.Emote"
	local LogFlasher = require "engine.LogFlasher"

	config.settings.screen_zoom = 1.4
	local em = setmetatable({ text = "Hi!", color = colors.WHITE, font = _G.core.display.newFont(), makeFrame = function() return {} end }, { __index = Emote })
	em:generate()
	check(surf_calls[#surf_calls].sc == 1.4, "M7: Emote passes screen_zoom=1.4 to newSurface")

	local lf = LogFlasher.new(0, 0, 200, 30)
	check(surf_calls[#surf_calls].sc == 1.4, "M7: LogFlasher:init passes screen_zoom=1.4 to newSurface")
	lf:resize(0, 0, 240, 30)
	check(surf_calls[#surf_calls].sc == 1.4, "M7: LogFlasher:resize passes screen_zoom=1.4 to newSurface")

	config.settings.screen_zoom = 1.0
	em:generate()
	check(surf_calls[#surf_calls].sc == nil, "M7: Emote keeps 2-arg newSurface at 1.0x")
	lf:resize(0, 0, 240, 30)
	check(surf_calls[#surf_calls].sc == nil, "M7: LogFlasher keeps 2-arg newSurface at 1.0x")
end

-- =========================================================================
-- 5. M9: Tiles:checkTileset forwards sharp_scaling to glTexture
-- =========================================================================
do
	local gl_tex_args = {}
	_G.core.display.loadImage = function()
		return {
			glTexture = function(_, nearest)
				gl_tex_args[#gl_tex_args + 1] = nearest
				return {}
			end,
		}
	end
	package.loaded["engine.Tiles"] = nil
	local Tiles = require "engine.Tiles"
	local t_sharp = setmetatable({
		prefix = "/data/gfx/",
		tilesets = { ["/data/gfx/foo.png"] = { set = "atlas.png", factorx = 1, factory = 1, x = 0, y = 0, w = 64, h = 64 } },
		tilesets_texs = {},
		sharp_scaling = true,
	}, { __index = Tiles })
	t_sharp:checkTileset("foo.png")
	check(gl_tex_args[#gl_tex_args] == true, "M9: Tiles:checkTileset forwards sharp_scaling=true to glTexture")

	local t_smooth = setmetatable({
		prefix = "/data/gfx/",
		tilesets = { ["/data/gfx/foo.png"] = { set = "atlas.png", factorx = 1, factory = 1, x = 0, y = 0, w = 64, h = 64 } },
		tilesets_texs = {},
		sharp_scaling = false,
	}, { __index = Tiles })
	t_smooth:checkTileset("foo.png")
	check(gl_tex_args[#gl_tex_args] == false, "M9: Tiles:checkTileset forwards sharp_scaling=false to glTexture")
end

-- =========================================================================
-- 6. M36: Mobile:_ensureAssets unpacks all 8 values of core.display.size()
--    (keeps 5th/6th rw,rh fixed and changes ONLY 7th/8th pw,ph)
-- =========================================================================
do
	local mob_src = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "r")):read("*a")
	local ensure_src = mob_src:match("(function _M:_ensureAssets%(%).-\nend)\n")
	check(ensure_src ~= nil, "M36: extracted _ensureAssets from Mobile.lua")
	local cur_pw, cur_ph = 1280, 720
	local font_creations = 0
	local env = setmetatable({
		_M = {},
		UI = { ui = "metal", makeFrame = function() return {} end, font_bold = {} },
		util = { sp = function(v) return v end },
		config = { settings = { locale = "zh_hans" } },
		game = { w = 1280, h = 720 },
		fs = { exists = function() return false end },
		core = {
			display = {
				-- 8 return values: lw, lh, fs, borderless, rw (fixed!), rh (fixed!), pw, ph
				size = function() return 1280, 720, false, false, 1280, 720, cur_pw, cur_ph end,
				newFont = function() font_creations = font_creations + 1; return { id = font_creations } end,
			},
		},
		pcall = pcall,
		require = function() return nil end,
		math = math,
		string = string,
		type = type,
	}, { __index = _G })
	setfenv(assert(loadstring(ensure_src, "ensureAssets")), env)()

	local uiset = {}
	env._M._ensureAssets(uiset)
	check(font_creations == 1, "M36: initial _ensureAssets creates label font")
	uiset._label_cache["k"] = "cached"
	uiset._card_text_cache["c"] = "cached"

	-- Same 7th/8th pixel dims -> cache retained
	env._M._ensureAssets(uiset)
	check(font_creations == 1 and uiset._label_cache["k"] == "cached", "M36: unchanged pw/ph keeps text cache")

	-- Change ONLY 7th/8th (pw, ph) while 5th/6th (rw, rh) stay 1280x720 -> invalidates cache & rebuilds font
	cur_pw, cur_ph = 2560, 1440
	env._M._ensureAssets(uiset)
	check(font_creations == 2, "M36: changing 7th/8th pixel dims recreates label font")
	check(uiset._label_cache["k"] == nil and uiset._card_text_cache["c"] == nil,
		"M36: changing 7th/8th pixel dims invalidates _label_cache and _card_text_cache")
end

-- =========================================================================
-- 7. M34 + N272: Smooth-scroll interactive mouse/touch tile consistency across
--    static getMouseTile vs getDisplayedMouseTile (> half-tile scroll),
--    real Mobile preview -> 1st tap suppressed -> 2nd tap confirms ONCE,
--    Game:mouseLeftClick, PlayerMouse:mouseHandleDefault, GameTargeting:targetMouse
-- =========================================================================
do
	local RealMap = require "engine.Map"
	package.loaded["engine.interface.PlayerMouse"] = nil
	package.loaded["engine.interface.GameTargeting"] = nil
	local PlayerMouse = require "engine.interface.PlayerMouse"
	local GameTargeting = require "engine.interface.GameTargeting"

	-- Extract real Mobile:handleMobileMapTap
	local mob_src = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "r")):read("*a"):gsub("\r\n", "\n")
	local tap_confirm_src = mob_src:match("\n(function _M:handleMobileMapTap%(mx, my%).-\nend)\n")
	check(tap_confirm_src ~= nil, "N272: extracted handleMobileMapTap from Mobile.lua")

	for _, sc in ipairs({ { 40, -36 }, { -40, 36 } }) do
		local scx, scy = sc[1], sc[2]
		local m = setmetatable({
			display_x = 100, display_y = 50,
			mx = 4, my = 3,
			w = 20, h = 20,
			viewport = { width = 640, height = 480 },
			tile_w = 64, tile_h = 64,
			zoom = 1.0,
			_map = { getScroll = function() return scx, scy end },
		}, { __index = RealMap })

		-- Pick screen point at center of displayed tile (7, 6)
		local px, py = m:getDisplayedTileToScreen(7, 6, true)
		local s_tx, s_ty = m:getMouseTile(px, py)
		local p_tx, p_ty = m:getDisplayedMouseTile(px, py)
		check(s_tx ~= p_tx or s_ty ~= p_ty,
			("N272: >half-tile scroll (%d,%d) must make static getMouseTile (%d,%d) differ from displayed (%d,%d)")
			:format(scx, scy, s_tx, s_ty, p_tx, p_ty))
		check(p_tx == 7 and p_ty == 6, "M34: displayed tile resolves to (7,6) with >half-tile scroll")

		-- Real Mobile:handleMobileMapTap 2-tap flow -> 1st tap suppresses move, 2nd tap confirms ONCE to (7,6)
		local move_count = 0
		local moved_to = nil
		local lvl_obj = { map = m }
		local player_obj = { x = 5, y = 6 }
		_G.game = { level = lvl_obj, player = player_obj, turn = 10 }
		_G.core.key = { modState = function() return false end }
		local pm = setmetatable({
			mouseMove = function(_, tx, ty)
				move_count = move_count + 1
				moved_to = { tx, ty }
			end,
		}, { __index = PlayerMouse })
		local menv = setmetatable({
			_M = { getMapTapMode = function() return "confirm" end },
			game = _G.game,
			config = { settings = { mobile_map_tap_mode = "confirm" } },
			util = { isMobileUI = function() return true end },
		}, { __index = _G })
		setfenv(assert(loadstring(tap_confirm_src, "handleMobileMapTap")), menv)()
		local uiset = {
			isTargeting = function() return false end,
			clearMapTapPreview = function(self) self._map_tap_preview = nil end,
			_classifyMapTapTile = function() return "walk" end,
			_isMapTapPreviewValid = function(_, prev) return prev ~= nil end,
		}
		-- 1st tap: consumed by preview, zero movement
		local consumed1 = menv._M.handleMobileMapTap(uiset, px, py)
		check(consumed1 == true, "N272: 1st tap consumed by preview")
		check(uiset._map_tap_preview and uiset._map_tap_preview.x == 7 and uiset._map_tap_preview.y == 6,
			"N272: 1st tap previews displayed tile (7,6)")
		if not consumed1 then pm:mouseHandleDefault(nil, true, "left", px, py, nil, nil, "button") end
		check(move_count == 0, "N272: 1st tap must not execute movement")

		-- 2nd tap on same point: confirmed, executes movement ONCE to (7,6)
		local consumed2 = menv._M.handleMobileMapTap(uiset, px, py)
		check(consumed2 == false, "N272: 2nd tap confirms and passes through")
		if not consumed2 then pm:mouseHandleDefault(nil, true, "left", px, py, nil, nil, "button") end
		check(move_count == 1 and moved_to and moved_to[1] == 7 and moved_to[2] == 6,
			"N272: 2nd tap executes movement ONCE to exact displayed tile (7,6)")

		-- Game:mouseLeftClick
		local clicked_actor = nil
		local target_actor = { x = 7, y = 6, name = "orc" }
		local g_click = setmetatable({
			level = {
				map = setmetatable({
					display_x = 100, display_y = 50, mx = 4, my = 3, tile_w = 64, tile_h = 64, zoom = 1.0,
					_map = { getScroll = function() return scx, scy end },
				}, {
					__index = RealMap,
					__call = function(_, tx, ty)
						if tx == 7 and ty == 6 then return target_actor end
						return nil
					end,
				}),
			},
			player = {
				x = 5, y = 6, auto_shoot_talent = "T_SHOOT",
				canSee = function(_, a) return a ~= nil end,
				getTalentFromId = function() return { id = "T_SHOOT" } end,
				enoughEnergy = function() return true end,
				reactionToward = function() return -100 end,
				knowTalent = function() return true end,
				isTalentCoolingDown = function() return false end,
				preUseTalent = function() return true end,
				getTalentRange = function() return 10 end,
				canProject = function() return true end,
				useTalent = function(_, _, _, _, _, a) clicked_actor = a end,
			},
		}, { __index = TomeGame })
		_G.core.fov = { distance = function() return 2 end }
		g_click:mouseLeftClick(px, py)
		check(clicked_actor == target_actor, "M34: Game:mouseLeftClick resolves same tile (7,6) under >half-tile scroll")

		-- GameTargeting:targetMouse
		local spot_x, spot_y
		local gt = setmetatable({
			level = { map = m },
			key = "normal",
			targetmode_key = "target",
			target = {
				target = {},
				setSpot = function(_, tx, ty) spot_x, spot_y = tx, ty end,
			},
		}, { __index = GameTargeting })
		gt:targetMouse("none", px, py, 0, 0, "motion")
		check(spot_x == 7 and spot_y == 6,
			"M34: GameTargeting:targetMouse resolves same tile (7,6) under >half-tile scroll")
	end
end

-- =========================================================================
-- 8. N266 + N267 + N268 + N270 + N271 regressions
-- =========================================================================
do
	-- N266: timestop updates AFTER map:display() advances getScroll()
	resetDisplay({ size = { 1714, 771, false, false, 2400, 1080, 2400, 1080 }, max_tex = 4096 })
	config.settings.tome.mobile_map_quality = "native"
	MapStub.viewport.width = 1026
	MapStub.viewport.height = 771
	MapStub.display_x = 0
	MapStub.display_y = 0
	local g_ts = setmetatable({
		w = 1714, h = 771, shake_x = 0, shake_y = 0,
		gestures = { display = function() end, update = function() end },
		fly = { display = function() end },
		state = { displayWeatherShader = function() end },
		posteffects_use = {},
		player = { x = 5, y = 5, attr = function(_, k) return k == "timestopping" end, updateMainShader = function() end },
	}, { __index = TomeGame })
	g_ts:createFBOs()
	local live_scroll_x = 0
	local ts_player_pos = nil
	g_ts.posteffects.timestop.shad.paramNumber2 = function(_, k, a, b)
		if k == "playerPos" then ts_player_pos = { a, b } end
	end
	g_ts.level = {
		data = {},
		map = {
			finished = true, display_x = 0, display_y = 0,
			viewport = { width = 1026, height = 771 },
			display = function() live_scroll_x = 20 end, -- simulates smooth scroll step during map:display
			getDisplayedTileToScreen = function() return 100 + live_scroll_x, 200 end,
			displayEmotes = function() end,
			_map = { toScreenLineGrids = function() end },
		},
	}
	g_ts:displayMap(1, g_ts.full_fbo)
	check(ts_player_pos and approx(ts_player_pos[1], 120 * g_ts._map_fbo_scale_x),
		"N266: timestop playerPos uses post-display scroll offset (120), not stale pre-display (100)")

	-- N268 + N274: non-FBO displayMap uses actual _full_fbo_scale_x/y when prev_fbo == full_fbo
	local sf_nonfbo = nil
	g_ts.fbo = nil
	g_ts.fbo2 = nil
	g_ts.level.starfield_shader = {
		shad = { paramNumber2 = function(_, k, a, b) if k == "iResolution" then sf_nonfbo = { a, b } end end },
	}
	g_ts:displayMap(1, g_ts.full_fbo)
	check(sf_nonfbo and sf_nonfbo[1] == math.floor(1026 * (2400 / 1714) + 0.5) and sf_nonfbo[2] == 1080,
		"N268: non-FBO displayMap scales starfield iResolution to full_fbo physical size")
	-- N274: if full_fbo fell back to 1x logical (scale=1), starfield must use 1x instead of window physical 2400x1080
	g_ts._full_fbo_scale_x = 1
	g_ts._full_fbo_scale_y = 1
	g_ts:displayMap(1, g_ts.full_fbo)
	check(sf_nonfbo and sf_nonfbo[1] == 1026 and sf_nonfbo[2] == 771,
		"N274: non-FBO displayMap respects downgraded full_fbo scale (1x) instead of blindly using window pixels")

	-- N267: Hex grid getTileToScreen(tx, ty, true) uses integer tx for hexOffset (no +0.25 Y drift)
	local RealMap = require "engine.Map"
	local orig_hex = _G.util.hexOffset
	_G.util.hexOffset = function(x) return 0.5 * (x % 2) end
	local hm = setmetatable({ display_x = 0, display_y = 0, mx = 0, my = 0, tile_w = 64, tile_h = 64, zoom = 1 }, { __index = RealMap })
	local ex, ey = hm:getTileToScreen(2, 3, true) -- even column: hex_off = 0, y = 3.5 * 64 = 224
	local ox, oy = hm:getTileToScreen(3, 3, true) -- odd column: hex_off = 0.5, y = 4.0 * 64 = 256
	check(approx(ey, 224), "N267: even hex column center has 0 hexOffset (224)")
	check(approx(oy, 256), "N267: odd hex column center has 0.5 hexOffset (256)")
	_G.util.hexOffset = orig_hex

	-- N270: Tiles:checkTileset caches :sharp and :smooth separately in shared tilesets_texs
	local load_count = 0
	_G.core.display.loadImage = function()
		return {
			glTexture = function(_, nearest)
				load_count = load_count + 1
				return { id = load_count, nearest = nearest }
			end,
		}
	end
	local Tiles = require "engine.Tiles"
	local shared_texs = {}
	local ts_def = { ["/data/gfx/bar.png"] = { set = "shared_atlas.png", factorx = 1, factory = 1, x = 0, y = 0, w = 64, h = 64 } }
	local t1 = setmetatable({ prefix = "/data/gfx/", tilesets = ts_def, tilesets_texs = shared_texs, sharp_scaling = true }, { __index = Tiles })
	local t2 = setmetatable({ prefix = "/data/gfx/", tilesets = ts_def, tilesets_texs = shared_texs, sharp_scaling = false }, { __index = Tiles })
	local tex_sharp = t1:checkTileset("bar.png")
	local tex_smooth = t2:checkTileset("bar.png")
	check(tex_sharp ~= tex_smooth and tex_sharp.nearest == true and tex_smooth.nearest == false,
		"N270: sharp and smooth tilesets do not alias in shared tilesets_texs cache")

	-- N271: util.getEffectiveRenderScale() handles screen_zoom==1 with pixel_density > 1
	local utils_src = assert(io.open("game/engines/default/engine/utils.lua", "r")):read("*a")
	local eff_fn_src = utils_src:match("(function util%.getEffectiveRenderScale%(%).-\nend)\n")
	check(eff_fn_src ~= nil, "N271: extracted util.getEffectiveRenderScale from utils.lua")
	local uenv = setmetatable({
		util = {},
		config = { settings = { screen_zoom = 1.0 } },
		core = { display = { size = function() return 1280, 720, false, false, 1280, 720, 2560, 1440 end } },
	}, { __index = _G })
	setfenv(assert(loadstring(eff_fn_src, "getEffectiveRenderScale")), uenv)()
	check(approx(uenv.util.getEffectiveRenderScale(), 2.0),
		"N271: getEffectiveRenderScale returns 2.0 when screen_zoom==1 and pixel_density==2")
end

print(("mobile_hidpi_47c_test: ALL %d CHECKS PASSED"):format(passed))
