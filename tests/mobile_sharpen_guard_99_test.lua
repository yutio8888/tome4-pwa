-- Exercise the production method without bootstrapping the game or a GPU.
local function extract(path, signature)
	local file = assert(io.open(path, "r"))
	local source = file:read("*a")
	file:close()
	local start = assert(source:find(signature, 1, true))
	local _, finish = assert(source:find("\nend\n", start))
	return assert(loadstring(source:sub(start, finish), "@" .. path))
end

local player = {attr = function() return nil end}
local main = {}
local game = {fbo_shader = {shad = main, setUniform = function() end}}
local settings = {sharpen_display = 3}
local env = {_M = player, game = game, config = {settings = {tome = settings}},
	table = {}, pairs = pairs}
setfenv(extract("game/engines/default/engine/utils.lua", "function table.keys(t)"), env)()
setfenv(extract("game/modules/tome/class/Player.lua", "function _M:updateMainShader()"), env)()

local function check(...)
	player:updateMainShader()
	assert(#game.posteffects_use == select("#", ...))
	for i = 1, #game.posteffects_use do
		assert(game.posteffects_use[i] == select(i, ...))
	end
end

check(main)
game.posteffects = {sharpen = {}, blur = {}, motionblur = {}}
check(main)
local power
local sharpen = {paramNumber = function(_, key, value)
	assert(key == "sharpen_power")
	power = value
end}
game.posteffects.sharpen.shad = sharpen
check(sharpen, main)
assert(power == 3)
settings.sharpen_display = 1
check(main)
settings.sharpen_display = 3
game.posteffects.sharpen.shad = nil
check(main)
game.fbo_shader.shad = nil
game.fbo_shader.setUniform = function() error("uncompiled shader") end
check()
print("mobile_sharpen_guard_99: PASS")
