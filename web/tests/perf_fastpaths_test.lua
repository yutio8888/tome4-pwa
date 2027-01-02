-- Standalone Lua 5.1 & LuaJIT regression tests for Web/shared performance fast paths.
package.path = "game/engines/default/?.lua;game/modules/tome/?.lua;game/thirdparty/?.lua;" .. package.path

local function noop() end
_G._t = function(s) return s end
_G.config = { settings = { cheat = false, screen_zoom = 1, tome = {} } }
local function surface()
	return setmetatable({
		getSize = function() return 16, 16 end,
		glTexture = function() return {}, 16, 16 end,
		lineSkip = function() return 16 end,
		setStyle = noop,
		size = function() return 16, 16 end,
	}, { __index = {} })
end
_G.core = {
	display = {
		loadImage = surface,
		newSurface = surface,
		newFont = surface,
		size = function() return 800, 600, false, false, 800, 600, 800, 600 end,
	},
	fov = {
		distance = function(x1, y1, x2, y2) return math.floor(math.sqrt((x2-x1)^2 + (y2-y1)^2) + 0.5) end,
		calc_circle = function(sx, sy, w, h, r, block, apply)
			for y = math.max(0, sy - r), math.min(h - 1, sy + r) do
				for x = math.max(0, sx - r), math.min(w - 1, sx + r) do
					if (x - sx)^2 + (y - sy)^2 <= r * r then
						if not (block and block(nil, x, y)) then
							apply(nil, x, y, x - sx, y - sy, (x - sx)^2 + (y - sy)^2)
						end
					end
				end
			end
		end,
		calc_beam = function(sx, sy, w, h, r, dir, angle, block, apply)
			apply(nil, sx, sy, 0, 0, 0)
		end,
		calc_beam_any_angle = function(sx, sy, w, h, r, angle, x0, y0, dx, dy, block, apply)
			apply(nil, sx, sy, 0, 0, 0)
		end,
	},
	game = { getTime = function() return 1000 end },
	particles = { newEmitter = function() return {} end },
	shader = { active = function() return false end, allow = function() return false end },
}
_G.rng = { range = function(a, b) return a end, float = function(a, b) return a end, percent = function() return false end }
_G.fs = { exists = function() return true end, list = function() return {} end, getPathSeparator = function() return "/" end, getRealPath = function(p) return p end }
_G.game = { factions = {}, level = nil, log = noop, logSeen = noop, logPlayer = noop }
_G.__uids = {}
_G.colors = { hex1alpha = function() return {1, 1, 1, 1} end }
_G.resolvers = {}

local pattern = {}
local function pat() return setmetatable({ match = function() return nil end }, pattern) end
pattern.__add, pattern.__sub, pattern.__mul, pattern.__pow = pat, pat, pat, pat
package.loaded.lpeg = setmetatable({}, { __index = function() return pat end })
_G.lpeg = package.loaded.lpeg
require "engine.class"
require "engine.utils"
local Entity = require "engine.Entity"
local Faction = require "engine.Faction"
local EngineActor = require "engine.Actor"
local ActorTalents = require "engine.interface.ActorTalents"
local Base = require "engine.ui.Base"
package.loaded["engine.MapEffect"] = {}
package.loaded["engine.Tiles"] = { prefix = "/data/gfx/", OPEN_ART_PREFIX = "/data/gfx/open_art/" }
local Map = require "engine.Map"

-- Check all 3x3 patterns, including singletons and diagonal connections.
-- The old flood fill claimed a tile only when removing it from the FIFO.
do
	local f = assert(io.open("game/engines/default/engine/generator/map/Cavern.lua"))
	local src = f:read("*a")
	f:close()
	local body = assert(src:match("(local function floodFill.-)\nfunction _M:generate"))
	local fill = assert(loadstring(body.."\nreturn floodFill"))()
	local dirs = {{-1,0},{0,1},{1,0},{0,-1},{1,-1},{1,1},{-1,-1},{-1,1}}
	for mask = 0, 511 do
		local opens, list, remaining = {}, {}, {}
		for x = 0, 2 do
			opens[x], remaining[x] = {}, {}
			for y = 0, 2 do
				if math.floor(mask / 2^(x*3+y)) % 2 == 1 then
					local cell = {x=x, y=y}
					list[#list+1], remaining[x][y] = cell, cell
					opens[x][y] = #list
				end
			end
		end
		while next(list) do
			local _, start = next(list)
			local closed = fill(opens, list, start.x, start.y)
			local queue, count = {start}, 0
			while #queue > 0 do
				local n = table.remove(queue, 1)
				if remaining[n.x] and remaining[n.x][n.y] then
					count = count+1
					assert(closed[count] == remaining[n.x][n.y])
					remaining[n.x][n.y] = nil
					for _, dir in ipairs(dirs) do
						queue[#queue+1] = {x=n.x+dir[1], y=n.y+dir[2]}
					end
				end
			end
			assert(count > 0 and count == #closed)
		end
		for x = 0, 2 do assert(not next(opens[x]) and not next(remaining[x])) end
	end
end

-- 1. Entity:attr & Entity:check
do
	local e = setmetatable({ a = 5, z = 0, f = function(self, x) return x * 2 end }, { __index = Entity })
	assert(e:attr("a") == 5)
	assert(e:attr("z") == nil)
	assert(e:attr("missing") == nil)
	e:attr("a", 3)
	assert(e:attr("a") == 8)
	e:attr("a", 0, true)
	assert(e:attr("a") == nil)
	assert(e:check("a") == 0)
	assert(e:check("f", 21) == 42)
	assert(e:check("missing") == nil)
end

-- Resolver queues are sparse. Preserve integer ordering, the snapshot of
-- later keys, immediate nested returns and private key chains per branch.
do
	local calls, chains, previous = {}, {}, resolvers.calc
	local function r(name, instant)
		return {__resolver="probe", name=name, __resolve_instant=instant}
	end
	local delayed = r("last")
	delayed.__resolve_last = true
	local e = setmetatable({
		[-2]=r("first",true), [5]=r("second",true), str=r("third",true),
		[8]=r("fifth"), [9]={inside=r("child")}, [20]=r("saved"),
		[21]={inside=r("sibling")}, [30]=delayed, [31]={__ATOMIC=true, v=r("never")},
		[32]={__CLASSNAME="custom", v=r("never")}, name="probe", unique=true,
		resolveIdentify=function() calls[#calls+1]="identify" end,
		resolveLevel=function() calls[#calls+1]="level" end,
	}, {__index=Entity})
	resolvers.calc = {probe=function(spec, target, owner, data, key, chain)
		assert(owner == e and target == e)
		calls[#calls+1] = spec.name
		if spec.name == "first" then data[20] = nil; data[100] = r("new") end
		if spec.name == "third" then return r("fourth",true) end
		if key == "inside" then chains[#chains+1] = chain end
		return spec.name
	end}
	e:resolve()
	assert(table.concat(calls,",") == "first,second,third,fourth,fifth,child,saved,sibling,identify")
	assert(chains[1] ~= chains[2] and chains[1][1] == 9 and chains[2][1] == 21)
	assert(e.str == "fourth" and e[20] == "saved" and e[30] == delayed)
	calls = {}
	e:resolve(nil,true)
	assert(table.concat(calls,",") == "last,new,level" and e.unique == "probe")
	local leaf = setmetatable({resolveIdentify=e.resolveIdentify}, {__index=Entity})
	leaf:resolve()
	assert(calls[4] == "identify", "empty queues must still finalize the entity")
	resolvers.calc = previous
end

-- 2. util.bound & util.getval
do
	assert(util.bound(-150, -100, 100) == -100)
	assert(util.bound(150, -100, 100) == 100)
	assert(util.bound(42, -100, 100) == 42)
	assert(util.bound(5, nil, 3) == 3)
	assert(util.bound(5, 10, nil) == 10)
	local nan = 0 / 0
	local bn = util.bound(nan, -100, 100)
	assert(bn ~= bn, "NaN preserved by util.bound")
	assert(util.getval(7) == 7)
	assert(util.getval(function(a, b) return a + b end, 3, 4) == 7)
	assert(util.getval({"x", "y"}) == "x")
end

-- 3. Faction:factionReaction & Map:call / checkEntity / checkAllEntities / cleanFOV
do
	assert(Faction:factionReaction("players", "players") == 100)
	assert(Faction:factionReaction("players", "enemies") == -100)
	assert(Faction:factionReaction("enemies", "players") == -100)
	assert(Faction:factionReaction("unknown", "players") == 0)
	game.factions = { players = { enemies = 50 } }
	assert(Faction:factionReaction("players", "enemies") == 50)
	game.factions = {}

	local wall = setmetatable({ block_move = true, custom_fn = function(self, x, y, add) return x + y + (add or 0) end }, { __index = Entity })
	local floor = setmetatable({ block_move = false }, { __index = Entity })
	local custom_check_calls = 0
	local custom_e = setmetatable({
		check = function(self, what, x, y)
			custom_check_calls = custom_check_calls + 1
			return what == "special" and (x * 10 + y) or nil
		end,
	}, { __index = Entity })

	local m = setmetatable({
		w = 8, h = 8, map = {}, seens = {}, infovs = {}, has_seens = {}, remembers = {}, lites = {},
		path_strings = {}, path_strings_computed = {},
		_check_entities = {}, _check_entities_store = {},
		_map = { setSeen = noop, setRemember = noop, setLite = noop, cleanSeen = noop, setImportant = noop, setGrid = noop },
		_fovcache = {
			block_sight = { set = noop },
			block_esp = { set = noop },
			block_sense = { set = noop },
		},
		updateMapDisplay = noop,
		clean_fov = true,
	}, { __index = Map, __call = Map.call })
	for y = 0, 7 do for x = 0, 7 do
		m.map[x + y * 8] = { [Map.TERRAIN] = (x == 3 and y == 3) and wall or floor }
		m:updateMap(x, y)
	end end
	m.map[2 + 2 * 8][Map.ACTOR] = custom_e
	m:updateMap(2, 2)
	custom_check_calls = 0

	assert(m(3, 3, Map.TERRAIN) == wall)
	assert(m(-1, 0, Map.TERRAIN) == nil)
	assert(m:checkEntity(3, 3, Map.TERRAIN, "block_move") == true)
	assert(m:checkEntity(1, 1, Map.TERRAIN, "block_move") == nil)
	assert(m:checkEntity(3, 3, Map.TERRAIN, "custom_fn", 10) == 16)
	assert(m:checkEntity(2, 2, Map.ACTOR, "special") == 22)
	assert(m:checkAllEntities(2, 2, "special") == 22)
	assert(m:checkAllEntities(3, 3, "block_move") == true)
	assert(m:checkAllEntities(1, 1, "block_move") == nil)
	assert(custom_check_calls == 2)

	-- cleanFOV clears populated grid indices 0..w*h-1 while preserving non-grid addon keys
	m.seens[0], m.seens[17], m.seens[63] = 1, 0.6, 1
	m.seens.addon_meta, m.seens[-1], m.seens[64], m.seens[1.5] = "keep", "neg", "oob", "frac"
	m.infovs[0], m.infovs[17], m.infovs.addon_flag = true, true, 42
	m:cleanFOV()
	assert(m.seens[0] == nil and m.seens[17] == nil and m.seens[63] == nil and m.clean_fov == false)
	assert(m.seens.addon_meta == "keep" and m.seens[-1] == "neg" and m.seens[64] == "oob" and m.seens[1.5] == "frac",
		"cleanFOV must preserve non-grid keys in seens")
	assert(m.infovs[0] == nil and m.infovs[17] == nil and m.infovs.addon_flag == 42,
		"cleanFOV must preserve non-grid keys in infovs")
	m.seens.addon_meta, m.seens[-1], m.seens[64], m.seens[1.5], m.infovs.addon_flag = nil, nil, nil, nil, nil

	-- util.findFreeGrid with 0, 1, 2, 3 what-keys and checker
	game.level = { map = m }
	m.map[1 + 1 * 8][Map.ACTOR] = custom_e
	m.map[1 + 2 * 8][Map.TRAP] = floor
	m.map[2 + 1 * 8][Map.OBJECT] = floor
	local fx, fy = util.findFreeGrid(1, 1, 2, true, { [Map.ACTOR] = true, [Map.TRAP] = true, [Map.OBJECT] = true })
	assert(fx and fy and not (fx == 1 and fy == 1) and not (fx == 1 and fy == 2) and not (fx == 2 and fy == 1) and not (fx == 3 and fy == 3))
	local checked = 0
	local cx, cy = util.findFreeGrid(1, 1, 2, false, { [Map.ACTOR] = true }, function(x, y)
		checked = checked + 1
		return x == 0 and y == 0
	end)
	assert(cx == 0 and cy == 0 and checked > 0)
end

-- 4. ActorTalents:knowTalent & isTalentCoolingDown (stock + override safety)
do
	ActorTalents.talents_def.T_TEST = { id = "T_TEST", cooldown = 5 }
	local a = setmetatable({ talents = { T_TEST = 2 }, talents_cd = { T_TEST = 3 } }, { __index = ActorTalents })
	assert(a:knowTalent("T_TEST") == true)
	assert(a:knowTalent(ActorTalents.talents_def.T_TEST) == true)
	assert(a:knowTalent("T_NONE") == false)
	assert(a:isTalentCoolingDown(ActorTalents.talents_def.T_TEST) == 3)
	assert(a:isTalentCoolingDown("T_TEST") == 3)
	a.talents_cd.T_TEST = 0
	assert(a:isTalentCoolingDown("T_TEST") == false)
	-- Override getTalentLevelRaw must bypass stock fast path
	a.getTalentLevelRaw = function() return 9 end
	assert(a:knowTalent("T_NONE") == true)
end

-- 5. Base:drawFrame parity between fast unclipped path and stock util.clipTexture
do
	local function recordDraws(use_override, zoom, clip_area, loff_y, tot_h)
		config.settings.screen_zoom = zoom
		local calls = {}
		local function mkSlice(id, w, h, tw, th)
			return {
				w = w, h = h, tw = tw, th = th,
				t = {
					toScreenPrecise = function(_, x, y, dw, dh, u1, u2, v1, v2, r, g, b, a)
						calls[#calls + 1] = { id, x, y, dw, dh, u1, u2, v1, v2, r, g, b, a }
					end,
				},
			}
		end
		local f = {
			w = 40, h = 40, ox = 2, oy = 3,
			b7 = mkSlice("b7", 4, 4, 8, 8), b8 = mkSlice("b8", 4, 4, 8, 8), b9 = mkSlice("b9", 4, 4, 8, 8),
			b4 = mkSlice("b4", 4, 4, 8, 8), b5 = mkSlice("b5", 4, 4, 8, 8), b6 = mkSlice("b6", 4, 4, 8, 8),
			b1 = mkSlice("b1", 4, 4, 8, 8), b2 = mkSlice("b2", 4, 4, 8, 8), b3 = mkSlice("b3", 4, 4, 8, 8),
		}
		local orig = util.clipTexture
		if use_override then
			util.clipTexture = function(...) return orig(...) end
		end
		local r1, r2, r3, r4 = Base:drawFrame(f, 10.7, 20.9, 1, 0.8, 0.6, 0.9, 40, 40, 0, tot_h, 0, loff_y, clip_area)
		util.clipTexture = orig
		return calls, { r1, r2, r3, r4 }
	end
	for _, zoom in ipairs{1, 2} do
		local fast, rf = recordDraws(false, zoom, nil, nil, nil)
		local ref, rr = recordDraws(true, zoom, nil, nil, nil)
		assert(#fast == 9 and #ref == 9)
		for i = 1, 4 do assert(rf[i] == rr[i]) end
		for i = 1, 9 do
			for j = 1, 13 do
				assert(fast[i][j] == ref[i][j], ("zoom=%d slice=%d field=%d: %s vs %s"):format(zoom, i, j, tostring(fast[i][j]), tostring(ref[i][j])))
			end
		end
	end
	-- Clipped case must still clip identically
	local clipped, rc = recordDraws(false, 1, { w = 40, h = 20 }, 10, 0)
	local ref_c, rrc = recordDraws(true, 1, { w = 40, h = 20 }, 10, 0)
	assert(#clipped == #ref_c and rc[3] == rrc[3] and rc[4] == rrc[4])
	config.settings.screen_zoom = 1
end

-- 6. Particles.lua cache skips fs.exists on hit and restores env on error
do
	table.serialize = table.serialize or function() return "" end
	Map.tile_w, Map.tile_h = 64, 64
	local exists_calls, load_calls = 0, 0
	local orig_loadfile = _G.loadfile
	_G.fs.exists = function() exists_calls = exists_calls + 1 return true end
	_G.loadfile = function(path)
		load_calls = load_calls + 1
		if path:find("boom") then
			return loadstring("error('particle_boom')")
		end
		return loadstring("base_size = (scale or 1) * 16; return {}, function() end, 1, 'particle', false")
	end
	package.loaded["engine.Particles"] = nil
	local Particles = require "engine.Particles"
	local p1 = setmetatable({ def = "fx_ok", args = { scale = 2 }, updateZoom = noop }, { __index = Particles })
	p1:loaded()
	local p2 = setmetatable({ def = "fx_ok", args = { scale = 5 }, updateZoom = noop }, { __index = Particles })
	p2:loaded()
	assert(load_calls == 1 and exists_calls == 1, "expected 1 load and 1 fs.exists, got " .. load_calls .. "/" .. exists_calls)
	assert(p1.args.base_size == 32 and p2.args.base_size == 80)

	local p_err = setmetatable({ def = "fx_boom", args = { tag = "leaked" }, updateZoom = noop }, { __index = Particles })
	local ok_err, msg = pcall(p_err.loaded, p_err)
	assert(not ok_err and tostring(msg):find("particle_boom", 1, true), "error message preserved: " .. tostring(msg))
	assert(getmetatable(p_err.args) == nil, "args metatable cleared on error")

	-- Reentrant nested load of the same particle must not clobber outer env
	local nested_loads = 0
	_G.loadfile = function(path)
		nested_loads = nested_loads + 1
		return loadstring([[
			if depth == 1 then
				local inner = setmetatable({ def = "fx_nest", args = { depth = 2 }, updateZoom = function() end }, { __index = getmetatable(self_ref).__index })
				inner:loaded()
			end
			seen_depth = depth
			return {}, function() end, 1, 'particle', false
		]])
	end
	local p_nest = setmetatable({ def = "fx_nest", args = { depth = 1 }, updateZoom = noop }, { __index = Particles })
	_G.self_ref = p_nest
	p_nest:loaded()
	_G.self_ref = nil
	assert(p_nest.args.seen_depth == 1 and nested_loads == 2, "reentrant particle load preserved outer env")

	-- Cheat mode must clear Lua particle cache and reload fresh each time
	local cheat_loads = 0
	config.settings.cheat = true
	_G.loadfile = function() cheat_loads = cheat_loads + 1 return loadstring("return {}, function() end, 1, 'particle', false") end
	local p_cheat1 = setmetatable({ def = "fx_ok", args = {}, updateZoom = noop }, { __index = Particles })
	p_cheat1:loaded()
	local p_cheat2 = setmetatable({ def = "fx_ok", args = {}, updateZoom = noop }, { __index = Particles })
	p_cheat2:loaded()
	assert(cheat_loads == 2, "cheat mode must bypass and invalidate Lua particle cache")
	config.settings.cheat = false
	_G.loadfile = orig_loadfile
end

-- 7. GameEnergyBased browser slice budgets (6ms @ >=60 FPS, 10ms @ <60 FPS)
do
	local orig_browser = util.isBrowser
	local orig_mobile = util.isMobileUI
	local orig_fps = config.settings.display_fps
	package.loaded["engine.Game"] = package.loaded["engine.Game"] or setmetatable({}, { __index = function() return noop end })
	_G.engine = _G.engine or { Game = package.loaded["engine.Game"] }
	package.loaded["engine.GameEnergyBased"] = nil
	local GEB = require "engine.GameEnergyBased"
	local g = setmetatable({}, { __index = GEB })

	util.isBrowser = function() return true end
	util.isMobileUI = function() return false end
	config.settings.display_fps = 60
	assert(g:getMobileTickSliceBudgetMs() == 6, "desktop browser @60fps -> 6ms")
	util.isMobileUI = function() return true end
	assert(g:getMobileTickSliceBudgetMs() == 6, "touch browser @60fps -> 6ms")
	config.settings.display_fps = 30
	assert(g:getMobileTickSliceBudgetMs() == 10, "browser @30fps -> 10ms")

	util.isBrowser = function() return false end
	config.settings.display_fps = 60
	assert(g:getMobileTickSliceBudgetMs() == 12, "native mobile @60fps -> 12ms")
	config.settings.display_fps = 90
	assert(g:getMobileTickSliceBudgetMs() == 8, "native mobile @90fps -> 8ms")
	util.isMobileUI = function() return false end
	assert(g:getMobileTickSliceBudgetMs() == nil, "native desktop -> nil")

	util.isBrowser = orig_browser
	util.isMobileUI = orig_mobile
	config.settings.display_fps = orig_fps
end

-- 8. Map dynamic zCallback only registers active z-layers and unregisters when empty
do
	local cb_log = {}
	local active_cb = {}
	local cmap = {
		zCallback = function(_, z, fn)
			active_cb[z] = fn
			cb_log[#cb_log + 1] = { z = z, set = fn ~= nil }
		end,
	}
	local m = setmetatable({
		_map = cmap,
		zdepth = 4,
		z_effects = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		z_particles = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		effects = {},
		particles = {},
		particles_todel = {},
		_z_cb_fn = function() end,
		_z_cb_active = {},
	}, { __index = Map })
	m:syncAllZCallbacks()
	assert(#cb_log == 0, "empty map must not register any zCallbacks")
	local fx = { overlay = { zdepth = 2 } }
	m.z_effects[2][fx] = true
	m:syncZCallback(2)
	assert(active_cb[2] ~= nil and #cb_log == 1)
	-- Adding a particle on the same layer must not re-register
	local ps = { zdepth = 2 }
	m.z_particles[2][ps] = true
	m:syncZCallback(2)
	assert(#cb_log == 1)
	-- Removing effect while particle remains keeps callback active
	m.z_effects[2][fx] = nil
	m:syncZCallback(2)
	assert(active_cb[2] ~= nil and #cb_log == 1)
	-- Removing last particle unregisters callback
	m.z_particles[2][ps] = nil
	m:syncZCallback(2)
	assert(active_cb[2] == nil and #cb_log == 2 and cb_log[2].set == false)

	-- Out-of-bounds / non-integer z values must be rejected safely
	m:syncZCallback(-1)
	m:syncZCallback(4)
	m:syncZCallback(1.5)
	m:syncZCallback(0/0)
	assert(#cb_log == 2, "invalid z indices must not touch _map:zCallback")

	-- Overriding zDisplay must fall back to registering all z-layers (instance AND class-level)
	local m_ov = setmetatable({
		_map = cmap,
		zdepth = 4,
		z_effects = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		z_particles = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		effects = {},
		particles = {},
		particles_todel = {},
		_z_cb_fn = function() end,
		_z_cb_active = {},
		zDisplay = function() end,
	}, { __index = Map })
	cb_log = {}
	active_cb = {}
	m_ov:syncAllZCallbacks()
	assert(#cb_log == 4 and active_cb[0] and active_cb[1] and active_cb[2] and active_cb[3],
		"instance-overridden zDisplay must register all z-layers")

	-- Class-level Map.zDisplay override and direct z_effects mutation caught automatically by display()
	cmap.toScreen = noop
	local m_cls = setmetatable({
		_map = cmap,
		zdepth = 4,
		z_effects = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		z_particles = { [0] = {}, [1] = {}, [2] = {}, [3] = {} },
		effects = {},
		particles = {},
		particles_todel = {},
		_z_cb_fn = function() end,
		_z_cb_active = {},
		display_x = 0, display_y = 0,
	}, { __index = Map })
	cb_log = {}
	active_cb = {}
	m_cls:syncAllZCallbacks()
	assert(#cb_log == 0)
	-- Addon mutates z_effects directly without calling addEffect/syncZCallback
	m_cls.z_effects[1][{ direct = true }] = true
	m_cls:display(0, 0, 1)
	assert(active_cb[1] ~= nil and #cb_log == 1, "display() must sync direct z_effects mutation")
	-- Addon overrides Map.zDisplay at class level after makeCMap
	local orig_map_zDisplay = Map.zDisplay
	Map.zDisplay = function(self, z, nb, fbo) return orig_map_zDisplay(self, z, nb, fbo) end
	m_cls:display(0, 0, 1)
	Map.zDisplay = orig_map_zDisplay
	assert(active_cb[0] and active_cb[1] and active_cb[2] and active_cb[3] and #cb_log == 4,
		"class-level Map.zDisplay override must register all z-layers on display()")
end

-- 9. ActorTemporaryEffects:timedEffects skips permanent-aura-only tables with zero allocs
do
	-- Match Emscripten/LuaJIT where pairs({}) returns _G.next directly
	local orig_next = _G.next
	_G.next = pairs({})
	package.loaded["engine.interface.ActorTemporaryEffects"] = nil
	local ATE = require "engine.interface.ActorTemporaryEffects"
	ATE.tempeffect_def = {
		AURA = { decrease = 0 },
		BURN = { decrease = 1 },
		NILDEC = { decrease = nil },
		TICK = { decrease = 0, on_timeout = function(self, p) p.fired = (p.fired or 0) + 1 end },
	}
	local removed = {}
	local actor = setmetatable({
		tmp = { AURA = { dur = 10 } },
		removeEffect = function(self, id) removed[#removed + 1] = id; self.tmp[id] = nil end,
	}, { __index = ATE })
	actor:timedEffects()
	assert(actor.tmp.AURA.dur == 10 and #removed == 0, "permanent aura untouched")

	-- Prove the fast path actually runs with zero heap allocations (warm JIT trace on same loop)
	local function run200()
		for _ = 1, 200 do actor:timedEffects() end
	end
	run200()
	collectgarbage("collect")
	collectgarbage("stop")
	local mem_before = collectgarbage("count")
	run200()
	local mem_after = collectgarbage("count")
	collectgarbage("restart")
	assert(mem_after == mem_before, ("permanent aura fast path allocated %.3f KB"):format(mem_after - mem_before))

	-- Missing (nil) decrease must NOT be skipped by the fast path
	actor.tmp.NILDEC = { dur = 3 }
	local ok_nil = pcall(actor.timedEffects, actor)
	assert(not ok_nil, "nil decrease must enter normal path instead of being skipped")
	actor.tmp.NILDEC = nil

	actor.tmp.BURN = { dur = 2 }
	actor:timedEffects()
	assert(actor.tmp.BURN.dur == 1 and actor.tmp.AURA.dur == 10, "ticking effect decremented")
	actor.tmp.BURN = nil
	actor.tmp.TICK = { dur = 5 }
	actor:timedEffects()
	assert(actor.tmp.TICK.fired == 1, "on_timeout with decrease=0 still runs")
	actor.tmp.TICK = nil
	actor.tmp.AURA.dur = 0
	actor:timedEffects()
	assert(#removed == 1 and removed[1] == "AURA", "expired decrease=0 effect removed")
	_G.next = orig_next
end

-- 10. Desktop browser Game:saveGame() defers reentrant save during first tick slice
do
	local f = assert(io.open("game/modules/tome/class/Game.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s = assert(src:find("function _M:saveGame()", 1, true))
	local e = assert(src:find("\n--- Requests the game to save", s + 1, true) or src:find("\nfunction _M:", s + 20, true))
	local chunk = assert(loadstring(src:sub(s, e - 1), "Game_saveGame_test"))
	local env = setmetatable({
		_M = {},
		savefile_pipe = { _bg_checkpoint_mode = false },
		util = { isMobileUI = function() return false end, isBrowser = function() return true end },
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()
	local gm = { _tick_in_progress = 1, _tick_time_sliced = nil, _tick_slice_state = nil }
	local ret = env._M.saveGame(gm)
	assert(ret == false and gm._tick_slice_finish_now == true and gm._deferred_save_after_slice == true,
		"desktop browser must defer saveGame() during first tick slice")
end

-- 11. Player:playerFOV keeps observer-dependent block_sight (cache=nil), exact infov bbox culling, and addon fallbacks
do
	local f = assert(io.open("game/modules/tome/class/Player.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s = assert(src:find("function _M:playerFOV()", 1, true))
	local e = assert(src:find("\nfunction _M:doFOV()", s, true))
	local chunk = assert(loadstring("local fovdist = setmetatable({}, {__index=function() return 1 end})\n" .. src:sub(s, e - 1), "Player_fov_test"))
	local calls = {}
	local applied_lites = {}
	local stock_apply = noop
	local stock_compute_fov = function(self, r, block, apply, force, no_store, cache)
		calls[#calls + 1] = { who = self.who, r = r, block = block, cache = cache }
		apply(self.x, self.y, 0, 0, 0)
	end
	local mock_map = {
		w = 40, h = 40, map = {}, infovs = {}, ACTOR = 2,
		cleanFOV = noop,
		apply = stock_apply,
		applyLite = noop,
		applyExtraLite = function(_, x, y) applied_lites[#applied_lites + 1] = { x, y } end,
	}
	local near_npc = { who = "near", x = 12, y = 10, lite = 3, computeFOV = stock_compute_fov }
	local far_npc = { who = "far", x = 35, y = 35, lite = 3, computeFOV = stock_compute_fov }
	local custom_far_npc = {
		who = "custom_far", x = 35, y = 35, lite = 3,
		computeFOV = function(self, r, block, apply, force, no_store, cache)
			calls[#calls + 1] = { who = self.who, r = r, block = block, cache = cache }
		end,
	}
	local env = setmetatable({
		_M = {},
		stockMapApply = stock_apply,
		stockComputeFOV = stock_compute_fov,
		game = {
			zone = { wilderness = false },
			party = { members = {} },
			level = { map = mock_map, entities = { near_npc, far_npc, custom_far_npc } },
		},
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()
	local player = {
		x = 10, y = 10, sight = 5, lite = 0, esp = {},
		attr = function() return false end,
		knowTalent = function() return false end,
		hasEffect = function() return false end,
		postFOVCombatCheck = noop,
		computeFOV = function(_, r, block, apply)
			for x = 8, 12 do apply(x, 10, x - 10, 0, (x - 10) ^ 2) end
		end,
	}
	-- Standard path without hasStaticBlockSightCache: stock far_npc culled, near_npc runs with cache=nil, custom_far_npc bypasses cull
	env._M.playerFOV(player)
	assert(#calls == 2 and calls[1].who == "near" and calls[2].who == "custom_far",
		"stock far lit entity culled while custom computeFOV bypasses cull")
	assert(calls[1].cache == nil and calls[2].cache == nil, "non-player lit entity must NOT share player block_sight cache without static proof")
	assert(#applied_lites == 1)

	-- With static map proof: stock near light gets cache=true; if a custom light invalidates
	-- static proof mid-loop, any subsequent stock light MUST immediately fall back to cache=nil!
	local map_static = true
	mock_map.hasStaticBlockSightCache = function() return map_static end
	calls = {}
	env._M.playerFOV(player)
	assert(calls[1].who == "near" and calls[1].cache == true and calls[2].who == "custom_far" and calls[2].cache == nil,
		"strictly static map allows stock lit entity to share block_sight cache while custom computeFOV keeps cache=nil")

	local near_npc2 = { who = "near2", x = 11, y = 10, lite = 3, computeFOV = stock_compute_fov }
	local custom_mutator = {
		who = "mutator", x = 10, y = 10, lite = 3,
		computeFOV = function(self, r, block, apply, force, no_store, cache)
			calls[#calls + 1] = { who = self.who, r = r, block = block, cache = cache }
			map_static = false -- simulates placing Creeping Darkness mid-playerFOV!
		end,
	}
	-- Place custom_mutator at whichever key next() visits first on this Lua runtime
	local pair_ents = { "first", "second" }
	local k1 = next(pair_ents)
	local k2 = next(pair_ents, k1)
	pair_ents[k1] = custom_mutator
	pair_ents[k2] = near_npc2
	env.game.level.entities = pair_ents
	calls = {}
	map_static = true
	env._M.playerFOV(player)
	assert(#calls == 2 and calls[1].who == "mutator" and calls[2].who == "near2" and calls[2].cache == nil,
		"mid-loop dynamic blocker invalidation must immediately disable shared cache for subsequent lights")
	mock_map.hasStaticBlockSightCache = nil
	env.game.level.entities = { near_npc, far_npc, custom_far_npc }

	-- Pre-existing numeric entry in map.infovs disables culling conservatively
	calls = {}
	mock_map.infovs[35 + 35 * 40] = true
	env._M.playerFOV(player)
	assert(#calls == 3, "pre-existing numeric map.infovs must disable lit-entity culling")
	mock_map.infovs = {}

	-- Custom map.apply disables culling conservatively
	calls = {}
	mock_map.apply = function() end
	env._M.playerFOV(player)
	assert(#calls == 3, "overridden map.apply must disable lit-entity culling")
	mock_map.apply = stock_apply
end

-- 12. improved_tactical behavioral parity: callback order, count, dynamic getters, orig aitarget speed, preUseTalent before range
do
	local ai_defs = {}
	local f = assert(loadfile("game/modules/tome/ai/improved_tactical.lua"))
	local env = setmetatable({
		newAI = function(name, fn) ai_defs[name] = fn end,
		class = class,
		config = config,
		core = core,
		game = game,
		rng = rng,
		util = util,
		table = table,
		math = math,
		pairs = pairs,
		ipairs = ipairs,
		next = next,
		type = type,
		tostring = tostring,
		print = noop,
	}, { __index = _G })
	setfenv(f, env)
	f()
	local use_improved = assert(ai_defs.use_improved_tactical, "use_improved_tactical registered")

	local events = {}
	local function rec(tag) events[#events + 1] = tag end
	local talents_def = {
		T_CD_DEF = {
			id = "T_CD_DEF", name = "CD Def", mode = "activated",
			tactical = { DEFEND = 2 },
			no_energy = function() rec("cd:no_energy") return false end,
		},
		T_HEAL_REDIRECT = {
			id = "T_HEAL_REDIRECT", name = "Heal Redirect", mode = "activated",
			tactical = { heal = 2 },
			allow_out_of_combat = true,
			onAIGetTarget = function(self) rec("heal:onAIGetTarget") return self.x, self.y, self end,
		},
		T_OOR_ATK = {
			id = "T_OOR_ATK", name = "OOR Atk", mode = "activated",
			tactical = { ATTACK = 2 },
			requires_target = true,
			range = 2,
		},
	}
	local chosen_actions = nil
	local function makeActor(target)
		local cd_calls = 0
		return {
			uid = 1, name = "Tester", level = 1, x = 5, y = 5, life = 95, max_life = 100, die_at = 0, global_speed = 1, sight = 10,
			energy = { used = false },
			AI_RESOURCE_LEVEL_TRIGGER = 0.5,
			AI_TACTICAL_RANDOM_RANGE = 0,
			AI_TACTICAL_TALENT_LEVEL_BONUS = 0.05,
			AI_TACTICAL_AI_ACTION_BONUS = 0.05,
			AI_TACTICS = { defend = 1, heal = 1, attack = -1 },
			AI_TACTICS_WANTS = {},
			resources_def = { { short_name = "air", name = "Air", ai = { tactical = { want_level = 0 } } } },
			ai_tactic = {},
			ai_state = {},
			ai_state_volatile = {
				_talent_stats = {
					last_update = 10, talent_count = 3, attack_count = 1, attack_max_range = 2,
					attack_desired_range = 1,
					is_attack = { T_OOR_ATK = true },
					attack_ranges = { [2] = 1 },
					combat_only = {},
				},
			},
			ai_target = { actor = target },
			talents = { T_CD_DEF = 1, T_HEAL_REDIRECT = 1, T_OOR_ATK = 1 },
			fov = { actors_dist = {}, actors = {} },
			tmp = {},
			getTalentFromId = function(_, tid) return talents_def[tid] end,
			aiSeeTargetPos = function(_, a) return a and a.x, a and a.y end,
			attr = function() return false end,
			hasAmmo = function() return nil end,
			regenLife = function() return 0, 0 end,
			aiGridDamage = function() return 0, 0 end,
			combatMovementSpeed = function() return 1 end,
			combatLimit = function(_, v) return v end,
			aiCanFleeDmapKeepLos = function() return false end,
			knowTalent = function() return false end,
			hasLOS = function() return true end,
			canSee = function() return true end,
			reactionToward = function() return -100 end,
			getTalentRequiresTarget = function(_, t) rec(t.id .. ":req_target") return t.requires_target end,
			getTalentRange = function(_, t) rec(t.id .. ":range") return t.range or 0 end,
			getTalentRadius = function(_, t) rec(t.id .. ":radius") return 0 end,
			getTalentSpeed = function(_, t) rec(t.id .. ":speed") return 0.5 end,
			isTalentActive = function() return false end,
			isTalentCoolingDown = function(_, t)
				rec(t.id .. ":cd")
				if t.id == "T_CD_DEF" then cd_calls = cd_calls + 1 return 3 end
				return false
			end,
			preUseTalent = function(_, t) rec(t.id .. ":preUse") return true end,
			aiTalentTactics = function(_, t) return t.tactical end,
			aiTalentTargets = function() return nil end,
			runAI = function() return false end,
			useTalent = function(_, tid) chosen_actions = tid return true end,
			_getCdCalls = function() return cd_calls end,
		}
	end

	-- Case A: In combat with far enemy at (20, 5)
	game.turn = 10
	events = {}
	local foe = { x = 20, y = 5, name = "Foe", life = 100, max_life = 100 }
	local a = makeActor(foe)
	use_improved(a, nil, { T_CD_DEF = 1 })
	assert(a._getCdCalls() == 1, "cooling-down non-attack talent checks cooldown exactly once")
	assert(events[1] == "T_CD_DEF:req_target" and events[2] == "T_CD_DEF:range" and events[3] == "T_CD_DEF:radius"
		and events[4] == "cd:no_energy" and events[5] == "T_CD_DEF:speed" and events[6] == "T_CD_DEF:cd",
		"exact vanilla callback order preserved for cooling-down non-attack talent: " .. table.concat(events, ","))

	-- Case B: Out-of-range attack talent MUST still run preUseTalent before within_range
	events = {}
	local a_oor = makeActor(foe)
	use_improved(a_oor, nil, { T_OOR_ATK = 1 })
	local saw_preuse = false
	for _, ev in ipairs(events) do if ev == "T_OOR_ATK:preUse" then saw_preuse = true end end
	assert(saw_preuse, "out-of-range talent must still invoke preUseTalent in vanilla order")

	-- Case C: Out of combat (aitarget == nil), onAIGetTarget redirects to self -> getTalentSpeed must NOT be called, speed == 1
	events = {}
	local a_ooc = makeActor(nil)
	use_improved(a_ooc, nil, { T_HEAL_REDIRECT = 1 })
	for _, ev in ipairs(events) do
		assert(ev ~= "T_HEAL_REDIRECT:speed", "out-of-combat onAIGetTarget must not call getTalentSpeed")
	end
	assert(#a_ooc.ai_state_volatile._actions == 1 and a_ooc.ai_state_volatile._actions[1].speed == 1,
		"out-of-combat redirected heal must keep speed == 1")

	-- Case D: In combat (aitarget ~= nil), onAIGetTarget redirects to self -> getTalentSpeed IS called (0.5)
	events = {}
	local a_ic = makeActor(foe)
	use_improved(a_ic, nil, { T_HEAL_REDIRECT = 1 })
	local heal_act
	for _, act in ipairs(a_ic.ai_state_volatile._actions) do
		if act.tid == "T_HEAL_REDIRECT" then heal_act = act break end
	end
	assert(heal_act and heal_act.speed == 0.5, "in-combat redirected heal must use getTalentSpeed (0.5)")
end

-- 13. ActorProject areaCallbacks guards class-level Target.defaults.block_radius & custom Map.isBound
do
	package.loaded["engine.DamageType"] = package.loaded["engine.DamageType"] or {}
	package.loaded["engine.DamageType"].projectingFor = package.loaded["engine.DamageType"].projectingFor or noop
	local Target = require "engine.Target"
	package.loaded["engine.interface.ActorProject"] = nil
	local ActorProject = require "engine.interface.ActorProject"
	local block_calls = 0
	local stock_br = Target.defaults.block_radius
	local proj_map = setmetatable({
		w = 10, h = 10,
		isBound = Map.isBound,
		checkAllEntities = function() return false end,
		checkEntity = function() return false end,
		remembers = function() return true end,
		seens = function() return true end,
	}, { __index = Map, __call = noop })
	game.level = { map = proj_map }
	local actor = setmetatable({
		x = 2, y = 2,
		check = noop,
		lineFOV = function()
			local done = false
			return {
				set_corner_block = noop,
				step = function()
					if done then return nil end
					done = true
					return 2, 2, false
				end,
			}
		end,
	}, { __index = ActorProject })

	-- Override Target.defaults.block_radius at class level after ActorProject load
	Target.defaults.block_radius = function(typ, px, py)
		block_calls = block_calls + 1
		return false
	end
	local orig_getType = Target.getType
	Target.getType = function(_, t)
		return { type = "ball", ball = 1, radius = 1, range = 5, no_restrict = true, block_radius = Target.defaults.block_radius }
	end
	actor:project({ type = "ball", radius = 1, range = 5, no_restrict = true }, 2, 2, function() end, 1)
	assert(block_calls > 0, "class-level Target.defaults.block_radius override must NOT be bypassed by no_restrict")

	-- Restore stock block_radius, but override map.isBound -> must NOT bypass stock block_radius
	Target.defaults.block_radius = stock_br
	local isbound_calls = 0
	proj_map.isBound = function(self, x, y)
		isbound_calls = isbound_calls + 1
		return x >= 0 and x < self.w and y >= 0 and y < self.h
	end
	actor:project({ type = "ball", radius = 1, range = 5, no_restrict = true }, 2, 2, function() end, 1)
	assert(isbound_calls > 0, "custom map.isBound must NOT be bypassed by no_restrict")
	Target.getType = orig_getType
end

-- 14. Mobile _attachMobileTempEffectZone wrap chain + full varargs + long-press identity & no _af_preview_cache
do
	local f = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "rb"))
	local src = f:read("*a")
	f:close()
	assert(not src:find("_af_preview_cache", 1, true), "redundant outer _af_preview_cache must be removed")

	local s = assert(src:find("local function statusDetailWidth", 1, true))
	local e = assert(src:find("\nfunction _M:handleEffect(", s, true))
	local chunk = assert(loadstring(src:sub(s, e - 1), "Mobile_temp_eff_zone_test"))
	local zone_store = {}
	local cancelled_effs = {}
	local env = setmetatable({
		_M = {},
		findNamedMouseZone = function(_, name) return zone_store[name] end,
		mobileLabel = function(en) return en end,
		game = { mouse = {}, player = nil, w = 800 },
		util = { haptic = noop },
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()

	local def = {status = "beneficial"}
	local player = { dead = false, tmp = { EFF_A = { dur = 3 }, EFF_B = { dur = 5 } },
		tempeffect_def = { EFF_A = def }, hasEffect = function(self, id) return self.tmp[id] ~= nil end }
	env.game.player = player
	local uiset = setmetatable({
		_formatTempEffectDetail = function(_, _, eid) return eid, eid, eid end,
		_confirmCancelTempEffect = function(_, _, eid) cancelled_effs[#cancelled_effs + 1] = eid end,
	}, { __index = env._M })

	local fct_order = {}
	local zone = {
		fct = function(button, mx, my, xrel, yrel, bx, by, event)
			fct_order[#fct_order + 1] = "base"
			return "r1", "r2", "r3", "r4"
		end,
	}
	zone_store["tbuffEFF_A"] = zone
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)

	-- Layer 1 addon wraps Mobile's handler M, Mobile re-attaches, Layer 2 addon wraps M, Mobile re-attaches
	local mobile_wrapped = zone.fct
	zone.fct = function(...)
		fct_order[#fct_order + 1] = "addonA"
		return mobile_wrapped(...)
	end
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)
	zone.fct = function(...)
		fct_order[#fct_order + 1] = "addonB"
		return mobile_wrapped(...)
	end
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)

	local a1, a2, a3, a4 = zone.fct("none", 1, 2, nil, nil, 1, 2, "move")
	assert(table.concat(fct_order, ">") == "addonB>addonA>base",
		"2-layer external fct wrap chain must call addonB -> addonA -> base without recursion (got " .. table.concat(fct_order, ">") .. ")")
	assert(a1 == "r1" and a2 == "r2" and a3 == "r3" and a4 == "r4", "full vararg returns must propagate")

	-- Long-press started on EFF_A must NOT cancel EFF_B even after real TouchManager order:
	-- on_press(true, gx, gy, z, fk) -> on_press(false, gx, gy, z, fk) -> on_long_press()
	-- Also test 2-layer external on_press wrapping + exception recovery.
	local press_order = {}
	local press_seen = {}
	local should_throw = false
	zone.on_press = function(pressed, gx, gy, zarg, fk)
		press_order[#press_order + 1] = "base"
		press_seen[#press_seen + 1] = { pressed, gx, gy, zarg, fk }
		if should_throw then error("boom_press") end
		return "p1", "p2"
	end
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)
	local mobile_on_press = zone.on_press
	zone.on_press = function(...)
		press_order[#press_order + 1] = "addonA"
		return mobile_on_press(...)
	end
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)
	zone.on_press = function(...)
		press_order[#press_order + 1] = "addonB"
		return mobile_on_press(...)
	end
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)

	local p1, p2 = zone.on_press(true, 10, 20, zone, "f1")
	assert(p1 == "p1" and p2 == "p2", "on_press must forward return values")
	assert(#press_seen == 1 and press_seen[1][2] == 10 and press_seen[1][3] == 20 and press_seen[1][5] == "f1",
		"on_press must forward all varargs")
	assert(table.concat(press_order, ">") == "addonB>addonA>base",
		"2-layer external on_press wrap chain must call addonB -> addonA -> base (got " .. table.concat(press_order, ">") .. ")")

	-- Exception in base must cleanly restore depth cursor for subsequent calls
	should_throw = true
	assert(not pcall(zone.on_press, true, 10, 20, zone, "f1"), "base exception propagates")
	should_throw = false
	press_order = {}
	zone._m_eff_id = "EFF_B"
	zone.on_press(false, 10, 20, zone, "f1")
	assert(table.concat(press_order, ">") == "addonB>addonA>base",
		"after error, on_press chain must recover cleanly")
	zone.on_long_press()
	assert(#cancelled_effs == 0, "mismatched long-press effect identity must abort cancel even after on_press(false)")
	zone._m_eff_id = "EFF_A"
	zone.on_press(true, 10, 20, zone, "f1")
	zone.on_press(false, 10, 20, zone, "f1")
	zone.on_long_press()
	assert(#cancelled_effs == 1 and cancelled_effs[1] == "EFF_A", "matching long-press identity cancels EFF_A after on_press(false)")

	-- Re-check the live definition, even after the press handlers were chained.
	for _, flag in ipairs{"hide", "no_display", "internal", "no_remove", "no_player_remove"} do
		zone.on_press(true)
		def[flag] = true
		zone.on_press(false)
		zone.on_long_press()
		def[flag] = nil
		assert(#cancelled_effs == 1, "stale long press ignored after " .. flag)
	end
	zone.on_press(true)
	player.tempeffect_def.EFF_A = {status = "beneficial"}
	zone.on_press(false)
	zone.on_long_press()
	assert(#cancelled_effs == 1, "replacement definition cannot be cancelled by the old gesture")
	player.tempeffect_def.EFF_A = def

	-- Explicit revocation: clearing zone.on_press = nil must clear _m_press_chain so old handlers stop firing
	press_order = {}
	zone.on_press = nil
	uiset:_attachMobileTempEffectZone(player, "EFF_A", def, player.tmp.EFF_A, true)
	assert(#zone._m_press_chain == 0, "clearing zone.on_press = nil must empty _m_press_chain")
	zone.on_press(true, 10, 20, zone, "f1")
	assert(#press_order == 0, "cleared external on_press handlers must not be invoked")
end

-- 15. Mouse:unregisterZone O(1) miss fast path, shadowed same-name removal, and false name parity
do
	local Mouse = require "engine.Mouse"
	local m = Mouse.new()
	local f1 = function() return 1 end
	local f2 = function() return 2 end
	local z1 = m:registerZone(0, 0, 10, 10, f1, nil, "dup")
	local z2 = m:registerZone(0, 0, 10, 10, f2, nil, "dup")
	assert(m:getZone("dup") == z2, "newest same-name zone wins in areas_name")
	-- Removing top zone by function must restore areas_name to remaining z1
	m:unregisterZone(f2)
	assert(m:getZone("dup") == z1, "unregisterZone(fn) must restore shadowed areas_name entry")
	m:unregisterZone("dup")
	assert(m:getZone("dup") == nil and #m.areas == 0, "unregisterZone(name) removes remaining zone")
	-- Repeated missing-name unregisterZone is an O(1) no-op
	m:unregisterZone("nonexistent")
	assert(#m.areas == 0)
	-- Zone registered with name=false is not indexed in areas_name; unregisterZone(false) must still remove it
	m:registerZone(0, 0, 10, 10, f1, nil, false)
	assert(#m.areas == 1)
	m:unregisterZone(false)
	assert(#m.areas == 0, "unregisterZone(false) must still remove zone with name=false")
end

-- 16. LogDisplay mid-slice FreeType throttling, screen dh hit-testing, URL/entity click, and motion non-bypass
do
	package.loaded["engine.ui.Slider"] = package.loaded["engine.ui.Slider"] or { new = function() return { w = 8, display = noop } end }
	package.loaded["engine.Shader"] = package.loaded["engine.Shader"] or { default = {} }
	local saved_tformat, saved_toString = string.tformat, string.toString
	local saved_browserOpenUrl = util.browserOpenUrl
	if not string.tformat then
		function string:tformat(...) return select("#", ...) > 0 and self:format(...) or self end
	end
	if not string.toString then
		function string:toString() return self end
	end
	local LogDisplay = require "engine.LogDisplay"
	local draws = 0
	local fake_time = 1000
	local saved_getTime = core.game.getTime
	local saved_newFont = core.display.newFont
	local saved_game = game
	local saved_isBrowser = util.isBrowser
	local opened_urls = {}
	local mouse_hits = {}
	local fake_entity = { uid = 99, toScreen = noop }
	util.browserOpenUrl = function(u) opened_urls[#opened_urls + 1] = u end
	util.isBrowser = function() return true end
	core.game.getTime = function() return fake_time end
	core.display.newFont = function()
		return {
			lineSkip = function() return 16 end,
			getStyle = function() return "normal" end,
			setStyle = noop,
			draw = function(_, str)
				draws = draws + 1
				local dduids = str:find("ENTITY", 1, true) and { [fake_entity] = { x = 0, w = 16 } } or {}
				return { { _tex = { toScreenFull = noop }, w = 20, h = 16, _tex_w = 32, _tex_h = 16, _dduids = dduids, text = str } }
			end,
		}
	end
	local ld = LogDisplay.new(0, 0, 300, 80, 100)
	ld:onMouse(function(citem, sub_es, button, event)
		mouse_hits[#mouse_hits + 1] = { citem = citem, sub_es = sub_es, button = button, event = event }
	end)
	game = { _tick_time_sliced = true, paused = false, level = {}, player = {} }
	ld("ENTITY line 1")
	ld:toScreen() -- builds dlist AND populates dh on screen (dh = 80 - 16 = 64)
	assert(draws == 1 and ld.dlist and #ld.dlist == 1 and ld.dlist[1].dh == 64, "first toScreen builds and lays out dh")
	-- 20 ms later while still mid-slice: append new line, keep throttled
	fake_time = 1020
	ld("line 2")
	ld:display()
	assert(draws == 1 and ld.changed == true, "mid-slice rebuild throttled within 200ms")
	-- Hovering (motion) on the currently displayed entity line MUST hit the rendered item (dh intact) AND NOT bypass throttling!
	ld:mouseEvent("none", 10, 70, 1, 0, 10, 70, "motion")
	assert(draws == 1 and ld.changed == true, "motion must NOT bypass mid-slice throttling or wipe dh")
	assert(#mouse_hits == 1 and mouse_hits[1].citem == ld.dlist[1] and mouse_hits[1].sub_es[1] == fake_entity,
		"hovering displayed entity line while throttled must still hit rendered dh & entity")
	-- Clicking a displayed URL while throttled with new pending logs must still open the URL
	ld.dlist[1].url = "https://te4.org"
	ld:mouseEvent("left", 10, 70, nil, nil, 10, 70, "button")
	assert(#opened_urls == 1 and opened_urls[1] == "https://te4.org",
		"clicking displayed URL while throttled must hit rendered dh and open URL")
	-- 205 ms later while still mid-slice: live 5 Hz update runs
	fake_time = 1205
	ld("line 3")
	ld:display()
	assert(draws == 3 and ld.changed == false, "mid-slice rebuild refreshes once 200ms elapsed")
	-- Non-sliced non-paused (e.g. realtime module) must NOT be throttled
	fake_time = 1220
	ld("line 4")
	game._tick_time_sliced = nil
	game.paused = false
	ld:display()
	assert(draws == 4 and ld.changed == false and ld.dlist[1].item.text == "line 4",
		"non-sliced non-paused game must rebuild immediately without throttling")
	-- Explicit scrollUp mid-slice also flushes immediately
	game._tick_time_sliced = true
	fake_time = 1230
	ld("line 5")
	ld:scrollUp(1)
	ld:display()
	assert(ld.changed == false, "scrollUp bypasses mid-slice throttle immediately")
	-- Toggling isMobileUI mid-slice inside toScreen() clears _last_build_ms and flushes immediately
	local saved_isMobileUI = util.isMobileUI
	ld.scroll = 0
	fake_time = 1240
	ld("line 6")
	util.isMobileUI = function() return true end
	ld:toScreen()
	assert(ld.changed == false and ld.dlist[1].item.text == "line 6",
		"toScreen() mobile-separator mode change must clear _last_build_ms and flush immediately")
	util.isMobileUI = saved_isMobileUI
	util.isBrowser = saved_isBrowser
	core.game.getTime = saved_getTime
	core.display.newFont = saved_newFont
	util.browserOpenUrl = saved_browserOpenUrl
	string.tformat, string.toString = saved_tformat, saved_toString
	game = saved_game
end

-- 17. Map:hasStaticBlockSightCache (static, fn block_sight, custom check, 1/2-level fn __index without invoking getter, Map:save exclusion)
do
	local Entity = require "engine.Entity"
	local saved_core_map = core.map
	local saved_newCache = core.fov.newCache
	core.map = {
		newMap = function()
			return {
				setObscure = noop, setShown = noop, setupGridLines = noop,
				setDefaultShader = noop, zCallback = noop, setScroll = noop,
				setSeen = noop, setRemember = noop, setLite = noop,
				setImportant = noop, setGrid = noop, cleanSeen = noop,
			}
		end,
	}
	core.fov.newCache = function() return { set = noop, get = function() return false end } end
	local saved_viewport = Map.viewport
	Map.viewport = { width = 128, height = 128, mwidth = 4, mheight = 4 }
	Map.tile_w, Map.tile_h = 32, 32
	local m = Map.new(4, 4)
	m.updateMapDisplay = noop
	m.actor_player = { canSee = function() return true end }
	assert(m:hasStaticBlockSightCache() == true, "fresh static map has static block_sight cache")

	-- Verify Map:save excludes both runtime fields
	local saved_class_save = class.save
	local excluded_seen = nil
	class.save = function(_, excl) excluded_seen = excl; return {} end
	m:save()
	class.save = saved_class_save
	assert(excluded_seen and excluded_seen._dynamic_block_sight_cells
		and excluded_seen._dynamic_block_sight_count and excluded_seen._dynamic_block_sight_ready,
		"Map:save must exclude _dynamic_block_sight_cells, _dynamic_block_sight_count, and _dynamic_block_sight_ready")

	local static_wall = Entity.new{ name = "wall", block_sight = true }
	m(1, 1, Map.TERRAIN, static_wall)
	assert(m:hasStaticBlockSightCache() == true, "boolean block_sight keeps static cache valid")

	local dark_grid = Entity.new{ name = "creeping darkness", block_sight = function() return true end }
	m(2, 2, Map.TERRAIN, dark_grid)
	assert(m:hasStaticBlockSightCache() == false, "function block_sight immediately disables shared sight cache")

	m:remove(2, 2, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true, "removing dynamic block_sight restores static cache")

	local custom_check = Entity.new{ name = "custom" }
	custom_check.check = function() return false end
	m(2, 1, Map.TERRAIN, custom_check)
	assert(m:hasStaticBlockSightCache() == false, "custom Entity.check disables shared sight cache")
	m:remove(2, 1, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true, "removing custom Entity.check restores static cache")

	-- 2-level metatable chain ending in function __index: detected WITHOUT extra getter calls in the detector!
	local getter_keys = {}
	local parent_proto = setmetatable({}, {
		__index = function(_, k)
			getter_keys[#getter_keys + 1] = k
			if k == "check" then return Entity.check end
			return nil
		end,
	})
	local child_ent = setmetatable({}, { __index = parent_proto })
	m(3, 1, Map.TERRAIN, child_ent)
	assert(m:hasStaticBlockSightCache() == false, "2-level function __index disables shared sight cache")
	-- Reset counter and run updateMap directly: only the 3 real checkAllEntities calls
	-- (block_sight/block_esp/block_sense, each reading check + prop = 6) may touch __index,
	-- ZERO extra invocations from our metatable-first detector!
	getter_keys = {}
	m:updateMap(3, 1)
	assert(#getter_keys == 6, "metatable-first detector must invoke 0 extra __index getter calls (got " .. #getter_keys .. ")")
	m:remove(3, 1, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true and m._dynamic_block_sight_count == 0,
		"removing dynamic __index entity restores static cache and count=0")

	-- Protected metatables (__metatable = true / "locked") must fail closed without throwing!
	local locked_bool = setmetatable({ check = Entity.check }, { __metatable = true, __index = function() return nil end })
	m(1, 2, Map.TERRAIN, locked_bool)
	assert(m:hasStaticBlockSightCache() == false and m._dynamic_block_sight_count == 1,
		"__metatable=true must fail closed without error")
	local locked_str = setmetatable({ check = Entity.check }, { __metatable = "locked" })
	m(2, 2, Map.TERRAIN, locked_str)
	assert(m:hasStaticBlockSightCache() == false and m._dynamic_block_sight_count == 2,
		"__metatable='locked' must fail closed and increment count to 2")
	m:remove(1, 2, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == false and m._dynamic_block_sight_count == 1,
		"removing 1 of 2 dynamic cells decrements count to 1")
	m:remove(2, 2, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true and m._dynamic_block_sight_count == 0,
		"removing last dynamic cell restores count=0 and static cache")

	-- >16-hop prototype chain with dynamic getter at hop 18 must fail closed with 0 extra getter calls!
	local deep_getter_calls = 0
	local deep_node = setmetatable({}, {
		__index = function(_, k)
			deep_getter_calls = deep_getter_calls + 1
			if k == "check" then return Entity.check end
			return nil
		end,
	})
	for _ = 1, 18 do
		deep_node = setmetatable({}, { __index = deep_node })
	end
	m(3, 2, Map.TERRAIN, deep_node)
	assert(m:hasStaticBlockSightCache() == false and m._dynamic_block_sight_count == 1,
		">16-hop prototype chain must fail closed")
	deep_getter_calls = 0
	m:updateMap(3, 2)
	assert(deep_getter_calls == 6,
		">16-hop fail-closed detector must invoke 0 extra getter calls (got " .. deep_getter_calls .. ")")
	m:remove(3, 2, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true and m._dynamic_block_sight_count == 0)

	-- Cyclic 2-table prototype chain must fail closed without infinite loop
	local cyc_a, cyc_b = { check = Entity.check, block_sight = false, block_esp = false, block_sense = false, __position_aware = false }, {}
	setmetatable(cyc_a, { __index = cyc_b })
	setmetatable(cyc_b, { __index = cyc_a })
	m(0, 2, Map.TERRAIN, cyc_a)
	assert(m:hasStaticBlockSightCache() == false and m._dynamic_block_sight_count == 1,
		"cyclic prototype chain must fail closed")
	m:remove(0, 2, Map.TERRAIN)
	assert(m:hasStaticBlockSightCache() == true and m._dynamic_block_sight_count == 0)

	local orig_update = m.updateMap
	m.updateMap = function(self, x, y) return orig_update(self, x, y) end
	assert(m:hasStaticBlockSightCache() == false, "overridden Map.updateMap disables shared sight cache")
	Map.viewport = saved_viewport
	core.map = saved_core_map
	core.fov.newCache = saved_newCache
end

-- 18. Mobile:_attachMobilePartyLongPressZones reuses per-zone closure across frames
do
	local f = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s = assert(src:find("local function runMobilePartyLongPress", 1, true))
	local e = assert(src:find("\n-- Portrait closures are rebuilt", s, true))
	local chunk = assert(loadstring(src:sub(s, e - 1), "Mobile_party_long_press_test"))
	local zone_store = {}
	local actor_a = { uid = 42, name = "Skeleton", dead = false }
	local env = setmetatable({
		_M = {},
		findNamedMouseZone = function(_, name) return zone_store[name] end,
		mobileLabel = function(en) return en end,
		game = { mouse = {}, party = { m_list = { actor_a }, members = { [actor_a] = { orders = true } } } },
		util = { haptic = noop },
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()
	local zone = {}
	zone_store["party42"] = zone
	local ui = setmetatable({ party = { [actor_a] = { actor_a, "party42" } } }, { __index = env._M })
	ui:_attachMobilePartyLongPressZones()
	local first_cb = zone.on_long_press
	assert(type(first_cb) == "function", "party long-press callback attached")
	ui:_attachMobilePartyLongPressZones()
	assert(zone.on_long_press == first_cb, "party long-press closure must be reused across frames without reallocation")
end

-- 19. GameEnergyBased shares frame tick start across burst ticks without double-spending budget
do
	local stub_game_cls = { init = noop, loaded = noop, tick = noop }
	package.loaded["engine.Game"] = package.loaded["engine.Game"] or stub_game_cls
	engine.Game = engine.Game or stub_game_cls
	local GameEnergyBased = require "engine.GameEnergyBased"
	local saved_getTime = core.game.getTime
	local saved_isBrowser = util.isBrowser
	local saved_config = config
	local clock_ms = 100
	core.game.getTime = function() return clock_ms end
	util.isBrowser = function() return true end
	config = { settings = { display_fps = 60 } }

	local g = GameEnergyBased.new(nil, 1000, 100)
	g.onTurn = noop
	local acted_log = {}
	local function mkActor(uid, cost_ms)
		return {
			uid = uid,
			energy = { value = 1000, mod = 1 },
			act = function(self)
				acted_log[#acted_log + 1] = uid
				clock_ms = clock_ms + cost_ms
				self.energy.value = 0
			end,
		}
	end
	local a1, a2, a3 = mkActor(1, 4), mkActor(2, 3), mkActor(3, 3)
	g.level = { e_array = { a1, a2, a3 }, sublevels = {} }

	-- Arm display frame gen (simulating real Game:display() running per frame)
	g._display_frame_gen = 1
	g._frame_tick_start_ms = nil
	-- Tick 1 completes in 4 ms (a1 acts, a2/a3 have 0 energy)
	a2.energy.value = 0; a3.energy.value = 0
	g:tick()
	assert(not g._tick_time_sliced and g._frame_tick_start_ms == 100,
		"non-yielding first tick keeps frame tick start timestamp")
	-- Burst tick 2 starts at 104 ms with a2 & a3 ready (3 ms each).
	-- Because 4 ms was already spent in this frame, after a2 acts (elapsed=7ms >= 6ms),
	-- tick 2 must yield BEFORE a3 instead of spending another full 6 ms!
	a2.energy.value = 1000; a3.energy.value = 1000
	g:tick()
	assert(g._tick_time_sliced == true and g._frame_tick_start_ms == nil,
		"second tick in same frame shares 6ms budget and yields cleanly, clearing frame start")
	assert(#acted_log == 2 and acted_log[1] == 1 and acted_log[2] == 2,
		"burst tick 2 must yield after a2 instead of running a3")

	-- Cross-rAF non-burst tick (e.g. 120/144/240 Hz screen or 30 FPS skipping Game:display()):
	-- when gap after previous tick end exceeds 2 ms, next rAF MUST start a fresh frame budget
	-- instead of inheriting stale _frame_tick_start_ms and prematurely yielding after 1 actor!
	g:clearTickTimeSlice(true)
	acted_log = {}
	clock_ms = 200
	a1 = mkActor(1, 4); a2 = mkActor(2, 3); a3 = mkActor(3, 2)
	g.level = { e_array = { a1, a2, a3 }, sublevels = {} }
	a2.energy.value = 0; a3.energy.value = 0
	g:tick() -- rAF N: takes 4 ms (200 -> 204), Game:display() skipped on 120 Hz screen
	assert(not g._tick_time_sliced and g._frame_tick_start_ms == 200 and g._frame_tick_end_ms == 204,
		"rAF N records both start and end timestamps")
	-- 8 ms later (rAF N+1 at 120 Hz, clock_ms = 212, gap = 8 > 2 ms), a2(3ms) + a3(2ms) = 5ms < 6ms budget
	clock_ms = 212
	a2.energy.value = 1000; a3.energy.value = 1000
	g:tick()
	assert(not g._tick_time_sliced and #acted_log == 3 and acted_log[2] == 2 and acted_log[3] == 3,
		"new rAF after skipped display (>2ms gap) must get a fresh 6ms budget instead of prematurely yielding")

	-- Verify the adaptive 60 FPS budget for normal turns stays in [6, 9].
	g._display_ema_ms = nil
	assert(g:getMobileTickSliceBudgetMs() == 6, "default browser 60 FPS budget without EMA stays 6ms")
	g._display_ema_ms = 2.0
	assert(g:getMobileTickSliceBudgetMs() == 9, "fast desktop/Safari display (~2ms) gets 9ms tick budget")
	g._display_ema_ms = 3.6
	assert(g:getMobileTickSliceBudgetMs() == 7, "normal turn budget rounds after subtracting display cost")
	g._display_ema_ms = 5.0
	assert(g:getMobileTickSliceBudgetMs() == 6, "mobile ~5ms display stays at 6ms tick budget")
	g._display_ema_ms = 7.0
	assert(g:getMobileTickSliceBudgetMs() == 6, "a busy display must still allow a 6ms combat slice")
	g._display_ema_ms = 12.0
	assert(g:getMobileTickSliceBudgetMs() == 6, "heavy display cost must not starve actor updates")

	core.game.getTime = saved_getTime
	util.isBrowser = saved_isBrowser
	config = saved_config
end

-- 20. HotkeysIconsDisplay skips redundant rebuilds during _tick_time_sliced and flushes after
do
	colors.WHITE = colors.WHITE or { r = 255, g = 255, b = 255 }
	colors.ANTIQUE_WHITE = colors.ANTIQUE_WHITE or { r = 250, g = 235, b = 215 }
	local HotkeysIconsDisplay = require "engine.HotkeysIconsDisplay"
	local saved_game = game
	local pre_calls = 0
	local hd = setmetatable({
		actor = {
			changed = true,
			hotkey_page = 1,
			hotkey = { [1] = { "talent", "T_TEST" } },
			getTalentFromId = function() return { id = "T_TEST", display_entity = {} } end,
			isTalentCoolingDown = function() return false end,
			isTalentActive = function() return false end,
			preUseTalent = function() pre_calls = pre_calls + 1; return true end,
		},
		frames = { w = 40, h = 40, fx = 4, fy = 4 },
		bgcolor = { 0, 0, 0 },
		surface = { erase = noop, merge = noop },
		max_cols = 6, max_rows = 2,
		font = { setStyle = noop, size = function() return 8, 10 end, draw = function() return { { _tex = {}, w = 8, h = 10, _tex_w = 8, _tex_h = 10 } } end },
		fontbig = { setStyle = noop, size = function() return 8, 10 end, draw = function() return { { _tex = {}, w = 8, h = 10, _tex_w = 8, _tex_h = 10 } } end },
	}, { __index = HotkeysIconsDisplay })
	game = { _tick_time_sliced = nil, key = { findBoundKeys = function() return nil end, formatKeyString = function() return "" end } }
	hd:display()
	assert(pre_calls == 1 and #hd.items > 0, "initial hotkeys build runs normally")
	game._tick_time_sliced = true
	hd:display()
	assert(pre_calls == 1, "mid-slice hotkeys build skipped while same actor/page/offset")
	-- Switching page mid-slice MUST rebuild immediately!
	hd.actor.hotkey_page = 2
	hd.actor.hotkey[13] = { "talent", "T_TEST" }
	hd:display()
	assert(pre_calls == 2, "switching hotkey_page mid-slice must rebuild immediately")
	-- Calling resize() mid-slice MUST invalidate cached layout and rebuild immediately!
	local saved_newSurface = core.display.newSurface
	core.display.newSurface = function() return { erase = noop, merge = noop, glTexture = function() return {}, 64, 64 end } end
	hd:resize(0, 0, 240, 80)
	core.display.newSurface = saved_newSurface
	hd:display()
	assert(pre_calls == 3, "HotkeysIconsDisplay:resize() mid-slice must invalidate cache and rebuild immediately")
	-- Changing orient mid-slice MUST also rebuild immediately!
	hd.orient = "right"
	hd:display()
	assert(pre_calls == 4, "changing HotkeysIconsDisplay.orient mid-slice must rebuild immediately")
	game._tick_time_sliced = nil
	hd:display()
	assert(pre_calls == 5, "hotkeys rebuilds immediately once slice finishes while actor.changed is true")
	game = saved_game
end

-- 21. UI:drawFrameBatch produces exact same textured slices as UI:drawFrame, and falls back when w/h omitted
do
	local draws = {}
	local function mkSlice(id, w, h)
		return {
			w = w, h = h, tw = 16, th = 16,
			t = {
				toScreenPrecise = function(_, x, y, dw, dh, u1, u2, v1, v2, r, g, b, a)
					draws[#draws + 1] = string.format("%s:%.0f,%.0f,%.0f,%.0f,%.2f", id, x, y, dw, dh, a)
				end,
			},
		}
	end
	local frame = {
		b7 = mkSlice("b7", 4, 4), b8 = mkSlice("b8", 4, 4), b9 = mkSlice("b9", 4, 4),
		b4 = mkSlice("b4", 4, 4), b5 = mkSlice("b5", 4, 4), b6 = mkSlice("b6", 4, 4),
		b1 = mkSlice("b1", 4, 4), b2 = mkSlice("b2", 4, 4), b3 = mkSlice("b3", 4, 4),
		w = 40, h = 40,
	}
	local specs = {
		{ x = 10, y = 20, w = 40, h = 40, r = 1, g = 1, b = 1, a = 0.5 },
		{ x = 60, y = 20, w = 40, h = 40, r = 1, g = 1, b = 1, a = 0.8 },
	}
	Base:drawFrameBatch(frame, specs, 2)
	assert(#draws == 18, "2 nine-slice frames emit 18 slice draws")
	assert(draws[1]:sub(1, 2) == "b7" and draws[2]:sub(1, 2) == "b7",
		"batch emits all b7 slices contiguously for GPU texture batching")
	local single = {}
	local batched_set = {}
	for i = 1, #draws do batched_set[draws[i]] = (batched_set[draws[i]] or 0) + 1 end
	draws = single
	Base:drawFrame(frame, 10, 20, 1, 1, 1, 0.5, 40, 40)
	Base:drawFrame(frame, 60, 20, 1, 1, 1, 0.8, 40, 40)
	assert(#single == 18)
	for i = 1, #single do
		assert(batched_set[single[i]] and batched_set[single[i]] > 0, "missing slice in batch: " .. single[i])
		batched_set[single[i]] = batched_set[single[i]] - 1
	end
	-- Omitting w/h in second spec must fall back to sequential drawFrame so f.w/f.h propagation matches
	draws = {}
	frame.w, frame.h = 40, 40
	Base:drawFrameBatch(frame, {
		{ x = 0, y = 0, w = 50, h = 60, r = 1, g = 1, b = 1, a = 1 },
		{ x = 80, y = 0, r = 1, g = 1, b = 1, a = 1 },
	}, 2)
	assert(frame.w == 50 and frame.h == 60 and draws[1]:sub(1, 2) == "b7" and draws[2]:sub(1, 2) == "b8",
		"omitted w/h must fall back to sequential drawFrame")
end

-- 22. Mobile getSmartMapAlertState HUD slice cache MUST NOT bypass tap-to-confirm in handleMobileMapTap (P1-2)
do
	local f = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s1 = assert(src:find("--- Compute smart map-tap alert state", 1, true))
	local e1 = assert(src:find("\nfunction _M:openTownStoresDialog(", s1, true))
	local s2 = assert(src:find("function _M:handleMobileMapTap(", e1, true))
	local e2 = assert(src:find("\nfunction _M:onPlaymapPinch(", s2, true))
	local chunk = assert(loadstring(src:sub(s1, e1 - 1) .. "\n" .. src:sub(s2, e2 - 1), "Mobile_smart_alert_test"))
	local spot_calls = 0
	local hostiles_now = {}
	local player = {
		x = 5, y = 5, life = 100, max_life = 100, dead = false,
		spotHostiles = function() spot_calls = spot_calls + 1; return hostiles_now end,
	}
	local level = {
		map = {
			w = 10, h = 10,
			getMouseTile = function(_, mx, my) return mx, my end,
			seens = function() return true end,
		},
	}
	local env = setmetatable({
		_M = {
			computePlayerLifeBarMetrics = function() return { shield = 0 } end,
			getMapTapMode = function() return "smart" end,
		},
		mobileLabel = function(en) return en end,
		game = { turn = 10, player = player, level = level, _tick_time_sliced = nil, log = noop },
		util = { isMobileUI = function() return true end },
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()
	local ui = setmetatable({
		isTargeting = function() return false end,
		_classifyMapTapTile = function() return "walk" end,
		clearMapTapPreview = function(self) self._map_tap_preview = nil end,
		_isMapTapPreviewValid = function() return false end,
	}, { __index = env._M })

	-- Turn 10: calm, no hostiles -> normal tap passes through (returns false)
	local a1 = ui:getSmartMapAlertState(player, level, true)
	assert(a1 == false and spot_calls == 1, "initial calm turn checks spotHostiles once")
	assert(ui:handleMobileMapTap(6, 5) == false, "calm non-sliced smart tap passes through immediately")

	-- Turn 11 mid-slice: hostile appears, player hasn't taken damage yet
	env.game.turn = 11
	env.game._tick_time_sliced = true
	hostiles_now = { { entity = { name = "orc" } } }

	-- HUD draw (allow_slice_cache=true) reuses cached state without scanning mid-slice
	local hud_a = ui:getSmartMapAlertState(player, level, true)
	assert(hud_a == false and spot_calls == 1, "HUD draw skips mid-slice spotHostiles")

	-- Real map tap during slice MUST conservatively arm preview (return true) and NOT let tap slip through!
	local consumed = ui:handleMobileMapTap(6, 5)
	assert(consumed == true and ui._map_tap_preview and ui._map_tap_preview.x == 6 and spot_calls == 1,
		"real smart-mode tap during _tick_time_sliced must conservatively arm tap-to-confirm without mid-slice RNG")

	-- Direct non-HUD call (allow_slice_cache=false) must immediately detect the hostile!
	local live_a = ui:getSmartMapAlertState(player, level, false)
	assert(live_a == true and spot_calls == 2, "non-HUD getSmartMapAlertState refreshes spotHostiles immediately")
end

-- 23. Minimalist:displayParty preserves exact A -> B -> C draw order when any slot has custom entry[3] (P2-5)
do
	local f = assert(io.open("game/modules/tome/class/uiset/Minimalist.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s = assert(src:find("function _M:displayParty(", 1, true))
	local e = assert(src:find("\nfunction _M:displayPlayer(", s, true))
	local chunk = assert(loadstring(src:sub(s, e - 1), "Minimalist_party_order_test"))
	local order = {}
	local aA = { uid = 1, name = "A", life = 10, max_life = 10, level = 1, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0, getName = function() return "A" end, toScreen = function() order[#order + 1] = "A" end }
	local aB = { uid = 2, name = "B", life = 10, max_life = 10, level = 1, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0, getName = function() return "B" end, toScreen = function() order[#order + 1] = "B_stock" end }
	local aC = { uid = 3, name = "C", life = 10, max_life = 10, level = 1, unused_stats = 0, unused_talents = 0, unused_generics = 0, unused_talents_types = 0, getName = function() return "C" end, toScreen = function() order[#order + 1] = "C" end }
	local fake_tex = { toScreenFull = noop }
	local p_art = { fake_tex, 40, 40, 1, 1, 40, 40 }
	local env = setmetatable({
		_M = {},
		portrait = p_art, portrait_unsel = p_art, portrait_lev = p_art, portrait_unsel_lev = p_art,
		move_handle = p_art, life_sha = {}, life_c = { 1, 0, 0 },
		core = { display = { drawQuad = noop, glScissor = noop } },
		game = {
			w = 800, h = 600, level = {}, player = aA,
			mouse = { updateZone = function() return true end, unregisterZone = noop, registerZone = noop },
			party = {
				m_list = { aA, aB, aC },
				members = { [aA] = { title = "P" }, [aB] = { title = "M" }, [aC] = { title = "M" } },
				hasMember = function() return true end,
			},
		},
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()
	local ui = setmetatable({
		locked = true, sizes = {}, party = {}, places = { party = { scale = 1, x = 0, y = 0 } },
		partyOrientStep = function(_, _, _, _, x, y, w) return x + w, y end,
		computePadding = noop,
	}, { __index = env._M })
	-- First frame populates stock entries and draws batched A -> B_stock -> C
	ui:displayParty(1, 0, 0)
	assert(table.concat(order, ">") == "A>B_stock>C", "all-stock batched draw visits A, B, C")
	-- Addon replaces B's draw closure -> entire party must fall back to exact sequential A -> B_custom -> C order!
	ui.party[aB][3] = function() order[#order + 1] = "B_custom" end
	order = {}
	ui:displayParty(1, 0, 0)
	assert(table.concat(order, ">") == "A>B_custom>C",
		"mixed custom party slot must preserve exact A -> B_custom -> C draw order (got " .. table.concat(order, ">") .. ")")
end

-- 24. Mobile temp effect 250-turn lifecycle: zero base closure accumulation, GC release, and addon wrapper preservation
do
	local Mouse = require "engine.Mouse"
	local f = assert(io.open("game/modules/tome/class/uiset/Mobile.lua", "rb"))
	local src = f:read("*a")
	f:close()
	local s1 = assert(src:find("local function statusDetailWidth", 1, true))
	local e1 = assert(src:find("\nfunction _M:openMobileSustainDetailDialog(", s1, true))
	local s2 = assert(src:find("function _M:_drawCachedEffect(", e1, true))
	local e2 = assert(src:find("\n-- Both effect layouts use the same transform", s2, true))
	local chunk = assert(loadstring(src:sub(s1, e1 - 1) .. "\n" .. src:sub(s2, e2 - 1), "Mobile_tbuff_lifecycle_test"))

	local real_mouse = Mouse.new()
	local call_log = {}
	local weak_base_refs = setmetatable({}, { __mode = "v" })
	local env = setmetatable({
		_M = {},
		findNamedMouseZone = function(m, name) return m and m.getZone and m:getZone(name) or nil end,
		mobileLabel = function(en) return en end,
		game = { mouse = real_mouse, player = nil, w = 800 },
		util = { haptic = noop },
		Minimalist = {
			handleEffect = function(self, player, eff_id, e, p, x, y, hs, bx, by, is_first, scale, allow_remove)
				local charges = e.charges and tostring(e.charges(player, p)) or "0"
				local key = eff_id .. ":" .. ((p.dur or 0) + 1) .. ":" .. charges
				local turn_tag = "base_" .. tostring(p.dur) .. "_" .. charges
				local desc_fct = function()
					call_log[#call_log + 1] = turn_tag
					return turn_tag
				end
				self.tbuff[key] = { eff_id, "tbuff" .. eff_id, noop, desc_fct }
				if not real_mouse:updateZone("tbuff" .. eff_id, bx + x * scale, by + y * scale, hs, hs, desc_fct, scale) then
					real_mouse:unregisterZone("tbuff" .. eff_id)
					real_mouse:registerZone(bx + x * scale, by + y * scale, hs, hs, desc_fct, nil, "tbuff" .. eff_id, true, scale)
				end
			end,
		},
	}, { __index = _G })
	setfenv(chunk, env)
	chunk()

	local p = { dur = 250, stacks = 1 }
	local e = { status = "beneficial", decrease = 1, charges = function(_, ep) return ep.stacks end }
	local player = { dead = false, tmp = { EFF_LONG = p }, tempeffect_def = { EFF_LONG = e },
		hasEffect = function(self, id) return self.tmp[id] ~= nil end }
	env.game.player = player
	local uiset = setmetatable({
		tbuff = {},
		_floating_tbuff_keys = {},
		_buff_labels = { normal = {}, small = {}, medium = {} },
		_buffLabelFont = function(_, fnt) return fnt end,
		_formatTempEffectDetail = function(_, _, eid) return eid, eid, eid end,
		_confirmCancelTempEffect = noop,
	}, { __index = env._M })

	-- Turn 1: draw & attach, capture weak ref to Turn 1 desc_fct
	local ent = { id = "EFF_LONG", e = e, p = p }
	local bf1 = uiset:_drawCachedEffect(player, ent, 0, 0, 40, 0, 0, 1, true)
	uiset:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, true, bf1)
	local z = real_mouse:getZone("tbuffEFF_LONG")
	assert(z and #z._m_fct_chain == 0 and z._m_base_fct == bf1, "turn 1 puts base desc_fct in _m_base_fct, not _m_fct_chain")
	weak_base_refs[1] = bf1
	bf1 = nil

	-- Add 2 external addon wrappers (addonA, addonB) wrapping z._m_wrapped_fct
	local wrapped = z.fct
	z.fct = function(...) call_log[#call_log + 1] = "addonA"; return wrapped(...) end
	uiset:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, true)
	z.fct = function(...) call_log[#call_log + 1] = "addonB"; return wrapped(...) end
	uiset:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, true)
	assert(#z._m_fct_chain == 2, "2 external addon wrappers stored in _m_fct_chain")

	-- Simulate 250 turns of duration & charges changes through real _drawCachedEffect + _attachMobileTempEffectZone
	for turn = 2, 250 do
		p.dur = 251 - turn
		p.stacks = turn
		local bf = uiset:_drawCachedEffect(player, ent, 0, 0, 40, 0, 0, 1, true)
		uiset:_attachMobileTempEffectZone(player, ent.id, ent.e, ent.p, true, bf)
	end
	assert(#z._m_fct_chain == 2,
		"250 turns of dur/charges churn must NOT grow _m_fct_chain (got " .. #z._m_fct_chain .. ")")

	-- Hover on Turn 250: addonB -> addonA -> base_1_250 (addons NEVER shadowed by turn 2..250 base closures!)
	call_log = {}
	local ret = z.fct("none", 1, 1, nil, nil, 1, 1, "move")
	assert(table.concat(call_log, ">") == "addonB>addonA>base_1_250" and ret == "base_1_250",
		"turn 250 must invoke addonB -> addonA -> latest base (got " .. table.concat(call_log, ">") .. ")")

	-- Old Turn 1 base closure must have zero remaining strong references and be GC-collectible!
	collectgarbage("collect")
	collectgarbage("collect")
	assert(weak_base_refs[1] == nil, "turn 1 base desc_fct closure must be garbage-collected after replacement")

	-- Also test Mobile:handleEffect direct path over 50 turns without addons
	p.dur = 50; p.stacks = 1
	real_mouse:unregisterZone("tbuffEFF_LONG")
	uiset.tbuff = {}
	for turn = 1, 50 do
		p.dur = 51 - turn
		uiset:handleEffect(player, "EFF_LONG", e, p, 0, 0, 40, 0, 0, false, 1, true)
	end
	local z2 = real_mouse:getZone("tbuffEFF_LONG")
	assert(z2 and #z2._m_fct_chain == 0, "handleEffect direct path over 50 turns keeps _m_fct_chain empty")
	call_log = {}
	z2.fct("none", 1, 1, nil, nil, 1, 1, "move")
	assert(table.concat(call_log, ">") == "base_1_1", "handleEffect invokes latest turn 50 base closure")
end

print("PASS web/tests/perf_fastpaths_test.lua")
