-- Web Open Art integration. No textures, game save or native renderer needed.
package.path = "game/engines/default/?.lua;" .. package.path
local Tiles = require "engine.Tiles"
local prefix = Tiles.OPEN_ART_PREFIX
local folder = "game/modules/tome/data/gfx/open_art/"
local real_load, seen, fake = loadfile, {}, {}
local function check(actual, expected)
	assert(actual == expected, tostring(actual).." ~= "..tostring(expected))
end

-- The loader only sees two script files and in-memory sentinel names.
local browser = {gfx=false}
core = {browser=browser, display={newFont=function() return {} end}}
fs = {exists=function(p) return fake[p] or false end}
core.display.loadImage = function(p) if fs.exists(p) then return p end end
loadfile = function(p)
	assert(p == prefix.."aliases.lua" or p == prefix.."amber.lua")
	seen[p] = (seen[p] or 0)+1
	return real_load(folder .. p:sub(#prefix+1))
end
fake[prefix.."aliases.lua"] = true
fake[prefix.."amber.lua"] = true
fake[prefix.."terrain/amber/cedar.png"] = true
local function tileset(path)
	local t = setmetatable({prefix=path}, {__index=Tiles})
	t:init(64,64,nil,nil,true)
	return t
end

core.browser = nil
check(tileset(prefix).terrainDisplay,nil)
core.browser = browser
browser.gfx = true
local custom = tileset("/data/gfx/shockbolt/")
check(custom.terrainDisplay,nil)
check(custom.actorImage,nil)
fake[custom.prefix.."terrain/grass.png"] = true
check(custom:loadImage("terrain/grass.png"),custom.prefix.."terrain/grass.png")
check(tileset("/data/gfx/ascii/").terrainDisplay,nil)
check(seen[prefix.."amber.lua"],nil)
browser.gfx = false
local t = tileset(prefix)
local choose = assert(t.terrainDisplay)
local image = assert(t.actorImage)
local hero = {descriptor={sex="Female",subrace="Cornac"}, image="player/class_berserker.png"}
fake[prefix.."player/amber/class_berserker_female.png"] = true
fake[prefix.."portrait/cornac_female.png"] = true
check(image(hero),"player/amber/class_berserker_female.png")
check(image(hero,true),"portrait/cornac_female.png")
check(hero.image,"player/class_berserker.png")
hero.has_custom_tile = true
check(image(hero),nil)
check(image(hero,true),nil)
hero.has_custom_tile = nil
hero.descriptor.sex = "Male"
check(image(hero),nil)
hero.descriptor.subrace = "Runic Golem"
hero.image = "player/runic_golem_male.png"
fake[prefix.."player/amber/runic_golem_male.png"] = true
fake[prefix.."portrait/amber/runic_golem_male.png"] = true
check(image(hero),"player/amber/runic_golem_male.png")
check(image(hero,true),"portrait/amber/runic_golem_male.png")
hero.image = "addon+player/class_berserker.png"
check(image(hero), nil)
check(image(hero,true), nil)
local other = assert(tileset(prefix).terrainDisplay)
check(seen[prefix.."amber.lua"],1)
check(seen[prefix.."aliases.lua"],1)
assert(choose ~= other)

local routes = {
	["cave/cave_stairs_down_3_01"]="ladder_down",
	["cave/cave_stairs_up_2_01"]="ladder_up",
	["cave/cave_mushroom_1_01"]="mushroom_01",
	["bone/bone_door1_open"]="granite_door1_open",
	["bone/bone_stairs_exit_1_01"]="stair_up_wild",
	["icecave/icecave_stairs_down_3_01"]="crystal_ladder_down",
	["icecave/icecave_stairs_exit_1_01"]="stair_up_wild",
	["gothic_walls/granite_door1"]="granite_door1",
	["gothic_walls/stair_up"]="stair_up",
	["slimed_walls/granite_door1_open"]="granite_door1_open",
	["slime/slime_stair_down_01"]="stair_down",
	["slime/slime_door_hor_open_lower_01"]="granite_door1_open",
	["underwater/subsea_stair_up"]="stair_up",
	["underwater/subsea_floor_bubbles"]="amber/bubbles",
	["sand/sand_V3_5_01"]="sand/sand_wall_01",
	["high_peak_stairs"]="amber/summit",
	["pedestal_01"]="amber/pedestal",
	["pedestal_orb_03"]="amber/orb3",
	["pedestal_orb_05"]="amber/orb5",
}
for k,v in pairs(routes) do
	local path = "terrain/"..k..".png"
	local target = prefix.."terrain/"..v..".png"
	fake[target] = true
	check(t:loadImage(path),target)
	-- Direct hits always outrank aliases.
	fake[prefix..path] = true
	check(t:loadImage(path),prefix..path)
end
loadfile = real_load

-- The visual per-cell choice must not clone game entities, change the grid,
-- re-use cached objects from another Tiles instance or consume a random value.
local function random() error("Art selection consumed game RNG") end
math.random, rng = random, setmetatable({}, {__index=function() return random end})
local original = {}
local g = {__CLASSNAME="mod.class.Grid", image="terrain/grass.png", type="floor",
	_mo=original, _last_mo=original, clone=random}
local mt = {}
setmetatable(g,mt)
local function number(x,y)
	local v = assert(choose(g,x,y))
	check(v,choose(g,x,y));check(getmetatable(v),mt)
	assert(v~=g and v~=other(g,x,y))
	check(v._mo,nil);check(v._last_mo,nil)
	check(v.image,other(g,x,y).image)
	return tonumber(v.image:match("(%d+)%.png$"))-1
end
local masks = {}
for x=0,26 do for y=0,19 do
	local a,b,c = number(x,y),number(x+1,y),number(x,y+1)
	masks[a]=true
	check(math.floor(a/2)%2,b%2)
	check(math.floor(a/8),math.floor(b/4)%2)
	check(math.floor(a/4),c%4)
end end
for i=0,15 do check(masks[i],true) end
check(g.image,"terrain/grass.png");check(g._mo,original);check(g._last_mo,original)
for _,key in ipairs{"add_displays","add_mos","replace_display","change_level","change_zone"} do
	g[key]={};check(choose(g,1,2),nil);g[key]=nil
end
g.__CLASSNAME = "test.AddonGrid"
check(choose(g,0,0),nil)
g.__CLASSNAME = "mod.class.Grid"
g.image="addon+terrain/grass.png"
check(choose(g,0,0),nil)
g.image="terrain/rocky_mountain.png"
g.subtype="rock"
assert(choose(g,2,3).image:find("/ridge"))
g.subtype="grass"
assert(not (choose(g,2,3) or g).image:find("/ridge"))
g.image="terrain/rocky_snowy_tree.png"
game={zone={grid_list={ROCKY_GROUND={image="terrain/snowy_grass.png"}}}}
assert(choose(g,0,0).image:find("snow"))
game.zone.grid_list.ROCKY_GROUND.image="terrain/rocky_ground.png"
check(choose(g,0,0),nil)

local neighbours = {}
local map = setmetatable({w=3,h=3,TERRAIN=1},{__call=function(self,x,y,layer)
	assert(x>=0 and y>=0 and x<self.w and y<self.h)
	check(layer,self.TERRAIN)
	return neighbours[y*3+x]
end})
g.image,g.road="terrain/grass.png","oldstone"
for i=0,15 do
	for bit,index in ipairs{1,5,7,3} do
		neighbours[index]=math.floor(i/2^(bit-1))%2==1 and g or nil
	end
	check(choose(g,1,1,map).image,"terrain/amber/road"..i..".png")
end
neighbours={[0]=g}
check(choose(g,1,1,map).image,"terrain/amber/road16.png")
neighbours={[2]=g}
g.road="dirt"
check(choose(g,1,1,map).image,"terrain/amber/path17.png")
choose(g,0,0,map)
print("PASS Amber Twilight routes, masks, snow, stairs, display caching, RNG and imported art precedence")
