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
#include "fov/fov.h"
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "auxiliar.h"
#include "types.h"
#include "script.h"
#include "physfs.h"
#include "physfsrwops.h"
#include "SFMT.h"
#include "mzip.h"
#include "zlib.h"
#include "main.h"
#include "useshader.h"
#include "core_lua.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_map_target.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer_compat/sdl_surface_upload.h"
#include "utf8proc/utf8proc.h"
#include <float.h>
#include <limits.h>
#include <math.h>
#include <time.h>
#include <locale.h>

#include <png.h>
#ifdef __ANDROID__
#include <jni.h>
#endif

extern SDL_Window *window;
extern bool exit_engine;

#define TE4_SDL_SRCALPHA    0x00010000
#define SDL_RLEACCEL        0x00004000
int SDL_SetAlpha(SDL_Surface * surface, Uint32 flag, Uint8 value)
{
    if (flag & TE4_SDL_SRCALPHA) {
        if (SDL_ISPIXELFORMAT_ALPHA(surface->format)) {
            value = 0xFF;
        }
        SDL_SetSurfaceAlphaMod(surface, value);
        SDL_SetSurfaceBlendMode(surface, SDL_BLENDMODE_BLEND);
    } else {
        SDL_SetSurfaceAlphaMod(surface, 0xFF);
        SDL_SetSurfaceBlendMode(surface, SDL_BLENDMODE_NONE);
    }
    SDL_SetSurfaceRLE(surface, (flag & SDL_RLEACCEL) != 0);

    return 0;
}

SDL_Surface *SDL_DisplayFormatAlpha(SDL_Surface *surface)
{
	SDL_Surface *image;
	SDL_Rect area;
	Uint8  saved_alpha;
	SDL_BlendMode saved_mode;

	image = SDL_CreateSurface(surface->w, surface->h, SDL_PIXELFORMAT_RGBA32);
	if ( image == NULL ) {
		return 0;
	}

	/* Save the alpha blending attributes */
	SDL_GetSurfaceAlphaMod(surface, &saved_alpha);
	SDL_SetSurfaceAlphaMod(surface, 0xFF);
	SDL_GetSurfaceBlendMode(surface, &saved_mode);
	SDL_SetSurfaceBlendMode(surface, SDL_BLENDMODE_NONE);

	/* Copy the surface into the GL texture image */
	area.x = 0;
	area.y = 0;
	area.w = surface->w;
	area.h = surface->h;
	SDL_BlitSurface(surface, &area, image, &area);

	/* Restore the alpha blending attributes */
	SDL_SetSurfaceAlphaMod(surface, saved_alpha);
	SDL_SetSurfaceBlendMode(surface, saved_mode);

	return image;
}

/***** Helpers *****/
static SDL_DisplayID te4_get_video_display(void)
{
	const char *variable = SDL_getenv("SDL_VIDEO_FULLSCREEN_DISPLAY");
	int count = 0;
	SDL_DisplayID *displays;
	SDL_DisplayID result = 0;
	if (!variable) variable = SDL_getenv("SDL_VIDEO_FULLSCREEN_HEAD");
	displays = SDL_GetDisplays(&count);
	if (displays && count > 0) {
		int idx = variable ? SDL_atoi(variable) : 0;
		if (idx < 0 || idx >= count) idx = 0;
		result = displays[idx];
	} else {
		result = SDL_GetPrimaryDisplay();
	}
	SDL_free(displays);
	return result;
}

static GLenum sdl_gl_texture_format(SDL_Surface *s) {
	GLint nOfColors = SDL_BYTESPERPIXEL(s->format);
	GLenum texture_format = GL_RGBA;
	if (nOfColors == 4)
	{
		if (s->format == SDL_PIXELFORMAT_RGBA32)
			texture_format = GL_RGBA;
		else
			texture_format = GL_BGRA;
	} else if (nOfColors == 3)
	{
		if (s->format == SDL_PIXELFORMAT_RGB24)
			texture_format = GL_RGB;
		else
			texture_format = GL_BGR;
	} else {
		printf("warning: the image is not truecolor..  this will probably break %d\n", nOfColors);
	}

	return texture_format;
}

static void renderer_report_surface_texture_error(const char *operation,
	te4_renderer_status status,
	const te4_renderer_error *error)
{
	if (status == TE4_RENDERER_OK) return;
	fprintf(stderr, "[RENDERER] %s failed (%s): %s\n", operation,
		te4_renderer_status_name(status),
		error && error->message[0] ? error->message : "no diagnostic");
}

static void renderer_report_legacy_state_error(const char *operation,
	te4_renderer_status status)
{
	if (status == TE4_RENDERER_OK) return;
	fprintf(stderr, "[RENDERER] %s failed (%s)\n", operation,
		te4_renderer_status_name(status));
}

static bool renderer_create_legacy_fbo_companion(lua_fbo *fbo)
{
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_error error;
	te4_renderer_status status;

	/* MRT remains on the unchanged native fallback until its profile exists. */
	if (!companion || !fbo || fbo->nbt != 1 || fbo->w <= 0 || fbo->h <= 0)
		return false;
	status = te4_renderer_legacy_fbo_companion_add(companion, fbo,
		(uint32_t)fbo->w, (uint32_t)fbo->h, (uint32_t)fbo->nbt, &error);
	renderer_report_surface_texture_error("legacy FBO companion creation",
		status, &error);
	return status == TE4_RENDERER_OK;
}

static void renderer_remove_legacy_fbo_companion(lua_fbo *fbo)
{
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_legacy_fbo_view view;
	te4_renderer_error error;
	te4_renderer_status status;

	if (!companion || !fbo ||
		!te4_renderer_legacy_fbo_companion_lookup(companion, fbo, &view))
		return;
	status = te4_renderer_legacy_fbo_companion_remove(companion, fbo,
		&error);
	renderer_report_surface_texture_error("legacy FBO companion release",
		status, &error);
	if (status == TE4_RENDERER_OK) {
		te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
		if (state)
			renderer_report_legacy_state_error(
				"legacy released FBO texture unbind",
				te4_renderer_legacy_state_clear_texture(state,
					view.color.view.texture));
		renderer_invalidate_legacy_native_texture_handle(
			view.color.view.texture);
	}
}

static void renderer_invalidate_legacy_fbo_companion(lua_fbo *fbo)
{
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_legacy_fbo_view view;

	if (!companion || !fbo ||
		!te4_renderer_legacy_fbo_companion_lookup(companion, fbo, &view))
		return;
	(void)te4_renderer_legacy_fbo_companion_set_authoritative(companion,
		fbo, TE4_RENDERER_FALSE, NULL);
}

static void renderer_mark_legacy_fbo_scope_unsupported(const char *reason)
{
	te4_renderer_legacy_fbo_scope_mark_unsupported(
		renderer_legacy_fbo_scope_resolver(), reason);
}

static bool renderer_legacy_has_active_fbo(
	const te4_renderer_legacy_fbo_scope_resolver *scope)
{
	if (renderer_has_native_gl()) return gl_c_fbo != 0;
	return te4_renderer_legacy_fbo_scope_depth(scope) != 0;
}

typedef struct renderer_legacy_native_texture_provenance {
	bool valid;
	te4_renderer_context *context;
	te4_renderer_texture_binding binding;
} renderer_legacy_native_texture_provenance;

static renderer_legacy_native_texture_provenance
	renderer_legacy_native_texture_units[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
static uint32_t renderer_legacy_exact_texture_bind_unit = UINT32_MAX;

static bool renderer_legacy_texture_binding_equal(
	const te4_renderer_texture_binding *left,
	const te4_renderer_texture_binding *right)
{
	return left && right && left->logical_unit == right->logical_unit &&
		te4_renderer_handle_equal(left->view.texture,
			right->view.texture) &&
		left->view.uv_scale[0] == right->view.uv_scale[0] &&
		left->view.uv_scale[1] == right->view.uv_scale[1] &&
		left->view.uv_bias[0] == right->view.uv_bias[0] &&
		left->view.uv_bias[1] == right->view.uv_bias[1] &&
		left->sampler.min_filter == right->sampler.min_filter &&
		left->sampler.mag_filter == right->sampler.mag_filter &&
		left->sampler.address_u == right->sampler.address_u &&
		left->sampler.address_v == right->sampler.address_v &&
		left->sampler.address_w == right->sampler.address_w;
}

static void renderer_invalidate_legacy_native_texture_unit(
	uint32_t logical_unit)
{
	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) return;
	memset(&renderer_legacy_native_texture_units[logical_unit], 0,
		sizeof(renderer_legacy_native_texture_units[logical_unit]));
}

void renderer_invalidate_legacy_native_texture_handle(
	te4_renderer_handle texture)
{
	uint32_t logical_unit;

	if (te4_renderer_handle_is_null(texture)) return;
	for (logical_unit = 0u;
		logical_unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++logical_unit) {
		if (renderer_legacy_native_texture_units[logical_unit].valid &&
			te4_renderer_handle_equal(
				renderer_legacy_native_texture_units[logical_unit]
					.binding.view.texture,
				texture))
			renderer_invalidate_legacy_native_texture_unit(logical_unit);
	}
}

void renderer_compat_legacy_texture_provenance_reset(void)
{
	memset(renderer_legacy_native_texture_units, 0,
		sizeof(renderer_legacy_native_texture_units));
}

void renderer_compat_legacy_texture_unit_invalidate(uint32_t logical_unit)
{
	renderer_invalidate_legacy_native_texture_unit(logical_unit);
}

static void renderer_record_legacy_native_texture_unit(
	const te4_renderer_texture_binding *binding)
{
	renderer_legacy_native_texture_provenance *provenance;
	te4_renderer_context *context = renderer_current_context();

	if (!binding ||
		binding->logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return;
	provenance =
		&renderer_legacy_native_texture_units[binding->logical_unit];
	memset(provenance, 0, sizeof(*provenance));
	if (!context || !te4_renderer_texture_binding_validate(binding) ||
		(renderer_has_native_gl() &&
			(unsigned int)gl_c_texture_unit !=
				(unsigned int)GL_TEXTURE0 + binding->logical_unit))
		return;
	provenance->valid = true;
	provenance->context = context;
	provenance->binding = *binding;
}

static bool renderer_legacy_native_texture_unit_matches(
	const te4_renderer_texture_binding *binding)
{
	const renderer_legacy_native_texture_provenance *provenance;

	if (!binding ||
		binding->logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return false;
	provenance =
		&renderer_legacy_native_texture_units[binding->logical_unit];
	return provenance->valid &&
		provenance->context == renderer_current_context() &&
		renderer_legacy_texture_binding_equal(&provenance->binding, binding);
}

static void renderer_mark_legacy_texture_unit(uint32_t logical_unit,
	const char *operation)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	renderer_invalidate_legacy_native_texture_unit(logical_unit);
	if (!state) return;
	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		fprintf(stderr,
			"[RENDERER] %s skipped: texture unit %u is outside the supported profile\n",
			operation, (unsigned int)logical_unit);
		return;
	}
	renderer_report_legacy_state_error(operation,
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state,
			logical_unit));
}

void renderer_compat_legacy_texture_changed(void)
{
	if (renderer_legacy_exact_texture_bind_unit <
		TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		renderer_invalidate_legacy_native_texture_unit(
			renderer_legacy_exact_texture_bind_unit);
		return;
	}
	/* The adapter remains a backend-neutral logical snapshot. Any actual
	 * legacy bind makes native current-state provenance globally uncertain.
	 * A force-bound public Texture:bind() marks its exact logical unit before
	 * reaching this callback, so unrelated proven units remain valid. */
	renderer_compat_legacy_texture_provenance_reset();
}

static void renderer_set_legacy_window_target(void)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_status status;
	uint32_t pixel_width = (uint32_t)screen_width;
	uint32_t pixel_height = (uint32_t)screen_height;

	if (!state) return;
	if (screen_width <= 0 || screen_height <= 0 ||
		!isfinite(screen_zoom) || screen_zoom <= 0.0f) {
		renderer_report_legacy_state_error("legacy window target state",
			TE4_RENDERER_INVALID_ARGUMENT);
		return;
	}
	if (context) {
		uint32_t snap_w = 0, snap_h = 0;
		if (te4_renderer_context_window_target_extent(context,
				&snap_w, &snap_h, NULL) == TE4_RENDERER_OK &&
			snap_w > 0 && snap_h > 0) {
			pixel_width = snap_w;
			pixel_height = snap_h;
		}
	}
	status = te4_renderer_legacy_state_set_target(state,
		te4_renderer_null_handle(), pixel_width,
		pixel_height, (float)screen_width / screen_zoom,
		(float)screen_height / screen_zoom);
	renderer_report_legacy_state_error("legacy window target state", status);
}

static float te4_fbo_coord_width(const lua_fbo *fbo)
{
	return (fbo && isfinite(fbo->coord_w) && fbo->coord_w > 0.0f) ?
		fbo->coord_w : (fbo ? (float)fbo->w : 0.0f);
}

static float te4_fbo_coord_height(const lua_fbo *fbo)
{
	return (fbo && isfinite(fbo->coord_h) && fbo->coord_h > 0.0f) ?
		fbo->coord_h : (fbo ? (float)fbo->h : 0.0f);
}

static void renderer_mark_legacy_fbo_target(const lua_fbo *fbo,
	bool reset_model)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_status status;

	if (!state || !fbo) return;
	if (fbo->w <= 0 || fbo->h <= 0) {
		renderer_report_legacy_state_error("legacy FBO target state",
			TE4_RENDERER_INVALID_ARGUMENT);
		return;
	}
	status = te4_renderer_legacy_state_mark_target_legacy_only(state,
		(uint32_t)fbo->w, (uint32_t)fbo->h, te4_fbo_coord_width(fbo),
		te4_fbo_coord_height(fbo));
	if (status == TE4_RENDERER_OK && reset_model)
		status = te4_renderer_legacy_state_load_identity(state);
	renderer_report_legacy_state_error("legacy FBO target state", status);
}

static bool renderer_set_resolved_fbo_target(const lua_fbo *fbo,
	bool reset_model)
{
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_fbo_view view;
	te4_renderer_status status;

	if (!scope || !state || !fbo ||
		te4_renderer_legacy_fbo_scope_current_owner(scope) != fbo ||
		!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope) ||
		!te4_renderer_legacy_fbo_scope_current_view(scope, &view))
		return false;
	status = te4_renderer_legacy_state_set_target(state, view.target,
		view.width, view.height, te4_fbo_coord_width(fbo),
		te4_fbo_coord_height(fbo));
	if (status == TE4_RENDERER_OK && reset_model)
		status = te4_renderer_legacy_state_load_identity(state);
	renderer_report_legacy_state_error("resolved FBO target state", status);
	return status == TE4_RENDERER_OK;
}

typedef enum te4_legacy_fbo_begin_result {
	TE4_LEGACY_FBO_BEGIN_FAILED = 0,
	TE4_LEGACY_FBO_BEGIN_LEGACY_ONLY = 1,
	TE4_LEGACY_FBO_BEGIN_CANDIDATE = 2
} te4_legacy_fbo_begin_result;

static te4_legacy_fbo_begin_result renderer_begin_legacy_fbo_scope(lua_fbo *fbo,
	float red, float green, float blue, float alpha, size_t *out_logical_depth)
{
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_color clear_color = { red, green, blue, alpha };
	te4_renderer_error error;
	te4_renderer_status status;

	if (out_logical_depth) *out_logical_depth = 0;
	if (!fbo) return TE4_LEGACY_FBO_BEGIN_FAILED;
	if (!scope) {
		renderer_mark_legacy_fbo_target(fbo, true);
		return TE4_LEGACY_FBO_BEGIN_LEGACY_ONLY;
	}
	status = te4_renderer_legacy_fbo_scope_begin(scope, fbo, &clear_color,
		&disposition, &error);
	if (status != TE4_RENDERER_OK) {
		renderer_report_surface_texture_error("legacy FBO scope begin", status,
			&error);
		exit_engine = TRUE;
		return TE4_LEGACY_FBO_BEGIN_FAILED;
	}
	if (out_logical_depth)
		*out_logical_depth = te4_renderer_legacy_fbo_scope_depth(scope);
	if (disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		renderer_set_resolved_fbo_target(fbo, true))
		return TE4_LEGACY_FBO_BEGIN_CANDIDATE;
	renderer_mark_legacy_fbo_target(fbo, true);
	return TE4_LEGACY_FBO_BEGIN_LEGACY_ONLY;
}

static bool renderer_end_legacy_fbo_scope(lua_fbo *fbo,
	lua_fbo *expected_parent)
{
	static char causes[32][128];
	static unsigned int cause_count;
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_fbo_scope_result result;
	te4_renderer_error error;
	te4_renderer_status status;

	if (!scope || !fbo) return true;
	status = te4_renderer_legacy_fbo_scope_end(scope, fbo, expected_parent,
		&result, &error);
	if (status != TE4_RENDERER_OK) {
		renderer_report_surface_texture_error("legacy FBO scope end", status,
			&error);
		exit_engine = TRUE;
		return false;
	}
	if (!result.authoritative && result.first_unsupported[0]) {
		for (unsigned int i = 0; i < cause_count; ++i)
			if (!strcmp(causes[i], result.first_unsupported)) return true;
		if (cause_count < sizeof(causes) / sizeof(causes[0])) {
			snprintf(causes[cause_count++], sizeof(causes[0]), "%s", result.first_unsupported);
			fprintf(stderr, "[RENDERER][FBO] size=%dx%d authoritative=0 %s=%s\n",
				fbo->w, fbo->h, strstr(result.first_unsupported, "not authoritative") ?
					"downstream" : "first_failure", result.first_unsupported);
		}
	}
	return true;
}

static bool renderer_resolve_legacy_fbo_texture_binding(
	const lua_fbo *fbo,
	uint32_t logical_unit,
	te4_renderer_texture_binding *out_binding)
{
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_legacy_fbo_view view;

	if (out_binding) memset(out_binding, 0, sizeof(*out_binding));
	if (!companion || !fbo || !out_binding ||
		logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		!te4_renderer_legacy_fbo_companion_lookup(companion, fbo, &view) ||
		!view.authoritative)
		return false;
	*out_binding = view.color;
	out_binding->logical_unit = logical_unit;
	return true;
}

static void renderer_sync_legacy_fbo_texture_unit(const lua_fbo *fbo,
	uint32_t logical_unit,
	const char *operation)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_texture_binding binding;
	te4_renderer_status status;
	bool resolved = false;

	if (!state || !fbo) return;
	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		renderer_mark_legacy_texture_unit(logical_unit, operation);
		return;
	}
	if (renderer_resolve_legacy_fbo_texture_binding(fbo, logical_unit,
		&binding)) {
		status = te4_renderer_legacy_state_bind_texture(state, &binding);
		resolved = true;
	} else {
		status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, logical_unit);
	}
	if (!renderer_has_native_gl() && resolved && status == TE4_RENDERER_OK)
		renderer_record_legacy_native_texture_unit(&binding);
	else
		renderer_invalidate_legacy_native_texture_unit(logical_unit);
	renderer_report_legacy_state_error(operation, status);
}

static void renderer_sync_legacy_texture_unit(const void *userdata_identity,
	uint32_t logical_unit,
	bool is_3d)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_surface_view view;
	te4_renderer_texture_binding binding;
	te4_renderer_status status;
	bool resolved = false;

	if (!state) return;
	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		fprintf(stderr,
			"[RENDERER] legacy texture unit %u is outside the supported profile\n",
			(unsigned int)logical_unit);
		return;
	}
	if (mirror && te4_renderer_legacy_surface_mirror_lookup(mirror,
			userdata_identity, &view) &&
		view.dimension == (is_3d ? TE4_RENDERER_TEXTURE_3D :
			TE4_RENDERER_TEXTURE_2D)) {
		memset(&binding, 0, sizeof(binding));
		binding.logical_unit = logical_unit;
		binding.view = view.view;
		binding.sampler = view.sampler;
		status = te4_renderer_legacy_state_bind_texture(state, &binding);
		resolved = true;
	} else {
		status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, logical_unit);
	}
	if (!renderer_has_native_gl() && resolved && status == TE4_RENDERER_OK)
		renderer_record_legacy_native_texture_unit(&binding);
	else
		renderer_invalidate_legacy_native_texture_unit(logical_unit);
	renderer_report_legacy_state_error("legacy texture-unit state", status);
}

static void renderer_sync_legacy_texture_allocation_unit(
	const void *userdata_identity,
	uint32_t logical_unit,
	bool is_3d)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_texture_binding binding;
	te4_renderer_status status;
	bool resolved = false;

	if (!state) return;
	if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		fprintf(stderr,
			"[RENDERER] legacy texture unit %u is outside the supported profile\n",
			(unsigned int)logical_unit);
		return;
	}
	if (mirror &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			userdata_identity, logical_unit,
			is_3d ? TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D,
			&binding)) {
		status = te4_renderer_legacy_state_bind_texture(state, &binding);
		resolved = true;
	} else {
		status = te4_renderer_legacy_state_mark_texture_unit_legacy_only(
			state, logical_unit);
	}
	/* Texture:bind() force-binds a known active unit before synchronizing this
	 * allocation-space snapshot, so every supported unit can retain exact
	 * native provenance for payload-selected ambient sampling. */
	if (resolved && status == TE4_RENDERER_OK)
		renderer_record_legacy_native_texture_unit(&binding);
	else
		renderer_invalidate_legacy_native_texture_unit(logical_unit);
	renderer_report_legacy_state_error(
		"legacy allocation texture-unit state", status);
}

static void renderer_create_surface_texture(const void *userdata_identity,
	SDL_Surface *surface,
	uint32_t allocation_width,
	uint32_t allocation_height,
	bool nearest,
	bool norepeat)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_sampler_key sampler;
	te4_renderer_error error;
	te4_renderer_status status;

	if (!mirror) return;
	memset(&sampler, 0, sizeof(sampler));
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = nearest ? TE4_RENDERER_FILTER_NEAREST :
		TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = norepeat ? TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE :
		TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = sampler.address_u;
	sampler.address_w = sampler.address_u;
	status = te4_renderer_compat_create_surface_texture(mirror,
		userdata_identity, surface, allocation_width, allocation_height,
		&sampler, &error);
	renderer_report_surface_texture_error("SDL_Surface Texture creation",
		status, &error);
	if (status == TE4_RENDERER_OK)
			renderer_sync_legacy_texture_unit(userdata_identity, 0,
				false);
}

static bool renderer_create_rgba_texture(const void *userdata_identity,
	const void *pixels,
	uint32_t width,
	uint32_t height)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_sampler_key sampler;
	te4_renderer_error error;
	te4_renderer_status status = TE4_RENDERER_UNSUPPORTED;
	size_t row_pitch;
	size_t byte_count;

	if (mirror && userdata_identity && pixels && width != 0 && height != 0 &&
		(size_t)width <= SIZE_MAX / 4u) {
		row_pitch = (size_t)width * 4u;
		if ((size_t)height <= SIZE_MAX / row_pitch) {
			byte_count = row_pitch * (size_t)height;
			memset(&source, 0, sizeof(source));
			source.width = width;
			source.height = height;
			source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
			source.row_pitch = row_pitch;
			source.pixels = pixels;
			source.byte_count = byte_count;
			memset(&sampler, 0, sizeof(sampler));
			sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
			sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
			sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
			sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
			sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
			status = te4_renderer_legacy_surface_mirror_create_texture(
				mirror, userdata_identity, width, height, &source, &sampler,
				&error);
			renderer_report_surface_texture_error(
				"canonical RGBA Texture creation", status, &error);
		}
	}
	/* Failed or unavailable companion creation explicitly blocks resolution. */
	renderer_sync_legacy_texture_unit(userdata_identity, 0, false);
	return status == TE4_RENDERER_OK;
}

static bool renderer_update_surface_texture(const void *userdata_identity,
	SDL_Surface *surface)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_error error;
	te4_renderer_status status;

	if (!mirror) {
		renderer_mark_legacy_texture_unit(0,
			"unavailable SDL_Surface Texture mirror state");
		return false;
	}
	status = te4_renderer_compat_update_surface_texture(mirror,
			userdata_identity,
			surface, &error);

	renderer_report_surface_texture_error("SDL_Surface Texture update",
		status, &error);
	if (status == TE4_RENDERER_OK) {
		renderer_sync_legacy_texture_unit(userdata_identity, 0,
			false);
		return true;
	}
	/* Never let a failed companion upload draw stale Renderer pixels. */
	renderer_mark_legacy_texture_unit(0,
		"failed SDL_Surface Texture update state");
	return false;
}

static void renderer_release_surface_texture(const void *userdata_identity)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_view view;
	te4_renderer_bool mirrored;
	te4_renderer_error error;
	te4_renderer_status status;

	if (!mirror) return;
	mirrored = te4_renderer_legacy_surface_mirror_lookup(mirror,
		userdata_identity, &view);
	status = te4_renderer_compat_release_surface_texture(mirror,
		userdata_identity, &error);

	renderer_report_surface_texture_error("SDL_Surface Texture release",
		status, &error);
	if (status == TE4_RENDERER_OK && mirrored && state)
		renderer_report_legacy_state_error(
			"legacy released texture unbind",
			te4_renderer_legacy_state_clear_texture(state,
				view.view.texture));
}

/* 1 = submitted, 0 = unchanged legacy fallback, -1 = terminal failure. */
static int renderer_try_readback_surface_texture(
	const void *userdata_identity,
	SDL_Surface **out_surface)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_error error;
	te4_renderer_status status;

	if (out_surface) *out_surface = NULL;
	if (!mirror || !out_surface) return 0;
	status = te4_renderer_compat_readback_surface_texture(mirror,
		userdata_identity, out_surface, &error);
	if (status == TE4_RENDERER_UNSUPPORTED) return 0;
	if (status == TE4_RENDERER_OK) return 1;
	renderer_report_surface_texture_error("legacy Texture readback",
		status, &error);
	exit_engine = TRUE;
	return -1;
}

static void renderer_copy_legacy_texture_quad(
	te4_renderer_legacy_quad *quad,
	const float vertices[2 * 4],
	const float texcoords[2 * 4],
	const float colors[4 * 4])
{
	uint32_t vertex;

	memset(quad, 0, sizeof(*quad));
	for (vertex = 0; vertex < 4; ++vertex) {
		quad->position[vertex][0] = vertices[vertex * 2u];
		quad->position[vertex][1] = vertices[vertex * 2u + 1u];
		quad->position[vertex][2] = 0.0f;
		memcpy(quad->color[vertex], &colors[vertex * 4u],
			sizeof(quad->color[vertex]));
		memcpy(quad->uv[vertex], &texcoords[vertex * 2u],
			sizeof(quad->uv[vertex]));
	}
}

static bool renderer_finish_legacy_texture_quad(
	te4_renderer_legacy_draw_result result,
	const te4_renderer_error *error,
	const char *operation)
{
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();

	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		renderer_report_surface_texture_error(operation,
			TE4_RENDERER_BACKEND_FAILURE, error);
		exit_engine = TRUE;
		/* A partially submitted command must never be duplicated via GL. */
		return true;
	}
	if (result == TE4_RENDERER_LEGACY_DRAW_SKIPPED) return true;
	if (result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) return false;
	(void)scope;
	return !renderer_compat_resolved_draw_needs_native_twin();
}

static bool renderer_legacy_default_current_window_profile(
	te4_renderer_texture_binding *out_current_identity_binding)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_state_snapshot snapshot;
	uint32_t width = 0u;
	uint32_t height = 0u;

	if (out_current_identity_binding)
		memset(out_current_identity_binding, 0,
			sizeof(*out_current_identity_binding));
	if (!context || !state ||
		!te4_renderer_context_is_frame_active(context) ||
		te4_renderer_legacy_state_snapshot_current(state, &snapshot) !=
			TE4_RENDERER_OK ||
		snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT ||
		snapshot.target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		!te4_renderer_handle_is_null(snapshot.target.target) ||
		te4_renderer_context_window_target_extent(context, &width, &height,
			NULL) != TE4_RENDERER_OK)
		return false;
	if (width != snapshot.target.pixel_extent.width ||
		height != snapshot.target.pixel_extent.height)
		return false;
	if (!out_current_identity_binding) return true;
	if (snapshot.texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
		!te4_renderer_texture_binding_validate(
			&snapshot.texture_units[0].binding) ||
		snapshot.texture_units[0].binding.logical_unit != 0u ||
		snapshot.texture_units[0].binding.view.uv_scale[0] != 1.0f ||
		snapshot.texture_units[0].binding.view.uv_scale[1] != 1.0f ||
		snapshot.texture_units[0].binding.view.uv_bias[0] != 0.0f ||
		snapshot.texture_units[0].binding.view.uv_bias[1] != 0.0f ||
		!renderer_legacy_native_texture_unit_matches(
			&snapshot.texture_units[0].binding))
		return false;
	*out_current_identity_binding = snapshot.texture_units[0].binding;
	return true;
}

static bool renderer_legacy_current_identity_binding(
	te4_renderer_texture_binding *out_current_identity_binding)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_state_snapshot snapshot;

	if (out_current_identity_binding)
		memset(out_current_identity_binding, 0,
			sizeof(*out_current_identity_binding));
	if (!context || !state || !out_current_identity_binding ||
		!te4_renderer_context_is_frame_active(context) ||
		te4_renderer_legacy_state_snapshot_current(state, &snapshot) !=
			TE4_RENDERER_OK ||
		snapshot.texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
		!te4_renderer_texture_binding_validate(
			&snapshot.texture_units[0].binding) ||
		snapshot.texture_units[0].binding.logical_unit != 0u ||
		snapshot.texture_units[0].binding.view.uv_scale[0] != 1.0f ||
		snapshot.texture_units[0].binding.view.uv_scale[1] != 1.0f ||
		snapshot.texture_units[0].binding.view.uv_bias[0] != 0.0f ||
		snapshot.texture_units[0].binding.view.uv_bias[1] != 0.0f ||
		!renderer_legacy_native_texture_unit_matches(
			&snapshot.texture_units[0].binding))
		return false;
	*out_current_identity_binding = snapshot.texture_units[0].binding;
	return true;
}

static te4_renderer_bool
renderer_legacy_resolved_ambient_texture_units_have_native_provenance(void)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_state_snapshot snapshot;
	uint32_t logical_unit;

	if (!state || te4_renderer_legacy_state_snapshot_current(state,
			&snapshot) != TE4_RENDERER_OK)
		return TE4_RENDERER_FALSE;
	for (logical_unit = 1u;
		logical_unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++logical_unit) {
		const te4_renderer_legacy_texture_unit_state *unit =
			&snapshot.texture_units[logical_unit];

		if (unit->status != TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED)
			continue;
		if (!te4_renderer_texture_binding_validate(&unit->binding) ||
			unit->binding.logical_unit != logical_unit ||
			!renderer_legacy_native_texture_unit_matches(&unit->binding))
			return TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_TRUE;
}

static bool renderer_try_legacy_texture_quad(
	const void *userdata_identity,
	const float vertices[2 * 4],
	const float texcoords[2 * 4],
	const float colors[4 * 4])
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	/* Shader authority is resolved by the compatibility snapshot. Raw or
	 * draw-local native programs are marked legacy-only before this point. */
	if (!bridge ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.owner_identity = userdata_identity;
	renderer_copy_legacy_texture_quad(&desc.quad, vertices, texcoords,
		colors);
	result = te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
		&desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy Texture DrawCommand");
}

static bool renderer_try_legacy_texture_fan(
	const void *userdata_identity,
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_texture_fan_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.owner_identity = userdata_identity;
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	result = te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(
		bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy Texture fan DrawCommand");
}

static bool renderer_try_legacy_vertex_color_fan(
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_vertex_color_fan_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy vertex-color fan DrawCommand");
}

static bool renderer_try_legacy_vertex_color_quad_batch(
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count,
	float translation_x,
	float translation_y)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_vertex_color_quad_batch_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	desc.translation_x = translation_x;
	desc.translation_y = translation_y;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy vertex-color quad batch DrawCommand");
}

static bool renderer_try_legacy_custom_white_quad_batch(
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count,
	float translation_x,
	float translation_y)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_custom_white_quad_batch_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	desc.translation_x = translation_x;
	desc.translation_y = translation_y;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy custom-white quad batch DrawCommand");
}

static bool renderer_try_legacy_texture_quad_batch(
	const void *userdata_identity,
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count,
	float translation_x,
	float translation_y)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_texture_quad_batch_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge || !userdata_identity ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.owner_identity = userdata_identity;
	desc.use_resolved_ambient_texture_units =
		renderer_legacy_resolved_ambient_texture_units_have_native_provenance();
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	desc.translation_x = translation_x;
	desc.translation_y = translation_y;
	result = te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
		bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"legacy textured quad batch DrawCommand");
}

static bool renderer_try_legacy_resolved_texture_quad_batch(
	const te4_renderer_texture_binding *binding,
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count,
	float translation_x,
	float translation_y)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_resolved_texture_quad_batch_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge || !binding ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.binding = *binding;
	desc.use_resolved_ambient_texture_units =
		renderer_legacy_resolved_ambient_texture_units_have_native_provenance();
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	desc.translation_x = translation_x;
	desc.translation_y = translation_y;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"resolved legacy textured quad batch DrawCommand");
}

static bool renderer_try_legacy_resolved_texture_quad(
	const te4_renderer_texture_binding *binding,
	te4_renderer_blend_mode blend_mode,
	const void *deferred_fbo_owner,
	shader_draw_scope *local_shader,
	const float vertices[2 * 4],
	const float texcoords[2 * 4],
	const float colors[4 * 4])
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_resolved_texture_quad_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge || !binding ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.binding = *binding;
	desc.blend_mode = blend_mode;
	desc.deferred_fbo_owner_identity = deferred_fbo_owner;
	renderer_copy_legacy_texture_quad(&desc.quad, vertices, texcoords,
		colors);
	if (local_shader) {
		result = local_shader->active ?
			te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
				bridge, &desc, &error) : TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (result == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			!te4_renderer_context_is_failed(renderer_current_context())) {
			te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
			te4_renderer_legacy_shader_mode mode;
			te4_renderer_handle program;

			endShaderDrawLocal(local_shader);
			te4_renderer_legacy_log_degraded(
				"pass=fbo_composite reason=custom_preflight_failed action=default_texture");
			if (!te4_renderer_legacy_state_get_shader(state, &mode, &program))
				return false;
			(void)te4_renderer_legacy_state_set_shader_program(state, te4_renderer_null_handle());
			result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &desc, &error);
			if (mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM)
				(void)te4_renderer_legacy_state_mark_shader_legacy_only(state);
			else
				(void)te4_renderer_legacy_state_set_shader_program(state, program);
		} else if (result == TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &desc, &error);
		}
		return renderer_finish_legacy_texture_quad(result, &error, "FBO composite");
	}
	result = te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
		bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"resolved legacy Texture DrawCommand");
}


static bool renderer_try_legacy_resolved_texture_fan(
	const te4_renderer_texture_binding *binding,
	const float *vertices,
	const float *texcoords,
	const float *colors,
	uint32_t vertex_count)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_resolved_texture_fan_desc desc;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;

	if (!bridge || !binding ||
		(renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return false;
	memset(&desc, 0, sizeof(desc));
	desc.binding = *binding;
	desc.positions = vertices;
	desc.colors = colors;
	desc.uvs = texcoords;
	desc.vertex_count = vertex_count;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &desc, &error);
	return renderer_finish_legacy_texture_quad(result, &error,
		"resolved legacy Texture fan DrawCommand");
}


// allocate memory for a texture without copying pixels in
// caller binds texture
static char *largest_black = NULL;
static int largest_size = 0;
void make_texture_for_surface(SDL_Surface *s, int *fw, int *fh, bool clamp) {
	// In case we can't support NPOT textures round up to nearest POT
	int realw=1;
	int realh=1;

	while (realw < s->w) realw *= 2;
	while (realh < s->h) realh *= 2;

	if (fw) *fw = realw;
	if (fh) *fh = realh;
	//printf("request size (%d,%d), producing size (%d,%d)\n",s->w,s->h,realw,realh);

	if (!renderer_has_native_gl()) return;

	// Paramétrage de la texture.
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, clamp ? GL_CLAMP_TO_EDGE : GL_REPEAT);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, clamp ? GL_CLAMP_TO_EDGE : GL_REPEAT);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);

	// get the number of channels in the SDL surface
	GLint nOfColors = SDL_BYTESPERPIXEL(s->format);
	GLenum texture_format = sdl_gl_texture_format(s);

	if (!largest_black || largest_size < realw * realh * 4) {
		if (largest_black) free(largest_black);
		largest_black = calloc(realh*realw*4, sizeof(char));
		largest_size = realh*realw*4;
		printf("Upgrading black texture to size %d\n", largest_size);
	}
	glTexImage2D(GL_TEXTURE_2D, 0, nOfColors, realw, realh, 0, texture_format, GL_UNSIGNED_BYTE, largest_black);

#ifdef _DEBUG
	GLenum err = glGetError();
	if (err != GL_NO_ERROR) {
		printf("make_texture_for_surface: glTexImage2D : %s\n",gluErrorString(err));
	}
#endif
}

// copy pixels into previous allocated surface
void copy_surface_to_texture(SDL_Surface *s) {
	if (!renderer_has_native_gl()) return;

	GLenum texture_format = sdl_gl_texture_format(s);

	glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, s->w, s->h, texture_format, GL_UNSIGNED_BYTE, s->pixels);

#ifdef _DEBUG
	GLenum err = glGetError();
	if (err != GL_NO_ERROR) {
		printf("copy_surface_to_texture : glTexSubImage2D : %s\n",gluErrorString(err));
	}
#endif
}


/******************************************************************
 ******************************************************************
 *                             Mouse                              *
 ******************************************************************
 ******************************************************************/
static int lua_get_mouse(lua_State *L)
{
	float x = 0.0f, y = 0.0f;
	SDL_MouseButtonFlags buttons = SDL_GetMouseState(&x, &y);

	lua_pushnumber(L, (int)x / screen_zoom);
	lua_pushnumber(L, (int)y / screen_zoom);
	lua_pushnumber(L, SDL_BUTTON_MASK(buttons));

	return 3;
}
static int lua_set_mouse(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	SDL_WarpMouseInWindow(window, x * screen_zoom, y * screen_zoom);
	return 0;
}
extern int current_mousehandler;
static int lua_set_current_mousehandler(lua_State *L)
{
	if (current_mousehandler != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, current_mousehandler);

	if (lua_isnil(L, 1))
		current_mousehandler = LUA_NOREF;
	else
		current_mousehandler = luaL_ref(L, LUA_REGISTRYINDEX);

	return 0;
}
static int lua_mouse_show(lua_State *L)
{
	if (lua_toboolean(L, 1)) SDL_ShowCursor();
	else SDL_HideCursor();
	return 0;
}

static int lua_is_touch_enabled(lua_State *L)
{
	int count = 0;
	SDL_TouchID *ids = SDL_GetTouchDevices(&count);
	SDL_free(ids);
	lua_pushboolean(L, count > 0);
	return 1;
}

static int lua_is_gamepad_enabled(lua_State *L)
{
	int count = 0;
	SDL_JoystickID *ids = SDL_GetJoysticks(&count);
	const char *str = (ids && count > 0) ? SDL_GetJoystickNameForID(ids[0]) : NULL;
	SDL_free(ids);
	if (!str) return 0;
	lua_pushstring(L, str);
	return 1;
}

static float core_effective_screen_zoom(void)
{
	return (isfinite(screen_zoom) && screen_zoom > 0.0f) ? screen_zoom : 1.0f;
}

static int lua_mouse_set_touch_mouse_events(lua_State *L)
{
	bool enabled = lua_toboolean(L, 1) != 0;
	bool ok = SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, enabled ? "1" : "0");
	lua_pushboolean(L, ok ? 1 : 0);
	return 1;
}

static const struct luaL_Reg mouselib[] =
{
	{"touchCapable", lua_is_touch_enabled},
	{"gamepadCapable", lua_is_gamepad_enabled},
	{"setTouchMouseEvents", lua_mouse_set_touch_mouse_events},
	{"show", lua_mouse_show},
	{"get", lua_get_mouse},
	{"set", lua_set_mouse},
	{"set_current_handler", lua_set_current_mousehandler},
	{NULL, NULL},
};

/******************************************************************
 ******************************************************************
 *                              Keys                              *
 ******************************************************************
 ******************************************************************/
extern int current_keyhandler;
static int lua_set_current_keyhandler(lua_State *L)
{
	if (current_keyhandler != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, current_keyhandler);

	if (lua_isnil(L, 1))
		current_keyhandler = LUA_NOREF;
	else
		current_keyhandler = luaL_ref(L, LUA_REGISTRYINDEX);

	return 0;
}
static int lua_get_mod_state(lua_State *L)
{
	const char *mod = luaL_checkstring(L, 1);
	SDL_Keymod smod = SDL_GetModState();

	if (!strcmp(mod, "shift")) lua_pushboolean(L, smod & SDL_KMOD_SHIFT);
	else if (!strcmp(mod, "ctrl")) lua_pushboolean(L, smod & SDL_KMOD_CTRL);
	else if (!strcmp(mod, "alt")) lua_pushboolean(L, smod & SDL_KMOD_ALT);
	else if (!strcmp(mod, "meta")) lua_pushboolean(L, smod & SDL_KMOD_GUI);
	else if (!strcmp(mod, "caps")) lua_pushboolean(L, smod & SDL_KMOD_CAPS);
	else lua_pushnil(L);

	return 1;
}
static int lua_get_scancode_name(lua_State *L)
{
	SDL_Scancode code = luaL_checknumber(L, 1);
	lua_pushstring(L, SDL_GetScancodeName(code));

	return 1;
}
static int lua_flush_key_events(lua_State *L)
{
	SDL_FlushEvents(SDL_EVENT_KEY_DOWN, SDL_EVENT_TEXT_INPUT);
	return 0;
}

static int lua_key_unicode(lua_State *L)
{
	if (window && lua_toboolean(L, 1)) SDL_StartTextInput(window);
	else if (window) {
		SDL_StopTextInput(window);
#ifdef __ANDROID__
		SDL_SetModState(SDL_KMOD_NONE);
#endif
	}
	return 0;
}

static int lua_key_set_text_input(lua_State *L)
{
	bool enabled = lua_toboolean(L, 1) != 0;
	bool ok = true;
	if (!window) {
		lua_pushboolean(L, 0);
		return 1;
	}
	if (!enabled) {
#ifdef __ANDROID__
		ok = SDL_StopTextInput(window);
		SDL_SetModState(SDL_KMOD_NONE);
#else
		/* Desktop keeps global text input enabled from main.c startup. */
		ok = true;
#endif
		lua_pushboolean(L, ok ? 1 : 0);
		return 1;
	}

	if (!lua_isnoneornil(L, 2) || !lua_isnoneornil(L, 3) ||
			!lua_isnoneornil(L, 4) || !lua_isnoneornil(L, 5)) {
		if (!lua_isnumber(L, 2) || !lua_isnumber(L, 3) ||
				!lua_isnumber(L, 4) || !lua_isnumber(L, 5)) {
			lua_pushboolean(L, 0);
			return 1;
		}
		double zoom = (double)core_effective_screen_zoom();
		double raw_x = lua_tonumber(L, 2) * zoom;
		double raw_y = lua_tonumber(L, 3) * zoom;
		double raw_w = lua_tonumber(L, 4) * zoom;
		double raw_h = lua_tonumber(L, 5) * zoom;
		if (!isfinite(raw_x) || !isfinite(raw_y) ||
				!isfinite(raw_w) || !isfinite(raw_h) ||
				raw_w < 0.0 || raw_h < 0.0) {
			lua_pushboolean(L, 0);
			return 1;
		}
		double rx = floor(raw_x);
		double ry = floor(raw_y);
		double rw = ceil(raw_w);
		double rh = ceil(raw_h);
		if (!isfinite(rx) || !isfinite(ry) || !isfinite(rw) || !isfinite(rh) ||
				rx < (double)INT_MIN || rx > (double)INT_MAX ||
				ry < (double)INT_MIN || ry > (double)INT_MAX ||
				rw < 0.0 || rw > (double)INT_MAX ||
				rh < 0.0 || rh > (double)INT_MAX) {
			lua_pushboolean(L, 0);
			return 1;
		}
		Sint64 x0 = (Sint64)rx;
		Sint64 y0 = (Sint64)ry;
		Sint64 w0 = (Sint64)rw;
		Sint64 h0 = (Sint64)rh;
		if (x0 < INT_MIN || x0 > INT_MAX || y0 < INT_MIN || y0 > INT_MAX ||
				x0 + w0 < INT_MIN || x0 + w0 > INT_MAX ||
				y0 + h0 < INT_MIN || y0 + h0 > INT_MAX) {
			lua_pushboolean(L, 0);
			return 1;
		}
		SDL_Rect area;
		area.x = (int)x0;
		area.y = (int)y0;
		area.w = (int)w0;
		area.h = (int)h0;
		if (!SDL_SetTextInputArea(window, &area, 0)) {
			lua_pushboolean(L, 0);
			return 1;
		}
	}

	{
		SDL_TextInputType input_type = SDL_TEXTINPUT_TYPE_TEXT;
		const char *type_str = lua_isstring(L, 6) ? lua_tostring(L, 6) : NULL;
		if (type_str) {
			if (!strcmp(type_str, "name")) input_type = SDL_TEXTINPUT_TYPE_TEXT_NAME;
			else if (!strcmp(type_str, "number")) input_type = SDL_TEXTINPUT_TYPE_NUMBER;
			else if (!strcmp(type_str, "email")) input_type = SDL_TEXTINPUT_TYPE_TEXT_EMAIL;
			else if (!strcmp(type_str, "username")) input_type = SDL_TEXTINPUT_TYPE_TEXT_USERNAME;
			else if (!strcmp(type_str, "password")) input_type = SDL_TEXTINPUT_TYPE_TEXT_PASSWORD_HIDDEN;
		}
		SDL_PropertiesID props = SDL_CreateProperties();
		if (props == 0) {
			ok = false;
		} else {
			bool set_ok = SDL_SetNumberProperty(props, SDL_PROP_TEXTINPUT_TYPE_NUMBER, (Sint64)input_type) &&
				SDL_SetBooleanProperty(props, SDL_PROP_TEXTINPUT_AUTOCORRECT_BOOLEAN, false);
			ok = set_ok ? SDL_StartTextInputWithProperties(window, props) : false;
			SDL_DestroyProperties(props);
		}
	}
	lua_pushboolean(L, ok ? 1 : 0);
	return 1;
}

static int lua_key_set_clipboard(lua_State *L)
{
	char *str = luaL_checkstring(L, 1);
	SDL_SetClipboardText(str);
	return 0;
}

static int lua_key_get_clipboard(lua_State *L)
{
	if (SDL_HasClipboardText())
	{
		char *str = SDL_GetClipboardText();
		if (str)
		{
			lua_pushstring(L, str);
			SDL_free(str);
		}
		else
			lua_pushnil(L);
	}
	else
		lua_pushnil(L);
	return 1;
}

static const struct luaL_Reg keylib[] =
{
	{"set_current_handler", lua_set_current_keyhandler},
	{"modState", lua_get_mod_state},
	{"symName", lua_get_scancode_name},
	{"flush", lua_flush_key_events},
	{"unicodeInput", lua_key_unicode},
	{"setTextInput", lua_key_set_text_input},
	{"getClipboard", lua_key_get_clipboard},
	{"setClipboard", lua_key_set_clipboard},
	{NULL, NULL},
};

/******************************************************************
 ******************************************************************
 *                              Game                              *
 ******************************************************************
 ******************************************************************/
extern int current_game;
static int lua_set_current_game(lua_State *L)
{
	if (current_game != LUA_NOREF)
		luaL_unref(L, LUA_REGISTRYINDEX, current_game);

	if (lua_isnil(L, 1))
		current_game = LUA_NOREF;
	else
		current_game = luaL_ref(L, LUA_REGISTRYINDEX);

#ifdef TE4_RENDERER_CAPTURE_RUNNER
	if (current_game != LUA_NOREF) {
		extern int te4_renderer_capture_on_current_game(lua_State *state,
			int current_game_reference);
		if (te4_renderer_capture_on_current_game(L, current_game) != 0)
			return luaL_error(L,
				"renderer capture scene driver could not prepare the current game");
	}
#endif

	return 0;
}
static int lua_exit_engine(lua_State *L)
{
	exit_engine = TRUE;
	return 0;
}
static int lua_reboot_lua(lua_State *L)
{
	core_def->define(
		core_def,
		luaL_checkstring(L, 1),
		luaL_checknumber(L, 2),
		luaL_checkstring(L, 3),
		luaL_checkstring(L, 4),
		luaL_checkstring(L, 5),
		luaL_checkstring(L, 6),
		lua_toboolean(L, 7),
		luaL_checkstring(L, 8)
		);

	// By default reboot the same core -- this skips some initializations
	if (core_def->corenum == -1) core_def->corenum = TE4CORE_VERSION;

	return 0;
}
static int lua_get_time(lua_State *L)
{
#ifdef TE4_RENDERER_CAPTURE_RUNNER
	uint64_t capture_millis;
	extern int te4_renderer_capture_time_millis(uint64_t *out_millis);

	if (te4_renderer_capture_time_millis(&capture_millis)) {
		lua_pushnumber(L, (lua_Number)capture_millis);
		return 1;
	}
#endif
	lua_pushnumber(L, SDL_GetTicks());
	return 1;
}
static int lua_get_frame_time(lua_State *L)
{
	lua_pushnumber(L, cur_frame_tick);
	return 1;
}
static int lua_set_realtime(lua_State *L)
{
	float freq = luaL_checknumber(L, 1);
	setupRealtime(freq);
	return 0;
}
static int lua_set_fps(lua_State *L)
{
	double raw_freq = luaL_checknumber(L, 1);
	int fps = 1;
	if (isfinite(raw_freq) && raw_freq >= 1.0) {
		if (raw_freq > 1000.0) raw_freq = 1000.0;
		fps = (int)raw_freq;
	}
	setupDisplayTimer(fps);
	return 0;
}
static int lua_forbid_idle_mode(lua_State *L)
{
	forbid_idle_mode = lua_toboolean(L, 1);
	return 0;
}
static int lua_sleep(lua_State *L)
{
	int ms = luaL_checknumber(L, 1);
	SDL_Delay(ms);
	return 0;
}

static int lua_check_error(lua_State *L)
{
	if (!last_lua_error_head) return 0;

	int n = 1;
	lua_newtable(L);
	lua_err_type *cur = last_lua_error_head;
	while (cur)
	{
		if (cur->err_msg) lua_pushfstring(L, "Lua Error: %s", cur->err_msg);
		else lua_pushfstring(L, "  At %s:%d %s", cur->file, cur->line, cur->func);
		lua_rawseti(L, -2, n++);
		cur = cur->next;
	}

	del_lua_error();
	return 1;
}

static char *reboot_message = NULL;
static int lua_set_reboot_message(lua_State *L)
{
	const char *msg = luaL_checkstring(L, 1);
	if (reboot_message) { free(reboot_message); }
	reboot_message = strdup(msg);
	return 0;
}
static int lua_get_reboot_message(lua_State *L)
{
	if (reboot_message) {
		lua_pushstring(L, reboot_message);
		free(reboot_message);
		reboot_message = NULL;
	} else lua_pushnil(L);
	return 1;
}

static int lua_reset_locale(lua_State *L)
{
	setlocale(LC_NUMERIC, "C");
	return 0;
}

extern bool tickPaused;
static int lua_force_next_tick(lua_State *L)
{
	tickPaused = FALSE;
	return 0;
}

static int lua_disable_connectivity(lua_State *L)
{
	no_connectivity = TRUE;
	return 0;
}

static int lua_stdout_write(lua_State *L)
{
	int i = 1;
	while (i <= lua_gettop(L)) {
		const char *s = lua_tostring(L, i);
		printf("%s", s);
		i++;
	}
	return 0;
}

static int lua_open_browser(lua_State *L)
{
#if defined(SELFEXE_LINUX) || defined(SELFEXE_BSD)
	const char *command = "xdg-open \"%s\"";
#elif defined(SELFEXE_WINDOWS)
	const char *command = "rundll32 url.dll,FileProtocolHandler \"%s\"";
#elif defined(SELFEXE_MACOSX)
	const char *command = "open  \"%s\"";
#else
	const char *command = ""; lua_pushboolean(L, SDL_OpenURL(luaL_checkstring(L, 1))); return 1;
#endif
	char buf[2048];
	size_t len;
	char *path = strdup(luaL_checklstring(L, 1, &len));
	size_t i;
	for (i = 0; i < len; i++) if (path[i] == '"') path[i] = '_'; // Just dont put " in there
	snprintf(buf, 2047, command, path);
	lua_pushboolean(L, system(buf) == 0);
	
	return 1;
}

static int lua_get_platform(lua_State *L)
{
	const char *platform = SDL_GetPlatform();
	lua_pushstring(L, platform ? platform : "Unknown");
	return 1;
}

static int lua_vibrate(lua_State *L)
{
	double raw_kind = luaL_optnumber(L, 1, 0.0);
	int kind;

	if (!isfinite(raw_kind) || raw_kind < 0.0 || raw_kind > 2.0) {
		lua_pushboolean(L, 0);
		return 1;
	}
	kind = (int)raw_kind;
#ifdef __ANDROID__
	{
		JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
		bool ok = false;

		if (env) {
			jobject activity = (jobject)SDL_GetAndroidActivity();
			if (!activity) {
				if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
			} else {
				jclass cls = (*env)->GetObjectClass(env, activity);
				if (!cls || (*env)->ExceptionCheck(env)) {
					if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
				} else {
					jmethodID mid = (*env)->GetMethodID(env, cls, "performHaptic", "(I)Z");
					if (!mid || (*env)->ExceptionCheck(env)) {
						if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
					} else {
						jboolean performed = (*env)->CallBooleanMethod(env, activity, mid, (jint)kind);
						if ((*env)->ExceptionCheck(env)) {
							(*env)->ExceptionClear(env);
						} else {
							ok = (performed != JNI_FALSE);
						}
					}
				}
				if (cls) (*env)->DeleteLocalRef(env, cls);
				(*env)->DeleteLocalRef(env, activity);
			}
		}
		lua_pushboolean(L, ok ? 1 : 0);
		return 1;
	}
#else
	(void)kind;
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_export_diagnostic_log(lua_State *L)
{
#ifdef __ANDROID__
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	bool ok = false;

	if (env) {
		jobject activity = (jobject)SDL_GetAndroidActivity();
		if (!activity) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jclass cls = (*env)->GetObjectClass(env, activity);
			if (!cls || (*env)->ExceptionCheck(env)) {
				if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
			} else {
				jmethodID mid = (*env)->GetMethodID(env, cls, "exportAndShareDiagnosticLog", "()Z");
				if (!mid || (*env)->ExceptionCheck(env)) {
					if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
				} else {
					jboolean launched = (*env)->CallBooleanMethod(env, activity, mid);
					if ((*env)->ExceptionCheck(env)) {
						(*env)->ExceptionClear(env);
					} else {
						ok = (launched != JNI_FALSE);
					}
				}
			}
			if (cls) (*env)->DeleteLocalRef(env, cls);
			(*env)->DeleteLocalRef(env, activity);
		}
	}
	lua_pushboolean(L, ok ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

#ifdef __ANDROID__
static int te4_android_bool_result(const char *method_name)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	int ok = -1;
	if (!env || !method_name) return -1;
	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return -1;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "()Z");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jboolean res = (*env)->CallBooleanMethod(env, activity, mid);
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
			else ok = (res != JNI_FALSE);
		}
	}
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return ok;
}
static bool te4_call_android_bool_method(const char *method_name)
{
	return te4_android_bool_result(method_name) > 0;
}

static bool te4_call_android_bool_string_method(const char *method_name, const char *arg)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	bool ok = false;

	if (!env || !method_name || !arg) return false;
	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return false;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	jstring jarg = NULL;
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "(Ljava/lang/String;)Z");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jarg = (*env)->NewStringUTF(env, arg);
			if (!jarg || (*env)->ExceptionCheck(env)) {
				if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
			} else {
				jboolean res = (*env)->CallBooleanMethod(env, activity, mid, jarg);
				if ((*env)->ExceptionCheck(env)) {
					(*env)->ExceptionClear(env);
				} else {
					ok = (res != JNI_FALSE);
				}
			}
		}
	}
	if (jarg) (*env)->DeleteLocalRef(env, jarg);
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return ok;
}

static bool te4_call_android_bool_bool_method(const char *method_name, bool arg)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	bool ok = false;

	if (!env || !method_name) return false;
	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return false;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "(Z)Z");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jboolean res = (*env)->CallBooleanMethod(env, activity, mid, arg ? JNI_TRUE : JNI_FALSE);
			if ((*env)->ExceptionCheck(env)) {
				(*env)->ExceptionClear(env);
			} else {
				ok = (res != JNI_FALSE);
			}
		}
	}
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return ok;
}

static bool te4_call_android_bool_int_array_method(const char *method_name, const int32_t *values, int count)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	bool ok = false;

	if (!env || !method_name || count < 0 || (count > 0 && !values)) return false;
	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return false;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	jintArray jarr = NULL;
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "([I)Z");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jarr = (*env)->NewIntArray(env, (jsize)count);
			if (!jarr || (*env)->ExceptionCheck(env)) {
				if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
			} else {
				if (count > 0) {
					(*env)->SetIntArrayRegion(env, jarr, 0, (jsize)count, (const jint *)values);
				}
				if ((*env)->ExceptionCheck(env)) {
					(*env)->ExceptionClear(env);
				} else {
					jboolean res = (*env)->CallBooleanMethod(env, activity, mid, jarr);
					if ((*env)->ExceptionCheck(env)) {
						(*env)->ExceptionClear(env);
					} else {
						ok = (res != JNI_FALSE);
					}
				}
			}
		}
	}
	if (jarr) (*env)->DeleteLocalRef(env, jarr);
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return ok;
}

static int te4_call_android_int_method(const char *method_name)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	int val = 0;

	if (!env || !method_name) return 0;
	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return 0;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "()I");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jint res = (*env)->CallIntMethod(env, activity, mid);
			if ((*env)->ExceptionCheck(env)) {
				(*env)->ExceptionClear(env);
			} else {
				val = (int)res;
			}
		}
	}
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return val;
}

static void te4_push_android_lines_table(lua_State *L, const char *method_name)
{
	JNIEnv *env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	lua_newtable(L);
	if (!env || !method_name) return;

	jobject activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return;
	}
	jclass cls = (*env)->GetObjectClass(env, activity);
	jstring jstr = NULL;
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
	} else {
		jmethodID mid = (*env)->GetMethodID(env, cls, method_name, "()Ljava/lang/String;");
		if (!mid || (*env)->ExceptionCheck(env)) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			jstr = (jstring)(*env)->CallObjectMethod(env, activity, mid);
			if ((*env)->ExceptionCheck(env)) {
				(*env)->ExceptionClear(env);
				jstr = NULL;
			}
		}
	}
	if (jstr) {
		const char *utf = (*env)->GetStringUTFChars(env, jstr, NULL);
		if (!utf) {
			if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		} else {
			int idx = 1;
			const char *p = utf;
			while (*p) {
				const char *nl = strchr(p, '\n');
				size_t len = nl ? (size_t)(nl - p) : strlen(p);
				if (len > 0) {
					lua_pushlstring(L, p, len);
					lua_rawseti(L, -2, idx++);
				}
				if (!nl) break;
				p = nl + 1;
			}
			(*env)->ReleaseStringUTFChars(env, jstr, utf);
		}
		(*env)->DeleteLocalRef(env, jstr);
	}
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
}
#endif

static int game_export_saves_archive(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("exportAndShareSavesArchive") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_import_saves_archive(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("requestImportSavesArchive") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_has_import_backup(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("hasImportBackup") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_rollback_saves_import(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("requestRollbackSavesImport") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_confirm_import_healthy(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("confirmImportHealthy") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_import_addons(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("requestImportAddons") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_list_user_imported_addons(lua_State *L)
{
#ifdef __ANDROID__
	te4_push_android_lines_table(L, "listUserImportedAddons");
	return 1;
#else
	lua_newtable(L);
	return 1;
#endif
}

static int game_delete_user_imported_addon(lua_State *L)
{
	size_t len = 0;
	const char *filename = luaL_checklstring(L, 1, &len);
	if (len == 0 || len > 255 || memchr(filename, '\0', len) != NULL || filename[0] == '.') {
		lua_pushboolean(L, 0);
		return 1;
	}
	for (size_t i = 0; i < len; i++) {
		unsigned char c = (unsigned char)filename[i];
		bool valid = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
			(c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
		if (!valid) {
			lua_pushboolean(L, 0);
			return 1;
		}
	}
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_string_method("deleteUserImportedAddon", filename) ? 1 : 0);
	return 1;
#else
	(void)filename;
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_get_addon_import_generation(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushinteger(L, te4_call_android_int_method("getAddonImportGeneration"));
	return 1;
#else
	lua_pushinteger(L, 0);
	return 1;
#endif
}

static bool te4_is_allowed_patch_mount_pair(const char *subdir, const char *mp)
{
	static const struct {
		const char *subdir;
		const char *mount_point;
	} allowlist[] = {
		{ "game/engines/default/engine/", "/engine" },
		{ "game/engines/default/data/", "/data" },
		{ "game/engines/default/modules/boot/", "/mod" },
		{ "game/engines/default/modules/boot/data/", "/data" },
		{ "game/modules/tome/", "/mod" },
		{ "game/modules/tome/data/", "/data" },
		{ "game/modules/tome/engine/", "/engine" },
	};
	if (!subdir || !mp) return FALSE;
	for (size_t i = 0; i < sizeof(allowlist) / sizeof(allowlist[0]); i++) {
		if (strcmp(subdir, allowlist[i].subdir) == 0 &&
			strcmp(mp, allowlist[i].mount_point) == 0) {
			return TRUE;
		}
	}
	return FALSE;
}

static int game_mount_patch_overlay(lua_State *L)
{
	const char *subdir = luaL_checkstring(L, 1);
	const char *mount_point = luaL_checkstring(L, 2);
	const char *code_path = te4_get_bundled_code_pak_path();
	const char *patch_path = te4_get_active_patch_path();
	bool has_code = te4_is_bundled_code_pak_mounted() && code_path && code_path[0] != '\0';
	bool has_patch = te4_is_active_patch_mounted() && patch_path && patch_path[0] != '\0';
	char spec[PATH_MAX + 320];
	int n;

	if (!has_code && !has_patch) {
		lua_pushboolean(L, 0);
		return 1;
	}
	if (!te4_is_allowed_patch_mount_pair(subdir, mount_point)) {
		if (has_patch) te4_mark_overlay_mount_failed();
		lua_pushboolean(L, 0);
		return 1;
	}
	/* Tier 2: prepend APK-bundled te4-code.pak ahead of te4-assets.pak */
	if (has_code) {
		n = snprintf(spec, sizeof(spec), "subdir:/%s|%s", subdir, code_path);
		if (n <= 0 || (size_t)n >= sizeof(spec) || !PHYSFS_mount(spec, mount_point, 0)) {
			fprintf(stderr, "[CODE_PAK] Failed to mount overlay %s -> %s\n", subdir, mount_point);
			lua_pushboolean(L, 0);
			return 1;
		}
	}
	/* Tier 1: prepend active .teap hotfix ahead of te4-code.pak */
	if (has_patch) {
		n = snprintf(spec, sizeof(spec), "subdir:/%s|%s", subdir, patch_path);
		if (n <= 0 || (size_t)n >= sizeof(spec)) {
			te4_mark_overlay_mount_failed();
			lua_pushboolean(L, 0);
			return 1;
		}
		if (!PHYSFS_mount(spec, mount_point, 0)) {
			te4_mark_overlay_mount_failed();
			lua_pushboolean(L, 0);
			return 1;
		}
	}
	lua_pushboolean(L, 1);
	return 1;
}

static int game_get_patch_status(lua_State *L)
{
	const char *patch_path = te4_get_active_patch_path();
	const char *code_path = te4_get_bundled_code_pak_path();
	bool active = te4_is_active_patch_mounted() && patch_path && patch_path[0] != '\0';
	bool code_active = te4_is_bundled_code_pak_mounted() && code_path && code_path[0] != '\0';
	lua_createtable(L, 0, 6);
	lua_pushboolean(L, active ? 1 : 0);
	lua_setfield(L, -2, "active");
	if (active) {
		lua_pushstring(L, patch_path);
	} else {
		lua_pushnil(L);
	}
	lua_setfield(L, -2, "path");
	lua_pushboolean(L, code_active ? 1 : 0);
	lua_setfield(L, -2, "code_pak_active");
	if (code_active) {
		lua_pushstring(L, code_path);
	} else {
		lua_pushnil(L);
	}
	lua_setfield(L, -2, "code_pak_path");
	lua_pushinteger(L, TE4_ANDROID_NATIVE_ABI_VERSION);
	lua_setfield(L, -2, "native_abi");
	lua_pushstring(L, te4_get_asset_pack_source());
	lua_setfield(L, -2, "asset_source");
	return 1;
}

static int game_confirm_patch_boot(lua_State *L)
{
	const char *stage = luaL_optstring(L, 1, "boot");
	if (strcmp(stage, "boot") != 0 && strcmp(stage, "tome") != 0) {
		lua_pushboolean(L, 0);
		return 1;
	}
	if (!te4_is_patch_confirm_eligible()) {
		lua_pushboolean(L, 0);
		return 1;
	}
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_string_method("confirmPatchBootFromNative", stage) ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 1);
	return 1;
#endif
}

static int game_open_patch_manager(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("openPatchManagerFromNative") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_get_android_no_jit_safe_mode(lua_State *L)
{
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_method("getAndroidNoJitSafeMode") ? 1 : 0);
	return 1;
#else
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_set_android_no_jit_safe_mode(lua_State *L)
{
	bool enabled = lua_toboolean(L, 1) ? TRUE : FALSE;
#ifdef __ANDROID__
	lua_pushboolean(L, te4_call_android_bool_bool_method("setAndroidNoJitSafeMode", enabled) ? 1 : 0);
	return 1;
#else
	(void)enabled;
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static int game_set_android_foreground_fps_cap(lua_State *L)
{
	int cap = (int)luaL_optinteger(L, 1, 0);
	te4_set_android_foreground_fps_cap(cap);
#ifdef __ANDROID__
	lua_pushboolean(L, 1);
#else
	lua_pushboolean(L, 0);
#endif
	return 1;
}

static int game_set_android_gesture_exclusion_rects(lua_State *L)
{
	enum { MAX_EXCLUSION_RECTS = 16 };
	int32_t flat[MAX_EXCLUSION_RECTS * 4];
	int count = 0;

	if (!lua_isnoneornil(L, 1)) {
		luaL_checktype(L, 1, LUA_TTABLE);
		size_t n = lua_objlen(L, 1);
		if (n > MAX_EXCLUSION_RECTS) n = MAX_EXCLUSION_RECTS;
		for (size_t i = 1; i <= n; i++) {
			lua_rawgeti(L, 1, (int)i);
			if (lua_istable(L, -1)) {
				lua_getfield(L, -1, "left");
				bool has_ltrb = lua_isnumber(L, -1);
				lua_pop(L, 1);

				int32_t l = 0, t = 0, r = 0, b = 0;
				if (has_ltrb) {
					lua_getfield(L, -1, "left");   l = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "top");    t = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "right");  r = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "bottom"); b = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
				} else {
					int32_t x = 0, y = 0, w = 0, h = 0;
					lua_getfield(L, -1, "x"); x = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "y"); y = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "w"); w = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					lua_getfield(L, -1, "h"); h = (int32_t)lua_tointeger(L, -1); lua_pop(L, 1);
					l = x;
					t = y;
					r = (w > 0 && x <= INT32_MAX - w) ? (x + w) : x;
					b = (h > 0 && y <= INT32_MAX - h) ? (y + h) : y;
				}
				if (l < 0) l = 0;
				if (t < 0) t = 0;
				if (r > l && b > t && count < MAX_EXCLUSION_RECTS) {
					flat[count * 4 + 0] = l;
					flat[count * 4 + 1] = t;
					flat[count * 4 + 2] = r;
					flat[count * 4 + 3] = b;
					count++;
				}
			}
			lua_pop(L, 1);
		}
	}
#ifdef __ANDROID__
	lua_pushboolean(L,
		te4_call_android_bool_int_array_method("setSystemGestureExclusionRects", flat, count * 4) ? 1 : 0);
	return 1;
#else
	(void)flat;
	(void)count;
	lua_pushboolean(L, 0);
	return 1;
#endif
}

static const struct luaL_Reg gamelib[] =
{
	{"getPlatform", lua_get_platform},
	{"vibrate", lua_vibrate},
	{"exportDiagnosticLog", game_export_diagnostic_log},
	{"exportSavesArchive", game_export_saves_archive},
	{"importSavesArchive", game_import_saves_archive},
	{"hasImportBackup", game_has_import_backup},
	{"rollbackSavesImport", game_rollback_saves_import},
	{"confirmImportHealthy", game_confirm_import_healthy},
	{"importAddons", game_import_addons},
	{"listUserImportedAddons", game_list_user_imported_addons},
	{"deleteUserImportedAddon", game_delete_user_imported_addon},
	{"getAddonImportGeneration", game_get_addon_import_generation},
	{"mountPatchOverlay", game_mount_patch_overlay},
	{"getPatchStatus", game_get_patch_status},
	{"confirmPatchBoot", game_confirm_patch_boot},
	{"openPatchManager", game_open_patch_manager},
	{"getAndroidNoJitSafeMode", game_get_android_no_jit_safe_mode},
	{"setAndroidNoJitSafeMode", game_set_android_no_jit_safe_mode},
	{"setAndroidGestureExclusionRects", game_set_android_gesture_exclusion_rects},
	{"setAndroidForegroundFpsCap", game_set_android_foreground_fps_cap},
	{"setRebootMessage", lua_set_reboot_message},
	{"getRebootMessage", lua_get_reboot_message},
	{"reboot", lua_reboot_lua},
	{"set_current_game", lua_set_current_game},
	{"exit_engine", lua_exit_engine},
	{"getTime", lua_get_time},
	{"getFrameTime", lua_get_frame_time},
	{"sleep", lua_sleep},
	{"setRealtime", lua_set_realtime},
	{"setFPS", lua_set_fps},
	{"forbidIdleMode", lua_forbid_idle_mode},
	{"requestNextTick", lua_force_next_tick},
	{"checkError", lua_check_error},
	{"resetLocale", lua_reset_locale},
	{"openBrowser", lua_open_browser},
	{"stdout_write", lua_stdout_write},	
	{"disableConnectivity", lua_disable_connectivity},
	{NULL, NULL},
};

/******************************************************************
 ******************************************************************
 *                           Display                              *
 ******************************************************************
 ******************************************************************/
static bool no_text_aa = FALSE;

extern bool is_fullscreen;
extern bool is_borderless;
static int sdl_screen_size(lua_State *L)
{
	int pw = screen_width;
	int ph = screen_height;
	if (window) {
		int win_pw = 0, win_ph = 0;
		if (SDL_GetWindowSizeInPixels(window, &win_pw, &win_ph) &&
			win_pw > 0 && win_ph > 0) {
			pw = win_pw;
			ph = win_ph;
		}
	}
	lua_pushnumber(L, screen_width / screen_zoom);
	lua_pushnumber(L, screen_height / screen_zoom);
	lua_pushboolean(L, is_fullscreen);
	lua_pushboolean(L, is_borderless);
	lua_pushnumber(L, screen_width);
	lua_pushnumber(L, screen_height);
	lua_pushnumber(L, pw);
	lua_pushnumber(L, ph);
	return 8;
}

static int sdl_window_pos(lua_State *L)
{
	int x, y;
	SDL_GetWindowPosition(window, &x, &y);
	lua_pushnumber(L, x);
	lua_pushnumber(L, y);
	return 2;
}

#ifdef __ANDROID__
static bool te4_get_android_display_cutout_insets(int out_insets[4])
{
	JNIEnv *env;
	jobject activity;
	jclass cls = NULL;
	jmethodID mid;
	jintArray arr = NULL;
	jint tmp[4] = {0, 0, 0, 0};
	bool ok = false;

	out_insets[0] = out_insets[1] = out_insets[2] = out_insets[3] = 0;
	env = (JNIEnv *)SDL_GetAndroidJNIEnv();
	if (!env) return false;
	activity = (jobject)SDL_GetAndroidActivity();
	if (!activity) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		return false;
	}

	cls = (*env)->GetObjectClass(env, activity);
	if (!cls || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	mid = (*env)->GetMethodID(env, cls, "getDisplayCutoutInsets", "()[I");
	if (!mid || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	arr = (jintArray)(*env)->CallObjectMethod(env, activity, mid);
	if (!arr || (*env)->ExceptionCheck(env)) {
		if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
		goto cleanup;
	}
	if ((*env)->GetArrayLength(env, arr) == 4) {
		(*env)->GetIntArrayRegion(env, arr, 0, 4, tmp);
		if ((*env)->ExceptionCheck(env)) {
			(*env)->ExceptionClear(env);
		} else {
			for (int i = 0; i < 4; ++i) {
				out_insets[i] = tmp[i] > 0 ? (int)tmp[i] : 0;
			}
			ok = true;
		}
	}

cleanup:
	if (arr) (*env)->DeleteLocalRef(env, arr);
	if (cls) (*env)->DeleteLocalRef(env, cls);
	(*env)->DeleteLocalRef(env, activity);
	return ok;
}
#else
static bool te4_get_android_display_cutout_insets(int out_insets[4])
{
	out_insets[0] = out_insets[1] = out_insets[2] = out_insets[3] = 0;
	return false;
}
#endif

static int sdl_get_safe_area(lua_State *L)
{
	float zoom = core_effective_screen_zoom();
	double dzoom = (isfinite((double)zoom) && (double)zoom > 0.0) ? (double)zoom : 1.0;
	int win_w = screen_width;
	int win_h = screen_height;
	if (window) {
		int cw = 0, ch = 0;
		if (SDL_GetWindowSize(window, &cw, &ch) && cw > 0 && ch > 0) {
			win_w = cw;
			win_h = ch;
		}
	}
	if (win_w < 0) win_w = 0;
	if (win_h < 0) win_h = 0;
	double log_w = (double)win_w / dzoom;
	double log_h = (double)win_h / dzoom;

	double x1 = 0.0, y1 = 0.0, sw = log_w, sh = log_h;
	double left = 0.0, top = 0.0, right = 0.0, bottom = 0.0;
	SDL_Rect rect = {0, 0, win_w, win_h};
	if (window && SDL_GetWindowSafeArea(window, &rect)) {
		x1 = ceil((double)rect.x / dzoom);
		y1 = ceil((double)rect.y / dzoom);
		double x2 = floor(((double)rect.x + (double)rect.w) / dzoom);
		double y2 = floor(((double)rect.y + (double)rect.h) / dzoom);
		if (x1 < 0.0) x1 = 0.0;
		if (y1 < 0.0) y1 = 0.0;
		if (x2 > log_w) x2 = log_w;
		if (y2 > log_h) y2 = log_h;
		if (x2 < x1) x2 = x1;
		if (y2 < y1) y2 = y1;
		sw = x2 - x1;
		sh = y2 - y1;
		left = x1;
		top = y1;
		right = log_w - x2;
		bottom = log_h - y2;
		if (right < 0.0) right = 0.0;
		if (bottom < 0.0) bottom = 0.0;
	}

	/* Cutout-only logical safe rect (appended as returns 9..12 so existing
	 * returns 1..8 (x, y, w, h, left, top, right, bottom) remain intact). */
	double cx1 = 0.0, cy1 = 0.0, cw = log_w, ch = log_h;
	int cutout[4] = {0, 0, 0, 0};
	if (te4_get_android_display_cutout_insets(cutout)) {
		double cl = cutout[0] > 0 ? (double)cutout[0] : 0.0;
		double ct = cutout[1] > 0 ? (double)cutout[1] : 0.0;
		double cr = cutout[2] > 0 ? (double)cutout[2] : 0.0;
		double cb = cutout[3] > 0 ? (double)cutout[3] : 0.0;
		double cx2 = floor(((double)win_w - cr) / dzoom);
		double cy2 = floor(((double)win_h - cb) / dzoom);
		cx1 = ceil(cl / dzoom);
		cy1 = ceil(ct / dzoom);
		if (cx1 < 0.0) cx1 = 0.0;
		if (cx1 > log_w) cx1 = log_w;
		if (cy1 < 0.0) cy1 = 0.0;
		if (cy1 > log_h) cy1 = log_h;
		if (cx2 < 0.0) cx2 = 0.0;
		if (cx2 > log_w) cx2 = log_w;
		if (cy2 < 0.0) cy2 = 0.0;
		if (cy2 > log_h) cy2 = log_h;
		if (cx2 < cx1) cx2 = cx1;
		if (cy2 < cy1) cy2 = cy1;
		cw = cx2 - cx1;
		ch = cy2 - cy1;
	}

	lua_pushnumber(L, (lua_Number)x1);
	lua_pushnumber(L, (lua_Number)y1);
	lua_pushnumber(L, (lua_Number)sw);
	lua_pushnumber(L, (lua_Number)sh);
	lua_pushnumber(L, (lua_Number)left);
	lua_pushnumber(L, (lua_Number)top);
	lua_pushnumber(L, (lua_Number)right);
	lua_pushnumber(L, (lua_Number)bottom);
	lua_pushnumber(L, (lua_Number)cx1);
	lua_pushnumber(L, (lua_Number)cy1);
	lua_pushnumber(L, (lua_Number)cw);
	lua_pushnumber(L, (lua_Number)ch);
	return 12;
}

static int sdl_get_display_scale(lua_State *L)
{
	float scale = 1.0f;
	if (window) {
		float s = SDL_GetWindowDisplayScale(window);
		if (isfinite(s) && s > 0.0f) scale = s;
	}
	lua_pushnumber(L, (lua_Number)scale);
	return 1;
}

static bool te4_read_finite_double(lua_State *L, int idx, double *out)
{
	double d;
	if (!lua_isnumber(L, idx)) return false;
	d = lua_tonumber(L, idx);
	if (!isfinite(d)) return false;
	*out = d;
	return true;
}

static bool te4_read_finite_int_range(lua_State *L, int idx, int min_v, int max_v, int *out)
{
	double d = 0.0;
	if (!te4_read_finite_double(L, idx, &d)) return false;
	if (d < (double)min_v || d > (double)max_v) return false;
	*out = (int)d;
	return true;
}

static bool te4_read_finite_float_range(lua_State *L, int idx, double min_v, double max_v, float *out)
{
	double d = 0.0;
	if (!te4_read_finite_double(L, idx, &d)) return false;
	if (d < min_v || d > max_v || d < -(double)FLT_MAX || d > (double)FLT_MAX) return false;
	*out = (float)d;
	return true;
}

static bool te4_read_positive_float(lua_State *L, int idx, float *out)
{
	double d = 0.0;
	double inv2;
	float f;
	if (!te4_read_finite_double(L, idx, &d)) return false;
	if (d < (double)FLT_MIN || d > (double)FLT_MAX) return false;
	f = (float)d;
	if (!isfinite(f) || f < FLT_MIN) return false;
	inv2 = 2.0 / (double)f;
	if (!isfinite(inv2) || inv2 > (double)FLT_MAX) return false;
	*out = f;
	return true;
}

static bool te4_scale_coord_to_int(double v, double scale, bool round_nearest, int *out)
{
	double prod;
	if (!isfinite(v) || !isfinite(scale)) return false;
	prod = v * scale;
	if (!isfinite(prod)) return false;
	if (round_nearest) {
		long long r;
		if (prod < (double)INT_MIN - 0.5 || prod > (double)INT_MAX + 0.5) return false;
		r = llround(prod);
		if (r < (long long)INT_MIN || r > (long long)INT_MAX) return false;
		*out = (int)r;
		return true;
	}
	if (prod < (double)INT_MIN || prod > (double)INT_MAX) return false;
	*out = (int)prod;
	return true;
}

static bool te4_scale_rect_to_int(double x, double y, double w, double h,
	double scale, bool round_nearest, SDL_Rect *out)
{
	int ix = 0, iy = 0, iw = 0, ih = 0;
	if (!te4_scale_coord_to_int(x, scale, round_nearest, &ix) ||
		!te4_scale_coord_to_int(y, scale, round_nearest, &iy) ||
		!te4_scale_coord_to_int(w, scale, round_nearest, &iw) ||
		!te4_scale_coord_to_int(h, scale, round_nearest, &ih))
		return false;
	if (iw < 0 || ih < 0) return false;
	if ((Sint64)ix + (Sint64)iw > (Sint64)INT_MAX ||
		(Sint64)iy + (Sint64)ih > (Sint64)INT_MAX)
		return false;
	out->x = ix;
	out->y = iy;
	out->w = iw;
	out->h = ih;
	return true;
}

typedef struct {
	TTF_Font *font;
	TTF_Font *hi_font;
	float scale;
	int logical_size;
	char *name;
	int pin_count;
	bool deferred_free;
} te4_lua_font;

static void te4_font_destroy_now(te4_lua_font *lf)
{
	if (!lf) return;
	if (lf->hi_font) { TTF_CloseFont(lf->hi_font); lf->hi_font = NULL; }
	if (lf->font) { TTF_CloseFont(lf->font); lf->font = NULL; }
	if (lf->name) { free(lf->name); lf->name = NULL; }
	lf->scale = 1.0f;
	lf->deferred_free = false;
}

static void te4_font_pin(te4_lua_font *lf)
{
	if (lf) lf->pin_count++;
}

static void te4_font_unpin(te4_lua_font *lf)
{
	if (!lf || lf->pin_count <= 0) return;
	lf->pin_count--;
	if (lf->pin_count == 0 && lf->deferred_free)
		te4_font_destroy_now(lf);
}

static const float TE4_FONT_MAX_ZOOM = 2.75f;
static bool te4_any_scaled_surface_created = false;
static const char TE4_SURF_PROP_SCALE[] = "te4.scale";
static const char TE4_SURF_PROP_LOGICAL_W[] = "te4.logical_w";
static const char TE4_SURF_PROP_LOGICAL_H[] = "te4.logical_h";

static float te4_clamp_ui_scale(double s)
{
	if (!isfinite(s) || s <= 1.0 + 1e-3)
		return 1.0f;
	if (s > (double)TE4_FONT_MAX_ZOOM)
		return TE4_FONT_MAX_ZOOM;
	return (float)s;
}

static float te4_font_effective_zoom(void)
{
	double pixel_density = 1.0;
	if (window) {
		int win_w = 0, win_h = 0, px_w = 0, px_h = 0;
		if (SDL_GetWindowSize(window, &win_w, &win_h) &&
			SDL_GetWindowSizeInPixels(window, &px_w, &px_h) &&
			win_w > 0 && px_w > 0) {
			pixel_density = (double)px_w / (double)win_w;
		}
	}
	return te4_clamp_ui_scale((double)screen_zoom * pixel_density);
}

static float te4_surface_get_scale(SDL_Surface *s)
{
	if (!te4_any_scaled_surface_created || !s)
		return 1.0f;
	SDL_PropertiesID props = SDL_GetSurfaceProperties(s);
	if (!props)
		return 1.0f;
	return te4_clamp_ui_scale((double)SDL_GetFloatProperty(props, TE4_SURF_PROP_SCALE, 1.0f));
}

static void te4_surface_get_logical_size(SDL_Surface *s, double *out_w, double *out_h, float *out_scale)
{
	float sc = te4_surface_get_scale(s);
	double lw = s ? (double)s->w : 0.0;
	double lh = s ? (double)s->h : 0.0;
	if (sc > 1.0f && s) {
		SDL_PropertiesID props = SDL_GetSurfaceProperties(s);
		if (props) {
			float pw = SDL_GetFloatProperty(props, TE4_SURF_PROP_LOGICAL_W, 0.0f);
			float ph = SDL_GetFloatProperty(props, TE4_SURF_PROP_LOGICAL_H, 0.0f);
			if (isfinite(pw) && pw > 0.0f && isfinite(ph) && ph > 0.0f) {
				lw = (double)pw;
				lh = (double)ph;
			} else {
				lw = (double)s->w / (double)sc;
				lh = (double)s->h / (double)sc;
			}
		}
	}
	if (out_w) *out_w = lw;
	if (out_h) *out_h = lh;
	if (out_scale) *out_scale = sc;
}

static TTF_Font *te4_font_ensure_hi(te4_lua_font *lf, float requested_scale, float *out_scale)
{
	float target_scale;
	double hi_ptsize;
	SDL_IOStream *src;
	TTF_Font *new_hi;

	if (out_scale) *out_scale = 1.0f;
	if (!lf || !lf->font || lf->deferred_free) return NULL;
	target_scale = te4_clamp_ui_scale((double)requested_scale);
	if (target_scale <= 1.0f || lf->logical_size <= 0 || !lf->name)
		return lf->font;

	hi_ptsize = (double)lf->logical_size * (double)target_scale;
	if (!isfinite(hi_ptsize) || hi_ptsize <= (double)lf->logical_size || hi_ptsize > 512.0)
		return lf->font;

	if (lf->hi_font && fabsf(lf->scale - target_scale) <= 1e-3f) {
		if (out_scale) *out_scale = lf->scale;
		return lf->hi_font;
	}

	/* Never replace an in-use hi_font during reentrant Lua callbacks. */
	if (lf->pin_count > 0)
		return lf->font;

	src = PHYSFSRWOPS_openRead(lf->name);
	if (!src)
		return lf->font;
	new_hi = te4_open_font_io(lf->name, src, (float)hi_ptsize);
	if (!new_hi)
		return lf->font;

	TTF_SetFontHinting(new_hi, TTF_HINTING_LIGHT_SUBPIXEL);
	TTF_SetFontStyle(new_hi, TTF_GetFontStyle(lf->font));
	if (lf->hi_font)
		TTF_CloseFont(lf->hi_font);
	lf->hi_font = new_hi;
	lf->scale = target_scale;
	if (out_scale) *out_scale = target_scale;
	return new_hi;
}

static void te4_font_set_style_both(te4_lua_font *lf, int style)
{
	if (!lf || lf->deferred_free) return;
	if (lf->font) TTF_SetFontStyle(lf->font, style);
	if (lf->hi_font) TTF_SetFontStyle(lf->hi_font, style);
}

static int sdl_new_font(lua_State *L)
{
	const char *name = luaL_checkstring(L, 1);
	int size = 0;
	if (!te4_read_finite_int_range(L, 2, 1, 512, &size))
		return luaL_error(L, "invalid font size for: %s", name);

	te4_lua_font *lf = (te4_lua_font*)lua_newuserdata(L, sizeof(te4_lua_font));
	memset(lf, 0, sizeof(*lf));
	lf->scale = 1.0f;
	lf->logical_size = size;
	auxiliar_setclass(L, "sdl{font}", -1);

	SDL_IOStream *src = PHYSFSRWOPS_openRead(name);
	if (!src)
	{
		return luaL_error(L, "could not load font: %s (%d)", name, size);
	}

	lf->font = te4_open_font_io(name, src, (float)size);

	if (!lf->font)
	{
		return luaL_error(L, "could not load font: %s (%d)", name, size);
	}

	lf->name = strdup(name);
	return 1;
}

static int sdl_free_font(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	if (lf->pin_count > 0) {
		lf->deferred_free = true;
	} else {
		te4_font_destroy_now(lf);
	}
	lua_pushnumber(L, 1);
	return 1;
}

static int sdl_font_size(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	const char *str = luaL_checkstring(L, 2);
	int w, h;
	float scale = 1.0f;

	if (!lf->font || lf->deferred_free) return 0;
	if (!TTF_GetStringSize(lf->font, str, 0, &w, &h))
		return 0;

	if (te4_font_effective_zoom() > 1.0f) {
		TTF_Font *hi = te4_font_ensure_hi(lf, te4_font_effective_zoom(), &scale);
		if (hi && scale > 1.0f) {
			int hi_w = 0, hi_h = 0;
			if (TTF_GetStringSize(hi, str, 0, &hi_w, &hi_h)) {
				w = (int)ceil((double)hi_w / (double)scale);
			}
		}
	}
	lua_pushnumber(L, w);
	lua_pushnumber(L, h);
	return 2;
}

// This is stupid but needed because some fontshave varying hieight & lineskip relativities
// and we always need the bigger of the two because we output to a final texture
static int font_needed_height(TTF_Font *f) {
	int h = TTF_GetFontHeight(f);
	int l = TTF_GetFontLineSkip(f);
	return (h > l) ? h : l;
}

static int sdl_font_height(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	lua_pushnumber(L, (lf->font && !lf->deferred_free) ? font_needed_height(lf->font) : 0);
	return 1;
}

static int sdl_font_lineskip(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	lua_pushnumber(L, (lf->font && !lf->deferred_free) ? font_needed_height(lf->font) : 0);
	return 1;
}

static int sdl_font_style_get(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	int style = (lf->font && !lf->deferred_free) ? TTF_GetFontStyle(lf->font) : 0;

	if (style & TTF_STYLE_BOLD) lua_pushliteral(L, "bold");
	else if (style & TTF_STYLE_ITALIC) lua_pushliteral(L, "italic");
	else if (style & TTF_STYLE_UNDERLINE) lua_pushliteral(L, "underline");
	else lua_pushliteral(L, "normal");

	return 1;
}

static int sdl_font_style(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	const char *style = luaL_checkstring(L, 2);

	if (!lf->font || lf->deferred_free) return 0;
	if (!strcmp(style, "normal")) te4_font_set_style_both(lf, 0);
	else if (!strcmp(style, "bold")) te4_font_set_style_both(lf, TTF_STYLE_BOLD);
	else if (!strcmp(style, "italic")) te4_font_set_style_both(lf, TTF_STYLE_ITALIC);
	else if (!strcmp(style, "underline")) te4_font_set_style_both(lf, TTF_STYLE_UNDERLINE);
	return 0;
}

static int sdl_surface_drawstring(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 2);
	const char *str = luaL_checkstring(L, 3);
	double x = luaL_checknumber(L, 4);
	double y = luaL_checknumber(L, 5);
	int r = luaL_checknumber(L, 6);
	int g = luaL_checknumber(L, 7);
	int b = luaL_checknumber(L, 8);
	bool alpha_from_texture = lua_toboolean(L, 9);

	if (!s || !*s || !lf->font || lf->deferred_free) return 0;
	if (!isfinite(x) || !isfinite(y)) return 0;
	float s_scale = te4_surface_get_scale(*s);
	float used_scale = 1.0f;
	TTF_Font *rf = (s_scale > 1.0f) ? te4_font_ensure_hi(lf, s_scale, &used_scale) : lf->font;
	if (!rf) return 0;
	double coord_scale = (s_scale > 1.0f) ? (double)s_scale : 1.0;
	bool round_coord = (s_scale > 1.0f);
	int px = 0, py = 0;
	if (!te4_scale_coord_to_int(x, coord_scale, round_coord, &px) ||
		!te4_scale_coord_to_int(y, coord_scale, round_coord, &py))
		return 0;

	SDL_Color color = {(Uint8)r, (Uint8)g, (Uint8)b, 255};
	SDL_Surface *txt = TTF_RenderText_Blended(rf, str, 0, color);
	if (txt)
	{
		if (alpha_from_texture) SDL_SetAlpha(txt, 0, 0);
		if (s_scale > 1.0f && used_scale <= 1.0f) {
			SDL_Rect dr;
			if (te4_scale_rect_to_int(x, y, (double)txt->w, (double)txt->h, (double)s_scale, true, &dr) &&
				dr.w > 0 && dr.h > 0)
				SDL_BlitSurfaceScaled(txt, NULL, *s, &dr, SDL_SCALEMODE_LINEAR);
		} else {
			sdlDrawImage(*s, txt, px, py);
		}
		SDL_DestroySurface(txt);
	}

	return 0;
}

static int sdl_surface_drawstring_aa(lua_State *L)
{
	if (no_text_aa) return sdl_surface_drawstring(L);
	return sdl_surface_drawstring(L);
}

static int sdl_surface_drawstring_newsurface(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	const char *str = luaL_checkstring(L, 2);
	int r = luaL_checknumber(L, 3);
	int g = luaL_checknumber(L, 4);
	int b = luaL_checknumber(L, 5);

	if (!lf->font || lf->deferred_free) { lua_pushnil(L); return 1; }
	float eff_scale = te4_font_effective_zoom();
	float used_scale = 1.0f;
	TTF_Font *rf = (eff_scale > 1.0f) ? te4_font_ensure_hi(lf, eff_scale, &used_scale) : lf->font;
	if (!rf) { lua_pushnil(L); return 1; }
	SDL_Color color = {(Uint8)r, (Uint8)g, (Uint8)b, 255};
	SDL_Surface *txt = TTF_RenderText_Blended(rf, str, 0, color);
	if (txt)
	{
		SDL_Surface *conv = SDL_DisplayFormatAlpha(txt);
		SDL_DestroySurface(txt);
		if (conv && used_scale > 1.0f) {
			SDL_PropertiesID props = SDL_GetSurfaceProperties(conv);
			if (props &&
				SDL_SetFloatProperty(props, TE4_SURF_PROP_SCALE, used_scale) &&
				SDL_SetFloatProperty(props, TE4_SURF_PROP_LOGICAL_W, (float)((double)conv->w / (double)used_scale)) &&
				SDL_SetFloatProperty(props, TE4_SURF_PROP_LOGICAL_H, (float)((double)conv->h / (double)used_scale))) {
				te4_any_scaled_surface_created = true;
			} else {
				SDL_DestroySurface(conv);
				conv = NULL;
				used_scale = 1.0f;
				SDL_Surface *txt1x = TTF_RenderText_Blended(lf->font, str, 0, color);
				if (txt1x) {
					conv = SDL_DisplayFormatAlpha(txt1x);
					SDL_DestroySurface(txt1x);
				}
			}
		}
		if (conv) {
			SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
			auxiliar_setclass(L, "sdl{surface}", -1);
			*s = conv;
			return 1;
		}
	}

	lua_pushnil(L);
	return 1;
}


static int sdl_surface_drawstring_newsurface_aa(lua_State *L)
{
	if (no_text_aa) return sdl_surface_drawstring_newsurface(L);
	return sdl_surface_drawstring_newsurface(L);
}

static void font_make_texture_line(lua_State *L, SDL_Surface *s, int id, bool is_separator, int id_real_line, char *line_data, int line_data_size, bool direct_uid_draw, int realsize, float scale, int logical_w, int logical_h)
{
	lua_createtable(L, 0, 9);

	if (direct_uid_draw)
	{
		lua_pushliteral(L, "_dduids");
		lua_pushvalue(L, -4);
		lua_rawset(L, -3);

		lua_newtable(L); // Replace dduids by a new one
		lua_newtable(L); // Metatable to make it weak
		lua_pushstring(L, "__mode");
		lua_pushstring(L, "k");
		lua_rawset(L, -3);
		lua_setmetatable(L, -2);

		lua_replace(L, -4);
	}

	lua_pushliteral(L, "_tex");
	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*t = 0;
	auxiliar_setclass(L, "gl{texture}", -1);
	lua_rawset(L, -3);

	if (renderer_has_native_gl()) {
		glGenTextures(1, t);
		tfglBindTexture(GL_TEXTURE_2D, *t);
	}
	int fw, fh;
	make_texture_for_surface(s, &fw, &fh, true);
	copy_surface_to_texture(s);
	renderer_create_surface_texture(t, s, (uint32_t)fw, (uint32_t)fh,
		false, true);

	if (scale > 1.0f && logical_w > 0 && logical_h > 0) {
		double scale_x = (double)scale;
		double scale_y = fmax((double)scale, (double)s->h / (double)logical_h);
		lua_pushliteral(L, "_tex_w");
		lua_pushnumber(L, (double)fw / scale_x);
		lua_rawset(L, -3);
		lua_pushliteral(L, "_tex_h");
		lua_pushnumber(L, (double)fh / scale_y);
		lua_rawset(L, -3);

		lua_pushliteral(L, "w");
		lua_pushnumber(L, logical_w);
		lua_rawset(L, -3);
		lua_pushliteral(L, "h");
		lua_pushnumber(L, logical_h);
		lua_rawset(L, -3);

		lua_pushliteral(L, "line");
		lua_pushnumber(L, id_real_line);
		lua_rawset(L, -3);

		lua_pushliteral(L, "realw");
		lua_pushnumber(L, (int)ceil((double)realsize / scale_x));
		lua_rawset(L, -3);
	} else {
		lua_pushliteral(L, "_tex_w");
		lua_pushnumber(L, fw);
		lua_rawset(L, -3);
		lua_pushliteral(L, "_tex_h");
		lua_pushnumber(L, fh);
		lua_rawset(L, -3);

		lua_pushliteral(L, "w");
		lua_pushnumber(L, s->w);
		lua_rawset(L, -3);
		lua_pushliteral(L, "h");
		lua_pushnumber(L, s->h);
		lua_rawset(L, -3);

		lua_pushliteral(L, "line");
		lua_pushnumber(L, id_real_line);
		lua_rawset(L, -3);

		lua_pushliteral(L, "realw");
		lua_pushnumber(L, realsize);
		lua_rawset(L, -3);
	}

	if (line_data)
	{
		lua_pushliteral(L, "line_extra");
		lua_pushlstring(L, line_data, line_data_size);
		lua_rawset(L, -3);
	}

	if (is_separator)
	{
		lua_pushliteral(L, "is_separator");
		lua_pushboolean(L, TRUE);
		lua_rawset(L, -3);
	}

	lua_rawseti(L, -2, id);
}

static bool draw_string_split_anywhere = FALSE;
static int font_display_split_anywhere(lua_State *L) {
	draw_string_split_anywhere = lua_toboolean(L, 1);
	return 0;
}
static int font_display_split_anywhere_get(lua_State *L) {
	lua_pushboolean(L, draw_string_split_anywhere);
	return 1;
}

#ifdef __EMSCRIPTEN__
/* The web font renderer and the Lua rich text layout measure different
 * runs. Keep the same UTF-8 break rule in both. Look back only within the
 * measured run, never across a color token or an explicit newline. */
static size_t web_wrap_position(const char *text, size_t len, size_t cut)
{
	size_t p = cut;
	for (int i = 0; i < 4 && p && p < len; ++i) {
		int32_t before, after;
		size_t prev = p - 1;
		while (prev && p - prev < 4 && ((unsigned char)text[prev] & 0xc0) == 0x80) --prev;
		if (utf8proc_iterate((const uint8_t *)text + prev, p - prev, &before) != (ssize_t)(p - prev) ||
		    utf8proc_iterate((const uint8_t *)text + p, len - p, &after) < 1) break;
		/* Explicit punctuation avoids linking the full Unicode property
		 * tables into the web binary. “ ‘ （ 《 「 【 / ” ’ ） 》 」 】 */
		bool opening = before == 0x201c || before == 0x2018 || before == 0xff08 ||
			before == 0x300a || before == 0x300c || before == 0x3010 || before == '(';
		bool closing = after == 0x201d || after == 0x2019 || after == 0xff09 ||
			after == 0x300b || after == 0x300d || after == 0x3011 || after == ')' ||
			after == 0x3001 || after == 0x3002 || after == 0xff0c || after == 0xff1f ||
			after == 0xff01 || after == 0xff1a || after == 0xff1b || after == 0xff05 || after == '%';
		if (!closing && !opening) break;
		/* A short quantity belongs with its closing mark. Keep values such
		 * as 25% and 1000/1000 together when there is space on a new line. */
		if (before >= '0' && before <= '9') {
			size_t first = prev;
			while (first && p - first < 12) {
				char c = text[first-1];
				if (c >= '0' && c <= '9') --first;
				else if ((c == '/' || c == '.') && first > 1 &&
				         text[first-2] >= '0' && text[first-2] <= '9') first -= 2;
				else break;
			}
			if (first) prev = first;
		}
		if (!prev) return cut; /* At least one whole glyph per line. */
		p = prev;
	}
	return p;
}

int te4_web_string_wrap_position(lua_State *L)
{
	size_t len;
	const char *text = luaL_checklstring(L, 1, &len);
	lua_Integer pos = luaL_checkinteger(L, 2);
	luaL_argcheck(L, pos >= 1 && (size_t)pos <= len, 2, "invalid break position");
	lua_pushinteger(L, 1 + web_wrap_position(text, len, (size_t)pos - 1));
	return 1;
}
#endif

static int string_find_next_utf(lua_State *L) {
	size_t str_len;
	const char *str = luaL_checklstring(L, 1, &str_len);
	int pos = lua_tonumber(L, 2) - 1;

	int32_t _dummy_;
	ssize_t nextutf = utf8proc_iterate((const uint8_t*)str + pos, str_len - pos, &_dummy_);
	if (nextutf < 1) nextutf = 1;
	if (pos + nextutf >= str_len) lua_pushboolean(L, FALSE);
	else lua_pushnumber(L, 1 + pos + nextutf);
	return 1;
}

extern GLint max_texture_size;

typedef struct {
	te4_lua_font *lf;
	TTF_Font *rf;
	SDL_Surface *s;
	SDL_Surface *txt;
	char *patched_ptr;
	char patched_ch;
	const char *str;
	size_t str_len;
	int max_width;
	int logical_w;
	int logical_h;
	int h;
	int r, g, b;
	float scale;
	bool no_linefeed;
	bool direct_uid_draw;
} sdl_font_draw_ctx;

static int sdl_font_draw_pinned(lua_State *L)
{
	sdl_font_draw_ctx *ctx = (sdl_font_draw_ctx*)lua_touserdata(L, 1);
	lua_pop(L, 1);
	te4_lua_font *lf = ctx->lf;
	TTF_Font *rf = ctx->rf;
	SDL_Surface *s = ctx->s;
	const char *str = ctx->str;
	const char *str_end = str + ctx->str_len;
	int max_width = ctx->max_width;
	int logical_w = ctx->logical_w;
	int logical_h = ctx->logical_h;
	int h = ctx->h;
	int r = ctx->r, g = ctx->g, b = ctx->b;
	float scale = ctx->scale;
	bool no_linefeed = ctx->no_linefeed;
	bool direct_uid_draw = ctx->direct_uid_draw;
	SDL_Color color = {(Uint8)r, (Uint8)g, (Uint8)b, 255};

	if (direct_uid_draw)
	{
		lua_newtable(L); // DDUIDS
		lua_newtable(L); // Metatable to make it weak
		lua_pushstring(L, "__mode");
		lua_pushstring(L, "k");
		lua_rawset(L, -3);
		lua_setmetatable(L, -2);
	}

	lua_newtable(L);

	int nb_lines = 1;
	int id_real_line = 1;
	char *line_data = NULL;
	int line_data_size = 0;
	char *start = (char*)str, *stop = (char*)str, *next = (char*)str;
	int max_size = 0;
	int size = 0;
	bool is_separator = FALSE;
	int32_t _dummy_;
	ssize_t nextutf;
	int i;
	int inced;
	bool force_nl = FALSE;
	bool soft_wrap = FALSE;
	SDL_Surface *txt = NULL;
	while (TRUE) {
		bool split_force = FALSE;
		bool wrap_next = FALSE;
		if (draw_string_split_anywhere) {
			int used = size;
#ifdef __EMSCRIPTEN__
			/* A backed-up glyph would still fit the previous line on its
			 * own. Measure the next run against the *new* line and flush the
			 * current surface before drawing it. Preserve the logical line id. */
			if (!no_linefeed && (soft_wrap || force_nl)) used = 0;
#endif
			while ((*next != '\n') && (*next != '\0') && (*next != '#')) {
				nextutf = utf8proc_iterate((const uint8_t*)next, str_end - next, &_dummy_);
				if (nextutf < 1) { nextutf = 1; } // WOOPS!
				next += nextutf;

				char old = *next;
				*next = '\0';
				int ttw, tth;
				TTF_GetStringSize(rf, start, 0, &ttw, &tth);
				// printf("incr %d + %d : '%s' : '%s' (%s) :=: %d + %d > %d?\n", next, nextutf, next, next+nextutf, start, size, ttw, max_width);
				*next = old;

				if (used + ttw > max_width) {
					next -= nextutf;
#ifdef __EMSCRIPTEN__
					if (!no_linefeed && next > start) {
						char *safe = start + web_wrap_position(start, str_end - start, next - start);
						wrap_next = safe < next;
						next = safe;
					}
#endif
					split_force = TRUE;
					break;
				}
			}
		}

		if ((*next == '\n') || (split_force || *next == ' ') || (*next == '\0') || (*next == '#')) {
			inced = 0;
			if (!split_force) {
				if ((*next == ' ') && *(next+1)) {
					stop = next;
					inced = nextutf = utf8proc_iterate((const uint8_t*)next, str_end - next, &_dummy_);
					// printf("adv1 %d + %d : '%s' : '%s'\n", next, nextutf, next, next+nextutf);
					if (nextutf < 1) { nextutf = 1; } // WOOPS!
					next += nextutf;
				}
				else stop = next - 1;
			}

			// Make a surface for the word
			char old = *next;
			ctx->patched_ptr = next;
			ctx->patched_ch = old;
			*next = '\0';
			if (txt) { SDL_DestroySurface(txt); txt = NULL; ctx->txt = NULL; }
			// printf("rndr %d : '%s'\n", start, start);
			if (no_text_aa) txt = TTF_RenderText_Blended(rf, start, 0, color);
			else txt = TTF_RenderText_Blended(rf, start, 0, color);
			ctx->txt = txt;

			// If we must do a newline, flush the previous word and the start the new line
			if (!no_linefeed && (force_nl || soft_wrap || (txt && (size + txt->w > max_width)))) {
				// Push it & reset the surface
				font_make_texture_line(L, s, nb_lines, is_separator, id_real_line, line_data, line_data_size, direct_uid_draw, size, scale, logical_w, logical_h);
				is_separator = FALSE;
				SDL_FillSurfaceRect(s, NULL, SDL_MapSurfaceRGBA(s, 0, 0, 0, 0));
//				printf("Ending previous line at size %d\n", size);
				if (size > max_size) max_size = size;
				size = 0;
				nb_lines++;
				if (force_nl)
				{
					id_real_line++;
					if (line_data) { line_data = NULL; }
				}
				force_nl = FALSE;
			}

			if (txt) {
				// Detect separators
				if ((*start == '-') && (*(start+1) == '-') && (*(start+2) == '-') && !(*(start+3))) is_separator = TRUE;

//				printf("Drawing word '%s'\n", start);
				SDL_SetAlpha(txt, 0, 0);
				sdlDrawImage(s, txt, size, 0);
				size += txt->w;
			}
			*next = old;
			ctx->patched_ptr = NULL;
			soft_wrap = wrap_next;
			if (inced) next -= inced;

			if (!split_force) {
				nextutf = utf8proc_iterate((const uint8_t*)next, str_end - next, &_dummy_);
				// printf("star %d + %d : '%s' : '%s'\n", next, nextutf, next, next+nextutf);
				if (nextutf < 1) { nextutf = 1; } // WOOPS!
				start = next + nextutf;
			} else {
				start = next;
			}

			// Force a linefeed
			if (*next == '\n') force_nl = TRUE;

			// Handle special codes
			else if (*next == '#') {
				char *codestop = next + 1;
				while (*codestop && *codestop != '#') codestop++;
				// Font style
				if (*(next+1) == '{') {
					if (*(next+2) == 'n') te4_font_set_style_both(lf, 0);
					else if (*(next+2) == 'b') te4_font_set_style_both(lf, TTF_STYLE_BOLD);
					else if (*(next+2) == 'i') te4_font_set_style_both(lf, TTF_STYLE_ITALIC);
					else if (*(next+2) == 'u') te4_font_set_style_both(lf, TTF_STYLE_UNDERLINE);
				}
				// Entity UID
				else if ((codestop - (next+1) > 4) && (*(next+1) == 'U') && (*(next+2) == 'I') && (*(next+3) == 'D') && (*(next+4) == ':')) {
					if (!direct_uid_draw) {
						lua_getglobal(L, "__get_uid_surface");
						char *colon = next + 5;
						while (*colon && *colon != ':') colon++;
						lua_pushlstring(L, next+5, colon - (next+5));
//						printf("Drawing UID %s\n", lua_tostring(L,-1));
						lua_pushnumber(L, h);
						lua_pushnumber(L, h);
						lua_call(L, 3, 1);
						if (lua_isuserdata(L, -1))
						{
							SDL_Surface **img = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", -1);
							if (*img && (Sint64)size + (Sint64)(*img)->w <= (Sint64)INT_MAX) {
								sdlDrawImage(s, *img, size, 0);
								size += (*img)->w;
							}
						}
						lua_pop(L, 1);
					}
					else
					{
						lua_getglobal(L, "__get_uid_entity");
						char *colon = next + 5;
						while (*colon && *colon != ':') colon++;
						lua_pushlstring(L, next+5, colon - (next+5));
						lua_call(L, 1, 1);
						if (lua_istable(L, -1))
						{
							// printf("DirectDrawUID in font:draw %d : %d\n", size, h);
							lua_pushvalue(L, -1);
							lua_createtable(L, 0, 2);

							lua_pushliteral(L, "x");
							lua_pushnumber(L, (scale > 1.0f) ? (int)lround((double)size / (double)scale) : size);
							lua_rawset(L, -3);

							lua_pushliteral(L, "w");
							lua_pushnumber(L, (scale > 1.0f) ? logical_h : h);
							lua_rawset(L, -3);
							lua_settable(L, -5); // __dduids

							size += h;
						}
						lua_pop(L, 1);
					}
				}
				// Extra data
				else if (*(next+1) == '&') {
					line_data = next + 2;
					line_data_size = codestop - (next+2);
				}
				// Color
				else {
					if ((codestop - (next+1) == 4) && (*(next+1) == 'L') && (*(next+2) == 'A') && (*(next+3) == 'S') && (*(next+4) == 'T'))
					{
						color.r = r;
						color.g = g;
						color.b = b;
					}

					lua_getglobal(L, "colors");
					lua_pushlstring(L, next+1, codestop - (next+1));
					lua_rawget(L, -2);
					if (lua_istable(L, -1)) {
						r = color.r;
						g = color.g;
						b = color.b;

						lua_pushliteral(L, "r");
						lua_rawget(L, -2);
						color.r = lua_tonumber(L, -1);
						lua_pushliteral(L, "g");
						lua_rawget(L, -3);
						color.g = lua_tonumber(L, -1);
						lua_pushliteral(L, "b");
						lua_rawget(L, -4);
						color.b = lua_tonumber(L, -1);
						lua_pop(L, 3);
					}
					// Hexacolor
					else if (codestop - (next+1) == 6)
					{
						r = color.r;
						g = color.g;
						b = color.b;

						int rh = 0, gh = 0, bh = 0;

						if ((*(next+1) >= '0') && (*(next+1) <= '9')) rh += 16 * (*(next+1) - '0');
						else if ((*(next+1) >= 'a') && (*(next+1) <= 'f')) rh += 16 * (10 + *(next+1) - 'a');
						else if ((*(next+1) >= 'A') && (*(next+1) <= 'F')) rh += 16 * (10 + *(next+1) - 'A');
						if ((*(next+2) >= '0') && (*(next+2) <= '9')) rh += (*(next+2) - '0');
						else if ((*(next+2) >= 'a') && (*(next+2) <= 'f')) rh += (10 + *(next+2) - 'a');
						else if ((*(next+2) >= 'A') && (*(next+2) <= 'F')) rh += (10 + *(next+2) - 'A');

						if ((*(next+3) >= '0') && (*(next+3) <= '9')) gh += 16 * (*(next+3) - '0');
						else if ((*(next+3) >= 'a') && (*(next+3) <= 'f')) gh += 16 * (10 + *(next+3) - 'a');
						else if ((*(next+3) >= 'A') && (*(next+3) <= 'F')) gh += 16 * (10 + *(next+3) - 'A');
						if ((*(next+4) >= '0') && (*(next+4) <= '9')) gh += (*(next+4) - '0');
						else if ((*(next+4) >= 'a') && (*(next+4) <= 'f')) gh += (10 + *(next+4) - 'a');
						else if ((*(next+4) >= 'A') && (*(next+4) <= 'F')) gh += (10 + *(next+4) - 'A');

						if ((*(next+5) >= '0') && (*(next+5) <= '9')) bh += 16 * (*(next+5) - '0');
						else if ((*(next+5) >= 'a') && (*(next+5) <= 'f')) bh += 16 * (10 + *(next+5) - 'a');
						else if ((*(next+5) >= 'A') && (*(next+5) <= 'F')) bh += 16 * (10 + *(next+5) - 'A');
						if ((*(next+6) >= '0') && (*(next+6) <= '9')) bh += (*(next+6) - '0');
						else if ((*(next+6) >= 'a') && (*(next+6) <= 'f')) bh += (10 + *(next+6) - 'a');
						else if ((*(next+6) >= 'A') && (*(next+6) <= 'F')) bh += (10 + *(next+6) - 'A');

						color.r = rh;
						color.g = gh;
						color.b = bh;
					}
					lua_pop(L, 2);
				}

				char old = *codestop;
				*codestop = '\0';
//				printf("Found code: %s\n", next+1);
				*codestop = old;

				start = codestop + 1;
				next = codestop; // The while will increment it, so we dont so it here
			}
		}
		if (*next == '\0') break;

		nextutf = utf8proc_iterate((const uint8_t*)next, str_end - next, &_dummy_);
		// printf("adv2 %d + %d : '%s' : '%s' (%s)\n", next, nextutf, next, next+nextutf, start);
		if (nextutf < 1) { nextutf = 1; } // WOOPS!
		next += nextutf;
	}

	font_make_texture_line(L, s, nb_lines, is_separator, id_real_line, line_data, line_data_size, direct_uid_draw, size, scale, logical_w, logical_h);
	if (size > max_size) max_size = size;

	lua_pushnumber(L, nb_lines);
	lua_pushnumber(L, (scale > 1.0f) ? (int)ceil((double)max_size / (double)scale) : max_size);

	if (direct_uid_draw) lua_remove(L, -4);

	return 3;
}

static int sdl_font_draw(lua_State *L)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 1);
	size_t str_len;
	const char *str = luaL_checklstring(L, 2, &str_len);
	int max_width = 0, r = 0, g = 0, b = 0;
	if (!te4_read_finite_int_range(L, 3, INT_MIN, INT_MAX, &max_width) ||
		!te4_read_finite_int_range(L, 4, INT_MIN, INT_MAX, &r) ||
		!te4_read_finite_int_range(L, 5, INT_MIN, INT_MAX, &g) ||
		!te4_read_finite_int_range(L, 6, INT_MIN, INT_MAX, &b)) {
		lua_newtable(L);
		lua_pushnumber(L, 0);
		lua_pushnumber(L, 0);
		return 3;
	}
	bool no_linefeed = lua_toboolean(L, 7);
	bool direct_uid_draw = lua_toboolean(L, 8);
	sdl_font_draw_ctx ctx;
	memset(&ctx, 0, sizeof(ctx));

	/* Reserve and push the protected worker BEFORE reading font state or
	 * allocating SDL_Surface, so no lua_* allocation/GC can run between
	 * acquiring rf/s and entering te4_font_pin() -> lua_pcall(). */
	if (!lua_checkstack(L, 3))
		return luaL_error(L, "Lua stack overflow");
	lua_pushcfunction(L, sdl_font_draw_pinned);
	lua_pushlightuserdata(L, &ctx);

	if (!lf->font || lf->deferred_free) {
		lua_pop(L, 2);
		lua_newtable(L);
		lua_pushnumber(L, 0);
		lua_pushnumber(L, 0);
		return 3;
	}
	int logical_h = font_needed_height(lf->font);
	if (logical_h < 1) logical_h = 1;
	float scale = 1.0f;
	TTF_Font *rf = lf->font;
	if (te4_font_effective_zoom() > 1.0f) {
		rf = te4_font_ensure_hi(lf, te4_font_effective_zoom(), &scale);
		if (!rf) { rf = lf->font; scale = 1.0f; }
	}
	int h = (scale > 1.0f) ? font_needed_height(rf) : logical_h;
	if (h < 1) h = 1;

	int fullmax = max_texture_size / 2;
	if (fullmax < 1024) fullmax = 1024;
	if (max_width >= fullmax) max_width = fullmax;
	if (max_width < 1) max_width = 1;
	int logical_w = max_width;

	int surf_w = max_width;
	if (scale > 1.0f) {
		int tex_cap = (max_texture_size > 1024) ? max_texture_size : 4096;
		double scaled_w = ceil((double)max_width * (double)scale);
		if (!isfinite(scaled_w) || scaled_w < 1.0 || scaled_w > (double)tex_cap) {
			/* Fall back to 1x if scaled surface would exceed texture limit. */
			rf = lf->font;
			scale = 1.0f;
			h = logical_h;
			surf_w = max_width;
		} else {
			surf_w = (int)scaled_w;
		}
	}

	SDL_Surface *s = SDL_CreateSurface(surf_w, h, SDL_PIXELFORMAT_RGBA32);
	if (!s && scale > 1.0f) {
		rf = lf->font;
		scale = 1.0f;
		h = logical_h;
		surf_w = max_width;
		s = SDL_CreateSurface(surf_w, h, SDL_PIXELFORMAT_RGBA32);
	}
	if (!s) {
		lua_pop(L, 2);
		lua_newtable(L);
		lua_pushnumber(L, 0);
		lua_pushnumber(L, 0);
		return 3;
	}
	SDL_FillSurfaceRect(s, NULL, SDL_MapSurfaceRGBA(s, 0, 0, 0, 0));

	ctx.lf = lf;
	ctx.rf = rf;
	ctx.s = s;
	ctx.str = str;
	ctx.str_len = str_len;
	ctx.max_width = surf_w;
	ctx.logical_w = logical_w;
	ctx.logical_h = logical_h;
	ctx.h = h;
	ctx.r = r;
	ctx.g = g;
	ctx.b = b;
	ctx.scale = scale;
	ctx.no_linefeed = no_linefeed;
	ctx.direct_uid_draw = direct_uid_draw;

	te4_font_pin(lf);
	int rc = lua_pcall(L, 1, 3, 0);
	if (ctx.patched_ptr) {
		*ctx.patched_ptr = ctx.patched_ch;
		ctx.patched_ptr = NULL;
	}
	if (ctx.txt) {
		SDL_DestroySurface(ctx.txt);
		ctx.txt = NULL;
	}
	if (ctx.s) {
		SDL_DestroySurface(ctx.s);
		ctx.s = NULL;
	}
	te4_font_unpin(lf);
	if (rc != 0)
		return lua_error(L);
	return 3;
}

#ifdef TE4_RENDERER_LUA_FACADE_SELFTEST
int te4_renderer_debug_font_state(lua_State *L, int idx, int *out_pin_count,
	int *out_deferred_free, int *out_freed)
{
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", idx);
	if (!lf) return 0;
	if (out_pin_count) *out_pin_count = lf->pin_count;
	if (out_deferred_free) *out_deferred_free = lf->deferred_free ? 1 : 0;
	if (out_freed) *out_freed = (lf->font == NULL && lf->hi_font == NULL) ? 1 : 0;
	return 1;
}
#endif


static int sdl_new_tile(lua_State *L)
{
	int w = 0, h = 0, x = 0, y = 0, r = 0, g = 0, b = 0, br = 0, bg = 0, bb = 0, alpha = 0;
	if (!te4_read_finite_int_range(L, 1, 1, INT_MAX, &w) ||
		!te4_read_finite_int_range(L, 2, 1, INT_MAX, &h))
		return 0;
	te4_lua_font *lf = (te4_lua_font*)auxiliar_checkclass(L, "sdl{font}", 3);
	const char *str = luaL_checkstring(L, 4);
	if (!te4_read_finite_int_range(L, 5, INT_MIN, INT_MAX, &x) ||
		!te4_read_finite_int_range(L, 6, INT_MIN, INT_MAX, &y) ||
		!te4_read_finite_int_range(L, 7, INT_MIN, INT_MAX, &r) ||
		!te4_read_finite_int_range(L, 8, INT_MIN, INT_MAX, &g) ||
		!te4_read_finite_int_range(L, 9, INT_MIN, INT_MAX, &b) ||
		!te4_read_finite_int_range(L, 10, INT_MIN, INT_MAX, &br) ||
		!te4_read_finite_int_range(L, 11, INT_MIN, INT_MAX, &bg) ||
		!te4_read_finite_int_range(L, 12, INT_MIN, INT_MAX, &bb) ||
		!te4_read_finite_int_range(L, 13, INT_MIN, INT_MAX, &alpha))
		return 0;

	SDL_Surface *surf = SDL_CreateSurface(w, h, SDL_PIXELFORMAT_RGBA32);
	if (!surf) {
		printf("ERROR : SDL_CreateSurface : %s\n", SDL_GetError());
		return 0;
	}

	SDL_Color color = {(Uint8)r, (Uint8)g, (Uint8)b, 255};
	SDL_Surface *txt = (lf->font && !lf->deferred_free) ? TTF_RenderText_Blended(lf->font, str, 0, color) : NULL;

	SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
	auxiliar_setclass(L, "sdl{surface}", -1);
	*s = surf;

	SDL_FillSurfaceRect(*s, NULL, SDL_MapSurfaceRGBA(*s, (Uint8)br, (Uint8)bg, (Uint8)bb, (Uint8)alpha));

	if (txt)
	{
		if (!alpha) SDL_SetAlpha(txt, 0, 0);
		sdlDrawImage(*s, txt, x, y);
		SDL_DestroySurface(txt);
	}

	return 1;
}

static int sdl_new_surface(lua_State *L)
{
	int w = 0, h = 0;
	float scale = 1.0f;
	if (!te4_read_finite_int_range(L, 1, 1, INT_MAX, &w) ||
		!te4_read_finite_int_range(L, 2, 1, INT_MAX, &h))
		return 0;
	if (lua_gettop(L) >= 3 && !lua_isnil(L, 3)) {
		float req_scale = 1.0f;
		if (!te4_read_positive_float(L, 3, &req_scale))
			return 0;
		scale = te4_clamp_ui_scale((double)req_scale);
	}

	int px_w = w;
	int px_h = h;
	if (scale > 1.0f) {
		int tex_cap = (max_texture_size > 1024) ? max_texture_size : 4096;
		double max_sx = (double)tex_cap / (double)w;
		double max_sy = (double)tex_cap / (double)h;
		double max_s = fmin(max_sx, max_sy);
		if (max_s < (double)scale)
			scale = te4_clamp_ui_scale(max_s);
		if (scale > 1.0f) {
			double sw = ceil((double)w * (double)scale);
			double sh = ceil((double)h * (double)scale);
			if (isfinite(sw) && isfinite(sh) && sw >= 1.0 && sh >= 1.0 &&
				sw <= (double)tex_cap && sh <= (double)tex_cap &&
				sw <= (double)(SIZE_MAX / 4u) &&
				sh <= (double)(SIZE_MAX / 4u) / sw) {
				px_w = (int)sw;
				px_h = (int)sh;
			} else {
				scale = 1.0f;
			}
		}
	}

	SDL_Surface *surf = SDL_CreateSurface(px_w, px_h, SDL_PIXELFORMAT_RGBA32);
	if (surf != NULL && scale > 1.0f) {
		SDL_PropertiesID props = SDL_GetSurfaceProperties(surf);
		if (props &&
			SDL_SetFloatProperty(props, TE4_SURF_PROP_SCALE, scale) &&
			SDL_SetFloatProperty(props, TE4_SURF_PROP_LOGICAL_W, (float)w) &&
			SDL_SetFloatProperty(props, TE4_SURF_PROP_LOGICAL_H, (float)h)) {
			te4_any_scaled_surface_created = true;
		} else {
			/* Do not return an untagged high-res surface; retry 1x. */
			SDL_DestroySurface(surf);
			surf = NULL;
		}
	}
	if (surf == NULL && scale > 1.0f) {
		scale = 1.0f;
		surf = SDL_CreateSurface(w, h, SDL_PIXELFORMAT_RGBA32);
	}
	if (surf == NULL) {
		printf("ERROR : SDL_CreateSurface : %s\n", SDL_GetError());
		return 0;
	}

	SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
	auxiliar_setclass(L, "sdl{surface}", -1);
	*s = surf;

	return 1;
}

static int gl_texture_to_sdl(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	SDL_Surface *mirrored_surface = NULL;
	int mirrored = renderer_try_readback_surface_texture(t,
		&mirrored_surface);

	if (mirrored > 0) {
		SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L,
			sizeof(SDL_Surface*));
		auxiliar_setclass(L, "sdl{surface}", -1);
		*s = mirrored_surface;
		return 1;
	}
	if (mirrored < 0) return 0;
	if (!renderer_has_native_gl()) return 0;

	SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
	auxiliar_setclass(L, "sdl{surface}", -1);

	// Bind the texture to read
	tglBindTexture(GL_TEXTURE_2D, *t);

	// Get texture size
	GLint w, h;
	glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_WIDTH, &w);
	glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_HEIGHT, &h);
//	printf("Making surface from texture %dx%d\n", w, h);
	// Get texture data
	GLubyte *tmp = calloc(w*h*4, sizeof(GLubyte));
	glGetTexImage(GL_TEXTURE_2D, 0, GL_BGRA, GL_UNSIGNED_BYTE, tmp);

	// Make sdl surface from it
	*s = SDL_CreateSurfaceFrom(w, h, SDL_PIXELFORMAT_BGRA32, tmp, w * 4);

	return 1;
}

typedef struct
{
	int x, y;
} Vector;
static inline float clamp(float val, float min, float max) { return val < min ? min : (val > max ? max : val); }
static void build_sdm_ex(const unsigned char *texData, int srcWidth, int srcHeight, unsigned char *sdmTexData, int dstWidth, int dstHeight, int dstx, int dsty)
{

	int maxSize = dstWidth > dstHeight ? dstWidth : dstHeight;
	int minSize = dstWidth < dstHeight ? dstWidth : dstHeight;

	Vector *pixelStack = (Vector *)malloc(dstWidth * dstHeight * sizeof(Vector));
	Vector *vectorMap = (Vector *)malloc(dstWidth * dstHeight * sizeof(Vector));
	int *pixelStackIndex = (int *) malloc(dstWidth * dstHeight * sizeof(int));
	
	int currSize = 0;
	int prevSize = 0;
	int newSize = 0;

	int x, y;
	for(y = 0; y < dstHeight; y++)
	{
		for(x = 0; x < dstWidth; x++)
		{
			pixelStackIndex[x + y * dstWidth] = -1;
			vectorMap[x + y * dstWidth].x = 0;
			vectorMap[x + y * dstWidth].y = 0;

			int srcx = x - dstx;
			int srcy = y - dsty;
			if(srcx < 0 || srcx >= srcWidth || srcy < 0 || srcy >= srcHeight) continue;
			
			/*sdmTexData[(x + y * dstWidth) * 4 + 0] = texData[(srcx + srcy * srcWidth) * 4 + 0];
			sdmTexData[(x + y * dstWidth) * 4 + 1] = texData[(srcx + srcy * srcWidth) * 4 + 1];
			sdmTexData[(x + y * dstWidth) * 4 + 2] = texData[(srcx + srcy * srcWidth) * 4 + 2];
			sdmTexData[(x + y * dstWidth) * 4 + 3] = texData[(srcx + srcy * srcWidth) * 4 + 3];*/			
			

			if(texData[(srcx + srcy * srcWidth) * 4 + 3] > 128)
			{
				pixelStackIndex[x + y * dstWidth] = currSize;
				pixelStack[currSize].x = x;
				pixelStack[currSize].y = y;
				currSize++;
			}
		}
	}
	
	int dist = 0;
	bool done = 0;
	while(!done)
	{
		dist++;
		int newSize = currSize;
		int pixelIndex;
		int neighbourNumber;
		for(pixelIndex = prevSize; pixelIndex < currSize; pixelIndex++)
		{
			for(neighbourNumber = 0; neighbourNumber < 8; neighbourNumber++)
			{
				int xoffset = 0;
				int yoffset = 0;
				switch(neighbourNumber)
				{
					case 0: xoffset =  1; yoffset =  0; break;
					case 1: xoffset =  0; yoffset =  1; break;
					case 2: xoffset = -1; yoffset =  0; break;
					case 3: xoffset =  0; yoffset = -1; break;
					case 4: xoffset =  1; yoffset =  1; break;
					case 5: xoffset = -1; yoffset =  1; break;
					case 6: xoffset = -1; yoffset = -1; break;
					case 7: xoffset =  1; yoffset = -1; break;
				}
				if(pixelStack[pixelIndex].x + xoffset >= dstWidth  || pixelStack[pixelIndex].x + xoffset < 0 ||
					 pixelStack[pixelIndex].y + yoffset >= dstHeight || pixelStack[pixelIndex].y + yoffset < 0) continue;

				int currIndex = pixelStack[pixelIndex].x + pixelStack[pixelIndex].y * dstWidth;
				int neighbourIndex = (pixelStack[pixelIndex].x + xoffset) + (pixelStack[pixelIndex].y + yoffset) * dstWidth;
				
				Vector currOffset;
				currOffset.x = vectorMap[currIndex].x + xoffset;
				currOffset.y = vectorMap[currIndex].y + yoffset;
				if(pixelStackIndex[neighbourIndex] == -1)
				{
					vectorMap[neighbourIndex] = currOffset;

					pixelStackIndex[neighbourIndex] = newSize;

					pixelStack[newSize].x = pixelStack[pixelIndex].x + xoffset;
					pixelStack[newSize].y = pixelStack[pixelIndex].y + yoffset;
					newSize++;
				}else
				{
					if(vectorMap[neighbourIndex].x * vectorMap[neighbourIndex].x + vectorMap[neighbourIndex].y * vectorMap[neighbourIndex].y >
						 currOffset.x * currOffset.x + currOffset.y * currOffset.y)
					{
						vectorMap[neighbourIndex] = currOffset;
						/*float weight0 = sqrtf(vectorMap[neighbourIndex].x * vectorMap[neighbourIndex].x + vectorMap[neighbourIndex].y * vectorMap[neighbourIndex].y);
						float weight1 = sqrtf(currOffset.x * currOffset.x + currOffset.y * currOffset.y);
						vectorMap[neighbourIndex].x = vectorMap[neighbourIndex].x * weight1 / (weight0 + weight1) + currOffset.x * weight0 / (weight0 + weight1);
						vectorMap[neighbourIndex].y = vectorMap[neighbourIndex].y * weight1 / (weight0 + weight1) + currOffset.y * weight0 / (weight0 + weight1);*/
					}
				}        
			}
		}
		if(currSize == newSize)
		{
			done = 1;
		}
		prevSize = currSize;
		currSize = newSize;
	}

	for(y = 0; y < dstHeight; y++)
	{
		for(x = 0; x < dstWidth; x++)
		{
			Vector offset = vectorMap[x + y * dstWidth];
			float offsetLen = sqrtf((float)(offset.x * offset.x + offset.y * offset.y));

			Vector currPoint;
			currPoint.x = x;
			currPoint.y = y;


			Vector basePoint;
			basePoint.x = currPoint.x - offset.x*0;
			basePoint.y = currPoint.y - offset.y*0;

			Vector centerPoint;
			centerPoint.x = dstx + srcWidth  / 2;
			centerPoint.y = dsty + srcHeight / 2;
			//float ang = atan2((float)(basePoint.x - centerPoint.x), -(float)(basePoint.y - centerPoint.y)); //0 is at up
			float ang = atan2((float)(basePoint.x - centerPoint.x), (float)(basePoint.y - centerPoint.y));
			//float ang = atan2((float)(offset.x), -(float)(offset.y));
			sdmTexData[(x + y * dstWidth) * 4 + 0] = 127 + (float)(-vectorMap[x + y * dstWidth].x) / maxSize * 127;
			sdmTexData[(x + y * dstWidth) * 4 + 1] = 127 + (float)(-vectorMap[x + y * dstWidth].y) / maxSize * 127;
			sdmTexData[(x + y * dstWidth) * 4 + 2] = (unsigned char)(clamp(ang / 3.141592f * 0.5f + 0.5f, 0.0f, 1.0f) * 255);
			sdmTexData[(x + y * dstWidth) * 4 + 3] = (unsigned char)(offsetLen / sqrtf(dstWidth * dstWidth + dstHeight * dstHeight) * 255);
		}
	}

	/*for(y = 0; y < dstHeight; y++)
	{
		for(x = 0; x < dstWidth; x++)
		{
			int dstPointx = x + (sdmTexData[(x + y * dstWidth) * 4 + 0] / 255.0 - 0.5) * maxSize;
			int dstPointy = y + (sdmTexData[(x + y * dstWidth) * 4 + 1] / 255.0 - 0.5) * maxSize;

			float planarx = sdmTexData[(x + y * dstWidth) * 4 + 2] / 255.0;
			float planary = sdmTexData[(x + y * dstWidth) * 4 + 3] / 255.0;
			
			char resultColor[4];
			GetBackgroundColor(Vector2f(planarx, planary), 0.1f, resultColor);


			for(int componentIndex = 0; componentIndex < 4; componentIndex++)
			{
				sdmTexData[(x + y * dstWidth) * 4 + componentIndex] = resultColor[componentIndex];
			}
		}
	}*/
	free(pixelStack);
	free(vectorMap);
	free(pixelStackIndex);
}

static int gl_texture_alter_sdm(lua_State *L) {
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	bool doubleheight = lua_toboolean(L, 2);
	SDL_Surface *mirrored_surface = NULL;
	int mirrored = renderer_try_readback_surface_texture(t,
		&mirrored_surface);
	GLubyte *tmp;
	GLint w;
	GLint h;
	GLint dh;

	if (mirrored < 0) return 0;
	if (mirrored > 0) {
		w = mirrored_surface->w;
		h = mirrored_surface->h;
	} else if (renderer_has_native_gl()) {
		// Bind the texture to read
		tglBindTexture(GL_TEXTURE_2D, *t);

		// Get texture size
		glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_WIDTH, &w);
		glGetTexLevelParameteriv(GL_TEXTURE_2D, 0, GL_TEXTURE_HEIGHT, &h);
	} else {
		return 0;
	}
	if (w <= 0 || h <= 0 || (doubleheight && h > INT_MAX / 2) ||
		(size_t)w > SIZE_MAX / 4u ||
		(size_t)h > SIZE_MAX / ((size_t)w * 4u)) {
		if (mirrored_surface) SDL_DestroySurface(mirrored_surface);
		return 0;
	}
	dh = doubleheight ? h * 2 : h;
	tmp = calloc((size_t)w * (size_t)h * 4u, sizeof(GLubyte));
	if (!tmp) {
		if (mirrored_surface) SDL_DestroySurface(mirrored_surface);
		return 0;
	}
	if (mirrored_surface) {
		int row;
		for (row = 0; row < h; ++row)
			memcpy(tmp + (size_t)row * (size_t)w * 4u,
				(const uint8_t *)mirrored_surface->pixels +
					(size_t)row * (size_t)mirrored_surface->pitch,
				(size_t)w * 4u);
		SDL_DestroySurface(mirrored_surface);
	} else {
		glGetTexImage(GL_TEXTURE_2D, 0, GL_RGBA, GL_UNSIGNED_BYTE, tmp);
	}

	GLubyte *sdm = calloc((size_t)w * (size_t)dh * 4u,
		sizeof(GLubyte));
	if (!sdm) {
		free(tmp);
		return 0;
	}
	build_sdm_ex(tmp, w, h, sdm, w, dh, 0, doubleheight ? h : 0);
printf("==SDM %dx%d :: %dx%d\n", w,h,w,dh);
	GLuint *st = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*st = 0;
	auxiliar_setclass(L, "gl{texture}", -1);

	bool has_native_gl = renderer_has_native_gl();
	if (has_native_gl) {
		glGenTextures(1, st);
		tfglBindTexture(GL_TEXTURE_2D, *st);
		glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_LINEAR);
		glTexImage2D(GL_TEXTURE_2D, 0, 4, w, dh, 0, GL_RGBA, GL_UNSIGNED_BYTE, sdm);
	}
	bool companion_ok = renderer_create_rgba_texture(st, sdm, (uint32_t)w, (uint32_t)dh);

	free(tmp);
	free(sdm);
	if (!has_native_gl && !companion_ok) {
		lua_pop(L, 1);
		return 0;
	}

	lua_pushnumber(L, 1);
	lua_pushnumber(L, 1);

	return 3;
}

int gl_tex_white = 0;
int init_blank_surface()
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_error error;
	te4_renderer_status status;
	Uint32 rmask, gmask, bmask, amask;
#if SDL_BYTEORDER == SDL_BIG_ENDIAN
	rmask = 0xff000000;
	gmask = 0x00ff0000;
	bmask = 0x0000ff00;
	amask = 0x000000ff;
#else
	rmask = 0x000000ff;
	gmask = 0x0000ff00;
	bmask = 0x00ff0000;
	amask = 0xff000000;
#endif
	(void)rmask; (void)gmask; (void)bmask; (void)amask;
	bool has_native_gl = renderer_has_native_gl();
	if (has_native_gl) {
		SDL_Surface *s = SDL_CreateSurface(4, 4, SDL_PIXELFORMAT_RGBA32);
		SDL_FillSurfaceRect(s, NULL, SDL_MapSurfaceRGBA(s, 255, 255, 255, 255));

		glGenTextures(1, &gl_tex_white);
		tfglBindTexture(GL_TEXTURE_2D, gl_tex_white);
		int fw, fh;
		make_texture_for_surface(s, &fw, &fh, false);
		copy_surface_to_texture(s);
	} else {
		gl_tex_white = 0;
	}
	if (bridge) {
		memset(&error, 0, sizeof(error));
		status =
			te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				bridge, &error);
		renderer_report_surface_texture_error(
			"legacy private-white Texture preparation", status, &error);
		if (!has_native_gl && status != TE4_RENDERER_OK)
			return -1;
	} else if (!has_native_gl) {
		return -1;
	}
	return gl_tex_white;
}

/* Native coexistence retains its window profile and twin ordering. */
static bool renderer_try_portable_quad(const void *texture, bool keep_current,
	const float *vertices, const float *uvs, const float *colors,
	uint32_t count, bool partial)
{
	te4_renderer_texture_binding binding;
	te4_renderer_legacy_shader_mode mode;
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	if (!state || !te4_renderer_legacy_state_get_shader(state, &mode, NULL) ||
		mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM)
		return false;
	/* A four-vertex fan has the same diagonal as the original quad. */
	if (texture)
		return renderer_try_legacy_texture_fan(texture, vertices, uvs, colors, count);
	if (keep_current)
		return renderer_legacy_current_identity_binding(&binding) &&
			renderer_try_legacy_resolved_texture_fan(&binding, vertices, uvs, colors, count);
	if (!partial && mode == TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM)
		return renderer_try_legacy_custom_white_quad_batch(vertices, uvs, colors, count, 0, 0);
	return renderer_try_legacy_vertex_color_fan(vertices, uvs, colors, count);
}

static int gl_draw_quad(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	int w = luaL_checknumber(L, 3);
	int h = luaL_checknumber(L, 4);
	float r = luaL_checknumber(L, 5) / 255;
	float g = luaL_checknumber(L, 6) / 255;
	float b = luaL_checknumber(L, 7) / 255;
	float a = luaL_checknumber(L, 8) / 255;
	bool has_native_gl = renderer_has_native_gl();
	bool builtin_white = false;
	const void *texture_identity = NULL;
	bool keep_current = false;
	te4_renderer_texture_binding current_binding;

	if (lua_isuserdata(L, 9))
	{
		GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 9);
		if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
		renderer_sync_legacy_texture_unit(t, 0, false);
		texture_identity = t;
	}
	else if (lua_toboolean(L, 9))
	{
		// Do nothing, we keep the currently bound texture
		keep_current = true;
	}
	else
	{
		if (has_native_gl) { tfglBindTexture(GL_TEXTURE_2D, gl_tex_white); }
		renderer_mark_legacy_texture_unit(0,
			"private native white Texture bind");
		builtin_white = true;
	}

	GLfloat texcoords[2*4] = {
		0, 0,
		0, 1,
		1, 1,
		1, 0,
	};
	GLfloat colors[4*4] = {
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
	};
	if (has_native_gl) {
		glColorPointer(4, GL_FLOAT, 0, colors);
		glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
	}

	GLfloat vertices[2*4] = {
		x, y,
		x, y + h,
		x + w, y + h,
		x + w, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }

	if (!has_native_gl) {
		if (!renderer_try_portable_quad(texture_identity, keep_current,
				vertices, texcoords, colors, 4u, false))
			te4_renderer_legacy_fbo_scope_skip_optional_draw(
				renderer_legacy_fbo_scope_resolver(), "unresolved optional quad");
		return 0;
	}

	if (texture_identity &&
		renderer_legacy_default_current_window_profile(NULL) &&
		renderer_try_legacy_texture_quad(texture_identity, vertices, texcoords,
			colors))
		return 0;

	if (keep_current &&
		renderer_legacy_default_current_window_profile(&current_binding) &&
		renderer_try_legacy_resolved_texture_quad(&current_binding,
			TE4_RENDERER_BLEND_NORMAL, NULL, NULL, vertices, texcoords, colors))
		return 0;

	/* The fixed four-vertex GL_QUADS order has the same two-triangle
	 * lowering as a four-vertex triangle fan. */
	if (builtin_white &&
		renderer_try_legacy_vertex_color_fan(vertices, texcoords, colors, 4u))
		return 0;

	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
	return 0;
}

static int gl_draw_quad_part(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	int w = luaL_checknumber(L, 3);
	int h = luaL_checknumber(L, 4);
	float angle = luaL_checknumber(L, 5);
	float r = luaL_checknumber(L, 6) / 255;
	float g = luaL_checknumber(L, 7) / 255;
	float b = luaL_checknumber(L, 8) / 255;
	float a = luaL_checknumber(L, 9) / 255;
	bool has_native_gl = renderer_has_native_gl();
	bool builtin_white = false;
	const void *texture_identity = NULL;
	bool keep_current = false;
	te4_renderer_texture_binding current_binding;

	int xw = w + x;
	int yh = h + y;
	int midx = x + w / 2, midy = y + h / 2;

	if (lua_isuserdata(L, 10))
	{
		GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 10);
		if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
		renderer_sync_legacy_texture_unit(t, 0, false);
		texture_identity = t;
	}
	else if (lua_toboolean(L, 10))
	{
		// Do nothing, we keep the currently bound texture
		keep_current = true;
	}
	else
	{
		if (has_native_gl) { tfglBindTexture(GL_TEXTURE_2D, gl_tex_white); }
		renderer_mark_legacy_texture_unit(0,
			"private native white Texture bind");
		builtin_white = true;
	}

	const bool finite_angle = isfinite(angle);

	if (angle < 0) angle = 0;
	else if (angle > 360) angle = 360;

	// Shortcut
	if (angle == 360)
	{
		return 0;
	}

	GLfloat texcoords[2*10] = {
		0, 0,
		0, 1,
		1, 1,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
	};
	GLfloat colors[4*10] = {
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
	};
	GLfloat vertices[2*10] = {
		midx, midy,
		midx, y,
	};

	int i = 4;
	float quadrant = angle / 45;
	float rad = (angle - (45 * (int)quadrant)) * M_PI / 180;
	float s = sin(rad) / 2;

	if (quadrant >= 7)                 { vertices[i++] = x + w * s; vertices[i++] = y; }
	else if (quadrant < 7)             { vertices[i++] = x; vertices[i++] = y; }
	if (quadrant >= 6 && quadrant < 7) { vertices[i++] = x; vertices[i++] = midy - h * s; }
	else if (quadrant < 6)             { vertices[i++] = x; vertices[i++] = midy; }
	if (quadrant >= 5 && quadrant < 6) { vertices[i++] = x; vertices[i++] = yh - h * s; }
	else if (quadrant < 5)             { vertices[i++] = x; vertices[i++] = yh; }
	if (quadrant >= 4 && quadrant < 5) { vertices[i++] = midx - w * s; vertices[i++] = yh; }
	else if (quadrant < 4)             { vertices[i++] = midx; vertices[i++] = yh; }
	if (quadrant >= 3 && quadrant < 4) { vertices[i++] = xw - w * s; vertices[i++] = yh; }
	else if (quadrant < 3)             { vertices[i++] = xw; vertices[i++] = yh; }
	if (quadrant >= 2 && quadrant < 3) { vertices[i++] = xw; vertices[i++] = midy + h * s; }
	else if (quadrant < 2)             { vertices[i++] = xw; vertices[i++] = midy; }
	if (quadrant >= 1 && quadrant < 2) { vertices[i++] = xw; vertices[i++] = y + h * s; }
	else if (quadrant < 1)             { vertices[i++] = xw; vertices[i++] = y; }
	if (quadrant >= 0 && quadrant < 1) { vertices[i++] = midx + w * s; vertices[i++] = y; }

	if (has_native_gl) {
		glColorPointer(4, GL_FLOAT, 0, colors);
		glTexCoordPointer(2, GL_FLOAT, 0, texcoords);
		glVertexPointer(2, GL_FLOAT, 0, vertices);
	}

	if (!has_native_gl) {
		if (finite_angle && i >= 6 && !renderer_try_portable_quad(texture_identity, keep_current,
				vertices, texcoords, colors, (uint32_t)(i / 2), true))
			te4_renderer_legacy_fbo_scope_skip_optional_draw(
				renderer_legacy_fbo_scope_resolver(), "unresolved optional quad");
		return 0;
	}

	if (texture_identity && i >= 6 && finite_angle &&
		renderer_legacy_default_current_window_profile(NULL) &&
		renderer_try_legacy_texture_fan(texture_identity, vertices, texcoords,
			colors, (uint32_t)(i / 2)))
		return 0;

	if (keep_current && i >= 6 && finite_angle &&
		renderer_legacy_default_current_window_profile(&current_binding) &&
		renderer_try_legacy_resolved_texture_fan(&current_binding, vertices,
			texcoords, colors, (uint32_t)(i / 2)))
		return 0;

	if (builtin_white && i >= 6 && finite_angle &&
		renderer_try_legacy_vertex_color_fan(vertices, texcoords, colors,
			(uint32_t)(i / 2)))
		return 0;
	if (has_native_gl) { glDrawArrays(GL_TRIANGLE_FAN, 0, i / 2); }
	return 0;
}


static SDL_Surface *te4_normalize_loaded_surface(SDL_Surface *surface)
{
	SDL_Surface *converted;
	if (!surface) return NULL;
	if (!SDL_SurfaceHasColorKey(surface) &&
		(surface->format == SDL_PIXELFORMAT_RGBA32 ||
		surface->format == SDL_PIXELFORMAT_BGRA32 ||
		surface->format == SDL_PIXELFORMAT_RGB24 ||
		surface->format == SDL_PIXELFORMAT_BGR24)) {
		return surface;
	}
	/* SDL3_image keeps indexed/paletted PNGs (INDEX1/2/4/8) that SDL2_image
	 * expanded to RGBA32; legacy GL upload assumes 3/4-byte truecolor surfaces. */
	converted = SDL_ConvertSurface(surface, SDL_PIXELFORMAT_RGBA32);
	SDL_DestroySurface(surface);
	return converted;
}

static int sdl_load_image(lua_State *L)
{
	const char *name = luaL_checkstring(L, 1);

	SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
	auxiliar_setclass(L, "sdl{surface}", -1);

	*s = te4_normalize_loaded_surface(IMG_Load_IO(PHYSFSRWOPS_openRead(name), true));
	if (!*s) return 0;

	lua_pushnumber(L, (*s)->w);
	lua_pushnumber(L, (*s)->h);

	return 3;
}

static int sdl_load_image_mem(lua_State *L)
{
	size_t len;
	const char *data = luaL_checklstring(L, 1, &len);

	SDL_Surface **s = (SDL_Surface**)lua_newuserdata(L, sizeof(SDL_Surface*));
	auxiliar_setclass(L, "sdl{surface}", -1);

	*s = te4_normalize_loaded_surface(IMG_Load_IO(SDL_IOFromConstMem(data, len), true));
	if (!*s) return 0;

	lua_pushnumber(L, (*s)->w);
	lua_pushnumber(L, (*s)->h);

	return 3;
}

static int sdl_find_empty_margins(lua_State *L) {
	SDL_Surface **ss = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	SDL_Surface *s = ss ? *ss : NULL;
	if (!s) return 0;
	float sc = te4_surface_get_scale(s);

	int x1 = s->w, x2 = 0, y1 = s->h, y2 = 0;

	for (int x = 0; x < s->w; x++) {
		for (int y = 0; y < s->h; y++) {
			Uint8 r = 0, g = 0, b = 0, a = 0;
			SDL_ReadSurfacePixel(s, x, y, &r, &g, &b, &a);
			if (a != 0) {
				if (x < x1) x1 = x;
				if (x > x2) x2 = x;
				if (y < y1) y1 = y;
				if (y > y2) y2 = y;
			}
		}
	}
	if (sc > 1.0f) {
		if (x1 > x2 || y1 > y2) {
			double lw = 0.0, lh = 0.0;
			te4_surface_get_logical_size(s, &lw, &lh, NULL);
			lua_pushnumber(L, lw);
			lua_pushnumber(L, 0);
			lua_pushnumber(L, lh);
			lua_pushnumber(L, 0);
		} else {
			int lx1 = (int)floor((double)x1 / (double)sc);
			int lx2 = (int)floor((double)x2 / (double)sc);
			int ly1 = (int)floor((double)y1 / (double)sc);
			int ly2 = (int)floor((double)y2 / (double)sc);
			if (lx2 < lx1) lx2 = lx1;
			if (ly2 < ly1) ly2 = ly1;
			lua_pushnumber(L, lx1);
			lua_pushnumber(L, lx2);
			lua_pushnumber(L, ly1);
			lua_pushnumber(L, ly2);
		}
	} else {
		lua_pushnumber(L, x1);
		lua_pushnumber(L, x2);
		lua_pushnumber(L, y1);
		lua_pushnumber(L, y2);
	}
	return 4;
}

static int sdl_free_surface(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (s && *s)
	{
		if ((*s)->flags & SDL_SURFACE_PREALLOCATED) free((*s)->pixels);
		SDL_DestroySurface(*s);
		*s = NULL;
	}
	lua_pushnumber(L, 1);
	return 1;
}

static int lua_display_char(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	const char *c = luaL_checkstring(L, 2);
	double dx = 0.0, dy = 0.0;
	int r = 0, g = 0, b = 0;
	const Sint64 cell = 16; /* matches DISPLAY_CHAR_SIZE in display_sdl.c */

	if (!s || !*s ||
		!te4_read_finite_double(L, 3, &dx) ||
		!te4_read_finite_double(L, 4, &dy) ||
		!te4_read_finite_int_range(L, 5, INT_MIN, INT_MAX, &r) ||
		!te4_read_finite_int_range(L, 6, INT_MIN, INT_MAX, &g) ||
		!te4_read_finite_int_range(L, 7, INT_MIN, INT_MAX, &b))
		return 0;
	{
		float sc = te4_surface_get_scale(*s);
		if (sc > 1.0f) {
			SDL_Rect rect;
			double rx = dx * (double)cell;
			double ry = dy * (double)cell;
			double rw = (double)(cell - 1);
			if (c[0] == '.') {
				rx += (double)(cell * 3 / 8);
				ry += (double)(cell * 3 / 8);
				rw = (double)(cell / 4);
			}
			if (!te4_scale_rect_to_int(rx, ry, rw, rw, (double)sc, true, &rect) ||
				rect.w <= 0 || rect.h <= 0)
				return 0;
			SDL_FillSurfaceRect(*s, &rect, SDL_MapSurfaceRGB(*s, (Uint8)r, (Uint8)g, (Uint8)b));
		} else {
			int x = 0, y = 0;
			Sint64 px, py;
			if (!te4_scale_coord_to_int(dx, 1.0, false, &x) ||
				!te4_scale_coord_to_int(dy, 1.0, false, &y))
				return 0;
			px = (Sint64)x * cell;
			py = (Sint64)y * cell;
			if (px < (Sint64)INT_MIN || px + cell > (Sint64)INT_MAX ||
				py < (Sint64)INT_MIN || py + cell > (Sint64)INT_MAX)
				return 0;
			display_put_char(*s, c[0], x, y, r, g, b);
		}
	}

	return 0;
}

static int sdl_surface_erase(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	int r = lua_tonumber(L, 2);
	int g = lua_tonumber(L, 3);
	int b = lua_tonumber(L, 4);
	int a = lua_isnumber(L, 5) ? lua_tonumber(L, 5) : 255;
	if (lua_isnumber(L, 6))
	{
		float sc = te4_surface_get_scale(*s);
		SDL_Rect rect;
		if (!te4_scale_rect_to_int(
				lua_tonumber(L, 6), lua_tonumber(L, 7),
				lua_tonumber(L, 8), lua_tonumber(L, 9),
				(double)sc, sc > 1.0f, &rect))
			return 0;
		SDL_FillSurfaceRect(*s, &rect, SDL_MapSurfaceRGBA(*s, (Uint8)r, (Uint8)g, (Uint8)b, (Uint8)a));
	}
	else
		SDL_FillSurfaceRect(*s, NULL, SDL_MapSurfaceRGBA(*s, (Uint8)r, (Uint8)g, (Uint8)b, (Uint8)a));
	return 0;
}

static int sdl_surface_get_size(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	double lw = 0.0, lh = 0.0;
	te4_surface_get_logical_size(*s, &lw, &lh, NULL);
	lua_pushnumber(L, lw);
	lua_pushnumber(L, lh);
	return 2;
}


static void draw_textured_quad_scaled(const void *userdata_identity,
	int x, int y, int tex_w, int tex_h, float draw_w, float draw_h, const float colors[4 * 4]) {
	bool has_native_gl = renderer_has_native_gl();
	// In case we can't support NPOT textures, the tex coords will be different
	// it might be more elegant to store the actual texture width/height somewhere.
	// it's possible to ask opengl for it but I have a suspicion that is slow.
	int realw=1;
	int realh=1;

	while (realw < tex_w) realw *= 2;
	while (realh < tex_h) realh *= 2;

	GLfloat texw = (GLfloat)tex_w/realw;
	GLfloat texh = (GLfloat)tex_h/realh;

	GLfloat texcoords[2*4] = {
		0, 0,
		0, texh,
		texw, texh,
		texw, 0,
	};

	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*4] = {
		(float)x, (float)y,
		(float)x, (float)y + draw_h,
		(float)x + draw_w, (float)y + draw_h,
		(float)x + draw_w, (float)y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (userdata_identity &&
		renderer_try_legacy_texture_quad(userdata_identity, vertices,
			texcoords, colors))
		return;
	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
}

static int sdl_surface_toscreen(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	bool has_native_gl = renderer_has_native_gl();
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (lua_isnumber(L, 4))
	{
		float r = luaL_checknumber(L, 4);
		float g = luaL_checknumber(L, 5);
		float b = luaL_checknumber(L, 6);
		float a = luaL_checknumber(L, 7);
		int i;
		for (i = 0; i < 4; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	GLuint t = 0;
	if (has_native_gl) {
		glGenTextures(1, &t);
		tfglBindTexture(GL_TEXTURE_2D, t);
		if (renderer_legacy_state())
			renderer_report_legacy_state_error("temporary Surface texture bind",
				te4_renderer_legacy_state_mark_texture_unit_legacy_only(
					renderer_legacy_state(), 0));

		make_texture_for_surface(*s, NULL, NULL, false);
		copy_surface_to_texture(*s);
		double lw = 0.0, lh = 0.0;
		te4_surface_get_logical_size(*s, &lw, &lh, NULL);
		draw_textured_quad_scaled(NULL, x, y, (*s)->w, (*s)->h, (float)lw, (float)lh, colors);

		glDeleteTextures(1, &t);
	} else {
		te4_renderer_context *context = renderer_current_context();
		renderer_mark_legacy_texture_unit(0, "temporary Surface texture bind");
		if (context && te4_renderer_context_is_frame_active(context) &&
			renderer_legacy_surface_mirror() &&
			renderer_legacy_texture_draw_bridge()) {
			int fw = 0, fh = 0;
			double lw = 0.0, lh = 0.0;
			make_texture_for_surface(*s, &fw, &fh, false);
			renderer_create_surface_texture(&t, *s, (uint32_t)fw, (uint32_t)fh,
				false, false);
			te4_surface_get_logical_size(*s, &lw, &lh, NULL);
			draw_textured_quad_scaled(&t, x, y, (*s)->w, (*s)->h, (float)lw, (float)lh, colors);
			renderer_release_surface_texture(&t);
		}
		renderer_invalidate_legacy_native_texture_unit(0);
	}
	if (renderer_legacy_state())
		renderer_report_legacy_state_error("temporary Surface texture unbind",
			te4_renderer_legacy_state_clear_texture_unit(
				renderer_legacy_state(), 0));

	return 0;
}

static int sdl_surface_toscreen_with_texture(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 2);
	int x = luaL_checknumber(L, 3);
	int y = luaL_checknumber(L, 4);
	bool has_native_gl = renderer_has_native_gl();
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (lua_isnumber(L, 5))
	{
		float r = luaL_checknumber(L, 5);
		float g = luaL_checknumber(L, 6);
		float b = luaL_checknumber(L, 7);
		float a = luaL_checknumber(L, 8);
		int i;
		for (i = 0; i < 4; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
	renderer_sync_legacy_texture_unit(t, 0, false);

	copy_surface_to_texture(*s);
	{
		double lw = 0.0, lh = 0.0;
		te4_surface_get_logical_size(*s, &lw, &lh, NULL);
		if (renderer_update_surface_texture(t, *s))
			draw_textured_quad_scaled(t, x, y, (*s)->w, (*s)->h, (float)lw, (float)lh, colors);
		else
			draw_textured_quad_scaled(NULL, x, y, (*s)->w, (*s)->h, (float)lw, (float)lh, colors);
	}

	return 0;
}

static int sdl_surface_update_texture(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 2);

	if (renderer_has_native_gl()) { tglBindTexture(GL_TEXTURE_2D, *t); }
	copy_surface_to_texture(*s);
	renderer_update_surface_texture(t, *s);

	return 0;
}

static int sdl_surface_to_texture(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	bool nearest = lua_toboolean(L, 2);
	bool norepeat = lua_toboolean(L, 3);
	bool has_native_gl = renderer_has_native_gl();

	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*t = 0;
	auxiliar_setclass(L, "gl{texture}", -1);

	if (has_native_gl) {
		glGenTextures(1, t);
		tfglBindTexture(GL_TEXTURE_2D, *t);
	}

	int fw, fh;
	make_texture_for_surface(*s, &fw, &fh, norepeat);
	if (has_native_gl && nearest) glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
	copy_surface_to_texture(*s);
	renderer_create_surface_texture(t, *s, (uint32_t)fw, (uint32_t)fh,
		nearest, norepeat);

	double lw = (double)(*s)->w, lh = (double)(*s)->h;
	float sc = 1.0f;
	te4_surface_get_logical_size(*s, &lw, &lh, &sc);
	lua_pushnumber(L, (sc > 1.0f) ? ((double)fw / (double)sc) : (double)fw);
	lua_pushnumber(L, (sc > 1.0f) ? ((double)fh / (double)sc) : (double)fh);
	lua_pushnumber(L, (double)fw / (*s)->w);
	lua_pushnumber(L, (double)fh / (*s)->h);
	lua_pushnumber(L, lw);
	lua_pushnumber(L, lh);

	return 7;
}

static int sdl_surface_merge(lua_State *L)
{
	SDL_Surface **dst = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	SDL_Surface **src = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 2);
	double x = luaL_checknumber(L, 3);
	double y = luaL_checknumber(L, 4);
	if (dst && *dst && src && *src)
	{
		float dst_sc = te4_surface_get_scale(*dst);
		float src_sc = te4_surface_get_scale(*src);
		if (dst_sc > 1.0f || src_sc > 1.0f) {
			double src_lw = 0.0, src_lh = 0.0;
			int px = 0, py = 0;
			te4_surface_get_logical_size(*src, &src_lw, &src_lh, NULL);
			if (!te4_scale_coord_to_int(x, (double)dst_sc, true, &px) ||
				!te4_scale_coord_to_int(y, (double)dst_sc, true, &py))
				return 0;
			if (fabsf(dst_sc - src_sc) <= 1e-3f) {
				sdlDrawImage(*dst, *src, px, py);
			} else {
				SDL_Rect dr;
				if (te4_scale_rect_to_int(x, y, src_lw, src_lh, (double)dst_sc, true, &dr) &&
					dr.w > 0 && dr.h > 0)
					SDL_BlitSurfaceScaled(*src, NULL, *dst, &dr, SDL_SCALEMODE_LINEAR);
			}
		} else {
			int px = 0, py = 0;
			if (!te4_scale_coord_to_int(x, 1.0, false, &px) ||
				!te4_scale_coord_to_int(y, 1.0, false, &py))
				return 0;
			sdlDrawImage(*dst, *src, px, py);
		}
	}
	return 0;
}

static int sdl_surface_alpha(lua_State *L)
{
	SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 1);
	if (!s || !*s) return 0;
	if (lua_isnumber(L, 2))
	{
		int a = luaL_checknumber(L, 2);
		SDL_SetAlpha(*s, /*SDL_SRCALPHA | */SDL_RLEACCEL, (a < 0) ? 0 : (a > 255) ? 255 : a);
	}
	else
	{
		SDL_SetAlpha(*s, 0, 0);
	}
	return 0;
}

static void sdl_texture_delete_native(unsigned int *t)
{
	if (!t || !*t) return;
	if (renderer_has_native_gl()) glDeleteTextures(1, t);
	*t = 0;
}

static int sdl_free_texture(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	renderer_release_surface_texture(t);
	sdl_texture_delete_native(t);
	lua_pushnumber(L, 1);
//	printf("freeing texture %d\n", *t);
	return 1;
}

static int sdl_texture_toscreen(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int w = luaL_checknumber(L, 4);
	int h = luaL_checknumber(L, 5);
	bool has_native_gl = renderer_has_native_gl();
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (lua_isnumber(L, 6))
	{
		float r = luaL_checknumber(L, 6);
		float g = luaL_checknumber(L, 7);
		float b = luaL_checknumber(L, 8);
		float a = luaL_checknumber(L, 9);
		int i;
		for (i = 0; i < 4; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
	renderer_sync_legacy_texture_unit(t, 0, false);

	GLfloat texcoords[2*4] = {
		0, 0,
		0, 1,
		1, 1,
		1, 0,
	};

	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*4] = {
		x, y,
		x, y + h,
		x + w, y + h,
		x + w, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (renderer_try_legacy_texture_quad(t, vertices, texcoords, colors))
		return 0;
	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
	return 0;
}

static int sdl_texture_toscreen_highlight_hex(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int w = luaL_checknumber(L, 4);
	int h = luaL_checknumber(L, 5);
	bool has_native_gl = renderer_has_native_gl();

	// A very slight gradient to give some definition to the texture
	GLfloat colors[4*8] = {
		0.9, 0.9, 0.9, 1,
		0.9, 0.9, 0.9, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		0.9, 0.9, 0.9, 1,
		0.8, 0.8, 0.8, 1,
		0.8, 0.8, 0.8, 1,
		0.9, 0.9, 0.9, 1,
	};
	if (lua_isnumber(L, 6))
	{
		float r = luaL_checknumber(L, 6);
		float g = luaL_checknumber(L, 7);
		float b = luaL_checknumber(L, 8);
		float a = luaL_checknumber(L, 9);
		int i;
		for (i = 0; i < 8; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
	renderer_sync_legacy_texture_unit(t, 0, false);

	GLfloat texcoords[2*8] = {
		0, 0,
		0, 1,
		1, 1,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
		1, 0,
	};

	float f = x - w/6.0;
	float v = 4.0*w/3.0;
	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*8] = {
		x + 0.5*v,  y + 0.5*h,
		f + 0.25*v, y,
		f,          y + 0.5*h,
		f + 0.25*v, y + h,
		f + 0.75*v, y + h,
		f + v,      y + 0.5*h,
		f + 0.75*v, y,
		f + 0.25*v, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (renderer_try_legacy_texture_fan(t, vertices, texcoords, colors, 8u))
		return 0;
	if (has_native_gl) { glDrawArrays(GL_TRIANGLE_FAN, 0, 8); }
	return 0;
}

static int sdl_texture_toscreen_full(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	int x = 0, y = 0, w = 0, h = 0;
	double rw = 0.0, rh = 0.0;
	double u_raw, v_raw;
	if (!te4_read_finite_int_range(L, 2, INT_MIN, INT_MAX, &x) ||
		!te4_read_finite_int_range(L, 3, INT_MIN, INT_MAX, &y) ||
		!te4_read_finite_int_range(L, 4, INT_MIN, INT_MAX, &w) ||
		!te4_read_finite_int_range(L, 5, INT_MIN, INT_MAX, &h) ||
		!te4_read_finite_double(L, 6, &rw) ||
		!te4_read_finite_double(L, 7, &rh))
		return 0;
	if ((Sint64)x + (Sint64)w < (Sint64)INT_MIN || (Sint64)x + (Sint64)w > (Sint64)INT_MAX ||
		(Sint64)y + (Sint64)h < (Sint64)INT_MIN || (Sint64)y + (Sint64)h > (Sint64)INT_MAX)
		return 0;
	u_raw = (rw > 0.0) ? ((double)w / rw) : 1.0;
	v_raw = (rh > 0.0) ? ((double)h / rh) : 1.0;
	if (!isfinite(u_raw) || !isfinite(v_raw) ||
		fabs(u_raw) > (double)FLT_MAX || fabs(v_raw) > (double)FLT_MAX)
		return 0;
	bool has_native_gl = renderer_has_native_gl();
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (lua_isnumber(L, 8))
	{
		float r = luaL_checknumber(L, 8);
		float g = luaL_checknumber(L, 9);
		float b = luaL_checknumber(L, 10);
		float a = luaL_checknumber(L, 11);
		int i;
		for (i = 0; i < 4; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
	renderer_sync_legacy_texture_unit(t, 0, false);
	GLfloat texw = (GLfloat)u_raw;
	GLfloat texh = (GLfloat)v_raw;

	GLfloat texcoords[2*4] = {
		0, 0,
		0, texh,
		texw, texh,
		texw, 0,
	};

	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*4] = {
		x, y,
		x, y + h,
		x + w, y + h,
		x + w, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (renderer_try_legacy_texture_quad(t, vertices, texcoords, colors))
		return 0;
	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
	return 0;
}

static int sdl_texture_toscreen_precise(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);
	int w = luaL_checknumber(L, 4);
	int h = luaL_checknumber(L, 5);
	GLfloat x1 = luaL_checknumber(L, 6);
	GLfloat x2 = luaL_checknumber(L, 7);
	GLfloat y1 = luaL_checknumber(L, 8);
	GLfloat y2 = luaL_checknumber(L, 9);
	bool has_native_gl = renderer_has_native_gl();
	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (lua_isnumber(L, 10))
	{
		float r = luaL_checknumber(L, 10);
		float g = luaL_checknumber(L, 11);
		float b = luaL_checknumber(L, 12);
		float a = luaL_checknumber(L, 13);
		int i;
		for (i = 0; i < 4; i++) {
			colors[(4*i)+0] = r;
			colors[(4*i)+1] = g;
			colors[(4*i)+2] = b;
			colors[(4*i)+3] = a;
		}
	}
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, *t); }
	renderer_sync_legacy_texture_unit(t, 0, false);

	GLfloat texcoords[2*4] = {
		x1, y1,
		x1, y2,
		x2, y2,
		x2, y1,
	};

	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*4] = {
		x, y,
		x, y + h,
		x + w, y + h,
		x + w, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (renderer_try_legacy_texture_quad(t, vertices, texcoords, colors))
		return 0;
	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
	return 0;
}

static int gl_scale(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_status status;

	if (lua_isnumber(L, 1))
	{
		float x = lua_tonumber(L, 1);
		float y = lua_tonumber(L, 2);
		float z = lua_tonumber(L, 3);
		if (renderer_has_native_gl()) {
			glPushMatrix();
			glScalef(x, y, z);
		}
		if (state) {
			status = te4_renderer_legacy_state_push_matrix(state);
			renderer_report_legacy_state_error("legacy matrix push",
				status);
			if (status == TE4_RENDERER_OK) {
				status = te4_renderer_legacy_state_scale(state,
					x, y, z);
				renderer_report_legacy_state_error(
					"legacy matrix scale", status);
			}
		}
	}
	else {
		if (renderer_has_native_gl()) glPopMatrix();
		if (state) {
			status = te4_renderer_legacy_state_pop_matrix(state);
			renderer_report_legacy_state_error("legacy matrix pop",
				status);
		}
	}
	return 0;
}

static int gl_translate(lua_State *L)
{
	float x = lua_tonumber(L, 1);
	float y = lua_tonumber(L, 2);
	float z = lua_tonumber(L, 3);
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	if (renderer_has_native_gl()) glTranslatef(x, y, z);
	if (state)
		renderer_report_legacy_state_error("legacy matrix translate",
			te4_renderer_legacy_state_translate(state, x, y, z));
	return 0;
}

static int gl_rotate(lua_State *L)
{
	float degrees = lua_tonumber(L, 1);
	float x = lua_tonumber(L, 2);
	float y = lua_tonumber(L, 3);
	float z = lua_tonumber(L, 4);
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	if (renderer_has_native_gl()) glRotatef(degrees, x, y, z);
	if (state)
		renderer_report_legacy_state_error("legacy matrix rotate",
			te4_renderer_legacy_state_rotate(state, degrees, x, y, z));
	return 0;
}

static int gl_push(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	(void)L;
	if (renderer_has_native_gl()) glPushMatrix();
	if (state)
		renderer_report_legacy_state_error("legacy matrix push",
			te4_renderer_legacy_state_push_matrix(state));
	return 0;
}

static int gl_pop(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	(void)L;
	if (renderer_has_native_gl()) glPopMatrix();
	if (state)
		renderer_report_legacy_state_error("legacy matrix pop",
			te4_renderer_legacy_state_pop_matrix(state));
	return 0;
}

static int gl_identity(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	(void)L;
	if (renderer_has_native_gl()) glLoadIdentity();
	if (state)
		renderer_report_legacy_state_error("legacy matrix identity",
			te4_renderer_legacy_state_load_identity(state));
	return 0;
}

static int gl_matrix(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_status status;
	bool push = lua_toboolean(L, 1);

	if (renderer_has_native_gl()) {
		if (push) glPushMatrix();
		else glPopMatrix();
	}
	if (state) {
		status = push ? te4_renderer_legacy_state_push_matrix(state) :
			te4_renderer_legacy_state_pop_matrix(state);
		renderer_report_legacy_state_error(push ?
			"legacy matrix push" : "legacy matrix pop", status);
	}
	return 0;
}

static int gl_depth_test(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	bool enabled = lua_toboolean(L, 1);

	if (renderer_has_native_gl()) {
		if (enabled) glEnable(GL_DEPTH_TEST);
		else glDisable(GL_DEPTH_TEST);
	}
	if (state)
		renderer_report_legacy_state_error("legacy depth-test state",
			te4_renderer_legacy_state_set_depth_test(state,
				enabled ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE));
	return 0;
}

static int gl_scissor(lua_State *L)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	bool enabled = lua_toboolean(L, 1);
	bool prev_enabled = false;
	double prev_x = 0.0, prev_y = 0.0, prev_w = 0.0, prev_h = 0.0;

	if (state) {
		te4_renderer_legacy_state_snapshot prev_snap;
		if (te4_renderer_legacy_state_snapshot_current(state, &prev_snap) ==
				TE4_RENDERER_OK &&
			prev_snap.scissor.enabled) {
			prev_enabled = true;
			prev_x = (double)prev_snap.scissor.x;
			prev_y = (double)prev_snap.scissor.y;
			prev_w = (double)prev_snap.scissor.width;
			prev_h = (double)prev_snap.scissor.height;
		}
	}

	if (enabled) {
		double lx = luaL_checknumber(L, 2);
		double ly = luaL_checknumber(L, 3);
		double lw = luaL_checknumber(L, 4);
		double lh = luaL_checknumber(L, 5);
		bool finite_inputs = isfinite(lx) && isfinite(ly) &&
			isfinite(lw) && isfinite(lh);
		if (renderer_has_native_gl()) {
			uint32_t target_px_w = (screen_width > 0) ? (uint32_t)screen_width : 1u;
			uint32_t target_px_h = (screen_height > 0) ? (uint32_t)screen_height : 1u;
			float coord_w = (screen_width > 0 && isfinite(screen_zoom) && screen_zoom > 0.0f) ?
				((float)screen_width / screen_zoom) : (float)target_px_w;
			float coord_h = (screen_height > 0 && isfinite(screen_zoom) && screen_zoom > 0.0f) ?
				((float)screen_height / screen_zoom) : (float)target_px_h;
			te4_renderer_legacy_state_snapshot snap;
			uint32_t clamped_px_w;
			uint32_t clamped_px_h;
			te4_renderer_rect_2d px_rect = {0, 0, 0, 0};
			int sc_x = 0, sc_y = 0, sc_w = 0, sc_h = 0;

			glEnable(GL_SCISSOR_TEST);
			if (state && te4_renderer_legacy_state_snapshot_current(state, &snap) ==
					TE4_RENDERER_OK &&
				snap.target.status != TE4_RENDERER_LEGACY_TARGET_UNSET &&
				snap.target.pixel_extent.width > 0 &&
				snap.target.pixel_extent.height > 0 &&
				isfinite(snap.target.coordinate_width) && snap.target.coordinate_width > 0.0f &&
				isfinite(snap.target.coordinate_height) && snap.target.coordinate_height > 0.0f) {
				target_px_w = snap.target.pixel_extent.width;
				target_px_h = snap.target.pixel_extent.height;
				coord_w = snap.target.coordinate_width;
				coord_h = snap.target.coordinate_height;
			} else if (renderer_current_context()) {
				uint32_t snap_w = 0, snap_h = 0;
				if (te4_renderer_context_window_target_extent(renderer_current_context(),
						&snap_w, &snap_h, NULL) == TE4_RENDERER_OK &&
					snap_w > 0 && snap_h > 0) {
					target_px_w = snap_w;
					target_px_h = snap_h;
				}
			}
			clamped_px_w = (target_px_w > (uint32_t)INT_MAX) ?
				(uint32_t)INT_MAX : target_px_w;
			clamped_px_h = (target_px_h > (uint32_t)INT_MAX) ?
				(uint32_t)INT_MAX : target_px_h;
			if (finite_inputs && lw > 0.0 && lh > 0.0 &&
				te4_renderer_legacy_scissor_resolve_pixels(lx, ly, lw, lh,
					clamped_px_w, clamped_px_h, coord_w, coord_h, &px_rect) &&
				px_rect.width > 0u && px_rect.height > 0u) {
				sc_x = (int)px_rect.x;
				sc_w = (int)px_rect.width;
				sc_h = (int)px_rect.height;
				sc_y = (int)(clamped_px_h - (px_rect.y + px_rect.height));
			}
			glScissor(sc_x, sc_y, sc_w, sc_h);
		}
		if (state) {
			bool valid_state = finite_inputs && lw > 0.0 && lh > 0.0;
			renderer_report_legacy_state_error("legacy scissor state",
				te4_renderer_legacy_state_set_scissor_precise(state,
					TE4_RENDERER_TRUE, valid_state ? lx : 0.0,
					valid_state ? ly : 0.0, valid_state ? lw : 0.0,
					valid_state ? lh : 0.0));
		}
	} else {
		if (renderer_has_native_gl()) glDisable(GL_SCISSOR_TEST);
		if (state)
			renderer_report_legacy_state_error("legacy scissor state",
				te4_renderer_legacy_state_set_scissor(state,
					TE4_RENDERER_FALSE, 0.0f, 0.0f, 0.0f,
					0.0f));
	}
	lua_pushboolean(L, prev_enabled ? 1 : 0);
	lua_pushnumber(L, prev_x);
	lua_pushnumber(L, prev_y);
	lua_pushnumber(L, prev_w);
	lua_pushnumber(L, prev_h);
	return 5;
}

static int gl_color(lua_State *L)
{
	float red = luaL_checknumber(L, 1);
	float green = luaL_checknumber(L, 2);
	float blue = luaL_checknumber(L, 3);
	float alpha = luaL_checknumber(L, 4);
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();

	if (renderer_has_native_gl()) tglColor4f(red, green, blue, alpha);
	if (state)
		renderer_report_legacy_state_error("legacy vertex color",
			te4_renderer_legacy_state_set_color(state, red, green, blue,
				alpha));
	return 0;
}

static void renderer_select_legacy_texture_unit0(void)
{
	if (!renderer_has_native_gl()) return;
	tglActiveTexture(GL_TEXTURE0);
}

static int sdl_texture_bind(lua_State *L)
{
	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	int i = luaL_checknumber(L, 2);
	bool is3d = lua_toboolean(L, 3);
	bool has_native_gl = renderer_has_native_gl();
	uint32_t logical_unit = i > 0 ? (uint32_t)i : 0u;

	if (i > 0)
	{
		if (multitexture_active && shaders_active)
		{
			if (has_native_gl) {
				tglActiveTexture(GL_TEXTURE0+i);
				renderer_legacy_exact_texture_bind_unit = logical_unit;
				tfglBindTexture(is3d ? GL_TEXTURE_3D : GL_TEXTURE_2D, *t);
				renderer_legacy_exact_texture_bind_unit = UINT32_MAX;
			}
			renderer_sync_legacy_texture_allocation_unit(t, logical_unit,
				is3d);
			renderer_select_legacy_texture_unit0();
		}
	}
	else
	{
		/* Unit zero is the source accepted by keep-current compatibility
		 * draws. Select it explicitly and force the historical bind so the
		 * resolved snapshot and native fallback cannot diverge through the
		 * legacy cache. */
		renderer_select_legacy_texture_unit0();
		if (has_native_gl) {
			renderer_legacy_exact_texture_bind_unit = logical_unit;
			tfglBindTexture(is3d ? GL_TEXTURE_3D : GL_TEXTURE_2D, *t);
			renderer_legacy_exact_texture_bind_unit = UINT32_MAX;
		}
		renderer_sync_legacy_texture_allocation_unit(t, logical_unit, is3d);
	}

	return 0;
}

static bool sdl_check_gl_errors(const char* GLcall, const char* file, const int line)
{
	GLenum errCode;
	bool ok = true;
	int guard = 0;

	if (!renderer_has_native_gl()) return true;
	while (guard++ < 64 && (errCode = glGetError()) != GL_NO_ERROR)
	{
		ok = false;
		if (GLcall)
		{
			printf("OPENGL ERROR #%i: (%s) in file %s on line %i\n", errCode, gluErrorString(errCode), file, line);
			printf("OPENGL Call: %s\n", GLcall);
		}
	}
	return ok;
}

static bool _CheckGL_Error(const char* GLcall, const char* file, const int line)
{
	return sdl_check_gl_errors(GLcall, file, line);
}

//#define _DEBUG
#ifdef _DEBUG
#define CHECKGL( GLcall )                               		\
    GLcall;                                             		\
    if(!_CheckGL_Error( #GLcall, __FILE__, __LINE__))     		\
    exit(-1);
#else
#define CHECKGL( GLcall)        \
    GLcall;
#endif

typedef enum renderer_outline_result {
	RENDERER_OUTLINE_FALLBACK = 0,
	RENDERER_OUTLINE_SUBMITTED,
	RENDERER_OUTLINE_FAILED
} renderer_outline_result;

static float renderer_clamp_unit_color(double value)
{
	if (!isfinite(value) || value < 0.0) return 0.0f;
	if (value > 1.0) return 1.0f;
	return (float)value;
}

static renderer_outline_result renderer_try_texture_outline(
	const void *source_identity,
	float offset_x,
	float offset_y,
	int w,
	int h,
	float r,
	float g,
	float b,
	float a,
	uint8_t **out_pixels,
	te4_renderer_handle *out_texture)
{
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_surface_view view;
	te4_renderer_texture_binding binding;
	te4_renderer_error error;
	te4_renderer_status status;
	size_t row_pitch;
	size_t byte_count;
	uint8_t *pixels;

	if (out_pixels) *out_pixels = NULL;
	if (out_texture) *out_texture = te4_renderer_null_handle();
	if (!source_identity || !out_pixels || !out_texture ||
		!context || !mirror || !state || w <= 0 || h <= 0 ||
		(size_t)w > SIZE_MAX / 4u ||
		!isfinite(offset_x + (float)w) || !isfinite(offset_y + (float)h))
		return RENDERER_OUTLINE_FALLBACK;
	if (fbo_scope && te4_renderer_legacy_fbo_scope_depth(fbo_scope) != 0)
		return RENDERER_OUTLINE_FALLBACK;
	if (te4_renderer_legacy_state_snapshot_current(state, &snapshot) !=
			TE4_RENDERER_OK ||
		snapshot.blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot.depth_test ||
		snapshot.scissor.enabled ||
		snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT)
		return RENDERER_OUTLINE_FALLBACK;
	if (!te4_renderer_legacy_surface_mirror_lookup(mirror, source_identity,
			&view) ||
		view.dimension != TE4_RENDERER_TEXTURE_2D)
		return RENDERER_OUTLINE_FALLBACK;

	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = 0u;
	binding.view = view.view;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.view.uv_bias[0] = 0.0f;
	binding.view.uv_bias[1] = 0.0f;
	binding.sampler = view.sampler;
	if (!te4_renderer_texture_binding_validate(&binding))
		return RENDERER_OUTLINE_FALLBACK;

	row_pitch = (size_t)w * 4u;
	if ((size_t)h > SIZE_MAX / row_pitch)
		return RENDERER_OUTLINE_FALLBACK;
	byte_count = row_pitch * (size_t)h;
	pixels = NULL;
	if (renderer_has_native_gl()) {
		pixels = (uint8_t *)malloc(byte_count);
		if (!pixels) {
			fprintf(stderr,
				"[RENDERER] Texture:makeOutline failed: unable to allocate RGBA8 readback buffer\n");
			return RENDERER_OUTLINE_FAILED;
		}
	}

	memset(&error, 0, sizeof(error));
	status = te4_renderer_legacy_texture_outline_to_rgba(context, (uint32_t)w,
		(uint32_t)h, &binding, offset_x, offset_y, r, g, b, a, pixels,
		row_pitch, byte_count, out_texture, &error);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] Texture:makeOutline failed (%s): %s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic");
		free(pixels);
		return RENDERER_OUTLINE_FAILED;
	}
	*out_pixels = pixels;
	return RENDERER_OUTLINE_SUBMITTED;
}

static void renderer_discard_outline_output(uint8_t **pixels,
	te4_renderer_handle *texture)
{
	if (texture && !te4_renderer_handle_is_null(*texture)) {
		te4_renderer_error ignored_error;
		te4_renderer_context *context = renderer_current_context();
		if (context)
			(void)te4_renderer_context_destroy_texture(context,
				*texture, &ignored_error);
		*texture = te4_renderer_null_handle();
	}
	if (pixels) {
		free(*pixels);
		*pixels = NULL;
	}
}

static int sdl_texture_outline(lua_State *L)
{
	if (!fbo_active) return 0;

	GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 1);
	double raw_x = luaL_checknumber(L, 2);
	double raw_y = luaL_checknumber(L, 3);
	double raw_w = luaL_checknumber(L, 4);
	double raw_h = luaL_checknumber(L, 5);
	double raw_r = luaL_checknumber(L, 6);
	double raw_g = luaL_checknumber(L, 7);
	double raw_b = luaL_checknumber(L, 8);
	double raw_a = luaL_checknumber(L, 9);
	int w, h, i;
	float x, y, r, g, b, a;
	bool bind_ok, upload_ok;
	uint8_t *renderer_pixels = NULL;
	te4_renderer_handle renderer_texture = te4_renderer_null_handle();
	renderer_outline_result renderer_result;

	if (!isfinite(raw_w) || !isfinite(raw_h) ||
		raw_w <= 0.0 || raw_h <= 0.0 ||
		raw_w > (double)INT_MAX || raw_h > (double)INT_MAX)
		return 0;
	w = (int)raw_w;
	h = (int)raw_h;
	if (w <= 0 || h <= 0 ||
		(max_texture_size > 0 &&
			(w > max_texture_size || h > max_texture_size)) ||
		(size_t)w > SIZE_MAX / 4u ||
		(size_t)h > SIZE_MAX / ((size_t)w * 4u))
		return 0;
	if (!isfinite(raw_x) || !isfinite(raw_y) ||
		fabs(raw_x) > (double)FLT_MAX || fabs(raw_y) > (double)FLT_MAX)
		return 0;
	x = (float)raw_x;
	y = (float)raw_y;
	r = renderer_clamp_unit_color(raw_r);
	g = renderer_clamp_unit_color(raw_g);
	b = renderer_clamp_unit_color(raw_b);
	a = renderer_clamp_unit_color(raw_a);

	renderer_result = renderer_try_texture_outline(t, x, y, w, h, r, g, b, a,
		&renderer_pixels, &renderer_texture);
	if (renderer_result == RENDERER_OUTLINE_FAILED) return 0;

	bool has_native_gl = renderer_has_native_gl();
	if (!has_native_gl && renderer_result != RENDERER_OUTLINE_SUBMITTED) {
		renderer_discard_outline_output(&renderer_pixels, &renderer_texture);
		return 0;
	}

	// Now setup a texture to render to
	GLuint *img = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*img = 0;
	auxiliar_setclass(L, "gl{texture}", -1);
	if (has_native_gl) {
		(void)sdl_check_gl_errors(NULL, NULL, 0);
		glGenTextures(1, img);
		if (!*img) {
			(void)sdl_check_gl_errors(NULL, NULL, 0);
			renderer_discard_outline_output(&renderer_pixels, &renderer_texture);
			return 0;
		}
		renderer_select_legacy_texture_unit0();
		tfglBindTexture(GL_TEXTURE_2D, *img);
		bind_ok = sdl_check_gl_errors("sdl_texture_outline texture bind",
			__FILE__, __LINE__);
		if (bind_ok) {
			glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8,  w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, renderer_pixels);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		}
		upload_ok = bind_ok && sdl_check_gl_errors(
			"sdl_texture_outline texture upload", __FILE__, __LINE__);

		/* Preserve the historical native unit-0 binding side effect in both paths. */
		tglBindTexture(GL_TEXTURE_2D, *t);
		renderer_sync_legacy_texture_allocation_unit(t, 0u, false);

		if (!upload_ok) {
			sdl_texture_delete_native(img);
			renderer_discard_outline_output(&renderer_pixels, &renderer_texture);
			return 0;
		}
	} else {
		renderer_sync_legacy_texture_allocation_unit(t, 0u, false);
	}

	if (renderer_result == RENDERER_OUTLINE_SUBMITTED) {
		te4_renderer_sampler_key sampler;
		te4_renderer_error error;
		te4_renderer_status adopt_status;
		te4_renderer_legacy_surface_mirror *mirror =
			renderer_legacy_surface_mirror();

		memset(&sampler, 0, sizeof(sampler));
		sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
		sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
		sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
		sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
		sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
		memset(&error, 0, sizeof(error));
		adopt_status = te4_renderer_legacy_surface_mirror_adopt_texture(mirror,
			img, renderer_texture, (uint32_t)w, (uint32_t)h, &sampler, &error);
		if (adopt_status == TE4_RENDERER_OK) {
			renderer_texture = te4_renderer_null_handle();
		} else {
			fprintf(stderr,
				"[RENDERER] Texture:makeOutline companion adoption failed (%s): "
				"%s%s\n",
				te4_renderer_status_name(adopt_status),
				error.message[0] ? error.message : "no diagnostic",
				has_native_gl ? "; legacy OpenGL fallback remains available" : "");
		}
		renderer_discard_outline_output(&renderer_pixels, &renderer_texture);
		if (!has_native_gl && adopt_status != TE4_RENDERER_OK) {
			lua_pop(L, 1);
			return 0;
		}
		return 1;
	}

	// Setup our FBO
	// WARNING: this is a static, only one FBO is ever made, and never deleted, for some reasons
	// deleting it makes the game crash when doing a chain lightning spell under luajit1 ... (yeah I know .. weird)
	static GLuint fbo = 0;
	static uint64_t fbo_context_gen = 0;
	uint64_t context_gen = renderer_native_gl_context_generation();
	bool fallback_ok = false;
	if (!fbo || (context_gen != 0 && fbo_context_gen != context_gen)) {
		fbo = 0;
		glGenFramebuffersEXT(1, &fbo);
		fbo_context_gen = fbo ? context_gen : 0;
	}
	if (!fbo) {
		sdl_texture_delete_native(img);
		return 0;
	}
	glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo);
	glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, *img, 0);

	GLenum status = glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT);
	if (status == GL_FRAMEBUFFER_COMPLETE_EXT) {
		// Set the viewport and save the old one
		glPushAttrib(GL_VIEWPORT_BIT);

		glViewport(0, 0, w, h);
		glMatrixMode(GL_PROJECTION);
		glPushMatrix();
		glLoadIdentity();
		glOrtho(0, w, 0, h, -101, 101);
		glMatrixMode( GL_MODELVIEW );

		/* Reset The View */
		glLoadIdentity( );

		tglClearColor( 0.0f, 0.0f, 0.0f, 0.0f );
		glClear(GL_COLOR_BUFFER_BIT);
		glLoadIdentity();

		/* Render to buffer: shadow */
		float texcoords[2*4] = {
			0, 0,
			1, 0,
			1, 1,
			0, 1,
		};
		float vertices[2*4] = {
			x,   y,
			w+x, y,
			w+x, h+y,
			x,   h+y,
		};
		float colors[4*4] = {
			r, g, b, a,
			r, g, b, a,
			r, g, b, a,
			r, g, b, a,
		};
		glColorPointer(4, GL_FLOAT, 0, colors);
		glVertexPointer(2, GL_FLOAT, 0, vertices);
		glTexCoordPointer(2, GL_FLOAT, 0, texcoords);

		glDrawArrays(GL_QUADS, 0, 4);

		/* Render to buffer: original */
		for (i = 0; i < 4*4; i++) colors[i] = 1;
		vertices[0] = 0; vertices[1] = 0;
		vertices[2] = w; vertices[3] = 0;
		vertices[4] = w; vertices[5] = h;
		vertices[6] = 0; vertices[7] = h;
		glDrawArrays(GL_QUADS, 0, 4);

		fallback_ok = true;
	}

	// Unbind texture from FBO and then unbind FBO (shared for complete and incomplete paths)
	glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0_EXT, GL_TEXTURE_2D, 0, 0);
	glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, gl_c_fbo);
	if (!fallback_ok) {
		sdl_texture_delete_native(img);
		return 0;
	}

	// Restore viewport
	glPopAttrib();

	// Cleanup
	// No, dot not it's a static, see upwards
//	CHECKGL(glDeleteFramebuffersEXT(1, &fbo));

	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode( GL_MODELVIEW );

	tglClearColor( 0.0f, 0.0f, 0.0f, 1.0f );

	return 1;
}

static int sdl_set_window_title(lua_State *L)
{
	const char *title = luaL_checkstring(L, 1);
	SDL_SetWindowTitle(window, title);
	return 0;
}

static int sdl_set_window_size(lua_State *L)
{
	int w = luaL_checknumber(L, 1);
	int h = luaL_checknumber(L, 2);
	bool fullscreen = lua_toboolean(L, 3);
	bool borderless = lua_toboolean(L, 4);
	float zoom = luaL_checknumber(L, 5);

	printf("Setting resolution to %dx%d (%s, %s)\n", w, h, fullscreen ? "fullscreen" : "windowed", borderless ? "borderless" : "with borders");
	do_resize(w, h, fullscreen, borderless, zoom);

	lua_pushboolean(L, TRUE);
	return 1;
}

static int sdl_set_window_size_restart_check(lua_State *L)
{
	int w = luaL_checknumber(L, 1);
	int h = luaL_checknumber(L, 2);
	bool fullscreen = lua_toboolean(L, 3);
	bool borderless = lua_toboolean(L, 4);

	lua_pushboolean(L, resizeNeedsNewWindow(w, h, fullscreen, borderless));
	return 1;
}

static int sdl_set_window_pos(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);

	do_move(x, y);

	lua_pushboolean(L, TRUE);
	return 1;
}

static int sdl_redraw_screen(lua_State *L)
{
	redraw_now(redraw_type_normal);
	return 0;
}

static int sdl_redraw_screen_for_screenshot(lua_State *L)
{
	bool for_savefile = lua_toboolean(L, 1);
	if (for_savefile)
		redraw_now(redraw_type_savefile_screenshot);
	else
		redraw_now(redraw_type_user_screenshot);
	return 0;
}

static int redrawing_for_savefile_screenshot(lua_State *L)
{
	lua_pushboolean(L, (get_current_redraw_type() == redraw_type_savefile_screenshot));
	return 1;
}

int mouse_cursor_s_ref = LUA_NOREF;
int mouse_cursor_down_s_ref = LUA_NOREF;
SDL_Surface *mouse_cursor_s = NULL;
SDL_Surface *mouse_cursor_down_s = NULL;
SDL_Cursor *mouse_cursor = NULL;
SDL_Cursor *mouse_cursor_down = NULL;
extern int mouse_cursor_ox, mouse_cursor_oy;
static int sdl_set_mouse_cursor(lua_State *L)
{
	mouse_cursor_ox = luaL_checknumber(L, 1);
	mouse_cursor_oy = luaL_checknumber(L, 2);

	/* Down */
	if (mouse_cursor_down_s_ref != LUA_NOREF)
	{
		luaL_unref(L, LUA_REGISTRYINDEX, mouse_cursor_down_s_ref);
		mouse_cursor_down_s_ref = LUA_NOREF;
	}

	if (!lua_isnil(L, 4))
	{
		SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 4);
		if (s && *s) {
			mouse_cursor_down_s = *s;
			mouse_cursor_down_s_ref = luaL_ref(L, LUA_REGISTRYINDEX);

			if (mouse_cursor_down) { SDL_DestroyCursor(mouse_cursor_down); mouse_cursor_down = NULL; }
			mouse_cursor_down = SDL_CreateColorCursor(mouse_cursor_down_s, -mouse_cursor_ox, -mouse_cursor_oy);
			if (mouse_cursor_down) SDL_SetCursor(mouse_cursor_down);
		}
	}

	/* Default */
	if (mouse_cursor_s_ref != LUA_NOREF)
	{
		luaL_unref(L, LUA_REGISTRYINDEX, mouse_cursor_s_ref);
		mouse_cursor_s_ref = LUA_NOREF;
	}

	if (!lua_isnil(L, 3))
	{
		SDL_Surface **s = (SDL_Surface**)auxiliar_checkclass(L, "sdl{surface}", 3);
		if (s && *s) {
			mouse_cursor_s = *s;
			mouse_cursor_s_ref = luaL_ref(L, LUA_REGISTRYINDEX);

			if (mouse_cursor) { SDL_DestroyCursor(mouse_cursor); mouse_cursor = NULL; }
			mouse_cursor = SDL_CreateColorCursor(mouse_cursor_s, -mouse_cursor_ox, -mouse_cursor_oy);
			if (mouse_cursor) SDL_SetCursor(mouse_cursor);
		}
	}
	return 0;
}

extern int mouse_drag_tex, mouse_drag_tex_ref;
extern int mouse_drag_w, mouse_drag_h;
static int sdl_set_mouse_cursor_drag(lua_State *L)
{
	int new_width = luaL_checknumber(L, 2);
	int new_height = luaL_checknumber(L, 3);
	const void *new_texture = NULL;

	/* Validate the complete replacement before releasing the current owner. */
	if (!lua_isnil(L, 1))
		new_texture = auxiliar_checkclass(L, "gl{texture}", 1);

	/* Default */
	if (mouse_drag_tex_ref != LUA_NOREF)
	{
		luaL_unref(L, LUA_REGISTRYINDEX, mouse_drag_tex_ref);
		mouse_drag_tex_ref = LUA_NOREF;
	}
	mouse_drag_w = new_width;
	mouse_drag_h = new_height;

	if (!new_texture)
	{
		mouse_drag_tex = 0;
	}
	else
	{
		memcpy(&mouse_drag_tex, new_texture, sizeof(mouse_drag_tex));
		/* luaL_ref() consumes the stack top, not an arbitrary argument.
		 * Retain the Texture userdata itself rather than accidentally
		 * retaining the height argument at stack slot 3. */
		lua_pushvalue(L, 1);
		mouse_drag_tex_ref = luaL_ref(L, LUA_REGISTRYINDEX);
	}
	return 0;
}


/**************************************************************
 * Quadratic Objects
 **************************************************************/
static int gl_new_quadratic(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)lua_newuserdata(L, sizeof(GLUquadricObj*));
	auxiliar_setclass(L, "gl{quadratic}", -1);

	*quadratic = NULL;
	if (renderer_has_native_gl()) {
		*quadratic = gluNewQuadric();
		if (*quadratic != NULL) {
			gluQuadricNormals(*quadratic, GLU_SMOOTH);
			gluQuadricTexture(*quadratic, GL_TRUE);
		}
	}

	return 1;
}

static int gl_free_quadratic(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)auxiliar_checkclass(L, "gl{quadratic}", 1);

	if (renderer_has_native_gl() && *quadratic != NULL) {
		gluDeleteQuadric(*quadratic);
	}
	*quadratic = NULL;

	lua_pushnumber(L, 1);
	return 1;
}

static te4_renderer_legacy_draw_result renderer_try_legacy_quadratic_sphere(float radius)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_sphere_mesh mesh;
	te4_renderer_legacy_draw_result result;
	te4_renderer_error error;
	te4_renderer_status status;

	te4_renderer_legacy_fbo_scope_resolver *scope =
		renderer_legacy_fbo_scope_resolver();
	if (!bridge || (renderer_legacy_has_active_fbo(scope) &&
			!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(scope)))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	memset(&mesh, 0, sizeof(mesh));
	status = te4_renderer_legacy_sphere_mesh_build(radius, 64u, 64u,
		&mesh, &error);
	if (status != TE4_RENDERER_OK) {
		/* Invalid legacy input and pre-command allocation pressure retain the
		 * unchanged GLU path. No Renderer resource or command exists yet. */
		te4_renderer_legacy_sphere_mesh_destroy(&mesh);
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}
	result = te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(
		bridge, &mesh, &error);
	te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	if (result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		renderer_report_surface_texture_error(
			"legacy sphere DrawCommand", TE4_RENDERER_BACKEND_FAILURE, &error);
		renderer_mark_legacy_fbo_scope_unsupported(
			"legacy sphere Renderer submission failed");
		exit_engine = TRUE;
		/* A possibly appended command must never be duplicated through GLU. */
	}
	return result;
}

static int gl_quadratic_sphere(lua_State *L)
{
	GLUquadricObj **quadratic = (GLUquadricObj**)auxiliar_checkclass(L, "gl{quadratic}", 1);
	float rad = luaL_checknumber(L, 2);

	te4_renderer_legacy_draw_result result = renderer_try_legacy_quadratic_sphere(rad);
	if (result == TE4_RENDERER_LEGACY_DRAW_FALLBACK) {
		const char *reason = "GLU sphere is outside the resolved Renderer mesh profile";
		if (!renderer_has_native_gl()) {
			te4_renderer_legacy_fbo_scope_skip_optional_draw(
				renderer_legacy_fbo_scope_resolver(), reason);
			return 0;
		}
		renderer_mark_legacy_fbo_scope_unsupported(reason);
	} else if (result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED ||
			!renderer_compat_resolved_draw_needs_native_twin()) {
		return 0;
	}
	if (renderer_has_native_gl() && *quadratic != NULL) {
		/* GLU bypasses the wrapped draw calls that normally consume a twin. */
		renderer_compat_before_legacy_draw();
		gluSphere(*quadratic, rad, 64, 64);
	}

	return 0;
}

/**************************************************************
 * Framebuffer Objects
 **************************************************************/

static int gl_fbo_supports_transparency(lua_State *L) {
	if (!renderer_has_native_gl())
		lua_pushboolean(L, (fbo_active && renderer_current_context() != NULL) ? TRUE : FALSE);
	else
		lua_pushboolean(L, TRUE);
	return 1;
}

static void te4_fbo_release_native(lua_fbo *fbo, unsigned int restore_fbo)
{
	bool has_native_gl = renderer_has_native_gl();
	if (has_native_gl && fbo->fbo != 0) {
		glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo->fbo);
		int i;
		for (i = 0; i < fbo->nbt; i++) glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0 + i, GL_TEXTURE_2D, 0, 0);
		glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, restore_fbo);
		gl_c_fbo = restore_fbo;
	}
	if (has_native_gl && fbo->textures != NULL && fbo->nbt > 0)
		glDeleteTextures(fbo->nbt, fbo->textures);
	if (has_native_gl && fbo->fbo != 0)
		glDeleteFramebuffersEXT(1, &(fbo->fbo));

	fbo->fbo = 0;
	free(fbo->textures);
	fbo->textures = NULL;
	free(fbo->buffers);
	fbo->buffers = NULL;
	fbo->nbt = 0;
}

static int gl_new_fbo(lua_State *L)
{
	if (!fbo_active) return 0;

	int w = 0, h = 0, nbt = 1;
	float coord_w, coord_h;
	if (!te4_read_finite_int_range(L, 1, 1, INT_MAX, &w) ||
		!te4_read_finite_int_range(L, 2, 1, INT_MAX, &h))
		return 0;
	if (lua_gettop(L) >= 3 && !lua_isnil(L, 3)) {
		if (!te4_read_finite_int_range(L, 3, 1, INT_MAX, &nbt))
			return 0;
	}
	coord_w = (float)w;
	coord_h = (float)h;
	if (lua_gettop(L) >= 4 && (!lua_isnil(L, 4) || (lua_gettop(L) >= 5 && !lua_isnil(L, 5)))) {
		if (!te4_read_positive_float(L, 4, &coord_w) ||
			!te4_read_positive_float(L, 5, &coord_h))
			return 0;
	}
	bool has_native_gl = renderer_has_native_gl();

	if (!has_native_gl && nbt != 1)
		return 0;

	lua_fbo *fbo = (lua_fbo*)lua_newuserdata(L, sizeof(lua_fbo));
	memset(fbo, 0, sizeof(*fbo));
	auxiliar_setclass(L, "gl{fbo}", -1);
	fbo->w = w;
	fbo->h = h;
	fbo->coord_w = coord_w;
	fbo->coord_h = coord_h;
	fbo->nbt = nbt;
	fbo->fbo = 0;

	if (has_native_gl) {
		unsigned int prev_fbo = gl_c_fbo;
		fbo->textures = calloc((size_t)nbt, sizeof(GLuint));
		fbo->buffers = calloc((size_t)nbt, sizeof(GLenum));
		if (!fbo->textures || !fbo->buffers) {
			free(fbo->textures);
			fbo->textures = NULL;
			free(fbo->buffers);
			fbo->buffers = NULL;
			fbo->nbt = 0;
			fbo->w = 0;
			fbo->h = 0;
			lua_pop(L, 1);
			return 0;
		}

		glGenFramebuffersEXT(1, &(fbo->fbo));
		glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo->fbo);

		// Now setup a texture to render to
		int i;
		glGenTextures(nbt, fbo->textures);
		for (i = 0; i < nbt; i++) {
			tfglBindTexture(GL_TEXTURE_2D, fbo->textures[i]);
			glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8,  w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
			glFramebufferTexture2DEXT(GL_FRAMEBUFFER_EXT, GL_COLOR_ATTACHMENT0 + i, GL_TEXTURE_2D, fbo->textures[i], 0);
			fbo->buffers[i] = GL_COLOR_ATTACHMENT0 + i;
		}

		GLenum status = glCheckFramebufferStatusEXT(GL_FRAMEBUFFER_EXT);
		glBindFramebufferEXT(GL_FRAMEBUFFER_EXT, prev_fbo);
		if (status != GL_FRAMEBUFFER_COMPLETE_EXT) {
			te4_fbo_release_native(fbo, prev_fbo);
			fbo->w = 0;
			fbo->h = 0;
			lua_pop(L, 1);
			return 0;
		}
		(void)renderer_create_legacy_fbo_companion(fbo);
	} else if (!renderer_create_legacy_fbo_companion(fbo)) {
		fbo->nbt = 0;
		fbo->w = 0;
		fbo->h = 0;
		lua_pop(L, 1);
		return 0;
	}
	/* The final attachment remains bound on legacy texture unit zero. */
	renderer_mark_legacy_texture_unit(0,
		"new FBO attachment texture state");

	return 1;
}

enum { TE4_NATIVE_GL_FBO_STACK_MAX = 64 };

typedef struct te4_native_gl_fbo_stack_entry {
	const void *owner;
	uint32_t fbo_handle;
	size_t logical_depth;
} te4_native_gl_fbo_stack_entry;

static te4_native_gl_fbo_stack_entry te4_native_gl_fbo_stack[TE4_NATIVE_GL_FBO_STACK_MAX];
static size_t te4_native_gl_fbo_stack_depth = 0;

static bool te4_native_gl_fbo_stack_push(const void *owner, uint32_t fbo_handle,
	size_t logical_depth)
{
	if (te4_native_gl_fbo_stack_depth >= TE4_NATIVE_GL_FBO_STACK_MAX)
		return FALSE;
	te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth].owner = owner;
	te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth].fbo_handle = fbo_handle;
	te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth].logical_depth = logical_depth;
	te4_native_gl_fbo_stack_depth++;
	return TRUE;
}

static void te4_native_gl_fbo_stack_set_top_depth(const void *owner, size_t logical_depth)
{
	if (te4_native_gl_fbo_stack_depth > 0 &&
		te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1].owner == owner)
		te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1].logical_depth = logical_depth;
}

static void te4_native_gl_fbo_stack_invalidate_owner(const void *owner)
{
	for (size_t i = 0; i < te4_native_gl_fbo_stack_depth; ++i) {
		if (te4_native_gl_fbo_stack[i].owner == owner) {
			te4_native_gl_fbo_stack[i].fbo_handle = 0u;
		}
	}
}

static bool te4_native_gl_fbo_stack_pop_matching(const void *owner,
	const void *expected_parent, size_t logical_depth, uint32_t *out_restore_handle)
{
	*out_restore_handle = 0u;
	if (te4_native_gl_fbo_stack_depth == 0)
		return FALSE;
	const te4_native_gl_fbo_stack_entry *top =
		&te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1];
	if (top->owner != owner || top->logical_depth != logical_depth)
		return FALSE;
	te4_native_gl_fbo_stack_depth--;
	if (expected_parent && te4_native_gl_fbo_stack_depth > 0 &&
		te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1].owner == expected_parent)
		*out_restore_handle = te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1].fbo_handle;
	else if (!expected_parent && te4_native_gl_fbo_stack_depth > 0)
		*out_restore_handle = te4_native_gl_fbo_stack[te4_native_gl_fbo_stack_depth - 1].fbo_handle;
	return TRUE;
}

static void te4_core_lua_pop_native_gl_fbo_scope_handle(uint32_t restore_handle)
{
	if (!renderer_has_native_gl()) return;
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode(GL_MODELVIEW);

	// Restore viewport
	glPopAttrib();

	// Unbind texture from FBO and then unbind FBO
	if (restore_handle == 0u) {
		tglBindFramebufferEXT(GL_FRAMEBUFFER_EXT, 0);
	} else {
		tglBindFramebufferEXT(GL_FRAMEBUFFER_EXT, restore_handle);
	}
}

static int gl_free_fbo(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	bool has_native_gl = renderer_has_native_gl();
	unsigned int restore_fbo = (has_native_gl && gl_c_fbo != fbo->fbo) ? gl_c_fbo : 0u;
	te4_native_gl_fbo_stack_invalidate_owner(fbo);
	renderer_remove_legacy_fbo_companion(fbo);
	te4_fbo_release_native(fbo, restore_fbo);
	if ((has_native_gl && restore_fbo == 0u) ||
		!renderer_legacy_has_active_fbo(renderer_legacy_fbo_scope_resolver()))
		renderer_set_legacy_window_target();

	lua_pushnumber(L, 1);
	return 1;
}

void te4_core_lua_reset_native_gl_fbo_stack(void)
{
	te4_native_gl_fbo_stack_depth = 0;
}

void te4_core_lua_pop_native_gl_fbo_scope(const void *owner,
	const void *parent_owner, size_t logical_depth)
{
	uint32_t restore_handle = 0u;
	if (!te4_native_gl_fbo_stack_pop_matching(owner, parent_owner,
			logical_depth, &restore_handle))
		return;
	te4_core_lua_pop_native_gl_fbo_scope_handle(restore_handle);
}

static int gl_fbo_use(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	bool active = lua_toboolean(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	float r = 0, g = 0, b = 0, a = 1;

	if (lua_isnumber(L, 3))
	{
		r = luaL_checknumber(L, 3);
		g = luaL_checknumber(L, 4);
		b = luaL_checknumber(L, 5);
		a = luaL_checknumber(L, 6);
	}

	if (active)
	{
		bool pushed_native = FALSE;
		size_t logical_depth = 0;
		te4_legacy_fbo_begin_result begin_res;
		if (has_native_gl) {
			if (!te4_native_gl_fbo_stack_push(fbo, (uint32_t)fbo->fbo, 0)) {
				fprintf(stderr, "[RENDERER] native GL FBO stack overflow (max=%d)\n",
					(int)TE4_NATIVE_GL_FBO_STACK_MAX);
				exit_engine = TRUE;
				return luaL_error(L, "fbo:use(true) failed: native GL FBO stack overflow");
			}
			pushed_native = TRUE;
			tglBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo->fbo);
			if (fbo->nbt > 1) glDrawBuffers(fbo->nbt, fbo->buffers);

			// Set the viewport and save the old one
			glPushAttrib(GL_VIEWPORT_BIT);

			glViewport(0, 0, fbo->w, fbo->h);
			glMatrixMode(GL_PROJECTION);
			glPushMatrix();
			glLoadIdentity();
			glOrtho(0, te4_fbo_coord_width(fbo), te4_fbo_coord_height(fbo), 0, -1001, 1001);
			glMatrixMode(GL_MODELVIEW);

			// Reset The View
			glLoadIdentity();

			tglClearColor(r, g, b, a);
			glClear(GL_COLOR_BUFFER_BIT);
		}
		begin_res = renderer_begin_legacy_fbo_scope(fbo, r, g, b, a, &logical_depth);
		if (begin_res == TE4_LEGACY_FBO_BEGIN_FAILED) {
			if (pushed_native) {
				uint32_t prev_handle = 0u;
				if (te4_native_gl_fbo_stack_pop_matching(fbo, NULL, 0, &prev_handle))
					te4_core_lua_pop_native_gl_fbo_scope_handle(prev_handle);
			}
			exit_engine = TRUE;
			return luaL_error(L, "fbo:use(true) failed");
		} else if (pushed_native) {
			te4_native_gl_fbo_stack_set_top_depth(fbo, logical_depth);
		}
	}
	else
	{
		lua_fbo *pfbo = NULL;
		uint32_t restore_handle = 0u;
		te4_renderer_legacy_fbo_scope_resolver *scope =
			renderer_legacy_fbo_scope_resolver();
		size_t cur_depth = scope ? te4_renderer_legacy_fbo_scope_depth(scope) : 0;

		if (lua_isuserdata(L, 3))
			pfbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 3);
		if (!renderer_end_legacy_fbo_scope(fbo, pfbo))
			return 0;
		if (te4_native_gl_fbo_stack_pop_matching(fbo, pfbo, cur_depth, &restore_handle)) {
			te4_core_lua_pop_native_gl_fbo_scope_handle(
				pfbo ? (uint32_t)pfbo->fbo : restore_handle);
		}
		if (!pfbo)
			renderer_set_legacy_window_target();
		else if (!renderer_set_resolved_fbo_target(pfbo, false))
			renderer_mark_legacy_fbo_target(pfbo, false);
	}
	return 0;
}

extern GLuint mapseentex;
static shader_type *renderer_test_program_userdata(lua_State *L, int index);
static int gl_fbo_toscreen(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	float x = 0.0f, y = 0.0f, w = 0.0f, h = 0.0f;
	if (!te4_read_finite_float_range(L, 2, -(double)FLT_MAX, (double)FLT_MAX, &x) ||
		!te4_read_finite_float_range(L, 3, -(double)FLT_MAX, (double)FLT_MAX, &y) ||
		!te4_read_finite_float_range(L, 4, -(double)FLT_MAX, (double)FLT_MAX, &w) ||
		!te4_read_finite_float_range(L, 5, -(double)FLT_MAX, (double)FLT_MAX, &h) ||
		!isfinite(x + w) || !isfinite(y + h))
		return 0;
	bool has_native_gl = renderer_has_native_gl();
	bool allowblend = lua_toboolean(L, 11);
	bool has_custom_shader = lua_isuserdata(L, 6);
	shader_draw_scope shader_scope;
	te4_renderer_texture_binding renderer_binding;
	float r = 1, g = 1, b = 1, a = 1;
	if (lua_isnumber(L, 7))
	{
		r = luaL_checknumber(L, 7);
		g = luaL_checknumber(L, 8);
		b = luaL_checknumber(L, 9);
		a = luaL_checknumber(L, 10);
	}
	if (has_custom_shader)
	{
		shader_type *s = renderer_test_program_userdata(L, 6);
		if (!s && has_native_gl) {
			renderer_mark_legacy_fbo_scope_unsupported(
				"FBO:toScreen custom shader is not a valid program userdata");
			return 0;
		}
		if (w < 0.0f || h < 0.0f || (double)w > (double)INT_MAX || (double)h > (double)INT_MAX)
			return 0;
		if (s) {
			useShaderDrawLocal(&shader_scope, s, fbo->w, fbo->h, fbo->w, fbo->h,
				0, 0, 1, 1, r, g, b, a);
			if (te4_renderer_context_is_failed(renderer_current_context()))
				return 0;
		} else {
			memset(&shader_scope, 0, sizeof(shader_scope));
		}
	}

	if (!allowblend && has_native_gl) glDisable(GL_BLEND);

	if (fbo->nbt > 1) {
		int i;
		for (i = fbo->nbt - 1; i >= 1; i--) {
			if (has_native_gl) {
				tglActiveTexture(GL_TEXTURE0 + i);
				tglBindTexture(GL_TEXTURE_2D, fbo->textures[i]);
			}
			if ((uint32_t)i < TE4_RENDERER_MAX_TEXTURE_BINDINGS)
				renderer_mark_legacy_texture_unit((uint32_t)i,
					"FBO attachment texture state");
		}
		if (has_native_gl) { tglActiveTexture(GL_TEXTURE0); }
	}
	if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, fbo->textures[0]); }
	renderer_sync_legacy_fbo_texture_unit(fbo, 0,
		"FBO attachment texture state");

	GLfloat colors[4*4] = {
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
		r, g, b, a,
	};
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	GLfloat texcoords[2*4] = {
		0, 1,
		0, 0,
		1, 0,
		1, 1,
	};

	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }
	GLfloat vertices[2*4] = {
		x, y,
		x, y + h,
		x + w, y + h,
		x + w, y,
	};
	if (has_native_gl) { glVertexPointer(2, GL_FLOAT, 0, vertices); }
	if (fbo->nbt != 1) {
		renderer_mark_legacy_fbo_scope_unsupported(
			"FBO:toScreen MRT source is outside the first compatibility profile");
	} else if (!renderer_resolve_legacy_fbo_texture_binding(fbo, 0,
		&renderer_binding)) {
		renderer_mark_legacy_fbo_scope_unsupported(
			"FBO:toScreen source companion is not authoritative");
	} else if (renderer_try_legacy_resolved_texture_quad(&renderer_binding,
		allowblend ? TE4_RENDERER_BLEND_NORMAL :
			TE4_RENDERER_BLEND_REPLACE,
		fbo, !has_native_gl && has_custom_shader ? &shader_scope : NULL,
		vertices, texcoords, colors)) {
		goto renderer_fbo_draw_complete;
	}
	if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }

renderer_fbo_draw_complete:
	if (has_custom_shader && shader_scope.active) endShaderDrawLocal(&shader_scope);
	if (!allowblend && has_native_gl) glEnable(GL_BLEND);
	return 0;
}

static void *renderer_test_class_userdata(lua_State *L,
	const char *classname, int index)
{
	void *userdata;
	bool matches;

	if (!L || !classname || !lua_isuserdata(L, index))
		return NULL;
	userdata = lua_touserdata(L, index);
	if (!userdata ||
		!lua_getmetatable(L, index))
		return NULL;
	luaL_getmetatable(L, classname);
	if (lua_rawequal(L, -1, -2)) {
		lua_pop(L, 2);
		return userdata;
	}
	lua_pop(L, 1);

	/* compile() gives each Shader program a private metatable so reflected
	 * uniform setters can live in its __index table.  That table retains the
	 * canonical class marker even though metatable identity no longer matches
	 * luaL_getmetatable("gl{program}").  Probe it with raw reads so preflight
	 * never invokes addon metamethods or raises a Lua type error. */
	lua_pushliteral(L, "__index");
	lua_rawget(L, -2);
	if (!lua_istable(L, -1)) {
		lua_pop(L, 2);
		return NULL;
	}
	lua_pushliteral(L, "class");
	lua_rawget(L, -2);
	matches = lua_isstring(L, -1) &&
		strcmp(lua_tostring(L, -1), classname) == 0;
	lua_pop(L, 3);
	return matches ? userdata : NULL;
}

static shader_type *renderer_test_program_userdata(lua_State *L, int index)
{
	return (shader_type *)renderer_test_class_userdata(L, "gl{program}",
		index);
}

static void renderer_fill_post_effect_quad(te4_renderer_legacy_quad *quad,
	float x, float y, float width, float height)
{
	static const float uvs[4][2] = {
		{ 0.0f, 1.0f },
		{ 0.0f, 0.0f },
		{ 1.0f, 0.0f },
		{ 1.0f, 1.0f }
	};
	uint32_t vertex;

	if (!quad) return;
	memset(quad, 0, sizeof(*quad));
	quad->position[0][0] = x;
	quad->position[0][1] = y;
	quad->position[1][0] = x;
	quad->position[1][1] = y + height;
	quad->position[2][0] = x + width;
	quad->position[2][1] = y + height;
	quad->position[3][0] = x + width;
	quad->position[3][1] = y;
	for (vertex = 0; vertex < 4; ++vertex) {
		quad->color[vertex][0] = 1.0f;
		quad->color[vertex][1] = 1.0f;
		quad->color[vertex][2] = 1.0f;
		quad->color[vertex][3] = 1.0f;
		memcpy(quad->uv[vertex], uvs[vertex], sizeof(uvs[vertex]));
	}
}

static void renderer_release_post_effect_passes(
	te4_renderer_legacy_post_effect_pass_desc *passes,
	uint32_t pass_count)
{
	uint32_t pass_index;

	if (!passes) return;
	for (pass_index = 0; pass_index < pass_count; ++pass_index) {
		te4_renderer_shader_draw_payload_release(
			passes[pass_index].shader_payload);
		passes[pass_index].shader_payload = NULL;
	}
	free(passes);
}

static te4_renderer_legacy_draw_result
renderer_try_legacy_post_effect_chain(lua_State *L,
	lua_fbo *source_fbo,
	lua_fbo *scratch_fbo,
	lua_fbo *final_fbo,
	float x, float y, float width, float height,
	uint32_t *out_pass_count,
	te4_renderer_error *error)
{
	te4_renderer_legacy_texture_draw_bridge *bridge =
		renderer_legacy_texture_draw_bridge();
	te4_renderer_legacy_shader_companion *shader_companion =
		renderer_legacy_shader_companion();
	te4_renderer_legacy_fbo_companion *fbo_companion =
		renderer_legacy_fbo_companion();
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope =
		renderer_legacy_fbo_scope_resolver();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_post_effect_pass_desc *passes = NULL;
	te4_renderer_legacy_post_effect_chain_desc chain;
	te4_renderer_legacy_fbo_view source_view;
	te4_renderer_legacy_fbo_view scratch_view;
	te4_renderer_legacy_fbo_view final_view;
	lua_fbo *current_source;
	lua_fbo *current_target;
	uint32_t pass_count = 0;
	uint32_t pass_index;
	int shader_index;
	int stack_top;
	bool optional = !renderer_has_native_gl();
	te4_renderer_legacy_draw_result result =
		TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	if (error) error->message[0] = '\0';
	if (out_pass_count) *out_pass_count = 0;
	if (!L || !source_fbo || !scratch_fbo || !final_fbo ||
		!out_pass_count || !bridge || !shader_companion || !fbo_companion ||
		!fbo_scope || !state || !isfinite(x) || !isfinite(y) ||
		!isfinite(width) || !isfinite(height) || width <= 0.0f || height <= 0.0f ||
		source_fbo == scratch_fbo ||
		source_fbo == final_fbo || scratch_fbo == final_fbo ||
		source_fbo->nbt != 1 || scratch_fbo->nbt != 1 ||
		final_fbo->nbt != 1 || source_fbo->w <= 0 || source_fbo->h <= 0 ||
		scratch_fbo->w != source_fbo->w ||
		scratch_fbo->h != source_fbo->h ||
		te4_renderer_legacy_fbo_scope_current_owner(fbo_scope) != final_fbo ||
		!te4_renderer_legacy_fbo_scope_accepts_resolved_draw(fbo_scope) ||
		!te4_renderer_legacy_fbo_companion_lookup(fbo_companion, source_fbo,
			&source_view) || !source_view.authoritative ||
		!te4_renderer_legacy_fbo_companion_lookup(fbo_companion, scratch_fbo,
			&scratch_view) ||
		!te4_renderer_legacy_fbo_companion_lookup(fbo_companion, final_fbo,
			&final_view))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	stack_top = lua_gettop(L);
	shader_index = 8;
	if (optional) {
		/* Retain holes so the final rectangle stays at the original last slot. */
		pass_count = stack_top > 7 ? (uint32_t)(stack_top - 7) : 1u;
	} else while (shader_index <= stack_top && lua_isuserdata(L, shader_index)) {
		if (!renderer_test_program_userdata(L, shader_index))
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		++pass_count;
		++shader_index;
	}
	if (pass_count == 0)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if ((size_t)pass_count > SIZE_MAX / sizeof(*passes)) {
		if (error)
			snprintf(error->message, sizeof(error->message), "%s",
				"legacy post-effect pass count overflows host memory");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	passes = (te4_renderer_legacy_post_effect_pass_desc *)calloc(pass_count,
		sizeof(*passes));
	if (!passes) {
		if (error)
			snprintf(error->message, sizeof(error->message), "%s",
				"unable to allocate legacy post-effect pass snapshots");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	current_source = source_fbo;
	current_target = scratch_fbo;
	for (pass_index = 0; pass_index < pass_count; ++pass_index) {
		te4_renderer_legacy_fbo_view current_source_view;
		te4_renderer_legacy_fbo_view current_target_view;
		te4_renderer_legacy_state_snapshot snapshot;
		shader_draw_scope shader_scope;
		shader_type *shader = renderer_test_program_userdata(L,
			8 + (int)pass_index);
		te4_renderer_status status;
		te4_renderer_bool final_pass = pass_index + 1u == pass_count;

		if (final_pass) current_target = final_fbo;
		if ((!optional && !shader) || !te4_renderer_legacy_fbo_companion_lookup(
			fbo_companion, current_source, &current_source_view) ||
			!te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
				current_target, &current_target_view))
			goto fallback;

		passes[pass_index].target = current_target_view.target;
		passes[pass_index].target_extent.width = current_target_view.width;
		passes[pass_index].target_extent.height = current_target_view.height;
		passes[pass_index].target_coordinate_width =
			te4_fbo_coord_width(current_target);
		passes[pass_index].target_coordinate_height =
			te4_fbo_coord_height(current_target);
		passes[pass_index].source = current_source_view.color;
		passes[pass_index].source.logical_unit = 0;
		passes[pass_index].source_fbo_owner_identity = current_source;
		renderer_fill_post_effect_quad(&passes[pass_index].quad,
			final_pass ? (float)x : 0.0f,
			final_pass ? (float)y : 0.0f,
			(float)width, (float)height);

		if (!shader) goto advance_slot;
		memset(&shader_scope, 0, sizeof(shader_scope));
		useShaderDrawLocal(&shader_scope, shader,
			final_pass ? final_fbo->w : source_fbo->w,
			final_pass ? final_fbo->h : source_fbo->h,
			source_fbo->w, source_fbo->h, 0, 0, 1, 1, 1, 1, 1, 1);
		status = shader_scope.status;
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_snapshot_current(state, &snapshot);
		if (status == TE4_RENDERER_OK &&
			snapshot.shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			!te4_renderer_handle_is_null(snapshot.shader.program)) {
			passes[pass_index].shader_program = snapshot.shader.program;
			status = te4_renderer_legacy_shader_companion_snapshot_active(
				shader_companion, snapshot.shader.program,
				&passes[pass_index].shader_payload);
		}
		endShaderDrawLocal(&shader_scope);
		te4_renderer_context_record_failure(renderer_current_context(), status);
		if (te4_renderer_context_is_failed(renderer_current_context())) {
			if (error)
				snprintf(error->message, sizeof(error->message),
					"post-effect Shader scope failed (%s)", te4_renderer_status_name(status));
			renderer_release_post_effect_passes(passes, pass_count);
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (!optional && (status != TE4_RENDERER_OK || !passes[pass_index].shader_payload))
			goto fallback;

advance_slot:
		if (!final_pass) {
			lua_fbo *swap = current_source;
			current_source = current_target;
			current_target = swap;
		}
	}

	memset(&chain, 0, sizeof(chain));
	chain.passes = passes;
	chain.pass_count = pass_count;
	result = te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain_counted(
		bridge, &chain, out_pass_count, error);
	renderer_release_post_effect_passes(passes, pass_count);
	return result;

fallback:
	renderer_release_post_effect_passes(passes, pass_count);
	if (error) error->message[0] = '\0';
	return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
}

static bool renderer_mark_post_effect_destination_authoritative(lua_fbo *fbo)
{
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_error error;
	te4_renderer_status status;

	if (!companion || !fbo) return false;
	status = te4_renderer_legacy_fbo_companion_set_authoritative(companion,
		fbo, TE4_RENDERER_TRUE, &error);
	if (status == TE4_RENDERER_OK) return true;
	renderer_report_surface_texture_error(
		"legacy post-effect destination promotion", status, &error);
	renderer_mark_legacy_fbo_scope_unsupported(
		"post-effect intermediate destination promotion failed");
	exit_engine = TRUE;
	return false;
}

static int gl_fbo_posteffects(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	lua_fbo *fbo2 = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 2);
	lua_fbo *fbo_final = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 3);
	lua_fbo *tmpfbo;
	lua_fbo *srcfbo = fbo;
	lua_fbo *dstfbo = fbo2;
	double dx = luaL_checknumber(L, 4);
	double dy = luaL_checknumber(L, 5);
	double dw = luaL_checknumber(L, 6);
	double dh = luaL_checknumber(L, 7);
	bool has_native_gl = renderer_has_native_gl();
	te4_renderer_legacy_draw_result renderer_result;
	te4_renderer_error renderer_error = {0};
	uint32_t renderer_pass_count = 0;
	bool renderer_submitted;

	if (!isfinite(dx) || !isfinite(dy) || !isfinite(dw) || !isfinite(dh) ||
		dw <= 0.0 || dh <= 0.0 ||
		fabs(dx) > (double)FLT_MAX || fabs(dy) > (double)FLT_MAX ||
		dw > (double)FLT_MAX || dh > (double)FLT_MAX ||
		!isfinite(dx + dw) || !isfinite(dy + dh) ||
		fabs(dx + dw) > (double)FLT_MAX || fabs(dy + dh) > (double)FLT_MAX)
		return 0;
	float x = (float)dx;
	float y = (float)dy;
	float w = (float)dw;
	float h = (float)dh;
	if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
		w <= 0.0f || h <= 0.0f ||
		fabs((double)x + (double)w) > (double)FLT_MAX ||
		fabs((double)y + (double)h) > (double)FLT_MAX ||
		!isfinite(x + w) || !isfinite(y + h))
		return 0;

	renderer_result = renderer_try_legacy_post_effect_chain(L, fbo, fbo2,
		fbo_final, x, y, w, h, &renderer_pass_count, &renderer_error);
	if (renderer_result == TE4_RENDERER_LEGACY_DRAW_FAILED) {
		renderer_report_surface_texture_error(
			"legacy post-effect pass chain", TE4_RENDERER_BACKEND_FAILURE,
			&renderer_error);
		renderer_mark_legacy_fbo_scope_unsupported(
			"post-effect Renderer pass submission failed");
		exit_engine = TRUE;
		/* A possibly partial command chain must never be duplicated via GL. */
		return 0;
	}
	renderer_submitted = renderer_result ==
		TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
	if (!renderer_submitted) {
		int stack_top = lua_gettop(L);
		int shader_index = 8;
		while (shader_index <= stack_top && lua_isuserdata(L, shader_index)) {
			if (!renderer_test_program_userdata(L, shader_index)) {
				renderer_mark_legacy_fbo_scope_unsupported(
					"FBO:postEffects shader is not a valid program userdata");
				return 0;
			}
			++shader_index;
		}
		renderer_mark_legacy_fbo_scope_unsupported(
			"legacy post-effect chain is outside the resolved pass profile");
		if (!has_native_gl) return 0;
	}

	if (has_native_gl) glDisable(GL_BLEND);

	GLfloat colors[4*4] = {
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
		1, 1, 1, 1,
	};
	if (has_native_gl) { glColorPointer(4, GL_FLOAT, 0, colors); }

	GLfloat texcoords[2*4] = {
		0, 1,
		0, 0,
		1, 0,
		1, 1,
	};
	if (has_native_gl) { glTexCoordPointer(2, GL_FLOAT, 0, texcoords); }

	GLfloat vertices[2*4] = {
		0, 0,
		0, h,
		w, h,
		w, 0,
	};
	if (has_native_gl) {
		glVertexPointer(2, GL_FLOAT, 0, vertices);

		// Set the viewport and save the old one
		glPushAttrib(GL_VIEWPORT_BIT);
		glViewport(0, 0, fbo->w, fbo->h);
		glMatrixMode(GL_PROJECTION);
		glPushMatrix();
		glLoadIdentity();
		glOrtho(0, te4_fbo_coord_width(fbo), te4_fbo_coord_height(fbo), 0, -1001, 1001);
		glMatrixMode(GL_MODELVIEW);
		glLoadIdentity();

		tglClearColor(0, 0, 0, 1);
	}

	int shad_idx = 8;
	while (has_native_gl ? (lua_isuserdata(L, shad_idx) && lua_isuserdata(L, shad_idx+1)) :
		renderer_pass_count > 1u) {
		shader_type *s = (shader_type*)lua_touserdata(L, shad_idx);
		shader_draw_scope shader_scope;

		memset(&shader_scope, 0, sizeof(shader_scope));
		if (has_native_gl)
			useShaderDrawLocal(&shader_scope, s, fbo->w, fbo->h, fbo->w, fbo->h,
				0, 0, 1, 1, 1, 1, 1, 1);

		if (has_native_gl && te4_renderer_context_is_failed(renderer_current_context()))
			goto restore_post_effect_state;
		renderer_invalidate_legacy_fbo_companion(dstfbo);
		if (has_native_gl) {
			tglBindFramebufferEXT(GL_FRAMEBUFFER_EXT, dstfbo->fbo);
			glClear(GL_COLOR_BUFFER_BIT);
			tglBindTexture(GL_TEXTURE_2D, srcfbo->textures[0]);
		}
		if (renderer_submitted) {
			if (renderer_pass_count == 0) {
				renderer_mark_legacy_fbo_scope_unsupported(
					"post-effect native chain exceeded its Renderer preflight");
				exit_engine = TRUE;
			} else {
				--renderer_pass_count;
				(void)renderer_compat_resolved_draw_needs_native_twin();
			}
		}
		if (has_native_gl) { glDrawArrays(GL_QUADS, 0, 4); }
		if (renderer_submitted)
			(void)renderer_mark_post_effect_destination_authoritative(dstfbo);
		if (has_native_gl) endShaderDrawLocal(&shader_scope);

		shad_idx++;
		tmpfbo = srcfbo;
		srcfbo = dstfbo;
		dstfbo = tmpfbo;
	}

	// Bind final fbo (must have bee previously activated)
	shader_type *s = (shader_type*)lua_touserdata(L, shad_idx);
	shader_draw_scope final_shader_scope;
	memset(&final_shader_scope, 0, sizeof(final_shader_scope));
	if (has_native_gl) {
		useShaderDrawLocal(&final_shader_scope, s, fbo_final->w, fbo_final->h,
			fbo->w, fbo->h, 0, 0, 1, 1, 1, 1, 1, 1);
restore_post_effect_state:
		glMatrixMode(GL_PROJECTION);
		glPopMatrix();
		glMatrixMode(GL_MODELVIEW);
		glPopAttrib();
		if (te4_renderer_context_is_failed(renderer_current_context()))
			goto restore_post_effect_blend;
	}
	renderer_invalidate_legacy_fbo_companion(fbo_final);
	if (has_native_gl) {
		tglBindFramebufferEXT(GL_FRAMEBUFFER_EXT, fbo_final->fbo);
		glClear(GL_COLOR_BUFFER_BIT);
		tglBindTexture(GL_TEXTURE_2D, srcfbo->textures[0]);
	}
	vertices[0] = x; vertices[1] = y;
	vertices[2] = x; vertices[3] = y + h;
	vertices[4] = x + w; vertices[5] = y + h;
	vertices[6] = x + w; vertices[7] = y;
	if (renderer_submitted) {
		if (renderer_pass_count == 0) {
			renderer_mark_legacy_fbo_scope_unsupported(
				"post-effect native chain exceeded its Renderer preflight");
			exit_engine = TRUE;
		} else {
			--renderer_pass_count;
			(void)renderer_compat_resolved_draw_needs_native_twin();
		}
	}
	if (has_native_gl) {
		glDrawArrays(GL_QUADS, 0, 4);
		endShaderDrawLocal(&final_shader_scope);
restore_post_effect_blend:
		glEnable(GL_BLEND);
		if (te4_renderer_context_is_failed(renderer_current_context())) return 0;
	}
	if (renderer_submitted) {
		if (renderer_pass_count != 0) {
			renderer_mark_legacy_fbo_scope_unsupported(
				"post-effect native chain did not consume every Renderer pass");
			exit_engine = TRUE;
		}
		if (!renderer_set_resolved_fbo_target(fbo_final, true)) {
			renderer_mark_legacy_fbo_scope_unsupported(
				"post-effect final target state could not be restored");
			renderer_mark_legacy_fbo_target(fbo_final, true);
		}
		renderer_sync_legacy_fbo_texture_unit(srcfbo, 0,
			"FBO post-effect source texture state");
	} else {
		renderer_mark_legacy_fbo_target(fbo_final, true);
		renderer_mark_legacy_texture_unit(0,
			"FBO post-effect source texture state");
	}
	return 0;
}

static int gl_fbo_is_active(lua_State *L)
{
	lua_pushboolean(L, fbo_active);
	return 1;
}

static int gl_fbo_disable(lua_State *L)
{
	fbo_active = FALSE;
	return 0;
}

static int set_text_aa(lua_State *L)
{
	bool active = !lua_toboolean(L, 1);
	no_text_aa = active;
	return 0;
}

static int get_text_aa(lua_State *L)
{
	lua_pushboolean(L, !no_text_aa);
	return 1;
}

static int is_safe_mode(lua_State *L)
{
	lua_pushboolean(L, safe_mode);
	return 1;
}

static int set_safe_mode(lua_State *L)
{
	safe_mode = TRUE;
	fbo_active = FALSE;
	shaders_active = FALSE;
	multitexture_active = FALSE;
	return 0;
}

static int sdl_get_modes_list(lua_State *L)
{
	static const int target_bpps[3] = { 32, 24, 16 };
	SDL_DisplayID display = te4_get_video_display();
	int count = 0;
	SDL_DisplayMode **modes = SDL_GetFullscreenDisplayModes(display, &count);
	int nb = 1;
	lua_newtable(L);
	if (modes) {
		for (int loops = 0; loops < 3; ++loops) {
			int target_bpp = target_bpps[loops];
			int last_w = -1, last_h = -1;
			for (int i = 0; i < count; ++i) {
				const SDL_DisplayMode *m = modes[i];
				int bpp = (SDL_BYTESPERPIXEL(m->format) <= 2)
					? (int)SDL_BITSPERPIXEL(m->format)
					: (int)(SDL_BYTESPERPIXEL(m->format) * 8);
				if (bpp != target_bpp) continue;
				if (m->w == last_w && m->h == last_h) continue;
				last_w = m->w; last_h = m->h;
				printf("Available resolutions: %dx%dx%d\n", m->w, m->h, target_bpp);
				lua_pushnumber(L, nb++);
				lua_newtable(L);
				lua_pushliteral(L, "w"); lua_pushnumber(L, m->w); lua_settable(L, -3);
				lua_pushliteral(L, "h"); lua_pushnumber(L, m->h); lua_settable(L, -3);
				lua_settable(L, -3);
			}
		}
		SDL_free(modes);
	}
	return 1;
}

static int te4_probe_sdl_max_refresh_rate(void)
{
	SDL_DisplayID display = 0;
	const SDL_DisplayMode *desktop_mode = NULL;
	const SDL_DisplayMode *current_mode = NULL;
	SDL_DisplayMode **modes = NULL;
	int count = 0;
	float max_hz = 0.0f;
	float same_res_max_hz = 0.0f;
	float any_res_max_hz = 0.0f;
	int target_w = 0;
	int target_h = 0;

	if (window) {
		display = SDL_GetDisplayForWindow(window);
	}
	if (!display) {
		display = te4_get_video_display();
	}
	if (!display) {
		return 60;
	}

	desktop_mode = SDL_GetDesktopDisplayMode(display);
	if (desktop_mode) {
		if (desktop_mode->w > 0 && desktop_mode->h > 0) {
			target_w = desktop_mode->w;
			target_h = desktop_mode->h;
		}
		if (isfinite(desktop_mode->refresh_rate) && desktop_mode->refresh_rate > max_hz) {
			max_hz = desktop_mode->refresh_rate;
		}
	}

	current_mode = SDL_GetCurrentDisplayMode(display);
	if (current_mode) {
		if (target_w <= 0 || target_h <= 0) {
			target_w = current_mode->w;
			target_h = current_mode->h;
		}
		if (isfinite(current_mode->refresh_rate) && current_mode->refresh_rate > max_hz) {
			max_hz = current_mode->refresh_rate;
		}
	}

	modes = SDL_GetFullscreenDisplayModes(display, &count);
	if (modes) {
		for (int i = 0; i < count; ++i) {
			const SDL_DisplayMode *m = modes[i];
			if (!m || !isfinite(m->refresh_rate) || m->refresh_rate <= 0.0f) {
				continue;
			}
			if (m->refresh_rate > any_res_max_hz) {
				any_res_max_hz = m->refresh_rate;
			}
			if (target_w > 0 && target_h > 0 &&
				m->w == target_w && m->h == target_h &&
				m->refresh_rate > same_res_max_hz) {
				same_res_max_hz = m->refresh_rate;
			}
		}
		SDL_free(modes);
	}

	if (same_res_max_hz > max_hz) {
		max_hz = same_res_max_hz;
	} else if (max_hz <= 0.0f && any_res_max_hz > 0.0f) {
		max_hz = any_res_max_hz;
	}

	if (!isfinite(max_hz) || max_hz <= 0.0f) {
		return 60;
	}
	{
		long rounded = lround((double)max_hz);
		if (rounded < 60L) rounded = 60L;
		if (rounded > 240L) rounded = 240L;
		return (int)rounded;
	}
}

static int sdl_get_max_refresh_rate(lua_State *L)
{
	int max_hz = 0;
#ifdef __ANDROID__
	max_hz = te4_call_android_int_method("getMaxDisplayRefreshRate");
#endif
	if (max_hz <= 0) {
		max_hz = te4_probe_sdl_max_refresh_rate();
	}
	if (max_hz < 60) max_hz = 60;
	if (max_hz > 240) max_hz = 240;
	lua_pushinteger(L, max_hz);
	return 1;
}

extern float gamma_correction;
static int sdl_set_gamma(lua_State *L)
{
	if (lua_isnumber(L, 1))
	{
		gamma_correction = lua_tonumber(L, 1);

		/* Hardware window brightness/gamma ramp removed in SDL3; gamma_correction
		 * is applied via fullscreen shader and screenshot_apply_gamma(). */
	}
	lua_pushnumber(L, gamma_correction);
	return 1;
}

static void screenshot_apply_gamma(png_byte *image, unsigned long width, unsigned long height)
{
	// User screenshots (but not saved game screenshots) should have gamma applied.
	if (gamma_correction != 1.0 && get_current_redraw_type() == redraw_type_user_screenshot)
	{
		Uint16 ramp16[256];
		png_byte ramp8[256];
		unsigned long i;

		(void)ramp16;
		if (gamma_correction <= 0.0f) {
			memset(ramp8, 0, sizeof(ramp8));
		} else {
			double inv_gamma = 1.0 / (double)gamma_correction;
			for (i = 0; i < 256; i++) {
				int value = (int)(pow((double)i / 256.0, inv_gamma) * 65535.0 + 0.5);
				if (value > 65535) value = 65535;
				else if (value < 0) value = 0;
				ramp8[i] = (png_byte)(value / 256);
			}
		}

		// Red, green and blue component are all the same for simple gamma.
		for (i = 0; i < width * height * 3; i++)
			image[i] = ramp8[image[i]];
	}
}

static void png_write_data_fn(png_structp png_ptr, png_bytep data, png_size_t length)
{
	luaL_Buffer *B = (luaL_Buffer*)png_get_io_ptr(png_ptr);
	luaL_addlstring(B, data, length);
}

static void png_output_flush_fn(png_structp png_ptr)
{
}

#ifndef png_infopp_NULL
#define png_infopp_NULL (png_infopp)NULL
#endif
static int sdl_get_png_screenshot(lua_State *L)
{
	double lx = luaL_checknumber(L, 1);
	double ly = luaL_checknumber(L, 2);
	double lw = luaL_checknumber(L, 3);
	double lh = luaL_checknumber(L, 4);
	unsigned int x;
	unsigned int y;
	unsigned long width;
	unsigned long height;
	unsigned long i;
	png_structp png_ptr;
	png_infop info_ptr;
	png_byte *image = NULL;
	png_byte *renderer_rgba = NULL;
	png_bytep *row_pointers = NULL;
	size_t rgb_row;
	size_t rgb_size;
	size_t rgba_row;
	size_t rgba_size;
	bool rows_are_top_down = false;
	bool renderer_eligible = false;
	te4_renderer_context *context = renderer_current_context();
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_window_readback_desc readback;
	te4_renderer_error renderer_error = {0};
	te4_renderer_status renderer_status;
	uint32_t target_width = 0;
	uint32_t target_height = 0;
	int aw = 0, ah = 0;
	int phys_w = 0, phys_h = 0;
	double zoom = (screen_zoom > 0.0f) ? (double)screen_zoom : 1.0;
	double logical_w, logical_h;
	double scale_x, scale_y;
	double raw_px0, raw_px1, raw_py0, raw_py1;

	if (!isfinite(lx) || !isfinite(ly) || !isfinite(lw) || !isfinite(lh) ||
		lx < 0.0 || ly < 0.0 || lw <= 0.0 || lh <= 0.0)
		return 0;

	if (window) {
		SDL_GetWindowSize(window, &aw, &ah);
		if (!SDL_GetWindowSizeInPixels(window, &phys_w, &phys_h) ||
			phys_w <= 0 || phys_h <= 0) {
			phys_w = aw;
			phys_h = ah;
		}
	}
	if (aw <= 0 || ah <= 0) {
		aw = screen_width;
		ah = screen_height;
	}
	if (phys_w <= 0 || phys_h <= 0) {
		phys_w = aw;
		phys_h = ah;
	}
	logical_w = (screen_width > 0 ? (double)screen_width : (double)aw) / zoom;
	logical_h = (screen_height > 0 ? (double)screen_height : (double)ah) / zoom;
	if (logical_w <= 0.0 || logical_h <= 0.0 || phys_w <= 0 || phys_h <= 0)
		return 0;

	scale_x = (double)phys_w / logical_w;
	scale_y = (double)phys_h / logical_h;
	raw_px0 = floor(lx * scale_x + 0.5);
	raw_px1 = floor((lx + lw) * scale_x + 0.5);
	raw_py0 = floor(ly * scale_y + 0.5);
	raw_py1 = floor((ly + lh) * scale_y + 0.5);
	if (raw_px0 < 0.0) raw_px0 = 0.0;
	if (raw_py0 < 0.0) raw_py0 = 0.0;
	if (raw_px1 > (double)phys_w) raw_px1 = (double)phys_w;
	if (raw_py1 > (double)phys_h) raw_py1 = (double)phys_h;
	if (raw_px1 <= raw_px0 || raw_py1 <= raw_py0)
		return 0;

	x = (unsigned int)raw_px0;
	y = (unsigned int)raw_py0;
	width = (unsigned long)(raw_px1 - raw_px0);
	height = (unsigned long)(raw_py1 - raw_py0);

	if (width == 0 || height == 0 || width > PNG_UINT_31_MAX ||
		height > PNG_UINT_31_MAX || width > SIZE_MAX / 4u ||
		height > SIZE_MAX / ((size_t)width * 4u) ||
		height > SIZE_MAX / sizeof(*row_pointers) ||
		x > (unsigned int)phys_w || y > (unsigned int)phys_h ||
		width > (unsigned long)((unsigned int)phys_w - x) ||
		height > (unsigned long)((unsigned int)phys_h - y))
		return 0;
	rgb_row = (size_t)width * 3u;
	rgba_row = (size_t)width * 4u;
	if (height > SIZE_MAX / rgb_row) return 0;
	rgb_size = rgb_row * (size_t)height;
	rgba_size = rgba_row * (size_t)height;

	if (context && te4_renderer_context_is_failed(context)) {
		memset(&renderer_error, 0, sizeof(renderer_error));
		renderer_report_surface_texture_error(
			"window screenshot on failed context",
			TE4_RENDERER_BACKEND_FAILURE, &renderer_error);
		exit_engine = true;
		return 0;
	}
	if (context && state && width <= UINT32_MAX &&
		height <= UINT32_MAX &&
		te4_renderer_legacy_state_snapshot_current(state, &snapshot) ==
			TE4_RENDERER_OK &&
		snapshot.target.status == TE4_RENDERER_LEGACY_TARGET_RESOLVED &&
		te4_renderer_handle_is_null(snapshot.target.target)) {
		te4_renderer_status extent_status =
			te4_renderer_context_window_target_extent(context, &target_width,
				&target_height, &renderer_error);
		if (extent_status != TE4_RENDERER_OK) {
			if (te4_renderer_context_is_failed(context) ||
				extent_status == TE4_RENDERER_BACKEND_FAILURE) {
				renderer_report_surface_texture_error(
					"window screenshot target extent", extent_status,
					&renderer_error);
				exit_engine = true;
				return 0;
			}
		} else if (target_width == (uint32_t)phys_w &&
			target_height == (uint32_t)phys_h &&
			snapshot.target.pixel_extent.width == target_width &&
			snapshot.target.pixel_extent.height == target_height &&
			x <= target_width && y <= target_height &&
			(uint32_t)width <= target_width - x &&
			(uint32_t)height <= target_height - y) {
			renderer_rgba = (png_byte *)malloc(rgba_size);
			if (renderer_rgba) renderer_eligible = true;
		}
	}

	image = (png_byte *)malloc(rgb_size);
	if (!image) {
		free(renderer_rgba);
		return 0;
	}
	row_pointers = (png_bytep *)malloc((size_t)height *
		sizeof(*row_pointers));
	if (!row_pointers) {
		free(renderer_rgba);
		free(image);
		return 0;
	}

	if (renderer_eligible) {
		memset(&readback, 0, sizeof(readback));
		readback.target_width = target_width;
		readback.target_height = target_height;
		readback.region.x = x;
		readback.region.y = y;
		readback.region.width = (uint32_t)width;
		readback.region.height = (uint32_t)height;
		readback.region.depth = 1;
		readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		readback.row_pitch = rgba_row;
		readback.pixels = renderer_rgba;
		readback.byte_count = rgba_size;
		renderer_status = te4_renderer_context_readback_window(context,
			&readback, &renderer_error);
		if (renderer_status != TE4_RENDERER_OK) {
			bool can_degrade =
				(renderer_status == TE4_RENDERER_TARGET_CHANGED ||
				renderer_status == TE4_RENDERER_INVALID_STATE ||
				renderer_status == TE4_RENDERER_UNSUPPORTED) &&
				!te4_renderer_context_is_failed(context);
			renderer_report_surface_texture_error(
				can_degrade ? "window screenshot readback (degrading)" :
					"window screenshot readback",
				renderer_status, &renderer_error);
			if (!can_degrade)
				exit_engine = true;
			free(renderer_rgba);
			free(row_pointers);
			free(image);
			return 0;
		}
		for (i = 0; i < width * height; ++i) {
			image[i * 3u + 0u] = renderer_rgba[i * 4u + 0u];
			image[i * 3u + 1u] = renderer_rgba[i * 4u + 1u];
			image[i * 3u + 2u] = renderer_rgba[i * 4u + 2u];
		}
		rows_are_top_down = true;
	} else if (renderer_has_native_gl()) {
		/* Legacy OpenGL coordinates and returned rows are bottom-up. */
		unsigned int gl_y = (unsigned int)phys_h - (y + (unsigned int)height);
		glPixelStorei(GL_PACK_ALIGNMENT, 1);
		glReadPixels(x, gl_y, width, height, GL_RGB, GL_UNSIGNED_BYTE,
			(GLvoid *)image);
	} else {
		free(renderer_rgba);
		free(row_pointers);
		free(image);
		return 0;
	}
	free(renderer_rgba);
	renderer_rgba = NULL;
	screenshot_apply_gamma(image, width, height);

	for (i = 0; i < height; i++) {
		row_pointers[i] = image +
			(rows_are_top_down ? i : (height - 1u - i)) * rgb_row;
	}

	png_ptr = png_create_write_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, NULL);
	if (png_ptr == NULL)
	{
		free(row_pointers);
		free(image);
		return 0;
	}

	info_ptr = png_create_info_struct(png_ptr);
	if (info_ptr == NULL)
	{
		png_destroy_write_struct(&png_ptr, png_infopp_NULL);
		free(row_pointers);
		free(image);
		return 0;
	}

	if (setjmp(png_jmpbuf(png_ptr)))
	{
		png_destroy_write_struct(&png_ptr, &info_ptr);
		free(row_pointers);
		free(image);
		return 0;
	}

	luaL_Buffer B;
	luaL_buffinit(L, &B);
	png_set_write_fn(png_ptr, &B, png_write_data_fn, png_output_flush_fn);

	png_set_IHDR(png_ptr, info_ptr, (png_uint_32)width,
		(png_uint_32)height, 8, PNG_COLOR_TYPE_RGB,
		PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);

#ifdef __EMSCRIPTEN__
	/* Save previews are encoded on the animation thread. Keep all pixels
	 * and avoid trying every row filter. User screenshots keep defaults. */
	if (lua_toboolean(L, 5)) {
		png_set_compression_level(png_ptr, 1);
		png_set_filter(png_ptr, PNG_FILTER_TYPE_BASE, PNG_FILTER_NONE);
	}
#endif
	png_set_rows(png_ptr, info_ptr, row_pointers);
	png_write_png(png_ptr, info_ptr, PNG_TRANSFORM_IDENTITY, NULL);

	png_destroy_write_struct(&png_ptr, &info_ptr);

	free(row_pointers);
	free(image);

	luaL_pushresult(&B);

	return 1;
}

static int gl_fbo_to_png(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	size_t width;
	size_t height;
	size_t rgba_row_pitch;
	size_t rgba_byte_count;
	size_t rgb_byte_count;
	size_t row;
	size_t column;
	png_structp png_ptr;
	png_infop info_ptr;
	png_byte *image;
	png_byte *rgba_image = NULL;
	png_bytep *row_pointers;
	bool renderer_rows_top_down = false;
	te4_renderer_legacy_fbo_companion *companion =
		renderer_legacy_fbo_companion();
	te4_renderer_error renderer_error = {0};
	te4_renderer_status renderer_status = TE4_RENDERER_UNSUPPORTED;

	if (fbo->w <= 0 || fbo->h <= 0) return 0;
	width = (size_t)fbo->w;
	height = (size_t)fbo->h;
	if (width > SIZE_MAX / 4u ||
		height > SIZE_MAX / (width * 4u) ||
		width > SIZE_MAX / 3u ||
		height > SIZE_MAX / (width * 3u) ||
		height > SIZE_MAX / sizeof(*row_pointers))
		return 0;
	rgba_row_pitch = width * 4u;
	rgba_byte_count = rgba_row_pitch * height;
	rgb_byte_count = width * height * 3u;

	{
		te4_renderer_context *fbo_ctx = renderer_current_context();
		if (fbo_ctx && te4_renderer_context_is_failed(fbo_ctx)) {
			memset(&renderer_error, 0, sizeof(renderer_error));
			renderer_report_surface_texture_error(
				"legacy FBO PNG on failed context",
				TE4_RENDERER_BACKEND_FAILURE, &renderer_error);
			exit_engine = TRUE;
			return 0;
		}
	}
	png_ptr = png_create_write_struct(PNG_LIBPNG_VER_STRING, NULL, NULL, NULL);
	if (png_ptr == NULL)
	{
		return 0;
	}

	info_ptr = png_create_info_struct(png_ptr);
	if (info_ptr == NULL)
	{
		png_destroy_write_struct(&png_ptr, png_infopp_NULL);
		return 0;
	}

	if (setjmp(png_jmpbuf(png_ptr)))
	{
		png_destroy_write_struct(&png_ptr, &info_ptr);
		return 0;
	}

	luaL_Buffer B;
	luaL_buffinit(L, &B);
	png_set_write_fn(png_ptr, &B, png_write_data_fn, png_output_flush_fn);

	png_set_IHDR(png_ptr, info_ptr, (png_uint_32)width,
		(png_uint_32)height, 8, PNG_COLOR_TYPE_RGB,
		PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);

	image = (png_byte *)malloc(rgb_byte_count);
	if(image == NULL)
	{
		png_destroy_write_struct(&png_ptr, &info_ptr);
		luaL_pushresult(&B); lua_pop(L, 1);
		return 0;
	}

	row_pointers = (png_bytep *)malloc(height * sizeof(*row_pointers));
	if(row_pointers == NULL)
	{
		png_destroy_write_struct(&png_ptr, &info_ptr);
		free(image);
		image = NULL;
		luaL_pushresult(&B); lua_pop(L, 1);
		return 0;
	}

	if (companion &&
		te4_renderer_legacy_fbo_companion_is_authoritative(companion, fbo)) {
		rgba_image = (png_byte *)malloc(rgba_byte_count);
		if (rgba_image) {
			renderer_status =
				te4_renderer_legacy_fbo_companion_readback_rgba8(
					companion, fbo, rgba_image, rgba_row_pitch,
					rgba_byte_count, &renderer_error);
			if (renderer_status == TE4_RENDERER_OK) {
				for (row = 0; row < height; ++row) {
					const png_byte *source = rgba_image +
						row * rgba_row_pitch;
					png_byte *destination = image +
						row * width * 3u;
					for (column = 0; column < width; ++column) {
						destination[column * 3u + 0u] =
							source[column * 4u + 0u];
						destination[column * 3u + 1u] =
							source[column * 4u + 1u];
						destination[column * 3u + 2u] =
							source[column * 4u + 2u];
					}
				}
				renderer_rows_top_down = true;
			} else {
				te4_renderer_context *fbo_ctx = renderer_current_context();
				bool context_failed = fbo_ctx != NULL &&
					te4_renderer_context_is_failed(fbo_ctx);
				bool can_degrade =
					(renderer_status == TE4_RENDERER_TARGET_CHANGED ||
					renderer_status == TE4_RENDERER_INVALID_STATE ||
					renderer_status == TE4_RENDERER_UNSUPPORTED) &&
					!context_failed;
				if (renderer_status != TE4_RENDERER_UNSUPPORTED || context_failed) {
					renderer_report_surface_texture_error(
						can_degrade ? "legacy FBO PNG readback (degrading)" :
							"legacy FBO PNG readback",
						renderer_status, &renderer_error);
				}
				if (!can_degrade || renderer_status != TE4_RENDERER_UNSUPPORTED) {
					if (!can_degrade)
						exit_engine = TRUE;
					free(rgba_image);
					free(row_pointers);
					free(image);
					png_destroy_write_struct(&png_ptr, &info_ptr);
					luaL_pushresult(&B); lua_pop(L, 1);
					return 0;
				}
			}
		}
	}
	free(rgba_image);
	if (!renderer_rows_top_down) {
		if (!renderer_has_native_gl()) {
			free(row_pointers);
			free(image);
			png_destroy_write_struct(&png_ptr, &info_ptr);
			luaL_pushresult(&B); lua_pop(L, 1);
			return 0;
		}
		tglBindTexture(GL_TEXTURE_2D, fbo->textures[0]);
		renderer_mark_legacy_texture_unit(0,
			"FBO readback texture state");
		glPixelStorei(GL_PACK_ALIGNMENT, 1);
		glGetTexImage(GL_TEXTURE_2D, 0, GL_RGB, GL_UNSIGNED_BYTE,
			(GLvoid *)image);
	}

	for (row = 0; row < height; ++row) {
		row_pointers[row] = image +
			(renderer_rows_top_down ? row : height - 1u - row) *
			width * 3u;
	}

	png_set_rows(png_ptr, info_ptr, row_pointers);
	png_write_png(png_ptr, info_ptr, PNG_TRANSFORM_IDENTITY, NULL);

	png_destroy_write_struct(&png_ptr, &info_ptr);

	free(row_pointers);
	row_pointers = NULL;

	free(image);
	image = NULL;

	luaL_pushresult(&B);

	return 1;
}


static int fbo_texture_bind(lua_State *L)
{
	lua_fbo *fbo = (lua_fbo*)auxiliar_checkclass(L, "gl{fbo}", 1);
	int i = luaL_checknumber(L, 2);
	bool has_native_gl = renderer_has_native_gl();
	bool bound = false;

	if (i > 0)
	{
		if (multitexture_active && shaders_active)
		{
			if (has_native_gl) {
				tglActiveTexture(GL_TEXTURE0+i);
				tglBindTexture(GL_TEXTURE_2D, fbo->textures[0]);
				tglActiveTexture(GL_TEXTURE0);
			}
			bound = true;
		}
	}
	else
	{
		if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, fbo->textures[0]); }
		bound = true;
	}
	if (bound)
		renderer_sync_legacy_fbo_texture_unit(fbo,
			i > 0 ? (uint32_t)i : 0,
			"FBO texture binding state");

	return 0;
}

static int pause_anims_started = 0;
static int display_pause_anims(lua_State *L) {
	bool new_state = lua_toboolean(L, 1);
	if (new_state == anims_paused) return 0;

	if (new_state) {
		anims_paused = TRUE;
		pause_anims_started = SDL_GetTicks();
	} else {
		anims_paused = FALSE;
		frame_tick_paused_time += SDL_GetTicks() - pause_anims_started;
	}
	printf("[DISPLAY] Animations paused: %d\n", anims_paused);
	return 0;
}

static int gl_get_max_texture_size(lua_State *L) {
	if (!renderer_has_native_gl())
		lua_pushnumber(L, max_texture_size > 0 ? max_texture_size : 16384);
	else
		lua_pushnumber(L, max_texture_size);
	return 1;
}

/**************************************************************
 * Vertex Objects
 **************************************************************/

static void update_vertex_size(lua_vertexes *vx, int size) {
	if (size <= vx->size) return;
	vx->size = size;
	vx->vertices = realloc(vx->vertices, 2 * sizeof(GLfloat) * size);
	vx->colors = realloc(vx->colors, 4 * sizeof(GLfloat) * size);
	vx->textures = realloc(vx->textures, 2 * sizeof(GLfloat) * size);
}

static int gl_new_vertex(lua_State *L) {
	int size = lua_tonumber(L, 1);
	if (!size) size = 4;
	lua_vertexes *vx = (lua_vertexes*)lua_newuserdata(L, sizeof(lua_vertexes));
	auxiliar_setclass(L, "gl{vertexes}", -1);

	vx->size = vx->nb = 0;
	vx->vertices = NULL; vx->colors = NULL; vx->textures = NULL;
	update_vertex_size(vx, size);

	return 1;
}

static int gl_free_vertex(lua_State *L) {
	lua_vertexes *vx = (lua_vertexes*)auxiliar_checkclass(L, "gl{vertexes}", 1);

	if (vx->size > 0) {
		free(vx->vertices);
		free(vx->colors);
		free(vx->textures);
	}

	lua_pushnumber(L, 1);
	return 1;
}

static int gl_vertex_add(lua_State *L) {
	lua_vertexes *vx = (lua_vertexes*)auxiliar_checkclass(L, "gl{vertexes}", 1);
	float x = luaL_checknumber(L, 2);
	float y = luaL_checknumber(L, 3);
	float u = luaL_checknumber(L, 4);
	float v = luaL_checknumber(L, 5);
	float r = luaL_checknumber(L, 6);
	float g = luaL_checknumber(L, 7);
	float b = luaL_checknumber(L, 8);
	float a = luaL_checknumber(L, 9);

	if (vx->nb + 1 > vx->size) update_vertex_size(vx, vx->nb + 1);

	vx->vertices[vx->nb * 2 + 0] = x;
	vx->vertices[vx->nb * 2 + 1] = y;

	vx->textures[vx->nb * 2 + 0] = u;
	vx->textures[vx->nb * 2 + 1] = v;
	
	vx->colors[vx->nb * 4 + 0] = r;
	vx->colors[vx->nb * 4 + 1] = g;
	vx->colors[vx->nb * 4 + 2] = b;
	vx->colors[vx->nb * 4 + 3] = a;

	lua_pushnumber(L, vx->nb++);
	return 1;
}

static int gl_vertex_add_quad(lua_State *L) {
	lua_vertexes *vx = (lua_vertexes*)auxiliar_checkclass(L, "gl{vertexes}", 1);
	float r = luaL_checknumber(L, 2);
	float g = luaL_checknumber(L, 3);
	float b = luaL_checknumber(L, 4);
	float a = luaL_checknumber(L, 5);

	lua_pushnumber(L, 1); lua_gettable(L, 6); float x1 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 2); lua_gettable(L, 6); float y1 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 3); lua_gettable(L, 6); float u1 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 4); lua_gettable(L, 6); float v1 = luaL_checknumber(L, -1); lua_pop(L, 1);

	lua_pushnumber(L, 1); lua_gettable(L, 7); float x2 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 2); lua_gettable(L, 7); float y2 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 3); lua_gettable(L, 7); float u2 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 4); lua_gettable(L, 7); float v2 = luaL_checknumber(L, -1); lua_pop(L, 1);

	lua_pushnumber(L, 1); lua_gettable(L, 8); float x3 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 2); lua_gettable(L, 8); float y3 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 3); lua_gettable(L, 8); float u3 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 4); lua_gettable(L, 8); float v3 = luaL_checknumber(L, -1); lua_pop(L, 1);

	lua_pushnumber(L, 1); lua_gettable(L, 9); float x4 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 2); lua_gettable(L, 9); float y4 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 3); lua_gettable(L, 9); float u4 = luaL_checknumber(L, -1); lua_pop(L, 1);
	lua_pushnumber(L, 4); lua_gettable(L, 9); float v4 = luaL_checknumber(L, -1); lua_pop(L, 1);

	if (vx->nb + 4 > vx->size) update_vertex_size(vx, vx->nb + 4);

	int i = vx->nb;
	vx->vertices[i * 2 + 0] = x1; vx->vertices[i * 2 + 1] = y1; vx->textures[i * 2 + 0] = u1; vx->textures[i * 2 + 1] = v1; i++;
	vx->vertices[i * 2 + 0] = x2; vx->vertices[i * 2 + 1] = y2; vx->textures[i * 2 + 0] = u2; vx->textures[i * 2 + 1] = v2; i++;
	vx->vertices[i * 2 + 0] = x3; vx->vertices[i * 2 + 1] = y3; vx->textures[i * 2 + 0] = u3; vx->textures[i * 2 + 1] = v3; i++;
	// vx->vertices[i * 2 + 0] = x1; vx->vertices[i * 2 + 1] = y1; vx->textures[i * 2 + 0] = u1; vx->textures[i * 2 + 1] = v1; i++;
	// vx->vertices[i * 2 + 0] = x3; vx->vertices[i * 2 + 1] = y3; vx->textures[i * 2 + 0] = u3; vx->textures[i * 2 + 1] = v3; i++;
	vx->vertices[i * 2 + 0] = x4; vx->vertices[i * 2 + 1] = y4; vx->textures[i * 2 + 0] = u4; vx->textures[i * 2 + 1] = v4; i++;
	
	for (i = vx->nb; i < vx->nb + 4; i++) {
		// printf("===c %d\n",i);
		vx->colors[i * 4 + 0] = r; vx->colors[i * 4 + 1] = g; vx->colors[i * 4 + 2] = b; vx->colors[i * 4 + 3] = a;
	}

	lua_pushnumber(L, vx->nb += 4);
	return 0;
}

static int gl_vertex_toscreen(lua_State *L) {
	lua_vertexes *vx = (lua_vertexes*)auxiliar_checkclass(L, "gl{vertexes}", 1);
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_texture_binding current_binding;
	const void *texture_identity = NULL;
	bool has_native_gl = renderer_has_native_gl();
	bool builtin_white = false;
	bool keep_current = false;
	bool renderer_submitted = false;
	if (!vx->nb) return 0;
	int x = luaL_checknumber(L, 2);
	int y = luaL_checknumber(L, 3);

	if (lua_isuserdata(L, 4))
	{
		GLuint *t = (GLuint*)auxiliar_checkclass(L, "gl{texture}", 4);
		texture_identity = t;
		if (has_native_gl) {
			renderer_legacy_exact_texture_bind_unit = 0u;
			tfglBindTexture(GL_TEXTURE_2D, *t);
			renderer_legacy_exact_texture_bind_unit = UINT32_MAX;
		}
		renderer_sync_legacy_texture_unit(t, 0, false);
	}
	else if (lua_toboolean(L, 4))
	{
		// Do nothing, we keep the currently bound texture
		keep_current = true;
	}
	else
	{
		if (has_native_gl) { tglBindTexture(GL_TEXTURE_2D, gl_tex_white); }
		renderer_mark_legacy_texture_unit(0,
			"private native white Texture bind");
		builtin_white = true;
	}

	float r = 1, g = 1, b = 1, a = 1;
	if (lua_isnumber(L, 5)) {
		r = luaL_checknumber(L, 5);
		g = luaL_checknumber(L, 5);
		b = luaL_checknumber(L, 5);
		a = luaL_checknumber(L, 5);
	}
	if (has_native_gl) { tglColor4f(r, g, b, a); }
	if (state)
		renderer_report_legacy_state_error("legacy vertex color",
			te4_renderer_legacy_state_set_color(state, r, g, b, a));
	if (has_native_gl) {
		glTranslatef(x, y, 0);
		glVertexPointer(2, GL_FLOAT, 0, vx->vertices);
		glColorPointer(4, GL_FLOAT, 0, vx->colors);
		glTexCoordPointer(2, GL_FLOAT, 0, vx->textures);
	}
	renderer_submitted = texture_identity &&
		renderer_try_legacy_texture_quad_batch(texture_identity, vx->vertices,
			vx->textures, vx->colors, (uint32_t)vx->nb, (float)x,
			(float)y);
	if (!renderer_submitted && keep_current &&
		renderer_legacy_current_identity_binding(&current_binding))
		renderer_submitted =
			renderer_try_legacy_resolved_texture_quad_batch(&current_binding,
				vx->vertices, vx->textures, vx->colors, (uint32_t)vx->nb,
				(float)x, (float)y);
	if (!renderer_submitted && builtin_white)
		renderer_submitted =
			renderer_try_legacy_custom_white_quad_batch(vx->vertices,
				vx->textures, vx->colors, (uint32_t)vx->nb, (float)x,
				(float)y);
	if (!renderer_submitted && builtin_white)
		renderer_submitted =
			renderer_try_legacy_vertex_color_quad_batch(vx->vertices,
				vx->textures, vx->colors, (uint32_t)vx->nb, (float)x,
				(float)y);
	if (!renderer_submitted && has_native_gl) { glDrawArrays(GL_QUADS, 0, vx->nb); }
	if (has_native_gl) glTranslatef(-x, -y, 0);
	return 0;
}

static int gl_counts_draws(lua_State *L) {
	lua_pushnumber(L, nb_draws);
	nb_draws = 0;
	return 1;
}

static const struct luaL_Reg displaylib[] =
{
	{"setTextBlended", set_text_aa},
	{"getTextBlended", get_text_aa},
	{"forceRedraw", sdl_redraw_screen},
	{"forceRedrawForScreenshot", sdl_redraw_screen_for_screenshot},
	{"redrawingForSavefileScreenshot", redrawing_for_savefile_screenshot},
	{"size", sdl_screen_size},
	{"windowPos", sdl_window_pos},
	{"getSafeArea", sdl_get_safe_area},
	{"getDisplayScale", sdl_get_display_scale},
	{"newFont", sdl_new_font},
	{"newSurface", sdl_new_surface},
	{"newTile", sdl_new_tile},
	{"newFBO", gl_new_fbo},
	{"newVO", gl_new_vertex},
	{"fboSupportsTransparency", gl_fbo_supports_transparency},
	{"newQuadratic", gl_new_quadratic},
	{"drawQuad", gl_draw_quad},
	{"drawQuadPart", gl_draw_quad_part},
	{"FBOActive", gl_fbo_is_active},
	{"safeMode", is_safe_mode},
	{"forceSafeMode", set_safe_mode},
	{"disableFBO", gl_fbo_disable},
	{"stringNextUTF", string_find_next_utf},
	{"breakTextAllCharacter", font_display_split_anywhere},
	{"getBreakTextAllCharacter", font_display_split_anywhere_get},
	{"drawStringNewSurface", sdl_surface_drawstring_newsurface},
	{"drawStringBlendedNewSurface", sdl_surface_drawstring_newsurface_aa},
	{"loadImage", sdl_load_image},
	{"loadImageMemory", sdl_load_image_mem},
	{"setWindowTitle", sdl_set_window_title},
	{"setWindowSize", sdl_set_window_size},
	{"setWindowSizeRequiresRestart", sdl_set_window_size_restart_check},
	{"setWindowPos", sdl_set_window_pos},
	{"getModesList", sdl_get_modes_list},
	{"getMaxRefreshRate", sdl_get_max_refresh_rate},
	{"setMouseCursor", sdl_set_mouse_cursor},
	{"setMouseDrag", sdl_set_mouse_cursor_drag},
	{"setGamma", sdl_set_gamma},
	{"pauseAnims", display_pause_anims},
	{"glTranslate", gl_translate},
	{"glScale", gl_scale},
	{"glRotate", gl_rotate},
	{"glPush", gl_push},
	{"glPop", gl_pop},
	{"glIdentity", gl_identity},
	{"glColor", gl_color},
	{"glMatrix", gl_matrix},
	{"glDepthTest", gl_depth_test},
	{"glScissor", gl_scissor},
	{"getScreenshot", sdl_get_png_screenshot},
	{"glMaxTextureSize", gl_get_max_texture_size},
	{"countDraws", gl_counts_draws},
	{NULL, NULL},
};

static const struct luaL_Reg sdl_surface_reg[] =
{
	{"__gc", sdl_free_surface},
	{"close", sdl_free_surface},
	{"erase", sdl_surface_erase},
	{"getSize", sdl_surface_get_size},
	{"getEmptyMargins", sdl_find_empty_margins},
	{"merge", sdl_surface_merge},
	{"toScreen", sdl_surface_toscreen},
	{"toScreenWithTexture", sdl_surface_toscreen_with_texture},
	{"updateTexture", sdl_surface_update_texture},
	{"putChar", lua_display_char},
	{"drawString", sdl_surface_drawstring},
	{"drawStringBlended", sdl_surface_drawstring_aa},
	{"alpha", sdl_surface_alpha},
	{"glTexture", sdl_surface_to_texture},
	{NULL, NULL},
};

static const struct luaL_Reg gl_vertexes_reg[] =
{
	{"__gc", gl_free_vertex},
	{"addPoint", gl_vertex_add},
	{"addQuad", gl_vertex_add_quad},
	{"toScreen", gl_vertex_toscreen},
	{NULL, NULL},
};

static const struct luaL_Reg sdl_texture_reg[] =
{
	{"__gc", sdl_free_texture},
	{"close", sdl_free_texture},
	{"toScreen", sdl_texture_toscreen},
	{"toScreenFull", sdl_texture_toscreen_full},
	{"toScreenPrecise", sdl_texture_toscreen_precise},
	{"toScreenHighlightHex", sdl_texture_toscreen_highlight_hex},
	{"makeOutline", sdl_texture_outline},
	{"toSurface", gl_texture_to_sdl},
	{"generateSDM", gl_texture_alter_sdm},
	{"bind", sdl_texture_bind},
	{NULL, NULL},
};

static const struct luaL_Reg sdl_font_reg[] =
{
	{"__gc", sdl_free_font},
	{"close", sdl_free_font},
	{"size", sdl_font_size},
	{"height", sdl_font_height},
	{"lineSkip", sdl_font_lineskip},
	{"setStyle", sdl_font_style},
	{"getStyle", sdl_font_style_get},
	{"draw", sdl_font_draw},
	{NULL, NULL},
};

static const struct luaL_Reg gl_fbo_reg[] =
{
	{"__gc", gl_free_fbo},
	{"toScreen", gl_fbo_toscreen},
	{"postEffects", gl_fbo_posteffects},
	{"bind", fbo_texture_bind},
	{"use", gl_fbo_use},
	{"png", gl_fbo_to_png},
	{NULL, NULL},
};

static const struct luaL_Reg gl_quadratic_reg[] =
{
	{"__gc", gl_free_quadratic},
	{"sphere", gl_quadratic_sphere},
	{NULL, NULL},
};

/******************************************************************
 ******************************************************************
 *                              RNG                               *
 ******************************************************************
 ******************************************************************/

static int rng_float(lua_State *L)
{
	float min = luaL_checknumber(L, 1);
	float max = luaL_checknumber(L, 2);
	if (min < max)
		lua_pushnumber(L, genrand_real(min, max));
	else
		lua_pushnumber(L, genrand_real(max, min));
	return 1;
}

static int rng_dice(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	int i, res = 0;
	for (i = 0; i < x; i++)
		res += 1 + rand_div(y);
	lua_pushnumber(L, res);
	return 1;
}

static int rng_range(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	if (x < y)
	{
		int res = x + rand_div(1 + y - x);
		lua_pushnumber(L, res);
	}
	else
	{
		int res = y + rand_div(1 + x - y);
		lua_pushnumber(L, res);
	}
	return 1;
}

static int rng_avg(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int y = luaL_checknumber(L, 2);
	int nb = 2;
	double res = 0;
	int i;
	if (lua_isnumber(L, 3)) nb = luaL_checknumber(L, 3);
	for (i = 0; i < nb; i++)
	{
		int r = x + rand_div(1 + y - x);
		res += r;
	}
	lua_pushnumber(L, res / (double)nb);
	return 1;
}

static int rng_call(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	if (lua_isnumber(L, 2))
	{
		int y = luaL_checknumber(L, 2);
		if (x < y)
		{
			int res = x + rand_div(1 + y - x);
			lua_pushnumber(L, res);
		}
		else
		{
			int res = y + rand_div(1 + x - y);
			lua_pushnumber(L, res);
		}
	}
	else
	{
		lua_pushnumber(L, rand_div(x));
	}
	return 1;
}

static int rng_seed(lua_State *L)
{
	int seed = luaL_checknumber(L, 1);
	if (seed>=0)
		init_gen_rand(seed);
	else
		init_gen_rand(time(NULL));
	return 0;
}

static int rng_chance(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	lua_pushboolean(L, rand_div(x) == 0);
	return 1;
}

static int rng_percent(lua_State *L)
{
	int x = luaL_checknumber(L, 1);
	int res = rand_div(100);
	lua_pushboolean(L, res < x);
	return 1;
}

/*
 * The number of entries in the "randnor_table"
 */
#define RANDNOR_NUM	256

/*
 * The standard deviation of the "randnor_table"
 */
#define RANDNOR_STD	64

/*
 * The normal distribution table for the "randnor()" function (below)
 */
static int randnor_table[RANDNOR_NUM] =
{
	206, 613, 1022, 1430, 1838, 2245, 2652, 3058,
	3463, 3867, 4271, 4673, 5075, 5475, 5874, 6271,
	6667, 7061, 7454, 7845, 8234, 8621, 9006, 9389,
	9770, 10148, 10524, 10898, 11269, 11638, 12004, 12367,
	12727, 13085, 13440, 13792, 14140, 14486, 14828, 15168,
	15504, 15836, 16166, 16492, 16814, 17133, 17449, 17761,
	18069, 18374, 18675, 18972, 19266, 19556, 19842, 20124,
	20403, 20678, 20949, 21216, 21479, 21738, 21994, 22245,

	22493, 22737, 22977, 23213, 23446, 23674, 23899, 24120,
	24336, 24550, 24759, 24965, 25166, 25365, 25559, 25750,
	25937, 26120, 26300, 26476, 26649, 26818, 26983, 27146,
	27304, 27460, 27612, 27760, 27906, 28048, 28187, 28323,
	28455, 28585, 28711, 28835, 28955, 29073, 29188, 29299,
	29409, 29515, 29619, 29720, 29818, 29914, 30007, 30098,
	30186, 30272, 30356, 30437, 30516, 30593, 30668, 30740,
	30810, 30879, 30945, 31010, 31072, 31133, 31192, 31249,

	31304, 31358, 31410, 31460, 31509, 31556, 31601, 31646,
	31688, 31730, 31770, 31808, 31846, 31882, 31917, 31950,
	31983, 32014, 32044, 32074, 32102, 32129, 32155, 32180,
	32205, 32228, 32251, 32273, 32294, 32314, 32333, 32352,
	32370, 32387, 32404, 32420, 32435, 32450, 32464, 32477,
	32490, 32503, 32515, 32526, 32537, 32548, 32558, 32568,
	32577, 32586, 32595, 32603, 32611, 32618, 32625, 32632,
	32639, 32645, 32651, 32657, 32662, 32667, 32672, 32677,

	32682, 32686, 32690, 32694, 32698, 32702, 32705, 32708,
	32711, 32714, 32717, 32720, 32722, 32725, 32727, 32729,
	32731, 32733, 32735, 32737, 32739, 32740, 32742, 32743,
	32745, 32746, 32747, 32748, 32749, 32750, 32751, 32752,
	32753, 32754, 32755, 32756, 32757, 32757, 32758, 32758,
	32759, 32760, 32760, 32761, 32761, 32761, 32762, 32762,
	32763, 32763, 32763, 32764, 32764, 32764, 32764, 32765,
	32765, 32765, 32765, 32766, 32766, 32766, 32766, 32767,
};


/*
 * Generate a random integer number of NORMAL distribution
 *
 * The table above is used to generate a psuedo-normal distribution,
 * in a manner which is much faster than calling a transcendental
 * function to calculate a true normal distribution.
 *
 * Basically, entry 64*N in the table above represents the number of
 * times out of 32767 that a random variable with normal distribution
 * will fall within N standard deviations of the mean.  That is, about
 * 68 percent of the time for N=1 and 95 percent of the time for N=2.
 *
 * The table above contains a "faked" final entry which allows us to
 * pretend that all values in a normal distribution are strictly less
 * than four standard deviations away from the mean.  This results in
 * "conservative" distribution of approximately 1/32768 values.
 *
 * Note that the binary search takes up to 16 quick iterations.
 */
static int rng_normal(lua_State *L)
{
	int mean = luaL_checknumber(L, 1);
	int stand = luaL_checknumber(L, 2);
	int tmp;
	int offset;

	int low = 0;
	int high = RANDNOR_NUM;

	/* Paranoia */
	if (stand < 1)
	{
		lua_pushnumber(L, mean);
		return 1;
	}

	/* Roll for probability */
	tmp = (int)rand_div(32768);

	/* Binary Search */
	while (low < high)
	{
		long mid = (low + high) >> 1;

		/* Move right if forced */
		if (randnor_table[mid] < tmp)
		{
			low = mid + 1;
		}

		/* Move left otherwise */
		else
		{
			high = mid;
		}
	}

	/* Convert the index into an offset */
	offset = (long)stand * (long)low / RANDNOR_STD;

	/* One half should be negative */
	if (rand_div(100) < 50)
	{
		lua_pushnumber(L, mean - offset);
		return 1;
	}

	/* One half should be positive */
	lua_pushnumber(L, mean + offset);
	return 1;
}

/*
 * Generate a random floating-point number of NORMAL distribution
 *
 * Uses the Box-Muller transform.
 *
 */
static int rng_normal_float(lua_State *L)
{
	static const double TWOPI = 6.2831853071795862;
	static bool stored = FALSE;
	static double z0;
	static double z1;
	double mean = luaL_checknumber(L, 1);
	double std = luaL_checknumber(L, 2);
	double u1;
	double u2;
	if (stored == FALSE)
	{
		u1 = genrand_real1();
		u2 = genrand_real1();
		u1 = sqrt(-2 * log(u1));
		z0 = u1 * cos(TWOPI * u2);
		z1 = u1 * sin(TWOPI * u2);
		lua_pushnumber(L, (z0*std)+mean);
		stored = TRUE;
	}
	else
	{
		lua_pushnumber(L, (z1*std)+mean);
		stored = FALSE;
	}
	return 1;
}

static const struct luaL_Reg rnglib[] =
{
	{"__call", rng_call},
	{"range", rng_range},
	{"avg", rng_avg},
	{"dice", rng_dice},
	{"seed", rng_seed},
	{"chance", rng_chance},
	{"percent", rng_percent},
	{"normal", rng_normal},
	{"normalFloat", rng_normal_float},
	{"float", rng_float},
	{NULL, NULL},
};


/******************************************************************
 ******************************************************************
 *                             Line                               *
 ******************************************************************
 ******************************************************************/
typedef struct {
	int stepx;
	int stepy;
	int e;
	int deltax;
	int deltay;
	int origx;
	int origy;
	int destx;
	int desty;
} line_data;

/* ********** bresenham line drawing ********** */
static int lua_line_init(lua_State *L)
{
	int xFrom = luaL_checknumber(L, 1);
	int yFrom = luaL_checknumber(L, 2);
	int xTo = luaL_checknumber(L, 3);
	int yTo = luaL_checknumber(L, 4);
	bool start_at_end = lua_toboolean(L, 5);

	line_data *data = (line_data*)lua_newuserdata(L, sizeof(line_data));
	auxiliar_setclass(L, "core{line}", -1);

	data->origx=xFrom;
	data->origy=yFrom;
	data->destx=xTo;
	data->desty=yTo;
	data->deltax=xTo - xFrom;
	data->deltay=yTo - yFrom;
	if ( data->deltax > 0 ) {
		data->stepx=1;
	} else if ( data->deltax < 0 ){
		data->stepx=-1;
	} else data->stepx=0;
	if ( data->deltay > 0 ) {
		data->stepy=1;
	} else if ( data->deltay < 0 ){
		data->stepy=-1;
	} else data->stepy = 0;
	if ( data->stepx*data->deltax > data->stepy*data->deltay ) {
		data->e = data->stepx*data->deltax;
		data->deltax *= 2;
		data->deltay *= 2;
	} else {
		data->e = data->stepy*data->deltay;
		data->deltax *= 2;
		data->deltay *= 2;
	}

	if (start_at_end)
	{
		data->origx=xTo;
		data->origy=yTo;
	}

	return 1;
}

static int lua_line_step(lua_State *L)
{
	line_data *data = (line_data*)auxiliar_checkclass(L, "core{line}", 1);
	bool dont_stop_at_end = lua_toboolean(L, 2);

	if ( data->stepx*data->deltax > data->stepy*data->deltay ) {
		if (!dont_stop_at_end && data->origx == data->destx ) return 0;
		data->origx+=data->stepx;
		data->e -= data->stepy*data->deltay;
		if ( data->e < 0) {
			data->origy+=data->stepy;
			data->e+=data->stepx*data->deltax;
		}
	} else {
		if (!dont_stop_at_end && data->origy == data->desty ) return 0;
		data->origy+=data->stepy;
		data->e -= data->stepx*data->deltax;
		if ( data->e < 0) {
			data->origx+=data->stepx;
			data->e+=data->stepy*data->deltay;
		}
	}
	lua_pushnumber(L, data->origx);
	lua_pushnumber(L, data->origy);
	return 2;
}

static int lua_free_line(lua_State *L)
{
	(void)auxiliar_checkclass(L, "core{line}", 1);
	lua_pushnumber(L, 1);
	return 1;
}

static const struct luaL_Reg linelib[] =
{
	{"new", lua_line_init},
	{NULL, NULL},
};

static const struct luaL_Reg line_reg[] =
{
	{"__gc", lua_free_line},
	{"__call", lua_line_step},
	{NULL, NULL},
};

/******************************************************************
 ******************************************************************
 *                            ZLIB                                *
 ******************************************************************
 ******************************************************************/

typedef struct te4_push_lstring_ctx {
	const char *buf;
	size_t len;
} te4_push_lstring_ctx;

static int te4_push_lstring_worker(lua_State *L)
{
	const te4_push_lstring_ctx *ctx =
		(const te4_push_lstring_ctx *)lua_touserdata(L, 1);
	lua_pushlstring(L, ctx->buf, ctx->len);
	return 1;
}

static int lua_zlib_compress(lua_State *L)
{
	size_t raw_len = 0;
	const char *data = luaL_checklstring(L, 1, &raw_len);
	if (raw_len > (size_t)UINT_MAX || raw_len > (size_t)ULONG_MAX)
		return 0;

	te4_push_lstring_ctx ctx = { NULL, 0 };
	if (!lua_checkstack(L, 2))
		return luaL_error(L, "out of memory");
	lua_pushcfunction(L, te4_push_lstring_worker);
	lua_pushlightuserdata(L, &ctx);

	z_stream zi;
	memset(&zi, 0, sizeof(zi));
	if (deflateInit2(&zi, Z_BEST_COMPRESSION, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY) != Z_OK)
	{
		lua_pop(L, 2);
		return 0;
	}

	uLong bound = deflateBound(&zi, (uLong)raw_len);
	size_t reslen = (size_t)bound;
	if ((uLong)reslen != bound || reslen > SIZE_MAX - 64u)
	{
		deflateEnd(&zi);
		lua_pop(L, 2);
		return 0;
	}
	reslen += 64u;
	char *res = (char *)malloc(reslen);
	if (!res)
	{
		deflateEnd(&zi);
		lua_pop(L, 2);
		return 0;
	}

	zi.next_in = (Bytef *)(const void *)data;
	zi.avail_in = (uInt)raw_len;

	int deflateStatus;
	do {
		if ((size_t)zi.total_out >= reslen)
		{
			if (reslen > SIZE_MAX / 2u)
			{
				deflateStatus = Z_MEM_ERROR;
				break;
			}
			size_t next_len = reslen * 2u;
			char *grown = (char *)realloc(res, next_len);
			if (!grown)
			{
				deflateStatus = Z_MEM_ERROR;
				break;
			}
			res = grown;
			reslen = next_len;
		}
		size_t avail = reslen - (size_t)zi.total_out;
		zi.next_out = (Bytef *)(res + zi.total_out);
		zi.avail_out = avail > (size_t)UINT_MAX ? (uInt)UINT_MAX : (uInt)avail;
		deflateStatus = deflate(&zi, Z_FINISH);
	}
	while (deflateStatus == Z_OK);

	size_t out_len = (size_t)zi.total_out;
	deflateEnd(&zi);

	if (deflateStatus != Z_STREAM_END)
	{
		free(res);
		lua_pop(L, 2);
		return 0;
	}

	ctx.buf = res;
	ctx.len = out_len;
	int rc = lua_pcall(L, 1, 1, 0);
	free(res);
	if (rc != 0)
		return lua_error(L);
	return 1;
}


static const struct luaL_Reg zliblib[] =
{
	{"compress", lua_zlib_compress},
	{NULL, NULL},
};

#ifdef __ANDROID__
/* Each closure selects one fixed no-argument Activity method. */
static const char *const save_flow_methods[] = {
	"hasPendingSaveImport", "hasPendingSaveRollback",
	"hasSaveImportPreview", "requestReviewSaveImport", NULL
};

static int game_save_flow_method(lua_State *L)
{
	int result = -1;
	lua_Integer index = lua_tointeger(L, lua_upvalueindex(1));
	if (index >= 0 && (size_t)index < sizeof(save_flow_methods) / sizeof(save_flow_methods[0]) - 1)
		result = te4_android_bool_result(save_flow_methods[index]);
	/* An unavailable snapshot must not look like a successful cancellation. */
	if (result < 0) lua_pushnil(L);
	else lua_pushboolean(L, result);
	return 1;
}
#endif

int luaopen_core(lua_State *L)
{
	auxiliar_newclass(L, "core{line}", line_reg);
	auxiliar_newclass(L, "gl{texture}", sdl_texture_reg);
	auxiliar_newclass(L, "gl{fbo}", gl_fbo_reg);
	auxiliar_newclass(L, "gl{quadratic}", gl_quadratic_reg);
	auxiliar_newclass(L, "gl{vertexes}", gl_vertexes_reg);
	auxiliar_newclass(L, "sdl{surface}", sdl_surface_reg);
	auxiliar_newclass(L, "sdl{font}", sdl_font_reg);
	luaL_openlib(L, "core.display", displaylib, 0);
	luaL_openlib(L, "core.mouse", mouselib, 0);
	luaL_openlib(L, "core.key", keylib, 0);
	luaL_openlib(L, "core.zlib", zliblib, 0);

	luaL_openlib(L, "core.game", gamelib, 0);
#ifdef __ANDROID__
	for (int i = 0; save_flow_methods[i]; ++i) {
		lua_pushinteger(L, i);
		lua_pushcclosure(L, game_save_flow_method, 1);
		lua_setfield(L, -2, save_flow_methods[i]);
	}
#endif
	lua_pushliteral(L, "VERSION");
	lua_pushnumber(L, TE4CORE_VERSION);
	lua_settable(L, -3);

	luaL_openlib(L, "rng", rnglib, 0);
	luaL_openlib(L, "bresenham", linelib, 0);

	lua_settop(L, 0);
	return 1;
}
