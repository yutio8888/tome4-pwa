#ifndef TE4_LUA_RUNTIME_H
#define TE4_LUA_RUNTIME_H

#include "lua.h"
#include "types.h"

typedef enum te4_lua_state_role {
	TE4_LUA_STATE_MAIN = 0,
	TE4_LUA_STATE_PROFILE,
	TE4_LUA_STATE_PARTICLE,
	TE4_LUA_STATE_RUNNER,
	TE4_LUA_STATE_SELFTEST
} te4_lua_state_role;

lua_State *te4_lua_new_state(te4_lua_state_role role);
int te4_lua_loadfilex(lua_State *L, const char *path, const char *mode);
void te4_lua_open_libraries(lua_State *L, bool allow_generic_io);
int te4_lua_install_runtime_compat(lua_State *L);

const char *te4_lua_vm_name(void);
const char *te4_lua_vm_version(void);
const char *te4_lua_upstream_commit(void);
bool te4_lua_is_gc64(lua_State *L);
void te4_lua_set_disable_jit(bool disable);
bool te4_lua_is_disable_jit(void);

#endif
