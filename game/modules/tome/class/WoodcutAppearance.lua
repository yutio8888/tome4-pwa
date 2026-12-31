-- Web Open Art appearance lookup, GPL-3.0-or-later.
-- Only select an alternative when the actor has a plain humanoid base
-- sprite. Never write to the actor, its birth definition or its save.
do
local class = require "engine.class"
local races = {Cornac="cornac", Higher="higher", Shalore="shalore", Thalore="thalore", Halfling="halfling"}
local roles = {
	Doombringer="doombringer", Demonologist="demonologist", Possessor="possessor",
	["Writhing One"]="writhing_one", ["Cultist of Entropy"]="cultist_of_entropy",
	Sawbutcher="sawbutcher", Gunslinger="gunslinger", Psyshot="psyshot",
	Annihilator="annihilator", Empyreal="empyreal",
}
local prefix = "/data/gfx/open_art/"
local keys = {}
local function decorate(t)
	if not t or t.prefix~=prefix or not t.actorImage or t.woodcutRoles==t.actorImage then return end
	local lookup = t.actorImage
	local function selectRole(actor, portrait)
		local d = actor.descriptor
		if not portrait and type(d)=="table" and not actor.has_custom_tile and not actor.moddable_tile then
			local role, race = roles[d.subclass], races[d.subrace]
			if role and race and (d.sex=="Male" or d.sex=="Female") then
				local tail = "_"..d.sex:lower()..".png"
				if actor.image=="player/"..race..tail then
					local path = "player/woodcut_"..role..tail
					if keys[path]==nil then keys[path]=fs.exists(prefix..path) end
					if keys[path] then return path end
				end
			end
		end
		return lookup(actor,portrait)
	end
	t.actorImage,t.woodcutRoles = selectRole,selectRole
end

-- Use the same resolved outfit as the map. Draw a larger print only at
-- the equipment widget's actor slot. In particular, never substitute a
-- player-shaped dummy for a projection, another body or a layered actor.
local function installDolls(Map)
	local Doll = require "engine.ui.EquipDoll"
	if Doll.woodcutPrint then return end
	local ui = setmetatable({ui=""}, {__index=require "engine.ui.Base"})
	local function portraitPath(tiles,actor)
		if not tiles or tiles.prefix~=prefix or not tiles.use_images or not tiles.actorImage
			or not actor or actor.replace_display or actor.has_custom_tile or actor.moddable_tile
			or actor.add_displays and #actor.add_displays>0 or actor.add_mos and #actor.add_mos>0
			or type(actor.descriptor)~="table" or type(actor.image)~="string" then return end
		local path = tiles.actorImage(actor) or actor.image
		local name = path:match("^player/([%w_]+%.png)$") or path:match("^player/(amber/[%w_]+%.png)$")
		if not name then return end
		local file = "doll/"..name
		if keys[file]==nil then keys[file]=fs.exists(prefix..file) end
		if keys[file] then return file end
	end
	Doll.woodcutPrint = portraitPath

	-- Forward layout and last_display_x/y updates to the live widget. Only
	-- the receiver of the preview draw is local to this call. Equipment,
	-- slots, tooltips and the saved actor never see a different instance.
	local display = Doll.display
	local function paint(self, tiles, x, y, w, h)
		local tex = self.texture
		tex.t:toScreenPrecise(x,y,w,h,0,tex.w/tex.tw,0,tex.h/tex.th)
	end
	function Doll:display(...)
		local path = portraitPath(Map.tiles,self.actor)
		if not path then return display(self,...) end
		local view = self.woodcutPreview
		if not view or view.actor.path~=path then
			local ink = {path=path,texture=ui:getUITexture("open_art/"..path),toScreen=paint}
			view = setmetatable({actor=ink}, {__index=self,__newindex=self})
			self.woodcutPreview = view
		end
		return display(view,...)
	end
end

-- The Web menu can cache the original alias table before add-ons mount.
-- Install on existing repositories and on subsequent map and birth previews.
-- Do not overload the base pack's amber.lua or invalidate the terrain cache.
class:bindHook("ToME:load",function()
	if not core.browser then return end
	local Tiles = require "engine.Tiles"
	local Map = require "engine.Map"
	if not Tiles.woodcutRoleInit then
		local init = Tiles.init
		function Tiles:init(...)
			init(self,...)
			decorate(self)
		end
		Tiles.woodcutRoleInit = true
	end
	decorate(Map.tiles)
	decorate(Map.tilesSurface)
	decorate(Map.tilesTactic)
	decorate(Map.tilesEffects)
	installDolls(Map)
end)
end
