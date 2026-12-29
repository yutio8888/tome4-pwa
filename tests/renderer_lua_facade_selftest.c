#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST

#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "tSDL.h"
#include "glew.h"
#include "lauxlib.h"
#include "lua.h"
#include "physfs.h"
#include <SDL3_ttf/SDL_ttf.h>

#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/renderer.h"
#include "renderer/renderer_internal.h"
#include "renderer/texture.h"
#include "te4web.h"
#include "useshader.h"
#include "map.h"
#include "main.h"

extern bool exit_engine;

extern int nb_draws;
extern GLuint gl_c_shader;
extern float gl_c_r;
extern float gl_c_g;
extern float gl_c_b;
extern float gl_c_a;
extern void call_draw(int nb_keyframes);
extern int mousex;
extern int mousey;
extern float screen_zoom;
extern int te4_renderer_debug_font_state(lua_State *L, int idx,
	int *out_pin_count, int *out_deferred_free, int *out_freed);

static int selftest_debug_font_state(lua_State *L)
{
	int pin = -1, deferred = -1, freed = -1;
	if (!te4_renderer_debug_font_state(L, 1, &pin, &deferred, &freed))
		return 0;
	lua_pushinteger(L, pin);
	lua_pushboolean(L, deferred);
	lua_pushboolean(L, freed);
	return 3;
}
extern te4_renderer_legacy_fbo_companion *renderer_legacy_fbo_companion(void);
extern te4_renderer_legacy_state_adapter *renderer_legacy_state(void);
extern te4_renderer_legacy_surface_mirror *renderer_legacy_surface_mirror(void);
extern void renderer_compat_legacy_texture_provenance_reset(void);

static int failures;

typedef struct web_frame_worker_input {
	void *frame;
	const uint8_t *older_pixels;
	const uint8_t *newest_pixels;
} web_frame_worker_input;

static int SDLCALL update_web_frame_worker(void *opaque)
{
	web_frame_worker_input *input = (web_frame_worker_input *)opaque;

	if (!input || !input->frame) return 1;
	te4_web_renderer_selftest_update_frame(input->frame, 2, 2,
		input->older_pixels);
	te4_web_renderer_selftest_update_frame(input->frame, 2, 2,
		input->newest_pixels);
	return 0;
}

static int read_surface_rgba(SDL_Surface *surface, uint8_t out_pixels[16]);

static void check(int condition, const char *description)
{
	if (condition) return;
	fprintf(stderr, "RENDERER LUA SELFTEST FAIL: %s\n", description);
	++failures;
}

static int run_lua(lua_State *state, const char *source, const char *name)
{
	int status = luaL_loadbuffer(state, source, strlen(source), name);

	if (status == 0) status = lua_pcall(state, 0, 0, 0);
	if (status == 0) return 1;
	fprintf(stderr, "RENDERER LUA SELFTEST FAIL: %s: %s\n", name,
		lua_tostring(state, -1));
	lua_pop(state, 1);
	++failures;
	return 0;
}

static te4_renderer_status configure_resolved_window_state(
	te4_renderer_legacy_state_adapter *state,
	uint32_t width, uint32_t height)
{
	te4_renderer_status status;
	uint32_t unit;

	if (!state || width == 0 || height == 0)
		return TE4_RENDERER_INVALID_ARGUMENT;
	status = te4_renderer_legacy_state_set_target(state,
		te4_renderer_null_handle(), width, height, (float)width,
		(float)height);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_load_identity(state);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_color(state,
			1.0f, 1.0f, 1.0f, 1.0f);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_blend_mode(state,
			TE4_RENDERER_BLEND_NORMAL);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_scissor(state,
			TE4_RENDERER_FALSE, 0.0f, 0.0f, (float)width,
			(float)height);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_viewport(state, 0, 0,
			width, height);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle());
	for (unit = 0; status == TE4_RENDERER_OK &&
		unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit)
		status = te4_renderer_legacy_state_clear_texture_unit(state, unit);
	return status;
}

static void *global_userdata(lua_State *state, const char *name)
{
	void *userdata;

	lua_getfield(state, LUA_GLOBALSINDEX, name);
	userdata = lua_isuserdata(state, -1) ? lua_touserdata(state, -1) : NULL;
	lua_pop(state, 1);
	return userdata;
}

static void *global_table_userdata_at(lua_State *state, const char *name,
	int array_index)
{
	void *userdata = NULL;

	lua_getfield(state, LUA_GLOBALSINDEX, name);
	if (lua_istable(state, -1)) {
		lua_rawgeti(state, -1, array_index);
		if (lua_isuserdata(state, -1))
			userdata = lua_touserdata(state, -1);
		lua_pop(state, 1);
	}
	lua_pop(state, 1);
	return userdata;
}

static int read_global_png_rgba(lua_State *state,
	const char *name,
	uint8_t out_pixels[16],
	size_t *out_png_size,
	uint8_t *out_png_color_type)
{
	static const uint8_t png_signature[8] = {
		137, 80, 78, 71, 13, 10, 26, 10
	};
	const char *bytes;
	size_t byte_count = 0;
	SDL_IOStream *source = NULL;
	SDL_Surface *decoded = NULL;
	SDL_Surface *rgba = NULL;
	int result = 0;

	if (out_png_size) *out_png_size = 0;
	if (out_png_color_type) *out_png_color_type = 0xff;
	lua_getfield(state, LUA_GLOBALSINDEX, name);
	bytes = lua_isstring(state, -1) ?
		lua_tolstring(state, -1, &byte_count) : NULL;
	if (!bytes || byte_count > (size_t)INT_MAX || byte_count < 26u ||
		memcmp(bytes, png_signature, sizeof(png_signature)) != 0)
		goto done;
	if (out_png_size) *out_png_size = byte_count;
	if (out_png_color_type)
		*out_png_color_type = (uint8_t)bytes[25];
	source = SDL_IOFromConstMem(bytes, byte_count);
	if (!source) goto done;
	decoded = IMG_Load_IO(source, true);
	source = NULL;
	if (!decoded || decoded->w != 2 || decoded->h != 2) goto done;
	rgba = SDL_ConvertSurface(decoded, SDL_PIXELFORMAT_RGBA32);
	if (!rgba || !read_surface_rgba(rgba, out_pixels)) goto done;
	result = 1;

done:
	if (source) SDL_CloseIO(source);
	if (rgba) SDL_DestroySurface(rgba);
	if (decoded) SDL_DestroySurface(decoded);
	lua_pop(state, 1);
	return result;
}

static uint64_t hash_rgba(const uint8_t *pixels, size_t byte_count)
{
	uint64_t hash = UINT64_C(1469598103934665603);
	size_t index;

	for (index = 0; index < byte_count; ++index) {
		hash ^= pixels[index];
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static int read_surface_rgba(SDL_Surface *surface, uint8_t out_pixels[16])
{
	int locked = 0;
	int x;
	int y;

	if (!surface || surface->w != 2 || surface->h != 2 ||
		SDL_BYTESPERPIXEL(surface->format) != 4)
		return 0;
	if (SDL_MUSTLOCK(surface)) {
		if (!SDL_LockSurface(surface)) return 0;
		locked = 1;
	}
	for (y = 0; y < 2; ++y) {
		for (x = 0; x < 2; ++x) {
			Uint8 r = 0, g = 0, b = 0, a = 0;
			uint8_t *destination = out_pixels +
				((size_t)y * 2u + (size_t)x) * 4u;

			if (!SDL_ReadSurfacePixel(surface, x, y, &r, &g, &b, &a)) {
				if (locked) SDL_UnlockSurface(surface);
				return 0;
			}
			destination[0] = r;
			destination[1] = g;
			destination[2] = b;
			destination[3] = a;
		}
	}
	if (locked) SDL_UnlockSurface(surface);
	return 1;
}

static int mirror_contains(te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity)
{
	te4_renderer_legacy_surface_view view;

	return mirror && userdata_identity &&
		te4_renderer_legacy_surface_mirror_lookup(mirror,
			userdata_identity, &view);
}

static int read_authoritative_fbo_rgba(te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion *companion,
	const void *userdata_identity,
	uint32_t width,
	uint32_t height,
	uint8_t *pixels,
	size_t byte_count,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_view view;
	te4_renderer_texture_readback_desc readback;

	if (error) error->message[0] = '\0';
	memset(&view, 0, sizeof(view));
	if (!context || !companion || !userdata_identity || !pixels ||
		width == 0 || height == 0 ||
		byte_count < (size_t)width * (size_t)height * 4u ||
		!te4_renderer_legacy_fbo_companion_lookup(companion,
			userdata_identity, &view) || !view.authoritative ||
		view.width != width || view.height != height)
		return 0;
	memset(&readback, 0, sizeof(readback));
	readback.texture = view.color.view.texture;
	readback.region.width = width;
	readback.region.height = height;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = (size_t)width * 4u;
	readback.slice_pitch = readback.row_pitch * (size_t)height;
	readback.pixels = pixels;
	readback.byte_count = byte_count;
	return te4_renderer_context_readback_texture(context, &readback,
		error) == TE4_RENDERER_OK;
}

static void check_window_pattern(int window_height, int x, int y,
	const uint8_t expected_bottom_up[16], const char *description)
{
	uint8_t pixels[16];
	GLint viewport[4];
	GLenum error;
	int read_y;
	size_t index;

	memset(pixels, 0, sizeof(pixels));
	glGetIntegerv(GL_VIEWPORT, viewport);
	read_y = viewport[1] + viewport[3] - y - 2;
	if (viewport[3] <= y + 2 && window_height > y + 2)
		read_y = window_height - y - 2;
	while (glGetError() != GL_NO_ERROR) {}
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glFinish();
	glReadPixels(viewport[0] + x, read_y, 2, 2, GL_RGBA,
		GL_UNSIGNED_BYTE, pixels);
	error = glGetError();
	check(error == GL_NO_ERROR, "window readback succeeds after Lua toScreen");
	if (memcmp(pixels, expected_bottom_up, sizeof(pixels)) != 0) {
		fprintf(stderr, "RENDERER LUA SELFTEST WINDOW PIXELS:");
		for (index = 0; index < sizeof(pixels); ++index)
			fprintf(stderr, " %u", (unsigned)pixels[index]);
		fprintf(stderr, "\n");
		check(0, description);
	}
}

static int read_window_region_bottom_up(int window_height, int x, int y,
	int width, int height, uint8_t *pixels, size_t byte_count)
{
	GLint viewport[4];
	GLenum error;
	int read_y;

	if (!pixels || width <= 0 || height <= 0 ||
		(size_t)width > SIZE_MAX / 4u ||
		(size_t)height > byte_count / ((size_t)width * 4u))
		return 0;
	glGetIntegerv(GL_VIEWPORT, viewport);
	read_y = viewport[1] + viewport[3] - y - height;
	if (viewport[3] <= y + height && window_height > y + height)
		read_y = window_height - y - height;
	while (glGetError() != GL_NO_ERROR) {}
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glFinish();
	glReadPixels(viewport[0] + x, read_y, width, height, GL_RGBA,
		GL_UNSIGNED_BYTE, pixels);
	error = glGetError();
	return error == GL_NO_ERROR;
}

static void run_map_keep_current_selftest(lua_State *state,
	te4_renderer_context *context, int window_height)
{
	static const char map_keep_current_setup[] =
		"local sa = assert(core.display.newSurface(2, 2))\n"
		"sa:erase(255, 0, 0, 255)\n"
		"local ta = assert(sa:glTexture(true, true))\n"
		"local sb = assert(core.display.newSurface(2, 2))\n"
		"sb:erase(0, 255, 0, 255)\n"
		"local tb = assert(sb:glTexture(true, true))\n"
		"local m = core.map.newMap(2, 2, 0, 0, 1, 1, 8, 8, 1, 0)\n"
		"m:setupGridLines(4, 1, 1, 1, 1)\n"
		"m:setupMiniMapGridSize(8)\n"
		"local mo = core.map.newObject(30, 1, true, false, false, 0, 0, 1, 1, 1)\n"
		"mo:minimap(0, 128, 255)\n"
		"m:setGrid(0, 0, {mo})\n"
		"m:setSeen(0, 0, 1)\n"
		"local vo = core.display.newVO()\n"
		"vo:addQuad(1, 1, 1, 1,\n"
		"  {0, 0, 0, 0}, {0, 8, 0, 1},\n"
		"  {8, 8, 1, 1}, {8, 0, 1, 0})\n"
		"__te4_lua_map_kc_sa = sa\n"
		"__te4_lua_map_kc_ta = ta\n"
		"__te4_lua_map_kc_sb = sb\n"
		"__te4_lua_map_kc_tb = tb\n"
		"__te4_lua_map_kc_m = m\n"
		"__te4_lua_map_kc_mo = mo\n"
		"__te4_lua_map_kc_vo = vo\n";
	static const char map_kc_bind_a[] =
		"__te4_lua_map_kc_ta:bind(0, false)\n";
	static const char map_kc_explicit_prod[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(8, 8, __te4_lua_map_kc_tb)\n";
	static const char map_kc_explicit_cons[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(28, 8, true)\n"
		"__te4_lua_map_kc_vo:toScreen(48, 8, true)\n";
	static const char map_kc_white_prod[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(8, 28, nil)\n";
	static const char map_kc_white_cons[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(28, 28, true)\n"
		"__te4_lua_map_kc_vo:toScreen(48, 28, true)\n";
	static const char map_kc_mm_prod[] =
		"__te4_lua_map_kc_m:toScreenMiniMap(8, 48, 0, 0, 1, 1, 1)\n";
	static const char map_kc_mm_cons[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(28, 48, true)\n"
		"__te4_lua_map_kc_vo:toScreen(48, 48, true)\n";
	static const char map_kc_mm_invalid[] =
		"__te4_lua_map_kc_m:toScreenMiniMap(1/0, 0, 0, 0, 1, 1, 1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(0, 0/0, 0, 0, 1, 1, 1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(0, 0, 1e30, 0, 1, 1, 1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(0, 0, 0, -1e30, 1, 1, 1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(0, 0, 0, 0, 16385, 1, 1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(0, 0, 0, 0, 0, 1, 1)\n";
	static const char map_kc_mm_clip_edge[] =
		"__te4_lua_map_kc_m:toScreenMiniMap(8, 68, 2147483647, 2147483647, 1, 1, 1)\n";
	static const char map_kc_seens_bg[] =
		"__te4_lua_map_kc_tb:toScreen(156, 156, 24, 24)\n"
		"__te4_lua_map_kc_tb:toScreen(272, 152, 48, 24)\n"
		"__te4_lua_map_kc_m:setSeen(0, 0, 1)\n"
		"__te4_lua_map_kc_m:setSeen(1, 0, 0)\n";
	static const char map_kc_seens_update[] =
		"__te4_lua_map_kc_m:updateSeensTexture()\n";
	static const char map_kc_seens_draw[] =
		"__te4_lua_map_kc_m:drawSeensTexture(160, 160)\n";
	static const char map_kc_seens_cons[] =
		"__te4_lua_map_kc_m:toScreenLineGrids(280, 160, true)\n"
		"__te4_lua_map_kc_vo:toScreen(308, 160, true)\n";
	static const char map_kc_mm_transp_bg[] =
		"__te4_lua_map_kc_tb:toScreen(4, 84, 76, 16)\n";
	static const char map_kc_mm_transp_edge[] =
		"__te4_lua_map_kc_m:toScreenMiniMap(8, 88, 0, 0, 1, 1, 0/0)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(28, 88, 0, 0, 1, 1, 1/0)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(48, 88, 0, 0, 1, 1, -1)\n"
		"__te4_lua_map_kc_m:toScreenMiniMap(68, 88, 0, 0, 1, 1, 2)\n";
	static const char map_kc_seens_unit1_draw[] =
		"__te4_lua_map_kc_ta:bind(0, false)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(1)\n"
		"__te4_lua_map_kc_m:drawSeensTexture(160, 160)\n"
		"__te4_lua_map_kc_m:toScreenLineGrids(8, 112, true)\n"
		"__te4_lua_map_kc_vo:toScreen(28, 112, true)\n";
	static const char map_kc_seens_unit1_update_bind[] =
		"__te4_lua_map_kc_ta:bind(0, false)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(1)\n";
	static const char map_kc_seens_unit1_update_draw[] =
		"__te4_lua_map_kc_ta:bind(0, false)\n"
		"__te4_lua_map_kc_vo:toScreen(24, 132, true)\n";
	static const char map_kc_seens_bind_invalid[] =
		"__te4_lua_map_kc_m:bindSeensTexture(-1)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(4)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(999)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(0/0)\n"
		"__te4_lua_map_kc_m:bindSeensTexture(1/0)\n";
	static const char map_kc_mo_setup[] =
		"local mo_green = core.map.newObject(31, 1, true, false, false, 0, 0, 1, 1, 1)\n"
		"mo_green:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
		"local mo_red = core.map.newObject(32, 1, true, false, false, 0, 0, 1, 1, 1)\n"
		"mo_red:texture(0, __te4_lua_map_kc_ta, false, 1, 1, 0, 0)\n"
		"local mo_cb = core.map.newObject(33, 1, true, false, false, 0, 0, 1, 1, 1)\n"
		"mo_cb:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
		"__te4_lua_map_kc_cb_count = 0\n"
		"mo_cb:displayCallback(function()\n"
		"  __te4_lua_map_kc_cb_count = __te4_lua_map_kc_cb_count + 1\n"
		"  return false\n"
		"end)\n"
		"__te4_lua_map_kc_mo_green = mo_green\n"
		"__te4_lua_map_kc_mo_red = mo_red\n"
		"__te4_lua_map_kc_mo_cb = mo_cb\n";
	static const char map_kc_mo_single[] =
		"core.map.mapObjectsToScreen(12, 200, 8, 8, 1, true, true, __te4_lua_map_kc_mo_green)\n";
	static const char map_kc_mo_cons[] =
		"__te4_lua_map_kc_vo:toScreen(28, 200, true)\n";
	static const char map_kc_mo_alpha_bg[] =
		"__te4_lua_map_kc_ta:toScreen(44, 196, 76, 16)\n";
	static const char map_kc_mo_alpha_edge[] =
		"core.map.mapObjectsToScreen(48, 200, 8, 8, 0/0, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(64, 200, 8, 8, 1/0, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(80, 200, 8, 8, -1, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(96, 200, 8, 8, 2, false, true, __te4_lua_map_kc_mo_green)\n";
	static const char map_kc_mo_dual[] =
		"core.map.mapObjectsToScreen(124, 200, 8, 8, 1, false, true,\n"
		"  __te4_lua_map_kc_mo_green, __te4_lua_map_kc_mo_red)\n";
	static const char map_kc_mo_invalid[] =
		"core.map.mapObjectsToScreen(0/0, 200, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(12, 1/0, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(12, 200, -1/0, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(12, 200, 8, 0/0, 1, false, true, __te4_lua_map_kc_mo_green)\n"
		"core.map.mapObjectsToScreen(1e30, 200, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n";
	static const char map_kc_mo_cb_draw[] =
		"core.map.mapObjectsToScreen(144, 200, 8, 8, 1, true, true, __te4_lua_map_kc_mo_cb)\n";
	static const char map_kc_mo_cb_verify[] =
		"assert(__te4_lua_map_kc_cb_count == 1)\n"
		"core.map.mapObjectsToScreen(144, 200, 8, 8, 1, false, true, __te4_lua_map_kc_mo_cb)\n"
		"assert(__te4_lua_map_kc_cb_count == 1)\n";
	te4_renderer_legacy_state_adapter *legacy_state = renderer_legacy_state();
	te4_renderer_frame_desc map_kc_frame_desc = {
		UINT64_C(9005), TE4_RENDERER_FALSE
	};
	te4_renderer_clear_desc map_kc_clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_FALSE,
		1.0f,
	};
	te4_renderer_error error;
	te4_renderer_status kc_status = TE4_RENDERER_OK;
	uint32_t target_w = 0;
	uint32_t target_h = 0;
	int started_frame = 0;
	size_t kc_cmds_before;
	int kc_draws_before;
	uint8_t px_grid[4] = {0, 0, 0, 0};
	uint8_t px_vo[4] = {0, 0, 0, 0};
	uint8_t px_seen[4] = {0, 0, 0, 0};
	uint8_t px_unseen[4] = {0, 0, 0, 0};
	uint8_t px_vo_seen[4] = {0, 0, 0, 0};
	uint8_t px_tr[4][4] = {{0}};
	uint8_t px_ta[4] = {0, 0, 0, 0};
	uint8_t px_mo[4] = {0, 0, 0, 0};
	uint8_t px_dual[4] = {0, 0, 0, 0};

	memset(&error, 0, sizeof(error));
	if (!te4_renderer_context_is_frame_active(context)) {
		kc_status = te4_renderer_context_begin_frame(context,
			&map_kc_frame_desc, &error);
		if (kc_status == TE4_RENDERER_OK)
			started_frame = 1;
	}
	if (kc_status == TE4_RENDERER_OK)
		kc_status = te4_renderer_context_window_target_extent(context,
			&target_w, &target_h, &error);
	if (kc_status == TE4_RENDERER_OK && !legacy_state)
		kc_status = TE4_RENDERER_INVALID_STATE;
	if (kc_status == TE4_RENDERER_OK)
		kc_status = te4_renderer_context_clear(context,
			&map_kc_clear, &error);
	if (kc_status == TE4_RENDERER_OK)
		kc_status = configure_resolved_window_state(legacy_state,
			target_w, target_h);
	if (kc_status == TE4_RENDERER_OK)
		kc_status = te4_renderer_context_flush(context, &error);
	check(kc_status == TE4_RENDERER_OK,
		error.message[0] ? error.message :
			"map keep_current fixture starts a clean Renderer frame");

	if (kc_status == TE4_RENDERER_OK &&
		run_lua(state, map_keep_current_setup, "=renderer-lua-map-kc-setup")) {
		kc_status = te4_renderer_context_flush(context, &error);
		check(kc_status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"map keep_current setup flushes pending uploads");

		/* 1. Explicit texture producer -> keep_current consumers (green). */
		check(run_lua(state, map_kc_bind_a, "=renderer-lua-map-kc-bind-a-1"),
			"map keep_current explicit case binds texture A");
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		kc_draws_before = nb_draws;
		check(run_lua(state, map_kc_explicit_prod,
			"=renderer-lua-map-kc-explicit-prod") &&
			te4_renderer_context_debug_executed_command_count(context) ==
				kc_cmds_before + 1u &&
			nb_draws == kc_draws_before + 1,
			"toScreenLineGrids(explicit) submits one Renderer draw without native twin");
		if (run_lua(state, map_kc_explicit_cons,
			"=renderer-lua-map-kc-explicit-cons") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 28, 12, 1, 1,
				px_grid, sizeof(px_grid)) &&
			read_window_region_bottom_up(window_height, 52, 12, 1, 1,
				px_vo, sizeof(px_vo))) {
			int ok = px_grid[0] == 0 && px_grid[1] == 255 &&
				px_grid[2] == 0 && px_grid[3] == 255 &&
				px_vo[0] == 0 && px_vo[1] == 255 &&
				px_vo[2] == 0 && px_vo[3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC EXPLICIT PIXELS: grid=(%u,%u,%u,%u) vo=(%u,%u,%u,%u)\n",
					px_grid[0], px_grid[1], px_grid[2], px_grid[3],
					px_vo[0], px_vo[1], px_vo[2], px_vo[3]);
			check(ok,
				"keep_current consumers after toScreenLineGrids(explicit) sample texture B");
		} else {
			check(0, "map keep_current explicit consumer draw/readback succeeded");
		}

		/* 2. Default white producer -> keep_current consumers (white). */
		check(run_lua(state, map_kc_bind_a, "=renderer-lua-map-kc-bind-a-2"),
			"map keep_current white case binds texture A");
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		kc_draws_before = nb_draws;
		check(run_lua(state, map_kc_white_prod,
			"=renderer-lua-map-kc-white-prod") &&
			te4_renderer_context_debug_executed_command_count(context) ==
				kc_cmds_before + 1u &&
			nb_draws == kc_draws_before + 1,
			"toScreenLineGrids(nil) submits one Renderer draw without native twin");
		if (run_lua(state, map_kc_white_cons,
			"=renderer-lua-map-kc-white-cons") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 28, 32, 1, 1,
				px_grid, sizeof(px_grid)) &&
			read_window_region_bottom_up(window_height, 52, 32, 1, 1,
				px_vo, sizeof(px_vo))) {
			int ok = px_grid[0] == 255 && px_grid[1] == 255 &&
				px_grid[2] == 255 && px_grid[3] == 255 &&
				px_vo[0] == 255 && px_vo[1] == 255 &&
				px_vo[2] == 255 && px_vo[3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC WHITE PIXELS: grid=(%u,%u,%u,%u) vo=(%u,%u,%u,%u)\n",
					px_grid[0], px_grid[1], px_grid[2], px_grid[3],
					px_vo[0], px_vo[1], px_vo[2], px_vo[3]);
			check(ok,
				"keep_current consumers after toScreenLineGrids(nil) sample white texture");
		} else {
			check(0, "map keep_current white consumer draw/readback succeeded");
		}

		/* 3. Minimap producer -> keep_current consumers (0, 128, 255, 255). */
		check(run_lua(state, map_kc_bind_a, "=renderer-lua-map-kc-bind-a-3"),
			"map keep_current minimap case binds texture A");
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		kc_draws_before = nb_draws;
		check(run_lua(state, map_kc_mm_prod,
			"=renderer-lua-map-kc-mm-prod") &&
			te4_renderer_context_debug_executed_command_count(context) >=
				kc_cmds_before + 2u &&
			nb_draws == kc_draws_before + 1,
			"toScreenMiniMap submits one Renderer draw without native twin");
		if (run_lua(state, map_kc_mm_cons,
			"=renderer-lua-map-kc-mm-cons") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 28, 52, 1, 1,
				px_grid, sizeof(px_grid)) &&
			read_window_region_bottom_up(window_height, 52, 52, 1, 1,
				px_vo, sizeof(px_vo))) {
			int ok = px_grid[0] == 0 && px_grid[1] >= 127 && px_grid[1] <= 128 &&
				px_grid[2] == 255 && px_grid[3] == 255 &&
				px_vo[0] == 0 && px_vo[1] >= 127 && px_vo[1] <= 128 &&
				px_vo[2] == 255 && px_vo[3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC MINIMAP PIXELS: grid=(%u,%u,%u,%u) vo=(%u,%u,%u,%u)\n",
					px_grid[0], px_grid[1], px_grid[2], px_grid[3],
					px_vo[0], px_vo[1], px_vo[2], px_vo[3]);
			check(ok,
				"keep_current consumers after toScreenMiniMap sample minimap texture");
		} else {
			check(0, "map keep_current minimap consumer draw/readback succeeded");
		}

		/* 4. Minimap non-finite/out-of-range inputs and INT_MAX clip edge. */
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		kc_draws_before = nb_draws;
		check(run_lua(state, map_kc_mm_invalid,
			"=renderer-lua-map-kc-mm-invalid") &&
			te4_renderer_context_debug_executed_command_count(context) ==
				kc_cmds_before &&
			nb_draws == kc_draws_before,
			"toScreenMiniMap ignores non-finite and out-of-range arguments");
		check(run_lua(state, map_kc_mm_clip_edge,
			"=renderer-lua-map-kc-mm-clip-edge"),
			"toScreenMiniMap handles INT_MAX clip origin without overflow");

		/* 5. Seens texture producer -> keep_current consumers and pixels. */
		check(run_lua(state, map_kc_seens_bg, "=renderer-lua-map-kc-seens-bg") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			run_lua(state, map_kc_seens_update,
				"=renderer-lua-map-kc-seens-update") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			run_lua(state, map_kc_bind_a, "=renderer-lua-map-kc-bind-a-4"),
			"map keep_current seens case updates texture and binds texture A");
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		kc_draws_before = nb_draws;
		check(run_lua(state, map_kc_seens_draw,
			"=renderer-lua-map-kc-seens-draw") &&
			te4_renderer_context_debug_executed_command_count(context) ==
				kc_cmds_before + 1u &&
			nb_draws == kc_draws_before + 1,
			"drawSeensTexture submits exactly one Renderer draw without native twin");
		if (run_lua(state, map_kc_seens_cons,
			"=renderer-lua-map-kc-seens-cons") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 162, 162, 1, 1,
				px_seen, sizeof(px_seen)) &&
			read_window_region_bottom_up(window_height, 173, 162, 1, 1,
				px_unseen, sizeof(px_unseen)) &&
			read_window_region_bottom_up(window_height, 280, 164, 1, 1,
				px_grid, sizeof(px_grid)) &&
			read_window_region_bottom_up(window_height, 314, 166, 1, 1,
				px_vo, sizeof(px_vo)) &&
			read_window_region_bottom_up(window_height, 309, 161, 1, 1,
				px_vo_seen, sizeof(px_vo_seen))) {
			int ok = px_seen[0] == 0 && px_seen[1] == 255 &&
				px_seen[2] == 0 && px_seen[3] == 255 &&
				px_unseen[0] == 0 && px_unseen[1] == 0 &&
				px_unseen[2] == 0 && px_unseen[3] == 255 &&
				px_grid[0] == 0 && px_grid[1] == 0 &&
				px_grid[2] == 0 && px_grid[3] == 255 &&
				px_vo[0] == 0 && px_vo[1] == 0 &&
				px_vo[2] == 0 && px_vo[3] == 255 &&
				px_vo_seen[0] == 0 && px_vo_seen[1] == 255 &&
				px_vo_seen[2] == 0 && px_vo_seen[3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC SEENS PIXELS: seen=(%u,%u,%u,%u) "
					"unseen=(%u,%u,%u,%u) grid=(%u,%u,%u,%u) "
					"vo=(%u,%u,%u,%u) vo_seen=(%u,%u,%u,%u)\n",
					px_seen[0], px_seen[1], px_seen[2], px_seen[3],
					px_unseen[0], px_unseen[1], px_unseen[2], px_unseen[3],
					px_grid[0], px_grid[1], px_grid[2], px_grid[3],
					px_vo[0], px_vo[1], px_vo[2], px_vo[3],
					px_vo_seen[0], px_vo_seen[1], px_vo_seen[2], px_vo_seen[3]);
			check(ok,
				"drawSeensTexture pixels and keep_current consumers sample seens texture");
		} else {
			check(0, "map keep_current seens consumer draw/readback succeeded");
		}

		/* 6. Minimap transp boundary values (NaN, +Inf, -1, 2) over green. */
		if (run_lua(state, map_kc_mm_transp_bg,
				"=renderer-lua-map-kc-mm-transp-bg") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			run_lua(state, map_kc_mm_transp_edge,
				"=renderer-lua-map-kc-mm-transp-edge") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 12, 92, 1, 1,
				px_tr[0], sizeof(px_tr[0])) &&
			read_window_region_bottom_up(window_height, 32, 92, 1, 1,
				px_tr[1], sizeof(px_tr[1])) &&
			read_window_region_bottom_up(window_height, 52, 92, 1, 1,
				px_tr[2], sizeof(px_tr[2])) &&
			read_window_region_bottom_up(window_height, 72, 92, 1, 1,
				px_tr[3], sizeof(px_tr[3]))) {
			int ok = px_tr[0][0] == 0 && px_tr[0][1] == 255 &&
				px_tr[0][2] == 0 && px_tr[0][3] == 255 &&
				px_tr[1][0] == 0 && px_tr[1][1] == 255 &&
				px_tr[1][2] == 0 && px_tr[1][3] == 255 &&
				px_tr[2][0] == 0 && px_tr[2][1] == 255 &&
				px_tr[2][2] == 0 && px_tr[2][3] == 255 &&
				px_tr[3][0] == 0 && px_tr[3][1] >= 127 &&
				px_tr[3][1] <= 128 && px_tr[3][2] == 255 &&
				px_tr[3][3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC TRANSP PIXELS: nan=(%u,%u,%u,%u) "
					"inf=(%u,%u,%u,%u) neg=(%u,%u,%u,%u) two=(%u,%u,%u,%u)\n",
					px_tr[0][0], px_tr[0][1], px_tr[0][2], px_tr[0][3],
					px_tr[1][0], px_tr[1][1], px_tr[1][2], px_tr[1][3],
					px_tr[2][0], px_tr[2][1], px_tr[2][2], px_tr[2][3],
					px_tr[3][0], px_tr[3][1], px_tr[3][2], px_tr[3][3]);
			check(ok,
				"toScreenMiniMap clamps non-finite/negative transp to 0 and >1 to 1");
		} else {
			check(0, "map keep_current transp edge draw/readback succeeded");
		}

		/* 7. bindSeensTexture(1) must not poison unit-0 bind cache or clobber ta. */
		if (run_lua(state,
				"__te4_lua_map_kc_tb:toScreen(4, 108, 40, 16)\n",
				"=renderer-lua-map-kc-seens-u1-bg") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			run_lua(state, map_kc_seens_unit1_draw,
				"=renderer-lua-map-kc-seens-u1-draw") &&
			te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
			read_window_region_bottom_up(window_height, 8, 116, 1, 1,
				px_grid, sizeof(px_grid)) &&
			read_window_region_bottom_up(window_height, 34, 118, 1, 1,
				px_vo, sizeof(px_vo))) {
			int ok = px_grid[0] == 0 && px_grid[1] == 0 &&
				px_grid[2] == 0 && px_grid[3] == 255 &&
				px_vo[0] == 0 && px_vo[1] == 0 &&
				px_vo[2] == 0 && px_vo[3] == 255;
			if (!ok)
				fprintf(stderr,
					"MAP KC UNIT1 DRAW PIXELS: grid=(%u,%u,%u,%u) vo=(%u,%u,%u,%u)\n",
					px_grid[0], px_grid[1], px_grid[2], px_grid[3],
					px_vo[0], px_vo[1], px_vo[2], px_vo[3]);
			check(ok,
				"drawSeensTexture after bindSeensTexture(1) rebinds unit 0");
		} else {
			check(0, "map keep_current unit1 draw/readback succeeded");
		}
		{
			GLenum u1_update_err = GL_INVALID_ENUM;
			int u1_ok = run_lua(state, map_kc_seens_unit1_update_bind,
				"=renderer-lua-map-kc-seens-u1-update-bind");

			if (u1_ok) {
				while (glGetError() != GL_NO_ERROR) {}
				u1_ok = run_lua(state, map_kc_seens_update,
					"=renderer-lua-map-kc-seens-u1-update");
				u1_update_err = glGetError();
			}
			check(u1_ok && u1_update_err == GL_NO_ERROR,
				"updateSeensTexture after bindSeensTexture(1) raises no GL error");
			if (u1_ok &&
				run_lua(state, map_kc_seens_unit1_update_draw,
					"=renderer-lua-map-kc-seens-u1-update-draw") &&
				te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				read_window_region_bottom_up(window_height, 28, 136, 1, 1,
					px_ta, sizeof(px_ta))) {
				int ok = px_ta[0] == 255 && px_ta[1] == 0 &&
					px_ta[2] == 0 && px_ta[3] == 255;
				if (!ok)
					fprintf(stderr,
						"MAP KC UNIT1 UPDATE TA PIXEL: (%u,%u,%u,%u)\n",
						px_ta[0], px_ta[1], px_ta[2], px_ta[3]);
				check(ok,
					"updateSeensTexture after bindSeensTexture(1) preserves texture A");
			} else {
				check(0, "map keep_current unit1 update/readback succeeded");
			}
		}
		while (glGetError() != GL_NO_ERROR) {}
		kc_cmds_before =
			te4_renderer_context_debug_executed_command_count(context);
		check(run_lua(state, map_kc_seens_bind_invalid,
				"=renderer-lua-map-kc-seens-bind-invalid") &&
			glGetError() == GL_NO_ERROR &&
			te4_renderer_context_debug_executed_command_count(context) ==
				kc_cmds_before,
			"bindSeensTexture ignores negative, out-of-range, and non-finite units");

		/* 8. mapObjectsToScreen bridge submission, keep_current, alpha, dual,
		 * invalid coords, and displayCallback. Reset resolved window state
		 * first because case 7 leaves texture unit 1 bound to the seens map. */
		kc_status = configure_resolved_window_state(legacy_state,
			target_w, target_h);
		check(kc_status == TE4_RENDERER_OK &&
			run_lua(state, map_kc_mo_setup, "=renderer-lua-map-kc-mo-setup") &&
			run_lua(state, map_kc_bind_a, "=renderer-lua-map-kc-bind-a-5"),
			"map keep_current mapObjectsToScreen case prepares clean state and binds texture A");
		if (kc_status == TE4_RENDERER_OK) {
			kc_cmds_before =
				te4_renderer_context_debug_executed_command_count(context);
			kc_draws_before = nb_draws;
			check(run_lua(state, map_kc_mo_single,
					"=renderer-lua-map-kc-mo-single") &&
				te4_renderer_context_debug_executed_command_count(context) ==
					kc_cmds_before + 1u &&
				nb_draws == kc_draws_before + 1,
				"mapObjectsToScreen submits exactly one Renderer draw without native twin");
			if (run_lua(state, map_kc_mo_cons, "=renderer-lua-map-kc-mo-cons") &&
				te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				read_window_region_bottom_up(window_height, 16, 204, 1, 1,
					px_mo, sizeof(px_mo)) &&
				read_window_region_bottom_up(window_height, 32, 204, 1, 1,
					px_vo, sizeof(px_vo))) {
				int ok = px_mo[0] == 0 && px_mo[1] == 255 &&
					px_mo[2] == 0 && px_mo[3] == 255 &&
					px_vo[0] == 0 && px_vo[1] == 255 &&
					px_vo[2] == 0 && px_vo[3] == 255;
				if (!ok)
					fprintf(stderr,
						"MAP KC MO PIXELS: mo=(%u,%u,%u,%u) vo=(%u,%u,%u,%u)\n",
						px_mo[0], px_mo[1], px_mo[2], px_mo[3],
						px_vo[0], px_vo[1], px_vo[2], px_vo[3]);
				check(ok,
					"mapObjectsToScreen renders green and keep_current consumer samples texture B");
			} else {
				check(0, "mapObjectsToScreen single draw/readback succeeded");
			}

			if (run_lua(state, map_kc_mo_alpha_bg,
					"=renderer-lua-map-kc-mo-alpha-bg") &&
				te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				run_lua(state, map_kc_mo_alpha_edge,
					"=renderer-lua-map-kc-mo-alpha-edge") &&
				te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				read_window_region_bottom_up(window_height, 52, 204, 1, 1,
					px_tr[0], sizeof(px_tr[0])) &&
				read_window_region_bottom_up(window_height, 68, 204, 1, 1,
					px_tr[1], sizeof(px_tr[1])) &&
				read_window_region_bottom_up(window_height, 84, 204, 1, 1,
					px_tr[2], sizeof(px_tr[2])) &&
				read_window_region_bottom_up(window_height, 100, 204, 1, 1,
					px_tr[3], sizeof(px_tr[3]))) {
				int ok = px_tr[0][0] == 255 && px_tr[0][1] == 0 &&
					px_tr[0][2] == 0 && px_tr[0][3] == 255 &&
					px_tr[1][0] == 255 && px_tr[1][1] == 0 &&
					px_tr[1][2] == 0 && px_tr[1][3] == 255 &&
					px_tr[2][0] == 255 && px_tr[2][1] == 0 &&
					px_tr[2][2] == 0 && px_tr[2][3] == 255 &&
					px_tr[3][0] == 0 && px_tr[3][1] == 255 &&
					px_tr[3][2] == 0 && px_tr[3][3] == 255;
				if (!ok)
					fprintf(stderr,
						"MAP KC MO ALPHA PIXELS: nan=(%u,%u,%u,%u) "
						"inf=(%u,%u,%u,%u) neg=(%u,%u,%u,%u) two=(%u,%u,%u,%u)\n",
						px_tr[0][0], px_tr[0][1], px_tr[0][2], px_tr[0][3],
						px_tr[1][0], px_tr[1][1], px_tr[1][2], px_tr[1][3],
						px_tr[2][0], px_tr[2][1], px_tr[2][2], px_tr[2][3],
						px_tr[3][0], px_tr[3][1], px_tr[3][2], px_tr[3][3]);
				check(ok,
					"mapObjectsToScreen clamps non-finite/negative alpha to 0 and >1 to 1");
			} else {
				check(0, "mapObjectsToScreen alpha edge draw/readback succeeded");
			}

			kc_cmds_before =
				te4_renderer_context_debug_executed_command_count(context);
			kc_draws_before = nb_draws;
			if (run_lua(state, map_kc_mo_dual, "=renderer-lua-map-kc-mo-dual") &&
				te4_renderer_context_debug_executed_command_count(context) ==
					kc_cmds_before + 2u &&
				nb_draws == kc_draws_before + 2 &&
				te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				read_window_region_bottom_up(window_height, 128, 204, 1, 1,
					px_dual, sizeof(px_dual))) {
				int ok = px_dual[0] == 255 && px_dual[1] == 0 &&
					px_dual[2] == 0 && px_dual[3] == 255;
				if (!ok)
					fprintf(stderr,
						"MAP KC MO DUAL PIXEL: (%u,%u,%u,%u)\n",
						px_dual[0], px_dual[1], px_dual[2], px_dual[3]);
				check(ok,
					"mapObjectsToScreen dual draw submits 2 commands and later object overwrites");
			} else {
				check(0, "mapObjectsToScreen dual draw/readback succeeded");
			}

			kc_cmds_before =
				te4_renderer_context_debug_executed_command_count(context);
			kc_draws_before = nb_draws;
			check(run_lua(state, map_kc_mo_invalid,
					"=renderer-lua-map-kc-mo-invalid") &&
				te4_renderer_context_debug_executed_command_count(context) ==
					kc_cmds_before &&
				nb_draws == kc_draws_before,
				"mapObjectsToScreen ignores non-finite and out-of-range coordinates");

			kc_cmds_before =
				te4_renderer_context_debug_executed_command_count(context);
			kc_draws_before = nb_draws;
			check(run_lua(state, map_kc_mo_cb_draw,
					"=renderer-lua-map-kc-mo-cb-draw") &&
				te4_renderer_context_debug_executed_command_count(context) ==
					kc_cmds_before + 1u &&
				nb_draws == kc_draws_before + 1 &&
				run_lua(state, map_kc_mo_cb_verify,
					"=renderer-lua-map-kc-mo-cb-verify"),
				"mapObjectsToScreen fires displayCallback when allow_cb is true on bridge hit");

			/* 9. Batch 5 regressions: N12 float offset rounding, N13 callback
			 * error stack balance, N14 fallback/rebind/UV-offset cases, and
			 * Batch 3 Nit #1 drawSeensTexture fractional scroll rounding. */
			{
				static const char map_kc_b5_setup[] =
					"local mo_neg = core.map.newObject(34, 1, true, false, false, -0.3, 0, 1, 1, 1)\n"
					"mo_neg:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"__te4_lua_map_kc_n12_neg_dx = nil\n"
					"__te4_lua_map_kc_n12_neg_dy = nil\n"
					"mo_neg:displayCallback(function(dx, dy)\n"
					"  __te4_lua_map_kc_n12_neg_dx = dx\n"
					"  __te4_lua_map_kc_n12_neg_dy = dy\n"
					"end)\n"
					"local mo_pos = core.map.newObject(35, 1, true, false, false, 0.3, 0, 1, 1, 1)\n"
					"mo_pos:texture(0, __te4_lua_map_kc_ta, false, 1, 1, 0, 0)\n"
					"__te4_lua_map_kc_n12_pos_dx = nil\n"
					"__te4_lua_map_kc_n12_pos_dy = nil\n"
					"mo_pos:displayCallback(function(dx, dy)\n"
					"  __te4_lua_map_kc_n12_pos_dx = dx\n"
					"  __te4_lua_map_kc_n12_pos_dy = dy\n"
					"end)\n"
					"local mo_err = core.map.newObject(36, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_err:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"mo_err:displayCallback(function() error('boom') end)\n"
					"local mo_err_tbl = core.map.newObject(44, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_err_tbl:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"mo_err_tbl:displayCallback(function() error({1}) end)\n"
					"local mo_mt = core.map.newObject(37, 2, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_mt:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"mo_mt:texture(1, __te4_lua_map_kc_ta, false, 1, 1, 0, 0)\n"
					"local mo_rebind = core.map.newObject(39, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_rebind:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"__te4_lua_map_kc_rebind_ran = false\n"
					"mo_rebind:displayCallback(function()\n"
					"  __te4_lua_map_kc_rebind_ran = true\n"
					"  __te4_lua_map_kc_vo:toScreen(296, 260, true)\n"
					"  return true\n"
					"end)\n"
					"local mo_rebind_after = core.map.newObject(40, 1, true, false, false, 3, 0, 1, 1, 1)\n"
					"mo_rebind_after:texture(0, __te4_lua_map_kc_ta, false, 1, 1, 0, 0)\n"
					"local atlas = assert(core.display.newSurface(2, 2))\n"
					"atlas:erase(255, 0, 0, 255)\n"
					"atlas:erase(0, 255, 0, 255, 1, 0, 1, 1)\n"
					"atlas:erase(0, 0, 255, 255, 0, 1, 1, 1)\n"
					"atlas:erase(255, 255, 255, 255, 1, 1, 1, 1)\n"
					"local atlas_tex, fw, fh = assert(atlas:glTexture(true, true))\n"
					"assert(fw == 2 and fh == 2)\n"
					"local mo_atlas_br = core.map.newObject(41, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_atlas_br:texture(0, atlas_tex, false, 0.5, 0.5, 0.5, 0.5)\n"
					"local mo_atlas_bl = core.map.newObject(42, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_atlas_bl:texture(0, atlas_tex, false, 0.5, 0.5, 0, 0.5)\n"
					"local mo_atlas_tr = core.map.newObject(43, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_atlas_tr:texture(0, atlas_tex, false, 0.5, 0.5, 0.5, 0)\n"
					"local ms = core.map.newMap(2, 2, 0, 0, 1, 1, 10, 10, 1, 0)\n"
					"ms:setScroll(1, 0, 10)\n"
					"ms:toScreen(0, 0, 3, false, false)\n"
					"local sx, sy = ms:getScroll()\n"
					"assert(sx > 6.5 and sx < 7.5 and sy == 0)\n"
					"ms:updateSeensTexture()\n"
					"__te4_lua_map_kc_mo_neg = mo_neg\n"
					"__te4_lua_map_kc_mo_pos = mo_pos\n"
					"__te4_lua_map_kc_mo_err = mo_err\n"
					"__te4_lua_map_kc_mo_err_tbl = mo_err_tbl\n"
					"__te4_lua_map_kc_mo_mt = mo_mt\n"
					"__te4_lua_map_kc_mo_rebind = mo_rebind\n"
					"__te4_lua_map_kc_mo_rebind_after = mo_rebind_after\n"
					"__te4_lua_map_kc_atlas_s = atlas\n"
					"__te4_lua_map_kc_atlas_t = atlas_tex\n"
					"__te4_lua_map_kc_mo_atlas_br = mo_atlas_br\n"
					"__te4_lua_map_kc_mo_atlas_bl = mo_atlas_bl\n"
					"__te4_lua_map_kc_mo_atlas_tr = mo_atlas_tr\n"
					"__te4_lua_map_kc_ms = ms\n";
				static const char map_kc_b5_reset_gl[] =
					"core.display.glIdentity()\n"
					"core.display.glDepthTest(false)\n"
					"core.display.glScissor(false)\n"
					"core.display.glColor(1, 1, 1, 1)\n";
				static const char map_kc_b5_n12[] =
					"core.map.mapObjectsToScreen(100, 260, 10, 10, 1, true, true, __te4_lua_map_kc_mo_neg)\n"
					"core.map.mapObjectsToScreen(100, 280, 10, 10, 1, true, true, __te4_lua_map_kc_mo_pos)\n"
					"assert(__te4_lua_map_kc_n12_neg_dx == 97 and __te4_lua_map_kc_n12_neg_dy == 260)\n"
					"assert(__te4_lua_map_kc_n12_pos_dx == 103 and __te4_lua_map_kc_n12_pos_dy == 280)\n";
				static const char map_kc_b5_n13[] =
					"local sa_keep, sb_keep = 11, 22\n"
					"core.map.mapObjectsToScreen(140, 260, 8, 8, 1, true, true,\n"
					"  __te4_lua_map_kc_mo_err, __te4_lua_map_kc_mo_red)\n"
					"assert(sa_keep == 11 and sb_keep == 22)\n";
				static const char map_kc_b5_n15[] =
					"local sa_keep, sb_keep = 33, 44\n"
					"core.map.mapObjectsToScreen(160, 260, 8, 8, 1, true, true,\n"
					"  __te4_lua_map_kc_mo_err_tbl, __te4_lua_map_kc_mo_red)\n"
					"assert(sa_keep == 33 and sb_keep == 44)\n";
				static const char map_kc_b5_n14_zscale[] =
					"core.display.glScale(1, 1, 2)\n"
					"core.map.mapObjectsToScreen(180, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
					"core.display.glScale()\n";
				static const char map_kc_b5_n14_zrot[] =
					"core.display.glPush()\n"
					"core.display.glRotate(90, 0, 1, 0)\n"
					"core.map.mapObjectsToScreen(200, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
					"core.display.glPop()\n";
				static const char map_kc_b5_n14_scissor[] =
					"core.display.glScissor(true, 222, 261, 4, 5)\n"
					"core.map.mapObjectsToScreen(220, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_green)\n"
					"core.display.glScissor(false)\n";
				static const char map_kc_b5_n14_scissor_empty[] =
					"core.display.glScissor(true, 220, 260, 0, 8)\n"
					"core.map.mapObjectsToScreen(220, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_red)\n"
					"core.display.glScissor(false)\n";
				static const char map_kc_b5_n14_scissor_oob[] =
					"core.display.glScissor(true, 100000, 100000, 8, 8)\n"
					"core.map.mapObjectsToScreen(220, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_red)\n"
					"core.display.glScissor(false)\n";
				static const char map_kc_b5_n14_multitex[] =
					"core.map.mapObjectsToScreen(240, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_mt)\n";
				static const char map_kc_b5_n14_shader_setup[] =
					"local vs = assert(core.shader.newShader([[\n"
					"void main() { gl_Position = ftransform(); gl_TexCoord[0] = gl_MultiTexCoord0; }\n"
					"]], true))\n"
					"local fs = assert(core.shader.newShader([[\n"
					"uniform sampler2D tex;\n"
					"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }\n"
					"]]))\n"
					"local prog = assert(core.shader.newProgram())\n"
					"prog:attach(vs)\n"
					"prog:attach(fs)\n"
					"assert(prog:compile())\n"
					"local mo_sh = core.map.newObject(38, 1, true, false, false, 0, 0, 1, 1, 1)\n"
					"mo_sh:texture(0, __te4_lua_map_kc_tb, false, 1, 1, 0, 0)\n"
					"mo_sh:shader(prog)\n"
					"__te4_lua_map_kc_b5_vs = vs\n"
					"__te4_lua_map_kc_b5_fs = fs\n"
					"__te4_lua_map_kc_b5_prog = prog\n"
					"__te4_lua_map_kc_mo_sh = mo_sh\n";
				static const char map_kc_b5_n14_shader_draw[] =
					"core.map.mapObjectsToScreen(260, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_sh)\n";
				static const char map_kc_b5_n14_rebind[] =
					"core.display.glScale(1, 1, 2)\n"
					"core.map.mapObjectsToScreen(280, 260, 8, 8, 1, true, true,\n"
					"  __te4_lua_map_kc_mo_rebind, __te4_lua_map_kc_mo_rebind_after)\n"
					"core.display.glScale()\n"
					"assert(__te4_lua_map_kc_rebind_ran == true)\n";
				static const char map_kc_b5_n14_atlas[] =
					"core.map.mapObjectsToScreen(340, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_atlas_br)\n"
					"core.map.mapObjectsToScreen(356, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_atlas_bl)\n"
					"core.map.mapObjectsToScreen(372, 260, 8, 8, 1, false, true, __te4_lua_map_kc_mo_atlas_tr)\n";
				static const char map_kc_b5_nit1_bg[] =
					"__te4_lua_map_kc_tb:toScreen(390, 276, 16, 16)\n";
				static const char map_kc_b5_nit1_draw[] =
					"__te4_lua_map_kc_ms:drawSeensTexture(450, 330)\n";
				uint8_t px_a[4] = {0, 0, 0, 0};
				uint8_t px_b[4] = {0, 0, 0, 0};
				uint8_t px_c[4] = {0, 0, 0, 0};
				uint8_t px_d[4] = {0, 0, 0, 0};
				int top_before;

				kc_status = configure_resolved_window_state(legacy_state,
					target_w, target_h);
				if (kc_status == TE4_RENDERER_OK &&
					run_lua(state, map_kc_b5_setup,
						"=renderer-lua-map-kc-b5-setup") &&
					run_lua(state, map_kc_b5_reset_gl,
						"=renderer-lua-map-kc-b5-reset-0") &&
					configure_resolved_window_state(legacy_state,
						target_w, target_h) == TE4_RENDERER_OK &&
					te4_renderer_context_flush(context, &error) ==
						TE4_RENDERER_OK) {
					/* 9a. N12: negative/positive fractional float offset rounding. */
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					if (run_lua(state, map_kc_b5_n12,
							"=renderer-lua-map-kc-b5-n12") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before + 2u &&
						nb_draws == kc_draws_before + 2 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 96, 264,
							1, 1, px_a, sizeof(px_a)) &&
						read_window_region_bottom_up(window_height, 97, 264,
							1, 1, px_b, sizeof(px_b)) &&
						read_window_region_bottom_up(window_height, 102, 284,
							1, 1, px_c, sizeof(px_c)) &&
						read_window_region_bottom_up(window_height, 103, 284,
							1, 1, px_d, sizeof(px_d))) {
						int ok = px_a[0] == 0 && px_a[1] == 0 &&
							px_a[2] == 0 && px_a[3] == 255 &&
							px_b[0] == 0 && px_b[1] == 255 &&
							px_b[2] == 0 && px_b[3] == 255 &&
							px_c[0] == 0 && px_c[1] == 0 &&
							px_c[2] == 0 && px_c[3] == 255 &&
							px_d[0] == 255 && px_d[1] == 0 &&
							px_d[2] == 0 && px_d[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC N12 PIXELS: x96=(%u,%u,%u,%u) "
								"x97=(%u,%u,%u,%u) x102=(%u,%u,%u,%u) "
								"x103=(%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3],
								px_b[0], px_b[1], px_b[2], px_b[3],
								px_c[0], px_c[1], px_c[2], px_c[3],
								px_d[0], px_d[1], px_d[2], px_d[3]);
						check(ok,
							"mapObjectsToScreen preserves float rounding for -0.3 and +0.3 offsets (N12)");
					} else {
						check(0, "mapObjectsToScreen N12 draw/readback succeeded");
					}

					/* 9b. N13: callback error leaves Lua stack balanced and draws subsequent object. */
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					top_before = lua_gettop(state);
					if (run_lua(state, map_kc_b5_n13,
							"=renderer-lua-map-kc-b5-n13") &&
						lua_gettop(state) == top_before &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before + 2u &&
						nb_draws == kc_draws_before + 2 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 144, 264,
							1, 1, px_a, sizeof(px_a))) {
						int ok = px_a[0] == 255 && px_a[1] == 0 &&
							px_a[2] == 0 && px_a[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC N13 PIXEL: (%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3]);
						check(ok,
							"mapObjectsToScreen callback error preserves stack and renders next object (N13)");
					} else {
						check(0, "mapObjectsToScreen N13 draw/readback succeeded");
					}

					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					top_before = lua_gettop(state);
					if (run_lua(state, map_kc_b5_n15,
							"=renderer-lua-map-kc-b5-n15") &&
						lua_gettop(state) == top_before &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before + 2u &&
						nb_draws == kc_draws_before + 2 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 164, 264,
							1, 1, px_a, sizeof(px_a))) {
						int ok = px_a[0] == 255 && px_a[1] == 0 &&
							px_a[2] == 0 && px_a[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC N15 PIXEL: (%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3]);
						check(ok,
							"mapObjectsToScreen non-string callback error preserves stack and renders next object (N15)");
					} else {
						check(0, "mapObjectsToScreen N15 draw/readback succeeded");
					}

					/* 9c. N14-a: non-unit Z scale and X/Y<->Z rotation fall back to native draw. */
					check(run_lua(state, map_kc_b5_reset_gl,
							"=renderer-lua-map-kc-b5-reset-z1") &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-a Z-scale test starts from clean state");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_b5_n14_zscale,
							"=renderer-lua-map-kc-b5-n14-zscale") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 1 &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"mapObjectsToScreen falls back on non-unit Z scale (N14-a)");

					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-a Z-rotate test flushes before command check");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_b5_n14_zrot,
							"=renderer-lua-map-kc-b5-n14-zrot") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 1 &&
						run_lua(state, map_kc_b5_reset_gl,
							"=renderer-lua-map-kc-b5-reset-z2") &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"mapObjectsToScreen falls back on X/Y<->Z matrix coupling (N14-a)");

					/* 9d. N14-b: valid scissor submits via bridge with clipping; empty/OOB
					 * scissor, multi-texture, and shader fall back to native draw. */
					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-b scissor test flushes before command check");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					{
						uint8_t px_e[4] = {0, 0, 0, 0};
						uint8_t px_f[4] = {0, 0, 0, 0};
						if (run_lua(state, map_kc_b5_n14_scissor,
								"=renderer-lua-map-kc-b5-n14-scissor") &&
							te4_renderer_context_debug_executed_command_count(context) ==
								kc_cmds_before + 1u &&
							nb_draws == kc_draws_before + 1 &&
							te4_renderer_context_flush(context, &error) ==
								TE4_RENDERER_OK &&
							read_window_region_bottom_up(window_height, 222, 261,
								1, 1, px_a, sizeof(px_a)) &&
							read_window_region_bottom_up(window_height, 225, 265,
								1, 1, px_b, sizeof(px_b)) &&
							read_window_region_bottom_up(window_height, 221, 263,
								1, 1, px_c, sizeof(px_c)) &&
							read_window_region_bottom_up(window_height, 226, 263,
								1, 1, px_d, sizeof(px_d)) &&
							read_window_region_bottom_up(window_height, 223, 260,
								1, 1, px_e, sizeof(px_e)) &&
							read_window_region_bottom_up(window_height, 223, 266,
								1, 1, px_f, sizeof(px_f))) {
							int ok = px_a[0] == 0 && px_a[1] == 255 &&
								px_a[2] == 0 && px_a[3] == 255 &&
								px_b[0] == 0 && px_b[1] == 255 &&
								px_b[2] == 0 && px_b[3] == 255 &&
								px_c[0] == 0 && px_c[1] == 0 &&
								px_c[2] == 0 && px_c[3] == 255 &&
								px_d[0] == 0 && px_d[1] == 0 &&
								px_d[2] == 0 && px_d[3] == 255 &&
								px_e[0] == 0 && px_e[1] == 0 &&
								px_e[2] == 0 && px_e[3] == 255 &&
								px_f[0] == 0 && px_f[1] == 0 &&
								px_f[2] == 0 && px_f[3] == 255;
							if (!ok)
								fprintf(stderr,
									"MAP KC N14B SCISSOR PIXELS: "
									"tl=(%u,%u,%u,%u) br=(%u,%u,%u,%u) "
									"l=(%u,%u,%u,%u) r=(%u,%u,%u,%u) "
									"t=(%u,%u,%u,%u) b=(%u,%u,%u,%u)\n",
									px_a[0], px_a[1], px_a[2], px_a[3],
									px_b[0], px_b[1], px_b[2], px_b[3],
									px_c[0], px_c[1], px_c[2], px_c[3],
									px_d[0], px_d[1], px_d[2], px_d[3],
									px_e[0], px_e[1], px_e[2], px_e[3],
									px_f[0], px_f[1], px_f[2], px_f[3]);
							check(ok &&
								configure_resolved_window_state(legacy_state,
									target_w, target_h) == TE4_RENDERER_OK,
								"mapObjectsToScreen submits through bridge and clips to valid scissor (N14-b)");
						} else {
							check(0, "mapObjectsToScreen N14-b scissor bridge draw/readback succeeded");
						}
					}

					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-b empty scissor test flushes before command check");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_b5_n14_scissor_empty,
							"=renderer-lua-map-kc-b5-n14-scissor-empty") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 1 &&
						read_window_region_bottom_up(window_height, 222, 261,
							1, 1, px_a, sizeof(px_a)) &&
						px_a[0] == 0 && px_a[1] == 255 &&
						px_a[2] == 0 && px_a[3] == 255 &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"mapObjectsToScreen falls back on empty scissor without modifying pixels (N14-b)");

					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-b out-of-bounds scissor test flushes before command check");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_b5_n14_scissor_oob,
							"=renderer-lua-map-kc-b5-n14-scissor-oob") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 1 &&
						read_window_region_bottom_up(window_height, 222, 261,
							1, 1, px_a, sizeof(px_a)) &&
						px_a[0] == 0 && px_a[1] == 255 &&
						px_a[2] == 0 && px_a[3] == 255 &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"mapObjectsToScreen falls back on out-of-bounds scissor without modifying pixels (N14-b)");

					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-b multi-texture test flushes before command check");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_b5_n14_multitex,
							"=renderer-lua-map-kc-b5-n14-multitex") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 1 &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"mapObjectsToScreen falls back for 2-texture map objects (N14-b)");

					if (shaders_active) {
						if (run_lua(state, map_kc_b5_n14_shader_setup,
								"=renderer-lua-map-kc-b5-n14-shader-setup") &&
							configure_resolved_window_state(legacy_state,
								target_w, target_h) == TE4_RENDERER_OK &&
							te4_renderer_context_flush(context, &error) ==
								TE4_RENDERER_OK) {
							kc_cmds_before =
								te4_renderer_context_debug_executed_command_count(context);
							kc_draws_before = nb_draws;
							check(run_lua(state, map_kc_b5_n14_shader_draw,
									"=renderer-lua-map-kc-b5-n14-shader-draw") &&
								te4_renderer_context_debug_executed_command_count(context) ==
									kc_cmds_before &&
								nb_draws == kc_draws_before + 1 &&
								configure_resolved_window_state(legacy_state,
									target_w, target_h) == TE4_RENDERER_OK,
								"mapObjectsToScreen falls back for custom-shader map objects (N14-b)");
						} else {
							check(0, "N14-b shader setup succeeded");
						}
					}

					/* 9e. N14-c: callback VO draw on fallback path rebinds client arrays. */
					check(run_lua(state, map_kc_b5_reset_gl,
							"=renderer-lua-map-kc-b5-reset-rebind") &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"N14-c rebind test starts from clean state");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					if (run_lua(state, map_kc_b5_n14_rebind,
							"=renderer-lua-map-kc-b5-n14-rebind") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before &&
						nb_draws == kc_draws_before + 3 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 284, 264,
							1, 1, px_a, sizeof(px_a)) &&
						read_window_region_bottom_up(window_height, 300, 264,
							1, 1, px_b, sizeof(px_b)) &&
						read_window_region_bottom_up(window_height, 308, 264,
							1, 1, px_c, sizeof(px_c))) {
						int ok = px_a[0] == 0 && px_a[1] == 255 &&
							px_a[2] == 0 && px_a[3] == 255 &&
							px_b[0] == 0 && px_b[1] == 255 &&
							px_b[2] == 0 && px_b[3] == 255 &&
							px_c[0] == 255 && px_c[1] == 0 &&
							px_c[2] == 0 && px_c[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC N14C PIXELS: first=(%u,%u,%u,%u) "
								"vo=(%u,%u,%u,%u) second=(%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3],
								px_b[0], px_b[1], px_b[2], px_b[3],
								px_c[0], px_c[1], px_c[2], px_c[3]);
						check(ok,
							"mapObjectsToScreen rebinds native client arrays after callback draw (N14-c)");
					} else {
						check(0, "mapObjectsToScreen N14-c draw/readback succeeded");
					}
					check(configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"N14-c rebind test restores resolved window state");

					/* 9f. N14-d: non-zero UV offset atlas texture quadrants. */
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					if (run_lua(state, map_kc_b5_n14_atlas,
							"=renderer-lua-map-kc-b5-n14-atlas") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before + 3u &&
						nb_draws == kc_draws_before + 3 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 344, 264,
							1, 1, px_a, sizeof(px_a)) &&
						read_window_region_bottom_up(window_height, 360, 264,
							1, 1, px_b, sizeof(px_b)) &&
						read_window_region_bottom_up(window_height, 376, 264,
							1, 1, px_c, sizeof(px_c))) {
						int ok = px_a[0] == 255 && px_a[1] == 255 &&
							px_a[2] == 255 && px_a[3] == 255 &&
							px_b[0] == 0 && px_b[1] == 0 &&
							px_b[2] == 255 && px_b[3] == 255 &&
							px_c[0] == 0 && px_c[1] == 255 &&
							px_c[2] == 0 && px_c[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC N14D PIXELS: br=(%u,%u,%u,%u) "
								"bl=(%u,%u,%u,%u) tr=(%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3],
								px_b[0], px_b[1], px_b[2], px_b[3],
								px_c[0], px_c[1], px_c[2], px_c[3]);
						check(ok,
							"mapObjectsToScreen samples exact non-zero UV atlas quadrants (N14-d)");
					} else {
						check(0, "mapObjectsToScreen N14-d draw/readback succeeded");
					}

					/* 9g. Batch 3 Nit #1: drawSeensTexture fractional smooth-scroll rounding. */
					check(configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK &&
						run_lua(state, map_kc_b5_nit1_bg,
							"=renderer-lua-map-kc-b5-nit1-bg") &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						run_lua(state, map_kc_bind_a,
							"=renderer-lua-map-kc-bind-a-b5"),
						"Nit #1 seens scroll test prepares green backdrop");
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					if (run_lua(state, map_kc_b5_nit1_draw,
							"=renderer-lua-map-kc-b5-nit1-draw") &&
						te4_renderer_context_debug_executed_command_count(context) ==
							kc_cmds_before + 1u &&
						nb_draws == kc_draws_before + 1 &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 396, 284,
							1, 1, px_a, sizeof(px_a)) &&
						read_window_region_bottom_up(window_height, 397, 284,
							1, 1, px_b, sizeof(px_b))) {
						int ok = px_a[0] == 0 && px_a[1] == 255 &&
							px_a[2] == 0 && px_a[3] == 255 &&
							px_b[0] == 0 && px_b[1] == 0 &&
							px_b[2] == 0 && px_b[3] == 255;
						if (!ok)
							fprintf(stderr,
								"MAP KC NIT1 PIXELS: x396=(%u,%u,%u,%u) "
								"x397=(%u,%u,%u,%u)\n",
								px_a[0], px_a[1], px_a[2], px_a[3],
								px_b[0], px_b[1], px_b[2], px_b[3]);
						check(ok,
							"drawSeensTexture preserves float rounding for 0.3 smooth scroll (Nit #1)");
					} else {
						check(0, "drawSeensTexture Nit #1 draw/readback succeeded");
					}
					check(run_lua(state, map_kc_b5_reset_gl,
							"=renderer-lua-map-kc-b5-reset-end") &&
						configure_resolved_window_state(legacy_state,
							target_w, target_h) == TE4_RENDERER_OK,
						"Batch 5 map keep_current tests restore clean state");
				} else {
					check(0, "Batch 5 map keep_current setup succeeded");
				}
			}

			/* 10. R18-c4: Texture:makeOutline compat offscreen helper, unit-0
			 * binding side effect, invalid args, and scissor fallback. */
			{
				static const char map_kc_outline_setup[] =
					"local ss = assert(core.display.newSurface(8, 8))\n"
					"ss:erase(0, 0, 0, 0)\n"
					"ss:erase(255, 255, 255, 255, 1, 1, 2, 2)\n"
					"local ts, fw, fh = assert(ss:glTexture(true, true))\n"
					"assert(fw == 8 and fh == 8)\n"
					"__te4_lua_map_kc_outline_ss = ss\n"
					"__te4_lua_map_kc_outline_ts = ts\n";
				static const char map_kc_outline_run[] =
					"local out = assert(__te4_lua_map_kc_outline_ts:makeOutline(2, 1, 8, 8, 0, 0, 255, 1))\n"
					"__te4_lua_map_kc_outline_out = out\n";
				static const char map_kc_outline_draw[] =
					"__te4_lua_map_kc_vo:toScreen(20, 344, true)\n"
					"__te4_lua_map_kc_outline_out:toScreen(40, 344, 8, 8)\n";
				static const char map_kc_outline_invalid[] =
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 0, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, -1, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 8, 0, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 0.5, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 0/0, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 1/0, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(1/0, 0, 8, 8, 0, 0, 1, 1) == nil)\n"
					"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0/0, 8, 8, 0, 0, 1, 1) == nil)\n";
				static const char map_kc_outline_scissor[] =
					"core.display.glScissor(true, 0, 0, 8, 8)\n"
					"local out_fb = assert(__te4_lua_map_kc_outline_ts:makeOutline(2, 1, 8, 8, 0, 0, 255, 1))\n"
					"core.display.glScissor(false)\n"
					"__te4_lua_map_kc_outline_fb = out_fb\n";
				static const char map_kc_outline_reset[] =
					"core.display.glIdentity()\n"
					"core.display.glDepthTest(false)\n"
					"core.display.glScissor(false)\n"
					"core.display.glColor(1, 1, 1, 1)\n";
				uint8_t px_vo_orig[4] = {0, 0, 0, 0};
				uint8_t px_vo_shd[4] = {0, 0, 0, 0};
				uint8_t px_out_orig[4] = {0, 0, 0, 0};
				uint8_t px_out_shd[4] = {0, 0, 0, 0};
				uint8_t px_out_bg0[4] = {0, 0, 0, 0};
				uint8_t px_out_bg1[4] = {0, 0, 0, 0};

				if (run_lua(state, map_kc_outline_setup,
						"=renderer-lua-map-kc-outline-setup") &&
					run_lua(state, map_kc_outline_reset,
						"=renderer-lua-map-kc-outline-reset-0") &&
					configure_resolved_window_state(legacy_state,
						target_w, target_h) == TE4_RENDERER_OK &&
					run_lua(state, map_kc_bind_a,
						"=renderer-lua-map-kc-outline-bind-a") &&
					te4_renderer_context_flush(context, &error) ==
						TE4_RENDERER_OK) {
					kc_cmds_before =
						te4_renderer_context_debug_executed_command_count(context);
					kc_draws_before = nb_draws;
					check(run_lua(state, map_kc_outline_run,
							"=renderer-lua-map-kc-outline-run") &&
						nb_draws == kc_draws_before + 2 &&
						te4_renderer_context_debug_executed_command_count(context) >
							kc_cmds_before,
						"Texture:makeOutline routes through compat offscreen pass with 2 Renderer draws and no native twin (R18-c4)");

					if (run_lua(state, map_kc_outline_draw,
							"=renderer-lua-map-kc-outline-draw") &&
						te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK &&
						read_window_region_bottom_up(window_height, 21, 345,
							1, 1, px_vo_orig, sizeof(px_vo_orig)) &&
						read_window_region_bottom_up(window_height, 23, 346,
							1, 1, px_vo_shd, sizeof(px_vo_shd)) &&
						read_window_region_bottom_up(window_height, 41, 345,
							1, 1, px_out_orig, sizeof(px_out_orig)) &&
						read_window_region_bottom_up(window_height, 43, 346,
							1, 1, px_out_shd, sizeof(px_out_shd)) &&
						read_window_region_bottom_up(window_height, 40, 344,
							1, 1, px_out_bg0, sizeof(px_out_bg0)) &&
						read_window_region_bottom_up(window_height, 41, 344,
							1, 1, px_out_bg1, sizeof(px_out_bg1))) {
						int bind_ok =
							px_vo_orig[0] == 255 && px_vo_orig[1] == 255 &&
							px_vo_orig[2] == 255 && px_vo_orig[3] == 255 &&
							px_vo_shd[0] == 0 && px_vo_shd[1] == 0 &&
							px_vo_shd[2] == 0 && px_vo_shd[3] == 255;
						int out_ok =
							px_out_orig[0] == 255 && px_out_orig[1] == 255 &&
							px_out_orig[2] == 255 && px_out_orig[3] == 255 &&
							px_out_shd[0] == 0 && px_out_shd[1] == 0 &&
							px_out_shd[2] == 255 && px_out_shd[3] == 255 &&
							px_out_bg0[0] == 0 && px_out_bg0[1] == 0 &&
							px_out_bg0[2] == 0 && px_out_bg0[3] == 255 &&
							px_out_bg1[0] == 0 && px_out_bg1[1] == 0 &&
							px_out_bg1[2] == 0 && px_out_bg1[3] == 255;
						if (!bind_ok)
							fprintf(stderr,
								"OUTLINE BIND PIXELS: orig=(%u,%u,%u,%u) "
								"shd=(%u,%u,%u,%u)\n",
								px_vo_orig[0], px_vo_orig[1],
								px_vo_orig[2], px_vo_orig[3],
								px_vo_shd[0], px_vo_shd[1],
								px_vo_shd[2], px_vo_shd[3]);
						if (!out_ok)
							fprintf(stderr,
								"OUTLINE PIXELS: orig=(%u,%u,%u,%u) "
								"shd=(%u,%u,%u,%u) bg0=(%u,%u,%u,%u) "
								"bg1=(%u,%u,%u,%u)\n",
								px_out_orig[0], px_out_orig[1],
								px_out_orig[2], px_out_orig[3],
								px_out_shd[0], px_out_shd[1],
								px_out_shd[2], px_out_shd[3],
								px_out_bg0[0], px_out_bg0[1],
								px_out_bg0[2], px_out_bg0[3],
								px_out_bg1[0], px_out_bg1[1],
								px_out_bg1[2], px_out_bg1[3]);
						check(bind_ok,
							"Texture:makeOutline leaves source texture bound on unit 0 for keep_current consumers");
						check(out_ok,
							"Texture:makeOutline composites (+2,+1) blue shadow under white original without Y flip");
					} else {
						check(0, "Texture:makeOutline draw/readback succeeded");
					}

					{
						GLuint *out_tex = (GLuint *)global_userdata(state,
							"__te4_lua_map_kc_outline_out");
						GLint saved_tex = 0;
						uint8_t native_px[8 * 8 * 4];
						memset(native_px, 0xCC, sizeof(native_px));
						if (out_tex && *out_tex) {
							glGetIntegerv(GL_TEXTURE_BINDING_2D, &saved_tex);
							glBindTexture(GL_TEXTURE_2D, *out_tex);
							glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA,
								GL_UNSIGNED_BYTE, native_px);
							glBindTexture(GL_TEXTURE_2D, (GLuint)saved_tex);
						}
						{
							const uint8_t *p_bg = &native_px[(0 * 8 + 0) * 4];
							const uint8_t *p_orig = &native_px[(1 * 8 + 1) * 4];
							const uint8_t *p_shd = &native_px[(2 * 8 + 3) * 4];
							check(out_tex && *out_tex &&
								p_bg[0] == 0 && p_bg[1] == 0 &&
								p_bg[2] == 0 && p_bg[3] == 0 &&
								p_orig[0] == 255 && p_orig[1] == 255 &&
								p_orig[2] == 255 && p_orig[3] == 255 &&
								p_shd[0] == 0 && p_shd[1] == 0 &&
								p_shd[2] == 255 && p_shd[3] == 255 &&
								glGetError() == GL_NO_ERROR,
								"Texture:makeOutline populates independent native GL texture copy with transparent clear");
						}
					}

					{
						static const char map_kc_outline_alpha_setup[] =
							"local sa = assert(core.display.newSurface(8, 8))\n"
							"sa:erase(0, 0, 0, 0)\n"
							"sa:erase(255, 255, 255, 128, 1, 1, 2, 1)\n"
							"local ta = assert(sa:glTexture(true, true))\n"
							"local bg = assert(core.display.newSurface(8, 8))\n"
							"bg:erase(0, 128, 0, 255)\n"
							"local bgt = assert(bg:glTexture(true, true))\n"
							"__te4_lua_map_kc_outline_sa = sa\n"
							"__te4_lua_map_kc_outline_ta = ta\n"
							"__te4_lua_map_kc_outline_bg = bg\n"
							"__te4_lua_map_kc_outline_bgt = bgt\n"
							"__te4_lua_map_kc_outline_alpha = assert(ta:makeOutline(1, 0, 8, 8, 0, 0, 1, 0.5))\n"
							"core.display.glScissor(true, 0, 0, 800, 600)\n"
							"__te4_lua_map_kc_outline_alpha_fb = assert(ta:makeOutline(1, 0, 8, 8, 0, 0, 1, 0.5))\n"
							"bgt:toScreen(60, 344, 8, 8)\n"
							"__te4_lua_map_kc_outline_alpha:toScreen(60, 344, 8, 8)\n"
							"core.display.glScissor(false)\n";
						uint8_t px_green_bg[4] = {0, 0, 0, 0};
						uint8_t a_bridge[8 * 8 * 4];
						uint8_t a_native[8 * 8 * 4];
						GLuint *tex_a = NULL;
						GLuint *tex_af = NULL;
						GLint saved_tex = 0;
						int alpha_match = 1;
						size_t k;

						if (run_lua(state, map_kc_outline_alpha_setup,
								"=renderer-lua-map-kc-outline-alpha") &&
							te4_renderer_context_flush(context, &error) ==
								TE4_RENDERER_OK &&
							read_window_region_bottom_up(window_height, 60, 344,
								1, 1, px_green_bg, sizeof(px_green_bg))) {
							tex_a = (GLuint *)global_userdata(state,
								"__te4_lua_map_kc_outline_alpha");
							tex_af = (GLuint *)global_userdata(state,
								"__te4_lua_map_kc_outline_alpha_fb");
							memset(a_bridge, 0xCC, sizeof(a_bridge));
							memset(a_native, 0x33, sizeof(a_native));
							if (tex_a && *tex_a && tex_af && *tex_af) {
								glGetIntegerv(GL_TEXTURE_BINDING_2D, &saved_tex);
								glBindTexture(GL_TEXTURE_2D, *tex_a);
								glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA,
									GL_UNSIGNED_BYTE, a_bridge);
								glBindTexture(GL_TEXTURE_2D, *tex_af);
								glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA,
									GL_UNSIGNED_BYTE, a_native);
								glBindTexture(GL_TEXTURE_2D, (GLuint)saved_tex);
								for (k = 0; k < sizeof(a_bridge); ++k) {
									int d = (int)a_bridge[k] - (int)a_native[k];
									if (d < -2 || d > 2) {
										alpha_match = 0;
										break;
									}
								}
							} else {
								alpha_match = 0;
							}
							{
								const uint8_t *p_empty = &a_bridge[(0 * 8 + 0) * 4];
								const uint8_t *p_ov = &a_bridge[(1 * 8 + 2) * 4];
								const uint8_t *p_sh = &a_bridge[(1 * 8 + 3) * 4];
								check(alpha_match &&
									p_empty[0] == 0 && p_empty[1] == 0 &&
									p_empty[2] == 0 && p_empty[3] == 0 &&
									p_ov[0] >= 120 && p_ov[0] <= 136 &&
									p_ov[2] > p_ov[0] + 20 &&
									p_sh[0] == 0 && p_sh[1] == 0 &&
									p_sh[2] >= 56 && p_sh[2] <= 72 &&
									px_green_bg[0] == 0 &&
									px_green_bg[1] == 128 &&
									px_green_bg[2] == 0 &&
									px_green_bg[3] == 255 &&
									glGetError() == GL_NO_ERROR,
									"Texture:makeOutline preserves translucent overlap, transparent clear over non-black background, and native parity");
							}
						} else {
							check(0, "Texture:makeOutline translucent setup succeeded");
						}
					}

					check(run_lua(state, map_kc_outline_invalid,
							"=renderer-lua-map-kc-outline-invalid") &&
						run_lua(state,
							"local m = core.display.glMaxTextureSize()\n"
							"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, m + 1, 8, 0, 0, 1, 1) == nil)\n"
							"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, 8, m + 1, 0, 0, 1, 1) == nil)\n",
							"=renderer-lua-map-kc-outline-oversized") &&
						glGetError() == GL_NO_ERROR,
						"Texture:makeOutline returns nil for zero, negative, non-finite, or oversized parameters");

					glEnable(0);
					check(run_lua(state,
							"assert(__te4_lua_map_kc_outline_ts:makeOutline(1, 0, 8, 8, 0, 0, 1, 1) ~= nil)\n",
							"=renderer-lua-map-kc-outline-stale-gl-err") &&
						glGetError() == GL_NO_ERROR,
						"Texture:makeOutline isolates and drains pre-existing GL errors before upload check");

					check(te4_renderer_context_flush(context, &error) ==
							TE4_RENDERER_OK,
						"Texture:makeOutline scissor fallback flushes before command check");
					{
						GLint fbo_before = -1;
						GLint fbo_after = -2;
						glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT, &fbo_before);
						kc_cmds_before =
							te4_renderer_context_debug_executed_command_count(context);
						kc_draws_before = nb_draws;
						check(run_lua(state, map_kc_outline_scissor,
								"=renderer-lua-map-kc-outline-scissor") &&
							nb_draws == kc_draws_before + 2 &&
							te4_renderer_context_debug_executed_command_count(context) ==
								kc_cmds_before &&
							run_lua(state,
								"core.display.glScissor(true, 0, 0, 8, 8)\n"
								"assert(__te4_lua_map_kc_outline_ts:makeOutline(0, 0, core.display.glMaxTextureSize() + 1, 8, 0, 0, 1, 1) == nil)\n"
								"core.display.glScissor(false)\n",
								"=renderer-lua-map-kc-outline-scissor-oversized") &&
							(glGetIntegerv(GL_FRAMEBUFFER_BINDING_EXT, &fbo_after),
								fbo_after == fbo_before) &&
							glGetError() == GL_NO_ERROR &&
							run_lua(state, map_kc_outline_reset,
								"=renderer-lua-map-kc-outline-reset-end") &&
							configure_resolved_window_state(legacy_state,
								target_w, target_h) == TE4_RENDERER_OK,
							"Texture:makeOutline falls back to native FBO when scissor test is enabled and preserves framebuffer binding");
					}
				} else {
					check(0, "Texture:makeOutline setup succeeded");
				}
			}
		}
	}
	if (started_frame && te4_renderer_context_is_frame_active(context))
		kc_status = te4_renderer_context_end_frame(context, &error);
	check(kc_status == TE4_RENDERER_OK,
		error.message[0] ? error.message :
			"map keep_current fixture closes its Renderer frame");
}

static void run_noise_gl_bounds_align_selftest(lua_State *state,
	te4_renderer_legacy_surface_mirror *surface_mirror)
{
	static const char noise_gl_bounds_align_src[] =
		"local n = assert(core.noise.new(3))\n"
		"assert(n:makeTexture2DStack(1, 1, 2147483647) == nil, 'stack INT_MAX depth must return nil')\n"
		"assert(n:makeTexture2DStack(1, 1, 2049) == nil, 'stack depth > 2048 must return nil')\n"
		"assert(n:makeTexture2DStack(16385, 1, 1) == nil, 'stack width > 16384 must return nil')\n"
		"assert(n:makeTexture3D(2049, 1, 1) == nil, '3D dim > 2048 must return nil')\n"
		"assert(n:makeTexture2D(16385, 1) == nil, '2D dim > 16384 must return nil')\n"
		"local t2 = assert(n:makeTexture2D(3, 2))\n"
		"local t3 = assert(n:makeTexture3D(3, 2, 2))\n"
		"local ts = assert(n:makeTexture2DStack(3, 2, 2))\n"
		"assert(#ts == 2 and ts[1] ~= nil and ts[2] ~= nil)\n"
		"__te4_lua_noise_n47_2d = t2\n"
		"__te4_lua_noise_n47_3d = t3\n"
		"__te4_lua_noise_n47_s0 = ts[1]\n"
		"__te4_lua_noise_n47_s1 = ts[2]\n";
	static const char noise_gl_cleanup_src[] =
		"__te4_lua_noise_n47_2d = nil\n"
		"__te4_lua_noise_n47_3d = nil\n"
		"__te4_lua_noise_n47_s0 = nil\n"
		"__te4_lua_noise_n47_s1 = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	GLint unpack_before = 0;
	GLint unpack_after = 0;
	GLenum gl_err;
	te4_renderer_legacy_surface_view nview;

	while (glGetError() != GL_NO_ERROR) {}
	glGetIntegerv(GL_UNPACK_ALIGNMENT, &unpack_before);
	if (run_lua(state, noise_gl_bounds_align_src,
		"=renderer-lua-noise-bounds-align")) {
		const void *id2 = global_userdata(state, "__te4_lua_noise_n47_2d");
		const void *id3 = global_userdata(state, "__te4_lua_noise_n47_3d");
		const void *ids0 = global_userdata(state, "__te4_lua_noise_n47_s0");
		const void *ids1 = global_userdata(state, "__te4_lua_noise_n47_s1");
		gl_err = glGetError();
		glGetIntegerv(GL_UNPACK_ALIGNMENT, &unpack_after);
		check(gl_err == GL_NO_ERROR && unpack_after == unpack_before,
			"N47 unaligned RGB8 noise uploads succeed without GL error or unpack-alignment change");
		check(id2 && te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
			id2, &nview) && nview.dimension == TE4_RENDERER_TEXTURE_2D &&
			nview.allocation_width == 3u && nview.allocation_height == 2u,
			"N47 makeTexture2D(3,2) mirror companion preserves 3x2 dimensions");
		check(id3 && te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
			id3, &nview) && nview.dimension == TE4_RENDERER_TEXTURE_3D &&
			nview.allocation_width == 3u && nview.allocation_height == 2u &&
			nview.allocation_depth == 2u,
			"N47 makeTexture3D(3,2,2) mirror companion preserves 3x2x2 dimensions");
		check(ids0 && te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
			ids0, &nview) && nview.dimension == TE4_RENDERER_TEXTURE_2D &&
			nview.allocation_width == 3u && nview.allocation_height == 2u &&
			ids1 && te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
			ids1, &nview) && nview.dimension == TE4_RENDERER_TEXTURE_2D &&
			nview.allocation_width == 3u && nview.allocation_height == 2u,
			"N47 makeTexture2DStack(3,2,2) mirror companions preserve 3x2 dimensions");
	}
	(void)run_lua(state, noise_gl_cleanup_src,
		"=renderer-lua-noise-bounds-align-cleanup");
}

static int check_grid_chunk_fallback(lua_State *state, te4_renderer_context *context)
{
	const bool native = renderer_has_native_gl();
	te4_renderer_legacy_fbo_scope_resolver *scope = renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_fbo_view view;
	if (exit_engine || !run_lua(state,
		"__grid_map = assert(core.map.newMap(1,1,0,0,16382,1,4,2,1,0))\n"
		"__grid_map:setupGridLines(2,0,1,1,0.5)\n"
		"__grid_fbo = assert(core.display.newFBO(4,4))", "=grid-replay-setup"))
		return 0;
	map_type *map = global_userdata(state, "__grid_map");
	const void *owner = global_userdata(state, "__grid_fbo");
	if (!map || !owner || map->nb_grid_lines_vertices != 16385 ||
		!map->grid_lines_vertices) return 0;
	for (int late = 0; late <= 1; ++late) {
		if (!run_lua(state, "__grid_fbo:use(true,0,0,0,1)", "=grid-replay-begin"))
			return 0;
		/* Keep-current falls back before chunk one. A non-finite vertex
		 * in chunk two fails validation only after the first draw. */
		if (late) map->grid_lines_vertices[16384u * 8u] = NAN;
		const int before = nb_draws;
		const size_t start = te4_renderer_context_debug_executed_command_count(context);
		int ok = te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope) &&
			run_lua(state, late ? "__grid_map:toScreenLineGrids(0,0,nil)" :
				"__grid_map:toScreenLineGrids(0,0,true)", "=grid-replay-draw");
		const size_t commands = te4_renderer_context_debug_executed_command_count(context) - start;
		/* The OpenGL backend also increments nb_draws for Renderer draws. */
		const int raw_draws = nb_draws - before - (native && late ? 1 : 0);
		const bool fatal = exit_engine;
		exit_engine = false;
		const bool accepted = te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope);
		if (!run_lua(state, "__grid_fbo:use(false)", "=grid-replay-end")) return 0;
		if (!ok || fatal != (late != 0) || commands != (late ? 3u : 0u) ||
			raw_draws != (native && !late ? 1 : 0) || accepted != (!native && !late) ||
			!te4_renderer_legacy_fbo_companion_lookup(renderer_legacy_fbo_companion(),
				owner, &view) || view.authoritative != (!native && !late)) {
			fprintf(stderr, "grid fallback late=%d commands=%zu raw=%d accepted=%d fatal=%d\n",
				late, commands, raw_draws, accepted, fatal);
			return 0;
		}
	}
	return run_lua(state, "__grid_map, __grid_fbo = nil,nil", "=grid-replay-cleanup");
}

int te4_renderer_run_lua_facade_selftest(lua_State *state,
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion *fbo_companion,
	te4_renderer_legacy_surface_mirror *surface_mirror,
	int window_height)
{
	static const char supported_setup[] =
		"local source = assert(core.display.newSurface(2, 2))\n"
		"source:erase(255, 0, 0, 255)\n"
		"source:erase(0, 255, 0, 255, 1, 0, 1, 1)\n"
		"source:erase(0, 0, 255, 255, 0, 1, 1, 1)\n"
		"source:erase(255, 255, 255, 255, 1, 1, 1, 1)\n"
		"local source_tex = assert(source:glTexture(true, true))\n"
		"local overlay = assert(core.display.newSurface(2, 2))\n"
		"overlay:erase(0, 0, 0, 0)\n"
		"overlay:erase(255, 255, 0, 255, 1, 1, 1, 1)\n"
		"local overlay_tex = assert(overlay:glTexture(true, true))\n"
		"local head = core.map.newObject(1, 1, false, false, false, 0, 0, 1, 1, 1)\n"
		"local tail = core.map.newObject(2, 1, false, false, false, 0, 0, 1, 1, 1)\n"
		"head:texture(0, source_tex, false, 1, 1, 0, 0)\n"
		"tail:texture(0, overlay_tex, false, 1, 1, 0, 0)\n"
		"head:chain(tail)\n"
		"local output = assert(core.map.mapObjectsToTexture(2, 2, head))\n"
		"local observed = assert(output:toSurface())\n"
		"local width, height = observed:getSize()\n"
		"assert(width == 2 and height == 2)\n"
		"__te4_lua_map_source = source_tex\n"
		"__te4_lua_map_overlay = overlay_tex\n"
		"__te4_lua_map_output = output\n"
		"__te4_lua_map_surface = observed\n"
		"__te4_lua_map_head = head\n"
		"__te4_lua_map_source_surface = source\n"
		"__te4_lua_map_overlay_surface = overlay\n"
		"local update_surface = assert(core.display.newSurface(2, 2))\n"
		"update_surface:erase(0, 0, 0, 255)\n"
		"local update_texture = assert(update_surface:glTexture(true, true))\n"
		"__te4_lua_update_surface = update_surface\n"
		"__te4_lua_update_texture = update_texture\n";
	static const char mouse_drag_prepare[] =
		"do\n"
		"  local surface = assert(core.display.newSurface(2, 2))\n"
		"  surface:erase(255, 0, 0, 255)\n"
		"  surface:erase(0, 255, 0, 255, 1, 0, 1, 1)\n"
		"  surface:erase(0, 0, 255, 255, 0, 1, 1, 1)\n"
		"  surface:erase(255, 255, 255, 255, 1, 1, 1, 1)\n"
		"  local texture = assert(surface:glTexture(true, true))\n"
		"  local weak = setmetatable({texture}, {__mode='v'})\n"
		"  core.display.setMouseDrag(texture, 2, 2)\n"
		"  texture = nil\n"
		"  surface = nil\n"
		"  collectgarbage('collect')\n"
		"  collectgarbage('collect')\n"
		"  assert(weak[1] ~= nil)\n"
		"  local ok = pcall(core.display.setMouseDrag, {}, 4, 4)\n"
		"  assert(not ok and weak[1] ~= nil)\n"
		"  __te4_lua_mouse_drag_weak = weak\n"
		"end\n";
	static const char mouse_drag_release[] =
		"core.display.setMouseDrag(nil, 0, 0)\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(__te4_lua_mouse_drag_weak[1] == nil)\n";
	static const char mouse_drag_unmirrored_prepare[] =
		"assert(__te4_lua_3d_output)\n"
		"core.display.setMouseDrag(__te4_lua_3d_output, 2, 2)\n";
	static const char mouse_drag_unmirrored_release[] =
		"core.display.setMouseDrag(nil, 0, 0)\n";
	static const char wait_presented_source[] =
		"__te4_lua_map_source:toScreen(160, 8, 2, 2)\n";
	static const char wait_enable_presented[] =
		"local first, depth = core.wait.enable(100000)\n"
		"assert(first and depth == 1)\n";
	static const char wait_disable_and_empty_draw[] =
		"local active, depth = core.wait.disable()\n"
		"assert(not active and depth == 0)\n"
		"core.wait.drawLastFrame()\n";
	static const char immediate_sample[] =
		"assert(__te4_lua_map_output)\n"
		"__te4_lua_map_output:toScreen(8, 8, 2, 2)\n";
	static const char same_call_update_sample[] =
		"__te4_lua_update_surface:erase(255, 0, 0, 255)\n"
		"__te4_lua_update_surface:erase(0, 255, 0, 255, 1, 0, 1, 1)\n"
		"__te4_lua_update_surface:erase(0, 0, 255, 255, 0, 1, 1, 1)\n"
		"__te4_lua_update_surface:erase(255, 255, 255, 255, 1, 1, 1, 1)\n"
		"__te4_lua_update_surface:toScreenWithTexture("
			"__te4_lua_update_texture, 32, 8)\n";
	static const char full_map_callback_batches[] =
		"local marker = assert(core.display.newSurface(2, 2))\n"
		"marker:erase(0, 0, 0, 0)\n"
		"marker:erase(255, 0, 255, 255, 0, 0, 1, 1)\n"
		"local marker_tex = assert(marker:glTexture(true, true))\n"
		"local upper = assert(core.display.newSurface(2, 2))\n"
		"upper:erase(0, 0, 0, 0)\n"
		"upper:erase(0, 255, 255, 255, 1, 0, 1, 1)\n"
		"local upper_tex = assert(upper:glTexture(true, true))\n"
		"local base = core.map.newObject(20, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"local top = core.map.newObject(21, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"base:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"top:texture(0, upper_tex, false, 1, 1, 0, 0)\n"
		"base:displayCallback(function(x, y, w, h)\n"
		"  marker_tex:toScreen(x, y, w, h)\n"
		"  return true\n"
		"end)\n"
		"local map = core.map.newMap(2, 2, 1, 1, 1, 1, 2, 2, 2, 0)\n"
		"map:setGrid(1, 1, {base, top})\n"
		"map:zCallback(0, function()\n"
		"  __te4_lua_map_overlay:toScreen(56, 8, 2, 2)\n"
		"  return true\n"
		"end)\n"
		"map:toScreen(56, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_callback = map\n"
		"__te4_lua_full_map_marker_surface = marker\n"
		"__te4_lua_full_map_marker = marker_tex\n"
		"__te4_lua_full_map_upper_surface = upper\n"
		"__te4_lua_full_map_upper = upper_tex\n"
		"__te4_lua_full_map_base = base\n"
		"__te4_lua_full_map_top = top\n";
	static const char same_call_update_fbo_scope[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_update_surface:erase(255, 255, 0, 255, 1, 1, 1, 1)\n"
		"__te4_lua_update_surface:toScreenWithTexture("
			"__te4_lua_update_texture, 0, 0)\n"
		"fbo:use(false)\n"
		"__te4_lua_update_fbo = fbo\n";
	static const char resolved_fbo_scope[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_map_source:toScreen(0, 0, 2, 2)\n"
		"fbo:use(false)\n"
		"__te4_lua_resolved_fbo = fbo\n";
	static const char resolved_fbo_sample[] =
		"__te4_lua_resolved_fbo:toScreen(12, 8, 2, 2)\n";
	static const char window_png[] =
		"__te4_lua_window_png = assert(core.display.getScreenshot(12, 8, 2, 2))\n";
	static const char idle_window_png[] =
		"__te4_lua_idle_window_png = assert(core.display.getScreenshot(12, 8, 2, 2))\n";
	static const char native_window_png[] =
		"__te4_lua_native_window_png = assert(core.display.getScreenshot(12, 8, 2, 2))\n";
	static const char resolved_fbo_png[] =
		"__te4_lua_resolved_fbo_png = assert(__te4_lua_resolved_fbo:png())\n";
	static const char active_parent_fbo_png[] =
		"local parent = assert(core.display.newFBO(4, 2))\n"
		"parent:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:toScreen(0, 0, 2, 2)\n"
		"__te4_lua_active_parent_fbo_png = assert(__te4_lua_resolved_fbo:png())\n"
		"__te4_lua_resolved_fbo:toScreen(2, 0, 2, 2)\n"
		"parent:use(false)\n"
		"__te4_lua_active_png_parent_fbo = parent\n";
	static const char blended_fbo_sample[] =
		"__te4_lua_resolved_fbo:toScreen(24, 8, 2, 2, nil, 1, 1, 1, 1, true)\n";
	static const char translucent_blended_fbo_sample[] =
		"core.display.drawQuad(28, 8, 2, 2, 0, 0, 255, 255, false)\n"
		"__te4_lua_resolved_fbo:toScreen(28, 8, 2, 2, nil, 1, 1, 1, 0.5, true)\n";
	static const char nested_fbo_scopes[] =
		"local parent = assert(core.display.newFBO(4, 2))\n"
		"local child = assert(core.display.newFBO(2, 2))\n"
		"parent:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:toScreen(0, 0, 2, 2)\n"
		"child:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:toScreen(0, 0, 2, 2)\n"
		"child:use(false, parent)\n"
		"__te4_lua_resolved_fbo:toScreen(2, 0, 2, 2)\n"
		"parent:use(false)\n"
		"__te4_lua_nested_parent_fbo = parent\n"
		"__te4_lua_nested_child_fbo = child\n";
	static const char unresolved_fbo_scope[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"core.display.drawQuad(0, 0, 2, 2, 255, 0, 255, 255, false)\n"
		"fbo:use(false)\n"
		"__te4_lua_unresolved_fbo = fbo\n";
	static const char unresolved_fbo_sample[] =
		"__te4_lua_unresolved_fbo:toScreen(16, 8, 2, 2)\n";
	static const char unresolved_fbo_png[] =
		"__te4_lua_unresolved_fbo_png = assert(__te4_lua_unresolved_fbo:png())\n";
	static const char custom_shader_map_renderer[] =
		"local vertex = assert(core.shader.newShader([[\n"
		"void main() { gl_Position = ftransform(); gl_TexCoord[0] = gl_MultiTexCoord0; }\n"
		"]], true))\n"
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(vertex)\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"local object = core.map.newObject(3, 1, false, false, false, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"object:shader(program)\n"
		"local output = assert(core.map.mapObjectsToTexture(2, 2, object))\n"
		"local observed = assert(output:toSurface())\n"
		"local width, height = observed:getSize()\n"
		"assert(width == 2 and height == 2)\n"
		"__te4_lua_custom_output = output\n"
		"__te4_lua_custom_surface = observed\n"
		"__te4_lua_custom_object = object\n"
		"__te4_lua_custom_program = program\n"
		"__te4_lua_custom_vertex = vertex\n"
		"__te4_lua_custom_fragment = fragment\n";
	static const char full_map_custom_chain[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform vec4 tint;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint; }\n"
		"]]))\n"
		"local child_program = assert(core.shader.newProgram())\n"
		"child_program:attach(fragment)\n"
		"assert(child_program:compile())\n"
		"child_program:paramTexture('tex', 0, false)\n"
		"child_program:paramNumber4('tint', 1, 1, 1, 1)\n"
		"local head = core.map.newObject(22, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"local tail = core.map.newObject(23, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"head:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"tail:texture(0, __te4_lua_map_overlay, false, 1, 1, 0, 0)\n"
		"head:shader(__te4_lua_custom_program)\n"
		"tail:shader(child_program)\n"
		"head:chain(tail)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {head})\n"
		"map:toScreen(64, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_custom = map\n"
		"__te4_lua_full_map_custom_head = head\n"
		"__te4_lua_full_map_custom_tail = tail\n"
		"__te4_lua_full_map_custom_child_program = child_program\n"
		"__te4_lua_full_map_custom_fragment = fragment\n";
	static const char full_map_custom_motion[] =
		"__te4_lua_full_map_custom_head:setMoveAnim(-1, 0, 0, 0, 4, 1, 0, 0)\n"
		"__te4_lua_full_map_custom:toScreen(72, 8, 1, true, false, nil)\n";
	static const char full_map_custom_fbo[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_full_map_custom:toScreen(0, 0, 0, true, false, fbo)\n"
		"fbo:use(false)\n"
		"__te4_lua_full_map_custom_fbo = fbo\n";
	static const char full_map_default_shader_current_only[] =
		"local object = core.map.newObject(24, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"do\n"
		"  local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform vec4 tint;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint; }\n"
		"]]))\n"
		"  local program = assert(core.shader.newProgram())\n"
		"  program:attach(fragment)\n"
		"  assert(program:compile())\n"
		"  program:paramTexture('tex', 0, false)\n"
		"  program:paramNumber4('tint', 0, 0, 1, 1)\n"
		"  program:resetParamNumber4('tint', 1, 1, 0, 1)\n"
		"  map:setDefaultShader(program)\n"
		"end\n"
		"collectgarbage('collect')\n"
		"map:toScreen(76, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_default_shader = map\n"
		"__te4_lua_full_map_default_object = object\n";
	static const char full_map_custom_callback_chain_begin[] =
		"local head = core.map.newObject(25, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"local tail = core.map.newObject(26, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"head:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"tail:texture(0, __te4_lua_map_overlay, false, 1, 1, 0, 0)\n"
		"head:shader(__te4_lua_persistent_custom_clone)\n"
		"head:displayCallback(function(x, y, w, h)\n"
		"  __te4_lua_full_map_marker:toScreen(x, y, w, h)\n"
		"  __te4_lua_custom_program:use(true)\n"
		"  collectgarbage('collect')\n"
		"  return true\n"
		"end)\n"
		"head:chain(tail)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {head})\n"
		"__te4_lua_persistent_custom_clone:use(true)\n"
		"map:toScreen(80, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_custom_callback = map\n"
		"__te4_lua_full_map_custom_callback_head = head\n"
		"__te4_lua_full_map_custom_callback_tail = tail\n";
	static const char full_map_tail_callback_scope[] =
		"local previous_game = game\n"
		"game = { updateFOV = function()\n"
		"  __te4_lua_full_map_marker:toScreen(88, 8, 2, 2)\n"
		"end }\n"
		"__te4_lua_full_map_custom_callback:toScreen(80, 8, 0, true, true, nil)\n"
		"game = previous_game\n";
	static const char full_map_tail_callback_error_scope[] =
		"local previous_game = game\n"
		"game = { updateFOV = function() error('renderer-tail-update-fov') end }\n"
		"local ok, err = pcall(function()\n"
		"  __te4_lua_full_map_custom_callback:toScreen(80, 8, 0, true, true, nil)\n"
		"end)\n"
		"game = previous_game\n"
		"assert(not ok and tostring(err):find('renderer%-tail%-update%-fov'))\n";
	static const char full_map_tail_callback_lookup_error_scope[] =
		"local previous_game = game\n"
		"game = setmetatable({}, { __index = function(_, key)\n"
		"  if key == 'updateFOV' then error('renderer-tail-update-fov-lookup') end\n"
		"end })\n"
		"local ok, err = pcall(function()\n"
		"  __te4_lua_full_map_custom_callback:toScreen(80, 8, 0, true, true, nil)\n"
		"end)\n"
		"game = previous_game\n"
		"assert(not ok and tostring(err):find('renderer%-tail%-update%-fov%-lookup'))\n";
	static const char full_map_callback_error_argument_scope[] =
		"local marker = {}\n"
		"local saw_marker = false\n"
		"local object = core.map.newObject(27, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"object:displayCallback(function() error('renderer-display-callback') end)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"map:zCallback(0, function(z, nb_keyframes, previous_fbo)\n"
		"  assert(previous_fbo == marker)\n"
		"  saw_marker = true\n"
		"  return true\n"
		"end)\n"
		"map:toScreen(92, 8, 0, true, false, marker)\n"
		"assert(saw_marker)\n";
	static const char full_map_z_callback_error_argument_scope[] =
		"local marker = {}\n"
		"local saw_marker = false\n"
		"local object = core.map.newObject(28, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 2, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"map:zCallback(0, function() error('renderer-z-callback') end)\n"
		"map:zCallback(1, function(z, nb_keyframes, previous_fbo)\n"
		"  assert(previous_fbo == marker)\n"
		"  saw_marker = true\n"
		"  return true\n"
		"end)\n"
		"map:toScreen(94, 8, 0, true, false, marker)\n"
		"assert(saw_marker)\n";
	static const char full_map_custom_callback_chain_finish[] =
		"__te4_lua_map_source:toScreen(84, 8, 2, 2)\n"
		"__te4_lua_persistent_custom_clone:use(false)\n";
	static const char full_map_ephemeral_selection_prepare[] =
		"do\n"
		"  local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform vec4 tint;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint; }\n"
		"]]))\n"
		"  local program = assert(core.shader.newProgram())\n"
		"  program:attach(fragment)\n"
		"  assert(program:compile())\n"
		"  program:paramTexture('tex', 0, false)\n"
		"  program:paramNumber4('tint', 0, 0, 1, 1)\n"
		"  program:use(true)\n"
		"end\n"
		"collectgarbage('collect')\n";
	static const char full_map_ephemeral_selection_restore[] =
		"__te4_lua_full_map_custom_callback:toScreen(92, 8, 0, true, false, nil)\n";
	static const char full_map_ephemeral_selection_finish[] =
		"__te4_lua_map_source:toScreen(96, 8, 2, 2)\n"
		"__te4_lua_persistent_custom_clone:use(false)\n"
		"collectgarbage('collect')\n";
	static const char full_map_multi_unit_2d[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D base_tex;\n"
		"uniform sampler2D mask_tex;\n"
		"void main() {\n"
		"  vec2 uv = gl_TexCoord[0].xy;\n"
		"  vec4 base = texture2D(base_tex, uv);\n"
		"  vec4 mask = texture2D(mask_tex, uv);\n"
		"  gl_FragColor = vec4(base.r, mask.g, base.b, 1.0);\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('base_tex', 0, false)\n"
		"program:paramTexture('mask_tex', 1, false)\n"
		"local object = core.map.newObject(33, 2, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"object:texture(1, __te4_lua_map_overlay, false, 1, 1, 0, 0)\n"
		"object:shader(program)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"map:toScreen(100, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_multi_unit = map\n"
		"__te4_lua_full_map_multi_unit_object = object\n"
		"__te4_lua_full_map_multi_unit_program = program\n"
		"__te4_lua_full_map_multi_unit_fragment = fragment\n";
	static const char full_map_unmirrored_source_setup[] =
		"local head = core.map.newObject(34, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"local tail = core.map.newObject(35, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"head:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"tail:texture(0, __te4_lua_map_overlay, false, 1, 1, 0, 0)\n"
		"tail:shader(__te4_lua_custom_program)\n"
		"head:chain(tail)\n"
		"local texture = assert(core.map.mapObjectsToTexture(2, 2, head))\n"
		"local observed = assert(texture:toSurface())\n"
		"local object = core.map.newObject(36, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, texture, false, 1, 1, 0, 0)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"__te4_lua_full_map_unmirrored_texture = texture\n"
		"__te4_lua_full_map_unmirrored_surface = observed\n"
		"__te4_lua_full_map_unmirrored = map\n"
		"__te4_lua_full_map_unmirrored_object = object\n"
		"__te4_lua_full_map_unmirrored_head = head\n"
		"__te4_lua_full_map_unmirrored_tail = tail\n";
	static const char full_map_unmirrored_sample[] =
		"__te4_lua_full_map_unmirrored:toScreen(104, 8, 0, true, false, nil)\n";
	static const char full_map_3d_marked_unit_zero[] =
		"local object = core.map.newObject(37, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, true, 1, 1, 0, 0)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"map:toScreen(108, 8, 0, true, false, nil)\n"
		"__te4_lua_full_map_3d_marked = map\n"
		"__te4_lua_full_map_3d_marked_object = object\n";
	static const char full_map_callback_fbo_success[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_full_map_custom_callback:toScreen(0, 0, 0, true, false, fbo)\n"
		"fbo:use(false)\n"
		"__te4_lua_full_map_callback_fbo = fbo\n";
	static const char full_map_callback_fbo_poison[] =
		"local object = core.map.newObject(38, 1, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"object:displayCallback(function(x, y, w, h)\n"
		"  core.display.drawQuad(x, y, w, h, 255, 0, 255, 255, false)\n"
		"  return true\n"
		"end)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"map:toScreen(0, 0, 0, true, false, fbo)\n"
		"fbo:use(false)\n"
		"local png = assert(fbo:png())\n"
		"__te4_lua_full_map_callback_poison = map\n"
		"__te4_lua_full_map_callback_poison_object = object\n"
		"__te4_lua_full_map_callback_poison_fbo = fbo\n"
		"__te4_lua_full_map_callback_poison_png = png\n";
	static const char particle_fixture_setup[] =
		"local red = assert(core.display.newSurface(2, 2))\n"
		"red:erase(255, 0, 0, 255)\n"
		"local green = assert(core.display.newSurface(2, 2))\n"
		"green:erase(0, 255, 0, 255)\n"
		"__te4_lua_particle_red_surface = red\n"
		"__te4_lua_particle_green_surface = green\n"
		"__te4_lua_particle_red = assert(red:glTexture(true, true))\n"
		"__te4_lua_particle_green = assert(green:glTexture(true, true))\n"
		"for _, y in ipairs{8, 12, 16, 20} do\n"
		"  core.display.drawQuad(112, y, 2, 2, 0, 0, 255, 255, false)\n"
		"end\n"
		"core.display.drawQuad(124, 8, 2, 2, 0, 0, 0, 255, false)\n";
	static const char particle_four_blends[] =
		"local modes = {core.particles.BLEND_NORMAL, core.particles.BLEND_SHINY,\n"
		"  core.particles.BLEND_ADDITIVE, core.particles.BLEND_MIXED}\n"
		"local emitters = {}\n"
		"for i, mode in ipairs(modes) do\n"
		"  local p = core.particles.__rendererFixtureNew(\n"
		"    __te4_lua_particle_red, mode, 0.5, false)\n"
		"  p:toScreen(112, 4 + i * 4, true, 1)\n"
		"  emitters[i] = p\n"
		"end\n"
		"__te4_lua_particle_blends = emitters\n";
	static const char particle_custom_scope_begin[] =
		"__te4_lua_persistent_custom_clone:use(true)\n";
	static const char particle_custom_scope_draw[] =
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_map_source, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, __te4_lua_custom_program)\n"
		"p:toScreen(116, 24, true, 1)\n"
		"__te4_lua_particle_custom = p\n";
	static const char particle_custom_scope_finish[] =
		"__te4_lua_persistent_custom_clone:use(false)\n";
	static const char particle_candidate_fbo_multi_chunk[] =
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, nil, 1, 1, 1, 251)\n"
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"p:toScreen(0, 0, true, 1)\n"
		"fbo:use(false)\n"
		"local png = assert(fbo:png())\n"
		"__te4_lua_particle_candidate_fbo = fbo\n"
		"__te4_lua_particle_candidate = p\n"
		"__te4_lua_particle_candidate_png = png\n";
	static const char particle_candidate_fbo_unsupported[] =
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, __te4_lua_sampler3d_program)\n"
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"p:toScreen(0, 0, true, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_particle_unsupported_candidate_png = assert(fbo:png())\n"
		"__te4_lua_particle_unsupported_candidate_fbo = fbo\n"
		"__te4_lua_particle_unsupported_candidate = p\n";
	static const char particle_main_fbo_unused_sampler[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"local weak = setmetatable({fbo}, {__mode='v'})\n"
		"core.particles.defineFramebuffer(fbo)\n"
		"local ok = pcall(function() core.particles.defineFramebuffer({}) end)\n"
		"assert(not ok)\n"
		"fbo = nil\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] ~= nil)\n"
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, false)\n"
		"p:toScreen(120, 8, true, 1)\n"
		"core.particles.defineFramebuffer(nil)\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] == nil)\n"
		"__te4_lua_particle_main_fbo_weak = weak\n"
		"__te4_lua_particle_main_fbo_emitter = p\n";
	static const char particle_main_fbo_non_authoritative_fallback[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform sampler2D mainfbo;\n"
		"void main() {\n"
		"  vec4 source = texture2D(tex, gl_TexCoord[0].xy);\n"
		"  vec4 unavailable = texture2D(mainfbo, vec2(0.5, 0.5));\n"
		"  gl_FragColor = source + unavailable * 0.0;\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramTexture('mainfbo', 1, false)\n"
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"core.particles.defineFramebuffer(fbo)\n"
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, program)\n"
		"p:toScreen(120, 16, true, 1)\n"
		"core.particles.defineFramebuffer(nil)\n";
	static const char particle_main_fbo_distortion_setup[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform sampler2D mainfbo;\n"
		"uniform vec2 texSize;\n"
		"void main() {\n"
		"  vec4 particle = texture2D(tex, gl_TexCoord[0].xy);\n"
		"  gl_FragColor = texture2D(mainfbo, gl_FragCoord.xy / texSize.xy) * particle.a;\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramTexture('mainfbo', 1, false)\n"
		"local main = assert(core.display.newFBO(2, 2))\n"
		"main:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:toScreen(0, 0, 2, 2)\n"
		"main:use(false)\n"
		"local weak = setmetatable({main}, {__mode='v'})\n"
		"core.particles.defineFramebuffer(main)\n"
		"__te4_lua_particle_distortion_program = program\n"
		"__te4_lua_particle_distortion_main = main\n"
		"__te4_lua_particle_distortion_main_weak = weak\n";
	static const char particle_main_fbo_distortion_delayed[] =
		"local program = assert(__te4_lua_particle_distortion_program)\n"
		"local main = assert(__te4_lua_particle_distortion_main)\n"
		"local weak = assert(__te4_lua_particle_distortion_main_weak)\n"
		"local first = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, true,\n"
		"  0, 1, program)\n"
		"local second = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, true,\n"
		"  0, 1, program)\n"
		"first:toScreen(0, 0, true, 1)\n"
		"second:toScreen(0, 0, true, 1)\n"
		"local target = assert(core.display.newFBO(2, 2))\n"
		"target:use(true, 0, 0, 0, 0)\n"
		"core.particles.drawAlterings()\n"
		"target:use(false)\n"
		"local png = assert(target:png())\n"
		"core.particles.defineFramebuffer(nil)\n"
		"__te4_lua_particle_distortion_main = nil\n"
		"__te4_lua_particle_distortion_program = nil\n"
		"main, program, first, second = nil, nil, nil, nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] == nil)\n"
		"__te4_lua_particle_distortion_target = target\n"
		"__te4_lua_particle_distortion_png = png\n";
	static const char particle_delayed_lifo_lifetime[] =
		"local red = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, true)\n"
		"local green = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_green, core.particles.BLEND_NORMAL, 1, true)\n"
		"local weak = setmetatable({red, green}, {__mode='v'})\n"
		"red:toScreen(124, 8, true, 1)\n"
		"green:toScreen(124, 8, true, 1)\n"
		"red, green = nil, nil\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] ~= nil and weak[2] ~= nil)\n"
		"core.particles.drawAlterings()\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] == nil and weak[2] == nil)\n"
		"local flushed = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, true)\n"
		"local flush_weak = setmetatable({flushed}, {__mode='v'})\n"
		"flushed:toScreen(124, 12, true, 1)\n"
		"flushed = nil\n"
		"collectgarbage('collect')\n"
		"assert(flush_weak[1] ~= nil)\n"
		"core.particles.flushLast()\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(flush_weak[1] == nil)\n"
		"__te4_lua_particle_delayed_weak = weak\n";
	static const char particle_sub_lifetime[] =
		"local parent = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_green, core.particles.BLEND_NORMAL, 1, false)\n"
		"local child = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_particle_red, core.particles.BLEND_NORMAL, 1, false)\n"
		"local weak = setmetatable({child}, {__mode='v'})\n"
		"parent:setSub(child)\n"
		"child = nil\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] ~= nil)\n"
		"local ok = pcall(function() parent:setSub(parent) end)\n"
		"assert(not ok)\n"
		"parent:toScreen(120, 12, true, 1)\n"
		"parent = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] == nil)\n"
		"__te4_lua_particle_sub_weak = weak\n";
	static const char particle_owned_resources_lifetime[] =
		"local surface = assert(core.display.newSurface(2, 2))\n"
		"surface:erase(0, 255, 0, 255)\n"
		"local texture = assert(surface:glTexture(true, true))\n"
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"local emitter = core.particles.__rendererFixtureNew(texture,\n"
		"  core.particles.BLEND_NORMAL, 1, false, 0, 1, program)\n"
		"local weak = setmetatable({texture, program}, {__mode='v'})\n"
		"surface, texture, fragment, program = nil, nil, nil, nil\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] ~= nil and weak[2] ~= nil)\n"
		"emitter:toScreen(128, 8, true, 1)\n"
		"emitter = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"assert(weak[1] == nil and weak[2] == nil)\n"
		"__te4_lua_particle_resource_weak = weak\n";
	static const char post_scope_renderer_chain_select[] =
		"__te4_lua_persistent_custom_clone:use(true)\n";
	static const char post_scope_renderer_chain_draw[] =
		"local scratch = assert(core.display.newFBO(2, 2))\n"
		"local final = assert(core.display.newFBO(2, 2))\n"
		"final:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:postEffects(scratch, final, 0, 0, 2, 2,\n"
		"  __te4_lua_custom_program, __te4_lua_custom_program)\n"
		"final:use(false)\n"
		"__te4_lua_post_renderer_png = assert(final:png())\n"
		"__te4_lua_post_scratch = scratch\n"
		"__te4_lua_post_final = final\n";
	static const char post_scope_renderer_chain_finish[] =
		"__te4_lua_persistent_custom_clone:use(false)\n";
	static const char persistent_custom_shader_sample[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform vec4 tint;\n"
		"#define R12B_FEATURE 2\n"
		"#define R12B_COUNT (R12B_FEATURE)\n"
		"#if defined(R12B_FEATURE) && R12B_FEATURE >= 2\n"
		"uniform float optimizedOut;\n"
		"uniform vec2 macroArray[R12B_COUNT];\n"
		"#else\n"
		"uniform float shouldNotExist;\n"
		"#endif\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint; }\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"assert(type(program.uniOptimizedOut) == 'function')\n"
		"assert(type(program.uniMacroArray) == 'function')\n"
		"assert(program.uniShouldNotExist == nil)\n"
		"program:uniOptimizedOut(42)\n"
		"program:uniMacroArray(3, 4)\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramNumber4('tint', 1, 0, 0, 1)\n"
		"local clone = assert(program:clone())\n"
		"clone:uniTint(0, 0, 1, 1)\n"
		"clone:resetParamNumber4('tint', 1, 1, 0, 1)\n"
		"program:paramNumber4('tint', 0, 1, 0, 1)\n"
		"clone:use(true)\n"
		"__te4_lua_map_source:toScreen(36, 8, 2, 2)\n"
		"clone:use(false)\n"
		"__te4_lua_persistent_custom_program = program\n"
		"__te4_lua_persistent_custom_clone = clone\n"
		"__te4_lua_persistent_custom_fragment = fragment\n";
	static const char persistent_sampler_array_resolved[] =
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex[2];\n"
		"void main() {\n"
		"  vec2 uv = gl_TexCoord[0].xy;\n"
		"  vec4 base = texture2D(tex[0], uv);\n"
		"  vec4 mask = texture2D(tex[1], uv);\n"
		"  gl_FragColor = vec4(base.r, mask.g, base.b, 1.0);\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex[0]', 0, false)\n"
		"program:paramTexture('tex[1]', 1, false)\n"
		"program:use(true)\n"
		"__te4_lua_map_source:toScreen(38, 8, 2, 2)\n"
		"program:use(false)\n"
		"__te4_lua_sampler_array_program = program\n"
		"__te4_lua_sampler_array_fragment = fragment\n";
	static const char persistent_sampler3d_fallback[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler3D volume;\n"
		"void main() { gl_FragColor = texture3D(volume, vec3(gl_TexCoord[0].xy, 0.0)); }\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('volume', 0, true)\n"
		"program:use(true)\n"
		"__te4_lua_map_source:toScreen(40, 8, 2, 2)\n"
		"program:use(false)\n"
		"__te4_lua_sampler3d_program = program\n"
		"__te4_lua_sampler3d_fragment = fragment\n";
	static const char persistent_sampler3d_resolved[] =
		"local noise = assert(core.noise.new(3))\n"
		"local volume = assert(noise:makeTexture3D(4, 4, 4))\n"
		"volume:bind(1, true)\n"
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform sampler3D volume;\n"
		"void main() {\n"
		"  float sampleValue = texture3D(volume, vec3(0.125, 0.125, 0.125)).r;\n"
		"  gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * step(-1.0, sampleValue);\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramTexture('volume', 1, true)\n"
		"program:use(true)\n"
		"__te4_lua_map_source:toScreen(40, 8, 2, 2)\n"
		"program:use(false)\n"
		"__te4_lua_sampler3d_resolved_volume = volume\n"
		"__te4_lua_sampler3d_resolved_program = program\n"
		"__te4_lua_sampler3d_resolved_fragment = fragment\n";
	static const char persistent_sampler3d_map[] =
		"local object = core.map.newObject(28, 2, false, false, true, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, false, 1, 1, 0, 0)\n"
		"object:texture(1, __te4_lua_sampler3d_resolved_volume, true, 1, 1, 0, 0)\n"
		"object:shader(__te4_lua_sampler3d_resolved_program)\n"
		"local map = core.map.newMap(1, 1, 0, 0, 1, 1, 2, 2, 1, 0)\n"
		"map:setGrid(0, 0, {object})\n"
		"map:toScreen(42, 8, 0, true, false, nil)\n"
		"__te4_lua_sampler3d_resolved_map = map\n"
		"__te4_lua_sampler3d_resolved_object = object\n";
	static const char persistent_sampler3d_particle[] =
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_map_source, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, __te4_lua_sampler3d_resolved_program)\n"
		"p:toScreen(46, 8, true, 1)\n";
	static const char persistent_sampler3d_release[] =
		"__te4_lua_sampler3d_resolved_map = nil\n"
		"__te4_lua_sampler3d_resolved_object = nil\n"
		"__te4_lua_sampler3d_resolved_volume = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char padded_ambient_prepare[] =
		"local surface = assert(core.display.newSurface(3, 2))\n"
		"surface:erase(255, 0, 0, 255)\n"
		"local texture, fw, fh = surface:glTexture(true, true)\n"
		"assert(texture and fw == 4 and fh == 2)\n"
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform sampler2D ambient;\n"
		"void main() {\n"
		"  vec4 sampleValue = texture2D(ambient, vec2(0.875, 0.25));\n"
		"  gl_FragColor = vec4(sampleValue.rgb, 1.0);\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramTexture('ambient', 1, false)\n"
		"__te4_lua_padded_ambient_texture = texture\n"
		"__te4_lua_padded_ambient_program = program\n"
		"__te4_lua_padded_ambient_fragment = fragment\n";
	static const char padded_ambient_draw[] =
		"__te4_lua_padded_ambient_texture:bind(1, false)\n"
		"local p = core.particles.__rendererFixtureNew(\n"
		"  __te4_lua_map_source, core.particles.BLEND_NORMAL, 1, false,\n"
		"  0, 1, __te4_lua_padded_ambient_program)\n"
		"p:toScreen(132, 8, true, 1)\n";
	static const char padded_ambient_release[] =
		"__te4_lua_padded_ambient_texture = nil\n"
		"__te4_lua_padded_ambient_program = nil\n"
		"__te4_lua_padded_ambient_fragment = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char draw_local_restore_begin[] =
		"__te4_lua_persistent_custom_clone:use(true)\n"
		"__te4_lua_resolved_fbo:toScreen(44, 8, 2, 2, "
			"__te4_lua_sampler3d_program, 1, 1, 1, 1, false)\n";
	static const char draw_local_restore_finish[] =
		"__te4_lua_map_source:toScreen(44, 8, 2, 2)\n"
		"__te4_lua_persistent_custom_clone:use(false)\n";
	static const char persistent_gc_selection[] =
		"do\n"
		"  local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform vec4 tint;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint; }\n"
		"]]))\n"
		"  local program = assert(core.shader.newProgram())\n"
		"  program:attach(fragment)\n"
		"  assert(program:compile())\n"
		"  program:paramTexture('tex', 0, false)\n"
		"  program:paramNumber4('tint', 0, 0, 1, 1)\n"
		"  program:use(true)\n"
		"end\n"
		"collectgarbage('collect')\n"
		"__te4_lua_map_source:toScreen(48, 8, 2, 2)\n"
		"__te4_lua_persistent_custom_clone:use(false)\n"
		"collectgarbage('collect')\n";
	static const char custom_shader_fbo_scope[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_resolved_fbo:toScreen(0, 0, 2, 2, __te4_lua_custom_program)\n"
		"fbo:use(false)\n"
		"__te4_lua_custom_fbo = fbo\n";
	static const char unmirrored_update_fbo_fallback[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_update_surface:toScreenWithTexture("
			"__te4_lua_3d_output, 0, 0)\n"
		"fbo:use(false)\n"
		"__te4_lua_unmirrored_update_fbo_png = assert(fbo:png())\n"
		"__te4_lua_unmirrored_update_fbo = fbo\n";
	static const char custom_shader_fbo_sample[] =
		"__te4_lua_custom_fbo:toScreen(20, 8, 2, 2)\n";
	static const char custom_shader_fbo_window[] =
		"__te4_lua_resolved_fbo:toScreen(52, 8, 2, 2, "
			"__te4_lua_custom_program)\n";
	static const char custom_shader_fbo_png[] =
		"__te4_lua_custom_fbo_png = assert(__te4_lua_custom_fbo:png())\n";
	static const char texture_3d_fallback[] =
		"local object = core.map.newObject(4, 1, false, false, false, 0, 0, 1, 1, 1)\n"
		"object:texture(0, __te4_lua_map_source, true, 1, 1, 0, 0)\n"
		"local output = assert(core.map.mapObjectsToTexture(2, 2, object))\n"
		"local observed = assert(output:toSurface())\n"
		"local width, height = observed:getSize()\n"
		"assert(width == 2 and height == 2)\n"
		"__te4_lua_3d_output = output\n"
		"__te4_lua_3d_surface = observed\n"
		"__te4_lua_3d_object = object\n";
	static const char sphere_fbo_draw[] =
		"local q = assert(core.display.newQuadratic())\n"
		"local function draw(depth)\n"
		"  local fb = assert(core.display.newFBO(32, 32))\n"
		"  fb:use(true, 0, 0, 0, 1)\n"
		"  core.display.glDepthTest(depth)\n"
		"  core.display.glMatrix(true)\n"
		"  core.display.glTranslate(16, 16, 0)\n"
		"  __te4_lua_map_source:bind(0, false)\n"
		"  q:sphere(12)\n"
		"  core.display.glMatrix(false)\n"
		"  core.display.glDepthTest(false)\n"
		"  fb:use(false)\n"
		"  return fb\n"
		"end\n"
		"__sphere_good, __sphere_raw = draw(true), draw(false)\n"
		"assert(__sphere_good:png() == __sphere_raw:png(), 'color-only sphere differs from GLU')\n";
	static const char sphere_renderer_draw[] =
		"local q = assert(core.display.newQuadratic())\n"
		"__te4_lua_persistent_custom_clone:use(false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(true)\n"
		"core.display.glMatrix(true)\n"
		"core.display.glTranslate(220, 80, 0)\n"
		"core.display.glRotate(37, 0, 1, 0)\n"
		"core.display.glRotate(23, 1, 0, 0)\n"
		"core.display.glRotate(11, 0, 0, 1)\n"
		"core.display.glColor(1, 1, 1, 1)\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"q:sphere(16)\n"
		"core.display.glMatrix(false)\n"
		"core.display.glDepthTest(false)\n"
		"__te4_lua_sphere_quadratic = q\n";
	static const char sphere_raw_draw[] =
		"local q = assert(__te4_lua_sphere_quadratic)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(true)\n"
		"core.display.glMatrix(true)\n"
		"core.display.glTranslate(268, 80, 0)\n"
		"core.display.glRotate(37, 0, 1, 0)\n"
		"core.display.glRotate(23, 1, 0, 0)\n"
		"core.display.glRotate(11, 0, 0, 1)\n"
		"core.display.glColor(1, 1, 1, 1)\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"q:sphere(16)\n"
		"core.display.glMatrix(false)\n"
		"core.display.glDepthTest(false)\n";
	static const char highlight_hex_renderer_draw[] =
		"__te4_lua_persistent_custom_clone:use(false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"__te4_lua_map_source:toScreenHighlightHex(304, 64, 24, 20)\n";
	static const char highlight_hex_raw_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"__te4_lua_map_source:toScreenHighlightHex(352, 64, 24, 20)\n";
	static const char draw_quad_part_renderer_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(400, 112, 32, 32, 112.5, 64, 128, 192, 160)\n";
	static const char draw_quad_part_raw_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(448, 112, 32, 32, 112.5, 64, 128, 192, 160, false)\n";
	static const char draw_quad_part_explicit_renderer_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(500, 112, 32, 32, 112.5, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char draw_quad_part_explicit_raw_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(548, 112, 32, 32, 112.5, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char draw_quad_part_keep_current_renderer_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(400, 208, 32, 32, 112.5, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_keep_current_raw_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuadPart(448, 208, 32, 32, 112.5, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_keep_current_nonidentity_profile_miss[] =
		"core.display.drawQuadPart(500, 208, 16, 16, 90, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_keep_current_unbound_profile_miss[] =
		"core.display.drawQuadPart(524, 208, 16, 16, 90, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_keep_current_provenance_prepare[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n";
	static const char draw_quad_part_keep_current_provenance_profile_miss[] =
		"core.display.drawQuadPart(596, 112, 16, 16, 90, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_keep_current_stale_extent_profile_miss[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.drawQuadPart(620, 208, 16, 16, 90, 255, 255, 255, 255, true)\n";
	static const char draw_quad_part_explicit_stale_extent_profile_miss[] =
		"core.display.drawQuadPart(624, 112, 16, 16, 90, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char draw_quad_part_nonfinite_angle_profile_misses[] =
		"core.display.drawQuadPart(648, 112, 16, 16, -math.huge, 255, 255, 255, 255, __te4_lua_map_source)\n"
		"core.display.drawQuadPart(672, 112, 16, 16, -math.huge, 255, 255, 255, 255, false)\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.drawQuadPart(644, 208, 16, 16, -math.huge, 255, 255, 255, 255, true)\n";
	static const char draw_quad_renderer_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(400, 160, 32, 24, 48, 160, 224, 144)\n";
	static const char draw_quad_raw_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(448, 160, 32, 24, 48, 160, 224, 144, false)\n";
	static const char draw_quad_explicit_renderer_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(552, 160, 32, 24, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char draw_quad_explicit_raw_draw[] =
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(600, 160, 32, 24, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char draw_quad_keep_current_renderer_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(648, 160, 32, 24, 255, 255, 255, 255, true)\n";
	static const char draw_quad_keep_current_raw_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"core.display.glIdentity()\n"
		"core.display.glDepthTest(false)\n"
		"core.display.drawQuad(696, 160, 32, 24, 255, 255, 255, 255, true)\n";
	static const char draw_quad_keep_current_nonidentity_profile_miss[] =
		"core.display.drawQuad(744, 160, 16, 16, 255, 255, 255, 255, true)\n";
	static const char draw_quad_keep_current_unbound_profile_miss[] =
		"core.display.drawQuad(768, 160, 16, 16, 255, 255, 255, 255, true)\n";
	static const char draw_quad_keep_current_native_rebind_prepare[] =
		"local vo = core.display.newVO()\n"
		"vo:addQuad(1, 1, 1, 1,\n"
		"  {0, 0, 0, 0}, {4, 0, 1, 0},\n"
		"  {4, 4, 1, 1}, {0, 4, 0, 1})\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"vo:toScreen(-64, -64, nil, 1, 1, 1, 1)\n";
	static const char draw_quad_keep_current_native_rebind_profile_miss[] =
		"core.display.drawQuad(720, 208, 16, 16, 64, 128, 192, 255, true)\n";
	static const char draw_quad_keep_current_provenance_reset_prepare[] =
		"__te4_lua_map_source:bind(0, false)\n";
	static const char draw_quad_keep_current_provenance_reset_profile_miss[] =
		"core.display.drawQuad(744, 208, 16, 16, 64, 128, 192, 255, true)\n";
	static const char draw_quad_explicit_stale_extent_profile_miss[] =
		"core.display.drawQuad(784, 160, 16, 16, 255, 255, 255, 255, __te4_lua_map_source)\n";
	static const char vertex_object_quad_batch_renderer_draw[] =
		"local vo = core.display.newVO()\n"
		"vo:addQuad(1, 0, 0, 1,\n"
		"  {0, 0, 0, 0}, {0, 16, 0, 1},\n"
		"  {16, 16, 1, 1}, {16, 0, 1, 0})\n"
		"vo:addQuad(0, 1, 0, 0.5,\n"
		"  {20, 2, 0, 0}, {20, 18, 0, 1},\n"
		"  {36, 18, 1, 1}, {36, 2, 1, 0})\n"
		"vo:toScreen(408, 272, nil, 0.25, 0.5, 0.75, 1)\n"
		"__te4_lua_vertex_object_quad_batch = vo\n";
	static const char vertex_object_quad_batch_raw_draw[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(472, 272, nil, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_explicit_renderer_draw[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(536, 272, __te4_lua_map_source, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_explicit_raw_draw[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(600, 272, __te4_lua_map_source, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_keep_current_renderer_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(664, 272, true, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_keep_current_raw_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(728, 272, true, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_unmirrored_profile_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, __te4_lua_full_map_unmirrored_texture, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_keep_current_nonidentity_profile_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, true, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_keep_current_unbound_profile_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, true, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_keep_current_provenance_prepare[] =
		"__te4_lua_map_source:bind(0, false)\n";
	static const char vertex_object_quad_batch_keep_current_provenance_profile_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, true, 0.25, 0.5, 0.75, 1)\n";
	static const char vertex_object_quad_batch_custom_renderer_draw[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"uniform float intensity;\n"
		"uniform float fade;\n"
		"uniform float tick;\n"
		"void main(void) {\n"
		"  vec2 pos = gl_TexCoord[0].xy;\n"
		"  vec4 c = texture2D(tex, pos);\n"
		"  float v = gl_TexCoord[0].x;\n"
		"  v = min(clamp(v * 2.0, 0.0, 1.0), clamp((1.0 - v) * 2.0, 0.0, 1.0));\n"
		"  c.a *= v * v * intensity;\n"
		"  if (intensity < 1.0) c.a *= v;\n"
		"  c *= gl_Color;\n"
		"  if (fade > 0.0) c.a *= fade;\n"
		"  gl_FragColor = c;\n"
		"}\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 0, false)\n"
		"program:paramNumber(\"intensity\", 0.75)\n"
		"program:paramNumber(\"fade\", 0.5)\n"
		"program:paramNumber(\"tick\", 12)\n"
		"program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(408, 320, nil, 1, 1, 1, 1)\n"
		"__te4_lua_vo_custom_program = program\n"
		"__te4_lua_vo_custom_fragment = fragment\n";
	static const char vertex_object_quad_batch_custom_raw_draw[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(472, 320, nil, 1, 1, 1, 1)\n"
		"__te4_lua_vo_custom_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_candidate_draw[] =
		"local vo = core.display.newVO()\n"
		"vo:addQuad(1, 1, 1, 1,\n"
		"  {0, 0, 0, 0}, {0, 2, 0, 1},\n"
		"  {2, 2, 1, 1}, {2, 0, 1, 0})\n"
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_program:use(true)\n"
		"vo:toScreen(0, 0, nil, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_candidate_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_candidate = fbo\n"
		"__te4_lua_vo_custom_small = vo\n";
	static const char vertex_object_quad_batch_custom_candidate_raw_draw[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_small:toScreen(0, 0, nil, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_program:use(false)\n"
		"__te4_lua_vo_custom_candidate_raw_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_candidate_raw = fbo\n";
	static const char vertex_object_quad_batch_custom_profile_miss[] =
		"local fragment = assert(core.shader.newShader([[\n"
		"uniform sampler2D tex;\n"
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }\n"
		"]]))\n"
		"local program = assert(core.shader.newProgram())\n"
		"program:attach(fragment)\n"
		"assert(program:compile())\n"
		"program:paramTexture('tex', 1, false)\n"
		"program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, nil, 1, 1, 1, 1)\n"
		"program:use(false)\n";
	static const char vertex_object_quad_batch_custom_explicit_renderer_draw[] =
		"__te4_lua_vo_custom_program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(536, 320, __te4_lua_map_source, 1, 1, 1, 1)\n";
	static const char vertex_object_quad_batch_custom_explicit_raw_draw[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(600, 320, __te4_lua_map_source, 1, 1, 1, 1)\n"
		"__te4_lua_vo_custom_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_current_renderer_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_vo_custom_program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(408, 368, true, 1, 1, 1, 1)\n";
	static const char vertex_object_quad_batch_custom_current_raw_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(472, 368, true, 1, 1, 1, 1)\n"
		"__te4_lua_vo_custom_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_explicit_multi_renderer_draw[] =
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_full_map_multi_unit_program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(536, 368, __te4_lua_map_source, 1, 1, 1, 1)\n";
	static const char vertex_object_quad_batch_custom_explicit_multi_raw_draw[] =
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(600, 368, __te4_lua_map_source, 1, 1, 1, 1)\n"
		"__te4_lua_full_map_multi_unit_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_current_multi_renderer_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_full_map_multi_unit_program:use(true)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(664, 368, true, 1, 1, 1, 1)\n";
	static const char vertex_object_quad_batch_custom_current_multi_raw_draw[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_vertex_object_quad_batch:toScreen(728, 368, true, 1, 1, 1, 1)\n"
		"__te4_lua_full_map_multi_unit_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_ambient_provenance_prepare[] =
		"__te4_lua_map_overlay:bind(1, false)\n"
		"__te4_lua_full_map_multi_unit_program:use(true)\n";
	static const char vertex_object_quad_batch_custom_ambient_provenance_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-192, -192, __te4_lua_map_source, 1, 1, 1, 1)\n"
		"__te4_lua_full_map_multi_unit_program:use(false)\n";
	static const char vertex_object_quad_batch_custom_explicit_candidate_draw[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_program:use(true)\n"
		"__te4_lua_vo_custom_small:toScreen(0, 0, __te4_lua_map_source, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_explicit_candidate_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_explicit_candidate = fbo\n";
	static const char vertex_object_quad_batch_custom_explicit_candidate_raw_draw[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_small:toScreen(0, 0, __te4_lua_map_source, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_program:use(false)\n"
		"__te4_lua_vo_custom_explicit_candidate_raw_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_explicit_candidate_raw = fbo\n";
	static const char vertex_object_quad_batch_custom_current_candidate_draw[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_program:use(true)\n"
		"__te4_lua_vo_custom_small:toScreen(0, 0, true, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_current_candidate_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_current_candidate = fbo\n";
	static const char vertex_object_quad_batch_custom_current_candidate_raw_draw[] =
		"local fbo = assert(core.display.newFBO(2, 2))\n"
		"__te4_lua_map_source:bind(0, false)\n"
		"fbo:use(true, 0, 0, 0, 0)\n"
		"__te4_lua_vo_custom_small:toScreen(0, 0, true, 1, 1, 1, 1)\n"
		"fbo:use(false)\n"
		"__te4_lua_vo_custom_program:use(false)\n"
		"__te4_lua_vo_custom_current_candidate_raw_png = assert(fbo:png())\n"
		"__te4_lua_vo_custom_current_candidate_raw = fbo\n";
	static const char vertex_object_quad_batch_custom_current_provenance_prepare[] =
		"__te4_lua_map_source:bind(0, false)\n"
		"__te4_lua_vo_custom_program:use(true)\n";
	static const char vertex_object_quad_batch_custom_current_provenance_miss[] =
		"__te4_lua_vertex_object_quad_batch:toScreen(-128, -128, true, 1, 1, 1, 1)\n"
		"__te4_lua_vo_custom_program:use(false)\n";
	static const char vertex_object_incomplete_profile_miss[] =
		"local vo = core.display.newVO()\n"
		"vo:addPoint(0, 0, 0, 0, 1, 1, 1, 1)\n"
		"vo:toScreen(-128, -128, nil, 0.25, 0.5, 0.75, 1)\n";
	static const uint8_t expected_surface[16] = {
		255, 0, 0, 255, 0, 255, 0, 255,
		0, 0, 255, 255, 255, 255, 0, 255
	};
	static const uint8_t expected_source[16] = {
		255, 0, 0, 255, 0, 255, 0, 255,
		0, 0, 255, 255, 255, 255, 255, 255
	};
	static const uint8_t web_older_bgra[16] = {
		255, 0, 255, 255, 255, 0, 255, 255,
		255, 0, 255, 255, 255, 0, 255, 255
	};
	static const uint8_t web_newest_bgra[16] = {
		0, 0, 255, 255, 0, 255, 0, 255,
		255, 0, 0, 255, 255, 255, 255, 255
	};
	static const uint8_t expected_map_window_bottom_up[16] = {
		0, 0, 255, 255, 255, 255, 0, 255,
		255, 0, 0, 255, 0, 255, 0, 255
	};
	static const uint8_t expected_source_window_bottom_up[16] = {
		0, 0, 255, 255, 255, 255, 255, 255,
		255, 0, 0, 255, 0, 255, 0, 255
	};
	static const uint8_t expected_mouse_drag_window_bottom_up[16] = {
		0, 0, 153, 194, 153, 153, 153, 194,
		153, 0, 0, 194, 0, 153, 0, 194
	};
	static const uint8_t expected_nested_parent[32] = {
		255, 0, 0, 255, 0, 255, 0, 255,
		255, 0, 0, 255, 0, 255, 0, 255,
		0, 0, 255, 255, 255, 255, 255, 255,
		0, 0, 255, 255, 255, 255, 255, 255
	};
	static const uint8_t expected_magenta_window_bottom_up[16] = {
		255, 0, 255, 255, 255, 0, 255, 255,
		255, 0, 255, 255, 255, 0, 255, 255
	};
	static const uint8_t expected_translucent_window_bottom_up[16] = {
		0, 0, 255, 191, 128, 128, 255, 191,
		128, 0, 128, 191, 0, 128, 128, 191
	};
	static const uint8_t expected_blue_mask_window_bottom_up[16] = {
		0, 0, 255, 255, 0, 0, 255, 255,
		0, 0, 0, 255, 0, 0, 0, 255
	};
	static const uint8_t expected_full_map_callback_bottom_up[16] = {
		0, 0, 255, 255, 255, 255, 0, 255,
		255, 0, 255, 255, 0, 255, 255, 255
	};
	static const uint8_t expected_custom_callback_bottom_up[16] = {
		0, 0, 0, 255, 255, 255, 0, 255,
		255, 0, 255, 255, 0, 255, 0, 255
	};
	static const uint8_t expected_sparse_marker_bottom_up[16] = {
		0, 0, 0, 255, 0, 0, 0, 255,
		255, 0, 255, 255, 0, 0, 0, 255
	};
	static const uint8_t expected_multi_unit_bottom_up[16] = {
		0, 0, 255, 255, 255, 255, 255, 255,
		255, 0, 0, 255, 0, 0, 0, 255
	};
	static const uint8_t expected_custom_callback_top_left[16] = {
		255, 0, 255, 255, 0, 255, 0, 255,
		0, 0, 0, 255, 255, 255, 0, 255
	};
	static const uint8_t expected_particle_normal[16] = {
		128, 0, 128, 191, 128, 0, 128, 191,
		128, 0, 128, 191, 128, 0, 128, 191
	};
	static const uint8_t expected_particle_shiny[16] = {
		128, 0, 255, 255, 128, 0, 255, 255,
		128, 0, 255, 255, 128, 0, 255, 255
	};
	static const uint8_t expected_particle_additive[16] = {
		255, 0, 255, 255, 255, 0, 255, 255,
		255, 0, 255, 255, 255, 0, 255, 255
	};
	static const uint8_t expected_particle_mixed[16] = {
		255, 0, 128, 255, 255, 0, 128, 255,
		255, 0, 128, 255, 255, 0, 128, 255
	};
	static const uint8_t expected_particle_red[16] = {
		255, 0, 0, 255, 255, 0, 0, 255,
		255, 0, 0, 255, 255, 0, 0, 255
	};
	static const uint8_t expected_particle_green[16] = {
		0, 255, 0, 255, 0, 255, 0, 255,
		0, 255, 0, 255, 0, 255, 0, 255
	};
	static const uint8_t expected_opaque_black[16] = {
		0, 0, 0, 255, 0, 0, 0, 255,
		0, 0, 0, 255, 0, 0, 0, 255
	};
	SDL_Surface **surface_holder;
	void *source_identity;
	void *overlay_identity;
	void *output_identity;
	void *update_texture_identity;
	void *mouse_drag_identity = NULL;
	void *update_fbo_identity;
	void *fbo_identity;
	void *active_png_parent_identity;
	void *nested_parent_identity;
	void *nested_child_identity;
	void *unresolved_fbo_identity;
	void *unmirrored_update_fbo_identity;
	void *custom_fbo_identity;
	void *full_map_custom_fbo_identity;
	void *full_map_callback_fbo_identity;
	void *full_map_callback_poison_fbo_identity;
	void *particle_candidate_fbo_identity;
	void *particle_distortion_main_identity;
	void *particle_distortion_target_identity;
	void *post_scratch_identity;
	void *post_final_identity;
	void *vo_custom_candidate_identity;
	void *vo_custom_candidate_raw_identity;
	void *vo_custom_explicit_candidate_identity;
	void *vo_custom_explicit_candidate_raw_identity;
	void *vo_custom_current_candidate_identity;
	void *vo_custom_current_candidate_raw_identity;
	void *full_map_unmirrored_identity;
	void *custom_identity;
	void *texture_3d_identity;
	void *sampler3d_volume_identity = NULL;
	void *padded_ambient_identity = NULL;
	shader_type *persistent_clone;
	uint8_t surface_pixels[16];
	uint8_t update_fbo_pixels[16];
	uint8_t fbo_pixels[16];
	uint8_t full_map_custom_fbo_pixels[16];
	uint8_t full_map_callback_fbo_pixels[16];
	uint8_t active_png_parent_pixels[32];
	uint8_t nested_parent_pixels[32];
	uint8_t nested_child_pixels[16];
	uint8_t png_pixels[16];
	uint8_t window_png_pixels[16];
	uint8_t idle_window_png_pixels[16];
	uint8_t wait_presented_pixels[16];
	uint8_t web_renderer_scaled_pixels[64];
	uint8_t web_raw_scaled_pixels[64];
	uint8_t sphere_renderer_pixels[40u * 40u * 4u];
	uint8_t sphere_raw_pixels[40u * 40u * 4u];
	uint8_t highlight_hex_renderer_pixels[36u * 28u * 4u];
	uint8_t highlight_hex_raw_pixels[36u * 28u * 4u];
	uint8_t draw_quad_part_renderer_pixels[40u * 40u * 4u];
	uint8_t draw_quad_part_raw_pixels[40u * 40u * 4u];
	uint8_t draw_quad_part_explicit_renderer_pixels[40u * 40u * 4u];
	uint8_t draw_quad_part_explicit_raw_pixels[40u * 40u * 4u];
	uint8_t draw_quad_part_keep_current_renderer_pixels[40u * 40u * 4u];
	uint8_t draw_quad_part_keep_current_raw_pixels[40u * 40u * 4u];
	uint8_t draw_quad_renderer_pixels[40u * 32u * 4u];
	uint8_t draw_quad_raw_pixels[40u * 32u * 4u];
	uint8_t draw_quad_explicit_renderer_pixels[40u * 32u * 4u];
	uint8_t draw_quad_explicit_raw_pixels[40u * 32u * 4u];
	uint8_t draw_quad_keep_current_renderer_pixels[40u * 32u * 4u];
	uint8_t draw_quad_keep_current_raw_pixels[40u * 32u * 4u];
	uint8_t vertex_object_quad_batch_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_explicit_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_explicit_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_keep_current_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_keep_current_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_candidate_pixels[16];
	uint8_t vertex_object_quad_batch_custom_candidate_raw_pixels[16];
	uint8_t vertex_object_quad_batch_custom_explicit_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_explicit_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_current_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_current_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_explicit_multi_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_explicit_multi_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_current_multi_renderer_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_current_multi_raw_pixels[44u * 26u * 4u];
	uint8_t vertex_object_quad_batch_custom_explicit_candidate_pixels[16];
	uint8_t vertex_object_quad_batch_custom_explicit_candidate_raw_pixels[16];
	uint8_t vertex_object_quad_batch_custom_current_candidate_pixels[16];
	uint8_t vertex_object_quad_batch_custom_current_candidate_raw_pixels[16];
	void *web_frame = NULL;
	SDL_Thread *web_update_thread = NULL;
	web_frame_worker_input web_worker;
	te4_renderer_legacy_fbo_view fbo_view;
	te4_renderer_legacy_surface_view sampler3d_volume_view;
	te4_renderer_legacy_surface_view padded_ambient_view;
	te4_renderer_legacy_state_snapshot legacy_snapshot;
	te4_renderer_texture_binding keep_current_nonidentity_binding;
	te4_renderer_handle ephemeral_selection_handle = te4_renderer_null_handle();
	te4_renderer_handle tail_error_selection_handle = te4_renderer_null_handle();
	te4_renderer_handle particle_selection_handle = te4_renderer_null_handle();
	te4_renderer_handle post_selection_handle = te4_renderer_null_handle();
	te4_renderer_legacy_state_adapter *legacy_state;
	te4_renderer_texture_readback_desc fbo_readback;
	te4_renderer_window_readback_desc wait_readback;
	te4_renderer_error error;
	te4_renderer_status status;
	uint64_t surface_hash = 0;
	uint64_t fbo_hash = 0;
	uint64_t nested_parent_hash = 0;
	uint64_t png_hash = 0;
	uint64_t window_png_hash = 0;
	uint64_t idle_window_png_hash = 0;
	uint64_t wait_presented_hash = 0;
	uint64_t web_scaled_hash = 0;
	uint64_t sphere_hash = 0;
	uint64_t highlight_hex_hash = 0;
	uint64_t draw_quad_part_hash = 0;
	uint64_t draw_quad_part_explicit_hash = 0;
	uint64_t draw_quad_part_keep_current_hash = 0;
	uint64_t draw_quad_hash = 0;
	uint64_t draw_quad_explicit_hash = 0;
	uint64_t draw_quad_keep_current_hash = 0;
	uint64_t vertex_object_quad_batch_hash = 0;
	uint64_t vertex_object_quad_batch_explicit_hash = 0;
	uint64_t vertex_object_quad_batch_keep_current_hash = 0;
	uint64_t vertex_object_quad_batch_custom_hash = 0;
	uint64_t vertex_object_quad_batch_custom_candidate_hash = 0;
	uint64_t vertex_object_quad_batch_custom_explicit_hash = 0;
	uint64_t vertex_object_quad_batch_custom_current_hash = 0;
	uint64_t vertex_object_quad_batch_custom_explicit_multi_hash = 0;
	uint64_t vertex_object_quad_batch_custom_current_multi_hash = 0;
	uint64_t vertex_object_quad_batch_custom_explicit_candidate_hash = 0;
	uint64_t vertex_object_quad_batch_custom_current_candidate_hash = 0;
	size_t png_size = 0;
	uint8_t png_color_type = 0xff;
	uint32_t window_target_width = 0;
	uint32_t window_target_height = 0;
	size_t commands_before;
	int legacy_draws_before;
	int particle_selection_captured = 0;
	int post_selection_captured = 0;
	GLuint ephemeral_selection_native = 0;
	GLuint particle_selection_native = 0;
	GLuint post_selection_native = 0;

	failures = 0;
	check(state != NULL && context != NULL && fbo_companion != NULL &&
		surface_mirror != NULL,
		"Lua state, RendererContext, FBO companion, and Surface mirror are available");
	if (failures != 0) return 1;
	check(check_grid_chunk_fallback(state, context),
		"grid fallback replays only before submission and rejects partial FBO content");
	if (getenv("TE4_RENDERER_LUA_SELFTEST_MAP_KC") != NULL) {
		run_map_keep_current_selftest(state, context, window_height);
		run_noise_gl_bounds_align_selftest(state, surface_mirror);
		if (failures != 0) return 1;
		printf("renderer Lua facade selftest (map keep_current): ok\n");
		return 0;
	}
	if (!run_lua(state, supported_setup, "=renderer-lua-supported-map"))
		return 1;
	error.message[0] = '\0';
	status = te4_renderer_context_flush(context, &error);
	check(status == TE4_RENDERER_OK,
		error.message[0] ? error.message :
			"fixture setup uploads are settled before command-count assertions");
	if (failures != 0) return 1;

	if (run_lua(state, sphere_fbo_draw, "=renderer-lua-sphere-fbo")) {
		check(te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				global_userdata(state, "__sphere_good"), &fbo_view) && fbo_view.authoritative,
			"resolved FBO sphere consumes its native twin");
		check(te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				global_userdata(state, "__sphere_raw"), &fbo_view) && !fbo_view.authoritative,
			"unsupported sphere retains native GL authority");
	}

	source_identity = global_userdata(state, "__te4_lua_map_source");
	overlay_identity = global_userdata(state, "__te4_lua_map_overlay");
	output_identity = global_userdata(state, "__te4_lua_map_output");
	update_texture_identity = global_userdata(state,
		"__te4_lua_update_texture");
	surface_holder = (SDL_Surface **)global_userdata(state,
		"__te4_lua_map_surface");
	check(mirror_contains(surface_mirror, source_identity),
		"Lua Surface source owns a Renderer companion");
	check(mirror_contains(surface_mirror, overlay_identity),
		"Lua chain overlay owns a Renderer companion");
	check(mirror_contains(surface_mirror, output_identity),
		"mapObjectsToTexture return userdata immediately owns a Renderer companion");
	check(mirror_contains(surface_mirror, update_texture_identity),
		"same-call update fixture starts with a Renderer Texture companion");
	check(surface_holder && *surface_holder &&
		read_surface_rgba(*surface_holder, surface_pixels),
		"Texture:toSurface returns an owning 2x2 SDL Surface through Lua");
	if (surface_holder && *surface_holder &&
		read_surface_rgba(*surface_holder, surface_pixels)) {
		check(memcmp(surface_pixels, expected_surface,
			sizeof(surface_pixels)) == 0,
			"Lua map chain preserves order, alpha, colors, and top-left orientation");
		surface_hash = hash_rgba(surface_pixels, sizeof(surface_pixels));
	}

	if (run_lua(state, mouse_drag_prepare,
		"=renderer-lua-mouse-drag-prepare")) {
		error.message[0] = '\0';
		status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"mouse-drag setup upload is settled before draw assertions");
		mouse_drag_identity = global_table_userdata_at(state,
			"__te4_lua_mouse_drag_weak", 1);
		check(mouse_drag_identity != NULL,
			"setMouseDrag registry reference retains the Texture userdata across forced GC");
		check(mirror_contains(surface_mirror, mouse_drag_identity),
			"retained mouse-drag Texture owns its Renderer companion");
		mousex = 145;
		mousey = 9;
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		call_draw(0);
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"frame-tail mouse-drag overlay submits one Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"resolved mouse-drag overlay executes one aggregate draw without a native window duplicate");
		check_window_pattern(window_height, 144, 8,
			expected_mouse_drag_window_bottom_up,
			"mouse-drag overlay preserves centered geometry, allocation UVs, color orientation, and alpha 0.6");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		if (run_lua(state, mouse_drag_release,
			"=renderer-lua-mouse-drag-release")) {
			check(global_table_userdata_at(state,
				"__te4_lua_mouse_drag_weak", 1) == NULL,
				"clearing mouse drag releases the final Texture userdata reference");
			check(!mirror_contains(surface_mirror, mouse_drag_identity),
				"mouse-drag Texture GC removes its Renderer companion");
			check(te4_renderer_context_debug_executed_command_count(context) ==
				commands_before,
				"clearing mouse drag and collecting its companion emits no GPU command");
		}
	}

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, immediate_sample, "=renderer-lua-immediate-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"Lua Texture:toScreen resolves to one Renderer backend draw");
		check(nb_draws == legacy_draws_before + 1,
			"resolved Texture:toScreen executes one aggregate GL draw without a duplicate fallback draw");
		check_window_pattern(window_height, 8, 8,
			expected_map_window_bottom_up,
			"Lua Texture:toScreen immediately samples the map result with top-left orientation");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_callback_batches,
		"=renderer-lua-full-map-callback-batches")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 6u,
			"full Map orders two fixture uploads before four draws separated by display and z callback barriers");
		check(nb_draws == legacy_draws_before + 4,
			"full Map callback fixture executes four aggregate draws without native duplicates");
		check_window_pattern(window_height, 56, 8,
			expected_full_map_callback_bottom_up,
			"full Map preserves initial scroll, batch, display callback, z callback, and next-layer order");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, same_call_update_sample,
		"=renderer-lua-same-call-update-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"Surface:toScreenWithTexture executes one upload then one Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"same-call window draw skips its duplicate native fallback");
		check_window_pattern(window_height, 32, 8,
			expected_source_window_bottom_up,
			"same-call upload is visible to the immediately following draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, same_call_update_fbo_scope,
		"=renderer-lua-same-call-update-fbo-scope")) {
		update_fbo_identity = global_userdata(state,
			"__te4_lua_update_fbo");
		check(nb_draws == legacy_draws_before + 2,
			"same-call FBO producer retains one Renderer draw and one native twin");
		check(te4_renderer_context_debug_executed_command_count(context) >=
			commands_before + 6u,
			"active-target upload is ordered through STORE/upload/LOAD before draw");
		memset(update_fbo_pixels, 0xa5, sizeof(update_fbo_pixels));
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			update_fbo_identity, 2, 2, update_fbo_pixels,
			sizeof(update_fbo_pixels), &error),
			error.message[0] ? error.message :
				"same-call update producer promotes its FBO companion");
		check(memcmp(update_fbo_pixels, expected_surface,
			sizeof(update_fbo_pixels)) == 0,
			"candidate FBO observes the second same-call upload before draw");
	}

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	if (run_lua(state, resolved_fbo_scope,
		"=renderer-lua-resolved-fbo-scope")) {
		fbo_identity = global_userdata(state, "__te4_lua_resolved_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(fbo_identity != NULL &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				fbo_identity, &fbo_view) && fbo_view.authoritative,
			"Lua FBO:use scope promotes a fully mirrored default Texture producer");
		check(te4_renderer_context_debug_executed_command_count(context) >
			commands_before,
			"Lua FBO:use executes its resolved companion pass before returning");
		memset(&fbo_readback, 0, sizeof(fbo_readback));
		memset(fbo_pixels, 0xa5, sizeof(fbo_pixels));
		fbo_readback.texture = fbo_view.color.view.texture;
		fbo_readback.region.width = 2;
		fbo_readback.region.height = 2;
		fbo_readback.region.depth = 1;
		fbo_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		fbo_readback.row_pitch = 2u * 4u;
		fbo_readback.slice_pitch = sizeof(fbo_pixels);
		fbo_readback.pixels = fbo_pixels;
		fbo_readback.byte_count = sizeof(fbo_pixels);
		error.message[0] = '\0';
		status = fbo_view.authoritative ?
			te4_renderer_context_readback_texture(context, &fbo_readback,
				&error) : TE4_RENDERER_INVALID_STATE;
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"resolved Lua FBO companion readback succeeds");
		if (status == TE4_RENDERER_OK) {
			if (memcmp(fbo_pixels, expected_source,
				sizeof(fbo_pixels)) != 0) {
				size_t index;

				fprintf(stderr, "RENDERER LUA SELFTEST FBO PIXELS:");
				for (index = 0; index < sizeof(fbo_pixels); ++index)
					fprintf(stderr, " %u", (unsigned)fbo_pixels[index]);
				fprintf(stderr, "\n");
				check(0,
					"resolved Lua FBO preserves colors and top-left orientation");
			}
			fbo_hash = hash_rgba(fbo_pixels, sizeof(fbo_pixels));
		}
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, resolved_fbo_png,
		"=renderer-lua-resolved-fbo-png")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"authoritative FBO:png executes one Renderer readback command");
		check(nb_draws == legacy_draws_before,
			"authoritative FBO:png performs no native draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		check(read_global_png_rgba(state, "__te4_lua_resolved_fbo_png",
			png_pixels, &png_size, &png_color_type),
			"authoritative FBO:png returns a decodable 2x2 PNG string");
		check(png_size > 26u && png_color_type == 2u,
			"authoritative FBO PNG preserves the legacy RGB-without-alpha ABI");
		check(memcmp(png_pixels, expected_source,
			sizeof(png_pixels)) == 0,
			"authoritative FBO PNG preserves exact top-left RGB orientation");
		png_hash = hash_rgba(png_pixels, sizeof(png_pixels));
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, active_parent_fbo_png,
		"=renderer-lua-active-parent-fbo-png")) {
		active_png_parent_identity = global_userdata(state,
			"__te4_lua_active_png_parent_fbo");
		check(te4_renderer_context_debug_executed_command_count(context) >
			commands_before + 2u,
			"FBO:png inside a candidate parent executes a readback barrier between two draws");
		check(nb_draws == legacy_draws_before + 4,
			"active-parent PNG fixture retains one native twin per Renderer draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_active_parent_fbo_png", png_pixels, &png_size,
			&png_color_type) && png_size > 26u && png_color_type == 2u,
			"active-parent FBO:png returns a decodable legacy RGB PNG");
		check(memcmp(png_pixels, expected_source,
			sizeof(png_pixels)) == 0,
			"active-parent FBO:png preserves exact source orientation");
		memset(active_png_parent_pixels, 0xa5,
			sizeof(active_png_parent_pixels));
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			active_png_parent_identity, 4, 2, active_png_parent_pixels,
			sizeof(active_png_parent_pixels), &error),
			error.message[0] ? error.message :
				"candidate parent remains authoritative across FBO PNG readback");
		check(memcmp(active_png_parent_pixels, expected_nested_parent,
			sizeof(active_png_parent_pixels)) == 0,
			"FBO PNG observation resumes the parent pass with LOAD");
		check(te4_renderer_context_is_frame_active(context),
			"active-parent FBO:png preserves the active logical frame");
	}

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, resolved_fbo_sample,
		"=renderer-lua-resolved-fbo-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"authoritative FBO:toScreen resolves to one Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"top-level authoritative FBO:toScreen executes one aggregate GL draw without a duplicate fallback draw");
		check_window_pattern(window_height, 12, 8,
			expected_source_window_bottom_up,
			"resolved FBO:toScreen preserves the legacy top-left orientation");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, window_png,
		"=renderer-lua-window-png")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"window screenshot executes one Renderer readback command");
		check(nb_draws == legacy_draws_before,
			"window screenshot performs no native or Renderer draw");
		memset(window_png_pixels, 0xa5, sizeof(window_png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state, "__te4_lua_window_png",
			window_png_pixels, &png_size, &png_color_type),
			"window screenshot returns a decodable 2x2 PNG string");
		check(png_size > 26u && png_color_type == 2u,
			"window screenshot preserves the legacy RGB-without-alpha ABI");
		check(memcmp(window_png_pixels, expected_source,
			sizeof(window_png_pixels)) == 0,
			"window screenshot preserves exact top-left subregion orientation");
		check(te4_renderer_context_is_frame_active(context),
			"window screenshot preserves the active logical frame");
		window_png_hash = hash_rgba(window_png_pixels,
			sizeof(window_png_pixels));
	}
	legacy_state = renderer_legacy_state();
	error.message[0] = '\0';
	status = te4_renderer_context_window_target_extent(context,
		&window_target_width, &window_target_height, &error);
	check(status == TE4_RENDERER_OK && legacy_state != NULL &&
		te4_renderer_legacy_state_mark_target_legacy_only(legacy_state,
			window_target_width, window_target_height,
			(float)window_target_width, (float)window_target_height) ==
			TE4_RENDERER_OK,
		error.message[0] ? error.message :
			"window screenshot fallback fixture marks the target legacy-only");
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (failures == 0 && run_lua(state, native_window_png,
		"=renderer-lua-native-window-png")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"legacy-only window screenshot falls back before any Renderer command");
		check(nb_draws == legacy_draws_before,
			"native window screenshot fallback performs no draw");
		memset(window_png_pixels, 0xa5, sizeof(window_png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_native_window_png", window_png_pixels, &png_size,
			&png_color_type) && png_size > 26u && png_color_type == 2u,
			"native window fallback returns a decodable legacy RGB PNG");
		check(memcmp(window_png_pixels, expected_source,
			sizeof(window_png_pixels)) == 0,
			"native window fallback matches the resolved screenshot exactly");
	}
	if (legacy_state && window_target_width != 0 &&
		window_target_height != 0)
		check(te4_renderer_legacy_state_set_target(legacy_state,
			te4_renderer_null_handle(), window_target_width,
			window_target_height, (float)window_target_width,
			(float)window_target_height) == TE4_RENDERER_OK,
			"window screenshot fallback fixture restores the resolved target");
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, blended_fbo_sample,
		"=renderer-lua-blended-fbo-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"allowblend FBO:toScreen resolves to one Normal-blend Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"top-level blended FBO:toScreen also avoids a duplicate fallback draw");
		check_window_pattern(window_height, 24, 8,
			expected_source_window_bottom_up,
			"Normal-blend FBO sampling preserves orientation and opaque colors");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, translucent_blended_fbo_sample,
		"=renderer-lua-translucent-blended-fbo-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"private-white background and translucent FBO sample resolve to two ordered Renderer draws");
		check(nb_draws == legacy_draws_before + 2,
			"translucent fixture executes both aggregate draws without native window duplicates");
		check_window_pattern(window_height, 28, 8,
			expected_translucent_window_bottom_up,
			"Normal-blend FBO sampling preserves exact translucent RGBA pixels");
	}

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, nested_fbo_scopes,
		"=renderer-lua-nested-fbo-scopes")) {
		nested_parent_identity = global_userdata(state,
			"__te4_lua_nested_parent_fbo");
		nested_child_identity = global_userdata(state,
			"__te4_lua_nested_child_fbo");
		check(te4_renderer_context_debug_executed_command_count(context) >=
			commands_before + 3u,
			"three authoritative FBO samples execute inside nested target scopes");
		check(nb_draws == legacy_draws_before + 6,
			"nested candidate targets execute one Renderer backend draw and one fallback twin per sample");
		memset(nested_parent_pixels, 0xa5,
			sizeof(nested_parent_pixels));
		memset(nested_child_pixels, 0xa5,
			sizeof(nested_child_pixels));
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			nested_parent_identity, 4, 2, nested_parent_pixels,
			sizeof(nested_parent_pixels), &error),
			error.message[0] ? error.message :
				"nested parent FBO becomes authoritative");
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			nested_child_identity, 2, 2, nested_child_pixels,
			sizeof(nested_child_pixels), &error),
			error.message[0] ? error.message :
				"nested child FBO becomes authoritative");
		check(memcmp(nested_parent_pixels, expected_nested_parent,
			sizeof(nested_parent_pixels)) == 0,
			"parent target resumes without clear and receives both FBO samples");
		check(memcmp(nested_child_pixels, expected_source,
			sizeof(nested_child_pixels)) == 0,
			"child target preserves FBO sampling direction before parent restore");
		nested_parent_hash = hash_rgba(nested_parent_pixels,
			sizeof(nested_parent_pixels));
	}

	legacy_draws_before = nb_draws;
	if (run_lua(state, unresolved_fbo_scope,
		"=renderer-lua-unresolved-fbo-scope")) {
		unresolved_fbo_identity = global_userdata(state,
			"__te4_lua_unresolved_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(unresolved_fbo_identity != NULL &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				unresolved_fbo_identity, &fbo_view),
			"unresolved Lua FBO retains its registered companion");
		check(!fbo_view.authoritative,
			"an unmatched native producer cannot promote partial companion pixels");
		check(nb_draws == legacy_draws_before + 1,
			"unresolved FBO producer executes exactly one native draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, unresolved_fbo_png,
		"=renderer-lua-unresolved-fbo-png")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"non-authoritative FBO:png remains a zero-Renderer-command fallback");
		check(nb_draws == legacy_draws_before,
			"native FBO:png readback does not issue a draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		check(read_global_png_rgba(state,
			"__te4_lua_unresolved_fbo_png", png_pixels, &png_size,
			&png_color_type) && png_color_type == 2u,
			"non-authoritative FBO fallback returns a legacy RGB PNG");
		check(memcmp(png_pixels, expected_magenta_window_bottom_up,
			sizeof(png_pixels)) == 0,
			"non-authoritative FBO PNG fallback preserves raw pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, unresolved_fbo_sample,
		"=renderer-lua-unresolved-fbo-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"non-authoritative FBO:toScreen remains an all-native fallback");
		check(nb_draws == legacy_draws_before + 1,
			"non-authoritative FBO:toScreen executes its native draw");
		check_window_pattern(window_height, 16, 8,
			expected_magenta_window_bottom_up,
			"non-authoritative FBO fallback preserves its raw pixels");
	}

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_custom_shader_sample,
		"=renderer-lua-persistent-custom-shader")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"persistent fragment-only Lua Shader submits one custom Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"persistent custom Shader draw executes once without a native duplicate");
		check_window_pattern(window_height, 36, 8,
			expected_blue_mask_window_bottom_up,
			"persistent clone uses its logical current values and ignores reset outside draw-local use");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_sampler_array_resolved,
		"=renderer-lua-persistent-sampler-array-resolved")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"legacy sampler-array elements submit one custom Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"legacy sampler-array draw executes once without a native duplicate");
		check_window_pattern(window_height, 38, 8,
			expected_multi_unit_bottom_up,
			"paramTexture element names preserve distinct logical units through the OpenGL array upload");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_sampler3d_fallback,
		"=renderer-lua-persistent-sampler3d-fallback")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"persistent sampler3D falls back before any Renderer draw command");
		check(nb_draws == legacy_draws_before + 1,
			"persistent sampler3D retains exactly one native fallback draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_sampler3d_resolved,
		"=renderer-lua-persistent-sampler3d-resolved")) {
		sampler3d_volume_identity = global_userdata(state,
			"__te4_lua_sampler3d_resolved_volume");
		memset(&sampler3d_volume_view, 0,
			sizeof(sampler3d_volume_view));
		check(sampler3d_volume_identity &&
			te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
				sampler3d_volume_identity, &sampler3d_volume_view) &&
			sampler3d_volume_view.dimension == TE4_RENDERER_TEXTURE_3D &&
			sampler3d_volume_view.allocation_width == 4 &&
			sampler3d_volume_view.allocation_height == 4 &&
			sampler3d_volume_view.allocation_depth == 4,
			"makeTexture3D publishes a 4x4x4 opaque companion keyed by the existing userdata");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"resolved sampler3D path executes its staged volume upload before one custom draw");
		check(nb_draws == legacy_draws_before + 1,
			"resolved sampler3D path produces one Renderer aggregate draw without a native duplicate");
		check_window_pattern(window_height, 40, 8,
			expected_source_window_bottom_up,
			"resolved 2D plus 3D sampler payload preserves the exact legacy source pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_sampler3d_map,
		"=renderer-lua-persistent-sampler3d-map")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"MapObject with resolved 2D and 3D units submits one custom Renderer batch");
		check(nb_draws == legacy_draws_before + 1,
			"resolved sampler3D MapObject produces one aggregate draw without a native duplicate");
		check_window_pattern(window_height, 42, 8,
			expected_source_window_bottom_up,
			"Map custom Shader samples the legacy volume companion and exact 2D tile source");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_sampler3d_particle,
		"=renderer-lua-persistent-sampler3d-particle")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"Particle inherits one payload-used resolved sampler3D ambient unit");
		check(nb_draws == legacy_draws_before + 1,
			"resolved mixed-resource Particle produces one aggregate draw without a native duplicate");
		check_window_pattern(window_height, 46, 8,
			expected_source_window_bottom_up,
			"Particle custom Shader samples the ambient volume and exact primary 2D source");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	if (run_lua(state, persistent_sampler3d_release,
		"=renderer-lua-persistent-sampler3d-release")) {
		check(sampler3d_volume_identity &&
			!mirror_contains(surface_mirror, sampler3d_volume_identity),
			"collecting the last Lua volume reference releases its opaque companion");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"volume GC changes ownership without injecting a draw command");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, padded_ambient_prepare,
		"=renderer-lua-padded-ambient-prepare")) {
		error.message[0] = '\0';
		status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"padded ambient Texture upload is settled before draw assertions");
		padded_ambient_identity = global_userdata(state,
			"__te4_lua_padded_ambient_texture");
		memset(&padded_ambient_view, 0, sizeof(padded_ambient_view));
		check(padded_ambient_identity &&
			te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
				padded_ambient_identity, &padded_ambient_view) &&
			padded_ambient_view.dimension == TE4_RENDERER_TEXTURE_2D &&
			padded_ambient_view.content_width == 3 &&
			padded_ambient_view.content_height == 2 &&
			padded_ambient_view.allocation_width == 4 &&
			padded_ambient_view.allocation_height == 2 &&
			padded_ambient_view.view.uv_scale[0] == 0.75f &&
			padded_ambient_view.view.uv_scale[1] == 1.0f,
			"POT-padded Lua Texture keeps its 3x2 content view over a 4x2 allocation");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"padded ambient setup submits exactly one immutable Texture upload");
		check(nb_draws == legacy_draws_before,
			"padded ambient setup compiles without issuing a draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, padded_ambient_draw,
		"=renderer-lua-padded-ambient-draw")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"Particle consumes the explicit padded allocation binding in one Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"padded ambient Particle executes one aggregate draw without a native duplicate");
		check_window_pattern(window_height, 132, 8,
			expected_opaque_black,
			"fixed sampling of the zero-filled allocation padding produces opaque black");
		check(te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
				padded_ambient_identity, &padded_ambient_view) &&
			padded_ambient_view.view.uv_scale[0] == 0.75f &&
			padded_ambient_view.view.uv_scale[1] == 1.0f,
			"explicit Texture:bind leaves the high-level content view unchanged");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.texture_units[1].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
			te4_renderer_handle_equal(
				legacy_snapshot.texture_units[1].binding.view.texture,
				padded_ambient_view.view.texture) &&
			legacy_snapshot.texture_units[1].binding.view.uv_scale[0] == 1.0f &&
			legacy_snapshot.texture_units[1].binding.view.uv_scale[1] == 1.0f &&
			legacy_snapshot.texture_units[1].binding.view.uv_bias[0] == 0.0f &&
			legacy_snapshot.texture_units[1].binding.view.uv_bias[1] == 0.0f,
			"Texture:bind exposes the exact allocation as an identity logical binding");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	if (run_lua(state, padded_ambient_release,
		"=renderer-lua-padded-ambient-release")) {
		check(padded_ambient_identity &&
			!mirror_contains(surface_mirror, padded_ambient_identity),
			"collecting the padded Texture releases its mirror record");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.texture_units[1].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND,
			"padded Texture GC clears its allocation binding from logical unit one");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"padded Texture GC changes ownership without injecting a command");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, draw_local_restore_begin,
		"=renderer-lua-draw-local-restore-begin")) {
		persistent_clone = (shader_type *)global_userdata(state,
			"__te4_lua_persistent_custom_clone");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"native-only FBO draw-local scope submits no partial Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"native-only FBO draw-local scope executes exactly one fallback draw");
		check(persistent_clone && gl_c_shader == persistent_clone->shader,
			"ending draw-local Shader restores the different manual native program");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(legacy_snapshot.shader.program),
			"ending draw-local Shader restores the manual opaque logical selection");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, draw_local_restore_finish,
		"=renderer-lua-draw-local-restore-finish")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"restored manual selection drives the following Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"restored manual selection produces one aggregate draw without duplication");
		check_window_pattern(window_height, 44, 8,
			expected_blue_mask_window_bottom_up,
			"restored manual selection preserves the clone current payload");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, persistent_gc_selection,
		"=renderer-lua-persistent-selection-gc")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"manual Shader selection survives collection of all caller-owned Lua references");
		check(nb_draws == legacy_draws_before + 1,
			"GC-retained manual Shader executes once without native duplication");
		check_window_pattern(window_height, 48, 8,
			expected_blue_mask_window_bottom_up,
			"GC-retained manual Shader preserves native and logical program lifetime");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, custom_shader_map_renderer,
		"=renderer-lua-custom-shader-map-renderer")) {
		custom_identity = global_userdata(state, "__te4_lua_custom_output");
		check(mirror_contains(surface_mirror, custom_identity),
			"single-texture custom Shader map output adopts its Renderer Texture");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 5u,
			"custom Shader map helper executes pass, draw, readback, and facade observation once");
		check(nb_draws == legacy_draws_before + 1,
			"custom Shader map helper executes one aggregate backend draw without native duplication");
		surface_holder = (SDL_Surface **)global_userdata(state,
			"__te4_lua_custom_surface");
		check(surface_holder && *surface_holder &&
			read_surface_rgba(*surface_holder, surface_pixels) &&
			memcmp(surface_pixels, expected_source,
				sizeof(surface_pixels)) == 0,
			"custom Shader map output preserves exact top-left asymmetric pixels");
	}
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_fixture_setup,
		"=renderer-lua-particle-fixture-setup")) {
		error.message[0] = '\0';
		status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Particle fixture Texture uploads are settled");
		check(nb_draws == legacy_draws_before + 5,
			"Particle blend setup draws five native background quads");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_four_blends,
		"=renderer-lua-particle-four-blends")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 4u,
			"four Particle blend modes submit four immutable Renderer draws");
		check(nb_draws == legacy_draws_before + 4,
			"resolved window Particles execute once per blend without native duplicates");
		check_window_pattern(window_height, 112, 8,
			expected_particle_normal,
			"Particle normal blend preserves the legacy factors");
		check_window_pattern(window_height, 112, 12,
			expected_particle_shiny,
			"Particle shiny blend preserves the legacy factors");
		check_window_pattern(window_height, 112, 16,
			expected_particle_additive,
			"Particle additive blend preserves the legacy factors");
		check_window_pattern(window_height, 112, 20,
			expected_particle_mixed,
			"Particle mixed blend preserves the legacy factors");
	}
	if (run_lua(state, particle_custom_scope_begin,
		"=renderer-lua-particle-custom-scope-begin")) {
		particle_selection_native = gl_c_shader;
		if (legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK) {
			particle_selection_handle = legacy_snapshot.shader.program;
			particle_selection_captured = 1;
		}
		check(persistent_clone &&
			particle_selection_native == persistent_clone->shader &&
			particle_selection_captured &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(particle_selection_handle),
			"Particle fixture establishes an exact caller Shader selection");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_custom_scope_draw,
		"=renderer-lua-particle-custom-scope-draw")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"draw-local custom Particle submits one Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"draw-local custom Particle has no native window duplicate");
		check(gl_c_shader == particle_selection_native,
			"Particle draw-local scope restores the manual native program");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_handle_equal(legacy_snapshot.shader.program,
				particle_selection_handle),
			"Particle draw-local scope restores the manual opaque selection");
		check_window_pattern(window_height, 116, 24,
			expected_source_window_bottom_up,
			"custom Particle scope preserves its source pixels");
	}
	(void)run_lua(state, particle_custom_scope_finish,
		"=renderer-lua-particle-custom-scope-finish");
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_candidate_fbo_multi_chunk,
		"=renderer-lua-particle-candidate-fbo-multi-chunk")) {
		particle_candidate_fbo_identity = global_userdata(state,
			"__te4_lua_particle_candidate_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(particle_candidate_fbo_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				particle_candidate_fbo_identity, &fbo_view) &&
			fbo_view.authoritative,
			"a fully paired multi-chunk Particle promotes the whole candidate FBO");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 6u,
			"candidate-FBO Particle executes aggregate draw flush, LOAD close, and authoritative readback");
		check(nb_draws == legacy_draws_before + 3,
			"one aggregate Particle draw is paired with two historical native chunks");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_particle_candidate_png", png_pixels, &png_size,
			&png_color_type) && png_size > 26u && png_color_type == 2u,
			"authoritative multi-chunk Particle returns the legacy RGB PNG facade");
		check(memcmp(png_pixels, expected_particle_red,
			sizeof(png_pixels)) == 0,
			"candidate-FBO Renderer authority preserves the complete Particle pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_candidate_fbo_unsupported,
		"=renderer-lua-particle-candidate-fbo-unsupported")) {
		particle_candidate_fbo_identity = global_userdata(state,
			"__te4_lua_particle_unsupported_candidate_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(particle_candidate_fbo_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				particle_candidate_fbo_identity, &fbo_view) &&
			!fbo_view.authoritative,
			"an unsupported Particle cannot promote a candidate FBO");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"unsupported candidate-FBO Particle leaves only discarded Begin/End commands");
		check(nb_draws == legacy_draws_before + 1,
			"unsupported candidate-FBO Particle executes one complete native fallback draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_particle_unsupported_candidate_png", png_pixels,
			&png_size, &png_color_type) && png_size > 26u &&
			png_color_type == 2u,
			"unsupported candidate-FBO Particle preserves the legacy RGB PNG facade");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_main_fbo_unused_sampler,
		"=renderer-lua-particle-main-fbo-unused-sampler")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"a default Particle ignores the deferred main FBO and submits one Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"an unused main-FBO sampler does not create a native duplicate");
		check_window_pattern(window_height, 120, 8,
			expected_particle_red,
			"an unused main FBO preserves the unit-zero Particle texture");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_main_fbo_non_authoritative_fallback,
		"=renderer-lua-particle-main-fbo-non-authoritative")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"a required non-authoritative main FBO falls back before any Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"a required non-authoritative main FBO executes one complete native draw");
		check_window_pattern(window_height, 120, 16,
			expected_particle_red,
			"main-FBO preflight fallback preserves the historical Particle output");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_main_fbo_distortion_setup,
		"=renderer-lua-particle-main-fbo-distortion-setup")) {
		particle_distortion_main_identity = global_userdata(state,
			"__te4_lua_particle_distortion_main");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(particle_distortion_main_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				particle_distortion_main_identity, &fbo_view) &&
			fbo_view.authoritative,
			"distortion setup produces an authoritative main-FBO attachment");
		if (te4_renderer_context_debug_executed_command_count(context) !=
			commands_before + 5u || nb_draws != legacy_draws_before + 2)
			fprintf(stderr,
				"RENDERER LUA SELFTEST R14 SETUP: commands=%zu draws=%d\n",
				te4_renderer_context_debug_executed_command_count(context) -
					commands_before,
				nb_draws - legacy_draws_before);
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 5u,
			"distortion setup records one candidate pass, source draw, and scope barriers");
		check(nb_draws == legacy_draws_before + 2,
			"distortion setup keeps one native twin beside its Renderer source draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_main_fbo_distortion_delayed,
		"=renderer-lua-particle-main-fbo-distortion-delayed")) {
		particle_distortion_target_identity = global_userdata(state,
			"__te4_lua_particle_distortion_target");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(particle_distortion_target_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				particle_distortion_target_identity, &fbo_view) &&
			fbo_view.authoritative,
			"two delayed distortion Particles promote their candidate target");
		if (te4_renderer_context_debug_executed_command_count(context) !=
			commands_before + 14u || nb_draws != legacy_draws_before + 5)
			fprintf(stderr,
				"RENDERER LUA SELFTEST R14 DRAW: commands=%zu draws=%d\n",
				te4_renderer_context_debug_executed_command_count(context) -
					commands_before,
				nb_draws - legacy_draws_before);
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 14u,
			"first distortion draw materializes one alias pass and the second reuses its generation cache");
		check(nb_draws == legacy_draws_before + 5,
			"distortion executes one alias draw, two Renderer Particles, and two native twins");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_particle_distortion_png", png_pixels, &png_size,
			&png_color_type) && png_size > 26u && png_color_type == 2u,
			"authoritative distortion target returns the legacy RGB PNG facade");
		if (memcmp(png_pixels, expected_source, sizeof(png_pixels)) != 0) {
			size_t index;
			fprintf(stderr, "RENDERER LUA SELFTEST R14 PIXELS:");
			for (index = 0; index < sizeof(png_pixels); ++index)
				fprintf(stderr, " %u", (unsigned)png_pixels[index]);
			fprintf(stderr, "\n");
		}
		check(memcmp(png_pixels, expected_source, sizeof(png_pixels)) == 0,
			"main-FBO distortion preserves exact top-left fragment-coordinate sampling");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_delayed_lifo_lifetime,
		"=renderer-lua-particle-delayed-lifo-lifetime")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"two delayed Particle nodes submit two Renderer draws when consumed");
		check(nb_draws == legacy_draws_before + 2,
			"delayed Particle draws have no native window duplicates");
		check_window_pattern(window_height, 124, 8,
			expected_particle_red,
			"delayed Particle queue retains its historical LIFO order");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_sub_lifetime,
		"=renderer-lua-particle-sub-lifetime")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"parent and retained sub-Particle submit in producer order");
		check(nb_draws == legacy_draws_before + 2,
			"parent/sub Particle pair executes two aggregate draws");
		check_window_pattern(window_height, 120, 12,
			expected_particle_red,
			"retained sub-Particle draws after its parent and survives interim GC");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, particle_owned_resources_lifetime,
		"=renderer-lua-particle-owned-resources-lifetime")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"Particle-owned texture upload and draw execute two Renderer commands");
		check(nb_draws == legacy_draws_before + 1,
			"Particle-owned resources execute one aggregate draw without a native duplicate");
		check_window_pattern(window_height, 128, 8,
			expected_particle_green,
			"Particle retains its texture and Shader until the emitter is destroyed");
	}
	if (run_lua(state, post_scope_renderer_chain_select,
		"=renderer-lua-post-scope-renderer-chain-select")) {
		post_selection_native = gl_c_shader;
		if (legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK) {
			post_selection_handle = legacy_snapshot.shader.program;
			post_selection_captured = 1;
		}
		check(persistent_clone &&
			post_selection_native == persistent_clone->shader &&
			post_selection_captured &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(post_selection_handle),
			"post fixture establishes an exact caller Shader selection");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, post_scope_renderer_chain_draw,
		"=renderer-lua-post-scope-renderer-chain-draw")) {
		post_scratch_identity = global_userdata(state,
			"__te4_lua_post_scratch");
		post_final_identity = global_userdata(state, "__te4_lua_post_final");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(post_final_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				post_final_identity, &fbo_view) && fbo_view.authoritative,
			"resolved post chain promotes its complete final companion");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(post_scratch_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				post_scratch_identity, &fbo_view) && fbo_view.authoritative,
			"resolved post chain promotes the completed scratch destination");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 13u,
			"two-pass post chain executes explicit nested passes, final restart, scope close, and readback");
		check(nb_draws == legacy_draws_before + 4,
			"two-pass post chain pairs two Renderer draws with two native shadow twins");
		check(gl_c_shader == post_selection_native,
			"each post Shader scope restores the caller native program");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_handle_equal(legacy_snapshot.shader.program,
				post_selection_handle),
			"post chain restores the exact caller opaque Shader selection");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		check(read_global_png_rgba(state, "__te4_lua_post_renderer_png",
			png_pixels, &png_size, &png_color_type) &&
			png_color_type == 2u &&
			memcmp(png_pixels, expected_source, sizeof(png_pixels)) == 0,
			"Renderer post ping-pong preserves exact pass-through pixels and RGB facade");
	}
	(void)run_lua(state, post_scope_renderer_chain_finish,
		"=renderer-lua-post-scope-renderer-chain-finish");
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_custom_chain,
		"=renderer-lua-full-map-custom-chain")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"full Map parent and child Shader replacements submit two exact batches");
		check(nb_draws == legacy_draws_before + 2,
			"custom Map chain skips both duplicate native window draws");
		check_window_pattern(window_height, 64, 8,
			expected_map_window_bottom_up,
			"full Map custom parent/child scopes preserve chain pixels and order");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_custom_fbo,
		"=renderer-lua-full-map-custom-fbo")) {
		full_map_custom_fbo_identity = global_userdata(state,
			"__te4_lua_full_map_custom_fbo");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 8u,
			"custom full Map FBO scope preserves prefix-safe pass boundaries around two batches");
		check(nb_draws == legacy_draws_before + 4,
			"custom full Map FBO keeps one native twin for each mirrored batch");
		memset(full_map_custom_fbo_pixels, 0xa5,
			sizeof(full_map_custom_fbo_pixels));
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			full_map_custom_fbo_identity, 2, 2,
			full_map_custom_fbo_pixels,
			sizeof(full_map_custom_fbo_pixels), &error),
			error.message[0] ? error.message :
				"custom full Map promotes its candidate FBO companion");
		check(memcmp(full_map_custom_fbo_pixels, expected_surface,
			sizeof(full_map_custom_fbo_pixels)) == 0,
			"custom full Map FBO preserves chain order and top-left pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_custom_motion,
		"=renderer-lua-full-map-custom-motion")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 4u,
			"one motion-blur step plus the final custom chain produce four ordered Map batches");
		check(nb_draws == legacy_draws_before + 4,
			"motion-blur custom batches execute without native window duplicates");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_default_shader_current_only,
		"=renderer-lua-full-map-default-shader-current-only")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"Map default Shader submits one current-only payload batch");
		check(nb_draws == legacy_draws_before + 1,
			"GC-retained Map default Shader skips its duplicate native window batch");
		check_window_pattern(window_height, 76, 8,
			expected_blue_mask_window_bottom_up,
			"Map default Shader preserves current values rather than applying its reset layer after GC");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_custom_callback_chain_begin,
		"=renderer-lua-full-map-custom-callback-chain")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 3u,
			"custom Map chain records parent batch, display callback, and resumed parent batch in order");
		check(nb_draws == legacy_draws_before + 3,
			"custom Map display callback path skips all duplicate native window draws");
		check_window_pattern(window_height, 80, 8,
			expected_custom_callback_bottom_up,
			"custom Map scope is absent during callback and restored for the following chain layer");
		persistent_clone = (shader_type *)global_userdata(state,
			"__te4_lua_persistent_custom_clone");
		check(persistent_clone && gl_c_shader == persistent_clone->shader,
			"Map restores the caller's manual native Shader after its callback replaces the selection");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(legacy_snapshot.shader.program),
			"Map restores the caller's opaque logical Shader selection after callback re-entry");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_tail_callback_scope,
		"=renderer-lua-full-map-tail-callback-scope")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 4u,
			"Map custom chain and tail updateFOV callback preserve four ordered Renderer draws");
		check(nb_draws == legacy_draws_before + 4,
			"Map tail callback path executes without native window duplicates");
		check_window_pattern(window_height, 88, 8,
			expected_sparse_marker_bottom_up,
			"Map tail updateFOV callback observes legacy program zero before caller selection restore");
		persistent_clone = (shader_type *)global_userdata(state,
			"__te4_lua_persistent_custom_clone");
		check(persistent_clone && gl_c_shader == persistent_clone->shader,
			"Map restores the manual native Shader only after its tail callback returns");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(legacy_snapshot.shader.program),
			"Map restores the opaque Shader selection after its tail callback returns");
	}
	if (legacy_state &&
		te4_renderer_legacy_state_snapshot_current(legacy_state,
			&legacy_snapshot) == TE4_RENDERER_OK &&
		legacy_snapshot.shader.mode ==
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM) {
		tail_error_selection_handle = legacy_snapshot.shader.program;
		check(!te4_renderer_handle_is_null(tail_error_selection_handle),
			"tail updateFOV error fixture captures a resolved entry Shader handle");
	} else {
		check(0,
			"tail updateFOV error fixture starts with a resolved Shader selection");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_tail_callback_error_scope,
		"=renderer-lua-full-map-tail-callback-error-scope")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 3u,
			"Map submits its ordered batches before propagating a tail updateFOV error");
		check(nb_draws == legacy_draws_before + 3,
			"tail updateFOV failure does not duplicate or discard completed window draws");
		persistent_clone = (shader_type *)global_userdata(state,
			"__te4_lua_persistent_custom_clone");
		check(persistent_clone && gl_c_shader == persistent_clone->shader,
			"tail updateFOV failure restores the caller's manual native Shader before rethrow");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_handle_equal(legacy_snapshot.shader.program,
				tail_error_selection_handle),
			"tail updateFOV failure restores the exact entry opaque Shader handle before rethrow");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_tail_callback_lookup_error_scope,
		"=renderer-lua-full-map-tail-callback-lookup-error-scope")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 3u,
			"Map submits its ordered batches before propagating an updateFOV lookup error");
		check(nb_draws == legacy_draws_before + 3,
			"updateFOV lookup failure does not duplicate or discard completed window draws");
		persistent_clone = (shader_type *)global_userdata(state,
			"__te4_lua_persistent_custom_clone");
		check(persistent_clone && gl_c_shader == persistent_clone->shader,
			"updateFOV lookup failure restores the caller's manual native Shader before rethrow");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_handle_equal(legacy_snapshot.shader.program,
				tail_error_selection_handle),
			"updateFOV lookup failure restores the exact entry opaque Shader handle before rethrow");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_callback_error_argument_scope,
		"=renderer-lua-full-map-callback-error-argument-scope")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"display callback failure keeps the completed Map batch and later z-callback ordering");
		check(nb_draws == legacy_draws_before + 1,
			"display callback failure produces no duplicate window draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_z_callback_error_argument_scope,
		"=renderer-lua-full-map-z-callback-error-argument-scope")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"z callback failure keeps the completed Map batch and later z-callback ordering");
		check(nb_draws == legacy_draws_before + 1,
			"z callback failure produces no duplicate window draw");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_custom_callback_chain_finish,
		"=renderer-lua-full-map-custom-callback-chain-finish")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"Map-restored manual selection drives the following Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"Map-restored manual selection draws once without a native duplicate");
		check_window_pattern(window_height, 84, 8,
			expected_blue_mask_window_bottom_up,
			"Map-restored selection retains the caller Shader userdata and current payload");
	}
	if (run_lua(state, full_map_ephemeral_selection_prepare,
		"=renderer-lua-full-map-ephemeral-selection-prepare")) {
		if (legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK) {
			check(legacy_snapshot.shader.mode ==
					TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
				!te4_renderer_handle_is_null(legacy_snapshot.shader.program),
				"ephemeral manual Shader starts with a resolved opaque selection");
			ephemeral_selection_handle = legacy_snapshot.shader.program;
		} else {
			check(0,
				"ephemeral manual Shader exposes a logical selection snapshot");
		}
		ephemeral_selection_native = gl_c_shader;
		check(ephemeral_selection_native != 0,
			"ephemeral manual Shader starts with a native fallback selection");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_ephemeral_selection_restore,
		"=renderer-lua-full-map-ephemeral-selection-restore")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 3u,
			"GC-stressed Map callback submits three ordered Renderer commands");
		check(nb_draws == legacy_draws_before + 3,
			"GC-stressed Map callback executes without native window duplicates");
		check(gl_c_shader == ephemeral_selection_native,
			"Map restores the exact native ephemeral selection after callback replacement and GC");
		check(legacy_state &&
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) == TE4_RENDERER_OK &&
			legacy_snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_handle_equal(legacy_snapshot.shader.program,
				ephemeral_selection_handle),
			"Map restores the exact opaque ephemeral selection handle after callback replacement and GC");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_ephemeral_selection_finish,
		"=renderer-lua-full-map-ephemeral-selection-finish")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"restored ephemeral selection drives one following Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"restored ephemeral selection draws without a native duplicate");
		check_window_pattern(window_height, 96, 8,
			expected_blue_mask_window_bottom_up,
			"Map selection token keeps an otherwise unreachable Shader alive across callback replacement and forced GC");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_multi_unit_2d,
		"=renderer-lua-full-map-multi-unit-2d")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"two resolved 2D logical units submit one exact custom Map batch");
		check(nb_draws == legacy_draws_before + 1,
			"two-unit custom Map batch executes without a native duplicate");
		check_window_pattern(window_height, 100, 8,
			expected_multi_unit_bottom_up,
			"two-unit Map Shader observes exact unit-zero and unit-one textures");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_unmirrored_source_setup,
		"=renderer-lua-full-map-unmirrored-source-setup")) {
		full_map_unmirrored_identity = global_userdata(state,
			"__te4_lua_full_map_unmirrored_texture");
		check(full_map_unmirrored_identity &&
			!mirror_contains(surface_mirror, full_map_unmirrored_identity),
			"child-Shader mapObjects output remains an intentionally unmirrored Texture");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"unmirrored Map source setup submits no partial Renderer command");
		check(nb_draws == legacy_draws_before + 2,
			"unmirrored Map source setup executes its two native chain layers");
		surface_holder = (SDL_Surface **)global_userdata(state,
			"__te4_lua_full_map_unmirrored_surface");
		check(surface_holder && *surface_holder &&
			read_surface_rgba(*surface_holder, surface_pixels) &&
			memcmp(surface_pixels, expected_surface,
				sizeof(surface_pixels)) == 0,
			"unmirrored source setup preserves exact raw chain pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_unmirrored_sample,
		"=renderer-lua-full-map-unmirrored-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"full Map with an unmirrored source falls back before any Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"full Map unmirrored fallback executes one native batch");
		check_window_pattern(window_height, 104, 8,
			expected_map_window_bottom_up,
			"full Map unmirrored fallback preserves raw source pixels and orientation");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_3d_marked_unit_zero,
		"=renderer-lua-full-map-3d-marked-unit-zero")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"3D-marked full Map unit zero falls back before any Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"3D-marked full Map unit zero executes one native batch");
		check_window_pattern(window_height, 108, 8,
			expected_source_window_bottom_up,
			"3D metadata does not change the legacy unit-zero 2D Map pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_callback_fbo_success,
		"=renderer-lua-full-map-callback-fbo-success")) {
		full_map_callback_fbo_identity = global_userdata(state,
			"__te4_lua_full_map_callback_fbo");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 11u,
			"three resolved Map/callback batches preserve candidate FBO pass segments");
		check(nb_draws == legacy_draws_before + 6,
			"callback FBO success keeps one adjacent native twin per Renderer draw");
		memset(full_map_callback_fbo_pixels, 0xa5,
			sizeof(full_map_callback_fbo_pixels));
		check(read_authoritative_fbo_rgba(context, fbo_companion,
			full_map_callback_fbo_identity, 2, 2,
			full_map_callback_fbo_pixels,
			sizeof(full_map_callback_fbo_pixels), &error),
			error.message[0] ? error.message :
				"fully resolved Map callback scope promotes FBO authority");
		check(memcmp(full_map_callback_fbo_pixels,
			expected_custom_callback_top_left,
			sizeof(full_map_callback_fbo_pixels)) == 0,
			"authoritative callback FBO preserves parent-marker-tail pixel order");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, full_map_callback_fbo_poison,
		"=renderer-lua-full-map-callback-fbo-poison")) {
		full_map_callback_poison_fbo_identity = global_userdata(state,
			"__te4_lua_full_map_callback_poison_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(full_map_callback_poison_fbo_identity &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				full_map_callback_poison_fbo_identity, &fbo_view) &&
			!fbo_view.authoritative,
			"raw display callback poisons the entire candidate FBO scope");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 5u,
			"poisoned callback FBO retains only its candidate batch commands");
		check(nb_draws == legacy_draws_before + 3,
			"poisoned callback FBO executes Renderer twin plus raw callback draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		check(read_global_png_rgba(state,
			"__te4_lua_full_map_callback_poison_png", png_pixels,
			&png_size, &png_color_type) && png_color_type == 2u,
			"poisoned callback FBO falls back to a legacy RGB PNG");
		check(memcmp(png_pixels, expected_magenta_window_bottom_up,
			sizeof(png_pixels)) == 0,
			"poisoned callback FBO preserves the complete raw magenta result");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	if (run_lua(state, texture_3d_fallback,
		"=renderer-lua-3d-texture-fallback")) {
		texture_3d_identity = global_userdata(state, "__te4_lua_3d_output");
		check(!mirror_contains(surface_mirror, texture_3d_identity),
			"3D-marked map output remains on the legacy fallback path");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"3D-marked fallback executes no Renderer command");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, mouse_drag_unmirrored_prepare,
		"=renderer-lua-mouse-drag-unmirrored-prepare")) {
		mousex = 149;
		mousey = 9;
		call_draw(0);
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before,
			"unmirrored mouse-drag Texture falls back before any Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"unmirrored mouse-drag Texture executes exactly one native fallback draw");
		(void)run_lua(state, mouse_drag_unmirrored_release,
			"=renderer-lua-mouse-drag-unmirrored-release");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, unmirrored_update_fbo_fallback,
		"=renderer-lua-unmirrored-update-fbo-fallback")) {
		unmirrored_update_fbo_identity = global_userdata(state,
			"__te4_lua_unmirrored_update_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(unmirrored_update_fbo_identity != NULL &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				unmirrored_update_fbo_identity, &fbo_view) &&
			!fbo_view.authoritative,
			"unmirrored toScreenWithTexture poisons the whole candidate FBO scope");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 2u,
			"unmirrored update scope executes only its discarded candidate Begin/End commands");
		check(nb_draws == legacy_draws_before + 1,
			"unmirrored toScreenWithTexture executes exactly one native draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state,
			"__te4_lua_unmirrored_update_fbo_png", png_pixels, &png_size,
			&png_color_type) && png_size > 26u && png_color_type == 2u,
			"unmirrored update FBO fallback returns a legacy RGB PNG");
		check(memcmp(png_pixels, expected_surface,
			sizeof(png_pixels)) == 0,
			"unmirrored update FBO fallback preserves uploaded native pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, custom_shader_fbo_scope,
		"=renderer-lua-custom-shader-fbo-scope")) {
		custom_fbo_identity = global_userdata(state,
			"__te4_lua_custom_fbo");
		memset(&fbo_view, 0, sizeof(fbo_view));
		check(custom_fbo_identity != NULL &&
			te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				custom_fbo_identity, &fbo_view) && fbo_view.authoritative,
			"custom Shader FBO producer promotes a fully paired companion scope");
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 5u,
			"custom Shader FBO scope executes one draw between window/FBO pass transitions");
		check(nb_draws == legacy_draws_before + 2,
			"custom Shader FBO producer keeps one Renderer draw and one native twin");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, custom_shader_fbo_png,
		"=renderer-lua-custom-shader-fbo-png")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"custom-produced authoritative FBO:png uses one Renderer readback");
		check(nb_draws == legacy_draws_before,
			"custom FBO Renderer readback performs no draw");
		memset(png_pixels, 0xa5, sizeof(png_pixels));
		check(read_global_png_rgba(state, "__te4_lua_custom_fbo_png",
			png_pixels, &png_size, &png_color_type) &&
			png_color_type == 2u,
			"custom-produced FBO returns a legacy RGB PNG");
		check(memcmp(png_pixels, expected_source,
			sizeof(png_pixels)) == 0,
			"custom-produced FBO PNG preserves asymmetric orientation");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, custom_shader_fbo_sample,
		"=renderer-lua-custom-shader-fbo-sample")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"custom-produced authoritative FBO samples through one Renderer draw");
		check(nb_draws == legacy_draws_before + 1,
			"custom-produced FBO sample executes one aggregate backend draw");
		check_window_pattern(window_height, 20, 8,
			expected_source_window_bottom_up,
			"custom Shader FBO scope preserves the source pixels");
	}
	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, custom_shader_fbo_window,
		"=renderer-lua-custom-shader-fbo-window")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before + 1u,
			"top-level custom Shader FBO draw executes one Renderer command");
		check(nb_draws == legacy_draws_before + 1,
			"top-level custom Shader FBO draw has no duplicate native fallback");
		check_window_pattern(window_height, 52, 8,
			expected_source_window_bottom_up,
			"custom Shader TextureView lowering preserves asymmetric FBO orientation");
	}

	status = te4_renderer_context_flush(context, &error);
	check(status == TE4_RENDERER_OK,
		error.message[0] ? error.message :
			"RendererContext remains valid after Lua facade checks");
	check(te4_renderer_context_is_frame_active(context),
		"Lua synchronous observations preserve the active logical frame");
	if (failures != 0) return 1;
	status = te4_renderer_context_end_frame(context, &error);
	check(status == TE4_RENDERER_OK &&
		!te4_renderer_context_is_frame_active(context),
		error.message[0] ? error.message :
			"fixture closes its non-present redraw frame before idle screenshot");
	if (failures != 0) return 1;
	legacy_draws_before = nb_draws;
	if (run_lua(state, idle_window_png,
		"=renderer-lua-idle-window-png")) {
		check(nb_draws == legacy_draws_before,
			"idle window screenshot performs no native or Renderer draw");
		memset(idle_window_png_pixels, 0xa5,
			sizeof(idle_window_png_pixels));
		png_size = 0;
		png_color_type = 0xff;
		check(read_global_png_rgba(state, "__te4_lua_idle_window_png",
			idle_window_png_pixels, &png_size, &png_color_type),
			"idle window screenshot returns a decodable 2x2 PNG string");
		check(png_size > 26u && png_color_type == 2u &&
			memcmp(idle_window_png_pixels, expected_source,
				sizeof(idle_window_png_pixels)) == 0,
			"idle window observation preserves RGB ABI and exact orientation");
		check(!te4_renderer_context_is_frame_active(context) &&
			te4_renderer_context_debug_executed_command_count(context) == 0,
			"idle screenshot completes its internal non-present transaction");
		idle_window_png_hash = hash_rgba(idle_window_png_pixels,
			sizeof(idle_window_png_pixels));
	}
	if (failures != 0) return 1;
	{
		te4_renderer_frame_desc wait_frame = {
			UINT64_C(9002), TE4_RENDERER_TRUE
		};
		te4_renderer_clear_desc wait_clear = {
			TE4_RENDERER_TRUE,
			{ 0.0f, 0.0f, 0.0f, 1.0f },
			TE4_RENDERER_TRUE,
			1.0f
		};

		legacy_draws_before = nb_draws;
		status = te4_renderer_context_begin_frame(context, &wait_frame,
			&error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_clear(context, &wait_clear, &error);
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Wait fixture starts a resolved presenting frame");
		if (status == TE4_RENDERER_OK &&
			run_lua(state, wait_presented_source,
				"=renderer-lua-wait-presented-source")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
				2u,
				"Wait source frame records one clear and one resolved Texture draw");
			check(nb_draws == legacy_draws_before + 1,
				"Wait source frame draws once without a native duplicate");
		}
		if (te4_renderer_context_is_frame_active(context))
			status = te4_renderer_context_end_frame(context, &error);
		check(status == TE4_RENDERER_OK &&
			!te4_renderer_context_is_frame_active(context),
			error.message[0] ? error.message :
				"Wait fixture presents its asymmetric source frame");
	}
	if (failures != 0) return 1;

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, wait_enable_presented,
		"=renderer-lua-wait-enable-presented")) {
		check(commands_before == 2u &&
			te4_renderer_context_debug_executed_command_count(context) == 3u,
			"Wait capture redraw executes staged upload, clear, and one resolved draw");
		check(nb_draws == legacy_draws_before + 1,
			"Wait presented-frame replay has no duplicate native window draw");
		check(!te4_renderer_context_is_frame_active(context),
			"Wait enable completes its presenting redraw frame");
	}
	if (failures != 0) return 1;

	memset(&wait_readback, 0, sizeof(wait_readback));
	memset(wait_presented_pixels, 0xa5, sizeof(wait_presented_pixels));
	wait_readback.source = TE4_RENDERER_WINDOW_READBACK_PRESENTED;
	wait_readback.target_width = window_target_width;
	wait_readback.target_height = window_target_height;
	wait_readback.region.x = 160;
	wait_readback.region.y = 8;
	wait_readback.region.width = 2;
	wait_readback.region.height = 2;
	wait_readback.region.depth = 1;
	wait_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	wait_readback.row_pitch = 8;
	wait_readback.pixels = wait_presented_pixels;
	wait_readback.byte_count = sizeof(wait_presented_pixels);
	legacy_draws_before = nb_draws;
	status = te4_renderer_context_readback_window(context, &wait_readback,
		&error);
	check(status == TE4_RENDERER_OK &&
		memcmp(wait_presented_pixels, expected_source,
			sizeof(wait_presented_pixels)) == 0,
		error.message[0] ? error.message :
			"Wait replay preserves the presented marker and top-left orientation");
	check(nb_draws == legacy_draws_before &&
		!te4_renderer_context_is_frame_active(context) &&
		te4_renderer_context_debug_executed_command_count(context) == 0,
		"Wait presented observation performs no draw and closes its idle transaction");
	wait_presented_hash = hash_rgba(wait_presented_pixels,
		sizeof(wait_presented_pixels));
	if (failures != 0) return 1;

	commands_before = te4_renderer_context_debug_executed_command_count(
		context);
	legacy_draws_before = nb_draws;
	if (run_lua(state, wait_disable_and_empty_draw,
		"=renderer-lua-wait-disable")) {
		check(te4_renderer_context_debug_executed_command_count(context) ==
			commands_before && nb_draws == legacy_draws_before,
			"Wait disable releases both snapshots and drawLastFrame becomes empty");
	}
	if (failures != 0) return 1;

	web_frame = te4_web_renderer_selftest_create_frame(2, 2);
	check(web_frame != NULL,
		"Web fixture creates a host-owned bounded CPU frame slot");
	memset(&web_worker, 0, sizeof(web_worker));
	web_worker.frame = web_frame;
	web_worker.older_pixels = web_older_bgra;
	web_worker.newest_pixels = web_newest_bgra;
	if (web_frame)
		web_update_thread = SDL_CreateThread(update_web_frame_worker,
			"renderer-web-frame", &web_worker);
	check(web_update_thread != NULL,
		"Web paint callback accepts frames from a non-render SDL thread");
	if (web_update_thread) {
		int thread_status = 1;

		SDL_WaitThread(web_update_thread, &thread_status);
		web_update_thread = NULL;
		check(thread_status == 0,
			"Web worker publishes both CPU frames without touching the GPU");
	}
	if (failures != 0) {
		if (web_frame)
			te4_web_renderer_selftest_close_frame(web_frame);
		te4_web_renderer_selftest_shutdown_frames();
		return 1;
	}
	{
		te4_renderer_frame_desc web_frame_desc = {
			UINT64_C(9003), TE4_RENDERER_FALSE
		};
		te4_renderer_clear_desc web_clear = {
			TE4_RENDERER_TRUE,
			{ 0.0f, 0.0f, 0.0f, 1.0f },
			TE4_RENDERER_TRUE,
			1.0f
		};
		int draw_path;

		status = te4_renderer_context_begin_frame(context, &web_frame_desc,
			&error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_clear(context, &web_clear, &error);
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Web fixture starts a clean resolved window frame");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			sphere_renderer_draw, "=renderer-lua-sphere-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved GLU sphere submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved GLU sphere executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state, sphere_raw_draw,
			"=renderer-lua-sphere-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out GLU sphere falls back before any Renderer command");
			check(nb_draws == legacy_draws_before,
				"raw GLU sphere executes once without an aggregate Renderer duplicate");
			memset(sphere_renderer_pixels, 0xa5,
				sizeof(sphere_renderer_pixels));
			memset(sphere_raw_pixels, 0x5a, sizeof(sphere_raw_pixels));
			check(read_window_region_bottom_up(window_height, 200, 60,
				40, 40, sphere_renderer_pixels,
				sizeof(sphere_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 248, 60, 40, 40,
					sphere_raw_pixels, sizeof(sphere_raw_pixels)),
				"Renderer and raw GLU sphere regions are readable");
			if (memcmp(sphere_renderer_pixels, sphere_raw_pixels,
					sizeof(sphere_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0; byte < sizeof(sphere_renderer_pixels);
					++byte) {
					unsigned renderer_value = sphere_renderer_pixels[byte];
					unsigned raw_value = sphere_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value :
						raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST SPHERE PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(sphere_renderer_pixels,
						sizeof(sphere_renderer_pixels)),
					(unsigned long long)hash_rgba(sphere_raw_pixels,
						sizeof(sphere_raw_pixels)));
			}
			check(memcmp(sphere_renderer_pixels, sphere_raw_pixels,
					sizeof(sphere_renderer_pixels)) == 0,
				"Renderer sphere matches the historical rotated GLU sphere pixels exactly");
			sphere_hash = hash_rgba(sphere_renderer_pixels,
				sizeof(sphere_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"sphere comparison restores the clean resolved window profile");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			highlight_hex_renderer_draw,
			"=renderer-lua-highlight-hex-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved highlight-hex fan submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved highlight-hex fan executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			highlight_hex_raw_draw, "=renderer-lua-highlight-hex-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out highlight-hex falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw highlight-hex fan executes exactly once without a Renderer duplicate");
			memset(highlight_hex_renderer_pixels, 0xa5,
				sizeof(highlight_hex_renderer_pixels));
			memset(highlight_hex_raw_pixels, 0x5a,
				sizeof(highlight_hex_raw_pixels));
			check(read_window_region_bottom_up(window_height, 300, 60,
				36, 28, highlight_hex_renderer_pixels,
				sizeof(highlight_hex_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 348, 60, 36, 28,
					highlight_hex_raw_pixels,
					sizeof(highlight_hex_raw_pixels)),
				"Renderer and raw highlight-hex regions are readable");
			if (memcmp(highlight_hex_renderer_pixels,
					highlight_hex_raw_pixels,
					sizeof(highlight_hex_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(highlight_hex_renderer_pixels); ++byte) {
					unsigned renderer_value =
						highlight_hex_renderer_pixels[byte];
					unsigned raw_value = highlight_hex_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value :
						raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST HIGHLIGHT HEX PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						highlight_hex_renderer_pixels,
						sizeof(highlight_hex_renderer_pixels)),
					(unsigned long long)hash_rgba(
						highlight_hex_raw_pixels,
						sizeof(highlight_hex_raw_pixels)));
			}
			check(memcmp(highlight_hex_renderer_pixels,
					highlight_hex_raw_pixels,
					sizeof(highlight_hex_renderer_pixels)) == 0,
				"Renderer indexed highlight-hex matches the historical OpenGL fan pixels exactly");
			highlight_hex_hash = hash_rgba(highlight_hex_renderer_pixels,
				sizeof(highlight_hex_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"highlight-hex comparison restores the clean resolved window profile");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_renderer_draw,
			"=renderer-lua-draw-quad-part-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved private-white drawQuadPart submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved private-white drawQuadPart executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_raw_draw,
			"=renderer-lua-draw-quad-part-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw drawQuadPart fan executes exactly once without a Renderer duplicate");
			memset(draw_quad_part_renderer_pixels, 0xa5,
				sizeof(draw_quad_part_renderer_pixels));
			memset(draw_quad_part_raw_pixels, 0x5a,
				sizeof(draw_quad_part_raw_pixels));
			check(read_window_region_bottom_up(window_height, 396, 108,
				40, 40, draw_quad_part_renderer_pixels,
				sizeof(draw_quad_part_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 444, 108, 40, 40,
					draw_quad_part_raw_pixels,
					sizeof(draw_quad_part_raw_pixels)),
				"Renderer and raw drawQuadPart regions are readable");
			if (memcmp(draw_quad_part_renderer_pixels,
					draw_quad_part_raw_pixels,
					sizeof(draw_quad_part_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(draw_quad_part_renderer_pixels); ++byte) {
					unsigned renderer_value =
						draw_quad_part_renderer_pixels[byte];
					unsigned raw_value = draw_quad_part_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value :
						raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST DRAW QUAD PART PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						draw_quad_part_renderer_pixels,
						sizeof(draw_quad_part_renderer_pixels)),
					(unsigned long long)hash_rgba(
						draw_quad_part_raw_pixels,
						sizeof(draw_quad_part_raw_pixels)));
			}
			check(memcmp(draw_quad_part_renderer_pixels,
					draw_quad_part_raw_pixels,
					sizeof(draw_quad_part_renderer_pixels)) == 0,
				"Renderer vertex-color drawQuadPart matches the historical white-texture OpenGL fan pixels exactly");
			draw_quad_part_hash = hash_rgba(draw_quad_part_renderer_pixels,
				sizeof(draw_quad_part_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"drawQuadPart comparison restores the clean resolved window profile");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_explicit_renderer_draw,
			"=renderer-lua-draw-quad-part-explicit-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved explicit-Texture drawQuadPart submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved explicit-Texture drawQuadPart executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_explicit_raw_draw,
			"=renderer-lua-draw-quad-part-explicit-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out explicit-Texture drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw explicit-Texture drawQuadPart executes exactly once without a Renderer duplicate");
			memset(draw_quad_part_explicit_renderer_pixels, 0xa5,
				sizeof(draw_quad_part_explicit_renderer_pixels));
			memset(draw_quad_part_explicit_raw_pixels, 0x5a,
				sizeof(draw_quad_part_explicit_raw_pixels));
			check(read_window_region_bottom_up(window_height, 496, 108,
				40, 40, draw_quad_part_explicit_renderer_pixels,
				sizeof(draw_quad_part_explicit_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 544, 108, 40, 40,
					draw_quad_part_explicit_raw_pixels,
					sizeof(draw_quad_part_explicit_raw_pixels)),
				"Renderer and raw explicit-Texture drawQuadPart regions are readable");
			if (memcmp(draw_quad_part_explicit_renderer_pixels,
					draw_quad_part_explicit_raw_pixels,
					sizeof(draw_quad_part_explicit_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(draw_quad_part_explicit_renderer_pixels); ++byte) {
					unsigned renderer_value =
						draw_quad_part_explicit_renderer_pixels[byte];
					unsigned raw_value =
						draw_quad_part_explicit_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST DRAW QUAD PART EXPLICIT PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						draw_quad_part_explicit_renderer_pixels,
						sizeof(draw_quad_part_explicit_renderer_pixels)),
					(unsigned long long)hash_rgba(
						draw_quad_part_explicit_raw_pixels,
						sizeof(draw_quad_part_explicit_raw_pixels)));
			}
			check(memcmp(draw_quad_part_explicit_renderer_pixels,
				draw_quad_part_explicit_raw_pixels,
				sizeof(draw_quad_part_explicit_renderer_pixels)) == 0,
				"Renderer explicit-Texture drawQuadPart matches historical OpenGL GL_TRIANGLE_FAN pixels exactly");
			draw_quad_part_explicit_hash = hash_rgba(
				draw_quad_part_explicit_renderer_pixels,
				sizeof(draw_quad_part_explicit_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"explicit-Texture drawQuadPart comparison restores clean window state");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_renderer_draw,
			"=renderer-lua-draw-quad-part-keep-current-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved keep-current drawQuadPart submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved keep-current drawQuadPart executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_raw_draw,
			"=renderer-lua-draw-quad-part-keep-current-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out keep-current drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw keep-current drawQuadPart executes exactly once without a Renderer duplicate");
			memset(draw_quad_part_keep_current_renderer_pixels, 0xa5,
				sizeof(draw_quad_part_keep_current_renderer_pixels));
			memset(draw_quad_part_keep_current_raw_pixels, 0x5a,
				sizeof(draw_quad_part_keep_current_raw_pixels));
			check(read_window_region_bottom_up(window_height, 396, 204,
				40, 40, draw_quad_part_keep_current_renderer_pixels,
				sizeof(draw_quad_part_keep_current_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 444, 204, 40, 40,
					draw_quad_part_keep_current_raw_pixels,
					sizeof(draw_quad_part_keep_current_raw_pixels)),
				"Renderer and raw keep-current drawQuadPart regions are readable");
			check(memcmp(draw_quad_part_keep_current_renderer_pixels,
				draw_quad_part_keep_current_raw_pixels,
				sizeof(draw_quad_part_keep_current_renderer_pixels)) == 0,
				"Renderer keep-current drawQuadPart matches historical OpenGL GL_TRIANGLE_FAN pixels exactly");
			draw_quad_part_keep_current_hash = hash_rgba(
				draw_quad_part_keep_current_renderer_pixels,
				sizeof(draw_quad_part_keep_current_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"drawQuadPart keep-current comparison restores clean window state");
		memset(&keep_current_nonidentity_binding, 0,
			sizeof(keep_current_nonidentity_binding));
		if (status == TE4_RENDERER_OK &&
			te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
				surface_mirror, source_identity, 0u,
				TE4_RENDERER_TEXTURE_2D, &keep_current_nonidentity_binding)) {
			keep_current_nonidentity_binding.view.uv_scale[0] = 0.5f;
			status = te4_renderer_legacy_state_bind_texture(legacy_state,
				&keep_current_nonidentity_binding);
		} else if (status == TE4_RENDERER_OK) {
			status = TE4_RENDERER_UNSUPPORTED;
		}
		check(status == TE4_RENDERER_OK,
			"keep-current drawQuadPart negative fixture installs a nonidentity current binding");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_nonidentity_profile_miss,
			"=renderer-lua-draw-quad-part-keep-current-nonidentity-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"nonidentity keep-current drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"nonidentity keep-current drawQuadPart executes one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"nonidentity keep-current drawQuadPart check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_unbound_profile_miss,
			"=renderer-lua-draw-quad-part-keep-current-unbound-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"unbound keep-current drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"unbound keep-current drawQuadPart preserves one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"unbound keep-current drawQuadPart check restores clean window state");

		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_provenance_prepare,
			"=renderer-lua-draw-quad-part-keep-current-provenance-prepare")) {
			renderer_compat_legacy_texture_provenance_reset();
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"drawQuadPart provenance reset leaves the backend-neutral unit-zero snapshot unchanged");
		}
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_provenance_profile_miss,
			"=renderer-lua-draw-quad-part-keep-current-provenance-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"stale-provenance keep-current drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"stale-provenance keep-current drawQuadPart preserves one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"drawQuadPart provenance check restores clean window state");

		if (status == TE4_RENDERER_OK && window_target_width > 1u)
			status = te4_renderer_legacy_state_set_target(legacy_state,
				te4_renderer_null_handle(), window_target_width - 1u,
				window_target_height, (float)(window_target_width - 1u),
				(float)window_target_height);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_explicit_stale_extent_profile_miss,
			"=renderer-lua-draw-quad-part-explicit-stale-extent-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"stale-extent explicit-Texture drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"stale-extent explicit-Texture drawQuadPart executes one native fallback");
		}
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_keep_current_stale_extent_profile_miss,
			"=renderer-lua-draw-quad-part-keep-current-stale-extent-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"stale-extent keep-current drawQuadPart falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"stale-extent keep-current drawQuadPart executes one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"stale-extent drawQuadPart check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_part_nonfinite_angle_profile_misses,
			"=renderer-lua-draw-quad-part-nonfinite-angle-profile-misses")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"nonfinite-angle explicit-Texture, private-white, and keep-current drawQuadPart variants fall back before any Renderer command");
			check(nb_draws == legacy_draws_before + 3,
				"nonfinite-angle drawQuadPart variants preserve three clamped native fallbacks");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"nonfinite-angle drawQuadPart check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_renderer_draw,
			"=renderer-lua-draw-quad-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved private-white drawQuad submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved private-white drawQuad executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_raw_draw,
			"=renderer-lua-draw-quad-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw drawQuad executes exactly once without a Renderer duplicate");
			memset(draw_quad_renderer_pixels, 0xa5,
				sizeof(draw_quad_renderer_pixels));
			memset(draw_quad_raw_pixels, 0x5a,
				sizeof(draw_quad_raw_pixels));
			check(read_window_region_bottom_up(window_height, 396, 156,
				40, 32, draw_quad_renderer_pixels,
				sizeof(draw_quad_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 444, 156, 40, 32,
					draw_quad_raw_pixels, sizeof(draw_quad_raw_pixels)),
				"Renderer and raw drawQuad regions are readable");
			if (memcmp(draw_quad_renderer_pixels, draw_quad_raw_pixels,
					sizeof(draw_quad_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0; byte < sizeof(draw_quad_renderer_pixels);
					++byte) {
					unsigned renderer_value = draw_quad_renderer_pixels[byte];
					unsigned raw_value = draw_quad_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST DRAW QUAD PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(draw_quad_renderer_pixels,
						sizeof(draw_quad_renderer_pixels)),
					(unsigned long long)hash_rgba(draw_quad_raw_pixels,
						sizeof(draw_quad_raw_pixels)));
			}
			check(memcmp(draw_quad_renderer_pixels, draw_quad_raw_pixels,
					sizeof(draw_quad_renderer_pixels)) == 0,
				"Renderer vertex-color drawQuad matches the historical white-texture OpenGL quad pixels exactly");
			draw_quad_hash = hash_rgba(draw_quad_renderer_pixels,
				sizeof(draw_quad_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"drawQuad comparison restores the clean resolved window profile");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_explicit_renderer_draw,
			"=renderer-lua-draw-quad-explicit-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved explicit-Texture drawQuad submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved explicit-Texture drawQuad executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_explicit_raw_draw,
			"=renderer-lua-draw-quad-explicit-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out explicit-Texture drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw explicit-Texture drawQuad executes exactly once without a Renderer duplicate");
			memset(draw_quad_explicit_renderer_pixels, 0xa5,
				sizeof(draw_quad_explicit_renderer_pixels));
			memset(draw_quad_explicit_raw_pixels, 0x5a,
				sizeof(draw_quad_explicit_raw_pixels));
			check(read_window_region_bottom_up(window_height, 548, 156,
				40, 32, draw_quad_explicit_renderer_pixels,
				sizeof(draw_quad_explicit_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 596, 156, 40, 32,
					draw_quad_explicit_raw_pixels,
					sizeof(draw_quad_explicit_raw_pixels)),
				"Renderer and raw explicit-Texture drawQuad regions are readable");
			if (memcmp(draw_quad_explicit_renderer_pixels,
					draw_quad_explicit_raw_pixels,
					sizeof(draw_quad_explicit_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(draw_quad_explicit_renderer_pixels); ++byte) {
					unsigned renderer_value =
						draw_quad_explicit_renderer_pixels[byte];
					unsigned raw_value = draw_quad_explicit_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST DRAW QUAD EXPLICIT PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						draw_quad_explicit_renderer_pixels,
						sizeof(draw_quad_explicit_renderer_pixels)),
					(unsigned long long)hash_rgba(
						draw_quad_explicit_raw_pixels,
						sizeof(draw_quad_explicit_raw_pixels)));
			}
			check(memcmp(draw_quad_explicit_renderer_pixels,
				draw_quad_explicit_raw_pixels,
				sizeof(draw_quad_explicit_renderer_pixels)) == 0,
				"Renderer explicit-Texture drawQuad matches historical OpenGL GL_QUADS pixels exactly");
			draw_quad_explicit_hash = hash_rgba(
				draw_quad_explicit_renderer_pixels,
				sizeof(draw_quad_explicit_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"explicit-Texture drawQuad comparison restores clean window state");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_renderer_draw,
			"=renderer-lua-draw-quad-keep-current-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved identity keep-current drawQuad submits one Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved identity keep-current drawQuad executes one aggregate draw without a native duplicate");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_raw_draw,
			"=renderer-lua-draw-quad-keep-current-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out keep-current drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw keep-current drawQuad executes exactly once without a Renderer duplicate");
			memset(draw_quad_keep_current_renderer_pixels, 0xa5,
				sizeof(draw_quad_keep_current_renderer_pixels));
			memset(draw_quad_keep_current_raw_pixels, 0x5a,
				sizeof(draw_quad_keep_current_raw_pixels));
			check(read_window_region_bottom_up(window_height, 644, 156,
				40, 32, draw_quad_keep_current_renderer_pixels,
				sizeof(draw_quad_keep_current_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 692, 156, 40, 32,
					draw_quad_keep_current_raw_pixels,
					sizeof(draw_quad_keep_current_raw_pixels)),
				"Renderer and raw keep-current drawQuad regions are readable");
			if (memcmp(draw_quad_keep_current_renderer_pixels,
					draw_quad_keep_current_raw_pixels,
					sizeof(draw_quad_keep_current_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(draw_quad_keep_current_renderer_pixels); ++byte) {
					unsigned renderer_value =
						draw_quad_keep_current_renderer_pixels[byte];
					unsigned raw_value =
						draw_quad_keep_current_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST DRAW QUAD KEEP CURRENT PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						draw_quad_keep_current_renderer_pixels,
						sizeof(draw_quad_keep_current_renderer_pixels)),
					(unsigned long long)hash_rgba(
						draw_quad_keep_current_raw_pixels,
						sizeof(draw_quad_keep_current_raw_pixels)));
			}
			check(memcmp(draw_quad_keep_current_renderer_pixels,
				draw_quad_keep_current_raw_pixels,
				sizeof(draw_quad_keep_current_renderer_pixels)) == 0,
				"Renderer keep-current drawQuad matches historical OpenGL GL_QUADS pixels exactly");
			draw_quad_keep_current_hash = hash_rgba(
				draw_quad_keep_current_renderer_pixels,
				sizeof(draw_quad_keep_current_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"keep-current drawQuad comparison restores clean window state");

		memset(&keep_current_nonidentity_binding, 0,
			sizeof(keep_current_nonidentity_binding));
		if (status == TE4_RENDERER_OK &&
			te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
				surface_mirror, source_identity, 0u,
				TE4_RENDERER_TEXTURE_2D, &keep_current_nonidentity_binding)) {
			keep_current_nonidentity_binding.view.uv_scale[0] = 0.5f;
			status = te4_renderer_legacy_state_bind_texture(legacy_state,
				&keep_current_nonidentity_binding);
		} else if (status == TE4_RENDERER_OK) {
			status = TE4_RENDERER_UNSUPPORTED;
		}
		check(status == TE4_RENDERER_OK,
			"keep-current drawQuad negative fixture installs a nonidentity current binding");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_nonidentity_profile_miss,
			"=renderer-lua-draw-quad-keep-current-nonidentity-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"nonidentity keep-current drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"nonidentity keep-current drawQuad executes one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"nonidentity keep-current drawQuad check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_unbound_profile_miss,
			"=renderer-lua-draw-quad-keep-current-unbound-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"unbound keep-current drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"unbound keep-current drawQuad preserves the native current texture");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"unbound keep-current drawQuad check restores clean window state");

		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_provenance_reset_prepare,
			"=renderer-lua-draw-quad-keep-current-provenance-reset-prepare")) {
			renderer_compat_legacy_texture_provenance_reset();
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"provenance reset leaves the backend-neutral unit-zero snapshot unchanged");
		}
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_provenance_reset_profile_miss,
			"=renderer-lua-draw-quad-keep-current-provenance-reset-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"provenance-reset keep-current drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"provenance-reset keep-current drawQuad preserves the native current texture");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"provenance-reset keep-current drawQuad check restores clean window state");

		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_native_rebind_prepare,
			"=renderer-lua-draw-quad-keep-current-native-rebind-prepare")) {
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY,
				"VO private-white bind synchronizes the backend-neutral unit-zero snapshot while invalidating native provenance");
		}
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_keep_current_native_rebind_profile_miss,
			"=renderer-lua-draw-quad-keep-current-native-rebind-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"native-rebound keep-current drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"native-rebound keep-current drawQuad preserves the actual native current texture");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"native-rebound keep-current drawQuad check restores clean window state");

		if (status == TE4_RENDERER_OK && window_target_width > 1u)
			status = te4_renderer_legacy_state_set_target(legacy_state,
				te4_renderer_null_handle(), window_target_width - 1u,
				window_target_height, (float)(window_target_width - 1u),
				(float)window_target_height);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			draw_quad_explicit_stale_extent_profile_miss,
			"=renderer-lua-draw-quad-explicit-stale-extent-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"stale-extent explicit-Texture drawQuad falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"stale-extent explicit-Texture drawQuad executes one native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"stale-extent drawQuad check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved private-white VO submits one aggregate Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved VO executes one aggregate draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY,
				"VO private-white bind is reflected in the backend-neutral texture snapshot");
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.color[0] == 0.25f &&
				legacy_snapshot.color[1] == 0.25f &&
				legacy_snapshot.color[2] == 0.25f &&
				legacy_snapshot.color[3] == 0.25f &&
				gl_c_r == 0.25f && gl_c_g == 0.25f &&
				gl_c_b == 0.25f && gl_c_a == 0.25f,
				"VO preserves the historical fifth-argument-only native and logical current-color side effect");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out VO falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw VO executes exactly one legacy GL_QUADS draw");
			memset(vertex_object_quad_batch_renderer_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_renderer_pixels));
			memset(vertex_object_quad_batch_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_raw_pixels));
			check(read_window_region_bottom_up(window_height, 404, 268,
				44, 26, vertex_object_quad_batch_renderer_pixels,
				sizeof(vertex_object_quad_batch_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 468, 268, 44, 26,
					vertex_object_quad_batch_raw_pixels,
					sizeof(vertex_object_quad_batch_raw_pixels)),
				"Renderer and raw VO quad-batch regions are readable");
			if (memcmp(vertex_object_quad_batch_renderer_pixels,
					vertex_object_quad_batch_raw_pixels,
					sizeof(vertex_object_quad_batch_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(vertex_object_quad_batch_renderer_pixels);
					++byte) {
					unsigned renderer_value =
						vertex_object_quad_batch_renderer_pixels[byte];
					unsigned raw_value =
						vertex_object_quad_batch_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST VO QUAD BATCH PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_renderer_pixels,
						sizeof(vertex_object_quad_batch_renderer_pixels)),
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_raw_pixels,
						sizeof(vertex_object_quad_batch_raw_pixels)));
			}
			check(memcmp(vertex_object_quad_batch_renderer_pixels,
				vertex_object_quad_batch_raw_pixels,
				sizeof(vertex_object_quad_batch_renderer_pixels)) == 0,
				"Renderer VO quad batch matches historical translated white-texture GL_QUADS pixels exactly");
			vertex_object_quad_batch_hash = hash_rgba(
				vertex_object_quad_batch_renderer_pixels,
				sizeof(vertex_object_quad_batch_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"VO Renderer/raw comparison restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_explicit_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-explicit-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved explicit-Texture VO submits one aggregate Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved explicit-Texture VO executes one aggregate draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"explicit VO Texture bind is reflected as a resolved owner content snapshot");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_explicit_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-explicit-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out explicit-Texture VO falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw explicit-Texture VO executes exactly one legacy GL_QUADS draw");
			memset(vertex_object_quad_batch_explicit_renderer_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_explicit_renderer_pixels));
			memset(vertex_object_quad_batch_explicit_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_explicit_raw_pixels));
			check(read_window_region_bottom_up(window_height, 532, 268,
				44, 26, vertex_object_quad_batch_explicit_renderer_pixels,
				sizeof(vertex_object_quad_batch_explicit_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 596, 268, 44, 26,
					vertex_object_quad_batch_explicit_raw_pixels,
					sizeof(vertex_object_quad_batch_explicit_raw_pixels)),
				"Renderer and raw explicit-Texture VO regions are readable");
			if (memcmp(vertex_object_quad_batch_explicit_renderer_pixels,
					vertex_object_quad_batch_explicit_raw_pixels,
					sizeof(vertex_object_quad_batch_explicit_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(vertex_object_quad_batch_explicit_renderer_pixels);
					++byte) {
					unsigned renderer_value =
						vertex_object_quad_batch_explicit_renderer_pixels[byte];
					unsigned raw_value =
						vertex_object_quad_batch_explicit_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST EXPLICIT VO QUAD BATCH PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_explicit_renderer_pixels,
						sizeof(vertex_object_quad_batch_explicit_renderer_pixels)),
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_explicit_raw_pixels,
						sizeof(vertex_object_quad_batch_explicit_raw_pixels)));
			}
			check(memcmp(vertex_object_quad_batch_explicit_renderer_pixels,
				vertex_object_quad_batch_explicit_raw_pixels,
				sizeof(vertex_object_quad_batch_explicit_renderer_pixels)) == 0,
				"Renderer explicit-Texture VO matches historical translated textured GL_QUADS pixels exactly");
			vertex_object_quad_batch_explicit_hash = hash_rgba(
				vertex_object_quad_batch_explicit_renderer_pixels,
				sizeof(vertex_object_quad_batch_explicit_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"explicit-Texture VO Renderer/raw comparison restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-keep-current-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u,
				"resolved keep-current VO submits one aggregate Renderer DrawCommand");
			check(nb_draws == legacy_draws_before + 1,
				"resolved keep-current VO executes one aggregate draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
				legacy_snapshot.texture_units[0].binding.view.uv_scale[0] == 1.0f &&
				legacy_snapshot.texture_units[0].binding.view.uv_scale[1] == 1.0f,
				"keep-current VO consumes an identity allocation binding snapshot");
		}
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-keep-current-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before,
				"profile-out keep-current VO falls back before any Renderer command");
			check(nb_draws == legacy_draws_before + 1,
				"raw keep-current VO executes exactly one legacy GL_QUADS draw");
			memset(vertex_object_quad_batch_keep_current_renderer_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_keep_current_renderer_pixels));
			memset(vertex_object_quad_batch_keep_current_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_keep_current_raw_pixels));
			check(read_window_region_bottom_up(window_height, 660, 268,
				44, 26, vertex_object_quad_batch_keep_current_renderer_pixels,
				sizeof(vertex_object_quad_batch_keep_current_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 724, 268, 44, 26,
					vertex_object_quad_batch_keep_current_raw_pixels,
					sizeof(vertex_object_quad_batch_keep_current_raw_pixels)),
				"Renderer and raw keep-current VO regions are readable");
			if (memcmp(vertex_object_quad_batch_keep_current_renderer_pixels,
					vertex_object_quad_batch_keep_current_raw_pixels,
					sizeof(vertex_object_quad_batch_keep_current_renderer_pixels)) != 0) {
				size_t byte;
				size_t difference_count = 0;
				unsigned maximum_delta = 0;

				for (byte = 0;
					byte < sizeof(vertex_object_quad_batch_keep_current_renderer_pixels);
					++byte) {
					unsigned renderer_value =
						vertex_object_quad_batch_keep_current_renderer_pixels[byte];
					unsigned raw_value =
						vertex_object_quad_batch_keep_current_raw_pixels[byte];
					unsigned delta = renderer_value > raw_value ?
						renderer_value - raw_value : raw_value - renderer_value;

					if (delta != 0) ++difference_count;
					if (delta > maximum_delta) maximum_delta = delta;
				}
				fprintf(stderr,
					"RENDERER LUA SELFTEST KEEP-CURRENT VO QUAD BATCH PIXELS: differing-bytes=%zu max-delta=%u renderer=%016llx raw=%016llx\n",
					difference_count, maximum_delta,
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_keep_current_renderer_pixels,
						sizeof(vertex_object_quad_batch_keep_current_renderer_pixels)),
					(unsigned long long)hash_rgba(
						vertex_object_quad_batch_keep_current_raw_pixels,
						sizeof(vertex_object_quad_batch_keep_current_raw_pixels)));
			}
			check(memcmp(vertex_object_quad_batch_keep_current_renderer_pixels,
				vertex_object_quad_batch_keep_current_raw_pixels,
				sizeof(vertex_object_quad_batch_keep_current_renderer_pixels)) == 0,
				"Renderer keep-current VO matches historical translated textured GL_QUADS pixels exactly");
			vertex_object_quad_batch_keep_current_hash = hash_rgba(
				vertex_object_quad_batch_keep_current_renderer_pixels,
				sizeof(vertex_object_quad_batch_keep_current_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"keep-current VO Renderer/raw comparison restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_unmirrored_profile_miss,
			"=renderer-lua-vertex-object-quad-batch-unmirrored-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"unmirrored explicit-Texture VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		memset(&keep_current_nonidentity_binding, 0,
			sizeof(keep_current_nonidentity_binding));
		if (status == TE4_RENDERER_OK &&
			te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
				surface_mirror, source_identity, 0u,
				TE4_RENDERER_TEXTURE_2D, &keep_current_nonidentity_binding)) {
			keep_current_nonidentity_binding.view.uv_scale[0] = 0.5f;
			status = te4_renderer_legacy_state_bind_texture(legacy_state,
				&keep_current_nonidentity_binding);
		} else if (status == TE4_RENDERER_OK) {
			status = TE4_RENDERER_UNSUPPORTED;
		}
		check(status == TE4_RENDERER_OK,
			"keep-current VO negative fixture installs a nonidentity current binding");
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_nonidentity_profile_miss,
			"=renderer-lua-vertex-object-quad-batch-keep-current-nonidentity-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"nonidentity keep-current VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"nonidentity keep-current VO check restores clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_unbound_profile_miss,
			"=renderer-lua-vertex-object-quad-batch-keep-current-unbound-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"unbound keep-current VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"unbound keep-current VO check restores clean window state");

		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_provenance_prepare,
			"=renderer-lua-vertex-object-quad-batch-keep-current-provenance-prepare")) {
			renderer_compat_legacy_texture_provenance_reset();
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"VO provenance reset leaves the backend-neutral unit-zero snapshot unchanged");
		}
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_keep_current_provenance_profile_miss,
			"=renderer-lua-vertex-object-quad-batch-keep-current-provenance-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"stale-provenance keep-current VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u && nb_draws == legacy_draws_before + 1,
				"custom-Shader private-white VO submits one Renderer draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.shader.mode ==
					TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY,
				"custom-white VO consumes a resolved immutable Shader while preserving native-white provenance isolation");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"the same native custom program remains one complete raw GL_QUADS fallback when logical Shader authority is withdrawn");
			memset(vertex_object_quad_batch_custom_renderer_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_custom_renderer_pixels));
			memset(vertex_object_quad_batch_custom_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_custom_raw_pixels));
			check(read_window_region_bottom_up(window_height, 404, 316, 44, 26,
					vertex_object_quad_batch_custom_renderer_pixels,
					sizeof(vertex_object_quad_batch_custom_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 468, 316, 44, 26,
					vertex_object_quad_batch_custom_raw_pixels,
					sizeof(vertex_object_quad_batch_custom_raw_pixels)),
				"Renderer and raw custom-white VO regions are readable");
			check(memcmp(vertex_object_quad_batch_custom_renderer_pixels,
				vertex_object_quad_batch_custom_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_renderer_pixels)) == 0,
				"Renderer custom-white VO matches the historical sampled native-white GL_QUADS pixels exactly");
			vertex_object_quad_batch_custom_hash = hash_rgba(
				vertex_object_quad_batch_custom_renderer_pixels,
				sizeof(vertex_object_quad_batch_custom_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"custom-white window comparison restores clean state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u && nb_draws == legacy_draws_before + 1,
				"explicit custom-Texture VO submits one Renderer draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.shader.mode ==
					TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"explicit custom-Texture VO retains resolved Shader and owner content state only in compatibility");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"profile-out explicit custom-Texture VO remains one complete raw GL_QUADS draw");
			memset(vertex_object_quad_batch_custom_explicit_renderer_pixels,
				0xa5, sizeof(vertex_object_quad_batch_custom_explicit_renderer_pixels));
			memset(vertex_object_quad_batch_custom_explicit_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_custom_explicit_raw_pixels));
			check(read_window_region_bottom_up(window_height, 532, 316, 44, 26,
					vertex_object_quad_batch_custom_explicit_renderer_pixels,
					sizeof(vertex_object_quad_batch_custom_explicit_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 596, 316, 44, 26,
					vertex_object_quad_batch_custom_explicit_raw_pixels,
					sizeof(vertex_object_quad_batch_custom_explicit_raw_pixels)),
				"Renderer and raw explicit custom-Texture VO regions are readable");
			check(memcmp(vertex_object_quad_batch_custom_explicit_renderer_pixels,
				vertex_object_quad_batch_custom_explicit_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_renderer_pixels)) == 0,
				"Renderer explicit custom-Texture VO matches historical custom GL_QUADS pixels exactly");
			vertex_object_quad_batch_custom_explicit_hash = hash_rgba(
				vertex_object_quad_batch_custom_explicit_renderer_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"explicit custom-Texture window comparison restores clean state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u && nb_draws == legacy_draws_before + 1,
				"exact keep-current custom-Texture VO submits one Renderer draw without a native duplicate");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"profile-out keep-current custom-Texture VO remains one complete raw GL_QUADS draw");
			memset(vertex_object_quad_batch_custom_current_renderer_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_custom_current_renderer_pixels));
			memset(vertex_object_quad_batch_custom_current_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_custom_current_raw_pixels));
			check(read_window_region_bottom_up(window_height, 404, 364, 44, 26,
					vertex_object_quad_batch_custom_current_renderer_pixels,
					sizeof(vertex_object_quad_batch_custom_current_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 468, 364, 44, 26,
					vertex_object_quad_batch_custom_current_raw_pixels,
					sizeof(vertex_object_quad_batch_custom_current_raw_pixels)),
				"Renderer and raw keep-current custom-Texture VO regions are readable");
			check(memcmp(vertex_object_quad_batch_custom_current_renderer_pixels,
				vertex_object_quad_batch_custom_current_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_current_renderer_pixels)) == 0,
				"Renderer keep-current custom-Texture VO matches historical custom GL_QUADS pixels exactly");
			vertex_object_quad_batch_custom_current_hash = hash_rgba(
				vertex_object_quad_batch_custom_current_renderer_pixels,
				sizeof(vertex_object_quad_batch_custom_current_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"keep-current custom-Texture window comparison restores clean state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_multi_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-multi-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u && nb_draws == legacy_draws_before + 1,
				"explicit custom-Texture VO submits one two-unit Renderer draw without a native duplicate");
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
			check(status == TE4_RENDERER_OK &&
				legacy_snapshot.shader.mode ==
					TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
				legacy_snapshot.texture_units[0].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
				legacy_snapshot.texture_units[1].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
				"explicit two-unit VO keeps primary owner and ambient resources in compatibility state");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_multi_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-multi-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"profile-out explicit two-unit custom-Texture VO remains one complete raw draw");
			memset(vertex_object_quad_batch_custom_explicit_multi_renderer_pixels,
				0xa5,
				sizeof(vertex_object_quad_batch_custom_explicit_multi_renderer_pixels));
			memset(vertex_object_quad_batch_custom_explicit_multi_raw_pixels,
				0x5a,
				sizeof(vertex_object_quad_batch_custom_explicit_multi_raw_pixels));
			check(read_window_region_bottom_up(window_height, 532, 364, 44, 26,
					vertex_object_quad_batch_custom_explicit_multi_renderer_pixels,
					sizeof(vertex_object_quad_batch_custom_explicit_multi_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 596, 364, 44, 26,
					vertex_object_quad_batch_custom_explicit_multi_raw_pixels,
					sizeof(vertex_object_quad_batch_custom_explicit_multi_raw_pixels)),
				"Renderer and raw explicit two-unit custom-Texture VO regions are readable");
			check(memcmp(
				vertex_object_quad_batch_custom_explicit_multi_renderer_pixels,
				vertex_object_quad_batch_custom_explicit_multi_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_multi_renderer_pixels)) == 0,
				"Renderer explicit two-unit custom-Texture VO matches historical pixels exactly");
			vertex_object_quad_batch_custom_explicit_multi_hash = hash_rgba(
				vertex_object_quad_batch_custom_explicit_multi_renderer_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_multi_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"explicit two-unit custom-Texture comparison restores clean state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_multi_renderer_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-multi-renderer")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 1u && nb_draws == legacy_draws_before + 1,
				"keep-current custom-Texture VO submits one two-unit Renderer draw without a native duplicate");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_multi_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-multi-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"profile-out keep-current two-unit custom-Texture VO remains one complete raw draw");
			memset(vertex_object_quad_batch_custom_current_multi_renderer_pixels,
				0xa5,
				sizeof(vertex_object_quad_batch_custom_current_multi_renderer_pixels));
			memset(vertex_object_quad_batch_custom_current_multi_raw_pixels,
				0x5a,
				sizeof(vertex_object_quad_batch_custom_current_multi_raw_pixels));
			check(read_window_region_bottom_up(window_height, 660, 364, 44, 26,
					vertex_object_quad_batch_custom_current_multi_renderer_pixels,
					sizeof(vertex_object_quad_batch_custom_current_multi_renderer_pixels)) &&
				read_window_region_bottom_up(window_height, 724, 364, 44, 26,
					vertex_object_quad_batch_custom_current_multi_raw_pixels,
					sizeof(vertex_object_quad_batch_custom_current_multi_raw_pixels)),
				"Renderer and raw keep-current two-unit custom-Texture VO regions are readable");
			check(memcmp(
				vertex_object_quad_batch_custom_current_multi_renderer_pixels,
				vertex_object_quad_batch_custom_current_multi_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_current_multi_renderer_pixels)) == 0,
				"Renderer keep-current two-unit custom-Texture VO matches historical pixels exactly");
			vertex_object_quad_batch_custom_current_multi_hash = hash_rgba(
				vertex_object_quad_batch_custom_current_multi_renderer_pixels,
				sizeof(vertex_object_quad_batch_custom_current_multi_renderer_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"keep-current two-unit custom-Texture comparison restores clean state");

		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_ambient_provenance_prepare,
			"=renderer-lua-vertex-object-quad-batch-custom-ambient-provenance-prepare"))
			renderer_compat_legacy_texture_provenance_reset();
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_ambient_provenance_miss,
			"=renderer-lua-vertex-object-quad-batch-custom-ambient-provenance-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"stale ambient provenance keeps explicit two-unit custom-Texture VO on one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);

		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_provenance_prepare,
			"=renderer-lua-vertex-object-quad-batch-custom-current-provenance-prepare"))
			renderer_compat_legacy_texture_provenance_reset();
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_provenance_miss,
			"=renderer-lua-vertex-object-quad-batch-custom-current-provenance-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"stale-provenance keep-current custom-Texture VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_candidate_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-candidate")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 6u && nb_draws == legacy_draws_before + 2,
				"candidate custom-white VO pairs one Renderer draw with one native twin and authoritative readback");
			vo_custom_candidate_identity = global_userdata(state,
				"__te4_lua_vo_custom_candidate");
			check(vo_custom_candidate_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_candidate_identity, &fbo_view) &&
				fbo_view.authoritative,
				"a fully paired custom-white candidate scope commits companion authority");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_candidate_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-candidate-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 2u && nb_draws == legacy_draws_before + 1,
				"profile-out custom-white candidate keeps discarded pass framing and one complete native draw");
			vo_custom_candidate_raw_identity = global_userdata(state,
				"__te4_lua_vo_custom_candidate_raw");
			check(vo_custom_candidate_raw_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_candidate_raw_identity, &fbo_view) &&
				!fbo_view.authoritative,
				"an unmatched raw custom-white candidate remains non-authoritative");
			memset(vertex_object_quad_batch_custom_candidate_pixels, 0xa5,
				sizeof(vertex_object_quad_batch_custom_candidate_pixels));
			memset(vertex_object_quad_batch_custom_candidate_raw_pixels, 0x5a,
				sizeof(vertex_object_quad_batch_custom_candidate_raw_pixels));
			check(read_global_png_rgba(state,
					"__te4_lua_vo_custom_candidate_png",
					vertex_object_quad_batch_custom_candidate_pixels, &png_size,
					&png_color_type) &&
				read_global_png_rgba(state,
					"__te4_lua_vo_custom_candidate_raw_png",
					vertex_object_quad_batch_custom_candidate_raw_pixels, NULL,
					NULL),
				"authoritative and raw custom-white candidate PNGs both decode as 2x2 RGBA");
			check(memcmp(vertex_object_quad_batch_custom_candidate_pixels,
				vertex_object_quad_batch_custom_candidate_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_candidate_pixels)) == 0,
				"authoritative custom-white candidate pixels match the complete native fallback exactly");
			vertex_object_quad_batch_custom_candidate_hash = hash_rgba(
				vertex_object_quad_batch_custom_candidate_pixels,
				sizeof(vertex_object_quad_batch_custom_candidate_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_candidate_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-candidate")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 6u && nb_draws == legacy_draws_before + 2,
				"candidate explicit custom-Texture VO pairs one Renderer draw with one native twin");
			vo_custom_explicit_candidate_identity = global_userdata(state,
				"__te4_lua_vo_custom_explicit_candidate");
			check(vo_custom_explicit_candidate_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_explicit_candidate_identity, &fbo_view) &&
				fbo_view.authoritative,
				"a fully paired explicit custom-Texture candidate commits companion authority");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_explicit_candidate_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-explicit-candidate-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 2u && nb_draws == legacy_draws_before + 1,
				"profile-out explicit custom-Texture candidate retains discarded framing and one native draw");
			vo_custom_explicit_candidate_raw_identity = global_userdata(state,
				"__te4_lua_vo_custom_explicit_candidate_raw");
			check(vo_custom_explicit_candidate_raw_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_explicit_candidate_raw_identity, &fbo_view) &&
				!fbo_view.authoritative,
				"an unmatched raw explicit custom-Texture candidate remains non-authoritative");
			memset(vertex_object_quad_batch_custom_explicit_candidate_pixels,
				0xa5, sizeof(vertex_object_quad_batch_custom_explicit_candidate_pixels));
			memset(vertex_object_quad_batch_custom_explicit_candidate_raw_pixels,
				0x5a, sizeof(vertex_object_quad_batch_custom_explicit_candidate_raw_pixels));
			check(read_global_png_rgba(state,
					"__te4_lua_vo_custom_explicit_candidate_png",
					vertex_object_quad_batch_custom_explicit_candidate_pixels,
					&png_size, &png_color_type) &&
				read_global_png_rgba(state,
					"__te4_lua_vo_custom_explicit_candidate_raw_png",
					vertex_object_quad_batch_custom_explicit_candidate_raw_pixels,
					NULL, NULL),
				"authoritative and raw explicit custom-Texture candidate PNGs decode as RGBA");
			check(memcmp(vertex_object_quad_batch_custom_explicit_candidate_pixels,
				vertex_object_quad_batch_custom_explicit_candidate_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_candidate_pixels)) == 0,
				"authoritative explicit custom-Texture candidate matches native fallback exactly");
			vertex_object_quad_batch_custom_explicit_candidate_hash = hash_rgba(
				vertex_object_quad_batch_custom_explicit_candidate_pixels,
				sizeof(vertex_object_quad_batch_custom_explicit_candidate_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_candidate_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-candidate")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 6u && nb_draws == legacy_draws_before + 2,
				"candidate keep-current custom-Texture VO pairs one Renderer draw with one native twin");
			vo_custom_current_candidate_identity = global_userdata(state,
				"__te4_lua_vo_custom_current_candidate");
			check(vo_custom_current_candidate_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_current_candidate_identity, &fbo_view) &&
				fbo_view.authoritative,
				"a fully paired keep-current custom-Texture candidate commits companion authority");
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_mark_shader_legacy_only(
				legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_current_candidate_raw_draw,
			"=renderer-lua-vertex-object-quad-batch-custom-current-candidate-raw")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 2u && nb_draws == legacy_draws_before + 1,
				"profile-out keep-current custom-Texture candidate retains discarded framing and one native draw");
			vo_custom_current_candidate_raw_identity = global_userdata(state,
				"__te4_lua_vo_custom_current_candidate_raw");
			check(vo_custom_current_candidate_raw_identity &&
				te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
					vo_custom_current_candidate_raw_identity, &fbo_view) &&
				!fbo_view.authoritative,
				"an unmatched raw keep-current custom-Texture candidate remains non-authoritative");
			memset(vertex_object_quad_batch_custom_current_candidate_pixels,
				0xa5, sizeof(vertex_object_quad_batch_custom_current_candidate_pixels));
			memset(vertex_object_quad_batch_custom_current_candidate_raw_pixels,
				0x5a, sizeof(vertex_object_quad_batch_custom_current_candidate_raw_pixels));
			check(read_global_png_rgba(state,
					"__te4_lua_vo_custom_current_candidate_png",
					vertex_object_quad_batch_custom_current_candidate_pixels,
					&png_size, &png_color_type) &&
				read_global_png_rgba(state,
					"__te4_lua_vo_custom_current_candidate_raw_png",
					vertex_object_quad_batch_custom_current_candidate_raw_pixels,
					NULL, NULL),
				"authoritative and raw keep-current custom-Texture candidate PNGs decode as RGBA");
			check(memcmp(vertex_object_quad_batch_custom_current_candidate_pixels,
				vertex_object_quad_batch_custom_current_candidate_raw_pixels,
				sizeof(vertex_object_quad_batch_custom_current_candidate_pixels)) == 0,
				"authoritative keep-current custom-Texture candidate matches native fallback exactly");
			vertex_object_quad_batch_custom_current_candidate_hash = hash_rgba(
				vertex_object_quad_batch_custom_current_candidate_pixels,
				sizeof(vertex_object_quad_batch_custom_current_candidate_pixels));
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_quad_batch_custom_profile_miss,
			"=renderer-lua-vertex-object-quad-batch-custom-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"custom-white VO with a sampler mapped outside unit zero remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		if (status == TE4_RENDERER_OK && run_lua(state,
			vertex_object_incomplete_profile_miss,
			"=renderer-lua-vertex-object-incomplete-profile-miss")) {
			check(te4_renderer_context_debug_executed_command_count(context) ==
					commands_before && nb_draws == legacy_draws_before + 1,
				"incomplete addPoint VO remains one complete native fallback");
		}
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"VO negative profiles restore clean window state");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
			164.0f, 8.0f, 4.0f, 4.0f);
		check(draw_path == 1 &&
			te4_renderer_context_debug_executed_command_count(context) ==
				commands_before + 2u &&
			nb_draws == legacy_draws_before + 1,
			"two worker paints coalesce to one Web Upload followed by one Renderer draw");

		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
			170.0f, 8.0f, 4.0f, 4.0f);
		check(draw_path == 1 &&
			te4_renderer_context_debug_executed_command_count(context) ==
				commands_before + 1u &&
			nb_draws == legacy_draws_before + 1,
			"an unchanged Web generation reuses its Texture and submits only Draw");

		te4_web_renderer_selftest_update_frame(web_frame, 2, 2,
			web_newest_bgra);
		status = te4_renderer_legacy_state_mark_shader_legacy_only(
			legacy_state);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
			176.0f, 8.0f, 4.0f, 4.0f);
		check(status == TE4_RENDERER_OK && draw_path == 0 &&
			te4_renderer_context_debug_executed_command_count(context) ==
				commands_before &&
			nb_draws == legacy_draws_before + 1,
			"a pending profile-out Web generation creates no partial Upload and one complete raw shadow draw");
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot);
		check(status == TE4_RENDERER_OK &&
			legacy_snapshot.texture_units[0].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY,
			"the raw Web shadow invalidates the resolved logical unit-zero binding");
		memset(web_renderer_scaled_pixels, 0xa5,
			sizeof(web_renderer_scaled_pixels));
		memset(web_raw_scaled_pixels, 0x5a,
			sizeof(web_raw_scaled_pixels));
		check(read_window_region_bottom_up(window_height, 170, 8, 4, 4,
			web_renderer_scaled_pixels,
			sizeof(web_renderer_scaled_pixels)) &&
			read_window_region_bottom_up(window_height, 176, 8, 4, 4,
				web_raw_scaled_pixels, sizeof(web_raw_scaled_pixels)),
			"Web Renderer and raw scaled regions are readable");
		check(memcmp(web_renderer_scaled_pixels, web_raw_scaled_pixels,
			sizeof(web_renderer_scaled_pixels)) == 0,
			"Web clamp-to-edge lowering matches legacy GL_CLAMP scaled pixels exactly");
		check(web_renderer_scaled_pixels[2] >
				web_renderer_scaled_pixels[0] &&
			web_renderer_scaled_pixels[2] >
				web_renderer_scaled_pixels[1] &&
			web_renderer_scaled_pixels[12] != 0 &&
			web_renderer_scaled_pixels[12] ==
				web_renderer_scaled_pixels[13] &&
			web_renderer_scaled_pixels[12] ==
				web_renderer_scaled_pixels[14] &&
			web_renderer_scaled_pixels[48] >
				web_renderer_scaled_pixels[49] &&
			web_renderer_scaled_pixels[48] >
				web_renderer_scaled_pixels[50] &&
			web_renderer_scaled_pixels[61] >
				web_renderer_scaled_pixels[60] &&
			web_renderer_scaled_pixels[61] >
				web_renderer_scaled_pixels[62],
			"Web BGRA upload preserves top-left browser orientation and scaled corners");
		web_scaled_hash = hash_rgba(web_renderer_scaled_pixels,
			sizeof(web_renderer_scaled_pixels));

		if (te4_renderer_context_is_frame_active(context))
			status = te4_renderer_context_end_frame(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Web fixture closes its first non-present frame");
		te4_web_renderer_context_will_destroy(context);
		if (status == TE4_RENDERER_OK) {
			te4_renderer_frame_desc rehydrate_frame_desc = {
				UINT64_C(9004), TE4_RENDERER_FALSE
			};

			status = te4_renderer_context_begin_frame(context,
				&rehydrate_frame_desc, &error);
		}
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_clear(context, &web_clear, &error);
		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_flush(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Web CPU snapshot survives the Renderer teardown hook");
		if (status == TE4_RENDERER_OK) {
			commands_before =
				te4_renderer_context_debug_executed_command_count(context);
			legacy_draws_before = nb_draws;
			draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
				182.0f, 8.0f, 4.0f, 4.0f);
			check(draw_path == 1 &&
				te4_renderer_context_debug_executed_command_count(context) ==
					commands_before + 2u &&
				nb_draws == legacy_draws_before + 1,
				"Web context rehydration recreates one Texture and reuploads the latest generation");
			memset(web_raw_scaled_pixels, 0x5a,
				sizeof(web_raw_scaled_pixels));
			check(read_window_region_bottom_up(window_height, 182, 8, 4, 4,
				web_raw_scaled_pixels, sizeof(web_raw_scaled_pixels)) &&
				memcmp(web_renderer_scaled_pixels, web_raw_scaled_pixels,
					sizeof(web_renderer_scaled_pixels)) == 0,
				"Web context rehydration preserves the retained CPU frame exactly");
		}

		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_set_target(legacy_state,
				te4_renderer_null_handle(), window_target_width,
				window_target_height, (float)window_target_width * 2.0f,
				(float)window_target_height * 2.0f);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
			188.0f, 8.0f, 2.0f, 2.0f);
		check(status == TE4_RENDERER_OK && draw_path == 0 &&
			te4_renderer_context_debug_executed_command_count(context) ==
				commands_before && nb_draws == legacy_draws_before + 1,
			"Web draw whose logical extent would physically minify falls back before any Renderer command");

		if (status == TE4_RENDERER_OK)
			status = configure_resolved_window_state(legacy_state,
				window_target_width, window_target_height);
		te4_web_renderer_selftest_close_frame(web_frame);
		commands_before =
			te4_renderer_context_debug_executed_command_count(context);
		legacy_draws_before = nb_draws;
		te4_web_renderer_selftest_update_frame(web_frame, 2, 2,
			web_older_bgra);
		draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
			192.0f, 8.0f, 2.0f, 2.0f);
		check(status == TE4_RENDERER_OK && draw_path == 0 &&
			te4_renderer_context_debug_executed_command_count(context) ==
				commands_before && nb_draws == legacy_draws_before,
			"Web close cancels a late update and leaves its tombstone non-drawable");
		web_frame = NULL;
		if (te4_renderer_context_is_frame_active(context))
			status = te4_renderer_context_end_frame(context, &error);
		check(status == TE4_RENDERER_OK,
			error.message[0] ? error.message :
				"Web CPU-frame fixture closes its Renderer frame");
	}
	run_map_keep_current_selftest(state, context, window_height);
	run_noise_gl_bounds_align_selftest(state, surface_mirror);
	te4_web_renderer_selftest_shutdown_frames();
	if (failures != 0) return 1;
	printf("renderer Lua facade selftest: ok "
		"(map=2x2/%016llx, fbo=2x2/%016llx, png=2x2/%016llx, "
		"window-png=2x2/%016llx, idle-window-png=2x2/%016llx, "
		"wait-presented=2x2/%016llx, sphere=40x40/%016llx, "
		"highlight-hex=36x28/%016llx, "
		"draw-quad-part=40x40/%016llx, "
		"draw-quad-part-explicit=40x40/%016llx, "
		"draw-quad-part-keep-current=40x40/%016llx, "
		"draw-quad=40x32/%016llx, "
		"draw-quad-explicit=40x32/%016llx, "
		"draw-quad-keep-current=40x32/%016llx, "
		"vo-quad-batch=44x26/%016llx, "
		"vo-quad-batch-explicit=44x26/%016llx, "
		"vo-quad-batch-keep-current=44x26/%016llx, "
		"vo-quad-batch-custom=44x26/%016llx, "
		"vo-quad-batch-custom-fbo=2x2/%016llx, "
		"vo-quad-batch-custom-explicit=44x26/%016llx, "
		"vo-quad-batch-custom-current=44x26/%016llx, "
		"vo-quad-batch-custom-explicit-multi=44x26/%016llx, "
		"vo-quad-batch-custom-current-multi=44x26/%016llx, "
		"vo-quad-batch-custom-explicit-fbo=2x2/%016llx, "
		"vo-quad-batch-custom-current-fbo=2x2/%016llx, "
		"web-scaled=4x4/%016llx, "
		"nested=4x2/%016llx)\n",
		(unsigned long long)surface_hash,
		(unsigned long long)fbo_hash,
		(unsigned long long)png_hash,
		(unsigned long long)window_png_hash,
		(unsigned long long)idle_window_png_hash,
		(unsigned long long)wait_presented_hash,
		(unsigned long long)sphere_hash,
		(unsigned long long)highlight_hex_hash,
		(unsigned long long)draw_quad_part_hash,
		(unsigned long long)draw_quad_part_explicit_hash,
		(unsigned long long)draw_quad_part_keep_current_hash,
		(unsigned long long)draw_quad_hash,
		(unsigned long long)draw_quad_explicit_hash,
		(unsigned long long)draw_quad_keep_current_hash,
		(unsigned long long)vertex_object_quad_batch_hash,
		(unsigned long long)vertex_object_quad_batch_explicit_hash,
		(unsigned long long)vertex_object_quad_batch_keep_current_hash,
		(unsigned long long)vertex_object_quad_batch_custom_hash,
		(unsigned long long)vertex_object_quad_batch_custom_candidate_hash,
		(unsigned long long)vertex_object_quad_batch_custom_explicit_hash,
		(unsigned long long)vertex_object_quad_batch_custom_current_hash,
		(unsigned long long)vertex_object_quad_batch_custom_explicit_multi_hash,
		(unsigned long long)vertex_object_quad_batch_custom_current_multi_hash,
		(unsigned long long)vertex_object_quad_batch_custom_explicit_candidate_hash,
		(unsigned long long)vertex_object_quad_batch_custom_current_candidate_hash,
		(unsigned long long)web_scaled_hash,
		(unsigned long long)nested_parent_hash);
	return 0;
}

int te4_renderer_run_non_gl_keep_current_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char setup_src[] =
		"local s = assert(core.display.newSurface(2, 2))\n"
		"s:erase(30, 180, 220, 255)\n"
		"local t = assert(s:glTexture(true, true))\n"
		"local vo = assert(core.display.newVO(4))\n"
		"vo:addQuad(1, 1, 1, 1, {0, 0, 0, 0}, {0, 8, 0, 1}, {8, 8, 1, 1}, {8, 0, 1, 0})\n"
		"__te4_non_gl_kc_s = s\n"
		"__te4_non_gl_kc_t = t\n"
		"__te4_non_gl_kc_vo = vo\n";
	static const char quad_explicit[] =
		"core.display.drawQuad(8, 36, 8, 8, 255, 255, 255, 255, __te4_non_gl_kc_t)\n";
	static const char quad_keep_current[] =
		"core.display.drawQuad(20, 36, 8, 8, 255, 255, 255, 255, true)\n";
	static const char vo_explicit[] =
		"__te4_non_gl_kc_vo:toScreen(32, 36, __te4_non_gl_kc_t)\n";
	static const char vo_keep_current[] =
		"__te4_non_gl_kc_vo:toScreen(44, 36, true)\n";
	static const char teardown_src[] =
		"__te4_non_gl_kc_vo = nil\n"
		"__te4_non_gl_kc_t = nil\n"
		"__te4_non_gl_kc_s = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const struct {
		const char *source;
		const char *label;
	} steps[] = {
		{ quad_explicit, "non-GL drawQuad(explicit)" },
		{ quad_keep_current, "non-GL drawQuad(keep_current)" },
		{ vo_explicit, "non-GL vo:toScreen(explicit)" },
		{ vo_keep_current, "non-GL vo:toScreen(keep_current)" },
	};
	te4_renderer_error error;
	size_t i;
	int saved_failures = failures;
	int ok = 1;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL keep_current selftest: invalid state or inactive frame\n");
		return 1;
	}
	if (!run_lua(state, setup_src, "=renderer-non-gl-kc-setup")) {
		failures = saved_failures;
		return 1;
	}
	memset(&error, 0, sizeof(error));
	if (te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] non-GL keep_current selftest: setup flush failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		ok = 0;
	}
	for (i = 0; ok && i < sizeof(steps) / sizeof(steps[0]); ++i) {
		size_t before = te4_renderer_context_debug_executed_command_count(context);
		size_t after;
		if (!run_lua(state, steps[i].source, steps[i].label)) {
			ok = 0;
			break;
		}
		after = te4_renderer_context_debug_executed_command_count(context);
		if (after <= before) {
			fprintf(stderr,
				"[RENDERER] non-GL keep_current selftest: %s submitted no commands "
				"(before=%zu, after=%zu)\n",
				steps[i].label, before, after);
			ok = 0;
			break;
		}
	}
	if (!run_lua(state, teardown_src, "=renderer-non-gl-kc-teardown"))
		ok = 0;
	failures = saved_failures;
	return ok ? 0 : 1;
}

int te4_renderer_run_non_gl_fbo_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char setup_src[] =
		"assert(core.display.newFBO(8, 8, 2) == nil, 'MRT FBO must return nil without native GL')\n"
		"assert(core.display.newFBO(0, 8) == nil, 'zero-width FBO must return nil without native GL')\n"
		"assert(core.display.newFBO(8, -1) == nil, 'negative-height FBO must return nil without native GL')\n"
		"local ys = assert(core.display.newSurface(2, 2))\n"
		"ys:erase(255, 220, 40, 255)\n"
		"local yt = assert(ys:glTexture(true, true))\n"
		"local fbo = assert(core.display.newFBO(8, 8))\n"
		"__te4_non_gl_fbo_ys = ys\n"
		"__te4_non_gl_fbo_yt = yt\n"
		"__te4_non_gl_fbo = fbo\n";
	/* Texture:toScreen() exercises the resolved FBO-target draw bridge. Use an
	 * asymmetric upper rectangle so Y-flip regressions are caught by readback. */
	static const char render_src[] =
		"__te4_non_gl_fbo:use(true, 1, 0, 1, 1)\n"
		"__te4_non_gl_fbo_yt:toScreen(1, 1, 3, 2)\n"
		"__te4_non_gl_fbo:use(false)\n";
	static const char readback_src[] =
		"local png = assert(__te4_non_gl_fbo:png(), 'FBO png readback returned nil')\n"
		"assert(type(png) == 'string' and #png > 8 and png:sub(1, 4) == '\\137PNG', 'FBO png readback must be a non-empty PNG')\n";
	static const char blit_src[] =
		"__te4_non_gl_fbo:toScreen(8, 48, 8, 8)\n";
	static const char bind_and_gc_src[] =
		"__te4_non_gl_fbo:bind(1)\n"
		"__te4_non_gl_fbo = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char post_gc_draw_src[] =
		"__te4_non_gl_fbo_yt:toScreen(20, 48, 8, 8)\n";
	static const char teardown_src[] =
		"__te4_non_gl_fbo = nil\n"
		"__te4_non_gl_fbo_yt = nil\n"
		"__te4_non_gl_fbo_ys = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	te4_renderer_error error;
	size_t before;
	size_t after;
	int saved_failures = failures;
	int ok = 1;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL FBO selftest: invalid state or inactive frame\n");
		return 1;
	}
	if (!run_lua(state, setup_src, "=renderer-non-gl-fbo-setup")) {
		(void)run_lua(state, teardown_src, "=renderer-non-gl-fbo-teardown");
		failures = saved_failures;
		return 1;
	}
	memset(&error, 0, sizeof(error));
	if (te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] non-GL FBO selftest: setup flush failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		ok = 0;
	}
	if (ok && !run_lua(state, render_src, "=renderer-non-gl-fbo-render"))
		ok = 0;
	if (ok && !run_lua(state, readback_src, "=renderer-non-gl-fbo-readback"))
		ok = 0;
	/* Batch 30c-1: verify builtin-white drawQuad & drawQuadPart (angle=180
	 * half-fan) render into an active FBO whose logical coords differ from its
	 * physical pixel extent, without touching the uncovered half. */
	if (ok) {
		static const char vc_fbo_src[] =
			"local f = assert(core.display.newFBO(16, 8, 1, 8, 4))\n"
			"__te4_non_gl_fbo_vc = f\n"
			"f:use(true, 0, 0, 100 / 255, 1)\n"
			"core.display.drawQuad(0, 0, 4, 4, 0, 255, 0, 255)\n"
			"core.display.drawQuadPart(4, 0, 4, 4, 180, 255, 0, 0, 128)\n"
			"f:use(false)\n";
		static const char vc_fbo_cleanup_src[] =
			"__te4_non_gl_fbo_vc = nil\n"
			"collectgarbage('collect')\n";
		if (!run_lua(state, vc_fbo_src, "=renderer-non-gl-fbo-vc")) {
			ok = 0;
		} else {
			uint8_t vc_rgba[16u * 8u * 4u];
			const void *vc_owner;
			lua_getglobal(state, "__te4_non_gl_fbo_vc");
			vc_owner = lua_touserdata(state, -1);
			lua_pop(state, 1);
			memset(vc_rgba, 0, sizeof(vc_rgba));
			memset(&error, 0, sizeof(error));
			if (!vc_owner ||
				te4_renderer_legacy_fbo_companion_readback_rgba8(
					renderer_legacy_fbo_companion(), vc_owner,
					vc_rgba, 16u * 4u, sizeof(vc_rgba), &error) !=
						TE4_RENDERER_OK) {
				fprintf(stderr,
					"[RENDERER] non-GL FBO selftest: drawQuad/Part FBO "
					"readback failed: %s\n",
					error.message[0] ? error.message : "no diagnostic");
				ok = 0;
			} else {
				/* row 4 (center vertically): x=4 in green quad, x=10 in
				 * red half-fan, x=14 in untouched blue right half. */
				const uint8_t *p_quad = &vc_rgba[(4u * 16u + 4u) * 4u];
				const uint8_t *p_fan_l = &vc_rgba[(4u * 16u + 10u) * 4u];
				const uint8_t *p_fan_r = &vc_rgba[(4u * 16u + 14u) * 4u];
				if (p_quad[0] > 4u || p_quad[1] < 250u ||
					p_quad[2] > 4u || p_quad[3] < 250u) {
					fprintf(stderr,
						"[RENDERER] non-GL FBO selftest: drawQuad mismatch "
						"got=(%u,%u,%u,%u) expected=(0,255,0,255)\n",
						p_quad[0], p_quad[1], p_quad[2], p_quad[3]);
					ok = 0;
				}
				if (p_fan_l[0] < 115u || p_fan_l[0] > 140u ||
					p_fan_l[1] > 4u ||
					p_fan_l[2] < 40u || p_fan_l[2] > 60u ||
					abs((int)p_fan_l[3] - 191) > 1) {
					fprintf(stderr,
						"[RENDERER] non-GL FBO selftest: drawQuadPart(180) "
						"left-half mismatch got=(%u,%u,%u,%u) "
						"expected~=(128,0,50,191)\n",
						p_fan_l[0], p_fan_l[1], p_fan_l[2], p_fan_l[3]);
					ok = 0;
				}
				if (p_fan_r[0] > 4u || p_fan_r[1] > 4u ||
					p_fan_r[2] < 96u || p_fan_r[2] > 104u ||
					p_fan_r[3] < 250u) {
					fprintf(stderr,
						"[RENDERER] non-GL FBO selftest: drawQuadPart(180) "
						"right-half modified got=(%u,%u,%u,%u) "
						"expected=(0,0,100,255)\n",
						p_fan_r[0], p_fan_r[1], p_fan_r[2], p_fan_r[3]);
					ok = 0;
				}
				if (ok) {
					printf("[selftest] non-gl fbo drawQuad/drawQuadPart: PASS\n");
					fflush(stdout);
				}
			}
		}
		(void)run_lua(state, vc_fbo_cleanup_src,
			"=renderer-non-gl-fbo-vc-cleanup");
	}
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, blit_src, "=renderer-non-gl-fbo-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL FBO selftest: fbo:toScreen submitted no commands "
					"(before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, bind_and_gc_src, "=renderer-non-gl-fbo-bind-gc"))
		ok = 0;
	if (ok) {
		te4_renderer_legacy_state_adapter *legacy_state =
			renderer_legacy_state();
		te4_renderer_legacy_state_snapshot legacy_snapshot;
		if (!legacy_state ||
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) != TE4_RENDERER_OK ||
			legacy_snapshot.texture_units[1].status !=
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
			fprintf(stderr,
				"[RENDERER] non-GL FBO selftest: fbo:bind(1)+GC left logical "
				"texture unit 1 bound\n");
			ok = 0;
		}
	}
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, post_gc_draw_src, "=renderer-non-gl-fbo-post-gc")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL FBO selftest: draw after fbo:bind(1)+GC "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (!run_lua(state, teardown_src, "=renderer-non-gl-fbo-teardown"))
		ok = 0;
	failures = saved_failures;
	return ok ? 0 : 1;
}

/* Legacy fan U is zero at the center and top midpoint, one at all
 * other rim vertices. In the first wedge U grows leftward. Elsewhere
 * it is the normalized distance from the center to the rectangular rim. */
static int expected_quad_blue(int x, int y, float pixel_center)
{
	float sx = x + pixel_center;
	if (y < 8) return sx >= 4 ? 255 : 0;
	if (y == 28 || y == 29) return fmodf(sx, 4) >= 2 ? 255 : 0;
	/* The 359-degree wedge ends at x = 4 sin(44 degrees). */
	if (y >= 20 && y < 24) return 4 - sx >= (4 - 2.778634f) / 2 ? 255 : 0;
	float half_width = y >= 30 ? 2 : 4;
	float half_height = half_width / 2;
	float dx = fmodf(sx, 2 * half_width) / half_width - 1;
	float dy = fmodf(y + pixel_center, 2 * half_height) / half_height - 1;
	float u = dx <= 0 && dy < dx ? -dx : fmaxf(fabsf(dx), fabsf(dy));
	return u >= 0.5f ? 255 : 0;
}

static int check_custom_quad_matrix(lua_State *state, te4_renderer_context *context)
{
	static const char source[] =
		"local d = core.display\n"
		"local surf = assert(d.newSurface(2,2))\n"
		"surf:erase(0,0,255,255)\n"
		"local aux = assert(surf:glTexture(true,true))\n"
		"local white = assert(d.newSurface(2,2))\n"
		"white:erase(255,255,255,255)\n"
		"local tex = assert(white:glTexture(true,true))\n"
		"local programs = {}\n"
		"for n=0,2 do\n"
		"  local source = '#version 120\\n'\n"
		"  if n>0 then source=source..'uniform sampler2D base;\\n' end\n"
		"  if n>1 then source=source..'uniform sampler2D aux;\\n' end\n"
		"  local expr = ({\n"
		"    'vec4(1.0,0.0,step(0.5,gl_TexCoord[0].x),1.0)',\n"
		"    'texture2D(base,gl_TexCoord[0].xy)*vec4(0.0,1.0,0.0,1.0)',\n"
		"    'texture2D(base,gl_TexCoord[0].xy)*texture2D(aux,gl_TexCoord[0].xy)'\n"
		"  })[n+1]\n"
		"  local fs = assert(core.shader.newShader(source..'void main(){ gl_FragColor = '..expr..'; }'))\n"
		"  local p = assert(core.shader.newProgram())\n"
		"  p:attach(__te4_non_gl_shader_vs)\n"
		"  p:attach(fs)\n"
		"  assert(p:compile())\n"
		"  if n>0 then p:paramTexture('base',0,false) end\n"
		"  if n>1 then p:paramTexture('aux',1,false) end\n"
		"  programs[n]=p\n"
		"end\n"
		"local function paint(window)\n"
		"  d.drawQuad(0,0,32,32,0,0,0,255)\n"
		"  aux:bind(1,false)\n"
		"  for n=0,2 do\n"
		"    local x=n*8\n"
		"    local p=programs[n]\n"
		"    p:use(true)\n"
		"    d.drawQuad(x,0,8,8,255,255,255,255)\n"
		"    for i,angle in ipairs{0,90,180,359,360} do\n"
		"      d.drawQuadPart(x,4+i*4,8,4,angle,255,255,255,255)\n"
		"    end\n"
		"    d.drawQuad(x,28,4,2,255,255,255,255,tex)\n"
		"    d.drawQuad(x+4,28,4,2,255,255,255,255,true)\n"
		"    d.drawQuadPart(x,30,4,2,0,255,255,255,255,tex)\n"
		"    d.drawQuadPart(x+4,30,4,2,0,255,255,255,255,true)\n"
		"    p:use(false)\n"
		"  end\n"
		"  programs[1]:use(true)\n"
		"  if window then d.glScissor(true,60,0,2,4) else d.glScissor(true,24,0,4,8) end\n"
		"  d.glMatrix(true)\n"
		"  d.glTranslate(32,0,0)\n"
		"  d.glRotate(90,0,0,1)\n"
		"  d.glScale(2,2,1)\n"
		"  d.drawQuadPart(0,0,4,4,0,255,255,255,255)\n"
		"  d.glScale()\n"
		"  d.glMatrix(false)\n"
		"  d.glScissor(false)\n"
		"  programs[1]:use(false)\n"
		"  __te4_non_gl_shader_bad:use(true)\n"
		"  d.drawQuad(0,0,32,32,255,255,255,255)\n"
		"  d.drawQuadPart(0,0,32,32,0,255,255,255,255)\n"
		"  __te4_non_gl_shader_bad:use(false)\n"
		"  d.drawQuad(24,24,8,8,255,255,0,255)\n"
		"end\n"
		"d.glMatrix(true) d.glTranslate(48,0,0) d.glScale(0.5,0.5,1)\n"
		"paint(true) d.glScale() d.glMatrix(false)\n"
		"__quad_targets={}\n"
		"for i=1,3 do\n"
		"  local f=assert(d.newFBO(64,64,1,32,32))\n"
		"  __quad_targets[i]=f\n"
		"  f:use(true,0,0,0,1)\n"
		"  paint()\n"
		"  if i==1 then f:use(false) elseif i==3 then f:use(false,__quad_targets[2]) end\n"
		"end\n"
		"__quad_targets[2]:use(false)\n";
	uint8_t pixels[64 * 64 * 4];
	te4_renderer_error error = {0};
	if (!run_lua(state, source, "=custom-quad-matrix")) return 0;
	/* Window, scaled map, full-size parent and nested child. */
	for (int target = 0; target < 4; ++target) {
		int scale = target ? 2 : 1;
		if (target) {
			lua_getglobal(state, "__quad_targets");
			lua_rawgeti(state, -1, target);
			const void *owner = lua_touserdata(state, -1);
			lua_pop(state, 2);
			if (te4_renderer_legacy_fbo_companion_readback_rgba8(
					renderer_legacy_fbo_companion(), owner, pixels, 256,
					sizeof(pixels), &error) != TE4_RENDERER_OK) goto failed;
		} else {
			te4_renderer_window_readback_desc rb = {0};
			if (te4_renderer_context_window_target_extent(context,
					&rb.target_width, &rb.target_height, &error) != TE4_RENDERER_OK)
				goto failed;
			rb.region.x = 48;
			rb.region.width = rb.region.height = 16;
			rb.region.depth = 1;
			rb.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			rb.row_pitch = 64;
			rb.pixels = pixels;
			rb.byte_count = 1024;
			if (te4_renderer_context_readback_window(context, &rb, &error)
					!= TE4_RENDERER_OK) goto failed;
		}
		int step = target ? 1 : 2;
		for (int x = 0; x < 32; x += step) {
			for (int y = 0; y < 32; y += step) {
				const uint8_t *px = pixels + 4 * (scale * y / step * (32 * scale / step) + scale * x / step);
				int r = 0, g = 0, b = 0;
				if (x >= 24) {
					if (y >= 24) r = g = 255;
					else if (x < 28 && y < 8) g = 255;
				} else {
					/* Sample fan interiors away from slanted edges. */
					if (y >= 20 && y < 24 && x % 8 >= 2 && x % 8 <= 4 &&
						!(target && y == 20 && x % 8 == 3)) continue;
					if (y < 12 || (y < 16 && (y >= 14 || x % 8 < 4)) ||
						(y < 20 && x % 8 < 4) || (y == 20 && x % 8 == 3) || y >= 28) {
						if (x < 8) {
							r = 255;
							b = expected_quad_blue(x, y, target ? 0.25f : 1.0f);
						} else if (x < 16) g = 255;
						else b = 255;
					}
				}
				if (px[0] != r || px[1] != g || px[2] != b || px[3] != 255) {
					fprintf(stderr, "quad target %d at %d,%d got %u,%u,%u,%u expected %d,%d,%d,255\n",
						target, x, y, px[0], px[1], px[2], px[3], r, g, b);
					return 0;
				}
			}
		}
	}
	return run_lua(state, "__quad_targets=nil", "=custom-quad-cleanup");
failed:
	fprintf(stderr, "custom quad readback failed: %s\n", error.message);
	return 0;
}

int te4_renderer_run_non_gl_shader_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char invalid_src[] =
		"assert(core.shader.active() == true, 'core.shader.active() must be true')\n"
		"assert(core.shader.active(4) == false, 'core.shader.active(4) must be false without native GL')\n"
		"local empty = assert(core.shader.newProgram())\n"
		"assert(not empty:compile(), 'empty shader program must fail compile without native GL')\n"
		"empty:use(true)\n"
		"empty:use(false)\n"
		"local bad_fs = assert(core.shader.newShader('not valid glsl !!!'))\n"
		"local bad = assert(core.shader.newProgram())\n"
		"bad:attach(bad_fs)\n"
		"assert(not bad:compile(), 'invalid shader program must fail compile without native GL')\n"
		"assert(bad:use('prewarm') == false)\n"
		"bad:paramNumber('missing', 1)\n"
		"bad:use(true)\n"
		"bad:use(false)\n"
		"bad:detach(bad_fs)\n"
		"__te4_non_gl_shader_bad = bad\n"
		"empty = nil\n"
		"bad_fs = nil\n"
		"bad = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char valid_setup_src[] =
		"local vs = assert(core.shader.newShader([[\n"
		"#version 120\n"
		"void main() {\n"
		"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
		"    gl_FrontColor = gl_Color;\n"
		"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
		"}\n"
		"]], true))\n"
		"local fs = assert(core.shader.newShader([[\n"
		"#version 120\n"
		"uniform sampler2D u_tex;\n"
		"uniform vec4 u_tint;\n"
		"void main() {\n"
		"    vec4 s = texture2D(u_tex, gl_TexCoord[0].xy);\n"
		"    gl_FragColor = vec4(s.rgb * u_tint.rgb, s.a * u_tint.a);\n"
		"}\n"
		"]]))\n"
		"local fs_red = assert(core.shader.newShader([[\n"
		"#version 120\n"
		"uniform sampler2D u_tex;\n"
		"void main() {\n"
		"    vec4 s = texture2D(u_tex, gl_TexCoord[0].xy);\n"
		"    gl_FragColor = vec4(1.0, 0.0, 0.0, s.a);\n"
		"}\n"
		"]]))\n"
		"local prog = assert(core.shader.newProgram())\n"
		"prog:attach(vs)\n"
		"prog:attach(fs)\n"
		"prog:detach(vs)\n"
		"prog:attach(vs)\n"
		"assert(prog:compile(), 'valid inline shader must compile without native GL')\n"
		"prog:paramTexture('u_tex', 0, false)\n"
		"prog:paramNumber4('u_tint', 1, 0, 0, 1)\n"
		"assert(type(prog.uniU_tint) == 'function', 'manifest fast uniform setter missing')\n"
		"prog:uniU_tint(0, 1, 0, 1)\n"
		"prog:use(true)\n"
		"prog:use(false)\n"
		"local src_fbo = assert(core.display.newFBO(4, 4))\n"
		"local scratch_fbo = assert(core.display.newFBO(4, 4))\n"
		"local final_fbo = assert(core.display.newFBO(4, 4))\n"
		"src_fbo:use(true, 1, 1, 1, 1)\n"
		"src_fbo:use(false)\n"
		"__te4_non_gl_shader_vs = vs\n"
		"__te4_non_gl_shader_fs = fs\n"
		"__te4_non_gl_shader_fs_red = fs_red\n"
		"__te4_non_gl_shader_prog = prog\n"
		"__te4_non_gl_shader_src = src_fbo\n"
		"__te4_non_gl_shader_scratch = scratch_fbo\n"
		"__te4_non_gl_shader_final = final_fbo\n";
	static const char sphere_chain_src[] =
		"local q = assert(core.display.newQuadratic())\n"
		"local s = assert(core.display.newSurface(2, 2))\n"
		"s:erase(200, 150, 100, 255)\n"
		"local tex = assert(s:glTexture(true, true))\n"
		"local map = assert(core.display.newFBO(1024, 1024, 1, 640, 640))\n"
		"map:use(true, 0, 0, 0, 1)\n"
		"core.display.glDepthTest(true)\n"
		"core.display.glMatrix(true)\n"
		"core.display.glTranslate(320, 320, 0)\n"
		"core.display.glRotate(120, 0, 1, 0)\n"
		"core.display.glRotate(300, 1, 0, 0)\n"
		"core.display.glRotate(37, 0, 0, 1)\n"
		"core.display.glColor(1, 1, 1, 1)\n"
		"tex:bind(0)\n"
		"q:sphere(300)\n"
		"q:sphere(304)\n"
		"core.display.glMatrix(false)\n"
		"core.display.glDepthTest(false)\n"
		"q:sphere(16) -- unsupported decoration must preserve both layers\n"
		"map:use(false)\n"
		"local full = assert(core.display.newFBO(2, 2))\n"
		"local scratch = assert(core.display.newFBO(2, 2))\n"
		"local final = assert(core.display.newFBO(2, 2))\n"
		"full:use(true, 0, 0, 0, 1)\n"
		"map:toScreen(0, 0, 2, 2)\n"
		"full:use(false)\n"
		"final:use(true, 0, 0, 0, 1)\n"
		"full:postEffects(scratch, final, 0, 0, 2, 2, __te4_non_gl_shader_prog)\n"
		"final:use(false)\n"
		"__sphere_png = assert(final:png())\n"
		"final:toScreen(60, 60, 2, 2)\n";
	static const char custom_blit_src[] =
		"__te4_non_gl_shader_src:toScreen(32, 48, 8, 8, __te4_non_gl_shader_prog)\n";
	static const char fallback_blit_src[] =
		"__te4_non_gl_shader_src:toScreen(44, 48, 8, 8, __te4_non_gl_shader_bad)\n";
	static const char wrong_ud_blit_src[] =
		"__te4_non_gl_shader_src:toScreen(8, 58, 4, 4, __te4_non_gl_shader_scratch)\n";
	static const char posteffects_ok_src[] =
		"__te4_non_gl_shader_final:use(true, 0, 0, 0, 0)\n"
		"__te4_non_gl_shader_src:postEffects(__te4_non_gl_shader_scratch,\n"
		"    __te4_non_gl_shader_final, 0, 0, 4, 4, __te4_non_gl_shader_prog)\n"
		"__te4_non_gl_shader_final:use(false)\n"
		"local png = assert(__te4_non_gl_shader_final:png(), 'resolved postEffects final png returned nil')\n"
		"assert(type(png) == 'string' and #png > 8 and png:sub(1, 4) == '\\137PNG')\n";
	static const char posteffects_ok_blit_src[] =
		"__te4_non_gl_shader_final:toScreen(16, 58, 4, 4)\n";
	static const char posteffects_fallback_prep_src[] =
		"__te4_non_gl_shader_scratch:use(true, 0, 0, 1, 1)\n"
		"__te4_non_gl_shader_scratch:use(false)\n"
		"__te4_non_gl_shader_final:use(true, 0, 0, 0, 0)\n";
	static const char posteffects_fallback_call_src[] =
		"__te4_non_gl_shader_src:postEffects(__te4_non_gl_shader_scratch,\n"
		"    __te4_non_gl_shader_final, 0, 0, 4, 4,\n"
		"    __te4_non_gl_shader_prog, __te4_non_gl_shader_bad,\n"
		"    __te4_non_gl_shader_prog)\n";
	static const char posteffects_fallback_check_src[] =
		"__te4_non_gl_shader_final:use(false)\n"
		"local final = assert(__te4_non_gl_shader_final:png(), 'degraded final FBO must remain authoritative')\n"
		"assert(type(final) == 'string' and #final > 8 and final:sub(1, 4) == '\\137PNG')\n"
		"local png = assert(__te4_non_gl_shader_src:png(), 'N39: source FBO png failed after postEffects fallback')\n"
		"assert(type(png) == 'string' and #png > 8 and png:sub(1, 4) == '\\137PNG')\n"
		"local spng = assert(__te4_non_gl_shader_scratch:png(), 'N40: scratch FBO png failed after postEffects fallback')\n"
		"assert(type(spng) == 'string' and #spng > 8 and spng:sub(1, 4) == '\\137PNG')\n";
	static const char post_fallback_blit_src[] =
		"__te4_non_gl_shader_src:toScreen(56, 48, 8, 8)\n";
	static const char post_fallback_scratch_blit_src[] =
		"__te4_non_gl_shader_scratch:toScreen(24, 58, 4, 4)\n";
	static const char m2_select_green_src[] =
		"__te4_non_gl_shader_prog:use(true)\n";
	static const char m2_blit_green_src[] =
		"__te4_non_gl_shader_src:toScreen(32, 58, 4, 4)\n";
	static const char m2_recompile_red_src[] =
		"__te4_non_gl_shader_prog:detach(__te4_non_gl_shader_fs)\n"
		"__te4_non_gl_shader_prog:attach(__te4_non_gl_shader_fs_red)\n"
		"assert(__te4_non_gl_shader_prog:compile(), 'M2: recompile selected program to red failed')\n"
		"__te4_non_gl_shader_prog:paramTexture('u_tex', 0, false)\n";
	static const char m2_blit_red_src[] =
		"__te4_non_gl_shader_src:toScreen(40, 58, 4, 4)\n";
	static const char m2_recompile_fail_src[] =
		"__te4_non_gl_shader_prog:detach(__te4_non_gl_shader_fs_red)\n"
		"assert(not __te4_non_gl_shader_prog:compile(), 'M2: expected recompile failure without fragment shader')\n";
	static const char m2_blit_fail_src[] =
		"__te4_non_gl_shader_src:toScreen(48, 58, 4, 4)\n";
	static const char m2_switch_bad_src[] =
		"__te4_non_gl_shader_prog:attach(__te4_non_gl_shader_fs_red)\n"
		"assert(__te4_non_gl_shader_prog:compile(), 'M2: recompile recovery failed')\n"
		"__te4_non_gl_shader_prog:paramTexture('u_tex', 0, false)\n"
		"__te4_non_gl_shader_bad:use(true)\n";
	static const char m2_blit_bad_src[] =
		"__te4_non_gl_shader_src:toScreen(56, 58, 4, 4)\n";
	static const char teardown_src[] =
		"if __te4_non_gl_shader_bad then __te4_non_gl_shader_bad:use(false) end\n"
		"if __te4_non_gl_shader_prog then __te4_non_gl_shader_prog:use(false) end\n"
		"__te4_non_gl_shader_bad = nil\n"
		"__te4_non_gl_shader_vs = nil\n"
		"__te4_non_gl_shader_fs = nil\n"
		"__te4_non_gl_shader_fs_red = nil\n"
		"__te4_non_gl_shader_prog = nil\n"
		"__te4_non_gl_shader_src = nil\n"
		"__te4_non_gl_shader_scratch = nil\n"
		"__te4_non_gl_shader_final = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	size_t before;
	size_t after;
	int saved_failures = failures;
	int ok = 1;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL shader selftest: invalid state or inactive frame\n");
		return 1;
	}
	if (!run_lua(state, invalid_src, "=renderer-non-gl-shader-invalid"))
		ok = 0;
	if (ok && !run_lua(state, valid_setup_src, "=renderer-non-gl-shader-setup"))
		ok = 0;
	if (ok) {
		te4_renderer_legacy_texture_draw_bridge *bridge = renderer_legacy_texture_draw_bridge();
		before = te4_renderer_legacy_texture_draw_bridge_pipeline_count(bridge);
		const char *warm = "assert(__te4_non_gl_shader_prog:use('prewarm'))";
		if (exit_engine || te4_renderer_context_is_failed(context) ||
			!run_lua(state, warm, "=prewarm") ||
			te4_renderer_legacy_texture_draw_bridge_pipeline_count(bridge) != before + 1 ||
			!run_lua(state, warm, "=prewarm-repeat") ||
			te4_renderer_legacy_texture_draw_bridge_pipeline_count(bridge) != before + 1)
			return 1;
		Uint64 start = SDL_GetTicksNS();
		if (!run_lua(state,
				"__te4_non_gl_shader_final:use(true,0,0,0,1)\n"
				"local variant = __te4_non_gl_shader_prog:clone() variant:use(true)\n"
				"core.display.drawQuad(0,0,4,4,255,255,255,255)\n"
				"variant:use(false)\n"
				"__te4_non_gl_shader_final:use(false)", "=prewarm-draw")) return 1;
		after = te4_renderer_legacy_texture_draw_bridge_pipeline_count(bridge);
		fprintf(stderr, "[RENDERER] prewarm pipelines=%zu/%zu/%zu draw_ms=%.3f\n",
			before, before + 1, after, (SDL_GetTicksNS() - start) / 1e6);
		uint8_t pixels[64];
		te4_renderer_error error = {0};
		lua_getglobal(state, "__te4_non_gl_shader_final");
		const void *owner = lua_touserdata(state, -1);
		lua_pop(state, 1);
		if (after != before + 1 || te4_renderer_legacy_fbo_companion_readback_rgba8(
				renderer_legacy_fbo_companion(), owner, pixels, 16, sizeof(pixels),
				&error) != TE4_RENDERER_OK) return 1;
		for (size_t i = 0; i < sizeof(pixels); i += 4)
			if (memcmp(pixels + i, "\x00\xff\x00\xff", 4)) return 1;
	}
	if (ok) ok = check_custom_quad_matrix(state, context);
	if (ok) {
		uint8_t pixels[16] = {0};
		size_t png_size = 0;
		uint8_t color_type = 0;
		if (!run_lua(state, sphere_chain_src, "=renderer-non-gl-sphere-chain") ||
			!read_global_png_rgba(state, "__sphere_png", pixels, &png_size, &color_type) ||
			pixels[1] != 150) {
			fprintf(stderr, "Non-GL sphere chain failed (green=%u)\n", pixels[1]);
			ok = 0;
		}
	}
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, custom_blit_src, "=renderer-non-gl-shader-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: custom fbo:toScreen "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, m2_select_green_src,
			"=renderer-non-gl-shader-select-before-local-fallback"))
		ok = 0;
	if (ok) {
		te4_renderer_legacy_shader_mode mode;
		te4_renderer_handle selected = te4_renderer_null_handle(), restored;

		if (!te4_renderer_legacy_state_get_shader(renderer_legacy_state(), &mode, &selected) ||
			mode != TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM) {
			fprintf(stderr, "expected a selected shader before local fallback\n");
			ok = 0;
		}
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, fallback_blit_src,
				"=renderer-non-gl-shader-fallback-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before ||
				!te4_renderer_legacy_state_get_shader(renderer_legacy_state(), &mode, &restored) ||
				mode != TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM ||
				!te4_renderer_handle_equal(selected, restored)) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: fallback fbo:toScreen "
					"failed to submit or restore shader (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, "__te4_non_gl_shader_prog:use(false)",
			"=renderer-non-gl-shader-deselect-after-local-fallback"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, wrong_ud_blit_src,
				"=renderer-non-gl-shader-wrong-ud-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: M1 wrong-userdata "
					"fbo:toScreen submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, posteffects_ok_src,
			"=renderer-non-gl-shader-posteffects-ok"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, posteffects_ok_blit_src,
				"=renderer-non-gl-shader-posteffects-ok-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: N41 final fbo:toScreen "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, posteffects_fallback_prep_src,
			"=renderer-non-gl-shader-posteffects-fallback-prep"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, posteffects_fallback_call_src,
				"=renderer-non-gl-shader-posteffects-fallback-call")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: N40 degraded postEffects "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, posteffects_fallback_check_src,
			"=renderer-non-gl-shader-posteffects-fallback-check"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, post_fallback_blit_src,
				"=renderer-non-gl-shader-post-fallback-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: N39 source fbo:toScreen "
					"submitted no commands after fallback (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, post_fallback_scratch_blit_src,
				"=renderer-non-gl-shader-post-fallback-scratch-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: N40 scratch fbo:toScreen "
					"submitted no commands after fallback (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, m2_select_green_src,
			"=renderer-non-gl-shader-m2-select-green"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, m2_blit_green_src,
				"=renderer-non-gl-shader-m2-blit-green")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: M2 selected green draw "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, m2_recompile_red_src,
			"=renderer-non-gl-shader-m2-recompile-red"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, m2_blit_red_src,
				"=renderer-non-gl-shader-m2-blit-red")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: M2 recompiled red draw "
					"submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, m2_recompile_fail_src,
			"=renderer-non-gl-shader-m2-recompile-fail"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, m2_blit_fail_src,
				"=renderer-non-gl-shader-m2-blit-fail")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: M2 draw after failed "
					"recompile submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, m2_switch_bad_src,
			"=renderer-non-gl-shader-m2-switch-bad"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, m2_blit_bad_src,
				"=renderer-non-gl-shader-m2-blit-bad")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL shader selftest: M2 draw after switching "
					"to bad program submitted no commands (before=%zu, after=%zu)\n",
					before, after);
				ok = 0;
			}
		}
	}
	if (!run_lua(state, teardown_src, "=renderer-non-gl-shader-teardown"))
		ok = 0;
	failures = saved_failures;
	return ok ? 0 : 1;
}

static int run_non_gl_map_batch33_regressions(lua_State *state)
{
	static const char setup_src[] =
		"local sa = assert(core.display.newSurface(2, 2))\n"
		"sa:erase(0, 255, 0, 255)\n"
		"local ta = assert(sa:glTexture(true, true))\n"
		"local sb = assert(core.display.newSurface(2, 2))\n"
		"sb:erase(0, 0, 255, 255)\n"
		"local tb = assert(sb:glTexture(true, true))\n"
		"local sc = assert(core.display.newSurface(2, 2))\n"
		"sc:erase(255, 0, 0, 255)\n"
		"local tc = assert(sc:glTexture(true, true))\n"
		"__b33_sa, __b33_ta = sa, ta\n"
		"__b33_sb, __b33_tb = sb, tb\n"
		"__b33_sc, __b33_tc = sc, tc\n"
		"__b33_fbo = assert(core.display.newFBO(24, 4))\n";
	/* M1: object display callback (A -> cb binds B on u0, C on u1 -> A on u0). */
	static const char m1_obj_src[] =
		"local m = assert(core.map.newMap(2, 1, 0, 0, 2, 1, 8, 4, 1, 0))\n"
		"m:setShown(1, 1, 1, 1)\n"
		"local mo0 = assert(core.map.newObject(301, 2, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo0:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"mo0:texture(1, __b33_ta, false, 1, 1, 0, 0)\n"
		"mo0:displayCallback(function()\n"
		"  __b33_tb:bind(0, false)\n"
		"  __b33_tc:bind(1, false)\n"
		"end)\n"
		"local mo1 = assert(core.map.newObject(302, 2, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo1:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"mo1:texture(1, __b33_ta, false, 1, 1, 0, 0)\n"
		"m:setGrid(0, 0, {mo0})\n"
		"m:setGrid(1, 0, {mo1})\n"
		"m:setSeen(0, 0, 1)\n"
		"m:setSeen(1, 0, 1)\n"
		"__b33_m = m\n"
		"__b33_fbo:use(true, 0, 0, 0, 1)\n"
		"m:toScreen(0, 0, 0, true, false, nil)\n";
	/* M1: z-callback (A on z0 -> zCallback binds B on u0, C on u1 -> A on z1). */
	static const char m1_z_src[] =
		"local m = assert(core.map.newMap(2, 1, 0, 0, 2, 1, 8, 4, 2, 0))\n"
		"m:setShown(1, 1, 1, 1)\n"
		"local mo0 = assert(core.map.newObject(303, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo0:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"local mo1 = assert(core.map.newObject(304, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo1:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"m:setGrid(0, 0, {mo0})\n"
		"m:setGrid(1, 0, {[2] = mo1})\n"
		"m:setSeen(0, 0, 1)\n"
		"m:setSeen(1, 0, 1)\n"
		"m:zCallback(0, function()\n"
		"  __b33_tb:bind(0, false)\n"
		"  __b33_tc:bind(1, false)\n"
		"end)\n"
		"__b33_m = m\n"
		"__b33_fbo:use(true, 0, 0, 0, 1)\n"
		"m:toScreen(0, 0, 0, true, false, nil)\n";
	/* M2: finite animation completion mixed with normal same-texture tile. */
	static const char m2_anim_src[] =
		"local m = assert(core.map.newMap(2, 1, 0, 0, 2, 1, 8, 4, 1, 0))\n"
		"m:setShown(1, 1, 1, 1)\n"
		"local mo_anim = assert(core.map.newObject(305, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_anim:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"mo_anim:setAnim(1, 2, 1, 0)\n"
		"local mo_norm = assert(core.map.newObject(306, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_norm:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"m:setGrid(0, 0, {mo_anim})\n"
		"m:setGrid(1, 0, {mo_norm})\n"
		"m:setSeen(0, 0, 1)\n"
		"m:setSeen(1, 0, 1)\n"
		"__b33_m = m\n"
		"__b33_fbo:use(true, 0, 0, 0, 1)\n"
		"m:toScreen(0, 0, 1, true, false, nil)\n";
	/* N173: A/B/A coalesced as A/A then B must restore logical unit 0 to A. */
	static const char n173_aba_src[] =
		"local m = assert(core.map.newMap(3, 1, 0, 0, 3, 1, 8, 4, 1, 0))\n"
		"m:setShown(1, 1, 1, 1)\n"
		"local ma0 = assert(core.map.newObject(307, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"ma0:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"local mb1 = assert(core.map.newObject(308, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mb1:texture(0, __b33_tb, false, 1, 1, 0, 0)\n"
		"local ma2 = assert(core.map.newObject(309, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"ma2:texture(0, __b33_ta, false, 1, 1, 0, 0)\n"
		"m:setGrid(0, 0, {ma0})\n"
		"m:setGrid(1, 0, {mb1})\n"
		"m:setGrid(2, 0, {ma2})\n"
		"m:setSeen(0, 0, 1)\n"
		"m:setSeen(1, 0, 1)\n"
		"m:setSeen(2, 0, 1)\n"
		"__b33_m = m\n"
		"__b33_fbo:use(true, 0, 0, 0, 1)\n"
		"m:toScreen(0, 0, 0, true, false, nil)\n";
	static const char end_fbo_src[] = "__b33_fbo:use(false)\n";
	static const char cleanup_src[] =
		"__b33_m = nil; __b33_fbo = nil\n"
		"__b33_sa, __b33_ta, __b33_sb, __b33_tb, __b33_sc, __b33_tc = nil\n"
		"collectgarbage('collect'); collectgarbage('collect')\n";
	te4_renderer_legacy_surface_mirror *mirror = renderer_legacy_surface_mirror();
	te4_renderer_legacy_state_adapter *adapter = renderer_legacy_state();
	te4_renderer_legacy_fbo_companion *fbo_comp = renderer_legacy_fbo_companion();
	te4_renderer_legacy_surface_view va, vb, vc;
	te4_renderer_legacy_state_snapshot snap;
	te4_renderer_legacy_fbo_view fview;
	te4_renderer_error error;
	const void *owner_a = NULL, *owner_b = NULL, *owner_c = NULL, *fbo_owner = NULL;
	uint8_t rgba[24u * 4u * 4u];
	int ok = 1;

	if (!run_lua(state, setup_src, "=b33-map-setup")) return 0;
	lua_getglobal(state, "__b33_ta"); owner_a = lua_touserdata(state, -1); lua_pop(state, 1);
	lua_getglobal(state, "__b33_tb"); owner_b = lua_touserdata(state, -1); lua_pop(state, 1);
	lua_getglobal(state, "__b33_tc"); owner_c = lua_touserdata(state, -1); lua_pop(state, 1);
	lua_getglobal(state, "__b33_fbo"); fbo_owner = lua_touserdata(state, -1); lua_pop(state, 1);
	if (!owner_a || !owner_b || !owner_c || !fbo_owner ||
		!te4_renderer_legacy_surface_mirror_lookup(mirror, owner_a, &va) ||
		!te4_renderer_legacy_surface_mirror_lookup(mirror, owner_b, &vb) ||
		!te4_renderer_legacy_surface_mirror_lookup(mirror, owner_c, &vc)) {
		fprintf(stderr, "[RENDERER] b33 map selftest: failed to resolve test mirrors\n");
		(void)run_lua(state, cleanup_src, "=b33-map-cleanup");
		return 0;
	}
	(void)vb;

	/* 1. M1 object callback */
	if (!run_lua(state, m1_obj_src, "=b33-m1-obj") ||
		te4_renderer_legacy_state_snapshot_current(adapter, &snap) != TE4_RENDERER_OK ||
		snap.texture_units[0].status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
		!te4_renderer_handle_equal(snap.texture_units[0].binding.view.texture, va.view.texture) ||
		snap.texture_units[1].status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
		fprintf(stderr, "[RENDERER] b33 map selftest: M1 object callback failed to restore A and clear auxiliary units\n");
		ok = 0;
	}
	if (!run_lua(state, end_fbo_src, "=b33-m1-obj-end")) ok = 0;
	if (ok) {
		memset(&error, 0, sizeof(error));
		if (te4_renderer_legacy_fbo_companion_readback_rgba8(fbo_comp, fbo_owner,
				rgba, 24u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK) {
			fprintf(stderr, "[RENDERER] b33 map selftest: M1 obj readback failed: %s\n", error.message);
			ok = 0;
		} else {
			const uint8_t *p0 = &rgba[(2u * 24u + 4u) * 4u];
			const uint8_t *p1 = &rgba[(2u * 24u + 12u) * 4u];
			if (p0[1] < 250u || p1[1] < 250u || p1[2] > 5u) {
				fprintf(stderr, "[RENDERER] b33 map selftest: M1 obj pixel mismatch p0=(%u,%u,%u) p1=(%u,%u,%u)\n",
					p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
				ok = 0;
			}
		}
	}

	/* 2. M1 z-callback */
	if (ok) {
		if (!run_lua(state, m1_z_src, "=b33-m1-z") ||
			te4_renderer_legacy_state_snapshot_current(adapter, &snap) != TE4_RENDERER_OK ||
			snap.texture_units[0].status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
			!te4_renderer_handle_equal(snap.texture_units[0].binding.view.texture, va.view.texture) ||
			snap.texture_units[1].status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
			!te4_renderer_handle_equal(snap.texture_units[1].binding.view.texture, vc.view.texture)) {
			fprintf(stderr, "[RENDERER] b33 map selftest: M1 z-callback u0/u1 snapshot mismatch\n");
			ok = 0;
		}
		if (!run_lua(state, end_fbo_src, "=b33-m1-z-end")) ok = 0;
		if (ok) {
			memset(&error, 0, sizeof(error));
			if (te4_renderer_legacy_fbo_companion_readback_rgba8(fbo_comp, fbo_owner,
					rgba, 24u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK ||
				rgba[(2u * 24u + 12u) * 4u + 1u] < 250u) {
				fprintf(stderr, "[RENDERER] b33 map selftest: M1 z-callback pixel mismatch\n");
				ok = 0;
			}
		}
	}

	/* Repeat M1 with an empty prefix and a real object callback at z=1.
	 * Its writes must be observed by this layer and the remaining suffix. */
	if (ok) {
		static const char prefix_src[] =
			"local m = core.map.newMap(2,1,0,0,2,1,8,4,3,0)\n"
			"m:setShown(1,1,1,1)\n"
			"local a = core.map.newObject(310,1,true,false,false,0,0,1,1,1)\n"
			"local b = core.map.newObject(311,1,true,false,false,0,0,1,1,1)\n"
			"a:texture(0,__b33_ta,false,1,1,0,0)\n"
			"b:texture(0,__b33_ta,false,1,1,0,0)\n"
			"m:setGrid(0,0,{a}); m:setGrid(1,0,{[2]=b})\n"
			"m:setSeen(0,0,1); m:setSeen(1,0,1)\n"
			"local order, prev = '', {}\n"
			"local function cb(z,k,f) assert(k==2 and f==prev); order=order..z; return true end\n"
			"local key = assert(m:zCallback(0,cb,m.toScreen,m.getScroll))\n"
			"m:zCallback(1,cb); m:zCallback(2,cb)\n"
			"assert(not pcall(m.zCallback,m,3,cb))\n"
			"b:displayCallback(function() order=order..'b'; return true end)\n"
			"__b33_fbo:use(true,0,0,0,1)\n"
			"m:toScreen(0,0,2,true,false,prev,key,cb,3)\n"
			"assert(order=='b12',order)\n"
			"__b33_m=m\n";
		if (!run_lua(state, prefix_src, "=map-z-prefix") ||
			!run_lua(state, end_fbo_src, "=map-z-prefix-end") ||
			te4_renderer_legacy_fbo_companion_readback_rgba8(fbo_comp, fbo_owner,
				rgba, 24u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK ||
			rgba[(2u * 24u + 4u) * 4u + 1u] < 250u ||
			rgba[(2u * 24u + 12u) * 4u + 1u] < 250u) {
			fprintf(stderr, "[RENDERER] map z prefix order or readback failed\n");
			ok = 0;
		}
	}

	/* 3. M2 finite animation completion + same-texture normal tile */
	if (ok) {
		if (!run_lua(state, m2_anim_src, "=b33-m2-anim") ||
			!run_lua(state, end_fbo_src, "=b33-m2-anim-end")) {
			fprintf(stderr, "[RENDERER] b33 map selftest: M2 anim Lua failed\n");
			ok = 0;
		} else if (!te4_renderer_legacy_fbo_companion_lookup(fbo_comp, fbo_owner,
				&fview) || !fview.authoritative) {
			fprintf(stderr, "[RENDERER] b33 map selftest: M2 anim completion dropped FBO authority\n");
			ok = 0;
		}
		if (ok) {
			memset(&error, 0, sizeof(error));
			if (te4_renderer_legacy_fbo_companion_readback_rgba8(fbo_comp, fbo_owner,
					rgba, 24u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK ||
				rgba[(2u * 24u + 4u) * 4u + 1u] < 250u ||
				rgba[(2u * 24u + 12u) * 4u + 1u] < 250u) {
				fprintf(stderr, "[RENDERER] b33 map selftest: M2 anim pixel mismatch\n");
				ok = 0;
			}
		}
	}

	/* 4. N173 A/B/A final logical unit 0 binding order */
	if (ok) {
		if (!run_lua(state, n173_aba_src, "=b33-n173-aba") ||
			te4_renderer_legacy_state_snapshot_current(adapter, &snap) != TE4_RENDERER_OK ||
			snap.texture_units[0].status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
			!te4_renderer_handle_equal(snap.texture_units[0].binding.view.texture, va.view.texture)) {
			fprintf(stderr, "[RENDERER] b33 map selftest: N173 A/B/A did not restore unit 0 to A\n");
			ok = 0;
		}
		if (!run_lua(state, end_fbo_src, "=b33-n173-aba-end")) ok = 0;
		if (ok) {
			memset(&error, 0, sizeof(error));
			if (te4_renderer_legacy_fbo_companion_readback_rgba8(fbo_comp, fbo_owner,
					rgba, 24u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK ||
				rgba[(2u * 24u + 4u) * 4u + 1u] < 250u ||
				rgba[(2u * 24u + 12u) * 4u + 2u] < 250u ||
				rgba[(2u * 24u + 20u) * 4u + 1u] < 250u) {
				fprintf(stderr, "[RENDERER] b33 map selftest: N173 A/B/A pixel mismatch\n");
				ok = 0;
			}
		}
	}

	(void)run_lua(state, cleanup_src, "=b33-map-cleanup");
	if (ok) {
		printf("[selftest] non-gl map Batch 33 M1/M2/N173: PASS\n");
		fflush(stdout);
	}
	return ok;
}

int te4_renderer_run_non_gl_map_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char setup_src[] =
		"local sa = assert(core.display.newSurface(2, 2))\n"
		"sa:erase(255, 128, 0, 255)\n"
		"local ta = assert(sa:glTexture(true, true))\n"
		"local sb = assert(core.display.newSurface(2, 2))\n"
		"sb:erase(128, 0, 255, 255)\n"
		"local tb = assert(sb:glTexture(true, true))\n"
		"local mo_a = assert(core.map.newObject(101, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_a:texture(0, ta, false, 1, 1, 0, 0)\n"
		"mo_a:minimap(64, 220, 160)\n"
		"local mo_b = assert(core.map.newObject(102, 1, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_b:texture(0, tb, false, 1, 1, 0, 0)\n"
		"local m = assert(core.map.newMap(2, 1, 0, 0, 2, 1, 4, 4, 1, 0))\n"
		"m:setShown(1, 1, 1, 1)\n"
		"m:setObscure(0.5, 0.5, 0.5, 1)\n"
		"m:setGrid(0, 0, {mo_a})\n"
		"m:setGrid(1, 0, {mo_b})\n"
		"m:setSeen(0, 0, 1)\n"
		"m:setSeen(1, 0, 1)\n"
		"m:setupMiniMapGridSize(4)\n"
		"local mb = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
		"mb:setSeen(0, 0, 1)\n"
		"mb:updateSeensTexture()\n"
		"mb:bindSeensTexture(1)\n"
		"mb = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n"
		"__te4_non_gl_map_sa = sa\n"
		"__te4_non_gl_map_ta = ta\n"
		"__te4_non_gl_map_sb = sb\n"
		"__te4_non_gl_map_tb = tb\n"
		"__te4_non_gl_map_mo_a = mo_a\n"
		"__te4_non_gl_map_mo_b = mo_b\n"
		"__te4_non_gl_map_m = m\n";
	static const char setup_post_mb_gc_src[] =
		"local m = __te4_non_gl_map_m\n"
		"m:updateSeensTexture()\n"
		"m:bindSeensTexture(0)\n"
		"local ml = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
		"ml:setupGridLines(2, 0, 1, 1, 1)\n"
		"local seens_fbo = assert(core.display.newFBO(4, 4))\n"
		"seens_fbo:use(true, 1, 0, 0, 1)\n"
		"seens_fbo:use(false)\n"
		"local mu = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
		"mu:setShown(1, 1, 1, 1)\n"
		"mu:setObscure(0, 0, 0, 0)\n"
		"mu:updateSeensTexture()\n"
		"local seens_fbo_u = assert(core.display.newFBO(4, 4))\n"
		"seens_fbo_u:use(true, 0, 1, 0, 1)\n"
		"mu:drawSeensTexture(0, 0)\n"
		"seens_fbo_u:use(false)\n"
		"__te4_non_gl_map_ml = ml\n"
		"__te4_non_gl_map_mu = mu\n"
		"__te4_non_gl_map_seens_fbo = seens_fbo\n"
		"__te4_non_gl_map_seens_fbo_u = seens_fbo_u\n";
	static const char overlay_src[] =
		"local overlay = assert(core.map.newObject(306, 0, true, false, false, 0, 0, 1, 1, 1))\n"
		"local calls = 0\n"
		"overlay:displayCallback(function() calls = calls + 1 end)\n"
		"core.map.mapObjectsToScreen(8, 28, 4, 4, 1, true, true, overlay)\n"
		"assert(calls == 1, 'textureless overlay callback must run once')\n";
	static const char mo_toscreen_src[] =
		"core.map.mapObjectsToScreen(8, 28, 4, 4, 1, false, true, __te4_non_gl_map_mo_a)\n";
	static const char map_toscreen_src[] =
		"__te4_non_gl_map_m:toScreen(16, 28, 0, false, false, nil)\n";
	static const char seens_begin_src[] =
		"__te4_non_gl_map_seens_fbo:use(true, 0, 1, 0, 1)\n";
	static const char seens_draw_src[] =
		"__te4_non_gl_map_m:drawSeensTexture(0, 0)\n";
	static const char seens_end_src[] =
		"__te4_non_gl_map_seens_fbo:use(false)\n";
	static const char seens_blit_visible_src[] =
		"__te4_non_gl_map_seens_fbo:toScreen(26, 28, 4, 4)\n";
	static const char seens_fog_prefill_src[] =
		"__te4_non_gl_map_seens_fbo:toScreen(0, 28, 4, 4)\n";
	static const char seens_blit_fog_src[] =
		"__te4_non_gl_map_seens_fbo_u:toScreen(0, 28, 4, 4)\n";
	static const char minimap_src[] =
		"__te4_non_gl_map_m:toScreenMiniMap(32, 28, 0, 0, 1, 1, 1)\n";
	static const char line_grids_src[] =
		"__te4_non_gl_map_ml:toScreenLineGrids(40, 28, nil)\n";
	static const char bake_src[] =
		"assert(core.map.mapObjectsToTexture(0, 4, __te4_non_gl_map_mo_b) == nil,\n"
		"    'zero-width mapObjectsToTexture must return nil without native GL')\n"
		"__te4_non_gl_map_baked = assert(core.map.mapObjectsToTexture(4, 4, __te4_non_gl_map_mo_b),\n"
		"    'mapObjectsToTexture returned nil without native GL')\n";
	static const char bake_blit_src[] =
		"__te4_non_gl_map_baked:toScreen(48, 28, 4, 4)\n";
	static const char line_grids_kc_noop_src[] =
		"__te4_non_gl_map_ml:toScreenLineGrids(56, 28, true)\n";
	static const char m1_fbo_fallback_src[] =
		"local fb = assert(core.display.newFBO(4, 4))\n"
		"fb:use(true, 1, 1, 0, 1)\n"
		"__te4_non_gl_map_ml:toScreenLineGrids(0, 0, true)\n"
		"fb:use(false)\n"
		"assert(fb:png(), 'optional grid fallback lost FBO authority')\n"
		"__te4_non_gl_map_m1_fb = fb\n";
	static const char m1_fbo_fallback_blit_src[] =
		"__te4_non_gl_map_m1_fb:toScreen(0, 34, 4, 4)\n";
	static const char m2_setup_and_toscreen_src[] =
		"local vs = assert(core.shader.newShader([[\n"
		"#version 120\n"
		"void main() {\n"
		"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
		"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
		"}\n"
		"]], true))\n"
		"local fs = assert(core.shader.newShader([[\n"
		"#version 120\n"
		"uniform sampler2D u_tex1;\n"
		"void main() {\n"
		"    gl_FragColor = texture2D(u_tex1, gl_TexCoord[0].xy);\n"
		"}\n"
		"]]))\n"
		"local prog = assert(core.shader.newProgram())\n"
		"prog:attach(vs)\n"
		"prog:attach(fs)\n"
		"assert(prog:compile(), 'M2: unit-1 test shader must compile')\n"
		"prog:paramTexture('u_tex1', 1, false)\n"
		"__te4_non_gl_map_ta:bind(1)\n"
		"local mo_ab = assert(core.map.newObject(201, 2, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_ab:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
		"mo_ab:texture(1, __te4_non_gl_map_tb, false, 1, 1, 0, 0)\n"
		"local mm = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
		"mm:setShown(1, 1, 1, 1)\n"
		"mm:setGrid(0, 0, {mo_ab})\n"
		"mm:setSeen(0, 0, 1)\n"
		"mm:toScreen(64, 64, 0, false, false, nil)\n"
		"local child = assert(core.map.newObject(203, 2, true, false, false, 0, 0, 1, 1, 1))\n"
		"child:texture(0, __te4_non_gl_map_tb, false, 1, 1, 0, 0)\n"
		"child:texture(1, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
		"child:shader(prog); mo_ab:chain(child)\n"
		"local next_layer = assert(core.map.newObject(204, 1, true, false, false, 1, 0, 1, 1, 1))\n"
		"next_layer:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
		"next_layer:shader(prog); child:chain(next_layer)\n"
		"__aura_fb = assert(core.display.newFBO(8, 4))\n"
		"__aura_fb:use(true, 1, 1, 1, 1)\n"
		"mm:toScreen(0, 0, 0, false, false, nil)\n"
		"__aura_fb:use(false)\n"
		"__te4_non_gl_map_m2_prog = prog\n"
		"__te4_non_gl_map_m2_mm = mm\n"
		"__te4_non_gl_map_m2_mo_ab = mo_ab\n";
	static const char m3_default_fbo_blit_src[] =
		"__te4_non_gl_map_seens_fbo:toScreen(0, 56, 4, 4)\n";
	static const char m2_blit_purple_src[] =
		"__te4_non_gl_map_tb:bind(1)\n"
		"__te4_non_gl_map_seens_fbo:toScreen(0, 40, 4, 4, __te4_non_gl_map_m2_prog)\n";
	static const char m2_mo_switch_orange_src[] =
		"local mo_ba = assert(core.map.newObject(202, 2, true, false, false, 0, 0, 1, 1, 1))\n"
		"mo_ba:texture(0, __te4_non_gl_map_tb, false, 1, 1, 0, 0)\n"
		"mo_ba:texture(1, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
		"core.map.mapObjectsToScreen(64, 64, 4, 4, 1, false, true, mo_ba)\n"
		"__te4_non_gl_map_m2_mo_ba = mo_ba\n";
	static const char m2_blit_orange_src[] =
		"__te4_non_gl_map_seens_fbo:toScreen(0, 48, 4, 4, __te4_non_gl_map_m2_prog)\n";
	static const char b26_mo_shader_begin_src[] =
		"local fb = assert(core.display.newFBO(4, 4))\n"
		"__te4_non_gl_map_m2_mo_ba:shader(__te4_non_gl_map_m2_prog)\n"
		"fb:use(true, 0, 0, 0, 1)\n"
		"__te4_non_gl_map_b26_fb = fb\n";
	static const char b26_mo_shader_draw_src[] =
		"core.map.mapObjectsToScreen(0, 0, 4, 4, 1, false, true, __te4_non_gl_map_m2_mo_ba)\n";
	static const char b26_mo_shader_end_src[] =
		"__te4_non_gl_map_b26_fb:use(false)\n"
		"assert(__te4_non_gl_map_b26_fb:png() ~= nil, 'B26: non-GL custom-shader 2-texture mapObjectsToScreen must stay authoritative')\n";
	static const char b28_zscale_begin_src[] =
		"local fb = __te4_non_gl_map_b28_fb or assert(core.display.newFBO(4, 4))\n"
		"fb:use(true, 0, 0, 0, 1)\n"
		"__te4_non_gl_map_b28_fb = fb\n";
	static const char b28_zscale_half_draw_src[] =
		"core.display.glPush()\n"
		"core.display.glScale(0.5, 0.5, 0.5)\n"
		"core.map.mapObjectsToScreen(0, 0, 4, 4, 1, false, true, __te4_non_gl_map_mo_a)\n"
		"core.display.glPop()\n";
	static const char b28_zscale_up_draw_src[] =
		"core.display.glPush()\n"
		"core.display.glScale(1.5, 1.5, 1.5)\n"
		"core.map.mapObjectsToScreen(0, 0, 4, 4, 1, false, true, __te4_non_gl_map_mo_a)\n"
		"core.display.glPop()\n";
	static const char b28_zscale_end_src[] =
		"__te4_non_gl_map_b28_fb:use(false)\n"
		"assert(__te4_non_gl_map_b28_fb:png() ~= nil, 'B28: non-GL uniform glScale mapObjectsToScreen must stay authoritative')\n";
	static const char b28_zscale_oob_draw_src[] =
		"core.display.glPush()\n"
		"core.display.glScale(1, 1, 200)\n"
		"core.map.mapObjectsToScreen(0, 0, 4, 4, 1, false, true, __te4_non_gl_map_mo_a)\n"
		"core.display.glPop()\n";
	static const char teardown_src[] =
		"__aura_fb = nil\n"
		"__te4_non_gl_map_b28_fb = nil\n"
		"__te4_non_gl_map_b26_fb = nil\n"
		"__te4_non_gl_map_m2_mo_ba = nil\n"
		"__te4_non_gl_map_m2_mo_ab = nil\n"
		"__te4_non_gl_map_m2_mm = nil\n"
		"__te4_non_gl_map_m2_prog = nil\n"
		"__te4_non_gl_map_m1_fb = nil\n"
		"__te4_non_gl_map_baked = nil\n"
		"__te4_non_gl_map_seens_fbo_u = nil\n"
		"__te4_non_gl_map_seens_fbo = nil\n"
		"__te4_non_gl_map_mu = nil\n"
		"__te4_non_gl_map_ml = nil\n"
		"__te4_non_gl_map_m = nil\n"
		"__te4_non_gl_map_mo_b = nil\n"
		"__te4_non_gl_map_mo_a = nil\n"
		"__te4_non_gl_map_tb = nil\n"
		"__te4_non_gl_map_sb = nil\n"
		"__te4_non_gl_map_ta = nil\n"
		"__te4_non_gl_map_sa = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const struct {
		const char *source;
		const char *label;
		int expect_submit;
	} steps[] = {
		{ overlay_src, "non-GL textureless overlay", 0 },
		{ mo_toscreen_src, "non-GL mapObjectsToScreen", 1 },
		{ map_toscreen_src, "non-GL map:toScreen (2-tile texture switch)", 1 },
		{ seens_draw_src, "non-GL map:drawSeensTexture (FBO)", 1 },
		{ seens_blit_visible_src, "non-GL N43 seens FBO blit (visible)", 1 },
		{ seens_blit_fog_src, "non-GL N43/N45 seens FBO blit (fog over green)", 1 },
		{ minimap_src, "non-GL map:toScreenMiniMap", 1 },
		{ line_grids_src, "non-GL map:toScreenLineGrids (white)", 1 },
		{ bake_blit_src, "non-GL mapObjectsToTexture blit", 1 },
		{ line_grids_kc_noop_src, "non-GL map:toScreenLineGrids (keep_current fallback)", 0 },
		{ m1_fbo_fallback_blit_src, "non-GL optional grid fallback FBO blit", 1 },
		{ m3_default_fbo_blit_src, "non-GL M3 default FBO blit after unit-1 map draw", 1 },
		{ m2_blit_purple_src, "non-GL M2 unit-1 after map:toScreen + default blit (purple)", 1 },
		{ m2_blit_orange_src, "non-GL M2 unit-1 after mapObjectsToScreen (orange)", 1 },
		{ b26_mo_shader_draw_src, "non-GL B26/N77 custom-shader 2-texture mapObjectsToScreen draw", 1 },
		{ b28_zscale_half_draw_src, "non-GL B28 uniform glScale(0.5) mapObjectsToScreen draw", 1 },
		{ b28_zscale_up_draw_src, "non-GL B28 uniform glScale(1.5) mapObjectsToScreen draw", 1 },
		{ b28_zscale_oob_draw_src, "non-GL B28 out-of-range glScale(1,1,200) fallback (0 cmds)", 0 },
	};
	te4_renderer_error error;
	size_t i;
	int saved_failures = failures;
	int ok = 1;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL map selftest: invalid state or inactive frame\n");
		return 1;
	}
	extern unsigned int te4_map_seen_uploads;
	extern int te4_particles_line_fixture(int trail);
	if (te4_particles_line_fixture(-1) != 0 || te4_particles_line_fixture(2) != 0 ||
		te4_particles_line_fixture(1) != 4) {
		fprintf(stderr, "Invalid line particle vertex count\n");
		return 1;
	}
	unsigned int uploads = te4_map_seen_uploads;
	if (!run_lua(state,
			"local old, calls = game, 0\n"
			"local m = assert(core.map.newMap(2,1,0,0,1,1,4,4,1,0))\n"
			"game = { updateFOV = function() calls = calls + 1\n"
			" if calls >= 4 then m:cleanSeen(); m:setSeen(0,0,1) end end }\n"
			"m:setScroll(1,0,10)\n"
			"for i=1,8 do m:toScreen(0,0,1,true,false,nil) end\n"
			"game = old; assert(calls == 8)", "=scroll-fog") ||
		te4_map_seen_uploads != uploads + 2) {
		fprintf(stderr, "Expected only initial and dirty visibility uploads\n");
		return 1;
	}
	if (!check_grid_chunk_fallback(state, context)) return 1;
	for (int chunks = 1; chunks <= 2; ++chunks) {
		lua_pushinteger(state, 16383 + chunks);
		lua_setglobal(state, "__grid_count");
		if (!run_lua(state,
			"__grid_map = assert(core.map.newMap(1,1,0,0,__grid_count-3,1,4,2,1,0))\n"
			"__grid_map:setupGridLines(2,0,1,1,1)\n"
			"__grid_fbo = assert(core.display.newFBO(4,4))\n"
			"__grid_fbo:use(true,0,0,0,1)\n"
			"if __grid_count > 16384 then\n"
			"  local fs = assert(core.shader.newShader('void main(){gl_FragColor=vec4(1.0,1.0,0.0,1.0);}'))\n"
			"  __grid_prog = assert(core.shader.newProgram())\n"
			"  __grid_prog:attach(fs) assert(__grid_prog:compile()) __grid_prog:use(true)\n"
			"end", "=grid-boundary-setup")) return 1;
		size_t start = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, "__grid_map:toScreenLineGrids(0,0,nil)", "=grid-boundary")) return 1;
		size_t delta = te4_renderer_context_debug_executed_command_count(context) - start;
		/* Each chunk records begin, draw, end. Only the last horizontal
		 * quad covers (2,2), so also verify the second chunk's offset. */
		if (!run_lua(state,
			"if __grid_prog then __grid_prog:use(false) __grid_prog=nil end\n"
			"__grid_fbo:use(false)", "=grid-end")) return 1;
		lua_getglobal(state, "__grid_fbo");
		const void *owner = lua_touserdata(state, -1);
		lua_pop(state, 1);
		uint8_t pixels[64];
		te4_renderer_error grid_error = {0};
		if (te4_renderer_legacy_fbo_companion_readback_rgba8(
				renderer_legacy_fbo_companion(), owner, pixels, 16, sizeof(pixels),
				&grid_error) != TE4_RENDERER_OK || pixels[41] != 255 ||
			pixels[40] != (chunks == 2 ? 255 : 0) ||
			!run_lua(state,
			"__grid_count, __grid_map, __grid_fbo = nil,nil,nil", "=grid-authority") ||
			delta != 3u * (size_t)chunks) {
			fprintf(stderr, "grid chunks %d recorded %zu commands\n", chunks, delta);
			return 1;
		}
	}

	if (!run_lua(state, setup_src, "=renderer-non-gl-map-setup")) {
		(void)run_lua(state, teardown_src, "=renderer-non-gl-map-teardown");
		failures = saved_failures;
		return 1;
	}
	{
		te4_renderer_legacy_state_adapter *legacy_state =
			renderer_legacy_state();
		te4_renderer_legacy_state_snapshot legacy_snapshot;
		if (!legacy_state ||
			te4_renderer_legacy_state_snapshot_current(legacy_state,
				&legacy_snapshot) != TE4_RENDERER_OK ||
			legacy_snapshot.texture_units[1].status !=
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
			fprintf(stderr,
				"[RENDERER] non-GL map selftest: N46 mb:bindSeensTexture(1)+GC "
				"left logical texture unit 1 bound\n");
			(void)run_lua(state, teardown_src, "=renderer-non-gl-map-teardown");
			failures = saved_failures;
			return 1;
		}
	}
	if (!run_lua(state, setup_post_mb_gc_src,
			"=renderer-non-gl-map-setup-post-mb-gc")) {
		(void)run_lua(state, teardown_src, "=renderer-non-gl-map-teardown");
		failures = saved_failures;
		return 1;
	}
	memset(&error, 0, sizeof(error));
	if (te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] non-GL map selftest: setup flush failed: %s\n",
			error.message[0] ? error.message : "no diagnostic");
		ok = 0;
	}
	for (i = 0; ok && i < sizeof(steps) / sizeof(steps[0]); ++i) {
		size_t before;
		size_t after;
		int in_seens_fbo = 0;
		int in_b26_fbo = 0;
		int in_b28_fbo = 0;
		if (steps[i].source == seens_draw_src) {
			if (!run_lua(state, seens_begin_src, "=renderer-non-gl-map-seens-begin")) {
				ok = 0;
				break;
			}
			in_seens_fbo = 1;
		}
		if (steps[i].source == b26_mo_shader_draw_src) {
			if (!run_lua(state, b26_mo_shader_begin_src, "=renderer-non-gl-map-b26-begin") ||
				te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
				ok = 0;
				break;
			}
			in_b26_fbo = 1;
		}
		if (steps[i].source == b28_zscale_half_draw_src ||
			steps[i].source == b28_zscale_up_draw_src ||
			steps[i].source == b28_zscale_oob_draw_src) {
			if (!run_lua(state, b28_zscale_begin_src, "=renderer-non-gl-map-b28-begin") ||
				te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
				ok = 0;
				break;
			}
			in_b28_fbo = 1;
		}
		if (steps[i].source == seens_blit_fog_src &&
			!run_lua(state, seens_fog_prefill_src, "=renderer-non-gl-map-seens-prefill")) {
			ok = 0;
			break;
		}
		if (steps[i].source == bake_blit_src &&
			!run_lua(state, bake_src, "=renderer-non-gl-map-bake")) {
			ok = 0;
			break;
		}
		if (steps[i].source == m1_fbo_fallback_blit_src &&
			!run_lua(state, m1_fbo_fallback_src, "=renderer-non-gl-map-m1-setup")) {
			ok = 0;
			break;
		}
		if (steps[i].source == m3_default_fbo_blit_src) {
			te4_renderer_legacy_state_adapter *legacy_state =
				renderer_legacy_state();
			te4_renderer_legacy_state_snapshot legacy_snapshot;
			if (!run_lua(state, m2_setup_and_toscreen_src, "=renderer-non-gl-map-m2-setup")) {
				ok = 0;
				break;
			}
			/* The first shader samples orange. Its sibling has no unit 1,
			 * so it must sample the black placeholder, never orange or purple. */
			uint8_t pixels[8 * 4 * 4];
			lua_getglobal(state, "__aura_fb");
			const void *owner = lua_touserdata(state, -1);
			lua_pop(state, 1);
			if (!owner || te4_renderer_legacy_fbo_companion_readback_rgba8(
					renderer_legacy_fbo_companion(), owner, pixels, 32,
					sizeof(pixels), &error) != TE4_RENDERER_OK ||
				memcmp(pixels + 4 * 18, (uint8_t[]){255, 128, 0, 255}, 4) ||
				memcmp(pixels + 4 * 22, (uint8_t[]){0, 0, 0, 255}, 4)) {
				fprintf(stderr, "Chained map overlay sampler mismatch\n");
				ok = 0;
				break;
			}
			if (!legacy_state ||
				te4_renderer_legacy_state_snapshot_current(legacy_state,
					&legacy_snapshot) != TE4_RENDERER_OK ||
				legacy_snapshot.texture_units[1].status !=
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
				fprintf(stderr,
					"[RENDERER] non-GL map selftest: M3 expected unit 1 UNBOUND "
					"after dual-texture map:toScreen\n");
				ok = 0;
				break;
			}
		}
		if (steps[i].source == m2_blit_orange_src &&
			!run_lua(state, m2_mo_switch_orange_src, "=renderer-non-gl-map-m2-mo")) {
			ok = 0;
			break;
		}
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, steps[i].source, steps[i].label)) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (steps[i].expect_submit && after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL map selftest: %s submitted no commands "
					"(before=%zu, after=%zu)\n",
					steps[i].label, before, after);
				ok = 0;
			}
			if (!steps[i].expect_submit && after != before) {
				fprintf(stderr,
					"[RENDERER] non-GL map selftest: %s unexpectedly submitted "
					"commands (before=%zu, after=%zu)\n",
					steps[i].label, before, after);
				ok = 0;
			}
		}
		if (in_seens_fbo &&
			!run_lua(state, seens_end_src, "=renderer-non-gl-map-seens-end"))
			ok = 0;
		if (in_b26_fbo) {
			if (!run_lua(state, b26_mo_shader_end_src, "=renderer-non-gl-map-b26-end")) {
				ok = 0;
			} else {
				uint8_t b26_rgba[4u * 4u * 4u];
				const void *b26_owner;
				lua_getglobal(state, "__te4_non_gl_map_b26_fb");
				b26_owner = lua_touserdata(state, -1);
				lua_pop(state, 1);
				memset(b26_rgba, 0, sizeof(b26_rgba));
				memset(&error, 0, sizeof(error));
				if (!b26_owner ||
					te4_renderer_legacy_fbo_companion_readback_rgba8(
						renderer_legacy_fbo_companion(), b26_owner,
						b26_rgba, 16u, sizeof(b26_rgba), &error) != TE4_RENDERER_OK) {
					fprintf(stderr,
						"[RENDERER] non-GL map selftest: N77 FBO readback failed: %s\n",
						error.message[0] ? error.message : "no diagnostic");
					ok = 0;
				} else {
					const uint8_t *px = &b26_rgba[(2u * 4u + 2u) * 4u];
					if (px[0] != 255u || px[1] != 128u ||
						px[2] != 0u || px[3] != 255u) {
						fprintf(stderr,
							"[RENDERER] non-GL map selftest: N77 center pixel mismatch "
							"got=(%u,%u,%u,%u) expected=(255,128,0,255)\n",
							px[0], px[1], px[2], px[3]);
						ok = 0;
					}
				}
			}
		}
		if (in_b28_fbo &&
			!run_lua(state, b28_zscale_end_src, "=renderer-non-gl-map-b28-end"))
			ok = 0;
		if (!ok) break;
	}
	if (ok && !run_non_gl_map_batch33_regressions(state))
		ok = 0;
	if (ok) {
		FILE *ugf = fopen("game/modules/tome/data/gfx/shaders/unique_glow.frag", "rb");
		char *ug_buf = NULL;
		long ug_sz = 0;

		if (!ugf || fseek(ugf, 0, SEEK_END) != 0 || (ug_sz = ftell(ugf)) <= 0 ||
			fseek(ugf, 0, SEEK_SET) != 0 ||
			(ug_buf = (char *)malloc((size_t)ug_sz + 1u)) == NULL ||
			fread(ug_buf, 1u, (size_t)ug_sz, ugf) != (size_t)ug_sz) {
			fprintf(stderr,
				"[RENDERER] non-GL map selftest: failed to read real unique_glow.frag\n");
			ok = 0;
		} else {
			ug_buf[ug_sz] = '\0';
			lua_pushlstring(state, ug_buf, (size_t)ug_sz);
			lua_setglobal(state, "__te4_non_gl_unique_glow_frag_src");
		}
		free(ug_buf);
		if (ugf) fclose(ugf);

		if (ok) {
			static const char unique_glow_src[] =
				"local fs = assert(core.shader.newShader(__te4_non_gl_unique_glow_frag_src))\n"
				"local prog = assert(core.shader.newProgram())\n"
				"prog:attach(fs)\n"
				"assert(prog:compile(), 'real unique_glow.frag shader must compile')\n"
				"-- Exact unique_glow.lua behavior: omit is3d on noisevol (both paramTexture and resetParamTexture) and omit explicit tex=0\n"
				"prog:paramTexture('noisevol', 1)\n"
				"prog:resetParamTexture('noisevol', 1)\n"
				"prog:paramNumber4('color', 1, 1, 1, 1)\n"
				"-- Case A: existing-save The Shade (nb_textures=1, no _3DNoise, plus boss displayCallback)\n"
				"local mo1 = assert(core.map.newObject(301, 1, true, false, false, 0, 0, 1, 1, 1))\n"
				"mo1:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
				"mo1:shader(prog)\n"
				"local cb_ran = false\n"
				"mo1:displayCallback(function(x, y, w, h)\n"
				"    cb_ran = true\n"
				"    __te4_non_gl_map_tb:toScreen(x + 4, y, w, h)\n"
				"    return true\n"
				"end)\n"
				"local m1 = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
				"m1:setShown(1, 1, 1, 1)\n"
				"m1:setGrid(0, 0, {mo1})\n"
				"m1:setSeen(0, 0, 1)\n"
				"local fb1 = assert(core.display.newFBO(8, 8))\n"
				"fb1:use(true, 0, 0, 0, 1)\n"
				"m1:toScreen(0, 0, 0, false, false, nil)\n"
				"fb1:use(false)\n"
				"assert(cb_ran, 'unique_glow displayCallback must run')\n"
				"assert(fb1:png() ~= nil, 'unique_glow without _3DNoise must keep FBO authoritative')\n"
				"-- Case B: new-save The Shade (nb_textures=2, with real 3D noise texture)\n"
				"local n3 = assert(core.noise.new(3):makeTexture3D(4, 4, 4))\n"
				"local mo2 = assert(core.map.newObject(302, 2, true, false, false, 0, 0, 1, 1, 1))\n"
				"mo2:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
				"mo2:texture(1, n3, true, 1, 1, 0, 0)\n"
				"mo2:shader(prog)\n"
				"local m2 = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
				"m2:setShown(1, 1, 1, 1)\n"
				"m2:setGrid(0, 0, {mo2})\n"
				"m2:setSeen(0, 0, 1)\n"
				"local fb2 = assert(core.display.newFBO(8, 8))\n"
				"fb2:use(true, 0, 0, 0, 1)\n"
				"m2:toScreen(0, 0, 0, false, false, nil)\n"
				"fb2:use(false)\n"
				"assert(fb2:png() ~= nil, 'unique_glow with _3DNoise must keep FBO authoritative')\n"
				"-- Case C (Batch 56 Major-1): 2D-unit1 entity followed in same pass by nb_textures=1 3D-unit1 unique_glow entity\n"
				"local mo_2d = assert(core.map.newObject(303, 2, true, false, false, 0, 0, 1, 1, 1))\n"
				"mo_2d:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
				"mo_2d:texture(1, __te4_non_gl_map_tb, false, 1, 1, 0, 0)\n"
				"local mo_3d = assert(core.map.newObject(304, 1, true, false, false, 0, 0, 1, 1, 1))\n"
				"mo_3d:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
				"mo_3d:shader(prog)\n"
				"local m3 = assert(core.map.newMap(2, 1, 0, 0, 2, 1, 4, 4, 1, 0))\n"
				"m3:setShown(1, 1, 1, 1)\n"
				"m3:setGrid(0, 0, {mo_2d})\n"
				"m3:setGrid(1, 0, {mo_3d})\n"
				"m3:setSeen(0, 0, 1)\n"
				"m3:setSeen(1, 0, 1)\n"
				"local fb3 = assert(core.display.newFBO(8, 8))\n"
				"fb3:use(true, 0, 0, 0, 1)\n"
				"m3:toScreen(0, 0, 0, false, false, nil)\n"
				"fb3:use(false)\n"
				"assert(fb3:png() ~= nil, 'Batch 56 Major-1: stale 2D unit1 before 3D unique_glow must keep FBO authoritative')\n"
				"-- Case D (Batch 56r N2): direct explicit 2D-unit1 binding passed into 3D unique_glow triangle batch\n"
				"local mo_mismatch = assert(core.map.newObject(305, 2, true, false, false, 0, 0, 1, 1, 1))\n"
				"mo_mismatch:texture(0, __te4_non_gl_map_ta, false, 1, 1, 0, 0)\n"
				"mo_mismatch:texture(1, __te4_non_gl_map_tb, false, 1, 1, 0, 0)\n"
				"mo_mismatch:shader(prog)\n"
				"local m4 = assert(core.map.newMap(1, 1, 0, 0, 1, 1, 4, 4, 1, 0))\n"
				"m4:setShown(1, 1, 1, 1)\n"
				"m4:setGrid(0, 0, {mo_mismatch})\n"
				"m4:setSeen(0, 0, 1)\n"
				"local fb4 = assert(core.display.newFBO(8, 8))\n"
				"fb4:use(true, 0, 0, 0, 1)\n"
				"m4:toScreen(0, 0, 0, false, false, nil)\n"
				"fb4:use(false)\n"
				"assert(fb4:png() ~= nil, 'Batch 56r N2: explicit 2D unit1 on 3D unique_glow must fall back to 3D placeholder')\n"
				"__te4_non_gl_unique_glow_fb1 = fb1\n"
				"__te4_non_gl_unique_glow_fb2 = fb2\n"
				"__te4_non_gl_unique_glow_fb3 = fb3\n"
				"__te4_non_gl_unique_glow_fb4 = fb4\n";
			if (!run_lua(state, unique_glow_src, "=renderer-non-gl-map-unique-glow")) {
				ok = 0;
			} else {
				uint8_t fb1_rgba[8u * 8u * 4u];
				uint8_t fb2_rgba[8u * 8u * 4u];
				uint8_t fb3_rgba[8u * 8u * 4u];
				uint8_t fb4_rgba[8u * 8u * 4u];
				const void *fb1_owner;
				const void *fb2_owner;
				const void *fb3_owner;
				const void *fb4_owner;

				lua_getglobal(state, "__te4_non_gl_unique_glow_fb1");
				fb1_owner = lua_touserdata(state, -1);
				lua_pop(state, 1);
				lua_getglobal(state, "__te4_non_gl_unique_glow_fb2");
				fb2_owner = lua_touserdata(state, -1);
				lua_pop(state, 1);
				lua_getglobal(state, "__te4_non_gl_unique_glow_fb3");
				fb3_owner = lua_touserdata(state, -1);
				lua_pop(state, 1);
				lua_getglobal(state, "__te4_non_gl_unique_glow_fb4");
				fb4_owner = lua_touserdata(state, -1);
				lua_pop(state, 1);
				memset(fb1_rgba, 0, sizeof(fb1_rgba));
				memset(fb2_rgba, 0, sizeof(fb2_rgba));
				memset(fb3_rgba, 0, sizeof(fb3_rgba));
				memset(fb4_rgba, 0, sizeof(fb4_rgba));
				memset(&error, 0, sizeof(error));
				if (!fb1_owner || !fb2_owner || !fb3_owner || !fb4_owner ||
					te4_renderer_legacy_fbo_companion_readback_rgba8(
						renderer_legacy_fbo_companion(), fb1_owner,
						fb1_rgba, 32u, sizeof(fb1_rgba), &error) != TE4_RENDERER_OK ||
					te4_renderer_legacy_fbo_companion_readback_rgba8(
						renderer_legacy_fbo_companion(), fb2_owner,
						fb2_rgba, 32u, sizeof(fb2_rgba), &error) != TE4_RENDERER_OK ||
					te4_renderer_legacy_fbo_companion_readback_rgba8(
						renderer_legacy_fbo_companion(), fb3_owner,
						fb3_rgba, 32u, sizeof(fb3_rgba), &error) != TE4_RENDERER_OK ||
					te4_renderer_legacy_fbo_companion_readback_rgba8(
						renderer_legacy_fbo_companion(), fb4_owner,
						fb4_rgba, 32u, sizeof(fb4_rgba), &error) != TE4_RENDERER_OK) {
					fprintf(stderr,
						"[RENDERER] non-GL map selftest: unique_glow FBO readback failed: %s\n",
						error.message[0] ? error.message : "no diagnostic");
					ok = 0;
				} else {
					const uint8_t *p1_tile = &fb1_rgba[(2u * 8u + 2u) * 4u];
					const uint8_t *p1_cb = &fb1_rgba[(2u * 8u + 6u) * 4u];
					const uint8_t *p1_bg = &fb1_rgba[(6u * 8u + 6u) * 4u];
					const uint8_t *p2_tile = &fb2_rgba[(2u * 8u + 2u) * 4u];
					const uint8_t *p2_bg = &fb2_rgba[(6u * 8u + 6u) * 4u];
					const uint8_t *p3_2d = &fb3_rgba[(2u * 8u + 2u) * 4u];
					const uint8_t *p3_tile = &fb3_rgba[(2u * 8u + 6u) * 4u];
					const uint8_t *p4_tile = &fb4_rgba[(2u * 8u + 2u) * 4u];

					if ((p1_tile[0] == 0u && p1_tile[1] == 0u && p1_tile[2] == 0u) ||
						p1_tile[3] != 255u ||
						(p1_cb[0] == 0u && p1_cb[1] == 0u && p1_cb[2] == 0u) ||
						p1_cb[3] != 255u ||
						p1_bg[0] != 0u || p1_bg[1] != 0u || p1_bg[2] != 0u ||
						(p2_tile[0] == 0u && p2_tile[1] == 0u && p2_tile[2] == 0u) ||
						p2_tile[3] != 255u ||
						p2_bg[0] != 0u || p2_bg[1] != 0u || p2_bg[2] != 0u ||
						(p3_2d[0] == 0u && p3_2d[1] == 0u && p3_2d[2] == 0u) ||
						p3_2d[3] != 255u ||
						(p3_tile[0] == 0u && p3_tile[1] == 0u && p3_tile[2] == 0u) ||
						p3_tile[3] != 255u ||
						(p4_tile[0] == 0u && p4_tile[1] == 0u && p4_tile[2] == 0u) ||
						p4_tile[3] != 255u) {
						fprintf(stderr,
							"[RENDERER] non-GL map selftest: unique_glow pixel check failed "
							"fb1_tile=(%u,%u,%u,%u) fb1_cb=(%u,%u,%u,%u) fb1_bg=(%u,%u,%u,%u) "
							"fb2_tile=(%u,%u,%u,%u) fb2_bg=(%u,%u,%u,%u) fb3_2d=(%u,%u,%u,%u) fb3_tile=(%u,%u,%u,%u) fb4_tile=(%u,%u,%u,%u)\n",
							p1_tile[0], p1_tile[1], p1_tile[2], p1_tile[3],
							p1_cb[0], p1_cb[1], p1_cb[2], p1_cb[3],
							p1_bg[0], p1_bg[1], p1_bg[2], p1_bg[3],
							p2_tile[0], p2_tile[1], p2_tile[2], p2_tile[3],
							p2_bg[0], p2_bg[1], p2_bg[2], p2_bg[3],
							p3_2d[0], p3_2d[1], p3_2d[2], p3_2d[3],
							p3_tile[0], p3_tile[1], p3_tile[2], p3_tile[3],
							p4_tile[0], p4_tile[1], p4_tile[2], p4_tile[3]);
						ok = 0;
					} else {
						printf("[selftest] non-gl unique_glow The Shade regression (real frag + pixel readback + Case C/D): PASS\n");
					}
				}
			}
			lua_pushnil(state);
			lua_setglobal(state, "__te4_non_gl_unique_glow_frag_src");
			lua_pushnil(state);
			lua_setglobal(state, "__te4_non_gl_unique_glow_fb1");
			lua_pushnil(state);
			lua_setglobal(state, "__te4_non_gl_unique_glow_fb2");
			lua_pushnil(state);
			lua_setglobal(state, "__te4_non_gl_unique_glow_fb3");
			lua_pushnil(state);
			lua_setglobal(state, "__te4_non_gl_unique_glow_fb4");
		}
	}
	if (!run_lua(state, teardown_src, "=renderer-non-gl-map-teardown"))
		ok = 0;
	failures = saved_failures;
	return ok ? 0 : 1;
}

int te4_renderer_run_non_gl_misc_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char setup_src[] =
		"local s = assert(core.display.newSurface(4, 4))\n"
		"s:erase(200, 100, 50, 255)\n"
		"local tex = assert(s:glTexture(true, true))\n"
		"local n = assert(core.noise.new(3))\n"
		"local nan, inf = 0/0, 1/0\n"
		"for _, bad in ipairs({0, -1, 0.5, nan, inf, -inf, 2147483648, 1e20}) do\n"
		"    assert(n:makeTexture3D(bad, 4, 4) == nil, 'invalid makeTexture3D dim must return nil')\n"
		"    assert(n:makeTexture3D(4, bad, 4) == nil, 'invalid makeTexture3D dim must return nil')\n"
		"    assert(n:makeTexture3D(4, 4, bad) == nil, 'invalid makeTexture3D dim must return nil')\n"
		"    assert(n:makeTexture2D(bad, 4) == nil, 'invalid makeTexture2D dim must return nil')\n"
		"    assert(n:makeTexture2D(4, bad) == nil, 'invalid makeTexture2D dim must return nil')\n"
		"    assert(n:makeTexture2DStack(bad, 4, 2) == nil, 'invalid makeTexture2DStack dim must return nil')\n"
		"    assert(n:makeTexture2DStack(4, bad, 2) == nil, 'invalid makeTexture2DStack dim must return nil')\n"
		"    assert(n:makeTexture2DStack(4, 4, bad) == nil, 'invalid makeTexture2DStack dim must return nil')\n"
		"end\n"
		"assert(n:makeTexture2DStack(1, 1, 2147483647) == nil, 'stack INT_MAX depth must return nil')\n"
		"assert(n:makeTexture2DStack(1, 1, 2049) == nil, 'stack depth > 2048 must return nil')\n"
		"assert(n:makeTexture2DStack(16385, 1, 1) == nil, 'stack width > 16384 must return nil')\n"
		"assert(n:makeTexture3D(2049, 1, 1) == nil, '3D dim > 2048 must return nil')\n"
		"assert(n:makeTexture2D(16385, 1) == nil, '2D dim > 16384 must return nil')\n"
		"local n3 = assert(n:makeTexture3D(4, 4, 4))\n"
		"local n2 = assert(n:makeTexture2D(4, 4))\n"
		"local n2_wide = assert(n:makeTexture2D(8, 4))\n"
		"local n2_tall = assert(n:makeTexture2D(4, 8))\n"
		"local n3_rect = assert(n:makeTexture3D(8, 4, 2))\n"
		"local n2_odd = assert(n:makeTexture2D(3, 2))\n"
		"local n3_odd = assert(n:makeTexture3D(3, 2, 2))\n"
		"local nstack = assert(n:makeTexture2DStack(8, 4, 2))\n"
		"assert(#nstack == 2 and nstack[1] ~= nil and nstack[2] ~= nil, 'makeTexture2DStack must return 2 textures')\n"
		"__te4_non_gl_misc_s = s\n"
		"__te4_non_gl_misc_tex = tex\n"
		"__te4_non_gl_misc_n = n\n"
		"__te4_non_gl_misc_n3 = n3\n"
		"__te4_non_gl_misc_n2 = n2\n"
		"__te4_non_gl_misc_n2_wide = n2_wide\n"
		"__te4_non_gl_misc_n2_tall = n2_tall\n"
		"__te4_non_gl_misc_n3_rect = n3_rect\n"
		"__te4_non_gl_misc_n2_odd = n2_odd\n"
		"__te4_non_gl_misc_n3_odd = n3_odd\n"
		"__te4_non_gl_misc_nstack0 = nstack[1]\n"
		"__te4_non_gl_misc_nstack1 = nstack[2]\n";
	static const char noise_bind_gc_src[] =
		"local tmp_n3 = assert(__te4_non_gl_misc_n:makeTexture3D(4, 4, 4))\n"
		"tmp_n3:bind(1, true)\n"
		"tmp_n3 = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char noise2d_blit_src[] =
		"__te4_non_gl_misc_n2:toScreen(28, 18, 4, 4)\n";
	static const char core_lua_ops_src[] =
		"local back = assert(__te4_non_gl_misc_tex:toSurface(), 'mirrored toSurface must succeed in non-GL')\n"
		"local sdm, sw, sh = __te4_non_gl_misc_tex:generateSDM(false)\n"
		"assert(sdm ~= nil and sw == 1 and sh == 1, 'mirrored generateSDM must succeed in non-GL')\n"
		"local out = assert(__te4_non_gl_misc_tex:makeOutline(1, 1, 4, 4, 0, 0, 0, 1), 'mirrored makeOutline must succeed in non-GL')\n"
		"local ofb = assert(core.display.newFBO(4, 4))\n"
		"ofb:use(true, 0, 1, 0, 1)\n"
		"assert(__te4_non_gl_misc_tex:makeOutline(1, 1, 4, 4, 0, 0, 0, 1) == nil, 'makeOutline inside active FBO must return nil in non-GL')\n"
		"ofb:use(false)\n"
		"assert(ofb:png() ~= nil, 'makeOutline returning nil inside FBO must not taint FBO')\n"
		"assert(__te4_non_gl_misc_unmirrored:toSurface() == nil, 'unmirrored toSurface must return nil in non-GL')\n"
		"assert(__te4_non_gl_misc_unmirrored:generateSDM(false) == nil, 'unmirrored generateSDM must return nil in non-GL')\n"
		"assert(__te4_non_gl_misc_unmirrored:makeOutline(1, 1, 4, 4, 0, 0, 0, 1) == nil, 'unmirrored makeOutline must return nil in non-GL')\n"
		"__te4_non_gl_misc_back = back\n"
		"__te4_non_gl_misc_sdm = sdm\n"
		"__te4_non_gl_misc_out = out\n"
		"__te4_non_gl_misc_ofb = ofb\n";
	static const char particles_ok_begin_src[] =
		"local main_fb = assert(core.display.newFBO(4, 4))\n"
		"core.particles.defineFramebuffer(main_fb)\n"
		"local p_ok = assert(core.particles.__rendererFixtureNew(__te4_non_gl_misc_tex, 0, 1, false))\n"
		"local pfb = assert(core.display.newFBO(4, 4))\n"
		"pfb:use(true, 0, 0, 0, 1)\n"
		"__te4_non_gl_misc_main_fb = main_fb\n"
		"__te4_non_gl_misc_p_ok = p_ok\n"
		"__te4_non_gl_misc_pfb = pfb\n";
	static const char particles_ok_draw_src[] =
		"__te4_non_gl_misc_p_ok:toScreen(0, 0, true, 2)\n";
	static const char particles_ok_end_src[] =
		"__te4_non_gl_misc_pfb:use(false)\n"
		"assert(__te4_non_gl_misc_pfb:png() ~= nil, 'non-GL particle batch with mirrored texture must remain authoritative')\n"
		"__te4_non_gl_misc_pfb:toScreen(36, 18, 4, 4)\n";
	static const char particles_fb_src[] =
		"local p_bad = assert(core.particles.__rendererFixtureNew(__te4_non_gl_misc_unmirrored, 0, 1, false))\n"
		"local pfb_bad = assert(core.display.newFBO(4, 4))\n"
		"pfb_bad:use(true, 0, 1, 0, 1)\n"
		"__te4_non_gl_misc_p_bad = p_bad\n"
		"__te4_non_gl_misc_pfb_bad = pfb_bad\n";
	static const char particles_fb_end[] =
		"local pfb_bad = __te4_non_gl_misc_pfb_bad\n"
		"pfb_bad:use(false)\n"
		"assert(pfb_bad:png() ~= nil, 'skipping an unmirrored particle must preserve FBO authority')\n";
	static const char wait_and_web_begin_src[] =
		"local wactive, wdepth = core.wait.disable()\n"
		"assert(wactive == false and wdepth == 0, 'idle wait.disable must return false, 0')\n"
		"local wfb_idle = assert(core.display.newFBO(4, 4))\n"
		"wfb_idle:use(true, 0, 0, 1, 1)\n"
		"core.wait.drawLastFrame()\n"
		"wfb_idle:use(false)\n"
		"assert(wfb_idle:png() ~= nil, 'idle wait.drawLastFrame must not taint FBO')\n"
		"local wfb = assert(core.display.newFBO(4, 4))\n"
		"wfb:use(true, 1, 0, 0, 1)\n"
		"__te4_non_gl_misc_tex:bind(0)\n"
		"__te4_non_gl_misc_wfb_idle = wfb_idle\n"
		"__te4_non_gl_misc_wfb = wfb\n";
	static const char web_end_src[] =
		"__te4_non_gl_misc_wfb:use(false)\n"
		"assert(__te4_non_gl_misc_wfb:png() == nil, 'non-GL web fallback must mark active FBO unsupported')\n";
	static const char web_bind_unit1_src[] =
		"__te4_non_gl_misc_tex:bind(1)\n";
	static const char teardown_src[] =
		"if core.particles and core.particles.defineFramebuffer then\n"
		"    core.particles.defineFramebuffer(nil)\n"
		"end\n"
		"__te4_non_gl_misc_wfb = nil\n"
		"__te4_non_gl_misc_wfb_idle = nil\n"
		"__te4_non_gl_misc_pfb_bad = nil\n"
		"__te4_non_gl_misc_p_bad = nil\n"
		"__te4_non_gl_misc_pfb = nil\n"
		"__te4_non_gl_misc_p_ok = nil\n"
		"__te4_non_gl_misc_main_fb = nil\n"
		"__te4_non_gl_misc_ofb = nil\n"
		"__te4_non_gl_misc_out = nil\n"
		"__te4_non_gl_misc_sdm = nil\n"
		"__te4_non_gl_misc_back = nil\n"
		"__te4_non_gl_misc_unmirrored = nil\n"
		"__te4_non_gl_misc_nstack1 = nil\n"
		"__te4_non_gl_misc_nstack0 = nil\n"
		"__te4_non_gl_misc_n3_odd = nil\n"
		"__te4_non_gl_misc_n2_odd = nil\n"
		"__te4_non_gl_misc_n3_rect = nil\n"
		"__te4_non_gl_misc_n2_tall = nil\n"
		"__te4_non_gl_misc_n2_wide = nil\n"
		"__te4_non_gl_misc_n2 = nil\n"
		"__te4_non_gl_misc_n3 = nil\n"
		"__te4_non_gl_misc_n = nil\n"
		"__te4_non_gl_misc_tex = nil\n"
		"__te4_non_gl_misc_s = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	te4_renderer_legacy_surface_mirror *mirror;
	te4_renderer_legacy_state_adapter *legacy_state;
	te4_renderer_legacy_state_snapshot legacy_snapshot;
	te4_renderer_legacy_surface_view view;
	te4_renderer_error error;
	void *web_frame = NULL;
	int saved_failures = failures;
	int ok = 1;
	size_t before;
	size_t after;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL misc selftest: invalid state or inactive frame\n");
		return 1;
	}
	mirror = renderer_legacy_surface_mirror();
	legacy_state = renderer_legacy_state();
	if (!mirror || !legacy_state) {
		fprintf(stderr,
			"[RENDERER] non-GL misc selftest: missing mirror or legacy state\n");
		return 1;
	}
	if (!run_lua(state, setup_src, "=renderer-non-gl-misc-setup")) {
		(void)run_lua(state, teardown_src, "=renderer-non-gl-misc-teardown");
		failures = saved_failures;
		return 1;
	}
	{
		const void *id_n3 = global_userdata(state, "__te4_non_gl_misc_n3");
		const void *id_n2 = global_userdata(state, "__te4_non_gl_misc_n2");
		const void *id_ns0 = global_userdata(state, "__te4_non_gl_misc_nstack0");
		const void *id_ns1 = global_userdata(state, "__te4_non_gl_misc_nstack1");
		if (!id_n3 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_n3, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_3D ||
			view.allocation_width != 4u || view.allocation_height != 4u ||
			view.allocation_depth != 4u) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: makeTexture3D missing 4x4x4 mirror companion\n");
			ok = 0;
		}
		if (ok && (!id_n2 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_n2, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_2D ||
			view.allocation_width != 4u || view.allocation_height != 4u)) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: makeTexture2D missing 4x4 mirror companion\n");
			ok = 0;
		}
		if (ok && (!id_ns0 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_ns0, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_2D ||
			view.allocation_width != 8u || view.allocation_height != 4u ||
			!id_ns1 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_ns1, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_2D ||
			view.allocation_width != 8u || view.allocation_height != 4u)) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: makeTexture2DStack missing 8x4 2D mirror companions\n");
			ok = 0;
		}
		{
			const void *id_w = global_userdata(state, "__te4_non_gl_misc_n2_wide");
			const void *id_t = global_userdata(state, "__te4_non_gl_misc_n2_tall");
			const void *id_r = global_userdata(state, "__te4_non_gl_misc_n3_rect");
			if (ok && (!id_w || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_w, &view) ||
				view.dimension != TE4_RENDERER_TEXTURE_2D ||
				view.allocation_width != 8u || view.allocation_height != 4u)) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: B1 makeTexture2D(8,4) mirror mismatch\n");
				ok = 0;
			}
			if (ok && (!id_t || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_t, &view) ||
				view.dimension != TE4_RENDERER_TEXTURE_2D ||
				view.allocation_width != 4u || view.allocation_height != 8u)) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: B1 makeTexture2D(4,8) mirror mismatch\n");
				ok = 0;
			}
			if (ok && (!id_r || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_r, &view) ||
				view.dimension != TE4_RENDERER_TEXTURE_3D ||
				view.allocation_width != 8u || view.allocation_height != 4u ||
				view.allocation_depth != 2u)) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: B1 makeTexture3D(8,4,2) mirror mismatch\n");
				ok = 0;
			}
			{
				const void *id_o2 = global_userdata(state, "__te4_non_gl_misc_n2_odd");
				const void *id_o3 = global_userdata(state, "__te4_non_gl_misc_n3_odd");
				if (ok && (!id_o2 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_o2, &view) ||
					view.dimension != TE4_RENDERER_TEXTURE_2D ||
					view.allocation_width != 3u || view.allocation_height != 2u)) {
					fprintf(stderr,
						"[RENDERER] non-GL misc selftest: N47 makeTexture2D(3,2) mirror mismatch\n");
					ok = 0;
				}
				if (ok && (!id_o3 || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_o3, &view) ||
					view.dimension != TE4_RENDERER_TEXTURE_3D ||
					view.allocation_width != 3u || view.allocation_height != 2u ||
					view.allocation_depth != 2u)) {
					fprintf(stderr,
						"[RENDERER] non-GL misc selftest: N47 makeTexture3D(3,2,2) mirror mismatch\n");
					ok = 0;
				}
			}
		}
	}
	if (ok) {
		unsigned int *dummy = (unsigned int *)lua_newuserdata(state, sizeof(unsigned int));
		*dummy = 0u;
		lua_getglobal(state, "__te4_non_gl_misc_tex");
		if (!lua_getmetatable(state, -1)) {
			lua_pop(state, 2);
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: texture missing metatable\n");
			ok = 0;
		} else {
			lua_setmetatable(state, -3);
			lua_pop(state, 1);
			lua_setglobal(state, "__te4_non_gl_misc_unmirrored");
		}
	}
	if (ok && !run_lua(state, noise_bind_gc_src, "=renderer-non-gl-misc-noise-gc"))
		ok = 0;
	if (ok && (te4_renderer_legacy_state_snapshot_current(legacy_state, &legacy_snapshot) !=
			TE4_RENDERER_OK ||
		legacy_snapshot.texture_units[1].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND)) {
		fprintf(stderr,
			"[RENDERER] non-GL misc selftest: noise3D:bind(1,true)+GC left unit 1 bound\n");
		ok = 0;
	}
	if (ok) {
		memset(&error, 0, sizeof(error));
		if (te4_renderer_context_flush(context, &error) != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: setup flush failed: %s\n",
				error.message[0] ? error.message : "no diagnostic");
			ok = 0;
		}
	}
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, noise2d_blit_src, "=renderer-non-gl-misc-noise2d-blit")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: noise2D:toScreen submitted no commands\n");
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, core_lua_ops_src, "=renderer-non-gl-misc-core-ops"))
		ok = 0;
	if (ok) {
		const void *id_sdm = global_userdata(state, "__te4_non_gl_misc_sdm");
		const void *id_out = global_userdata(state, "__te4_non_gl_misc_out");
		if (!id_sdm || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_sdm, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_2D ||
			view.allocation_width != 4u || view.allocation_height != 4u) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: generateSDM missing 4x4 mirror companion\n");
			ok = 0;
		}
		if (ok && (!id_out || !te4_renderer_legacy_surface_mirror_lookup(mirror, id_out, &view) ||
			view.dimension != TE4_RENDERER_TEXTURE_2D ||
			view.allocation_width != 4u || view.allocation_height != 4u)) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: makeOutline missing 4x4 mirror companion\n");
			ok = 0;
		}
	}
	if (ok && !run_lua(state, particles_ok_begin_src, "=renderer-non-gl-misc-particles-ok-begin"))
		ok = 0;
	if (ok) {
		before = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, particles_ok_draw_src, "=renderer-non-gl-misc-particles-ok-draw")) {
			ok = 0;
		} else {
			after = te4_renderer_context_debug_executed_command_count(context);
			if (after <= before) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: N48 particle draw submitted no commands "
					"(before=%zu, after=%zu)\n", before, after);
				ok = 0;
			}
		}
		if (!run_lua(state, particles_ok_end_src, "=renderer-non-gl-misc-particles-ok-end"))
			ok = 0;
	}
	if (ok && !run_lua(state, particles_fb_src, "=renderer-non-gl-misc-particles-fb"))
		ok = 0;
	if (ok) {
		te4_renderer_legacy_state_snapshot prior;
		if (te4_renderer_legacy_state_snapshot_current(legacy_state, &prior) != TE4_RENDERER_OK ||
			!run_lua(state, "__te4_non_gl_misc_p_bad:toScreen(0, 0, true)",
				"=renderer-non-gl-misc-particle-skip") ||
			te4_renderer_legacy_state_snapshot_current(legacy_state, &legacy_snapshot) != TE4_RENDERER_OK ||
			memcmp(prior.texture_units, legacy_snapshot.texture_units,
				2 * sizeof(prior.texture_units[0])) != 0) {
			fprintf(stderr, "[RENDERER] skipped particle changed texture units 0/1\n");
			ok = 0;
		}
		if (!run_lua(state, particles_fb_end, "=renderer-non-gl-misc-particle-end"))
			ok = 0;
	}
	if (ok && !run_lua(state, wait_and_web_begin_src, "=renderer-non-gl-misc-wait-web-begin"))
		ok = 0;
	if (ok && (te4_renderer_legacy_state_snapshot_current(legacy_state, &legacy_snapshot) !=
			TE4_RENDERER_OK ||
		legacy_snapshot.texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED)) {
		fprintf(stderr,
			"[RENDERER] non-GL misc selftest: N49 expected unit 0 RESOLVED before web FBO fallback\n");
		ok = 0;
	}
	if (ok) {
		static const uint8_t web_bgra[2 * 2 * 4] = {
			255, 0, 255, 255, 255, 0, 255, 255,
			255, 0, 255, 255, 255, 0, 255, 255,
		};
		int draw_path;
		web_frame = te4_web_renderer_selftest_create_frame(2, 2);
		if (!web_frame) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: web frame creation failed\n");
			ok = 0;
		} else {
			te4_web_renderer_selftest_update_frame(web_frame, 2, 2, web_bgra);
			draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
				0.0f, 0.0f, 4.0f, 4.0f);
			if (draw_path != 0) {
				fprintf(stderr,
					"[RENDERER] non-GL misc selftest: web draw inside FBO returned %d (expected 0 raw fallback)\n",
					draw_path);
				ok = 0;
			}
		}
		if (!run_lua(state, web_end_src, "=renderer-non-gl-misc-web-end"))
			ok = 0;
		if (ok && (te4_renderer_legacy_state_snapshot_current(legacy_state, &legacy_snapshot) !=
				TE4_RENDERER_OK ||
			legacy_snapshot.texture_units[0].status !=
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY)) {
			fprintf(stderr,
				"[RENDERER] non-GL misc selftest: web fallback did not mark unit 0 LEGACY_ONLY\n");
			ok = 0;
		}
		if (ok && web_frame) {
			if (!run_lua(state, web_bind_unit1_src, "=renderer-non-gl-misc-web-bind-u1")) {
				ok = 0;
			} else {
				te4_renderer_legacy_state_snapshot prior;
				before = te4_renderer_context_debug_executed_command_count(context);
				if (te4_renderer_legacy_state_snapshot_current(legacy_state, &prior) != TE4_RENDERER_OK ||
					te4_renderer_legacy_state_set_scissor(legacy_state, TE4_RENDERER_TRUE,
						0, 0, 0, 4) != TE4_RENDERER_OK ||
					te4_web_renderer_selftest_draw_frame(web_frame, 44, 18, 4, 4) != 2 ||
					te4_renderer_context_debug_executed_command_count(context) != before ||
					te4_renderer_legacy_state_snapshot_current(legacy_state, &legacy_snapshot) != TE4_RENDERER_OK ||
					memcmp(prior.texture_units, legacy_snapshot.texture_units,
						2 * sizeof(prior.texture_units[0])) != 0) {
					fprintf(stderr, "[RENDERER] clipped Web frame did not skip cleanly\n");
					ok = 0;
				}
				(void)te4_renderer_legacy_state_set_scissor(legacy_state,
					TE4_RENDERER_FALSE, 0, 0, 0, 0);
				draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
					44.0f, 18.0f, 4.0f, 4.0f);
				if (draw_path != 1 ||
					te4_renderer_legacy_state_snapshot_current(legacy_state,
						&legacy_snapshot) != TE4_RENDERER_OK ||
					legacy_snapshot.texture_units[1].status !=
						TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED) {
					fprintf(stderr,
						"[RENDERER] non-GL misc selftest: M3 web draw with unit 1 RESOLVED failed (path=%d)\n",
						draw_path);
					ok = 0;
				}
			}
			if (ok) {
				(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
					legacy_state, 1u);
				draw_path = te4_web_renderer_selftest_draw_frame(web_frame,
					52.0f, 18.0f, 4.0f, 4.0f);
				if (draw_path != 1 ||
					te4_renderer_legacy_state_snapshot_current(legacy_state,
						&legacy_snapshot) != TE4_RENDERER_OK ||
					legacy_snapshot.texture_units[1].status !=
						TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY) {
					fprintf(stderr,
						"[RENDERER] non-GL misc selftest: M3 web draw with unit 1 LEGACY_ONLY failed (path=%d)\n",
						draw_path);
					ok = 0;
				}
			}
		}
	}
	if (web_frame)
		te4_web_renderer_selftest_close_frame(web_frame);
	(void)te4_renderer_legacy_state_clear_texture_unit(legacy_state, 0u);
	(void)te4_renderer_legacy_state_clear_texture_unit(legacy_state, 1u);
	renderer_compat_legacy_texture_provenance_reset();
	if (ok) {
		static const char b28a_ime_bounds_src[] =
			"local nan = 0 / 0\n"
			"local inf = 1 / 0\n"
			"assert(core.key.setTextInput(true, nan, 0, 10, 10) == false, 'M1: NaN x must fail')\n"
			"assert(core.key.setTextInput(true, 0, inf, 10, 10) == false, 'M1: Inf y must fail')\n"
			"assert(core.key.setTextInput(true, 1e20, 0, 100, 30) == false, 'M1: huge finite x must fail')\n"
			"assert(core.key.setTextInput(true, -1e20, 0, 100, 30) == false, 'M1: huge negative x must fail')\n"
			"assert(core.key.setTextInput(true, 0, 0, -5, 10) == false, 'M1: negative width must fail')\n"
			"assert(core.key.setTextInput(true, 2147483640, 0, 20, 10) == false, 'M1: x+w overflow must fail')\n"
			"assert(core.key.setTextInput(true, 'bad', 0, 10, 10) == false, 'M1: non-number rect must fail')\n"
			"assert(core.key.setTextInput(true, 0, 0, 10, nil) == false, 'M1: partial rect must fail')\n"
			"assert(core.key.setTextInput(true, 10, 20, 100, 30, 'text') == true, 'M1: valid rect must succeed')\n"
			"assert(core.key.setTextInput(true, nil, nil, nil, nil, 'password') == true, 'M1: nil rect with password type must succeed')\n"
			"assert(core.key.setTextInput(false) == true, 'M1: disable must succeed')\n"
			"assert(type(core.game.getPlatform()) == 'string')\n"
			"assert(core.display.getDisplayScale() > 0)\n"
			"local sx, sy, sw, sh, sl, st, sr, sb, cx, cy, cw, ch = core.display.getSafeArea()\n"
			"assert(sx >= 0 and sy >= 0 and sw >= 0 and sh >= 0 and sl >= 0 and st >= 0 and sr >= 0 and sb >= 0)\n"
			"assert(cx >= 0 and cy >= 0 and cw >= 0 and ch >= 0)\n";
		static const char b28a_ime_scaled_oob_src[] =
			"assert(core.key.setTextInput(true, 1500000000, 0, 10, 10) == false, 'M1: scaled x overflow must fail')\n";
		float saved_zoom = screen_zoom;
		if (!run_lua(state, b28a_ime_bounds_src, "=renderer-non-gl-b28a-ime-bounds"))
			ok = 0;
		screen_zoom = 2.0f;
		if (ok && !run_lua(state, b28a_ime_scaled_oob_src, "=renderer-non-gl-b28a-ime-scaled-oob"))
			ok = 0;
		/* N128: Batch 30b C-level font reentrancy, surface/FBO validation, and UV overflow checks. */
		if (ok) {
			static const char b30b_surface_fbo_src[] =
				"local nan = 0 / 0\n"
				"local inf = 1 / 0\n"
				"-- newSurface invalid/overflow dims & scale\n"
				"assert(core.display.newSurface(0, 10) == nil, 'zero w must return nil')\n"
				"assert(core.display.newSurface(10, -1) == nil, 'neg h must return nil')\n"
				"assert(core.display.newSurface(nan, 10) == nil, 'nan w must return nil')\n"
				"assert(core.display.newSurface(10, inf) == nil, 'inf h must return nil')\n"
				"assert(core.display.newSurface(1e20, 10) == nil, 'huge w must return nil')\n"
				"assert(core.display.newSurface(2000000000, 2000000000) == nil, 'alloc overflow must return nil')\n"
				"assert(core.display.newSurface(16, 16, -1) == nil, 'neg scale must return nil')\n"
				"assert(core.display.newSurface(16, 16, nan) == nil, 'nan scale must return nil')\n"
				"assert(core.display.newSurface(16, 16, inf) == nil, 'inf scale must return nil')\n"
				"-- double close and post-close operations\n"
				"local s = assert(core.display.newSurface(16, 12))\n"
				"s:close()\n"
				"s:close()\n"
				"assert(s:glTexture() == nil, 'closed glTexture must return nil')\n"
				"assert(s:getSize() == nil, 'closed getSize must return nil')\n"
				"s:erase(0, 0, 0, 255)\n"
				"s:alpha(128)\n"
				"-- newFBO invalid coord_w/h rejected\n"
				"assert(core.display.newFBO(0, 16) == nil, 'fbo zero w must return nil')\n"
				"assert(core.display.newFBO(16, 16, 1, nan, 16) == nil, 'fbo nan coord_w')\n"
				"assert(core.display.newFBO(16, 16, 1, 16, inf) == nil, 'fbo inf coord_h')\n"
				"assert(core.display.newFBO(16, 16, 1, 1e300, 16) == nil, 'fbo huge coord_w')\n"
				"assert(core.display.newFBO(16, 16, 1, -1, 16) == nil, 'fbo neg coord_w')\n"
				"assert(core.display.newFBO(16, 16, 1, 1e-40, 16) == nil, 'fbo subnormal coord_w')\n"
				"assert(core.display.newFBO(16, 16, 1, 16, 1e-40) == nil, 'fbo subnormal coord_h')\n"
				"assert(core.display.newFBO(16, 16, 1, 16, nil) == nil, 'fbo partial coord')\n"
				"local fbo = assert(core.display.newFBO(32, 16, 1, 16, 8))\n"
				"fbo:toScreen(nan, 0, 16, 8)\n"
				"fbo:toScreen(0, 0, 1e300, 8)\n"
				"-- scaled surface ops + toScreenFull overflow\n"
				"local hs = assert(core.display.newSurface(16, 12, 1.4))\n"
				"local ls = assert(core.display.newSurface(4, 4))\n"
				"local lw, lh = hs:getSize()\n"
				"assert(lw == 16 and lh == 12, 'scaled getSize returns logical dims')\n"
				"hs:erase(10, 20, 30, 255, 1, 1, 4, 4)\n"
				"hs:erase(0, 0, 0, 255, 1e20, 0, 4, 4)\n"
				"ls:erase(255, 0, 0, 255)\n"
				"hs:merge(ls, 2, 2)\n"
				"hs:merge(ls, 1e20, 0)\n"
				"local tex, tw, th, _, _, sw, sh = hs:glTexture()\n"
				"assert(tex ~= nil and sw == 16 and sh == 12, 'scaled glTexture returns logical dims')\n"
				"tex:toScreenFull(0, 0, 16, 12, 1e-320, 1e-320)\n"
				"tex:toScreenFull(2147483640, 0, 20, 12, tw, th)\n"
				"-- M3: putChar overflow safety & M5: core.display.size() 8 return values\n"
				"ls:putChar('x', 1073741824, 0, 255, 255, 255)\n"
				"hs:putChar('x', 1073741824, 0, 255, 255, 255)\n"
				"local dw, dh, _, _, ww, wh, pw, ph = core.display.size()\n"
				"assert(dw > 0 and dh > 0 and ww > 0 and wh > 0 and pw > 0 and ph > 0, 'size returns 8 values')\n"
				"hs:close()\n"
				"ls:close()\n";
			static const char b30b_font_reentry_src[] =
				"local orig_uid_surf = _G.__get_uid_surface\n"
				"local ok_err = pcall(function() core.display.newFont('/data/font/Vera.ttf', 0) end)\n"
				"assert(not ok_err, 'newFont size 0 must error')\n"
				"local f = assert(core.display.newFont('/data/font/Vera.ttf', 12))\n"
				"local s2 = assert(core.display.newSurface(64, 32, 2.0))\n"
				"local s1 = assert(core.display.newSurface(64, 32))\n"
				"local cb_hits = 0\n"
				"_G.__get_uid_surface = function(uid, w, h)\n"
				"  cb_hits = cb_hits + 1\n"
				"  s2:drawStringBlended(f, 'nested2x', 0, 0, 255, 255, 255)\n"
				"  s1:drawStringBlended(f, 'nested1x', 0, 0, 255, 255, 255)\n"
				"  return s1\n"
				"end\n"
				"local lines, nlines = f:draw('Hello #UID:1# world', 200, 255, 255, 255)\n"
				"assert(cb_hits == 1 and nlines >= 1 and lines[1] ~= nil, 'reentrant cross-scale font:draw ok')\n"
				"local p, d, fr = _G.__debug_font_state(f)\n"
				"assert(p == 0 and not d and not fr, 'f unpinned after draw')\n"
				"f:close()\n"
				"p, d, fr = _G.__debug_font_state(f)\n"
				"assert(p == 0 and not d and fr, 'f freed after close')\n"
				"-- deferred close inside UID callback\n"
				"local f2 = assert(core.display.newFont('/data/font/Vera.ttf', 12))\n"
				"local f2_cb_checked = false\n"
				"_G.__get_uid_surface = function()\n"
				"  local p0, d0, fr0 = _G.__debug_font_state(f2)\n"
				"  assert(p0 == 1 and not d0 and not fr0, 'f2 pinned before close in callback')\n"
				"  f2:close()\n"
				"  local p1, d1, fr1 = _G.__debug_font_state(f2)\n"
				"  assert(p1 == 1 and d1 and not fr1, 'f2 deferred_free active while pinned')\n"
				"  f2:setStyle('bold')\n"
				"  f2_cb_checked = true\n"
				"  return nil\n"
				"end\n"
				"local lines2, nlines2 = f2:draw('Close #UID:1# me', 200, 255, 255, 255)\n"
				"assert(f2_cb_checked and nlines2 >= 1 and lines2[1] ~= nil, 'deferred close finished outer draw')\n"
				"p, d, fr = _G.__debug_font_state(f2)\n"
				"assert(p == 0 and not d and fr, 'f2 pin==0 and freed after unpin')\n"
				"assert(f2:height() == 0, 'deferred close freed font after unpin')\n"
				"local _, nlines2_after = f2:draw('after', 200, 255, 255, 255)\n"
				"assert(nlines2_after == 0, 'closed font draw returns 0 lines')\n"
				"-- error inside UID callback must still unpin\n"
				"local f3 = assert(core.display.newFont('/data/font/Vera.ttf', 12))\n"
				"_G.__get_uid_surface = function() error('uid-boom') end\n"
				"local drew_ok = pcall(function() f3:draw('Err #UID:1#', 200, 255, 255, 255) end)\n"
				"assert(not drew_ok, 'UID callback error propagates')\n"
				"p, d, fr = _G.__debug_font_state(f3)\n"
				"assert(p == 0 and not d and not fr, 'f3 unpinned after UID error')\n"
				"f3:close()\n"
				"p, d, fr = _G.__debug_font_state(f3)\n"
				"assert(p == 0 and not d and fr, 'f3 freed after UID error close')\n"
				"-- M1: _G __index error inside lua_getglobal must still unpin and free cleanly\n"
				"local f4 = assert(core.display.newFont('/data/font/Vera.ttf', 12))\n"
				"_G.__get_uid_surface = nil\n"
				"local orig_g_mt = getmetatable(_G)\n"
				"setmetatable(_G, { __index = function(_, k) if k == '__get_uid_surface' then error('g-index-boom') end end })\n"
				"local g_ok = pcall(function() f4:draw('Idx #UID:1#', 200, 255, 255, 255) end)\n"
				"setmetatable(_G, orig_g_mt)\n"
				"assert(not g_ok, '_G __index error propagates')\n"
				"p, d, fr = _G.__debug_font_state(f4)\n"
				"assert(p == 0 and not d and not fr, 'f4 unpinned after _G __index error')\n"
				"f4:close()\n"
				"p, d, fr = _G.__debug_font_state(f4)\n"
				"assert(p == 0 and not d and fr, 'f4 freed after _G __index error close')\n"
				"s2:close()\n"
				"s1:close()\n"
				"_G.__get_uid_surface = orig_uid_surf\n";
			screen_zoom = 1.4f;
			if (!run_lua(state, b30b_surface_fbo_src, "=renderer-non-gl-b30b-surface-fbo"))
				ok = 0;
			if (ok) {
				bool did_init_physfs = false;
				int mounted = 0;
				bool ttf_was_init = TTF_WasInit() > 0;
				bool ttf_ok = false;
				if (!PHYSFS_isInit()) {
					if (!PHYSFS_init("t-engine")) {
						fprintf(stderr, "[SELFTEST] non-gl font reentrancy: PHYSFS_init failed: %s\n",
							PHYSFS_getLastError());
						ok = 0;
					} else {
						did_init_physfs = true;
					}
				}
				if (ok) {
					mounted = PHYSFS_mount("game/engines/default", "/", 1);
					ttf_ok = ttf_was_init || TTF_Init();
					if (!mounted || !ttf_ok || !PHYSFS_exists("/data/font/Vera.ttf")) {
						fprintf(stderr,
							"[SELFTEST] non-gl font reentrancy: setup failed (mounted=%d ttf=%d exists=%d)\n",
							mounted, ttf_ok ? 1 : 0, PHYSFS_exists("/data/font/Vera.ttf"));
						ok = 0;
					} else {
						lua_pushcfunction(state, selftest_debug_font_state);
						lua_setglobal(state, "__debug_font_state");
						if (!run_lua(state, b30b_font_reentry_src, "=renderer-non-gl-b30b-font-reentry")) {
							ok = 0;
						} else {
							printf("[selftest] non-gl font reentrancy: PASS (executed=1)\n");
							fflush(stdout);
						}
						lua_pushnil(state);
						lua_setglobal(state, "__debug_font_state");
					}
				}
				lua_gc(state, LUA_GCCOLLECT, 0);
				if (!ttf_was_init && ttf_ok) TTF_Quit();
				if (mounted) PHYSFS_removeFromSearchPath("game/engines/default");
				if (did_init_physfs) PHYSFS_deinit();
			}
		}
		screen_zoom = saved_zoom;
	}
	if (!run_lua(state, teardown_src, "=renderer-non-gl-misc-teardown"))
		ok = 0;
	failures = saved_failures;
	return ok ? 0 : 1;
}

/* N138: Run with defer_flush=true to verify queued ordering across same-texture
 * updateTexture() and immediate close()/GC before FBO end / flush / readback. */
int te4_renderer_run_non_gl_defer_flush_selftest(lua_State *state,
	te4_renderer_context *context)
{
	static const char setup_src[] =
		"local f = assert(core.display.newFBO(16, 4))\n"
		"__te4_non_gl_df_fbo = f\n"
		"f:use(true, 0, 0, 0, 1)\n"
		"local s = assert(core.display.newSurface(2, 2))\n"
		"s:erase(0, 255, 0, 255)\n"
		"local t = assert(s:glTexture(true, true))\n"
		"__te4_non_gl_df_s = s\n"
		"__te4_non_gl_df_t = t\n";
	static const char draw_src[] =
		"__te4_non_gl_df_t:toScreen(0, 0, 4, 4)\n"
		"core.display.drawQuad(4, 0, 4, 4, 0, 0, 255, 255)\n";
	static const char update_gc_src[] =
		"local s = __te4_non_gl_df_s\n"
		"local t = __te4_non_gl_df_t\n"
		"__te4_non_gl_df_s = nil\n"
		"__te4_non_gl_df_t = nil\n"
		"s:erase(255, 0, 0, 255)\n"
		"s:updateTexture(t)\n"
		"t:toScreen(8, 0, 4, 4)\n"
		"t:close()\n"
		"s:close()\n"
		"t = nil\n"
		"s = nil\n"
		"local s2 = assert(core.display.newSurface(2, 2))\n"
		"s2:erase(255, 255, 0, 255)\n"
		"local t2 = assert(s2:glTexture(true, true))\n"
		"t2:toScreen(12, 0, 4, 4)\n"
		"t2 = nil\n"
		"s2 = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	static const char end_src[] =
		"__te4_non_gl_df_fbo:use(false)\n";
	static const char cleanup_src[] =
		"__te4_non_gl_df_t = nil\n"
		"__te4_non_gl_df_s = nil\n"
		"__te4_non_gl_df_fbo = nil\n"
		"collectgarbage('collect')\n"
		"collectgarbage('collect')\n";
	int saved_failures = failures;
	int ok = 1;
	size_t before_draw = 0;
	size_t after_draw = 0;
	size_t before_end = 0;
	size_t after_end = 0;

	if (!state || !context || !te4_renderer_context_is_frame_active(context)) {
		fprintf(stderr,
			"[RENDERER] non-GL defer_flush selftest: invalid state or inactive frame\n");
		return 1;
	}
	if (!run_lua(state, setup_src, "=renderer-non-gl-defer-flush-setup")) {
		ok = 0;
	} else {
		before_draw = te4_renderer_context_debug_executed_command_count(context);
		if (!run_lua(state, draw_src, "=renderer-non-gl-defer-flush-draw")) {
			ok = 0;
		} else {
			after_draw = te4_renderer_context_debug_executed_command_count(context);
			if (after_draw != before_draw) {
				fprintf(stderr,
					"[RENDERER] non-GL defer_flush selftest: unexpected immediate "
					"flush during initial draws (before=%zu after=%zu)\n",
					before_draw, after_draw);
				ok = 0;
			}
		}
	}
	if (ok && !run_lua(state, update_gc_src, "=renderer-non-gl-defer-flush-update-gc")) {
		ok = 0;
	} else if (ok) {
		before_end = te4_renderer_context_debug_executed_command_count(context);
		if (before_end < after_draw) {
			fprintf(stderr,
				"[RENDERER] non-GL defer_flush selftest: executed command count "
				"regressed after updateTexture/GC (after_draw=%zu before_end=%zu)\n",
				after_draw, before_end);
			ok = 0;
		}
	}
	if (ok && !run_lua(state, end_src, "=renderer-non-gl-defer-flush-end")) {
		ok = 0;
	} else if (ok) {
		after_end = te4_renderer_context_debug_executed_command_count(context);
		if (after_end <= before_end) {
			fprintf(stderr,
				"[RENDERER] non-GL defer_flush selftest: executed command count "
				"did not increase after fbo:use(false) (after_draw=%zu before_end=%zu after_end=%zu)\n",
				after_draw, before_end, after_end);
			ok = 0;
		}
	}
	if (ok) {
		uint8_t rgba[16u * 4u * 4u];
		const void *owner;
		te4_renderer_error error;
		lua_getglobal(state, "__te4_non_gl_df_fbo");
		owner = lua_touserdata(state, -1);
		lua_pop(state, 1);
		memset(rgba, 0, sizeof(rgba));
		memset(&error, 0, sizeof(error));
		if (!owner ||
			te4_renderer_legacy_fbo_companion_readback_rgba8(
				renderer_legacy_fbo_companion(), owner,
				rgba, 16u * 4u, sizeof(rgba), &error) != TE4_RENDERER_OK) {
			fprintf(stderr,
				"[RENDERER] non-GL defer_flush selftest: FBO readback failed: %s\n",
				error.message[0] ? error.message : "no diagnostic");
			ok = 0;
		} else {
			const uint8_t expected[4][4] = {
				{ 0u, 255u, 0u, 255u },
				{ 0u, 0u, 255u, 255u },
				{ 255u, 0u, 0u, 255u },
				{ 255u, 255u, 0u, 255u },
			};
			const uint32_t xs[4] = { 2u, 6u, 10u, 14u };
			for (int i = 0; i < 4; ++i) {
				const uint8_t *px = &rgba[(2u * 16u + xs[i]) * 4u];
				if (abs((int)px[0] - (int)expected[i][0]) > 2 ||
					abs((int)px[1] - (int)expected[i][1]) > 2 ||
					abs((int)px[2] - (int)expected[i][2]) > 2 ||
					abs((int)px[3] - (int)expected[i][3]) > 2) {
					fprintf(stderr,
						"[RENDERER] non-GL defer_flush selftest: region %d "
						"mismatch got=(%u,%u,%u,%u) expected=(%u,%u,%u,%u)\n",
						i, px[0], px[1], px[2], px[3],
						expected[i][0], expected[i][1],
						expected[i][2], expected[i][3]);
					ok = 0;
				}
			}
		}
	}
	(void)run_lua(state, cleanup_src, "=renderer-non-gl-defer-flush-cleanup");
	if (ok) {
		printf("[selftest] non-gl defer_flush FBO ordering/GC: PASS\n");
		fflush(stdout);
	}
	failures = saved_failures;
	return ok ? 0 : 1;
}

#endif
