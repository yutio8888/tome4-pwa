#ifdef TE4_RENDERER_CAPTURE_RUNNER

#include <errno.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tSDL.h"
#include "lua.h"
#include "lauxlib.h"

#include "renderer/renderer.h"
#include "renderer/texture.h"

#define TE4_CAPTURE_PATH_CAPACITY 4096u
#define TE4_CAPTURE_SCENE_CAPACITY 128u
#define TE4_CAPTURE_SCENE_DRIVER_CAPACITY 64u

extern int docall(lua_State *state, int argument_count, int result_count);

typedef struct te4_renderer_capture_state {
	int configured;
	int enabled;
	int completed;
	int has_random_seed;
	int fixed_timing_armed;
	int scene_driver_primed;
	int scene_driver_applied;
	int scene_driver_game_reference;
	uint32_t random_seed;
	uint32_t fixed_keyframes_per_redraw;
	uint32_t fixed_window_width;
	uint32_t fixed_window_height;
	uint64_t virtual_keyframes;
	uint64_t virtual_frame_keyframes;
	uint64_t target_redraw;
	uint64_t observed_redraws;
	char png_path[TE4_CAPTURE_PATH_CAPACITY];
	char metadata_path[TE4_CAPTURE_PATH_CAPACITY];
	char scene[TE4_CAPTURE_SCENE_CAPACITY];
	char scene_driver[TE4_CAPTURE_SCENE_DRIVER_CAPACITY];
} te4_renderer_capture_state;

static te4_renderer_capture_state capture_state;

static int capture_copy_option(char *destination, size_t capacity,
	const char *source, const char *name)
{
	size_t length;

	if (!destination || capacity == 0 || !source || source[0] == '\0') {
		fprintf(stderr, "renderer capture: %s requires a value\n", name);
		return 0;
	}
	length = strlen(source);
	if (length >= capacity) {
		fprintf(stderr, "renderer capture: %s value is too long\n", name);
		return 0;
	}
	memcpy(destination, source, length + 1u);
	return 1;
}

static int capture_parse_redraw_count(const char *source,
	uint64_t *out_count)
{
	char *end = NULL;
	unsigned long long value;

	if (!source || !out_count) return 0;
	errno = 0;
	value = strtoull(source, &end, 10);
	if (errno != 0 || end == source || *end != '\0' || value == 0 ||
		value > UINT64_C(1000000))
		return 0;
	*out_count = (uint64_t)value;
	return 1;
}

static int capture_parse_random_seed(const char *source,
	uint32_t *out_seed)
{
	char *end = NULL;
	unsigned long long value;

	if (!source || !out_seed || source[0] == '\0' || source[0] == '-')
		return 0;
	errno = 0;
	value = strtoull(source, &end, 10);
	if (errno != 0 || end == source || *end != '\0' || value > UINT32_MAX)
		return 0;
	*out_seed = (uint32_t)value;
	return 1;
}

static int capture_parse_fixed_keyframes(const char *source,
	uint32_t *out_keyframes)
{
	char *end = NULL;
	unsigned long value;

	if (!source || !out_keyframes || source[0] == '\0' ||
		source[0] == '-')
		return 0;
	errno = 0;
	value = strtoul(source, &end, 10);
	if (errno != 0 || end == source || *end != '\0' || value == 0 ||
		value > 30u)
		return 0;
	*out_keyframes = (uint32_t)value;
	return 1;
}

static int capture_parse_window_extent(const char *source,
	uint32_t *out_width, uint32_t *out_height)
{
	char *separator;
	char *end = NULL;
	unsigned long width;
	unsigned long height;

	if (!source || !out_width || !out_height || source[0] == '\0' ||
		source[0] == '-')
		return 0;
	errno = 0;
	width = strtoul(source, &separator, 10);
	if (errno != 0 || separator == source ||
		(*separator != 'x' && *separator != 'X'))
		return 0;
	errno = 0;
	height = strtoul(separator + 1, &end, 10);
	if (errno != 0 || end == separator + 1 || *end != '\0' ||
		width == 0 || height == 0 || width > 16384u || height > 16384u)
		return 0;
	*out_width = (uint32_t)width;
	*out_height = (uint32_t)height;
	return 1;
}

int te4_renderer_capture_configure(int argc, char **argv)
{
	int saw_option = 0;
	int index;

	memset(&capture_state, 0, sizeof(capture_state));
	capture_state.scene_driver_game_reference = LUA_NOREF;
	capture_state.configured = 1;
	capture_state.target_redraw = 30u;
	memcpy(capture_state.scene, "unspecified", sizeof("unspecified"));
	memcpy(capture_state.scene_driver, "none", sizeof("none"));
	for (index = 1; index < argc; ++index) {
		const char *argument = argv[index];
		const char *value;

		if (strcmp(argument, "--renderer-capture-png") == 0 ||
			strcmp(argument, "--renderer-capture-metadata") == 0 ||
			strcmp(argument, "--renderer-capture-scene") == 0 ||
			strcmp(argument, "--renderer-capture-scene-driver") == 0 ||
			strcmp(argument, "--renderer-capture-after-redraws") == 0 ||
			strcmp(argument, "--renderer-capture-seed") == 0 ||
			strcmp(argument, "--renderer-capture-window-extent") == 0 ||
			strcmp(argument,
				"--renderer-capture-fixed-keyframes-per-redraw") == 0) {
			saw_option = 1;
			if (index + 1 >= argc) {
				fprintf(stderr, "renderer capture: %s requires a value\n",
					argument);
				return -1;
			}
			value = argv[++index];
			if (strcmp(argument, "--renderer-capture-png") == 0) {
				if (!capture_copy_option(capture_state.png_path,
					sizeof(capture_state.png_path), value, argument))
					return -1;
			} else if (strcmp(argument,
				"--renderer-capture-metadata") == 0) {
				if (!capture_copy_option(capture_state.metadata_path,
					sizeof(capture_state.metadata_path), value, argument))
					return -1;
			} else if (strcmp(argument,
				"--renderer-capture-scene") == 0) {
				if (!capture_copy_option(capture_state.scene,
					sizeof(capture_state.scene), value, argument))
					return -1;
			} else if (strcmp(argument,
				"--renderer-capture-scene-driver") == 0) {
				if (strcmp(value, "static-main-menu") != 0 &&
					strcmp(value, "static-boot-map") != 0) {
					fprintf(stderr,
						"renderer capture: unsupported scene driver %s\n",
						value);
					return -1;
				}
				if (!capture_copy_option(capture_state.scene_driver,
					sizeof(capture_state.scene_driver), value, argument))
					return -1;
			} else if (strcmp(argument,
				"--renderer-capture-after-redraws") == 0 &&
				!capture_parse_redraw_count(value,
				&capture_state.target_redraw)) {
				fprintf(stderr,
					"renderer capture: redraw count must be in [1,1000000]\n");
				return -1;
			} else if (strcmp(argument, "--renderer-capture-seed") == 0) {
				if (!capture_parse_random_seed(value,
					&capture_state.random_seed)) {
					fprintf(stderr,
						"renderer capture: seed must be in [0,4294967295]\n");
					return -1;
				}
				capture_state.has_random_seed = 1;
			} else if (strcmp(argument,
				"--renderer-capture-window-extent") == 0) {
				if (!capture_parse_window_extent(value,
					&capture_state.fixed_window_width,
					&capture_state.fixed_window_height)) {
					fprintf(stderr,
						"renderer capture: window extent must be WIDTHxHEIGHT with each dimension in [1,16384]\n");
					return -1;
				}
			} else if (strcmp(argument,
				"--renderer-capture-fixed-keyframes-per-redraw") == 0) {
				if (!capture_parse_fixed_keyframes(value,
					&capture_state.fixed_keyframes_per_redraw)) {
					fprintf(stderr,
						"renderer capture: fixed keyframes per redraw must be in [1,30]\n");
					return -1;
				}
			}
		}
	}
	if (!saw_option) return 0;
	if (capture_state.png_path[0] == '\0') {
		fprintf(stderr,
			"renderer capture: --renderer-capture-png is required\n");
		return -1;
	}
	if (capture_state.metadata_path[0] == '\0') {
		size_t png_length = strlen(capture_state.png_path);
		if (png_length + sizeof(".json") >
			sizeof(capture_state.metadata_path)) {
			fprintf(stderr,
				"renderer capture: derived metadata path is too long\n");
			return -1;
		}
		memcpy(capture_state.metadata_path, capture_state.png_path,
			png_length);
		memcpy(capture_state.metadata_path + png_length, ".json",
			sizeof(".json"));
	}
	if (strcmp(capture_state.png_path, capture_state.metadata_path) == 0) {
		fprintf(stderr,
			"renderer capture: PNG and metadata paths must differ\n");
		return -1;
	}
	capture_state.enabled = 1;
	fprintf(stdout,
		"renderer capture: armed scene=%s after=%" PRIu64,
		capture_state.scene, capture_state.target_redraw);
	if (capture_state.has_random_seed)
		fprintf(stdout, " seed=%" PRIu32, capture_state.random_seed);
	if (capture_state.fixed_keyframes_per_redraw != 0)
		fprintf(stdout, " fixed-keyframes=%" PRIu32,
			capture_state.fixed_keyframes_per_redraw);
	if (strcmp(capture_state.scene_driver, "none") != 0)
		fprintf(stdout, " driver=%s", capture_state.scene_driver);
	if (capture_state.fixed_window_width != 0)
		fprintf(stdout, " window=%" PRIu32 "x%" PRIu32,
			capture_state.fixed_window_width,
			capture_state.fixed_window_height);
	fprintf(stdout, " png=%s metadata=%s\n",
		capture_state.png_path, capture_state.metadata_path);
	return 0;
}

int te4_renderer_capture_enabled(void)
{
	return capture_state.configured && capture_state.enabled;
}

int te4_renderer_capture_completed(void)
{
	return capture_state.completed;
}

int te4_renderer_capture_random_seed(uint32_t *out_seed)
{
	if (!te4_renderer_capture_enabled() ||
		!capture_state.has_random_seed || !out_seed)
		return 0;
	*out_seed = capture_state.random_seed;
	return 1;
}

int te4_renderer_capture_fixed_window_extent(int *out_width, int *out_height)
{
	if (!te4_renderer_capture_enabled() ||
		capture_state.fixed_window_width == 0 || !out_width || !out_height)
		return 0;
	*out_width = (int)capture_state.fixed_window_width;
	*out_height = (int)capture_state.fixed_window_height;
	return 1;
}

static int capture_require_boot_game(lua_State *state,
	int current_game_reference)
{
	const char *short_name;

	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	if (!lua_istable(state, -1))
		return luaL_error(state,
			"%s requires a table current game",
			capture_state.scene_driver);
	lua_getfield(state, -1, "__mod_info");
	if (!lua_istable(state, -1))
		return luaL_error(state,
			"%s current game has no module metadata",
			capture_state.scene_driver);
	lua_getfield(state, -1, "short_name");
	short_name = lua_tostring(state, -1);
	if (!short_name || strcmp(short_name, "boot") != 0)
		return luaL_error(state,
			"%s requires the boot module",
			capture_state.scene_driver);
	lua_pop(state, 2);
	return lua_gettop(state);
}

static int capture_prime_static_boot_scene(lua_State *state)
{
	int current_game_reference = (int)lua_tointeger(state,
		lua_upvalueindex(1));
	int game_index = capture_require_boot_game(state,
		current_game_reference);

	lua_pushboolean(state, 1);
	lua_setfield(state, game_index, "stopped");

	lua_getglobal(state, "core");
	lua_getfield(state, -1, "game");
	lua_getfield(state, -1, "setRealtime");
	if (!lua_isfunction(state, -1))
		return luaL_error(state,
			"%s cannot disable realtime ticks",
			capture_state.scene_driver);
	lua_pushnumber(state, 0);
	lua_call(state, 1, 0);
	return 0;
}

static int capture_finalize_static_boot_map(lua_State *state)
{
	static const char script[] =
		"local game = ...\n"
		"assert(type(game) == 'table', 'static-boot-map requires a table current game')\n"
		"assert(game.__mod_info and game.__mod_info.short_name == 'boot', 'static-boot-map requires the boot module')\n"
		"assert(game.level and game.level.map and game.level.map.finished, 'static-boot-map requires a finished boot map')\n"
		"assert(type(game.level.e_array) == 'table', 'static-boot-map requires the boot entity array')\n"
		"assert(game.player and type(game.player.x) == 'number' and type(game.player.y) == 'number', 'static-boot-map requires a positioned player')\n"
		"assert(type(game.dialogs) == 'table' and type(game.unregisterDialog) == 'function', 'static-boot-map requires the boot dialog stack')\n"
		"assert(game.logdisplay and type(game.logdisplay.empty) == 'function', 'static-boot-map requires the boot log display')\n"
		"assert(game.fbo and game.fbo_shader and game.fbo_shader.shad, 'static-boot-map requires the map FBO path')\n"
		"assert(game.full_fbo and game.full_fbo_shader and game.full_fbo_shader.shad, 'static-boot-map requires the full-frame post path')\n"
		"assert(_2DNoise, 'static-boot-map requires the boot noise texture')\n"
		"local map = game.level.map\n"
		"assert(type(map.particles) == 'table' and type(map.z_particles) == 'table', 'static-boot-map requires the boot map particle tables')\n"
		"assert(type(map.centerViewAround) == 'function', 'static-boot-map requires map centering')\n"
		"while #game.dialogs > 0 do\n"
		"  local count = #game.dialogs\n"
		"  game:unregisterDialog(game.dialogs[count])\n"
		"  assert(#game.dialogs == count - 1, 'static-boot-map could not drain the dialog stack')\n"
		"end\n"
		"game.logdisplay:empty()\n"
		"game.tooltip = nil\n"
		"game.floating_tooltip_pos = nil\n"
		"game.__coroutines = {}\n"
		"game.handleEvents = function() end\n"
		"game.tick = function() return true end\n"
		"game._timers_cb = nil\n"
		"game.player.ai = nil\n"
		"game.player.player_waypoint = nil\n"
		"for _, entity in ipairs(game.level.e_array) do\n"
		"  if type(entity.resetMoveAnim) == 'function' then entity:resetMoveAnim() end\n"
		"  if type(entity.closeParticles) == 'function' then entity:closeParticles() end\n"
		"  entity.__particles = {}\n"
		"  if type(entity.defineDisplayCallback) == 'function' then entity:defineDisplayCallback() end\n"
		"end\n"
		"if game.flyers and type(game.flyers.empty) == 'function' then game.flyers:empty() end\n"
		"while #map.particles > 0 do\n"
		"  local emitter = table.remove(map.particles)\n"
		"  if emitter.on_remove then emitter:on_remove() end\n"
		"  emitter.dead = true\n"
		"end\n"
		"map.particles_todel = {}\n"
		"for z in pairs(map.z_particles) do map.z_particles[z] = {} end\n"
		"map:centerViewAround(game.player.x, game.player.y)\n"
		"map.changed = true\n"
		"game.stopped = false\n";
	int current_game_reference = (int)lua_tointeger(state,
		lua_upvalueindex(1));

	if (luaL_loadbuffer(state, script, sizeof(script) - 1u,
		"=renderer-capture-static-boot-map") != 0)
		return lua_error(state);
	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	lua_call(state, 1, 0);
	return 0;
}

static int capture_call_scene_driver(lua_State *state,
	int current_game_reference, lua_CFunction function)
{
	int stack_base;
	int status;

	if (!state || current_game_reference < 0 || !function) return -1;
	stack_base = lua_gettop(state);
	lua_pushinteger(state, current_game_reference);
	lua_pushcclosure(state, function, 1);
	status = lua_pcall(state, 0, 0, 0);
	if (status != 0) {
		fprintf(stderr, "renderer capture: scene driver %s failed: %s\n",
			capture_state.scene_driver,
			lua_tostring(state, -1) ? lua_tostring(state, -1) :
				"unknown Lua error");
		lua_settop(state, stack_base);
		return -1;
	}
	lua_settop(state, stack_base);
	return 0;
}

static int capture_retain_scene_driver_game(lua_State *state,
	int current_game_reference)
{
	if (!state || current_game_reference < 0 ||
		capture_state.scene_driver_game_reference >= 0)
		return 0;
	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	if (!lua_istable(state, -1)) {
		lua_pop(state, 1);
		return 0;
	}
	capture_state.scene_driver_game_reference =
		luaL_ref(state, LUA_REGISTRYINDEX);
	return capture_state.scene_driver_game_reference >= 0;
}

static int capture_scene_driver_game_matches(lua_State *state,
	int current_game_reference)
{
	int matches;

	if (!state || current_game_reference < 0 ||
		capture_state.scene_driver_game_reference < 0)
		return 0;
	lua_rawgeti(state, LUA_REGISTRYINDEX,
		capture_state.scene_driver_game_reference);
	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	matches = lua_rawequal(state, -2, -1);
	lua_pop(state, 2);
	return matches;
}

static void capture_release_scene_driver_game(lua_State *state)
{
	if (state && capture_state.scene_driver_game_reference >= 0)
		luaL_unref(state, LUA_REGISTRYINDEX,
			capture_state.scene_driver_game_reference);
	capture_state.scene_driver_game_reference = LUA_NOREF;
}

int te4_renderer_capture_on_current_game(lua_State *state,
	int current_game_reference)
{
	if (!te4_renderer_capture_enabled() ||
		strcmp(capture_state.scene_driver, "none") == 0 ||
		capture_state.completed)
		return 0;
	if (capture_state.scene_driver_applied ||
		capture_state.scene_driver_primed) {
		if (!capture_scene_driver_game_matches(state,
			current_game_reference)) {
			fprintf(stderr,
				"renderer capture: scene driver %s observed a different current game\n",
				capture_state.scene_driver);
			return -1;
		}
		return 0;
	}
	if (capture_call_scene_driver(state, current_game_reference,
		capture_prime_static_boot_scene) != 0)
		return -1;
	if (!capture_retain_scene_driver_game(state,
		current_game_reference)) {
		fprintf(stderr,
			"renderer capture: scene driver %s could not retain its current game\n",
			capture_state.scene_driver);
		return -1;
	}
	capture_state.scene_driver_primed = 1;
	if (strcmp(capture_state.scene_driver, "static-main-menu") == 0)
		capture_state.scene_driver_applied = 1;
	return 0;
}

int te4_renderer_capture_prepare_normal_redraw(lua_State *state,
	int current_game_reference)
{
	if (!te4_renderer_capture_enabled()) return 0;
	if (capture_state.scene_driver_primed &&
		!capture_scene_driver_game_matches(state,
			current_game_reference)) {
		fprintf(stderr,
			"renderer capture: scene driver %s lost its primed current game\n",
			capture_state.scene_driver);
		return -1;
	}
	if (strcmp(capture_state.scene_driver, "static-boot-map") == 0 &&
		capture_state.scene_driver_primed &&
		!capture_state.scene_driver_applied) {
		if (capture_call_scene_driver(state,
			capture_state.scene_driver_game_reference,
			capture_finalize_static_boot_map) != 0)
			return -1;
		capture_state.scene_driver_applied = 1;
	}
	if (capture_state.fixed_keyframes_per_redraw != 0 &&
		!capture_state.fixed_timing_armed && current_game_reference >= 0) {
		capture_state.fixed_timing_armed = 1;
		capture_state.virtual_keyframes = 0;
		capture_state.virtual_frame_keyframes = 0;
	}
	return 0;
}

static uint64_t capture_virtual_millis(uint64_t keyframes)
{
	return (keyframes / UINT64_C(30)) * UINT64_C(1000) +
		((keyframes % UINT64_C(30)) * UINT64_C(1000)) / UINT64_C(30);
}

int te4_renderer_capture_advance_fixed_timing(int animations_paused,
	int *out_keyframes, int *out_frame_millis)
{
	uint64_t millis;

	if (!te4_renderer_capture_enabled() ||
		capture_state.fixed_keyframes_per_redraw == 0 ||
		!out_keyframes || !out_frame_millis)
		return 0;
	*out_keyframes = 0;
	if (capture_state.fixed_timing_armed) {
		capture_state.virtual_keyframes +=
			capture_state.fixed_keyframes_per_redraw;
		if (!animations_paused)
			capture_state.virtual_frame_keyframes +=
				capture_state.fixed_keyframes_per_redraw;
		*out_keyframes = (int)capture_state.fixed_keyframes_per_redraw;
	}
	millis = capture_virtual_millis(capture_state.virtual_frame_keyframes);
	if (millis > (uint64_t)INT_MAX) {
		fprintf(stderr, "renderer capture: fixed timeline overflow\n");
		*out_frame_millis = INT_MAX;
	} else {
		*out_frame_millis = (int)millis;
	}
	return 1;
}

int te4_renderer_capture_time_millis(uint64_t *out_millis)
{
	if (!te4_renderer_capture_enabled() ||
		capture_state.fixed_keyframes_per_redraw == 0 || !out_millis)
		return 0;
	*out_millis = capture_virtual_millis(capture_state.virtual_keyframes);
	return 1;
}

static uint64_t capture_hash_bytes(const unsigned char *bytes,
	size_t byte_count)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	for (index = 0; index < byte_count; ++index) {
		hash ^= bytes[index];
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static uint32_t capture_read_be32(const unsigned char *bytes)
{
	return ((uint32_t)bytes[0] << 24u) |
		((uint32_t)bytes[1] << 16u) |
		((uint32_t)bytes[2] << 8u) |
		(uint32_t)bytes[3];
}

static int capture_temp_path(const char *path, char *temporary,
	size_t capacity)
{
	size_t length = path ? strlen(path) : 0;

	if (!path || !temporary || length + sizeof(".tmp") > capacity)
		return 0;
	memcpy(temporary, path, length);
	memcpy(temporary + length, ".tmp", sizeof(".tmp"));
	return 1;
}

static int capture_write_blob(const char *path, const void *bytes,
	size_t byte_count)
{
	char temporary[TE4_CAPTURE_PATH_CAPACITY + sizeof(".tmp")];
	FILE *file;
	int ok;

	if (!capture_temp_path(path, temporary, sizeof(temporary))) return 0;
	file = fopen(temporary, "wb");
	if (!file) {
		fprintf(stderr, "renderer capture: unable to open %s: %s\n",
			temporary, strerror(errno));
		return 0;
	}
	ok = fwrite(bytes, 1u, byte_count, file) == byte_count;
	if (fclose(file) != 0) ok = 0;
	if (!ok || rename(temporary, path) != 0) {
		fprintf(stderr, "renderer capture: unable to publish %s: %s\n",
			path, strerror(errno));
		(void)remove(temporary);
		return 0;
	}
	return 1;
}

static int capture_write_json_string(FILE *file, const char *value)
{
	const unsigned char *cursor = (const unsigned char *)(value ? value : "");

	if (fputc('"', file) == EOF) return 0;
	while (*cursor) {
		unsigned char byte = *cursor++;
		if (byte == '"' || byte == '\\') {
			if (fputc('\\', file) == EOF || fputc(byte, file) == EOF)
				return 0;
		} else if (byte < 0x20u) {
			if (fprintf(file, "\\u%04x", (unsigned int)byte) < 0)
				return 0;
		} else if (fputc(byte, file) == EOF) {
			return 0;
		}
	}
	return fputc('"', file) != EOF;
}

static const char *capture_platform(void)
{
#if defined(SELFEXE_MACOSX)
	return "macos";
#elif defined(SELFEXE_WINDOWS)
	return "windows";
#elif defined(SELFEXE_LINUX)
	return "linux";
#elif defined(SELFEXE_BSD)
	return "bsd";
#else
	return "unknown";
#endif
}

static int capture_write_metadata(const unsigned char *png,
	size_t png_size,
	uint32_t png_width,
	uint32_t png_height,
	uint8_t png_color_type,
	uint64_t png_hash,
	te4_renderer_context *context,
	SDL_Window *window,
	int engine_width,
	int engine_height,
	float zoom,
	long total_keyframes_before_screenshot,
	long total_keyframes_at_readback)
{
	char temporary[TE4_CAPTURE_PATH_CAPACITY + sizeof(".tmp")];
	te4_renderer_backend_info backend_info;
	te4_renderer_error error;
	uint32_t drawable_width = 0;
	uint32_t drawable_height = 0;
	uint64_t zoom_micros;
	uint64_t logical_width_micros;
	uint64_t logical_height_micros;
	uint64_t virtual_millis_before_screenshot = 0;
	uint64_t virtual_millis_at_readback = 0;
	const char *video_driver;
	const char *backend_name;
	int window_width = 0;
	int window_height = 0;
	FILE *file;
	int ok = 1;

	(void)png;
	error.message[0] = '\0';
	if (!context || !window || zoom <= 0.0f ||
		te4_renderer_context_window_target_extent(context, &drawable_width,
			&drawable_height, &error) != TE4_RENDERER_OK ||
		te4_renderer_context_query_backend_info(context, &backend_info,
			&error) != TE4_RENDERER_OK ||
		!capture_temp_path(capture_state.metadata_path, temporary,
			sizeof(temporary))) {
		fprintf(stderr, "renderer capture: unable to collect metadata: %s\n",
			error.message[0] ? error.message : "invalid capture state");
		return 0;
	}
	SDL_GetWindowSize(window, &window_width, &window_height);
	if (window_width <= 0 || window_height <= 0 || drawable_width == 0 ||
		drawable_height == 0 || engine_width <= 0 || engine_height <= 0 ||
		total_keyframes_before_screenshot < 0 ||
		total_keyframes_at_readback < total_keyframes_before_screenshot) {
		fprintf(stderr,
			"renderer capture: invalid extent or keyframe metadata\n");
		return 0;
	}
	if (capture_state.fixed_window_width != 0 &&
		((uint32_t)window_width != capture_state.fixed_window_width ||
		(uint32_t)window_height != capture_state.fixed_window_height ||
		engine_width != window_width || engine_height != window_height)) {
		fprintf(stderr,
			"renderer capture: fixed window extent was not preserved by the engine\n");
		return 0;
	}
	if (capture_state.fixed_keyframes_per_redraw != 0) {
		if (!capture_state.fixed_timing_armed ||
			(uint64_t)total_keyframes_at_readback !=
				capture_state.virtual_keyframes ||
			total_keyframes_at_readback -
				total_keyframes_before_screenshot !=
				(long)capture_state.fixed_keyframes_per_redraw) {
			fprintf(stderr,
				"renderer capture: fixed timeline did not advance exactly once for screenshot readback\n");
			return 0;
		}
		virtual_millis_before_screenshot = capture_virtual_millis(
			(uint64_t)total_keyframes_before_screenshot);
		virtual_millis_at_readback = capture_virtual_millis(
			(uint64_t)total_keyframes_at_readback);
	}
	if (strcmp(capture_state.scene_driver, "none") != 0 &&
		!capture_state.scene_driver_applied) {
		fprintf(stderr,
			"renderer capture: configured scene driver was not applied\n");
		return 0;
	}
	video_driver = SDL_GetCurrentVideoDriver();
	backend_name = te4_renderer_context_backend_name(context);
	zoom_micros = (uint64_t)(zoom * 1000000.0f + 0.5f);
	logical_width_micros = (uint64_t)
		((double)engine_width * 1000000.0 / (double)zoom + 0.5);
	logical_height_micros = (uint64_t)
		((double)engine_height * 1000000.0 / (double)zoom + 0.5);
	file = fopen(temporary, "wb");
	if (!file) {
		fprintf(stderr, "renderer capture: unable to open %s: %s\n",
			temporary, strerror(errno));
		return 0;
	}
	ok = fprintf(file, "{\n  \"schema\": \"te4-renderer-capture-v2\",\n  \"scene\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, capture_state.scene);
	if (ok) ok = fprintf(file, ",\n  \"scene_driver\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		capture_state.scene_driver);
	if (ok) ok = fprintf(file,
		",\n  \"platform\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, capture_platform());
	if (ok) ok = fprintf(file, ",\n  \"renderer_backend\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		backend_name ? backend_name : "unknown");
	if (ok) ok = fprintf(file, ",\n  \"sdl_video_driver\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		video_driver ? video_driver : "unknown");
	if (ok) ok = fprintf(file, ",\n  \"gpu\": {\n    \"api\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, backend_info.api);
	if (ok) ok = fprintf(file, ",\n    \"api_version\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, backend_info.api_version);
	if (ok) ok = fprintf(file, ",\n    \"vendor\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, backend_info.vendor);
	if (ok) ok = fprintf(file, ",\n    \"device\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, backend_info.device);
	if (ok) ok = fprintf(file, ",\n    \"driver\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, backend_info.driver);
	if (ok) ok = fprintf(file,
		"\n  },\n  \"normal_redraws\": %" PRIu64
		",\n  \"target_redraw\": %" PRIu64
		",\n  \"total_keyframes_before_screenshot\": %ld,\n"
		"  \"total_keyframes_at_readback\": %ld,\n"
		"  \"window_extent\": {\"width\": %d, \"height\": %d},\n"
		"  \"drawable_extent\": {\"width\": %u, \"height\": %u},\n"
		"  \"engine_window_extent\": {\"width\": %d, \"height\": %d},\n"
		"  \"capture_window_extent\": ",
		capture_state.observed_redraws, capture_state.target_redraw,
		total_keyframes_before_screenshot, total_keyframes_at_readback,
		window_width, window_height, drawable_width,
		drawable_height, engine_width, engine_height) >= 0;
	if (ok && capture_state.fixed_window_width != 0)
		ok = fprintf(file, "{\"width\": %" PRIu32
			", \"height\": %" PRIu32 "}",
			capture_state.fixed_window_width,
			capture_state.fixed_window_height) >= 0;
	else if (ok)
		ok = fprintf(file, "null") >= 0;
	if (ok) ok = fprintf(file,
		",\n"
		"  \"screen_zoom_micros\": %" PRIu64 ",\n"
		"  \"logical_extent_micros\": {\"width\": %" PRIu64
		", \"height\": %" PRIu64 "},\n"
		"  \"pixel_density_ratio\": {\"x_numerator\": %u, "
		"\"x_denominator\": %d, \"y_numerator\": %u, "
		"\"y_denominator\": %d},\n"
		"  \"readback\": {\"origin\": \"top-left\", "
		"\"png_color_type\": %u, \"png_width\": %u, "
		"\"png_height\": %u}",
		zoom_micros,
		logical_width_micros, logical_height_micros, drawable_width,
		window_width, drawable_height, window_height,
		(unsigned int)png_color_type, png_width, png_height) >= 0;
	if (ok) ok = fprintf(file,
		",\n  \"timing\": {\n    \"policy\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		capture_state.fixed_keyframes_per_redraw != 0
			? "fixed-keyframes-per-redraw"
			: "realtime-reference-fps");
	if (ok) ok = fprintf(file,
		",\n    \"keyframes_per_redraw\": ") >= 0;
	if (ok && capture_state.fixed_keyframes_per_redraw != 0)
		ok = fprintf(file, "%" PRIu32,
			capture_state.fixed_keyframes_per_redraw) >= 0;
	else if (ok)
		ok = fprintf(file, "null") >= 0;
	if (ok) ok = fprintf(file,
		",\n    \"nominal_keyframe_rate_hz\": 30,\n    \"origin\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		capture_state.fixed_keyframes_per_redraw != 0
			? "first-observed-normal-redraw-with-current-game"
			: "process-runtime");
	if (ok) ok = fprintf(file,
		",\n    \"virtual_millis_before_screenshot\": ") >= 0;
	if (ok && capture_state.fixed_keyframes_per_redraw != 0)
		ok = fprintf(file, "%" PRIu64,
			virtual_millis_before_screenshot) >= 0;
	else if (ok)
		ok = fprintf(file, "null") >= 0;
	if (ok) ok = fprintf(file,
		",\n    \"virtual_millis_at_readback\": ") >= 0;
	if (ok && capture_state.fixed_keyframes_per_redraw != 0)
		ok = fprintf(file, "%" PRIu64,
			virtual_millis_at_readback) >= 0;
	else if (ok)
		ok = fprintf(file, "null") >= 0;
	if (ok) ok = fprintf(file,
		"\n  },\n  \"png\": {\"path\": ") >= 0;
	if (ok) ok = capture_write_json_string(file, capture_state.png_path);
	if (ok) ok = fprintf(file,
		", \"byte_count\": %zu, \"fnv1a64\": \"%016" PRIx64
		"\"},\n  \"random_seed\": ", png_size, png_hash) >= 0;
	if (ok && capture_state.has_random_seed)
		ok = fprintf(file, "%" PRIu32, capture_state.random_seed) >= 0;
	else if (ok)
		ok = fprintf(file, "null") >= 0;
	if (ok) ok = fprintf(file, ",\n  \"determinism_note\": ") >= 0;
	if (ok) ok = capture_write_json_string(file,
		!capture_state.has_random_seed
			? "scene driver must provide and record a seed before claiming deterministic animation or game state"
			: capture_state.fixed_keyframes_per_redraw == 0
				? "engine SFMT and libc RNG were seeded before boot; realtime frame timing remains smoke-only"
				: strcmp(capture_state.scene_driver, "none") == 0
					? "engine SFMT and libc RNG were seeded before boot; frame time is virtualized from the first observed normal redraw with a current game; an explicit scene driver remains required"
					: "engine SFMT and libc RNG were seeded before boot; frame time is virtualized from the first observed normal redraw with a current game; the named scene driver was applied and repeated equal captures are still required before archival");
	if (ok) ok = fprintf(file, "\n}\n") >= 0 && !ferror(file);
	if (fclose(file) != 0) ok = 0;
	if (!ok || rename(temporary, capture_state.metadata_path) != 0) {
		fprintf(stderr, "renderer capture: unable to publish %s: %s\n",
			capture_state.metadata_path, strerror(errno));
		(void)remove(temporary);
		return 0;
	}
	return 1;
}

int te4_renderer_capture_after_redraw(lua_State *state,
	int current_game_reference,
	te4_renderer_context *context,
	SDL_Window *window,
	int engine_width,
	int engine_height,
	float zoom,
	long *total_keyframes)
{
	static const unsigned char png_signature[8] = {
		137, 80, 78, 71, 13, 10, 26, 10
	};
	const char *png;
	size_t png_size = 0;
	uint32_t png_width;
	uint32_t png_height;
	uint8_t png_color_type;
	uint64_t png_hash;
	long total_keyframes_before_screenshot;
	int stack_base;
	int status;

	if (!te4_renderer_capture_enabled() || capture_state.completed) return 0;
	++capture_state.observed_redraws;
	if (capture_state.observed_redraws < capture_state.target_redraw)
		return 0;
	if (!state || !context || !window || !total_keyframes ||
		current_game_reference < 0) {
		fprintf(stderr,
			"renderer capture: scene did not expose a current game by redraw %" PRIu64 "\n",
			capture_state.observed_redraws);
		return -1;
	}
	total_keyframes_before_screenshot = *total_keyframes;
	stack_base = lua_gettop(state);
	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	lua_getfield(state, -1, "takeScreenshot");
	if (!lua_isfunction(state, -1)) {
		fprintf(stderr,
			"renderer capture: current game has no takeScreenshot method\n");
		lua_settop(state, stack_base);
		return -1;
	}
	lua_remove(state, -2);
	lua_rawgeti(state, LUA_REGISTRYINDEX, current_game_reference);
	lua_pushboolean(state, 0);
	status = docall(state, 2, 1);
	if (status != 0 || !lua_isstring(state, -1)) {
		fprintf(stderr,
			"renderer capture: production takeScreenshot call failed\n");
		lua_settop(state, stack_base);
		return -1;
	}
	png = lua_tolstring(state, -1, &png_size);
	if (!png || png_size < 26u ||
		memcmp(png, png_signature, sizeof(png_signature)) != 0 ||
		memcmp(png + 12, "IHDR", 4u) != 0) {
		fprintf(stderr,
			"renderer capture: production screenshot is not a valid PNG\n");
		lua_settop(state, stack_base);
		return -1;
	}
	png_width = capture_read_be32((const unsigned char *)png + 16u);
	png_height = capture_read_be32((const unsigned char *)png + 20u);
	png_color_type = (uint8_t)png[25];
	png_hash = capture_hash_bytes((const unsigned char *)png, png_size);
	if (png_width == 0 || png_height == 0 || png_color_type != 2u ||
		!capture_write_blob(capture_state.png_path, png, png_size) ||
		!capture_write_metadata((const unsigned char *)png, png_size,
			png_width, png_height, png_color_type, png_hash, context, window,
			engine_width, engine_height, zoom,
			total_keyframes_before_screenshot, *total_keyframes)) {
		lua_settop(state, stack_base);
		return -1;
	}
	lua_settop(state, stack_base);
	capture_state.completed = 1;
	capture_release_scene_driver_game(state);
	fprintf(stdout,
		"renderer capture: complete scene=%s redraw=%" PRIu64
		" png=%ux%u/%016" PRIx64 "\n",
		capture_state.scene, capture_state.observed_redraws, png_width,
		png_height, png_hash);
	return 1;
}

#endif
