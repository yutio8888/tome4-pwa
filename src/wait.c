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

#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "core_lua.h"
#include "tSDL.h"
#include "tgl.h"
#include "types.h"
#include "main.h"
#include "lua_externs.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/texture.h"

extern SDL_Window *window;
extern int screen_width;
extern int screen_height;
extern bool exit_engine;

static int wait_hooked = 0;
static bool manual_ticks_enabled = FALSE;
static int waiting = 0;
static int waited_count = 0;
static int waited_count_max = 0;
static long waited_ticks = 0;
static int bkg_realw, bkg_realh, bkg_w, bkg_h;
static GLuint bkg_t = 0;
static te4_renderer_handle bkg_renderer_t = { 0 };
static int wait_draw_ref = LUA_NOREF;

typedef enum wait_renderer_capture_result {
	WAIT_RENDERER_CAPTURE_FALLBACK = 0,
	WAIT_RENDERER_CAPTURE_READY,
	WAIT_RENDERER_CAPTURE_FAILED
} wait_renderer_capture_result;

static void wait_report_renderer_failure(const char *operation,
	te4_renderer_status status, const te4_renderer_error *error)
{
	fprintf(stderr, "[RENDERER] %s failed (%s)%s%s\n",
		operation ? operation : "Wait operation",
		te4_renderer_status_name(status),
		error && error->message[0] ? ": " : "",
		error && error->message[0] ? error->message : "");
}

static wait_renderer_capture_result wait_renderer_capture_presented(
	int width, int height, int allocation_width, int allocation_height)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_window_readback_desc readback;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_error error = {0};
	te4_renderer_status status;
	uint8_t *staging;
	uint32_t target_width;
	uint32_t target_height;
	size_t row_pitch;
	size_t byte_count;

	if (context && te4_renderer_context_is_failed(context)) {
		error.message[0] = '\0';
		wait_report_renderer_failure("Wait capture on failed context",
			TE4_RENDERER_BACKEND_FAILURE, &error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}
	if (!context || te4_renderer_context_is_frame_active(context) ||
		width <= 0 || height <= 0 || allocation_width < width ||
		allocation_height < height)
		return WAIT_RENDERER_CAPTURE_FALLBACK;
	status = te4_renderer_context_window_target_extent(context,
		&target_width, &target_height, &error);
	if (status != TE4_RENDERER_OK) {
		if ((status == TE4_RENDERER_UNSUPPORTED ||
			status == TE4_RENDERER_INVALID_STATE ||
			status == TE4_RENDERER_TARGET_CHANGED) &&
			!te4_renderer_context_is_failed(context)) {
			if (status == TE4_RENDERER_TARGET_CHANGED)
				wait_report_renderer_failure("Wait window extent (degrading)",
					status, &error);
			return WAIT_RENDERER_CAPTURE_FALLBACK;
		}
		wait_report_renderer_failure("Wait window extent", status, &error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}
	if (target_width != (uint32_t)width ||
		target_height != (uint32_t)height)
		return WAIT_RENDERER_CAPTURE_FALLBACK;
	if ((size_t)allocation_width > SIZE_MAX / 4u)
		return WAIT_RENDERER_CAPTURE_FALLBACK;
	row_pitch = (size_t)allocation_width * 4u;
	if ((size_t)allocation_height > SIZE_MAX / row_pitch)
		return WAIT_RENDERER_CAPTURE_FALLBACK;
	byte_count = row_pitch * (size_t)allocation_height;
	staging = (uint8_t *)calloc(1, byte_count);
	if (!staging) {
		error.message[0] = '\0';
		wait_report_renderer_failure("Wait capture staging",
			TE4_RENDERER_OUT_OF_MEMORY, &error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = (uint32_t)allocation_width;
	texture_desc.height = (uint32_t)allocation_height;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(context, &texture_desc,
		"legacy-wait-presented-frame", &texture, &error);
	if (status != TE4_RENDERER_OK) {
		free(staging);
		if ((status == TE4_RENDERER_UNSUPPORTED ||
			status == TE4_RENDERER_INVALID_STATE ||
			status == TE4_RENDERER_TARGET_CHANGED) &&
			!te4_renderer_context_is_failed(context)) {
			if (status != TE4_RENDERER_UNSUPPORTED)
				wait_report_renderer_failure("Wait presented-frame Texture (degrading)",
					status, &error);
			return WAIT_RENDERER_CAPTURE_FALLBACK;
		}
		wait_report_renderer_failure("Wait presented-frame Texture", status,
			&error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}

	memset(&readback, 0, sizeof(readback));
	readback.source = TE4_RENDERER_WINDOW_READBACK_PRESENTED;
	readback.target_width = target_width;
	readback.target_height = target_height;
	readback.region.width = target_width;
	readback.region.height = target_height;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = row_pitch;
	readback.pixels = staging;
	readback.byte_count = byte_count;
	status = te4_renderer_context_readback_window(context, &readback, &error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error ignored_error;

		free(staging);
		(void)te4_renderer_context_destroy_texture(context, texture,
			&ignored_error);
		if ((status == TE4_RENDERER_TARGET_CHANGED ||
			status == TE4_RENDERER_INVALID_STATE ||
			status == TE4_RENDERER_UNSUPPORTED) &&
			!te4_renderer_context_is_failed(context)) {
			wait_report_renderer_failure("Wait presented-frame readback (degrading)",
				status, &error);
			return WAIT_RENDERER_CAPTURE_FALLBACK;
		}
		wait_report_renderer_failure("Wait presented-frame readback", status,
			&error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}

	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = (uint32_t)allocation_width;
	upload.region.height = (uint32_t)allocation_height;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = row_pitch;
	upload.slice_pitch = byte_count;
	upload.pixels = staging;
	upload.byte_count = byte_count;
	status = te4_renderer_context_upload_texture(context, &upload, &error);
	free(staging);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error ignored_error;

		(void)te4_renderer_context_destroy_texture(context, texture,
			&ignored_error);
		if ((status == TE4_RENDERER_TARGET_CHANGED ||
			status == TE4_RENDERER_INVALID_STATE ||
			status == TE4_RENDERER_UNSUPPORTED) &&
			!te4_renderer_context_is_failed(context)) {
			wait_report_renderer_failure("Wait presented-frame upload (degrading)",
				status, &error);
			return WAIT_RENDERER_CAPTURE_FALLBACK;
		}
		wait_report_renderer_failure("Wait presented-frame Texture", status,
			&error);
		exit_engine = TRUE;
		return WAIT_RENDERER_CAPTURE_FAILED;
	}
	bkg_renderer_t = texture;
	return WAIT_RENDERER_CAPTURE_READY;
}

static void wait_mark_non_gl_fallback_unsupported(const char *reason)
{
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();

	if (fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0)
		te4_renderer_legacy_fbo_scope_mark_unsupported(fbo_scope, reason);
}

static bool wait_renderer_try_draw(const float vertices[2 * 4],
	const float texcoords[2 * 4], const float colors[4 * 4])
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error = {0};
	te4_renderer_status status;
	uint32_t vertex;

	if (te4_renderer_handle_is_null(bkg_renderer_t) || !state || !bridge ||
		!te4_renderer_context_is_frame_active(renderer_current_context()))
		return FALSE;
	if (te4_renderer_legacy_texture_draw_bridge_clip_is_empty(bridge))
		return TRUE;
	memset(&desc, 0, sizeof(desc));
	desc.binding.logical_unit = 0;
	desc.binding.view.texture = bkg_renderer_t;
	desc.binding.view.uv_scale[0] = 1.0f;
	desc.binding.view.uv_scale[1] = 1.0f;
	desc.binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	desc.binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	desc.binding.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	desc.binding.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	desc.binding.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	for (vertex = 0; vertex < 4; ++vertex) {
		desc.quad.position[vertex][0] = vertices[vertex * 2u];
		desc.quad.position[vertex][1] = vertices[vertex * 2u + 1u];
		desc.quad.position[vertex][2] = 0.0f;
		memcpy(desc.quad.color[vertex], &colors[vertex * 4u],
			sizeof(desc.quad.color[vertex]));
		memcpy(desc.quad.uv[vertex], &texcoords[vertex * 2u],
			sizeof(desc.quad.uv[vertex]));
	}
	status = te4_renderer_legacy_state_bind_texture(state, &desc.binding);
	if (status != TE4_RENDERER_OK) {
		error.message[0] = '\0';
		wait_report_renderer_failure("Wait logical Texture binding", status,
			&error);
		exit_engine = TRUE;
		return TRUE;
	}
	renderer_compat_legacy_texture_unit_invalidate(0u);
	result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
		bridge, &desc, &error);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		wait_report_renderer_failure("Wait Texture DrawCommand",
			TE4_RENDERER_BACKEND_FAILURE, &error);
		exit_engine = TRUE;
		return TRUE;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SKIPPED) return TRUE;
	if (result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) return FALSE;
	if (!renderer_has_native_gl()) return TRUE;
	return !renderer_compat_resolved_draw_needs_native_twin();
}

static void wait_renderer_release_texture(void)
{
	te4_renderer_context *context;
	te4_renderer_legacy_state_adapter *state;
	te4_renderer_error error = {0};
	te4_renderer_status status;

	if (te4_renderer_handle_is_null(bkg_renderer_t)) return;
	context = renderer_current_context();
	state = renderer_legacy_state();
	if (state)
		(void)te4_renderer_legacy_state_clear_texture(state, bkg_renderer_t);
	renderer_invalidate_legacy_native_texture_handle(bkg_renderer_t);
	status = context ? te4_renderer_context_destroy_texture(context,
		bkg_renderer_t, &error) : TE4_RENDERER_INVALID_STATE;
	bkg_renderer_t = te4_renderer_null_handle();
	if (status == TE4_RENDERER_OK) return;
	if (!context) error.message[0] = '\0';
	wait_report_renderer_failure("Wait Texture release", status, &error);
	exit_engine = TRUE;
}

static int draw_last_frame(lua_State *L)
{
	bool has_native_gl = renderer_has_native_gl();

	if (!bkg_t && te4_renderer_handle_is_null(bkg_renderer_t)) {
		if (!has_native_gl && waiting > 0)
			wait_mark_non_gl_fallback_unsupported(
				"wait drawLastFrame has no captured frame without native rendering");
		return 0;
	}

	float w = screen_width / screen_zoom;
	float h = screen_height / screen_zoom;

	GLfloat btexcoords[2*4] = {
		0, (float)screen_height/(float)bkg_realh,
		(float)screen_width/(float)bkg_realw, (float)screen_height/(float)bkg_realh,
		(float)screen_width/(float)bkg_realw, 0,
		0, 0
	};
	float renderer_texcoords[2*4] = {
		0, 0,
		(float)screen_width/(float)bkg_realw, 0,
		(float)screen_width/(float)bkg_realw,
			(float)screen_height/(float)bkg_realh,
		0, (float)screen_height/(float)bkg_realh,
	};
	GLfloat bcolors[4*4] = { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1 };
	GLfloat bvertices[2*4] = {
		0, 0,
		w, 0,
		w, h,
		0, h,
	};
	if (wait_renderer_try_draw(bvertices, renderer_texcoords, bcolors))
		return 0;
	if (!has_native_gl) {
		renderer_compat_legacy_texture_unit_invalidate(0u);
		wait_mark_non_gl_fallback_unsupported(
			"wait drawLastFrame fell back without native rendering");
		return 0;
	}
	if (!bkg_t) return 0;
	glTexCoordPointer(2, GL_FLOAT, 0, btexcoords);
	glColorPointer(4, GL_FLOAT, 0, bcolors);
	tglBindTexture(GL_TEXTURE_2D, bkg_t);
	glVertexPointer(2, GL_FLOAT, 0, bvertices);
	glDrawArrays(GL_QUADS, 0, 4);
	return 0;
}

bool draw_waiting(lua_State *L)
{
	if (!waiting) return FALSE;

	if (wait_draw_ref != LUA_NOREF)
	{
		lua_rawgeti(L, LUA_REGISTRYINDEX, wait_draw_ref);
		if (lua_isfunction(L, -1)) lua_call(L, 0, 0);
		else lua_pop(L, 1);
	}
	else draw_last_frame(L);

	return TRUE;
}

bool is_waiting()
{
	if (!waiting) return FALSE;
	return TRUE;
}

extern int requested_fps;
static void hook_wait_display(lua_State *L, lua_Debug *ar)
{
	if (!manual_ticks_enabled) waited_count++;
	SDL_PumpEvents();

	static int last_tick = 0;
	int now = SDL_GetTicks();
	if (now - last_tick < (3000 / requested_fps)) return;
	last_tick = now;
	redraw_now(redraw_type_normal);
}

extern long draw_tick_skip;
static int enable(lua_State *L)
{
	wait_renderer_capture_result capture_result;

	waiting++;

	// Grab currently displayed stuff
	if (waiting == 1)
	{
		waited_count = 0;
		waited_count_max = 0;
		manual_ticks_enabled = FALSE;
		waited_ticks = SDL_GetTicks();

		int w = screen_width;
		int h = screen_height;

		bkg_w = w;
		bkg_h = h;

		// In case we can't support NPOT textures round up to nearest POT
		bkg_realw=1;
		bkg_realh=1;
		while (bkg_realw < w) bkg_realw *= 2;
		while (bkg_realh < h) bkg_realh *= 2;
		capture_result = wait_renderer_capture_presented(w, h, bkg_realw,
			bkg_realh);
		if (capture_result == WAIT_RENDERER_CAPTURE_FAILED) {
			waiting = 0;
			lua_pushboolean(L, FALSE);
			lua_pushnumber(L, 0);
			return 2;
		}

		/* Keep the original OpenGL snapshot as a migration shadow and as the
		 * fallback for unsupported state/custom callback paths. */
		if (renderer_has_native_gl()) {
			SDL_GL_SwapWindow(window);

			glGenTextures(1, &bkg_t);
			tglBindTexture(GL_TEXTURE_2D, bkg_t);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);

			glTexImage2D(GL_TEXTURE_2D, 0, 3, bkg_realw, bkg_realh, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
			glCopyTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 0, 0, w, h);
			printf("Make wait background texture %d : %dx%d (%d, %d)\n", bkg_t, w, h, bkg_realw, bkg_realh);
		} else {
			bkg_t = 0;
			if (capture_result != WAIT_RENDERER_CAPTURE_READY)
				wait_mark_non_gl_fallback_unsupported(
					"wait capture fell back without native rendering");
		}

		int count = 300;
		if (lua_isnumber(L, 1)) count = lua_tonumber(L, 1);
		if (!lua_gethookmask(L))
		{
			lua_sethook(L, hook_wait_display, LUA_MASKCOUNT, count);
			wait_hooked = count;
		}

		if (lua_isfunction(L, 2))
		{
			lua_pushvalue(L, 2);
			lua_call(L, 0, 1);
			wait_draw_ref = luaL_ref(L, LUA_REGISTRYINDEX);
		}

		redraw_now(redraw_type_normal);
	}

	lua_pushboolean(L, waiting == 1);
	lua_pushnumber(L, waiting);
	return 2;
}

static int disable(lua_State *L)
{
	bool force_all = lua_toboolean(L, 1) ? TRUE : FALSE;

	if (waiting <= 0)
	{
		waiting = 0;
		lua_pushboolean(L, FALSE);
		lua_pushnumber(L, 0);
		return 2;
	}
	if (force_all)
		waiting = 0;
	else
		waiting--;
	if (waiting <= 0)
	{
		waiting = 0;
		wait_renderer_release_texture();
		if (bkg_t)
		{
			if (renderer_has_native_gl()) glDeleteTextures(1, &bkg_t);
			bkg_t = 0;
		}
		if (wait_hooked)
		{
			lua_sethook(L, NULL, 0, 0);
			wait_hooked = 0;
		}
		if (wait_draw_ref != LUA_NOREF)
		{
			luaL_unref(L, LUA_REGISTRYINDEX, wait_draw_ref);
			wait_draw_ref = LUA_NOREF;
		}
		manual_ticks_enabled = FALSE;
		waited_ticks = SDL_GetTicks() - waited_ticks;
		printf("Wait finished, counted %d, %ld ticks\n", waited_count, waited_ticks);

		waited_count = 0;
		waited_count_max = 0;
	}
	lua_pushboolean(L, waiting > 0);
	lua_pushnumber(L, waiting);
	return 2;
}

static int enable_manual_tick(lua_State *L)
{
	if (!waiting) return 0;
	manual_ticks_enabled = lua_toboolean(L, 1);
	if (!manual_ticks_enabled) lua_sethook(L, hook_wait_display, LUA_MASKCOUNT, wait_hooked);
	else lua_sethook(L, NULL, 0, 0);
	return 0;
}

static int manual_tick(lua_State *L)
{
	if (!waiting) return 0;
	if (manual_ticks_enabled)
	{
		waited_count += lua_tonumber(L, 1);
		hook_wait_display(L, NULL);
	}
	return 0;
}

static int add_max_ticks(lua_State *L)
{
	if (!waiting) return 0;
	waited_count_max += lua_tonumber(L, 1);
	return 0;
}

static int get_ticks(lua_State *L)
{
	lua_pushnumber(L, waited_count);
	lua_pushnumber(L, waited_count_max);
	return 2;
}

static int is_waiting_lua(lua_State *L)
{
	lua_pushboolean(L, waiting > 0);
	return 1;
}

static const struct luaL_Reg mainlib[] =
{
	{"drawLastFrame", draw_last_frame},
	{"enable", enable},
	{"disable", disable},
	{"isWaiting", is_waiting_lua},
	{"enableManualTick", enable_manual_tick},
	{"manualTick", manual_tick},
	{"addMaxTicks", add_max_ticks},
	{"getTicks", get_ticks},
	{NULL, NULL},
};

int luaopen_wait(lua_State *L)
{
	luaL_openlib(L, "core.wait", mainlib, 0);
	lua_pop(L, 1);
	return 1;
}
