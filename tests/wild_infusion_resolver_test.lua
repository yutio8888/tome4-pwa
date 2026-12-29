-- Batch 52 regression test: wild infusion resolver order independence under LuaJIT.
-- Verifies that evaluating inscription_data BEFORE chance does not pass an
-- unresolved resolver table to rng.percent(), and that nested resolvers
-- (power = resolvers.mbonus_level(10, 15)) still resolve properly on pass 2.

local entities = {}

-- Minimal ToME4 environment needed to load scrolls.lua
_G._t = function(s) return s end
_G.colors = setmetatable({}, { __index = function(_, k) return { name = k } end })
_G.Talents = setmetatable({}, { __index = function(_, k) return "T_" .. tostring(k) end })
_G.resolvers = setmetatable({
	calc = {},
}, {
	__index = function(_, k)
		return function(...)
			return { __resolver = k, ... }
		end
	end,
})

function resolvers.mbonus_level(max, add, fct)
	return { __resolver = "mbonus_level", max, add, fct }
end
function resolvers.rngrange(x, y)
	return { __resolver = "rngrange", x, y }
end
function resolvers.generic(fct)
	return { __resolver = "generic", fct }
end
function resolvers.genericlast(fct)
	return { __resolver = "genericlast", __resolve_last = true, fct }
end
function resolvers.material_level(min, max)
	return { __resolver = "material_level", min, max }
end
function resolvers.tmasteries(t)
	return { __resolver = "tmasteries", t }
end
function resolvers.inscription(name, data)
	return { __resolver = "inscription", name, data }
end

local fake_mbonus_queue = { 50 }
local fake_mbonus_idx = 0
local chance_mbonus_calls = 0
local power_mbonus_calls = 0
local function set_mbonus_seq(seq)
	fake_mbonus_queue = seq
	fake_mbonus_idx = 0
	chance_mbonus_calls = 0
	power_mbonus_calls = 0
end
function resolvers.calc.mbonus_level(t, e)
	assert(type(t) == "table" and t.__resolver == "mbonus_level", "invalid mbonus_level resolver")
	if t[1] == 110 and t[2] == -10 then
		chance_mbonus_calls = chance_mbonus_calls + 1
	elseif t[1] == 10 and t[2] == 15 then
		power_mbonus_calls = power_mbonus_calls + 1
	end
	fake_mbonus_idx = fake_mbonus_idx + 1
	local v = fake_mbonus_queue[fake_mbonus_idx] or fake_mbonus_queue[#fake_mbonus_queue]
	if t[3] then v = t[3](e, v) end
	return v
end
function resolvers.calc.generic(t, e)
	return t[1](e)
end

local percent_calls = 0
local last_percent_arg = nil
_G.rng = {
	percent = function(p)
		if type(p) ~= "number" then
			error("bad argument #1 to 'percent' (number expected, got " .. type(p) .. ")")
		end
		percent_calls = percent_calls + 1
		last_percent_arg = p
		return p >= 50
	end,
	range = function(a, b)
		return a
	end,
	tableIndex = function(t, forbid)
		local keys = { "physical", "mental", "magical" }
		for _, k in ipairs(keys) do
			if t[k] then
				local blocked = false
				if forbid then
					for _, fk in ipairs(forbid) do
						if fk == k then blocked = true break end
					end
				end
				if not blocked then return k end
			end
		end
		return nil
	end,
}

_G.newEntity = function(t)
	entities[#entities + 1] = t
end

local chunk, err = loadfile("game/modules/tome/data/general/objects/scrolls.lua")
assert(chunk, "failed to load scrolls.lua: " .. tostring(err))
chunk()

local wild_proto = nil
for _, e in ipairs(entities) do
	if e.name == "wild infusion" then
		wild_proto = e
		break
	end
end
assert(wild_proto, "wild infusion entity not found in scrolls.lua")
assert(wild_proto.chance == nil,
	"wild infusion must not have a sibling chance resolver (single-evaluation inside inscription_data)")
assert(type(wild_proto.inscription_data) == "table" and wild_proto.inscription_data.__resolver == "generic",
	"wild infusion inscription_data must remain resolvers.generic so nested power resolves")

-- Deep-copy helper for testing fresh instances
local function clone_table(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do
		out[k] = clone_table(v)
	end
	return out
end

-- Faithful deterministic Entity:resolve() allowing explicit top-level key order
local function resolve_with_order(entity, key_order, last)
	local function resolve_node(t, is_last, on_entity, key_chain)
		local keys = {}
		if t == entity and key_order then
			for _, k in ipairs(key_order) do
				if t[k] ~= nil then keys[#keys + 1] = k end
			end
		else
			for k in pairs(t) do keys[#keys + 1] = k end
		end
		local list = {}
		for _, k in ipairs(keys) do
			local v = t[k]
			if type(v) == "table" and v.__resolver and (not v.__resolve_last or is_last) then
				list[#list + 1] = { k = k, v = v, is_resolver = true }
			elseif type(v) == "table" and not v.__ATOMIC and not v.__CLASSNAME then
				list[#list + 1] = { k = k, v = v, is_resolver = false }
			end
		end
		for _, item in ipairs(list) do
			if item.is_resolver then
				local r = resolvers.calc[item.v.__resolver](item.v, on_entity or entity, entity, t, item.k, key_chain)
				t[item.k] = r
				-- Match real engine.Entity:resolve() (Entity.lua:764-770): handle nested __resolve_instant immediately
				if type(r) == "table" and r.__resolver and r.__resolve_instant and (not r.__resolve_last or is_last) then
					t[item.k] = resolvers.calc[r.__resolver](r, on_entity or entity, entity, t, item.k, key_chain)
				end
			else
				local sub_chain = clone_table(key_chain)
				sub_chain[#sub_chain + 1] = item.k
				resolve_node(item.v, is_last, on_entity, sub_chain)
			end
		end
	end
	resolve_node(entity, last, nil, {})
end

local function count_keys(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Case 1: inscription_data resolved with sequential distinct mock returns (chance=100, power=23) -> 2 effects
set_mbonus_seq({ 100, 23, 999 })
percent_calls = 0
local e1 = clone_table(wild_proto)
resolve_with_order(e1, { "inscription_data", "chance" }, false)
resolve_with_order(e1, { "inscription_data", "chance" }, true)
assert(chance_mbonus_calls == 1, "chance mbonus_level must be evaluated exactly once, got " .. tostring(chance_mbonus_calls))
assert(power_mbonus_calls == 1, "power mbonus_level must be evaluated exactly once, got " .. tostring(power_mbonus_calls))
assert(percent_calls == 1 and last_percent_arg == 100, "expected rng.percent(100), got " .. tostring(last_percent_arg))
assert(e1.chance == last_percent_arg, "e1.chance must equal rng.percent arg (" .. tostring(e1.chance) .. " vs " .. tostring(last_percent_arg) .. ")")
assert(type(e1.inscription_data) == "table", "e1.inscription_data must resolve to table")
assert(type(e1.inscription_data.power) == "number" and e1.inscription_data.power == 23,
	"nested power resolver must resolve to 23 on second pass, got " .. tostring(e1.inscription_data.power))
assert(count_keys(e1.inscription_data.what) == 2, "chance=100 must grant 2 cleanse types")

-- Case 2: chance=0, power=17 -> 1 effect
set_mbonus_seq({ 0, 17, 999 })
percent_calls = 0
local e2 = clone_table(wild_proto)
resolve_with_order(e2, { "inscription_data", "chance" }, false)
resolve_with_order(e2, { "inscription_data", "chance" }, true)
assert(chance_mbonus_calls == 1, "chance mbonus_level must be evaluated exactly once")
assert(power_mbonus_calls == 1, "power mbonus_level must be evaluated exactly once")
assert(percent_calls == 1 and last_percent_arg == 0, "expected rng.percent(0), got " .. tostring(last_percent_arg))
assert(e2.chance == last_percent_arg, "e2.chance must equal rng.percent arg")
assert(type(e2.inscription_data.power) == "number" and e2.inscription_data.power == 17, "nested power must resolve to 17")
assert(count_keys(e2.inscription_data.what) == 1, "chance=0 must grant 1 cleanse type")

-- Case 3: reverse key order {"chance", "inscription_data"} -> identical single-evaluation behavior
set_mbonus_seq({ 75, 21, 999 })
percent_calls = 0
local e3 = clone_table(wild_proto)
resolve_with_order(e3, { "chance", "inscription_data" }, false)
resolve_with_order(e3, { "chance", "inscription_data" }, true)
assert(chance_mbonus_calls == 1, "chance mbonus_level must be evaluated exactly once")
assert(power_mbonus_calls == 1, "power mbonus_level must be evaluated exactly once")
assert(percent_calls == 1 and last_percent_arg == 75, "expected rng.percent(75), got " .. tostring(last_percent_arg))
assert(e3.chance == last_percent_arg and e3.chance == 75, "e3.chance must equal 75")
assert(type(e3.inscription_data.power) == "number" and e3.inscription_data.power == 21,
	"e3 nested power must resolve to 21")
assert(count_keys(e3.inscription_data.what) == 2, "chance=75 must grant 2 cleanse types")

-- Case 4 (Minor-1): verify __resolve_instant nested resolver is evaluated immediately on pass 1
resolvers.calc.instant_double = function(t) return t[1] * 2 end
local e4 = {
	val = resolvers.generic(function()
		return { __resolver = "instant_double", __resolve_instant = true, 21 }
	end),
}
resolve_with_order(e4, { "val" }, false)
assert(e4.val == 42, "nested __resolve_instant resolver must evaluate immediately on pass 1")

print("wild_infusion_resolver_test: PASS")
