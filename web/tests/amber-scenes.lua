-- Only appended to Game.lua in an isolated Playwright MEMFS.
-- No changes to the packaged game, save files, player settings or network.
do
	local change, display = _M.changeLevelReal, _M.display
	local installed, step, attempt = false, 0, 0
	local Zone = require "engine.Zone"
	local original = Zone.getGenerator
	local views = {"__VIEWS__"}
	local reveal, zoom = false, false -- OPTIONS

	function Zone:getGenerator(kind,...)
		if kind == "map" then
			attempt = attempt+1
			rng.seed(478+attempt)
			math.randomseed(478+attempt)
		end
		return original(self,kind,...)
	end
	function _M:changeLevelReal(...)
		attempt = 0
		rng.seed(479)
		math.randomseed(479)
		return change(self,...)
	end

	local function setCamera(m, x, y, key)
		if zoom then m:setZoomAbsolute(zoom) end
		if reveal then
			m:liteAll(0,0,m.w,m.h)
			m:rememberAll(0,0,m.w,m.h)
			m:seeAll(0,0,m.w,m.h,1)
			if key == "town-derth" then x,y=25,24
			elseif key == "town-last-hope" then x,y=23,25
			elseif key == "slime-tunnels" then x,y=m.w-1,15 end
		end
		m:centerViewAround(x,y)
	end

	-- Check all four pedestal overlays, including the visual transition
	-- normally triggered by a late-game quest. Do not run the quest itself.
	local function checkOrbs(m)
		local paths = {}
		for y=0,m.h-1 do for x=0,m.w-1 do
			local g=m(x,y,m.TERRAIN)
			if g and g.once_used_image then
				local layer = g.add_displays[1]
				local before = layer.image
				assert(before == "terrain/pedestal_01.png")
				assert(m.tiles:hasImage(before) and m.tiles:hasImage(g.once_used_image))
				paths[g.once_used_image] = true
				layer.image = g.once_used_image
				g:removeAllMOs()
				m:updateMap(x,y)
				layer.image = before
				g:removeAllMOs()
				m:updateMap(x,y)
			end
		end end
		for i=2,5 do assert(paths["terrain/pedestal_orb_0"..i..".png"]) end
		print("ART_ORBS_OK")
	end

	local function capture(self, key)
		self.random_escort_levels = {}
		assert(require("engine.Tiles").prefix == "/data/gfx/open_art/", "Open Art required")
		if key ~= "portrait" and key ~= game.zone.short_name then
			game:changeLevel(1,key,{direct_switch=true})
		end
		local m = game.level.map
		setCamera(m, self.x, self.y, key)
		if key == "slime-tunnels" then checkOrbs(m) end
		if key == "portrait" then
			local npc = require("engine.Entity").new{name="Apprentice",image="npc/humanoid_human_apprentice_mage.png"}
			local dialog = require("engine.Chat").new("mage-apprentice-quest",npc,self):invoke()
			local face = dialog:getActorPortrait(self)
			local other = dialog:getActorPortrait(npc)
			print("ART_FACE",self.image,face.image,other.image)
			if m.tiles.actorImage then
				assert(face.image == "portrait/cornac_"..self.descriptor.sex:lower()..".png")
				assert(other.image == "portrait/humanoid_human_apprentice_mage.png")
			end
		end
		local hash, paths = 0, {}
		for y=0,m.h-1 do for x=0,m.w-1 do
			local g=m(x,y,m.TERRAIN)
			local id=(g and (g.define_as or g.name) or "-").."|"
			for i=1,#id do hash=(hash*131+id:byte(i))%2147483647 end
			if g and m.tiles.terrainDisplay then
				local v=m.tiles.terrainDisplay(g,x,y,m)
				if v then paths[v.image]=true end
			end
		end end
		for path in pairs(paths) do
			assert(fs.exists(m.tiles.prefix..path), "Missing map variation "..path)
		end
		if m.tiles.actorImage then
			local sprite = m.tiles.actorImage(self) or self.image
			assert(fs.exists(m.tiles.prefix..sprite))
			print("ART_PLAYER",self.descriptor.subrace,self.descriptor.sex,self.image,sprite)
		end
		print("ART_SCENE",key,game.zone.short_name,game.level.level,self.x,self.y,m.mx,m.my,m.w,m.h,hash)
	end

	function _M:display(...)
		if not installed and self.level and self.player and self.player.x and self.zone.short_name=="trollmire" then
			installed = true
			local Player = require "mod.class.Player"
			local wait = Player.waitTurn
			function Player:waitTurn(...)
				if self ~= game.player then return wait(self,...) end
				step = step+1
				capture(self,assert(views[step]))
			end
		end
		if reveal and step>0 and self.level then
			local m=self.level.map
			m:seeAll(0,0,m.w,m.h,1)
		end
		return display(self,...)
	end
end
