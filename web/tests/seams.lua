-- Use one injected tile throughout the level. Move the hotbar away from
-- the bottom edge so that both transparent strips are entirely on screen.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Player = require "mod.class.Player"
	local wait, step = Player.waitTurn, 0
	local zoom = {1, 1.5, 2, 1, 1}
	function Player:waitTurn(...)
		if self ~= game.player then return wait(self, ...) end
		step = step + 1
		local level, m = game.level, game.level.map
		if step == 1 then
			for i = #level.e_array, 1, -1 do
				local e = level.e_array[i]
				if e ~= self then level:removeEntity(e) end
			end
			local floor = game.zone.grid_list.FLOOR:clone()
			floor.image, floor.add_displays, floor.nicer_tiler = "terrain/qa.png", nil, nil
			floor:removeAllMOs(true)
			for y = 0, m.h - 1 do for x = 0, m.w - 1 do
				m(x, y, m.TERRAIN, floor)
				if m(x, y, m.TRAP) then m:remove(x, y, m.TRAP) end
				while m:getObject(x, y, 1) do m:removeObject(x, y, 1) end
				m.has_seens(x, y, true)
				m.lites(x, y, true)
			end end
			self:move(32, 20, true)
			self.sight = 30
			self:playerFOV()
			-- Keep drifting leaves and clouds out of the sampled pixels.
			level.data.weather_particle = nil
			m:removeParticleEmitters()
			for _, particle in ipairs(m.particles) do m:removeParticleEmitter(particle) end
			m:removeParticleEmitters()
		end
		m:setZoomAbsolute(zoom[step])
		m:centerViewAround(self.x, self.y)
		local bar = game.uiset.places.hotkeys
		bar.x, bar.y, bar.w = 80, 536, 1040
		assert(bar.h == 56)
		print("QA gfx seams", step, m:getZoomedTileSize())
	end
end)
