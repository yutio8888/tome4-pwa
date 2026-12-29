#ifndef TE4_MAP_Z_DISPATCH_H
#define TE4_MAP_Z_DISPATCH_H

#include "lua.h"

/* Private to the map binding. Only a successful layer-zero registration
 * with stock methods supplies this capability. Arguments 1..7 never move. */
static char map_z_hint_key;

static int map_empty_z_prefix(lua_State *L, int depth)
{
	if (lua_gettop(L) != 10 || lua_touserdata(L, 8) != &map_z_hint_key ||
		!lua_isfunction(L, 9) || lua_type(L, 10) != LUA_TNUMBER) return 0;
	double n = lua_tonumber(L, 10);
	return n > 0 && n <= depth && n == (int)n ? (int)n : 0;
}

/* The registry callback is on top. Leave exactly one result or error,
 * including the stock boolean needed for native client-array restoration. */
static int map_dispatch_z(lua_State *L, int *prefix, int z, int keyframes)
{
	if (z < *prefix && lua_rawequal(L, -1, 9)) {
		lua_pop(L, 1);
		lua_pushboolean(L, 1);
		return 0;
	}
	/* Replacement, error or nonempty layer: distrust the whole suffix
	 * before calling Lua, which can reenter or populate later layers. */
	*prefix = 0;
	lua_pushnumber(L, z);
	lua_pushnumber(L, keyframes);
	lua_pushvalue(L, 7);
	return lua_pcall(L, 3, 1, 0);
}

#endif
