-- TE4 - T-Engine 4
-- Copyright (C) 2009 - 2019 Nicolas Casalini
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
--
-- Nicolas Casalini "DarkGod"
-- darkgod@te4.org

require "engine.class"
local Map = require "engine.Map"
local Shader = require "engine.Shader"

--- handles targetting
-- @classmod engine.Target
module(..., package.seeall, class.make)

_M.defaults = {}

function _M:init(map, source_actor)
	self.display_x, self.display_y = map.display_x, map.display_y
	self.w, self.h = map.viewport.width, map.viewport.height
	self.tile_w, self.tile_h = map.tile_w, map.tile_h
	self.active = false
	self.target_type = {}
	self.cursor_rotate = 0

	self.cursor = engine.Tiles:loadImage("target_cursor.png"):glTexture()
	self.arrow = engine.Tiles:loadImage("target_arrow.png"):glTexture()

	self:createTextures()

	self.source_actor = source_actor

	-- Setup the tracking target table
	-- Notice its values are set to weak references, this has no effects on the number for x and y
	-- but it means if the entity field is set to an entity, when it disappears this link wont prevent
	-- the garbage collection
	self.target = {x=self.source_actor.x, y=self.source_actor.y, entity=nil}
--	setmetatable(self.target, {__mode='v'})
end

function _M:createTextures()
	self._highlight_alpha = self.fbo and 150 or 90
	--Use power of two (pot) width and height, rounded up
	local pot_width = math.pow(2, math.ceil(math.log(self.tile_w-0.1) / math.log(2.0)))
	local pot_height = math.pow(2, math.ceil(math.log(self.tile_h-0.1) / math.log(2.0)))
	self.sr = core.display.newSurface(pot_width, pot_height)
	self.sr:erase(255, 0, 0, self._highlight_alpha)
	self.sr = self.sr:glTexture()
	self.sb = core.display.newSurface(pot_width, pot_height)
	self.sb:erase(0, 0, 255, self._highlight_alpha)
	self.sb = self.sb:glTexture()
	self.sg = core.display.newSurface(pot_width, pot_height)
	self.sg:erase(0, 255, 0, self._highlight_alpha)
	self.sg = self.sg:glTexture()
	self.sy = core.display.newSurface(pot_width, pot_height)
	self.sy:erase(255, 255, 0, self._highlight_alpha)
	self.sy = self.sy:glTexture()
	self.syg = core.display.newSurface(pot_width, pot_height)
	self.syg:erase(153, 204, 50, self._highlight_alpha)
	self.syg = self.syg:glTexture()
end

function _M:enableFBORenderer(texture, shader)
	self._fbo_scale_x = 1
	self._fbo_scale_y = 1
	if not shader or not core.display.fboSupportsTransparency then
		self.fbo = nil
		self:createTextures()
		return
	end
	local vw, vh = Map.viewport.width, Map.viewport.height
	self.fbo = nil
	if game and game.computeMapFBOSize then
		local pw, ph = game:computeMapFBOSize(vw, vh, Map.display_x, Map.display_y)
		if pw and ph then
			self.fbo = core.display.newFBO(pw, ph, 1, vw, vh)
			if self.fbo then
				self._fbo_scale_x = pw / vw
				self._fbo_scale_y = ph / vh
			end
		end
	end
	if not self.fbo then
		self.fbo = core.display.newFBO(vw, vh)
	end
	if not self.fbo then
		self:createTextures()
		return
	end

	self.fbo_shader = Shader.new(shader)
	if not self.fbo_shader.shad then
		self.fbo = nil
		self._fbo_scale_x = 1
		self._fbo_scale_y = 1
		self:createTextures()
		return
	end

	self.targetshader = engine.Tiles:loadImage(texture):glTexture()
	self:createTextures()
end

local function currentMapZoom()
	return (game and game.level and game.level.map and game.level.map.zoom) or Map.zoom or 1
end

local function currentZoomedTileSize(self)
	local map = game and game.level and game.level.map
	if map and map.getZoomedTileSize then
		return map:getZoomedTileSize(nil, self.tile_w, self.tile_h)
	end
	local zoom = currentMapZoom()
	local tw = self.tile_w or (map and map.tile_w) or Map.tile_w or 64
	local th = self.tile_h or (map and map.tile_h) or Map.tile_h or 64
	return math.max(1, math.floor(tw * zoom + 0.5)), math.max(1, math.floor(th * zoom + 0.5))
end

function _M:displayArrow(sx, sy, tx, ty, full)
	local x, y = (tx*2.5 + sx) / 3.5, (ty*2.5 + sy) / 3.5
	local ztw, zth = currentZoomedTileSize(self)

	if full then x, y = (tx*3.5 + sx) / 4.5, (ty*3.5 + sy) / 4.5 end

	core.display.glMatrix(true)
	core.display.glTranslate(self.display_x + (x - game.level.map.mx) * ztw + ztw / 2, self.display_y + (y - game.level.map.my + util.hexOffset(x)) * zth + zth / 2, 0)
	core.display.glRotate(180, 1, 0, 0)
	core.display.glRotate(90+util.dirToAngle(util.getDir(tx, ty, sx, sy)), 0, 0, 1)

	self.arrow:toScreenFull(-ztw / 2, -zth / 2, ztw, zth, ztw, zth, 1, 1, 1, full and 1 or 0.85)

	core.display.glMatrix(false)
end

-- The caller owns shader cleanup, including failed mobile draws.
-- Native rendering methods return no values on success.
function _M:compositeHighlights(ztw, zth)
	local shader = self.fbo_shader.shad
	if self.targetshader:bind(1, false) == false then return false end
	if shader:use(true) == false then return false end
	if shader:uniTileSize(ztw * (self._fbo_scale_x or 1), zth * (self._fbo_scale_y or 1)) == false then return false end
	if shader:uniScrollOffset(0, 0) == false then return false end
	return self.fbo:toScreen(self.display_x, self.display_y, Map.viewport.width, Map.viewport.height, shader, 1, 1, 1, 1, true) ~= false
end

-- Snapshot native highlights in tile space. Resolve textures only at draw
-- time, including after a viewport/FBO rebuild between HUD and map display.
function _M:collectHighlights(observer)
	local list = observer.highlights
	local d = {}
	d.display_highlight = function(key,x,y,count)
		list[#list+1] = {key=key,x=x,y=y,count=count,warning=d.warning}
	end
	_M.walkHighlights(self,d,observer)
end

function _M:mergeHighlights(plans)
	local list,index = {},{}
	for _,plan in ipairs(plans) do
		for _,v in ipairs(plan.highlights) do
			local k = v.y*plan.stride+v.x
			index[k] = index[k] or #list+1
			list[index[k]] = v
		end
	end
	return {highlights=list,hex=plans[1] and plans[1].hex}
end

-- Native release returns no values. Give a failing Lua wrapper one
-- cleanup attempt before falling back, without repeating a successful pop.
local function release(resource,...)
	local ok,result = pcall(resource.use,resource,false,...)
	if ok and result ~= false then return true end
	pcall(resource.use,resource,false,...)
	return false
end

-- Bounds in logical mask coordinates. A short blit must not lose a
-- visible strip. At an overhang, target_fbo samples half a tile away
-- and its linear repeat center sample can pick up the opposite texel.
local function maskBounds(origin,size,first,last,tile,texel)
	local lo = origin > first and 0 or -math.huge
	local hi = origin+size < last and size or math.huge
	if origin < first then
		lo = first-origin+tile/2+texel
		hi = size-texel
	end
	if origin+size > last then
		lo = math.max(lo,texel)
		hi = last-origin-tile/2-texel
	end
	return lo,hi
end

local highlightKeys = {"sb","sg","sr","sy","syg"}
local function canComposite(self,plan,prev,tw,th)
	local fbo,shader = self.fbo,self.fbo_shader and self.fbo_shader.shad
	local view = Map.viewport
	local dx,dy = self.display_x,self.display_y
	local sx,sy = self._fbo_scale_x or 1,self._fbo_scale_y or 1
	if fbo == prev or not (fbo.use and fbo.toScreen and self.targetshader and self.targetshader.bind
		and shader and shader.use and shader.uniTileSize and shader.uniScrollOffset
		and core.shader and core.shader.active() and core.display.FBOActive() and core.display.fboSupportsTransparency())
		or plan.hex or game._runtime_map_quality_cap or (game.getEffectiveMapQuality and game:getEffectiveMapQuality() == "compat")
		or view.width ~= game.level.map.viewport.width or view.height ~= game.level.map.viewport.height
		or not (sx > 0 and sy > 0 and sx < math.huge and sy < math.huge) then return false end
	for _,key in ipairs(highlightKeys) do
		if not (self[key] and self[key].toScreen) then return false end
	end
	local xmin,xmax = maskBounds(dx,view.width,plan.left,plan.right,tw,1/sx)
	local ymin,ymax = maskBounds(dy,view.height,plan.top,plan.bottom,th,1/sy)
	local map = game.level.map
	local visible = false
	for _,v in ipairs(plan.highlights) do
		v.clipped = nil
		local x,y = (v.x-map.mx)*tw,(v.y-map.my)*th
		if x+dx < plan.right and x+dx+tw > plan.left and y+dy < plan.bottom and y+dy+th > plan.top then
			if x < xmin or y < ymin or x+tw > xmax or y+th > ymax then
				if not v.warning then return false end
				v.clipped = true
			elseif not v.warning then visible = true end
		end
	end
	return visible
end

local function drawTarget(self,plan,prev,tw,th)
	local fbo = self.fbo
	if fbo and plan then
		local ok,ready = pcall(canComposite,self,plan,prev,tw,th)
		if not ok or not ready then fbo = nil end
	end
	if fbo then
		-- Begin unwinds on error. Once acquired, restore the parent even
		-- if a draw fails. Only a snapshot can be replayed without running
		-- gameplay callbacks twice.
		local ok,result = pcall(fbo.use,fbo,true,0,0,0,0)
		if ok and result ~= false then
			ok,result = pcall(self.realDisplay,self,0,0,nil,plan,true)
			if release(fbo,prev) and ok and result ~= false then
				ok,result = pcall(self.compositeHighlights,self,tw,th)
				if release(self.fbo_shader.shad) and ok and result then return end
			end
		end
		if not plan then error(ok and "Target framebuffer draw failed" or result) end
	end
	if plan then
		-- A missing or invalid texture must not suppress the cursor.
		pcall(self.realDisplay,self,self.display_x,self.display_y,nil,plan)
	else
		self:realDisplay(self.display_x,self.display_y)
	end
end

function _M:display(dispx, dispy, prevfbo, rotate_keyframes)
	local ox, oy = self.display_x, self.display_y
	local sx, sy = game.level.map._map:getScroll()
	sx = sx + game.level.map.display_x
	sy = sy + game.level.map.display_y
	self.display_x, self.display_y = dispx or sx or self.display_x, dispy or sy or self.display_y

	if self.active then
		local ztw, zth = currentZoomedTileSize(self)
		local ui = game.uiset
		local handled,plan,rect
		if ui and ui.prepareTargetHighlights and util.isMobileUI and util.isMobileUI() then
			handled,plan,rect = ui:prepareTargetHighlights(self)
		end
		if handled and plan then
			local map = game.level.map
			plan.left,plan.top = map.display_x,map.display_y
			plan.right,plan.bottom = plan.left+map.viewport.width,plan.top+map.viewport.height
			if rect then
				plan.left,plan.top = math.max(plan.left,rect.x),math.max(plan.top,rect.y)
				plan.right,plan.bottom = math.min(plan.right,rect.x+rect.w),math.min(plan.bottom,rect.y+rect.h)
			end
		end
		if not handled or plan and #plan.highlights > 0 then
			drawTarget(self,plan,prevfbo,ztw,zth)
			if handled then ui:displayTargetWarnings(plan,rect,ztw,zth) end
		end

		local firstx,firsty = plan and plan.firstx,plan and plan.firsty
		if (not self.target_type.immediate_keys or plan) and self.target and self.target.x and self.cursor and self.cursor.toScreen then
			core.display.glMatrix(true)
			core.display.glTranslate(self.display_x + (self.target.x - game.level.map.mx) * ztw + ztw / 2, self.display_y + (self.target.y - game.level.map.my + util.hexOffset(self.target.x)) * zth + zth / 2, 0)
			if rotate_keyframes then
				self.cursor_rotate = self.cursor_rotate - rotate_keyframes / 2
				core.display.glRotate(self.cursor_rotate, 0, 0, 1)
			end
			self.cursor:toScreen(-ztw / 2, -zth / 2, ztw, zth)
			core.display.glMatrix(false)
		end

		if self.target_type.immediate_keys then
			for dir, spot in pairs(util.adjacentCoords(self.target_type.start_x, self.target_type.start_y)) do
				self:displayArrow(self.target_type.start_x, self.target_type.start_y, spot[1], spot[2], firstx == spot[1] and firsty == spot[2])
			end
		end
	end

	self.display_x, self.display_y = ox, oy
end

-- Being completely blocked by the corner of an adjacent tile is annoying, so let's make it a special case and hit it instead.
_M.defaults.display_blocked_by_adjacent = function(self, d)
	if d.blocked_corner_x then
		d.block = true
		d.hit = true
		d.hit_radius = false
		stopped = true
		if self.target_type.min_range and core.fov.distance(self.target_type.start_x, self.target_type.start_y, d.lx, d.ly) < self.target_type.min_range then
			d.s = self.sr
		end
		if game.level.map:isBound(d.blocked_corner_x, d.blocked_corner_y) then
			d.display_highlight(d.s, d.blocked_corner_x, d.blocked_corner_y)
		end
		d.s = self.sr
	end
end

_M.defaults.display_check_block_path = function(self, d)
	d.block, d.hit, d.hit_radius = false, true, true
	if self.target_type.block_path then
		d.block, d.hit, d.hit_radius = self.target_type:block_path(d.lx, d.ly, true)
	end
end

-- Update coordinates and set color
_M.defaults.display_update_hit = function(self, d)
	if d.hit then
		d.stop_x, d.stop_y = d.lx, d.ly
		if not d.block and d.hit == "unknown" then d.s = self.sy end
	else
		d.s = self.sr
	end
end

_M.defaults.display_update_radius = function(self, d)
	if d.hit_radius then
		d.stop_radius_x, d.stop_radius_y = d.lx, d.ly
	end
end

_M.defaults.display_update_min_range = function(self, d)
	if self.target_type.min_range then
		-- Check if we should be "red"
		if core.fov.distance(self.target_type.start_x, self.target_type.start_y, d.lx, d.ly) < self.target_type.min_range then
			d.s = self.sr
		-- Check if we were only "red" because of minimum distance
		elseif d.s == self.sr then
			d.s = self.sb
		end
	end
end

_M.defaults.display_line_step = function(self, d)
	d.display_highlight(d.s, d.lx, d.ly)
end

_M.defaults.display_on_block = function(self, d)
	d.s = self.sr
	d.stopped = true
end

_M.defaults.display_on_block_corner = function(self, d)
	d.block = true
	d.stopped = true
	d.hit_radius = false
	d.s = self.sr
	-- double the fun :-P
	if game.level.map:isBound(d.blocked_corner_x, d.blocked_corner_y) then
		if self.target_type.display_corner_block then
			self.target_type.display_corner_block(self, d)
		else
			d.display_highlight(d.s, d.blocked_corner_x, d.blocked_corner_y, 2)
		end
	end
end

_M.defaults.display_default_target = function(self, d)
	-- Entity tracking, if possible and if visible
	if self.target.entity and self.target.entity.x and self.target.entity.y and game.level.map.seens(self.target.entity.x, self.target.entity.y) then
		self.target.x, self.target.y = self.target.entity.x, self.target.entity.y
	end
	self.target.x = self.target.x or self.source_actor.x
	self.target.y = self.target.y or self.source_actor.y
end

function _M:realDisplay(dispx, dispy, display_highlight, plan, mask)
	if not display_highlight then
		local tw,th = currentZoomedTileSize(self)
		local map = game.level.map
		local hex = util.isHex and util.isHex()
		-- Reuse mask textures on a direct fallback at native direct opacity.
		local fade = plan and not mask and self._highlight_alpha == 150
		display_highlight = function(texture,tx,ty,count)
			count = count or 1
			if not plan and self.target_type.filter and not self.target_type.no_filter_highlight and self.target_type.filter(tx,ty) then count = count+1 end
			local x,y = (tx-map.mx)*tw,(ty-map.my+(hex and util.hexOffset(tx) or 0))*th
			local w,h = tw,th
			if plan then
				if not texture or not texture.toScreen then return end
				local px,py = x+self.display_x,y+self.display_y
				if px >= plan.right or py >= plan.bottom or px+tw <= plan.left or py+th <= plan.top then return end
				if not mask then
					local left,top = math.max(plan.left,math.floor(px)),math.max(plan.top,math.floor(py))
					w,h = math.min(plan.right,math.floor(px+tw))-left,math.min(plan.bottom,math.floor(py+th))-top
					if w <= 0 or h <= 0 then return end
					x,y = left-dispx,top-dispy
				end
			end
			local draw = hex and texture.toScreenHighlightHex or texture.toScreen
			for i=1,count do
				if fade then
					if draw(texture,dispx+x,dispy+y,w,h,1,1,1,90/150) == false then return false end
				elseif draw(texture,dispx+x,dispy+y,w,h) == false then return false end
			end
		end
	end
	if plan then
		for _,v in ipairs(plan.highlights) do
			if not (mask and v.clipped) and display_highlight(self[v.key],v.x,v.y,v.count) == false then return false end
		end
		return
	end

	if self.target_type.multiple then
		local make_display_highlight = function(collector)
			return function(texture, tx, ty, count)
				count = count or 1
				collector[tx] = collector[tx] or {}
				collector[tx][ty] = {texture, count}
			end
		end
		local draw_highlight = function(collector)
			for x, ys in pairs(collector) do
				for y, tex in pairs(ys) do
					display_highlight(tex[1], x, y, tex[2])
				end
			end
		end

		local target_type = self.target_type

		local textures = {}
		local sub_display_highlight = make_display_highlight(textures)
		for _, tt in ipairs(target_type) do
			self.target_type = tt
			self:realDisplay(dispx, dispy, sub_display_highlight)
		end
		draw_highlight(textures)

		self.target_type = target_type
		return
	end

	local d = {}
	d.display_highlight = display_highlight

	-- Make sure we have a source
	if not self.target_type.source_actor then
		self.target_type.source_actor = self.source_actor
	end

	-- Pick default target
	self.target_type.display_default_target(self, d)

	self.target_type.start_x = self.target_type.start_x or self.target_type.x or self.target_type.source_actor and self.target_type.source_actor.x or self.x
	self.target_type.start_y = self.target_type.start_y or self.target_type.y or self.target_type.source_actor and self.target_type.source_actor.y or self.y

--	self.cursor:toScreen(dispx + (self.target.x - game.level.map.mx) * self.tile_w * Map.zoom, dispy + (self.target.y - game.level.map.my) * self.tile_h * Map.zoom, self.tile_w * Map.zoom, self.tile_h * Map.zoom)

	-- Do not display if not requested
	if not self.active then return end

	self:walkHighlights(d)
	d[1] = "Target:realDisplay"
	self:triggerHook(d)
end

-- Both display modes run this traversal. With a read-only observer, use
-- symbolic texture keys so a cached frame never owns graphics resources.
local palette = {sb="sb", sr="sr", sg="sg", sy="sy", syg="syg"}
-- Keep the built-in operations private. Extensions may replace defaults.
local builtin = {
	display_update_hit = _M.defaults.display_update_hit,
	display_update_radius = _M.defaults.display_update_radius,
	display_line_step = _M.defaults.display_line_step,
	display_on_block = _M.defaults.display_on_block,
}

-- A stopped line can still emit native warning tiles. Disable corner
-- queries first (nil would reinstall terrain checks). A bad extension
-- iterator must not leave a partial warning or invalidate known hits.
local function advanceHighlight(d,force,observer,steps)
	if not observer or not d.stopped then
		d.lx,d.ly,d.blocked_corner_x,d.blocked_corner_y = d.l:step(force)
		return
	end
	local ox,oy,tx,ty = observer.ox,observer.oy,observer.tx,observer.ty
	if observer.hex or (not force and d.lx == tx and d.ly == ty) then
		d.lx = nil
		return
	end
	if not d.detached then
		d.l:set_corner_block(false)
		d.detached = true
	end
	local ok,x,y = pcall(d.l.step,d.l,force)
	if ok and type(x) == "number" and type(y) == "number" and math.max(math.abs(x-d.lx),math.abs(y-d.ly)) == 1
		and math.max(math.abs(x-ox),math.abs(y-oy)) == steps+1
		and (x-d.lx)*(tx-ox) >= 0 and (y-d.ly)*(ty-oy) >= 0
		and (force or math.abs(x-ox)<=math.abs(tx-ox) and math.abs(y-oy)<=math.abs(ty-oy)) then
		d.lx,d.ly,d.blocked_corner_x,d.blocked_corner_y = x,y,nil,nil
		return
	end
	if not ok or x then
		local list = observer.highlights
		while list[#list] and list[#list].warning do list[#list] = nil end
	end
	d.lx = nil
end

function _M:walkHighlights(d, observer)
	local t, map = self.target_type, observer and observer.map or game.level.map
	local tx,ty = self.target.x,self.target.y
	local ox,oy = t.start_x,t.start_y
	local ops = t
	if observer then
		ops = builtin
		ox,oy = observer.ox,observer.oy
		tx,ty = observer.tx,observer.ty
		self = palette
	end
	d.s = self.sb
	if observer then
		d.l = core.fov.line(ox,oy,tx,ty,observer.opaque)
		if not (d.l and d.l.step and d.l.set_corner_block) then return end
		d.l:set_corner_block(observer.block_corner)
	elseif t.source_actor.lineFOV then
		d.l = t.source_actor:lineFOV(tx,ty,nil,nil,ox,oy)
	else
		d.l = core.fov.line(ox,oy,tx,ty)
	end
	if not observer then
		d.l:set_corner_block(t.block_path and function(_, bx, by)
			local b,h,hr = t:block_path(bx,by,true)
			return b and h and not hr
		end or function() return false end)
	end

	d.lx,d.ly,d.blocked_corner_x,d.blocked_corner_y = d.l:step(t.force_max_range)
	d.stop_x,d.stop_y,d.stop_radius_x,d.stop_radius_y = ox,oy,ox,oy
	d.stopped = false
	d.firstx,d.firsty = d.lx,d.ly
	-- An adjacent unknown tile can end the walk before any highlight.
	if observer then observer.firstx,observer.firsty = d.firstx,d.firsty end
	if not observer then
		ops.display_blocked_by_adjacent(self,d)
	elseif d.blocked_corner_x then
		-- ActorProject hits the adjacent corner, not the diagonal beyond it.
		observer.blocked = true
		d.stop_x,d.stop_y = d.blocked_corner_x,d.blocked_corner_y
		if not observer.movement then d.display_highlight(self.sb,d.stop_x,d.stop_y) end
		d.lx = nil
	end

	local steps = 0
	while d.lx and d.ly do
		if observer then
			steps = steps + 1
			if steps > observer.step_limit then
				-- A forced ray can extend beyond the selected point. Never
				-- treat an exhausted budget as an impact or explosion center.
				observer.highlights,observer.area,observer.friends,observer.self_hit = {},{},{},nil
				return
			end
			if d.lx < 0 or d.ly < 0 or d.lx >= map.w or d.ly >= map.h then break end
		end
		if not d.stopped then
			if observer then
				d.s = self.sb
				d.block,d.hit,d.hit_radius = observer.path_step(d.lx,d.ly)
			else
				ops.display_check_block_path(self,d)
			end
			ops.display_update_hit(self,d)
			ops.display_update_radius(self,d)
			if not observer then ops.display_update_min_range(self,d) end
		end

		if observer then
			if observer.movement and d.block then break end
			d.warning = d.stopped or not d.hit
			if d.warning then
				local span = math.max(math.abs(tx-ox),math.abs(ty-oy))
				d.warning_start = d.warning_start or steps
				if observer.hex or steps == 1 or span > 32 or span-steps >= 24 or steps-d.warning_start >= 24
					or t.filter or t.simple_dir_request or t.stop_before_target or t.line_function or t.grid_exclude then break end
			end
			local distance = core.fov.distance(ox,oy,d.lx,d.ly)
			local restricted = not t.no_restrict and not t.mobile_allow_out_of_range
			if not d.stopped and d.hit and observer.beam then observer.collect(d.lx,d.ly) end
			if observer.movement then
				d.s = observer.movement(d.lx,d.ly)
			elseif restricted and (t.min_range and distance < t.min_range or t.range and distance > t.range)
				or observer.max_range and distance > observer.max_range then d.s = self.sr
			elseif observer.unknown or observer.uncertain or observer.range_stop then d.s = self.sy
			elseif not d.stopped and observer.warn_range and distance > observer.warn_range then d.s = self.sy end
		end
		if ops.display_line_step and t.display_line_step ~= false then ops.display_line_step(self,d) end
		if d.block then ops.display_on_block(self,d) end
		if t.force_max_range then
			if d.stopped and not (observer and observer.unknown) then break end
			if core.fov.distance(ox,oy,d.lx,d.ly) > (t.range or 20) then break end
		end
		advanceHighlight(d,t.force_max_range,observer,steps)
		if d.blocked_corner_x and not d.stopped then
			if observer then
				observer.blocked = true
				break
			end
			ops.display_on_block_corner(self,d)
		end
	end

	if observer then
		d.warning = nil
		if observer.movement and (tx == ox and ty == oy or observer.blocked ~= nil or observer.range_stop) then
			if not observer.unknown and (observer.seen or observer.remembered or tx == ox and ty == oy) then
				d.display_highlight(self.sr,tx,ty)
			end
			return
		end
		if observer.unknown and not observer.beam then return end
		if t.min_range and core.fov.distance(ox,oy,d.stop_x,d.stop_y) < t.min_range then
			observer.area,observer.friends,observer.self_hit = {},{},nil
			return
		end
		if observer.shape ~= "wall" and observer.shape ~= "triangle" then observer.collect(d.stop_x,d.stop_y) end
	end
	local function block(_,x,y)
		if observer then return observer.rad_blocker(nil,x,y) end
		if t.block_radius and t:block_radius(x,y,true) then return true end
	end
	local function apply(_,x,y)
		if observer then
			local draw,unknown = observer.collect(x,y,true)
			if not draw then return end
			d.display_highlight((unknown or observer.uncertain) and self.syg or self.sg,x,y)
		elseif not t.no_restrict and not map.remembers(x,y) and not map.seens(x,y) then
			d.display_highlight(self.syg,x,y)
		else
			d.display_highlight(self.sg,x,y)
		end
	end
	local x,y,w,h = d.stop_radius_x,d.stop_radius_y,map.w,map.h
	local shape = observer and observer.shape
	local sight = observer and observer.sight_blocker
	if (not shape or shape == "widebeam") and t.widebeam and t.widebeam > 0 then
		core.fov.calc_wide_beam(x,y,w,h,ox,oy,t.widebeam,block,apply,sight)
	end
	if (not shape or shape == "ball") and t.ball and t.ball > 0 then
		core.fov.calc_circle(x,y,w,h,t.ball,block,apply,nil)
	end
	if (not shape or shape == "triangle") and t.triangle then
		core.fov.calc_triangle(x,y,w,h,t.triangle,t.triangle_mode or "center",block,apply,sight)
	end
	if (not shape or shape == "cone") and t.cone and t.cone > 0 then
		core.fov.calc_beam_any_angle(x,y,w,h,t.cone,t.cone_angle or 55,ox,oy,tx-ox,ty-oy,block,apply,nil)
	end
	if (not shape or shape == "wall") and t.wall and t.wall > 0 then
		core.fov.calc_wall(x,y,w,h,t.wall,t.halfmax_spots,ox,oy,tx-ox,ty-oy,block,apply,nil)
	end
end

--- Determine if a grid blocks projection along a path based on targeting table parameters
-- @see Target:getType(t) below
-- @param typ = updated targeting table (from Target:getType)
-- @param lx, ly = grid coordinates
-- @param for_highlights [type=boolean] grid highlighting mode for player targeting
-- @return[1] [type=boolean] grid blocks the projection
-- @return[2] [type=boolean] grid may be hit by the projection
-- @return[2] "unknown" (with for_highlights) if the grid is unknown
-- @return[3] [type=boolean] grid blocks the projection, path around not allowed (corner blocked)
_M.defaults.block_path = function(typ, lx, ly, for_highlights)
	local map = game.level.map
	if not map:isBound(lx, ly) then
		return true, false, false
	elseif not typ.no_restrict then
		if typ.range and typ.start_x then
			local dist = core.fov.distance(typ.start_x, typ.start_y, lx, ly)
			if dist > typ.range then return true, false, false end
		elseif typ.range and typ.source_actor and typ.source_actor.x then
			local dist = core.fov.distance(typ.source_actor.x, typ.source_actor.y, lx, ly)
			if dist > typ.range then return true, false, false end
		end
		local is_known = map.remembers(lx, ly) or map.seens(lx, ly)
		if typ.requires_knowledge and not is_known then
			return true, false, false
		end
		local trn_block, trn_pass
		if not typ.pass_terrain then -- check terrain
			trn_block = map:checkEntity(lx, ly, engine.Map.TERRAIN, "block_move") or false
			if trn_block then 
				trn_pass = map:checkEntity(lx, ly, engine.Map.TERRAIN, "pass_projectile") or false
				if not trn_pass then -- blocked by terrain
					if for_highlights and not is_known then
						return false, "unknown", true
					else
						return true, true, false
					end
				end
			end
		end
		-- If the projection is blocked by something other than terrain, the grid should be hit
		if typ.stop_block then -- check all entities
			 -- get #blocking entities and subtract for each entity that can be explicitly passed through
			local nb = map:checkAllEntitiesCount(lx, ly, "block_move")
			if nb > 0 then -- decrement for passable terrain
				if trn_block == nil then trn_block = map:checkEntity(lx, ly, engine.Map.TERRAIN, "block_move") end
				if trn_block and (typ.pass_terrain or (trn_pass == nil and map:checkEntity(lx, ly, engine.Map.TERRAIN, "pass_projectile") or trn_pass)) then
				nb = nb - 1
				end
			end
			if nb > 0 and (typ.friendlyblock ~= nil or not typ.actorblock) then -- decrement for passable actors
				local a = map(lx, ly, engine.Map.ACTOR)
				if a then -- friendly block controls if specified
					if typ.friendlyblock ~= nil and typ.source_actor and typ.source_actor.reactionToward and typ.source_actor:reactionToward(a) >= 0 then
						if not typ.friendlyblock then nb = nb - 1 end
					elseif not typ.actorblock then 
						nb = nb - 1
					end
				end
			end
			if nb > 0 then
				if for_highlights then
					-- Targeting highlight should be yellow if the grid is not known
					if not is_known then
						return false, "unknown", true
					-- Don't show the path as blocked if it's blocked by an actor we can't see
					elseif nb == 1 and typ.source_actor and typ.source_actor.canSee and not typ.source_actor:canSee(map(lx, ly, engine.Map.ACTOR)) then
						return false, true, true
					end
				end
				return true, true, true
			end
		end
		if for_highlights and not is_known then
			return false, "unknown", true
		end
	end
	-- Projection not blocked, grid is hit
	return false, true, true
end

--- Determine if a grid blocks projection based on targeting table parameters (radius test)
-- @see Target:getType(t) below
-- @param typ = updated targeting table (from Target:getType)
-- @param lx, ly = grid coordinates
-- @param for_highlights [type=boolean] grid highlighting mode for player targeting
-- @return[1] [type=boolean] grid blocks the projection
local MAP_TERRAIN = Map.TERRAIN
local MAP_ACTOR = Map.ACTOR
local stockMapIsBound = Map.isBound

_M.defaults.block_radius = function(typ, lx, ly, for_highlights)
	local map = game.level.map
	if map.isBound == stockMapIsBound then
		if not lx or not ly or lx < 0 or lx >= map.w or ly < 0 or ly >= map.h then return true end
	elseif not map:isBound(lx, ly) then
		return true
	end
	if typ.no_restrict then return end
	if typ.requires_knowledge and not (map.remembers(lx, ly) or map.seens(lx, ly)) then return true end

	local blocked, trn_block, trn_pass
	if not typ.pass_terrain then -- check terrain
		trn_block = map:checkEntity(lx, ly, MAP_TERRAIN, "block_move") or false
		if trn_block then 
			trn_pass = map:checkEntity(lx, ly, MAP_TERRAIN, "pass_projectile") or false
			if not trn_pass then blocked = true end -- blocked by terrain
		end
	end
	if not blocked and typ.stop_block then -- check all entities
		 -- get #blocking entities and subtract for each entity that can be explicitly passed through
		local nb = map:checkAllEntitiesCount(lx, ly, "block_move")
		if nb > 0 then -- decrement for passable terrain
			if trn_block == nil then trn_block = map:checkEntity(lx, ly, MAP_TERRAIN, "block_move") end
			if trn_block and (typ.pass_terrain or (trn_pass == nil and map:checkEntity(lx, ly, MAP_TERRAIN, "pass_projectile") or trn_pass)) then
				nb = nb - 1
			end
		end
		
		if nb > 0 then
			local a = map(lx, ly, MAP_ACTOR)
			if a then -- decrement for passable actors
				-- For targeting highlights, don't show as blocked if the player can't see the actor
				if for_highlights and typ.source_actor and typ.source_actor.canSee and not typ.source_actor:canSee(a) then
					nb = nb - 1
				else
					if typ.friendlyblock == nil and not typ.actorblock then  -- friendly block controls if specified
						nb = nb - 1
					else
						if typ.friendlyblock ~= nil and typ.source_actor and typ.source_actor.reactionToward and typ.source_actor:reactionToward(a) >= 0 then
							if not typ.friendlyblock then nb = nb - 1 end
						elseif not typ.actorblock then 
							nb = nb - 1
						end
					end
				end
			end
		end
		if nb > 0 then blocked = true end
	end
	-- treat unknown grids as non-blocking for player targeting highlights
	if blocked and not (for_highlights and not (map.remembers(lx, ly) or map.seens(lx, ly))) then return true end
end

--- targeting type strings -> modification function.
_M.types_def = {
	ball = function(dest, src) dest.ball = src.radius end,
	cone = function(dest, src)
		dest.cone = src.radius
		dest.cone_angle = src.cone_angle or 55
		dest.selffire = false
	end,
	wall = function(dest, src)
		if util.isHex() then
			--with a hex grid, a wall should only be defined by the number of spots
			src.halfmax_spots = src.halflength
			src.halflength = 2 * src.halflength
		end
		dest.wall = src.halflength
		end,
	bolt = function(dest, src) dest.stop_block = true end,
	beam = function(dest, src) dest.line = true end,
	widebeam = function(dest, src) dest.widebeam = src.radius end,
	triangle = function(dest, src) dest.triangle = src.tri_points dest.triangle_mode = src.tri_src end,
}

local function targetDefaults(self, t)
	-- Default type def
	local target_type = {
		range = 20,
		selffire = true,
		friendlyfire = true,
		actorblock = true,
	}
	for k, v in pairs(self.defaults) do target_type[k] = v end

	-- And now modify for the default types
	if t.type then
		for type_name, fun in pairs(self.types_def) do
			if t.type:find(type_name) then fun(target_type, t) end
		end
	end

	return target_type
end

-- Record iteration order as well as identity. Even deleting and restoring a
-- field can change the insertion order of the expanded target.
local function snapshot(def)
	local fields = {}
	for k, v in pairs(def) do
		fields[#fields + 1] = k
		fields[#fields + 1] = v
	end
	return fields
end

local function unchanged(def, fields)
	if getmetatable(def) ~= nil then return false end
	local i = 1
	for k, v in pairs(def) do
		if fields[i] ~= k or fields[i+1] ~= v then return false end
		i = i + 2
	end
	return i == #fields + 1
end

local defaults, definitions = _M.defaults, _M.types_def
local defaultFields, definitionFields
local clone, update, find, iterate = table.clone, table.update, string.find, pairs
-- Wrappers installed before module initialization are not engine helpers.
-- Stripped or unavailable source information conservatively disables plans.
local function functionInfo(fn)
	if type(fn) == "function" and debug and type(debug.getinfo) == "function" then
		return debug.getinfo(fn, "S")
	end
end
local function engineUtility(fn)
	local info = functionInfo(fn)
	return info and type(info.source) == "string" and info.source:match("engine/utils%.lua$") ~= nil
end
local function isBuiltinC(fn)
	local info = functionInfo(fn)
	return info and info.what == "C"
end
local trusted = engineUtility(clone) and engineUtility(update) and isBuiltinC(find) and isBuiltinC(iterate)
-- A different C function can also be installed under an iterator name.
if trusted then
	local ok, iterator = pcall(iterate, {})
	trusted = ok and iterator == next and isBuiltinC(next)
end
local function builtinDefinitions()
	return trusted and defaults == rawget(_M, "defaults") and definitions == rawget(_M, "types_def")
		and pairs == iterate and string.find == find and table.clone == clone and table.update == update
		and unchanged(defaults, defaultFields) and unchanged(definitions, definitionFields)
end

-- Only scalar constants, built-in methods and these private placeholders
-- enter a plan. Resolve dynamic fields from the current clone on each call.
-- Use the real pattern loop at setup (widebeam also matches beam).
local radius, angle, points, mode = {}, {}, {}, {}
local plans, withoutRadius = {}, {}
local noPoints, noMode, neither
if trusted then
	defaultFields, definitionFields = snapshot(defaults), snapshot(definitions)
	for _, name in ipairs{"hit", "bolt", "beam", "ball", "cone", "widebeam", "triangle"} do
		plans[name] = snapshot(targetDefaults(_M, {
			type = name, radius = radius, cone_angle = angle, tri_points = points, tri_src = mode,
		}))
	end
	-- A missing dynamic value changes the keys visited by table.update.
	for _, name in ipairs{"ball", "cone", "widebeam"} do
		withoutRadius[name] = snapshot(targetDefaults(_M, {type = name, cone_angle = angle}))
	end
	noPoints = snapshot(targetDefaults(_M, {type = "triangle", tri_src = mode}))
	noMode = snapshot(targetDefaults(_M, {type = "triangle", tri_points = points}))
	neither = snapshot(targetDefaults(_M, {type = "triangle"}))
end

local function expand(t, plan)
	if t.type == "triangle" then
		if t.tri_points == nil then plan = t.tri_src == nil and neither or noPoints
		elseif t.tri_src == nil then plan = noMode end
	elseif t.radius == nil then
		plan = withoutRadius[t.type] or plan
	end
	-- Plain shallow clone, without the unused skip set.
	local result = {}
	for k, v in pairs(t) do result[k] = v end
	for i = 1, #plan, 2 do
		local k, v = plan[i], plan[i+1]
		if result[k] == nil then
			if v == radius then v = result.radius
			elseif v == angle then v = result.cone_angle or 55
			elseif v == points then v = result.tri_points
			elseif v == mode then v = result.tri_src end
			if v ~= nil then result[k] = v end
		end
	end
	return result
end

--- Interpret a targeting table, applying default fields needed by ActorProject and realDisplay
-- @param t = targeting table to be interpreted/updated, containing specific target parameters
-- @param t.type = string target geometric type, populates other default variables (see below), defined types:
-- 		hit: hit a single grid in LOS
-- 		beam: hit all grids along a LOS path
-- 		bolt: hit the first blocking grid along a LOS path
-- 		ball: hit all grids in a ball around the target
-- 		cone: hit all grids in a cone aimed at the target
-- @param t.range = maximum range from origin to target <default: 20>
-- @param t.min_range = minimum range from origin to target
-- @param t.cone_angle = angle for cone AoE <default: 55°>
-- @param t.radius = radius for ball/cone AoE
-- @param t.grid_exclude = {[x1][y1]=true,...[x2][y2]=true...} Grids to exclude - (makes holes in AoE)
-- @param t.act_exclude = {[uid] = true,...} exclude grids containing actor(s) with the matching uid(s)
-- @param t.selffire = boolean or % chance to project against grids with self <default: true>
-- @param t.friendlyfire = boolean or % chance to project against grids with friendly Actors (based on Actor:reactionToward(target)>0) <default: true>
-- @param t.multiple = boolean t contains multiple indexed targeting tables (interpreted in place)
-- @param t.block_path = function(typ, lx, ly, for_highlights) (default set according to t.type):
--		Determines if/how a projection is blocked along a path
--		returns block (grid blocks), hit (grid hit), hit_radius (grid blocks, path around disallowed)
-- @param t.block_radius = function(typ, lx, ly, for_highlights) (default set according to t.type):
--		Determines if a radial projection from a point is blocked
-- Parameters interpreted by the default blocking functions:
-- @param t.no_restrict = boolean all grids are treated as non-blocking
-- @param t.pass_terrain = boolean pass through all terrain (Grid.pass_projectile also checked)
-- @param t.requires_knowledge = boolean stop at unknown grids (for player)
-- @param t.stop_block = boolean stop at first grid that has any entity (not just terrain) that blocks move
-- @param t.actorblock (req. stop_block) = boolean stop at the first Actor <default: true>
-- @param t.friendlyblock (req. stop_block) = boolean stop/no stop at friendly Actors (overrides actorblock)
-- @return[1] An updated targeting table ready to be used by ActorProject
function _M:getType(t)
	if not t then return {} end

	-- Allow multiple targeting types.
	if t.multiple then
		for k, v in ipairs(t) do
			t[k] = self:getType(v)
		end
		return t
	end

	if rawequal(self, _M) and type(t) == "table" and getmetatable(t) == nil and type(t.type) == "string" then
		local plan = plans[t.type]
		if plan and builtinDefinitions() then return expand(t, plan) end
	end

	-- Add the default values
	t = table.clone(t)
	local target_type = targetDefaults(self, t)
	table.update(t, target_type)
	return t
end

function _M:setActive(v, type)
	if v == nil then
		return self.active
	else
		self.active = v
		if v and type then
			self.target_type = self:getType(type)
			-- Targeting will generally want to stop at unseen/remembered tiles
--			table.update(self.target_type, {requires_knowledge=true})
		else
			self.target_type = {}
		end
	end
end

function _M:freemove(dir)
	local dx, dy = util.dirToCoord(dir, self.target.x, self.target.y)
	self.target.x = (self.target.x or 0) + dx
	self.target.y = (self.target.y or 0) + dy
	self.target.entity = game.level.map(self.target.x, self.target.y, engine.Map.ACTOR)
	if self.on_set_target then self:on_set_target("freemove") end
end

function _M:setDirFrom(dir, src)
	local dx, dy = util.dirToCoord(dir, src.x, src.y)
	self.target.x = src.x + dx
	self.target.y = src.y + dy
	self.target.entity = game.level.map(self.target.x, self.target.y, engine.Map.ACTOR)
	if self.on_set_target then self:on_set_target("dir_from") end
end

function _M:setSpot(x, y, how)
	self.target.x = x
	self.target.y = y
	self.target.entity = game.level.map(self.target.x, self.target.y, engine.Map.ACTOR)
end

function _M:setSpotInMotion(x, y, how)
	if self.on_set_target then self:on_set_target(how) end
end

function _M:scan(dir, radius, sx, sy, filter, kind)
	sx = sx or self.target.x
	sy = sy or self.target.y
	if not sx or not sy then return end

	if not filter and self.target_type and self.target_type.custom_scan_filter then filter = self.target_type.custom_scan_filter end

	kind = kind or engine.Map.ACTOR
	radius = radius or 20
	local actors = {}
	local checker = function(_, x, y)
		if sx == x and sy == y then return false end
		if game.level.map.seens(x, y) and game.level.map(x, y, kind) then
			local a = game.level.map(x, y, kind)

			if (not self.source_actor or self.source_actor:canSee(a)) and (not filter or filter(a)) then
				table.insert(actors, {
					a = a,
					dist = math.abs(sx - x)*math.abs(sx - x) + math.abs(sy - y)*math.abs(sy - y),
					has_los = (self.source_actor and self.source_actor:hasLOS(x, y)) and 1 or 0,
				})
				actors[a] = true
			end
		end
		return false
	end

	if dir ~= 5 then
		-- Get a list of actors in the direction given
		core.fov.calc_beam(sx, sy, game.level.map.w, game.level.map.h, radius, dir, 55, checker, function()end, nil)
	else
		-- Get a list of actors all around
		core.fov.calc_circle(sx, sy, game.level.map.w, game.level.map.h, radius, checker, function()end, nil)
	end

	table.sort(actors, function(a,b)
		if a.has_los == b.has_los then return a.dist<b.dist
		else return a.has_los > b.has_los end
	end)
	if #actors > 0 then
		self.target.entity = actors[1].a
		self.target.x = self.target.entity.x
		self.target.y = self.target.entity.y
		if self.on_set_target then self:on_set_target("scan") end
	end
end

--- Returns the point at distance from the source on a line to the destination
function _M:pointAtRange(srcx, srcy, destx, desty, dist)
	local l = line.new(srcx, srcy, destx, desty)
	local lx, ly = l()
	while lx and ly do
		if core.fov.distance(srcx, srcy, lx, ly) >= dist then break end
		lx, ly = l()
	end
	if not lx then
		return destx, desty
	else
		return lx, ly
	end
end
