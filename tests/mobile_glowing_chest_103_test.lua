-- Exercise the real event, tile editor, zone memory and save substitution without a renderer.
local tome = "game/modules/tome/"
package.path = "game/engines/default/?.lua;" .. package.path
local function noop() end
_t = function(s) return s end
config = {settings={}}
core = {game={resetLocale=noop}, display={forceRedraw=noop}}
__uids = {}
string.capitalize = function(s) return (s:gsub("^%l", string.upper)) end
local Dialog = {simpleWaiterTip=noop}
package.loaded["engine.ui.Dialog"] = Dialog
for _, name in ipairs{"engine.Shader", "engine.Particles", "engine.Tiles", "engine.Faction",
	"engine.DamageType", "engine.Astar", "mod.class.interface.Combat"} do
	package.loaded[name] = {}
end
local nativeLoadfile = loadfile
loadfile = function(path) return nativeLoadfile((path:gsub("^/mod/", tome))) end
for _, name in ipairs{"Grid", "NicerTiles"} do
	package.preload["mod.class."..name] = assert(nativeLoadfile(tome.."class/"..name..".lua"))
end
require "engine.class"
table.clone = function(t) return class.cloneFull(t) end
local Map = require "engine.Map"
Map.tiles = {nicer_tiles=true}
local Zone = require "engine.Zone"
savefile_pipe = require("engine.SavefilePipe").new()
local Grid = require "mod.class.Grid"
local NicerTiles = require "mod.class.NicerTiles"
local function grid() return game.level.map(0, 0, Map.TERRAIN) end
local function event(filename)
	level = game.level
	return dofile(tome.."data/general/events/"..filename)
end
local drops, guards, updates
local function setup()
	drops, guards, updates = 0, 0, 0
	local map = setmetatable({w=1, h=1, map={[0]={}}, recreate=noop, reopen=noop,
		_map={setImportant=noop, setGrid=function() updates = updates + 1 end},
		_check_entities={}, _check_entities_store={}, updateMapDisplay=noop,
		_fovcache={block_sight={set=noop}, block_esp={set=noop}, block_sense={set=noop}}}, {__index=Map, __call=Map.call})
	local zone = setmetatable({short_name="test", getLoadTips=noop,
		getLevelData=function() return game.level.data end,
		makeEntity=function(_, _, kind) return {kind=kind} end,
		addEntity=function(self, lev, e, kind, x, y)
			if kind == "object" then drops = drops + 1
			elseif kind == "actor" then guards = guards + 1
			else Zone.addEntity(self, lev, e, kind, x, y) end
		end}, {__index=Zone})
	game = {zone=zone, saveVersion=noop, registerCoroutine=noop,
		level={map=map, level=1, cloneForSave=class.cloneForSave, data={persistent="zone", short_name="test"}},
		state={findEventGrid=function() return 0, 0 end}, logSeen=noop,
		leaveLevel=noop, setLevel=function(self, lev) self.level = lev end}
	-- Match FLOOR in data/general/grids/basic.lua.
	map(0, 0, Map.TERRAIN, Grid.new{define_as="FLOOR", type="floor", subtype="floor",
		name="floor", image="terrain/marble_floor.png", nice_editer={method="borders_def", def="marble_floor"}})
	rng = {range=function() return 40 end, percent=function() return true end}
	util = {steamCanCloud=noop, findFreeGrid=function() return 0, 0 end}
end
local function revisit()
	local lev, fresh = game.zone:getLevel(game, 1, 2)
	assert(not fresh and lev == game.level)
	NicerTiles.new():postProcessLevelTiles(lev)
end
-- Use the actual queued snapshot as the restored level, without native ZIP I/O.
local sequence = 0
local function reload()
	sequence = sequence + 1
	game.level = savefile_pipe:push("test"..sequence, "level", game.level, nil, nil, {headless=true})
end

local prompts, answer
function Dialog:yesnoPopup(_, _, callback)
	prompts = prompts + 1
	callback(answer)
end
local function move(accept)
	answer = accept
	assert(not game.level.map:checkAllEntities(0, 0, "block_move", {player=true}, true))
end
local function chest()
	setup()
	prompts = 0
	assert(event("glowing-chest.lua"))
end
local function opened(index)
	local g = grid()
	assert(g.chest_opened and not g.special and g.autoexplore_ignore)
	assert(g:getName() == "glowing chest (opened)")
	assert(not rawget(g, "block_move") and not g.chest_item and not g.chest_guards)
	if index then assert(g.add_displays[index].image == "object/chestopen3.png") end
	local before = prompts
	move(true)
	assert(prompts == before and drops == 1 and guards == 1)
end

-- Open before the first return visit.
chest()
assert(not grid().__SAVEINSTEAD)
move(true)
reload()
opened(1)

-- Returning while unopened creates a save substitute even without visible borders.
chest()
revisit()
local stale = assert(grid().__SAVEINSTEAD)
assert(stale.chest_item and not stale.chest_opened)
move(true)
assert(not grid().__SAVEINSTEAD)
for i = 1, 3 do
	revisit()
	reload()
	opened(1)
end

-- Keep both flanking display layers and their mosaics intact.
chest()
local layers = grid().add_displays
local border = Grid.new{image="invis.png", add_mos={{image="border.png"}}}
table.insert(layers, 1, border)
local top = Grid.new{image="top.png"}
table.insert(layers, top)
local before = updates
move(true)
assert(updates > before and layers[1] == border and layers[3] == top)
assert(border.image == "invis.png" and border.add_mos[1].image == "border.png" and top.image == "top.png")
opened(2)
reload()
opened(2)

-- Exercise real border generation both before placement and on a later visit.
for _, predecorated in ipairs{false, true} do
	setup()
	prompts = 0
	local map = game.level.map
	map.w, map.map[1] = 2, {}
	map(1, 0, Map.TERRAIN, Grid.new{type="wall", subtype="rock"})
	grid().nice_editer = {method="borders", use_type=true, type="floor",
		wall6={add_mos={{image="wall_border.png"}}}}
	local function checkBorder()
		local count = 0
		for _, layer in ipairs(grid().add_displays) do
			for _, mo in ipairs(layer.add_mos or {}) do
				if mo.image == "wall_border.png" then count = count + 1 end
			end
		end
		assert(count == 1, "expected one wall border, got "..count)
	end
	if predecorated then revisit() end
	assert(event("glowing-chest.lua"))
	revisit()
	checkBorder()
	move(true)
	for i = 1, 3 do
		revisit()
		checkBorder()
		opened(1)
		reload()
		NicerTiles.new():postProcessLevelTilesOnLoad(game.level)
		checkBorder()
		opened(1)
	end
end

-- Declining preserves the interaction and loot through a save.
chest()
revisit()
move(false)
assert(prompts == 1 and drops == 0 and guards == 0 and grid().special and not grid().chest_opened)
reload()
assert(grid().chest_item and grid().add_displays[1].image == "object/chest3.png")
move(true)
assert(prompts == 2)
opened(1)

-- Existing opened saves have no instance movement callback or reward fields.
setup()
prompts = 0
game.level.map(0, 0, Map.TERRAIN, Grid.new{name="glowing chest (opened)", chest_opened=true,
	autoexplore_ignore=true, add_displays={Grid.new{image="object/chestopen3.png"}}})
reload()
move(true)
assert(grid().chest_opened and grid().add_displays[1].image == "object/chestopen3.png")
assert(prompts == 0 and drops == 0 and guards == 0)

-- Text-only tiles also need their cached map state refreshed.
Map.tiles.nicer_tiles = false
chest()
before = updates
move(true)
assert(updates > before)
reload()
opened()
Map.tiles.nicer_tiles = true

package.loaded["engine.Particles"].new = function() return {} end
-- Other events also mutate a floor after the tile editor captured its save substitute.
package.loaded["mod.class.WildernessGrid"] = Grid
package.loaded["engine.interface.ActorTalents"] = setmetatable({}, {__index=function(_, k) return k end})
resolvers = setmetatable({}, {__index=function() return noop end})
mod.class.NPC = {loadList=noop, new=function(m) m.resolve, m.doEmote = noop, noop return m end}
colors = {}
Dialog.simplePopup = noop
Dialog.yesnoPopup = function(_, _, _, answer) answer(true) end
local player = {player=true, runStop=noop, restInit=function(_, n, _, _, done) done(n+1, n) end}
local graveImage = "terrain/grave_opened_01_64.png"
local images = {
	tombstones=graveImage, ["old-battle-field"]=graveImage,
	["weird-pedestals"]="terrain/pedestal_orb_01.png", cultists="terrain/bluish_moonstone_01.png",
}
local function runEvent(id, switch, legacy)
	setup()
	game.turn, game.log, game.chronoCancel, game.changeLevel = 1, noop, noop, noop
	game.state.canEventGrid = function() return true end
	game.state.doneEvent, game.level.pickSpotRemove = noop, noop
	local map, floor = game.level.map, grid()
	map.w, map.h, map.particleEmitter = 14, 14, noop
	for i = 1, map.w*map.h-1 do map.map[i] = {[Map.TERRAIN]=floor} end
	local seq = 0
	rng.range = function(lo, hi)
		if hi == map.w-4 or hi == map.w-2 then
			seq = seq+1
			return lo + math.floor((seq-1)/2)
		end
		return lo
	end
	rng.table, rng.tableRemove = function(t) return t[1] end, table.remove
	game.zone.makeEntity = function() if id == "weird-pedestals" then return {getName=function() return "shadow" end} end end
	local x, y, actor
	local positions = {}
	game.zone.addEntity = function(zone, lev, e, kind, i, j)
		if kind == "actor" then actor = e return end
		x, y = i, j
		positions[#positions+1] = {x=i, y=j}
		Zone.addEntity(zone, lev, e, kind, i, j)
	end
	event(id..".lua")
	local battlefield = id == "old-battle-field"
	local function eachGrave(check)
		assert(#positions == 5)
		for _, p in ipairs(positions) do check(game.level.map(p.x, p.y, Map.TERRAIN)) end
	end
	if battlefield then
		if legacy then
			-- Older saves embed an entire linked set of grids in each tile snapshot.
			local graves = {}
			eachGrave(function(gr)
				graves[#graves+1] = gr
				gr.graves = graves
			end)
		end
		revisit()
		reload()
		map = game.level.map
		eachGrave(function(gr)
			assert(gr.change_level and gr.change_level_check and rawget(gr, "block_move"))
		end)
		local first = map(x, y, Map.TERRAIN).graves[1]
		assert(first.x and first.y and first ~= map(first.x, first.y, Map.TERRAIN))
		assert((first.change_level ~= nil) == (legacy == true))
	end
	revisit()
	local g = map(x, y, Map.TERRAIN)
	local original = assert(g.__SAVEINSTEAD)
	local expectedImage = images[id]
	local function appendBorder()
		table.insert(g.add_displays, Grid.new{image="invis.png", add_mos={{image="border.png"}}})
	end
	if images[id] and id ~= "weird-pedestals" then appendBorder() end
	if g.break_portal then
		g:break_portal()
	elseif g.is_monolith then
		if switch == "sacrifice" then
			actor.self_sacrifice = true
			expectedImage = "terrain/darkgreen_moonstone_01.png"
		end
		actor:on_die()
	elseif switch then
		local zone, source = game.zone, game.level
		local destination = {}
		g.real_change = function() return destination end
		local calls = 0
		game.changeLevel = function(self, _, target)
			assert(target == destination)
			calls = calls + 1
			if switch == "moved" then self.zone, self.level = target, {} return end
			if switch == "nil" then return end
			return switch == "success"
		end
		local priorUpdates = updates
		assert(g:change_level_check())
		assert(calls == 1)
		game.zone, game.level = zone, source
		if switch == "reject" or switch == "nil" then
			assert(g.__SAVEINSTEAD == original and g.name == original.name, id)
			assert(g.change_level == original.change_level and g.change_level_check == original.change_level_check, id)
			assert(g._use_count == original._use_count and g.real_change() == destination, id)
			if battlefield then
				assert(not source.event_battlefield_entered)
				eachGrave(function(gr)
					assert(gr.change_level and gr.change_level_check and rawget(gr, "block_move"))
					assert(gr.add_displays[1].image == "terrain/grave_unopened_01_64.png")
				end)
			end
			return
		end
		if battlefield then assert(source.event_battlefield_entered and updates == priorUpdates + 5)
		elseif id == "sub-vault" then assert(g._use_count == original._use_count-1)
		elseif id == "rat-lich" then assert(not g.change_level and not g.change_level_check)
		else assert(not g.real_change and not g.change_level_check) end
	else
		g:block_move(x, y, player, true)
	end
	assert(g.name ~= original.name or g.change_level_check ~= original.change_level_check
		or g.pedestal_activated ~= original.pedestal_activated, id)
	local function check()
		assert(map(x, y, Map.TERRAIN) == g and not g.__SAVEINSTEAD, id)
		local saved = class.cloneForSave(game.level).map(x, y, Map.TERRAIN)
		assert(saved.name == g.name and saved.change_level == g.change_level, id)
		assert(saved._use_count == g._use_count and saved.broken == g.broken, id)
		assert(saved.pedestal_activated == g.pedestal_activated, id)
		assert(rawget(saved, "block_move") == rawget(g, "block_move"), id)
		assert(saved.change_level_check == g.change_level_check, id)
	end
	check()
	if g.pedestal_activated then
		revisit()
		assert(g.__SAVEINSTEAD)
		appendBorder()
		actor:on_die()
		assert(g.name == "weird pedestal (glowing)")
		check()
	end
	if images[id] then
		local function checkLayers(tile)
			local layers = tile.add_displays
			assert(layers[1].image == expectedImage, id)
			assert(layers[2].image == "invis.png" and layers[2].add_mos[1].image == "border.png", id)
		end
		checkLayers(g)
		checkLayers(g:cloneForSave())
	end
	if battlefield then
		local function consumed(gr)
			assert(not gr.change_level and not gr.change_level_check and not rawget(gr, "block_move"))
			assert(gr.autoexplore_ignore)
		end
		eachGrave(consumed)
		for i = 1, 3 do
			revisit()
			reload()
			eachGrave(consumed)
		end
	end
end

for _, id in ipairs{"tombstones", "weird-pedestals", "cultists", "fearscape-portal", "naga-portal"} do
	runEvent(id)
end
for _, id in ipairs{"old-battle-field", "sub-vault", "rat-lich", "damp-cave"} do
	for _, result in ipairs{"reject", "nil", "success", "moved"} do runEvent(id, result) end
end
runEvent("old-battle-field", "success", true)
runEvent("cultists", "sacrifice")

print("Batch 103 terrain save regressions passed")
