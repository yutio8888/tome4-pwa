-- Run from the repository root with LuaJIT. Exercise the actual ToME material
-- resolver against the installed Open Art pack, without loading a base pack.
local root = "game/modules/tome/"
local pack = root.."data/gfx/open_art/"
local resolvers = {calc = {}}
local scope = setmetatable({
	resolvers = resolvers,
	require = function(name)
		assert(name == "engine.interface.ActorTalents", name)
		return {}
	end,
}, {__index = _G})
setfenv(assert(loadfile(root.."resolvers.lua")), scope)()
local aliases = assert(loadfile(pack.."aliases.lua"))()
local seen, count = {}, 0
local png = "\137PNG\r\n\026\n"
local rgba64 = string.char(0, 0, 0, 64, 0, 0, 0, 64, 8, 6) -- width, height, depth, colour type

local function check(path)
	assert(path:match("^object/[%w_%-]+%.png$"), path)
	assert(not seen[path], "shared material sprite "..path)
	assert(not aliases.exact[path], "shadowed material sprite "..path)
	local file = assert(io.open(pack..path, "rb"))
	local header = file:read(26)
	file:close()
	assert(header:sub(1, 8) == png and header:sub(13) == "IHDR"..rgba64, path)
	seen[path] = true
	count = count + 1
end

-- The short staff ego rewrites its inventory path after material resolution.
-- Keep the real genericlast callback. Other bonuses only need table keys here.
local short
local ids = setmetatable({}, {__index = function(_, id) return id end})
local noop = function() return {} end
local egos = {
	require = function() return ids end,
	_t = function(text) return text end,
	resolvers = {
		genericlast = resolvers.genericlast, mbonus_material = noop,
		command_staff = noop, charmt = noop, charm = noop,
	},
	newEntity = function(ego)
		if ego.keywords and ego.keywords.short then short = ego[1] end
	end,
}
setfenv(assert(loadfile(root.."data/general/objects/egos/staves.lua")), egos)()
assert(short and short.__resolver == "genericlast")

local function family(kind, materials, tiers)
	for _, tier in ipairs(tiers or {1, 2, 3, 4, 5}) do
		local function resolve(entity)
			return resolvers.calc.image_material(resolvers.image_material(kind, materials), entity)
		end
		local path = resolve{material_level = tier}
		assert(path == resolve{material_level = 1, effective_ego_material_level = tier}, path)
		-- knifes.lua uses knife_* for daggers. Only projectile loads may
		-- substitute the throwing knife or an arrow for the inventory sprite.
		local target = path:gsub("^object/knife_", "object/dagger_")
		assert((aliases.exact[path] or path) == target, path)
		check(target)
		if kind == "staff" then
			local item = {image = path, moddable_tile = "weapon_hand_08_0"..tier}
			resolvers.calc.genericlast(short, item)
			assert(item.image == path:gsub("%.png$", "_1h.png"), item.image)
			check(item.image)
		end
		if kind == "arrow" then
			local projectile = path:gsub("arrow_", "arrow_s_")
			assert(aliases.particles[path] == projectile, path)
			check(projectile)
		end
	end
end

local groups = {
	metal = "2haxe 2hmace 2hsword axe hboots helm hgloves knife mace mail pickaxe plate shield shot shot_s sword torque",
	["sea-metal"] = "trident",
	leather = "belt boots cap gloves leather sling whip",
	wood = "arrow longbow staff totem wand",
	cloth = "cloak robe wizardhat",
	nature = "mindstar",
}
for material, kinds in pairs(groups) do
	for kind in kinds:gmatch("%S+") do family(kind, material) end
end
for _, kind in ipairs({"ring", "amulet"}) do
	family(kind, {"copper", "steel", "gold", "stralite", "voratun"})
end
family("lite", {"brass", "", "dwarven", "", "faenorian"}, {1, 3, 5})
check(assert(aliases.particles["object/knife_steel.png"]))
check(assert(aliases.particles["object/knife_voratun.png"]))

-- The named cloaks must retain dedicated art even though their material
-- levels also resolve to valid base cloth sprites.
for name, tier in pairs({cloth_of_dreams = 4, ethereal_embrace = 4, wrap_of_stone = 2}) do
	local path = "object/artifact/"..name..".png"
	local target = resolvers.calc.image_material(resolvers.image_material("cloak", "cloth"), {material_level = tier})
	assert(seen[target], target)
	assert(not aliases.exact[path], path)
	assert(io.open(pack..path, "rb")):close()
end
print(("Open Art material checks passed (%d sprites)"):format(count))
