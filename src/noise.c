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
#include "types.h"
#include "script.h"
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "libtcod.h"
#include "core_lua.h"
#include "main.h"
#include "noise.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_surface_mirror.h"

extern bool shaders_active;

typedef struct
{
	TCOD_noise_t noise;
	int ndim;
} noise_t;

static int noise_new(lua_State *L)
{
	int ndim = luaL_checknumber(L, 1);
	float hurst = lua_isnumber(L, 2) ? luaL_checknumber(L, 2) : TCOD_NOISE_DEFAULT_HURST;
	float lacunarity = lua_isnumber(L, 3) ? luaL_checknumber(L, 3) : TCOD_NOISE_DEFAULT_LACUNARITY;

	noise_t *n = (noise_t*)lua_newuserdata(L, sizeof(noise_t));
	auxiliar_setclass(L, "noise{core}", -1);

	n->noise = TCOD_noise_new(ndim, hurst, lacunarity);
	n->ndim = ndim;

	return 1;
}

static int noise_free(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);

	TCOD_noise_delete(n->noise);

	lua_pushnumber(L, 1);
	return 1;
}

static int noise_simplex(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_simplex(n->noise, p));
	return 1;
}

static int noise_fbm_simplex(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_fbm_simplex(n->noise, p, octave));
	return 1;
}

static int noise_turbulence_simplex(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_turbulence_simplex(n->noise, p, octave));
	return 1;
}

static int noise_perlin(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_perlin(n->noise, p));
	return 1;
}

static int noise_fbm_perlin(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_fbm_perlin(n->noise, p, octave));
	return 1;
}

static int noise_turbulence_perlin(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_turbulence_perlin(n->noise, p, octave));
	return 1;
}

static int noise_wavelet(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_wavelet(n->noise, p));
	return 1;
}

static int noise_fbm_wavelet(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_fbm_wavelet(n->noise, p, octave));
	return 1;
}

static int noise_turbulence_wavelet(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	float p[4];
	int i;
	for (i = 0; i < n->ndim; i++) p[i] = luaL_checknumber(L, 2 + i);
	float octave = luaL_checknumber(L, 2 + i);

	lua_pushnumber(L, TCOD_noise_turbulence_wavelet(n->noise, p, octave));
	return 1;
}

#define BYTES_PER_TEXEL 3u
#define NOISE_MAX_TEXTURE_2D_DIM 16384
#define NOISE_MAX_TEXTURE_3D_DIM 2048
#define NOISE_MAX_TEXTURE_STACK_DEPTH 2048

static size_t noise_texel_offset(int x, int y, int z, int w, int h)
{
	return (((size_t)z * (size_t)h + (size_t)y) * (size_t)w + (size_t)x) *
		BYTES_PER_TEXEL;
}

static bool noise_read_dimension(lua_State *L, int index, int max_dim,
	int *out_dim)
{
	double value = luaL_checknumber(L, index);
	if (max_dim < 1 || !isfinite(value) || value < 1.0 ||
		value > (double)max_dim)
		return FALSE;
	*out_dim = (int)value;
	return TRUE;
}

static uint8_t noise_sample_byte(float value)
{
	if (!isfinite(value) || value <= 0.0f) return 0u;
	if (value >= 255.0f) return 255u;
	return (uint8_t)value;
}
/*
static int noise_texture2d(lua_State *L)
{
	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	int w = luaL_checknumber(L, 2);
	int h = luaL_checknumber(L, 3);
	float zoom = luaL_checknumber(L, 4);
	float x = luaL_checknumber(L, 5);
	float y = luaL_checknumber(L, 6);
	GLubyte *map = malloc(w * h * 3 * sizeof(GLubyte));

	float p[2];
	int i, j;
	for (i = 0; i < w; i++)
	{
		for (j = 0; j < h; j++)
		{
			p[0] = zoom * ((float)(i+x)) / w;
			p[1] = zoom * ((float)(j+y)) / h;
			float v = ((TCOD_noise_simplex(n->noise, p) + 1) / 2) * 255;
			map[TEXEL2(i, j)] = (GLubyte)v;
			map[TEXEL2(i, j)+1] = (GLubyte)v;
			map[TEXEL2(i, j)+2] = (GLubyte)v;
		}
	}

	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	auxiliar_setclass(L, "gl{texture}", -1);

	glGenTextures(1, t);
	glBindTexture(GL_TEXTURE_2D, *t);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
	glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB8, w, h, 0, GL_RGB, GL_UNSIGNED_BYTE, map);

	free(map);

	return 1;
}
*/
inline static float noise3d(noise_t *n, float x, float y, float z) ALWAYS_INLINE;
static float noise3d(noise_t *n, float x, float y, float z)
{
	float p[3];
	p[0] = x;
	p[1] = y;
	p[2] = z;
	return (TCOD_noise_simplex(n->noise, p) + 1) / 2;
}

// Source: http://web.archive.org/web/20070706003038/http://www.cs.cmu.edu/~mzucker/code/perlin-noise-math-faq.html
static float tilablenoise3d(noise_t *n, double ix, double iy, double iz, double w, double h, double d)
{
	double x = fmod(ix,w);
	double y = fmod(iy,h);
	double z = fmod(iz,d);

	w /= 2;
	h /= 2;
	d /= 2;
	x += w;
	y += h;
	z += d;

	return(( 	noise3d(n, x, y, z) * (w-x) * (h-y) * (d-z) +
			noise3d(n, x-w, y, z) * (x) * (h-y) * (d-z) +
			noise3d(n, x-w, y-h, z) * (x) * (y) * (d-z) +
			noise3d(n, x, y-h, z) * (w-x) * (y) * (d-z) +
			noise3d(n, x, y, z-d) * (w-x) * (h-y) * (z) +
			noise3d(n, x-w, y, z-d) * (x) * (h-y) * (z) +
			noise3d(n, x-w, y-h, z-d) * (x) * (y) * (z) +
			noise3d(n, x, y-h, z-d) * (w-x) * (y) * (z))/(w*h*d));
}

static bool noise_create_renderer_volume_companion(const void *owner_identity,
	int width, int height, int depth, const GLubyte *pixels)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_rgb8_volume_pixels source;
	te4_renderer_sampler_key sampler;
	te4_renderer_error error;
	te4_renderer_status status;
	size_t row_pitch;
	size_t slice_pitch;
	size_t byte_count;

	if (!mirror || !owner_identity || !pixels || width <= 0 || height <= 0 ||
		depth <= 0 || (size_t)width > SIZE_MAX / 3u)
		return FALSE;
	row_pitch = (size_t)width * 3u;
	if ((size_t)height > SIZE_MAX / row_pitch) return FALSE;
	slice_pitch = row_pitch * (size_t)height;
	if ((size_t)depth > SIZE_MAX / slice_pitch) return FALSE;
	byte_count = slice_pitch * (size_t)depth;
	memset(&source, 0, sizeof(source));
	source.width = (uint32_t)width;
	source.height = (uint32_t)height;
	source.depth = (uint32_t)depth;
	source.row_pitch = row_pitch;
	source.slice_pitch = slice_pitch;
	source.pixels = pixels;
	source.byte_count = byte_count;
	memset(&sampler, 0, sizeof(sampler));
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	status = te4_renderer_legacy_surface_mirror_create_rgb8_volume(mirror,
		owner_identity, &source, &sampler, &error);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] legacy noise volume companion creation failed (%s): %s%s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic",
			renderer_has_native_gl() ? "; native fallback remains available" : "");
		return FALSE;
	}
	return TRUE;
}

static bool noise_create_renderer_2d_companion(const void *owner_identity,
	int width, int height, const uint8_t *pixels)
{
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_sampler_key sampler;
	te4_renderer_error error;
	te4_renderer_status status;
	uint8_t *rgba;
	size_t texel_count;
	size_t row_pitch;
	size_t byte_count;
	size_t i;

	if (!mirror || !owner_identity || !pixels || width <= 0 || height <= 0 ||
		(size_t)width > SIZE_MAX / 4u)
		return FALSE;
	row_pitch = (size_t)width * 4u;
	if ((size_t)height > SIZE_MAX / row_pitch) return FALSE;
	texel_count = (size_t)width * (size_t)height;
	byte_count = row_pitch * (size_t)height;
	rgba = (uint8_t *)malloc(byte_count);
	if (!rgba) return FALSE;
	for (i = 0; i < texel_count; ++i) {
		rgba[i * 4u + 0u] = pixels[i * 3u + 0u];
		rgba[i * 4u + 1u] = pixels[i * 3u + 1u];
		rgba[i * 4u + 2u] = pixels[i * 3u + 2u];
		rgba[i * 4u + 3u] = 255u;
	}
	memset(&source, 0, sizeof(source));
	source.width = (uint32_t)width;
	source.height = (uint32_t)height;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = row_pitch;
	source.pixels = rgba;
	source.byte_count = byte_count;
	memset(&sampler, 0, sizeof(sampler));
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	status = te4_renderer_legacy_surface_mirror_create_texture(mirror,
		owner_identity, (uint32_t)width, (uint32_t)height, &source, &sampler,
		&error);
	free(rgba);
	if (status != TE4_RENDERER_OK) {
		fprintf(stderr,
			"[RENDERER] legacy noise 2D companion creation failed (%s): %s%s\n",
			te4_renderer_status_name(status),
			error.message[0] ? error.message : "no diagnostic",
			renderer_has_native_gl() ? "; native fallback remains available" : "");
		return FALSE;
	}
	return TRUE;
}

static void noise_sync_non_gl_unit0_2d(const void *owner_identity)
{
	te4_renderer_legacy_state_adapter *state = renderer_legacy_state();
	te4_renderer_legacy_surface_mirror *mirror =
		renderer_legacy_surface_mirror();
	te4_renderer_texture_binding binding;

	renderer_compat_legacy_texture_unit_invalidate(0u);
	if (!state) return;
	if (mirror && owner_identity &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			owner_identity, 0u, TE4_RENDERER_TEXTURE_2D, &binding))
		(void)te4_renderer_legacy_state_bind_texture(state, &binding);
	else
		(void)te4_renderer_legacy_state_mark_texture_unit_legacy_only(state,
			0u);
}

/*
 * Pad tightly packed RGB8 rows to 4-byte alignment for default native unpack
 * without mutating pixel-store state or altering companion mirror payloads.
 */
static size_t noise_aligned4_row_bytes(int width)
{
	size_t src_row = (size_t)width * BYTES_PER_TEXEL;
	return (src_row + 3u) & ~(size_t)3u;
}

static bool noise_alloc_aligned4_rgb8_scratch(int width, int height, int depth,
	uint8_t **out_scratch)
{
	size_t src_row;
	size_t dst_row;
	size_t rows;
	uint8_t *scratch;

	*out_scratch = NULL;
	if (width <= 0 || height <= 0 || depth <= 0 ||
		(size_t)width > SIZE_MAX / BYTES_PER_TEXEL)
		return FALSE;
	src_row = (size_t)width * BYTES_PER_TEXEL;
	if ((src_row & 3u) == 0u) return TRUE;
	if (src_row > SIZE_MAX - 3u) return FALSE;
	dst_row = noise_aligned4_row_bytes(width);
	if ((size_t)height > SIZE_MAX / (size_t)depth) return FALSE;
	rows = (size_t)height * (size_t)depth;
	if (rows > SIZE_MAX / dst_row) return FALSE;
	scratch = (uint8_t *)calloc(rows, dst_row);
	if (!scratch) return FALSE;
	*out_scratch = scratch;
	return TRUE;
}

static const void *noise_pack_aligned4_rgb8(const uint8_t *pixels, int width,
	int height, int depth, uint8_t *scratch)
{
	size_t src_row;
	size_t dst_row;
	size_t rows;
	size_t r;

	if (!scratch) return pixels;
	src_row = (size_t)width * BYTES_PER_TEXEL;
	dst_row = noise_aligned4_row_bytes(width);
	rows = (size_t)height * (size_t)depth;
	for (r = 0; r < rows; ++r)
		memcpy(scratch + r * dst_row, pixels + r * src_row, src_row);
	return scratch;
}

static int noise_texture3d(lua_State *L)
{
	if (!shaders_active) return 0;

	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	int w, h, d;
	bool has_native_gl = renderer_has_native_gl();
	if (!noise_read_dimension(L, 2, NOISE_MAX_TEXTURE_3D_DIM, &w) ||
		!noise_read_dimension(L, 3, NOISE_MAX_TEXTURE_3D_DIM, &h) ||
		!noise_read_dimension(L, 4, NOISE_MAX_TEXTURE_3D_DIM, &d) ||
		(size_t)w > SIZE_MAX / 3u ||
		(size_t)h > SIZE_MAX / ((size_t)w * 3u) ||
		(size_t)d > SIZE_MAX / ((size_t)w * (size_t)h * 3u))
		return 0;
	GLubyte *map = malloc((size_t)w * (size_t)h * (size_t)d * 3u * sizeof(GLubyte));
	if (!map) return 0;
	uint8_t *aligned = NULL;
	if (has_native_gl &&
		!noise_alloc_aligned4_rgb8_scratch(w, h, d, &aligned)) {
		free(map);
		return 0;
	}

	int i, j, k;
	for (i = 0; i < w; i++)
	{
		for (j = 0; j < h; j++)
		{
			for (k = 0; k < d; k++)
			{
				size_t off = noise_texel_offset(i, j, k, w, h);
				uint8_t b = noise_sample_byte(tilablenoise3d(n,
					(double)i * 4.0, (double)j * 4.0, (double)k * 4.0,
					(double)w * 4.0, (double)h * 4.0, (double)d * 4.0) * 255.0f);
				map[off] = b;
				map[off + 1u] = b;
				map[off + 2u] = b;
			}
		}
	}

	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*t = 0;
	auxiliar_setclass(L, "gl{texture}", -1);

	if (has_native_gl) {
		const void *upload = noise_pack_aligned4_rgb8(map, w, h, d, aligned);
		glGenTextures(1, t);
		tglBindTexture(GL_TEXTURE_3D, *t);
		glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_S, GL_REPEAT);
		glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_T, GL_REPEAT);
		glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_WRAP_R, GL_REPEAT);
		glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_3D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		glTexImage3D(GL_TEXTURE_3D, 0, GL_RGB8, w, h, d, 0, GL_RGB, GL_UNSIGNED_BYTE, upload);
		free(aligned);
	}
	bool companion_ok = noise_create_renderer_volume_companion(t, w, h, d, map);
	if (!has_native_gl) {
		renderer_compat_legacy_texture_unit_invalidate(0u);
		if (!companion_ok) {
			lua_pop(L, 1);
			free(map);
			return 0;
		}
	}

	free(map);
	return 1;
}

static int noise_texture2d(lua_State *L)
{
	if (!shaders_active) return 0;

	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	int w, h;
	bool has_native_gl = renderer_has_native_gl();
	if (!noise_read_dimension(L, 2, NOISE_MAX_TEXTURE_2D_DIM, &w) ||
		!noise_read_dimension(L, 3, NOISE_MAX_TEXTURE_2D_DIM, &h) ||
		(size_t)w > SIZE_MAX / 3u ||
		(size_t)h > SIZE_MAX / ((size_t)w * 3u))
		return 0;
	GLubyte *map = malloc((size_t)w * (size_t)h * 3u * sizeof(GLubyte));
	if (!map) return 0;
	uint8_t *aligned = NULL;
	if (has_native_gl &&
		!noise_alloc_aligned4_rgb8_scratch(w, h, 1, &aligned)) {
		free(map);
		return 0;
	}

	int i, j;
	for (i = 0; i < w; i++)
	{
		for (j = 0; j < h; j++)
		{
			size_t off = noise_texel_offset(i, j, 0, w, h);
			uint8_t b = noise_sample_byte(tilablenoise3d(n,
				(double)i * 4.0, (double)j * 4.0, 0.0,
				(double)w * 4.0, (double)h * 4.0, 4.0) * 255.0f);
			map[off] = b;
			map[off + 1u] = b;
			map[off + 2u] = b;
		}
	}

	GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
	*t = 0;
	auxiliar_setclass(L, "gl{texture}", -1);

	if (has_native_gl) {
		const void *upload = noise_pack_aligned4_rgb8(map, w, h, 1, aligned);
		glGenTextures(1, t);
		tglBindTexture(GL_TEXTURE_2D, *t);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB8, w, h, 0, GL_RGB, GL_UNSIGNED_BYTE, upload);
		free(aligned);
	}
	bool companion_ok = noise_create_renderer_2d_companion(t, w, h, map);
	if (!has_native_gl) {
		if (!companion_ok) {
			renderer_compat_legacy_texture_unit_invalidate(0u);
			lua_pop(L, 1);
			free(map);
			return 0;
		}
		noise_sync_non_gl_unit0_2d(t);
	}

	free(map);
	return 1;
}

static int noise_texture2dstack(lua_State *L)
{
	if (!shaders_active) return 0;

	noise_t *n = (noise_t*)auxiliar_checkclass(L, "noise{core}", 1);
	int w, h, d;
	bool has_native_gl = renderer_has_native_gl();
	if (!noise_read_dimension(L, 2, NOISE_MAX_TEXTURE_2D_DIM, &w) ||
		!noise_read_dimension(L, 3, NOISE_MAX_TEXTURE_2D_DIM, &h) ||
		!noise_read_dimension(L, 4, NOISE_MAX_TEXTURE_STACK_DEPTH, &d) ||
		(size_t)w > SIZE_MAX / 3u ||
		(size_t)h > SIZE_MAX / ((size_t)w * 3u))
		return 0;
	GLubyte *map = malloc((size_t)w * (size_t)h * 3u * sizeof(GLubyte));
	if (!map) return 0;
	uint8_t *aligned = NULL;
	if (has_native_gl &&
		!noise_alloc_aligned4_rgb8_scratch(w, h, 1, &aligned)) {
		free(map);
		return 0;
	}

	int k;
	lua_newtable(L);
	for (k = 0; k < d; k++)
	{
		int i, j;
		for (i = 0; i < w; i++)
		{
			for (j = 0; j < h; j++)
			{
				size_t off = noise_texel_offset(i, j, 0, w, h);
				uint8_t b = noise_sample_byte(tilablenoise3d(n,
					(double)i * 4.0, (double)j * 4.0, (double)k * 4.0,
					(double)w * 4.0, (double)h * 4.0, (double)d * 4.0) * 255.0f);
				map[off] = b;
				map[off + 1u] = b;
				map[off + 2u] = b;
			}
		}

		lua_pushnumber(L, k+1);
		GLuint *t = (GLuint*)lua_newuserdata(L, sizeof(GLuint));
		*t = 0;
		auxiliar_setclass(L, "gl{texture}", -1);
		lua_settable(L, -3);

		if (has_native_gl) {
			const void *upload = noise_pack_aligned4_rgb8(map, w, h, 1, aligned);
			glGenTextures(1, t);
			tglBindTexture(GL_TEXTURE_2D, *t);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_REPEAT);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
			glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
			glTexImage2D(GL_TEXTURE_2D, 0, GL_RGB8, w, h, 0, GL_RGB, GL_UNSIGNED_BYTE, upload);
		}
		bool companion_ok = noise_create_renderer_2d_companion(t, w, h, map);
		if (!has_native_gl) {
			if (!companion_ok) {
				te4_renderer_legacy_surface_mirror *mirror =
					renderer_legacy_surface_mirror();
				te4_renderer_legacy_state_adapter *state =
					renderer_legacy_state();
				te4_renderer_error ignored_error;
				int r;
				for (r = 0; r < k; ++r) {
					const void *prev;
					lua_rawgeti(L, -1, r + 1);
					prev = lua_touserdata(L, -1);
					if (mirror && prev) {
						te4_renderer_legacy_surface_view prev_view;
						if (te4_renderer_legacy_surface_mirror_lookup(mirror,
								prev, &prev_view)) {
							if (state)
								(void)te4_renderer_legacy_state_clear_texture(
									state, prev_view.view.texture);
							renderer_invalidate_legacy_native_texture_handle(
								prev_view.view.texture);
						}
						(void)te4_renderer_legacy_surface_mirror_remove(mirror,
							prev, &ignored_error);
					}
					lua_pop(L, 1);
				}
				renderer_compat_legacy_texture_unit_invalidate(0u);
				lua_pop(L, 1);
				free(aligned);
				free(map);
				return 0;
			}
			noise_sync_non_gl_unit0_2d(t);
		}
	}

	free(aligned);
	free(map);
	return 1;
}

static const struct luaL_Reg noiselib[] =
{
	{"new", noise_new},
	{NULL, NULL},
};

static const struct luaL_Reg noise_reg[] =
{
	{"__gc", noise_free},
	{"simplex", noise_simplex},
	{"fbm_simplex", noise_fbm_simplex},
	{"turbulence_simplex", noise_turbulence_simplex},
	{"perlin", noise_perlin},
	{"fbm_perlin", noise_fbm_perlin},
	{"turbulence_perlin", noise_turbulence_perlin},
	{"wavelet", noise_wavelet},
	{"fbm_wavelet", noise_fbm_wavelet},
	{"turbulence_wavelet", noise_turbulence_wavelet},
	{"makeTexture2DStack", noise_texture2dstack},
	{"makeTexture2D", noise_texture2d},
	{"makeTexture3D", noise_texture3d},
	{NULL, NULL},
};

int luaopen_noise(lua_State *L)
{
	auxiliar_newclass(L, "noise{core}", noise_reg);
	luaL_openlib(L, "core.noise", noiselib, 0);
	lua_pop(L, 1);
	return 1;
}
