-- Run with luajit tests/open_art_tiles_test.lua. All file and texture probes
-- below use an in-memory filesystem, including probes for the base pack.
package.path = "game/engines/default/?.lua;" .. package.path
local Tiles = require "engine.Tiles"
local Particles = require "engine.Particles"
local base = "/data/gfx/"
local pack = base.."open_art/"
local files, requests = {}, {}
local checks = 0

local function eq(got, expected, label)
	assert(got == expected, ("%s expected %s, got %s"):format(label, tostring(expected), tostring(got)))
	checks = checks + 1
end

local function surface(path)
	return {
		path = path,
		getSize = function() return 64, 64 end,
		glTexture = function() return path, 64, 64 end,
	}
end

local function exists(path)
	requests[#requests+1] = path
	return files[path] ~= nil
end

fs = {exists = exists}
core = {
	display = {
		loadImage = function(path) if exists(path) then return surface(path) end end,
		newFont = function() return {size = function() return 8, 12 end} end,
		newTile = function() return surface("glyph") end,
	},
	particles = {newEmitter = function() return {} end},
}
config = {settings = {cheat = false}}
table.serialize = function() return "" end
local real_loadfile = loadfile
local particle_path = base.."particles/probe.lua"
local arrow_path = base.."particles/arrow.lua"
local arrow_script = "game/modules/tome/data/gfx/particles/arrow.lua"
local fan_path = base.."particles/fan_of_knives.lua"
local fan_script = "game/modules/tome/data/gfx/particles/fan_of_knives.lua"
local dream_path = base.."particles/dreamhammer.lua"
local dream_script = "game/modules/tome/data/gfx/particles/dreamhammer.lua"
local candle_path = base.."particles/candle.lua"
local candle_script = "game/modules/tome/data/gfx/particles/candle.lua"
files[particle_path] = true
files[arrow_path] = true
files[fan_path] = true
files[dream_path] = true
files[candle_path] = true
loadfile = function(path)
	if path == particle_path then return assert(loadstring("return {}, nil, 1, sprite, false")) end
	if path == arrow_path then return assert(real_loadfile(arrow_script)) end
	if path == fan_path then return assert(real_loadfile(fan_script)) end
	if path == dream_path then return assert(real_loadfile(dream_script)) end
	if path == candle_path then return assert(real_loadfile(candle_script)) end
	if path == pack.."aliases.lua" then
		return function()
			local entries = assert(real_loadfile("game/modules/tome/data/gfx/open_art/aliases.lua"))()
			entries.exact["object/alias.png"] = "object/direct.png"
			entries.exact["object/direct.png"] = "object/old.png"
			table.insert(entries.patterns, 1, {"^npc/test_", "npc/shared.png"})
			return entries
		end
	end
	error("Unexpected script load "..path)
end

local function packOnly()
	for _, path in ipairs(requests) do
		eq(path:sub(1, #pack), pack, "out-of-pack probe "..path)
	end
	requests = {}
end

-- The loading screen runs before the map or Game:setupDisplayMode exists.
local function moduleInfo(gfx)
	local info = {config = {settings = {tome = {gfx = gfx}}}}
	setfenv(assert(real_loadfile("game/modules/tome/init.lua")), info)()
	return info
end
local tome = moduleInfo{tiles = "open_art"}
eq(tome.initial_tiles, "open_art", "early pack selection")
eq(moduleInfo{tiles = "customtiles", tiles_custom_dir = "open_art"}.initial_tiles, "open_art", "custom pack selection")
eq(moduleInfo{tiles = "customtiles", tiles_custom_dir = "custom_open_art"}.initial_tiles, nil, "unrelated custom pack")
eq(moduleInfo{tiles = "shockbolt"}.initial_tiles, nil, "base pack selection")
eq(moduleInfo().initial_tiles, nil, "default pack selection")
Tiles.prefix = base..tome.initial_tiles.."/"
for _, tip in ipairs(tome.load_tips) do
	if tip.image then
		local logical = tip.image:match("^/data/gfx/shockbolt/(.+)") or tip.image:match("^/data/gfx/(talents/.+)")
		local target = logical and pack..logical or tip.image
		files[target] = true
		eq(Tiles:loadImage(tip.image).path, target, "loading tip "..tip.image)
		if logical then packOnly() else requests = {} end
	end
end

-- A missing alias file must not disable isolation. Give this case its own
-- Tiles module so the negative alias cache does not affect the other cases.
local no_alias = "tests.open_art_no_alias"
assert(real_loadfile("game/engines/default/engine/Tiles.lua"))(no_alias)
local isolated = package.loaded[no_alias]
isolated.prefix = pack
files[base.."shockbolt/unmapped.png"] = true
eq(isolated:loadImage("shockbolt/unmapped.png"), nil, "missing aliases")
packOnly()

Tiles.prefix = pack
local tiles = Tiles.new(64, 64, nil, nil, true)
engine.Map = {tiles = tiles, tile_w = 64, tile_h = 64}
for _, path in ipairs({"aliases.lua", "object/direct.png", "object/old.png", "npc/shared.png", "effects/burn.png"}) do
	files[pack..path] = true
end
for _, case in ipairs({
	{"shockbolt/object/direct.png", "object/direct.png"},
	{base.."shockbolt/object/alias.png", "object/direct.png"},
	{"shockbolt/npc/test_1.png", "npc/shared.png"},
	{base.."effects/burn.png", "effects/burn.png"},
}) do
	eq(Tiles:hasImage(case[1]), true, "registration "..case[1])
	eq(tiles:loadImage(case[1]).path, pack..case[2], "load "..case[1])
end
for _, path in ipairs({"shockbolt/unmapped.png", "effects/lost.png", "talents/lost.png", "class-icons/lost.png"}) do
	files[base..path] = true
	for _, name in ipairs({path, base..path}) do
		eq(Tiles:hasImage(name), false, "registration miss "..name)
		eq(tiles:loadImage(name), nil, "load miss "..name)
	end
end
packOnly()

-- Packaged games can have a base atlas even when the loose PNG is absent.
local atlas = base.."base-atlas.png"
files[atlas] = true
for _, path in ipairs({"effects/burn.png", "shockbolt/object/alias.png", "shockbolt/unmapped.png"}) do
	Tiles.tilesets[base..path] = {set = atlas}
end
local function texture(path)
	return tiles:get("?", 255, 255, 255, 0, 0, 0, path, nil, false, true)
end
eq(texture("effects/burn.png"), pack.."effects/burn.png", "direct before base atlas")
eq(texture("shockbolt/object/alias.png"), pack.."object/direct.png", "alias before base atlas")
eq(texture(base.."shockbolt/unmapped.png"), "glyph", "missing image uses glyph")
packOnly()

-- Old catalog names must reach the corresponding artifact even when the
-- fallback textures are present and the pack is requested by an absolute path.
for old, name in pairs({
	corpus2 = "corpus", eyal_will = "eyals_will", gloves_crystalline = "gauntlets_crystalline",
}) do
	local prefix = "object/artifact/"
	local target = pack..prefix..name..".png"
	files[target] = true
	eq(texture(base.."shockbolt/"..prefix..old..".png"), target, "legacy alias "..old)
	eq(texture("shockbolt/"..prefix..name..".png"), target, "dedicated sprite "..name)
end
for _, name in ipairs({"transmo_chest", "eye_of_the_dreaming_one"}) do
	local path = "object/artifact/"..name..".png"
	files[pack..path] = true
	eq(texture("shockbolt/"..path), pack..path, "direct legacy path "..name)
end
packOnly()

files[base.."ui/shared.png"] = true
files["/data-addon/gfx/icon.png"] = true
eq(tiles:loadImage("ui/shared.png").path, base.."ui/shared.png", "shared UI")
eq(tiles:loadImage("addon+icon.png").path, "/data-addon/gfx/icon.png", "addon")

local function particle(sprite)
	return Particles.new("probe", 1, {sprite = sprite}).gl_texture
end
files[base.."particle.png"] = true
files[base.."unmapped.png"] = true
requests = {}
eq(particle("shockbolt/object/alias"), pack.."object/direct.png", "particle alias")
eq(particle("shockbolt/unmapped"), base.."particle.png", "particle placeholder")
for _, path in ipairs(requests) do
	assert(path == particle_path or path == base.."particle.png" or path:sub(1, #pack) == pack, path)
end

-- bows.lua uses one logical file for image and proj_image. The inventory and
-- the particle cache must remain independent, including after a pack change.
local quiver = "shockbolt/object/arrow_elm"
files[pack.."object/arrow_elm.png"] = true
files[pack.."object/arrow_s_elm.png"] = true
files[base..quiver..".png"] = true
requests = {}
eq(texture(quiver..".png"), pack.."object/arrow_elm.png", "inventory uses quiver")
-- Fixed ammunition supplies its own proj_image. Both names must bypass
-- the generic artifact pattern and the particle override for base quivers.
local function ammunition(kind, name)
	local stack = "object/artifact/"..name..".png"
	local flight = "object/artifact/"..kind.."_s_"..name
	files[pack..stack] = true
	files[pack..flight..".png"] = true
	eq(texture("shockbolt/"..stack), pack..stack, "inventory "..name)
	local args = {tile = "shockbolt/"..flight, src_x = 4, src_y = 7, proj_x = 3, proj_y = 8}
	eq(Particles.new("arrow", 1, args).gl_texture, pack..flight..".png", "flight "..name)
	eq(texture("shockbolt/"..stack), pack..stack, "inventory after flight "..name)
end
for _, name in ipairs({
	"arkuls_seige_arrows", "hornet_stingers", "quiver_of_domination",
	"quiver_of_the_sun", "the_titans_quiver", "void_quiver",
}) do
	ammunition("arrow", name)
end
for _, name in ipairs({"frozen_shards", "pouch_of_the_subconscious", "star_shot", "wind_worn_shot"}) do
	ammunition("shot", name)
end
files[pack.."object/knife_s_voratun.png"] = true
files[pack.."object/dagger_voratun.png"] = true
local fan_knife = "shockbolt/object/knife_voratun"
files[pack.."object/dream_hammer.png"] = true
eq(texture(fan_knife..".png"), pack.."object/dagger_voratun.png", "dagger before fan")
for _, dir in ipairs({{1,0},{1,1},{0,1},{-1,1},{-1,0},{-1,-1},{0,-1},{1,-1}}) do
	local dx, dy = unpack(dir)
	local args = {tile = quiver, src_x = 4, src_y = 7, proj_x = 4+dx, proj_y = 7+dy}
	local def = setfenv(assert(real_loadfile(arrow_script)), setmetatable(args, {__index = _G}))()
	-- Image-space +Y points down. The tip is lower left on the source sheet.
	local a = math.rad(135 + def.system_rotation)
	local length = math.sqrt(dx*dx + dy*dy)
	eq(math.abs(math.cos(a) * length - dx) < 1e-6, true, "arrow x direction")
	eq(math.abs(math.sin(a) * length - dy) < 1e-6, true, "arrow y direction")
	eq(Particles.new("arrow", 1, args).gl_texture, pack.."object/arrow_s_elm.png", "arrow in flight")
	-- The centre blade in Fan of Knives starts at upper right, 180 degrees
	-- from the arrow and the single thrown steel knife.
	local blade = {tile = fan_knife, dir = math.atan2(dx, -dy) - math.pi / 2, radius = 3}
	local fan = setfenv(assert(real_loadfile(fan_script)), setmetatable(blade, {__index = _G}))()
	local b = math.rad(fan.system_rotation - 45)
	eq(math.abs(math.cos(b) * length - dx) < 1e-6, true, "fan x direction")
	eq(math.abs(math.sin(b) * length - dy) < 1e-6, true, "fan y direction")
	eq(Particles.new("fan_of_knives", 1, blade).gl_texture, pack.."object/knife_s_voratun.png", "fan blade")
	-- The dream hammer uses both the direct swing and the arrow emitter.
	local hammer = {tile = "shockbolt/object/dream_hammer", sx = 4, sy = 7, tx = 4+dx, ty = 7+dy}
	local swing = setfenv(assert(real_loadfile(dream_script)), setmetatable(hammer, {__index = _G}))()
	local angle = math.rad(swing.system_rotation + 135)
	eq(math.abs(math.cos(angle) * length - dx) < 1e-6, true, "hammer x direction")
	eq(math.abs(math.sin(angle) * length - dy) < 1e-6, true, "hammer y direction")
	local expected = pack.."object/dream_hammer.png"
	eq(Particles.new("dreamhammer", 1, hammer).gl_texture, expected, "hammer swing")
	args.tile = hammer.tile
	eq(Particles.new("arrow", 1, args).gl_texture, expected, "hammer throw")
end
eq(texture(quiver..".png"), pack.."object/arrow_elm.png", "quiver after firing")
-- knifes.lua resolves the five inventory daggers through knife_* aliases.
-- The steel knife shares its name with the sprite used by Throwing Knives.
files[pack.."object/knife_s_steel.png"] = true
for _, metal in ipairs({"iron", "steel", "dsteel", "stralite", "voratun"}) do
	local dagger = pack.."object/dagger_"..metal..".png"
	files[dagger] = true
	eq(texture("shockbolt/object/knife_"..metal..".png"), dagger, "inventory "..metal.." dagger")
end
eq(particle("shockbolt/object/knife_steel"), pack.."object/knife_s_steel.png", "throwing knife")
eq(texture("shockbolt/object/knife_steel.png"), pack.."object/dagger_steel.png", "dagger after throwing")
-- Exercise both branches of candle.lua and keep the same model whether or
-- not the shader runs. In the live zones light1 and dark1 have different uses.
package.loaded["engine.Shader"] = {new = function() return {} end}
for _, active in ipairs({true, false}) do
	core.shader = {active = function() return active end}
	for _, kind in ipairs({"light", "dark"}) do
		for n = 1, 3 do
			local id = kind..n
			local sprite = pack.."object/candle_"..id..".png"
			files[sprite] = true
			local candle = Particles.new("candle", 1, {candle_id = id})
			eq(candle.gl_texture, sprite, "candle "..id)
			eq(candle.shader ~= nil, active, "candle shader "..id)
		end
	end
end
for _, path in ipairs(requests) do
	assert(path == arrow_path or path == fan_path or path == dream_path
		or path == candle_path or path == particle_path or path:sub(1, #pack) == pack, path)
end

Tiles.prefix = base.."custom_open_art/"
eq(particle(quiver), base..quiver..".png", "unmodified custom arrow")
eq(tiles:loadImage("shockbolt/unmapped.png").path, base.."shockbolt/unmapped.png", "custom base fallback")
eq(tiles:checkTileset("effects/burn.png"), atlas, "custom base atlas")
eq(particle("shockbolt/unmapped"), base.."shockbolt/unmapped.png", "custom particle")
Tiles.prefix = pack
eq(particle(quiver), pack.."object/arrow_s_elm.png", "pack-specific arrow cache")
eq(particle("shockbolt/unmapped"), base.."particle.png", "pack-specific cache")

-- Web ASCII modes need dialog icons even though map tiles remain glyphs.
files[pack.."talents/probe.png"] = true
for _, mode in ipairs({"ascii", "ascii_full"}) do
	Tiles.prefix = base..mode.."/"
	core.browser = nil
	eq(tiles:hasImage("talents/probe.png"), false, "native "..mode)
	core.browser = {gfx = false}
	eq(tiles:hasImage("talents/probe.png"), true, mode.." icon exists")
	eq(tiles:loadImage("talents/probe.png").path, pack.."talents/probe.png", mode.." dialog icon")
	local map = Tiles.new(16, 16, nil, nil, true)
	map.use_images = false
	eq(map:get("@", 255, 255, 255, 0, 0, 0, "talents/probe.png"), "glyph", mode.." map")
	core.browser.gfx = true
	files[base.."talents/probe.png"] = true
	eq(tiles:loadImage("talents/probe.png").path, base.."talents/probe.png", mode.." local icon first")
	files[base.."talents/probe.png"] = nil
end

-- Only an active local browser overlay falls back for missing Shockbolt files.
Tiles.prefix = base.."shockbolt/"
core.browser = nil
eq(tiles:hasImage("talents/probe.png"), false, "no fallback on desktop")
core.browser = {gfx = false}
eq(tiles:hasImage("talents/probe.png"), false, "no inactive overlay fallback")
core.browser = {gfx = true}
eq(tiles:loadImage("talents/probe.png").path, pack.."talents/probe.png", "web icon fallback")
eq(tiles:hasImage("talents/probe.png"), true, "web existence check")
files[base.."talents/probe.png"] = true
eq(tiles:loadImage("talents/probe.png").path, base.."talents/probe.png", "local base first")
files[Tiles.prefix.."talents/probe.png"] = true
eq(tiles:loadImage("talents/probe.png").path, Tiles.prefix.."talents/probe.png", "local tiles first")
files[pack.."addon+talents/probe.png"] = true
eq(tiles:hasImage("addon+talents/probe.png"), false, "no fallback into add-on paths")
print(("Open Art tile and particle checks passed (%d assertions)"):format(checks))
