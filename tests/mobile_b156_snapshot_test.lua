-- Production-class regression suite for B156: skip only the verified current
-- runtime Level.entities_list edge in Android Infinite Dungeon game snapshots.
-- Pass "browser" to exercise the Web save path without Android checkpoints.
local browser = ... == "browser"
local function noop() end
local function chunk(path, virtual)
	local f = assert(io.open(path, "r"))
	local src = f:read("*a")
	f:close()
	return assert(loadstring(src, "@" .. virtual)), src
end

table.insert(package.loaders, 2, function(name)
	if name:match("^engine%.") then
		local path = "/" .. name:gsub("%.", "/") .. ".lua"
		return (chunk("game/engines/default" .. path, path))
	end
end)

local pattern = {}
local function pat() return setmetatable({}, pattern) end
pattern.__add, pattern.__mul, pattern.__pow = pat, pat, pat
package.loaded.lpeg = setmetatable({}, {__index = function() return pat end})

local function makeUserdata(methods)
	local proxy = newproxy(true)
	getmetatable(proxy).__index = methods
	return proxy
end
local cmapMethods = setmetatable({}, {__index = function() return noop end})
local fovCacheMethods = {get = noop, set = noop}
local function surface()
	return setmetatable({
		getSize = function() return 16, 16 end,
		glTexture = function() return {}, 16, 16 end,
	}, {__index = {}})
end

core = {
	game = {getTime = function() return 50 end, resetLocale = noop, requestNextTick = noop, set_current_game = noop},
	mouse = {get = function() return 0, 0 end},
	fov = {
		newCache = function() return makeUserdata(fovCacheMethods) end,
		distance = function() return 10 end,
	},
	map = {
		newMap = function() return makeUserdata(cmapMethods) end,
		newObject = function() return makeUserdata(cmapMethods) end,
	},
	display = {
		newSurface = surface,
		newFont = surface,
		getModesList = function() return {} end,
		forceRedraw = noop,
		size = function() return 800, 600, false, false, 800, 600, 800, 600 end,
		setMouseCursor = noop,
		setGamma = noop,
		newFBO = noop,
		loadImage = noop,
		drawStringBlendedNewSurface = surface,
	},
	particles = {defineFramebuffer = noop},
	shader = {active = function() return true end, allow = function() return false end},
	wait = {manualTick = noop, enableManualTick = noop, disable = noop},
	serial = {checkFormat = function() return true end},
}

chunk("game/thirdparty/config.lua", "/config.lua")()
assert(config.loadString("background_saves=true; gamma_correction=100; tome.upload_charsheet=false; tome.gfx={tiles='shockbolt',size='32x32'}"))
assert(type(getmetatable(config.settings).__index) == "function" and type(getmetatable(config.settings.tome).__index) == "function")

rng, engine, mod, fs, __uids, resolvers = {}, {}, {class = {}}, {}, {}, {}
colors = {hex1alpha = function() return {1, 1, 1, 1} end}
_t = function(s) return s end
_getFlagI18N = noop
require "engine.utils"
string.tformat = string.format

local android = not browser
local browserCommits = 0
if browser then
	-- The optional host module exercises the same C copier as Emscripten.
	core.browser = arg[2] and assert(package.loadlib(arg[2], "luaopen_snap"))() or {}
	core.game.getPlatform = function() return "Emscripten" end
	core.serial.saveState = function(active)
		if not active then browserCommits = browserCommits + 1 end
	end
	core.serial.saveFailed = function() error("Unexpected browser save failure") end
end
util.isAndroid = function() return android end
util.isMobileUI = util.isAndroid
util.isMobileOffline = util.isAndroid
util.steamCanCloud = function() return false end

local function waiter() return {done = noop} end
package.loaded["engine.ui.Dialog"] = {simpleWaiter = waiter, simpleWaiterTip = waiter, simplePopup = noop}
package.loaded["engine.Tiles"] = {
	prefix = "/data/gfx/shockbolt/",
	new = function() return {get = noop, checkTiles = noop, repo = {}} end,
}
package.loaded["engine.Astar"] = {}
package.loaded["engine.Particles"] = {}
package.loaded["engine.Faction"] = {}
package.loaded["engine.DamageType"] = {}
package.loaded["engine.Mouse"] = {new = function() return {setCurrent = noop, reset = noop, registerZone = noop} end}
package.loaded["engine.DebugConsole"] = {}
package.loaded["engine.KeyBind"] = {new = function() return {setCurrent = noop, setupRebootKeys = noop} end}
package.loaded.tween = {}

require "engine.class"
if browser and arg[2] then
	local name, copier = debug.getupvalue(class.cloneForSave, 1)
	assert(name == "browserClone" and type(copier) == "function")
end
local Shader = require "engine.Shader"
local Savefile = require "engine.Savefile"
local Pipe = require "engine.SavefilePipe"
local Entity = require "engine.Entity"
Entity.getMapStackMO = noop
Entity.canSee = function() return true end
Entity.getEntityKind = function() return "entity" end
local Map = require "engine.Map"
local Level = require "engine.Level"
local Zone = require "engine.Zone"
require "engine.GameTurnBased"

Map.viewport = {width = 128, height = 128, mwidth = 4, mheight = 4}
Map.tile_w, Map.tile_h = 32, 32
Map.tiles = {nicer_tiles = true, repo = {}}

engine.Key = {current = {}}
engine.KeyBind = package.loaded["engine.KeyBind"]
engine.Mouse = package.loaded["engine.Mouse"]
engine.interface = {}
engine.interface.GameMusic = {init = noop, loaded = noop}
engine.interface.GameSound = {init = noop, loaded = noop}
engine.interface.GameTargeting = {init = noop}
engine.interface.PlayerHotkeys = {quickhotkeys = {}, updateQuickHotkeys = noop}

local function tome(name)
	local f, src = chunk("game/modules/tome/class/" .. name .. ".lua", "/mod/class/" .. name .. ".lua")
	for dep in src:gmatch('require "([^"]+)"') do
		package.loaded[dep] = package.loaded[dep] or {}
	end
	local key = "mod.class." .. name
	package.loaded[key] = f(key) or package.loaded[key]
	return assert(package.loaded[key])
end

local Tome = tome("Zone")
local Party = tome("Party")
tome("MobileCheckpoint")
local Game = tome("Game")
Game.__mod_info = {short_name = "tome", version = {1, 7, 6}, addons = {}}

for _, cls_name in ipairs{"NPC", "Grid", "Object", "Trap"} do
	package.loaded["mod.class." .. cls_name] = Entity
end
package.loaded["mod.class.uiset.Mobile"] = {
	new = function()
		return {
			getMapSize = function() return 0, 0, 128, 128 end,
			setupMinimap = noop,
		}
	end,
}
package.loaded["mod.class.uiset.Minimalist"] = package.loaded["mod.class.uiset.Mobile"]
Tome.npc_class, Tome.grid_class, Tome.object_class, Tome.trap_class = Entity, Entity, Entity, Entity

local base = "/data/zones/infinite-dungeon/"
local ego_files = {
	["/data/general/objects/egos/weapon.lua"] = [[
newEntity{name="flaming", prefix=true, rarity=2, level_range={1, 50}, ego_bonus=5}
newEntity{name="icy", prefix=true, rarity=3, level_range={1, 50}, ego_bonus=7}
newEntity{name="of accuracy", suffix=true, rarity=2, level_range={1, 50}, ego_acc=10}
]],
	["/data/general/npcs/egos/addon.lua"] = [[
newEntity{name="hardened", addon=true, rarity=2, level_range={1, 50}, max_life=20}
newEntity{name="swift", addon=true, rarity=3, level_range={1, 50}, global_speed_add=0.1}
]],
}
local lists = {npc_list = "npcs", grid_list = "grids", object_list = "objects", trap_list = "traps"}
local cultists_vpath = "/data/general/events/cultists.lua"
local cultists_vfs_present = true

local archives, mounted = {}, nil
fs.exists = function(path)
	if path == cultists_vpath then return cultists_vfs_present end
	if ego_files[path] then return true end
	return path:sub(1, #base) == base and path ~= base .. "events.lua"
end
fs.list = function() return {} end
fs.mkdir = noop
fs.getWritePath = noop
fs.setWritePath = noop
fs.getRealPath = function(path)
	if archives[path] then return path end
end
fs.mount = function(path)
	mounted = assert(archives[path], "missing archive " .. tostring(path))
end
fs.umount = function()
	mounted = nil
end
fs.open = function(path, mode)
	if mode == "r" then
		local member = mounted and path:match("^/tmp/loadsave/(.+)$")
		local data = member and mounted[member]
		if data then
			return {
				read = function()
					local s = data
					data = nil
					return s
				end,
				close = noop,
			}
		end
		return nil
	end
	return {write = noop, close = noop}
end

function loadfile(path)
	if path == "/mod/class/NicerTilesOverlays.lua" then
		return (chunk("game/modules/tome/class/NicerTilesOverlays.lua", path))
	end
	if path == base .. "zone.lua" or path == cultists_vpath then
		return (chunk("game/modules/tome" .. path, path))
	end
	if ego_files[path] then
		return assert(loadstring(ego_files[path], "@" .. path))
	end
	assert(fs.exists(path), path)
	if path == base .. "objects.lua" then
		return loadstring([[
newEntity{name="iron longsword", define_as="BASE", rarity=2, level_range={1, 50}, egos="/data/general/objects/egos/weapon.lua", egos_chance={prefix=50, suffix=50}}
]], "@" .. path)
	elseif path == base .. "npcs.lua" then
		return loadstring([[
newEntity{name="dungeon troll", define_as="BASE", rarity=2, level_range={1, 50}, addons="/data/general/npcs/egos/addon.lua"}
]], "@" .. path)
	elseif path == base .. "traps.lua" then
		return loadstring([[
newEntity{name="bear trap", define_as="BASE", rarity=3, level_range={1, 50}}
]], "@" .. path)
	end
	return loadstring('newEntity{name="stone floor", define_as="BASE", nice_tiler={method="replace"}}', "@" .. path)
end
local NicerTiles = tome("NicerTiles")

-- Mirror serial.c toZip semantics: emit __CLASSNAME first, enforce allow/deny/
-- disallow2 on root fields, queue child class objects via raw __CLASSNAME, and
-- enforce plain-table cycle/depth<=128 limits while writing loadable chunks.
local records = {}
function core.serial.new(zip, name, add, allow, deny, extra)
	local stack = {}
	local function encode(value, depth)
		local vt = type(value)
		if vt == "boolean" or vt == "number" then return tostring(value) end
		if vt == "string" then return string.format("%q", value) end
		if vt == "function" then return ("loadstring(%q)"):format(string.dump(value)) end
		if vt ~= "table" then return "nil" end
		if rawget(value, "__CLASSNAME") ~= nil then
			local id = name(value)
			add(value)
			return ("loadObject(%q)"):format(id)
		end
		assert(depth < 128, "plain table exceeded TE4_SERIAL_MAX_TABLE_DEPTH")
		assert(not stack[value], "cyclic plain table in save payload")
		stack[value] = true
		local parts = {}
		for k, v in next, value do
			local kt, et = type(k), type(v)
			if (kt == "boolean" or kt == "number" or kt == "string" or kt == "function" or kt == "table")
				and (et == "boolean" or et == "number" or et == "string" or et == "function" or et == "table") then
				parts[#parts + 1] = "[" .. encode(k, depth + 1) .. "]=" .. encode(v, depth + 1)
			end
		end
		stack[value] = nil
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return {
		toZip = function(_, obj)
			local target = zip:gsub("%.tmp$", "")
			archives[target] = archives[target] or {}
			local id = name(obj)
			local row = {}
			records[obj] = row
			local out = {("d={}\nsetLoaded(%q, d)"):format(id)}
			local function keep(k)
				if allow then
					if rawget(allow, k) == nil then return false end
				elseif deny and rawget(deny, k) ~= nil then
					return false
				end
				if extra and rawget(extra, k) ~= nil then return false end
				return true
			end
			local cname = rawget(obj, "__CLASSNAME")
			local emitted_cname = false
			if type(cname) == "string" then
				emitted_cname = true
				if keep("__CLASSNAME") then
					row.__CLASSNAME = cname
					out[#out + 1] = ('d["__CLASSNAME"]=%q'):format(cname)
				end
			end
			for k, v in next, obj do
				if not (emitted_cname and k == "__CLASSNAME") and keep(k) then
					local kt, et = type(k), type(v)
					if (kt == "boolean" or kt == "number" or kt == "string" or kt == "function" or kt == "table")
						and (et == "boolean" or et == "number" or et == "string" or et == "function" or et == "table") then
						row[k] = v
						out[#out + 1] = "d[" .. encode(k, 0) .. "]=" .. encode(v, 0)
					end
				end
			end
			out[#out + 1] = "return d"
			archives[target][id] = table.concat(out, "\n")
			return true
		end,
	}
end

local function resetPipe()
	Pipe.current = nil
	savefile_pipe = Pipe.new()
	return savefile_pipe
end
resetPipe()

rng.float = function() return 1 end
rng.range = function(low) return low end
rng.normal = function(mean) return mean end
rng.table = function(list) return list[1] end
rng.percent = function() return false end

local player = Entity.new{
	uid = 1,
	name = "Hero",
	level = 21,
	x = 1,
	y = 1,
	faction = "players",
	runStop = noop,
	restStop = noop,
	updateMainShader = noop,
	descriptor = {subrace = "Human", subclass = "Fighter", difficulty = "Normal", permadeath = "Adventure", world = "Infinite"},
}
local party = Party.castAs{__ATOMIC = true, members = {[player] = {main = true}}, m_list = {player}}
game = Game.castAs{
	__ATOMIC = true,
	w = 800,
	h = 600,
	save_name = "slot",
	turn = 40,
	state = {infiniteDungeonChallenge = noop, birth = {}},
	__coroutines = {},
	__savefile_version_tokens = {},
	uniques = {},
	object_known_types = {},
	memory_levels = {},
	entities = {[player.uid] = player},
	player = player,
	party = party,
	last_update = os.time(),
	log = noop,
	registerHighscore = noop,
	takeScreenshot = noop,
	isAddonActive = function() return false end,
}

Zone:enableLastPersistZones(3)
local zone = Tome.new("infinite-dungeon")
game.zone = zone

for key in pairs(lists) do
	assert(zone._no_save_fields[key])
end
for i = 1, 24 do
	local npc = Entity.new{
		name = "npc_proto_" .. i,
		rarity = 2 + (i % 5),
		level_range = {1, 50},
		addons = (i % 4 == 0) and "/data/general/npcs/egos/addon.lua" or nil,
		stats = {str = 10 + i, dex = 10 + i},
	}
	table.insert(zone.npc_list, npc)
	local obj = Entity.new{
		name = "obj_proto_" .. i,
		rarity = 2 + (i % 4),
		level_range = {1, 50},
		egos = (i % 3 == 0) and "/data/general/objects/egos/weapon.lua" or nil,
		egos_chance = (i % 3 == 0) and {prefix = 40, suffix = 40} or nil,
		combat = {dam = 10 + i},
	}
	table.insert(zone.object_list, obj)
	local trap = Entity.new{
		name = "trap_proto_" .. i,
		rarity = 3 + (i % 3),
		level_range = {1, 50},
	}
	table.insert(zone.trap_list, trap)
	local grid = Entity.new{
		name = "grid_proto_" .. i,
		define_as = "GRID_" .. i,
	}
	table.insert(zone.grid_list, grid)
end

local function populateLevelGenerationLists(lev_obj, z)
	lev_obj:setEntitiesList("actor", z:computeRarities("actor", z.npc_list, lev_obj, nil))
	lev_obj:setEntitiesList("object", z:computeRarities("object", z.object_list, lev_obj, nil))
	lev_obj:setEntitiesList("trap", z:computeRarities("trap", z.trap_list, lev_obj, nil))
end

local function buildActiveLevel(lev_num)
	local m = Map.new(4, 4)
	m:addPathString("return {block_move=true}")
	local floor_tile = zone.grid_list.BASE:cloneFull()
	m(0, 0, Map.TERRAIN, floor_tile)
	NicerTiles.new():handle({map = m}, 0, 0)
	assert(floor_tile.__SAVEINSTEAD and floor_tile.__SAVEINSTEAD.__ntl)
	local dropped = Entity.new{uid = 200 + lev_num, name = "iron helm " .. lev_num}
	m:addObject(1, 1, dropped)
	m.seens(1, 1, true)
	m.remembers(1, 1, true)
	m.lites(1, 1, true)
	m.attrs(1, 1, "no_decay", true)

	local lv = Level.new(lev_num, m)
	lv.id = zone.short_name .. "-" .. lev_num
	lv.data = zone:getLevelData(lev_num)
	lv.default_up = {x = 0, y = 0}
	lv.default_down = {x = 3, y = 3}
	lv.spots = {{x = 1, y = 1, type = "room", subtype = "default"}}
	lv.last_iteration = 42

	populateLevelGenerationLists(lv, zone)

	local spawned = Entity.new{uid = 100 + lev_num, name = "spawned orc " .. lev_num, x = 2, y = 2}
	lv.entities[player.uid] = player
	lv.entities[spawned.uid] = spawned
	lv.e_array[1] = player
	lv.e_array[2] = spawned
	game.entities[spawned.uid] = spawned
	m(2, 2, Map.ACTOR, spawned)

	local perm_ent = Entity.new{uid = 300 + lev_num, name = "permanent guardian " .. lev_num}
	lv:setEntitiesList("perm_actor", {perm_ent}, true)
	lv.tmpdata.transient_note = {marker = "volatile_" .. lev_num, actor_hint = Entity.new{name = "tmp_hint_" .. lev_num}}
	return lv, spawned, dropped, perm_ent, floor_tile
end

local level21, spawned21, dropped21, perm21, tile21 = buildActiveLevel(21)
game.level = level21

-- Verify realistic generation lists exist on live runtime Level.entities_list.
local live_el = assert(rawget(level21, "entities_list"))
local el_key_count = 0
for k, v in pairs(live_el) do
	assert(type(k) == "string" and type(v) == "table")
	el_key_count = el_key_count + 1
end
assert(el_key_count >= 9, "expected actor/object/trap and ego lists in Level.entities_list, got " .. el_key_count)
assert(#live_el.actor == 25 and #live_el.object == 25 and #live_el.trap == 25)
assert(live_el["object//data/general/objects/egos/weapon.lua:prefix"])
assert(live_el["actor//data/general/npcs/egos/addon.lua:addon"])

local function graphStats(root)
	local seen_tables, table_count, class_count = {}, 0, 0
	local function walk(t)
		if type(t) ~= "table" or seen_tables[t] then return end
		seen_tables[t] = true
		table_count = table_count + 1
		if rawget(t, "__CLASSNAME") ~= nil or rawget(t, "__ATOMIC") ~= nil then
			class_count = class_count + 1
		end
		for k, v in next, t do
			if type(k) == "table" then walk(k) end
			if type(v) == "table" and k ~= "__threads" then walk(v) end
		end
	end
	walk(root)
	return table_count, class_count, seen_tables
end

local function request(background)
	local pipe = resetPipe()
	pipe._bg_checkpoint_mode = background
	assert(game:saveGame())
	local entry = assert(pipe.pipe[1])
	assert(entry.baseobject == game and entry.nb_objects == pipe.total_nb)
	return entry.object, entry
end

-- 1. Same-fixture 3-way comparison:
--   full cloneForSave() (116) -> B155 3-arg Zone-only prune (91) -> B156 4-arg prune (11).
-- Unshared prototypes on this fixture:
--   zone.grid_list: 1 BASE + 24 grids = 25 Entities (omitted by B155 3-arg prune: 116 -> 91)
--   zone.npc_list (25) + zone.object_list (25) + zone.trap_list (25) + level ego lists (5)
--     = 80 additional Entities omitted by B156 4-arg Level.entities_list prune (91 -> 11).
local full, full_nb = game:cloneForSave()
local b155_allowed = {[class.save] = true, [game.save] = true, [level21.save] = true, [Map.save] = true, [Shader.save] = true}
local b155_slim, b155_nb = assert(class.cloneForZoneSave(game, zone, function(o)
	local rep = (o.__ATOMIC or o.__CLASSNAME) and o.__SAVEINSTEAD
	if rep and rep.__SAVEINSTEAD then return false end
	return rawget(o, "__CLASSNAME") == nil or (b155_allowed[o.save] and (not o.onSaving or o.onSaving == Level.onSaving)), rep
end))
local slim, entry = request()
local full_tables, full_classes = graphStats(full)
local b155_tables, b155_classes = graphStats(b155_slim)
local slim_tables, slim_classes = graphStats(slim)
print(("B156 3-way counts: full nb=%d tables=%d | b155 nb=%d tables=%d | b156 nb=%d tables=%d"):format(
	full_nb, full_tables, b155_nb, b155_tables, entry.nb_objects, slim_tables))

assert(full_nb == 116 and b155_nb == full_nb - 25, ("expected B155 116->91, got %d->%d"):format(full_nb, b155_nb))
assert(b155_slim.level.entities_list and b155_slim.level.entities_list ~= live_el)
for key in pairs(lists) do
	assert(b155_slim.zone[key] == nil, "B155 zone." .. key .. " should be omitted")
	assert(slim.zone[key] == nil, "B156 zone." .. key .. " should remain omitted")
end
assert(slim.level.entities_list == nil, "current runtime Level.entities_list was still cloned into snapshot")
-- Incremental B156 gain over B155 is strictly the 80 Level.entities_list-only Entities (91 -> 11).
assert(b155_nb - entry.nb_objects == 80 and entry.nb_objects == 11, ("expected B156 incremental 91->11 (80), got %d->%d"):format(
	b155_nb, entry.nb_objects))
assert(b155_classes - slim_classes == 80 and slim_classes == full_classes - 105)
assert(slim_tables < b155_tables - 200, "expected substantial incremental table reduction over B155")

-- Live game.level.entities_list and direct clone helpers must stay untouched.
assert(rawget(game.level, "entities_list") == live_el)
assert(#game.level:getEntitiesList("actor") == 25)
assert(full.level.entities_list and full.level.entities_list ~= live_el)
assert(game.level:cloneForSave().entities_list and game.level:cloneFull().entities_list and game.level:cloneCustom().entities_list)

-- Non-targeted siblings on the current Level MUST still be cloned (never skipped).
assert(slim.level.perm_entities_list and slim.level.perm_entities_list ~= level21.perm_entities_list)
assert(slim.level.perm_entities_list.perm_actor[1].name == perm21.name)
assert(slim.level.perm_entities_list.perm_actor[1] ~= perm21)
assert(slim.level.tmpdata and slim.level.tmpdata ~= level21.tmpdata)
assert(slim.level.tmpdata.transient_note.marker == "volatile_21")
assert(slim.level.tmpdata.transient_note.actor_hint ~= level21.tmpdata.transient_note.actor_hint)
assert(slim.level.entities[spawned21.uid].name == spawned21.name and slim.level.entities[spawned21.uid] ~= spawned21)
assert(slim.level.e_array[2] == slim.level.entities[spawned21.uid])
assert(slim.level.map ~= level21.map and slim.level.map._fovcache and slim.level.map._fovcache ~= level21.map._fovcache)
assert(slim.level.map.map[1 + 1 * 4][Map.OBJECT].name == dropped21.name)
assert(slim.level.map.map[1 + 1 * 4][Map.OBJECT] ~= dropped21)
assert(slim.level.map.map[0][Map.TERRAIN].__ntl and slim.level.map.map[0][Map.TERRAIN] ~= tile21.__SAVEINSTEAD)
assert(slim.level.data and slim.level.data ~= level21.data and slim.level.data.infinite_dungeon == true)

-- 2. Actual saved fields equivalence + native Savefile:loadGame roundtrip.
local function serializeArchive(g, zip_path)
	archives[zip_path] = nil
	local sf = Savefile.new("slot")
	local processed = sf:saveObject(g, zip_path .. ".tmp")
	sf:close()
	return processed
end

records = {}
local full_saved = serializeArchive(full, "/save/slot/full.teag")
local slim_saved = serializeArchive(slim, "/save/slot/game.teag")
assert(full_saved == slim_saved and full_saved >= 8)
assert(records[full.level].entities_list == nil and records[slim.level].entities_list == nil)
assert(records[full.level].tmpdata == nil and records[slim.level].tmpdata == nil)
assert(records[full.level].last_iteration == nil and records[slim.level].last_iteration == nil)
assert(game.level.last_iteration == 42)
assert(records[slim.level].perm_entities_list and records[slim.level].entities and records[slim.level].map and records[slim.level].data)

local function assertEquivalentSaved(root_a, root_b)
	records[root_a].total_playtime = records[root_b].total_playtime
	records[root_a].last_update = records[root_b].last_update
	local seen = {}
	local function cmp(a, b)
		if type(a) ~= "table" then
			assert(a == b, ("value mismatch %s vs %s"):format(tostring(a), tostring(b)))
			return
		end
		if seen[a] then
			assert(seen[a] == b, "graph aliasing mismatch in serialized payload")
			return
		end
		seen[a] = b
		a, b = records[a] or a, records[b] or b
		for k, v in pairs(a) do
			local bk = k
			if type(k) == "table" then
				assert(k == root_a.player)
				bk = root_b.player
			end
			cmp(v, b[bk])
		end
		for k in pairs(b) do
			local ak = k
			if type(k) == "table" then
				assert(k == root_b.player)
				ak = root_a.player
			end
			assert(a[ak] ~= nil, "unexpected extra key " .. tostring(k))
		end
	end
	cmp(root_a, root_b)
end
assertEquivalentSaved(full, slim)

-- A campaign can have per-floor definitions. Only verified prototype
-- lists (not level data, actors or live references elsewhere) may disappear.
if browser then
	local previous, exists = game, fs.exists
	game = game:cloneForSave()
	local z, lv = game.zone, game.level
	local path = "/data/zones/test-campaign/"
	fs.exists = function(file) return file == path.."zone.lua" or exists(file) end
	z.short_name, z.infinite_dungeon = "test-campaign", nil
	lv.data.short_name, lv.data.infinite_dungeon = z.short_name, nil
	for key, value in next, z do
		if type(value) == "function" then z[key] = nil end
	end
	z.on_enter = assert(loadstring("return function() end", "@"..path.."zone.lua"))()
	z.levels = {[1]={marker="entrance"}, [9]={marker="boss"}}
	for key, file in pairs(lists) do z[key].__loaded_files = {[path..file..".lua"]=true} end
	local function snapshot()
		local result, p = request()
		assert(p.receipt)
		return result
	end
	local compact = snapshot()
	assert(not compact.zone.npc_list and not compact.level.entities_list)
	assert(compact.zone.levels ~= z.levels and compact.zone.levels[9].marker == "boss")
	assert(compact.level.entities[spawned21.uid].name == spawned21.name)
	local complete = game:cloneForSave()
	assert(serializeArchive(complete, "/save/slot/campaign-full.teag")
		== serializeArchive(compact, "/save/slot/campaign-compact.teag"))
	assertEquivalentSaved(complete, compact)

	do
		local other = Level.new(2, {})
		other.id = z.short_name.."-2"
		other.data = {short_name=z.short_name, persistent="zone"}
		local shared = Entity.new{name="retained prototype"}
		other:setEntitiesList("actor", {{e=shared}, {e=Entity.new{name="unused prototype"}}})
		other:setEntitiesList("grid", {{e=shared}}, true)
		local proto = other.entities_list
		local old = z.memory_levels
		z.memory_levels = {[2]=other}
		lv.shared = shared
		local copy = snapshot()
		local floor = copy.zone.memory_levels[2]
		assert(not copy.level.entities_list and not floor.entities_list and not copy.zone.grid_list)
		assert(floor ~= other and floor.perm_entities_list.grid[1].e == copy.level.shared)
		assert(copy.level.shared ~= shared and other.entities_list == proto)
		local full = game:cloneForSave()
		assert(serializeArchive(full, "/save/slot/floors-full.teag")
			== serializeArchive(copy, "/save/slot/floors-compact.teag"))
		assertEquivalentSaved(full, copy)
		-- A second path to an omitted list must still follow the clone memo.
		lv.also_saved = proto
		copy = snapshot()
		assert(not copy.zone.memory_levels[2].entities_list and copy.level.also_saved ~= proto)
		assert(copy.level.also_saved.actor[1].e == copy.level.shared)
		lv.also_saved, lv.shared = nil, nil
		local function retains(o, key, value)
			local prev = rawget(o, key)
			o[key] = value
			local saved = snapshot().zone.memory_levels[2].entities_list
			assert(saved and saved ~= proto and saved.actor[1].e ~= shared, key)
			o[key] = prev
		end
		retains(other, "id", "test-campaign-3")
		retains(other, "sublevel_id", "vault")
		retains(other, "_no_save_fields", {})
		retains(other, "loaded", noop)
		retains(other, "save", noop)
		retains(other.data, "short_name", "other")
		retains(other.data, "persistent", "zone_temporary")
		retains(other.data, "infinite_dungeon", true)
		retains(z, "save_per_level", true)
		retains(proto, "__ATOMIC", true)
		assert(not snapshot().zone.memory_levels[2].entities_list)
		z.memory_levels = old
	end

	local function retained()
		local copy = snapshot()
		assert(copy.level.entities_list and copy.zone.npc_list and copy.zone.npc_list ~= z.npc_list)
	end
	for _, key in ipairs{"__keep_zone_lists", "embed_lists", "reload_lists", "__embed_lists_def"} do
		z[key] = true
		retained()
		z[key] = nil
	end
	z.from_addon = "custom"
	retained()
	z.from_addon = "base"
	z.on_turn = noop
	retained()
	z.on_turn = nil
	z._no_save_fields.trap_list = nil
	retained()
	z._no_save_fields.trap_list = true
	z.npc_list.__loaded_files[path.."npcs.lua"] = nil
	retained()
	z.npc_list.__loaded_files[path.."npcs.lua"] = true
	lv.data.short_name = "other"
	retained()
	lv.data.short_name = z.short_name
	game.untrusted = {__CLASSNAME=false}
	retained()
	game.untrusted = nil
	assert(not snapshot().zone.npc_list)
	game, fs.exists = previous, exists
	resetPipe()
end

-- Cold load the archive produced from the B156 pruned snapshot via real Savefile:loadGame.
do
	local live_game = game
	local viewer, faction = Map.actor_player, Map.view_faction
	local setup, check = Zone.on_setup, Zone.check_filter
	local prob, def_f = Zone.default_prob_filter, Zone.default_filter
	local alter_f, post_f, ego_f = Zone.alter_filter, Zone.post_filter, Zone.ego_filter
	local alter_load = Entity.alter_entity_load

	local sf = Savefile.new("slot")
	local loaded_game, delay_fct = sf:loadGame()
	assert(loaded_game and type(delay_fct) == "function")
	game = loaded_game
	delay_fct()
	sf:close()

	game = live_game
	Map.actor_player, Map.view_faction = viewer, faction
	Zone.on_setup, Zone.check_filter = setup, check
	Zone.default_prob_filter, Zone.default_filter = prob, def_f
	Zone.alter_filter, Zone.post_filter, Zone.ego_filter = alter_f, post_f, ego_f
	Entity.alter_entity_load = alter_load

	assert(type(loaded_game.level.entities_list) == "table" and next(loaded_game.level.entities_list) == nil)
	assert(type(loaded_game.level.tmpdata) == "table" and next(loaded_game.level.tmpdata) == nil)
	assert(loaded_game.level.perm_entities_list.perm_actor[1].name == perm21.name)
	assert(loaded_game.level:getEntitiesList("perm_actor")[1].name == perm21.name)
	assert(loaded_game.level:getEntitiesList("actor") == nil)
	-- Lazy regeneration after cold load recomputes from the reloaded static npcs.lua list.
	local regen_actors = loaded_game.zone:getEntities(loaded_game.level, "actor")
	assert(type(regen_actors) == "table" and #regen_actors == 1 and regen_actors[1].e.name == "dungeon troll")
	assert(loaded_game.level:getEntitiesList("actor") == regen_actors)
end

-- Pipe execution, native retry, checkValidity, archive_on_done (md5Upload), and in-flight doLoad recovery.
truncate_printlog, get_printlog = noop, function() return {} end
local attempts = 0
core.serial.threadSave = function() attempts = attempts + 1 end
core.serial.popSaveReturn = function() return "/save/slot/game.teag", attempts > 1 end
for _, background in ipairs(browser and {false} or {false, true}) do
	attempts = 0
	local copy, p = request(background)
	assert(copy.level.entities_list == nil and copy.zone.npc_list == nil)
	assert(p.receipt and (p.cooperative == true) == background)
	local recovered = savefile_pipe:doLoad("slot", "game")
	assert(recovered == game and recovered.level.entities_list == live_el)
	if browser then
		assert(browserCommits == 0)
		assert(savefile_pipe:forceWait())
		assert(browserCommits == 1 and not p.receipt.summary)
	else
		assert(savefile_pipe:drainHeadless(2500))
	end
	assert(attempts == 2 and p.receipt.result == true and p.object == copy and records[copy.level])
end

-- 3. Cold-loaded empty entities_list ({}) and missing entities_list (nil).
for _, state_kind in ipairs{"cold_empty", "missing_nil", "repopulated"} do
	if state_kind == "cold_empty" then
		game.level.entities_list = {}
	elseif state_kind == "missing_nil" then
		game.level.entities_list = nil
	else
		game.level.entities_list = {}
		assert(#zone:getEntities(game.level, "actor") == 25)
	end
	local snap, snap_entry = request()
	local base_clone, base_nb = game:cloneForSave()
	assert(snap.level.entities_list == nil and snap.zone.npc_list == nil, state_kind)
	if state_kind == "repopulated" then
		assert(snap_entry.nb_objects < base_nb - 100)
	else
		-- Only the 4 zone lists (4 * 25 = 100 Entities) differ when entities_list is empty or nil.
		assert(snap_entry.nb_objects == base_nb - 100, state_kind)
	end
	records = {}
	assert(serializeArchive(base_clone, "/save/slot/base_" .. state_kind .. ".teag")
		== serializeArchive(snap, "/save/slot/snap_" .. state_kind .. ".teag"))
	assertEquivalentSaved(base_clone, snap)
end
game.level.entities_list = live_el

-- 4. Multi-level (sublevels, memory_levels, zone.memory_levels, chronoworlds, level transitions) & dynamic zones.
do
	local sub = Level.new(210, {})
	sub.data = {short_name = "infinite-dungeon", infinite_dungeon = true}
	sub:setEntitiesList("actor", {{e = Entity.new{name = "sub_proto"}}, total = 1})
	game.level:addSublevel("vault_sub", sub)

	local mem = Level.new(19, {})
	mem.data = {short_name = "infinite-dungeon", infinite_dungeon = true}
	mem:setEntitiesList("object", {{e = Entity.new{name = "mem_proto"}}, total = 1})
	game.memory_levels["infinite-dungeon-19"] = mem

	local zmem = Level.new(20, {})
	zmem.data = {short_name = "infinite-dungeon", infinite_dungeon = true}
	zmem:setEntitiesList("trap", {{e = Entity.new{name = "zmem_proto"}}, total = 1})
	zone.memory_levels = {[20] = zmem}

	local tmem = Level.new(18, {})
	tmem.data = {short_name = "infinite-dungeon", infinite_dungeon = true, persistent = "zone_temporary"}
	tmem:setEntitiesList("actor", {{e = Entity.new{name = "tmem_proto"}}, total = 1})
	zone.temp_memory_levels = {[18] = tmem}

	local chrono_lev = Level.new(21, {})
	chrono_lev:setEntitiesList("actor", {{e = Entity.new{name = "chrono_proto"}}, total = 1})
	game._chronoworlds = {
		branch = {_is_chronoworld_snapshot = true, level = chrono_lev},
	}
	game.state.active_check_level = game.level

	local snap = request()
	assert(snap.level.entities_list == nil)
	assert(snap.state.active_check_level == snap.level)
	-- Other Level instances (including zone.temp_memory_levels) must NOT have their entities_list skipped.
	local snap_sub = assert(snap.level.sublevels.vault_sub)
	assert(snap_sub.entities_list and snap_sub.entities_list ~= sub.entities_list)
	assert(snap_sub.entities_list.actor[1].e.name == "sub_proto" and snap_sub.entities_list.actor[1].e ~= sub.entities_list.actor[1].e)
	local snap_mem = assert(snap.memory_levels["infinite-dungeon-19"])
	assert(snap_mem.entities_list and snap_mem.entities_list ~= mem.entities_list)
	assert(snap_mem.entities_list.object[1].e.name == "mem_proto" and snap_mem.entities_list.object[1].e ~= mem.entities_list.object[1].e)
	local snap_zmem = assert(snap.zone.memory_levels[20])
	assert(snap_zmem.entities_list and snap_zmem.entities_list ~= zmem.entities_list)
	assert(snap_zmem.entities_list.trap[1].e.name == "zmem_proto" and snap_zmem.entities_list.trap[1].e ~= zmem.entities_list.trap[1].e)
	local snap_tmem = assert(snap.zone.temp_memory_levels and snap.zone.temp_memory_levels[18])
	assert(snap_tmem ~= tmem and snap_tmem.entities_list and snap_tmem.entities_list ~= tmem.entities_list)
	assert(snap_tmem.entities_list.actor[1].e.name == "tmem_proto" and snap_tmem.entities_list.actor[1].e ~= tmem.entities_list.actor[1].e)
	records = {}
	serializeArchive(snap, "/save/slot/tmem_check.teag")
	assert(records[snap.zone].temp_memory_levels == nil)
	local snap_cw = assert(snap._chronoworlds.branch.level)
	assert(snap_cw.entities_list and snap_cw.entities_list ~= chrono_lev.entities_list)
	assert(snap_cw.entities_list.actor[1].e.name == "chrono_proto" and snap_cw.entities_list.actor[1].e ~= chrono_lev.entities_list.actor[1].e)

	-- Descending to floor 22 switches the omitted target to the new runtime Level;
	-- if floor 21 remains referenced elsewhere, floor 21's entities_list is cloned normally.
	local level22, spawned22 = buildActiveLevel(22)
	game.memory_levels["prev-21"] = level21
	game.level = level22
	game.state.active_check_level = level22
	local snap22 = request()
	assert(snap22.level.level == 22 and snap22.level.entities_list == nil)
	assert(snap22.state.active_check_level == snap22.level)
	local retained21 = assert(snap22.memory_levels["prev-21"])
	assert(retained21.level == 21 and retained21.entities_list and retained21.entities_list ~= live_el)
	assert(#retained21.entities_list.actor == 25 and retained21.entities_list.actor[1].e ~= live_el.actor[1].e)

	-- Restore level 21 fixture cleanly.
	game.entities[spawned22.uid] = nil
	game.level = level21
	game.level:removeSublevel("vault_sub")
	game.memory_levels = {}
	zone.memory_levels = nil
	zone.temp_memory_levels = nil
	game._chronoworlds = nil
	game.state.active_check_level = nil
end

-- 5. Legitimate sharing via other paths & shared table keys / cycles / aliases.
do
	-- 5a. Prototype and sublist inside Level.entities_list shared as table keys and values.
	local ego_list = assert(live_el["object//data/general/objects/egos/weapon.lua:prefix"])
	local ego_proto = assert(ego_list[1].e)
	local trap_rarities = assert(live_el.trap)
	local npc_proto = assert(live_el.actor[1].e)

	player.shared_quest = {
		[ego_proto] = trap_rarities,
		[trap_rarities] = npc_proto,
		direct_ego = ego_proto,
	}
	player.shared_quest.loop = player.shared_quest
	game.level.perm_entities_list.shared_ego = {ego_proto}
	game.level.tmpdata.shared_npc = npc_proto
	game.level.data.featured_proto = ego_proto

	local _, full_shared_nb = game:cloneForSave()
	local snap, p = request()
	assert(snap.level.entities_list == nil and snap.zone.npc_list == nil)
	local sq = assert(snap.player.shared_quest)
	assert(sq.loop == sq)
	local cloned_ego = assert(sq.direct_ego)
	assert(cloned_ego ~= ego_proto and cloned_ego.name == ego_proto.name)
	assert(snap.level.perm_entities_list.shared_ego[1] == cloned_ego)
	assert(snap.level.data.featured_proto == cloned_ego)
	local cloned_traps = assert(sq[cloned_ego])
	assert(cloned_traps ~= trap_rarities and #cloned_traps == #trap_rarities)
	assert(cloned_traps[1].e ~= trap_rarities[1].e)
	local cloned_npc = assert(sq[cloned_traps])
	assert(cloned_npc ~= npc_proto and cloned_npc.name == npc_proto.name)
	assert(snap.level.tmpdata.shared_npc == cloned_npc)
	-- Shared items (1 ego_proto + 25 trap_list protos + 1 npc_proto = 27) are cloned once;
	-- remaining unshared (105 - 27 = 78) stay omitted.
	assert(p.nb_objects == full_shared_nb - 78, ("expected %d, got %d vs %d"):format(
		full_shared_nb - 78, p.nb_objects, full_shared_nb))

	local orig_ego_name = ego_proto.name
	ego_proto.name = "mutated_after_enqueue"
	assert(cloned_ego.name == orig_ego_name)
	ego_proto.name = orig_ego_name

	-- 5b. Level.entities_list table ITSELF shared as a table key and cyclic value elsewhere.
	local box = {[live_el] = live_el}
	box.self = box
	player.shared_quest = {box = box}
	game.level.perm_entities_list.shared_ego = nil
	game.level.tmpdata.shared_npc = nil
	game.level.data.featured_proto = nil

	local snap_all, p_all = request()
	local _, full_all_nb = game:cloneForSave()
	assert(snap_all.level.entities_list == nil)
	local sbox = assert(snap_all.player.shared_quest.box)
	assert(sbox ~= box and sbox.self == sbox)
	local key_el, val_el = nil, nil
	for k, v in pairs(sbox) do
		if k ~= "self" then key_el, val_el = k, v end
	end
	assert(type(key_el) == "table" and key_el == val_el and key_el ~= live_el)
	assert(#key_el.actor == 25 and key_el.actor[1].e ~= live_el.actor[1].e)
	-- Only the 25 grid_list prototypes (not in entities_list) remain uncloned.
	assert(p_all.nb_objects == full_all_nb - 25)
	player.shared_quest = nil
end

-- 6. Skipped Level.entities_list predecessor with __SAVEINSTEAD bidirectional chains,
-- table keys, cycles, inherited redirects, untrusted metamethods, and single-hop NicerTiles.
do
	local c = {marker = "C"}
	local b = {__ATOMIC = true, __SAVEINSTEAD = c, marker = "B"}
	local a = {__ATOMIC = true, __SAVEINSTEAD = b}
	local old_state = game.state

	-- Forward chain: level.entities_list holds B, retained state holds A (with level visited first).
	live_el.redirect_chain = b
	game.state = {level21, a}
	do
		local ordinary = game:cloneForSave()
		assert(ordinary.state[2] == ordinary.level.entities_list.redirect_chain and ordinary.state[2].marker == "C")
		local copy = request()
		assert(copy.level.entities_list and copy.state[2].marker == "C")
		assert(copy.state[2] == copy.level.entities_list.redirect_chain)
	end

	-- Reverse chain: skipped level.entities_list predecessor holds A, retained state holds B.
	live_el.redirect_chain = a
	game.state = {level21, b}
	do
		local ordinary = game:cloneForSave()
		assert(ordinary.state[2] == ordinary.level.entities_list.redirect_chain and ordinary.state[2].marker == "B")
		local copy = request()
		assert(copy.level.entities_list and copy.state[2].marker == "B")
		assert(copy.state[2] == copy.level.entities_list.redirect_chain)
	end
	live_el.redirect_chain = nil

	-- Redirect hidden as a table key inside a cyclic container in skipped level.entities_list.
	local nested = {[a] = true}
	nested.loop = nested
	live_el.keyed_cycle = {nested, nested}
	do
		local ordinary = game:cloneForSave()
		assert(ordinary.state[2].marker == "B" and ordinary.level.entities_list.keyed_cycle[1][ordinary.state[2]])
		local copy = request()
		local kc = assert(copy.level.entities_list and copy.level.entities_list.keyed_cycle)
		assert(copy.state[2].marker == "B" and kc[1][copy.state[2]] and kc[1] == kc[2] and kc[1].loop == kc[1])
	end
	live_el.keyed_cycle = nil

	-- Inherited __SAVEINSTEAD inside skipped level.entities_list.
	live_el.inherited_proxy = setmetatable({}, {__index = {__ATOMIC = true, __SAVEINSTEAD = {inside = a}}})
	do
		local ordinary = game:cloneForSave()
		assert(ordinary.state[2].marker == "B")
		local copy = request()
		assert(copy.level.entities_list and copy.state[2] == copy.level.entities_list.inherited_proxy.inside)
		assert(copy.state[2].marker == "B")
	end
	live_el.inherited_proxy = nil

	-- Single-hop NicerTiles redirect shared as key and value in cyclic container between
	-- skipped level.entities_list and retained game.state must NOT reject.
	-- Test a fresh NicerTiles redirect visited AFTER level.entities_list (so inspect runs on live_el).
	local fresh_tile = zone.grid_list.BASE:cloneFull()
	local aux_map = {[Map.TERRAIN] = fresh_tile}
	NicerTiles.new():handle({map = function(_, _, what) return aux_map[what] end}, 0, 0)
	local original_fresh = assert(fresh_tile.__SAVEINSTEAD)
	assert(original_fresh.__ntl and not original_fresh.__SAVEINSTEAD)
	local shared_tile_box = {[fresh_tile] = original_fresh}
	shared_tile_box.loop = shared_tile_box
	live_el.tile_alias = {shared_tile_box, shared_tile_box}
	game.state = {level21, fresh_tile, shared_tile_box, original_fresh}
	do
		local opt = request()
		assert(opt.level.entities_list == nil and opt.zone.grid_list == nil)
		assert(opt.state[2] == opt.state[4] and opt.state[2] ~= original_fresh)
		assert(opt.state[3] ~= shared_tile_box and opt.state[3].loop == opt.state[3])
		assert(opt.state[3][opt.state[2]] == opt.state[2])
	end
	-- Adding a second redirect hop onto fresh_tile inside skipped predecessor level.entities_list
	-- must reject on next save so retained state matches cloneForSave().
	live_el.tile_alias[3] = {__ATOMIC = true, __SAVEINSTEAD = fresh_tile}
	do
		local ordinary = game:cloneForSave()
		local fb = request()
		assert(fb.level.entities_list ~= nil)
		assert((fb.state[2].__ntl == true) == (ordinary.state[2].__ntl == true))
	end
	-- Even when a redirect (tile21) lives on level21.map alongside level21.entities_list
	-- (whose relative next() order varies with per-process hash seeds), snapshot output
	-- must always match cloneForSave() for whichever field order this VM chose.
	live_el.tile_alias = {{__ATOMIC = true, __SAVEINSTEAD = tile21}}
	game.state = {level21, tile21}
	do
		local ordinary = game:cloneForSave()
		local copy = request()
		assert((copy.state[2].__ntl == true) == (ordinary.state[2].__ntl == true))
	end
	live_el.tile_alias = nil

	-- Untrusted __index inside level.entities_list:
	-- Without any redirect in the graph, entities_list is not inspected (0 lookups).
	-- With a redirect visited after level.entities_list (array slot 2 after slot 1),
	-- inspect rejects BEFORE calling the untrusted __index, so fallback makes the
	-- exact same lookups as ordinary cloneForSave().
	local saved_terrain = level21.map.map[0][Map.TERRAIN]
	level21.map.map[0][Map.TERRAIN] = nil
	game.state = old_state
	local lookups = 0
	live_el.unknown = setmetatable({}, {__index = function() lookups = lookups + 1 end})
	assert(request().level.entities_list == nil and lookups == 0)

	game.state = {level21, b}
	game:cloneForSave()
	local expected_lookups = lookups
	lookups = 0
	local fb = request()
	assert(fb.level.entities_list and expected_lookups > 0 and lookups == expected_lookups)
	level21.map.map[0][Map.TERRAIN] = saved_terrain
	game.state = old_state
	live_el.unknown = nil
end

-- 7. Rejections, save-finishing consumers, untrusted metatables, and mixed-version compatibility.
local function assertFullFallback(c, label)
	local raw_lev = rawget(game, "level")
	if raw_lev == nil then
		assert(rawget(c, "level") == nil, label)
	else
		local cur_el = rawget(raw_lev, "entities_list")
		if cur_el == live_el then
			assert(c.level.entities_list and c.level.entities_list ~= live_el, label)
			assert(#c.level.entities_list.actor == 25 and c.level.entities_list.actor[1].e ~= live_el.actor[1].e, label)
		elseif type(cur_el) == "table" then
			assert(type(c.level.entities_list) == "table" and c.level.entities_list ~= cur_el, label)
		else
			assert(c.level.entities_list == cur_el, label)
		end
	end
	for key in pairs(lists) do
		assert(c.zone[key] and c.zone[key] ~= game.zone[key] and c.zone[key].BASE ~= game.zone[key].BASE, label or key)
	end
end

local function assertRejectedWhen(tbl, key, val, label)
	local had_raw = rawget(tbl, key) ~= nil
	local old = rawget(tbl, key)
	rawset(tbl, key, val)
	local ok, res = pcall(function()
		assertFullFallback(request(), label or tostring(key))
	end)
	if had_raw then rawset(tbl, key, old) else rawset(tbl, key, nil) end
	assert(ok, res)
end

-- Level & entities_list identity, metatable, and method guards.
local trap_reads = 0
local total_index_calls = 0
local probe_keys = {
	save = true, onSaving = true, loaded = true, loadList = true,
	infinite_dungeon = true, _no_save_fields = true, loadNoDelay = true,
	setEntitiesList = true, getEntitiesList = true,
}
local function metaTrap(_, k)
	total_index_calls = total_index_calls + 1
	if probe_keys[k] then
		trap_reads = trap_reads + 1
		error("unexpected probe lookup " .. tostring(k))
	end
end

assertRejectedWhen(game.level, "__CLASSNAME", "mod.class.CustomLevel", "custom level classname")
assertRejectedWhen(game.level, "__SAVEINSTEAD", game.level:cloneForSave(), "level __SAVEINSTEAD")
assertRejectedWhen(game.level, "_no_save_fields", {entities_list = table.NIL_MERGE}, "level _no_save_fields NIL_MERGE")
assertRejectedWhen(game.level, "_no_save_fields", {}, "level _no_save_fields empty")
assertRejectedWhen(game.level, "loadNoDelay", true, "level loadNoDelay")
assertRejectedWhen(game.level, "save", noop, "level instance save")
assertRejectedWhen(game.level, "onSaving", noop, "level instance onSaving")
assertRejectedWhen(game.level, "onSaving", Level.loaded, "level onSaving cross-assigned")
assertRejectedWhen(game.level, "loaded", noop, "level instance loaded")
assertRejectedWhen(game.level, "loaded", Level.onSaving, "level loaded cross-assigned")
assertRejectedWhen(game.level, "setEntitiesList", noop, "level setEntitiesList")
assertRejectedWhen(game.level, "getEntitiesList", noop, "level getEntitiesList")
assertRejectedWhen(Level, "save", Level.loaded, "Level class save cross-assigned")
assertRejectedWhen(Level, "loaded", Level.save, "Level class loaded cross-assigned")
assertRejectedWhen(Level, "_no_save_fields", {extra = true}, "Level class _no_save_fields")
assertRejectedWhen(Level, "entities_list", {}, "Level class entities_list")
assertRejectedWhen(game.level, "__threads", {marker = true}, "level __threads")
assertRejectedWhen(game, "__threads", live_el, "game __threads")

-- Malformed / custom / metatable-bearing Level.entities_list variants (must never invoke extra lookups).
assertRejectedWhen(game.level, "entities_list", false, "boolean entities_list")
assertRejectedWhen(game.level, "entities_list", 42, "number entities_list")
for _, custom_el in ipairs{
	setmetatable({}, {__index = metaTrap}),
	setmetatable({}, {__index = metaTrap, __metatable = {}}),
	setmetatable({}, {__pairs = metaTrap}),
} do
	rawset(game.level, "entities_list", custom_el)
	total_index_calls = 0
	game:cloneForSave()
	local baseline_calls = total_index_calls
	total_index_calls = 0
	assertFullFallback(request(), "metatable entities_list")
	assert(total_index_calls == baseline_calls, "probe performed extra __index lookups on entities_list")
	rawset(game.level, "entities_list", live_el)
end
assertRejectedWhen(game.level, "entities_list", {__ATOMIC = true}, "__ATOMIC entities_list")
assertRejectedWhen(game.level, "entities_list", {__CLASSNAME = "engine.Entity"}, "__CLASSNAME entities_list")
assertRejectedWhen(game.level, "entities_list", {__SAVEINSTEAD = {}}, "__SAVEINSTEAD entities_list")
assertRejectedWhen(game.level, "entities_list", {__ATOMIC = true, __SAVEINSTEAD = {marker = "alt"}}, "redirecting entities_list")
assert(trap_reads == 0, "probe invoked untrusted metamethod on entities_list")

-- Level metatable tampering (__pairs, __eq, protected __metatable, indirect __index, inherited game.level).
do
	local orig_mt = debug.getmetatable(game.level)
	for _, bad_mt in ipairs{
		{__index = Level, __pairs = metaTrap},
		{__index = Level, __eq = function() return true end},
		{__index = Level, __metatable = {__index = Level}},
		{__index = setmetatable({}, {__index = Level})},
		{__index = metaTrap},
	} do
		debug.setmetatable(game.level, bad_mt)
		if bad_mt.__index == metaTrap then
			-- Avoid cloneForSave reading functional __index on fallback by restoring inside cloneForSave check.
			assert(Pipe.current)
			local pipe = resetPipe()
			local snap_ok = false
			game.cloneForSave = function(self)
				snap_ok = true
				debug.setmetatable(game.level, orig_mt)
				return class.cloneForSave(self)
			end
			assertFullFallback(request(), "functional level metatable")
			game.cloneForSave = nil
			assert(snap_ok and trap_reads == 0)
		else
			assertFullFallback(request(), "tampered level metatable")
		end
		debug.setmetatable(game.level, orig_mt)
	end

	-- Inherited game.level (not raw on game) must reject.
	rawset(game, "level", nil)
	Game.level = level21
	assertFullFallback(request(), "inherited Game.level")
	Game.level = nil
	rawset(game, "level", level21)
end

-- Secondary Level or observer entity with custom save / onSaving must see full snapshot with entities_list.
do
	local custom_sub = Level.new(99, {})
	local saw_full_main_el = false
	custom_sub.onSaving = function(self)
		Level.onSaving(self)
		saw_full_main_el = true
	end
	game.level:addSublevel("custom_hook", custom_sub)
	local copy = request()
	assert(savefile_pipe:drainHeadless(2500))
	assertFullFallback(copy, "sublevel custom onSaving")
	assert(saw_full_main_el)
	game.level:removeSublevel("custom_hook")
end

-- Savefile root consumers (addToProcess, getFileName, checkValidity) receive the queued
-- game root directly during Savefile:saveObject / class.save / post-save validation.
-- Wrapping any of them to read o.level:getEntitiesList("actor") must fall back to a full
-- snapshot so both initial and retried serializations read real data and confirm the archive.
local consumer_failures = {}
for _, sf_method in ipairs{"addToProcess", "getFileName"} do
	local orig_fn = Savefile[sf_method]
	local read_actors = 0
	Savefile[sf_method] = function(self, o, ...)
		if type(o) == "table" and rawget(o, "__CLASSNAME") == "mod.class.Game" then
			local actors = o.level:getEntitiesList("actor")
			assert(type(actors) == "table" and #actors == 25 and actors ~= live_el.actor, sf_method)
			assert(actors[1].e.name == live_el.actor[1].e.name and actors[1].e ~= live_el.actor[1].e, sf_method)
			read_actors = read_actors + 1
		end
		return orig_fn(self, o, ...)
	end
	attempts = 0
	archives["/save/slot/game.teag"] = nil
	local ok_run, run_err = pcall(function()
		local copy, p = request()
		assert(savefile_pipe:drainHeadless(2500), sf_method .. " drain failed")
		assert(not savefile_pipe.last_save_failed, sf_method .. " pipe failed")
		assert(attempts == 2 and p.receipt and p.receipt.result == true, sf_method .. " receipt failed")
		assert(read_actors >= 2, sf_method .. " wrapper did not read actor list across retry")
		assert(archives["/save/slot/game.teag"] and archives["/save/slot/game.teag"].main, sf_method .. " archive missing")
		assertFullFallback(copy, "wrapped Savefile." .. sf_method)
	end)
	Savefile[sf_method] = orig_fn
	if not ok_run then
		consumer_failures[#consumer_failures + 1] = "Savefile." .. sf_method .. ": " .. tostring(run_err)
	end
end

do
	local orig_check = Savefile.checkValidity
	local validity_checked = false
	Savefile.checkValidity = function(self, kind, obj)
		assert(obj.level.entities_list and #obj.level.entities_list.actor == 25)
		assert(obj.level.entities_list ~= live_el)
		validity_checked = true
		return orig_check(self, kind, obj)
	end
	attempts = 0
	local copy, p = request()
	assert(savefile_pipe:drainHeadless(2500) and p.receipt.result == true)
	assert(validity_checked)
	assertFullFallback(copy, "overridden Savefile.checkValidity")
	Savefile.checkValidity = orig_check
end

assertRejectedWhen(Savefile, "md5Upload", noop, "Savefile.md5Upload")
assertRejectedWhen(Savefile, "saveScreenshot", noop, "Savefile.saveScreenshot")
assertRejectedWhen(Savefile, "close", noop, "Savefile.close")
assertRejectedWhen(class, "load", noop, "class.load")
assertRejectedWhen(Zone, "getEntities", noop, "Zone.getEntities")
assertRejectedWhen(Zone, "computeRarities", noop, "Zone.computeRarities")
-- Instance-level AND single-variable class-level SavefilePipe overrides (push, pushGeneric, doThread).
do
	for _, pipe_key in ipairs{"push", "pushGeneric", "doThread"} do
		local pipe = resetPipe()
		local orig_m = Pipe[pipe_key]
		local inst_called = false
		pipe[pipe_key] = function(self, ...)
			inst_called = true
			return orig_m(self, ...)
		end
		local opts = {snapshot_zone = zone, receipt = {}}
		attempts = 0
		local copy = pipe:push("slot", "game", game, nil, nil, opts)
		assert(pipe:drainHeadless(2500) and inst_called and opts.receipt.result == true)
		assertFullFallback(copy, "instance pipe." .. pipe_key)
	end
	for _, pipe_key in ipairs{"push", "pushGeneric", "doThread"} do
		local orig_cls = Pipe[pipe_key]
		local cls_called = false
		Pipe[pipe_key] = function(self, ...)
			cls_called = true
			local res = orig_cls(self, ...)
			if pipe_key == "push" and type(res) == "table" and rawget(res, "__CLASSNAME") == "mod.class.Game" then
				local actors = res.level:getEntitiesList("actor")
				assert(type(actors) == "table" and #actors == 25 and actors ~= live_el.actor)
			end
			return res
		end
		local ok_cls, cls_err = pcall(function()
			attempts = 0
			archives["/save/slot/game.teag"] = nil
			local copy, p = request()
			assert(savefile_pipe:drainHeadless(2500) and cls_called)
			assert(p.receipt and p.receipt.result == true and archives["/save/slot/game.teag"].main)
			assertFullFallback(copy, "class SavefilePipe." .. pipe_key)
		end)
		Pipe[pipe_key] = orig_cls
		if not ok_cls then
			consumer_failures[#consumer_failures + 1] = "class SavefilePipe." .. pipe_key .. ": " .. tostring(cls_err)
		end
	end
end
assert(#consumer_failures == 0, "\n" .. table.concat(consumer_failures, "\n"))
assertRejectedWhen(Savefile, "addToProcess", Savefile.close, "Savefile.addToProcess cross-assigned")
assertRejectedWhen(Savefile, "getFileName", Savefile.nameSaveGame, "Savefile.getFileName cross-assigned")

for _, key in ipairs{"getSaveDescription", "isLoadable", "isTainted", "getPlayer", "findMember"} do
	local owner = (key == "findMember") and party or game
	local original = owner[key]
	local checked = false
	owner.level_ref = level21
	owner[key] = function(self, ...)
		if self ~= owner then
			assert(self.level_ref.entities_list and #self.level_ref.entities_list.actor == 25)
			assert(self.level_ref.entities_list ~= live_el)
			checked = true
		end
		return original(self, ...)
	end
	local copy = request()
	assert(savefile_pipe:drainHeadless(2500) and checked)
	assertFullFallback(copy, "overridden " .. key)
	owner[key] = nil
	owner.level_ref = nil
end

-- Dynamic Infinite Dungeon definitions, desktop mode, charsheet export, and standalone pipe:push calls.
for _, mode in ipairs{"implicit", "explicit", "no_reload"} do
	Zone:enableLastPersistZones(3)
	local def = loadfile(base .. "zone.lua")()
	if mode == "explicit" then
		def.reload_lists = true
	elseif mode == "no_reload" then
		def.reload_lists = false
		for key in pairs(lists) do def[key] = {BASE = Entity.new{name = key}} end
	end
	game.zone = Tome.new("infinite-dungeon", def)
	game.zone._no_save_fields = zone._no_save_fields
	assertFullFallback(request(), "dynamic zone " .. mode)
end
game.zone = zone

if not browser then
	android = false
	assertFullFallback(request(), "desktop fallback")
	android = true
end

do
	local exported
	party.setPlayer = noop
	player.saveUUID = function() exported = game end
	config.settings.tome.upload_charsheet = true
	local copy = request()
	assertFullFallback(copy, "upload_charsheet clone")
	assertFullFallback(exported, "upload_charsheet _G.game")
	config.settings.tome.upload_charsheet = false
	party.setPlayer, player.saveUUID = nil, nil
end

do
	local opts = {snapshot_zone = zone, receipt = {}}
	assertFullFallback(resetPipe():push("slot", "game", game), "standalone push game")
	local pushed_level = resetPipe():push("slot", "level", game.level, nil, nil, opts)
	assert(pushed_level.entities_list and pushed_level.entities_list ~= live_el)
	assert(#pushed_level.entities_list.actor == 25)
end

-- Mixed hotfix compatibility:
-- (a) B155d 3-argument caller into B156 class.cloneForZoneSave(root, zone, standard)
--     must keep Level.entities_list while omitting only the 4 Zone lists, with identical call order.
do
	local first, second = {}, {}
	local synthetic = Game.castAs{first, second}
	local visits = 0
	assert(not class.cloneForZoneSave(synthetic, zone, function(o)
		visits = visits + 1
		assert(o ~= second)
		return o ~= first
	end))
	assert(visits == 2)

	local b155_copy = assert(class.cloneForZoneSave(game, zone, function() return true end))
	assert(b155_copy.zone.npc_list == nil)
	assert(b155_copy.level.entities_list and b155_copy.level.entities_list ~= live_el)
	assert(#b155_copy.level.entities_list.actor == 25)

	-- Invalid 4th level arguments must conservatively return nil without erroring.
	assert(class.cloneForZoneSave(game, zone, function() return true end, false) == nil)
	assert(class.cloneForZoneSave(game, zone, function() return true end, game) == nil)
	assert(class.cloneForZoneSave(game, zone, function() return true end, zone) == nil)
end

-- (b) B156 SavefilePipe calling an older B155d 3-argument class.cloneForZoneSave(root, zone, standard).
do
	local real_clone_fn = class.cloneForZoneSave
	local received_args = 0
	class.cloneForZoneSave = function(r, z, std, ...)
		received_args = 3 + select("#", ...)
		assert(r == game and z == zone and type(std) == "function")
		return real_clone_fn(r, z, std)
	end
	local mixed_copy = request()
	class.cloneForZoneSave = real_clone_fn
	assert(received_args >= 3)
	assert(mixed_copy.zone.npc_list == nil)
	assert(mixed_copy.level.entities_list and mixed_copy.level.entities_list ~= live_el)
end

-- 8. B156b: Vanilla /data/general/events/cultists.lua pair on Infinite Dungeon Zone
-- (active floor, carried-over subsequent floors, cold save/reload, line-offset resilience,
-- structural drift fallback, class overrides, untrusted negative cases without state
-- pollution, and confirmation that B155 Zone:loaded() / canRestoreListFilter is NOT relaxed).
do
	local orig_talents = package.loaded["engine.interface.ActorTalents"]
	package.loaded["engine.interface.ActorTalents"] = setmetatable({}, {__index = function(_, k) return k end})
	mod.class.NPC, mod.class.Grid, mod.class.Object, mod.class.Trap = Entity, Entity, Entity, Entity
	colors.OLIVE_DRAB, colors.ORCHID, colors.VIOLET, colors.SLATE = {1, 1, 1}, {1, 1, 1}, {1, 1, 1}, {1, 1, 1}
	setmetatable(resolvers, {__index = function() return function() return nil end end})
	Entity.altered = noop
	Entity.removeAllMOs = noop
	Entity.move = function(self, x, y) self.x, self.y = x, y end
	Entity.added = noop
	Entity.check = noop
	Entity.getRankLevelAdjust = function() return 0 end

	local function buildCultistEventFloor(lev_num)
		local m = Map.new(12, 12)
		m:addPathString("return {block_move=false}")
		for x = 0, 11 do
			for y = 0, 11 do
				m(x, y, Map.TERRAIN, zone.grid_list.BASE:cloneFull())
			end
		end
		local lv = Level.new(lev_num, m)
		lv.id = zone.short_name .. "-" .. lev_num
		lv.data = zone:getLevelData(lev_num)
		lv.default_up, lv.default_down = {x = 0, y = 0}, {x = 11, y = 11}
		lv.spots = {}
		populateLevelGenerationLists(lv, zone)
		lv.entities[player.uid] = player
		lv.e_array[1] = player
		return lv
	end

	-- Execute the real unmodified game/modules/tome/data/general/events/cultists.lua
	-- in GameState:startEvents' exact setfenv environment.
	local level31 = buildCultistEventFloor(31)
	local prev_level = game.level
	game.level = level31
	local spots = {{4, 4}, {4, 6}, {4, 8}, {6, 4}, {6, 6}, {8, 4}, {8, 6}}
	local orig_rng_range = rng.range
	local coord_step = 0
	rng.range = function(lo, hi)
		if lo == 3 and hi == 8 then
			coord_step = coord_step + 1
			local pair_idx = math.floor((coord_step - 1) / 2) % #spots + 1
			return (coord_step % 2 == 1) and spots[pair_idx][1] or spots[pair_idx][2]
		end
		return lo
	end
	game.state.doneEvent = function() return false end
	game.state.canEventGrid = function(_, lv, x, y)
		local t = lv.map(x, y, Map.TERRAIN)
		return t ~= nil and not t.is_monolith
	end

	local cultists_main, cultists_src = chunk("game/modules/tome" .. cultists_vpath, cultists_vpath)
	local event_env = setmetatable({
		level = game.level,
		zone = game.zone,
		event_id = "cultists",
		params = nil,
		Map = Map,
	}, {__index = _G})
	setfenv(cultists_main, event_env)
	assert(cultists_main() == true)
	rng.range = orig_rng_range

	local real_prev = assert(rawget(zone, "cultist_event_on_turn"))
	local real_handler = assert(rawget(zone, "on_turn"))
	local real_levels = assert(rawget(zone, "cultist_event_levels"))
	local base_prev_info = debug.getinfo(real_prev, "S")
	local base_handler_info = debug.getinfo(real_handler, "S")
	local base_prev_line = assert(base_prev_info.linedefined)
	local base_handler_line = assert(base_handler_info.linedefined)
	assert(real_levels[31] == true and base_prev_info.source == "@" .. cultists_vpath)
	assert(base_handler_info.source == "@" .. cultists_vpath)
	assert(base_prev_line >= 1 and base_prev_info.lastlinedefined == base_prev_line)
	assert(base_handler_line == base_prev_line + 1 and base_handler_info.lastlinedefined > base_handler_line)
	assert(level31.event_cultists and level31.event_cultists.sacrifice == 0 and level31.event_cultists.kill == 0)

	-- Extract the other functions compiled from the exact real cultists.lua source
	-- (cultist.on_die, local check(x, y), and boss.on_die) via statement/function markers.
	local real_cultist_on_die = nil
	for _, e in pairs(level31.entities) do
		if e.is_cultist_event and type(e.on_die) == "function" then
			real_cultist_on_die = e.on_die
			break
		end
	end
	assert(type(real_cultist_on_die) == "function" and debug.getinfo(real_cultist_on_die, "S").source == "@" .. cultists_vpath)

	local src_lines = {}
	for line in (cultists_src .. "\n"):gmatch("(.-)\n") do src_lines[#src_lines + 1] = line end
	local check_start, check_end = nil, nil
	for idx, line in ipairs(src_lines) do
		if not check_start and line:find("^%s*local%s+function%s+check%s*%(") then
			check_start = idx
		elseif check_start and line:find("^end%s*$") then
			check_end = idx
			break
		end
	end
	assert(check_start and check_end and check_end > check_start and check_end < base_prev_line)
	local check_snippet = string.rep("\n", check_start - 1)
		.. table.concat(src_lines, "\n", check_start, check_end) .. "\nreturn check"
	local real_check_fn = assert(loadstring(check_snippet, "@" .. cultists_vpath))()
	local check_info = debug.getinfo(real_check_fn, "Su")
	assert(type(real_check_fn) == "function" and (check_info.nparams == nil or check_info.nparams == 2)
		and check_info.linedefined == check_start and check_info.lastlinedefined == check_end)
	local boss_die_line = nil
	for idx, line in ipairs(src_lines) do
		if line:find("m%.on_die%s*=") and line:find("EVENT_CULTISTS", 1, true) then boss_die_line = idx break end
	end
	assert(boss_die_line and boss_die_line > base_handler_line)
	local boss_snippet = string.rep("\n", boss_die_line - 1)
		.. (src_lines[boss_die_line]:gsub("^%s*m%.on_die%s*=%s*", "return "))
	local real_boss_on_die = assert(loadstring(boss_snippet, "@" .. cultists_vpath))()
	local boss_info = debug.getinfo(real_boss_on_die, "Su")
	assert(type(real_boss_on_die) == "function" and (boss_info.nparams == nil or boss_info.nparams == 1) and boss_info.linedefined == boss_die_line)
	local fresh_main_chunk = (chunk("game/modules/tome" .. cultists_vpath, cultists_vpath))

	-- 8a. Active floor 31 (where cultists event is live): snapshot must prune both
	-- Zone prototype lists and current Level.entities_list while preserving the event
	-- callbacks, floor set, cultists, monoliths, retry, archive equivalence, and cold reload.
	do
		local full31, full31_nb = game:cloneForSave()
		attempts = 0
		local slim31, p31 = request()
		assert(slim31.zone.npc_list == nil and slim31.level.entities_list == nil, "B156b active cultist floor was not pruned")
		assert(p31.nb_objects == full31_nb - 105, ("expected %d->%d, got %d"):format(full31_nb, full31_nb - 105, p31.nb_objects))
		assert(slim31.zone.cultist_event_on_turn == real_prev and slim31.zone.on_turn == real_handler)
		assert(slim31.zone.cultist_event_levels and slim31.zone.cultist_event_levels ~= real_levels and slim31.zone.cultist_event_levels[31] == true)
		assert(slim31.level.event_cultists and slim31.level.event_cultists.kill == 0)
		assert(savefile_pipe:drainHeadless(2500))
		assert(attempts == 2 and p31.receipt and p31.receipt.result == true)

		records = {}
		assert(serializeArchive(full31, "/save/slot/full31.teag") == serializeArchive(slim31, "/save/slot/game.teag"))
		assertEquivalentSaved(full31, slim31)

		-- Cold reload floor 31 archive and verify deserialized cultists callbacks still
		-- work AND remain eligible for B156 pruning on subsequent saves.
		local live_game = game
		local viewer, faction = Map.actor_player, Map.view_faction
		local sf = Savefile.new("slot")
		local loaded31, delay31 = sf:loadGame()
		assert(loaded31 and type(delay31) == "function")
		game = loaded31
		delay31()
		sf:close()
		loaded31.log, loaded31.registerHighscore, loaded31.takeScreenshot = noop, noop, noop

		assert(loaded31.zone.cultist_event_levels and loaded31.zone.cultist_event_levels[31] == true)
		assert(type(loaded31.zone.cultist_event_on_turn) == "function" and loaded31.zone.cultist_event_on_turn ~= real_prev)
		assert(type(loaded31.zone.on_turn) == "function" and loaded31.zone.on_turn ~= real_handler)
		assert(rawequal(getfenv(loaded31.zone.on_turn), _G) and rawequal(getfenv(loaded31.zone.cultist_event_on_turn), _G))
		loaded31.level.turn_counter = 50
		loaded31.zone.on_turn()
		assert(loaded31.level.turn_counter == 49)

		populateLevelGenerationLists(loaded31.level, loaded31.zone)
		local _, loaded31_full_nb = loaded31:cloneForSave()
		local resaved31, resaved31_p = request()
		assert(resaved31.zone.npc_list == nil and resaved31.level.entities_list == nil)
		assert(resaved31_p.nb_objects < loaded31_full_nb)
		game = live_game
		Map.actor_player, Map.view_faction = viewer, faction
	end

	-- 8b. Subsequent floor 35 carry-over (cultists spawned on 31, player descended to 35):
	-- both initial save and in-place re-save on floor 35 must prune, match full archive, and survive cold reload.
	local level35, spawned35 = buildActiveLevel(35)
	game.level = level35
	do
		for pass = 1, 2 do
			local full35, full35_nb = game:cloneForSave()
			attempts = 0
			local slim35, p35 = request()
			assert(slim35.zone.npc_list == nil and slim35.level.entities_list == nil, "B156b floor 35 pass " .. pass)
			assert(p35.nb_objects == full35_nb - 105)
			assert(slim35.zone.cultist_event_levels[31] == true and not slim35.zone.cultist_event_levels[35])
			assert(savefile_pipe:drainHeadless(2500) and attempts == 2 and p35.receipt.result == true)
			records = {}
			assert(serializeArchive(full35, "/save/slot/full35.teag") == serializeArchive(slim35, "/save/slot/game.teag"))
			assertEquivalentSaved(full35, slim35)
		end

		local live_game = game
		local viewer, faction = Map.actor_player, Map.view_faction
		local sf = Savefile.new("slot")
		local loaded35, delay35 = sf:loadGame()
		game = loaded35
		delay35()
		sf:close()
		loaded35.log, loaded35.registerHighscore, loaded35.takeScreenshot = noop, noop, noop
		assert(loaded35.level.level == 35 and loaded35.zone.cultist_event_levels[31] == true)
		loaded35.zone.on_turn()
		populateLevelGenerationLists(loaded35.level, loaded35.zone)
		local cold_snap35 = request()
		assert(cold_snap35.zone.npc_list == nil and cold_snap35.level.entities_list == nil)
		game = live_game
		Map.actor_player, Map.view_faction = viewer, faction
	end

	-- 8c. Line-offset resilience vs internal structural drift on the real cultists.lua event-tail block.
	local tail_start = nil
	for idx, line in ipairs(src_lines) do
		if line:find("game.zone.cultist_event_levels =", 1, true) then tail_start = idx break end
	end
	assert(tail_start and tail_start >= 1 and tail_start < base_prev_line)
	local function compileCultistTail(prefix_newlines, insert_gap_between_pair, chunk_name)
		local body = {}
		for idx = tail_start, #src_lines do
			body[#body + 1] = src_lines[idx]
			if insert_gap_between_pair and src_lines[idx]:find("game.zone.cultist_event_on_turn = game.zone.on_turn", 1, true) then
				body[#body + 1] = ""
			end
		end
		local code = string.rep("\n", prefix_newlines) .. table.concat(body, "\n")
		local fn = assert(loadstring(code, chunk_name or ("@" .. cultists_vpath)))
		local tmp_zone = {}
		local saved_zone = game.zone
		game.zone = tmp_zone
		setfenv(fn, setmetatable({
			level = {level = 31},
			zone = tmp_zone,
			event_id = "cultists",
			params = nil,
			Map = Map,
		}, {__index = _G}))
		local ok, res = pcall(fn)
		game.zone = saved_zone
		assert(ok and res == true, tostring(res))
		return tmp_zone.cultist_event_on_turn, tmp_zone.on_turn, tmp_zone.cultist_event_levels
	end

	do
		-- Unshifted tail extraction must match the full chunk's dynamic callback line baseline.
		local unshifted_prev, unshifted_handler = compileCultistTail(tail_start - 1, false)
		assert(debug.getinfo(unshifted_prev, "S").linedefined == base_prev_line)
		assert(debug.getinfo(unshifted_handler, "S").linedefined == base_handler_line)

		-- Shifted by +19 lines above the block (relative to the dynamic callback baseline): remains eligible.
		local shift_delta = 19
		local sh_prev, sh_handler, sh_levels = compileCultistTail(tail_start - 1 + shift_delta, false)
		local sh_prev_line = debug.getinfo(sh_prev, "S").linedefined
		local sh_handler_line = debug.getinfo(sh_handler, "S").linedefined
		assert(sh_prev_line == base_prev_line + shift_delta)
		assert(sh_handler_line == base_handler_line + shift_delta and sh_handler_line == sh_prev_line + 1)
		zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = sh_prev, sh_handler, sh_levels
		local shifted_snap = request()
		assert(shifted_snap.zone.npc_list == nil and shifted_snap.level.entities_list == nil)

		-- Structural drift inserting an extra line between the two callback definitions: safely falls back to full clone.
		local dr_prev, dr_handler, dr_levels = compileCultistTail(tail_start - 1, true)
		local dr_prev_line = debug.getinfo(dr_prev, "S").linedefined
		local dr_handler_line = debug.getinfo(dr_handler, "S").linedefined
		assert(dr_prev_line == base_prev_line and dr_handler_line == dr_prev_line + 2)
		zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = dr_prev, dr_handler, dr_levels
		assertFullFallback(request(), "line gap between cultists pair")
		zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = real_prev, real_handler, real_levels
	end

	-- 8d. Negative probes: mixed sources, same-script other functions, one-sided fields,
	-- bad chunknames, stripped bytecode, missing VFS source, tampered fenv, metatables,
	-- and class-level overrides on Tome / Zone. Must NEVER execute unknown callbacks or
	-- pollute player / level / zone state.
	do
		local side_effects = 0
		local orig_player_hp, orig_turn = player.life, game.turn
		local function poison()
			side_effects = side_effects + 1
			player.polluted = true
			error("unexpected callback execution during snapshot guard")
		end
		local function checkCleanReject(label)
			assertFullFallback(request(), label)
			assert(side_effects == 0 and player.polluted == nil and player.life == orig_player_hp and game.turn == orig_turn, label)
		end

		-- Pre-existing on_turn chained into cultist_event_on_turn, or later event wrapping on_turn.
		zone.cultist_event_on_turn = zone.ambient_music
		checkCleanReject("pre-existing static callback in cultist_event_on_turn")
		zone.cultist_event_on_turn = poison
		checkCleanReject("addon callback in cultist_event_on_turn")
		zone.cultist_event_on_turn = real_prev

		zone.on_turn = poison
		checkCleanReject("addon callback wrapping on_turn")
		zone.on_turn = assert(loadstring("return function() end", "@/data/general/events/meteor.lua"))()
		checkCleanReject("meteor.lua callback in on_turn")
		zone.on_turn = real_handler

		-- Extra callback or misplaced cultists callback on another Zone key.
		zone.on_leave = real_prev
		checkCleanReject("cultist_event_on_turn copied to zone.on_leave")
		zone.on_leave = real_handler
		checkCleanReject("cultist on_turn copied to zone.on_leave")
		zone.on_leave = poison
		checkCleanReject("unknown zone.on_leave alongside valid cultist pair")
		zone.on_leave = nil
		local orig_post = zone.post_process_end
		zone.post_process_end = real_prev
		checkCleanReject("zone.post_process_end replaced by cultist function")
		zone.post_process_end = orig_post

		-- Swapped, aliased, and same-script (@/data/general/events/cultists.lua) other functions.
		zone.cultist_event_on_turn, zone.on_turn = real_handler, real_prev
		checkCleanReject("swapped cultist pair")
		zone.cultist_event_on_turn, zone.on_turn = real_prev, real_prev
		checkCleanReject("duplicated real_prev")
		zone.cultist_event_on_turn, zone.on_turn = real_handler, real_handler
		checkCleanReject("duplicated real_handler")

		for label, other_fn in pairs{
			main_chunk = fresh_main_chunk,
			local_check = real_check_fn,
			cultist_on_die = real_cultist_on_die,
			boss_on_die = real_boss_on_die,
		} do
			zone.cultist_event_on_turn, zone.on_turn = other_fn, real_handler
			checkCleanReject("same-script " .. label .. " in cultist_event_on_turn")
			zone.cultist_event_on_turn, zone.on_turn = real_prev, other_fn
			checkCleanReject("same-script " .. label .. " in on_turn")
		end

		-- Synthetic functions with @/data/general/events/cultists.lua chunkname but wrong shape
		-- (upvalues, params, vararg, multi-line prev, short handler, active line on header).
		local upval_pair = assert(loadstring([[
local captured = 1
return function() return captured end,
function()
]] .. string.rep("\tlocal x = 1\n", 90) .. "end", "@" .. cultists_vpath))
		local up_p, up_h = upval_pair()
		zone.cultist_event_on_turn, zone.on_turn = up_p, up_h
		checkCleanReject("upvalue in cultist_event_on_turn")

		local short_pair = assert(loadstring("return function() end,\nfunction()\n\tlocal x = 1\nend", "@" .. cultists_vpath))
		local sh_p, sh_h = short_pair()
		zone.cultist_event_on_turn, zone.on_turn = sh_p, sh_h
		checkCleanReject("short handler in cultists chunk")

		local vararg_pair = assert(loadstring("return function(...) end,\nfunction()\n" .. string.rep("\tlocal x = 1\n", 90) .. "end", "@" .. cultists_vpath))
		local va_p, va_h = vararg_pair()
		zone.cultist_event_on_turn, zone.on_turn = va_p, va_h
		checkCleanReject("vararg cultist_event_on_turn")

		local param_pair = assert(loadstring("return function(x) end,\nfunction()\n" .. string.rep("\tlocal y = 1\n", 90) .. "end", "@" .. cultists_vpath))
		local pa_p, pa_h = param_pair()
		zone.cultist_event_on_turn, zone.on_turn = pa_p, pa_h
		checkCleanReject("parameterized cultist_event_on_turn")

		local param_handler_pair = assert(loadstring("return function() end,\nfunction(x)\n" .. string.rep("\tlocal y = 1\n", 90) .. "end", "@" .. cultists_vpath))
		local ph_p, ph_h = param_handler_pair()
		zone.cultist_event_on_turn, zone.on_turn = ph_p, ph_h
		checkCleanReject("parameterized cultist on_turn")

		-- Wrong virtual chunk paths, stripped bytecode, missing VFS file, and tampered fenv.
		for _, bad_chunk in ipairs{
			"@game/modules/tome/data/general/events/cultists.lua",
			"/data/general/events/cultists.lua",
			"@/data-addon/general/events/cultists.lua",
		} do
			local bp, bh, bl = compileCultistTail(tail_start - 1, false, bad_chunk)
			zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = bp, bh, bl
			checkCleanReject("bad chunkname " .. bad_chunk)
		end
		zone.cultist_event_levels = real_levels

		local function stripBytecode(fn)
			local dumped = string.dump(fn, true)
			local loaded = assert(loadstring(dumped))
			if debug.getinfo(loaded, "S").source ~= "@" .. cultists_vpath then return loaded end
			-- Stock Lua 5.1 ignores string.dump's strip flag; clear source and line range in the header.
			local endian, int_sz, size_t_sz = dumped:byte(7, 9)
			local slen = 0
			if endian == 1 then
				for i = size_t_sz - 1, 0, -1 do slen = slen * 256 + dumped:byte(13 + i) end
			else
				for i = 0, size_t_sz - 1 do slen = slen * 256 + dumped:byte(13 + i) end
			end
			local stripped = dumped:sub(1, 12)
				.. string.rep("\0", size_t_sz + int_sz * 2)
				.. dumped:sub(13 + size_t_sz + slen + int_sz * 2)
			return assert(loadstring(stripped))
		end
		zone.cultist_event_on_turn = stripBytecode(real_prev)
		zone.on_turn = real_handler
		checkCleanReject("stripped cultist_event_on_turn")
		zone.cultist_event_on_turn = real_prev
		zone.on_turn = stripBytecode(real_handler)
		checkCleanReject("stripped on_turn")
		zone.on_turn = real_handler

		cultists_vfs_present = false
		checkCleanReject("missing VFS /data/general/events/cultists.lua")
		cultists_vfs_present = true

		local fenv_handler = assert(loadstring(string.dump(real_handler)))
		setfenv(fenv_handler, setmetatable({game = {}}, {__index = _G}))
		zone.on_turn = fenv_handler
		checkCleanReject("tampered fenv shadowing game")
		setfenv(fenv_handler, _G)
		zone.on_turn = fenv_handler
		-- real_prev still has event_env ~= _G while fenv_handler has _G -> mismatched pair envs!
		checkCleanReject("mismatched fenv between prev and handler")
		zone.on_turn = real_handler

		-- One-sided / non-function / malformed or metatable-bearing cultist_event_levels.
		zone.cultist_event_on_turn = nil
		checkCleanReject("missing cultist_event_on_turn")
		zone.cultist_event_on_turn = real_prev
		zone.on_turn = nil
		checkCleanReject("missing on_turn")
		zone.on_turn = real_handler
		zone.cultist_event_levels = nil
		checkCleanReject("missing cultist_event_levels")

		zone.cultist_event_on_turn, zone.on_turn = nil, nil
		zone.cultist_event_levels = {[31] = true}
		checkCleanReject("dangling cultist_event_levels without callbacks")
		zone.cultist_event_levels = nil
		zone.on_turn = 123
		checkCleanReject("non-function on_turn on static zone")
		zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = real_prev, real_handler, real_levels

		local huge_levels = {}
		for i = 1, 65 do huge_levels[i] = true end
		for idx, bad_levels in ipairs{
			{},
			{[0] = true},
			{[-3] = true},
			{[31.5] = true},
			{[math.huge] = true},
			{["31"] = true},
			{[31] = 1},
			{[31] = false},
			{[31] = poison},
			{[31] = true, __CLASSNAME = "engine.Entity"},
			{[31] = true, __ATOMIC = true},
			{[31] = true, __SAVEINSTEAD = {}},
			setmetatable({[31] = true}, {__pairs = poison}),
			huge_levels,
		} do
			zone.cultist_event_levels = bad_levels
			checkCleanReject("bad cultist_event_levels #" .. idx)
		end
		-- Functional __index / protected __metatable on cultist_event_levels must reject
		-- before invoking __index, so fallback makes no more lookups than cloneForSave().
		for _, mt_levels in ipairs{
			setmetatable({[31] = true}, {__index = metaTrap}),
			setmetatable({[31] = true}, {__metatable = {}, __index = metaTrap}),
		} do
			zone.cultist_event_levels = mt_levels
			total_index_calls = 0
			game:cloneForSave()
			local baseline_calls = total_index_calls
			total_index_calls = 0
			checkCleanReject("metatable cultist_event_levels")
			assert(total_index_calls == baseline_calls and trap_reads == 0)
		end
		zone.cultist_event_levels = setmetatable({[31] = true}, {__metatable = false, __index = poison})
		assert(Zone.canSkipDungeonLists(zone, function() return true end) == false and side_effects == 0)
		zone.cultist_event_levels = real_levels

		-- Class-level overrides on Tome (mod.class.Zone) and Zone (engine.Zone), both
		-- while shadowed by valid raw triad on zone AND when inherited onto a static zone.
		for _, cls_tbl in ipairs{Tome, Zone} do
			for k, v in pairs{
				on_turn = real_handler,
				cultist_event_on_turn = real_prev,
				cultist_event_levels = {[31] = true},
				on_loaded = poison,
				on_enter = poison,
				on_leave = poison,
			} do
				rawset(cls_tbl, k, v)
				checkCleanReject("shadowed class override " .. tostring(cls_tbl._NAME) .. "." .. k)
				rawset(cls_tbl, k, nil)
			end
		end
		zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = nil, nil, nil
		for _, cls_tbl in ipairs{Tome, Zone} do
			rawset(cls_tbl, "cultist_event_on_turn", real_prev)
			rawset(cls_tbl, "on_turn", real_handler)
			rawset(cls_tbl, "cultist_event_levels", {[31] = true})
			checkCleanReject("inherited triad on " .. tostring(cls_tbl._NAME))
			rawset(cls_tbl, "cultist_event_on_turn", nil)
			rawset(cls_tbl, "on_turn", nil)
			rawset(cls_tbl, "cultist_event_levels", nil)
		end
	end

	-- 8e. Confirm B155 Zone:loaded() / canRestoreListFilter is NOT relaxed for legacy
	-- unfiltered Zone archives that contain the cultists callback pair.
	do
		local pure_legacy = zone:cloneFull()
		pure_legacy._no_save_fields = nil
		pure_legacy:loaded()
		assert(not pure_legacy.__keep_zone_lists and pure_legacy._no_save_fields.npc_list == true)

		local cultist_legacy = zone:cloneFull()
		cultist_legacy._no_save_fields = nil
		cultist_legacy.cultist_event_on_turn = real_prev
		cultist_legacy.on_turn = real_handler
		cultist_legacy.cultist_event_levels = {[31] = true}
		cultist_legacy:loaded()
		assert(cultist_legacy.__keep_zone_lists == true)
		for key in pairs(lists) do
			assert(cultist_legacy._no_save_fields[key] == nil, "canRestoreListFilter was unexpectedly relaxed for " .. key)
		end
	end

	-- Restore base fixture cleanly.
	game.entities[spawned35.uid] = nil
	zone.cultist_event_on_turn, zone.on_turn, zone.cultist_event_levels = nil, nil, nil
	game.level = prev_level
	game.state.doneEvent, game.state.canEventGrid = nil, nil
	setmetatable(resolvers, nil)
	mod.class.NPC, mod.class.Grid, mod.class.Object, mod.class.Trap = nil, nil, nil, nil
	package.loaded["engine.interface.ActorTalents"] = orig_talents
end

-- 9. B156c boundary checks: real-metatable fast path, boolean-false fields,
-- prototype-chain depth boundary, and external cloneForZoneSave inspect deduplication.
do
	local old_state = game.state
	local redirect_target = {marker = "b156c_target"}
	local redirect_trigger = {__ATOMIC = true, __SAVEINSTEAD = redirect_target}

	-- 9a. Protected __metatable = false (where getmetatable(o) returns false, while
	-- debug.getmetatable(o) returns the real metatable) and __metatable = {} spoofing
	-- must never pass the metatable-free fast path or invoke __index inside dungeonSnapshot.
	-- Note: game.cloneForSave is kept untouched so dungeonSnapshot always passes saveClone.
	do
		local spoof_calls = 0
		local spoof_false = setmetatable({plain_key = 1}, {
			__metatable = false,
			__index = function()
				spoof_calls = spoof_calls + 1
			end,
		})
		assert(getmetatable(spoof_false) == false and debug.getmetatable(spoof_false) ~= nil)

		local function checkFalseMetatableSpoof(setup_fn, label)
			setup_fn()
			spoof_calls = 0
			local ok_base, err_base = pcall(game.cloneForSave, game)
			local base_calls = spoof_calls
			assert(not ok_base and base_calls == 2, label .. " baseline")

			spoof_calls = 0
			local pipe = resetPipe()
			local ok_push, err_push = pcall(pipe.push, pipe, "slot", "game", game, nil, nil, {snapshot_zone = zone, receipt = {}})
			live_el.b156c_spoof = nil
			game.state = old_state
			-- dungeonSnapshot must reject before indexing spoof_false (0 calls), so fallback
			-- cloneForSave() makes the exact same 2 lookups before setmetatable(n, false) errors.
			assert(not ok_push and err_push == err_base and spoof_calls == base_calls,
				("%s: calls=%d vs base=%d"):format(label, spoof_calls, base_calls))
		end

		checkFalseMetatableSpoof(function()
			game.state = {level21, spoof_false}
		end, "retained __metatable=false spoof")

		checkFalseMetatableSpoof(function()
			live_el.b156c_spoof = spoof_false
			game.state = {level21, redirect_trigger}
		end, "skipped entities_list __metatable=false spoof under inspect")

		-- Protected __metatable = {} (where fallback cloneForSave() succeeds) must also make
		-- zero extra __index calls beyond ordinary cloneForSave().
		local box_calls = 0
		local spoof_box = setmetatable({plain_key = 1}, {
			__metatable = {},
			__index = function() box_calls = box_calls + 1 end,
		})
		live_el.b156c_spoof = spoof_box
		game.state = {level21, redirect_trigger}
		box_calls = 0
		game:cloneForSave()
		local base_box_calls = box_calls
		box_calls = 0
		assertFullFallback(request(), "skipped __metatable={} spoof under inspect")
		assert(base_box_calls == 2 and box_calls == base_box_calls)
		live_el.b156c_spoof = nil
		game.state = old_state

		-- Without any redirect in the graph, skipped entities_list is not inspected at all.
		local saved_terrain = level21.map.map[0][Map.TERRAIN]
		level21.map.map[0][Map.TERRAIN] = nil
		spoof_calls = 0
		live_el.b156c_spoof = spoof_false
		local pruned_spoof = request()
		assert(pruned_spoof.level.entities_list == nil and spoof_calls == 0)
		live_el.b156c_spoof = nil
		level21.map.map[0][Map.TERRAIN] = saved_terrain
	end

	-- 9b. Falsiness and non-table edge cases on metatable-free and prototype-backed tables,
	-- exercised simultaneously on retained game.state and inspect-scanned skipped live_el.
	local function checkProbeBothPlaces(factory, expect_pruned, label)
		local ret_probe = factory()
		local skip_probe = factory()
		live_el.b156c_probe = skip_probe
		game.state = {level21, ret_probe, redirect_trigger}
		local full_copy, full_count = game:cloneForSave()
		local snap_copy, snap_entry = request()
		if expect_pruned then
			assert(snap_copy.zone.npc_list == nil and snap_copy.level.entities_list == nil, label .. " expected prune")
			local _, skip_only_nb = class.cloneForSave({probe = skip_probe})
			assert(snap_entry.nb_objects == full_count - 105 - skip_only_nb,
				("%s nb mismatch: got %d vs full %d (skip_probe=%d)"):format(
					label, snap_entry.nb_objects, full_count, skip_only_nb))
		else
			assertFullFallback(snap_copy, label)
			assert(snap_entry.nb_objects == full_count, label .. " fallback count mismatch")
		end
		live_el.b156c_probe = nil
		game.state = old_state
		return snap_copy, full_copy
	end

	-- Raw __CLASSNAME = false without an allowed save method must reject.
	checkProbeBothPlaces(function() return {__CLASSNAME = false} end, false, "raw __CLASSNAME=false without save")

	-- Raw __CLASSNAME = false with allowed save (and nil or Level.onSaving) is accepted;
	-- unknown onSaving is rejected.
	checkProbeBothPlaces(function()
		return {__CLASSNAME = false, save = class.save}
	end, true, "raw __CLASSNAME=false with class.save")
	checkProbeBothPlaces(function()
		return {__CLASSNAME = false, save = class.save, onSaving = Level.onSaving}
	end, true, "raw __CLASSNAME=false with Level.onSaving")
	checkProbeBothPlaces(function()
		return {__CLASSNAME = false, save = class.save, onSaving = function() end}
	end, false, "raw __CLASSNAME=false with unknown onSaving")

	-- Raw __ATOMIC = false does NOT redirect even when __SAVEINSTEAD is present.
	do
		local snap_af, full_af = checkProbeBothPlaces(function()
			return {__ATOMIC = false, __SAVEINSTEAD = {payload = 7}}
		end, true, "raw __ATOMIC=false with plain __SAVEINSTEAD table")
		assert(snap_af.state[2].__ATOMIC == false and snap_af.state[2].__SAVEINSTEAD.payload == 7)
		assert(full_af.state[2].__ATOMIC == false and full_af.state[2].__SAVEINSTEAD.payload == 7)
	end
	checkProbeBothPlaces(function()
		return {__ATOMIC = false, __SAVEINSTEAD = setmetatable({}, {__index = noop})}
	end, false, "raw __ATOMIC=false with functional-metatable child in __SAVEINSTEAD")

	-- Raw __ATOMIC = true with __SAVEINSTEAD = false stays accepted without redirecting;
	-- truthy non-table __SAVEINSTEAD values inside skipped live_el must be rejected by
	-- inspect (falling back to cloneForSave instead of silently returning a pruned copy
	-- or indexing bad_rep.__SAVEINSTEAD inside standard).
	do
		local snap_sf, full_sf = checkProbeBothPlaces(function()
			return {__ATOMIC = true, __SAVEINSTEAD = false, tag = "keep"}
		end, true, "raw __ATOMIC=true with __SAVEINSTEAD=false")
		assert(snap_sf.state[2].tag == "keep" and snap_sf.state[2].__SAVEINSTEAD == false)
		assert(full_sf.state[2].tag == "keep" and full_sf.state[2].__SAVEINSTEAD == false)
	end
	for _, bad_rep in ipairs{true, 42, "not_a_table", noop} do
		live_el.b156c_probe = {__ATOMIC = true, __SAVEINSTEAD = bad_rep}
		game.state = {level21, redirect_trigger}
		local ok_base, err_base = pcall(game.cloneForSave, game)
		assert(not ok_base)
		local pipe = resetPipe()
		local ok_push, err_push = pcall(pipe.push, pipe, "slot", "game", game, nil, nil, {snapshot_zone = zone, receipt = {}})
		live_el.b156c_probe = nil
		game.state = old_state
		assert(not ok_push and err_push == err_base,
			"non-table __SAVEINSTEAD was not rejected to cloneForSave fallback: " .. tostring(bad_rep))
	end

	-- Raw __CLASSNAME = false combined with __ATOMIC = true and valid plain __SAVEINSTEAD redirects cleanly.
	do
		local snap_cf, full_cf = checkProbeBothPlaces(function()
			return {__CLASSNAME = false, __ATOMIC = true, __SAVEINSTEAD = {marker = "atomic_over_false_cname"}, save = class.save}
		end, true, "__CLASSNAME=false with __ATOMIC=true redirect")
		assert(snap_cf.state[2].marker == "atomic_over_false_cname" and full_cf.state[2].marker == "atomic_over_false_cname")
	end

	-- Prototype-backed tables: raw false shadowing prototype __CLASSNAME or __SAVEINSTEAD,
	-- and inherited __CLASSNAME redirect when raw __CLASSNAME is nil.
	do
		local proto_bad_rep = {__ATOMIC = false, __CLASSNAME = "engine.Entity", __SAVEINSTEAD = 99, save = class.save}
		local snap_shadow = checkProbeBothPlaces(function()
			return setmetatable({__CLASSNAME = false, marker = "shadowed_cname"}, {__index = proto_bad_rep})
		end, true, "raw __CLASSNAME=false shadowing prototype __CLASSNAME")
		assert(snap_shadow.state[2].marker == "shadowed_cname")

		local proto_redirect = {__ATOMIC = true, __SAVEINSTEAD = {__SAVEINSTEAD = {}}}
		local snap_rep_false = checkProbeBothPlaces(function()
			return setmetatable({__SAVEINSTEAD = false, marker = "shadowed_rep"}, {__index = proto_redirect})
		end, true, "raw __SAVEINSTEAD=false shadowing chained prototype __SAVEINSTEAD")
		assert(snap_rep_false.state[2].marker == "shadowed_rep" and snap_rep_false.state[2].__SAVEINSTEAD == false)

		local snap_inh, full_inh = checkProbeBothPlaces(function()
			local proto_valid = {__CLASSNAME = "engine.Entity", __SAVEINSTEAD = {marker = "inherited_cname_target"}, save = class.save}
			return setmetatable({}, {__index = proto_valid})
		end, true, "inherited __CLASSNAME one-hop redirect")
		assert(snap_inh.state[2].marker == "inherited_cname_target" and full_inh.state[2].marker == "inherited_cname_target")
	end

	-- 9c. Prototype chain depth boundary in plain() / plainChain():
	-- 15 __index hops (16 tables total) passes; 16 __index hops (17 tables total) rejects.
	local function makeProtoChain(hops)
		local cur = {leaf = true}
		for _ = 1, hops do
			cur = setmetatable({}, {__index = cur})
		end
		return cur
	end
	checkProbeBothPlaces(function() return makeProtoChain(15) end, true, "15-hop prototype chain")
	checkProbeBothPlaces(function() return makeProtoChain(16) end, false, "16-hop prototype chain")

	-- 9d. External class.cloneForZoneSave contract: inspect deduplicates shared tables/keys/replacements
	-- so standard(o) runs at most once per distinct omitted table, preserves depth 128 vs 129, and propagates errors.
	do
		local shared_leaf = {v = 1}
		local shared_rep_target = {v = 2}
		local shared_rep_holder = {__ATOMIC = true, __SAVEINSTEAD = shared_rep_target}
		local omitted_bucket = {}
		for i = 1, 16 do
			omitted_bucket[i] = {a = shared_leaf, b = shared_rep_holder, [shared_leaf] = shared_rep_holder}
		end
		local ext_zone = {npc_list = omitted_bucket}
		local ext_level = {entities_list = {shared = omitted_bucket, leaf = shared_leaf}}
		local ext_ret_target = {ok = true}
		local ext_root = setmetatable({
			[1] = ext_zone,
			[2] = ext_level,
			[3] = {__ATOMIC = true, __SAVEINSTEAD = ext_ret_target},
		}, {__index = class})

		local counts = {}
		local function spyStandard(o)
			if type(o) ~= "table" then return false end
			counts[o] = (counts[o] or 0) + 1
			local rep = (o.__ATOMIC or o.__CLASSNAME) and o.__SAVEINSTEAD
			if rep and rep.__SAVEINSTEAD then return false end
			return true, rep
		end
		local ext_copy = assert(class.cloneForZoneSave(ext_root, ext_zone, spyStandard, ext_level))
		assert(ext_copy[1].npc_list == nil and ext_copy[2].entities_list == nil and ext_copy[3].ok == true)
		assert(counts[shared_leaf] == 1, "expected shared_leaf standard() once, got " .. tostring(counts[shared_leaf]))
		assert(counts[shared_rep_holder] == 1, "expected shared_rep_holder standard() once, got " .. tostring(counts[shared_rep_holder]))
		assert(counts[shared_rep_target] == 1, "expected shared_rep_target standard() once, got " .. tostring(counts[shared_rep_target]))
		assert(counts[omitted_bucket] == 1)

		-- Depth 128 succeeds (even when referencing an already-seen table from depth 128); depth 129 rejects.
		local function buildDepthChain(total_depth, attach_seen_at_leaf)
			local head = {}
			local cur = head
			for _ = 2, total_depth do
				local nxt = {}
				cur[1] = nxt
				cur = nxt
			end
			if attach_seen_at_leaf then cur.back = head end
			return head
		end
		ext_zone.npc_list = buildDepthChain(128, true)
		ext_level.entities_list = {}
		assert(class.cloneForZoneSave(ext_root, ext_zone, spyStandard, ext_level) ~= nil, "depth 128 with seen back-edge should pass")

		ext_zone.npc_list = buildDepthChain(129, false)
		assert(class.cloneForZoneSave(ext_root, ext_zone, spyStandard, ext_level) == nil, "depth 129 should reject")

		-- Non-rejectSnapshot errors inside standard() must propagate unchanged.
		local ok_boom, err_boom = pcall(class.cloneForZoneSave, ext_root, ext_zone, function(o)
			if o == ext_zone then error("custom_standard_boom", 0) end
			return true
		end, ext_level)
		assert(not ok_boom and err_boom == "custom_standard_boom")
	end
end

-- Confirm normal eligible Android ID snapshot still omits both Zone lists and current Level.entities_list.
local final_copy = request()
assert(final_copy.zone.npc_list == nil and final_copy.level.entities_list == nil)
print("B156 level entities_list snapshot tests passed")
