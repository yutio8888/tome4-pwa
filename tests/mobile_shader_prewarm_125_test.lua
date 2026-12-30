-- Run the production loader and real combat definitions with a recording program.
local function read(path)
	local f = assert(io.open(path))
	local s = f:read("*a")
	f:close()
	return s
end
local game = read("game/modules/tome/class/Game.lua")
local loader = assert(game:match("(local combat_prewarmed.-)function _M:createFBOs"))
assert(game:find("if self.fbo and core.shader then prewarmCombatShaders() end", 1, true))
local shader = read("game/engines/default/engine/Shader.lua")
local enabled, desktop, claimed = true, true, false
local function ticks() return 100 end
local env = setmetatable({
	_M = {}, config = {settings = {}}, print = function() end,
	core = {game = {getTime=ticks, getFrameTime=ticks}, shader = {}},
	fs = {exists=function(path) return not path:find("boneshield.lua", 1, true) end},
}, {__index=_G})
env._G = env
function env.core.shader.active(kind)
	if kind == "claim_prewarm" then
		if desktop or not enabled or claimed then return false end
		claimed = true
	end
	return enabled
end
function env.loadfile(path)
	if path:find("/shield.lua", 1, true) then error("broken definition") end
	if path:find("/runicshield.lua", 1, true) then return assert(loadstring("return {require_kind='adv'}")) end
	return loadfile("game/modules/tome"..path)
end
local Shader = env._M
setfenv(assert(loadstring(shader:sub((assert(shader:find("_M.verts =", 1, true)))))), env)()
function Shader.new(...)
	local obj = setmetatable({}, {__index=Shader})
	obj:init(...)
	return obj
end
function Shader:getFragment(name) return name end
local calls, clones, logs = {}, 0, {}
local function noop() end
local methods = setmetatable({}, {__index=function() return noop end})
local function program() return setmetatable({}, {__index=methods}) end
env.core.shader.newProgram = program
function methods:attach(name) self.name = name end
function methods:compile() return true end
function methods:clone()
	clones = clones + 1
	local copy = program()
	copy.parent = self
	return copy
end
function methods:use(mode)
	assert(mode == "prewarm")
	calls[#calls+1] = self.name
	return self.name ~= "shadowfire"
end
local function reload()
	return setfenv(assert(loadstring(loader.."\nreturn prewarmCombatShaders")), setmetatable({
		Shader=Shader, print=function(line) logs[#logs+1] = line end,
	}, {__index=env}))()
end
local warm = reload()
warm()
desktop, enabled = false, false
warm()
assert(not claimed and #logs == 0 and #calls == 0)
enabled = true
env.core.browser = {shaderQuality=1, shaderWeather=1}
warm()
assert(not claimed and #logs == 0 and #calls == 0)
env.core.browser = nil
warm()
warm()
reload()()
assert(#logs == 1 and logs[1] == "[RENDERER][PREWARM] warmed=8/12 elapsed_ms=0", logs[1])
assert(table.concat(calls,",") == "lightningshield,shadowfire,circular_flames,firearcs,rotatingshield,awesomeaura,crystalineaura,tentacles,invis_edge")
local variant = Shader.new("firearcs", {timeScale=3})
assert(clones == 9 and variant.shad ~= Shader.progs["firearcs[]"].shad)
assert(variant.shad.parent == Shader.progs["firearcs[]"].shad.parent)
env.core.browser = {shaderQuality=1, shaderWeather=0}
for _, name in ipairs({"main_fbo/blur", "distort", "volumetric/volumetric", "weather_vapours"}) do
	local restored = {name=name, shad=true}
	Shader.loaded(restored)
	assert(restored.shad == nil)
end
local first = Shader.new("fireball", {timeScale=2})
local second = Shader.new("fireball", {timeScale=5})
assert(first.shad ~= second.shad and first.shad.parent == second.shad.parent)
assert(#calls == 9)
print("combat shader prewarm: ok")
