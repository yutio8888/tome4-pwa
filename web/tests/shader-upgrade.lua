-- Test-only add-on. A random crystal rat originally made rollback fail
-- because an auxiliary map object's shader leaked into the NPC's save.
local class = require "engine.class"
class:bindHook("ToME:load", function()
	local Game = require "mod.class.Game"
	local display, checked = Game.display, false
	function Game:display(...)
		local level = self.level
		if self == game and not checked and level and level.map and level.map.finished and self.player then
			checked = true
			if not core.browser.shaderQuality then
				if level.qa_overlay then
					assert(not level.qa_overlay.add_mos[1]._shader)
					assert(not level.data.weather_shader[1].shad)
					assert(not level.starfield_shader.shad and not level.back_shader.shad)
					print("QA hook shader rollback")
				end
			elseif not level.qa_overlay then
				local Shader = require "engine.Shader"
				local image = "npc/vermin_rodent_giant_crystal_rat.png"
				local npc = require("mod.class.NPC").new{
					name="Crystal", type="training", subtype="dummy", display="r",
					image=image, color=colors.GREY, level_range={1,1}, life_rating=1,
					add_mos={{image=image, shader="crystalineaura", shader_args={spikeWidth=3},
						textures={{"image", "particles_images/spikes.png"}}}},
				}
				assert(npc:makeMapObject(level.map.tiles, 1))
				assert(Shader.progs["crystalineaura[spikeWidth=3]"].shad)
				assert(not npc.add_mos[1]._shader)
				level.qa_overlay = npc
				level.data.weather_shader = {Shader.new("weather_vapours", {zoom=3})}
				level.starfield_shader = Shader.new("starfield")
				level.back_shader = Shader.new("funky_bubbles")
				print("QA hook shader prepared")
			else
				local effect = level.data.weather_shader[1]
				assert(effect.shad and effect.args.zoom == 3)
				assert(level.back_shader.shad and not level.starfield_shader.shad)
				assert(level.qa_overlay.add_mos[1].shader_args.spikeWidth == 3)
				print("QA hook shader restored")
			end
		end
		return display(self, ...)
	end
end)
