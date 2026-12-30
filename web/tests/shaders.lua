-- Test-only add-on. Exercise the normal map and shader APIs in a live level.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Player, Shader = require "mod.class.Player", require "engine.Shader"
	local wait, step, fog = Player.waitTurn, 0
	local quality = core.browser.shaderQuality
	local enabled, high = quality > 0, quality == 2
	local function compileLibrary()
		for _, name in ipairs({--[[FRAGMENTS]]}) do
			local p = core.shader.newProgram()
			if name == "map/default" then p:attach(Shader:getVertex(name)) end
			p:attach(Shader:getFragment(name))
			assert(p:compile(), name)
		end
		-- A valid program outside the finite library must fail locally.
		local p = core.shader.newProgram()
		p:attach(core.shader.newShader("void main() { gl_FragColor = vec4(0.12345); }"))
		assert(not p:compile())
		print("QA shader library")
	end

	local function setup(p, level, m)
		assert(core.shader.active() == enabled and core.shader.active(4) == enabled)
		assert(not not core.shader.allow("adv") == enabled)
		assert(not not core.shader.allow("distort") == high)
		assert(not not core.shader.allow("volumetric") == high)
		assert((game.fbo ~= nil) == enabled)
		assert((game.full_fbo ~= nil) == (high or (enabled and core.browser.shaderGamma ~= 100)))
		assert((Shader.new("main_fbo/blur").shad ~= nil) == high)
		assert((Shader.new("volumetric_aura").shad ~= nil) == high)
		assert((Shader.new("shield").shad ~= nil) == enabled)

		for i = #level.e_array, 1, -1 do
			local e = level.e_array[i]
			if e ~= p then level:removeEntity(e) end
		end
		local function tile(shader, textures)
			local t = game.zone.grid_list.FLOOR:clone()
			t.add_displays, t.nicer_tiler, t.shader, t.textures = nil, nil, shader, textures
			t:removeAllMOs(true)
			return t
		end
		local floor = tile()
		for y = 0, m.h - 1 do for x = 0, m.w - 1 do
			m(x, y, m.TERRAIN, floor)
			if m(x, y, m.TRAP) then m:remove(x, y, m.TRAP) end
			m.has_seens(x, y, true)
			m.lites(x, y, true)
		end end
		p:move(32, 20, true)
		m(p.x+1, p.y, m.TERRAIN, tile("water"))
		m(p.x+2, p.y, m.TERRAIN, tile("unique_glow", {function() return _3DNoise, true end}))
		m:centerViewAround(p.x, p.y)
		p:playerFOV()
		-- A constant background isolates opacity and alignment of the fog.
		config.settings.tome.smooth_fov = false
		level.data.foreground = function() core.display.drawQuad(340, 220, 190, 220, 128, 128, 128, 255) end
		level.data.weather_particle, level.data.weather_shader = nil, nil
		fog = Shader.new("weather_vapours", {color={1,0,0,0.9}, zoom=4, evolve_factor=1e12, move_factor=1e12})
		assert((fog.shad ~= nil) == (enabled and core.browser.shaderWeather > 0))
	end

	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		step = step + 1
		if step == 1 then
			setup(self, game.level, game.level.map)
		elseif step == 2 then
			game.level.data.weather_shader = {fog}
		elseif step == 3 then
			-- Same uniform values and camera, change only the vapour target.
			core.browser.shaderWeather = 3 - core.browser.shaderWeather
		elseif step == 4 then
			core.browser.shaderWeather = 3 - core.browser.shaderWeather
			config.settings.tome.sharpen_display = 3
			self:updateMainShader()
			self.talents_cd[assert(self.T_STUNNING_BLOW)] = 40
			if high then compileLibrary() end
		end
		print("QA shader step", step, quality, core.browser.shaderWeather, config.settings.gamma_correction)
	end
end)
