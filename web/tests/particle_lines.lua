-- Exercise both line emitters with the real, ordered list of fork points.
-- A cursor may release old points but may never shift the remaining ones.
engine = {Map={tile_w=32, tile_h=45}}
core = {particles={ENGINE_LINES=1}}
tx, ty = -4, 7
math.randomseed(179)
rng = {
	float = function(a,b) return a + math.random() * (b-a) end,
	range = function(a,b) return math.random(math.floor(a), math.floor(b)) end,
}

local function pointsOf(fn)
	for i = 1, 10 do
		local name, value = debug.getupvalue(fn, i)
		if name == "points" then return value end
	end
	error("missing beam points")
end

for _, kind in ipairs{"lightning", "shadow"} do
	for _, r in ipairs{1, 6, 10.125} do
		radius = r
		local file = "game/modules/tome/data/gfx/particles/breath_"..kind..".lua"
		local def, emit, n = assert(loadfile(file))()
		local points = pointsOf(def.generator)
		assert(def.engine == 1 and n == #points and n == 31 * (2 + math.floor(2*r)))
		local original = {unpack(points)}
		local calls = 0
		local owner = {ps={emit=function(_, count)
			assert(count == n and calls == 0)
			calls = calls + 1
			for i, p in ipairs(original) do
				local part = def.generator()
				assert(part.x == p.x and part.y == p.y and part.trail == p.prev)
				assert(part.dir == p.movea and part.size == p.size and part.a == p.a)
				assert(part.b == p.c and part.r == (kind == "shadow" and p.c or p.bc))
				assert(part.r == part.g and part.vel >= -1 and part.vel <= 1)
				assert(points[i] == nil and points[i+1] == original[i+1])
			end
		end}}
		emit(owner)
		emit(owner)
		assert(calls == 1 and not next(points))
	end
end
print("PASS line beam order, trails and point release")
