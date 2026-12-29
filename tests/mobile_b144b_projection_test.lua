-- Real Target expansion/display, Mobile targeting HUD and ActorProject resolution.
-- Only the native line, circle, map and display primitives are stand-ins.
local Mobile, host = assert(loadfile("tests/mobile_ui_29b_test.lua"))("production_target")
package.loaded["engine.DamageType"] = {projectingFor=function() end}
local Project = require "engine.interface.ActorProject"
local ui = Mobile.new()
local g = host(true,ui)
local p,map,target = g.player,g.level.map,g.target
g.w,g.h=1714,779
function g:registerDialog(card) self.card=card end
function g:unregisterDialog(card) assert(card==self.card) self.card=nil end
local Map = engine.Map
engine.Grid = {}
package.loaded["engine.Grid"] = engine.Grid
package.loaded["engine.ui.Dialog"] = {}
package.loaded["mod.class.interface.Combat"] = {}
local Grid = require "mod.class.Grid"
local floor = setmetatable({}, {__index=Grid})
map.grid[11] = {[10]={[Map.TERRAIN]=floor}}
config.settings.locale = "en_US"
g.key = g.targetmode_key
ui.layout = {map_rect={x=0,y=0,w=1714,h=771}}
p.uid,p.can_see_cache = 1,{}
local ally = {uid=2,x=14,y=11,name="Guard",block_move=true}
local enemy = {uid=3,x=14,y=10,name="Foe",hostile=true}
local reactions,samples=0,0
local call=getmetatable(map).__call
getmetatable(map).__call=function(...) samples=samples+1 return call(...) end
function p:reactionToward(a) reactions=reactions+1 return a.hostile and -1 or 1 end
local function forbidden() error("unexpected callback") end
local function installLine(src)
	-- Include the private __index and __call used by the live wrapper.
	local body=assert(src:match("function core%.fov%.set_corner_block%(.-function core%.fov%.line%(.-\nend"))
	assert(loadstring("local is_hex=0\n"..body))()
end
p.canSee,p.canSeeNoCache = forbidden,forbidden
function p:check() end
function map:checkEntity(x,y,layer,prop,...)
	local e = self(x,y,layer)
	if e and type(e[prop])=="function" then return e[prop](e,x,y,...) end
	return e and e[prop]
end
function map:checkAllEntities() end
function map:checkAllEntitiesCount() return 0 end
map.grid[14] = {[10]={[Map.ACTOR]=enemy},[11]={[Map.ACTOR]=ally}}
map.grid[10] = {[10]={[Map.ACTOR]=p}}
map.remembers_fn = function() return false end
-- Module selects CIRCLE_ROUND. Keep the inherited 29b fixture unchanged.
local euclidean = core.fov.distance
core.fov.distance = function(x,y,tx,ty,as_float)
	local d = euclidean(x,y,tx,ty)+0.5
	return as_float and d or math.floor(d)
end
local lines,circles = 0,0
local line = core.fov.line
core.fov.line = function(...) lines=lines+1 return line(...) end
core.fov.calc_circle = function(x,y,w,h,r,block,apply)
	circles=circles+1
	for i=x-r,x+r do for j=y-r,y+r do
		if core.fov.distance(x,y,i,j)<=r and not block(nil,i,j) then apply(nil,i,j) end
	end end
	apply(nil,x,y)
end
local function disk(r)
	local set,n={},0
	core.fov.calc_circle(13,10,map.w,map.h,r,function() return false end,function(_,x,y)
		if not set[x*100+y] then n=n+1 end
		set[x*100+y]=true
	end)
	return n,set
end
local one,neighbors=disk(1)
assert(one==9 and neighbors[1411] and disk(2)==21)
local quads = {}
core.display.drawQuad = function(...) quads[#quads+1]=table.concat({...},",") end
core.display.glMatrix = function() end
util.hexOffset = function() return 0 end
target.cursor = {toScreen=function() end}
local scroll = 0
map._map.getScroll = function() return scroll,0 end
function map:getDisplayedTileToScreen(x,y,center)
	local sx,sy = self:getTileToScreen(x,y,center)
	return sx+scroll,sy
end
local attack={name="Area attack",tactical={attackarea=2}}
local function aim(t,x,y)
	target:setActive(true,t)
	target.target = {x=x,y=y}
end
local function info() return Mobile.evaluateTarget(p,g.level,target) end
local function draw()
	quads={}
	target:display()
	return table.concat(quads,";")
end
local function includes(s,word) return s and s:find(word,1,true) end
local function warned() return includes(info().warning_text,"May affect allies: 1") ~= nil end
local function projected(t,x,y,who)
	local hit = false
	_G.rng = {percent=function(n) return n>0 end}
	Project.project(p,t,x,y,function(i,j) if map(i,j,Map.ACTOR)==who then hit=true end end)
	_G.rng.percent = forbidden
	return hit
end
local function outline()
	return table.concat({Mobile.targetOutlineColor(info())},",")
end
local function at(x,y,color)
	local sx,sy=map:getDisplayedTileToScreen(x,y,false)
	local expected=table.concat({sx,sy,map.tile_w,map.tile_h,color},",")
	for _,q in ipairs(quads) do if q==expected then return true end end
end
-- Capture actual desktop texture uploads, without running any target callbacks.
local pc={tile_w=64,tile_h=64}
do
	local old=core.display.newSurface
	core.display.newSurface=function()
		return {erase=function(self,...) self.rgba=table.concat({...},",") end,
			glTexture=function(self) return self.rgba end}
	end
	pc.fbo=true
	target.createTextures(pc)
	assert(pc.sb=="0,0,255,150")
	pc.fbo=nil
	target.createTextures(pc)
	core.display.newSurface=old
	assert(pc.sb=="0,0,255,90" and pc.sg=="0,255,0,90" and pc.sr=="255,0,0,90")
	assert(pc.sy=="255,255,0,90" and pc.syg=="153,204,50,90")
end
-- Record native texture draws in the same coordinate/color notation
-- as marker quads, without emulating the traversal or the mask.
for key,color in pairs(pc) do
	if type(color)=="string" then
		target[key]={toScreen=function(_,x,y,w,h)
			quads[#quads+1]=table.concat({x,y,w,h,color},",")
		end}
	end
end
-- B143 matrix. Resolve the same request independently at both cursor locations.
for i,rule in ipairs{{friendlyfire=true},{friendlyfire=false},{friendlyfire=0},
	{act_exclude={[2]=true}},{grid_exclude={[14]={[11]=false}}}} do
	rule.type,rule.radius,rule.range,rule.talent="ball",2,10,attack
	for y=10,11 do
		local hit=projected(rule,14,y,ally)
		aim(rule,14,y)
		assert(hit==(i==1) and warned()==hit)
		local drawn=draw()
		assert((includes(drawn,"255,184,58")~=nil)==hit, i.." "..y.." "..drawn:sub(-250))
	end
end
local ball={type="ball",talent=attack,range=10,radius=2,friendlyfire=25,selffire=20}
aim(ball,14,10)
assert(warned())
local original=draw()
assert(at(11,10,pc.sb) and at(14,11,pc.sg) and outline()=="64,144,255")
target.fbo={use=forbidden}
assert(draw()==original)
target.fbo=nil
-- B154. Compare actual Target:display texture streams. Desktop keeps
-- its callbacks and hook. Mobile shares the walk once across HUD, map,
-- repeated display and details, without touching extension callbacks.
do
	local Target=package.loaded["engine.Target"]
	local walk,real,hook=Target.walkHighlights,Target.realDisplay,target.triggerHook
	local mobile,seen,circle=util.isMobileUI,map.seens_fn,core.fov.calc_circle
	local walks,draws,hooks=0,0,0
	Target.walkHighlights=function(self,d,observer)
		walks=walks+1
		return walk(self,d,observer)
	end
	Target.realDisplay=function(self,...)
		draws=draws+1
		return real(self,...)
	end
	target.triggerHook=function(_,d) assert(d[1]=="Target:realDisplay") hooks=hooks+1 end
	-- Model one center application as in the native circle. The normal
	-- fixture deliberately repeats it to exercise observer deduplication.
	core.fov.calc_circle=function(x,y,w,h,r,block,apply)
		local center=false
		circle(x,y,w,h,r,block,function(_,i,j)
			if i==x and j==y then
				if center then return end
				center=true
			end
			apply(nil,i,j)
		end)
	end
	local function compare(t,x,y,count)
		local a,b,h=walks,draws,hooks
		util.isMobileUI=function() return false end
		aim(t,x,y)
		local native=draw()
		assert(#quads==count and walks==a+1 and hooks==h+1,native)
		util.isMobileUI=mobile
		aim(t,x,y)
		local tt=target.target_type
		tt.display_update_hit,tt.display_on_block,tt.display_check_block_path=forbidden,forbidden,forbidden
		info()
		assert(walks==a+2 and draws==b+1)
		local card=ui:openInspectCard(100,100,x,y,{read_only=true,target_details=true})
		card:close()
		assert(walks==a+2)
		local rendered=draw()
		assert(rendered==native and #quads==count,rendered.." vs "..native)
		assert(draw()==native and info().valid and walks==a+2 and draws==b+3 and hooks==h+1)
	end
	map.my=2
	compare({type="ball",radius=2,range=10},14,10,25)
	assert(at(14,10,pc.sb) and at(14,10,pc.sg))
	compare({type="beam",range=10},18,10,8)
	map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
	compare({type="beam",range=10},18,10,8)
	compare({type="beam",range=10,force_max_range=true},18,10,6)
	map.grid[16]=nil
	map.seens_fn=function(x) return x<16 end
	compare({type="beam",range=6},18,10,8)
	map.seens_fn=seen
	compare({type="beam",range=5,force_max_range=true},18,10,6)
	compare({type="beam",range=10,min_range=3},14,10,4)
	map.my=0
	Target.walkHighlights,Target.realDisplay,target.triggerHook=walk,real,hook
	core.fov.calc_circle=circle
	aim(ball,14,10)
end
-- B153. Keep Target:display and the mobile planner live. Native render
-- methods deliberately return zero values, just like their C bindings.
do
	local oldShader,active,transparent = core.shader,core.display.FBOActive,core.display.fboSupportsTransparency
	local oldQuad,cursor,real = core.display.drawQuad,target.cursor,target.realDisplay
	local prev,events,fail,bound,using = {},{}
	local function record(name)
		events[#events+1]=name
		if fail==name then fail=nil error(name) end
	end
	local function enabled() return true end
	core.shader={active=enabled}
	core.display.FBOActive,core.display.fboSupportsTransparency=enabled,enabled
	core.display.drawQuad=function(...)
		assert(not bound and not using)
		record("quad")
		oldQuad(...)
	end
	target.realDisplay=function(self,x,y,highlight,plan,mask)
		if not plan then record("native") return end
		return real(self,x,y,highlight,plan,mask)
	end
	target.cursor={toScreen=function() record("cursor") end}
	local shader={
		use=function(_,on)
			using=on
			record(on and "on" or "off")
		end,
		uniTileSize=function(_,w,h) record("size"..w..","..h) end,
		uniScrollOffset=function(_,x,y) assert(x==0 and y==0) record("offset") end,
	}
	target.fbo_shader={shad=shader}
	target.targetshader={bind=function(_,unit,d3) assert(unit==1 and d3==false and not bound) record("bind") end}
	target.fbo={
		use=function(_,on,r,g,b,a)
			if on then
				assert(not bound and r==0 and g==0 and b==0 and a==0)
				record("open")
			else
				assert(bound and r==prev)
				record("restore")
			end
			bound=on
		end,
		toScreen=function(_,x,y,w,h,sh,r,g,b,a,blend)
			assert(using and not bound and sh==shader and w==1714 and h==771 and blend and r*g*b*a==1)
			record("blit"..x..","..y)
		end,
	}
	-- Use the real mask uploads throughout, including clipped and failed
	-- passes. Compare effective direct opacity against the native 90 stream.
	local saved,colors,uploads={}, {},0
	for _,key in ipairs{"sb","sg","sr","sy","syg"} do
		saved[key]=target[key]
		colors[pc[key]:match("^(.*),90$")]=key
	end
	local surface=core.display.newSurface
	core.display.newSurface=function()
		uploads=uploads+1
		return {erase=function(self,r,g,b,a)
			self.rgb,self.alpha=table.concat({r,g,b},","),a
		end,glTexture=function(self)
			local key=assert(colors[self.rgb])
			assert(self.alpha==150)
			return {toScreen=function(_,x,y,w,h,r,g,b,a)
				if not bound then
					assert(not using and r==1 and g==1 and b==1)
					quads[#quads+1]=table.concat({x,y,w,h,self.rgb,self.alpha*(a or 1)},",")
					return
				end
				assert(not using and w==h and not a)
				record(key..x..","..y)
			end}
		end}
	end
	target:createTextures()
	core.display.newSurface=surface
	local function render(failure)
		events,quads,fail={},{},failure
		target:display(nil,nil,prev)
		local log=table.concat(events,";")
		assert(not bound and not using and not includes(log,"native") and events[#events]=="cursor",log)
		return log,table.concat(quads,";")
	end
	local log=render()
	assert(includes(log,"open;sb704,640") and includes(log,"sg896,704"))
	assert(includes(log,"restore;bind;on;size64,64;offset;blit0,0;off;quad;quad;quad;quad;cursor"))
	assert(#events==#ui._projection.path+#ui._projection.area+13,log)
	local l,n=lines,circles
	assert(render()==log and lines==l and circles==n)
	local adjacent,arrow=util.adjacentCoords,target.displayArrow
	util.adjacentCoords=function() return {{11,10}} end
	target.displayArrow=function(_,x,y,tx,ty,full)
		assert(full)
		assert(x==10 and y==10 and tx==11 and ty==10 and not bound and not using)
		record("arrow")
	end
	target.target_type.immediate_keys=true
	events={}
	target:display(nil,nil,prev)
	assert(includes(table.concat(events,";"),"off;quad;quad;quad;quad;cursor;arrow"))
	util.adjacentCoords,target.displayArrow=adjacent,arrow
	aim(ball,14,10)
	for _,failure in ipairs{"open","sb704,640","restore","bind","on","size64,64","offset","blit0,0","off"} do
		local trace,direct=render(failure)
		assert(direct==original and includes(trace,failure),trace)
		if failure=="open" then assert(not includes(trace,"restore")) end
	end
	local function directOnly()
		local trace,direct=render()
		assert(direct==original and not includes(trace,"open"))
	end
	core.shader.active=function() return false end
	directOnly()
	core.shader.active=enabled
	core.display.FBOActive=function() return false end
	directOnly()
	core.display.FBOActive=enabled
	local sy=target.sy
	target.sy=nil
	directOnly()
	target.sy=sy
	g._runtime_map_quality_cap="compat"
	directOnly()
	g._runtime_map_quality_cap=nil
	ui.layout.map_rect.w=750
	assert(not includes(render(),"open") and #quads==1 and includes(quads[1],"704,640,46,64"))
	ui.layout.map_rect.w=1714
	target._fbo_scale_x,target._fbo_scale_y=1.25,1.375
	map.display_x,map.display_y,map.mx,map.my,scroll,map.zoom=20,8,2,1,3.5,0.75
	local shifted=render()
	assert(includes(shifted,"open;sb432,432") and includes(shifted,"size60,66;offset;blit23.5,8;off"),shifted)
	map.display_x,map.display_y,map.mx,map.my,scroll,map.zoom=0,0,0,0,0,1
	-- B153r. Run the production rounded zoom and both scroll transforms
	-- on this fixture without replacing the planner's terrain/actor map.
	do
		local file=assert(io.open("game/engines/default/engine/Map.lua"))
		local src=file:read("*a")
		file:close()
		local saved,rect,getScroll={},ui.layout.map_rect,map._map.getScroll
		local methods={}
		local function loadMethods(first,last)
			local a=assert(src:find(first,1,true))
			local b=assert(src:find(last,a,true))
			setfenv(assert(loadstring(src:sub(a,b-1))),setmetatable({_M=methods},{__index=_G}))()
		end
		loadMethods("local function isFiniteNumber","grid_lines =")
		loadMethods("function _M:getMouseTile(","function _M:isBound(")
		for k,v in pairs(methods) do saved[k],map[k]=map[k],v end
		target._fbo_scale_x,target._fbo_scale_y=2143/1714,1060/771
		map.zoom=2.45
		local tw,th=map:getZoomedTileSize()
		assert(tw==157 and th==157)
		aim({type="beam",range=10},11,10)
		for _,horizontal in ipairs{true,false} do
			for _,dir in ipairs{1,-1} do
				local last=horizontal and 10 or 4
				local edge=dir==1 and 0 or last
				for _,hud in ipairs{false,true} do
					local shift=hud and 0 or dir*3.75
					local dx,dy=horizontal and shift or 0,horizontal and 0 or shift
					map._map.getScroll=function() return dx,dy end
					local r={x=0,y=0,w=1714,h=771}
					if hud then
						if horizontal then r.w=1710 r.x=dir<0 and 4 or 0
						else r.h=767 r.y=dir<0 and 4 or 0 end
					end
					ui.layout.map_rect=r
					for _,index in ipairs{edge,edge+dir,last-edge} do
						local ix,iy=horizontal and index or 2,horizontal and 2 or index
						map.mx,map.my=11-ix,10-iy
						local trace,direct=render()
						local x,y=map:getDisplayedTileToScreen(11,10,true)
						local tx,ty=map:getDisplayedMouseTile(x,y)
						assert(tx==11 and ty==10 and x==(ix+0.5)*tw+dx and y==(iy+0.5)*th+dy)
						if index==edge+dir then
							assert(includes(trace,"sb"..ix*tw..","..iy*th) and includes(trace,"blit"..dx..","..dy),trace)
						else
							-- Both the opposite repeat seam and the local halo
							-- must fall back to the exact clipped B152 geometry.
							local fbo=target.fbo
							target.fbo=nil
							local _,reference=render()
							target.fbo=fbo
							assert(not includes(trace,"blit") and direct==reference and includes(direct,pc.sb),trace)
						end
					end
				end
			end
		end
		-- The last tile ends at 770 of 771. One logical pixel clears a
		-- physical texel at this scale even with a top overhang.
		ui.layout.map_rect=rect
		map.mx,map.my,map.zoom=9,4,1.72
		map._map.getScroll=function() return 0,-3.75 end
		assert(includes(render(),"sb220,660") and includes(table.concat(events,";"),"blit0,-3.75"))
		local x,y=map:getDisplayedTileToScreen(11,10,false)
		assert(select(2,map:getDisplayedMouseTile(x,y-0.25))==9)
		assert(select(2,map:getDisplayedMouseTile(x,y+0.25))==10)
		-- An aligned blit needs no padding even on a painted seam.
		map.my=10
		map._map.getScroll=function() return 0,0 end
		assert(includes(render(),"blit0,0"))
		for k in pairs(methods) do map[k]=saved[k] end
		ui.layout.map_rect,map._map.getScroll=rect,getScroll
		map.mx,map.my,map.zoom=0,0,1
	end
	target._fbo_scale_x,target._fbo_scale_y=nil,nil
	aim({type="beam",range=6,warn_range=3,max_range=6},18,10)
	local limited,guide=render()
	assert(includes(limited,"sy896,640") and guide=="" and includes(limited,"off;cursor"))
	local seen=map.seens_fn
	map.seens_fn=function(x) return x<=15 end
	aim({type="beam",range=10},18,10)
	local fog,ray=render()
	assert(includes(fog,"off;cursor") and ray=="")
	map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
	local hidden,dashes=render()
	assert(hidden==fog and dashes==ray)
	map.seens_fn=function() return true end
	local wall,red=render()
	assert(includes(wall,"sb1024,640") and red=="" and #quads==0)
	assert(includes(wall,"sb1024,640;sr1088,640;sr1152,640;restore"))
	assert(includes(fog,"sb960,640;sy1024,640;sy1088,640;sy1152,640;restore"))
	assert(includes(limited,"sy1024,640;sr1088,640;sr1152,640;restore"))
	aim({type="beam",range=10},16,10)
	assert(includes(render(),"sb1024,640;restore"))
	map.grid[16]=nil
	map.seens_fn=function(x) return x<=10 end
	assert(not includes(render(),"open"))
	map.seens_fn=seen
	aim({multiple=true,{type="beam",range=10},{type="beam",range=10}},14,10)
	local merged=render()
	assert(includes(merged,"open;sb704,640;sb768,640;sb832,640;sb896,640;restore"))
	local mergedPlan,walkCount=ui._subprojections.merged,lines
	assert(render()==merged and lines==walkCount and ui._subprojections.merged==mergedPlan)
	local key=g.key
	g.key=g.normal_key
	assert(render()=="cursor" and lines==walkCount)
	g.key=key
	-- B153b. Use the real line wrapper so nil corner handling would
	-- install the engine's terrain probe. Only native geometry is stubbed.
	do
		local oldLine,base,corner=core.fov.line,core.fov.line_base,core.fov.set_corner_block
		local file=assert(io.open("game/engines/default/engine/utils.lua"))
		local src=file:read("*a")
		file:close()
		installLine(src)
		local steps,queries,mode=0,0
		local oldCheck=map.checkEntity
		map.checkEntity=function(...) queries=queries+1 return oldCheck(...) end
		core.fov.line_base=function(ox,oy,x,y,w,h,reverse,opaque)
			lines=lines+1
			local ray=line(ox,oy,mode=="extend" and 20 or x,y)
			assert(type(opaque)=="function")
			opaque(nil,ox+1,oy)
			return {step=function(self,force)
				steps=steps+1
				local i,j=ray:step()
				if not i then return end
				if i==12 and mode=="corner" then return i,j,12,10 end
				if i>=15 then
					self.block(nil,i,j)
					if mode=="reverse" then return i-2,j end
					if mode=="overshoot" then return x+1,j end
					if mode=="error" then error("invalid geometry") end
				end
				return i,j
			end}
		end
		local reads=0
		map.seens_fn=function(x) reads=reads+1 return x<=13 end
		local function fresh(skin)
			local fbo=target.fbo
			if not skin then target.fbo=nil end
			aim({type="beam",range=6},18,10)
			local a,b,n,r=samples,lines,reads,reactions
			local trace,guide=render()
			target.fbo=fbo
			assert(lines==b+1 and queries==0)
			return trace,guide,table.concat({samples-a,reads-n,reactions-r},",")
		end
		local _,direct,budget=fresh(false)
		local trace,guide,used=fresh(true)
		assert(budget==used and includes(trace,"sb832,640;sy896,640;sy960,640;sy1024,640;sr1088,640;sr1152,640;restore"))
		local plan=ui._projection
		assert(#plan.path==3 and #plan.area==3 and #plan.friends==0 and plan.unknown and not plan.line)
		assert(not plan.cells[10*map.w+15] and not plan.cells[10*map.w+18])
		local count,n=steps,lines
		for i=1,8 do assert(render()==trace) end
		assert(steps==count and lines==n and ui._projection==plan)
		-- B153br. Change eligibility on the same target and cursor. Hex
		-- must stop at the first unknown step even with an available FBO.
		local isHex=util.isHex
		util.isHex=function() return true end
		local _,hex=render()
		assert(hex==direct:sub(1,#hex) and #quads==3 and steps==count+4)
		assert(not includes(render(),"open") and steps==count+4)
		util.isHex=isHex
		assert(render()==trace and steps==count+12)
		local fbo=target.fbo
		target.fbo=nil
		assert(not includes(render(),"open") and not ui._projection.line)
		target.fbo=fbo
		assert(render()==trace and steps==count+12)
		target.fbo={use=fbo.use,toScreen=fbo.toScreen}
		assert(render()==trace and steps==count+12)
		target.fbo=fbo
		for _,key in ipairs{"simple_dir_request","stop_before_target","line_function","grid_exclude"} do
			local tt=target.target_type
			local old=tt[key]
			tt[key]=key=="grid_exclude" and {} or forbidden
			local before=steps
			assert(includes(render(),"sb832,640;restore") and not ui._projection.line)
			render()
			assert(steps==before+4)
			tt[key]=old
			assert(render()==trace and steps==before+12)
		end
		map.grid[15]={[10]={[Map.TERRAIN]={block_move=true},[Map.ACTOR]={x=15,y=10,block_move=true}}}
		local secret,dashes,cost=fresh(true)
		assert(secret==trace and dashes==guide and cost==used)
		map.grid[15]=nil
		local failed,fallback=render("sy960,640")
		assert(includes(failed,"sy960,640;restore;cursor") and fallback==direct)
		target._fbo_scale_x,target._fbo_scale_y=1.25,1.375
		scroll,map.zoom,map.mx=2.5,0.75,2
		assert(includes(render(),"sy576,480;sy624,480;sy672,480;sr720,480;sr768,480;restore"))
		scroll,map.zoom,map.mx=0,1,0
		target._fbo_scale_x,target._fbo_scale_y=nil,nil
		target.target_type.no_restrict=true
		assert(includes(render(),"sy1088,640;sy1152,640;restore"))
		aim({type="beam",min_range=3,range=10,warn_range=3,max_range=5},18,10)
		assert(includes(render(),"sr704,640;sr768,640;sb832,640;sy896,640;sy960,640;sr1024,640"))
		for _,value in ipairs{"corner","reverse","overshoot","error"} do
			mode=value
			local bad=fresh(true)
			assert(not includes(bad,";sy") and not includes(bad,";sr") and not ui._projection.line)
		end
		mode=nil
		aim({type="beam",range=10,filter=forbidden},18,10)
		assert(not includes(render(),";sy"))
		aim({type="beam",range=10},10,10)
		local same=render()
		assert(same=="cursor" and not ui._projection.line,same)
		aim({type="beam",range=10},37,10)
		render()
		assert(#ui._projection.highlights==27 and #ui._projection.area==3)
		n=steps
		aim({type="beam",range=10},38,10)
		assert(not includes(render(),";sy") and steps==n+4)
		-- Keep the known skin when the warning halo would cross the HUD.
		ui.layout.map_rect.w=970
		aim({type="beam",range=10},18,10)
		assert(includes(render(),"sb832,640;restore;bind"))
		ui.layout.map_rect.w=1714
		-- A visible direction alone cannot start a pass.
		map.mx=14
		assert(not includes(render(),"open"))
		map.mx=0
		n=steps
		aim({type="beam",range=10},45,10)
		assert(not includes(render(),";sy") and steps==n+4)
		map.seens_fn=seen
		aim({type="beam",range=3,force_max_range=true},18,10)
		assert(includes(render(),"sb832,640;sr896,640;restore"))
		mode="extend"
		aim({type="beam",range=6,force_max_range=true},13,10)
		assert(includes(render(),"sb1024,640;sr1088,640;restore") and not ui._projection.line)
		mode=nil
		aim({type="beam",range=3},18,6)
		assert(includes(render(),"sb832,576;sr896,512;sr960,512;sr1024,448;sr1088,448;sr1152,384;restore"))
		core.fov.line,core.fov.line_base,core.fov.set_corner_block=oldLine,base,corner
		map.checkEntity=oldCheck
	end
	-- Compare the full FBO call order, including shader release and cursor.
	-- The same native texture operations must occur exactly once on each UI.
	do
		local wrapper,hook,mobile=target.realDisplay,target.triggerHook,util.isMobileUI
		target.realDisplay,target.triggerHook=real,function() end
		for _,forced in ipairs{false,true} do
			local rule={type="beam",range=5,force_max_range=forced}
			aim(rule,18,10)
			local actual,extra=render()
			util.isMobileUI=function() return false end
			aim(rule,18,10)
			local desktop=render()
			assert(actual==desktop and extra=="" and includes(actual,"restore;bind;on;size64,64;offset;blit0,0;off;cursor"))
			util.isMobileUI=mobile
		end
		target.realDisplay,target.triggerHook=wrapper,hook
	end
	-- Without the hook, desktop and other UI sets still run realDisplay once.
	local mobile=util.isMobileUI
	for _,desktop in ipairs{true,false} do
		util.isMobileUI=function() return not desktop end
		g.uiset=desktop and ui or {}
		events={}
		target:display(nil,nil,prev)
		assert(table.concat(events,";")=="open;native;restore;bind;on;size64,64;offset;blit0,0;off;cursor")
	end
	util.isMobileUI,g.uiset=mobile,ui
	assert(uploads==5)
	target._highlight_alpha=nil
	target.fbo,target.fbo_shader,target.targetshader=nil,nil,nil
	for key,value in pairs(saved) do target[key]=value end
	core.shader,core.display.FBOActive,core.display.fboSupportsTransparency=oldShader,active,transparent
	core.display.drawQuad,target.cursor,target.realDisplay=oldQuad,cursor,real
	aim(ball,14,10)
end
assert(not floor:block_move(11,10))
floor.does_block_move=true
assert(floor:block_move(11,10) and not warned())
floor.does_block_move=false
floor.door_opened="OPEN"
assert(floor:block_move(11,10) and not warned())
floor.door_opened=nil
assert(warned())
p.nullify_all_friendlyfire=1
assert(not warned())
p.nullify_all_friendlyfire=0
assert(warned())
local n,m=lines,circles
local newSurface=core.display.newSurface
core.display.newSurface=forbidden
for i=1,10 do assert(warned() and draw()==original) end
assert(lines==n and circles==m)
core.display.newSurface=newSurface
local t=target.target_type
t.act_exclude={}
t.act_exclude[2]=true
assert(not warned())
t.act_exclude[2]=nil
assert(warned())
t.grid_exclude={[14]={[11]=true}}
assert(not warned())
t.grid_exclude[14][11]=nil
assert(warned())
t.friendlyfire=0
assert(not warned())
t.friendlyfire=1
assert(warned())
ally.hostile=true
assert(not warned())
ally.hostile=nil
p.can_see_cache[ally]={["nil/nil"]={false}}
local function snapshot()
	local i = info()
	local card = ui:openInspectCard(100,100,i.x,i.y,{read_only=true,target_details=true})
	local text = card.textzone.text
	card:close()
	assert(ui:canConfirmMobileTarget() and i.valid)
	return table.concat({draw(),i.summary,i.warning_text or "",text,Mobile.formatTargetingBannerText(i,700)},"|")
end
local hidden=snapshot()
assert(not warned())
map.grid[14][11][Map.ACTOR]=nil
assert(snapshot()==hidden and not warned())
map.grid[14][11][Map.ACTOR]=ally
p.can_see_cache[ally]["nil/nil"][1]=true
assert(warned() and draw()==original)
local other = {uid=4,x=15,y=10,name="Other"}
map.grid[15]={[10]={[Map.ACTOR]=other}}
assert(includes(info().warning_text,"May affect allies: 2"))
map.grid[15]=nil
map.seens_fn=function(_,y) return y~=11 end
assert(not warned())
map.seens_fn=function() return true end
assert(warned())
for _,value in ipairs{false,0,true,25} do
	ball.selffire=value
	aim(ball,12,10)
	assert((includes(info().warning_text,"May hit self")~=nil)==projected(ball,12,10,p))
end
target.target_type.friendlyfire=false
assert(not info().warning_text)
aim({type="ball",talent=attack,radius=5,range=10},14,10)
assert(warned() and includes(info().warning_text,"May hit self"))
local details=ui:openInspectCard(100,100,14,10,{read_only=true,target_details=true})
assert(includes(details.textzone.text,"May hit self") and includes(details.textzone.text,"May affect allies"))
details:close()
local banner=info()
banner.stage_msg,banner.target_name,banner.skill_name=string.rep("stage",200),string.rep("target",200),string.rep("skill",200)
for _,w in ipairs{260,700} do
	for _,armed in ipairs{false,true} do
		banner.tap_armed=armed
		local text=Mobile.formatTargetingBannerText(banner,w,function(v) return v end)
		assert(#text<125 and includes(text,"May hit self") and includes(text,"May affect allies: 1"))
		assert(includes(text,armed and "same tile" or "CAST"))
	end
end
aim({type="ball",talent=attack,range=0,radius=5,selffire=false},10,10)
assert(warned() and not includes(info().warning_text,"May hit self"))
-- Observe the same cone applications as ActorProject. Exercise the
-- native callback signature, including origin and direction separately.
do
	local old=core.fov.calc_beam_any_angle
	local calls=0
	core.fov.calc_beam_any_angle=function(x,y,w,h,r,angle,sx,sy,dx,dy,block,apply,cache)
		assert(x==10 and y==10 and sx==10 and sy==10 and dx==4 and dy==0)
		assert(r==5 and angle==55 and w==map.w and h==map.h and not cache)
		calls=calls+1
		for _,v in ipairs{{14,10},{14,11},{10,10}} do
			if not block(nil,v[1],v[2]) then apply(nil,v[1],v[2]) end
		end
	end
	local rule={type="cone",range=0,radius=5,talent=attack,display_line_step=false}
	assert(projected(rule,14,10,ally))
	aim(rule,14,10)
	assert(warned() and not info().self_hit)
	assert(includes(draw(),"255,184,58") and at(14,11,pc.sg) and calls==2)
	assert(#ui._projection.area==3 and #ui._projection.highlights==3)
	target.target_type.act_exclude={[ally.uid]=true}
	assert(not warned() and not includes(draw(),"255,184,58"))
	core.fov.calc_beam_any_angle=old
end
-- Run the unmodified utils wrapper and widening function. The native
-- line stand-in deliberately chooses a different diagonal on blocked LOS.
local file=assert(io.open("game/engines/default/engine/utils.lua"))
local utils=file:read("*a")
file:close()
local function install(name)
	local body=assert(utils:match("function core%.fov%."..name.."%(.-\nend"))
	assert(loadstring("local is_hex=0\n"..body))()
end
install("calc_wide_beam")
installLine(utils)
local probes,default_reads=0,0
function map:checkAllEntities(x,y,what)
	if what=="block_sight" then
		default_reads=default_reads+1
		local a=self(x,y,Map.ACTOR)
		return a and a.block_sight or self:checkEntity(x,y,Map.TERRAIN,"block_sight")
	end
end
core.fov.line_base=function(ox,oy,x,y,w,h,reverse,opaque)
	lines=lines+1
	local ray=line(ox,oy,x,y)
	local probe=line(ox,oy,x,y)
	local blocked=false
	while true do
		local i,j=probe:step()
		if not i then break end
		probes=probes+1
		if opaque(nil,i,j) then blocked=true break end
	end
	return {step=function(self)
		local i,j=ray:step()
		if not i then return end
		if x==14 and y==12 and i==11 and self.block(nil,11,10) then return i,j,11,10 end
		if blocked and i==12 and (x==14 and y==12 or x==15 and y==11) then j=j+1 end
		return i,j
	end}
end
local function wide(x,y)
	local cells={}
	core.fov.calc_wide_beam(x,y,map.w,map.h,10,10,1,function(_,i,j)
		return map:checkEntity(i,j,Map.TERRAIN,"block_move")
	end,function(_,i,j) cells[i*100+j]=true end)
	return cells
end
local original_wide=core.fov.calc_wide_beam
local request={type="widebeam",range=10,radius=1,talent=attack}
aim(request,14,10)
-- The circle at (13,10) includes (14,11), but the missing last
-- circle at (14,10) means (15,10) is outside the footprint.
assert(wide(14,10)[1411] and not wide(14,10)[1510])
assert(warned() and includes(draw(),pc.sb) and projected(request,14,10,ally))
assert(at(12,10,pc.sb) and at(12,11,pc.sg))
assert(wide(11,10)[1111])
aim(request,11,10)
draw()
assert(ui._projection.cells[11*map.w+11])
local function sameFootprint(t,x,y)
	local expected,ex,ey=Project.project(p,t,x,y,function() end)
	aim(t,x,y)
	local rendered=draw()
	for _,v in ipairs(ui._projection.area) do
		assert(expected[v.x] and expected[v.x][v.y],("unexpected %d,%d"):format(v.x,v.y))
		expected[v.x][v.y]=nil
	end
	for px,row in pairs(expected) do
		for py in pairs(row) do error(("missing %d,%d"):format(px,py)) end
	end
	assert(target.target.x==x and target.target.y==y)
	return rendered,ex,ey
end
do
	-- The direction line towards (25,14) crosses (12,11), while the
	-- rebuilt axis ending at (15,11) goes through (12,10).
	local inside={uid=8,x=13,y=9}
	local outside={uid=9,x=11,y=12}
	map.grid[13]={[9]={[Map.ACTOR]=inside}}
	map.grid[11][12]={[Map.ACTOR]=outside}
	for _,wall in ipairs{false,true} do
		local t={type="widebeam",range=wall and 20 or 5,radius=1,talent=attack}
		if wall then map.grid[16]={[12]={[Map.TERRAIN]={block_move=true}}} end
		local rendered,ex,ey=sameFootprint(t,25,14)
		assert(ex==(wall and 16 or 15) and ey==(wall and 12 or 11))
		local path=ui._projection.path
		assert(path[2].y==11 and path[#path].x==15 and path[#path].y==11)
		assert(projected(t,25,14,inside) and not projected(t,25,14,outside))
		local function checked()
			local seen={}
			for _,v in ipairs(ui._projection.friends) do seen[v.actor]=true end
			assert(seen[inside] and not seen[outside] and info().ally_count==2)
		end
		checked()
		local hidden={uid=20,x=12,y=10,stealth=5,block_sight=true}
		map.grid[12]={[10]={[Map.ACTOR]=hidden}}
		assert(not projected(t,25,14,inside))
		default_reads=0
		assert(draw()==rendered)
		aim(t,25,14)
		assert(draw()==rendered and default_reads==0)
		checked()
		-- A newly visible sight blocker on the rebuilt axis does matter.
		hidden.stealth=nil
		hidden.hostile=true
		assert(draw()~=rendered and info().ally_count==2)
		assert(projected(t,25,14,outside))
		for _,v in ipairs(ui._projection.friends) do assert(v.actor~=inside) end
		sameFootprint(t,25,14)
		map.grid[12],map.grid[16]=nil,nil
	end
	map.grid[13],map.grid[11][12]=nil,nil
end
local side={uid=7,x=13,y=10,name="Side"}
map.grid[13]={[10]={[Map.ACTOR]=side}}
local clean=wide(14,12)
assert(clean[1310])
aim(request,14,12)
local plain=draw()
local risk=info().warning_text
assert(risk and ui._projection.cells[10*map.w+13].actor==side)
assert(projected(request,14,12,side))
local before_count=#ui._projection.friends
local unseen={uid=8,x=12,y=11,stealth=9,block_sight=true}
map.grid[12]={[11]={[Map.ACTOR]=unseen}}
assert(not wide(14,12)[1310],"the reference detects the hidden LOS blocker")
assert(not projected(request,14,12,side))
default_reads=0
assert(draw()==plain and info().warning_text==risk)
aim(request,14,12)
assert(draw()==plain and info().warning_text==risk and default_reads==0)
assert(#ui._projection.friends==before_count and core.fov.calc_wide_beam==original_wide)
map.grid[12],map.grid[13]=nil,nil
floor.does_block_move=true
assert(includes(info().warning_text,"BLOCKED") and #ui._projection.path==0 and not ui._projection.self_hit)
local corner=draw()
assert(at(11,10,pc.sb) and #quads==1 and not includes(corner,pc.sg))
floor.does_block_move=false
aim(request,14,10)
map.grid[12]={[10]={[Map.TERRAIN]={block_move=true}}}
assert(includes(info().warning_text,"BLOCKED") and #ui._projection.path==1)
assert(not ui._projection.cells[10*map.w+14])
map.grid[12]=nil
do
	-- Sight four, cursor nine tiles east. Compare only the known part
	-- of ActorProject, including the source covered by the first disk.
	map.seens_fn=function(x,y) return core.fov.distance(10,10,x,y)<=4 end
	local wide_request={type="widebeam",range=10,radius=1,talent=attack,friendlyfire=true,selffire=true}
	local clear
	for _,hidden in ipairs{false,true} do
		map.grid[16]=hidden and {[10]={[Map.TERRAIN]={block_move=true,block_sight=true}}} or nil
		local raw=Project.project(p,wide_request,19,10,function() end)
		aim(wide_request,19,10)
		local rendered=draw()
		assert(not clear or clear==rendered)
		clear=rendered
		assert(info().self_hit and warned() and ui._projection.unknown and #ui._projection.area==15)
		assert(raw[10][10] and projected(wide_request,19,10,p))
		for _,v in ipairs(ui._projection.area) do
			assert(map.seens_fn(v.x,v.y) and raw[v.x][v.y])
			raw[v.x][v.y]=nil
		end
		for x,row in pairs(raw) do
			for y in pairs(row) do assert(not map.seens_fn(x,y)) end
		end
	end
	map.grid[16]=nil
	local tt=target.target_type
	tt.selffire=false
	assert(not info().self_hit and warned())
	tt.selffire,tt.friendlyfire=true,false
	assert(not info().risk_text)
	tt.friendlyfire,tt.act_exclude=true,{[p.uid]=true}
	assert(not info().self_hit and warned() and #ui._projection.area==15)
	tt.act_exclude,tt.grid_exclude=nil,{[10]={[10]=true}}
	assert(not info().self_hit and warned() and #ui._projection.area==14)
	map.seens_fn=function(x) return x<=10 end
	for _,kind in ipairs{"beam","widebeam"} do
		aim({type=kind,range=10,radius=1,talent=attack,selffire=true,friendlyfire=true},19,10)
		assert(not info().risk_text and ui._projection.unknown and #ui._projection.area==0)
	end
	map.seens_fn=function() return true end
end
for _,kind in ipairs{"hit","bolt","beam"} do
	aim({type=kind,range=10},14,10)
	local path=draw()
	assert(at(14,10,pc.sb) and not includes(path,pc.sg),kind)
end
do
	-- The selected wall is a hit. Only subsequent tiles are blocked.
	map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
	aim({type="beam",range=10},16,10)
	assert(includes(draw(),pc.sb) and outline()=="64,144,255")
	for _,kind in ipairs{"beam","widebeam"} do
		aim({type=kind,range=10,radius=1},18,10)
		draw()
		assert(at(15,10,pc.sb) and at(16,10,pc.sb) and at(17,10,pc.sr) and at(18,10,pc.sr))
		assert(#ui._projection.path==5 and outline()=="255,0,0")
		if kind=="beam" then assert(at(16,10,pc.sb) and #quads==8) end
	end
	aim({type="beam",range=10,warn_range=5,max_range=10},18,10)
	draw()
	assert(at(16,10,pc.sy) and at(17,10,pc.sr))
	aim({type="beam",range=10,block_path=forbidden},18,10)
	draw()
	assert(at(17,10,pc.sy))
	floor.does_block_move=true
	aim({type="beam",range=10},18,10)
	draw()
	assert(at(11,10,pc.sb) and at(12,10,pc.sr))
	floor.does_block_move=false
	map.grid[12]={[8]={[Map.TERRAIN]={block_move=true}}}
	aim({type="beam",range=10},14,6)
	draw()
	assert(at(12,8,pc.sb) and at(13,7,pc.sr) and at(14,6,pc.sr) and #quads==4)
	map.grid[12]=nil
	-- Extend the native line stand-in past the cursor for a forced beam.
	local base=core.fov.line_base
	core.fov.line_base=function(ox,oy,x,y,...)
		return base(ox,oy,18,y,...)
	end
	aim({type="beam",range=10,force_max_range=true},13,10)
	assert(not includes(draw(),pc.sr) and ui._projection.blocked and outline()=="64,144,255")
	core.fov.line_base=base
	map.grid[16]=nil
end
aim({type="beam",min_range=3,range=10},12,10)
assert(includes(draw(),pc.sr) and outline()=="255,0,0" and info().valid)
aim({type="beam",range=10,talent=attack},14,10)
assert(not warned())
aim({type="beam",range=10,talent=attack,block_path=forbidden},14,11)
assert(not warned() and includes(draw(),pc.sy))
map.seens_fn=function(x) return x<=10 end
aim({type="beam",range=10},14,10)
assert(not info().warning_text and draw()=="")
map.seens_fn=function() return true end
for _,opts in ipairs{{first_target="friend"},{talent={is_heal=true}},{talent={tactical={BUFF=2}}},
	{filter=forbidden},{block_path=forbidden},{block_radius=forbidden},{talent={tactical=forbidden}}} do
	opts.type,opts.radius,opts.range="ball",2,10
	opts.talent=opts.talent or attack
	aim(opts,14,10)
	assert(not info().warning_text)
	draw()
end

aim({multiple=true,{type="beam",range=10,block_path=forbidden,source_actor=ally}},20,10)
assert(includes(draw(),pc.sy) and not warned())
p.can_see_cache[ally]["nil/nil"][1]=false
assert(draw()=="")
p.can_see_cache[ally]["nil/nil"][1]=true
-- Run real skill actions until their getTarget yield. ActorTalents supplies
-- talent_mode for getTalentTarget, not for a second ad hoc request.
package.loaded["mod.class.Object"]={}
package.loaded["engine.Object"]={}
local talents=assert(io.open("game/engines/default/engine/interface/ActorTalents.lua"))
local getTargetMethod=assert(talents:read("*a"):match("function _M:getTalentTarget%(t%).-\nend"))
talents:close()
assert(loadstring("local _M = ...\n"..getTargetMethod))(p)
local function skill(path,name)
	local result
	local env=setmetatable({Talents={main_env={}},Map=Map,newTalent=function(t)
		if t.name==name then result=t end
	end},{__index=_G})
	setfenv(assert(loadfile("game/modules/tome/data/talents/"..path..".lua")),env)()
	result=assert(result,name)
	result.id=path
	return result
end
p.ai_target,p.player={},true
function p:getTalentRange(t) return type(t.range)=="function" and t.range(self,t) or t.range end
function p:getTalentCooldown() return 10 end
function p:getTalentLevel() return 3 end
function p:getCurrentTalentMode() return "active" end
function p:getCurrentTalentModeLast() return "active" end
function p:getCurrentTalent() return self.running end
function p:combatTalentScale() return 6 end
function p:combatTalentSpellDamage() return 12 end
function p:combatLimit() return 10 end
function p:combatTalentLimit() return 2 end
function p:attr(key) return key=="phase_door_force_precise" end
function p:playerControlled() return true end
function p:isTalentActive() return false end
function p:hasShield() return true,{} end
function p:canProject() return true end
function g.logPlayer() end
p.hasLOS,p.lineFOV=forbidden,forbidden
local aimx,aimy
function p:getTarget(t)
	aim(t,aimx,aimy)
	g._target_session_id=(g._target_session_id or 0)+1
	ui:onTargetModeBegin(g._target_session_id)
	return coroutine.yield(t)
end
local function stage(t,x,y)
	aimx,aimy=x,y
	p.running,p.__talent_running=t.id,t
	g.target_co=coroutine.create(function() t.action(p,t) end)
	local ok,request=coroutine.resume(g.target_co)
	p.__talent_running=nil
	assert(ok and request,request)
	return request
end
do
	local eye=stage(skill("spells/divination","Arcane Eye"),18,10)
	assert(eye.range==100 and eye.pass_terrain and not eye.requires_knowledge)
	draw()
	assert(#quads==8 and at(18,10,pc.sb))
	floor.does_block_move=true
	assert(includes(draw(),pc.sb) and at(18,10,pc.sb))
	local seen=map.seens_fn
	map.seens_fn=function(x) return x<=12 end
	samples=0
	local fog=draw()
	assert(at(12,10,pc.sb) and at(13,10,pc.sy) and at(18,10,pc.sy) and samples<=4)
	map.grid[18]={[10]={[Map.TERRAIN]={block_move=true},[Map.ACTOR]={x=18,y=10,uid=901}}}
	assert(draw()==fog and not info().risk_text)
	map.grid[18]=nil
	local w,mx=map.w,map.mx
	map.w,map.mx=400,92
	target.target.x=110
	draw()
	assert(at(110,10,pc.sy) and #ui._projection.highlights==100)
	map.w,map.mx=w,mx
	local level,limit=p.getTalentLevel,p.combatTalentLimit
	p.getTalentLevel,p.combatTalentLimit,p.combatSpellpower=function() return 5 end,function() return 19 end,function() return 40 end
	rng.percent=function() return false end
	stage(skill("spells/conveyance","Teleport"),10,10)
	rng.percent=forbidden
	aimx,aimy=104,10
	map.w,map.mx=400,92
	local ok,tg=coroutine.resume(g.target_co,nil)
	assert(ok and tg.range==140 and tg.radius==19 and tg.block_path,tg)
	draw()
	assert(at(104,10,pc.sy) and at(104,10,pc.syg) and not info().risk_text)
	local l,n=lines,circles
	samples=0
	local far=draw()
	assert(lines==l and circles==n and samples==4 and #ui._projection.area==0)
	map.grid[104]={[10]={[Map.TERRAIN]={block_move=true}}}
	assert(draw()==far and lines==l and circles==n)
	map.grid[104]=nil
	local center=core.fov.calc_circle
	core.fov.calc_circle=function(cx,cy,width,height,r,...)
		assert(cx==104 and cy==10 and r==19)
		return center(cx,cy,width,height,r,...)
	end
	map.seens_fn=seen
	draw()
	assert(at(104,10,pc.syg) and #ui._projection.area>500 and not info().risk_text)
	core.fov.calc_circle=center
	map.mx=0
	target.target.x=18
	draw()
	assert(at(18,10,pc.syg) and not info().risk_text)
	floor.does_block_move=false
	l,n=lines,circles
	target.target.x=350
	assert(draw()=="" and #ui._projection.area==0 and not info().risk_text)
	aim({type="ball",radius=1000000,range=1000000,talent=attack},14,10)
	assert(draw()=="" and not info().risk_text and lines==l and circles==n)
	local base=core.fov.line_base
	core.fov.line_base=function(ox,oy,x,y,...)
		return base(ox,oy,350,y,...)
	end
	aim({type="ball",radius=2,range=1000000,force_max_range=true,talent=attack},14,10)
	assert(draw()=="" and circles==n and #ui._projection.area==0 and not info().risk_text)
	assert(lines==l+1 and #ui._projection.path==256)
	enemy.hostile=false
	aim({type="beam",range=1000000,force_max_range=true,talent=attack},14,10)
	assert(draw()=="" and #ui._projection.area==0 and not info().risk_text and #ui._projection.friends==0)
	enemy.hostile=true
	core.fov.line_base=base
	map.w,map.mx=w,mx
	p.getTalentLevel,p.combatTalentLimit,p.combatSpellpower=level,limit,nil
end
do
	-- Stop the production two-launcher request at getTarget, before firing.
	local file=assert(io.open("game/modules/tome/class/interface/Archery.lua"))
	local acquire=assert(file:read("*a"):match("function _M:archeryAcquireTargets%(.-\nend"))
	file:close()
	local archer=setmetatable({triggerHook=function() end,hasArcheryWeapon=function()
		return {combat={range=6}}, {combat={shots_left=2}}, {combat={range=3}}
	end},{__index=p})
	assert(loadstring("local _M, print = ...\n"..acquire))(archer,function() end)
	aimx,aimy=16,10
	local co=coroutine.create(function() archer:archeryAcquireTargets({display={}}) end)
	local ok,tg=coroutine.resume(co)
	assert(ok and tg.warn_range==3 and tg.max_range==6 and tg.range==6 and tg.display_update_min_range)
	local tt=target.target_type
	tt.display_update_min_range=forbidden
	draw()
	assert(at(13,10,pc.sb) and at(14,10,pc.sy) and at(16,10,pc.sy) and outline()=="255,255,0","archery band")
	assert(not info().warning_text and info().valid)
	map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
	draw()
	assert(at(16,10,pc.sy) and outline()=="255,255,0")
	map.grid[16]=nil
	tt.warn_range=6
	draw()
	assert(at(16,10,pc.sb) and outline()=="64,144,255")
	tt.warn_range=3
	draw()
	assert(at(16,10,pc.sy) and outline()=="255,255,0","archery cache")
	tt.max_range=5
	draw()
	assert(at(16,10,pc.sr) and outline()=="255,0,0" and not info().warning_text)
	tt.max_range=nil
	draw()
	assert(at(16,10,pc.sb) and outline()=="64,144,255")
	tt.max_range=6
	target.target.x=17
	assert(outline()=="255,0,0" and info().valid)
	target.target.x=13
	assert(outline()=="64,144,255")
	aim({type="beam",range=6,warn_range=3,max_range=6,display_update_min_range=forbidden},17,10)
	local beam=draw()
	assert(includes(beam,pc.sb) and includes(beam,pc.sy) and includes(beam,pc.sr))
end
do
	local eye=stage(skill("spells/golem","Eye Beam"),21,10)
	assert(eye.force_max_range and eye.range==7)
	local ray=draw()
	assert(includes(ray,pc.sr) and not includes(ray,pc.sy) and outline()=="255,0,0","forced range")
	map.seens_fn=function(x) return x<=15 end
	local fog=draw()
	assert(includes(fog,pc.sy) and includes(fog,pc.sr))
	map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
	assert(draw()==fog)
	map.seens_fn=function() return true end
	local blocked=draw()
	assert(at(16,10,pc.sb) and #quads==6 and not includes(blocked,pc.sy) and ui._projection.blocked)
	map.grid[16]=nil
	target.target.x=13
	assert(outline()=="64,144,255" and includes(draw(),pc.sb))
end
aim({type="ball",radius=2,range=10,block_path=forbidden},14,10)
local uncertain=draw()
assert(at(11,10,pc.sy) and includes(uncertain,pc.syg) and outline()=="255,255,0")
local phase=stage(skill("spells/conveyance","Phase Door"),14,10)
assert(phase.block_path and phase.radius==2 and not info().risk_text)
assert(includes(draw(),pc.syg) and #ui._projection.area>5)
map.seens_fn=function(x) return x~=12 end
assert(includes(draw(),pc.syg) and #ui._projection.area>5)
map.seens_fn=function() return true end
local leap=stage(skill("techniques/acrobatics","Vault"),14,10)
assert(leap.display_line_step and leap.grid_params.check)
target.target.x=10
assert(outline()=="255,0,0" and ui:canConfirmMobileTarget() and info().valid,"Vault origin")
draw()
assert(#quads==1 and at(10,10,pc.sr))
target.target.x=14
local absent=draw()
assert(outline()=="255,0,0")
assert(includes(absent,"255,0,0,90") and not includes(absent,pc.sb))
local launch={x=11,y=10,uid=19,stealth=10}
map.grid[11][10][Map.ACTOR]=launch
assert(draw()==absent)
launch.stealth=nil
assert(includes(draw(),pc.sb) and not info().risk_text)
target.target.x=13
assert(outline()=="64,144,255")
draw()
assert(at(13,10,pc.sb))
target.target.x=14
floor.does_block_move=true
assert(not includes(draw(),"0,0,255,90"))
assert(at(14,10,pc.sr) and #quads==1)
map.seens_fn=function(x) return x<14 end
assert(draw()=="")
map.remembers_fn=function(x) return x==14 end
draw()
assert(#quads==1 and at(14,10,pc.sr))
map.remembers_fn=function() return false end
assert(draw()=="")
target.target.x=11
draw()
assert(at(11,10,pc.sr) and #quads==1)
map.seens_fn=function(x) return x<=10 end
assert(draw()=="")
map.seens_fn=function() return true end
floor.does_block_move=false
local dust=stage(skill("chronomancy/matter","Dust to Dust"),14,10)
assert(dust.nowarning and warned() and includes(draw(),"255,184,58"))
target.target.x=10
assert(not info().risk_text)
local ghost=stage(skill("spells/spectre","Ghost Walk"),11,10)
assert(not ghost.talent and not info().risk_text and not includes(draw(),"255,184,58"))
local bash=stage(skill("techniques/agility","Vault"),11,10)
assert(not bash.talent and warned())
g._target_session_id=g._target_session_id+1
assert(not warned())
g._target_session_id=g._target_session_id-1
assert(warned())
aimx,aimy=14,11
local ok,jump=coroutine.resume(g.target_co,11,10,launch)
assert(ok and jump.nolock and not jump.talent and not info().risk_text)
assert(not includes(draw(),"255,184,58"))
-- Exercise Player's actual range-one rewrite and GameTargeting dispatch.
do
	local player_file=assert(io.open("game/modules/tome/class/Player.lua"))
	local method=assert(player_file:read("*a"):match("function _M:getTarget%(typ%).-\nend"))
	player_file:close()
	assert(loadstring("local _M = ...\n"..method))(p)
	config.settings.tome.immediate_melee_keys=true
	config.settings.tome.immediate_melee_keys_auto=false
	local key=g.targetmode_key
	local function run(t)
		p.running,p.__talent_running=t.id,t
		local co=coroutine.create(function() return t.action(p,t) end)
		local success,err=coroutine.resume(co)
		assert(success,err)
		p.__talent_running=nil
		assert(g.target_co==co and coroutine.status(co)=="suspended")
		return co
	end
	local arrows=0
	core.display.glRotate=function() end
	target.arrow={toScreenFull=function() arrows=arrows+1 end}
	local co=run(skill("techniques/agility","Vault"))
	local first=target.target_type
	assert(first.immediate_keys and first.first_target=="friend" and not first._orig_first_target)
	key:triggerVirtual("MOVE_RIGHT")
	assert(coroutine.status(co)=="suspended" and target.target.x==11 and warned())
	assert(includes(draw(),"255,184,58") and arrows==8 and first.start_x==10)
	key:triggerCommand("_SPACE")
	assert(coroutine.status(co)=="suspended" and target.target_type.nolock and not info().risk_text)
	key:triggerVirtual("EXIT")
	assert(coroutine.status(co)=="dead")
	co=run(skill("gifts/call","Nature's Touch"))
	assert(target.target_type.immediate_keys and target.target_type._orig_first_target=="friend")
	key:triggerVirtual("MOVE_RIGHT")
	assert(coroutine.status(co)=="suspended" and not info().risk_text and not includes(draw(),"255,184,58"))
	key:triggerVirtual("EXIT")
	launch.hostile=true
	co=run(skill("techniques/agility","Vault"))
	key:triggerVirtual("MOVE_RIGHT")
	assert(coroutine.status(co)=="suspended" and target.target_type.nolock)
	key:triggerVirtual("EXIT")
	launch.hostile=nil

	do
		local cursor,arrow,seen=target.cursor,target.arrow,map.seens_fn
		local cursors,full,count=0,0,0
		target.cursor={toScreen=function() cursors=cursors+1 end}
		target.arrow={toScreenFull=function(_,x,y,w,h,tw,th,r,g,b,a)
			count=count+1
			if a==1 then full=full+1 end
		end}
		map.seens_fn=function(x) return x<=10 end
		co=run(skill("chronomancy/spacetime-weaving","Wormhole"))
		key:triggerVirtual("RUN_RIGHT")
		assert(coroutine.status(co)=="suspended" and target.target.x==11 and target.target_type.immediate_keys)
		draw()
		assert(cursors==1 and full==1 and count==8 and #quads==0 and ui._projection.firstx==11)
		local function tap(x,y)
			assert(g:targetMouse("left",(x-map.mx)*64+1,(y-map.my)*64+1,nil,nil,"button"))
		end
		tap(10,9)
		draw()
		assert(coroutine.status(co)=="suspended" and target.target.x==10 and target.target.y==9)
		assert(cursors==2 and full==2 and count==16 and ui._projection.firsty==9 and at(10,9,pc.sb))
		tap(11,10)
		assert(draw()=="" and cursors==3 and full==3 and count==24)
		tap(10,10)
		draw()
		assert(cursors==4 and full==3 and count==32 and not ui._projection.firstx)
		assert(not _G.firstx and not _G.firsty)
		key:triggerVirtual("EXIT")
		assert(coroutine.status(co)=="dead")
		target.cursor,target.arrow,map.seens_fn=cursor,arrow,seen
	end
	-- Only the action may query sight and run check_dest. Keep a record
	-- of its submitted destination to verify the UI did not clamp it.
	local retreat=skill("techniques/mobility","Disengage")
	p.T_DISENGAGE=retreat.id
	function p:combatFatigue() return 0 end
	function enemy:lineFOV(x,y) return core.fov.line(self.x,self.y,x,y,false) end
	co=run(retreat)
	target:setSpot(14,10)
	function p:canSee(a) return a==enemy end
	key:triggerCommand("_SPACE")
	p.canSee=forbidden
	assert(target.target_type.no_start_scan and ui._retreat_from.x==14)
	target:setSpot(10,10)
	assert(outline()=="255,0,0" and ui:canConfirmMobileTarget() and info().valid,"Disengage origin")
	draw()
	assert(#quads==1 and at(10,10,pc.sr))
	target:setSpot(8,10)
	assert(includes(info().stage_msg,"Straight") and includes(draw(),"0,0,255,90"))
	assert(at(8,10,pc.sb))
	map.grid[9]={[10]={[Map.TERRAIN]={block_move=true}}}
	draw()
	assert(#quads==1 and at(8,10,pc.sr))
	map.grid[9]=nil
	target:setSpot(10,8)
	local invalid=draw()
	assert(outline()=="255,0,0")
	assert(includes(invalid,"255,0,0,90") and not includes(invalid,pc.sb))
	assert(ui:canConfirmMobileTarget() and info().valid)
	local submitted
	function p:lineFOV(x,y,extra,block,sx,sy)
		submitted={x,y}
		return core.fov.line(sx,sy,x,y,false)
	end
	key:triggerCommand("_SPACE")
	assert(coroutine.status(co)=="dead" and submitted[1]==10 and submitted[2]==8 and not ui._retreat_from)
	p.lineFOV=forbidden
	g.key=key
	aim({type="beam",no_start_scan=true,no_move_tooltip=true,display_line_step=forbidden,
		talent={id="other",tactical={escape=2}},range=2},10,8)
	assert(not info().stage_msg and not includes(draw(),"255,0,0,90"))
end
map.grid[11][10][Map.ACTOR]=nil
map.mx,map.my=0,0
p.lineFOV=nil
aim({type="ball",range=10,radius=2},14,10)
assert(not info().risk_text and includes(draw(),"0,255,0,90"))
aim({multiple=true,{type="ball",radius=2,range=10,block_path=forbidden},
	{type="beam",range=10,filter=forbidden}},14,10)
assert(includes(draw(),"153,204,50,90") and not info().risk_text)

do
	local hex,base,check=util.isHex,core.fov.line_base,map.checkAllEntities
	map.my=2
	util.isHex=function() return false end
	assert(loadstring(assert(utils:match("local function deltaCoordsToReal.-function core%.fov%.calc_wall%(.-\nend"))))()
	-- Only the native fractional line primitive is stubbed. Eastward aim
	-- produces two vertical half walls in the production calc_wall.
	core.fov.line_base=function(x,y,...)
		if x%1==0 then return base(x,y,...) end
		local step
		return {change_step=function(_,dx,dy) assert(math.abs(dx)<0.001) step=dy end,
			wiggle=function() end,step=function()
				y=y+step
				return math.floor(x),math.floor(y)
			end}
	end
	function map:checkAllEntities(x,y,key)
		if key=="block_move" then return self:checkEntity(x,y,Map.ACTOR,key) or self:checkEntity(x,y,Map.TERRAIN,key) end
		return check(self,x,y,key)
	end
	for _,talent in ipairs{skill("gifts/cold-drake","Ice Wall"),skill("chronomancy/matter","Materialize Barrier")} do
		local t=talent.target(p,talent)
		assert(t.block_radius and not t.stop_block)
		sameFootprint(t,14,10)
		local blocked=draw()
		assert(at(14,11,pc.sg) and not ui._projection.cells[12*map.w+14])
		-- Both the skill callback and the unrestricted map helper are
		-- forbidden during preview. The same actor can stop blocking.
		local all=map.checkAllEntities
		map.checkAllEntities=forbidden
		target.target_type.block_radius=forbidden
		assert(draw()==blocked)
		ally.block_move=false
		local clear=draw()
		assert(not ui._projection.cells[11*map.w+14].side)
		if t.halflength>1 then assert(clear~=blocked and at(14,12,pc.sg)) end
		ally.block_move=true
		assert(draw()==blocked and ui._projection.cells[11*map.w+14].side)
		p.can_see_cache[ally]["nil/nil"][1]=false
		assert(draw()==clear and not ui._projection.cells[11*map.w+14].actor)
		map.grid[14][11][Map.ACTOR]=nil
		map.checkAllEntities=all
		assert(sameFootprint(t,14,10)==clear)
		map.grid[14][11][Map.ACTOR]=ally
		p.can_see_cache[ally]["nil/nil"][1]=true
	end
	map.my=0
	util.isHex,core.fov.line_base,map.checkAllEntities=hex,base,check
end

-- Custom geometry remains visible without evaluating the filter or using
-- utils.calc_triangle's implicit all-entity LOS.
local points={{x=0,y=0},{x=2,y=0},{x=0,y=2}}
-- Use utils' actual barycentric and reachability code, including zero
-- steps at identical endpoints. Compare every cell, not just the count.
package.loaded.vector=assert(loadfile("game/thirdparty/vector.lua"))()
local inside=assert(utils:match("local function is_point_in_triangle%(.-\nend"))
local tri=assert(utils:match("function core%.fov%.calc_triangle%(.-\nend"))
assert(loadstring(inside.."\n"..tri))()
for _,mode in ipairs{"center","corners"} do
	for _,pts in ipairs{
		{{x=0,y=0},{x=2,y=0},{x=0,y=2}},
		{{x=-1,y=0},{x=0,y=0},{x=1,y=0}},
		{{x=1,y=0},{x=1,y=0},{x=1,y=0}},
		{{x=0,y=0},{x=0,y=0},{x=0,y=0}},
	} do
		sameFootprint({type="triangle",tri_points=pts,tri_src=mode,range=10},14,10)
	end
end
sameFootprint({type="triangle",tri_points=points,range=10},14,10)

aim({type="triangle",tri_points=points,range=10,filter=forbidden,talent=attack},14,10)
default_reads=0
assert(not info().risk_text and includes(draw(),"0,255,0,90"))
assert(#ui._projection.area==4 and default_reads==0)
target.target_type.triangle[2].x=3
assert(includes(draw(),"0,255,0,90") and #ui._projection.area>4)
aim({type="custom",ball=2,range=10,filter=forbidden,talent=attack},14,10)
assert(not info().risk_text and includes(draw(),"0,255,0,90") and #ui._projection.area>5)
-- Mobile precomputes the HUD, then Minimalist invokes Target.display.
-- A static draw reuses that exact footprint. Independent reads stay live.
ui.layout.targeting={}
ui.layout.safe={x=0,y=0,w=1714,h=771}
ui._in_display=true
aim(ball,14,10)
ui:_precomputeTargetingInfo(ui.layout)
local first_draw=draw()
local expected=#quads
local nlines,ncircles=lines,circles
for i=1,6 do
	samples,reactions=0,0
	ui:_precomputeTargetingInfo(ui.layout)
	-- 21 disk cells and one additional path cell (11,10). Each has
	-- one terrain and one occupant lookup. HUD verifies the cursor twice.
	assert(#ui._projection.area==21 and samples==2*(21+1)+2 and reactions==2,
		("area=%d samples=%d reactions=%d"):format(#ui._projection.area,samples,reactions))
	local before,react=samples,reactions
	assert(draw()==first_draw and samples==before and reactions==react and #quads==expected)
end
assert(lines==nlines and circles==ncircles and expected==4+21+4)
map._seens_gen=1
map.seens_fn=function(_,y) return y~=11 end
assert(draw()~=first_draw and not ui._frame_target_eval.info.risk_text)
map.seens_fn=function() return true end
ui._in_display,ui._frame_target_eval=nil,nil
aim({type="beam",range=3,talent=attack},35,10)
samples,probes=0,0
draw()
assert(probes<=4 and samples<=6 and #quads<110)
assert(#ui._projection.path==3)

-- Direction beyond sight/range. Neither the selected coordinates nor any draw
-- calls may depend on a hidden occupant or an unknown blocking tile.
map.seens_fn=function(x) return x<=15 end
aim({type="beam",range=10},18,10)
local obscured=draw()
assert(includes(obscured,pc.sy) and not includes(obscured,pc.sr) and outline()=="255,255,0")
map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
assert(draw()==obscured and outline()=="255,255,0")
map.seens_fn=function() return true end
assert(includes(draw(),pc.sr) and not includes(draw(),pc.sy) and outline()=="255,0,0")
map.grid[16]=nil
map.seens_fn=function(x) return x<=15 end
aim({type="beam",range=10},24,10)
target.target_type.no_restrict=true
assert(not includes(draw(),pc.sr) and outline()=="255,255,0")
target.target_type.no_restrict=nil
local far=draw()
assert(includes(far,pc.sr) and outline()=="255,0,0")
local secret={x=12,y=10,uid=6,stealth=10,block_move=true}
map.grid[12]={[10]={[Map.ACTOR]=secret}}
assert(draw()==far and not warned())
map.grid[12]=nil
local fog=snapshot()
assert(includes(far,pc.sy) and includes(far,pc.sb))
local label=info().warning_text
map.grid[16]={[10]={[Map.TERRAIN]={block_move=true}}}
assert(draw()==far and info().warning_text==label and info().valid and snapshot()==fog)
target.target.y=11
local diagonal=draw()
assert(diagonal~=far and includes(diagonal,pc.sy) and target.target.x==24 and target.target.y==11)
target.target.y=10
map.seens_fn=function() return true end
assert(includes(info().warning_text,"BLOCKED") and draw()~=far and target.target.x==24)
map.grid[16]=nil
assert(includes(draw(),pc.sr) and not includes(info().warning_text,"BLOCKED"))
assert(ui._projection.path[#ui._projection.path].x==20)
scroll=-16
map.zoom=0.75
ui.layout={map_rect={x=500,y=490,w=220,h=30}}
draw()
assert(#quads>0)
for _,q in ipairs(quads) do
	local x,y,w,h=q:match("^(%d+),(%d+),(%d+),(%d+)")
	assert(x+0>=500 and y+0>=490 and x+w<=720 and y+h<=520)
end
-- The same mobile risk strings must resolve through both locale tables.
local function ignore() end
for _,locale in ipairs{"zh_hans","zh_hant"} do
	local labels={}
	local env={locale=ignore,section=ignore,forceFontPackage=ignore,setFlag=ignore,
		t=function(k,v,ctx) if ctx=="_t" then labels[k]=v end end}
	setfenv(assert(loadfile("game/modules/tome/data/locales/"..locale..".lua")),env)()
	config.settings.locale=locale
	_G._t=function(k) return labels[k] or k end
	aim({type="ball",talent=attack,range=10,radius=5},14,10)
	local warning=info().warning_text
	assert(includes(warning,labels["May affect allies: %d"]:format(1)) and includes(warning,labels["May hit self"]))
	-- Exercise the actual texture scaling code with a large mixed-width
	-- font. Capture toScreenFull geometry rather than counting characters.
	local drawn,created,available={},0,260
	ui._label_cache,ui._label_cache_count={},0
	ui._label_font={
		size=function(_,text)
			local w=0
			for ch in text:gmatch("[^\128-\191][\128-\191]*") do w=w+(#ch>1 and 32 or 16) end
			return w,34
		end,
		draw=function(font,text)
			created=created+1
			local w,h=font:size(text)
			local texture={toScreenFull=function(_,x,y,dw,dh)
				assert(dh>=12 and x>=0 and x+dw<=available and y>=0 and y+dh<=29)
				drawn[#drawn+1]=text
			end}
			return {{_tex=texture,w=w,h=h,_tex_w=w,_tex_h=h}}
		end,
	}
	for _,armed in ipairs{true,false} do
		local model=info()
		model.stage_msg,model.tap_armed=string.rep("Stage",50),armed
		local text=Mobile.formatTargetingBannerText(model,248,function(v) return v end)
		local function paint(width)
			available=width or 260
			drawn={}
			ui:_drawTargetingText(model,text,{x=0,y=0,w=width or 260,h=28},1,1,1)
			return table.concat(drawn," ")
		end
		local visible=paint()
		assert(includes(visible,"Stag") and includes(visible,labels["Risk: %d allies + self"]:format(1)))
		assert(includes(visible,labels[armed and "Tap again" or "Tap or CAST"]))
		local count=created
		assert(paint()==visible and created==count)
		local tight=paint(120)
		assert(includes(tight,"St") and includes(tight,labels["Allies %d + me!"]:format(1)))
		assert(includes(tight,labels[armed and "Tap again" or "Tap or CAST"]))
	end
	-- The default capture has about 864 logical pixels between the panels.
	-- Only the selected line should reach the texture cache.
	aim({type="ball",talent=attack,range=10,radius=2},14,10)
	local model=info()
	model.tap_armed=true
	local font=ui._label_font
	local large=font.size
	function font:size(s) return large(self,s)*0.625,22 end
	local function paintRisk(width,expected)
		available=width
		drawn={}
		local count=created
		local text=Mobile.formatTargetingBannerText(model,width-12,function(v) return v end,font)
		assert(created==count and text==expected,text)
		ui:_drawTargetingText(model,text,{x=0,y=0,w=width,h=28},1,1,1)
		assert(#drawn==2 and drawn[1]==expected and drawn[2]==expected and created<=count+1)
	end
	local priority=labels["May affect allies: %d"]:format(1).." · "..labels["Tap same tile again"]
	local named=priority.." · "..model.target_name
	local skill=named.." · "..model.skill_name
	local full=skill.." · "..model.range_text
	assert(includes(model.range_text,"4/10") and font:size(full)<=864-16)
	paintRisk(864,full)
	local count=created
	paintRisk(864,full)
	assert(created==count)
	paintRisk(316,priority)
	model.visibility_text=labels["[OUT OF SIGHT]"]
	model.warning_text=labels["[BLOCKED]"].." "..model.risk_text
	local status=model.warning_text.." · "..model.visibility_text.." · "..labels["Tap same tile again"]
	local with_target=status.." · "..model.target_name
	local with_skill=with_target.." · "..model.skill_name
	paintRisk(font:size(status)+16,status)
	paintRisk(font:size(with_target)+16,with_target)
	paintRisk(font:size(with_skill)+16,with_skill)
	paintRisk(font:size(with_skill.." · "..model.range_text)+15,with_skill)
end
ui:onTargetModeEnd("cancel")
assert(not ui._projection)
local desktop=host(false,ui)
desktop.key=desktop.targetmode_key
desktop.level.map._map.getScroll=map._map.getScroll
desktop.target.cursor = target.cursor
desktop.target:setActive(true,{type="beam",range=10})
local normal=0
desktop.target.realDisplay=function() normal=normal+1 end
desktop.target:display()
assert(normal==1 and not ui._projection)
print("Batch 144b projection passed")
