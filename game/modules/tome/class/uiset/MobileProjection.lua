-- Read-only queries and risk observations for the native Target traversal.
local Map = require "engine.Map"
local Projection = {}

local function possible(v)
	return v == nil or v == true or type(v) == "number" and v > 0
end

local function offensive(t, p, active)
	-- Actor:on_project_init applies this before Target:getType. Damage-type
	-- overrides are unavailable here, so do not infer risk in that case.
	if p.nullify_all_friendlyfire and p.nullify_all_friendlyfire ~= 0 and not t.ignore_nullify_all_friendlyfire then return false end
	-- Player:getTarget rewrites first_target to select a direction.
	-- The saved original can be nil for a normal attack.
	local rewritten = t.range == 1 and t.immediate_keys
	if (not rewritten and t.first_target == "friend") or t._orig_first_target == "friend"
		or t.is_heal or t.is_buff or t.mobile_allow_out_of_range then return false end
	-- ActorTalents:getTalentTarget stamps talent_mode on the talent's own
	-- target. A later hand-written request can be a movement stage even
	-- during an attack. Never infer its purpose from the action alone.
	local talent = t.talent or (t.talent_mode == "active" and not t.nolock and active)
	if type(talent) ~= "table" or talent.is_teleport then return false end
	if talent.is_heal or talent.is_buff then return false end
	local tactics = talent.tactical
	return type(tactics) == "table" and (tactics.attack or tactics.ATTACK
		or tactics.attackarea or tactics.ATTACKAREA or tactics.disable or tactics.DISABLE)
end

-- Never call Entity:check, canSee, or an addon blocker. A dynamic terrain
-- property ends the reliable part of the preview just like an unknown grid.
local function sample(c, x, y)
	local map, p, t = c.map, c.player, c.tt
	if not map:isBound(x,y) then return end
	local seen = map.seens(x,y)
	if not seen and not (map.remembers and map.remembers(x,y)) then return end
	local terrain = map(x,y,Map.TERRAIN)
	local move, pass, sight = terrain and terrain.block_move, terrain and terrain.pass_projectile, terrain and terrain.block_sight
	-- Grid:block_move(x,y) receives no mover during projection. In this
	-- mode it only tests closed doors and does_block_move.
	local Grid = package.loaded["mod.class.Grid"]
	if type(move) == "function" and Grid and move == Grid.block_move then
		move = terrain.door_opened or terrain.does_block_move
	end
	if type(move) == "function" or type(pass) == "function" or type(sight) == "function" then return end
	local a = seen and map(x,y,Map.ACTOR)
	if x == p.x and y == p.y then a = p
	elseif not a or a.dead or a.x ~= x or a.y ~= y or not c.visible(p,map,a) then a = nil end
	if a and a.block_sight == true and (c.shape == "widebeam" or c.shape == "triangle" or c.retreat) then sight = true end
	local friend = a and (c.harm or t.friendlyblock ~= nil) and p.reactionToward and p:reactionToward(a) >= 0
	-- Custom wall sides stop on movement blockers, independently of
	-- projectile passability and the main line's stop_block setting.
	local side = c.custom_wall and (move or a and a.block_move)
	local collision = t.stop_block and a and a.block_move
	if collision then
		if friend and t.friendlyblock ~= nil then collision = t.friendlyblock
		else collision = t.actorblock ~= false end
	end
	local excluded = t.grid_exclude and t.grid_exclude[x] and t.grid_exclude[x][y] ~= nil and "grid"
		or a and t.act_exclude and t.act_exclude[a.uid] and "actor"
	return true, move and not pass, sight, collision, a, friend, excluded, side
end

local function cell(c,x,y)
	if not c.map:isBound(x,y) then return {} end
	local key = y*c.map.w+x
	local v = c.cells[key]
	if not v then
		v = {x=x,y=y}
		v.known,v.wall,v.sight,v.collision,v.actor,v.friend,v.excluded,v.side = sample(c,x,y)
		c.cells[key] = v
	end
	return v
end

local fields = {"type","range","min_range","warn_range","max_range","pass_terrain","requires_knowledge","stop_block","actorblock",
	"friendlyblock","force_max_range","wall","halfmax_spots","display_line_step","block_path","block_radius",
	"filter","simple_dir_request","line_function","stop_before_target","grid_exclude","mobile_allow_out_of_range",
	"no_restrict","ball","cone","cone_angle","widebeam","line","friendlyfire","selffire","triangle_mode"}

local function matches(c,p,map,t,x,y,ox,oy,shape,harm,landing,frame,retreat,hex)
	if not c or c.hex ~= hex or c.tt ~= t or c.player ~= p or c.map ~= map or c.tx ~= x or c.ty ~= y
		or c.ox ~= ox or c.oy ~= oy or c.shape ~= shape or c.harm ~= harm or c.turn ~= game.turn
		or c.retreat ~= retreat or c.landing ~= landing or c.px ~= p.x or c.py ~= p.y or c.sight ~= p.sight or c.seen ~= map.seens(x,y) then return false end
	if (landing or retreat) and not c.seen and c.remembered ~= (map.remembers and map.remembers(x,y)) then return false end
	for _,k in ipairs(fields) do if c.rules[k] ~= t[k] then return false end end
	if shape == "triangle" then
		for i=1,3 do
			if t.triangle[i].x ~= c.rules[i*2-1] or t.triangle[i].y ~= c.rules[i*2] then return false end
		end
	end
	if frame == c and c.generation == map._seens_gen and c.visibility == p.can_see_cache then return true end
	for _,v in pairs(c.cells) do
		local k,w,s,b,a,f,e,side = sample(c,v.x,v.y)
		if k ~= v.known or w ~= v.wall or s ~= v.sight or b ~= v.collision
			or a ~= v.actor or f ~= v.friend or e ~= v.excluded or side ~= v.side then return false end
	end
	c.generation, c.visibility = map._seens_gen, p.can_see_cache
	return true
end

-- Geometry hints are weaker than damage evidence. Read only declarative
-- fields, never filters, display hooks or a talent's target function.
local function declarativeShape(t)
	if t.ball and t.ball > 0 and core.fov.calc_circle then return "ball",t.ball end
	if t.cone and t.cone > 0 and core.fov.calc_beam_any_angle then return "cone",t.cone end
	if t.widebeam and t.widebeam > 0 and core.fov.calc_circle then return "widebeam",t.widebeam end
	if t.wall and t.wall > 0 and core.fov.calc_wall then return "wall",t.wall end
	if type(t.triangle) == "table" then
		for i=1,3 do
			local v = t.triangle[i]
			if type(v) ~= "table" or type(v.x) ~= "number" or type(v.y) ~= "number" or v.x%1 ~= 0 or v.y%1 ~= 0
				or math.abs(v.x)>16 or math.abs(v.y)>16 then return "single",0 end
		end
		return "triangle",0
	end
	if t.line then return "beam",0 end
	return "single",0
end

-- Match the two custom display_line_step palettes without invoking them.
local function movement(c,v)
	if c.retreat and v.aligned == nil then return "unknown" end
	return (v.aligned or v.launch) and "path" or "red"
end

local function selection(c)
	if (c.landing or c.retreat) and c.tx == c.ox and c.ty == c.oy then return "red" end
	local v = c.cells[c.ty*c.stride+c.tx]
	local distance = c.warn_range and (v and v.path_distance or core.fov.distance(c.ox,c.oy,c.tx,c.ty))
	if distance and distance > c.max_range then return "red" end
	-- A forced line may stop beyond the selected tile.
	if v and v.path_distance then
		if c.landing or c.retreat then return movement(c,v) end
	elseif c.blocked or (c.blocked == false and (c.landing or c.retreat)) then return "red"
	elseif c.unknown then return "unknown" end
	if c.uncertain then return "unknown" end
	if distance and distance > c.warn_range then return "warning" end
end

-- Bound native LOS initialization by the requested span, not a talent's
-- declared range. Wide beams can visit a disk at every step.
local step_limit = 256
local function withinBudget(shape,r,span,t)
	if span > step_limit then return false end
	if shape == "wall" then return r <= step_limit end
	local disks = 1
	if shape == "widebeam" then
		local reach = math.min(step_limit,math.ceil(t.range or 20))
		disks = math.max(1,t.force_max_range and reach or math.min(reach,span))
	end
	return (2*math.ceil(r or 0)+1)^2 * disks <= 4096
end

local numericFields = {"range","min_range","ball","cone","widebeam","wall","cone_angle","halfmax_spots"}

function Projection.get(ui, mobile, p, map, target, active, frame, multiple)
	local t, spot = target.target_type, target.target
	if t.multiple then return end
	local x,y = spot.x,spot.y
	local source = t.source_actor or p
	if source ~= p and (source.dead or not mobile.isActorVisibleSafe(p,map,source)) then return end
	local ox,oy = t.start_x or t.x or source.x,t.start_y or t.y or source.y
	if not (type(x) == "number" and type(y) == "number" and type(ox) == "number" and type(oy) == "number"
		and map and map.isBound and map.seens and map.w and map.h
		and map:isBound(x,y) and map:isBound(ox,oy) and core.fov and core.fov.line) then return end
	-- Reject malformed extension data before any native FOV call.
	if x%1 ~= 0 or y%1 ~= 0 or ox%1 ~= 0 or oy%1 ~= 0 then return end
	for _,key in ipairs(numericFields) do
		local v = t[key]
		if v and (type(v) ~= "number" or not (math.abs(v) < math.huge)) then return end
	end
	local shape,r = mobile.classifyMobileAoEShape(t,t,true)
	local Target = package.loaded["engine.Target"]
	if not Target or not Target.walkHighlights then return end
	local defaults = Target.defaults
	if not shape and (t.type == "hit" or t.type == "bolt" or not t.type)
		and not (t.ball or t.line or t.cone or t.widebeam or t.wall or t.triangle or t.multiple
			or t.filter or t.stop_before_target or t.no_restrict or t.mobile_allow_out_of_range)
		and (not t.block_path or t.block_path == defaults.block_path)
		and (not t.block_radius or t.block_radius == defaults.block_radius) then shape = "single" end
	local custom_step = t.display_line_step and t.display_line_step ~= defaults.display_line_step
	local landing = custom_step and t.line and t.nolock and type(t.grid_params) == "table" and type(t.grid_params.check) == "function"
	-- This is a dedicated second-stage display contract, not a heuristic
	-- for other escape talents with an arbitrary display callback.
	local retreat = custom_step and t.line and t.no_start_scan and t.no_move_tooltip and source == p
		and p.T_DISENGAGE and t.talent and t.talent.id == p.T_DISENGAGE
	local trusted = shape and not custom_step and not t.line_function and not multiple and source == p
	if not shape then shape,r = declarativeShape(t) end
	if not withinBudget(shape,r,math.max(math.abs(x-ox),math.abs(y-oy)),t) then shape = nil end
	local harm = shape and trusted and offensive(t,p,active) and not (t.line and x == ox and y == oy) or false
	local hex = util.isHex and util.isHex() or false
	if matches(ui and ui._projection,p,map,t,x,y,ox,oy,shape,harm,landing,frame,retreat,hex) then return ui._projection end
	local c = {player=p,map=map,tt=t,ox=ox,oy=oy,tx=x,ty=y,shape=shape,harm=harm,
		px=p.x,py=p.y,sight=p.sight,seen=map.seens(x,y),turn=game and game.turn,
		retreat=retreat,landing=landing,hex=hex,generation=map._seens_gen,visibility=p.can_see_cache,
		rules={},cells={},area={},friends={},path={},visible=mobile.isActorVisibleSafe,
		beam=not landing and (t.line or t.type=="beam" or t.type=="widebeam"),
		uncertain=t.block_path and t.block_path ~= defaults.block_path, stride=map.w, effective_range=t.range or 20,
		step_limit=step_limit,highlights={},
		custom_wall=shape=="wall" and t.block_radius and t.block_radius ~= defaults.block_radius}
	for _,k in ipairs(fields) do c.rules[k] = t[k] end
	-- Archery declares both launcher limits. Never run display_update_min_range.
	if type(t.warn_range) == "number" and type(t.max_range) == "number"
		and t.warn_range >= 0 and t.warn_range <= t.max_range then
		c.warn_range,c.max_range = t.warn_range,t.max_range
	end
	if shape == "triangle" then
		for i=1,3 do c.rules[i*2-1],c.rules[i*2] = t.triangle[i].x,t.triangle[i].y end
	end
	if not shape or (shape == "triangle" and not core.fov.calc_triangle) or (shape == "widebeam" and not core.fov.calc_wide_beam) then
		if ui then ui._projection = c end
		return c
	end

	-- Match Player:lineFOV's choice of line without querying unseen terrain.
	local function inRange(bx,by)
		return core.fov.distance(ox,oy,bx,by) <= c.effective_range
	end
	local function opaque(_,bx,by)
		-- Native line initialization probes LOS before the first step.
		if not inRange(bx,by) then return true end
		if not c.seen and p.sight and core.fov.distance(ox,oy,bx,by)>p.sight then return true end
		local v = cell(c,bx,by)
		return not v.known or v.wall or v.sight
	end
	-- utils' secondary lines use sight, not the projection radius rule.
	-- Record their dependencies in the same filtered footprint.
	c.sight_blocker = function(_,bx,by)
		local v = cell(c,bx,by)
		return not v.known or v.sight
	end
	c.opaque = opaque
	c.block_corner = function(_,bx,by)
		return not t.pass_terrain and inRange(bx,by) and cell(c,bx,by).wall
	end
	local pass_unknown = t.pass_terrain and not t.requires_knowledge and not t.stop_block and not t.line
	local blind_area = pass_unknown and shape == "ball" and t.block_radius == defaults.block_radius
	c.rad_blocker = function(_,bx,by)
		local v = cell(c,bx,by)
		if not v.known then return not (blind_area and v.x) end
		return v.side or v.wall and not t.pass_terrain or v.collision
	end
	c.path_step = function(bx,by)
		local distance = core.fov.distance(ox,oy,bx,by)
		if distance > c.effective_range then
			c.range_stop = true
			return true,false,false
		end
		local v = cell(c,bx,by)
		if not v.known then
			if pass_unknown then
				return false,"unknown",true
			end
			c.unknown = true
			return true,false,false
		end
		if v.wall and not t.pass_terrain then
			c.blocked = bx ~= x or by ~= y
			return true,true,false
		end
		if retreat then
			-- mobility.check_dest traces from the first selection through
			-- the player. Do not call the talent or infer an unseen origin.
			local from = ui and ui._retreat_from
			if from then
				local trace = core.fov.line(from.x,from.y,bx,by,function(_,i,j)
					local tile = cell(c,i,j)
					return not tile.known or tile.wall or tile.sight
				end)
				v.aligned = false
				for i=1,32 do
					local lx,ly,corner = trace:step()
					if not lx then break end
					if lx == ox and ly == oy then v.aligned = true break end
					local tile = cell(c,lx,ly)
					if not tile.known then v.aligned = nil break end
					if corner or tile.wall then break end
				end
			end
		elseif landing then
			-- The launch square is the first step towards each candidate,
			-- which need not be the first step towards the final cursor.
			v.launch = false
			if not v.actor and core.fov.distance(ox,oy,bx,by) >= 2 then
				local first = core.fov.line(ox,oy,bx,by,opaque)
				local ax,ay = first:step()
				local launch = ax and cell(c,ax,ay)
				v.launch = launch and launch.actor ~= nil and not launch.wall
			end
		end
		v.path_distance = distance
		c.path[#c.path+1] = v
		if v.collision then c.blocked = bx ~= x or by ~= y end
		return v.collision,true,true
	end
	if landing or retreat then
		if not c.seen then c.remembered = map.remembers and map.remembers(x,y) end
		c.movement = function(bx,by)
			local state = movement(c,cell(c,bx,by))
			return state == "path" and "sb" or state == "unknown" and "sy" or "sr"
		end
	end
	local counted = {}
	c.collect = function(bx,by,from_area)
		if c.unknown and (not c.beam or #c.path == 0 or
			bx == ox and by == oy and not (from_area and shape == "widebeam")) then return end
		local v = cell(c,bx,by)
		if not v.known then
			-- A traversable fog tile is a visual hint only, never a hit.
			if from_area and blind_area and v.x and not v.shaded then
				v.shaded = true
				return true,true
			end
			return
		end
		if v.excluded == "grid" then return end
		-- A path and an area can overlap. Preserve both native layers,
		-- but count the grid and each visible ally only once.
		if from_area then
			if v.shaded then return end
			v.shaded = true
		end
		if v.affected then return true end
		v.affected = true
		c.area[#c.area+1] = v
		local a = v.actor
		if harm and a and not v.excluded and (not v.friend or possible(t.friendlyfire)) and not counted[a.uid or a] then
			counted[a.uid or a] = true
			if a == p then c.self_hit = possible(t.selffire)
			elseif v.friend then c.friends[#c.friends+1] = v end
		end
		return true
	end
	Target.collectHighlights(target,c)
	c.opaque,c.sight_blocker,c.movement = nil,nil,nil
	if c.uncertain then c.blocked = nil end
	c.aim_state = selection(c)
	c.block_corner,c.rad_blocker,c.path_step,c.collect = nil,nil,nil,nil
	if ui then ui._projection = c end
	return c
end

function Projection.drawFriends(c, rect, tw, th)
	local map = c.map
	local screen = map.getDisplayedTileToScreen or map.getTileToScreen
	local left,top = map.display_x,map.display_y
	local right,bottom = left+map.viewport.width,top+map.viewport.height
	if rect then
		left,top = math.max(left,rect.x),math.max(top,rect.y)
		right,bottom = math.min(right,rect.x+rect.w),math.min(bottom,rect.y+rect.h)
	end
	local function quad(x,y,w,h,r,g,b,a)
		local x1,y1 = math.max(left,math.floor(x)),math.max(top,math.floor(y))
		local x2,y2 = math.min(right,math.ceil(x+w)),math.min(bottom,math.ceil(y+h))
		if x2>x1 and y2>y1 then core.display.drawQuad(x1,y1,x2-x1,y2-y1,r,g,b,a) end
	end
	for _,v in ipairs(c.friends) do
		local x,y = screen(map,v.x,v.y,false)
		local u = math.max(1,math.floor(math.min(tw,th)/20))
		x,y = x+tw-7*u,y+th*0.26
		quad(x,y,6*u,8*u,36,22,14,240)
		quad(x+u,y+u,4*u,6*u,255,184,58,255)
		quad(x+2*u,y+u,2*u,3*u,36,22,14,255)
		quad(x+2*u,y+5*u,2*u,u,36,22,14,255)
	end
end

return Projection
