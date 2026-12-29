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
--
-- Modified 2026-12-18: indexed min-heap frontier and neighbor offset cache
-- adapted from Faster ToME4 v0.2.13 (Yutio888, GPL-3.0-or-later).

require "engine.class"
local Map = require "engine.Map"

--- Pathfinding using A*
-- @classmod engine.Astar
module(..., package.seeall, class.make)

--- Initializes Astar for a map and an actor
-- @param[type=Map] map
-- @param[type=Actor] actor
function _M:init(map, actor)
	self.map = map
	self.actor = actor
	self.move_cache = {}
end

--- The default heuristic for A*, tries to come close to the straight path
-- @int sx
-- @int sy
-- @int cx
-- @int cy
-- @int tx
-- @int ty
function _M:heuristicCloserPath(sx, sy, cx, cy, tx, ty)
	local h
	if util.isHex() then
		h = core.fov.distance(cx, cy, tx, ty)
	else
		-- Chebyshev  distance
		h = math.max(math.abs(tx - cx), math.abs(ty - cy))
	end

	-- tie-breaker rule for straighter paths
	local dx1 = cx - tx
	local dy1 = cy - ty
	local dx2 = sx - tx
	local dy2 = sy - ty
	return h + 0.01*math.abs(dx1*dy2 - dx2*dy1)
end

--- A simple heuristic for A*, using distance
-- @int sx
-- @int sy
-- @int cx
-- @int cy
-- @int tx
-- @int ty
function _M:heuristicDistance(sx, sy, cx, cy, tx, ty)
	return core.fov.distance(cx, cy, tx, ty)
end

--- Converts x & y into a single value
-- @see toDouble
-- @int x
-- @int y
function _M:toSingle(x, y)
	return x + y * self.map.w
end

--- Converts a single value back into x & y
-- @see toSingle
-- @int c
function _M:toDouble(c)
	local y = math.floor(c / self.map.w)
	return c - y * self.map.w, y
end

--- Create Path
-- @param came_from
-- @param cur
function _M:createPath(came_from, cur)
	if not came_from[cur] then return end
	local rpath, path = {}, {}
	while came_from[cur] do
		local x, y = self:toDouble(cur)
		rpath[#rpath+1] = {x=x,y=y}
		cur = came_from[cur]
	end
	for i = #rpath, 1, -1 do path[#path+1] = rpath[i] end
	return path
end

--- Compute path from sx/sy to tx/ty
-- @int sx x of the start coord
-- @int sy y of the start coord
-- @int tx x of the end coord
-- @int ty y of the end coord
-- @param[type=boolean] use_has_seen if true the astar wont consider non-has_seen grids
-- @func[opt=`heuristicCloserPath`] heuristic The heuristic to use
-- @func[opt=true] add_check a function that checks each x/y coordinate and returns true if the coord is valid
-- @param[type=?boolean] forbid_diagonals if they can't move diagonally
-- @return[1] nil if no path is found
-- @return[2] list of nodes in the form { {x=...,y=...}, {x=...,y=...}, ..., {x=tx,y=ty}}
local HEAP_THRESHOLD = 64

local function heapRepair(heap, positions, scores, node)
	local i = positions[node]
	if not i then
		i = #heap + 1
		heap[i] = node
	end
	local score = scores[node]
	while i > 1 do
		local parent = math.floor(i / 2)
		local other = heap[parent]
		if not (score < scores[other]) then break end
		heap[i], positions[other] = other, i
		i = parent
	end
	local size = #heap
	while i * 2 <= size do
		local child = i * 2
		if child < size and scores[heap[child + 1]] < scores[heap[child]] then child = child + 1 end
		local other = heap[child]
		if not (scores[other] < score) then break end
		heap[i], positions[other] = other, i
		i = child
	end
	heap[i], positions[node] = node, i
end

local function heapRemove(heap, positions, scores, node)
	local i, size = positions[node], #heap
	local last = heap[size]
	heap[size], positions[node] = nil, nil
	if i < size then
		heap[i], positions[last] = last, i
		heapRepair(heap, positions, scores, last)
	end
end

local single, double, create = _M.toSingle, _M.toDouble, _M.createPath
local closer, distance = _M.heuristicCloserPath, _M.heuristicDistance
local bound, check = Map.isBound, Map.checkEntity
local actualMeta = debug and debug.getmetatable
local function isBuiltinC(fn, expected)
	local info = type(fn) == "function" and debug and type(debug.getinfo) == "function" and debug.getinfo(fn, "Su")
	if not info or info.what ~= "C" then return false end
	if info.nups == 0 then return true end
	-- LuaJIT pairs captures next. A coroutine.wrap iterator also looks
	-- like a C function but captures a thread instead.
	if expected and info.nups == 1 and type(debug.getupvalue) == "function" then
		local _, value = debug.getupvalue(fn, 1)
		-- Stock Lua hides C upvalues. The browser captured these two
		-- exact closures at VM startup, before loading any add-ons.
		if value == nil and core and core.browser and core.browser.isBuiltinPairs then
			return core.browser.isBuiltinPairs(fn, expected)
		end
		return value == expected
	end
	return false
end
local iterate, advance = pairs, next
local trusted = isBuiltinC(advance) and isBuiltinC(iterate, advance)
if trusted then
	local ok, iterator = pcall(iterate, {})
	trusted = ok and iterator == advance
end
local adjacent, isHex = util and util.adjacentCoords, util and util.isHex
local function integer(x)
	return type(x) == "number" and x % 1 == 0
end

-- Only returned workspaces are available to nested calls. An exception or
-- abandoned coroutine simply drops its lease. Retain at most two depths.
local pool, active = {}, setmetatable({}, {__mode="v"})
local function acquire()
	local slot = not active[1] and 1 or not active[2] and 2
	if not slot then return end
	local ws = pool[slot]
	if ws then
		pool[slot] = nil
		if ws.gen == 2147483647 then ws.closed, ws.gen = {}, 0 end
		ws.gen = ws.gen + 1
	else
		ws = {closed={}, g={}, f={}, parents={}, heap={}, positions={}, gen=1, slot=slot}
	end
	active[slot] = ws
	return ws
end

local function release(ws)
	if not ws then return end
	for i = #ws.heap, 1, -1 do
		ws.positions[ws.heap[i]] = nil
		ws.heap[i] = nil
	end
	active[ws.slot], pool[ws.slot] = nil, ws
end

-- Keep profiles in MRU-first order per map. Always use eight neighbors:
-- this is also a superset of cardinal movement, so sharing is safe.
local proofLimit = 8
local proofs = setmetatable({}, {__mode="k"})
-- Each path cache has its own version. Keep only the path string in
-- addition to the token, so the weak map key cannot be retained by a cache.
local function findProof(slots, caches, token, w, h)
	local hit, count = nil, 0
	for i = 1, #slots do
		local proof = slots[i]
		local cache = rawget(caches, proof.path)
		if type(cache) == "table" and rawget(cache, "get") and rawget(cache, "set")
			and Map.pathCacheToken(cache) == proof.token then
			count = count + 1
			if count ~= i then slots[count] = proof end
			if proof.token == token and proof.w == w and proof.h == h then hit = count end
		end
	end
	for i = count+1, #slots do slots[i] = nil end
	if hit then
		local proof = slots[hit]
		for i = hit, 2, -1 do slots[i] = slots[i-1] end
		slots[1] = proof
		return proof
	end
end

local function remember(map, caches, path, token, w, h, labels)
	local slots = proofs[map]
	if not slots then
		slots = {}
		proofs[map] = slots
	end
	-- A nested search may have published this proof during expansion.
	local existing = findProof(slots, caches, token, w, h)
	if existing then
		existing.path, existing.labels = path, labels
		return
	end
	local last = #slots + 1
	if last > proofLimit then last = proofLimit end
	for i = last, 2, -1 do slots[i] = slots[i-1] end
	slots[1] = {path=path, token=token, w=w, h=h, labels=labels}
end

local function components(map, cache, w, h)
	local labels, queue = {}, {}
	local grid = package.loaded["mod.class.Grid"]
	for n = 0, w*h-1 do
		local cell = rawget(map.map, n)
		local g = type(cell) == "table" and rawget(cell, Map.TERRAIN)
		if type(g) == "table" and cache:get(n%w, math.floor(n/w)) then
			local block = rawget(g, "block_move")
			-- Plain walls and standard ToME walls only. Never execute a
			-- terrain callback or infer blocking from the terrain alone.
			local meta = getmetatable(g)
			local standard = type(grid) == "table" and type(meta) == "table"
				and rawget(meta, "__index") == grid and block == nil
				and rawget(g, "does_block_move") == true
			if (block == true or standard) and not rawget(g, "door_opened") then
				labels[n] = false
			end
		end
	end
	for n = 0, w*h-1 do
		if labels[n] == nil then
			local first, last = 1, 1
			queue[1], labels[n] = n, n
			while first <= last do
				local node = queue[first]
				first = first + 1
				local x, y = node%w, math.floor(node/w)
				for j = math.max(0,y-1), math.min(h-1,y+1) do
					for k = j*w+math.max(0,x-1), j*w+math.min(w-1,x+1) do
						if labels[k] == nil then
							last = last + 1
							queue[last], labels[k] = k, n
						end
					end
				end
			end
		end
	end
	return labels
end

-- Optional eligibility checks must never dispatch a user __index function.
local function lookup(obj, key)
	for i = 1, 8 do
		if type(obj) ~= "table" then return nil end
		local value = rawget(obj, key)
		if value ~= nil then return value end
		local meta = actualMeta(obj)
		if type(meta) ~= "table" then return nil end
		obj = rawget(meta, "__index")
	end
end

local function proofToken(self, cache, offsets)
	local map, actor = self.map, self.actor
	-- AsciiMap replaces Map.updateMap in place. Both implementations write
	-- through the versioned cache, even when ASCII mode loads after Astar.
	if not trusted or pairs ~= iterate or next ~= advance then return end
	if not Map.pathCacheToken or type(map) ~= "table" or type(rawget(map, "map")) ~= "table"
		or lookup(map, "isBound") ~= bound or lookup(map, "checkEntity") ~= check
		or lookup(map, "updateMap") ~= Map.updateMap or lookup(map, "updateMapDisplay")
		or rawget(self, "use_cache") == false or lookup(actor, "pass_wall")
		or util.adjacentCoords ~= adjacent or util.isHex ~= isHex then return end
	-- Modules can replace adjacency before Astar loads. Validate the actual
	-- offsets that this search will reuse, without a second callback.
	for i = 1, #offsets do
		local delta = offsets[i]
		if not integer(delta) or delta < -1 or delta > 1 then return end
	end
	local base, tome = package.loaded["engine.Actor"], package.loaded["mod.class.Actor"]
	local path = lookup(actor, "getPathString")
	if path and type(base) == "table" and base.canMove and lookup(actor, "canMove") == base.canMove
		and (path == base.getPathString
		or type(tome) == "table" and path == tome.getPathString) then
		return Map.pathCacheToken(cache)
	end
end

local function changed(heap, positions, scores, node)
	if scores[node] ~= scores[node] then return nil, false end
	heapRepair(heap, positions, scores, node)
	return heap, true
end

local function astarSearch(self, sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
	local heur = heuristic or self.heuristicCloserPath
	local w, h = self.map.w, self.map.h
	local start = self:toSingle(sx, sy)
	local stop = self:toSingle(tx, ty)
	local open = {[start]=true}
	local open_count = 1
	local ws
	local meta = type(actualMeta) == "function" and actualMeta(self)
	if (heur == closer or heur == distance) and type(meta) == "table" and rawequal(meta, getmetatable(self))
		and rawequal(rawget(meta, "__index"), _M) and self.toSingle == single
		and self.toDouble == double and self.createPath == create
		and integer(w) and integer(h) and w > 0 and h > 0 and w*h <= 65536
		and integer(sx) and integer(sy) and sx >= 0 and sy >= 0 and sx < w and sy < h then
		ws = acquire()
	end
	local closed, gen = ws and ws.closed or {}, ws and ws.gen or 1
	-- Open membership guards scores, and every discovered parent chain
	-- terminates at this generation's start. Neither needs a second stamp.
	local g_score, f_score = ws and ws.g or {}, ws and ws.f or {}
	local came_from = ws and ws.parents or {}
	g_score[start], came_from[start] = 0, nil
	-- Keep both initial heuristic calls in case a custom heuristic has side effects.
	heur(self, sx, sy, sx, sy, tx, ty)
	f_score[start] = heur(self, sx, sy, sx, sy, tx, ty)
	local token
	local heap, positions
	local heap_allowed = true
	local offsets

	local caches = self.map._fovcache and self.map._fovcache.path_caches
	local path = caches and self.actor:getPathString()
	local cache = caches and caches[path]
	-- Workspace eligibility checks the original coordinate converters.
	-- A callback may still replace one mid-search. A false key terminates
	-- the legacy while loop, unlike a generic for loop over next.
	local fast_scan = ws and trusted
	local checkPos
	if cache then
		if not (self.map:isBound(tx, ty) and ((use_has_seen and not self.map.has_seens(tx, ty)) or not cache:get(tx, ty))) then
			local ld = config and config.settings and config.settings.log_detail_ai
			if ld == true or (type(ld) == "number" and ld > 0) then
				print("Astar fail: destination unreachable")
			end
			release(ws)
			return nil
		end
		checkPos = function(node, nx, ny)
			local nnode = self:toSingle(nx, ny)
			if closed[nnode] ~= gen and self.map:isBound(nx, ny) and ((use_has_seen and not self.map.has_seens(nx, ny)) or not cache:get(nx, ny)) and (not add_check or add_check(nx, ny)) then
				local tent_g_score = g_score[node] + 1 -- we can adjust here for difficult passable terrain
				local tent_is_better = false
				if not open[nnode] then open[nnode] = true; open_count = open_count + 1; tent_is_better = true
				elseif tent_g_score < g_score[nnode] then tent_is_better = true
				end

				if tent_is_better then
					if not nnode then fast_scan = false end
					came_from[nnode] = node
					g_score[nnode] = tent_g_score
					local estimate = heur(self, sx, sy, tx, ty, nx, ny)
					f_score[nnode] = g_score[nnode] + estimate
					if heap then heap, heap_allowed = changed(heap, positions, f_score, nnode) end
				end
			end
		end
	else
		if not (self.map:isBound(tx, ty) and ((use_has_seen and not self.map.has_seens(tx, ty)) or not self.map:checkEntity(tx, ty, Map.TERRAIN, "block_move", self.actor, nil, true))) then
			local ld = config and config.settings and config.settings.log_detail_ai
			if ld == true or (type(ld) == "number" and ld > 0) then
				print("Astar fail: destination unreachable")
			end
			release(ws)
			return nil
		end
		checkPos = function(node, nx, ny)
			local nnode = self:toSingle(nx, ny)
			if closed[nnode] ~= gen and self.map:isBound(nx, ny) and ((use_has_seen and not self.map.has_seens(nx, ny)) or not self.map:checkEntity(nx, ny, Map.TERRAIN, "block_move", self.actor, nil, true)) and (not add_check or add_check(nx, ny)) then
				local tent_g_score = g_score[node] + 1 -- we can adjust here for difficult passable terrain
				local tent_is_better = false
				if not open[nnode] then open[nnode] = true; open_count = open_count + 1; tent_is_better = true
				elseif tent_g_score < g_score[nnode] then tent_is_better = true
				end

				if tent_is_better then
					if not nnode then fast_scan = false end
					came_from[nnode] = node
					g_score[nnode] = tent_g_score
					local estimate = heur(self, sx, sy, tx, ty, nx, ny)
					f_score[nnode] = g_score[nnode] + estimate
					if heap then heap, heap_allowed = changed(heap, positions, f_score, nnode) end
				end
			end
		end
	end

	-- A live heap already proves the frontier is nonempty. Keep every
	-- observable iterator call when next is wrapped, including mid-search.
	while (heap and fast_scan and next == advance and heap[1]) or next(open) do
		if not heap and heap_allowed and open_count >= HEAP_THRESHOLD then
			heap, positions = ws and ws.heap or {}, ws and ws.positions or {}
			for n in next, open do
				if f_score[n] ~= f_score[n] then
					heap, heap_allowed = nil, false
					break
				end
				heapRepair(heap, positions, f_score, n)
			end
		end

		-- Find lowest of f_score (preserving next(open) tie-break order)
		local node, lowest = nil, math.huge
		if heap and f_score[heap[1]] < lowest then
			node, lowest = heap[1], f_score[heap[1]]
			if (heap[2] and f_score[heap[2]] == lowest) or (heap[3] and f_score[heap[3]] == lowest) then
				-- LuaJIT can advance a generic next loop by slot, without
				-- looking up the previous key again on every iteration.
				if fast_scan and next == advance then
					for n in next, open do
						if f_score[n] == lowest then node = n; break end
					end
				else
					node = next(open)
					while f_score[node] ~= lowest do node = next(open, node) end
				end
			end
		elseif fast_scan and next == advance then
			for n in next, open do
				local score = f_score[n]
				if score < lowest then node, lowest = n, score end
			end
		else
			local n, _ = next(open)
			while n do
				if f_score[n] < lowest then node = n; lowest = f_score[n] end
				n, _ = next(open, n)
			end
		end

		if not node then release(ws); return nil end
		if node == stop then return came_from, stop, ws end

		open[node] = nil
		open_count = open_count - 1
		closed[node] = gen
		if heap then heapRemove(heap, positions, f_score, node) end
		local x, y = self:toDouble(node)

		-- Check sides
		if not util.isHex() and type(x) == "number" and type(y) == "number" then
			if not offsets then
				offsets = {}
				for _, coord in pairs(util.adjacentCoords(x, y, forbid_diagonals)) do
					offsets[#offsets + 1] = coord[1] - x
					offsets[#offsets + 1] = coord[2] - y
				end
				if node == start and cache and ws and heur == closer and not use_has_seen
					and add_check == nil and integer(tx) and integer(ty)
					and type(caches) == "table" and type(path) == "string" then
					token = proofToken(self, cache, offsets)
					local slots = token and proofs[self.map]
					local proof = slots and findProof(slots, caches, token, w, h)
					if proof then
						local labels = proof.labels
						local a, b = labels[start], labels[stop]
						-- The start itself may be blocked and still permit departure.
						if a and b and a ~= b then release(ws); return nil end
						token = nil -- already built, even if the superset cannot disprove this path
					end
				end
			end
			for i = 1, #offsets, 2 do
				checkPos(node, x + offsets[i], y + offsets[i + 1])
			end
		else
			for _, coord in pairs(util.adjacentCoords(x, y, forbid_diagonals)) do
				checkPos(node, coord[1], coord[2])
			end
		end
	end
	release(ws)
	if token and rawget(caches, path) == cache and token == Map.pathCacheToken(cache) then
		local labels = components(self.map, cache, w, h)
		remember(self.map, caches, path, token, w, h, labels)
	end
	return nil
end

function _M:calc(sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
	local came_from, stop, ws = astarSearch(self, sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
	if not came_from then return nil end
	if not ws then return self:createPath(came_from, stop) end
	local path = self:createPath(came_from, stop)
	release(ws)
	if path then return path end
end

--- Compute only the first step (x, y) along the exact same A* path as calc(),
-- avoiding path array and per-node table allocations when callers only need path[1].
function _M:calcFirstStep(sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
	local came_from, stop, ws = astarSearch(self, sx, sy, tx, ty, use_has_seen, heuristic, add_check, forbid_diagonals)
	if not came_from or not came_from[stop] then release(ws); return nil end
	local cur = stop
	local prev = came_from[cur]
	while prev and came_from[prev] do
		cur = prev
		prev = came_from[cur]
	end
	release(ws)
	return self:toDouble(cur)
end

-- Capture originals here so overrides installed before party AI loads also
-- retain their full-path dispatch. Never trust a masked subclass metatable.
local newSearch, init, calc, first = _M.new, _M.init, _M.calc, _M.calcFirstStep
function _M:canUseFirstStep(search)
	local meta = type(actualMeta) == "function" and actualMeta(search)
	return rawequal(self, _M) and _M.new == newSearch and _M.init == init
		and type(meta) == "table" and rawequal(meta, getmetatable(search))
		and rawequal(rawget(meta, "__index"), _M) and search.calc == calc and search.calcFirstStep == first
		and search.heuristicCloserPath == closer and search.createPath == create
		and search.toDouble == double and search.toSingle == single
end
