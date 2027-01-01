/* The browser build uses local saves, no embedded webview or OpenAL. */
#include "lua.h"
#include "lauxlib.h"
#include "music.h"
#include "te4web.h"
#include <stdbool.h>
#include <string.h>
#include "main.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "luasocket/except.h"
#include <emscripten/emscripten.h>
#include <emscripten/html5.h>
#include <SDL3/SDL.h>

/* Profile code imports the LuaSocket helpers even when playing offline.
 * Provide their error-handling API, without opening network connections. */
static int offline(lua_State *L)
{
    lua_pushnil(L);
    lua_pushliteral(L, "Offline browser build");
    return 2;
}

int luaopen_socket_core(lua_State *L)
{
    static const luaL_Reg api[] = {
        {"tcp", offline}, {"udp", offline}, {NULL, NULL},
    };
    luaL_register(L, "socketcore", api);
    except_open(L);
    lua_setglobal(L, "socket");
    return 0;
}

int browsers_count;
void te4_web_load(void) {}
static int scene = -1;
static int tools_in_menu;
static char pending_panel[24];
static int desktop_width, desktop_height, resize_pending;
static double desktop_zoom;

/* DOM callbacks only publish the latest request. The game consumes it at
 * startup or between frames, never during a draw or inside an input handler. */
EMSCRIPTEN_KEEPALIVE int te4_browser_resize(int w, int h, double zoom)
{
    if (w < 1024 || h < 640 || w > 5120 || h > 5120 || w * h > 3840 * 2160 ||
        !(zoom >= 1 && zoom <= 2.75 && zoom <= w / 1024.0 && zoom <= h / 640.0)) return 0;
    if (w != desktop_width || h != desktop_height || zoom != desktop_zoom) {
        desktop_width = w;
        desktop_height = h;
        desktop_zoom = zoom;
        resize_pending = 1;
    }
    return 1;
}

static int display_size(lua_State *L)
{
    if (!desktop_width) return 0;
    resize_pending = 0;
    lua_pushinteger(L, desktop_width);
    lua_pushinteger(L, desktop_height);
    lua_pushnumber(L, desktop_zoom);
    return 3;
}

static int show_display(lua_State *L)
{
    (void)L;
    EM_ASM({ Module['onDisplayOptions']?.(); });
    return 0;
}

/* The page owns device preferences, including pending changes that take
 * effect on the next launch. Lua reads them when drawing an option row. */
static int web_setting(lua_State *L)
{
    const char *name = luaL_checkstring(L, 1);
    int write = !lua_isnoneornil(L, 2);
    int value = write ? luaL_checkint(L, 2) : 0;
    int result = EM_ASM_INT({
        return Module['webSetting'](UTF8ToString($0), $1 ? $2 : undefined) | 0;
    }, name, write, value);
    lua_pushinteger(L, result);
    return 1;
}

static int show_panel(lua_State *L)
{
    size_t len;
    const char *name = luaL_checklstring(L, 1, &len);
    if (len >= sizeof(pending_panel)) return luaL_argerror(L, 1, "Invalid browser panel");
    memcpy(pending_panel, name, len + 1);
    return 0;
}

/* Replicate the outside texels into one pixel of atlas padding. Linear
 * filtering can then sample across a tile edge without darkening it.
 * Work on the decoded surface once, before the first texture upload. */
static int pad_tile(lua_State *L)
{
    SDL_Surface *s = *(SDL_Surface **)luaL_checkudata(L, 1, "sdl{surface}");
    double x = luaL_checknumber(L, 2), y = luaL_checknumber(L, 3);
    double w = luaL_checknumber(L, 4), h = luaL_checknumber(L, 5);
    if (!s || !s->pixels || s->pitch / (int)sizeof(Uint32) < s->w ||
        (s->format != SDL_PIXELFORMAT_RGBA32 && s->format != SDL_PIXELFORMAT_BGRA32) ||
        !(x >= 0 && y >= 0 && w >= 1 && h >= 1 && x + w <= s->w && y + h <= s->h))
        return 0;
    const int left = (int)x, top = (int)y, right = left + (int)w, bottom = top + (int)h;
    const bool lock = SDL_MUSTLOCK(s);
    if (lock && !SDL_LockSurface(s)) return 0;
    const size_t pitch = s->pitch;
    Uint8 *pixels = s->pixels;
    for (int row = top; row < bottom; ++row) {
        Uint32 *p = (Uint32 *)(pixels + row * pitch);
        if (left > 0) p[left - 1] = p[left];
        if (right < s->w) p[right] = p[right - 1];
    }
    /* Copy the extended rows last to include all four corners. */
    const int start = left - (left > 0);
    const size_t bytes = (right + (right < s->w) - start) * sizeof(Uint32);
    pixels += start * sizeof(Uint32);
    if (top > 0) SDL_memcpy(pixels + (top - 1) * pitch, pixels + top * pitch, bytes);
    if (bottom < s->h) SDL_memcpy(pixels + bottom * pitch, pixels + (bottom - 1) * pitch, bytes);
    if (lock) SDL_UnlockSurface(s);
    return 0;
}

static int text_focus(lua_State *L)
{
    /* The identity is compared only during the life of this Lua state.
     * A late blur from one field must not hide the next field's IME. */
    EM_ASM({ Module['onTextFocus']?.($0, $1); }, lua_topointer(L, 1), lua_toboolean(L, 2));
    return 0;
}

static int play_effect(lua_State *L)
{
    EM_ASM({
        if (Module['onEffect'])
            Module['onEffect'](UTF8ToString($0), $1, $2, $3, $4, $5, $6, $7 ? UTF8ToString($7) : undefined);
    }, lua_tostring(L, 1), lua_tonumber(L, 2), lua_tonumber(L, 3),
       lua_tonumber(L, 4), lua_tonumber(L, 5), lua_tointeger(L, 6), lua_tointeger(L, 7),
       lua_tostring(L, 8));
    return 0;
}

static int set_music(lua_State *L)
{
    EM_ASM({ Module['onMusic']?.(UTF8ToString($0)); }, luaL_checkstring(L, 1));
    return 0;
}

static int show_tools(lua_State *L)
{
    (void)L;
    EM_ASM({ Module['onTools']?.(); });
    return 0;
}

static int loaded_addons(lua_State *L)
{
    EM_ASM({
        Module['onAddons']?.(UTF8ToString($0), UTF8ToString($1));
    }, luaL_checkstring(L, 1), luaL_checkstring(L, 2));
    return 0;
}

static int set_scene(lua_State *L)
{
    static int waiting;
    int next = lua_toboolean(L, 1) ? 0 : lua_toboolean(L, 2) ? 2 : 1;
    int in_menu = lua_toboolean(L, 3);
    /* SDL installs a beforeunload handler when it creates the window.
     * It sends TERMINATING even when the user cancels navigation. By the
     * first scene the window exists; leave confirmation to the page and
     * only exit the game on its own quit action. */
    if (scene < 0) emscripten_set_beforeunload_callback(NULL, NULL);
    if (scene != next || tools_in_menu != in_menu) {
        scene = next;
        tools_in_menu = in_menu;
        EM_ASM({ Module['onScene']?.($0, $1); }, scene, tools_in_menu);
    }
    /* Closing a Lua dialog can return to the boot menu or uncover a live
     * character. Publish that distinction before opening a page dialog. */
    if (pending_panel[0]) {
        EM_ASM({ Module['onWebPanel'](UTF8ToString($0)); }, pending_panel);
        pending_panel[0] = 0;
    }
    /* A UI-only zoom can be waiting behind a dialog even when the canvas
     * dimensions are already correct. Notify the page only at transitions. */
    int pending = resize_pending || lua_toboolean(L, 4);
    if (waiting != pending) {
        waiting = pending;
        EM_ASM({ Module['onDisplayPending']?.($0); }, waiting);
    }
    return resize_pending ? display_size(L) : 0;
}

/* Keep a single save path. The web toolbar sends the same input as Ctrl+S
 * and never re-enters the Lua VM from a DOM callback. */
EMSCRIPTEN_KEEPALIVE int te4_browser_save(void)
{
    if (scene != 2) return 0;
    SDL_Event e = {0};
    e.type = SDL_EVENT_KEY_DOWN;
    e.key.down = true;
    e.key.key = SDLK_S;
    e.key.scancode = SDL_SCANCODE_S;
    e.key.mod = SDL_KMOD_CTRL;
    if (!SDL_PushEvent(&e)) return 0;
    e.type = SDL_EVENT_KEY_UP;
    e.key.down = false;
    return SDL_PushEvent(&e);
}

/* Lua 5.1's debug.getupvalue hides C upvalues. Match the original pair of
 * functions by identity, never by the result of calling a mod's iterator. */
static int is_builtin_pairs(lua_State *L)
{
    lua_pushboolean(L, lua_rawequal(L, 1, lua_upvalueindex(1)) &&
                       lua_rawequal(L, 2, lua_upvalueindex(2)) &&
                       (lua_gettop(L) < 3 || lua_rawequal(L, 3, lua_upvalueindex(3))));
    return 1;
}

/* Entity resolution only inspects table values. Skip scalar properties
 * inside the VM, stopping at the same key as the Lua pairs loop. Never
 * read attributes or invoke resolvers here: those can change the table. */
static int next_table_value(lua_State *L)
{
    luaL_checktype(L, 1, LUA_TTABLE);
    lua_settop(L, 2);
    while (lua_next(L, 1)) {
        if (lua_istable(L, -1)) return 2;
        lua_pop(L, 1);
    }
    return 0;
}

/* Only accept the original recursive method, following raw table links.
 * Never call an add-on's __index while deciding whether to take a shortcut. */
static int stock_resolver(lua_State *L)
{
    lua_pushvalue(L, 1);
    for (int i = 0; i < 8; ++i) {
        lua_pushliteral(L, "resolve");
        lua_rawget(L, -2);
        if (!lua_isnil(L, -1)) return lua_rawequal(L, -1, 2);
        lua_pop(L, 1);
        if (!lua_getmetatable(L, -1)) return 0;
        lua_pushliteral(L, "__index");
        lua_rawget(L, -2);
        if (!lua_istable(L, -1)) return 0;
    }
    return 0;
}

/* A terrain prototype usually has only a few static property tables.
 * Check the live values on every call. Reject metatables, resolvers and
 * numeric groups (which use floor/sort), and bound even cyclic graphs. */
static int static_properties(lua_State *L, int table, int depth, int *left)
{
    lua_pushnil(L);
    while (lua_next(L, table)) {
        if (!*left) return 0;
        --*left;
        if (lua_istable(L, -1)) {
            if (!depth || lua_type(L, -2) == LUA_TNUMBER || lua_getmetatable(L, -1)) return 0;
            lua_pushvalue(L, 3);
            lua_rawget(L, -2);
            if (lua_toboolean(L, -1)) return 0;
            lua_pop(L, 1);
            if (!static_properties(L, lua_gettop(L), depth - 1, left)) return 0;
        }
        lua_pop(L, 1);
    }
    return 1;
}

static int has_static_properties(lua_State *L)
{
    luaL_checktype(L, 1, LUA_TTABLE);
    luaL_checktype(L, 2, LUA_TFUNCTION);
    lua_settop(L, 2);
    luaL_checkstack(L, 24, "checking entity properties");
    int stock = stock_resolver(L);
    lua_settop(L, 2);
    lua_pushliteral(L, "__resolver");
    int left = 128;
    int ok = stock && static_properties(L, 1, 4, &left);
    lua_pushboolean(L, ok);
    return 1;
}

static void register_builtin_pairs(lua_State *L)
{
    /* Before any Lua scripts run, stock 5.1 has two different closures for
     * luaB_next. Publish the one captured by pairs, like LuaJIT. This leaves
     * pairs independent of subsequent replacements of the global next. */
    int browser = lua_gettop(L);
    lua_getglobal(L, "pairs");
    lua_getglobal(L, "next");
    if (lua_iscfunction(L, -2) && lua_iscfunction(L, -1) &&
        lua_getupvalue(L, -2, 1) && lua_tocfunction(L, -1) == lua_tocfunction(L, -2)) {
        lua_remove(L, -2);
        lua_pushvalue(L, -1);
        lua_setglobal(L, "next");
        lua_getglobal(L, "type");
        lua_pushcclosure(L, is_builtin_pairs, 3);
        lua_setfield(L, browser, "isBuiltinPairs");
        lua_pushcfunction(L, next_table_value);
        lua_setfield(L, browser, "nextTableValue");
        lua_pushcfunction(L, has_static_properties);
        lua_setfield(L, browser, "hasStaticProperties");
    }
    lua_settop(L, browser);
}

/* A procedural layer has no source texture. Write straight RGBA into a
 * unit-sized logical target, then blend exactly once at map resolution. */
static int draw_shader_layer(lua_State *L)
{
    static const float corners[] = {0,0, 0,1, 1,1, 1,0};
    static const float white[] = {1,1,1,1, 1,1,1,1, 1,1,1,1, 1,1,1,1};
    static const uint16_t indices[] = {0,1,2, 0,2,3};
    const te4_renderer_legacy_triangle_batch_desc layer = {
        .positions = corners, .colors = white, .uvs = corners, .vertex_count = 4,
        .indices = indices, .index_count = 6, .blend_mode = TE4_RENDERER_BLEND_REPLACE,
        .require_custom_shader = TE4_RENDERER_TRUE
    };
    te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
    te4_renderer_legacy_state_snapshot saved;
    if (te4_renderer_legacy_state_snapshot_current(state, &saved) != TE4_RENDERER_OK ||
        te4_renderer_legacy_state_set_blend_mode(state, layer.blend_mode) != TE4_RENDERER_OK) {
        lua_pushboolean(L, 0);
        return 1;
    }
    te4_renderer_error error = {0};
    te4_renderer_legacy_draw_result result =
        te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
            renderer_legacy_texture_draw_bridge(), &layer, &error);
    te4_renderer_legacy_state_set_blend_mode(state, saved.blend_mode);
    lua_pushboolean(L, result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED);
    return 1;
}

void te4_web_register_save_clone(lua_State *L);
int te4_web_string_wrap_position(lua_State *L);

void te4_web_init(lua_State *L)
{
    static const luaL_Reg browser[] = {
        {"setScene", set_scene}, {"textFocus", text_focus},
        {"stringWrapPosition", te4_web_string_wrap_position},
        {"webSetting", web_setting}, {"showPanel", show_panel},
        {"displaySize", display_size}, {"showDisplayOptions", show_display},
        {"drawShaderLayer", draw_shader_layer},
        {"padTile", pad_tile},
        {"playEffect", play_effect}, {"setMusic", set_music}, {"showTools", show_tools},
        {"loadedAddons", loaded_addons}, {NULL, NULL}
    };
    scene = -1;
    pending_panel[0] = 0;
    luaL_register(L, "core.browser", browser);
    register_builtin_pairs(L);
    te4_web_register_save_clone(L);
    lua_pushboolean(L, EM_ASM_INT({ return Module['touch'] ? 1 : 0; }));
    lua_setfield(L, -2, "touch");
    lua_pushinteger(L, EM_ASM_INT({ return Module['touchWidth']; }));
    lua_setfield(L, -2, "touchWidth");
    lua_pushnumber(L, EM_ASM_DOUBLE({ return Module['touchScale']; }));
    lua_setfield(L, -2, "touchScale");
    lua_pushinteger(L, EM_ASM_INT({ return Module['shaderQuality'] | 0; }));
    lua_setfield(L, -2, "shaderQuality");
    lua_pushinteger(L, EM_ASM_INT({ return Module['shaderWeather'] | 0; }));
    lua_setfield(L, -2, "shaderWeather");
    lua_pushinteger(L, EM_ASM_INT({ return Module['shaderGamma'] | 0; }));
    lua_setfield(L, -2, "shaderGamma");
    lua_pop(L, 1);
}
void te4_web_update(lua_State *L) { (void)L; }
void te4_web_terminate(void) { EM_ASM({ Module['onTextFocus']?.(0, 0); }); }
void te4_web_renderer_context_will_destroy(struct te4_renderer_context *ctx) { (void)ctx; }

int init_openal(void) { return 0; }
void deinit_openal(void) {}
void pause_openal(void) {}
void resume_openal(void) {}
void openal_service_pending_resume(void) {}
int openal_is_background_paused(void) { return 0; }

static int silent(lua_State *L)
{
    (void)L;
    return 0;
}

int luaopen_sound(lua_State *L)
{
    static const luaL_Reg api[] = {
        {"enable", silent},
        {"load", silent},
        {NULL, NULL},
    };
    luaL_openlib(L, "core.sound", api, 0);
    lua_pushboolean(L, 1);
    lua_setfield(L, -2, "unavailable");
    lua_pop(L, 1);
    return 0;
}
