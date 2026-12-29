-- Exercise the production methods with a parameter-dropping wrapper.
local function methods(path, first, last, env)
	local file = assert(io.open(path))
	local src = file:read("*a")
	file:close()
	local start = assert(src:find(first, 1, true))
	local stop = assert(src:find(last, start, true))
	local chunk = assert(loadstring("local _M = {}\n"..src:sub(start, stop-1).."\nreturn _M"))
	return setfenv(chunk, env)()
end

local pixel_w, allocations = 2000, 0
local env = setmetatable({
	util = {isMobileUI = function() return true end},
	config = {settings = {tome = {mobile_map_quality = "native"}}},
	core = {
		display = {
			size = function() return 1000, 500, false, false, pixel_w, 1000, pixel_w, 1000 end,
			glMaxTextureSize = function() return 8192 end,
			newFBO = function(w,h) allocations = allocations + 1 return {w=w, h=h} end,
		},
		particles = {defineFramebuffer = function() end},
	},
	Map = {viewport = {width=800, height=400}, display_x=0, display_y=0, enableFBORenderer=function() end},
	Shader = {new=function() return {shad=true} end},
}, {__index=_G})
local engine = methods("game/engines/default/engine/Game.lua", "local LOW_MEM_QUALITY_RANK", "function _M:onAppBackground", env)
local tome = methods("game/modules/tome/class/Game.lua", "local MAP_QUALITY_RANK", "function _M:resizeMapViewport", env)
local pending
local g = {w=1000, h=500, target={enableFBORenderer=function() end},
	onTickEnd=function(_, fn) pending=fn end}
local function rebuild()
	g._runtime_map_quality_cap = nil
	pending = nil
	engine.onLowMemory(g)
	engine.onLowMemory(g)
	assert(pending)
	pending()
end
function g:createFBOs() tome.createFBOs(self) end
g:createFBOs()
local original = assert(g.full_fbo)
rebuild()
assert(tome.getEffectiveMapQuality(g) == "balanced")
assert(g.full_fbo == original and allocations == 5 and g._map_fbo_phys_w == 1360)
pixel_w = 1800
rebuild()
assert(g.full_fbo ~= original and g.full_fbo.w == pixel_w)
-- Keep physical dimensions fixed so logical size alone invalidates reuse.
original = g.full_fbo
g.w, g.h = 900, 450
rebuild()
assert(g.full_fbo ~= original and g.full_fbo.w == pixel_w and g.full_fbo.h == 1000)
assert(g._full_fbo_w == g.w and g._full_fbo_h == g.h)
original = g.full_fbo
function g:createFBOs() tome.createFBOs(self, {preserve_full_fbo=false}) end
rebuild()
assert(g.full_fbo ~= original)
original = g.full_fbo
local function failInsideWrapper() error("wrapper failure") end
function g:createFBOs() failInsideWrapper() end
local ok, err = pcall(rebuild)
assert(not ok and err:find("wrapper failure", 1, true))
assert(err:find("stack traceback:", 1, true) and err:find("failInsideWrapper", 1, true))
assert(g._low_mem_fbo_opts == nil)
local sentinel = {}
function g:createFBOs() error(sentinel) end
ok, err = pcall(rebuild)
assert(not ok and err == sentinel and g._low_mem_fbo_opts == nil)
tome.createFBOs(g)
assert(g.full_fbo ~= original)
print("mobile_fbo_preserve_122_test: PASS")
