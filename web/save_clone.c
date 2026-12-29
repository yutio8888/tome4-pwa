/* Web's save snapshot runs on the main thread. Keep the same next order,
 * shared memo and one-hop aliases as engine/class.lua:clonerecursfull.
 * The optional filtered iterator and validator still belong to Lua. */
#include "lua.h"
#include "lauxlib.h"

enum { ROOT = 1, MEMO, FALLBACK, OWNERS, ADVANCE, REJECT, PLAIN,
       ATOMIC, CLASSNAME, INSTEAD, THREADS };

static int field(lua_State *L, int obj, int key)
{
    lua_pushvalue(L, key);
    lua_gettable(L, obj);
    int result = lua_toboolean(L, -1);
    lua_pop(L, 1);
    return result;
}

static void remember(lua_State *L, int original, int copy)
{
    lua_pushvalue(L, original);
    lua_pushvalue(L, copy);
    lua_rawset(L, MEMO);
}

static void copy_table(lua_State *L, int original, int depth, lua_Number *count, int plain);

/* The pipe's built-in predicate accepts every untyped, non-atomic plain
 * table. A false (rather than absent) __CLASSNAME must still be validated.
 * Keep arbitrary predicates and all one-hop replacement checks in Lua. */
static int plain_value(lua_State *L, int src)
{
    if (lua_getmetatable(L, src)) {
        lua_pop(L, 1);
        return 0;
    }
    lua_pushvalue(L, CLASSNAME);
    lua_rawget(L, src);
    int untyped = lua_isnil(L, -1);
    lua_pop(L, 1);
    return untyped && !field(L, src, ATOMIC);
}

/* Push a single key/value. __threads is shared only on a memo miss. */
static void copy_child(lua_State *L, int src, int key, int depth, lua_Number *count)
{
    lua_pushvalue(L, src);
    if (!lua_istable(L, src)) return;
    lua_rawget(L, MEMO);
    if (!lua_isnil(L, -1)) return;
    lua_pop(L, 1);
    int plain = lua_toboolean(L, PLAIN) && plain_value(L, src);
    if (!plain && !lua_isnil(L, REJECT)) {
        lua_pushvalue(L, src);
        lua_gettable(L, MEMO); /* run the pipe's __index guard on misses */
        lua_pop(L, 1);
    }
    if (key && lua_rawequal(L, key, THREADS)) lua_pushvalue(L, src);
    else copy_table(L, src, depth + 1, count, plain);
}

/* Filter only verified owners. Another reference to an omitted value
 * elsewhere in the graph must be followed normally. */
static int next_field(lua_State *L, int src, int filtered)
{
    if (!filtered) return lua_next(L, src);
    lua_pushvalue(L, ADVANCE);
    lua_pushvalue(L, src);
    lua_pushvalue(L, -3);
    lua_remove(L, -4);
    lua_call(L, 2, 2);
    if (!lua_isnil(L, -2)) return 1;
    lua_pop(L, 2);
    return 0;
}

static void copy_table(lua_State *L, int original, int depth, lua_Number *count, int plain)
{
    luaL_checkstack(L, 12, "copying save snapshot");
    if (depth >= 96) {
        /* Bound native recursion even for deeply nested add-on data. */
        lua_pushvalue(L, FALLBACK);
        lua_pushvalue(L, MEMO);
        lua_pushvalue(L, original);
        lua_pushboolean(L, 1);
        lua_pushboolean(L, 1);
        lua_call(L, 4, 2);
        *count += lua_tonumber(L, -1);
        lua_pop(L, 1);
        return;
    }

    int src = original;
    if (!plain && (field(L, src, ATOMIC) || field(L, src, CLASSNAME)) && field(L, src, INSTEAD)) {
        /* Match both lookups, including an __index with side effects. */
        lua_pushvalue(L, INSTEAD);
        lua_gettable(L, src);
        src = lua_gettop(L);
        luaL_checktype(L, src, LUA_TTABLE);
        lua_pushvalue(L, src);
        lua_gettable(L, MEMO);
        if (!lua_isnil(L, -1)) {
            remember(L, original, src + 1);
            lua_replace(L, src);
            return;
        }
        lua_pop(L, 1);
    }

    int filtered = 0;
    if (!lua_isnil(L, OWNERS)) {
        lua_pushvalue(L, src);
        lua_rawget(L, OWNERS);
        filtered = lua_toboolean(L, -1);
        lua_pop(L, 1);
    }
    if (plain) {
        /* Never pre-size sparse numeric keys. On Lua 5.1 the array/hash
         * split can change the length of a table with holes. */
        int array = 0, hash = 0;
        lua_pushnil(L);
        while (lua_next(L, src)) {
            if (lua_type(L, -2) == LUA_TNUMBER) {
                if (lua_tonumber(L, -2) != array + 1) {
                    array = hash = 0;
                    lua_pop(L, 2);
                    break;
                }
                ++array;
            } else ++hash;
            lua_pop(L, 1);
        }
        lua_createtable(L, array, hash);
    } else lua_newtable(L);
    int copy = lua_gettop(L);
    remember(L, src, copy);
    if (src != original && !lua_equal(L, original, src)) remember(L, original, copy);
    lua_pushnil(L);
    while (next_field(L, src, filtered)) {
        /* Just like advance(), reject order-dependent thread aliases
         * anywhere in a pruned snapshot, including unfiltered descendants. */
        if (!lua_isnil(L, REJECT) && lua_istable(L, -1) && lua_rawequal(L, -2, THREADS)) {
            lua_pushvalue(L, REJECT);
            lua_error(L);
        }
        copy_child(L, copy + 1, 0, depth, count);
        copy_child(L, copy + 2, copy + 1, depth, count);
        lua_rawset(L, copy);
        lua_pop(L, 1);
    }
    /* Plain tables cannot have a synthetic metatable or a class marker. */
    if (plain) return;
    if (lua_getmetatable(L, src)) {
        if (luaL_getmetafield(L, src, "__metatable")) {
            luaL_checktype(L, -1, LUA_TTABLE);
            lua_remove(L, -2);
        }
        lua_setmetatable(L, copy);
    }
    if (field(L, copy, ATOMIC) || field(L, copy, CLASSNAME)) ++*count;
    if (src != original) lua_replace(L, src);
}

static int save_snapshot(lua_State *L)
{
    luaL_checktype(L, ROOT, LUA_TTABLE);
    luaL_checktype(L, MEMO, LUA_TTABLE);
    luaL_checktype(L, FALLBACK, LUA_TFUNCTION);
    lua_settop(L, PLAIN);
    if (!lua_isnil(L, OWNERS)) {
        luaL_checktype(L, OWNERS, LUA_TTABLE);
        luaL_checktype(L, ADVANCE, LUA_TFUNCTION);
    }
    lua_pushliteral(L, "__ATOMIC");
    lua_pushliteral(L, "__CLASSNAME");
    lua_pushliteral(L, "__SAVEINSTEAD");
    lua_pushliteral(L, "__threads");
    lua_Number count = 0;
    copy_table(L, ROOT, 0, &count, 0);
    lua_pushnumber(L, count);
    return 2;
}

static int bind_clone(lua_State *L)
{
    for (int i = 1; i <= 4; ++i)
        if (!lua_rawequal(L, i, lua_upvalueindex(i))) return 0;
    lua_pushcfunction(L, save_snapshot);
    return 1;
}

/* Only replace a stock traversal. The browser has already unified next
 * with the iterator captured by pairs, before any application Lua runs. */
void te4_web_register_save_clone(lua_State *L)
{
    lua_getglobal(L, "next");
    lua_getglobal(L, "type");
    lua_getglobal(L, "getmetatable");
    lua_getglobal(L, "setmetatable");
    lua_pushcclosure(L, bind_clone, 4);
    lua_setfield(L, -2, "bindSaveClone");
}
