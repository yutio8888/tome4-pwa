#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "glew.h"
#include "tSDL.h"

#include "renderer/backend/opengl/opengl_backend.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_map_target.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer_compat/sdl_surface_upload.h"
#include "renderer/geometry.h"
#include "renderer/render_target.h"
#include "renderer/renderer.h"
#include "renderer/renderer_draw.h"
#include "renderer/shader.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"
#include "renderer/texture.h"

typedef struct pixel_rect {
	uint32_t left;
	uint32_t top;
	uint32_t right;
	uint32_t bottom;
} pixel_rect;

static void report_renderer_failure(const char *operation,
	te4_renderer_status status,
	const te4_renderer_error *error)
{
	fprintf(stderr, "PIXELTEST FAIL: %s (%s): %s\n", operation,
		te4_renderer_status_name(status),
		error && error->message[0] ? error->message : "no diagnostic");
}

static void set_quad(te4_renderer_legacy_quad *quad,
	const pixel_rect *rect,
	float red,
	float green,
	float blue)
{
	uint32_t vertex;

	memset(quad, 0, sizeof(*quad));
	quad->position[0][0] = (float)rect->left;
	quad->position[0][1] = (float)rect->top;
	quad->position[1][0] = (float)rect->left;
	quad->position[1][1] = (float)rect->bottom;
	quad->position[2][0] = (float)rect->right;
	quad->position[2][1] = (float)rect->bottom;
	quad->position[3][0] = (float)rect->right;
	quad->position[3][1] = (float)rect->top;
	quad->uv[0][0] = 0.0f;
	quad->uv[0][1] = 0.0f;
	quad->uv[1][0] = 0.0f;
	quad->uv[1][1] = 1.0f;
	quad->uv[2][0] = 1.0f;
	quad->uv[2][1] = 1.0f;
	quad->uv[3][0] = 1.0f;
	quad->uv[3][1] = 0.0f;
	for (vertex = 0; vertex < 4; ++vertex) {
		quad->color[vertex][0] = red;
		quad->color[vertex][1] = green;
		quad->color[vertex][2] = blue;
		quad->color[vertex][3] = 1.0f;
	}
}

static te4_renderer_status queue_quad(te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_handle pipeline,
	uint32_t width,
	uint32_t height,
	const pixel_rect *rect,
	float red,
	float green,
	float blue,
	const pixel_rect *scissor,
	const te4_renderer_texture_binding *texture_binding,
	te4_renderer_error *error)
{
	te4_renderer_legacy_quad legacy;
	te4_renderer_triangle_quad triangles;
	te4_renderer_draw_desc draw;
	te4_renderer_status status;

	set_quad(&legacy, rect, red, green, blue);
	te4_renderer_legacy_quad_to_triangles(&legacy, &triangles);
	memset(&draw, 0, sizeof(draw));
	draw.target = target;
	draw.pipeline = pipeline;
	draw.vertices = triangles.vertices;
	draw.vertex_count = 4;
	draw.indices = triangles.indices;
	draw.index_count = 6;
	status = te4_renderer_draw_state_2d(width, height, &draw.state);
	if (status != TE4_RENDERER_OK) return status;
	if (scissor) {
		draw.state.scissor_enabled = TE4_RENDERER_TRUE;
		draw.state.scissor.x = scissor->left;
		draw.state.scissor.y = scissor->top;
		draw.state.scissor.width = scissor->right - scissor->left;
		draw.state.scissor.height = scissor->bottom - scissor->top;
	}
	if (texture_binding) {
		draw.texture_binding_count = 1;
		draw.texture_bindings[0] = *texture_binding;
	}
	return te4_renderer_context_draw_indexed(context, &draw, error);
}

static int point_in_rect(uint32_t x, uint32_t y,
	const pixel_rect *rect)
{
	return x >= rect->left && x < rect->right &&
		y >= rect->top && y < rect->bottom;
}

static const uint8_t compat_initial_colors[2][3][3] = {
	{ { 32, 0, 0 }, { 64, 0, 0 }, { 96, 0, 0 } },
	{ { 128, 0, 0 }, { 160, 0, 0 }, { 192, 0, 0 } },
};

static const uint8_t compat_update_colors[2][3][3] = {
	{ { 255, 0, 255 }, { 0, 255, 255 }, { 255, 128, 0 } },
	{ { 64, 64, 64 }, { 255, 255, 255 }, { 0, 255, 0 } },
};

static SDL_Surface *create_compat_rgb24_surface(
	const uint8_t colors[2][3][3])
{
	SDL_Surface *surface;
	uint32_t x;
	uint32_t y;

	surface = SDL_CreateSurface(3, 2, SDL_PIXELFORMAT_RGB24);
	if (!surface) return NULL;
	for (y = 0; y < 2; ++y) {
		for (x = 0; x < 3; ++x) {
			SDL_Rect pixel = { (int)x, (int)y, 1, 1 };
			uint32_t color = SDL_MapSurfaceRGB(surface,
				colors[y][x][0], colors[y][x][1], colors[y][x][2]);
			if (!SDL_FillSurfaceRect(surface, &pixel, color)) {
				SDL_DestroySurface(surface);
				return NULL;
			}
		}
	}
	return surface;
}

static uint32_t nearest_texel(uint32_t coordinate,
	uint32_t span,
	uint32_t texel_count)
{
	return (uint32_t)(((uint64_t)coordinate * 2u + 1u) * texel_count /
		((uint64_t)span * 2u));
}

static void expected_compat_texel(uint32_t texture_x,
	uint32_t texture_y,
	uint8_t expected[4])
{
	memset(expected, 0, 4);
	if (texture_x >= 3 || texture_y >= 2) return;
	expected[0] = compat_update_colors[texture_y][texture_x][0];
	expected[1] = compat_update_colors[texture_y][texture_x][1];
	expected[2] = compat_update_colors[texture_y][texture_x][2];
	expected[3] = 255;
}

static size_t compare_compat_readback(const uint8_t *actual,
	const uint8_t colors[2][3][3],
	te4_renderer_pixel_format format)
{
	size_t mismatch_count = 0;
	uint32_t x;
	uint32_t y;

	for (y = 0; y < 2; ++y) {
		for (x = 0; x < 4; ++x) {
			uint8_t expected[4] = { 0, 0, 0, 0 };
			const uint8_t *pixel = actual + ((size_t)y * 4u + x) * 4u;
			if (x < 3) {
				if (format == TE4_RENDERER_PIXEL_RGBA8_UNORM) {
					expected[0] = colors[y][x][0];
					expected[1] = colors[y][x][1];
					expected[2] = colors[y][x][2];
				} else {
					expected[0] = colors[y][x][2];
					expected[1] = colors[y][x][1];
					expected[2] = colors[y][x][0];
				}
				expected[3] = 255;
			}
			if (memcmp(pixel, expected, sizeof(expected)) != 0) {
				fprintf(stderr,
					"PIXELTEST texture readback mismatch at (%u,%u): "
					"actual=%u,%u,%u,%u expected=%u,%u,%u,%u\n",
					x, y, pixel[0], pixel[1], pixel[2], pixel[3],
					expected[0], expected[1], expected[2], expected[3]);
				++mismatch_count;
			}
		}
	}
	return mismatch_count;
}

static uint64_t hash_pixels(const uint8_t *pixels, size_t byte_count)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	for (index = 0; index < byte_count; ++index) {
		hash ^= pixels[index];
		hash *= UINT64_C(1099511628211);
	}
	return hash;
}

static size_t compare_uniform_rgba8(const uint8_t *pixels,
	size_t pixel_count,
	const uint8_t expected[4])
{
	size_t mismatch_count = 0;
	size_t index;

	for (index = 0; index < pixel_count; ++index) {
		if (memcmp(pixels + index * 4u, expected, 4u) != 0)
			++mismatch_count;
	}
	return mismatch_count;
}

static size_t compare_legacy_fbo_sampling_alias(const uint8_t *pixels,
	uint32_t width,
	uint32_t height)
{
	size_t mismatch_count = 0;
	uint32_t x;
	uint32_t y;

	for (y = 0; y < height; ++y) {
		const uint8_t expected[4] = {
			y < height / 2u ? 0 : 255,
			0,
			y < height / 2u ? 255 : 0,
			255,
		};
		for (x = 0; x < width; ++x) {
			const uint8_t *pixel = pixels +
				((size_t)y * width + x) * 4u;

			if (memcmp(pixel, expected, sizeof(expected)) != 0) {
				if (mismatch_count < 8) {
					fprintf(stderr,
						"PIXELTEST legacy FBO sampling alias mismatch at "
						"top-left (%u,%u): actual=%u,%u,%u,%u "
						"expected=%u,%u,%u,%u\n",
						x, y, pixel[0], pixel[1], pixel[2], pixel[3],
						expected[0], expected[1], expected[2], expected[3]);
				}
				++mismatch_count;
			}
		}
	}
	return mismatch_count;
}

static int check_legacy_fbo_sampling_alias(
	te4_renderer_context *renderer)
{
	te4_renderer_legacy_fbo_companion *companion = NULL;
	te4_renderer_legacy_fbo_view source_view;
	te4_renderer_texture_binding sampling_binding;
	te4_renderer_texture_binding cached_binding;
	te4_renderer_render_target_info target_info;
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_handle source_pipeline = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { UINT64_C(9001), TE4_RENDERER_FALSE };
	te4_renderer_color clear = { 0.0f, 0.0f, 0.0f, 1.0f };
	pixel_rect top = { 0, 0, 4, 2 };
	pixel_rect bottom = { 0, 2, 4, 4 };
	te4_renderer_error error;
	te4_renderer_error ignored;
	te4_renderer_status status;
	uint8_t pixels[4u * 4u * 4u];
	int owner = 0;
	int result = 1;

	memset(&source_view, 0, sizeof(source_view));
	memset(&sampling_binding, 0, sizeof(sampling_binding));
	memset(&cached_binding, 0, sizeof(cached_binding));
	status = te4_renderer_legacy_fbo_companion_create(renderer, &companion,
		&error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_add(companion, &owner,
			4, 4, 1, &error);
	if (status == TE4_RENDERER_OK &&
		!te4_renderer_legacy_fbo_companion_lookup(companion, &owner,
			&source_view))
		status = TE4_RENDERER_INVALID_STATE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_render_target_info(renderer,
			source_view.target, &target_info);
	if (status == TE4_RENDERER_OK) {
		memset(&pipeline_desc, 0, sizeof(pipeline_desc));
		pipeline_desc.builtin_program =
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
		pipeline_desc.vertex_layout =
			TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
		pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
		pipeline_desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
		pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
		pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
		pipeline_desc.target = target_info.signature;
		status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
			"legacy FBO sampling source", &source_pipeline, &error);
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_begin(companion, &owner,
			&clear, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, source_view.target, source_pipeline,
			4, 4, &top, 1.0f, 0.0f, 0.0f, NULL, NULL, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, source_view.target, source_pipeline,
			4, 4, &bottom, 0.0f, 0.0f, 1.0f, NULL, NULL, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_end(companion, &owner,
			NULL, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_set_authoritative(
			companion, &owner, TE4_RENDERER_TRUE, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
			companion, &owner, 1, &sampling_binding, &error);
	memset(&readback, 0, sizeof(readback));
	memset(pixels, 0xa5, sizeof(pixels));
	readback.texture = sampling_binding.view.texture;
	readback.region.width = 4;
	readback.region.height = 4;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 4u * 4u;
	readback.slice_pitch = sizeof(pixels);
	readback.pixels = pixels;
	readback.byte_count = sizeof(pixels);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_texture(renderer, &readback,
			&error);
	if (status == TE4_RENDERER_OK &&
		compare_legacy_fbo_sampling_alias(pixels, 4, 4) != 0)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
			companion, &owner, 3, &cached_binding, &error);
	if (status == TE4_RENDERER_OK &&
		(sampling_binding.logical_unit != 1 ||
		 cached_binding.logical_unit != 3 ||
		 sampling_binding.view.uv_scale[0] != 1.0f ||
		 sampling_binding.view.uv_scale[1] != 1.0f ||
		 sampling_binding.view.uv_bias[0] != 0.0f ||
		 sampling_binding.view.uv_bias[1] != 0.0f ||
		 !te4_renderer_handle_equal(sampling_binding.view.texture,
			cached_binding.view.texture) ||
		 te4_renderer_handle_equal(sampling_binding.view.texture,
			source_view.color.view.texture)))
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_set_authoritative(
			companion, &owner, TE4_RENDERER_FALSE, &error);
	if (status == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_prepare_sampling_binding(companion,
			&owner, 1, &cached_binding, &error) != TE4_RENDERER_UNSUPPORTED)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status == TE4_RENDERER_OK) {
		printf("renderer OpenGL legacy-FBO sampling alias golden: ok "
			"(4x4, hash=%016llx)\n",
			(unsigned long long)hash_pixels(pixels, sizeof(pixels)));
		result = 0;
	} else {
		report_renderer_failure("legacy FBO sampling alias golden", status,
			&error);
	}

	if (te4_renderer_context_is_frame_active(renderer))
		(void)te4_renderer_context_end_frame(renderer, &ignored);
	if (!te4_renderer_handle_is_null(source_pipeline))
		(void)te4_renderer_context_destroy_pipeline(renderer, source_pipeline,
			&ignored);
	if (companion) {
		(void)te4_renderer_legacy_fbo_companion_remove(companion, &owner,
			&ignored);
		te4_renderer_legacy_fbo_companion_destroy(companion);
	}
	return result;
}

static size_t compare_legacy_fragcoord_rgba8(const uint8_t *pixels,
	uint32_t width,
	uint32_t height,
	const char *target_label)
{
	size_t mismatch_count = 0;
	uint32_t x;
	uint32_t y;

	for (y = 0; y < height; ++y) {
		float legacy_y = (float)height - ((float)y + 0.5f);
		for (x = 0; x < width; ++x) {
			const uint8_t *pixel = pixels +
				((size_t)y * width + x) * 4u;
			uint8_t expected[4] = {
				(uint8_t)(((float)x + 0.5f) >= (float)width * 0.5f ?
					255 : 0),
				(uint8_t)(legacy_y >= (float)height * 0.5f ? 255 : 0),
				255,
				255,
			};

			if (memcmp(pixel, expected, sizeof(expected)) != 0) {
				if (mismatch_count < 8) {
					fprintf(stderr,
						"PIXELTEST %s FragCoord mismatch at top-left (%u,%u): "
						"actual=%u,%u,%u,%u expected=%u,%u,%u,%u\n",
						target_label, x, y,
						pixel[0], pixel[1], pixel[2], pixel[3],
						expected[0], expected[1], expected[2], expected[3]);
				}
				++mismatch_count;
			}
		}
	}
	return mismatch_count;
}

static te4_renderer_status queue_custom_full_target_quad(
	te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_handle pipeline,
	te4_renderer_shader_draw_payload *payload,
	uint32_t width,
	uint32_t height,
	te4_renderer_error *error)
{
	pixel_rect rect = { 0, 0, width, height };
	te4_renderer_legacy_quad legacy_quad;
	te4_renderer_triangle_quad triangle_quad;
	te4_renderer_draw_desc draw;
	te4_renderer_status status;

	set_quad(&legacy_quad, &rect, 1.0f, 1.0f, 1.0f);
	te4_renderer_legacy_quad_to_triangles(&legacy_quad, &triangle_quad);
	memset(&draw, 0, sizeof(draw));
	draw.target = target;
	draw.pipeline = pipeline;
	draw.shader_payload = payload;
	draw.vertices = triangle_quad.vertices;
	draw.vertex_count = 4;
	draw.indices = triangle_quad.indices;
	draw.index_count = 6;
	status = te4_renderer_draw_state_2d(width, height, &draw.state);
	if (status != TE4_RENDERER_OK) return status;
	return te4_renderer_context_draw_indexed(context, &draw, error);
}

static te4_renderer_status queue_custom_bound_full_target_quad(
	te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_handle pipeline,
	te4_renderer_shader_draw_payload *payload,
	const te4_renderer_texture_binding *binding,
	uint32_t width,
	uint32_t height,
	te4_renderer_error *error)
{
	pixel_rect rect = { 0, 0, width, height };
	te4_renderer_legacy_quad legacy_quad;
	te4_renderer_triangle_quad triangle_quad;
	te4_renderer_draw_desc draw;
	te4_renderer_status status;

	if (!binding) return TE4_RENDERER_INVALID_ARGUMENT;
	set_quad(&legacy_quad, &rect, 1.0f, 1.0f, 1.0f);
	te4_renderer_legacy_quad_to_triangles(&legacy_quad, &triangle_quad);
	memset(&draw, 0, sizeof(draw));
	draw.target = target;
	draw.pipeline = pipeline;
	draw.shader_payload = payload;
	draw.vertices = triangle_quad.vertices;
	draw.vertex_count = 4;
	draw.indices = triangle_quad.indices;
	draw.index_count = 6;
	draw.texture_binding_count = 1;
	draw.texture_bindings[0] = *binding;
	status = te4_renderer_draw_state_2d(width, height, &draw.state);
	if (status != TE4_RENDERER_OK) return status;
	return te4_renderer_context_draw_indexed(context, &draw, error);
}

static size_t compare_golden(const uint8_t *actual,
	uint32_t width,
	uint32_t height,
	const pixel_rect *red_rect,
	const pixel_rect *green_rect,
	const pixel_rect *blue_scissor,
	const pixel_rect *texture_rect,
	const pixel_rect *compat_rect,
	const pixel_rect *compat_allocation_rect)
{
	size_t mismatch_count = 0;
	uint32_t read_y;
	uint32_t x;

	for (read_y = 0; read_y < height; ++read_y) {
		uint32_t logical_y = height - 1u - read_y;
		for (x = 0; x < width; ++x) {
			uint8_t expected[4] = { 0, 0, 0, 255 };
			const uint8_t *pixel = actual +
				((size_t)read_y * width + x) * 4;

			if (point_in_rect(x, logical_y, red_rect))
				expected[0] = 255;
			if (point_in_rect(x, logical_y, green_rect)) {
				expected[0] = 0;
				expected[1] = 255;
			}
			if (point_in_rect(x, logical_y, blue_scissor)) {
				expected[0] = 0;
				expected[1] = 0;
				expected[2] = 255;
			}
			if (point_in_rect(x, logical_y, texture_rect)) {
				uint32_t texture_x = (x - texture_rect->left) * 2u /
					(texture_rect->right - texture_rect->left);
				uint32_t texture_y = (logical_y - texture_rect->top) * 2u /
					(texture_rect->bottom - texture_rect->top);
				expected[0] = (texture_x == 0 || texture_y == 1) ?
					255 : 0;
				expected[1] = (texture_x == 1 || texture_y == 1) ?
					255 : 0;
				expected[2] = texture_x == 1 && texture_y == 1 ?
					255 : 0;
			}
			if (point_in_rect(x, logical_y, compat_rect)) {
				uint32_t texture_x = nearest_texel(
					x - compat_rect->left,
					compat_rect->right - compat_rect->left, 3);
				uint32_t texture_y = nearest_texel(
					logical_y - compat_rect->top,
					compat_rect->bottom - compat_rect->top, 2);
				expected_compat_texel(texture_x, texture_y, expected);
			}
			if (point_in_rect(x, logical_y, compat_allocation_rect)) {
				uint32_t texture_x = nearest_texel(
					x - compat_allocation_rect->left,
					compat_allocation_rect->right -
						compat_allocation_rect->left, 4);
				uint32_t texture_y = nearest_texel(
					logical_y - compat_allocation_rect->top,
					compat_allocation_rect->bottom -
						compat_allocation_rect->top, 2);
				expected_compat_texel(texture_x, texture_y, expected);
			}
			if (memcmp(pixel, expected, sizeof(expected)) != 0) {
				if (mismatch_count < 8) {
					fprintf(stderr,
						"PIXELTEST mismatch at logical (%u,%u): "
						"actual=%u,%u,%u,%u expected=%u,%u,%u,%u\n",
						x, logical_y,
						pixel[0], pixel[1], pixel[2], pixel[3],
						expected[0], expected[1], expected[2],
						expected[3]);
				}
				++mismatch_count;
			}
		}
	}
	return mismatch_count;
}

static size_t compare_offscreen_target(const uint8_t *actual,
	uint32_t width,
	uint32_t height,
	const pixel_rect *top_rect,
	const pixel_rect *bottom_rect)
{
	size_t mismatch_count = 0;
	uint32_t x;
	uint32_t y;

	for (y = 0; y < height; ++y) {
		for (x = 0; x < width; ++x) {
			uint8_t expected[4] = { 0, 0, 0, 255 };
			const uint8_t *pixel = actual +
				((size_t)y * width + x) * 4u;

			if (point_in_rect(x, y, top_rect)) expected[0] = 255;
			if (point_in_rect(x, y, bottom_rect)) {
				expected[0] = 0;
				expected[2] = 255;
			}
			if (memcmp(pixel, expected, sizeof(expected)) != 0) {
				if (mismatch_count < 8) {
					fprintf(stderr,
						"PIXELTEST offscreen mismatch at logical (%u,%u): "
						"actual=%u,%u,%u,%u expected=%u,%u,%u,%u\n",
						x, y, pixel[0], pixel[1], pixel[2], pixel[3],
						expected[0], expected[1], expected[2], expected[3]);
				}
				++mismatch_count;
			}
		}
	}
	return mismatch_count;
}

static int check_shader_program_materialization(
	te4_renderer_context *renderer, int inject_api_error)
{
	static const char vertex_source[] =
		"varying vec2 tomeUV; void main() { "
		"gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex; "
		"tomeUV = gl_MultiTexCoord0.xy; }";
	static const char fragment_source[] =
		"varying vec2 tomeUV; uniform sampler2D tex; uniform vec4 tint; "
		"uniform float weights[2]; void main() { "
		"gl_FragColor = texture2D(tex, tomeUV) * tint * weights[0] + "
		"vec4(weights[1], 0.0, 0.0, 0.0); }";
	static const char invalid_fragment_source[] =
		"void main() { gl_FragColor = vec4(; }";
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_stage_artifact *invalid_fragment = NULL;
	te4_renderer_shader_symbol_desc symbols[3];
	te4_renderer_shader_manifest_source_desc manifest_sources[2];
	te4_renderer_shader_manifest_define_desc manifest_define;
	te4_renderer_shader_manifest_desc manifest_desc;
	te4_renderer_shader_manifest_diagnostic manifest_diagnostic;
	te4_renderer_shader_manifest *defined_manifest = NULL;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *program_artifact = NULL;
	te4_renderer_shader_program_artifact *invalid_artifact = NULL;
	te4_renderer_shader_program_artifact *defined_artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_override payload_override;
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle invalid_program = te4_renderer_null_handle();
	te4_renderer_handle defined_program = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_binding binding;
	te4_renderer_legacy_quad legacy_quad;
	te4_renderer_triangle_quad triangle_quad;
	te4_renderer_draw_desc draw;
	te4_renderer_frame_desc frame = { 490, TE4_RENDERER_FALSE };
	te4_renderer_clear_desc clear;
	te4_renderer_window_readback_desc readback;
	pixel_rect rect = { 0, 0, 4, 4 };
	te4_renderer_error error;
	te4_renderer_status status;
	uint8_t white_pixel[4] = { 255, 255, 255, 255 };
	uint8_t pixels[4u * 4u * 4u];
	const uint8_t expected_blue[4] = { 0, 0, 255, 255 };
	float tint_current[4] = { 1.0f, 0.0f, 0.0f, 1.0f };
	float tint_reset[4] = { 0.0f, 0.0f, 1.0f, 1.0f };
	float tint_mutated[4] = { 0.0f, 1.0f, 0.0f, 1.0f };
	float weights_current[2] = { 0.25f, 0.0f };
	float weight_reset = 0.5f;
	float weight_override = 1.0f;
	uint32_t logical_unit = 0;
	uint32_t target_width = 0;
	uint32_t target_height = 0;
	int result = -1;

	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "r11b1-materialize.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = strlen(vertex_source);
	status = te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex);
	if (status != TE4_RENDERER_OK) goto cleanup;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "r11b1-materialize.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = strlen(fragment_source);
	status = te4_renderer_shader_stage_artifact_create(&stage_desc,
		&fragment);
	if (status != TE4_RENDERER_OK) goto cleanup;
	stage_desc.source_name = "r11b1-invalid.frag";
	stage_desc.source = invalid_fragment_source;
	stage_desc.source_size = strlen(invalid_fragment_source);
	status = te4_renderer_shader_stage_artifact_create(&stage_desc,
		&invalid_fragment);
	if (status != TE4_RENDERER_OK) goto cleanup;

	memset(manifest_sources, 0, sizeof(manifest_sources));
	manifest_sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	manifest_sources[0].source_name = "r11b1-materialize.vert";
	manifest_sources[0].source = vertex_source;
	manifest_sources[0].source_size = strlen(vertex_source);
	manifest_sources[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	manifest_sources[1].source_name = "r11b1-materialize.frag";
	manifest_sources[1].source = fragment_source;
	manifest_sources[1].source_size = strlen(fragment_source);
	manifest_define.name = "EXTERNAL_PROFILE_DEFINE";
	manifest_define.replacement = "1";
	memset(&manifest_desc, 0, sizeof(manifest_desc));
	manifest_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	manifest_desc.sources = manifest_sources;
	manifest_desc.source_count = 2;
	manifest_desc.defines = &manifest_define;
	manifest_desc.define_count = 1;
	status = te4_renderer_shader_manifest_create(&manifest_desc,
		&defined_manifest, &manifest_diagnostic);
	if (status != TE4_RENDERER_OK) goto cleanup;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "r12b-external-define-gate";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.manifest = defined_manifest;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&defined_artifact);
	if (status != TE4_RENDERER_OK) goto cleanup;
	status = te4_renderer_context_create_shader_program(renderer,
		defined_artifact, "r12b-external-define-gate", &defined_program,
		&error);
	if (status != TE4_RENDERER_UNSUPPORTED ||
		!te4_renderer_handle_is_null(defined_program) ||
		error.message[0] == '\0') {
		fprintf(stderr,
			"PIXELTEST FAIL: raw OpenGL materialization accepted unapplied external Shader defines\n");
		goto cleanup;
	}
	te4_renderer_shader_program_artifact_release(defined_artifact);
	defined_artifact = NULL;
	te4_renderer_shader_manifest_release(defined_manifest);
	defined_manifest = NULL;

	memset(symbols, 0, sizeof(symbols));
	symbols[0].name = "tex";
	symbols[0].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	symbols[0].array_length = 1;
	symbols[0].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[1].name = "tint";
	symbols[1].type = TE4_RENDERER_SHADER_VALUE_VEC4;
	symbols[1].array_length = 1;
	symbols[1].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[2].name = "weights";
	symbols[2].type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	symbols[2].array_length = 2;
	symbols[2].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "r11b1-materialize";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.symbols = symbols;
	program_desc.symbol_count = 3;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&program_artifact);
	if (status != TE4_RENDERER_OK) goto cleanup;
	program_desc.debug_label = "r11b1-invalid";
	program_desc.fragment_stage = invalid_fragment;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&invalid_artifact);
	if (status != TE4_RENDERER_OK) goto cleanup;

	/* Invalid pack alignment raises a real API error without changing
	 * pixel storage. The same invalid shader must now fail the context. */
	if (inject_api_error) glPixelStorei(GL_PACK_ALIGNMENT, 3);
	status = te4_renderer_context_create_shader_program(renderer,
		invalid_artifact, "r11b1-invalid", &invalid_program, &error);
	if (inject_api_error) {
		if (status == TE4_RENDERER_BACKEND_FAILURE &&
			te4_renderer_context_is_failed(renderer) &&
			te4_renderer_handle_is_null(invalid_program))
			result = 0;
		else
			report_renderer_failure("ShaderProgram native error classification", status, &error);
		goto cleanup;
	}
	if (status != TE4_RENDERER_UNSUPPORTED ||
		te4_renderer_context_is_failed(renderer) ||
		!te4_renderer_handle_is_null(invalid_program) ||
		error.message[0] == '\0') {
		if (status != TE4_RENDERER_UNSUPPORTED)
			report_renderer_failure("invalid ShaderProgram rollback", status,
				&error);
		else
			fprintf(stderr,
				"PIXELTEST FAIL: invalid ShaderProgram failed context, was published or lacked diagnostic\n");
		goto cleanup;
	}
	status = te4_renderer_context_create_shader_program(renderer,
		program_artifact, "r11b1-materialized", &program, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("ShaderProgram materialization", status,
			&error);
		goto cleanup;
	}
	memset(&pipeline_desc, 0, sizeof(pipeline_desc));
	pipeline_desc.shader_program = program;
	pipeline_desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	pipeline_desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline_desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
	status = te4_renderer_context_window_target_signature(renderer,
		&pipeline_desc.target);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_pipeline(renderer,
			&pipeline_desc, "r11b2a-program-dependency", &pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Pipeline dependency", status, &error);
		goto cleanup;
	}
	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 1;
	texture_desc.height = 1;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(renderer, &texture_desc,
		"r11b2b-white", &texture, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader texture creation", status,
			&error);
		goto cleanup;
	}
	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = 1;
	upload.region.height = 1;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = sizeof(white_pixel);
	upload.slice_pitch = sizeof(white_pixel);
	upload.pixels = white_pixel;
	upload.byte_count = sizeof(white_pixel);
	status = te4_renderer_context_upload_texture(renderer, &upload, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader texture upload", status,
			&error);
		goto cleanup;
	}
	status = te4_renderer_shader_instance_create(program_artifact, &instance);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_texture_unit_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&logical_unit, 1);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 1, 0, 1,
			tint_current, 4);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET, 1, 0, 1,
			tint_reset, 4);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 2, 0, 2,
			weights_current, 2);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET, 2, 0, 1,
			&weight_reset, 1);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader logical value setup", status,
			&error);
		goto cleanup;
	}
	memset(&payload_override, 0, sizeof(payload_override));
	payload_override.symbol_index = 2;
	payload_override.element_count = 1;
	payload_override.float_values = &weight_override;
	payload_override.float_value_count = 1;
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = instance;
	payload_desc.apply_reset_layer = TE4_RENDERER_TRUE;
	payload_desc.overrides = &payload_override;
	payload_desc.override_count = 1;
	status = te4_renderer_shader_draw_payload_create(&payload_desc, &payload);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader payload resolution", status,
			&error);
		goto cleanup;
	}
	status = te4_renderer_context_window_target_extent(renderer,
		&target_width, &target_height, &error);
	if (status != TE4_RENDERER_OK || target_width < 4 || target_height < 4) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("custom Shader target extent", status,
				&error);
		goto cleanup;
	}
	set_quad(&legacy_quad, &rect, 1.0f, 1.0f, 1.0f);
	te4_renderer_legacy_quad_to_triangles(&legacy_quad, &triangle_quad);
	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = 0;
	binding.view.texture = texture;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	memset(&draw, 0, sizeof(draw));
	draw.pipeline = pipeline;
	draw.shader_payload = payload;
	draw.vertices = triangle_quad.vertices;
	draw.vertex_count = 4;
	draw.indices = triangle_quad.indices;
	draw.index_count = 6;
	draw.texture_binding_count = 1;
	draw.texture_bindings[0] = binding;
	status = te4_renderer_draw_state_2d(target_width, target_height,
		&draw.state);
	memset(&clear, 0, sizeof(clear));
	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.a = 1.0f;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_clear(renderer, &clear, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_draw_indexed(renderer, &draw, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader draw submission", status,
			&error);
		goto cleanup;
	}
	status = te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 1, 0, 1,
		tint_mutated, 4);
	if (status != TE4_RENDERER_OK) goto cleanup;
	te4_renderer_shader_instance_destroy(instance);
	instance = NULL;
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	/* Program records and the command payload must not borrow artifacts. */
	te4_renderer_shader_program_artifact_release(invalid_artifact);
	invalid_artifact = NULL;
	te4_renderer_shader_program_artifact_release(program_artifact);
	program_artifact = NULL;
	te4_renderer_shader_stage_artifact_release(invalid_fragment);
	invalid_fragment = NULL;
	te4_renderer_shader_stage_artifact_release(fragment);
	fragment = NULL;
	te4_renderer_shader_stage_artifact_release(vertex);
	vertex = NULL;
	memset(pixels, 0xa5, sizeof(pixels));
	memset(&readback, 0, sizeof(readback));
	readback.target_width = target_width;
	readback.target_height = target_height;
	readback.region.width = 4;
	readback.region.height = 4;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 4u * 4u;
	readback.pixels = pixels;
	readback.byte_count = sizeof(pixels);
	status = te4_renderer_context_readback_window(renderer, &readback,
		&error);
	if (status == TE4_RENDERER_OK &&
		compare_uniform_rgba8(pixels, 4u * 4u, expected_blue) != 0)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader immutable pixel golden", status,
			&error);
		goto cleanup;
	}
	status = te4_renderer_context_destroy_shader_program(renderer, program,
		&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("retained ShaderProgram owner release", status,
			&error);
		goto cleanup;
	}
	program = te4_renderer_null_handle();
	status = te4_renderer_context_destroy_texture(renderer, texture, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Shader texture retirement", status,
			&error);
		goto cleanup;
	}
	texture = te4_renderer_null_handle();
	status = te4_renderer_context_destroy_pipeline(renderer, pipeline,
		&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("custom Pipeline retirement", status, &error);
		goto cleanup;
	}
	pipeline = te4_renderer_null_handle();
	printf("renderer OpenGL custom shader draw: ok (4x4, hash=%016llx; "
		"invalid rollback + immutable payload + logical sampler)\n",
		(unsigned long long)hash_pixels(pixels, sizeof(pixels)));
	result = 0;

cleanup:
	if (!te4_renderer_handle_is_null(pipeline))
		(void)te4_renderer_context_destroy_pipeline(renderer, pipeline,
			&error);
	if (!te4_renderer_handle_is_null(program))
		(void)te4_renderer_context_destroy_shader_program(renderer, program,
			&error);
	if (!te4_renderer_handle_is_null(defined_program))
		(void)te4_renderer_context_destroy_shader_program(renderer,
			defined_program, &error);
	if (!te4_renderer_handle_is_null(texture))
		(void)te4_renderer_context_destroy_texture(renderer, texture, &error);
	te4_renderer_shader_draw_payload_release(payload);
	te4_renderer_shader_instance_destroy(instance);
	te4_renderer_shader_program_artifact_release(invalid_artifact);
	te4_renderer_shader_program_artifact_release(program_artifact);
	te4_renderer_shader_program_artifact_release(defined_artifact);
	te4_renderer_shader_manifest_release(defined_manifest);
	te4_renderer_shader_stage_artifact_release(invalid_fragment);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
	return result;
}

static int check_sampler3d_texture_resources(
	te4_renderer_context *renderer)
{
	static const char vertex_source[] =
		"void main(void) { "
		"gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex; "
		"gl_TexCoord[0] = gl_MultiTexCoord0; }";
	static const char fragment_source[] =
		"uniform sampler3D volume; "
		"void main(void) { "
		"gl_FragColor = texture3D(volume, vec3(gl_TexCoord[0].xy, 0.75)); }";
	static const uint8_t slice_colors[2][4] = {
		{ 224, 32, 16, 255 },
		{ 0, 192, 64, 255 },
	};
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_symbol_desc symbol;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc texture_readback;
	te4_renderer_texture_binding binding;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_clear_desc clear;
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 492, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	te4_renderer_status status;
	uint8_t source_pixels[48];
	uint8_t observed_pixels[48];
	uint8_t window_pixels[4u * 4u * 4u];
	uint32_t target_width = 0;
	uint32_t target_height = 0;
	uint32_t logical_unit = 0;
	uint32_t slice;
	uint32_t row;
	uint32_t column;
	int result = -1;

	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "r13c-volume.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = sizeof(vertex_source) - 1u;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex);
	if (status != TE4_RENDERER_OK) goto cleanup;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "r13c-volume.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = sizeof(fragment_source) - 1u;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc,
		&fragment);
	if (status != TE4_RENDERER_OK) goto cleanup;
	memset(&symbol, 0, sizeof(symbol));
	symbol.name = "volume";
	symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
	symbol.array_length = 1;
	symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "r13c-volume";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.symbols = &symbol;
	program_desc.symbol_count = 1;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&artifact);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_shader_program(renderer, artifact,
			"r13c-volume", &program, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("sampler3D ShaderProgram", status, &error);
		goto cleanup;
	}
	memset(&pipeline_desc, 0, sizeof(pipeline_desc));
	pipeline_desc.shader_program = program;
	pipeline_desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	pipeline_desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline_desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
	status = te4_renderer_context_window_target_signature(renderer,
		&pipeline_desc.target);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
			"r13c-volume", &pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("sampler3D Pipeline", status, &error);
		goto cleanup;
	}
	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_3D;
	texture_desc.width = 2;
	texture_desc.height = 2;
	texture_desc.depth = 2;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(renderer, &texture_desc,
		"r13c-volume", &texture, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("3D Texture creation", status, &error);
		goto cleanup;
	}
	memset(source_pixels, 0xa5, sizeof(source_pixels));
	for (slice = 0; slice < 2; ++slice) {
		for (row = 0; row < 2; ++row) {
			for (column = 0; column < 2; ++column) {
				uint8_t *pixel = source_pixels + (size_t)slice * 28u +
					(size_t)row * 12u + (size_t)column * 4u;
				memcpy(pixel, slice_colors[slice], 4u);
			}
		}
	}
	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 2;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 28;
	upload.pixels = source_pixels;
	upload.byte_count = sizeof(source_pixels);
	status = te4_renderer_context_upload_texture(renderer, &upload, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("padded 3D Texture upload", status, &error);
		goto cleanup;
	}
	memset(observed_pixels, 0x5a, sizeof(observed_pixels));
	memset(&texture_readback, 0, sizeof(texture_readback));
	texture_readback.texture = texture;
	texture_readback.region.width = 2;
	texture_readback.region.height = 2;
	texture_readback.region.depth = 2;
	texture_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_readback.row_pitch = 12;
	texture_readback.slice_pitch = 28;
	texture_readback.pixels = observed_pixels;
	texture_readback.byte_count = sizeof(observed_pixels);
	status = te4_renderer_context_readback_texture(renderer,
		&texture_readback, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("3D Texture readback", status, &error);
		goto cleanup;
	}
	for (slice = 0; slice < 2; ++slice) {
		for (row = 0; row < 2; ++row) {
			for (column = 0; column < 2; ++column) {
				const uint8_t *pixel = observed_pixels +
					(size_t)slice * 28u + (size_t)row * 12u +
					(size_t)column * 4u;
				if (memcmp(pixel, slice_colors[slice], 4u) != 0) {
					fprintf(stderr,
						"PIXELTEST FAIL: 3D readback mismatch at (%u,%u,%u)\n",
						column, row, slice);
					goto cleanup;
				}
			}
		}
	}
	status = te4_renderer_shader_instance_create(artifact, &instance);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_texture_unit_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&logical_unit, 1);
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = instance;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_draw_payload_create(&payload_desc,
			&payload);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("sampler3D payload", status, &error);
		goto cleanup;
	}
	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = 0;
	binding.view.texture = texture;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	status = te4_renderer_context_window_target_extent(renderer,
		&target_width, &target_height, &error);
	if (status != TE4_RENDERER_OK || target_width < 4 || target_height < 4) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("sampler3D target extent", status, &error);
		goto cleanup;
	}
	memset(&clear, 0, sizeof(clear));
	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.a = 1.0f;
	status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_clear(renderer, &clear, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_custom_bound_full_target_quad(renderer,
			te4_renderer_null_handle(), pipeline, payload, &binding,
			target_width, target_height, &error);
	memset(window_pixels, 0, sizeof(window_pixels));
	memset(&window_readback, 0, sizeof(window_readback));
	window_readback.target_width = target_width;
	window_readback.target_height = target_height;
	window_readback.region.width = 4;
	window_readback.region.height = 4;
	window_readback.region.depth = 1;
	window_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	window_readback.row_pitch = 4u * 4u;
	window_readback.pixels = window_pixels;
	window_readback.byte_count = sizeof(window_pixels);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_window(renderer,
			&window_readback, &error);
	if (status == TE4_RENDERER_OK) {
		size_t mismatch_count = compare_uniform_rgba8(window_pixels,
			4u * 4u, slice_colors[1]);
		if (mismatch_count != 0) {
			fprintf(stderr,
				"PIXELTEST sampler3D mismatch: count=%zu first=%u,%u,%u,%u expected=%u,%u,%u,%u hash=%016llx\n",
				mismatch_count, window_pixels[0], window_pixels[1],
				window_pixels[2], window_pixels[3], slice_colors[1][0],
				slice_colors[1][1], slice_colors[1][2],
				slice_colors[1][3],
				(unsigned long long)hash_pixels(window_pixels,
					sizeof(window_pixels)));
			status = TE4_RENDERER_BACKEND_FAILURE;
		}
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("sampler3D pixel golden", status, &error);
		goto cleanup;
	}
	printf("renderer OpenGL sampler3D: ok (2x2x2 upload/readback; "
		"4x4 hash=%016llx)\n",
		(unsigned long long)hash_pixels(window_pixels,
			sizeof(window_pixels)));
	result = 0;

cleanup:
	if (renderer && te4_renderer_context_is_frame_active(renderer))
		(void)te4_renderer_context_end_frame(renderer, &error);
	if (!te4_renderer_handle_is_null(pipeline))
		(void)te4_renderer_context_destroy_pipeline(renderer, pipeline,
			&error);
	if (!te4_renderer_handle_is_null(texture))
		(void)te4_renderer_context_destroy_texture(renderer, texture, &error);
	if (!te4_renderer_handle_is_null(program))
		(void)te4_renderer_context_destroy_shader_program(renderer, program,
			&error);
	te4_renderer_shader_draw_payload_release(payload);
	te4_renderer_shader_instance_destroy(instance);
	te4_renderer_shader_program_artifact_release(artifact);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
	return result;
}

static int check_legacy_fragcoord_semantics(
	te4_renderer_context *renderer)
{
	static const char vertex_source[] =
		"#version 120\n"
		"void main(void) { "
		"gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex; }";
	static const char fragment_source[] =
		"#version 120\n"
		"uniform vec2 targetExtent; "
		"void main(void) { "
		"vec2 halfError = abs(fract(gl_FragCoord.xy) - vec2(0.5)); "
		"float halfPixel = 1.0 - step(0.01, max(halfError.x, halfError.y)); "
		"gl_FragColor = vec4("
		"step(targetExtent.x * 0.5, gl_FragCoord.x), "
		"step(targetExtent.y * 0.5, gl_FragCoord.y), halfPixel, 1.0); }";
	const uint32_t offscreen_width = 5;
	const uint32_t offscreen_height = 3;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_manifest_source_desc manifest_sources[2];
	te4_renderer_shader_manifest_desc manifest_desc;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_manifest_diagnostic manifest_diagnostic;
	te4_renderer_shader_normalized_program *normalized_program = NULL;
	te4_renderer_shader_normalizer_diagnostic normalizer_diagnostic;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *program_artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_payload *window_payload = NULL;
	te4_renderer_shader_draw_payload *offscreen_payload = NULL;
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle window_pipeline = te4_renderer_null_handle();
	te4_renderer_handle offscreen_pipeline = te4_renderer_null_handle();
	te4_renderer_handle color_texture = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_texture_desc texture_desc;
	te4_renderer_render_target_desc target_desc;
	te4_renderer_render_target_info target_info;
	te4_renderer_pass_desc pass;
	te4_renderer_clear_desc clear;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_texture_readback_desc texture_readback;
	te4_renderer_frame_desc frame = { 491, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	te4_renderer_status status;
	float target_extent[2];
	uint8_t *window_pixels = NULL;
	uint8_t offscreen_pixels[5u * 3u * 4u];
	size_t window_byte_count;
	uint32_t window_width = 0;
	uint32_t window_height = 0;
	int result = -1;

	status = te4_renderer_context_window_target_extent(renderer,
		&window_width, &window_height, &error);
	if (status != TE4_RENDERER_OK || window_width == 0 || window_height == 0 ||
		(size_t)window_width > SIZE_MAX / (size_t)window_height / 4u) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("legacy FragCoord window extent", status,
				&error);
		goto cleanup;
	}
	window_byte_count = (size_t)window_width * window_height * 4u;
	window_pixels = (uint8_t *)malloc(window_byte_count);
	if (!window_pixels) goto cleanup;

	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "r13b-fragcoord.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = sizeof(vertex_source) - 1u;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex);
	if (status != TE4_RENDERER_OK) goto cleanup;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "r13b-fragcoord.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = sizeof(fragment_source) - 1u;
	status = te4_renderer_shader_stage_artifact_create(&stage_desc, &fragment);
	if (status != TE4_RENDERER_OK) goto cleanup;

	memset(manifest_sources, 0, sizeof(manifest_sources));
	manifest_sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	manifest_sources[0].source_name = "r13b-fragcoord.vert";
	manifest_sources[0].source = vertex_source;
	manifest_sources[0].source_size = sizeof(vertex_source) - 1u;
	manifest_sources[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	manifest_sources[1].source_name = "r13b-fragcoord.frag";
	manifest_sources[1].source = fragment_source;
	manifest_sources[1].source_size = sizeof(fragment_source) - 1u;
	memset(&manifest_desc, 0, sizeof(manifest_desc));
	manifest_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	manifest_desc.sources = manifest_sources;
	manifest_desc.source_count = 2;
	memset(&manifest_diagnostic, 0, sizeof(manifest_diagnostic));
	status = te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
		&manifest_diagnostic);
	memset(&normalizer_diagnostic, 0, sizeof(normalizer_diagnostic));
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_normalize_program(manifest,
			&normalized_program, &normalizer_diagnostic);
	if (status != TE4_RENDERER_OK) {
		if (manifest_diagnostic.message[0])
			te4_renderer_error_set(&error, manifest_diagnostic.message);
		else if (normalizer_diagnostic.message[0])
			te4_renderer_error_set(&error, normalizer_diagnostic.message);
		goto cleanup;
	}
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "r13b-legacy-fragcoord";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.manifest = manifest;
	program_desc.normalized_program = normalized_program;
	status = te4_renderer_shader_program_artifact_create(&program_desc,
		&program_artifact);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_shader_program(renderer,
			program_artifact, "r13b-legacy-fragcoord", &program, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_create(program_artifact,
			&instance);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FragCoord ShaderProgram", status,
			&error);
		goto cleanup;
	}

	memset(&pipeline_desc, 0, sizeof(pipeline_desc));
	pipeline_desc.shader_program = program;
	pipeline_desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline_desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
	status = te4_renderer_context_window_target_signature(renderer,
		&pipeline_desc.target);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
			"r13b-fragcoord-window", &window_pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FragCoord window Pipeline", status,
			&error);
		goto cleanup;
	}

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = offscreen_width;
	texture_desc.height = offscreen_height;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	status = te4_renderer_context_create_texture(renderer, &texture_desc,
		"r13b-fragcoord-color", &color_texture, &error);
	memset(&target_desc, 0, sizeof(target_desc));
	target_desc.color_texture = color_texture;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_render_target(renderer,
			&target_desc, "r13b-fragcoord-target", &target, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_render_target_info(renderer, target,
			&target_info);
	if (status == TE4_RENDERER_OK) {
		pipeline_desc.target = target_info.signature;
		status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
			"r13b-fragcoord-offscreen", &offscreen_pipeline, &error);
	}
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FragCoord offscreen target", status,
			&error);
		goto cleanup;
	}

	target_extent[0] = (float)window_width;
	target_extent[1] = (float)window_height;
	status = te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
		target_extent, 2);
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = instance;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_draw_payload_create(&payload_desc,
			&window_payload);
	target_extent[0] = (float)offscreen_width;
	target_extent[1] = (float)offscreen_height;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			target_extent, 2);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_shader_draw_payload_create(&payload_desc,
			&offscreen_payload);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FragCoord immutable payloads", status,
			&error);
		goto cleanup;
	}

	memset(&clear, 0, sizeof(clear));
	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.a = 1.0f;
	status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_clear(renderer, &clear, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_custom_full_target_quad(renderer,
			te4_renderer_null_handle(), window_pipeline, window_payload,
			window_width, window_height, &error);
	memset(&window_readback, 0, sizeof(window_readback));
	memset(window_pixels, 0xa5, window_byte_count);
	window_readback.target_width = window_width;
	window_readback.target_height = window_height;
	window_readback.region.width = window_width;
	window_readback.region.height = window_height;
	window_readback.region.depth = 1;
	window_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	window_readback.row_pitch = (size_t)window_width * 4u;
	window_readback.pixels = window_pixels;
	window_readback.byte_count = window_byte_count;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_window(renderer,
			&window_readback, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK ||
		compare_legacy_fragcoord_rgba8(window_pixels, window_width,
			window_height, "window") != 0) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("legacy FragCoord window golden", status,
				&error);
		goto cleanup;
	}

	++frame.sequence;
	memset(&pass, 0, sizeof(pass));
	pass.target = target;
	pass.extent.width = offscreen_width;
	pass.extent.height = offscreen_height;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.clear_color.a = 1.0f;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_begin_pass(renderer, &pass, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_custom_full_target_quad(renderer, target,
			offscreen_pipeline, offscreen_payload, offscreen_width,
			offscreen_height, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_pass(renderer, &error);
	memset(&texture_readback, 0, sizeof(texture_readback));
	memset(offscreen_pixels, 0xa5, sizeof(offscreen_pixels));
	texture_readback.texture = color_texture;
	texture_readback.region.width = offscreen_width;
	texture_readback.region.height = offscreen_height;
	texture_readback.region.depth = 1;
	texture_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_readback.row_pitch = offscreen_width * 4u;
	texture_readback.slice_pitch = sizeof(offscreen_pixels);
	texture_readback.pixels = offscreen_pixels;
	texture_readback.byte_count = sizeof(offscreen_pixels);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_texture(renderer,
			&texture_readback, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK ||
		compare_legacy_fragcoord_rgba8(offscreen_pixels, offscreen_width,
			offscreen_height, "offscreen") != 0) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("legacy FragCoord offscreen golden", status,
				&error);
		goto cleanup;
	}

	printf("renderer OpenGL legacy FragCoord golden: ok "
		"(window=%ux%u/%016llx, offscreen=%ux%u/%016llx; "
		"bottom-left + half-pixel)\n",
		window_width, window_height,
		(unsigned long long)hash_pixels(window_pixels, window_byte_count),
		offscreen_width, offscreen_height,
		(unsigned long long)hash_pixels(offscreen_pixels,
			sizeof(offscreen_pixels)));
	result = 0;

cleanup:
	te4_renderer_shader_draw_payload_release(offscreen_payload);
	te4_renderer_shader_draw_payload_release(window_payload);
	te4_renderer_shader_instance_destroy(instance);
	if (!te4_renderer_handle_is_null(offscreen_pipeline))
		(void)te4_renderer_context_destroy_pipeline(renderer,
			offscreen_pipeline, &error);
	if (!te4_renderer_handle_is_null(window_pipeline))
		(void)te4_renderer_context_destroy_pipeline(renderer, window_pipeline,
			&error);
	if (!te4_renderer_handle_is_null(target))
		(void)te4_renderer_context_destroy_render_target(renderer, target,
			&error);
	if (!te4_renderer_handle_is_null(program))
		(void)te4_renderer_context_destroy_shader_program(renderer, program,
			&error);
	if (!te4_renderer_handle_is_null(color_texture))
		(void)te4_renderer_context_destroy_texture(renderer, color_texture,
			&error);
	te4_renderer_shader_program_artifact_release(program_artifact);
	te4_renderer_shader_normalized_program_release(normalized_program);
	te4_renderer_shader_manifest_destroy(manifest);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
	free(window_pixels);
	return result;
}

int main(void)
{
	SDL_Window *window = NULL;
	SDL_GLContext gl_context = NULL;
	SDL_Surface *texture_surface = NULL;
	SDL_Surface *compat_surface = NULL;
	SDL_Surface *readback_surface = NULL;
	te4_renderer_context *renderer = NULL;
	te4_renderer_legacy_fbo_companion *fbo_companion = NULL;
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope = NULL;
	te4_renderer_legacy_state_adapter *legacy_state = NULL;
	te4_renderer_legacy_surface_mirror *surface_mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *texture_draw_bridge = NULL;
	te4_renderer_handle pipeline = { 0 };
	te4_renderer_handle textured_pipeline = { 0 };
	te4_renderer_handle texture = { 0 };
	te4_renderer_handle offscreen_texture = { 0 };
	te4_renderer_handle offscreen_target = { 0 };
	te4_renderer_handle offscreen_pipeline = { 0 };
	te4_renderer_legacy_fbo_view companion_view;
	te4_renderer_backend_desc backend;
	te4_renderer_context_desc context_desc = { "pixel-golden" };
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_target_signature window_target_signature;
	te4_renderer_texture_upload_desc texture_upload;
	te4_renderer_texture_readback_desc texture_readback;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_texture_desc offscreen_texture_desc;
	te4_renderer_render_target_desc offscreen_target_desc;
	te4_renderer_pass_desc offscreen_pass;
	te4_renderer_legacy_map_layer map_layer;
	te4_renderer_texture_binding texture_binding;
	te4_renderer_texture_binding compat_binding;
	te4_renderer_texture_binding compat_allocation_binding;
	te4_renderer_legacy_surface_view texture_record;
	te4_renderer_legacy_surface_view compat_record;
	te4_renderer_legacy_texture_quad_desc compat_bridge_quad;
	te4_renderer_sampler_key texture_sampler;
	te4_renderer_sampler_key compat_sampler;
	te4_renderer_frame_desc frame = { 1, TE4_RENDERER_FALSE };
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_TRUE,
		1.0f,
	};
	te4_renderer_error error;
	te4_renderer_status status;
	pixel_rect red_rect;
	pixel_rect green_rect;
	pixel_rect full_rect;
	pixel_rect blue_scissor;
	pixel_rect texture_rect;
	pixel_rect compat_rect;
	pixel_rect compat_allocation_rect;
	pixel_rect offscreen_top_rect;
	pixel_rect offscreen_bottom_rect;
	pixel_rect offscreen_empty_rect;
	uint8_t texture_pixels[24] = {
		0, 0, 255, 255, 0, 255, 0, 255, 165, 165, 165, 165,
		255, 0, 0, 255, 255, 255, 255, 255, 165, 165, 165, 165,
	};
	uint8_t texture_patch[4] = { 255, 255, 0, 255 };
	uint8_t active_compat_readback[32];
	uint8_t patch_readback[4];
	uint8_t offscreen_midpass_readback[8u * 6u * 4u];
	uint8_t offscreen_readback[8u * 6u * 4u];
	uint8_t map_target_readback[8u * 6u * 4u];
	uint8_t companion_readback[5u * 4u * 4u];
	uint8_t scope_readback[4u * 2u * 4u];
	uint8_t companion_expected[4] = { 51, 102, 153, 255 };
	uint8_t *pixels = NULL;
	uint8_t *window_pixels = NULL;
	uint8_t *current_window_pixels = NULL;
	uint8_t *presented_window_pixels = NULL;
	uint32_t window_target_width = 0;
	uint32_t window_target_height = 0;
	int drawable_width;
	int drawable_height;
	size_t byte_count;
	size_t mismatches;
	int texture_owner = 0;
	int compat_owner = 0;
	int fbo_owner = 0;
	int fbo_scope_owner = 0;
	int result = 1;

	if (!SDL_Init(SDL_INIT_VIDEO)) {
		fprintf(stderr, "PIXELTEST FAIL: SDL init: %s\n", SDL_GetError());
		return 1;
	}
	(void)SDL_GL_SetAttribute(SDL_GL_RED_SIZE, 8);
	(void)SDL_GL_SetAttribute(SDL_GL_GREEN_SIZE, 8);
	(void)SDL_GL_SetAttribute(SDL_GL_BLUE_SIZE, 8);
	(void)SDL_GL_SetAttribute(SDL_GL_ALPHA_SIZE, 8);
	(void)SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
	(void)SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
	(void)SDL_GL_SetAttribute(SDL_GL_MULTISAMPLEBUFFERS, 0);
	(void)SDL_GL_SetAttribute(SDL_GL_MULTISAMPLESAMPLES, 0);
	window = SDL_CreateWindow("renderer-pixel-golden",
		64, 64, SDL_WINDOW_OPENGL | SDL_WINDOW_HIDDEN);
	if (!window) {
		fprintf(stderr, "PIXELTEST FAIL: window creation: %s\n",
			SDL_GetError());
		goto cleanup;
	}
	gl_context = SDL_GL_CreateContext(window);
	if (!gl_context || !SDL_GL_MakeCurrent(window, gl_context)) {
		fprintf(stderr, "PIXELTEST FAIL: GL context: %s\n", SDL_GetError());
		goto cleanup;
	}
	if (glewInit() != GLEW_OK) {
		fprintf(stderr, "PIXELTEST FAIL: GLEW initialization\n");
		goto cleanup;
	}
	SDL_GetWindowSizeInPixels(window, &drawable_width, &drawable_height);
	if (drawable_width < 32 || drawable_height < 32) {
		fprintf(stderr, "PIXELTEST FAIL: invalid drawable size %dx%d\n",
			drawable_width, drawable_height);
		goto cleanup;
	}
	backend = te4_renderer_opengl_backend_desc(window);
	status = te4_renderer_context_create_for_backend(&context_desc, &backend,
		&renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("context creation", status, &error);
		goto cleanup;
	}
	if (check_shader_program_materialization(renderer, 1) != 0)
		goto cleanup;
	te4_renderer_context_destroy(renderer);
	renderer = NULL;
	status = te4_renderer_context_create_for_backend(&context_desc, &backend,
		&renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("context recreation", status, &error);
		goto cleanup;
	}
	if (check_shader_program_materialization(renderer, 0) != 0)
		goto cleanup;
	if (check_sampler3d_texture_resources(renderer) != 0)
		goto cleanup;
	if (check_legacy_fragcoord_semantics(renderer) != 0)
		goto cleanup;
	status = te4_renderer_legacy_fbo_companion_create(renderer,
		&fbo_companion, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_add(fbo_companion,
			&fbo_owner, 5, 4, 1, &error);
	memset(&companion_view, 0, sizeof(companion_view));
	if (status == TE4_RENDERER_OK &&
		!te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
			&fbo_owner, &companion_view))
		status = TE4_RENDERER_INVALID_STATE;
	if (status == TE4_RENDERER_OK) {
		te4_renderer_color companion_clear = { 0.2f, 0.4f, 0.6f, 1.0f };
		te4_renderer_texture_readback_desc companion_observation;

		frame.sequence = 0;
		status = te4_renderer_context_begin_frame(renderer, &frame, &error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_fbo_companion_begin(fbo_companion,
				&fbo_owner, &companion_clear, &error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_fbo_companion_end(fbo_companion,
				&fbo_owner, NULL, &error);
		memset(&companion_observation, 0, sizeof(companion_observation));
		memset(companion_readback, 0xa5, sizeof(companion_readback));
		companion_observation.texture =
			companion_view.color.view.texture;
		companion_observation.region.width = 5;
		companion_observation.region.height = 4;
		companion_observation.region.depth = 1;
		companion_observation.destination_format =
			TE4_RENDERER_PIXEL_RGBA8_UNORM;
		companion_observation.row_pitch = 5u * 4u;
		companion_observation.slice_pitch = sizeof(companion_readback);
		companion_observation.pixels = companion_readback;
		companion_observation.byte_count = sizeof(companion_readback);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_readback_texture(renderer,
				&companion_observation, &error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_end_frame(renderer, &error);
		if (status == TE4_RENDERER_OK &&
			compare_uniform_rgba8(companion_readback, 5u * 4u,
				companion_expected) != 0)
			status = TE4_RENDERER_BACKEND_FAILURE;
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_remove(fbo_companion,
			&fbo_owner, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FBO companion golden", status,
			&error);
		goto cleanup;
	}
	printf("renderer OpenGL FBO companion golden: ok (5x4, hash=%016llx)\n",
		(unsigned long long)hash_pixels(companion_readback,
			sizeof(companion_readback)));
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	fbo_companion = NULL;
	if (check_legacy_fbo_sampling_alias(renderer) != 0)
		goto cleanup;
	status = te4_renderer_context_window_target_signature(renderer,
		&window_target_signature);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("window target signature", status, &error);
		goto cleanup;
	}
	status = te4_renderer_legacy_surface_mirror_create(renderer,
		&surface_mirror, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("Surface mirror creation", status, &error);
		goto cleanup;
	}
	status = te4_renderer_legacy_state_adapter_create(renderer,
		&legacy_state, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_texture_draw_bridge_create(renderer,
			surface_mirror, legacy_state, NULL, NULL, &texture_draw_bridge,
			&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy Texture draw bridge creation", status,
			&error);
		goto cleanup;
	}
	memset(&pipeline_desc, 0, sizeof(pipeline_desc));
	pipeline_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	pipeline_desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline_desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
	pipeline_desc.target = window_target_signature;
	status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
		"pixel-golden-vertex-color", &pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("pipeline creation", status, &error);
		goto cleanup;
	}
	pipeline_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
	status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
		"pixel-golden-textured-color", &textured_pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("textured pipeline creation", status, &error);
		goto cleanup;
	}

	memset(&offscreen_texture_desc, 0, sizeof(offscreen_texture_desc));
	offscreen_texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	offscreen_texture_desc.width = 8;
	offscreen_texture_desc.height = 6;
	offscreen_texture_desc.depth = 1;
	offscreen_texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	offscreen_texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	status = te4_renderer_context_create_texture(renderer,
		&offscreen_texture_desc, "pixel-golden-offscreen-color",
		&offscreen_texture, &error);
	memset(&offscreen_target_desc, 0, sizeof(offscreen_target_desc));
	offscreen_target_desc.color_texture = offscreen_texture;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_render_target(renderer,
			&offscreen_target_desc, "pixel-golden-offscreen-target",
			&offscreen_target, &error);
	pipeline_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	pipeline_desc.target.has_depth = TE4_RENDERER_FALSE;
	pipeline_desc.target.depth_format = TE4_RENDERER_FORMAT_UNDEFINED;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_create_pipeline(renderer, &pipeline_desc,
			"pixel-golden-offscreen-pipeline", &offscreen_pipeline, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("offscreen resource creation", status, &error);
		goto cleanup;
	}

	offscreen_top_rect.left = 1;
	offscreen_top_rect.top = 1;
	offscreen_top_rect.right = 7;
	offscreen_top_rect.bottom = 3;
	offscreen_bottom_rect.left = 2;
	offscreen_bottom_rect.top = 3;
	offscreen_bottom_rect.right = 6;
	offscreen_bottom_rect.bottom = 6;
	memset(&offscreen_empty_rect, 0, sizeof(offscreen_empty_rect));
	memset(&offscreen_pass, 0, sizeof(offscreen_pass));
	offscreen_pass.target = offscreen_target;
	offscreen_pass.extent.width = 8;
	offscreen_pass.extent.height = 6;
	offscreen_pass.color_load = TE4_RENDERER_CLEAR;
	offscreen_pass.color_store = TE4_RENDERER_STORE;
	offscreen_pass.clear_color.a = 1.0f;
	offscreen_pass.depth_load = TE4_RENDERER_DONT_CARE;
	offscreen_pass.depth_store = TE4_RENDERER_DISCARD;
	offscreen_pass.clear_depth = 1.0f;
	frame.sequence = 0;
	status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_begin_pass(renderer, &offscreen_pass,
			&error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, offscreen_target, offscreen_pipeline,
			8, 6, &offscreen_top_rect, 1.0f, 0.0f, 0.0f, NULL, NULL,
			&error);
	memset(&texture_readback, 0, sizeof(texture_readback));
	memset(offscreen_midpass_readback, 0xa5,
		sizeof(offscreen_midpass_readback));
	texture_readback.texture = offscreen_texture;
	texture_readback.region.width = 8;
	texture_readback.region.height = 6;
	texture_readback.region.depth = 1;
	texture_readback.destination_format =
		TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_readback.row_pitch = 8u * 4u;
	texture_readback.slice_pitch = sizeof(offscreen_midpass_readback);
	texture_readback.pixels = offscreen_midpass_readback;
	texture_readback.byte_count = sizeof(offscreen_midpass_readback);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_texture(renderer,
			&texture_readback, &error);
	if (status == TE4_RENDERER_OK &&
		compare_offscreen_target(offscreen_midpass_readback, 8, 6,
			&offscreen_top_rect, &offscreen_empty_rect) != 0)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, offscreen_target, offscreen_pipeline,
			8, 6, &offscreen_bottom_rect, 0.0f, 0.0f, 1.0f, NULL, NULL,
			&error);
	memset(&map_layer, 0, sizeof(map_layer));
	map_layer.texture.logical_unit = 0;
	map_layer.texture.view.texture = offscreen_texture;
	map_layer.texture.view.uv_scale[0] = 1.0f;
	map_layer.texture.view.uv_scale[1] = 1.0f;
	map_layer.texture.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	map_layer.texture.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	map_layer.texture.sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	map_layer.texture.sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	map_layer.texture.sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	map_layer.u1 = 1.0f;
	map_layer.v1 = 1.0f;
	memset(map_target_readback, 0xa5, sizeof(map_target_readback));
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_map_layers_to_rgba(renderer, 8, 6,
			&map_layer, 1, map_target_readback, 8u * 4u,
			sizeof(map_target_readback), NULL, &error);
	if (status == TE4_RENDERER_OK &&
		compare_offscreen_target(map_target_readback, 8, 6,
			&offscreen_top_rect, &offscreen_bottom_rect) != 0)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_pass(renderer, &error);
	memset(offscreen_readback, 0xa5, sizeof(offscreen_readback));
	texture_readback.slice_pitch = sizeof(offscreen_readback);
	texture_readback.pixels = offscreen_readback;
	texture_readback.byte_count = sizeof(offscreen_readback);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_readback_texture(renderer,
			&texture_readback, &error);
	if (status == TE4_RENDERER_OK &&
		compare_offscreen_target(offscreen_readback, 8, 6,
			&offscreen_top_rect, &offscreen_bottom_rect) != 0)
		status = TE4_RENDERER_BACKEND_FAILURE;
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_destroy_pipeline(renderer,
			offscreen_pipeline, &error);
	if (status == TE4_RENDERER_OK)
		offscreen_pipeline = te4_renderer_null_handle();
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_destroy_render_target(renderer,
			offscreen_target, &error);
	if (status == TE4_RENDERER_OK)
		offscreen_target = te4_renderer_null_handle();
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_destroy_texture(renderer,
			offscreen_texture, &error);
	if (status == TE4_RENDERER_OK)
		offscreen_texture = te4_renderer_null_handle();
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("offscreen pass/readback golden", status, &error);
		goto cleanup;
	}
	printf("renderer OpenGL offscreen golden: ok (8x6, hash=%016llx)\n",
		(unsigned long long)hash_pixels(offscreen_readback,
			sizeof(offscreen_readback)));
	frame.sequence = 1;

	texture_surface = SDL_CreateSurfaceFrom(2, 2, SDL_PIXELFORMAT_BGRA32,
		texture_pixels, 12);
	if (!texture_surface) {
		fprintf(stderr, "PIXELTEST FAIL: padded BGRA Surface: %s\n",
			SDL_GetError());
		goto cleanup;
	}
	memset(&texture_sampler, 0, sizeof(texture_sampler));
	texture_sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	texture_sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	texture_sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	texture_sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	texture_sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	status = te4_renderer_compat_create_surface_texture(surface_mirror,
		&texture_owner, texture_surface, 2, 2, &texture_sampler, &error);
	SDL_DestroySurface(texture_surface);
	texture_surface = NULL;
	memset(texture_pixels, 0, sizeof(texture_pixels));
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("idle SDL Surface upload", status, &error);
		goto cleanup;
	}
	if (!te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
		&texture_owner, &texture_record)) {
		fprintf(stderr,
			"PIXELTEST FAIL: BGRA Surface companion lookup failed\n");
		goto cleanup;
	}
	texture = texture_record.view.texture;
	compat_surface = create_compat_rgb24_surface(compat_initial_colors);
	if (!compat_surface) {
		fprintf(stderr, "PIXELTEST FAIL: RGB24 companion Surface: %s\n",
			SDL_GetError());
		goto cleanup;
	}
	memset(&compat_sampler, 0, sizeof(compat_sampler));
	compat_sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	compat_sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	compat_sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	compat_sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	compat_sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	status = te4_renderer_compat_create_surface_texture(surface_mirror,
		&compat_owner, compat_surface, 4, 2, &compat_sampler, &error);
	(void)SDL_FillSurfaceRect(compat_surface, NULL,
		SDL_MapSurfaceRGB(compat_surface, 0, 0, 0));
	SDL_DestroySurface(compat_surface);
	compat_surface = NULL;
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy companion creation", status, &error);
		goto cleanup;
	}
	if (te4_renderer_legacy_surface_mirror_count(surface_mirror) != 2 ||
		!te4_renderer_legacy_surface_mirror_lookup(surface_mirror,
			&compat_owner, &compat_record) ||
		compat_record.content_width != 3 ||
		compat_record.content_height != 2 ||
		compat_record.allocation_width != 4 ||
		compat_record.allocation_height != 2 ||
		compat_record.view.uv_scale[0] != 0.75f ||
		compat_record.view.uv_scale[1] != 1.0f) {
		fprintf(stderr,
			"PIXELTEST FAIL: companion registry lost POT/UV metadata\n");
		goto cleanup;
	}
	status = te4_renderer_compat_readback_surface_texture(surface_mirror,
		&compat_owner, &readback_surface, &error);
	if (status != TE4_RENDERER_OK || !readback_surface ||
		readback_surface->w != 4 || readback_surface->h != 2 ||
		readback_surface->pitch != 16 ||
		compare_compat_readback((const uint8_t *)readback_surface->pixels,
			compat_initial_colors, TE4_RENDERER_PIXEL_BGRA8_UNORM) != 0) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("idle Texture-to-Surface readback", status,
				&error);
		goto cleanup;
	}
	SDL_DestroySurface(readback_surface);
	readback_surface = NULL;

	/*
	 * Exercise the production scope rule against the real OpenGL backend:
	 * one default Texture producer is mirrored into an FBO companion, its
	 * unchanged native twin is accounted for, and only then may the companion
	 * become authoritative.
	 */
	status = te4_renderer_legacy_fbo_companion_create(renderer,
		&fbo_companion, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_scope_resolver_create(renderer,
			fbo_companion, &fbo_scope, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_add(fbo_companion,
			&fbo_scope_owner, 4, 2, 1, &error);
	if (status == TE4_RENDERER_OK) {
		te4_renderer_legacy_fbo_scope_disposition disposition;
		te4_renderer_legacy_fbo_scope_result scope_result;
		te4_renderer_legacy_fbo_view scope_view;
		te4_renderer_texture_readback_desc scope_observation;
		te4_renderer_color scope_clear = { 0.0f, 0.0f, 0.0f, 0.0f };
		te4_renderer_legacy_draw_result bridge_result;
		uint32_t vertex;

		frame.sequence = 1;
		status = te4_renderer_context_begin_frame(renderer, &frame, &error);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_fbo_scope_begin(fbo_scope,
				&fbo_scope_owner, &scope_clear, &disposition, &error);
		if (status == TE4_RENDERER_OK &&
			disposition != TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE)
			status = TE4_RENDERER_UNSUPPORTED;
		memset(&scope_view, 0, sizeof(scope_view));
		if (status == TE4_RENDERER_OK &&
			!te4_renderer_legacy_fbo_scope_current_view(fbo_scope,
				&scope_view))
			status = TE4_RENDERER_INVALID_STATE;
		memset(&compat_binding, 0, sizeof(compat_binding));
		compat_binding.view = compat_record.view;
		compat_binding.sampler = compat_record.sampler;
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_set_target(legacy_state,
				scope_view.target, 4, 2, 4.0f, 2.0f);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_bind_texture(legacy_state,
				&compat_binding);
		memset(&compat_bridge_quad, 0, sizeof(compat_bridge_quad));
		compat_bridge_quad.owner_identity = &compat_owner;
		compat_bridge_quad.quad.position[1][1] = 2.0f;
		compat_bridge_quad.quad.position[2][0] = 4.0f;
		compat_bridge_quad.quad.position[2][1] = 2.0f;
		compat_bridge_quad.quad.position[3][0] = 4.0f;
		compat_bridge_quad.quad.uv[1][1] = 1.0f;
		compat_bridge_quad.quad.uv[2][0] = 1.0f;
		compat_bridge_quad.quad.uv[2][1] = 1.0f;
		compat_bridge_quad.quad.uv[3][0] = 1.0f;
		for (vertex = 0; vertex < 4; ++vertex) {
			compat_bridge_quad.quad.color[vertex][0] = 1.0f;
			compat_bridge_quad.quad.color[vertex][1] = 1.0f;
			compat_bridge_quad.quad.color[vertex][2] = 1.0f;
			compat_bridge_quad.quad.color[vertex][3] = 1.0f;
		}
		bridge_result = status == TE4_RENDERER_OK ?
			te4_renderer_legacy_texture_draw_bridge_submit_quad(
				texture_draw_bridge, &compat_bridge_quad, &error) :
			TE4_RENDERER_LEGACY_DRAW_FAILED;
		if (status == TE4_RENDERER_OK &&
			bridge_result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED)
			status = TE4_RENDERER_BACKEND_FAILURE;
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_fbo_scope_note_resolved_draw(
				fbo_scope);
		if (status == TE4_RENDERER_OK)
			te4_renderer_legacy_fbo_scope_note_native_draw(fbo_scope);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_fbo_scope_end(fbo_scope,
				&fbo_scope_owner, NULL, &scope_result, &error);
		if (status == TE4_RENDERER_OK && !scope_result.authoritative)
			status = TE4_RENDERER_INVALID_STATE;
		memset(&scope_observation, 0, sizeof(scope_observation));
		memset(scope_readback, 0xa5, sizeof(scope_readback));
		scope_observation.texture = scope_view.color.view.texture;
		scope_observation.region.width = 4;
		scope_observation.region.height = 2;
		scope_observation.region.depth = 1;
		scope_observation.destination_format =
			TE4_RENDERER_PIXEL_RGBA8_UNORM;
		scope_observation.row_pitch = 4u * 4u;
		scope_observation.slice_pitch = sizeof(scope_readback);
		scope_observation.pixels = scope_readback;
		scope_observation.byte_count = sizeof(scope_readback);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_readback_texture(renderer,
				&scope_observation, &error);
		if (status == TE4_RENDERER_OK &&
			compare_compat_readback(scope_readback, compat_initial_colors,
				TE4_RENDERER_PIXEL_RGBA8_UNORM) != 0)
			status = TE4_RENDERER_BACKEND_FAILURE;
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_end_frame(renderer, &error);
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_legacy_fbo_companion_remove(fbo_companion,
			&fbo_scope_owner, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy FBO resolved scope golden", status,
			&error);
		goto cleanup;
	}
	printf("renderer OpenGL FBO resolved-scope golden: ok "
		"(4x2, hash=%016llx)\n",
		(unsigned long long)hash_pixels(scope_readback,
			sizeof(scope_readback)));
	te4_renderer_legacy_fbo_scope_resolver_destroy(fbo_scope);
	fbo_scope = NULL;
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	fbo_companion = NULL;
	frame.sequence = 2;

	status = te4_renderer_context_begin_frame(renderer, &frame, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_clear(renderer, &clear, &error);
	memset(&texture_upload, 0, sizeof(texture_upload));
	texture_upload.texture = texture;
	texture_upload.region.x = 0;
	texture_upload.region.y = 1;
	texture_upload.region.depth = 1;
	texture_upload.region.width = 1;
	texture_upload.region.height = 1;
	texture_upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_upload.row_pitch = sizeof(texture_patch);
	texture_upload.slice_pitch = sizeof(texture_patch);
	texture_upload.pixels = texture_patch;
	texture_upload.byte_count = sizeof(texture_patch);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_upload_texture(renderer,
			&texture_upload, &error);
	memset(texture_patch, 0, sizeof(texture_patch));
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("frame clear/upload", status, &error);
		goto cleanup;
	}
	compat_surface = create_compat_rgb24_surface(compat_update_colors);
	if (!compat_surface) {
		fprintf(stderr, "PIXELTEST FAIL: RGB24 update Surface: %s\n",
			SDL_GetError());
		goto cleanup;
	}
	status = te4_renderer_compat_update_surface_texture(surface_mirror,
		&compat_owner, compat_surface, &error);
	(void)SDL_FillSurfaceRect(compat_surface, NULL,
		SDL_MapSurfaceRGB(compat_surface, 0, 0, 0));
	SDL_DestroySurface(compat_surface);
	compat_surface = NULL;
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("legacy companion update", status, &error);
		goto cleanup;
	}
	memset(&texture_readback, 0, sizeof(texture_readback));
	memset(patch_readback, 0xa5, sizeof(patch_readback));
	texture_readback.texture = texture;
	texture_readback.region.y = 1;
	texture_readback.region.width = 1;
	texture_readback.region.height = 1;
	texture_readback.region.depth = 1;
	texture_readback.destination_format =
		TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_readback.row_pitch = sizeof(patch_readback);
	texture_readback.slice_pitch = sizeof(patch_readback);
	texture_readback.pixels = patch_readback;
	texture_readback.byte_count = sizeof(patch_readback);
	status = te4_renderer_context_readback_texture(renderer,
		&texture_readback, &error);
	if (status != TE4_RENDERER_OK || patch_readback[0] != 255 ||
		patch_readback[1] != 255 || patch_readback[2] != 0 ||
		patch_readback[3] != 255) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("active subregion readback", status,
				&error);
		else
			fprintf(stderr,
				"PIXELTEST FAIL: active subregion readback lost upload order\n");
		goto cleanup;
	}
	memset(&texture_readback, 0, sizeof(texture_readback));
	memset(active_compat_readback, 0xa5, sizeof(active_compat_readback));
	texture_readback.texture = compat_record.view.texture;
	texture_readback.region.width = 4;
	texture_readback.region.height = 2;
	texture_readback.region.depth = 1;
	texture_readback.destination_format =
		TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_readback.row_pitch = 16;
	texture_readback.slice_pitch = sizeof(active_compat_readback);
	texture_readback.pixels = active_compat_readback;
	texture_readback.byte_count = sizeof(active_compat_readback);
	status = te4_renderer_context_readback_texture(renderer,
		&texture_readback, &error);
	if (status != TE4_RENDERER_OK ||
		compare_compat_readback(active_compat_readback,
			compat_update_colors, TE4_RENDERER_PIXEL_RGBA8_UNORM) != 0) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("active Texture readback", status, &error);
		goto cleanup;
	}

	red_rect.left = (uint32_t)drawable_width / 8u;
	red_rect.top = (uint32_t)drawable_height / 8u;
	red_rect.right = (uint32_t)drawable_width * 3u / 8u;
	red_rect.bottom = (uint32_t)drawable_height * 3u / 8u;
	green_rect.left = (uint32_t)drawable_width * 5u / 8u;
	green_rect.top = (uint32_t)drawable_height * 5u / 8u;
	green_rect.right = (uint32_t)drawable_width * 7u / 8u;
	green_rect.bottom = (uint32_t)drawable_height * 7u / 8u;
	full_rect.left = 0;
	full_rect.top = 0;
	full_rect.right = (uint32_t)drawable_width;
	full_rect.bottom = (uint32_t)drawable_height;
	blue_scissor.left = (uint32_t)drawable_width / 16u;
	blue_scissor.top = (uint32_t)drawable_height / 16u;
	blue_scissor.right = (uint32_t)drawable_width * 3u / 16u;
	blue_scissor.bottom = (uint32_t)drawable_height * 3u / 16u;
	texture_rect.left = (uint32_t)drawable_width * 3u / 8u;
	texture_rect.top = (uint32_t)drawable_height * 3u / 8u;
	texture_rect.right = (uint32_t)drawable_width * 5u / 8u;
	texture_rect.bottom = (uint32_t)drawable_height * 5u / 8u;
	compat_rect.left = (uint32_t)drawable_width * 5u / 8u;
	compat_rect.top = (uint32_t)drawable_height / 8u;
	compat_rect.right = (uint32_t)drawable_width * 7u / 8u;
	compat_rect.bottom = (uint32_t)drawable_height * 3u / 8u;
	compat_allocation_rect.left = (uint32_t)drawable_width / 8u;
	compat_allocation_rect.top = (uint32_t)drawable_height * 5u / 8u;
	compat_allocation_rect.right = (uint32_t)drawable_width * 3u / 8u;
	compat_allocation_rect.bottom = (uint32_t)drawable_height * 7u / 8u;
	memset(&texture_binding, 0, sizeof(texture_binding));
	texture_binding.view = texture_record.view;
	texture_binding.sampler = texture_record.sampler;
	memset(&compat_binding, 0, sizeof(compat_binding));
	compat_binding.view = compat_record.view;
	compat_binding.sampler = compat_record.sampler;
	compat_allocation_binding = compat_binding;
	compat_allocation_binding.view.uv_scale[0] = 1.0f;
	compat_allocation_binding.view.uv_scale[1] = 1.0f;

	status = queue_quad(renderer, te4_renderer_null_handle(), pipeline,
		(uint32_t)drawable_width, (uint32_t)drawable_height,
		&red_rect, 1.0f, 0.0f, 0.0f, NULL, NULL, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, te4_renderer_null_handle(), pipeline,
			(uint32_t)drawable_width, (uint32_t)drawable_height,
			&green_rect, 0.0f, 1.0f, 0.0f, NULL, NULL, &error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, te4_renderer_null_handle(), pipeline,
			(uint32_t)drawable_width, (uint32_t)drawable_height,
			&full_rect, 0.0f, 0.0f, 1.0f, &blue_scissor, NULL,
			&error);
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, te4_renderer_null_handle(),
			textured_pipeline,
			(uint32_t)drawable_width, (uint32_t)drawable_height,
			&texture_rect, 1.0f, 1.0f, 1.0f, NULL,
			&texture_binding, &error);
	if (status == TE4_RENDERER_OK) {
		te4_renderer_legacy_draw_result bridge_result;

		memset(&compat_bridge_quad, 0, sizeof(compat_bridge_quad));
		compat_bridge_quad.owner_identity = &compat_owner;
		set_quad(&compat_bridge_quad.quad, &compat_rect,
			1.0f, 1.0f, 1.0f);
		compat_bridge_quad.quad.uv[1][1] = compat_record.view.uv_scale[1];
		compat_bridge_quad.quad.uv[2][0] = compat_record.view.uv_scale[0];
		compat_bridge_quad.quad.uv[2][1] = compat_record.view.uv_scale[1];
		compat_bridge_quad.quad.uv[3][0] = compat_record.view.uv_scale[0];
		status = te4_renderer_legacy_state_set_target(legacy_state,
			te4_renderer_null_handle(), (uint32_t)drawable_width,
			(uint32_t)drawable_height, (float)drawable_width,
			(float)drawable_height);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_state_bind_texture(legacy_state,
				&compat_binding);
		bridge_result = status == TE4_RENDERER_OK ?
			te4_renderer_legacy_texture_draw_bridge_submit_quad(
				texture_draw_bridge, &compat_bridge_quad, &error) :
			TE4_RENDERER_LEGACY_DRAW_FAILED;
		if (bridge_result != TE4_RENDERER_LEGACY_DRAW_SUBMITTED) {
			if (status == TE4_RENDERER_OK)
				status = TE4_RENDERER_BACKEND_FAILURE;
			report_renderer_failure("legacy Texture bridge quad", status,
				&error);
			goto cleanup;
		}
	}
	if (status == TE4_RENDERER_OK)
		status = queue_quad(renderer, te4_renderer_null_handle(),
			textured_pipeline,
			(uint32_t)drawable_width, (uint32_t)drawable_height,
			&compat_allocation_rect, 1.0f, 1.0f, 1.0f, NULL,
			&compat_allocation_binding, &error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_compat_release_surface_texture(surface_mirror,
			&compat_owner, &error);
	if (status == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_count(surface_mirror) != 1) {
		fprintf(stderr,
			"PIXELTEST FAIL: companion release left mirror metadata\n");
		goto cleanup;
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_compat_release_surface_texture(surface_mirror,
			&compat_owner, &error);
	if (status == TE4_RENDERER_OK) {
		status = te4_renderer_compat_release_surface_texture(surface_mirror,
			&texture_owner, &error);
		if (status == TE4_RENDERER_OK)
			texture = te4_renderer_null_handle();
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_destroy_pipeline(renderer, pipeline,
			&error);
	if (status == TE4_RENDERER_OK) {
		pipeline = te4_renderer_null_handle();
		status = te4_renderer_context_destroy_pipeline(renderer,
			textured_pipeline, &error);
		if (status == TE4_RENDERER_OK)
			textured_pipeline = te4_renderer_null_handle();
	}
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(renderer, &error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("indexed quad submission", status, &error);
		goto cleanup;
	}
	byte_count = (size_t)drawable_width * (size_t)drawable_height * 4u;
	pixels = (uint8_t *)malloc(byte_count);
	if (!pixels) {
		fprintf(stderr, "PIXELTEST FAIL: unable to allocate readback\n");
		goto cleanup;
	}
	glFinish();
	glPixelStorei(GL_PACK_ALIGNMENT, 1);
	glReadPixels(0, 0, drawable_width, drawable_height, GL_RGBA,
		GL_UNSIGNED_BYTE, pixels);
	mismatches = compare_golden(pixels, (uint32_t)drawable_width,
		(uint32_t)drawable_height, &red_rect, &green_rect, &blue_scissor,
		&texture_rect, &compat_rect, &compat_allocation_rect);
	if (mismatches != 0) {
		fprintf(stderr,
			"PIXELTEST FAIL: %zu pixels differ; actual hash=%016llx\n",
			mismatches,
			(unsigned long long)hash_pixels(pixels, byte_count));
		goto cleanup;
	}
	printf("renderer OpenGL pixel golden: ok (%dx%d, hash=%016llx)\n",
		drawable_width, drawable_height,
		(unsigned long long)hash_pixels(pixels, byte_count));

	memset(&window_readback, 0, sizeof(window_readback));
	status = te4_renderer_context_window_target_extent(renderer,
		&window_target_width, &window_target_height, &error);
	if (status != TE4_RENDERER_OK ||
		window_target_width != (uint32_t)drawable_width ||
		window_target_height != (uint32_t)drawable_height) {
		if (status != TE4_RENDERER_OK)
			report_renderer_failure("window target extent", status, &error);
		else
			fprintf(stderr,
				"PIXELTEST FAIL: window target extent changed to %ux%u\n",
				window_target_width, window_target_height);
		goto cleanup;
	}
	window_pixels = (uint8_t *)malloc(byte_count);
	if (!window_pixels) {
		fprintf(stderr,
			"PIXELTEST FAIL: unable to allocate window readback\n");
		goto cleanup;
	}
	window_readback.target_width = window_target_width;
	window_readback.target_height = window_target_height;
	window_readback.region.width = window_target_width;
	window_readback.region.height = window_target_height;
	window_readback.region.depth = 1;
	window_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	window_readback.row_pitch = (size_t)window_target_width * 4u;
	window_readback.pixels = window_pixels;
	window_readback.byte_count = byte_count;
	status = te4_renderer_context_readback_window(renderer, &window_readback,
		&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("window readback", status, &error);
		goto cleanup;
	}
	mismatches = 0;
	{
		uint32_t row;
		for (row = 0; row < window_target_height; ++row) {
			const uint8_t *raw_row = pixels +
				(size_t)(window_target_height - 1u - row) *
				window_readback.row_pitch;
			const uint8_t *renderer_row = window_pixels +
				(size_t)row * window_readback.row_pitch;
			if (memcmp(raw_row, renderer_row,
					window_readback.row_pitch) != 0)
				++mismatches;
		}
	}
	if (mismatches != 0) {
		fprintf(stderr,
			"PIXELTEST FAIL: %zu top-down window rows differ; hash=%016llx\n",
			mismatches,
			(unsigned long long)hash_pixels(window_pixels, byte_count));
		goto cleanup;
	}
	printf("renderer OpenGL window readback: ok (%ux%u, hash=%016llx)\n",
		window_target_width, window_target_height,
		(unsigned long long)hash_pixels(window_pixels, byte_count));

	current_window_pixels = (uint8_t *)malloc(byte_count);
	presented_window_pixels = (uint8_t *)malloc(byte_count);
	if (!current_window_pixels || !presented_window_pixels) {
		fprintf(stderr,
			"PIXELTEST FAIL: unable to allocate source-specific window readback\n");
		goto cleanup;
	}
	/* Freeze the asymmetric golden in the presented image, then make the
	 * unpresented backbuffer observably different. */
	SDL_GL_SwapWindow(window);
	glDrawBuffer(GL_BACK);
	glClearColor(1.0f, 0.0f, 1.0f, 1.0f);
	glClear(GL_COLOR_BUFFER_BIT);
	glFinish();

	window_readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	window_readback.pixels = current_window_pixels;
	status = te4_renderer_context_readback_window(renderer, &window_readback,
		&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("current window readback", status, &error);
		goto cleanup;
	}
	window_readback.source = TE4_RENDERER_WINDOW_READBACK_PRESENTED;
	window_readback.pixels = presented_window_pixels;
	status = te4_renderer_context_readback_window(renderer, &window_readback,
		&error);
	if (status != TE4_RENDERER_OK) {
		report_renderer_failure("presented window readback", status, &error);
		goto cleanup;
	}
	{
		static const uint8_t expected_current[4] = { 255, 0, 255, 255 };
		size_t current_mismatches = compare_uniform_rgba8(
			current_window_pixels,
			(size_t)window_target_width * window_target_height,
			expected_current);
		if (current_mismatches != 0 ||
			memcmp(presented_window_pixels, window_pixels, byte_count) != 0) {
			fprintf(stderr,
				"PIXELTEST FAIL: CURRENT/PRESENTED sources were not distinct "
				"(current mismatches=%zu, current=%016llx, presented=%016llx, "
				"expected=%016llx)\n",
				current_mismatches,
				(unsigned long long)hash_pixels(current_window_pixels,
					byte_count),
				(unsigned long long)hash_pixels(presented_window_pixels,
					byte_count),
				(unsigned long long)hash_pixels(window_pixels, byte_count));
			goto cleanup;
		}
	}
	printf("renderer OpenGL window readback sources: ok "
		"(current=%016llx, presented=%016llx)\n",
		(unsigned long long)hash_pixels(current_window_pixels, byte_count),
		(unsigned long long)hash_pixels(presented_window_pixels, byte_count));
	result = 0;

cleanup:
	if (texture_surface) SDL_DestroySurface(texture_surface);
	if (compat_surface) SDL_DestroySurface(compat_surface);
	if (readback_surface) SDL_DestroySurface(readback_surface);
	if (surface_mirror) {
		(void)te4_renderer_compat_release_surface_texture(surface_mirror,
			&compat_owner, &error);
		(void)te4_renderer_compat_release_surface_texture(surface_mirror,
			&texture_owner, &error);
	}
	te4_renderer_legacy_fbo_scope_resolver_destroy(fbo_scope);
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	if (!te4_renderer_handle_is_null(textured_pipeline) && renderer)
		(void)te4_renderer_context_destroy_pipeline(renderer,
			textured_pipeline, &error);
	if (!te4_renderer_handle_is_null(offscreen_pipeline) && renderer)
		(void)te4_renderer_context_destroy_pipeline(renderer,
			offscreen_pipeline, &error);
	if (!te4_renderer_handle_is_null(offscreen_target) && renderer)
		(void)te4_renderer_context_destroy_render_target(renderer,
			offscreen_target, &error);
	if (!te4_renderer_handle_is_null(offscreen_texture) && renderer)
		(void)te4_renderer_context_destroy_texture(renderer,
			offscreen_texture, &error);
	if (!te4_renderer_handle_is_null(pipeline) && renderer)
		(void)te4_renderer_context_destroy_pipeline(renderer, pipeline,
			&error);
	te4_renderer_legacy_texture_draw_bridge_destroy(texture_draw_bridge);
	te4_renderer_legacy_state_adapter_destroy(legacy_state);
	te4_renderer_legacy_surface_mirror_destroy(surface_mirror);
	te4_renderer_context_destroy(renderer);
	free(pixels);
	free(window_pixels);
	free(current_window_pixels);
	free(presented_window_pixels);
	if (gl_context) SDL_GL_DestroyContext(gl_context);
	if (window) SDL_DestroyWindow(window);
	SDL_Quit();
	return result;
}
