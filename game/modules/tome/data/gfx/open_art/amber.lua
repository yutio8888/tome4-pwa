-- Amber Twilight, Web Open Art only. Keep the normal tile resolver for
-- direct hits, addons and particles. These names are checked before the
-- broad cave/, bone/, etc. fallback patterns of the original art pack.
local function aliases(exact)
	local function link(name, target)
		exact["terrain/"..name..".png"] = "terrain/"..target..".png"
	end
	for _,prefix in ipairs{"cave/cave", "bone/bone", "icecave/icecave", "gothic_walls/granite",
		"slimed_walls/granite", "underwater/subsea_granite"} do
		for _,suffix in ipairs{"", "_open", "_vert", "_open_vert", "_vert_north", "_open_vert_north"} do
			link(prefix.."_door1"..suffix, "granite_door1"..suffix)
		end
	end
	for _,prefix in ipairs{"gothic_walls/", "slimed_walls/"} do
		for _,image in ipairs{"stair_up", "stair_down", "stair_up_wild", "marble_floor", "granite_wall3"} do
			link(prefix..image, image)
		end
	end

	link("cave/cave_stairs_down_3_01", "ladder_down")
	link("cave/cave_stairs_up_2_01", "ladder_up")
	link("icecave/icecave_stairs_down_3_01", "crystal_ladder_down")
	link("icecave/icecave_stairs_up_2_01", "crystal_ladder_up")
	link("icecave/icecave_stairs_exit_1_01", "stair_up_wild")
	link("bone/bone_stairs_up_1_01", "stair_up")
	link("bone/bone_stairs_down_1_01", "stair_down")
	link("bone/bone_stairs_exit_1_01", "stair_up_wild")
	link("psicave/psitech_stairs_exit_1_01", "stair_up_wild")
	link("malrok_wall/malrok_malrok_wall_stairs_down2", "stair_down")
	link("malrok_wall/malrok_malrok_wall_stairs_up2", "stair_up")
	link("malrok_wall/malrok_wall_open_doors1", "granite_door1_open")
	link("malrok_wall/malrok_wall_closed_doors1", "granite_door1")
	link("slime/slime_stair_down_01", "stair_down")
	link("slime/slime_stairs_up_left_01", "stair_up")
	exact["tterrain/slime/slime_floor_01.png"] = "terrain/slime/slime_floor_01.png"
	link("slime/slime_wall_V2_5_01", "slimed_walls/slimed_wall_01")
	link("slime/slime_door_hor_closed_lower_01", "granite_door1")
	link("slime/slime_door_hor_open_lower_01", "granite_door1_open")
	link("slime/slime_door_ver_bottom_closed_01", "granite_door1_vert")
	link("slime/slime_door_ver_bottom_open_01", "granite_door1_open_vert")
	-- Our doors already include their trim. These separate overlaid pieces
	-- would otherwise draw a completely opaque slab over the door or player.
	for _,key in ipairs{"slime_door_hor_open_upper", "floor_wall_slime_doorways",
		"slime_door_ver_top_closed", "slime_door_ver_top_lower_part", "slime_door_ver_top_upper_part",
		"slime_wall_V2_top", "slime_edge_ver_door_left", "slime_edge_ver_door_right"} do
		exact["terrain/slime/"..key.."_01.png"] = "invis.png"
	end
	link("underwater/subsea_floor_02", "ocean_water_grass_5_1")
	link("underwater/subsea_floor_bubbles", "amber/bubbles")
	link("underwater/subsea_granite_wall1", "cave/cave_wall_01")
	link("underwater/subsea_granite_wall3", "granite_wall3")
	link("underwater/subsea_stone_store_open", "granite_door1_open")
	link("underwater/subsea_stone_wall_door_closed", "granite_door1")
	link("underwater/subsea_stair_down_03_64", "stair_down")
	link("underwater/subsea_stair_up", "stair_up")
	link("underwater/subsea_stair_up_wild", "stair_up_wild")
	link("sand/sand_V3_5_01", "sand/sand_wall_01")
	link("sand", "sand/sand_floor_01")
	link("rocky_ground", "amber/shale1")
	link("rocky_snowy_tree", "amber/snow_fir")
	link("ladder_up_wild", "stair_up_wild")
	link("high_peak_stairs", "amber/summit")
	link("pedestal_01", "amber/pedestal")
	for n=2,5 do link("pedestal_orb_0"..n, "amber/orb"..n) end
	for n=5,8 do link("crystal_floor"..n, "crystal_floor"..(n-4)) end
	link("icecave/icecavewall_5_1", "amber/icewall")
	link("grass_burnt1", "amber/char")
	link("lava/volcano_02", "amber/volcano")
	for n=1,2 do
		link("cave_entrance_closed0"..n,"amber/closed_cave")
		link("dungeon_entrance_closed0"..n,"amber/blocked_gate")
		link("cave/cave_mushroom_"..n.."_01", "mushroom_0"..n)
	end
	for n=1,9 do
		link("cave/cave_rock_"..n.."_01","amber/scree")
		link("icecave/icecave_rock_"..n.."_01","amber/scree")
	end
end

local function list(names)
	local images = {}
	for name in names:gmatch("%S+") do images[#images+1] = "terrain/"..name..".png" end
	return images
end

local function meadow(prefix)
	local patches = {}
	for i=1,14 do patches[i] = ("terrain/grass/%sgrass_main_%02d.png"):format(prefix,i) end
	return patches
end

local grass = meadow("")
grass[15], grass[16] = "terrain/amber/glade15.png", "terrain/amber/glade16.png"
local woods = list([[tree tree_oak amber/cedar amber/grove1 amber/fir amber/linden amber/grove2 amber/birch
	amber/grove3 amber/grove4 amber/grove5 amber/grove6 amber/grove7 amber/grove8]])
local snow = list("snowy_tree amber/snow_birch snowy_tree amber/ice_pine")
local autumn = list("autumn_tree amber/golden")
local ocean = list("ocean_water_grass_5_1 amber/ocean1 amber/ocean2 amber/ocean3")
local river = list("water_grass_5_1 amber/shallows1 amber/shallows2 amber/shallows3")
local dark = list("amber/old_yew amber/old_oak amber/old_willow amber/old_cedar amber/old_fir amber/grove9")
local ridges = list("amber/ridge1 amber/ridge2 amber/ridge3 amber/ridge4")
local cobble = list("stone_road1 amber/cobble1 amber/cobble2 amber/cobble3 amber/cobble4")
local dirt = list("sand/sand_floor_01 amber/sand1 amber/sand2 amber/sand3")
local slime = list("slime/slime_floor_01 amber/slime1 amber/slime2 amber/slime3 amber/slime4")
local variants = {
	["terrain/grass.png"] = grass, ["terrain/grass_worldmap/grass_main_01.png"] = grass,
	["terrain/tree.png"] = woods, ["terrain/snowy_tree.png"] = snow, ["terrain/autumn_tree.png"] = autumn,
	["terrain/grass/autumn_grass_main_01.png"] = meadow("autumn_"),
	["terrain/grass/snowy_grass_main_01.png"] = meadow("snowy_"),
	["terrain/snowy_grass.png"] = meadow("snowy_"),
	["terrain/grass/dark_grass_main_01.png"] = list("grass/dark_grass_main_01 amber/old1 amber/old2 amber/old3 amber/old4 amber/old5"),
	["terrain/jungle/jungle_grass_floor_01.png"] = list("jungle_grass amber/fern1 amber/fern2 amber/fern3"),
	["terrain/flower.png"] = list("flower amber/bluebells amber/poppies amber/orchids"),
	["terrain/rocky_mountain.png"] = list("rocky_mountain mountain5_1 mountain5_2 mountain5_3"),
	["terrain/rocky_ground.png"] = list("amber/shale1 amber/shale2 amber/shale3 amber/shale4"),
	["terrain/sand/sand_V3_5_01.png"] = list("sand/sand_wall_01 amber/sandstone1 amber/sandstone2 amber/sandstone3"),
	["terrain/sand.png"] = dirt,
	["terrain/sandfloor.png"] = list("sandfloor amber/dune1 amber/dune2 amber/dune3"),
	["terrain/slime/slime_wall_V2_5_01.png"] = list("amber/ooze1 amber/ooze2 amber/ooze3"),
	["terrain/slime/slime_floor_01.png"] = slime,
	["terrain/stone_road1.png"] = cobble,
	["terrain/cave/cave_floor_1_01.png"] = list("cave/cave_floor_1_01 amber/cavern1 amber/cavern2 amber/cavern3 amber/cavern4"),
	["terrain/cave/cavewall_5_1.png"] = list("cave/cave_wall_01 amber/basalt cave/cave_wall_01 amber/vein"),
	["terrain/water_grass_5_1.png"] = river, ["terrain/water_floor.png"] = river,
	["terrain/poisoned_water_01.png"] = list("poisoned_water_01 amber/poison1 amber/poison2 amber/poison3"),
	["terrain/ocean_water_grass_5_1.png"] = ocean,
	["terrain/misc_bog1.png"] = list("misc_bog1 misc_bog2 misc_bog3 misc_bog4 misc_bog5 misc_bog6 misc_bog7"),
	["terrain/cultivation.png"] = list("amber/cropland"),
}
for _,kind in ipairs{"gloomy", "dreamy", "slimy"} do
	variants["terrain/mushrooms/"..kind.."_underground_floor.png"] = slime
end
local trees = {
	PINE_FOREST = list("tree amber/fir amber/cedar"), OLD_FOREST = list("tree_oak tree_mossy amber/linden"),
	JUNGLE_FOREST = list("amber/canopy amber/cypress"), JUNGLE_TREE = list("amber/canopy amber/cypress"),
	SNOW_ELVEN_TREE = snow, COLD_FOREST = snow, ELVENWOOD_SNOW = snow, AUTUMN_ELVEN_TREE = autumn,
	UNDERGROUND_TREE = list("amber/fungus1 amber/fungus2 amber/fungus3"),
}
trees.UNDERGROUND_HARDTREE = trees.UNDERGROUND_TREE
local charred = list("burnt_tree")
local slime_closed, slime_open = list("granite_door1"), list("granite_door1_open")

local function choices(g)
	if g.image == "terrain/rocky_mountain.png" and g.subtype == "rock" then return ridges end
	if g.image == "terrain/rocky_snowy_tree.png" then
		-- Mountain definitions are also loaded on snow at Norgos' Lair.
		local grids = game and game.zone and game.zone.grid_list
		local ground = grids and grids.ROCKY_GROUND
		if ground and ground.image == "terrain/snowy_grass.png" then return snow end
	end
	if g.image == "terrain/tree.png" and g.subtype == "dark_grass" then return dark end
	if g.image == "terrain/tree.png" then return trees[g.define_as] or woods end
	if g.image == "terrain/water_grass_5_1.png" and g.does_block_move then return ocean end
	if g.image == "terrain/grass_burnt1.png" and g.type == "wall" then return charred end
	if g.road and variants[g.image] and g.type == "floor" then
		if g.road == "oldstone" then return cobble end
		if g.road == "dirt" then return dirt end
	end
	if not g.image then
		if g.define_as == "SLIME_DOOR" then return slime_closed end
		if g.define_as == "SLIME_DOOR_OPEN" then return slime_open end
	end
	return variants[g.image]
end

local function corner(x, y)
	local a = (x*173 + y*617 + x*y*311) % 8191
	return (a*a+97*a) % 65521 % 2
end

local roads = {oldstone={}, dirt={}}
for i=0,17 do
	roads.oldstone[i] = "terrain/amber/road"..i..".png"
	roads.dirt[i] = "terrain/amber/path"..i..".png"
end

local function onRoad(map, x, y)
	if x<0 or y<0 or x>=map.w or y>=map.h then return false end
	local g = map(x, y, map.TERRAIN)
	return g and (g.road or g.image == "terrain/stone_road1.png" or g.store)
end

local function junction(map, x, y)
	local n = (onRoad(map,x,y-1) and 1 or 0) + (onRoad(map,x+1,y) and 2 or 0)
		+ (onRoad(map,x,y+1) and 4 or 0) + (onRoad(map,x-1,y) and 8 or 0)
	if n == 0 then
		if onRoad(map,x-1,y-1) or onRoad(map,x+1,y+1) then return 16 end
		if onRoad(map,x-1,y+1) or onRoad(map,x+1,y-1) then return 17 end
	end
	return n
end

local function newDisplay()
	-- Shallow display copies are local to this Tiles instance. Never put
	-- them on the grid, invalidate another cell's MO or call Entity:clone().
	local cache = setmetatable({}, {__mode="k"})
	return function(g,x,y,map)
		if g.add_mos or g.add_displays or g.replace_display or g.change_level or g.change_zone
			or (g.__CLASSNAME ~= "mod.class.Grid" and g.__CLASSNAME ~= "mod.class.WildernessGrid") then return end
		local images = choices(g)
		if not images then return end
		local path
		if images == grass then
			path = images[1+corner(x,y)+2*corner(x+1,y)+4*corner(x,y+1)+8*corner(x+1,y+1)]
		elseif map and roads[g.road] and g.image == "terrain/grass.png" then
			path = roads[g.road][junction(map,x,y)]
		else
			local v = (x*173 + y*617 + x*y*311) % 8191
			path = images[(v*v + 97*v) % 65521 % #images + 1]
		end
		if path == g.image then return end
		local bucket = cache[g]
		if not bucket then bucket = {} cache[g] = bucket end
		if bucket[path] then return bucket[path] end
		local visual = {}
		for k,value in pairs(g) do visual[k] = value end
		setmetatable(visual, getmetatable(g))
		visual.image, visual._mo, visual._last_mo = path, nil, nil
		bucket[path] = visual
		return visual
	end
end

-- The prototype class sprite is common to both birth options. Substitute
-- only at texture lookup, allowing the same save to use another tileset.
local function actorLookup(prefix)
	local found = {}
	local function available(path)
		if found[path] == nil then found[path] = fs.exists(prefix..path) and path or false end
		return found[path] or nil
	end
	return function(actor, portrait)
		local d = actor.descriptor
		if type(d) ~= "table" or type(d.subrace) ~= "string" or actor.has_custom_tile
			or actor.moddable_tile or type(actor.image) ~= "string" then return end
		if d.sex ~= "Female" and d.sex ~= "Male" then return end
		local sex = d.sex:lower()
		local identity = d.subrace:lower():gsub("[^a-z0-9_]", "_").."_"..sex..".png"
		local class = actor.image:match("^player/(class_[a-z0-9_]+)%.png$")
		if not class and actor.image ~= "player/"..identity then return end
		if identity == "ogre_female.png" and class == "class_bulwark" then identity = "ogre_guard_female.png" end
		if portrait then
			return available("portrait/"..identity) or available("portrait/amber/"..identity)
		end
		return available("player/amber/"..identity) or (class and available("player/amber/"..class.."_"..sex..".png"))
	end
end

return function(exact, prefix)
	aliases(exact)
	return newDisplay, actorLookup(prefix)
end
