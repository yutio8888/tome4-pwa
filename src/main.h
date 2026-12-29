/*
    TE4 - T-Engine 4
    Copyright (C) 2009 - 2018 Nicolas Casalini

    This program is free software: you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation, either version 3 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program.  If not, see <http://www.gnu.org/licenses/>.

    Nicolas Casalini "DarkGod"
    darkgod@te4.org
*/
#ifndef _MAIN_H_
#define _MAIN_H_

#include <stdint.h>

#include "runner/core.h"

struct te4_renderer_legacy_state_adapter;
struct te4_renderer_legacy_shader_companion;
struct te4_renderer_legacy_fbo_companion;
struct te4_renderer_legacy_fbo_scope_resolver;
struct te4_renderer_legacy_surface_mirror;
struct te4_renderer_legacy_texture_draw_bridge;
struct te4_renderer_context;

#if defined(SELFEXE_LINUX)
#define _te4_export
#elif defined(SELFEXE_WINDOWS)
#define _te4_export __declspec(dllexport)
#elif defined(SELFEXE_MACOSX)
#define _te4_export
#else
#define _te4_export
#endif

extern int resizeWindow(int width, int height);
extern struct te4_renderer_context *renderer_current_context(void);
/* True while the active renderer context is backed by a live native OpenGL
 * context rather than a non-GL backend. */
extern bool renderer_has_native_gl(void);
extern uint64_t renderer_native_gl_context_generation(void);
extern struct te4_renderer_legacy_state_adapter *renderer_legacy_state(void);
extern struct te4_renderer_legacy_shader_companion *
	renderer_legacy_shader_companion(void);
extern struct te4_renderer_legacy_fbo_companion *
	renderer_legacy_fbo_companion(void);
extern struct te4_renderer_legacy_fbo_scope_resolver *
	renderer_legacy_fbo_scope_resolver(void);
/* Central hook used by the transitional tgl legacy draw wrapper. */
extern void renderer_compat_before_legacy_draw(void);
/* A resolved window draw replaces its native twin.  A draw into a candidate
 * legacy FBO must still be paired with the immediately following native draw
 * until the whole dynamic scope is proven authoritative. */
extern bool renderer_compat_resolved_draw_needs_native_twin(void);
/* Same policy for one atomically submitted Renderer draw whose unchanged
 * legacy fallback is a contiguous sequence of native draws. */
extern bool renderer_compat_resolved_draw_needs_native_twins(
	uint32_t native_twin_count);
extern struct te4_renderer_legacy_surface_mirror *
	renderer_legacy_surface_mirror(void);
extern struct te4_renderer_legacy_texture_draw_bridge *
	renderer_legacy_texture_draw_bridge(void);

/**
 * Will the requested do_resize call require a new window?
 */
extern bool resizeNeedsNewWindow(int w, int h, bool fullscreen, bool borderless);

/**
 * Move the window.  Handles both windowed and fullscreen window moves.
 */
void do_move(int w, int h);

/**
 * Handle a resolution change request.
 *
 * The three window modes supported are windowed, borderless windowed,
 * and fullscreen.  These three modes are mutually exclusive, with the
 * fullscreen flag taking priority over the borderless flag.
 */
extern void do_resize(int w, int h, bool fullscreen, bool borderless, float zoom);

typedef enum {
	redraw_type_normal,
	redraw_type_user_screenshot,
	redraw_type_savefile_screenshot
} redraw_type_t;

extern void redraw_now(redraw_type_t rtype);
extern redraw_type_t get_current_redraw_type(void);

extern void setupRealtime(float freq);
extern void setupDisplayTimer(int fps);
extern int docall (lua_State *L, int narg, int nret);
extern bool no_steam;
extern bool no_connectivity;
extern bool safe_mode;
extern bool fbo_active;
extern bool multitexture_active;
extern long total_keyframes;
extern bool anims_paused;
extern int frame_tick_paused_time;
extern int cur_frame_tick;
extern int g_argc;
extern char **g_argv;
extern char *override_home;
extern float screen_zoom;
extern bool forbid_idle_mode;

#ifndef TE4_ANDROID_NATIVE_ABI_VERSION
#define TE4_ANDROID_NATIVE_ABI_VERSION 1
#endif

extern const char *te4_get_active_patch_path(void);
extern bool te4_is_active_patch_mounted(void);
extern void te4_mark_overlay_mount_failed(void);
extern bool te4_is_patch_confirm_eligible(void);
extern const char *te4_get_bundled_code_pak_path(void);
extern bool te4_is_bundled_code_pak_mounted(void);
extern const char *te4_get_asset_pack_source(void);
extern void te4_set_android_foreground_fps_cap(int cap);

/* Error handling */
struct lua_err_type_s {
	char *err_msg;
	char *file;
	int line;
	char *func;
	struct lua_err_type_s *next;
};
typedef struct lua_err_type_s lua_err_type;
extern lua_err_type *last_lua_error_head, *last_lua_error_tail;
extern void del_lua_error();
extern core_boot_type *core_def;

extern void physfs_reset_dir_allowed(lua_State *L);
extern bool physfs_check_allow_path_read(lua_State *L, const char *path);
extern bool physfs_check_allow_path_write(lua_State *L, const char *path);

#ifdef STEAM_TE4
#include "steam-te4.h"
#endif

#endif
