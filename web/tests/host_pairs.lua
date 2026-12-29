-- Model register_builtin_pairs in web/platform.c for standalone tests.
-- Lua 5.1 normally exposes two distinct closures for luaB_next. Capture
-- the original pair before installing any add-on wrappers in the fixture.
local iterate, advance = pairs, pairs({})
_G.next = advance
return {
	isBuiltinPairs = function(p, n) return p == iterate and n == advance end,
}
