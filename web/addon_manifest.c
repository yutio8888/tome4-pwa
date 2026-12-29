/* Read the same declarative init.lua as engine.Module before installing a
 * user-selected package. Never use the live game VM or open any libraries.
 * The actual add-on (including its hooks) runs only after a restart. */
#include "lua.h"
#include "lauxlib.h"
#include <emscripten/emscripten.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

static void *manifest_alloc(void *ud, void *ptr, size_t old, size_t size)
{
    size_t *left = ud;
    if (!ptr) old = 0;
    if (!size) {
        free(ptr);
        *left += old;
        return NULL;
    }
    if (size > *left + old) return NULL;
    void *next = realloc(ptr, size);
    if (next) *left = *left + old - size;
    return next;
}

static void stop_manifest(lua_State *L, lua_Debug *ar)
{
    (void)ar;
    luaL_error(L, "manifest too complex");
}

static const char *text_field(lua_State *L, const char *key)
{
    lua_getglobal(L, key);
    if (lua_type(L, -1) != LUA_TSTRING) luaL_error(L, "expected text");
    size_t length;
    const char *value = lua_tolstring(L, -1, &length);
    if (!length || length > 1024 || memchr(value, 0, length)) luaL_error(L, "bad text");
    return value;
}

static void version_field(lua_State *L, const char *key, int out[3], int optional)
{
    lua_getglobal(L, key);
    if (optional && lua_isnil(L, -1)) { lua_pop(L, 1); return; }
    if (!lua_istable(L, -1)) luaL_error(L, "expected version");
    for (int i = 0; i < 3; i++) {
        lua_rawgeti(L, -1, i + 1);
        if (lua_type(L, -1) != LUA_TNUMBER) luaL_error(L, "bad version");
        double part = lua_tonumber(L, -1);
        if (!(part >= 0 && part <= 999999 && part == floor(part)))
            luaL_error(L, "bad version");
        out[i] = (int)part;
        lua_pop(L, 1);
    }
    lua_pop(L, 1);
}

static int read_fields(lua_State *L)
{
    const char *module = text_field(L, "for_module");
    const char *id = text_field(L, "short_name");
    const char *name = text_field(L, "long_name");
    int game[3], version[3] = {-1, 0, 0};
    version_field(L, "version", game, 0);
    version_field(L, "addon_version", version, 1);
    lua_getglobal(L, "weight");
    if (lua_type(L, -1) != LUA_TNUMBER || !isfinite(lua_tonumber(L, -1)))
        return luaL_error(L, "bad weight");
    EM_ASM({
        Module['addonInfo'] = ({
            module: UTF8ToString($0), id: UTF8ToString($1), name: UTF8ToString($2),
            game: [$3, $4, $5], version: $6 < 0 ? "" : [$6, $7, $8].join('.'),
            requires: []
        });
    }, module, id, name, game[0], game[1], game[2], version[0], version[1], version[2]);
    lua_getglobal(L, "requires_addons");
    if (lua_toboolean(L, -1)) {
        if (!lua_istable(L, -1)) return luaL_error(L, "bad dependencies");
        size_t n = lua_objlen(L, -1);
        if (n > 256) return luaL_error(L, "too many dependencies");
        for (size_t i = 1; i <= n; i++) {
            lua_rawgeti(L, -1, (int)i);
            if (lua_type(L, -1) != LUA_TSTRING || lua_objlen(L, -1) > 180)
                return luaL_error(L, "bad dependency");
            EM_ASM({ Module['addonInfo'].requires.push(UTF8ToString($0)); }, lua_tostring(L, -1));
            lua_pop(L, 1);
        }
    }
    return 0;
}

EMSCRIPTEN_KEEPALIVE int te4_browser_manifest(const char *data, size_t size)
{
    if (!data || !size || size > 256 * 1024 || data[0] == LUA_SIGNATURE[0]) return 0;
    size_t left = 4 * 1024 * 1024;
    lua_State *L = lua_newstate(manifest_alloc, &left);
    if (!L) return 0;
    lua_sethook(L, stop_manifest, LUA_MASKCOUNT, 50000);
    /* Allocate the callback while the state is empty. Both the manifest
     * and the readout can exhaust the budget, so protect both calls. */
    lua_pushcfunction(L, read_fields);
    int ok = luaL_loadbuffer(L, data, size, "init.lua") == 0 &&
        lua_pcall(L, 0, 0, 0) == 0 && lua_pcall(L, 0, 0, 0) == 0;
    lua_close(L);
    return ok;
}
