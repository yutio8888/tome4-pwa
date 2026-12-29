-- Appended to the isolated test copy's engine/init.lua by verify_monster_runtime.py.
-- Never install this file as an addon or in a live game.
local function probe_monsters(files, requests)
    local Zone = require "engine.Zone"
    local NPC = require "mod.class.NPC"
    local tiles = engine.Map.tiles
    assert(tiles.prefix == "/data/gfx/open_art/" and tiles.nice_actor_tiles and not tiles.nicer_tiles)
    local variants = {
        ["heart-gloom"]="is_purified", ["old-forest"]="is_crystaline",
        ["ruins-kor-pul"]="is_hideout", ["norgos-lair"]="is_invaded",
        ["murgol-lair"]="is_invaded", ["maze"]="is_collapsed",
        ["daikara"]="is_volcano", ["trollmire"]="is_flooded",
    }

    -- Only resolve the visual component. Resolving every talent, quest and
    -- drop table outside its home zone would have unrelated side effects.
    local seen = {}
    local function visit(actor)
        if type(actor.name) ~= "string" or actor.name == "unknown actor" then return end
        if type(actor.define_as) == "string" and actor.define_as:find("^BASE_") then return end
        local test = {image=actor.image, __CLASSNAME=actor.__CLASSNAME}
        for _, v in pairs(actor) do
            if type(v) == "table" and v.__resolver == "nice_tile" then
                resolvers.calc.nice_tile(v, test)
            end
        end
        local layers = test.add_mos or actor.add_mos
        local top = layers and layers[1]
        local image = test.image
        local placement = test
        if (image == "invis.png" or not image) and top and type(top.image) == "string"
            and top.image:find("^npc/") then
            image, placement = top.image, top
        end
        if type(image) == "table" and image.__resolver == "rngtable" then
            for _, choice in ipairs(image[1]) do
                print("OA_CHOICE", choice, actor.name)
            end
            return
        end
        assert(type(image) == "string", "unhandled actor image for " .. actor.name)
        if not image:find("^npc/") then
            print("OA_OTHER", image, actor.name)
            return
        end
        local h, y = placement.display_h or 1, placement.display_y or 0
        local base = type(actor.image) == "string" and actor.image or ""
        local id = table.concat({image, h, y, base}, "|")
        if not seen[id] then
            print("OA_ACTOR", image, h, y, base)
            seen[id] = true
        end
    end

    local current = {}
    local previous = Zone.getCurrentLoadingZone
    Zone.getCurrentLoadingZone = function() return current end
    local function load_list(file, zone, flag)
        current = {short_name=zone or "trollmire"}
        if flag then current[flag] = true end
        for _, actor in ipairs(NPC:loadList(file)) do visit(actor) end
        print("OA_LIST", file, flag or "-")
    end
    for _, file in ipairs(files) do
        local zone = file:match("/zones/([^/]+)/")
        load_list(file, zone)
        if variants[zone] then load_list(file, zone, variants[zone]) end
    end
    Zone.getCurrentLoadingZone = previous

    -- Observe the successful file open, since even a wrong fallback can have
    -- the expected dimensions. Also exercise the normal tile/texture cache.
    local original, loaded = core.display.loadImage
    core.display.loadImage = function(path, ...)
        local surface = original(path, ...)
        if surface then loaded = path end
        return surface
    end
    for _, path in ipairs(requests) do
        loaded = nil
        local surface = assert(tiles:loadImage("shockbolt/" .. path), path)
        local w, h = surface:getSize()
        local target = assert(loaded, path)
        local tex, _, _, tw, th = tiles:get("?", 255,255,255, nil,nil,nil, path, 0, false, true)
        assert(tex and tw == w and th == h, "tile size mismatch for " .. path)
        print("OA_IMAGE", path, target, w, h)
    end
    core.display.loadImage = original
    print("OA_DONE", #files, #requests)
end

local display, started, ticks = game.display, false, 0
game.display = function(self, ...)
    local result = display(self, ...)
    ticks = ticks + 1
    if not started and self.creating_player then
        for _, dialog in ipairs(self.dialogs) do
            if dialog.makeDefault and dialog.c_name then
                started = true
                self:onTickEnd(function()
                    dialog.c_name:setText("OpenArtQA")
                    dialog:makeDefault()
                end)
                break
            end
        end
    elseif started and ticks >= 26 and self.level and self.player and not self.creating_player then
        self.display = display
        local ok, err = pcall(probe_monsters, {--[[FILES]]}, {--[[REQUESTS]]})
        if not ok then print("OA_FAIL", err) end
        core.game.exit_engine()
    end
    return result
end
