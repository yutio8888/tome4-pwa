-- Exercise the web bridge with native sound disabled, including saves made
-- before the browser recorded any track names. No audio files are needed.
package.path = "game/engines/default/?.lua;" .. package.path
local current
core = {sound = {unavailable=true}, browser = {setMusic=function(value) current = value end}}
local Music = require "engine.interface.GameMusic"
local game = setmetatable({}, {__index = Music})

local function expect(...)
	local expected = {...}
	local actual = {}
	for name in current:gmatch("[^\n]+") do actual[#actual+1] = name end
	table.sort(expected)
	table.sort(actual)
	assert(table.concat(actual, "\n") == table.concat(expected, "\n"), current)
	assert(not next(game.loaded_musics))
	for _, value in pairs(game.playing_musics) do assert(not next(value)) end
end

game:init()
expect()
game:playMusic("menu.ogg")
game:playMusic("menu.ogg")
expect("menu.ogg")
game:playAndStopMusic("forest.ogg", "weather/rain.ogg")
expect("forest.ogg", "weather/rain.ogg")
game:stopMusic("weather/rain.ogg")
expect("forest.ogg")
game.level = {data = {ambient_music = "map.ogg"}}
game:loaded()
game:playMusic()
expect("forest.ogg")
game:stopMusic()
expect()

game.loaded_musics, game.playing_musics = nil, nil
game:loaded()
game:playMusic()
expect("map.ogg")
game:stopMusic()
game.level.data.ambient_music = {"cave.ogg", "weather/wind.ogg"}
game:playMusic()
expect("cave.ogg", "weather/wind.ogg")
game:stopMusic()
game.level.data.ambient_music = "last"
game:playMusic()
expect()
game.level.data.ambient_music = function() error("re-rolled random zone music") end
game:playMusic()
expect()
print("PASS web music scene changes, layers and old saves")
