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
#include "display.h"
#include "keyframe_clock.h"
#ifndef _WIN32
#include <sys/stat.h>
#endif
#ifdef __ANDROID__
#include <SDL3/SDL_main.h>
#include <android/asset_manager.h>
#include <android/asset_manager_jni.h>
#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>
#include "platform/android_apk_pak.h"

#define TE4_ANDROID_LOG_MAX_BYTES (512u * 1024u)

static pthread_mutex_t te4_android_log_file_mutex = PTHREAD_MUTEX_INITIALIZER;
static int te4_android_log_fd = -1;
static size_t te4_android_log_bytes = 0u;
static char te4_android_log_path[PATH_MAX];
static char te4_android_log_prev_path[PATH_MAX];

static size_t te4_android_log_write_all(int fd, const char *buf, size_t len)
{
	size_t off = 0u;
	while (off < len) {
		ssize_t w = write(fd, buf + off, len - off);
		if (w < 0) {
			if (errno == EINTR) continue;
			break;
		}
		if (w == 0) break;
		off += (size_t)w;
	}
	return off;
}

static void te4_android_log_open_locked(int rotate_existing)
{
	struct stat st;
	int open_flags = O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC;

	if (te4_android_log_fd >= 0) {
		close(te4_android_log_fd);
		te4_android_log_fd = -1;
	}
	if (rotate_existing && te4_android_log_path[0] != '\0' && te4_android_log_prev_path[0] != '\0') {
		if (rename(te4_android_log_path, te4_android_log_prev_path) == 0 || errno == ENOENT) {
			open_flags = O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC;
		}
	}
	te4_android_log_bytes = 0u;
	if (te4_android_log_path[0] != '\0') {
		te4_android_log_fd = open(te4_android_log_path, open_flags, 0600);
		if (te4_android_log_fd >= 0 && (open_flags & O_APPEND) != 0) {
			if (fstat(te4_android_log_fd, &st) == 0 && st.st_size > 0) {
				te4_android_log_bytes = (size_t)st.st_size;
			}
		}
	}
}

static void te4_android_log_file_init(void)
{
	const char *dir = SDL_GetAndroidInternalStoragePath();
	int n1, n2;

	if (!dir || !dir[0]) return;
	pthread_mutex_lock(&te4_android_log_file_mutex);
	if (te4_android_log_path[0] == '\0') {
		n1 = snprintf(te4_android_log_path, sizeof(te4_android_log_path), "%s/te4_log.txt", dir);
		n2 = snprintf(te4_android_log_prev_path, sizeof(te4_android_log_prev_path), "%s/te4_log.prev.txt", dir);
		if (n1 > 0 && (size_t)n1 < sizeof(te4_android_log_path) &&
				n2 > 0 && (size_t)n2 < sizeof(te4_android_log_prev_path)) {
			/* Startup rotation is owned by Java TE4Activity.onCreate() before
			 * crash inspection and SDL thread startup; open in append mode here. */
			te4_android_log_open_locked(0);
		} else {
			te4_android_log_path[0] = '\0';
			te4_android_log_prev_path[0] = '\0';
		}
	}
	pthread_mutex_unlock(&te4_android_log_file_mutex);
}

static void te4_android_log_file_append(int priority, const char *text, size_t len)
{
	char out[1024 + 8];
	const char *prefix = (priority >= ANDROID_LOG_ERROR) ? "[E] " : "[I] ";
	size_t copy_len = len;
	size_t total_len;

	if (len == 0u) return;
	if (copy_len > 1024u) copy_len = 1024u;
	memcpy(out, prefix, 4u);
	memcpy(out + 4u, text, copy_len);
	out[4u + copy_len] = '\n';
	total_len = 4u + copy_len + 1u;

	pthread_mutex_lock(&te4_android_log_file_mutex);
	if (te4_android_log_fd >= 0) {
		if (te4_android_log_bytes > 0u && te4_android_log_bytes + total_len > TE4_ANDROID_LOG_MAX_BYTES) {
			te4_android_log_open_locked(1);
		}
		if (te4_android_log_fd >= 0) {
			te4_android_log_bytes += te4_android_log_write_all(te4_android_log_fd, out, total_len);
		}
	}
	pthread_mutex_unlock(&te4_android_log_file_mutex);
}

typedef struct te4_android_log_pipe {
	int read_fd;
	int priority;
} te4_android_log_pipe;

static size_t te4_android_utf8_safe_prefix(const char *s, size_t len)
{
	size_t i = len;
	unsigned char lead;
	size_t expected;

	if (len == 0u || ((unsigned char)s[len - 1u] & 0x80u) == 0u) return len;
	while (i > 0u && (len - i) < 3u &&
			((unsigned char)s[i - 1u] & 0xC0u) == 0x80u) {
		--i;
	}
	if (i == 0u) return len;
	lead = (unsigned char)s[i - 1u];
	if ((lead & 0xE0u) == 0xC0u) expected = 2u;
	else if ((lead & 0xF0u) == 0xE0u) expected = 3u;
	else if ((lead & 0xF8u) == 0xF0u) expected = 4u;
	else return len;
	if (len - (i - 1u) < expected) return i - 1u;
	return len;
}

static void te4_android_log_flush(int priority, char *line, size_t *len, int split_utf8)
{
	size_t emit = *len;
	char saved;

	if (emit == 0u) return;
	if (split_utf8) {
		size_t safe = te4_android_utf8_safe_prefix(line, emit);
		if (safe > 0u) emit = safe;
	}
	if (emit < *len) {
		saved = line[emit];
		line[emit] = '\0';
		__android_log_write(priority, "TE4", line);
		te4_android_log_file_append(priority, line, emit);
		line[emit] = saved;
		memmove(line, line + emit, *len - emit);
		*len -= emit;
	} else {
		line[emit] = '\0';
		__android_log_write(priority, "TE4", line);
		te4_android_log_file_append(priority, line, emit);
		*len = 0u;
	}
}

static void *te4_android_log_thread(void *arg)
{
	te4_android_log_pipe *cfg = (te4_android_log_pipe *)arg;
	char chunk[1024];
	char line[1024];
	size_t line_len = 0u;
	ssize_t n;

	for (;;) {
		ssize_t i;
		n = read(cfg->read_fd, chunk, sizeof(chunk));
		if (n < 0) {
			if (errno == EINTR) continue;
			break;
		}
		if (n == 0) break;
		for (i = 0; i < n; ++i) {
			char c = chunk[i];
			if (c == '\0') c = ' ';
			if (c == '\n') {
				te4_android_log_flush(cfg->priority, line, &line_len, 0);
			} else {
				line[line_len++] = c;
				if (line_len == sizeof(line) - 1u) {
					te4_android_log_flush(cfg->priority, line, &line_len, 1);
				}
			}
		}
	}
	te4_android_log_flush(cfg->priority, line, &line_len, 0);
	close(cfg->read_fd);
	free(cfg);
	return NULL;
}

static int te4_android_redirect_fd(int target_fd, int priority)
{
	int pfd[2];
	te4_android_log_pipe *cfg;
	pthread_t tid;

	if (pipe(pfd) != 0) return 0;
	cfg = (te4_android_log_pipe *)malloc(sizeof(*cfg));
	if (!cfg) {
		close(pfd[0]);
		close(pfd[1]);
		return 0;
	}
	cfg->read_fd = pfd[0];
	cfg->priority = priority;
	/* Start the reader thread before dup2() so pthread_create() failure never
	 * leaves stdout/stderr pointing at a pipe with no reader. */
	if (pthread_create(&tid, NULL, te4_android_log_thread, cfg) != 0) {
		close(pfd[0]);
		close(pfd[1]);
		free(cfg);
		return 0;
	}
	pthread_detach(tid);
	if (dup2(pfd[1], target_fd) < 0) {
		close(pfd[1]);
		return 0;
	}
	close(pfd[1]);
	return 1;
}

static void start_android_logcat_redirect(void)
{
	static int stdout_ok = 0;
	static int stderr_ok = 0;
	te4_android_log_file_init();
	if (!stdout_ok) {
		setvbuf(stdout, NULL, _IOLBF, 0);
		stdout_ok = te4_android_redirect_fd(STDOUT_FILENO, ANDROID_LOG_INFO);
	}
	if (!stderr_ok) {
		setvbuf(stderr, NULL, _IONBF, 0);
		stderr_ok = te4_android_redirect_fd(STDERR_FILENO, ANDROID_LOG_ERROR);
	}
}
#endif
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <limits.h>
#include <time.h>
#include <math.h>
#include <string.h>
#include <sys/time.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "lua_runtime.h"
#include "luasocket.h"
#include "luasocket/mime.h"
#include "SFMT.h"

#include "types.h"
#include "script.h"
#include "physfs.h"
#include "physfsrwops.h"
#include "core_lua.h"
#include "wfc/lua_wfc_external.h"
#include "getself.h"
#include "music.h"
#include "serial.h"
#include "profile.h"
#include "main.h"
#include "te4web.h"
#include "lua_externs.h"
#include "runner/core.h"
#include "renderer/renderer.h"
#include "renderer/renderer_backend.h"
#include "renderer/texture.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/backend/opengl/opengl_backend.h"
#include "renderer/backend/sdl_gpu/sdl_gpu_backend.h"
#ifdef __EMSCRIPTEN__
#include <emscripten/emscripten.h>
#include "webgl2_backend.h"
#endif
#ifdef SELFEXE_WINDOWS
#include <windows.h>
#endif

#define WIDTH 800
#define HEIGHT 600
#define DEFAULT_IDLE_FPS (2)
#define WINDOW_ICON_PATH ("/engines/default/data/gfx/te4-icon.png")
#define JOY_DEADZONE 0.21
/*
#ifdef SELFEXE_WINDOWS
// Force nvidia optimus and amd equivalent to use the real GPU instead of the intel crappy one
__declspec( dllexport ) DWORD NvOptimusEnablement                = 0x00000001;
__declspec( dllexport ) int AmdPowerXpressRequestHighPerformance = 1;
#endif
*/

int start_xpos = -1, start_ypos = -1;
bool ignore_window_change_pos = FALSE;
char *override_home = NULL;
int g_argc = 0;
char **g_argv;
float screen_zoom = 1;
SDL_Window *window = NULL;
SDL_Surface *windowIconSurface = NULL;
SDL_GLContext maincontext; /* Our opengl context handle */
static uint64_t renderer_gl_context_generation = 0;
SDL_Joystick* gamepad = NULL;
bool is_fullscreen = FALSE;
bool is_borderless = FALSE;
static lua_State *L = NULL;
int nb_cpus;
bool no_debug = FALSE;
bool safe_mode = FALSE;
int current_mousehandler = LUA_NOREF;
int current_keyhandler = LUA_NOREF;
int current_game = LUA_NOREF;
core_boot_type *core_def = NULL;
bool exit_engine = FALSE;
bool no_sound = FALSE;
bool no_steam = FALSE;
static SDL_AtomicInt app_is_active = { 1 };
static SDL_AtomicInt renderer_app_backgrounded = { 0 };
static SDL_AtomicInt app_low_memory_pending = { 0 };
#ifdef __ANDROID__
static SDL_AtomicInt app_background_pending = { 0 };
#endif
static SDL_AtomicInt app_terminating_pending = { 0 };
static SDL_AtomicInt app_lifecycle_dirty = { 0 };
static bool app_was_backgrounded = FALSE;
bool tickPaused = FALSE;
bool anims_paused = FALSE;
int mouse_cursor_ox, mouse_cursor_oy;
int mouse_drag_w = 32, mouse_drag_h = 32;
int mouse_drag_tex = 0, mouse_drag_tex_ref = LUA_NOREF;
int mousex = 0, mousey = 0;
float gamma_correction = 1;
int cur_frame_tick = 0;
int frame_tick_paused_time = 0;
/* The currently requested fps for the program */
int requested_fps = 30;
/* The requested fps for when the program is idle (i.e., doesn't have focus) */
int requested_fps_idle = DEFAULT_IDLE_FPS;
/* The currently "saved" fps, used for idle transitions. */
int requested_fps_idle_saved = 0;
bool forbid_idle_mode = FALSE;
bool no_connectivity = FALSE;

static te4_renderer_context *renderer_context = NULL;
static bool renderer_active_backend_has_native_gl = FALSE;
static te4_renderer_legacy_state_adapter *renderer_state_adapter = NULL;
static te4_renderer_legacy_shader_companion *renderer_shader_companion =
	NULL;
static te4_renderer_legacy_fbo_companion *renderer_fbo_companion = NULL;
static te4_renderer_legacy_fbo_scope_resolver *renderer_fbo_scope = NULL;
static te4_renderer_legacy_surface_mirror *renderer_surface_mirror = NULL;
static te4_renderer_legacy_texture_draw_bridge *
	renderer_texture_draw_bridge = NULL;
static uint64_t renderer_frame_sequence = 0;
typedef enum te4_requested_renderer_backend {
	TE4_REQUESTED_BACKEND_OPENGL = 0,
	TE4_REQUESTED_BACKEND_SDL_GPU = 1,
	TE4_REQUESTED_BACKEND_AUTO = 2,
#ifdef __EMSCRIPTEN__
	TE4_REQUESTED_BACKEND_WEBGL2,
#endif
} te4_requested_renderer_backend;
static te4_requested_renderer_backend requested_renderer_backend =
#ifdef __EMSCRIPTEN__
	TE4_REQUESTED_BACKEND_WEBGL2;
#elif TE4_RENDERER_HAS_NATIVE_GL
	TE4_REQUESTED_BACKEND_OPENGL;
#else
	TE4_REQUESTED_BACKEND_SDL_GPU;
#endif
static bool renderer_backend_probe = FALSE;
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
static bool renderer_lua_facade_selftest = FALSE;
extern int te4_renderer_run_lua_facade_selftest(lua_State *state,
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion *fbo_companion,
	te4_renderer_legacy_surface_mirror *surface_mirror,
	int window_height);
extern int te4_renderer_run_non_gl_keep_current_selftest(lua_State *state,
	te4_renderer_context *context);
extern int te4_renderer_run_non_gl_fbo_selftest(lua_State *state,
	te4_renderer_context *context);
extern int te4_renderer_run_non_gl_shader_selftest(lua_State *state,
	te4_renderer_context *context);
extern int te4_renderer_run_non_gl_map_selftest(lua_State *state,
	te4_renderer_context *context);
extern int te4_renderer_run_non_gl_misc_selftest(lua_State *state,
	te4_renderer_context *context);
extern int te4_renderer_run_non_gl_defer_flush_selftest(lua_State *state,
	te4_renderer_context *context);
#endif
#ifdef TE4_RENDERER_CAPTURE_RUNNER
static int renderer_capture_exit_code = 0;
extern int te4_renderer_capture_configure(int argc, char **argv);
extern int te4_renderer_capture_enabled(void);
extern int te4_renderer_capture_completed(void);
extern int te4_renderer_capture_random_seed(uint32_t *out_seed);
extern int te4_renderer_capture_fixed_window_extent(int *out_width,
	int *out_height);
extern int te4_renderer_capture_prepare_normal_redraw(lua_State *state,
	int current_game_reference);
extern int te4_renderer_capture_advance_fixed_timing(int animations_paused,
	int *out_keyframes, int *out_frame_millis);
extern int te4_renderer_capture_after_redraw(lua_State *state,
	int current_game_reference,
	te4_renderer_context *context,
	SDL_Window *capture_window,
	int engine_width,
	int engine_height,
	float zoom,
	long *keyframes);
#endif

bool desktop_gamma_set = FALSE;
float desktop_gamma = 1.0;

SDL_TimerID display_timer_id = 0;
SDL_TimerID realtime_timer_id = 0;
static Uint64 display_timer_period_ns = 0;
static Uint64 display_timer_next_deadline_ns = 0;
#ifdef __EMSCRIPTEN__
static bool emscripten_redraw_enabled = FALSE;
static Uint64 emscripten_redraw_next_ns = 0;
#endif
#ifdef __ANDROID__
static SDL_AtomicInt android_fg_fps_cap = { 0 };
static Uint64 android_last_user_input_ns = 0;
static int android_fg_active_cap = 0;
#endif

/* OpenGL capabilities */
GLint max_texture_size = 1024;
extern bool shaders_active;
extern int gl_tex_white;
bool fbo_active;
bool multitexture_active;

/* Error handling */
lua_err_type *last_lua_error_head = NULL, *last_lua_error_tail = NULL;

/*
 * Locks for thread safety with respect to the rendering and realtime timers.
 * The locks are used to control access to each timer's respective id and flag.
 */
SDL_Mutex *renderingLock;
SDL_Mutex *realtimeLock;
SDL_AtomicInt redraw_pending;
int realtime_pending = 0;
/* High bit (INT_MIN) = STOPPED; low 31 bits = active redraw_timer() count. */
static SDL_AtomicInt display_timer_admit = { INT_MIN };

/*
 * Used to clean up a lock and its corresponding timer/flag.
 *
 * @param lock
 *  The lock which is used by the timer and its event handler.
 *
 * @param timer
 *  The id of the timer to clean up.
 *
 * @param timerFlag
 *  The flag variable that timer and its events use.
 *
 */
static void cleanupTimerLock(SDL_Mutex *lock, SDL_TimerID *timer, int *timerFlag);

/*
 * Handles transitions to and from idle mode.
 *
 * A transition is only performed if the game already has a running render timer
 *  and there is an actual idle->normal or normal->idle transition.
 *
 * @param goIdle
 *  Return to normal game rendering speed if zero, go idle otherwise.
 */
static void handleIdleTransition(int goIdle);

static void report_renderer_error(const char *operation,
	te4_renderer_status status, const te4_renderer_error *error)
{
	fprintf(stderr, "[RENDERER] %s failed (%s): %s\n", operation,
		te4_renderer_status_name(status),
		error && error->message[0] ? error->message : "no diagnostic");
}

static const char *requested_renderer_backend_name(
	te4_requested_renderer_backend mode)
{
	switch (mode) {
	case TE4_REQUESTED_BACKEND_OPENGL:
		return "opengl";
	case TE4_REQUESTED_BACKEND_SDL_GPU:
		return "sdl_gpu";
	case TE4_REQUESTED_BACKEND_AUTO:
		return "auto";
#ifdef __EMSCRIPTEN__
	case TE4_REQUESTED_BACKEND_WEBGL2:
		return "webgl2";
#endif
	default:
		return "unknown";
	}
}

static bool parse_renderer_backend(const char *value,
	te4_requested_renderer_backend *out_mode)
{
	if (!value || !out_mode)
		return FALSE;
#ifdef __EMSCRIPTEN__
	if (!strcmp(value, "webgl2")) {
		*out_mode = TE4_REQUESTED_BACKEND_WEBGL2;
		return TRUE;
	}
#endif
	if (!strcmp(value, "opengl")) {
		*out_mode = TE4_REQUESTED_BACKEND_OPENGL;
		return TRUE;
	}
	if (!strcmp(value, "sdl_gpu")) {
		*out_mode = TE4_REQUESTED_BACKEND_SDL_GPU;
		return TRUE;
	}
	if (!strcmp(value, "auto")) {
		*out_mode = TE4_REQUESTED_BACKEND_AUTO;
		return TRUE;
	}
	return FALSE;
}

static bool parse_cli_int(const char *flag, const char *value, int *out_val)
{
	char *endptr = NULL;
	long parsed;
	if (!value || value[0] == '\0' || !strncmp(value, "--", 2)) {
		fprintf(stderr, "[CLI] invalid integer for %s: '%s'\n",
			flag, value ? value : "(null)");
		return FALSE;
	}
	errno = 0;
	parsed = strtol(value, &endptr, 10);
	if (errno == ERANGE || endptr == value || *endptr != '\0' ||
		parsed < INT_MIN || parsed > INT_MAX) {
		fprintf(stderr, "[CLI] invalid integer for %s: '%s'\n", flag, value);
		return FALSE;
	}
	*out_val = (int)parsed;
	return TRUE;
}

static const char *backend_info_field(const char *value)
{
	return (value && value[0]) ? value : "unknown";
}

static void log_renderer_backend_info_fields(const char *label,
	const char *backend_name, const te4_renderer_backend_info *info)
{
	if (info) {
		printf("[RENDERER] %s: %s (api=%s %s, vendor=%s, device=%s, driver=%s)\n",
			label,
			backend_info_field(backend_name),
			backend_info_field(info->api),
			backend_info_field(info->api_version),
			backend_info_field(info->vendor),
			backend_info_field(info->device),
			backend_info_field(info->driver));
	} else {
		printf("[RENDERER] %s: %s\n", label,
			backend_info_field(backend_name));
	}
	fflush(stdout);
}

static void log_renderer_backend_info(const char *label,
	const te4_renderer_context *context)
{
	const char *name = te4_renderer_context_backend_name(context);
	te4_renderer_backend_info info;
	te4_renderer_error error;
	memset(&info, 0, sizeof(info));
	memset(&error, 0, sizeof(error));
	if (te4_renderer_context_query_backend_info(context, &info, &error) ==
			TE4_RENDERER_OK) {
		log_renderer_backend_info_fields(label, name, &info);
	} else {
		log_renderer_backend_info_fields(label, name, NULL);
	}
}

#ifndef __EMSCRIPTEN__
static bool probe_sdl_gpu_backend(te4_renderer_backend_info *out_info,
	te4_renderer_status *out_status, te4_renderer_error *out_error)
{
	SDL_Window *probe_window = SDL_CreateWindow("TE4 SDL_GPU Probe",
		64, 64, SDL_WINDOW_HIDDEN);
	te4_renderer_context_desc desc = { "sdl-gpu-probe" };
	te4_renderer_backend_desc backend;
	te4_renderer_context *ctx = NULL;
	te4_renderer_error local_error;
	te4_renderer_status status;

	memset(&local_error, 0, sizeof(local_error));
	if (!probe_window) {
		if (out_status)
			*out_status = TE4_RENDERER_BACKEND_FAILURE;
		if (out_error) {
			memset(out_error, 0, sizeof(*out_error));
			snprintf(out_error->message, sizeof(out_error->message),
				"SDL_CreateWindow failed: %s", SDL_GetError());
		}
		return FALSE;
	}

	backend = te4_renderer_sdl_gpu_backend_desc(probe_window);
	status = te4_renderer_context_create_for_backend(&desc, &backend,
		&ctx, &local_error);
	if (status != TE4_RENDERER_OK) {
		if (out_status)
			*out_status = status;
		if (out_error)
			*out_error = local_error;
		SDL_DestroyWindow(probe_window);
		return FALSE;
	}

	if (out_info) {
		te4_renderer_error info_error;
		memset(out_info, 0, sizeof(*out_info));
		memset(&info_error, 0, sizeof(info_error));
		(void)te4_renderer_context_query_backend_info(ctx, out_info,
			&info_error);
	}
	if (out_status)
		*out_status = TE4_RENDERER_OK;
	if (out_error)
		memset(out_error, 0, sizeof(*out_error));

	te4_renderer_context_destroy(ctx);
	SDL_DestroyWindow(probe_window);
	return TRUE;
}
#endif

static int te4_map_sdl_scancode_to_lua(SDL_Scancode scancode)
{
	/* Closed bijection on [258, 286] remapping SDL3's renumbered media and AC
	 * scancodes to legacy SDL2/Key.lua values so every SDL scancode in
	 * [0, SDL_SCANCODE_COUNT) maps injectively without collisions. */
	switch ((int)scancode) {
	case SDL_SCANCODE_MEDIA_NEXT_TRACK:     return 258; /* Key._AUDIONEXT */
	case SDL_SCANCODE_MEDIA_PREVIOUS_TRACK: return 259; /* Key._AUDIOPREV */
	case SDL_SCANCODE_MEDIA_STOP:           return 260; /* Key._AUDIOSTOP */
	case SDL_SCANCODE_MEDIA_PLAY:           return 261; /* Key._AUDIOPLAY */
	case SDL_SCANCODE_MEDIA_SELECT:         return 263; /* Key._MEDIASELECT */
	case SDL_SCANCODE_AC_SEARCH:            return 268; /* Key._AC_SEARCH */
	case SDL_SCANCODE_AC_HOME:              return 269; /* Key._AC_HOME */
	case SDL_SCANCODE_AC_BACK:              return 270; /* Key._AC_BACK */
	case SDL_SCANCODE_AC_FORWARD:           return 271; /* Key._AC_FORWARD */
	case SDL_SCANCODE_AC_STOP:              return 272; /* Key._AC_STOP */
	case SDL_SCANCODE_AC_REFRESH:           return 273; /* Key._AC_REFRESH */
	case SDL_SCANCODE_AC_BOOKMARKS:         return 274; /* Key._AC_BOOKMARKS */
	case SDL_SCANCODE_MEDIA_EJECT:          return 281; /* Key._EJECT */
	case SDL_SCANCODE_SLEEP:                return 282; /* Key._SLEEP */
	/* Displaced SDL3-only codes parked into the 7 freed slots in [258, 286]. */
	case SDL_SCANCODE_MEDIA_PLAY_PAUSE:     return 262;
	case SDL_SCANCODE_AC_NEW:               return 267;
	case SDL_SCANCODE_AC_OPEN:              return 280;
	case SDL_SCANCODE_WAKE:                 return 283;
	case SDL_SCANCODE_CHANNEL_INCREMENT:    return 284;
	case SDL_SCANCODE_CHANNEL_DECREMENT:    return 285;
	case SDL_SCANCODE_MEDIA_PAUSE:          return 286;
	default:                                return (int)scancode;
	}
}

static bool run_sdl_gpu_probe_smoke(void);
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
static bool run_app_lifecycle_timer_selftest(void);
#endif

static int run_renderer_backend_probe(void)
{
#if TE4_RENDERER_HAS_NATIVE_GL
	SDL_Window *probe_window = NULL;
	SDL_GLContext probe_gl = NULL;
	te4_renderer_context *ctx = NULL;
	te4_renderer_context_desc desc = { "opengl-probe" };
	te4_renderer_backend_desc backend;
	te4_renderer_error error;
	te4_renderer_status status;
	unsigned int glew_error;
#endif

	printf("[RENDERER] backend probe requested: %s\n",
		requested_renderer_backend_name(requested_renderer_backend));
	fflush(stdout);

	if (requested_renderer_backend == TE4_REQUESTED_BACKEND_SDL_GPU ||
			requested_renderer_backend == TE4_REQUESTED_BACKEND_AUTO) {
		if (run_sdl_gpu_probe_smoke())
			return 0;
		if (requested_renderer_backend == TE4_REQUESTED_BACKEND_SDL_GPU) {
			fprintf(stderr,
				"[RENDERER] explicit --renderer=sdl_gpu requested; "
				"not falling back to opengl.\n");
			return 1;
		}
#if TE4_RENDERER_HAS_NATIVE_GL
		printf("[RENDERER] auto mode: falling back to opengl backend.\n");
		fflush(stdout);
#else
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe failed and OpenGL backend is "
			"disabled in this build.\n");
		return 1;
#endif
	}

#if !TE4_RENDERER_HAS_NATIVE_GL
	fprintf(stderr,
		"[RENDERER] OpenGL backend is disabled in this build "
		"(TE4_RENDERER_HAS_NATIVE_GL=0).\n");
	return 1;
#else

	if (!SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1)) {
		fprintf(stderr, "[RENDERER] opengl probe: SDL_GL_SetAttribute failed: %s\n",
			SDL_GetError());
		return 1;
	}
	probe_window = SDL_CreateWindow("TE4 OpenGL Probe", 64, 64,
		SDL_WINDOW_HIDDEN | SDL_WINDOW_OPENGL);
	if (!probe_window) {
		fprintf(stderr, "[RENDERER] opengl probe: SDL_CreateWindow failed: %s\n",
			SDL_GetError());
		return 1;
	}
	probe_gl = SDL_GL_CreateContext(probe_window);
	if (!probe_gl) {
		fprintf(stderr, "[RENDERER] opengl probe: SDL_GL_CreateContext failed: %s\n",
			SDL_GetError());
		SDL_DestroyWindow(probe_window);
		return 1;
	}
	if (!SDL_GL_MakeCurrent(probe_window, probe_gl)) {
		fprintf(stderr, "[RENDERER] opengl probe: SDL_GL_MakeCurrent failed: %s\n",
			SDL_GetError());
		SDL_GL_DestroyContext(probe_gl);
		SDL_DestroyWindow(probe_window);
		return 1;
	}
	glew_error = (unsigned int)glewInit();
	if (glew_error != GLEW_OK) {
		fprintf(stderr, "[RENDERER] opengl probe: glewInit failed: %s\n",
			glewGetErrorString(glew_error));
		SDL_GL_DestroyContext(probe_gl);
		SDL_DestroyWindow(probe_window);
		return 1;
	}

	memset(&error, 0, sizeof(error));
	backend = te4_renderer_opengl_backend_desc(probe_window);
	status = te4_renderer_context_create_for_backend(&desc, &backend,
		&ctx, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("opengl probe context creation", status, &error);
		SDL_GL_DestroyContext(probe_gl);
		SDL_DestroyWindow(probe_window);
		return 1;
	}
	log_renderer_backend_info("active backend", ctx);
	te4_renderer_context_destroy(ctx);
	SDL_GL_DestroyContext(probe_gl);
	SDL_DestroyWindow(probe_window);
	return 0;
#endif
}

static void destroy_renderer_context(void);

static bool create_renderer_context(SDL_Window *renderer_window,
	bool use_sdl_gpu)
{
	te4_renderer_context_desc context_desc = { "main-window" };
#if defined(__EMSCRIPTEN__)
	te4_renderer_backend_desc backend = te4_renderer_webgl2_backend_desc(renderer_window);
#elif TE4_RENDERER_HAS_NATIVE_GL
	te4_renderer_backend_desc backend = use_sdl_gpu ?
		te4_renderer_sdl_gpu_backend_desc(renderer_window) :
		te4_renderer_opengl_backend_desc(renderer_window);
#else
	te4_renderer_backend_desc backend;
	if (!use_sdl_gpu) {
		fprintf(stderr,
			"[RENDERER] OpenGL backend is disabled in this build "
			"(TE4_RENDERER_HAS_NATIVE_GL=0).\n");
		return FALSE;
	}
	backend = te4_renderer_sdl_gpu_backend_desc(renderer_window);
#endif
	te4_renderer_error error;
	te4_renderer_status status;

	memset(&error, 0, sizeof(error));
	renderer_active_backend_has_native_gl = FALSE;
	status = te4_renderer_context_create_for_backend(&context_desc, &backend,
		&renderer_context, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("context creation", status, &error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_state_adapter_create(renderer_context,
		&renderer_state_adapter, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy state adapter creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_fbo_companion_create(renderer_context,
		&renderer_fbo_companion, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy FBO companion creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_shader_companion_create(renderer_context,
		&renderer_shader_companion, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy Shader companion creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_surface_mirror_create(renderer_context,
		&renderer_surface_mirror, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy Surface mirror creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_fbo_scope_resolver_create(renderer_context,
		renderer_fbo_companion, &renderer_fbo_scope, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy FBO scope resolver creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	status = te4_renderer_legacy_texture_draw_bridge_create(renderer_context,
		renderer_surface_mirror, renderer_state_adapter,
		renderer_shader_companion, renderer_fbo_companion,
		&renderer_texture_draw_bridge, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_error("legacy Texture draw bridge creation", status,
			&error);
		destroy_renderer_context();
		return FALSE;
	}
	renderer_active_backend_has_native_gl = !use_sdl_gpu && maincontext != NULL;
	te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
		renderer_texture_draw_bridge,
		renderer_active_backend_has_native_gl ? TE4_RENDERER_FALSE :
			TE4_RENDERER_TRUE);
	te4_renderer_legacy_texture_draw_bridge_set_fallback_unbound_auxiliary_textures(
		renderer_texture_draw_bridge,
		renderer_active_backend_has_native_gl ? TE4_RENDERER_FALSE :
			TE4_RENDERER_TRUE);
	te4_renderer_legacy_texture_draw_bridge_set_defer_flush(
		renderer_texture_draw_bridge,
		renderer_active_backend_has_native_gl ? TE4_RENDERER_FALSE :
			TE4_RENDERER_TRUE);
	if (!renderer_active_backend_has_native_gl) {
		memset(&error, 0, sizeof(error));
		status =
			te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				renderer_texture_draw_bridge, &error);
		if (status != TE4_RENDERER_OK) {
			report_renderer_error("legacy private-white Texture preparation",
				status, &error);
			destroy_renderer_context();
			return FALSE;
		}
	}
	log_renderer_backend_info("active backend", renderer_context);
	return TRUE;
}

extern void te4_core_lua_reset_native_gl_fbo_stack(void);

static void destroy_renderer_context(void)
{
	renderer_active_backend_has_native_gl = FALSE;
	te4_core_lua_reset_native_gl_fbo_stack();
	renderer_compat_legacy_texture_provenance_reset();
	te4_web_renderer_context_will_destroy(renderer_context);
	te4_renderer_legacy_texture_draw_bridge_destroy(
		renderer_texture_draw_bridge);
	renderer_texture_draw_bridge = NULL;
	te4_renderer_legacy_fbo_scope_resolver_destroy(renderer_fbo_scope);
	renderer_fbo_scope = NULL;
	te4_renderer_legacy_shader_companion_destroy(renderer_shader_companion);
	renderer_shader_companion = NULL;
	te4_renderer_legacy_surface_mirror_destroy(renderer_surface_mirror);
	renderer_surface_mirror = NULL;
	te4_renderer_legacy_fbo_companion_destroy(renderer_fbo_companion);
	renderer_fbo_companion = NULL;
	te4_renderer_legacy_state_adapter_destroy(renderer_state_adapter);
	renderer_state_adapter = NULL;
	te4_renderer_context_destroy(renderer_context);
	renderer_context = NULL;
}

struct te4_renderer_legacy_state_adapter *renderer_legacy_state(void)
{
	return renderer_state_adapter;
}

struct te4_renderer_context *renderer_current_context(void)
{
	return renderer_context;
}

bool renderer_has_native_gl(void)
{
#if TE4_RENDERER_HAS_NATIVE_GL
	return renderer_context != NULL && renderer_active_backend_has_native_gl &&
		maincontext != NULL;
#else
	return FALSE;
#endif
}

uint64_t renderer_native_gl_context_generation(void)
{
	return maincontext != NULL ? renderer_gl_context_generation : 0;
}

struct te4_renderer_legacy_shader_companion *
renderer_legacy_shader_companion(void)
{
	return renderer_shader_companion;
}

struct te4_renderer_legacy_fbo_companion *
renderer_legacy_fbo_companion(void)
{
	return renderer_fbo_companion;
}

struct te4_renderer_legacy_fbo_scope_resolver *
renderer_legacy_fbo_scope_resolver(void)
{
	return renderer_fbo_scope;
}

void renderer_compat_before_legacy_draw(void)
{
	te4_renderer_legacy_fbo_view view;

	if (!renderer_has_native_gl()) return;
	te4_renderer_legacy_fbo_scope_note_native_draw(renderer_fbo_scope);
	if (renderer_state_adapter && renderer_fbo_scope &&
		!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(
			renderer_fbo_scope) &&
		te4_renderer_legacy_fbo_scope_current_view(renderer_fbo_scope,
			&view))
		(void)te4_renderer_legacy_state_mark_target_legacy_only(
			renderer_state_adapter, view.width, view.height,
			(float)view.width, (float)view.height);
}

bool renderer_compat_resolved_draw_needs_native_twin(void)
{
	return renderer_compat_resolved_draw_needs_native_twins(1u);
}

bool renderer_compat_resolved_draw_needs_native_twins(
	uint32_t native_twin_count)
{
	if (!renderer_has_native_gl()) return FALSE;
	/*
	 * The compatibility transaction, rather than the native FBO cache, is
	 * authoritative for this decision.  A resolved window draw has no active
	 * FBO transaction and therefore replaces its native twin.  Every active
	 * transaction still needs the native draw, including one already poisoned
	 * by an unsupported producer.  Keeping this query on the backend-neutral
	 * scope resolver also prevents new producers from learning what value
	 * represents the OpenGL default framebuffer.
	 */
	if (!renderer_fbo_scope ||
		te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) == 0)
		return FALSE;
	if (te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(
		renderer_fbo_scope, native_twin_count) != TE4_RENDERER_OK)
		te4_renderer_legacy_fbo_scope_mark_unsupported(renderer_fbo_scope,
			"resolved draw could not reserve its native twin sequence");
	return TRUE;
}

struct te4_renderer_legacy_surface_mirror *
renderer_legacy_surface_mirror(void)
{
	return renderer_surface_mirror;
}

struct te4_renderer_legacy_texture_draw_bridge *
renderer_legacy_texture_draw_bridge(void)
{
	return renderer_texture_draw_bridge;
}

/*
 * RendererContext has no public mid-frame discard API once backend work has
 * started (backend abort_frame() only applies before submission).  Callers
 * invoke this strictly on fatal frame-setup failure paths where exit_engine
 * is already being set: it closes an active frame via end_frame() as
 * best-effort cleanup (submitting any already-queued frame prefix so the
 * backend leaves the frame closed before shutdown) rather than rolling back
 * work, and logs any cleanup failure instead of discarding it.
 * Contrast with end_renderer_frame(), which handles normal-frame presentation
 * and non-fatal TARGET_CHANGED retries.
 */
static void close_failed_renderer_frame(const char *reason)
{
	te4_renderer_error error;
	te4_renderer_status status;

	if (!renderer_context ||
		!te4_renderer_context_is_frame_active(renderer_context))
		return;
	memset(&error, 0, sizeof(error));
	status = te4_renderer_context_end_frame(renderer_context, &error);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] cleanup end_frame after %s failed (%s): %s\n",
			reason ? reason : "frame failure",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
	}
}

enum { FRAME_STATS_WINDOW = 120 };
static bool frame_stats_enabled;
static Uint64 frame_stats_start;

/* Keep each small window sorted in place for nearest-rank percentiles. */
static void frame_stats_insert(double *values, unsigned count, double value)
{
	while (count && values[count - 1] > value) {
		values[count] = values[count - 1];
		--count;
	}
	values[count] = value;
}

static void frame_stats_finish(void)
{
	static Uint64 previous_end;
	static double frames[FRAME_STATS_WINDOW], renders[FRAME_STATS_WINDOW];
	static double total;
	static unsigned count, over20, over33;
	Uint64 end = SDL_GetTicksNS();
	if (previous_end) {
		double frame = (end - previous_end) / 1e6;
		frame_stats_insert(frames, count, frame);
		frame_stats_insert(renders, count, (end - frame_stats_start) / 1e6);
		total += frame;
		over20 += frame > 20;
		over33 += frame > 33;
		if (++count == FRAME_STATS_WINDOW) {
			fprintf(stderr, "[PERF][FRAME] frames=%u fps=%.2f "
				"frame_p50_ms=%.3f frame_p95_ms=%.3f frame_p99_ms=%.3f "
				"render_p50_ms=%.3f render_p95_ms=%.3f jank20_pct=%.2f jank33_pct=%.2f\n",
				count, total ? count * 1000.0 / total : 0.0,
				frames[59], frames[113], frames[118], renders[59], renders[113],
				over20 * 100.0 / count, over33 * 100.0 / count);
			count = over20 = over33 = 0;
			total = 0;
		}
	}
	previous_end = end;
}

static bool begin_renderer_frame(bool present)
{
	te4_renderer_frame_desc frame = {
		++renderer_frame_sequence,
		present,
	};
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_TRUE,
		1.0f,
	};
	te4_renderer_error error;
	te4_renderer_status status;

	if (frame_stats_enabled) frame_stats_start = SDL_GetTicksNS();
	status = te4_renderer_context_begin_frame(renderer_context, &frame,
		&error);
	if (status != TE4_RENDERER_OK) {
		if (status == TE4_RENDERER_TARGET_CHANGED &&
			!te4_renderer_context_is_failed(renderer_context) &&
			!te4_renderer_context_is_frame_active(renderer_context))
			return FALSE;
		report_renderer_error("begin_frame", status, &error);
		close_failed_renderer_frame("begin_frame");
		exit_engine = TRUE;
		return FALSE;
	}
	status = te4_renderer_context_clear(renderer_context, &clear, &error);
	if (status != TE4_RENDERER_OK) {
		if (status == TE4_RENDERER_TARGET_CHANGED &&
			!te4_renderer_context_is_failed(renderer_context) &&
			!te4_renderer_context_is_frame_active(renderer_context))
			return FALSE;
		report_renderer_error("window clear", status, &error);
		close_failed_renderer_frame("window clear");
		exit_engine = TRUE;
		return FALSE;
	}
	/* Establish the frame before Lua can cache offscreen work. A retryable
	 * resize preserves uploads only, while FBO sampling aliases already
	 * publish their generation when the draw is queued. */
	status = te4_renderer_context_flush(renderer_context, &error);
	if (status != TE4_RENDERER_OK) {
		if (status == TE4_RENDERER_TARGET_CHANGED &&
			!te4_renderer_context_is_failed(renderer_context) &&
			!te4_renderer_context_is_frame_active(renderer_context))
			return FALSE;
		report_renderer_error("legacy frame-prefix flush", status, &error);
		close_failed_renderer_frame("legacy frame-prefix flush");
		exit_engine = TRUE;
		return FALSE;
	}
	return TRUE;
}

static bool end_renderer_frame(void)
{
	te4_renderer_error error;
	te4_renderer_status status =
		te4_renderer_context_end_frame(renderer_context, &error);

	if (status == TE4_RENDERER_OK) {
		if (frame_stats_enabled) frame_stats_finish();
		return TRUE;
	}
	if (status == TE4_RENDERER_TARGET_CHANGED &&
		!te4_renderer_context_is_failed(renderer_context) &&
		!te4_renderer_context_is_frame_active(renderer_context))
		return FALSE;
	report_renderer_error("end_frame/present", status, &error);
	exit_engine = TRUE;
	return FALSE;
}

static bool reset_renderer_legacy_window_state(void)
{
	te4_renderer_error error = {
		"unable to establish the legacy window draw state"
	};
	te4_renderer_status status;
	uint32_t pixel_width = screen_width > 0 ? (uint32_t)screen_width : 0u;
	uint32_t pixel_height = screen_height > 0 ? (uint32_t)screen_height : 0u;
	float zoom = (isfinite(screen_zoom) && screen_zoom > 0.0f) ?
		screen_zoom : 1.0f;
	float coord_width;
	float coord_height;

	if (renderer_has_native_gl()) glLoadIdentity();
	renderer_compat_legacy_texture_provenance_reset();
	if (!renderer_state_adapter) return TRUE;
	if (renderer_context) {
		uint32_t snap_w = 0, snap_h = 0;
		if (te4_renderer_context_window_target_extent(renderer_context,
				&snap_w, &snap_h, NULL) == TE4_RENDERER_OK &&
			snap_w > 0 && snap_h > 0) {
			pixel_width = snap_w;
			pixel_height = snap_h;
		}
	}
	coord_width = screen_width > 0 ? (float)screen_width / zoom :
		(float)pixel_width / zoom;
	coord_height = screen_height > 0 ? (float)screen_height / zoom :
		(float)pixel_height / zoom;
	status = te4_renderer_legacy_state_set_target(renderer_state_adapter,
		te4_renderer_null_handle(), pixel_width,
		pixel_height, coord_width, coord_height);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_load_identity(
			renderer_state_adapter);
	if (status == TE4_RENDERER_OK) return TRUE;
	report_renderer_error("legacy frame state reset", status, &error);
	exit_engine = TRUE;
	return FALSE;
}

static bool probe_pixel_matches(const uint8_t *pixels, uint32_t width,
	uint32_t x, uint32_t y, uint8_t r, uint8_t g, uint8_t b, uint8_t a,
	const char *label)
{
	const uint8_t *p = &pixels[((size_t)y * width + x) * 4u];
	int dr = abs((int)p[0] - (int)r);
	int dg = abs((int)p[1] - (int)g);
	int db = abs((int)p[2] - (int)b);
	int da = abs((int)p[3] - (int)a);

	if (dr <= 1 && dg <= 1 && db <= 1 && da <= 1)
		return TRUE;
	fprintf(stderr,
		"[RENDERER] sdl_gpu probe smoke: pixel %s (%u,%u) mismatch: "
		"got (%u,%u,%u,%u), expected (%u,%u,%u,%u)\n",
		label, x, y,
		(unsigned)p[0], (unsigned)p[1], (unsigned)p[2], (unsigned)p[3],
		(unsigned)r, (unsigned)g, (unsigned)b, (unsigned)a);
	return FALSE;
}

int initGL();

redraw_type_t current_redraw_type = redraw_type_normal;
static bool on_redraw_in_progress = FALSE;
static bool on_redraw_reentrancy_logged = FALSE;
static bool leaked_fbo_scope_logged = FALSE;

extern void te4_core_lua_pop_native_gl_fbo_scope(const void *owner,
	const void *parent_owner, size_t logical_depth);

static bool renderer_unwind_leaked_fbo_scopes(void)
{
	if (!renderer_fbo_scope ||
		te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) == 0)
		return TRUE;
	if (!leaked_fbo_scope_logged) {
		leaked_fbo_scope_logged = TRUE;
		fprintf(stderr,
			"[RENDERER] unwinding %zu leaked legacy FBO scope(s) at frame end\n",
			te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope));
	}
	while (te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) > 0) {
		size_t cur_depth = te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope);
		const void *owner = te4_renderer_legacy_fbo_scope_current_owner(
			renderer_fbo_scope);
		const void *parent = te4_renderer_legacy_fbo_scope_parent_owner(
			renderer_fbo_scope);
		te4_renderer_legacy_fbo_scope_result result;
		te4_renderer_error err = {0};

		te4_core_lua_pop_native_gl_fbo_scope(owner, parent, cur_depth);
		te4_renderer_legacy_fbo_scope_mark_unsupported(renderer_fbo_scope,
			"unpaired FBO scope unwound at frame end");
		if (te4_renderer_legacy_fbo_scope_end(renderer_fbo_scope, owner, parent,
				&result, &err) != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] failed to unwind leaked FBO scope: %s\n",
				err.message[0] ? err.message : "no diagnostic");
			exit_engine = TRUE;
			return FALSE;
		}
	}
	return reset_renderer_legacy_window_state();
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
void on_redraw(void);
void redraw_now(redraw_type_t rtype);

static bool run_non_gl_redraw_reentrancy_selftest(SDL_Window *smoke_window)
{
	lua_State *re_lua = NULL;
	lua_State *saved_L = L;
	SDL_Window *saved_window = window;
	int saved_current_game = current_game;
	redraw_type_t saved_redraw_type = current_redraw_type;
	bool saved_exit_engine = exit_engine;
	bool saved_anims_paused = anims_paused;
	bool saved_reentrancy_logged = on_redraw_reentrancy_logged;
	bool ok = FALSE;
	int display_calls = 0;
	int gamma_calls = 0;
	int game_ref = LUA_NOREF;
	static const char setup_game_src[] =
		"__te4_b52_display_calls = 0\n"
		"__te4_b52_gamma_calls = 0\n"
		"__te4_b53_fbo_stage = 0\n"
		"__te4_b52_game = {\n"
		"  display = function(self, nb)\n"
		"    __te4_b52_display_calls = __te4_b52_display_calls + 1\n"
		"    if __te4_b52_display_calls == 1 then\n"
		"      core.display.forceRedraw()\n"
		"      core.display.forceRedrawForScreenshot(true)\n"
		"    elseif __te4_b52_display_calls == 3 then\n"
		"      local fb1 = assert(core.display.newFBO(4, 4))\n"
		"      local fb2 = assert(core.display.newFBO(4, 4))\n"
		"      __te4_b53_fb1, __te4_b53_fb2 = fb1, fb2\n"
		"      fb1:use(true, 0, 0, 0, 1)\n"
		"      __te4_b53_fbo_stage = 1\n"
		"      fb2:use(true, 0, 0, 0, 1)\n"
		"      __te4_b53_fbo_stage = 2\n"
		"      error('simulated mid-FBO lua error')\n"
		"    end\n"
		"  end,\n"
		"  setFullscreenShaderGamma = function(self, g)\n"
		"    __te4_b52_gamma_calls = __te4_b52_gamma_calls + 1\n"
		"  end,\n"
		"}\n"
		"return __te4_b52_game\n";

	if (!smoke_window || !renderer_context ||
		te4_renderer_context_is_frame_active(renderer_context))
		return FALSE;
	re_lua = te4_lua_new_state(TE4_LUA_STATE_SELFTEST);
	if (!re_lua) return FALSE;
	luaopen_core(re_lua);
	luaopen_wait(re_lua);
	if (luaL_loadbuffer(re_lua, setup_game_src, sizeof(setup_game_src) - 1u,
			"=renderer-b52-reentrancy") != 0 ||
		lua_pcall(re_lua, 0, 1, 0) != 0) {
		fprintf(stderr,
			"[RENDERER] b52 redraw reentrancy setup failed: %s\n",
			lua_tostring(re_lua, -1));
		lua_pop(re_lua, 1);
		lua_close(re_lua);
		return FALSE;
	}
	game_ref = luaL_ref(re_lua, LUA_REGISTRYINDEX);
	L = re_lua;
	window = smoke_window;
	current_game = game_ref;
	current_redraw_type = redraw_type_normal;
	exit_engine = FALSE;
	anims_paused = TRUE;
	on_redraw_reentrancy_logged = FALSE;

	/* 1. Outer on_redraw() with nested forceRedraw() & forceRedrawForScreenshot(true). */
	on_redraw();
	lua_getglobal(re_lua, "__te4_b52_display_calls");
	display_calls = (int)lua_tointeger(re_lua, -1);
	lua_pop(re_lua, 1);
	lua_getglobal(re_lua, "__te4_b52_gamma_calls");
	gamma_calls = (int)lua_tointeger(re_lua, -1);
	lua_pop(re_lua, 1);
	if (exit_engine || on_redraw_in_progress ||
		te4_renderer_context_is_frame_active(renderer_context) ||
		current_redraw_type != redraw_type_normal ||
		display_calls != 1 || gamma_calls != 0) {
		fprintf(stderr,
			"[RENDERER] b52 reentrant on_redraw check failed "
			"(exit=%d in_prog=%d active=%d rtype=%d disp=%d gamma=%d)\n",
			(int)exit_engine, (int)on_redraw_in_progress,
			(int)te4_renderer_context_is_frame_active(renderer_context),
			(int)current_redraw_type, display_calls, gamma_calls);
		goto restore;
	}

	/* 2. Non-reentrant redraw_now(savefile_screenshot) must run and restore current_redraw_type. */
	redraw_now(redraw_type_savefile_screenshot);
	lua_getglobal(re_lua, "__te4_b52_display_calls");
	display_calls = (int)lua_tointeger(re_lua, -1);
	lua_pop(re_lua, 1);
	lua_getglobal(re_lua, "__te4_b52_gamma_calls");
	gamma_calls = (int)lua_tointeger(re_lua, -1);
	lua_pop(re_lua, 1);
	if (exit_engine || on_redraw_in_progress ||
		te4_renderer_context_is_frame_active(renderer_context) ||
		current_redraw_type != redraw_type_normal ||
		display_calls != 2 || gamma_calls != 2) {
		fprintf(stderr,
			"[RENDERER] b52 non-reentrant redraw_now check failed "
			"(exit=%d in_prog=%d active=%d rtype=%d disp=%d gamma=%d)\n",
			(int)exit_engine, (int)on_redraw_in_progress,
			(int)te4_renderer_context_is_frame_active(renderer_context),
			(int)current_redraw_type, display_calls, gamma_calls);
		goto restore;
	}

	/* 3. Unpaired nested fbo:use(true) + Lua error inside on_redraw() must unwind cleanly without exit_engine. */
	{
		bool saved_fbo_active = fbo_active;
		bool saved_leaked_logged = leaked_fbo_scope_logged;
		int fbo_stage = 0;
		bool saw_leaked_log = FALSE;
		bool saw_expected_err = FALSE;
		te4_renderer_legacy_state_snapshot state_snap;

		fbo_active = TRUE;
		leaked_fbo_scope_logged = FALSE;
		on_redraw();
		saw_leaked_log = leaked_fbo_scope_logged;
		fbo_active = saved_fbo_active;
		leaked_fbo_scope_logged = saved_leaked_logged;
		if (last_lua_error_head && last_lua_error_head->err_msg &&
			strstr(last_lua_error_head->err_msg, "simulated mid-FBO lua error") != NULL)
			saw_expected_err = TRUE;
		del_lua_error();
		lua_getglobal(re_lua, "__te4_b53_fbo_stage");
		fbo_stage = (int)lua_tointeger(re_lua, -1);
		lua_pop(re_lua, 1);
		lua_getglobal(re_lua, "__te4_b52_display_calls");
		display_calls = (int)lua_tointeger(re_lua, -1);
		lua_pop(re_lua, 1);
		memset(&state_snap, 0, sizeof(state_snap));
		if (renderer_state_adapter &&
			te4_renderer_legacy_state_snapshot_current(
				renderer_state_adapter, &state_snap) != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] b53r2 snapshot_current failed after unwind\n");
			goto restore;
		}
		if (exit_engine || on_redraw_in_progress ||
			te4_renderer_context_is_frame_active(renderer_context) ||
			!saw_expected_err || !saw_leaked_log ||
			fbo_stage != 2 || display_calls != 3 ||
			(renderer_fbo_scope &&
				te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) != 0) ||
			(renderer_state_adapter &&
				(state_snap.target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
				!te4_renderer_handle_is_null(state_snap.target.target)))) {
			fprintf(stderr,
				"[RENDERER] b53 leaked FBO unwind check failed "
				"(exit=%d in_prog=%d active=%d err=%d log=%d stage=%d disp=%d fbo_depth=%zu)\n",
				(int)exit_engine, (int)on_redraw_in_progress,
				(int)te4_renderer_context_is_frame_active(renderer_context),
				(int)saw_expected_err, (int)saw_leaked_log,
				fbo_stage, display_calls,
				renderer_fbo_scope ?
					te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) : 0u);
			goto restore;
		}
		/* Subsequent normal frame must also execute display() and succeed cleanly. */
		on_redraw();
		lua_getglobal(re_lua, "__te4_b52_display_calls");
		display_calls = (int)lua_tointeger(re_lua, -1);
		lua_pop(re_lua, 1);
		if (exit_engine || on_redraw_in_progress ||
			te4_renderer_context_is_frame_active(renderer_context) ||
			display_calls != 4) {
			fprintf(stderr,
				"[RENDERER] b53 post-unwind normal frame failed (disp=%d)\n",
				display_calls);
			goto restore;
		}
	}

	/* 4. core.wait.disable() idempotency, depth > 16 force_all, and Lua registry ref safety. */
	{
		int sentinel_ref = LUA_NOREF;
		static const char wait_idemp_src[] =
			"assert(core.wait.isWaiting() == false)\n"
			"local ok1, n1 = core.wait.disable()\n"
			"assert(ok1 == false and n1 == 0)\n"
			"local ok2, n2 = core.wait.disable(true)\n"
			"assert(ok2 == false and n2 == 0)\n"
			"local e1, c1 = core.wait.enable(100, function() return function() end end)\n"
			"assert(e1 == true and c1 == 1 and core.wait.isWaiting() == true)\n"
			"for i = 2, 20 do\n"
			"  local ei, ci = core.wait.enable(100)\n"
			"  assert(ei == false and ci == i and core.wait.isWaiting() == true)\n"
			"end\n"
			"local d1, r1 = core.wait.disable()\n"
			"assert(d1 == true and r1 == 19 and core.wait.isWaiting() == true)\n"
			"local d2, r2 = core.wait.disable(true)\n"
			"assert(d2 == false and r2 == 0 and core.wait.isWaiting() == false)\n";
		if (luaL_loadbuffer(re_lua, wait_idemp_src, sizeof(wait_idemp_src) - 1u,
				"=renderer-b53r2-wait-depth20") != 0 ||
			lua_pcall(re_lua, 0, 0, 0) != 0) {
			fprintf(stderr, "[RENDERER] b53r2 core.wait depth-20 check failed: %s\n",
				lua_tostring(re_lua, -1));
			lua_pop(re_lua, 1);
			goto restore;
		}
		/* Allocate a fresh registry ref (reuses freed slot) and verify repeated disable() never frees it. */
		lua_pushliteral(re_lua, "b53r2-sentinel");
		sentinel_ref = luaL_ref(re_lua, LUA_REGISTRYINDEX);
		if (luaL_dostring(re_lua,
				"for i = 1, 5 do local dx, rx = core.wait.disable(); assert(dx == false and rx == 0) end\n"
				"local e4, c4 = core.wait.enable(100, function() return function() end end)\n"
				"assert(e4 == true and c4 == 1 and core.wait.isWaiting() == true)\n"
				"local d4, r4 = core.wait.disable(true)\n"
				"assert(d4 == false and r4 == 0 and core.wait.isWaiting() == false)\n") != 0) {
			fprintf(stderr, "[RENDERER] b53r2 core.wait repeat-disable check failed: %s\n",
				lua_tostring(re_lua, -1));
			lua_pop(re_lua, 1);
			luaL_unref(re_lua, LUA_REGISTRYINDEX, sentinel_ref);
			goto restore;
		}
		lua_rawgeti(re_lua, LUA_REGISTRYINDEX, sentinel_ref);
		if (!lua_isstring(re_lua, -1) ||
			strcmp(lua_tostring(re_lua, -1), "b53r2-sentinel") != 0) {
			fprintf(stderr, "[RENDERER] b53r2 core.wait.disable() corrupted reused registry ref!\n");
			lua_pop(re_lua, 1);
			luaL_unref(re_lua, LUA_REGISTRYINDEX, sentinel_ref);
			goto restore;
		}
		lua_pop(re_lua, 1);
		luaL_unref(re_lua, LUA_REGISTRYINDEX, sentinel_ref);
	}

	/* 5. deinit_openal() idempotency check (safe when already inactive/repeated). */
	deinit_openal();
	deinit_openal();

	printf("[selftest] non-gl redraw reentrancy, FBO unwind & wait/audio safety (Batch 52/53r2): PASS\n");
	ok = TRUE;

restore:
	if (re_lua) {
		(void)luaL_dostring(re_lua,
			"if core and core.wait and core.wait.disable then core.wait.disable(true) end");
	}
	if (game_ref != LUA_NOREF)
		luaL_unref(re_lua, LUA_REGISTRYINDEX, game_ref);
	lua_close(re_lua);
	L = saved_L;
	window = saved_window;
	current_game = saved_current_game;
	current_redraw_type = saved_redraw_type;
	exit_engine = saved_exit_engine;
	anims_paused = saved_anims_paused;
	on_redraw_reentrancy_logged = saved_reentrancy_logged;
	return ok;
}
#endif

static bool run_sdl_gpu_probe_smoke(void)
{
	enum { SMOKE_W = 64, SMOKE_H = 64 };
	static const float quad_uvs[8] = {
		0.0f, 0.0f,  0.0f, 1.0f,  1.0f, 1.0f,  1.0f, 0.0f
	};
	static const float red_positions[8] = {
		8.0f, 8.0f,  8.0f, 24.0f,  24.0f, 24.0f,  24.0f, 8.0f
	};
	static const float red_colors[16] = {
		200.0f / 255.0f, 40.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		200.0f / 255.0f, 40.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		200.0f / 255.0f, 40.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		200.0f / 255.0f, 40.0f / 255.0f, 80.0f / 255.0f, 1.0f
	};
	static const float green_positions[8] = {
		32.0f, 8.0f,  32.0f, 24.0f,  48.0f, 24.0f,  48.0f, 8.0f
	};
	static const float green_colors[16] = {
		40.0f / 255.0f, 200.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		40.0f / 255.0f, 200.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		40.0f / 255.0f, 200.0f / 255.0f, 80.0f / 255.0f, 1.0f,
		40.0f / 255.0f, 200.0f / 255.0f, 80.0f / 255.0f, 1.0f
	};
	SDL_Window *smoke_window = NULL;
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	lua_State *smoke_lua = NULL;
#endif
	int saved_screen_width = screen_width;
	int saved_screen_height = screen_height;
	float saved_screen_zoom = screen_zoom;
	bool saved_exit_engine = exit_engine;
	uint64_t saved_frame_sequence = renderer_frame_sequence;
	int saved_gl_tex_white = gl_tex_white;
	uint32_t target_w = 0u, target_h = 0u;
	uint8_t pixels[SMOKE_W * SMOKE_H * 4];
	te4_renderer_legacy_vertex_color_quad_batch_desc quad_desc;
	te4_renderer_legacy_draw_result draw_result;
	te4_renderer_window_readback_desc readback;
	te4_renderer_status status;
	te4_renderer_error error;
	bool ok = FALSE;

	if (maincontext != NULL) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: expected null maincontext\n");
		return FALSE;
	}
	if (renderer_context != NULL) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: expected null renderer_context\n");
		return FALSE;
	}
	smoke_window = SDL_CreateWindow("TE4 SDL_GPU Probe Smoke",
		SMOKE_W, SMOKE_H, SDL_WINDOW_HIDDEN);
	if (!smoke_window) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: SDL_CreateWindow failed: %s\n",
			SDL_GetError());
		return FALSE;
	}

	screen_width = SMOKE_W;
	screen_height = SMOKE_H;
	screen_zoom = 1.0f;

	if (init_blank_surface() != -1 || gl_tex_white != 0) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: expected init_blank_surface to "
			"fail (-1) before compat bridge exists (gl_tex_white=%d)\n",
			gl_tex_white);
		goto cleanup;
	}

	{
		SDL_Surface *probe_surface =
			SDL_CreateSurface(3, 2, SDL_PIXELFORMAT_RGBA32);
		int fw = 0, fh = 0;
		if (!probe_surface) {
			fprintf(stderr,
				"[RENDERER] sdl_gpu probe smoke: SDL_CreateSurface(3, 2) failed: %s\n",
				SDL_GetError());
			goto cleanup;
		}
		make_texture_for_surface(probe_surface, &fw, &fh, false);
		copy_surface_to_texture(probe_surface);
		SDL_DestroySurface(probe_surface);
		if (fw != 4 || fh != 2) {
			fprintf(stderr,
				"[RENDERER] sdl_gpu probe smoke: make_texture_for_surface(3, 2) "
				"returned unexpected POT size (%d, %d)\n",
				fw, fh);
			goto cleanup;
		}
	}

	if (!create_renderer_context(smoke_window, TRUE)) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: renderer context creation failed\n");
		goto cleanup;
	}
	if (renderer_has_native_gl() ||
			renderer_native_gl_context_generation() != 0u ||
			renderer_compat_resolved_draw_needs_native_twins(1u) ||
			!renderer_current_context() ||
			!renderer_legacy_state() ||
			!renderer_legacy_fbo_companion() ||
			!renderer_legacy_shader_companion() ||
			!renderer_legacy_surface_mirror() ||
			!renderer_legacy_fbo_scope_resolver() ||
			!renderer_legacy_texture_draw_bridge()) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: non-GL context or compat "
			"accessor invariant check failed\n");
		goto cleanup;
	}
	if (!initGL() || exit_engine) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: non-GL init failed\n");
		goto cleanup;
	}

	{
		int blank_rc = init_blank_surface();
		if (blank_rc != 0 || gl_tex_white != 0 || exit_engine) {
			fprintf(stderr,
				"[RENDERER] sdl_gpu probe smoke: init_blank_surface failed "
				"(rc=%d, gl_tex_white=%d, exit_engine=%d)\n",
				blank_rc, gl_tex_white, (int)exit_engine);
			goto cleanup;
		}
	}

	if (!begin_renderer_frame(FALSE) ||
			!reset_renderer_legacy_window_state()) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: frame begin or state reset failed\n");
		goto cleanup;
	}
	memset(&error, 0, sizeof(error));
	status = te4_renderer_context_window_target_extent(
		renderer_current_context(), &target_w, &target_h, &error);
	if (status != TE4_RENDERER_OK ||
			target_w != (uint32_t)SMOKE_W ||
			target_h != (uint32_t)SMOKE_H) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: unexpected window target extent "
			"%ux%u (status=%s): %s\n",
			target_w, target_h, te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
		goto cleanup;
	}
	status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
		renderer_legacy_state(), 0u);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: mark unit 0 legacy-only failed (%s)\n",
			te4_renderer_status_name(status));
		goto cleanup;
	}

	memset(&quad_desc, 0, sizeof(quad_desc));
	quad_desc.positions = red_positions;
	quad_desc.colors = red_colors;
	quad_desc.uvs = quad_uvs;
	quad_desc.vertex_count = 4u;
	memset(&error, 0, sizeof(error));
	draw_result =
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			renderer_legacy_texture_draw_bridge(), &quad_desc, &error);
	if (draw_result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: solid quad draw returned %d: %s\n",
			(int)draw_result,
			error.message[0] ? error.message : "no diagnostic");
		goto cleanup;
	}

	status = te4_renderer_legacy_state_set_scissor(
		renderer_legacy_state(), TE4_RENDERER_TRUE,
		34.0f, 10.0f, 6.0f, 6.0f);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: set scissor failed (%s)\n",
			te4_renderer_status_name(status));
		goto cleanup;
	}
	quad_desc.positions = green_positions;
	quad_desc.colors = green_colors;
	memset(&error, 0, sizeof(error));
	draw_result =
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			renderer_legacy_texture_draw_bridge(), &quad_desc, &error);
	(void)te4_renderer_legacy_state_set_scissor(
		renderer_legacy_state(), TE4_RENDERER_FALSE,
		0.0f, 0.0f, 0.0f, 0.0f);
	if (draw_result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: scissored quad draw returned %d: %s\n",
			(int)draw_result,
			error.message[0] ? error.message : "no diagnostic");
		goto cleanup;
	}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	/* Facade selftests observe debug_executed_command_count immediately after
	 * individual draws; disable defer_flush while they run. */
	te4_renderer_legacy_texture_draw_bridge_set_defer_flush(
		renderer_legacy_texture_draw_bridge(), TE4_RENDERER_FALSE);
	smoke_lua = te4_lua_new_state(TE4_LUA_STATE_SELFTEST);
	if (!smoke_lua) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: te4_lua_new_state failed\n");
		goto cleanup;
	}
	luaopen_core(smoke_lua);
	luaopen_shaders(smoke_lua);
	luaopen_map(smoke_lua);
	luaopen_noise(smoke_lua);
	luaopen_particles(smoke_lua);
	luaopen_wait(smoke_lua);
	if (te4_renderer_run_non_gl_keep_current_selftest(smoke_lua,
			renderer_current_context()) != 0)
		goto cleanup;
	{
		bool saved_fbo_active = fbo_active;
		bool saved_multitexture_active = multitexture_active;
		bool saved_shaders_active = shaders_active;
		int fbo_rc;
		int shader_rc;
		int map_rc;
		int misc_rc;
		int df_rc;
		fbo_active = TRUE;
		multitexture_active = TRUE;
		shaders_active = TRUE;
		fbo_rc = te4_renderer_run_non_gl_fbo_selftest(smoke_lua,
			renderer_current_context());
		shader_rc = fbo_rc == 0 ?
			te4_renderer_run_non_gl_shader_selftest(smoke_lua,
				renderer_current_context()) : 0;
		map_rc = (fbo_rc == 0 && shader_rc == 0) ?
			te4_renderer_run_non_gl_map_selftest(smoke_lua,
				renderer_current_context()) : 0;
		{
			SDL_Window *saved_window = window;
			window = smoke_window;
			misc_rc = (fbo_rc == 0 && shader_rc == 0 && map_rc == 0) ?
				te4_renderer_run_non_gl_misc_selftest(smoke_lua,
					renderer_current_context()) : 0;
			window = saved_window;
		}
		te4_renderer_legacy_texture_draw_bridge_set_defer_flush(
			renderer_legacy_texture_draw_bridge(),
			renderer_active_backend_has_native_gl ? TE4_RENDERER_FALSE :
				TE4_RENDERER_TRUE);
		df_rc = (fbo_rc == 0 && shader_rc == 0 && map_rc == 0 && misc_rc == 0) ?
			te4_renderer_run_non_gl_defer_flush_selftest(smoke_lua,
				renderer_current_context()) : 0;
		shaders_active = saved_shaders_active;
		multitexture_active = saved_multitexture_active;
		fbo_active = saved_fbo_active;
		if (fbo_rc != 0 || shader_rc != 0 || map_rc != 0 || misc_rc != 0 ||
			df_rc != 0)
			goto cleanup;
	}
	lua_close(smoke_lua);
	smoke_lua = NULL;
#endif

	if (!end_renderer_frame()) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: end_renderer_frame failed\n");
		goto cleanup;
	}

	memset(pixels, 0, sizeof(pixels));
	memset(&readback, 0, sizeof(readback));
	readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	readback.target_width = target_w;
	readback.target_height = target_h;
	readback.region.x = 0u;
	readback.region.y = 0u;
	readback.region.z = 0u;
	readback.region.width = target_w;
	readback.region.height = target_h;
	readback.region.depth = 1u;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = (size_t)target_w * 4u;
	readback.pixels = pixels;
	readback.byte_count = sizeof(pixels);
	memset(&error, 0, sizeof(error));
	status = te4_renderer_context_readback_window(
		renderer_current_context(), &readback, &error);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: window readback failed (%s): %s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
		goto cleanup;
	}

	if (probe_pixel_matches(pixels, target_w, 16u, 16u,
				200u, 40u, 80u, 255u, "solid-inside") &&
			probe_pixel_matches(pixels, target_w, 2u, 2u,
				0u, 0u, 0u, 255u, "background") &&
			probe_pixel_matches(pixels, target_w, 36u, 12u,
				40u, 200u, 80u, 255u, "scissor-inside") &&
			probe_pixel_matches(pixels, target_w, 33u, 12u,
				0u, 0u, 0u, 255u, "scissor-outside")
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
			&& probe_pixel_matches(pixels, target_w, 12u, 40u,
				30u, 180u, 220u, 255u, "quad-explicit") &&
			probe_pixel_matches(pixels, target_w, 24u, 40u,
				30u, 180u, 220u, 255u, "quad-keep-current") &&
			probe_pixel_matches(pixels, target_w, 36u, 40u,
				30u, 180u, 220u, 255u, "vo-explicit") &&
			probe_pixel_matches(pixels, target_w, 48u, 40u,
				30u, 180u, 220u, 255u, "vo-keep-current") &&
			probe_pixel_matches(pixels, target_w, 10u, 49u,
				255u, 220u, 40u, 255u, "fbo-draw-top") &&
			probe_pixel_matches(pixels, target_w, 10u, 54u,
				255u, 0u, 255u, 255u, "fbo-clear-bottom") &&
			probe_pixel_matches(pixels, target_w, 24u, 52u,
				255u, 220u, 40u, 255u, "fbo-gc-after-bind1") &&
			probe_pixel_matches(pixels, target_w, 36u, 52u,
				0u, 255u, 0u, 255u, "shader-fbo-custom") &&
			probe_pixel_matches(pixels, target_w, 48u, 52u,
				255u, 255u, 255u, 255u, "shader-fbo-fallback") &&
			probe_pixel_matches(pixels, target_w, 60u, 52u,
				255u, 255u, 255u, 255u, "shader-n39-source-ok") &&
			probe_pixel_matches(pixels, target_w, 10u, 60u,
				255u, 255u, 255u, 255u, "shader-m1-wrong-ud") &&
			probe_pixel_matches(pixels, target_w, 18u, 60u,
				0u, 255u, 0u, 255u, "shader-n41-posteffects-ok") &&
			probe_pixel_matches(pixels, target_w, 26u, 60u,
				0u, 255u, 0u, 255u, "shader-n40-scratch-ok") &&
			probe_pixel_matches(pixels, target_w, 34u, 60u,
				0u, 255u, 0u, 255u, "shader-m2-selected-green") &&
			probe_pixel_matches(pixels, target_w, 42u, 60u,
				255u, 0u, 0u, 255u, "shader-m2-recompile-red") &&
			probe_pixel_matches(pixels, target_w, 50u, 60u,
				255u, 255u, 255u, 255u, "shader-m2-recompile-fail") &&
			probe_pixel_matches(pixels, target_w, 58u, 60u,
				255u, 255u, 255u, 255u, "shader-m2-switch-bad") &&
			probe_pixel_matches(pixels, target_w, 10u, 30u,
				255u, 128u, 0u, 255u, "map-mo-toscreen") &&
			probe_pixel_matches(pixels, target_w, 18u, 30u,
				255u, 128u, 0u, 255u, "map-toscreen-tile0") &&
			probe_pixel_matches(pixels, target_w, 22u, 30u,
				128u, 0u, 255u, 255u, "map-toscreen-tile1") &&
			probe_pixel_matches(pixels, target_w, 34u, 30u,
				64u, 220u, 160u, 255u, "map-minimap") &&
			probe_pixel_matches(pixels, target_w, 40u, 30u,
				0u, 255u, 255u, 255u, "map-line-grids") &&
			probe_pixel_matches(pixels, target_w, 42u, 30u,
				0u, 0u, 0u, 255u, "map-line-grids-center") &&
			probe_pixel_matches(pixels, target_w, 50u, 30u,
				128u, 0u, 255u, 255u, "map-objects-to-texture") &&
			probe_pixel_matches(pixels, target_w, 58u, 30u,
				0u, 0u, 0u, 255u, "map-line-grids-keep-current-noop") &&
			probe_pixel_matches(pixels, target_w, 28u, 30u,
				0u, 255u, 0u, 255u, "map-n43-seens-visible") &&
			probe_pixel_matches(pixels, target_w, 2u, 30u,
				0u, 0u, 0u, 255u, "map-n43-seens-fog") &&
			probe_pixel_matches(pixels, target_w, 2u, 36u,
				255u, 255u, 0u, 255u, "map-optional-grid-preserves-clear") &&
			probe_pixel_matches(pixels, target_w, 2u, 42u,
				128u, 0u, 255u, 255u, "map-m2-unit1-toscreen-purple") &&
			probe_pixel_matches(pixels, target_w, 2u, 50u,
				255u, 128u, 0u, 255u, "map-m2-unit1-mo-orange") &&
			probe_pixel_matches(pixels, target_w, 2u, 58u,
				0u, 255u, 0u, 255u, "map-m3-default-fbo-after-unit1") &&
			probe_pixel_matches(pixels, target_w, 38u, 20u,
				200u, 100u, 50u, 255u, "misc-n48-particle-ok") &&
			probe_pixel_matches(pixels, target_w, 46u, 20u,
				255u, 0u, 255u, 255u, "misc-m3-web-unit1-resolved") &&
			probe_pixel_matches(pixels, target_w, 54u, 20u,
				255u, 0u, 255u, 255u, "misc-m3-web-unit1-legacy-only") &&
			run_non_gl_redraw_reentrancy_selftest(smoke_window) &&
			run_app_lifecycle_timer_selftest()
#endif
			) {
		printf("[RENDERER] sdl_gpu non-GL compat smoke: ok\n");
		fflush(stdout);
		ok = TRUE;
	}

cleanup:
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	if (smoke_lua) {
		lua_close(smoke_lua);
		smoke_lua = NULL;
	}
#endif
	if (renderer_current_context() &&
			te4_renderer_context_is_frame_active(renderer_current_context())) {
		if (!end_renderer_frame())
			ok = FALSE;
	}
	destroy_renderer_context();
	if (renderer_current_context() != NULL || renderer_has_native_gl()) {
		fprintf(stderr,
			"[RENDERER] sdl_gpu probe smoke: destroy_renderer_context left "
			"active state\n");
		ok = FALSE;
	}
	SDL_DestroyWindow(smoke_window);
	screen_width = saved_screen_width;
	screen_height = saved_screen_height;
	screen_zoom = saved_screen_zoom;
	exit_engine = saved_exit_engine;
	renderer_frame_sequence = saved_frame_sequence;
	gl_tex_white = saved_gl_tex_white;
	return ok;
}

void del_lua_error()
{
	lua_err_type *cur = last_lua_error_head;
	while (cur)
	{
		if (cur->err_msg) free(cur->err_msg);
		if (cur->file) free(cur->file);
		if (cur->func) free(cur->func);

		lua_err_type *ocur = cur;
		cur = cur->next;
		free(ocur);
	}

	last_lua_error_head = NULL;
	last_lua_error_tail = NULL;
}

static void new_lua_error(const char *err)
{
	del_lua_error();

	lua_err_type *cur = calloc(1, sizeof(lua_err_type));
	cur->err_msg = strdup(err);
	cur->next = NULL;

	last_lua_error_head = cur;
	last_lua_error_tail = cur;
}

static void add_lua_error(const char *file, int line, const char *func)
{
	lua_err_type *cur = calloc(1, sizeof(lua_err_type));
	cur->err_msg = NULL;
	cur->file = strdup(file);
	cur->line = line;
	cur->func = strdup(func);
	cur->next = NULL;

	last_lua_error_tail->next = cur;
	last_lua_error_tail = cur;
}

static int traceback (lua_State *L) {
	lua_Debug ar;
	int n = 0;
	printf("Lua Error: %s\n", lua_tostring(L, 1));
	while(lua_getstack(L, n++, &ar)) {
		lua_getinfo(L, "nSl", &ar);
		printf("\tAt %s:%d %s\n", ar.short_src, ar.currentline, ar.name?ar.name:"");
	}

	// Do it again for the lua error popup, if needed
	if (1)
	{
		n = 0;
		new_lua_error(lua_tostring(L, 1));
		while(lua_getstack(L, n++, &ar)) {
			lua_getinfo(L, "nSl", &ar);
			add_lua_error(ar.short_src, ar.currentline, ar.name?ar.name:"");
		}
	}
	fflush(stdout);
	return 1;
}

void stackDump (lua_State *L) {
	int i=lua_gettop(L);
	printf(" ----------------  Stack Dump ----------------\n" );
	while(  i   ) {
		int t = lua_type(L, i);
		switch (t) {
		case LUA_TSTRING:
			printf("%d:`%s'\n", i, lua_tostring(L, i));
			break;
		case LUA_TBOOLEAN:
			printf("%d: %s\n",i,lua_toboolean(L, i) ? "true" : "false");
			break;
		case LUA_TNUMBER:
			printf("%d: %g\n",  i, lua_tonumber(L, i));
			break;
		default:
#if defined(__PTRDIFF_TYPE__)
			if((sizeof(__PTRDIFF_TYPE__) == sizeof(long int)))
			{ printf("%d: %s // %lx\n", i, lua_typename(L, t), (unsigned long int)lua_topointer(L, i)); }
			else
			{ printf("%d: %s // %x\n", i, lua_typename(L, t), (unsigned int)lua_topointer(L, i)); }
#else
			printf("%d: %s // %x\n", i, lua_typename(L, t), lua_topointer(L, i));
#endif
			break;
		}
		i--;
	}
	printf("--------------- Stack Dump Finished ---------------\n" );
	fflush(stdout);
}

int docall (lua_State *L, int narg, int nret)
{
#if 1
	int status;
	int base = lua_gettop(L) - narg;  /* function index */
//	printf("<===%d (%d)\n", base, narg);
	lua_pushcfunction(L, traceback);  /* push traceback function */
	lua_insert(L, base);  /* put it under chunk and args */
	status = lua_pcall(L, narg, nret, base);
	lua_remove(L, base);  /* remove traceback function */
	/* force a complete garbage collection in case of errors */
	if (status != 0) { lua_pop(L, 1); lua_gc(L, LUA_GCCOLLECT, 0); }
//	printf(">===%d (%d) [%d]\n", lua_gettop(L), nret, status);
	if (lua_gettop(L) != nret + (base - 1))
	{
		stackDump(L);
//		assert(0);
		lua_settop(L, base);
	}
	return status;
#else
	int status=0;
	int base = lua_gettop(L) - narg;  /* function index */
	lua_call(L, narg, nret);
	return status;
#endif
}

/* No print function, does .. nothing */
int noprint(lua_State *L)
{
	return 0;
}

// define our data that is passed to our redraw function
typedef struct {
	Uint32 color;
} MainStateData;

static void app_wake_main_loop(void)
{
	SDL_Event wake;

	memset(&wake, 0, sizeof(wake));
	wake.type = SDL_EVENT_USER;
	wake.user.code = 3;
	/* Use SDL_PeepEvents rather than SDL_PushEvent so calling from inside
	 * event_filter() cannot recurse on SDL_event_watchers.lock, while still
	 * waking a main thread blocked in SDL_WaitEvent(). */
	(void)SDL_PeepEvents(&wake, 1, SDL_ADDEVENT,
		SDL_EVENT_FIRST, SDL_EVENT_LAST);
}

static void te4_sync_window_pixel_size(void);

static void process_pending_app_lifecycle(void)
{
	bool now_bg;
	bool resumed_from_bg = false;

	if (!SDL_SetAtomicInt(&app_lifecycle_dirty, 0))
		return;
	if (SDL_SetAtomicInt(&app_low_memory_pending, 0)) {
		fprintf(stderr, "[APP] low memory warning\n");
		if (L != NULL && current_game != LUA_NOREF) {
			int top = lua_gettop(L);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			if (lua_istable(L, -1)) {
				lua_getfield(L, -1, "onLowMemory");
				if (lua_isfunction(L, -1)) {
					lua_pushvalue(L, -2);
					if (lua_pcall(L, 1, 0, 0) != 0) {
						fprintf(stderr, "[APP] game:onLowMemory failed: %s\n",
							lua_isstring(L, -1) ? lua_tostring(L, -1) : "unknown error");
					}
				}
			}
			lua_settop(L, top);
		}
	}
	if (SDL_SetAtomicInt(&app_terminating_pending, 0))
		exit_engine = TRUE;
#ifdef __ANDROID__
	if (SDL_SetAtomicInt(&app_background_pending, 0)) {
		if (L != NULL && current_game != LUA_NOREF) {
			int top = lua_gettop(L);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			if (lua_istable(L, -1)) {
				lua_getfield(L, -1, "onAppBackground");
				if (lua_isfunction(L, -1)) {
					lua_pushvalue(L, -2);
					if (lua_pcall(L, 1, 0, 0) != 0) {
						fprintf(stderr, "[APP] game:onAppBackground failed: %s\n",
							lua_isstring(L, -1) ? lua_tostring(L, -1) : "unknown error");
					}
				}
			}
			lua_settop(L, top);
		}
	}
#endif
	now_bg = (SDL_GetAtomicInt(&renderer_app_backgrounded) != 0);
	if (now_bg != app_was_backgrounded) {
		resumed_from_bg = (app_was_backgrounded && !now_bg);
		app_was_backgrounded = now_bg;
		SDL_SetModState(SDL_KMOD_NONE);
		handleIdleTransition(now_bg ? 1 : 0);
	}
	if (!now_bg) {
		openal_service_pending_resume();
		if (resumed_from_bg) {
			te4_sync_window_pixel_size();
		}
	}
}

static SDL_AtomicInt perf_reset_pending;
static int perf_enabled = -1;
static SDL_AtomicInt perf_enabled_atomic;
static Uint64 perf_freq = 0;
static SDL_AtomicInt perf_redraw_fired;
static SDL_AtomicInt perf_redraw_skip;
static int perf_tick_count = 0;
static double perf_tick_sum = 0.0;
static double perf_tick_max = 0.0;
static int perf_dt_hist[5] = { 0, 0, 0, 0, 0 };
static bool perf_was_waiting = FALSE;
static Uint64 perf_wait_start = 0;

static void init_frame_profile_config(void)
{
	const char *env;

	if (perf_enabled >= 0) return;
	env = SDL_getenv("TE4_FRAME_PROFILE");
	perf_enabled = (env && strcmp(env, "1") == 0) ? 1 : 0;
#ifdef __ANDROID__
	if (!perf_enabled) {
		const char *base = SDL_GetAndroidInternalStoragePath();
		if (base && base[0]) {
			char flag_path[512];
			int n = snprintf(flag_path, sizeof(flag_path),
				"%s/.te4-frame-profile", base);
			if (n > 0 && (size_t)n < sizeof(flag_path) &&
				access(flag_path, F_OK) == 0) {
				perf_enabled = 1;
			}
		}
	}
#endif
	if (perf_enabled) {
		perf_freq = SDL_GetPerformanceFrequency();
		SDL_SetAtomicInt(&perf_enabled_atomic, 1);
	}
}

static bool SDLCALL event_filter(void *userdata, SDL_Event* event)
{
	(void)userdata;
	/* In SDL3, SDL_SendAppEvent() delivers mobile lifecycle events only to
	 * event watchers/filters and does NOT push them onto the event queue.
	 * Record transitions with atomics (no Lua calls here) and enqueue a
	 * wakeup user event (code=3) so the main thread consumes them via
	 * process_pending_app_lifecycle(). */
	switch (event->type)
	{
	case SDL_EVENT_WILL_ENTER_BACKGROUND:
	case SDL_EVENT_DID_ENTER_BACKGROUND:
#ifdef __ANDROID__
		if (event->type == SDL_EVENT_WILL_ENTER_BACKGROUND) {
			SDL_SetAtomicInt(&app_background_pending, 1);
		}
#endif
		pause_openal();
		SDL_SetAtomicInt(&perf_reset_pending, 1);
		SDL_SetAtomicInt(&renderer_app_backgrounded, 1);
		SDL_SetAtomicInt(&app_is_active, 0);
		SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
		app_wake_main_loop();
		return true;
	case SDL_EVENT_WILL_ENTER_FOREGROUND:
		return true;
	case SDL_EVENT_DID_ENTER_FOREGROUND:
		resume_openal();
		SDL_SetAtomicInt(&perf_reset_pending, 1);
		SDL_SetAtomicInt(&renderer_app_backgrounded, 0);
		SDL_SetAtomicInt(&app_is_active, 1);
		SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
		app_wake_main_loop();
		return true;
	case SDL_EVENT_LOW_MEMORY:
		SDL_SetAtomicInt(&app_low_memory_pending, 1);
		SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
		app_wake_main_loop();
		return true;
	case SDL_EVENT_TERMINATING:
		pause_openal();
		SDL_SetAtomicInt(&renderer_app_backgrounded, 1);
		SDL_SetAtomicInt(&app_is_active, 0);
		SDL_SetAtomicInt(&app_terminating_pending, 1);
		SDL_SetAtomicInt(&app_lifecycle_dirty, 1);
		app_wake_main_loop();
		return true;
	default:
		break;
	}
	// Do not allow the user to close without asking the game to know about it
	if (event->type == SDL_EVENT_QUIT && (current_game != LUA_NOREF))
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "onQuit");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		docall(L, 1, 0);

		return false;
	}
	return true;
}
/* Lightweight multi-touch gesture adapter replacing removed SDL2 SDL_MULTIGESTURE. */
#define TE4_MAX_GESTURE_FINGERS 16
typedef struct {
	SDL_TouchID touch_id;
	SDL_FingerID finger_id;
	float x;
	float y;
} Te4GestureFinger;

static Te4GestureFinger te4_gesture_fingers[TE4_MAX_GESTURE_FINGERS];
static int te4_gesture_finger_count = 0;

static float te4_effective_screen_zoom(void)
{
	return (isfinite(screen_zoom) && screen_zoom > 0.0f) ? screen_zoom : 1.0f;
}

static void te4_get_logical_window_size(float *out_w, float *out_h)
{
	int win_w = screen_width;
	int win_h = screen_height;
	float zoom = te4_effective_screen_zoom();
	if (window) {
		int cw = 0, ch = 0;
		if (SDL_GetWindowSize(window, &cw, &ch) && cw > 0 && ch > 0) {
			win_w = cw;
			win_h = ch;
		}
	}
	if (win_w < 0) win_w = 0;
	if (win_h < 0) win_h = 0;
	*out_w = (float)win_w / zoom;
	*out_h = (float)win_h / zoom;
}

static double te4_event_timestamp_ms(Uint64 timestamp_ns)
{
	return (timestamp_ns != 0) ?
		((double)timestamp_ns / 1000000.0) : (double)SDL_GetTicks();
}

static void call_optional_game_method(const char *method)
{
	if (current_game == LUA_NOREF || !L) return;
	lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
	lua_pushstring(L, method);
	lua_gettable(L, -2);
	lua_remove(L, -2);
	if (lua_isfunction(L, -1)) {
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		docall(L, 1, 0);
	} else {
		lua_pop(L, 1);
	}
}

#ifdef __ANDROID__
static void log_android_display_metrics(const char *tag)
{
	int win_w = 0, win_h = 0, px_w = 0, px_h = 0;
	float scale = 1.0f;
	SDL_Rect safe = {0, 0, 0, 0};
	bool has_safe = false;
	int left, top, right, bottom;
	if (!window) return;
	SDL_GetWindowSize(window, &win_w, &win_h);
	SDL_GetWindowSizeInPixels(window, &px_w, &px_h);
	scale = SDL_GetWindowDisplayScale(window);
	has_safe = SDL_GetWindowSafeArea(window, &safe);
	left = has_safe ? safe.x : 0;
	top = has_safe ? safe.y : 0;
	right = has_safe ? (win_w - (safe.x + safe.w)) : 0;
	bottom = has_safe ? (win_h - (safe.y + safe.h)) : 0;
	if (left < 0) left = 0;
	if (top < 0) top = 0;
	if (right < 0) right = 0;
	if (bottom < 0) bottom = 0;
	printf("[DISPLAY] %s window=%dx%d pixel=%dx%d scale=%.3f zoom=%.3f safe_area=(%d,%d,%d,%d) insets=(%d,%d,%d,%d)%s\n",
		tag ? tag : "init", win_w, win_h, px_w, px_h, scale,
		te4_effective_screen_zoom(), safe.x, safe.y, safe.w, safe.h,
		left, top, right, bottom, has_safe ? "" : " (unavailable)");
	fflush(stdout);
}
#endif

static void te4_gesture_emit(int num_fingers, float cx, float cy, float d_theta, float d_dist)
{
	if (current_mousehandler == LUA_NOREF) return;
	lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
	lua_pushstring(L, "receiveTouchGesture");
	lua_gettable(L, -2);
	lua_remove(L, -2);
	lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
	lua_pushnumber(L, num_fingers);
	lua_pushnumber(L, cx);
	lua_pushnumber(L, cy);
	lua_pushnumber(L, d_theta);
	lua_pushnumber(L, d_dist);
	docall(L, 6, 0);
}

static void te4_gesture_on_finger(const SDL_Event *event)
{
	SDL_TouchID tid = event->tfinger.touchID;
	SDL_FingerID fid = event->tfinger.fingerID;
	int i, idx = -1;

	for (i = 0; i < te4_gesture_finger_count; ++i) {
		if (te4_gesture_fingers[i].touch_id == tid &&
			te4_gesture_fingers[i].finger_id == fid) {
			idx = i;
			break;
		}
	}

	if (event->type == SDL_EVENT_FINGER_DOWN) {
		if (idx < 0 && te4_gesture_finger_count < TE4_MAX_GESTURE_FINGERS) {
			idx = te4_gesture_finger_count++;
		}
		if (idx >= 0) {
			te4_gesture_fingers[idx].touch_id = tid;
			te4_gesture_fingers[idx].finger_id = fid;
			te4_gesture_fingers[idx].x = event->tfinger.x;
			te4_gesture_fingers[idx].y = event->tfinger.y;
		}
	} else if (event->type == SDL_EVENT_FINGER_UP ||
		event->type == SDL_EVENT_FINGER_CANCELED) {
		if (idx >= 0) {
			te4_gesture_fingers[idx] = te4_gesture_fingers[--te4_gesture_finger_count];
		}
	} else if (event->type == SDL_EVENT_FINGER_MOTION) {
		if (idx < 0) return;
		float old_x = te4_gesture_fingers[idx].x;
		float old_y = te4_gesture_fingers[idx].y;
		float new_x = event->tfinger.x;
		float new_y = event->tfinger.y;
		int same_touch = 0;
		float old_cx = 0.0f, old_cy = 0.0f;
		for (i = 0; i < te4_gesture_finger_count; ++i) {
			if (te4_gesture_fingers[i].touch_id == tid) {
				old_cx += te4_gesture_fingers[i].x;
				old_cy += te4_gesture_fingers[i].y;
				same_touch++;
			}
		}
		te4_gesture_fingers[idx].x = new_x;
		te4_gesture_fingers[idx].y = new_y;
		if (same_touch >= 2) {
			float logical_w = 0.0f, logical_h = 0.0f;
			te4_get_logical_window_size(&logical_w, &logical_h);
			float new_cx = (old_cx - old_x + new_x) / (float)same_touch;
			float new_cy = (old_cy - old_y + new_y) / (float)same_touch;
			old_cx /= (float)same_touch;
			old_cy /= (float)same_touch;
			float lvx = (old_x - old_cx) * logical_w;
			float lvy = (old_y - old_cy) * logical_h;
			float vx = (new_x - new_cx) * logical_w;
			float vy = (new_y - new_cy) * logical_h;
			float d_dist = sqrtf(vx * vx + vy * vy) - sqrtf(lvx * lvx + lvy * lvy);
			float d_theta = atan2f(vy, vx) - atan2f(lvy, lvx);
			te4_gesture_emit(same_touch, new_cx * logical_w, new_cy * logical_h, d_theta, d_dist);
		}
	}
}



#define MIN(a,b) ((a < b) ? a : b)
#define MAX(a,b) ((a < b) ? b : a)

extern SDL_Cursor *mouse_cursor;
extern SDL_Cursor *mouse_cursor_down;
bool on_event(SDL_Event *event)
{
	switch (event->type) {
	case SDL_EVENT_TEXT_INPUT:
		if (current_keyhandler != LUA_NOREF)
		{
			static Uint64 lastts = 0;
			static char lastc = 0;
			if (browsers_count) { // Somehow CEF3 makes keys sometime arrive duplicated, so prevent that here
				if (event->text.timestamp == lastts) break;
				if ((event->text.timestamp - lastts < SDL_MS_TO_NS(3)) && (lastc == event->text.text[0])) break;
			}
			lastts = event->text.timestamp;
			lastc = event->text.text[0];

			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			lua_pushstring(L, "receiveKey");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			lua_pushnumber(L, 0);

			SDL_Keymod _pKeyState = SDL_GetModState();
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_CTRL) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_SHIFT) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_ALT) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_GUI) ? TRUE : FALSE);

			lua_pushstring(L, event->text.text);
			lua_pushboolean(L, FALSE);
			lua_pushnil(L);
			lua_pushnil(L);
			lua_pushnumber(L, 0);

			docall(L, 11, 0);
		}
		return TRUE;
	case SDL_EVENT_KEY_DOWN:
	case SDL_EVENT_KEY_UP:
		if (current_keyhandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			lua_pushstring(L, "receiveKey");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			int lua_scancode = te4_map_sdl_scancode_to_lua(event->key.scancode);
			lua_pushnumber(L, (lua_Number)lua_scancode);

#ifdef __EMSCRIPTEN__
			/* A browser can deliver keydown and keyup in one animation frame.
			 * Querying current state here loses the modifiers on short chords. */
			SDL_Keymod _pKeyState = event->key.mod;
#else
			SDL_Keymod _pKeyState = SDL_GetModState();
#endif
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_CTRL) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_SHIFT) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_ALT) ? TRUE : FALSE);
			lua_pushboolean(L, (_pKeyState & SDL_KMOD_GUI) ? TRUE : FALSE);

			lua_pushnil(L);
			lua_pushboolean(L, (event->type == SDL_EVENT_KEY_UP) ? TRUE : FALSE);

			/* Convert unicode UCS-2 to UTF8 string */
			if (event->key.key)
			{
				wchar_t wc = event->key.key;

				char buf[4] = {0,0,0,0};
				if (wc < 0x80)
				{
					buf[0] = wc;
				}
				else if (wc < 0x800)
				{
					buf[0] = (0xC0 | wc>>6);
					buf[1] = (0x80 | (wc & 0x3F));
				}
				else
				{
					buf[0] = (0xE0 | wc>>12);
					buf[1] = (0x80 | (wc>>6 & 0x3F));
					buf[2] = (0x80 | (wc & 0x3F));
				}

				lua_pushstring(L, buf);
			}
			else
				lua_pushnil(L);

			lua_pushnil(L);
			lua_pushnumber(L, event->key.key);

			docall(L, 11, 0);
		}
		return TRUE;
	case SDL_EVENT_MOUSE_BUTTON_DOWN:
	case SDL_EVENT_MOUSE_BUTTON_UP:
		if (event->type == SDL_EVENT_MOUSE_BUTTON_DOWN) SDL_SetCursor(mouse_cursor_down);
		else SDL_SetCursor(mouse_cursor);

		if (current_mousehandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveMouse");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			switch (event->button.button)
			{
			case SDL_BUTTON_LEFT:
#if 1
				{
				SDL_Keymod _pKeyState = SDL_GetModState();
				if (_pKeyState & SDL_KMOD_ALT) lua_pushstring(L, "right");
				else lua_pushstring(L, "left");
				}
#else
				lua_pushstring(L, "left");
#endif
				break;
			case SDL_BUTTON_MIDDLE:
				lua_pushstring(L, "middle");
				break;
			case SDL_BUTTON_RIGHT:
				lua_pushstring(L, "right");
				break;
			default:
				lua_pushstring(L, "button");
				lua_pushnumber(L, event->button.button);
				lua_concat(L, 2);
				break;
			}
			float zoom = te4_effective_screen_zoom();
			lua_pushnumber(L, event->button.x / zoom);
			lua_pushnumber(L, event->button.y / zoom);
			lua_pushboolean(L, (event->type == SDL_EVENT_MOUSE_BUTTON_UP) ? TRUE : FALSE);
			docall(L, 5, 0);
		}
		return TRUE;
	case SDL_EVENT_MOUSE_WHEEL:
		if (current_mousehandler != LUA_NOREF)
		{
			float x = 0.0f, y = 0.0f;
			SDL_GetMouseState(&x, &y);

			int i;
			for (i = 0; i <= 1; i++)
			{
				lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
				lua_pushstring(L, "receiveMouse");
				lua_gettable(L, -2);
				lua_remove(L, -2);
				lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
				if (event->wheel.y > 0) lua_pushstring(L, "wheelup");
				else if (event->wheel.y < 0) lua_pushstring(L, "wheeldown");
				else if (event->wheel.x > 0) lua_pushstring(L, "wheelleft");
				else if (event->wheel.x < 0) lua_pushstring(L, "wheelright");
				else lua_pushstring(L, "wheelnone");
				float zoom = te4_effective_screen_zoom();
				lua_pushnumber(L, x / zoom);
				lua_pushnumber(L, y / zoom);
				lua_pushboolean(L, i);
				docall(L, 5, 0);
			}
		}
		return TRUE;
	case SDL_EVENT_MOUSE_MOTION:
	{
		float zoom = te4_effective_screen_zoom();
		mousex = event->motion.x / zoom;
		mousey = event->motion.y / zoom;

		if (current_mousehandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveMouseMotion");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			if (event->motion.state & SDL_BUTTON_MASK(1)) lua_pushstring(L, "left");
			else if (event->motion.state & SDL_BUTTON_MASK(2)) lua_pushstring(L, "middle");
			else if (event->motion.state & SDL_BUTTON_MASK(3)) lua_pushstring(L, "right");
			else if (event->motion.state & SDL_BUTTON_MASK(4)) lua_pushstring(L, "wheelup");
			else if (event->motion.state & SDL_BUTTON_MASK(5)) lua_pushstring(L, "wheeldown");
			else lua_pushstring(L, "none");
			lua_pushnumber(L, event->motion.x / zoom);
			lua_pushnumber(L, event->motion.y / zoom);
			lua_pushnumber(L, event->motion.xrel / zoom);
			lua_pushnumber(L, event->motion.yrel / zoom);
			docall(L, 6, 0);
		}
		return TRUE;
	}
	case SDL_EVENT_FINGER_DOWN:
	case SDL_EVENT_FINGER_UP:
	case SDL_EVENT_FINGER_CANCELED:
		te4_gesture_on_finger(event);
		if (current_mousehandler != LUA_NOREF)
		{
			float logical_w = 0.0f, logical_h = 0.0f;
			te4_get_logical_window_size(&logical_w, &logical_h);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveTouch");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushnumber(L, (lua_Number)event->tfinger.fingerID);
			lua_pushnumber(L, event->tfinger.x * logical_w);
			lua_pushnumber(L, event->tfinger.y * logical_h);
			lua_pushnumber(L, event->tfinger.dx * logical_w);
			lua_pushnumber(L, event->tfinger.dy * logical_h);
			lua_pushnumber(L, event->tfinger.pressure);
			lua_pushboolean(L, (event->type == SDL_EVENT_FINGER_UP) ? TRUE : FALSE);
			lua_pushboolean(L, (event->type == SDL_EVENT_FINGER_CANCELED) ? TRUE : FALSE);
			lua_pushnumber(L, (lua_Number)event->tfinger.touchID);
			lua_pushnumber(L, te4_event_timestamp_ms(event->tfinger.timestamp));
			docall(L, 11, 0);
		}
		return TRUE;
	case SDL_EVENT_FINGER_MOTION:
		if (current_mousehandler != LUA_NOREF)
		{
			float logical_w = 0.0f, logical_h = 0.0f;
			te4_get_logical_window_size(&logical_w, &logical_h);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveTouchMotion");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushnumber(L, (lua_Number)event->tfinger.fingerID);
			lua_pushnumber(L, event->tfinger.x * logical_w);
			lua_pushnumber(L, event->tfinger.y * logical_h);
			lua_pushnumber(L, event->tfinger.dx * logical_w);
			lua_pushnumber(L, event->tfinger.dy * logical_h);
			lua_pushnumber(L, event->tfinger.pressure);
			lua_pushnumber(L, (lua_Number)event->tfinger.touchID);
			lua_pushnumber(L, te4_event_timestamp_ms(event->tfinger.timestamp));
			docall(L, 9, 0);
		}
		te4_gesture_on_finger(event);
		return TRUE;
	/* SDL_MULTIGESTURE was removed in SDL3; emitted from te4_gesture_on_finger(). */
	case SDL_EVENT_JOYSTICK_AXIS_MOTION:
		if (current_mousehandler != LUA_NOREF)
		{
			float v = (float)event->jaxis.value / 32770;
			if (v > -JOY_DEADZONE && v < JOY_DEADZONE) return FALSE;
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveJoyAxis");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushnumber(L, event->jaxis.axis);
			lua_pushnumber(L, MIN(1, MAX(-1, v)));
			docall(L, 3, 0);
		}
		return TRUE;
	case SDL_EVENT_JOYSTICK_BALL_MOTION:
		if (current_mousehandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveJoyBall");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushnumber(L, event->jball.ball);
			lua_pushnumber(L, event->jball.xrel);
			lua_pushnumber(L, event->jball.yrel);
			docall(L, 4, 0);
		}
		return TRUE;
	case SDL_EVENT_JOYSTICK_HAT_MOTION:
		if (current_mousehandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushstring(L, "receiveJoyHat");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_mousehandler);
			lua_pushnumber(L, event->jhat.hat);
			switch (event->jhat.value) {
				case SDL_HAT_UP: lua_pushnumber(L, 8); break;
				case SDL_HAT_DOWN: lua_pushnumber(L, 2); break;
				case SDL_HAT_LEFT: lua_pushnumber(L, 4); break;
				case SDL_HAT_RIGHT: lua_pushnumber(L, 6); break;
				case SDL_HAT_LEFTUP: lua_pushnumber(L, 7); break;
				case SDL_HAT_LEFTDOWN: lua_pushnumber(L, 1); break;
				case SDL_HAT_RIGHTUP: lua_pushnumber(L, 9); break;
				case SDL_HAT_RIGHTDOWN: lua_pushnumber(L, 3); break;
			}
			docall(L, 3, 0);
		}
		return TRUE;
	case SDL_EVENT_JOYSTICK_BUTTON_DOWN:
	case SDL_EVENT_JOYSTICK_BUTTON_UP:
		if (current_mousehandler != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			lua_pushstring(L, "receiveJoyButton");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_keyhandler);
			lua_pushnumber(L, event->jbutton.button);
			lua_pushboolean(L, !event->jbutton.down ? TRUE : FALSE);
			docall(L, 3, 0);
		}
		return TRUE;
	}
	return FALSE;
}

// redraw the screen and update game logics, if any
static bool on_tick(void)
{
	static int Frames = 0, T0 = 0;
	Uint64 tick_t0 = 0;
	bool track_tick = (perf_enabled == 1 && perf_freq > 0);
	bool ok = true;
	if (track_tick) tick_t0 = SDL_GetPerformanceCounter();
	if (current_game != LUA_NOREF)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "tick");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		ok = docall(L, 1, 1) == 0;
		tickPaused = lua_toboolean(L, -1);
		lua_pop(L, 1);
	}
	if (track_tick) {
		Uint64 tick_t1 = SDL_GetPerformanceCounter();
		double tick_ms = (tick_t1 >= tick_t0) ?
			(double)(tick_t1 - tick_t0) * 1000.0 / (double)perf_freq : 0.0;
		perf_tick_sum += tick_ms;
		if (tick_ms > perf_tick_max) perf_tick_max = tick_ms;
		perf_tick_count++;
	}

	/* Gather our frames per second */
	Frames++;
	{
		int t = SDL_GetTicks();
		if (t - T0 >= 10000) {
			float seconds = (t - T0) / 1000.0;
			float fps = Frames / seconds;
//			printf("%d ticks  in %g seconds = %g TPS\n", Frames, seconds, fps);
			T0 = t;
			Frames = 0;
		}
	}
	return ok;
}

static bool renderer_try_mouse_drag_quad(const float vertices[2 * 4], const float texcoords[2 * 4], const float colors[4 * 4]);
void call_draw(int nb_keyframes)
{
	if (draw_waiting(L)) return;

	if (nb_keyframes > 30) nb_keyframes = 30;

	// Notify the particles threads that there are new keyframes
	if (!anims_paused) thread_particle_new_keyframes(nb_keyframes);

	if (current_game != LUA_NOREF)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "display");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushnumber(L, (nb_keyframes < 0) ? 0 : nb_keyframes);
		docall(L, 2, 0);
	}

	/* Mouse pointer */
	if (mouse_drag_tex ||
			(!renderer_has_native_gl() && mouse_drag_tex_ref != LUA_NOREF))
	{
		GLfloat texcoords[2*4] = {
			0, 0,
			0, 1,
			1, 1,
			1, 0,
		};
		GLfloat colors[4*4] = {
			1, 1, 1, 0.6,
			1, 1, 1, 0.6,
			1, 1, 1, 0.6,
			1, 1, 1, 0.6,
		};

		int x = mousex;
		int y = mousey;
		int w = mouse_drag_w / 2;
		int h = mouse_drag_h / 2;
		if (renderer_has_native_gl())
			tglBindTexture(GL_TEXTURE_2D, mouse_drag_tex);

		GLfloat vertices[2*4] = {
			x - w, y - h,
			x - w, y + h,
			x + w, y + h,
			x + w, y - h,
		};
		if (!renderer_try_mouse_drag_quad(vertices, texcoords, colors)) {
			if (renderer_has_native_gl()) {
				glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
				glColorPointer(4, GL_FLOAT, 0, colors);
				glVertexPointer(2, GL_FLOAT, 0, vertices);
				glDrawArrays(GL_QUADS, 0, 4);
			} else if (renderer_fbo_scope &&
					te4_renderer_legacy_fbo_scope_depth(renderer_fbo_scope) != 0) {
				te4_renderer_legacy_fbo_scope_skip_optional_draw(
					renderer_fbo_scope,
					"mouse-drag quad fell back without native rendering");
			}
		}
	}
}

long total_keyframes = 0;
static bool renderer_window_is_drawable(void)
{
	int px_w = 0, px_h = 0;

	if (!window || !renderer_context)
		return FALSE;
	if (SDL_GetAtomicInt(&renderer_app_backgrounded) != 0)
		return FALSE;
	if ((SDL_GetWindowFlags(window) & SDL_WINDOW_MINIMIZED) != 0)
		return FALSE;
	if (!SDL_GetWindowSizeInPixels(window, &px_w, &px_h) ||
		px_w <= 0 || px_h <= 0)
		return FALSE;
	return TRUE;
}

static bool renderer_redraw_is_reentrant(void)
{
	return on_redraw_in_progress ||
		(renderer_context &&
		 te4_renderer_context_is_frame_active(renderer_context));
}

void on_redraw()
{
	if (renderer_redraw_is_reentrant()) {
		if (!on_redraw_reentrancy_logged) {
			on_redraw_reentrancy_logged = TRUE;
			fprintf(stderr,
				"[RENDERER] ignoring reentrant on_redraw() while a frame is already active\n");
		}
		return;
	}
	static int Frames = 0;
	static int T0     = 0;
	static uint64_t keyframe_last_ns = 0u;
	static double keyframe_accum = 0.0;
	int fixed_keyframes = 0;
	int fixed_frame_millis = 0;
	bool fixed_capture_timing = FALSE;
	static Uint64 perf_prev_frame = 0;
	static double perf_dt_samples[256];
	static int perf_dt_count = 0;
	static double perf_draw_sum = 0.0;
	static double perf_draw_max = 0.0;
	static double perf_end_sum = 0.0;
	static double perf_end_max = 0.0;
	static int perf_timed_frames = 0;
	Uint64 perf_t0 = 0;
	Uint64 perf_t1 = 0;
	Uint64 perf_t2 = 0;
	bool perf_active = FALSE;

	if (perf_enabled < 0) init_frame_profile_config();

#ifdef TE4_RENDERER_CAPTURE_RUNNER
	/* Golden capture owns a virtual 30 Hz timeline.  Until the runner sees
	 * the first ordinary frame with a current game, both clocks stay at zero;
	 * normal builds and realtime capture keep the historical FPS estimator. */
	fixed_capture_timing = te4_renderer_capture_advance_fixed_timing(
		anims_paused, &fixed_keyframes, &fixed_frame_millis) != 0;
#endif

	/* Gather our frames per second */
	if (fixed_capture_timing) {
		cur_frame_tick = fixed_frame_millis;
	} else {
		Frames++;
	}
	bool window_drawable = renderer_window_is_drawable();
	if (!fixed_capture_timing && !is_waiting()) {
		int t = SDL_GetTicks();
		if (!anims_paused) cur_frame_tick = t - frame_tick_paused_time;
		if (perf_enabled && perf_was_waiting) {
			if (perf_freq > 0 && perf_wait_start > 0) {
				Uint64 now = SDL_GetPerformanceCounter();
				if (now >= perf_wait_start) {
					double wait_ms = (double)(now - perf_wait_start) * 1000.0 /
						(double)perf_freq;
					if (wait_ms > 50.0)
						printf("[PERF-WAIT] wait_ms=%.1f\n", wait_ms);
				}
			}
			perf_was_waiting = FALSE;
			perf_wait_start = 0;
		}
		if (perf_enabled && SDL_CompareAndSwapAtomicInt(&perf_reset_pending, 1, 0)) {
			perf_prev_frame = 0;
			perf_dt_count = 0;
			perf_draw_sum = 0.0;
			perf_draw_max = 0.0;
			perf_end_sum = 0.0;
			perf_end_max = 0.0;
			perf_timed_frames = 0;
			(void)SDL_SetAtomicInt(&perf_redraw_fired, 0);
			(void)SDL_SetAtomicInt(&perf_redraw_skip, 0);
			perf_tick_count = 0;
			perf_tick_sum = 0.0;
			perf_tick_max = 0.0;
			memset(perf_dt_hist, 0, sizeof(perf_dt_hist));
		}
		if (t - T0 >= 1000) {
			float seconds = (t - T0) / 1000.0;
			float fps = Frames / seconds;
			(void)fps;
			if (perf_enabled) {
				int fired = SDL_SetAtomicInt(&perf_redraw_fired, 0);
				int skip = SDL_SetAtomicInt(&perf_redraw_skip, 0);
				if (window_drawable && perf_timed_frames > 0 && perf_dt_count > 0) {
					for (int i = 1; i < perf_dt_count; ++i) {
						double key = perf_dt_samples[i];
						int j = i - 1;
						while (j >= 0 && perf_dt_samples[j] > key) {
							perf_dt_samples[j + 1] = perf_dt_samples[j];
							--j;
						}
						perf_dt_samples[j + 1] = key;
					}
					double p50 = perf_dt_samples[(perf_dt_count - 1) * 50 / 100];
					double p90 = perf_dt_samples[(perf_dt_count - 1) * 90 / 100];
					double p99 = perf_dt_samples[(perf_dt_count - 1) * 99 / 100];
					double pmax = perf_dt_samples[perf_dt_count - 1];
					double tick_avg = perf_tick_count > 0 ?
						perf_tick_sum / (double)perf_tick_count : 0.0;
					printf("[PERF] %d frames in %.2fs = %.1f FPS (req=%d) | dt p50=%.1f p90=%.1f p99=%.1f max=%.1f ms | draw avg=%.1f max=%.1f ms | end avg=%.1f max=%.1f ms | fired=%d skip=%d | tick n=%d avg=%.2f max=%.2f ms | hist=[%d,%d,%d,%d,%d]\n",
						Frames, seconds, fps, requested_fps,
						p50, p90, p99, pmax,
						perf_draw_sum / (double)perf_timed_frames, perf_draw_max,
						perf_end_sum / (double)perf_timed_frames, perf_end_max,
						fired, skip,
						perf_tick_count, tick_avg, perf_tick_max,
						perf_dt_hist[0], perf_dt_hist[1], perf_dt_hist[2],
						perf_dt_hist[3], perf_dt_hist[4]);
				}
				perf_tick_count = 0;
				perf_tick_sum = 0.0;
				perf_tick_max = 0.0;
				memset(perf_dt_hist, 0, sizeof(perf_dt_hist));
			}
			perf_dt_count = 0;
			perf_draw_sum = 0.0;
			perf_draw_max = 0.0;
			perf_end_sum = 0.0;
			perf_end_max = 0.0;
			perf_timed_frames = 0;
			T0 = t;
			Frames = 0;
		}
	}
	else if (!fixed_capture_timing)
	{
		// If we are waiting we ignore the fact that we are losing time, this way we never try to "catch up" later
		if (perf_enabled) {
			if (!perf_was_waiting && perf_freq > 0) {
				perf_was_waiting = TRUE;
				perf_wait_start = SDL_GetPerformanceCounter();
			}
			(void)SDL_SetAtomicInt(&perf_redraw_fired, 0);
			(void)SDL_SetAtomicInt(&perf_redraw_skip, 0);
			perf_tick_count = 0;
			perf_tick_sum = 0.0;
			perf_tick_max = 0.0;
			memset(perf_dt_hist, 0, sizeof(perf_dt_hist));
		}
		perf_prev_frame = 0;
		perf_dt_count = 0;
		perf_draw_sum = 0.0;
		perf_draw_max = 0.0;
		perf_end_sum = 0.0;
		perf_end_max = 0.0;
		perf_timed_frames = 0;
		T0 = SDL_GetTicks();
		Frames = 0;
		(void)te4_advance_keyframe_clock(0u, &keyframe_last_ns, &keyframe_accum, TRUE);
	}

	if (!window_drawable) {
		perf_prev_frame = 0;
		if (!fixed_capture_timing) {
			(void)te4_advance_keyframe_clock(0u, &keyframe_last_ns, &keyframe_accum, TRUE);
		}
		return;
	}
	on_redraw_in_progress = TRUE;
	if (!begin_renderer_frame(current_redraw_type == redraw_type_normal)) {
		on_redraw_in_progress = FALSE;
		perf_prev_frame = 0;
		return;
	}
	if (!reset_renderer_legacy_window_state()) {
		perf_prev_frame = 0;
		close_failed_renderer_frame("legacy frame state reset");
		on_redraw_in_progress = FALSE;
		return;
	}
	if (!fixed_capture_timing && !is_waiting() && perf_enabled && perf_freq > 0) {
		Uint64 now = SDL_GetPerformanceCounter();
		if (perf_prev_frame > 0 && now >= perf_prev_frame) {
			double dt_ms = (double)(now - perf_prev_frame) * 1000.0 /
				(double)perf_freq;
			if (perf_dt_count < 256)
				perf_dt_samples[perf_dt_count++] = dt_ms;
			if (dt_ms <= 16.0) perf_dt_hist[0]++;
			else if (dt_ms <= 24.0) perf_dt_hist[1]++;
			else if (dt_ms <= 34.0) perf_dt_hist[2]++;
			else if (dt_ms <= 50.0) perf_dt_hist[3]++;
			else perf_dt_hist[4]++;
		}
		perf_prev_frame = now;
		perf_active = TRUE;
	}

	int draw_keyframes;
	if (fixed_capture_timing) {
		draw_keyframes = fixed_keyframes;
	} else if (is_waiting()) {
		draw_keyframes = te4_advance_keyframe_clock(
			0u, &keyframe_last_ns, &keyframe_accum, TRUE);
	} else {
		draw_keyframes = te4_advance_keyframe_clock(
			(uint64_t)SDL_GetTicksNS(), &keyframe_last_ns, &keyframe_accum, FALSE);
	}
	total_keyframes += draw_keyframes;
	if (perf_active) perf_t0 = SDL_GetPerformanceCounter();
	call_draw(draw_keyframes);
	if (perf_active) perf_t1 = SDL_GetPerformanceCounter();

	if (!renderer_unwind_leaked_fbo_scopes()) {
		close_failed_renderer_frame("leaked FBO scope unwind");
		on_redraw_in_progress = FALSE;
		return;
	}
	if (!end_renderer_frame()) {
		on_redraw_in_progress = FALSE;
		return;
	}
	on_redraw_in_progress = FALSE;

	if (perf_active && perf_freq > 0) {
		perf_t2 = SDL_GetPerformanceCounter();
		double draw_ms = (perf_t1 >= perf_t0) ?
			(double)(perf_t1 - perf_t0) * 1000.0 / (double)perf_freq : 0.0;
		double end_ms = (perf_t2 >= perf_t1) ?
			(double)(perf_t2 - perf_t1) * 1000.0 / (double)perf_freq : 0.0;
		perf_draw_sum += draw_ms;
		if (draw_ms > perf_draw_max) perf_draw_max = draw_ms;
		perf_end_sum += end_ms;
		if (end_ms > perf_end_max) perf_end_max = end_ms;
		perf_timed_frames++;
	}

#ifdef STEAM_TE4
	if (!no_steam) te4_steam_callbacks();
#endif
#ifdef DISCORD_TE4
	extern void te4_discord_update();
	te4_discord_update();
#endif
	if (te4_web_update) te4_web_update(L);
}

void redraw_now(redraw_type_t rtype)
{
	redraw_type_t prev_redraw_type;
	bool changed_gamma = FALSE;

	if (renderer_redraw_is_reentrant()) {
		if (!on_redraw_reentrancy_logged) {
			on_redraw_reentrancy_logged = TRUE;
			fprintf(stderr,
				"[RENDERER] ignoring reentrant redraw_now(%d) while a frame is already active\n",
				(int)rtype);
		}
		return;
	}

	if (rtype == redraw_type_savefile_screenshot)
	{
		if (current_game != LUA_NOREF)
		{
			// current_game:setFullscreenShaderGamma(1)
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			lua_pushstring(L, "setFullscreenShaderGamma");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			lua_pushnumber(L, 1);
			docall(L, 2, 0);
			changed_gamma = TRUE;
		}
	}

	prev_redraw_type = current_redraw_type;
	current_redraw_type = rtype;
	on_redraw();
	current_redraw_type = prev_redraw_type;

	if (changed_gamma)
	{
		// current_game:setFullscreenShaderGamma(gamma_correction)
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "setFullscreenShaderGamma");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushnumber(L, gamma_correction);
		docall(L, 2, 0);
	}
}

redraw_type_t get_current_redraw_type()
{
	return current_redraw_type;
}

void pass_command_args(int argc, char *argv[])
{
	int i;

	if (current_game != LUA_NOREF)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "commandLineArgs");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_newtable(L);

		for (i = 1; i <= argc; i++)
		{
			lua_pushnumber(L, i);
			lua_pushstring(L, argv[i]);
			lua_settable(L, -3);
		}
		docall(L, 2, 0);
	}
}

static Uint64 compute_next_redraw_interval_ns(Uint64 *next_deadline_ns,
	Uint64 period_ns, Uint64 now_ns)
{
	if (period_ns == 0u) period_ns = 1u;
	if (!next_deadline_ns) return period_ns;
	if (*next_deadline_ns == 0u || *next_deadline_ns > UINT64_MAX - period_ns) {
		*next_deadline_ns = (now_ns <= UINT64_MAX - period_ns) ?
			(now_ns + period_ns) : UINT64_MAX;
	} else {
		*next_deadline_ns += period_ns;
	}
	if (*next_deadline_ns <= now_ns) {
		/* Jump straight past missed deadlines to avoid a catch-up burst. */
		*next_deadline_ns = (now_ns <= UINT64_MAX - period_ns) ?
			(now_ns + period_ns) : UINT64_MAX;
	}
	return (*next_deadline_ns > now_ns) ? (*next_deadline_ns - now_ns) : 1u;
}

static void clear_redraw_pending_for_dequeue(void)
{
	/* Clear the queued-event flag right when dequeuing, BEFORE on_redraw()
	 * runs, so a timer tick arriving during an in-flight frame (e.g. 17 ms
	 * vs 16.67 ms) can coalesce at most one follow-up redraw event instead of
	 * dropping all the way to 32 ms. */
	(void)SDL_CompareAndSwapAtomicInt(&redraw_pending, 1, 0);
}

static bool display_timer_try_enter(void)
{
	for (;;) {
		int cur = SDL_GetAtomicInt(&display_timer_admit);
		if (cur < 0 || cur == INT_MAX) return FALSE;
		if (SDL_CompareAndSwapAtomicInt(&display_timer_admit, cur, cur + 1))
			return TRUE;
	}
}

static void display_timer_leave(void)
{
	(void)SDL_AddAtomicInt(&display_timer_admit, -1);
}

static void destroy_display_timer_and_lock(void)
{
	SDL_TimerID old_id = 0;

	SDL_SetAtomicInt(&redraw_pending, -1);
	for (;;) {
		int cur = SDL_GetAtomicInt(&display_timer_admit);
		int stopped = (int)((Uint32)cur | (Uint32)INT_MIN);
		if (cur == stopped ||
			SDL_CompareAndSwapAtomicInt(&display_timer_admit, cur, stopped))
			break;
	}
	if (renderingLock) {
		SDL_LockMutex(renderingLock);
		old_id = display_timer_id;
		display_timer_id = 0;
		display_timer_period_ns = 0;
		display_timer_next_deadline_ns = 0;
#ifdef __EMSCRIPTEN__
		emscripten_redraw_enabled = FALSE;
		emscripten_redraw_next_ns = 0;
#endif
		SDL_UnlockMutex(renderingLock);
	}
	/* Remove outside renderingLock, then drain all admitted callbacks. */
	if (old_id) SDL_RemoveTimer(old_id);
	while (((Uint32)SDL_GetAtomicInt(&display_timer_admit) &
			~(Uint32)INT_MIN) != 0u) {
		SDL_Delay(1);
	}
	if (renderingLock) {
		SDL_DestroyMutex(renderingLock);
		renderingLock = NULL;
	}
}

Uint64 SDLCALL redraw_timer(void *param, SDL_TimerID timerID, Uint64 interval)
{
	Uint64 next_interval;
	(void)param;

	if (!display_timer_try_enter())
		return 0u;
	if (SDL_GetAtomicInt(&redraw_pending) < 0) {
		display_timer_leave();
		return 0u;
	}

	/* Validate timerID and compute next deadline BEFORE pushing any event,
	 * keeping renderingLock off during SDL_PushEvent(). setupDisplayTimer()
	 * publishes display_timer_id before releasing renderingLock so even an
	 * ultra-early first callback observes the active ID. */
	if (timerID != 0) {
		Uint64 now_ns = SDL_GetTicksNS();
		Uint64 effective_period_ns;
		SDL_LockMutex(renderingLock);
		if (timerID != display_timer_id) {
			SDL_UnlockMutex(renderingLock);
			display_timer_leave();
			return 0u;
		}
		effective_period_ns = display_timer_period_ns > 0u ? display_timer_period_ns : interval;
#ifdef __ANDROID__
		{
			int cap = SDL_GetAtomicInt(&android_fg_fps_cap);
			if (cap > 0 && requested_fps > cap &&
				(android_last_user_input_ns == 0u ||
				 now_ns < android_last_user_input_ns ||
				 (now_ns - android_last_user_input_ns) >= 1500000000ULL)) {
				Uint64 cap_period_ns = 1000000000ULL / (Uint64)cap;
				if (cap_period_ns > effective_period_ns) {
					effective_period_ns = cap_period_ns;
				}
				android_fg_active_cap = cap;
			} else {
				android_fg_active_cap = 0;
			}
		}
#endif
		next_interval = compute_next_redraw_interval_ns(
			&display_timer_next_deadline_ns,
			effective_period_ns,
			now_ns);
		SDL_UnlockMutex(renderingLock);
	} else {
		next_interval = interval > 0u ? interval : 1u;
	}

	if (SDL_GetAtomicInt(&app_is_active) != 0) {
		int track_perf = SDL_GetAtomicInt(&perf_enabled_atomic);
		if (track_perf) (void)SDL_AddAtomicInt(&perf_redraw_fired, 1);
		if (SDL_CompareAndSwapAtomicInt(&redraw_pending, 0, 1)) {
			SDL_Event event;
			memset(&event, 0, sizeof(event));
			event.type = SDL_EVENT_USER;
			event.user.code = 0;
			if (!SDL_PushEvent(&event))
				(void)SDL_CompareAndSwapAtomicInt(&redraw_pending, 1, 0);
		} else if (track_perf && SDL_GetAtomicInt(&redraw_pending) > 0) {
			(void)SDL_AddAtomicInt(&perf_redraw_skip, 1);
		}
	}

	display_timer_leave();
	return next_interval > 0u ? next_interval : 1u;
}

Uint32 SDLCALL realtime_timer(void *param, SDL_TimerID timerID, Uint32 interval)
{
	SDL_Event event;
	SDL_UserEvent userevent;

	/* In this example, our callback pushes an SDL_EVENT_USER event
	 into the queue, and causes ourself to be called again at the
	 same interval: */

	userevent.type = SDL_EVENT_USER;
	userevent.code = 2;
	userevent.data1 = NULL;
	userevent.data2 = NULL;

	event.type = SDL_EVENT_USER;
	event.user = userevent;

	// Grab the realtime lock and see if a tick should be requested.
	SDL_LockMutex(realtimeLock);
	// If there is no realtime tick pending, request one.  Otherwise, ignore.
	if (!realtime_pending && SDL_GetAtomicInt(&app_is_active) != 0) {
		if (SDL_PushEvent(&event))
			realtime_pending = 1;
	}
	SDL_UnlockMutex(realtimeLock);

	return(interval);
}

static void consume_redraw_timer_event(void)
{
	/* Always clear pending before running on_redraw() (and even when
	 * backgrounded) so timers cannot stall on resume and an in-flight frame
	 * allows at most 1 follow-up redraw event to be queued. */
	clear_redraw_pending_for_dequeue();
	if (!exit_engine && SDL_GetAtomicInt(&app_is_active) != 0) {
		bool redraw_ready = TRUE;
		current_redraw_type = redraw_type_normal;
#ifdef TE4_RENDERER_CAPTURE_RUNNER
		if (te4_renderer_capture_enabled() &&
			te4_renderer_capture_prepare_normal_redraw(L,
				current_game) != 0) {
			renderer_capture_exit_code = 1;
			exit_engine = TRUE;
			redraw_ready = FALSE;
		}
#endif
		if (redraw_ready) on_redraw();
#ifdef TE4_RENDERER_CAPTURE_RUNNER
		if (redraw_ready && !exit_engine &&
			te4_renderer_capture_enabled()) {
			int capture_status =
				te4_renderer_capture_after_redraw(L,
					current_game, renderer_context, window,
					screen_width, screen_height, screen_zoom,
					&total_keyframes);
			if (capture_status != 0) {
				renderer_capture_exit_code =
					capture_status > 0 ? 0 : 1;
				exit_engine = TRUE;
			}
		}
#endif
	}
}

static void consume_realtime_timer_event(void)
{
	if (SDL_GetAtomicInt(&app_is_active) != 0)
		on_tick();
	SDL_LockMutex(realtimeLock);
	realtime_pending = 0;
	SDL_UnlockMutex(realtimeLock);
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
static bool SDLCALL reject_all_events_filter(void *userdata, SDL_Event *event)
{
	(void)userdata;
	(void)event;
	return false;
}

static int SDLCALL deferred_foreground_wake_thread(void *userdata)
{
	SDL_Event ev;
	(void)userdata;
	SDL_Delay(15);
	memset(&ev, 0, sizeof(ev));
	ev.type = SDL_EVENT_DID_ENTER_FOREGROUND;
	(void)event_filter(NULL, &ev);
	return 0;
}

static bool run_app_lifecycle_timer_selftest(void)
{
	SDL_Event ev;
	bool ok = TRUE;
	bool saved_exit = exit_engine;
	bool saved_was_bg = app_was_backgrounded;
	int saved_active = SDL_GetAtomicInt(&app_is_active);
	int saved_bg = SDL_GetAtomicInt(&renderer_app_backgrounded);
	int saved_perf_reset = SDL_GetAtomicInt(&perf_reset_pending);
	int saved_perf_atomic = SDL_GetAtomicInt(&perf_enabled_atomic);
	int saved_fired = SDL_GetAtomicInt(&perf_redraw_fired);
	int saved_skip = SDL_GetAtomicInt(&perf_redraw_skip);
	int saved_admit = SDL_GetAtomicInt(&display_timer_admit);
	SDL_TimerID saved_timer_id = display_timer_id;
	int saw_redraw = 0, saw_tick = 0, saw_wake = 0;
	int selftest_opened_audio = 0;

	/* 0. N83/N124: SDL3 AC/media scancode remapping is injective and matches Key.lua. */
	if (te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_NEXT_TRACK) != 258 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_PREVIOUS_TRACK) != 259 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_STOP) != 260 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_PLAY) != 261 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_SELECT) != 263 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_SEARCH) != 268 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_HOME) != 269 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_BACK) != 270 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_FORWARD) != 271 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_STOP) != 272 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_REFRESH) != 273 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_BOOKMARKS) != 274 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_EJECT) != 281 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_SLEEP) != 282 ||
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_A) != (int)SDL_SCANCODE_A) {
		fprintf(stderr,
			"[SELFTEST] scancode: remap mismatch (home=%d back=%d eject=%d stop=%d)\n",
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_HOME),
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_AC_BACK),
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_EJECT),
			te4_map_sdl_scancode_to_lua(SDL_SCANCODE_MEDIA_STOP));
		return FALSE;
	}
	{
		int seen[SDL_SCANCODE_COUNT];
		int sc;
		for (sc = 0; sc < SDL_SCANCODE_COUNT; ++sc) seen[sc] = -1;
		for (sc = 0; sc < SDL_SCANCODE_COUNT; ++sc) {
			int mapped = te4_map_sdl_scancode_to_lua((SDL_Scancode)sc);
			if (sc != 0 && mapped == 0) {
				fprintf(stderr, "[SELFTEST] scancode: %d mapped to 0\n", sc);
				return FALSE;
			}
			if (mapped == 0) continue;
			if (mapped < 0 || mapped >= SDL_SCANCODE_COUNT) {
				fprintf(stderr, "[SELFTEST] scancode: out of range %d -> %d\n", sc, mapped);
				return FALSE;
			}
			if (seen[mapped] != -1) {
				fprintf(stderr, "[SELFTEST] scancode: collision %d and %d -> %d\n", seen[mapped], sc, mapped);
				return FALSE;
			}
			seen[mapped] = sc;
		}
	}

	/* Drain any prior events and start from a clean active state. */
	while (SDL_PollEvent(&ev)) {}
	SDL_SetAtomicInt(&app_is_active, 1);
	SDL_SetAtomicInt(&renderer_app_backgrounded, 0);
	SDL_SetAtomicInt(&app_low_memory_pending, 0);
	SDL_SetAtomicInt(&app_terminating_pending, 0);
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	app_was_backgrounded = FALSE;
	SDL_SetAtomicInt(&redraw_pending, 0);
	SDL_SetAtomicInt(&display_timer_admit, 0);
	SDL_LockMutex(realtimeLock);
	realtime_pending = 0;
	SDL_UnlockMutex(realtimeLock);

	/* 1. Active timers enqueue redraw (0) and tick (2) and set pending. */
	(void)redraw_timer(NULL, 0, 16666667ULL);
	(void)realtime_timer(NULL, 0, 33);
	if (!SDL_GetAtomicInt(&redraw_pending) || !realtime_pending) {
		fprintf(stderr, "[SELFTEST] lifecycle: active timers did not set pending\n");
		ok = FALSE;
		goto done;
	}

	/* 2. Background transition via watcher sets atomics and queues wakeup (3). */
	memset(&ev, 0, sizeof(ev));
	ev.type = SDL_EVENT_WILL_ENTER_BACKGROUND;
	(void)event_filter(NULL, &ev);
	if (SDL_GetAtomicInt(&app_is_active) != 0 ||
			SDL_GetAtomicInt(&renderer_app_backgrounded) != 1 ||
			SDL_GetAtomicInt(&app_lifecycle_dirty) != 1) {
		fprintf(stderr, "[SELFTEST] lifecycle: background atomics not updated\n");
		ok = FALSE;
		goto done;
	}
	process_pending_app_lifecycle();
	if (SDL_GetAtomicInt(&app_lifecycle_dirty) != 0 || !app_was_backgrounded) {
		fprintf(stderr, "[SELFTEST] lifecycle: background transition not consumed\n");
		ok = FALSE;
		goto done;
	}

	/* 3. Drain queued events while backgrounded via production consumers. */
	while (SDL_PollEvent(&ev)) {
		if (ev.type == SDL_EVENT_USER && ev.user.code == 0) {
			++saw_redraw;
			consume_redraw_timer_event();
		} else if (ev.type == SDL_EVENT_USER && ev.user.code == 2) {
			++saw_tick;
			consume_realtime_timer_event();
		} else if (ev.type == SDL_EVENT_USER && ev.user.code == 3) {
			++saw_wake;
		}
	}
	if (saw_redraw != 1 || saw_tick != 1 || saw_wake < 1 ||
			SDL_GetAtomicInt(&redraw_pending) != 0 || realtime_pending != 0) {
		fprintf(stderr,
			"[SELFTEST] lifecycle: background drain mismatch "
			"(r=%d t=%d w=%d rp=%d tp=%d)\n",
			saw_redraw, saw_tick, saw_wake,
			SDL_GetAtomicInt(&redraw_pending), realtime_pending);
		ok = FALSE;
		goto done;
	}

	/* 4. Timers firing while backgrounded must not set pending. */
	(void)redraw_timer(NULL, 0, 16666667ULL);
	(void)realtime_timer(NULL, 0, 33);
	if (SDL_GetAtomicInt(&redraw_pending) != 0 || realtime_pending != 0) {
		fprintf(stderr, "[SELFTEST] lifecycle: timer fired while backgrounded\n");
		ok = FALSE;
		goto done;
	}

	/* 5. Foreground transition from another thread wakes SDL_WaitEventTimeout. */
	{
		Uint64 deadline;
		SDL_Thread *waker;
		bool woke = FALSE;
		while (SDL_PollEvent(&ev)) {}
		waker = SDL_CreateThread(
			deferred_foreground_wake_thread, "te4-wake-test", NULL);
		if (!waker) {
			fprintf(stderr, "[SELFTEST] lifecycle: failed to create wake thread\n");
			ok = FALSE;
			goto done;
		}
		deadline = SDL_GetTicks() + 1000u;
		while (!woke) {
			Uint64 now = SDL_GetTicks();
			if (now >= deadline) break;
			if (!SDL_WaitEventTimeout(&ev, (Sint32)(deadline - now))) break;
			if (ev.type == SDL_EVENT_USER && ev.user.code == 3) {
				woke = TRUE;
			}
		}
		SDL_WaitThread(waker, NULL);
		if (!woke) {
			fprintf(stderr,
				"[SELFTEST] lifecycle: SDL_WaitEventTimeout did not receive code=3 wake\n");
			ok = FALSE;
			goto done;
		}
	}
	process_pending_app_lifecycle();
	if (SDL_GetAtomicInt(&app_is_active) != 1 ||
			SDL_GetAtomicInt(&renderer_app_backgrounded) != 0 ||
			app_was_backgrounded) {
		fprintf(stderr, "[SELFTEST] lifecycle: foreground transition failed\n");
		ok = FALSE;
		goto done;
	}
	while (SDL_PollEvent(&ev)) {}
	(void)redraw_timer(NULL, 0, 16666667ULL);
	(void)realtime_timer(NULL, 0, 33);
	if (SDL_GetAtomicInt(&redraw_pending) != 1 || realtime_pending != 1) {
		fprintf(stderr, "[SELFTEST] lifecycle: timers stalled after resume\n");
		ok = FALSE;
		goto done;
	}

	/* 6. Failed SDL_PushEvent must not leave pending stuck at 1. */
	while (SDL_PollEvent(&ev)) {}
	SDL_SetAtomicInt(&redraw_pending, 0);
	SDL_SetEventFilter(reject_all_events_filter, NULL);
	(void)redraw_timer(NULL, 0, 16666667ULL);
	SDL_SetEventFilter(NULL, NULL);
	if (SDL_GetAtomicInt(&redraw_pending) != 0) {
		fprintf(stderr, "[SELFTEST] lifecycle: rejected push set redraw_pending\n");
		ok = FALSE;
		goto done;
	}

	/* 7. Low-memory and terminating events propagate via process_pending. */
	memset(&ev, 0, sizeof(ev));
	ev.type = SDL_EVENT_LOW_MEMORY;
	(void)event_filter(NULL, &ev);
	ev.type = SDL_EVENT_TERMINATING;
	(void)event_filter(NULL, &ev);
	exit_engine = FALSE;
	process_pending_app_lifecycle();
	if (!exit_engine || SDL_GetAtomicInt(&app_low_memory_pending) != 0 ||
			SDL_GetAtomicInt(&app_terminating_pending) != 0) {
		fprintf(stderr, "[SELFTEST] lifecycle: low-memory/terminating failed\n");
		ok = FALSE;
		goto done;
	}

	/* 8. Batch 34b: dequeue clears redraw_pending before on_redraw(), allowing
	 * at most 1 follow-up redraw to queue while in flight and coalescing more. */
	{
		int queued = 0;
		int fired;
		int skip;
		while (SDL_PollEvent(&ev)) {}
		SDL_SetAtomicInt(&app_is_active, 1);
		SDL_SetAtomicInt(&redraw_pending, 0);
		SDL_SetAtomicInt(&perf_enabled_atomic, 1);
		SDL_SetAtomicInt(&perf_redraw_fired, 0);
		SDL_SetAtomicInt(&perf_redraw_skip, 0);
		(void)redraw_timer(NULL, 0, 16666667ULL);
		if (SDL_GetAtomicInt(&redraw_pending) != 1) {
			fprintf(stderr, "[SELFTEST] lifecycle: initial redraw not queued\n");
			ok = FALSE;
			goto done;
		}
		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_EVENT_USER && ev.user.code == 0) ++queued;
		}
		clear_redraw_pending_for_dequeue();
		if (queued != 1 || SDL_GetAtomicInt(&redraw_pending) != 0) {
			fprintf(stderr, "[SELFTEST] lifecycle: dequeue did not clear pending (q=%d rp=%d)\n",
				queued, SDL_GetAtomicInt(&redraw_pending));
			ok = FALSE;
			goto done;
		}
		/* Simulate 3 timer ticks while on_redraw() is executing. */
		(void)redraw_timer(NULL, 0, 16666667ULL);
		(void)redraw_timer(NULL, 0, 16666667ULL);
		(void)redraw_timer(NULL, 0, 16666667ULL);
		queued = 0;
		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_EVENT_USER && ev.user.code == 0) ++queued;
		}
		fired = SDL_GetAtomicInt(&perf_redraw_fired);
		skip = SDL_GetAtomicInt(&perf_redraw_skip);
		if (queued != 1 || SDL_GetAtomicInt(&redraw_pending) != 1 ||
				fired != 4 || skip != 2) {
			fprintf(stderr,
				"[SELFTEST] lifecycle: in-flight coalesce mismatch (q=%d rp=%d fired=%d skip=%d)\n",
				queued, SDL_GetAtomicInt(&redraw_pending), fired, skip);
			ok = FALSE;
			goto done;
		}
		/* Background suppression check while perf tracking is active. */
		SDL_SetAtomicInt(&redraw_pending, 0);
		SDL_SetAtomicInt(&app_is_active, 0);
		(void)redraw_timer(NULL, 0, 16666667ULL);
		if (SDL_GetAtomicInt(&redraw_pending) != 0 ||
				SDL_GetAtomicInt(&perf_redraw_fired) != 4) {
			fprintf(stderr, "[SELFTEST] lifecycle: background tick was not suppressed\n");
			ok = FALSE;
			goto done;
		}
		SDL_SetAtomicInt(&app_is_active, 1);
		(void)redraw_timer(NULL, 0, 16666667ULL);
		if (SDL_GetAtomicInt(&redraw_pending) != 1) {
			fprintf(stderr, "[SELFTEST] lifecycle: resume tick did not enqueue\n");
			ok = FALSE;
			goto done;
		}
	}

	/* 9. Batch 34b: monotonic nanosecond deadline progression (no drift/burst). */
	{
		const Uint64 p60 = 1000000000ULL / 60ULL;
		const Uint64 p30 = 1000000000ULL / 30ULL;
		Uint64 dl = 100000000ULL + p60;
		Uint64 iv = compute_next_redraw_interval_ns(&dl, p60, 100000000ULL + p60);
		if (iv != p60 || dl != 100000000ULL + 2ULL * p60) {
			fprintf(stderr, "[SELFTEST] lifecycle: 60 FPS exact deadline mismatch\n");
			ok = FALSE;
			goto done;
		}
		/* Slightly early wakeup preserves absolute deadline without drift. */
		dl = 500000000ULL + p30;
		iv = compute_next_redraw_interval_ns(&dl, p30, dl - 500000ULL);
		if (iv != p30 + 500000ULL) {
			fprintf(stderr, "[SELFTEST] lifecycle: 30 FPS early wakeup drifted\n");
			ok = FALSE;
			goto done;
		}
		/* Missed multiple periods: jump straight to now + period (no burst). */
		{
			Uint64 now_over = dl + 3ULL * p60 + 12345ULL;
			iv = compute_next_redraw_interval_ns(&dl, p60, now_over);
			if (iv != p60 || dl != now_over + p60) {
				fprintf(stderr, "[SELFTEST] lifecycle: overrun did not skip burst\n");
				ok = FALSE;
				goto done;
			}
		}
		/* Saturation at UINT64_MAX still returns >= 1 ns (never cancels). */
		dl = UINT64_MAX;
		iv = compute_next_redraw_interval_ns(&dl, p60, UINT64_MAX);
		if (iv != 1ULL) {
			fprintf(stderr, "[SELFTEST] lifecycle: UINT64_MAX returned 0\n");
			ok = FALSE;
			goto done;
		}
	}

	/* 10. Batch 34b M1: stale timerID rejected before push; STOPPED latch
	 * rejects immediately without pushing or touching renderingLock. */
	{
		Uint64 ret;
		int queued = 0;
		while (SDL_PollEvent(&ev)) {}
		SDL_SetAtomicInt(&app_is_active, 1);
		SDL_SetAtomicInt(&redraw_pending, 0);
		SDL_SetAtomicInt(&display_timer_admit, 0);
		SDL_SetAtomicInt(&perf_enabled_atomic, 1);
		SDL_SetAtomicInt(&perf_redraw_fired, 0);
		SDL_LockMutex(renderingLock);
		display_timer_id = 123u;
		SDL_UnlockMutex(renderingLock);
		ret = redraw_timer(NULL, 999u, 16666667ULL);
		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_EVENT_USER && ev.user.code == 0) ++queued;
		}
		if (ret != 0ULL || queued != 0 ||
				SDL_GetAtomicInt(&redraw_pending) != 0 ||
				SDL_GetAtomicInt(&perf_redraw_fired) != 0 ||
				SDL_GetAtomicInt(&display_timer_admit) != 0) {
			fprintf(stderr,
				"[SELFTEST] lifecycle: stale timerID not rejected (ret=%llu q=%d rp=%d fired=%d admit=%d)\n",
				(unsigned long long)ret, queued,
				SDL_GetAtomicInt(&redraw_pending),
				SDL_GetAtomicInt(&perf_redraw_fired),
				SDL_GetAtomicInt(&display_timer_admit));
			ok = FALSE;
			goto done;
		}
		SDL_SetAtomicInt(&display_timer_admit, INT_MIN);
		ret = redraw_timer(NULL, 123u, 16666667ULL);
		queued = 0;
		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_EVENT_USER && ev.user.code == 0) ++queued;
		}
		if (ret != 0ULL || queued != 0 ||
				SDL_GetAtomicInt(&redraw_pending) != 0 ||
				SDL_GetAtomicInt(&perf_redraw_fired) != 0 ||
				SDL_GetAtomicInt(&display_timer_admit) != INT_MIN) {
			fprintf(stderr,
				"[SELFTEST] lifecycle: STOPPED latch did not reject (ret=%llu q=%d rp=%d admit=%d)\n",
				(unsigned long long)ret, queued,
				SDL_GetAtomicInt(&redraw_pending),
				SDL_GetAtomicInt(&display_timer_admit));
			ok = FALSE;
			goto done;
		}
	}

	/* 11. Batch 41: OpenAL background pause/resume lifecycle (uninitialized safety + idempotency + cross-thread resume). */
	{
		memset(&ev, 0, sizeof(ev));
		ev.type = SDL_EVENT_WILL_ENTER_BACKGROUND;
		(void)event_filter(NULL, &ev);
		if (openal_is_background_paused() != 0) {
			fprintf(stderr, "[SELFTEST] audio: uninitialized background pause reported paused\n");
			ok = FALSE;
			goto done;
		}
		ev.type = SDL_EVENT_DID_ENTER_FOREGROUND;
		(void)event_filter(NULL, &ev);
		if (openal_is_background_paused() != 0) {
			fprintf(stderr, "[SELFTEST] audio: uninitialized foreground resume reported paused\n");
			ok = FALSE;
			goto done;
		}
		if (init_openal()) {
			SDL_Thread *waker;
			selftest_opened_audio = 1;
			if (openal_is_background_paused() != 0) {
				fprintf(stderr, "[SELFTEST] audio: newly initialized OpenAL reported paused\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_WILL_ENTER_BACKGROUND;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 1) {
				fprintf(stderr, "[SELFTEST] audio: WILL_ENTER_BACKGROUND did not pause OpenAL\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_DID_ENTER_BACKGROUND;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 1) {
				fprintf(stderr, "[SELFTEST] audio: duplicate DID_ENTER_BACKGROUND broke pause state\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_WILL_ENTER_FOREGROUND;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 1) {
				fprintf(stderr, "[SELFTEST] audio: WILL_ENTER_FOREGROUND resumed OpenAL prematurely\n");
				ok = FALSE;
				goto done;
			}
			waker = SDL_CreateThread(deferred_foreground_wake_thread, "te4-audio-wake", NULL);
			if (!waker) {
				fprintf(stderr, "[SELFTEST] audio: failed to create foreground wake thread\n");
				ok = FALSE;
				goto done;
			}
			SDL_WaitThread(waker, NULL);
			if (openal_is_background_paused() != 0) {
				fprintf(stderr, "[SELFTEST] audio: cross-thread DID_ENTER_FOREGROUND did not resume OpenAL\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_DID_ENTER_FOREGROUND;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 0) {
				fprintf(stderr, "[SELFTEST] audio: duplicate DID_ENTER_FOREGROUND broke resumed state\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_TERMINATING;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 1) {
				fprintf(stderr, "[SELFTEST] audio: TERMINATING did not pause OpenAL\n");
				ok = FALSE;
				goto done;
			}
			resume_openal();
			if (!openal_selftest_audio_lifecycle()) {
				ok = FALSE;
				goto done;
			}
			deinit_openal();
			selftest_opened_audio = 0;
			if (openal_is_background_paused() != 0) {
				fprintf(stderr, "[SELFTEST] audio: deinit_openal did not clear paused state\n");
				ok = FALSE;
				goto done;
			}
			ev.type = SDL_EVENT_WILL_ENTER_BACKGROUND;
			(void)event_filter(NULL, &ev);
			if (openal_is_background_paused() != 0) {
				fprintf(stderr, "[SELFTEST] audio: post-deinit pause reported paused\n");
				ok = FALSE;
				goto done;
			}
		}
	}

done:
	if (selftest_opened_audio) {
		deinit_openal();
		selftest_opened_audio = 0;
	}
	while (SDL_PollEvent(&ev)) {}
	SDL_LockMutex(renderingLock);
	display_timer_id = saved_timer_id;
	SDL_UnlockMutex(renderingLock);
	SDL_SetAtomicInt(&display_timer_admit, saved_admit);
	SDL_SetAtomicInt(&redraw_pending, 0);
	SDL_SetAtomicInt(&perf_enabled_atomic, saved_perf_atomic);
	SDL_SetAtomicInt(&perf_redraw_fired, saved_fired);
	SDL_SetAtomicInt(&perf_redraw_skip, saved_skip);
	SDL_LockMutex(realtimeLock);
	realtime_pending = 0;
	SDL_UnlockMutex(realtimeLock);
	SDL_SetAtomicInt(&app_is_active, saved_active);
	SDL_SetAtomicInt(&renderer_app_backgrounded, saved_bg);
	SDL_SetAtomicInt(&perf_reset_pending, saved_perf_reset);
	SDL_SetAtomicInt(&app_low_memory_pending, 0);
	SDL_SetAtomicInt(&app_terminating_pending, 0);
	SDL_SetAtomicInt(&app_lifecycle_dirty, 0);
	app_was_backgrounded = saved_was_bg;
	exit_engine = saved_exit;
	return ok;
}
#endif

// Calls the lua music callback
void on_music_stop()
{
	if (current_game != LUA_NOREF)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "onMusicStop");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		if (lua_isfunction(L, -1))
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			docall(L, 1, 0);
		}
		else
			lua_pop(L, 1);
	}
}

// Setup realtime
void setupRealtime(float freq)
{
	SDL_LockMutex(realtimeLock);

	if (!freq)
	{
		if (realtime_timer_id) SDL_RemoveTimer(realtime_timer_id);
		realtime_timer_id = 0;
		printf("[ENGINE] Switching to turn based\n");
	}
	else
	{
		float interval = 1000 / freq;
		if (realtime_timer_id) SDL_RemoveTimer(realtime_timer_id);
		realtime_timer_id = SDL_AddTimer((int)interval, realtime_timer, NULL);
		printf("[ENGINE] Switching to realtime, interval %d ms\n", (int)interval);
	}
	
	SDL_UnlockMutex(realtimeLock);
	
}

#ifdef __ANDROID__
static SDL_AtomicInt last_notified_android_fps = { 0 };

static bool te4_android_set_preferred_refresh_rate(int target_fps)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	jobject activity = NULL;
	jclass cls = NULL;
	jmethodID mid = NULL;
	bool ok = FALSE;

	if (!env) return FALSE;
	activity = (jobject)SDL_GetAndroidActivity();
	if (!activity || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	mid = (*env)->GetMethodID(env, cls, "setPreferredRefreshRate", "(I)V");
	if (!mid || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	(*env)->CallVoidMethod(env, activity, mid, (jint)target_fps);
	if ((*env)->ExceptionCheck(env)) {
		(*env)->ExceptionClear(env);
	} else {
		ok = TRUE;
	}

done:
	if (cls) (*env)->DeleteLocalRef(env, cls);
	if (activity) (*env)->DeleteLocalRef(env, activity);
	return ok;
}
#endif

static void setupDisplayTimerInternal(int fps, bool log_change)
{
	SDL_TimerID old_id = 0;
	Uint64 period_ns;
	Uint64 now_ns;
	int prev_fps;

	if (!renderingLock || SDL_GetAtomicInt(&display_timer_admit) < 0)
		return;
	if (fps <= 0) fps = 1;
	period_ns = 1000000000ULL / (Uint64)fps;
	if (period_ns == 0u) period_ns = 1u;

	SDL_LockMutex(renderingLock);
	old_id = display_timer_id;
	display_timer_id = 0;
	prev_fps = requested_fps;
	SDL_UnlockMutex(renderingLock);

	/* Remove outside renderingLock so an in-flight callback cannot deadlock. */
	if (old_id) SDL_RemoveTimer(old_id);

	now_ns = SDL_GetTicksNS();
	SDL_LockMutex(renderingLock);
	requested_fps = fps;
	display_timer_period_ns = period_ns;
	display_timer_next_deadline_ns = (now_ns <= UINT64_MAX - period_ns) ?
		(now_ns + period_ns) : UINT64_MAX;
#ifdef __EMSCRIPTEN__
	/* Pace browser redraws directly from requestAnimationFrame in engine_step()
	 * rather than SDL_AddTimerNS (emscripten_set_timeout), avoiding integer-ms
	 * phase aliasing and browser timer deferral during touch/input gestures. */
	emscripten_redraw_enabled = TRUE;
	emscripten_redraw_next_ns = 0;
#else
	display_timer_id = SDL_AddTimerNS(period_ns, redraw_timer, NULL);
	if (!display_timer_id) {
		fprintf(stderr, "[ENGINE] SDL_AddTimerNS failed for %d FPS: %s\n",
			fps, SDL_GetError());
	}
#endif
	SDL_UnlockMutex(renderingLock);

#ifdef __ANDROID__
	/* Only negotiate Android Window/Surface refresh rate on real target FPS
	 * changes (log_change == TRUE), never on adaptive foreground throttle wake
	 * or temporary focus-idle transitions, to avoid LTPO display flicker. */
	if (log_change) {
		int android_fps = fps;
		if (android_fps < 1) android_fps = 1;
		if (android_fps > 240) android_fps = 240;
		if (android_fps != SDL_GetAtomicInt(&last_notified_android_fps)) {
			if (te4_android_set_preferred_refresh_rate(android_fps)) {
				(void)SDL_SetAtomicInt(&last_notified_android_fps, android_fps);
			}
		}
	}
#endif

	if (log_change || prev_fps != fps) {
		printf("[ENGINE] Setting requested FPS to %d (%.2f ms)\n",
			fps, (double)period_ns / 1000000.0);
	}
}

void setupDisplayTimer(int fps)
{
	setupDisplayTimerInternal(fps, TRUE);
}

#ifdef __ANDROID__
static void te4_android_wake_from_fg_throttle(void)
{
	int wake_fps = 0;
	if (renderingLock) {
		SDL_LockMutex(renderingLock);
		if (display_timer_id && requested_fps > 0) {
			wake_fps = requested_fps;
		}
		SDL_UnlockMutex(renderingLock);
	}
	if (wake_fps > 0) {
		setupDisplayTimerInternal(wake_fps, FALSE);
	}
	if (SDL_GetAtomicInt(&app_is_active) != 0 &&
		SDL_CompareAndSwapAtomicInt(&redraw_pending, 0, 1)) {
		SDL_Event ev;
		memset(&ev, 0, sizeof(ev));
		ev.type = SDL_EVENT_USER;
		ev.user.code = 0;
		if (!SDL_PushEvent(&ev)) {
			(void)SDL_CompareAndSwapAtomicInt(&redraw_pending, 1, 0);
		}
	}
}

static void te4_android_note_user_input(void)
{
	bool was_throttled = FALSE;
	if (!renderingLock) return;
	SDL_LockMutex(renderingLock);
	android_last_user_input_ns = SDL_GetTicksNS();
	if (android_fg_active_cap > 0) {
		was_throttled = TRUE;
		android_fg_active_cap = 0;
	}
	SDL_UnlockMutex(renderingLock);
	if (was_throttled) {
		te4_android_wake_from_fg_throttle();
	}
}
#endif

void te4_set_android_foreground_fps_cap(int cap)
{
#ifdef __ANDROID__
	bool need_wake = FALSE;
	if (cap < 0) cap = 0;
	if (cap > 240) cap = 240;
	SDL_SetAtomicInt(&android_fg_fps_cap, cap);
	if (cap == 0 && renderingLock) {
		SDL_LockMutex(renderingLock);
		if (android_fg_active_cap > 0) {
			android_fg_active_cap = 0;
			need_wake = TRUE;
		}
		SDL_UnlockMutex(renderingLock);
		if (need_wake) {
			te4_android_wake_from_fg_throttle();
		}
	}
#else
	(void)cap;
#endif
}


/* general OpenGL initialization function */
int initGL()
{
	if (!renderer_has_native_gl()) return TRUE;

	/* Set the background black */
	tglClearColor( 0.0f, 0.0f, 0.0f, 1.0f );

	/* Depth buffer setup */
	glClearDepth( 1.0f );

	/* The Type Of Depth Test To Do */
	glDepthFunc(GL_LEQUAL);

	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA);

	glEnableClientState(GL_VERTEX_ARRAY);
	glEnableClientState(GL_TEXTURE_COORD_ARRAY);
	glEnableClientState(GL_COLOR_ARRAY);

	return( TRUE );
}

int resizeWindow(int width, int height)
{
	/* Height / width ration */
	GLfloat ratio;

	if (!renderer_has_native_gl()) {
		uint32_t queried = te4_renderer_context_max_texture_size(renderer_current_context());
		if (queried > 0u) {
			if (queried < 2048u) queried = 2048u;
			else if (queried > 16384u) queried = 16384u;
			max_texture_size = (int)queried;
		} else {
			max_texture_size = 4096;
		}
		printf("[RENDERER] non-GL backend max texture size: %d\n",
			max_texture_size);
		return TRUE;
	}

	initGL();

	/* Protect against a divide by zero */
	if ( height == 0 )
		height = 1;

	ratio = ( GLfloat )width / ( GLfloat )height;

//	tglActiveTexture(GL_TEXTURE0);
	glEnable(GL_TEXTURE_2D);

	/* Setup our viewport in drawable pixels (handles async fullscreen and HiDPI). */
	{
		int vp_w = width, vp_h = height;
		if (window) {
			int px_w = 0, px_h = 0;
			if (SDL_GetWindowSizeInPixels(window, &px_w, &px_h) && px_w > 0 && px_h > 0) {
				vp_w = px_w; vp_h = px_h;
			}
		}
		glViewport( 0, 0, ( GLsizei )vp_w, ( GLsizei )vp_h );
	}

	/* change to the projection matrix and set our viewing volume. */
	glMatrixMode(GL_PROJECTION);
	glLoadIdentity();

	/* Set our perspective */
	//gluPerspective( 45.0f, ratio, 0.1f, 100.0f );
	glOrtho(0, width / screen_zoom, height / screen_zoom, 0, -1001, 1001);

	/* Make sure we're chaning the model view and not the projection */
	glMatrixMode( GL_MODELVIEW );

	/* Reset The View */
	glLoadIdentity( );

//TSDL2	SDL_SetGamma(gamma_correction, gamma_correction, gamma_correction);

	glGetIntegerv(GL_MAX_TEXTURE_SIZE, &max_texture_size);
	printf("OpenGL max texture size: %d\n", max_texture_size);


	return( TRUE );
}

/* @see main.h#resizeNeedsNewWindow */
extern bool resizeNeedsNewWindow(int w, int h, bool fullscreen, bool borderless)
{
#if defined(__ANDROID__) || defined(__EMSCRIPTEN__)
	/* Android and browsers each own a single surface across resizes. */
	(void)w; (void)h; (void)fullscreen; (void)borderless;
	return FALSE;
#else
	/* Note: w and h currently not a factor */
	bool newWindowNeeded = window && ( (is_borderless && !borderless)
										|| (!is_borderless && borderless) );
	return (newWindowNeeded);
#endif
}

/* @see main.h#do_move */
void do_move(int w, int h) {
	/* Save the origin in case a window needs to be remade later. */
	if (!ignore_window_change_pos) {
		start_xpos = w;
		start_ypos = h;
	} else {
		// w = start_xpos;
		h = start_ypos;
	}

	/* Can't move a fullscreen SDL window in one go.*/
	if (is_fullscreen) {
		/* Drop out of fullscreen so we can move the window. */
		SDL_SetWindowFullscreen(window, false);

	}

	/* Move the window */
	SDL_SetWindowPosition(window, w, h);

	/* Jump back into fullscreen if necessary */
	if (is_fullscreen) {
		if (SDL_SetWindowFullscreen(window, true)) {
			/* Fullscreen change successful */
			is_fullscreen = true;

		} else {
			/* Error switching fullscreen mode */
			printf("[DO MOVE] Unable to return window"
					" to fullscreen mode:  %s\n", SDL_GetError());
			SDL_ClearError();
		}

	}

}

static SDL_WindowID last_px_window_id = 0;
static int last_px_w = 0, last_px_h = 0;

static void reset_window_pixel_size_cache(void)
{
	last_px_window_id = 0;
	last_px_w = 0;
	last_px_h = 0;
}

static void te4_sync_window_pixel_size(void)
{
	SDL_WindowID cur_win_id;
	int aw = 0, ah = 0, px_w = 0, px_h = 0;
	bool got_size, got_px, changed, px_changed;

	if (!window) return;
	cur_win_id = SDL_GetWindowID(window);
	got_size = SDL_GetWindowSize(window, &aw, &ah) && aw > 0 && ah > 0;
	got_px = SDL_GetWindowSizeInPixels(window, &px_w, &px_h) && px_w > 0 && px_h > 0;
	if (cur_win_id != last_px_window_id) {
		last_px_window_id = cur_win_id;
		last_px_w = 0;
		last_px_h = 0;
	}
	if (!got_size) return;
	changed = (aw != screen_width || ah != screen_height);
	px_changed = (!got_px || px_w != last_px_w || px_h != last_px_h);
	if (got_px) { last_px_w = px_w; last_px_h = px_h; }
	if (changed || px_changed) {
		screen_width = aw;
		screen_height = ah;
		resizeWindow(aw, ah);
	}
	if ((changed || px_changed) && L && current_game != LUA_NOREF) {
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		lua_pushstring(L, "onResolutionChange");
		lua_gettable(L, -2);
		lua_remove(L, -2);
		lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
		docall(L, 1, 0);
	}
}

#ifdef __ANDROID__
static void te4_android_report_fatal_graphics_error(const char *reason)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	jobject activity = NULL;
	jclass cls = NULL;
	jmethodID mid = NULL;
	jstring jreason = NULL;

	if (!env) return;
	activity = (jobject)SDL_GetAndroidActivity();
	if (!activity || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	mid = (*env)->GetStaticMethodID(env, cls,
		"reportFatalGraphicsError", "(Ljava/lang/String;)V");
	if (!mid || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	jreason = (*env)->NewStringUTF(env,
		(reason && reason[0]) ? reason : "Unknown Vulkan initialization error");
	if (!jreason || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	(*env)->CallStaticVoidMethod(env, cls, mid, jreason);
	if ((*env)->ExceptionCheck(env)) {
		(*env)->ExceptionClear(env);
	}
cleanup:
	if (jreason) (*env)->DeleteLocalRef(env, jreason);
	if (cls) (*env)->DeleteLocalRef(env, cls);
	if (activity) (*env)->DeleteLocalRef(env, activity);
}
#endif

/* @see main.h#do_resize */
static bool startup_do_resize_in_progress = FALSE;
static int startup_do_resize_exit_code = 0;

static void do_resize_abort_or_exit(void)
{
	if (startup_do_resize_in_progress) {
		startup_do_resize_exit_code = 1;
		return;
	}
	exit(1);
}

void do_resize(int w, int h, bool fullscreen, bool borderless, float zoom)
{
	/* Temporary width, height (since SDL might reject our resize) */
	int aw = (w > 0) ? w : 1, ah = (h > 0) ? h : 1;
	int mustPushEvent = 0;
	int mustCreateIconSurface = 0;
	SDL_Event fsEvent;

#ifdef TE4_RENDERER_CAPTURE_RUNNER
	/* Golden capture pins the OS window independently of saved preferences and
	 * desktop modes.  This is a debug-only harness policy, not a Lua-visible
	 * Renderer or backend concept. */
	if (te4_renderer_capture_fixed_window_extent(&w, &h)) {
		fullscreen = FALSE;
		borderless = FALSE;
	}
#endif

	screen_zoom = zoom;

	printf("[DO RESIZE] Requested: %dx%d (%d, %d); zoom %d%%\n", w, h, fullscreen, borderless, (int)(zoom * 100));

	/* See if we need to reinitialize the window */
	if (resizeNeedsNewWindow(w, h, fullscreen, borderless)) {
		bool had_native_gl = renderer_has_native_gl() || maincontext != NULL;
		/* Destroy the current window */
		destroy_renderer_context();
		if (maincontext) SDL_GL_DestroyContext(maincontext);
		if (window) SDL_DestroyWindow(window);
		maincontext = 0;
		window = 0;
		if (had_native_gl) te4_renderer_opengl_legacy_cache_reset();
		reset_window_pixel_size_cache();
		screen_width = 0;
		screen_height = 0;
		/* Clean up the old window icon */
		SDL_DestroySurface(windowIconSurface);
		windowIconSurface = 0;
		/* Signal a new icon needs to be created. */
		mustCreateIconSurface = 1;
	}

	/* If there is no current window, we have to make one and initialize */
	if (!window) {
#ifndef __EMSCRIPTEN__
		static bool auto_sdl_gpu_probed = FALSE;
		static bool auto_sdl_gpu_available = FALSE;
#endif
		bool use_sdl_gpu = FALSE;
		bool use_native_gl;
		Uint64 visibility_flag = 0;
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
		if (renderer_lua_facade_selftest)
			visibility_flag = SDL_WINDOW_HIDDEN;
#endif
		{
			const char *hidden_env = getenv("TE4_RENDERER_HIDDEN_WINDOW");
			if (hidden_env && hidden_env[0] != '\0' &&
					strcmp(hidden_env, "0") != 0)
				visibility_flag = SDL_WINDOW_HIDDEN;
		}
#ifdef __EMSCRIPTEN__
		/* WebGL owns the canvas directly. SDL supplies input and sizing. */
		use_native_gl = FALSE;
#else
#ifdef __ANDROID__
		/* Android owns a single ANativeWindow; skip creating a throwaway 64x64
		 * hidden probe window and claim the real fullscreen window directly. */
		use_sdl_gpu = (requested_renderer_backend != TE4_REQUESTED_BACKEND_OPENGL);
		fullscreen = TRUE;
#else
		if (requested_renderer_backend == TE4_REQUESTED_BACKEND_SDL_GPU ||
				requested_renderer_backend == TE4_REQUESTED_BACKEND_AUTO) {
			if (requested_renderer_backend == TE4_REQUESTED_BACKEND_SDL_GPU ||
					!auto_sdl_gpu_probed) {
				te4_renderer_backend_info probe_info;
				te4_renderer_status probe_status = TE4_RENDERER_OK;
				te4_renderer_error probe_error;
				if (probe_sdl_gpu_backend(&probe_info, &probe_status,
						&probe_error)) {
					log_renderer_backend_info_fields("probed backend",
						"sdl-gpu", &probe_info);
					use_sdl_gpu = TRUE;
					if (requested_renderer_backend ==
							TE4_REQUESTED_BACKEND_AUTO) {
						auto_sdl_gpu_available = TRUE;
						printf("[RENDERER] auto mode: using sdl_gpu backend.\n");
					}
				} else {
					fprintf(stderr,
						"[RENDERER] sdl_gpu initialization failed (%s): %s\n",
						te4_renderer_status_name(probe_status),
						probe_error.message[0] ? probe_error.message :
						"no diagnostic");
					if (requested_renderer_backend ==
							TE4_REQUESTED_BACKEND_SDL_GPU) {
						fprintf(stderr,
							"[RENDERER] explicit --renderer=sdl_gpu requested; "
							"not falling back to opengl.\n");
#ifdef __ANDROID__
						te4_android_report_fatal_graphics_error(
							probe_error.message[0] ? probe_error.message :
							"SDL_GPU/Vulkan probe failed");
#endif
						do_resize_abort_or_exit();
						return;
					}
					auto_sdl_gpu_available = FALSE;
#if TE4_RENDERER_HAS_NATIVE_GL
					printf("[RENDERER] auto mode: falling back to opengl "
						"backend.\n");
#else
					fprintf(stderr,
						"[RENDERER] sdl_gpu initialization failed and OpenGL "
						"backend is disabled in this build.\n");
#ifdef __ANDROID__
					te4_android_report_fatal_graphics_error(
						probe_error.message[0] ? probe_error.message :
						"SDL_GPU/Vulkan initialization failed");
#endif
					do_resize_abort_or_exit();
					return;
#endif
				}
				if (requested_renderer_backend == TE4_REQUESTED_BACKEND_AUTO)
					auto_sdl_gpu_probed = TRUE;
			} else {
				use_sdl_gpu = auto_sdl_gpu_available;
			}
		}
#endif
#if TE4_RENDERER_HAS_NATIVE_GL
	retry_window_create:
#endif
		use_native_gl = !use_sdl_gpu;
#endif
		if (use_native_gl) {
#if !TE4_RENDERER_HAS_NATIVE_GL
			fprintf(stderr,
				"[RENDERER] OpenGL backend is disabled in this build "
				"(TE4_RENDERER_HAS_NATIVE_GL=0).\n");
			do_resize_abort_or_exit();
			return;
#else
			/* GL attributes must be configured before the window/context exists. */
			if (!SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1)) {
				fprintf(stderr, "Unable to enable OpenGL double buffering: %s\n", SDL_GetError());
				do_resize_abort_or_exit();
				return;
			}
#endif
		}

		window = SDL_CreateWindow("TE4", w, h,
				visibility_flag
				| (use_native_gl ? SDL_WINDOW_OPENGL : 0)
				| (!borderless ? SDL_WINDOW_RESIZABLE : 0)
				| (fullscreen ? SDL_WINDOW_FULLSCREEN : 0)
				| (borderless ? SDL_WINDOW_BORDERLESS : 0)
		);
		if (window != NULL && (start_xpos != -1 || start_ypos != -1)) {
			SDL_SetWindowPosition(window,
				(start_xpos == -1) ? SDL_WINDOWPOS_CENTERED : start_xpos,
				(start_ypos == -1) ? SDL_WINDOWPOS_CENTERED : start_ypos);
		}
		if (window==NULL) {
			printf("error opening screen: %s\n", SDL_GetError());
			if (use_sdl_gpu) {
#if TE4_RENDERER_HAS_NATIVE_GL
				if (requested_renderer_backend == TE4_REQUESTED_BACKEND_AUTO) {
					auto_sdl_gpu_available = FALSE;
					use_sdl_gpu = FALSE;
					printf("[RENDERER] auto mode: sdl_gpu window creation "
						"failed; falling back to opengl backend.\n");
					goto retry_window_create;
				}
#endif
				fprintf(stderr,
					"[RENDERER] explicit --renderer=sdl_gpu requested; "
					"not falling back to opengl.\n");
			}
#ifdef __ANDROID__
			te4_android_report_fatal_graphics_error(
				SDL_GetError()[0] ? SDL_GetError() :
				"SDL_GPU/Vulkan context creation failed");
#endif
			do_resize_abort_or_exit();
			return;
		}
		is_fullscreen = fullscreen;
		is_borderless = borderless;
		if (use_native_gl) {
			maincontext = SDL_GL_CreateContext(window);
			if (!maincontext) {
				fprintf(stderr, "Unable to create OpenGL context: %s\n", SDL_GetError());
				SDL_DestroyWindow(window);
				window = NULL;
				do_resize_abort_or_exit();
				return;
			}
			if (!SDL_GL_MakeCurrent(window, maincontext)) {
				fprintf(stderr, "Unable to activate OpenGL context: %s\n", SDL_GetError());
				SDL_GL_DestroyContext(maincontext);
				SDL_DestroyWindow(window);
				maincontext = NULL;
				window = NULL;
				do_resize_abort_or_exit();
				return;
			}
			++renderer_gl_context_generation;
			te4_renderer_opengl_legacy_cache_reset();
			GLenum glew_error = glewInit();
			if (glew_error != GLEW_OK) {
				fprintf(stderr, "Unable to initialize GLEW: %s\n", glewGetErrorString(glew_error));
				SDL_GL_DestroyContext(maincontext);
				SDL_DestroyWindow(window);
				maincontext = NULL;
				window = NULL;
				do_resize_abort_or_exit();
				return;
			}
		} else {
			maincontext = NULL;
		}
		if (!create_renderer_context(window, use_sdl_gpu)) {
			destroy_renderer_context();
			if (maincontext) SDL_GL_DestroyContext(maincontext);
			SDL_DestroyWindow(window);
			maincontext = NULL;
			window = NULL;
			if (use_sdl_gpu) {
#if TE4_RENDERER_HAS_NATIVE_GL
				if (requested_renderer_backend == TE4_REQUESTED_BACKEND_AUTO) {
					auto_sdl_gpu_available = FALSE;
					use_sdl_gpu = FALSE;
					printf("[RENDERER] auto mode: sdl_gpu context creation "
						"failed; falling back to opengl backend.\n");
					goto retry_window_create;
				}
#endif
				fprintf(stderr,
					"[RENDERER] explicit --renderer=sdl_gpu requested; "
					"not falling back to opengl.\n");
			}
#ifdef __ANDROID__
			te4_android_report_fatal_graphics_error(
				SDL_GetError()[0] ? SDL_GetError() :
				"SDL_GPU/Vulkan context creation failed");
#endif
			do_resize_abort_or_exit();
			return;
		}

		/* Set the window icon outside the self-contained facade selftest. */
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
		if (!renderer_lua_facade_selftest)
#endif
		{
			windowIconSurface = IMG_Load_IO(
				PHYSFSRWOPS_openRead(WINDOW_ICON_PATH), true);
			SDL_SetWindowIcon(window, windowIconSurface);
		}

		if (!desktop_gamma_set) {
			desktop_gamma = 1.0f; /* SDL_GetWindowBrightness removed in SDL3 */
			desktop_gamma_set = TRUE;
			printf("[GAMMA] Getting desktop gamma of %f\n", desktop_gamma);
		}
	} else {
#ifdef __ANDROID__
		/* Android window size tracks the system surface; do not exit fullscreen
		 * or push a desktop resolution such as 800x600. */
		(void)mustPushEvent;
		(void)fsEvent;
#else
		/* SDL won't allow a fullscreen resolution change in one go.  Check. */
		if (is_fullscreen) {
			/* Drop out of fullscreen so we can change resolution. */
			SDL_SetWindowFullscreen(window, false);
			is_fullscreen = 0;
			mustPushEvent = 1; /* Actually just a maybe for now, confirmed later */

		}

		/* Update window size */
		SDL_SetWindowSize(window, w, h);

		/* Jump [back] into fullscreen if requested */
		if (fullscreen) {
			if (SDL_SetWindowFullscreen(window, true)) {
				/* Fullscreen change successful */
				is_fullscreen = true;

			} else {
				/* Error switching fullscreen mode */
				printf("[DO RESIZE] Unable to switch window"
						" to fullscreen mode:  %s\n", SDL_GetError());
				SDL_ClearError();
			}

		} else if (mustPushEvent) {
			/* Handle fullscreen -> nonfullscreen transition */
			/*
			 * Our changes will get clobbered by an automatic event from
			 * setWindowFullscreen.  Push an event to the event loop to make
			 * sure these changes are applied after whatever that other
			 * event throws.
			 */
			/* Create an event to push */
			memset(&fsEvent, 0, sizeof(fsEvent));
			fsEvent.type = SDL_EVENT_WINDOW_RESIZED;
			fsEvent.window.timestamp = SDL_GetTicksNS();
			fsEvent.window.windowID = SDL_GetWindowID(window);
			fsEvent.window.data1 = w;
			fsEvent.window.data2 = h;

			/* Push the event, but don't bother waiting */
			SDL_PushEvent(&fsEvent);
			printf("[DO RESIZE]: pushed fullscreen compensation event\n");

		}
#endif

	}

	/* Wait for pending async SDL3 window size/fullscreen transitions when visible. */
	if (!(SDL_GetWindowFlags(window) & SDL_WINDOW_HIDDEN)) {
		if (!SDL_SyncWindow(window)) {
			fprintf(stderr, "[DO RESIZE] SDL_SyncWindow timed out or failed: %s\n",
				SDL_GetError());
		}
	}
	/* Check and see if SDL honored our resize request */
	{
		int queried_w = 0, queried_h = 0;
		if (SDL_GetWindowSize(window, &queried_w, &queried_h) &&
			queried_w > 0 && queried_h > 0) {
			aw = queried_w;
			ah = queried_h;
		} else {
			fprintf(stderr, "[DO RESIZE] SDL_GetWindowSize failed or empty (%dx%d): %s\n",
				queried_w, queried_h, SDL_GetError());
			if (screen_width > 0 && screen_height > 0) {
				aw = screen_width;
				ah = screen_height;
			}
		}
	}
	screen_width = aw;
	screen_height = ah;
	printf("[DO RESIZE] Got: %dx%d (%d, %d)\n", aw, ah, is_fullscreen, borderless);
	if (renderer_has_native_gl() && !SDL_GL_MakeCurrent(window, maincontext)) {
		fprintf(stderr, "Unable to reactivate OpenGL context after resize: %s\n", SDL_GetError());
		do_resize_abort_or_exit();
		return;
	}
	resizeWindow(aw, ah);

}

static char te4_asset_pack_source[32] = "none";
static char te4_active_patch_path[PATH_MAX] = "";
static bool te4_active_patch_mounted = FALSE;
static bool te4_overlay_mount_failed = FALSE;
static char te4_bundled_code_pak_path[PATH_MAX] = "";
static bool te4_bundled_code_pak_mounted = FALSE;
#ifdef __ANDROID__
static bool te4_android_fatal_boot_abort = FALSE;
#endif

const char *te4_get_asset_pack_source(void)
{
	return te4_asset_pack_source;
}

const char *te4_get_active_patch_path(void)
{
	return te4_active_patch_path;
}

bool te4_is_active_patch_mounted(void)
{
	return te4_active_patch_mounted;
}

void te4_mark_overlay_mount_failed(void)
{
	te4_overlay_mount_failed = TRUE;
}

bool te4_is_patch_confirm_eligible(void)
{
	return te4_active_patch_path[0] != '\0'
		&& te4_active_patch_mounted
		&& !te4_overlay_mount_failed;
}

const char *te4_get_bundled_code_pak_path(void)
{
	return te4_bundled_code_pak_path;
}

bool te4_is_bundled_code_pak_mounted(void)
{
	return te4_bundled_code_pak_mounted;
}

static void te4_refresh_bundled_code_pak_path_from_env(void)
{
	const char *env_path = getenv("TE4_BUNDLED_CODE_PAK_PATH");
	struct stat st;
	size_t len;

	te4_bundled_code_pak_path[0] = '\0';
	te4_bundled_code_pak_mounted = FALSE;
	if (!env_path || env_path[0] == '\0') return;
	if (strchr(env_path, '|') != NULL) {
		fprintf(stderr, "[CODE_PAK] Ignoring TE4_BUNDLED_CODE_PAK_PATH containing '|'\n");
		return;
	}
	len = strlen(env_path);
	if (len + 128 >= sizeof(te4_bundled_code_pak_path)) {
		fprintf(stderr, "[CODE_PAK] Ignoring overly long TE4_BUNDLED_CODE_PAK_PATH\n");
		return;
	}
	if (stat(env_path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) {
		fprintf(stderr, "[CODE_PAK] Ignoring non-regular or missing TE4_BUNDLED_CODE_PAK_PATH: %s\n", env_path);
		return;
	}
	memcpy(te4_bundled_code_pak_path, env_path, len + 1);
	printf("[CODE_PAK] Bundled code pak path: %s (%lld bytes)\n",
		te4_bundled_code_pak_path, (long long)st.st_size);
}

static void te4_refresh_active_patch_path_from_env(void)
{
	const char *env_path = getenv("TE4_ACTIVE_PATCH_PATH");
	struct stat st;
	size_t len;

	te4_active_patch_path[0] = '\0';
	te4_active_patch_mounted = FALSE;
	te4_overlay_mount_failed = FALSE;
	if (!env_path || env_path[0] == '\0') return;
	if (strchr(env_path, '|') != NULL) {
		fprintf(stderr, "[PATCH] Ignoring TE4_ACTIVE_PATCH_PATH containing '|'\n");
		return;
	}
	len = strlen(env_path);
	if (len + 128 >= sizeof(te4_active_patch_path)) {
		fprintf(stderr, "[PATCH] Ignoring overly long TE4_ACTIVE_PATCH_PATH\n");
		return;
	}
	if (stat(env_path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) {
		fprintf(stderr, "[PATCH] Ignoring non-regular or missing TE4_ACTIVE_PATCH_PATH: %s\n", env_path);
		return;
	}
	memcpy(te4_active_patch_path, env_path, len + 1);
	printf("[PATCH] Active hotfix patch path: %s (%lld bytes)\n",
		te4_active_patch_path, (long long)st.st_size);
}

#ifdef __ANDROID__
static void te4_android_notify_base_assets_missing(void)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	jobject activity = NULL;
	jclass cls = NULL;
	jmethodID mid = NULL;

	if (!env) return;
	activity = (jobject)SDL_GetAndroidActivity();
	if (!activity || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	mid = (*env)->GetMethodID(env, cls, "onNativeBaseAssetsMissingFromNative", "()V");
	if (!mid || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto done;
	}
	(*env)->CallVoidMethod(env, activity, mid);
	if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);

done:
	if (cls) (*env)->DeleteLocalRef(env, cls);
	if (activity) (*env)->DeleteLocalRef(env, activity);
}

static int te4_android_try_init_external_pak_file(const char *path, const char *source_label)
{
	struct stat st;
	int fd;
	int ok;

	if (!path || path[0] == '\0') return 0;
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0) return 0;
	if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) {
		close(fd);
		return 0;
	}
	/* te4_physfs_apk_pak_init takes ownership of fd on both success and failure. */
	ok = te4_physfs_apk_pak_init(fd, 0, (int64_t)st.st_size);
	if (ok) {
		snprintf(te4_asset_pack_source, sizeof(te4_asset_pack_source), "%s", source_label);
		printf("[ANDROID] Mounted decoupled %s from %s (%lld bytes)\n",
			source_label, path, (long long)st.st_size);
	}
	return ok;
}

static int te4_android_try_init_assets_pak(void)
{
	JNIEnv *env;
	jobject activity = NULL;
	jclass cls = NULL;
	jmethodID mid = NULL;
	jobject asset_mgr_obj = NULL;
	AAssetManager *mgr = NULL;
	AAsset *asset = NULL;
	off64_t start = 0;
	off64_t length = 0;
	int fd = -1;
	int ok = 0;

	if (te4_physfs_apk_pak_is_ready()) return 1;

	env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	if (env) {
		activity = (jobject)SDL_GetAndroidActivity();
		if (activity && !(*env)->ExceptionCheck(env)) {
			cls = (*env)->GetObjectClass(env, activity);
			if (cls && !(*env)->ExceptionCheck(env)) {
				mid = (*env)->GetMethodID(env, cls, "getAssets", "()Landroid/content/res/AssetManager;");
				if (mid && !(*env)->ExceptionCheck(env)) {
					asset_mgr_obj = (*env)->CallObjectMethod(env, activity, mid);
					if (asset_mgr_obj && !(*env)->ExceptionCheck(env)) {
						mgr = AAssetManager_fromJava(env, asset_mgr_obj);
						if (mgr && !(*env)->ExceptionCheck(env)) {
							asset = AAssetManager_open(mgr, "te4-assets.pak", AASSET_MODE_RANDOM);
							if (asset) {
								fd = AAsset_openFileDescriptor64(asset, &start, &length);
								AAsset_close(asset);
								asset = NULL;
								if (fd >= 0) {
									ok = te4_physfs_apk_pak_init(fd, (int64_t)start, (int64_t)length);
									fd = -1;
									if (ok) {
										snprintf(te4_asset_pack_source, sizeof(te4_asset_pack_source), "apk-asset");
									}
								} else {
									fprintf(stderr, "[ANDROID] te4-assets.pak is compressed or not fd-backed; skipping\n");
								}
							}
						}
					}
				}
			}
		}
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		if (asset) AAsset_close(asset);
		if (fd >= 0) close(fd);
		if (asset_mgr_obj) (*env)->DeleteLocalRef(env, asset_mgr_obj);
		if (cls) (*env)->DeleteLocalRef(env, cls);
		if (activity) (*env)->DeleteLocalRef(env, activity);
	}

	if (ok) return 1;

	/* Thin APK mode: try decoupled te4-assets.pak in internal filesDir, then external filesDir. */
	if (te4_android_try_init_external_pak_file("te4-assets.pak", "internal-file")) {
		return 1;
	}
	{
		const char *ext_dir = SDL_GetAndroidExternalStoragePath();
		if (ext_dir && ext_dir[0] != '\0') {
			char pbuf[PATH_MAX];
			int n = snprintf(pbuf, sizeof(pbuf), "%s/te4-assets.pak", ext_dir);
			if (n > 0 && (size_t)n < sizeof(pbuf)) {
				if (te4_android_try_init_external_pak_file(pbuf, "external-file")) {
					return 1;
				}
			}
		}
	}
	return 0;
}
#endif

static void te4_init_mobile_turn_keys(lua_State *vm);

void boot_lua(int state, bool rebooting, int argc, char *argv[])
{
	core_def->corenum = 0;

	if (state == 1)
	{
		const char *selfexe;

		/* Always reset any Android foreground FPS throttle cap across Lua VM init/reboots
		 * so a previous module's cap cannot leak into boot or another module. */
		te4_set_android_foreground_fps_cap(0);

		/* When rebooting we destroy the lua state to free memory and we reset physfs */
		if (rebooting)
		{
			current_mousehandler = LUA_NOREF;
			current_keyhandler = LUA_NOREF;
			current_game = LUA_NOREF;
			mouse_drag_tex = 0;
			mouse_drag_tex_ref = LUA_NOREF;
			lua_close(L);
			PHYSFS_deinit();
		}

		/***************** Physfs Init *****************/
		PHYSFS_init(argv[0]);
		te4_refresh_bundled_code_pak_path_from_env();
		te4_refresh_active_patch_path_from_env();

		bool bootstrap_mounted = FALSE;
		char code_bootstrap_spec[PATH_MAX + 64] = "";
		char patch_bootstrap_spec[PATH_MAX + 64] = "";
		selfexe = get_self_executable(argc, argv);
		if (selfexe && PHYSFS_mount(selfexe, "/", 1))
		{
		}
		else
		{
			printf("NO SELFEXE: bootstrapping from CWD\n");
			PHYSFS_mount("bootstrap", "/bootstrap", 1);
#ifdef __ANDROID__
			{
				const char *ext_dir = SDL_GetAndroidExternalStoragePath();
				int has_pak = te4_android_try_init_assets_pak();
				if (ext_dir && ext_dir[0] != '\0') {
					char pbuf[PATH_MAX];
					int n = snprintf(pbuf, sizeof(pbuf), "%s/bootstrap", ext_dir);
					if (n > 0 && (size_t)n < sizeof(pbuf)) {
						PHYSFS_mount(pbuf, "/bootstrap", 1);
					}
				}
				if (has_pak) {
					PHYSFS_mount(TE4_APK_PAK_PREFIX "/bootstrap", "/bootstrap", 1);
				}
				/* Ensure persistent user addon directories exist before mounting game/
				 * so fresh APK installs always mount <filesDir>/game at priority 1. */
				{
					static const char *const addon_dirs[] = { "game", "game/addons", "game/dlcs" };
					for (size_t di = 0; di < sizeof(addon_dirs) / sizeof(addon_dirs[0]); di++) {
						if (mkdir(addon_dirs[di], 0755) != 0 && errno != EEXIST) {
							fprintf(stderr, "[ANDROID] mkdir(%s) failed: %s\n",
								addon_dirs[di], strerror(errno));
						}
					}
				}
				/* Priority (high to low): internal files/ -> external files/ -> APK pak. */
				PHYSFS_mount("game/thirdparty", "/", 1);
				PHYSFS_mount("game", "/", 1);
				if (ext_dir && ext_dir[0] != '\0') {
					char pbuf[PATH_MAX];
					int n = snprintf(pbuf, sizeof(pbuf), "%s/game/thirdparty", ext_dir);
					if (n > 0 && (size_t)n < sizeof(pbuf)) {
						PHYSFS_mount(pbuf, "/", 1);
					}
					n = snprintf(pbuf, sizeof(pbuf), "%s/game", ext_dir);
					if (n > 0 && (size_t)n < sizeof(pbuf)) {
						PHYSFS_mount(pbuf, "/", 1);
					}
				}
				if (has_pak) {
					PHYSFS_mount(TE4_APK_PAK_PREFIX "/game/thirdparty", "/", 1);
					PHYSFS_mount(TE4_APK_PAK_PREFIX "/game", "/", 1);
				}
			}
#endif
			bootstrap_mounted = TRUE;
		}

		/* Mount APK-bundled te4-code.pak AFTER te4-assets.pak and BEFORE active .teap hotfix:
		 * Priority (high to low): 1. active .teap > 2. bundled te4-code.pak > 3. te4-assets.pak.
		 * Prepend /bootstrap, /loader, and thirdparty; mount raw archive at /__te4_code_pak__
		 * so discovery manifests (version.lua, init.lua) override legacy full te4-assets.pak;
		 * append game/ and engine modules/ for media-only discovery while keeping fs.getRealPath()
		 * anchored to te4-assets.pak media. */
		if (te4_bundled_code_pak_path[0] != '\0') {
			char code_loader_spec[PATH_MAX + 64] = "";
			char code_tp_spec[PATH_MAX + 64] = "";
			char code_game_spec[PATH_MAX + 64] = "";
			char code_eng_mods_spec[PATH_MAX + 96] = "";
			int ok_boot = 0, ok_loader = 0, ok_tp = 0, ok_game = 0, ok_eng_mods = 0, ok_disc = 0;
			int n = snprintf(code_bootstrap_spec, sizeof(code_bootstrap_spec),
				"subdir:/bootstrap/|%s", te4_bundled_code_pak_path);
			if (n > 0 && (size_t)n < sizeof(code_bootstrap_spec)) {
				ok_boot = PHYSFS_mount(code_bootstrap_spec, "/bootstrap", 0);
				if (!ok_boot) code_bootstrap_spec[0] = '\0';
			} else {
				code_bootstrap_spec[0] = '\0';
			}
			n = snprintf(code_loader_spec, sizeof(code_loader_spec),
				"subdir:/game/loader/|%s", te4_bundled_code_pak_path);
			if (n > 0 && (size_t)n < sizeof(code_loader_spec)) {
				ok_loader = PHYSFS_mount(code_loader_spec, "/loader", 0);
			}
			n = snprintf(code_tp_spec, sizeof(code_tp_spec),
				"subdir:/game/thirdparty/|%s", te4_bundled_code_pak_path);
			if (n > 0 && (size_t)n < sizeof(code_tp_spec)) {
				ok_tp = PHYSFS_mount(code_tp_spec, "/", 0);
			}
			n = snprintf(code_game_spec, sizeof(code_game_spec),
				"subdir:/game/|%s", te4_bundled_code_pak_path);
			if (n > 0 && (size_t)n < sizeof(code_game_spec)) {
				ok_game = PHYSFS_mount(code_game_spec, "/", 1);
			}
			n = snprintf(code_eng_mods_spec, sizeof(code_eng_mods_spec),
				"subdir:/game/engines/default/modules/|%s", te4_bundled_code_pak_path);
			if (n > 0 && (size_t)n < sizeof(code_eng_mods_spec)) {
				ok_eng_mods = PHYSFS_mount(code_eng_mods_spec, "/modules", 1);
			}
			/* Mount raw te4-code.pak (distinct dirName from subdir: specs) at a dedicated
			 * read-only discovery root so loader/Module always prefer upgraded code manifests. */
			ok_disc = PHYSFS_mount(te4_bundled_code_pak_path, "/__te4_code_pak__", 0);
			if (ok_boot && ok_loader && ok_tp && ok_game && ok_eng_mods && ok_disc) {
				te4_bundled_code_pak_mounted = TRUE;
			} else {
				fprintf(stderr, "[CODE_PAK] Failed to mount bundled code pak (boot=%d loader=%d tp=%d game=%d emods=%d disc=%d); unwinding\n",
					ok_boot, ok_loader, ok_tp, ok_game, ok_eng_mods, ok_disc);
				if (ok_boot && code_bootstrap_spec[0] != '\0') {
					PHYSFS_removeFromSearchPath(code_bootstrap_spec);
					code_bootstrap_spec[0] = '\0';
				}
				if (ok_loader && code_loader_spec[0] != '\0') {
					PHYSFS_removeFromSearchPath(code_loader_spec);
				}
				if (ok_tp && code_tp_spec[0] != '\0') {
					PHYSFS_removeFromSearchPath(code_tp_spec);
				}
				if (ok_game && code_game_spec[0] != '\0') {
					PHYSFS_removeFromSearchPath(code_game_spec);
				}
				if (ok_eng_mods && code_eng_mods_spec[0] != '\0') {
					PHYSFS_removeFromSearchPath(code_eng_mods_spec);
				}
				if (ok_disc) {
					PHYSFS_removeFromSearchPath(te4_bundled_code_pak_path);
				}
				te4_bundled_code_pak_mounted = FALSE;
			}
		}

		/* Prepend active .teap hotfix overlays for bootstrap, loader, and thirdparty (all-or-nothing). */
		if (te4_active_patch_path[0] != '\0') {
			char loader_spec[PATH_MAX + 64] = "";
			char tp_spec[PATH_MAX + 64] = "";
			int ok_boot = 0, ok_loader = 0, ok_tp = 0;
			int n = snprintf(patch_bootstrap_spec, sizeof(patch_bootstrap_spec),
				"subdir:/bootstrap/|%s", te4_active_patch_path);
			if (n > 0 && (size_t)n < sizeof(patch_bootstrap_spec)) {
				ok_boot = PHYSFS_mount(patch_bootstrap_spec, "/bootstrap", 0);
				if (!ok_boot) patch_bootstrap_spec[0] = '\0';
			} else {
				patch_bootstrap_spec[0] = '\0';
			}
			n = snprintf(loader_spec, sizeof(loader_spec), "subdir:/game/loader/|%s", te4_active_patch_path);
			if (n > 0 && (size_t)n < sizeof(loader_spec)) {
				ok_loader = PHYSFS_mount(loader_spec, "/loader", 0);
			}
			n = snprintf(tp_spec, sizeof(tp_spec), "subdir:/game/thirdparty/|%s", te4_active_patch_path);
			if (n > 0 && (size_t)n < sizeof(tp_spec)) {
				ok_tp = PHYSFS_mount(tp_spec, "/", 0);
			}
			if (ok_boot && ok_loader && ok_tp) {
				te4_active_patch_mounted = TRUE;
			} else {
				fprintf(stderr, "[PATCH] Failed to mount active patch overlays (boot=%d loader=%d tp=%d); unwinding\n",
					ok_boot, ok_loader, ok_tp);
				if (ok_boot && patch_bootstrap_spec[0] != '\0') {
					if (!PHYSFS_removeFromSearchPath(patch_bootstrap_spec)) {
						fprintf(stderr, "[PATCH] Warning: failed to unwind bootstrap overlay %s\n", patch_bootstrap_spec);
					}
					patch_bootstrap_spec[0] = '\0';
				}
				if (ok_loader && loader_spec[0] != '\0') {
					if (!PHYSFS_removeFromSearchPath(loader_spec)) {
						fprintf(stderr, "[PATCH] Warning: failed to unwind loader overlay %s\n", loader_spec);
					}
				}
				if (ok_tp && tp_spec[0] != '\0') {
					if (!PHYSFS_removeFromSearchPath(tp_spec)) {
						fprintf(stderr, "[PATCH] Warning: failed to unwind thirdparty overlay %s\n", tp_spec);
					}
				}
				te4_active_patch_mounted = FALSE;
				te4_overlay_mount_failed = TRUE;
			}
		}

		/***************** Lua Init *****************/
		L = te4_lua_new_state(TE4_LUA_STATE_MAIN);
		if (!L) {
			fprintf(stderr, "Unable to initialize the main Lua state\n");
			exit(1);
		}
		luaopen_physfs(L);
		luaopen_core(L);
		te4_init_mobile_turn_keys(L);
		luaopen_fov(L);
		luaopen_socket_core(L);
		luaopen_mime_core(L);
		luaopen_struct(L);
		luaopen_profiler(L);
#ifndef TE4_USE_LUAJIT
		luaopen_bit(L);
#endif
		luaopen_lpeg(L);
		luaopen_lxp(L);
		luaopen_md5_core(L);
		luaopen_map(L);
		luaopen_particles(L);
		luaopen_sound(L);
		luaopen_noise(L);
		luaopen_diamond_square(L);
		luaopen_shaders(L);
		luaopen_serial(L);
		luaopen_profile(L);
		luaopen_zlib(L);
		luaopen_wait(L);
		luaopen_wfc(L);

		physfs_reset_dir_allowed(L);

#ifdef STEAM_TE4
		if (!no_steam) te4_steam_lua_init(L);
#endif
#ifdef DISCORD_TE4
		extern int luaopen_discord(lua_State *L);
		luaopen_discord(L);
#endif
		printf("===top %d\n", lua_gettop(L));
//		exit(0);

		// Override "print" if requested
		if (no_debug)
		{
			lua_pushcfunction(L, noprint);
			lua_setglobal(L, "print");
		}

		// Make the uids repository
		lua_newtable(L);
		lua_setglobal(L, "__uids");

		// Tell the boostrapping code the selfexe path
		if (selfexe)
			lua_pushstring(L, selfexe);
		else
			lua_pushnil(L);
		lua_setglobal(L, "__SELFEXE");

		// Will be useful
#ifdef __APPLE__
		lua_pushboolean(L, TRUE);
		lua_setglobal(L, "__APPLE__");
#endif

		// Run bootstrapping
		int boot_status = te4_lua_loadfilex(L, "/bootstrap/boot.lua", NULL);
		if (boot_status == 0)
		{
			boot_status = docall(L, 0, 0);
		}
		else
		{
			lua_pop(L, 1);
		}
		// Could not load or execute bootstrap!
		if (boot_status != 0)
		{
			printf("WARNING: Bootstrap failed (status=%d), defaulting to working directory for engine code!\n", boot_status);
#ifdef __ANDROID__
			if (!te4_active_patch_mounted || !te4_physfs_apk_pak_is_ready()) {
				te4_android_notify_base_assets_missing();
			}
			te4_android_fatal_boot_abort = TRUE;
			return;
#endif
			PHYSFS_mount("game/thirdparty", "/", 1);
			PHYSFS_mount("game/", "/", 1);
			luaL_loadstring(L,
				"fs.setPathAllowed(fs.getRealPath('/addons/', true)) " \
				"if fs.getRealPath('/dlcs/') then fs.setPathAllowed(fs.getRealPath('/dlcs/', true)) end " \
				"fs.setPathAllowed(fs.getRealPath('/modules/', true)) "
			);
			lua_pcall(L, 0, 0, 0);
		}

		if (patch_bootstrap_spec[0] != '\0') {
			PHYSFS_removeFromSearchPath(patch_bootstrap_spec);
			patch_bootstrap_spec[0] = '\0';
		}
		if (code_bootstrap_spec[0] != '\0') {
			PHYSFS_removeFromSearchPath(code_bootstrap_spec);
			code_bootstrap_spec[0] = '\0';
		}
		if (bootstrap_mounted) {
			PHYSFS_removeFromSearchPath("bootstrap");
#ifdef __ANDROID__
			{
				const char *ext_dir = SDL_GetAndroidExternalStoragePath();
				if (ext_dir && ext_dir[0] != '\0') {
					char pbuf[PATH_MAX];
					int n = snprintf(pbuf, sizeof(pbuf), "%s/bootstrap", ext_dir);
					if (n > 0 && (size_t)n < sizeof(pbuf)) {
						PHYSFS_removeFromSearchPath(pbuf);
					}
				}
				PHYSFS_removeFromSearchPath(TE4_APK_PAK_PREFIX "/bootstrap");
			}
#endif
		}

		if (te4_web_init) te4_web_init(L);

		// And run the lua engine pre init scripts
		if (!te4_lua_loadfilex(L, "/loader/pre-init.lua", NULL))
			docall(L, 0, 0);
		else
			lua_pop(L, 1);

		create_particles_thread();
	}
	else if (state == 2)
	{
		SDL_SetWindowTitle(window, "T-Engine4");

		// Now we can open lua lanes, the physfs paths are set and it can load it's lanes-keeper.lua file
		//		luaopen_lanes(L);

		printf("Running lua loader code...\n");

		// And run the lua engine scripts
		int loader_status = te4_lua_loadfilex(L, "/loader/init.lua", NULL);
		if (loader_status == 0)
		{
			if (core_def->reboot_engine) lua_pushstring(L, core_def->reboot_engine); else lua_pushnil(L);
			if (core_def->reboot_engine_version) lua_pushstring(L, core_def->reboot_engine_version); else lua_pushnil(L);
			if (core_def->reboot_module) lua_pushstring(L, core_def->reboot_module); else lua_pushnil(L);
			if (core_def->reboot_name) lua_pushstring(L, core_def->reboot_name); else lua_pushnil(L);
			lua_pushboolean(L, core_def->reboot_new);
			if (core_def->reboot_einfo) lua_pushstring(L, core_def->reboot_einfo); else lua_pushnil(L);
			loader_status = docall(L, 6, 0);
		}
		else
		{
			lua_pop(L, 1);
		}
		if (loader_status != 0)
		{
#ifdef __ANDROID__
			if (!te4_active_patch_mounted || !te4_physfs_apk_pak_is_ready()) {
				te4_android_notify_base_assets_missing();
			}
			te4_android_fatal_boot_abort = TRUE;
			return;
#endif
		}
	}
}

// Update core to run
static void define_core(core_boot_type *core_def, const char *coretype, int id, const char *reboot_engine, const char *reboot_engine_version, const char *reboot_module, const char *reboot_name, int reboot_new, const char *reboot_einfo)
{
	if (core_def->coretype) free(core_def->coretype);
	if (core_def->reboot_engine) free(core_def->reboot_engine);
	if (core_def->reboot_engine_version) free(core_def->reboot_engine_version);
	if (core_def->reboot_module) free(core_def->reboot_module);
	if (core_def->reboot_name) free(core_def->reboot_name);
	if (core_def->reboot_einfo) free(core_def->reboot_einfo);

	core_def->corenum = id;
	core_def->coretype = coretype ? strdup(coretype) : NULL;
	core_def->reboot_engine = reboot_engine ? strdup(reboot_engine) : NULL;
	core_def->reboot_engine_version = reboot_engine_version ? strdup(reboot_engine_version) : NULL;
	core_def->reboot_module = reboot_module ? strdup(reboot_module) : NULL;
	core_def->reboot_name = reboot_name ? strdup(reboot_name) : NULL;
	core_def->reboot_einfo = reboot_einfo ? strdup(reboot_einfo) : NULL;
	core_def->reboot_new = reboot_new;
}

// Let some platforms use a different entry point
#ifdef USE_TENGINE_MAIN
#ifdef main
#undef main
#endif
#define main tengine_main
#endif

/* Cleans up a timer lock.  See function declaration for more info. */
void cleanupTimerLock(SDL_Mutex *lock, SDL_TimerID *timer
	, int *timerFlag)
{
	if (!lock) {
		if (timer && *timer) {
			SDL_RemoveTimer(*timer);
			*timer = 0;
		}
		if (timerFlag) *timerFlag = -1;
		return;
	}
	// Grab the lock and start cleaning up
	SDL_LockMutex(lock);
		// Cancel the timer (if it is running)
		if (*timer) SDL_RemoveTimer(*timer);
		*timer = 0;
		*timerFlag = -1;

	SDL_UnlockMutex(lock);

	/*
	 * Need to get lock once more just in case a timer call was stuck waiting on
	 * the lock when we altered the variables.
	 */
	SDL_LockMutex(lock);
	SDL_UnlockMutex(lock);

	// Can now safely destroy the lock.
	SDL_DestroyMutex(lock);
}

/* Handles game idle transition.  See function declaration for more info. */
void handleIdleTransition(int goIdle)
{
	if (forbid_idle_mode) return;

	/* Only allow if a display timer is already running. */
#ifdef __EMSCRIPTEN__
	if (emscripten_redraw_enabled) {
#else
	if (display_timer_id) {
#endif
		if (goIdle) {
			/* Make sure this isn't an idle->idle transition */
			if (requested_fps != requested_fps_idle) {
				requested_fps_idle_saved = requested_fps;
				setupDisplayTimerInternal(requested_fps_idle, FALSE);
			}

		} else if (requested_fps_idle_saved && (requested_fps != requested_fps_idle_saved)) {
			/* Made sure this wasn't a nonidle->nonidle */
			setupDisplayTimerInternal(requested_fps_idle_saved, FALSE);
		}
#ifdef __EMSCRIPTEN__
		if (!goIdle) {
			emscripten_redraw_next_ns = 0;
		}
#endif

		if (current_game != LUA_NOREF)
		{
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			lua_pushstring(L, "idling");
			lua_gettable(L, -2);
			lua_remove(L, -2);
			lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
			lua_pushboolean(L, !goIdle);
			docall(L, 2, 0);
		}
	}
}

/**
 * Core entry point.
 */
static int te4_query_autoexplore_burst_worker(lua_State *L_state)
{
	lua_rawgeti(L_state, LUA_REGISTRYINDEX, current_game);
	if (!lua_istable(L_state, -1)) {
		lua_pushboolean(L_state, 0);
		lua_pushinteger(L_state, 0);
		lua_pushinteger(L_state, 0);
		return 3;
	}
	lua_getfield(L_state, -1, "getAutoExploreBurstState");
	if (!lua_isfunction(L_state, -1)) {
		lua_pushboolean(L_state, 0);
		lua_pushinteger(L_state, 0);
		lua_pushinteger(L_state, 0);
		return 3;
	}
	lua_pushvalue(L_state, -2);
	lua_call(L_state, 1, 3);
	return 3;
}

static bool te4_query_autoexplore_burst(
	lua_State *L_state,
	lua_Integer *out_serial,
	lua_Integer *out_session)
{
	int top;
	bool eligible = FALSE;
	lua_Integer serial = 0;
	lua_Integer session = 0;

	if (out_serial) *out_serial = 0;
	if (out_session) *out_session = 0;
	if (!L_state || current_game == LUA_NOREF) return FALSE;
	top = lua_gettop(L_state);
	lua_pushcfunction(L_state, te4_query_autoexplore_burst_worker);
	if (lua_pcall(L_state, 0, 3, 0) == 0) {
		eligible = lua_toboolean(L_state, -3) ? TRUE : FALSE;
		if (lua_isnumber(L_state, -2)) {
			serial = lua_tointeger(L_state, -2);
		}
		if (lua_isnumber(L_state, -1)) {
			session = lua_tointeger(L_state, -1);
		}
	}
	lua_settop(L_state, top);
	if (out_serial) *out_serial = serial;
	if (out_session) *out_session = session;
	return eligible;
}

static bool te4_has_pending_interrupt_event(void)
{
	SDL_PumpEvents();
	if (SDL_HasEvent(SDL_EVENT_QUIT) ||
		SDL_HasEvent(SDL_EVENT_TERMINATING) ||
		SDL_HasEvent(SDL_EVENT_WILL_ENTER_BACKGROUND) ||
		SDL_HasEvent(SDL_EVENT_FINGER_CANCELED) ||
		SDL_HasEvent(SDL_EVENT_WINDOW_CLOSE_REQUESTED) ||
		SDL_HasEvent(SDL_EVENT_WINDOW_HIDDEN) ||
		SDL_HasEvent(SDL_EVENT_WINDOW_MINIMIZED) ||
		SDL_HasEvent(SDL_EVENT_WINDOW_FOCUS_LOST) ||
		SDL_HasEvents(SDL_EVENT_KEY_DOWN, SDL_EVENT_KEY_UP) ||
		SDL_HasEvents(SDL_EVENT_MOUSE_BUTTON_DOWN, SDL_EVENT_MOUSE_BUTTON_UP) ||
		SDL_HasEvents(SDL_EVENT_FINGER_DOWN, SDL_EVENT_FINGER_MOTION)) {
		return TRUE;
	}
	return FALSE;
}

#include "mobile_turn_burst.h"

static bool engine_step(bool os_autoflush);
static int finish_engine(int startup_exit_code, FILE *logfile);

#ifdef __EMSCRIPTEN__
static void browser_frame(void)
{
	if (exit_engine || !engine_step(FALSE)) {
		emscripten_cancel_main_loop();
		finish_engine(0, NULL);
		for (int i = 0; i < g_argc; ++i) free(g_argv[i]);
		free(g_argv);
		g_argv = NULL;
		EM_ASM({ Module['onGameExit']?.(); });
	}
}
#endif

int main(int argc, char *argv[])
{
#ifdef __ANDROID__
	(void)SDL_SetAtomicInt(&last_notified_android_fps, 0);
#endif
	core_def = calloc(1, sizeof(core_boot_type));
	core_def->define = &define_core;
	core_def->define(core_def, "te4core", -1, NULL, NULL, NULL, NULL, 0, NULL);

	g_argc = argc;
	g_argv = argv;

	bool logtofile = FALSE;
	bool is_zygote = FALSE;
	bool os_autoflush = FALSE;
	bool no_web = FALSE;
	FILE *logfile = NULL;

	// Read optional renderer backend override from environment
	{
		const char *env_backend = getenv("TE4_RENDERER_BACKEND");
		const char *stats = getenv("TE4_PERF_FRAME_STATS");
		frame_stats_enabled = stats && !strcmp(stats, "1");
		if (env_backend && env_backend[0] != '\0') {
			if (!parse_renderer_backend(env_backend, &requested_renderer_backend)) {
				fprintf(stderr,
					"[RENDERER] invalid TE4_RENDERER_BACKEND='%s' "
					"(expected: opengl, sdl_gpu, or auto)\n", env_backend);
				return 2;
			}
		}
	}

	// Parse arguments
	bool cli_renderer_seen = FALSE;
	te4_requested_renderer_backend cli_renderer_mode = TE4_REQUESTED_BACKEND_OPENGL;
	int i;
	for (i = 1; i < argc; i++)
	{
		char *arg = argv[i];
		if (!strncmp(arg, "-M", 2)) core_def->reboot_module = strdup(arg+2);
		if (!strncmp(arg, "-u", 2)) core_def->reboot_name = strdup(arg+2);
		if (!strncmp(arg, "-E", 2)) core_def->reboot_einfo = strdup(arg+2);
		if (!strncmp(arg, "-n", 2)) core_def->reboot_new = 1;
		if (!strcmp(arg, "--perf-frame-stats")) frame_stats_enabled = TRUE;
		if (!strncmp(arg, "--flush-stdout", 14))
		{
			setvbuf(stdout, (char *) NULL, _IOLBF, 0);
#ifdef SELFEXE_WINDOWS
			os_autoflush = TRUE;
#endif
		}
		if (!strncmp(arg, "--no-debug", 10)) no_debug = TRUE;
		if (!strcmp(arg, "--xpos")) {
			int parsed_pos = 0;
			if (i + 1 >= argc || !parse_cli_int("--xpos", argv[i + 1], &parsed_pos)) {
				if (i + 1 >= argc) fprintf(stderr, "[CLI] missing value for --xpos\n");
				return 2;
			}
			start_xpos = parsed_pos;
			i++;
			continue;
		}
		if (!strcmp(arg, "--ypos")) {
			int parsed_pos = 0;
			if (i + 1 >= argc || !parse_cli_int("--ypos", argv[i + 1], &parsed_pos)) {
				if (i + 1 >= argc) fprintf(stderr, "[CLI] missing value for --ypos\n");
				return 2;
			}
			start_ypos = parsed_pos;
			i++;
			continue;
		}
		if (!strncmp(arg, "--ignore-window-change-pos", 26)) ignore_window_change_pos = TRUE;
		if (!strncmp(arg, "--safe-mode", 11)) safe_mode = TRUE;
		if (!strcmp(arg, "--no-jit")) te4_lua_set_disable_jit(TRUE);
		if (!strcmp(arg, "--home")) {
			if (i + 1 >= argc || !strncmp(argv[i + 1], "--", 2)) {
				fprintf(stderr, "[CLI] missing value for --home\n");
				return 2;
			}
			override_home = strdup(argv[++i]);
			continue;
		}
		if (!strncmp(arg, "--no-steam", 10)) no_steam = TRUE;
		if (!strncmp(arg, "--type=zygote", 13)) is_zygote = TRUE;
		if (!strncmp(arg, "--type=renderer", 15)) is_zygote = TRUE;
		if (!strncmp(arg, "--no-sandbox", 12)) is_zygote = TRUE;
		if (!strncmp(arg, "--logtofile", 11)) logtofile = TRUE;
		if (!strncmp(arg, "--no-web", 8)) no_web = TRUE;
		if (!strncmp(arg, "--renderer=", 11) || !strcmp(arg, "--renderer")) {
			const char *val = NULL;
			te4_requested_renderer_backend parsed_mode = TE4_REQUESTED_BACKEND_OPENGL;
			if (arg[10] == '=') {
				val = arg + 11;
			} else {
				if (i + 1 >= argc) {
					fprintf(stderr,
						"[RENDERER] missing value for --renderer "
						"(expected: opengl, sdl_gpu, or auto)\n");
					return 2;
				}
				val = argv[++i];
			}
			if (!parse_renderer_backend(val, &parsed_mode)) {
				fprintf(stderr,
					"[RENDERER] invalid --renderer='%s' "
					"(expected: opengl, sdl_gpu, or auto)\n", val);
				return 2;
			}
			if (cli_renderer_seen && cli_renderer_mode != parsed_mode) {
				fprintf(stderr,
					"[RENDERER] conflicting --renderer arguments: '%s' vs '%s'\n",
					requested_renderer_backend_name(cli_renderer_mode),
					requested_renderer_backend_name(parsed_mode));
				return 2;
			}
			cli_renderer_seen = TRUE;
			cli_renderer_mode = parsed_mode;
			requested_renderer_backend = parsed_mode;
			continue;
		}
		if (!strcmp(arg, "--renderer-backend-probe")) {
			renderer_backend_probe = TRUE;
			is_zygote = TRUE;
			no_web = TRUE;
			no_sound = TRUE;
			no_steam = TRUE;
		}
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
		if (!strcmp(arg, "--renderer-lua-facade-selftest")) {
			renderer_lua_facade_selftest = TRUE;
			is_zygote = TRUE;
			no_web = TRUE;
			no_sound = TRUE;
		}
#endif
	}

#ifdef TE4_RENDERER_CAPTURE_RUNNER
	if (te4_renderer_capture_configure(argc, argv) != 0) return 2;
	if (te4_renderer_capture_enabled()) {
		is_zygote = TRUE;
		no_web = TRUE;
		no_sound = TRUE;
		no_steam = TRUE;
		no_connectivity = TRUE;
	}
#endif

#ifdef SELFEXE_WINDOWS
	logtofile = TRUE;
#endif
	if (!is_zygote && logtofile) {
		logfile = freopen("te4_log.txt", "w", stdout);
		if (os_autoflush) setvbuf(logfile, NULL, _IONBF, 2);
	}
#ifdef SELFEXE_MACOSX
	if (!is_zygote) {
		const char *logname = "/tmp/te4_log.txt";
		logfile = freopen(logname, "w", stdout);
		if (os_autoflush) setlinebuf(logfile);
	}
#endif

#ifdef __ANDROID__
	start_android_logcat_redirect();
	SDL_SetLogPriority(SDL_LOG_CATEGORY_GPU, SDL_LOG_PRIORITY_INFO);
	SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
	SDL_SetHint(SDL_HINT_MOUSE_TOUCH_EVENTS, "0");
	SDL_SetHint(SDL_HINT_PEN_TOUCH_EVENTS, "0");
	no_web = TRUE;
	{
		const char *internal_dir = SDL_GetAndroidInternalStoragePath();
		if (internal_dir && internal_dir[0] != '\0') {
			if (!override_home) override_home = strdup(internal_dir);
			if (chdir(internal_dir) != 0) {
				fprintf(stderr, "[ANDROID] chdir(%s) failed: %s\n",
					internal_dir, strerror(errno));
			}
		}
	}
#endif

#ifdef __EMSCRIPTEN__
	if (renderer_backend_probe || (requested_renderer_backend != TE4_REQUESTED_BACKEND_WEBGL2 &&
			requested_renderer_backend != TE4_REQUESTED_BACKEND_AUTO)) {
		fprintf(stderr, "[RENDERER] The browser supports only webgl2, without desktop probes.\n");
		return 1;
	}
	no_connectivity = no_web = no_sound = no_steam = TRUE;
	SDL_SetHint(SDL_HINT_EMSCRIPTEN_KEYBOARD_ELEMENT, "#canvas");
#endif
	if (!no_web) te4_web_load();

	// Initialize display lock for thread safety.
	renderingLock = SDL_CreateMutex();
	if (renderingLock) SDL_SetAtomicInt(&display_timer_admit, 0);
	realtimeLock = SDL_CreateMutex();
	
	// Get cpu cores
	nb_cpus = get_number_cpus();
	printf("[CPU] Detected %d CPUs\n", nb_cpus);

#ifdef STEAM_TE4
	if (!no_steam) te4_steam_init();
#endif

	if (!renderer_backend_probe)
#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
		if (!renderer_lua_facade_selftest)
#endif
			init_openal();

	// RNG init
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	uint32_t renderer_capture_seed;
	if (te4_renderer_capture_random_seed(&renderer_capture_seed)) {
		init_gen_rand(renderer_capture_seed);
		srand((unsigned int)renderer_capture_seed);
	} else
#endif
		init_gen_rand(time(NULL));

	int vid_drv;
	for (vid_drv = 0; vid_drv < SDL_GetNumVideoDrivers(); vid_drv++)
	{
		printf("Available video driver: %s\n", SDL_GetVideoDriver(vid_drv));
	}

	// initialize engine and set up resolution and depth
#ifdef __ANDROID__
	SDL_SetHint(SDL_HINT_ANDROID_TRAP_BACK_BUTTON, "1");
	/* Allow main loop to run process_pending_app_lifecycle() (including headless
	 * background checkpoint save) before sleeping cleanly in SDL_WaitEvent(). */
	SDL_SetHint(SDL_HINT_ANDROID_BLOCK_ON_PAUSE, "0");
#endif
	Uint32 flags = SDL_INIT_VIDEO | (renderer_backend_probe ? 0 : SDL_INIT_JOYSTICK);
	if (!SDL_Init(flags)) {
		printf("cannot initialize SDL: %s\n", SDL_GetError());
		destroy_display_timer_and_lock();
		if (realtimeLock) SDL_DestroyMutex(realtimeLock);
		realtimeLock = NULL;
		deinit_openal();
		return 1;
	}

	if (renderer_backend_probe) {
		int probe_rc = run_renderer_backend_probe();
		destroy_display_timer_and_lock();
		if (realtimeLock) SDL_DestroyMutex(realtimeLock);
		realtimeLock = NULL;
		SDL_Quit();
		return probe_rc;
	}

	{
		int joy_count = 0;
		SDL_JoystickID *joy_ids = SDL_GetJoysticks(&joy_count);
		if (joy_ids && joy_count >= 1) {
			if ((gamepad = SDL_OpenJoystick(joy_ids[0]))) {
				printf("Found gamepad, enabling support\n");
			}
		}
		SDL_free(joy_ids);
	}

	// Filter events, to catch the quit event
	SDL_SetEventFilter(event_filter, NULL);

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	if (renderer_lua_facade_selftest) {
		L = te4_lua_new_state(TE4_LUA_STATE_SELFTEST);
		if (!L) {
			fprintf(stderr,
				"Unable to initialize the Renderer facade selftest Lua state\n");
			return 1;
		}
		luaopen_core(L);
		luaopen_map(L);
		luaopen_shaders(L);
		luaopen_particles(L);
		luaopen_noise(L);
		luaopen_wait(L);
	} else
#endif
	{
#ifdef __ANDROID__
		te4_android_fatal_boot_abort = FALSE;
#endif
		boot_lua(1, FALSE, argc, argv);
	}

	int startup_exit_code = 0;
#ifdef __ANDROID__
	if (te4_android_fatal_boot_abort) {
		startup_exit_code = 1;
		goto shutdown_engine;
	}
#endif

	startup_do_resize_in_progress = TRUE;
	startup_do_resize_exit_code = 0;
	do_resize(WIDTH, HEIGHT, FALSE, FALSE, screen_zoom);
	startup_do_resize_in_progress = FALSE;
	if (startup_do_resize_exit_code != 0 || !window || !renderer_current_context() ||
			(renderer_active_backend_has_native_gl && !maincontext) ||
			screen_width <= 0 || screen_height <= 0) {
		if (startup_do_resize_exit_code == 0)
			printf("error opening screen: %s\n", SDL_GetError());
		startup_exit_code = (startup_do_resize_exit_code != 0) ? startup_do_resize_exit_code : 3;
		goto shutdown_engine;
	}

	SDL_SetWindowTitle(window, "T4Engine");
	TTF_Init();

	/* Sets up OpenGL double buffering */
	resizeWindow(WIDTH, HEIGHT);

	// Allow screensaver to work
	SDL_EnableScreenSaver();
#ifndef __ANDROID__
	SDL_StartTextInput(window);
#else
	log_android_display_metrics("init");
#endif

	// Get OpenGL capabilities
	if (renderer_has_native_gl()) {
		multitexture_active = GLEW_ARB_multitexture;
		shaders_active = GLEW_ARB_shader_objects;
		fbo_active = GLEW_EXT_framebuffer_object || GLEW_ARB_framebuffer_object;
		if (!multitexture_active) shaders_active = FALSE;
		if (!GLEW_VERSION_2_1 || safe_mode)
		{
			multitexture_active = FALSE;
			shaders_active = FALSE;
			fbo_active = FALSE;
		}
	} else if (safe_mode) {
		multitexture_active = FALSE;
		shaders_active = FALSE;
		fbo_active = FALSE;
	} else {
		multitexture_active = TRUE;
		shaders_active = TRUE;
		fbo_active = TRUE;
	}
#ifdef __EMSCRIPTEN__
	/* This backend handles the built-in pipelines, not custom GLSL programs. */
	shaders_active = FALSE;
#endif
	if (safe_mode) printf("Safe mode activated\n");

//	setupDisplayTimer(30);
	{
		int blank_rc = init_blank_surface();
		if (!renderer_has_native_gl() && blank_rc < 0) {
			fprintf(stderr,
				"[RENDERER] non-GL private-white texture initialization "
				"failed (rc=%d).\n", blank_rc);
			startup_exit_code = 1;
			goto shutdown_engine;
		}
	}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
	if (renderer_lua_facade_selftest) {
		int selftest_result = 1;

		if (!renderer_has_native_gl()) {
			fprintf(stderr,
				"RENDERER LUA SELFTEST FAIL: --renderer-lua-facade-selftest "
				"requires a native OpenGL backend (use --renderer=opengl, or "
				"--renderer-backend-probe for sdl_gpu)\n");
		} else if (!fbo_active) {
			fprintf(stderr,
				"RENDERER LUA SELFTEST FAIL: framebuffer objects are unavailable\n");
		} else if (begin_renderer_frame(FALSE) &&
			reset_renderer_legacy_window_state()) {
			selftest_result = te4_renderer_run_lua_facade_selftest(L,
				renderer_context, renderer_fbo_companion,
				renderer_surface_mirror, screen_height);
		}
		if (renderer_context &&
			te4_renderer_context_is_frame_active(renderer_context) &&
			!end_renderer_frame())
			selftest_result = 1;

		lua_close(L);
		L = NULL;
		destroy_renderer_context();
		if (windowIconSurface) SDL_DestroySurface(windowIconSurface);
		windowIconSurface = NULL;
		if (maincontext) SDL_GL_DestroyContext(maincontext);
		maincontext = NULL;
		if (window) SDL_DestroyWindow(window);
		window = NULL;
		reset_window_pixel_size_cache();
		TTF_Quit();
		destroy_display_timer_and_lock();
		if (realtimeLock) SDL_DestroyMutex(realtimeLock);
		realtimeLock = NULL;
		SDL_Quit();
		free(core_def->coretype);
		free(core_def->reboot_engine);
		free(core_def->reboot_engine_version);
		free(core_def->reboot_module);
		free(core_def->reboot_name);
		free(core_def->reboot_einfo);
		free(core_def);
		core_def = NULL;
		return selftest_result;
	}
#endif

	boot_lua(2, FALSE, argc, argv);
#ifdef __ANDROID__
	if (te4_android_fatal_boot_abort) {
		startup_exit_code = 1;
		goto shutdown_engine;
	}
#endif

	pass_command_args(argc, argv);

	// yes its duplicated I know
	{
		int blank_rc = init_blank_surface();
		if (!renderer_has_native_gl() && blank_rc < 0) {
			fprintf(stderr,
				"[RENDERER] non-GL private-white texture initialization "
				"failed after Lua boot (rc=%d).\n", blank_rc);
			startup_exit_code = 1;
			goto shutdown_engine;
		}
	}

#ifdef __EMSCRIPTEN__
	/* Emscripten owns the page event loop. Keep argv valid across a Lua reboot. */
	g_argv = calloc((size_t)argc + 1, sizeof(*g_argv));
	if (!g_argv) {
		startup_exit_code = 1;
		goto shutdown_engine;
	}
	for (int i = 0; i < argc; ++i) {
		g_argv[i] = strdup(argv[i]);
		if (!g_argv[i]) {
			while (i > 0) free(g_argv[--i]);
			free(g_argv);
			g_argv = NULL;
			startup_exit_code = 1;
			goto shutdown_engine;
		}
	}
	emscripten_set_main_loop(browser_frame, 0, 0);
	return 0;
#else
	while (!exit_engine && engine_step(os_autoflush)) {}
#ifdef __ANDROID__
	if (te4_android_fatal_boot_abort) startup_exit_code = 1;
#endif
#endif

shutdown_engine:
	return finish_engine(startup_exit_code, logfile);
}

/* Process one event batch and at most one normal game tick. */
static bool engine_step(bool os_autoflush)
{
	SDL_Event event;
#ifdef __EMSCRIPTEN__
	Uint64 frame_start_ns = SDL_GetTicksNS();
#endif
	(void)os_autoflush;
	process_pending_app_lifecycle();
	if (exit_engine) return FALSE;
#ifndef __EMSCRIPTEN__
	if (SDL_GetAtomicInt(&app_is_active) == 0 || tickPaused) {
		SDL_WaitEvent(NULL);
		process_pending_app_lifecycle();
		if (exit_engine) return FALSE;
	}
#endif
	if (SDL_GetAtomicInt(&app_is_active) != 0) {
		openal_service_pending_resume();
	}

#ifdef SELFEXE_WINDOWS
	if (os_autoflush) _commit(_fileno(stdout));
#endif
#ifdef SELFEXE_MACOSX
	if (os_autoflush) fflush(stdout);
#endif
	/* Drain all pending input/window events first, coalescing redraw and
	 * realtime timer notifications so sustained redraws cannot starve
	 * input handling or on_tick(). */
	bool need_redraw = FALSE;
	bool need_realtime_tick = FALSE;
	while (SDL_PollEvent(&event))
	{
		switch(event.type)
		{
		case SDL_EVENT_WINDOW_RESIZED:
		case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED:
				if (!window || event.window.windowID != SDL_GetWindowID(window))
					break;
				if (!is_fullscreen && event.type == SDL_EVENT_WINDOW_RESIZED) {
					if (event.window.data1 <= 0 || event.window.data2 <= 0)
						break;
					printf("SDL_WINDOWEVENT_RESIZED: %d x %d\n", event.window.data1, event.window.data2);
					do_resize(event.window.data1, event.window.data2, is_fullscreen, is_borderless, screen_zoom);
					if (current_game != LUA_NOREF)
					{
						lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
						lua_pushstring(L, "onResolutionChange");
						lua_gettable(L, -2);
						lua_remove(L, -2);
						lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
						docall(L, 1, 0);
					}
				} else {
					/* Sync actual compositor extent (e.g. desktop fullscreen or HiDPI) without toggling fullscreen. */
					te4_sync_window_pixel_size();
				}
				break;
		case SDL_EVENT_WINDOW_SAFE_AREA_CHANGED:
			if (!window || event.window.windowID != SDL_GetWindowID(window))
				break;
#ifdef __ANDROID__
			log_android_display_metrics("safe_area_changed");
#endif
			call_optional_game_method("onSafeAreaChange");
			break;
		case SDL_EVENT_SCREEN_KEYBOARD_HIDDEN:
#ifdef __ANDROID__
			SDL_SetModState(SDL_KMOD_NONE);
#endif
			call_optional_game_method("onScreenKeyboardHidden");
			break;
		case SDL_EVENT_WINDOW_MOVED: {
				int x, y;
				/* Note: SDL can't resize a fullscreen window, so don't bother! */
				if (!is_fullscreen) {
					SDL_GetWindowPosition(window, &x, &y);
					printf("move %d x %d\n", x, y);
					if (current_game != LUA_NOREF)
					{
						lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
						lua_pushstring(L, "onWindowMoved");
						lua_gettable(L, -2);
						lua_remove(L, -2);
						lua_rawgeti(L, LUA_REGISTRYINDEX, current_game);
						lua_pushnumber(L, x);
						lua_pushnumber(L, y);
						docall(L, 3, 0);
					}
				} else {
					printf("SDL_WINDOWEVENT_MOVED: ignored due to fullscreen\n");
				}
				break;
			}
		case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
			event.type = SDL_EVENT_QUIT;
			SDL_PushEvent(&event);
			break;

		case SDL_EVENT_WINDOW_SHOWN:
		case SDL_EVENT_WINDOW_RESTORED:
		case SDL_EVENT_WINDOW_FOCUS_GAINED:
				if (event.type == SDL_EVENT_WINDOW_RESTORED)
					SDL_SetAtomicInt(&perf_reset_pending, 1);
				SDL_SetModState(SDL_KMOD_NONE);
				/* break from idle */
				//printf("[EVENT HANDLER]: Got a SHOW/FOCUS_GAINED event, restoring full FPS.\n");
				handleIdleTransition(0);
				break;

		case SDL_EVENT_WINDOW_HIDDEN:
		case SDL_EVENT_WINDOW_MINIMIZED:
		case SDL_EVENT_WINDOW_FOCUS_LOST:
				if (event.type == SDL_EVENT_WINDOW_MINIMIZED)
					SDL_SetAtomicInt(&perf_reset_pending, 1);
				/* go idle */
				SDL_SetModState(SDL_KMOD_NONE);
				//printf("[EVENT HANDLER]: Got a HIDDEN/FOCUS_LOST event, going idle.\n");
				handleIdleTransition(1);
				break;

		/* Note: SDL3 SDL_SendAppEvent() delivers WILL/DID_ENTER_BACKGROUND,
		 * WILL/DID_ENTER_FOREGROUND, LOW_MEMORY, and TERMINATING only to
		 * event watchers/filters (never queued), so they are captured in
		 * event_filter() and consumed by process_pending_app_lifecycle(). */
		case SDL_EVENT_QUIT:
			/* handle quit requests */
			exit_engine = TRUE;
			break;
		case SDL_EVENT_USER:
			/* TODO: Enumerate user event codes */
			switch(event.user.code)
			{
			case 0:
				need_redraw = TRUE;
				break;

			case 1:
				on_music_stop();
				break;

			case 2:
				need_realtime_tick = TRUE;
				break;

			case 3:
				process_pending_app_lifecycle();
				break;

			default:
				break;
			}
			break;
		default:
			/* handle key presses */
			if (on_event(&event)) {
				tickPaused = FALSE;
#ifdef __ANDROID__
				te4_android_note_user_input();
#endif
			}
			break;
		}
	}

	if (need_realtime_tick) {
		consume_realtime_timer_event();
	}
#ifdef __EMSCRIPTEN__
	if (need_redraw) {
		clear_redraw_pending_for_dequeue();
	}
#else
	if (need_redraw) {
		consume_redraw_timer_event();
	}
#endif

	/* draw the scene */
	// Note: since realtime_timer_id is accessed, have to lock first
	int doATick = 0;
	SDL_LockMutex(realtimeLock);
		if (!realtime_timer_id && SDL_GetAtomicInt(&app_is_active) != 0 && !tickPaused) {
			doATick = 1;
			realtime_pending = 1;
		}
	SDL_UnlockMutex(realtimeLock);
	if (doATick) {
		lua_Integer pre_serial = 0, pre_session = 0;
		bool pre_eligible = FALSE;
		struct te4_turn_state turn;
		bool normal_turn = false;
		if (!exit_engine && !core_def->corenum && !tickPaused &&
			SDL_GetAtomicInt(&app_is_active) != 0 &&
			(!renderer_current_context() || !te4_renderer_context_is_frame_active(renderer_current_context()))) {
			pre_eligible = te4_query_autoexplore_burst(L, &pre_serial, &pre_session);
			normal_turn = !pre_eligible && !SDL_GetAtomicInt(&app_lifecycle_dirty) &&
				te4_query_mobile_turn_burst(L, &turn);
		}

		struct te4_turn_batch batch;
		if (turn_browser && pre_eligible) pre_eligible = te4_begin_travel_batch(L, &batch);
		if (normal_turn) {
			batch = te4_begin_turn_batch(L, turn.game);
			normal_turn = te4_run_turn_tick(&batch);
		} else if (turn_browser && pre_eligible) {
			pre_eligible = te4_run_turn_tick(&batch);
		} else {
			on_tick();
		}
		SDL_LockMutex(realtimeLock);
		realtime_pending = 0;
		SDL_UnlockMutex(realtimeLock);

		/* Never burst past a step or a change of activity, including on the
		 * initial tick. The browser includes that tick in the time budget. */
		if (!exit_engine && !core_def->corenum && !tickPaused &&
			SDL_GetAtomicInt(&app_is_active) != 0 &&
			(!renderer_current_context() || !te4_renderer_context_is_frame_active(renderer_current_context()))) {
			lua_Integer start_serial = 0, start_session = 0;
			bool post_eligible = te4_query_autoexplore_burst(L, &start_serial, &start_session);
			bool same_travel = pre_eligible && post_eligible && start_serial == pre_serial && start_session == pre_session;
			if (same_travel && turn_browser) {
				te4_browser_travel_burst(&batch, start_serial, start_session);
			} else if (same_travel) {
				Uint64 burst_start = SDL_GetTicksNS();
				for (int extra = 0; extra < 11; extra++) {
					int doExtra = 0;
					lua_Integer cur_serial = 0, cur_session = 0;
					if (exit_engine || core_def->corenum || tickPaused ||
						SDL_GetAtomicInt(&app_is_active) == 0) {
						break;
					}
					if ((SDL_GetTicksNS() - burst_start) >= 4000000ULL) {
						break;
					}
					if (te4_has_pending_interrupt_event()) {
						break;
					}
					if ((SDL_GetTicksNS() - burst_start) >= 4000000ULL) {
						break;
					}
					SDL_LockMutex(realtimeLock);
					if (!realtime_timer_id && SDL_GetAtomicInt(&app_is_active) != 0 && !tickPaused) {
						doExtra = 1;
						realtime_pending = 1;
					}
					SDL_UnlockMutex(realtimeLock);
					if (!doExtra) break;
					on_tick();
					SDL_LockMutex(realtimeLock);
					realtime_pending = 0;
					SDL_UnlockMutex(realtimeLock);
					if (!te4_query_autoexplore_burst(L, &cur_serial, &cur_session) ||
						cur_serial != start_serial || cur_session != start_session) {
						break;
					}
				}
			} else if (normal_turn && !post_eligible && !SDL_GetAtomicInt(&app_lifecycle_dirty)) {
				te4_mobile_turn_burst(L, turn, &batch);
			}
		}
	}

#ifdef __EMSCRIPTEN__
	/* Drive browser redraws from requestAnimationFrame after processing events
	 * and bounded ticks, using a phase-preserving deadline accumulator so
	 * 60/75/90/120/144/165/240 Hz displays all hit the requested average FPS
	 * without setTimeout aliasing or catch-up bursts after backgrounding. */
	if (!exit_engine && !core_def->corenum && emscripten_redraw_enabled &&
		SDL_GetAtomicInt(&app_is_active) != 0) {
		Uint64 period_ns = display_timer_period_ns > 0u ? display_timer_period_ns : 16666667ULL;
		Uint64 jitter_ns = period_ns / 8u;
		if (jitter_ns > 2000000ULL) jitter_ns = 2000000ULL;
		if (emscripten_redraw_next_ns == 0u ||
			emscripten_redraw_next_ns <= jitter_ns ||
			frame_start_ns >= emscripten_redraw_next_ns - jitter_ns) {
			if (emscripten_redraw_next_ns == 0u ||
				(frame_start_ns > emscripten_redraw_next_ns &&
				 frame_start_ns - emscripten_redraw_next_ns >= period_ns)) {
				emscripten_redraw_next_ns = (frame_start_ns <= UINT64_MAX - period_ns) ?
					(frame_start_ns + period_ns) : UINT64_MAX;
			} else {
				emscripten_redraw_next_ns = (emscripten_redraw_next_ns <= UINT64_MAX - period_ns) ?
					(emscripten_redraw_next_ns + period_ns) : UINT64_MAX;
			}
			consume_redraw_timer_event();
		}
	}
#endif

	/* Reboot the lua engine */
	if (core_def->corenum)
	{
		// Just reboot the lua VM
		if (core_def->corenum == TE4CORE_VERSION)
		{
			tickPaused = FALSE;
			setupRealtime(0);
#ifdef __ANDROID__
			te4_android_fatal_boot_abort = FALSE;
#endif
			boot_lua(1, TRUE, g_argc, g_argv);
#ifdef __ANDROID__
			if (te4_android_fatal_boot_abort) {
				return FALSE;
			}
#endif
			boot_lua(2, TRUE, g_argc, g_argv);
#ifdef __ANDROID__
			if (te4_android_fatal_boot_abort) {
				return FALSE;
			}
#endif
		}
		// Clean up and tell the runner to run a different core
		else
		{
			current_mousehandler = LUA_NOREF;
			current_keyhandler = LUA_NOREF;
			current_game = LUA_NOREF;
			mouse_drag_tex = 0;
			mouse_drag_tex_ref = LUA_NOREF;
			lua_close(L);
			L = NULL;
			free_particles_thread();
			free_profile_thread();
			PHYSFS_deinit();
			return FALSE;
		}
	}
	return !exit_engine;
}

static int finish_engine(int startup_exit_code, FILE *logfile)
{
	(void)logfile;
	// Clean up locks.
	printf("Cleaning up!\n");
	destroy_display_timer_and_lock();
	cleanupTimerLock(realtimeLock, &realtime_timer_id, &realtime_pending);
	realtimeLock = NULL;
	
	printf("Terminating!\n");
	SDL_SetEventFilter(NULL, NULL);
	if (L) {
		current_mousehandler = LUA_NOREF;
		current_keyhandler = LUA_NOREF;
		current_game = LUA_NOREF;
		mouse_drag_tex = 0;
		mouse_drag_tex_ref = LUA_NOREF;
		lua_close(L);
		L = NULL;
	}
	te4_web_terminate();
	printf("Webcore shutdown complete\n");
	destroy_renderer_context();
	if (windowIconSurface) SDL_DestroySurface(windowIconSurface);
	windowIconSurface = NULL;
	if (maincontext) SDL_GL_DestroyContext(maincontext);
	maincontext = NULL;
	if (window) SDL_DestroyWindow(window);
	window = NULL;
	reset_window_pixel_size_cache();
	// Restore default gamma on exit.
	/* SDL_SetWindowBrightness removed in SDL3 */
//	SDL_Quit();
	printf("SDL shutdown complete\n");
	deinit_openal();
	printf("OpenAL shutdown complete\n");
	printf("Thanks for having fun!\n");

	if (startup_exit_code != 0) {
		if (core_def) {
			free(core_def->coretype);
			free(core_def->reboot_engine);
			free(core_def->reboot_engine_version);
			free(core_def->reboot_module);
			free(core_def->reboot_name);
			free(core_def->reboot_einfo);
			free(core_def);
			core_def = NULL;
		}
		return startup_exit_code;
	}

#ifdef SELFEXE_WINDOWS
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	if (!te4_renderer_capture_enabled())
#endif
		TerminateProcess(GetCurrentProcess(), 0);
	fclose(stdout);
#endif
#ifdef SELFEXE_MACOSX
	fclose(stdout);
#endif
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	if (te4_renderer_capture_enabled() &&
		!te4_renderer_capture_completed() && renderer_capture_exit_code == 0)
		renderer_capture_exit_code = 1;
	return renderer_capture_exit_code;
#else
	return 0;
#endif
}

static const void *renderer_mouse_drag_texture_identity(void)
{
	const void *identity = NULL;

	if (!L || mouse_drag_tex_ref == LUA_NOREF) return NULL;
	lua_rawgeti(L, LUA_REGISTRYINDEX, mouse_drag_tex_ref);
	if (lua_isuserdata(L, -1))
		identity = lua_touserdata(L, -1);
	lua_pop(L, 1);
	return identity;
}

static bool renderer_try_mouse_drag_quad(
	const float vertices[2 * 4],
	const float texcoords[2 * 4],
	const float colors[4 * 4])
{
	const void *identity = renderer_mouse_drag_texture_identity();
	te4_renderer_legacy_surface_view surface;
	te4_renderer_texture_binding binding;
	te4_renderer_legacy_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;
	te4_renderer_status status;
	uint32_t vertex;

	if (te4_renderer_legacy_texture_draw_bridge_clip_is_empty(
			renderer_texture_draw_bridge))
		return TRUE;
	memset(&surface, 0, sizeof(surface));
	if (!identity || !renderer_surface_mirror ||
		!te4_renderer_legacy_surface_mirror_lookup(renderer_surface_mirror,
			identity, &surface) ||
		surface.dimension != TE4_RENDERER_TEXTURE_2D) {
		if (renderer_state_adapter) {
			status =
				te4_renderer_legacy_state_mark_texture_unit_legacy_only(
					renderer_state_adapter, 0);
			if (status != TE4_RENDERER_OK) {
				error.message[0] = '\0';
				report_renderer_error("mouse-drag texture state", status,
					&error);
				exit_engine = TRUE;
				return TRUE;
			}
		}
		return FALSE;
	}

	if (!renderer_state_adapter || !renderer_texture_draw_bridge)
		return FALSE;
	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = 0;
	binding.view = surface.view;
	binding.sampler = surface.sampler;
	status = te4_renderer_legacy_state_bind_texture(renderer_state_adapter,
		&binding);
	if (status != TE4_RENDERER_OK) {
		error.message[0] = '\0';
		report_renderer_error("mouse-drag texture state", status, &error);
		exit_engine = TRUE;
		return TRUE;
	}

	memset(&desc, 0, sizeof(desc));
	desc.owner_identity = identity;
	for (vertex = 0; vertex < 4; ++vertex) {
		desc.quad.position[vertex][0] = vertices[vertex * 2u];
		desc.quad.position[vertex][1] = vertices[vertex * 2u + 1u];
		desc.quad.position[vertex][2] = 0.0f;
		memcpy(desc.quad.color[vertex], &colors[vertex * 4u],
			sizeof(desc.quad.color[vertex]));
		memcpy(desc.quad.uv[vertex], &texcoords[vertex * 2u],
			sizeof(desc.quad.uv[vertex]));
	}
	result = te4_renderer_legacy_texture_draw_bridge_submit_quad(
		renderer_texture_draw_bridge, &desc, &error);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		report_renderer_error("mouse-drag Texture DrawCommand",
			TE4_RENDERER_BACKEND_FAILURE, &error);
		exit_engine = TRUE;
		return TRUE;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SKIPPED) return TRUE;
	if (result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) return FALSE;
	return !renderer_compat_resolved_draw_needs_native_twin();
}
