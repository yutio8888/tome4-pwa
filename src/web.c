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
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "physfs.h"
#include "core_lua.h"
#include "types.h"
#include "main.h"
#include "getself.h"
#include "te4web.h"
#include "web-external.h"
#include "lua_externs.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/texture.h"

#if defined(SELFEXE_LINUX) || defined(SELFEXE_BSD)
#include <unistd.h>
#endif

/*
 * Grab web browser methods -- availabe only here
 */
static bool webcore = FALSE;
static void (*te4_web_setup)(
	int, char**, char*,
	void*(*)(), void(*)(void*), void(*)(void*), void(*)(void*),
	void* (*)(int, int), void (*)(void*), void (*)(void*, int, int, const void*),
	void (*)(bool*, bool*, bool*, bool*),
	void (*)(int handlers, const char *fct, int nb_args, WebJsValue *args, WebJsValue *ret)
);
static void (*te4_web_initialize)(const char *locales, const char *pak);
static void (*te4_web_shutdown)();
static void (*te4_web_do_update)(void (*cb)(WebEvent*));
static void (*te4_web_new)(web_view_type *view, int w, int h);
static bool (*te4_web_close)(web_view_type *view);
static void* (*te4_web_toscreen)(web_view_type *view, int *w, int *h);
static bool (*te4_web_loading)(web_view_type *view);
static void (*te4_web_focus)(web_view_type *view, bool focus);
static void (*te4_web_inject_mouse_move)(web_view_type *view, int x, int y);
static void (*te4_web_inject_mouse_wheel)(web_view_type *view, int x, int y);
static void (*te4_web_inject_mouse_button)(web_view_type *view, int kind, bool up);
static void (*te4_web_inject_key)(web_view_type *view, int scancode, int asymb, const char *uni, int unilen, bool up);
static void (*te4_web_download_action)(web_view_type *view, long id, const char *path);
static void (*te4_web_reply_local)(int id, const char *mime, const char *result, size_t len);
static void (*te4_web_load_url)(web_view_type *view, const char *url);
static void (*te4_web_set_js_call)(web_view_type *view, const char *name);
extern bool exit_engine;

#define TE4_WEB_CPU_FRAME_MAGIC UINT32_C(0x57464247)

typedef struct te4_web_cpu_frame {
	uint32_t magic;
	SDL_Mutex *mutex;
	int width;
	int height;
	size_t row_pitch;
	size_t byte_count;
	uint8_t *pixels;
	uint64_t latest_generation;
	bool accept_updates;
	bool close_requested;
	bool resources_released;
	te4_renderer_context *gpu_owner;
	te4_renderer_handle renderer_texture;
	uint64_t renderer_uploaded_generation;
	GLuint raw_texture;
	uint64_t raw_uploaded_generation;
	struct te4_web_cpu_frame *next;
} te4_web_cpu_frame;

typedef enum te4_web_frame_draw_result {
	TE4_WEB_FRAME_DRAW_RAW = 0,
	TE4_WEB_FRAME_DRAW_RENDERER = 1,
	TE4_WEB_FRAME_DRAW_SKIPPED = 2,
	TE4_WEB_FRAME_DRAW_FAILED = -1
} te4_web_frame_draw_result;

static SDL_SpinLock web_frame_list_lock = 0;
static te4_web_cpu_frame *web_frame_list = NULL;

static void web_report_renderer_failure(const char *operation,
	te4_renderer_status status, const te4_renderer_error *error)
{
	fprintf(stderr, "[RENDERER] %s failed (%s)%s%s\n",
		operation ? operation : "Web frame operation",
		te4_renderer_status_name(status),
		error && error->message[0] ? ": " : "",
		error && error->message[0] ? error->message : "");
}

static te4_web_cpu_frame *web_cpu_frame(void *opaque)
{
	te4_web_cpu_frame *frame = (te4_web_cpu_frame *)opaque;

	return frame && frame->magic == TE4_WEB_CPU_FRAME_MAGIC ? frame : NULL;
}

static bool web_matrix_is_identity(const te4_renderer_matrix4 *matrix)
{
	static const float identity[16] = {
		1.0f, 0.0f, 0.0f, 0.0f,
		0.0f, 1.0f, 0.0f, 0.0f,
		0.0f, 0.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f,
	};

	return matrix && memcmp(matrix->elements, identity, sizeof(identity)) == 0;
}

static bool web_renderer_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot,
	const te4_web_cpu_frame *frame, float x, float y, float width,
	float height)
{
	uint32_t unit;

	if (!snapshot || !frame || !isfinite(x) || !isfinite(y) ||
		!isfinite(width) || !isfinite(height) || width <= 0.0f ||
		height <= 0.0f || !isfinite(x + width) || !isfinite(y + height) ||
		width < (float)frame->width ||
		height < (float)frame->height ||
		snapshot->depth_test ||
		snapshot->blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot->shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		!te4_renderer_handle_is_null(snapshot->target.target) ||
		snapshot->target.pixel_extent.width == 0 ||
		snapshot->target.pixel_extent.height == 0 ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.coordinate_width >
			(float)snapshot->target.pixel_extent.width ||
		snapshot->target.coordinate_height >
			(float)snapshot->target.pixel_extent.height ||
		snapshot->target.viewport.x != 0 ||
		snapshot->target.viewport.y != 0 ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height ||
		!web_matrix_is_identity(&snapshot->model_matrix))
		return FALSE;
	if (renderer_has_native_gl()) {
		for (unit = 1; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit)
			if (snapshot->texture_units[unit].status !=
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND)
				return FALSE;
	}
	return TRUE;
}

static te4_renderer_status web_restore_texture_unit_zero(
	te4_renderer_legacy_state_adapter *state,
	const te4_renderer_legacy_state_snapshot *snapshot)
{
	if (!state || !snapshot) return TE4_RENDERER_INVALID_ARGUMENT;
	switch (snapshot->texture_units[0].status) {
		case TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND:
			return te4_renderer_legacy_state_clear_texture_unit(state, 0);
		case TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED:
			return te4_renderer_legacy_state_bind_texture(state,
				&snapshot->texture_units[0].binding);
		case TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY:
			return te4_renderer_legacy_state_mark_texture_unit_legacy_only(
				state, 0);
		default:
			return TE4_RENDERER_INVALID_STATE;
	}
}

static bool web_frame_is_open(te4_web_cpu_frame *frame)
{
	bool open = FALSE;

	if (!frame || !frame->mutex) return FALSE;
	SDL_LockMutex(frame->mutex);
	open = frame->accept_updates && !frame->close_requested &&
		!frame->resources_released && frame->pixels != NULL;
	SDL_UnlockMutex(frame->mutex);
	return open;
}

static void *web_make_texture(int width, int height)
{
	te4_web_cpu_frame *frame;
	size_t row_pitch;
	size_t byte_count;
	size_t padded_row_pitch;

	if (width <= 0 || height <= 0 || SIZE_MAX / 4u < 2u ||
		(size_t)width > SIZE_MAX / 4u - 2u)
		return NULL;
	row_pitch = (size_t)width * 4u;
	padded_row_pitch = ((size_t)width + 2u) * 4u;
	if ((size_t)height > SIZE_MAX / row_pitch ||
		(size_t)height + 2u > SIZE_MAX / padded_row_pitch)
		return NULL;
	byte_count = row_pitch * (size_t)height;
	frame = (te4_web_cpu_frame *)calloc(1, sizeof(*frame));
	if (!frame) return NULL;
	frame->pixels = (uint8_t *)calloc(1, byte_count);
	frame->mutex = SDL_CreateMutex();
	if (!frame->pixels || !frame->mutex) {
		if (frame->mutex) SDL_DestroyMutex(frame->mutex);
		free(frame->pixels);
		free(frame);
		return NULL;
	}
	frame->magic = TE4_WEB_CPU_FRAME_MAGIC;
	frame->width = width;
	frame->height = height;
	frame->row_pitch = row_pitch;
	frame->byte_count = byte_count;
	frame->latest_generation = UINT64_C(1);
	frame->accept_updates = TRUE;
	frame->renderer_texture = te4_renderer_null_handle();

	SDL_LockSpinlock(&web_frame_list_lock);
	frame->next = web_frame_list;
	web_frame_list = frame;
	SDL_UnlockSpinlock(&web_frame_list_lock);
	return frame;
}

static void web_texture_update(void *opaque, int width, int height,
	const void *pixels)
{
	te4_web_cpu_frame *frame = web_cpu_frame(opaque);

	if (!frame || !pixels || width != frame->width ||
		height != frame->height)
		return;
	SDL_LockMutex(frame->mutex);
	if (frame->accept_updates && !frame->close_requested && frame->pixels) {
		memcpy(frame->pixels, pixels, frame->byte_count);
		++frame->latest_generation;
		if (frame->latest_generation == 0) ++frame->latest_generation;
	}
	SDL_UnlockMutex(frame->mutex);
}

static void web_del_texture(void *opaque)
{
	te4_web_cpu_frame *frame = web_cpu_frame(opaque);

	if (!frame) return;
	SDL_LockMutex(frame->mutex);
	frame->accept_updates = FALSE;
	frame->close_requested = TRUE;
	SDL_UnlockMutex(frame->mutex);
}

static void web_frame_release_gpu(te4_web_cpu_frame *frame,
	te4_renderer_context *context)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_error error;
	te4_renderer_status status;
	bool owns_context;

	if (!frame) return;
	owns_context = context && frame->gpu_owner == context;
	if (!te4_renderer_handle_is_null(frame->renderer_texture)) {
		if (owns_context && state)
			(void)te4_renderer_legacy_state_clear_texture(state,
				frame->renderer_texture);
		if (owns_context)
			renderer_invalidate_legacy_native_texture_handle(
				frame->renderer_texture);
		if (owns_context) {
			status = te4_renderer_context_destroy_texture(context,
				frame->renderer_texture, &error);
			if (status != TE4_RENDERER_OK) {
				web_report_renderer_failure("Web Texture release", status,
					&error);
				exit_engine = TRUE;
			}
		}
		frame->renderer_texture = te4_renderer_null_handle();
	}
	frame->renderer_uploaded_generation = 0;
	if (frame->raw_texture) {
		GLuint raw_texture = frame->raw_texture;

		if (owns_context) {
			if (renderer_has_native_gl())
				glDeleteTextures(1, &frame->raw_texture);
			if (gl_c_texture == raw_texture) gl_c_texture = 0;
		}
		frame->raw_texture = 0;
	}
	frame->raw_uploaded_generation = 0;
	frame->gpu_owner = NULL;
}

static void web_frame_collect_closed(void)
{
	te4_web_cpu_frame *frame;

	SDL_LockSpinlock(&web_frame_list_lock);
	frame = web_frame_list;
	SDL_UnlockSpinlock(&web_frame_list_lock);
	for (; frame; frame = frame->next) {
		uint8_t *pixels = NULL;
		bool release = FALSE;

		SDL_LockMutex(frame->mutex);
		if (frame->close_requested && !frame->resources_released) {
			frame->accept_updates = FALSE;
			frame->resources_released = TRUE;
			pixels = frame->pixels;
			frame->pixels = NULL;
			release = TRUE;
		}
		SDL_UnlockMutex(frame->mutex);
		if (!release) continue;
		web_frame_release_gpu(frame, renderer_current_context());
		free(pixels);
	}
}

static void web_frame_registry_shutdown(void)
{
	te4_web_cpu_frame *frame;

	SDL_LockSpinlock(&web_frame_list_lock);
	frame = web_frame_list;
	web_frame_list = NULL;
	SDL_UnlockSpinlock(&web_frame_list_lock);
	while (frame) {
		te4_web_cpu_frame *next = frame->next;

		web_frame_release_gpu(frame, renderer_current_context());
		free(frame->pixels);
		frame->pixels = NULL;
		frame->magic = 0;
		SDL_DestroyMutex(frame->mutex);
		frame->mutex = NULL;
		free(frame);
		frame = next;
	}
}

void te4_web_renderer_context_will_destroy(te4_renderer_context *context)
{
	te4_web_cpu_frame *frame;

	if (!context) return;
	SDL_LockSpinlock(&web_frame_list_lock);
	frame = web_frame_list;
	SDL_UnlockSpinlock(&web_frame_list_lock);
	for (; frame; frame = frame->next)
		if (frame->gpu_owner == context)
			web_frame_release_gpu(frame, context);
}

static int web_frame_ensure_renderer_texture(te4_web_cpu_frame *frame,
	te4_renderer_error *error)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_texture_desc texture_desc;
	te4_renderer_status status;
	bool open;

	if (!frame || !context ||
		!te4_renderer_context_is_frame_active(context))
		return 0;
	if (frame->gpu_owner && frame->gpu_owner != context) {
		frame->renderer_texture = te4_renderer_null_handle();
		frame->renderer_uploaded_generation = 0;
		frame->raw_texture = 0;
		frame->raw_uploaded_generation = 0;
		frame->gpu_owner = NULL;
	}
	SDL_LockMutex(frame->mutex);
	open = frame->accept_updates && !frame->close_requested &&
		frame->pixels != NULL;
	SDL_UnlockMutex(frame->mutex);
	if (!open) return 0;
	if (te4_renderer_handle_is_null(frame->renderer_texture)) {
		memset(&texture_desc, 0, sizeof(texture_desc));
		texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
		texture_desc.width = (uint32_t)frame->width + 2u;
		texture_desc.height = (uint32_t)frame->height + 2u;
		texture_desc.depth = 1;
		texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		status = te4_renderer_context_create_texture(context, &texture_desc,
			"legacy-web-cpu-frame", &frame->renderer_texture, error);
		if (status == TE4_RENDERER_UNSUPPORTED) return 0;
		if (status != TE4_RENDERER_OK) {
			web_report_renderer_failure("Web Texture creation", status, error);
			exit_engine = TRUE;
			return -1;
		}
		frame->gpu_owner = context;
	}
	return 1;
}

static int web_frame_upload_renderer_texture(te4_web_cpu_frame *frame,
	te4_renderer_error *error)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_status status;
	uint8_t *padded_pixels = NULL;
	uint64_t latest_generation;
	size_t padded_row_pitch;
	size_t padded_byte_count;
	int row;

	if (!frame || !context || frame->gpu_owner != context ||
		te4_renderer_handle_is_null(frame->renderer_texture) ||
		!te4_renderer_context_is_frame_active(context)) {
		if (error)
			snprintf(error->message, sizeof(error->message),
				"Web Texture upload has no active context-owned Texture");
		web_report_renderer_failure("Web CPU frame upload",
			TE4_RENDERER_INVALID_STATE, error);
		exit_engine = TRUE;
		return -1;
	}

	SDL_LockMutex(frame->mutex);
	if (!frame->accept_updates || frame->close_requested || !frame->pixels) {
		SDL_UnlockMutex(frame->mutex);
		return 0;
	}
	latest_generation = frame->latest_generation;
	if (frame->renderer_uploaded_generation == latest_generation) {
		SDL_UnlockMutex(frame->mutex);
		return 1;
	}
	padded_row_pitch = ((size_t)frame->width + 2u) * 4u;
	padded_byte_count = padded_row_pitch * ((size_t)frame->height + 2u);
	padded_pixels = (uint8_t *)calloc(1, padded_byte_count);
	if (padded_pixels) {
		for (row = 0; row < frame->height; ++row)
			memcpy(padded_pixels + (size_t)(row + 1) * padded_row_pitch + 4u,
				frame->pixels + (size_t)row * frame->row_pitch,
				frame->row_pitch);
	}
	SDL_UnlockMutex(frame->mutex);
	if (!padded_pixels) {
		error->message[0] = '\0';
		web_report_renderer_failure("Web padded-border staging",
			TE4_RENDERER_OUT_OF_MEMORY, error);
		exit_engine = TRUE;
		return -1;
	}
	memset(&upload, 0, sizeof(upload));
	upload.texture = frame->renderer_texture;
	upload.region.width = (uint32_t)frame->width + 2u;
	upload.region.height = (uint32_t)frame->height + 2u;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	upload.row_pitch = padded_row_pitch;
	upload.slice_pitch = padded_byte_count;
	upload.pixels = padded_pixels;
	upload.byte_count = padded_byte_count;
	status = te4_renderer_context_upload_texture(context, &upload, error);
	free(padded_pixels);
	if (status == TE4_RENDERER_OK)
		frame->renderer_uploaded_generation = latest_generation;
	if (status == TE4_RENDERER_OK) return 1;
	web_report_renderer_failure("Web CPU frame upload", status, error);
	exit_engine = TRUE;
	return -1;
}

static int web_frame_prepare_raw_texture(te4_web_cpu_frame *frame)
{
	GLenum gl_error;
	GLfloat largest_supported_anisotropy;
	uint64_t latest_generation;

	if (!renderer_has_native_gl()) return 0;
	if (!frame || !web_frame_is_open(frame)) return 0;
	SDL_LockMutex(frame->mutex);
	if (!frame->accept_updates || frame->close_requested || !frame->pixels) {
		SDL_UnlockMutex(frame->mutex);
		return 0;
	}
	latest_generation = frame->latest_generation;
	while (glGetError() != GL_NO_ERROR) {}
	tglActiveTexture(GL_TEXTURE0);
	if (!frame->raw_texture) {
		glGenTextures(1, &frame->raw_texture);
		tfglBindTexture(GL_TEXTURE_2D, frame->raw_texture);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP);
		glGetFloatv(GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT,
			&largest_supported_anisotropy);
		glTexParameterf(GL_TEXTURE_2D, GL_TEXTURE_MAX_ANISOTROPY_EXT,
			largest_supported_anisotropy);
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, frame->width,
			frame->height, 0, GL_BGRA, GL_UNSIGNED_BYTE, frame->pixels);
		frame->raw_uploaded_generation = latest_generation;
		if (!frame->gpu_owner) frame->gpu_owner = renderer_current_context();
	} else {
		tfglBindTexture(GL_TEXTURE_2D, frame->raw_texture);
		if (frame->raw_uploaded_generation != latest_generation) {
			glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, frame->width,
				frame->height, GL_BGRA, GL_UNSIGNED_BYTE, frame->pixels);
			frame->raw_uploaded_generation = latest_generation;
		}
	}
	gl_error = glGetError();
	SDL_UnlockMutex(frame->mutex);
	if (gl_error == GL_NO_ERROR && frame->raw_texture) return 1;
	fprintf(stderr,
		"[RENDERER] Web raw shadow creation/update failed (OpenGL %u)\n",
		(unsigned int)gl_error);
	if (frame->raw_texture) {
		GLuint raw_texture = frame->raw_texture;

		glDeleteTextures(1, &frame->raw_texture);
		if (gl_c_texture == raw_texture) gl_c_texture = 0;
		frame->raw_texture = 0;
	}
	frame->raw_uploaded_generation = 0;
	exit_engine = TRUE;
	return -1;
}

static te4_web_frame_draw_result web_draw_cpu_frame(void *opaque,
	float x, float y, float width, float height)
{
	te4_web_cpu_frame *frame = web_cpu_frame(opaque);
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result draw_result;
	te4_renderer_error error;
	te4_renderer_status status;
	int renderer_ready;
	int raw_ready;
	uint32_t vertex;
	GLfloat texcoords[2 * 4] = {
		0.0f, 0.0f,
		0.0f, 1.0f,
		1.0f, 1.0f,
		1.0f, 0.0f,
	};
	GLfloat colors[4 * 4] = {
		1.0f, 1.0f, 1.0f, 1.0f,
		1.0f, 1.0f, 1.0f, 1.0f,
		1.0f, 1.0f, 1.0f, 1.0f,
		1.0f, 1.0f, 1.0f, 1.0f,
	};
	GLfloat vertices[2 * 4] = {
		x, y,
		x, y + height,
		x + width, y + height,
		x + width, y,
	};

	if (!frame || !web_frame_is_open(frame) || width <= 0.0f ||
		height <= 0.0f)
		return TE4_WEB_FRAME_DRAW_RAW;
	if (context && state && bridge &&
		te4_renderer_context_is_frame_active(context) &&
		te4_renderer_legacy_state_snapshot_current(state, &snapshot) ==
			TE4_RENDERER_OK && web_renderer_state_is_supported(&snapshot,
				frame, x, y, width, height)) {
		renderer_ready = web_frame_ensure_renderer_texture(frame, &error);
		if (renderer_ready < 0) return TE4_WEB_FRAME_DRAW_FAILED;
		if (renderer_ready == 0) goto raw_fallback;
		memset(&desc, 0, sizeof(desc));
		desc.binding.logical_unit = 0;
		desc.binding.view.texture = frame->renderer_texture;
		/* Legacy GL_CLAMP blends the default transparent border at normalized
		 * edges. A one-texel zero border plus this affine view reproduces that
		 * behavior on APIs which only expose clamp-to-edge. */
		desc.binding.view.uv_scale[0] = (float)frame->width /
			(float)((uint32_t)frame->width + 2u);
		desc.binding.view.uv_scale[1] = (float)frame->height /
			(float)((uint32_t)frame->height + 2u);
		desc.binding.view.uv_bias[0] = 1.0f /
			(float)((uint32_t)frame->width + 2u);
		desc.binding.view.uv_bias[1] = 1.0f /
			(float)((uint32_t)frame->height + 2u);
		desc.binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
		desc.binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
		desc.binding.sampler.address_u =
			TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		desc.binding.sampler.address_v =
			TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
		desc.binding.sampler.address_w =
			TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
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
		status = te4_renderer_legacy_state_bind_texture(state,
			&desc.binding);
		if (status != TE4_RENDERER_OK) {
			error.message[0] = '\0';
			web_report_renderer_failure("Web logical Texture binding", status,
				&error);
			exit_engine = TRUE;
			return TE4_WEB_FRAME_DRAW_FAILED;
		}
		draw_result =
			te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
				bridge, &desc, &error);
		if (draw_result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			status = web_restore_texture_unit_zero(state, &snapshot);
			if (status != TE4_RENDERER_OK) {
				error.message[0] = '\0';
				web_report_renderer_failure(
					"Web preflight Texture-state restore", status, &error);
				exit_engine = TRUE;
				return TE4_WEB_FRAME_DRAW_FAILED;
			}
			if (draw_result == TE4_RENDERER_LEGACY_DRAW_SKIPPED)
				return TE4_WEB_FRAME_DRAW_SKIPPED;
			if (draw_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK)
				goto raw_fallback;
			web_report_renderer_failure("Web Texture DrawCommand preflight",
				TE4_RENDERER_BACKEND_FAILURE, &error);
			exit_engine = TRUE;
			return TE4_WEB_FRAME_DRAW_FAILED;
		}
		renderer_ready = web_frame_upload_renderer_texture(frame, &error);
		if (renderer_ready <= 0) {
			status = web_restore_texture_unit_zero(state, &snapshot);
			if (status != TE4_RENDERER_OK) {
				error.message[0] = '\0';
				web_report_renderer_failure(
					"Web upload Texture-state restore", status, &error);
				exit_engine = TRUE;
				return TE4_WEB_FRAME_DRAW_FAILED;
			}
			if (renderer_ready == 0) goto raw_fallback;
			return TE4_WEB_FRAME_DRAW_FAILED;
		}
		draw_result =
			te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &desc, &error);
		if (draw_result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			renderer_compat_legacy_texture_unit_invalidate(0u);
			return TE4_WEB_FRAME_DRAW_RENDERER;
		}
		status = web_restore_texture_unit_zero(state, &snapshot);
		if (status != TE4_RENDERER_OK) {
			error.message[0] = '\0';
			web_report_renderer_failure(
				"Web failed-draw Texture-state restore", status, &error);
			exit_engine = TRUE;
			return TE4_WEB_FRAME_DRAW_FAILED;
		}
		if (draw_result == TE4_RENDERER_LEGACY_DRAW_SKIPPED)
			return TE4_WEB_FRAME_DRAW_SKIPPED;
		if (draw_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			!error.message[0])
			snprintf(error.message, sizeof(error.message),
				"resolved Web draw changed after successful preflight");
		web_report_renderer_failure("Web Texture DrawCommand",
			draw_result == TE4_RENDERER_LEGACY_DRAW_FALLBACK ?
				TE4_RENDERER_INVALID_STATE : TE4_RENDERER_BACKEND_FAILURE,
			&error);
		exit_engine = TRUE;
		return TE4_WEB_FRAME_DRAW_FAILED;
	}

raw_fallback:
	if (!renderer_has_native_gl()) {
		te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
			renderer_legacy_fbo_scope_resolver();

		if (web_frame_is_open(frame)) {
			renderer_compat_legacy_texture_unit_invalidate(0u);
			if (state)
				(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(
					state, 0);
		}
		if (fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0)
			te4_renderer_legacy_fbo_scope_mark_unsupported(fbo_scope,
				"web CPU frame draw fell back without native rendering");
		return TE4_WEB_FRAME_DRAW_RAW;
	}
	raw_ready = web_frame_prepare_raw_texture(frame);
	if (raw_ready < 0) return TE4_WEB_FRAME_DRAW_FAILED;
	if (!raw_ready) return TE4_WEB_FRAME_DRAW_RAW;
	if (state) {
		status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, 0);
		if (status != TE4_RENDERER_OK) {
			error.message[0] = '\0';
			web_report_renderer_failure("Web raw Texture state", status,
				&error);
			exit_engine = TRUE;
			return TE4_WEB_FRAME_DRAW_FAILED;
		}
	}
	glColorPointer(4, GL_FLOAT, 0, colors);
	glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
	glVertexPointer(2, GL_FLOAT, 0, vertices);
	glDrawArrays(GL_QUADS, 0, 4);
	return TE4_WEB_FRAME_DRAW_RAW;
}

static int lua_web_new(lua_State *L) {
	int w = luaL_checknumber(L, 1);
	int h = luaL_checknumber(L, 2);

	web_view_type *view = (web_view_type*)lua_newuserdata(L, sizeof(web_view_type));
	auxiliar_setclass(L, "web{view}", -1);

	lua_pushvalue(L, 3);
	view->handlers = luaL_ref(L, LUA_REGISTRYINDEX);

	te4_web_new(view, w, h);

	return 1;
}

static int lua_web_close(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	if (webcore) {
		if (!te4_web_close(view)) {
			luaL_unref(L, LUA_REGISTRYINDEX, view->handlers);
		}
		web_frame_collect_closed();
	} else if (view->handlers != LUA_NOREF) {
		luaL_unref(L, LUA_REGISTRYINDEX, view->handlers);
		view->handlers = LUA_NOREF;
	}
	return 0;
}

static int lua_web_load_url(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	const char* url = luaL_checkstring(L, 2);
	te4_web_load_url(view, url);
	return 0;
}

static int lua_web_usable(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	int w = -1, h = -1;
	void *frame = te4_web_toscreen(view, &w, &h);
	lua_pushboolean(L, web_frame_is_open(web_cpu_frame(frame)) ? TRUE : FALSE);
	return 1;
}

static int lua_web_toscreen(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int w = -1;
	int h = -1;
	if (lua_isnumber(L, 4)) w = lua_tonumber(L, 4);
	if (lua_isnumber(L, 5)) h = lua_tonumber(L, 5);
	void *frame = te4_web_toscreen(view, &w, &h);

	if (frame)
		(void)web_draw_cpu_frame(frame, (float)x, (float)y, (float)w,
			(float)h);
	return 0;
}

static int lua_web_loading(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);

	lua_pushboolean(L, te4_web_loading(view));
	return 1;
}

static int lua_web_focus(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	te4_web_focus(view, lua_toboolean(L, 2));
	return 0;
}

static int lua_web_inject_mouse_move(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);

	te4_web_inject_mouse_move(view, x, y);
	return 0;
}

static int lua_web_inject_mouse_wheel(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);

	te4_web_inject_mouse_wheel(view, x, y);
	return 0;
}

static int lua_web_inject_mouse_button(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	bool up = lua_toboolean(L, 2);
	int kind = luaL_checknumber(L, 3);

	te4_web_inject_mouse_button(view, kind, up);
	return 0;
}

static int lua_web_inject_key(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	bool up = lua_toboolean(L, 2);
	int scancode = lua_tonumber(L, 3);
	int asymb = lua_tonumber(L, 4);
	const char *uni = NULL;
	size_t unilen = 0;
	if (lua_isstring(L, 5)) uni = lua_tolstring(L, 5, &unilen);

	te4_web_inject_key(view, scancode, asymb, uni, unilen, up);
	return 0;
}

static int lua_web_download_action(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	long id = lua_tonumber(L, 2);
	if (lua_isstring(L, 3)) {
		const char *path = lua_tostring(L, 3);
		if (!physfs_check_allow_path_write(L, path)) return 0;
		te4_web_download_action(view, id, path);
	} else {
		te4_web_download_action(view, id, NULL);
	}
	return 0;
}

static int lua_web_set_method(lua_State *L) {
	web_view_type *view = (web_view_type*)auxiliar_checkclass(L, "web{view}", 1);
	const char *name = luaL_checkstring(L, 2);
	te4_web_set_js_call(view, name);
	return 0;
}

static int lua_web_local_reply_file(lua_State *L) {
	int id = lua_tonumber(L, 1);
	const char *mime = luaL_checkstring(L, 2);
	const char *file = luaL_checkstring(L, 3);

	PHYSFS_file *f = PHYSFS_openRead(file);
	if (!f) {
		te4_web_reply_local(id, mime, NULL, 0);
		return 0;
	}

	size_t len = PHYSFS_fileLength(f);
	char *data = malloc(len * sizeof(char));
	size_t read = 0;
	while (read < len) {
		size_t rl = PHYSFS_read(f, data + read, sizeof(char), len - read);
		if (rl <= 0) break;
		read += rl;
	}
	PHYSFS_close(f);

	te4_web_reply_local(id, mime, data, read);
	return 0;
}

static int lua_web_local_reply_data(lua_State *L) {
	int id = lua_tonumber(L, 1);
	const char *mime = luaL_checkstring(L, 2);
	size_t len;
	const char *data = luaL_checklstring(L, 3, &len);

	te4_web_reply_local(id, mime, data, len);
	return 0;
}

static const struct luaL_Reg view_reg[] =
{
	{"__gc", lua_web_close},
	{"usable", lua_web_usable},
	{"downloadAction", lua_web_download_action},
	{"loadURL", lua_web_load_url},
	{"toScreen", lua_web_toscreen},
	{"focus", lua_web_focus},
	{"loading", lua_web_loading},
	{"injectMouseMove", lua_web_inject_mouse_move},
	{"injectMouseWheel", lua_web_inject_mouse_wheel},
	{"injectMouseButton", lua_web_inject_mouse_button},
	{"injectKey", lua_web_inject_key},
	{"setMethod", lua_web_set_method},
	{NULL, NULL},
};

static const struct luaL_Reg weblib[] =
{
	{"new", lua_web_new},
	{"localReplyData", lua_web_local_reply_data},
	{"localReplyFile", lua_web_local_reply_file},
	{NULL, NULL},
};

int browsers_count = 0;
static lua_State *he_L;
static void handle_event(WebEvent *event) {
	switch (event->kind) {
		case TE4_WEB_EVENT_TITLE_CHANGE:
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_title");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushstring(he_L, event->data.title);
				docall(he_L, 1, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_REQUEST_POPUP_URL:
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_popup");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushstring(he_L, event->data.popup.url);
				lua_pushnumber(he_L, event->data.popup.w);
				lua_pushnumber(he_L, event->data.popup.h);
				docall(he_L, 3, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_DOWNLOAD_REQUEST:
			printf("[WEBCORE] download request %ld = %s :: %s :: %s\n", event->data.download_request.id, event->data.download_request.url, event->data.download_request.name, event->data.download_request.mime);
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_download_request");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushnumber(he_L, event->data.download_request.id);
				lua_pushstring(he_L, event->data.download_request.url);
				lua_pushstring(he_L, event->data.download_request.name);
				lua_pushstring(he_L, event->data.download_request.mime);
				docall(he_L, 4, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_DOWNLOAD_UPDATE:
			printf("[WEBCORE] download update %ld = %ld :: %ld :: %d :: %ld\n", event->data.download_update.id, event->data.download_update.got, event->data.download_update.total, event->data.download_update.percent, event->data.download_update.speed);
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_download_update");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushnumber(he_L, event->data.download_update.id);
				lua_pushnumber(he_L, event->data.download_update.got);
				lua_pushnumber(he_L, event->data.download_update.total);
				lua_pushnumber(he_L, event->data.download_update.percent);
				lua_pushnumber(he_L, event->data.download_update.speed);
				docall(he_L, 5, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_DOWNLOAD_FINISH:
			printf("[WEBCORE] download finish %ld\n", event->data.download_finish.id);
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_download_finish");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushnumber(he_L, event->data.download_finish.id);
				docall(he_L, 1, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_LOADING:
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_loading");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushstring(he_L, event->data.loading.url);
				lua_pushnumber(he_L, event->data.loading.status);
				docall(he_L, 2, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_END_BROWSER:
			lua_rawgeti(he_L, LUA_REGISTRYINDEX, event->handlers);
			lua_pushstring(he_L, "on_crash");
			lua_gettable(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				docall(he_L, 0, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_LOCAL_REQUEST:
			lua_getglobal(he_L, "core");
			lua_getfield(he_L, -1, "webview");
			lua_getfield(he_L, -1, "responder");
			lua_remove(he_L, -2);
			lua_remove(he_L, -2);
			if (!lua_isnil(he_L, -1)) {
				lua_pushnumber(he_L, event->data.local_request.id);
				lua_pushstring(he_L, event->data.local_request.path);
				docall(he_L, 2, 0);
			} else lua_pop(he_L, 1);
			break;

		case TE4_WEB_EVENT_RUN_LUA:
			if (!luaL_loadstring(he_L, event->data.run_lua.code)) {
				docall(he_L, 0, 0);
			} else {
				printf("[WEBCORE] Failed to run lua code:\n%s\n ==>> Error: %s\n", event->data.run_lua.code, lua_tostring(he_L, -1));
				lua_pop(he_L, 1);
			}
			break;
		case TE4_WEB_EVENT_DELETE_TEXTURE:
			break;
		case TE4_WEB_EVENT_BROWSER_COUNT:
			browsers_count = event->data.count;
			printf("[WEBCORE] Browser count %d\n", browsers_count);
			break;
	}
}

void te4_web_update(lua_State *L) {
	if (webcore) {
		he_L = L;
		te4_web_do_update(handle_event);
	}
	web_frame_collect_closed();
}

void te4_web_init(lua_State *L) {
	if (!webcore) return;

	char *locales = PHYSFS_getDependentPath("/cef3/locales/");
	char *pak = PHYSFS_getDependentPath("/cef3/");
	te4_web_initialize(locales, pak);
	free(locales);
	free(pak);

	auxiliar_newclass(L, "web{view}", view_reg);
	luaL_openlib(L, "core.webview", weblib, 0);
	lua_pushstring(L, "kind");
	lua_pushstring(L, "cef3");
	lua_settable(L, -3);
	lua_settop(L, 0);
}

static void *web_mutex_create() {
	return (void*)SDL_CreateMutex();
}
static void web_mutex_destroy(void *mutex) {
	SDL_DestroyMutex((SDL_Mutex*)mutex);
}
static void web_mutex_lock(void *mutex) {
	SDL_LockMutex((SDL_Mutex*)mutex);
}
static void web_mutex_unlock(void *mutex) {
	SDL_UnlockMutex((SDL_Mutex*)mutex);
}

static void web_key_mods(bool *shift, bool *ctrl, bool *alt, bool *meta) {
	SDL_Keymod smod = SDL_GetModState();

	*shift = *ctrl = *alt = *meta = FALSE;
	if (smod & SDL_KMOD_SHIFT) *shift = TRUE;
	if (smod & SDL_KMOD_CTRL) *ctrl = TRUE;
	if (smod & SDL_KMOD_ALT) *alt = TRUE;
	if (smod & SDL_KMOD_GUI) *meta = TRUE;
}

static void web_instant_js(int handlers, const char *fct, int nb_args, WebJsValue *args, WebJsValue *ret) {
	lua_rawgeti(he_L, LUA_REGISTRYINDEX, handlers);
	lua_pushstring(he_L, fct);
	lua_gettable(he_L, -2);
	lua_remove(he_L, -2);
	if (!lua_isnil(he_L, -1)) {
		int i;
		for (i = 0; i < nb_args; i++) {
			if (args[i].kind == TE4_WEB_JS_NULL) lua_pushnil(he_L);
			else if (args[i].kind == TE4_WEB_JS_BOOLEAN) lua_pushboolean(he_L, args[i].data.b);
			else if (args[i].kind == TE4_WEB_JS_NUMBER) lua_pushnumber(he_L, args[i].data.n);
			else if (args[i].kind == TE4_WEB_JS_STRING) lua_pushstring(he_L, args[i].data.s);
		}
		if (!docall(he_L, nb_args, 1)) {
			if (lua_isnumber(he_L, -1)) {
				ret->kind = TE4_WEB_JS_NUMBER;
				ret->data.n = lua_tonumber(he_L, -1);
			} else if (lua_isstring(he_L, -1)) {
				ret->kind = TE4_WEB_JS_STRING;
				ret->data.s = lua_tostring(he_L, -1);
			} else if (lua_isboolean(he_L, -1)) {
				ret->kind = TE4_WEB_JS_BOOLEAN;
				ret->data.b = lua_toboolean(he_L, -1);
			} else {
				ret->kind = TE4_WEB_JS_NULL;
			}
			lua_pop(he_L, 1);
		} else {
			ret->kind = TE4_WEB_JS_NULL;
		}
	} else {
		ret->kind = TE4_WEB_JS_NULL;
		lua_pop(he_L, 1);
	}
}

void te4_web_load() {
	char *spawnname = NULL;
	char *libname = NULL;
	const char *self = get_self_executable(g_argc, g_argv);
#if defined(SELFEXE_LINUX) || defined(SELFEXE_BSD)
#if defined(TE4_RELPATH64)
	const char *spawnbname = "cef3spawn64";
	spawnname = malloc(strlen(self) + strlen(spawnbname) + 1);
	strcpy(spawnname, self);
	strcpy(strrchr(spawnname, '/') + 1, spawnbname);
	const char *name = "lib64/libte4-web.so";
	char *lib = malloc(strlen(self) + strlen(name) + 1);
	strcpy(lib, self);
	strcpy(strrchr(lib, '/') + 1, name);
	libname = lib;
	SDL_SharedObject *web = SDL_LoadObject(lib);
#elif defined(TE4_RELPATH32)
	const char *spawnbname = "cef3spawn32";
	spawnname = malloc(strlen(self) + strlen(spawnbname) + 1);
	strcpy(spawnname, self);
	strcpy(strrchr(spawnname, '/') + 1, spawnbname);
	const char *name = "lib/libte4-web.so";
	char *lib = malloc(strlen(self) + strlen(name) + 1);
	strcpy(lib, self);
	strcpy(strrchr(lib, '/') + 1, name);
	libname = lib;
	SDL_SharedObject *web = SDL_LoadObject(lib);
#else
	const char *spawnbname = "cef3spawn";
	spawnname = malloc(strlen(self) + strlen(spawnbname) + 1);
	strcpy(spawnname, self);
	strcpy(strrchr(spawnname, '/') + 1, spawnbname);
	const char *name = "libte4-web.so";
	char *lib = malloc(strlen(self) + strlen(name) + 1);
	strcpy(lib, self);
	strcpy(strrchr(lib, '/') + 1, name);
	libname = lib;
	SDL_SharedObject *web = SDL_LoadObject(lib);
#endif
#elif defined(SELFEXE_WINDOWS)
	const char *spawnbname = "cef3spawn.exe";
	spawnname = malloc(strlen(self) + strlen(spawnbname) + 1);
	strcpy(spawnname, self);
	strcpy(strrchr(spawnname, '\\') + 1, spawnbname);
	const char *name = "te4-web.dll";
	char *lib = malloc(strlen(self) + strlen(name) + 1);
	strcpy(lib, self);
	strcpy(strrchr(lib, '\\') + 1, name);
	libname = lib;
	SDL_SharedObject *web = SDL_LoadObject(lib);
#elif defined(SELFEXE_MACOSX)
	spawnname = NULL;
	const char *name = "libte4-web.dylib";
	char *lib = malloc(strlen(self) + strlen(name) + 1);
	strcpy(lib, self);
	strcpy(lib+strlen(self), name);
	libname = lib;
	SDL_SharedObject *web = SDL_LoadObject(lib);
#else
	void *web = NULL;
#endif
	printf("WebCore config: library(%s) spawn(%s)\n", libname ? libname : "--", spawnname ? spawnname : "--");
	printf("Loading WebCore: %s\n", web ? "loaded!" : SDL_GetError());

#if defined(SELFEXE_LINUX) || defined(SELFEXE_BSD)
	// Hack to fix a strange bug when it fails to load the library on some linux version it core dumps. So we restart a new process and tell it to not even try
	if (!web) {
		char **newargs = calloc(g_argc + 2, sizeof(char*));
		int i;
		for (i = 0; i < g_argc; i++) newargs[i] = g_argv[i];
		newargs[g_argc] = strdup("--no-web");
		newargs[g_argc+1] = NULL;
		execv(get_self_executable(g_argc, g_argv), newargs);
	}
#endif

	if (web) {
		webcore = TRUE;
		te4_web_setup = (void (*)(
			int, char**, char*,
			void*(*)(), void(*)(void*), void(*)(void*), void(*)(void*),
			void* (*)(int, int), void (*)(void*), void (*)(void*, int, int, const void*),
			void (*)(bool*, bool*, bool*, bool*),
			void (*)(int handlers, const char *fct, int nb_args, WebJsValue *args, WebJsValue *ret)
		)) SDL_LoadFunction(web, "te4_web_setup");
		te4_web_initialize = (void (*)(const char *locales, const char *pak)) SDL_LoadFunction(web, "te4_web_initialize");
		te4_web_shutdown = (void (*)()) SDL_LoadFunction(web, "te4_web_shutdown");
		te4_web_do_update = (void (*)(void (*cb)(WebEvent*))) SDL_LoadFunction(web, "te4_web_do_update");
		te4_web_new = (void (*)(web_view_type *view, int w, int h)) SDL_LoadFunction(web, "te4_web_new");
		te4_web_close = (bool (*)(web_view_type *view)) SDL_LoadFunction(web, "te4_web_close");
		te4_web_toscreen = (void* (*)(web_view_type *view, int *w, int *h)) SDL_LoadFunction(web, "te4_web_toscreen");
		te4_web_loading = (bool (*)(web_view_type *view)) SDL_LoadFunction(web, "te4_web_loading");
		te4_web_focus = (void (*)(web_view_type *view, bool focus)) SDL_LoadFunction(web, "te4_web_focus");
		te4_web_inject_mouse_move = (void (*)(web_view_type *view, int x, int y)) SDL_LoadFunction(web, "te4_web_inject_mouse_move");
		te4_web_inject_mouse_wheel = (void (*)(web_view_type *view, int x, int y)) SDL_LoadFunction(web, "te4_web_inject_mouse_wheel");
		te4_web_inject_mouse_button = (void (*)(web_view_type *view, int kind, bool up)) SDL_LoadFunction(web, "te4_web_inject_mouse_button");
		te4_web_inject_key = (void (*)(web_view_type *view, int scancode, int asymb, const char *uni, int unilen, bool up)) SDL_LoadFunction(web, "te4_web_inject_key");
		te4_web_download_action = (void (*)(web_view_type *view, long id, const char *path)) SDL_LoadFunction(web, "te4_web_download_action");
		te4_web_reply_local = (void (*)(int id, const char *mime, const char *result, size_t len)) SDL_LoadFunction(web, "te4_web_reply_local");
		te4_web_load_url = (void (*)(web_view_type *view, const char *url)) SDL_LoadFunction(web, "te4_web_load_url");
		te4_web_set_js_call = (void (*)(web_view_type *view, const char *name)) SDL_LoadFunction(web, "te4_web_set_js_call");

		te4_web_setup(
			g_argc, g_argv, spawnname,
			web_mutex_create, web_mutex_destroy, web_mutex_lock, web_mutex_unlock,
			web_make_texture, web_del_texture, web_texture_update,
			web_key_mods,
			web_instant_js
			);
	}
}

void te4_web_terminate() {
	if (webcore) {
		te4_web_shutdown();
		webcore = FALSE;
	}
	web_frame_registry_shutdown();
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
void *te4_web_renderer_selftest_create_frame(int width, int height)
{
	return web_make_texture(width, height);
}

void te4_web_renderer_selftest_update_frame(void *frame, int width,
	int height, const void *pixels)
{
	web_texture_update(frame, width, height, pixels);
}

int te4_web_renderer_selftest_draw_frame(void *frame, float x, float y,
	float width, float height)
{
	return (int)web_draw_cpu_frame(frame, x, y, width, height);
}

void te4_web_renderer_selftest_close_frame(void *frame)
{
	web_del_texture(frame);
	web_frame_collect_closed();
}

void te4_web_renderer_selftest_shutdown_frames(void)
{
	web_frame_registry_shutdown();
}
#endif
