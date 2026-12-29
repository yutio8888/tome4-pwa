#include "renderer/compat/legacy_map_target.h"

#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/render_target.h"

typedef struct te4_renderer_legacy_quad_rect {
	float x0;
	float y0;
	float x1;
	float y1;
	float color[4];
} te4_renderer_legacy_quad_rect;

typedef struct te4_renderer_legacy_target_labels {
	const char *color;
	const char *target;
	const char *pipeline;
	const char *custom_pipeline;
} te4_renderer_legacy_target_labels;

static void te4_renderer_legacy_map_error(te4_renderer_error *error,
	const char *message)
{
	if (!error) return;
	snprintf(error->message, sizeof(error->message), "%s", message);
}

static void te4_renderer_legacy_map_release_resources(
	te4_renderer_context *context,
	const te4_renderer_handle *pipelines,
	size_t pipeline_count,
	te4_renderer_handle target,
	te4_renderer_handle texture)
{
	te4_renderer_error ignored;
	size_t pipeline_index;

	if (!context) return;
	for (pipeline_index = 0; pipeline_index < pipeline_count;
		++pipeline_index)
		if (!te4_renderer_handle_is_null(pipelines[pipeline_index]))
			(void)te4_renderer_context_destroy_pipeline(context,
				pipelines[pipeline_index], &ignored);
	if (!te4_renderer_handle_is_null(target))
		(void)te4_renderer_context_destroy_render_target(context, target,
			&ignored);
	if (!te4_renderer_handle_is_null(texture))
		(void)te4_renderer_context_destroy_texture(context, texture,
			&ignored);
}

static te4_renderer_status te4_renderer_legacy_layers_to_rgba_impl(
	te4_renderer_context *context,
	uint32_t width,
	uint32_t height,
	const te4_renderer_legacy_map_layer *layers,
	const te4_renderer_legacy_quad_rect *quads,
	size_t layer_count,
	const te4_renderer_legacy_target_labels *labels,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error)
{
	static const uint16_t indices[6] = { 0, 1, 2, 0, 2, 3 };
	te4_renderer_texture_desc texture_desc;
	te4_renderer_render_target_desc target_desc;
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_pass_desc pass;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_frame_desc frame;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_handle plain_pipeline = te4_renderer_null_handle();
	te4_renderer_handle *layer_pipelines = NULL;
	te4_renderer_handle *owned_pipelines = NULL;
	size_t owned_pipeline_count = 0;
	te4_renderer_bool owned_frame;
	te4_renderer_bool pass_open = TE4_RENDERER_FALSE;
	te4_renderer_status status;
	const size_t width_size = width;
	size_t layer_index;

	if (out_texture) *out_texture = te4_renderer_null_handle();
	if (!context || (!layers && layer_count != 0) || (!pixels && !out_texture) ||
		width == 0 || height == 0 || width_size > SIZE_MAX / 4u ||
		(pixels && (row_pitch < width_size * 4u ||
			(size_t)height > SIZE_MAX / row_pitch ||
			byte_count < row_pitch * (size_t)height))) {
		te4_renderer_legacy_map_error(error,
			"legacy map target requires bounded layers and a valid output");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (layer_index = 0; layer_index < layer_count; ++layer_index) {
		te4_renderer_bool custom = !te4_renderer_handle_is_null(
			layers[layer_index].shader_program);

		if ((custom && (!layers[layer_index].shader_payload ||
			layers[layer_index].custom_texture_binding_count > 1u)) ||
			(!custom && layers[layer_index].shader_payload) ||
			((!custom || layers[layer_index].optional_custom_shader ||
				layers[layer_index].custom_texture_binding_count == 1u) &&
				!te4_renderer_texture_binding_validate(
					&layers[layer_index].texture))) {
			te4_renderer_legacy_map_error(error,
				"legacy map layer has an invalid Shader or Texture binding snapshot");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	if (layer_count > SIZE_MAX / sizeof(*layer_pipelines)) {
		te4_renderer_legacy_map_error(error,
			"legacy map layer pipeline table is too large");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (layer_count != 0) {
		layer_pipelines = (te4_renderer_handle *)calloc(layer_count,
			sizeof(*layer_pipelines));
		owned_pipelines = (te4_renderer_handle *)calloc(layer_count,
			sizeof(*owned_pipelines));
		if (!layer_pipelines || !owned_pipelines) {
			free(layer_pipelines);
			free(owned_pipelines);
			te4_renderer_legacy_map_error(error,
				"unable to allocate legacy map Pipeline snapshots");
			return TE4_RENDERER_OUT_OF_MEMORY;
		}
	}

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = width;
	texture_desc.height = height;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(context, &texture_desc,
		labels->color, &texture, error);
	if (status != TE4_RENDERER_OK) {
		free(layer_pipelines);
		free(owned_pipelines);
		return status;
	}

	memset(&target_desc, 0, sizeof(target_desc));
	target_desc.color_texture = texture;
	status = te4_renderer_context_create_render_target(context, &target_desc,
		labels->target, &target, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_legacy_map_release_resources(context, owned_pipelines,
			owned_pipeline_count, target, texture);
		free(layer_pipelines);
		free(owned_pipelines);
		return status;
	}

	memset(&pipeline_desc, 0, sizeof(pipeline_desc));
	pipeline_desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline_desc.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
	pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
	pipeline_desc.target.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	pipeline_desc.target.sample_count = 1;
	for (layer_index = 0; layer_index < layer_count; ++layer_index) {
		te4_renderer_bool custom = !te4_renderer_handle_is_null(
			layers[layer_index].shader_program);
		size_t previous;

		for (previous = 0; previous < layer_index; ++previous) {
			te4_renderer_bool previous_custom =
				!te4_renderer_handle_is_null(
					layers[previous].shader_program);
			if (layers[previous].optional_custom_shader ==
				layers[layer_index].optional_custom_shader &&
				custom == previous_custom && (!custom ||
				te4_renderer_handle_equal(
					layers[layer_index].shader_program,
					layers[previous].shader_program))) {
				layer_pipelines[layer_index] =
					layer_pipelines[previous];
				break;
			}
		}
		if (previous != layer_index) continue;
		pipeline_desc.shader_program = custom ?
			layers[layer_index].shader_program :
			te4_renderer_null_handle();
		pipeline_desc.builtin_program = custom ?
			TE4_RENDERER_BUILTIN_PROGRAM_NONE :
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
		if (custom && layers[layer_index].optional_custom_shader) {
			status = te4_renderer_optional_custom_pipeline_create(context,
				&pipeline_desc, labels->custom_pipeline,
				&layer_pipelines[layer_index], error);
			if (status == TE4_RENDERER_PIPELINE_REJECTED ||
				status == TE4_RENDERER_UNSUPPORTED) {
				custom = TE4_RENDERER_FALSE;
				pipeline_desc.shader_program = te4_renderer_null_handle();
				pipeline_desc.builtin_program =
					TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
				if (error) error->message[0] = '\0';
			}
		} else if (custom) {
			status = te4_renderer_context_create_pipeline(context,
				&pipeline_desc, labels->custom_pipeline,
				&layer_pipelines[layer_index], error);
		}
		if (!custom) {
			if (!te4_renderer_handle_is_null(plain_pipeline)) {
				layer_pipelines[layer_index] = plain_pipeline;
				continue;
			}
			status = te4_renderer_context_create_pipeline(context,
				&pipeline_desc, labels->pipeline, &plain_pipeline, error);
			layer_pipelines[layer_index] = plain_pipeline;
		}
		if (status != TE4_RENDERER_OK) {
			te4_renderer_legacy_map_release_resources(context,
				owned_pipelines, owned_pipeline_count, target, texture);
			free(layer_pipelines);
			free(owned_pipelines);
			return status;
		}
		owned_pipelines[owned_pipeline_count++] =
			layer_pipelines[layer_index];
	}

	owned_frame = !te4_renderer_context_is_frame_active(context);
	if (owned_frame) {
		memset(&frame, 0, sizeof(frame));
		status = te4_renderer_context_begin_frame(context, &frame, error);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_legacy_map_release_resources(context,
				owned_pipelines, owned_pipeline_count, target, texture);
			free(layer_pipelines);
			free(owned_pipelines);
			return status;
		}
	}

	memset(&pass, 0, sizeof(pass));
	pass.target = target;
	pass.extent.width = width;
	pass.extent.height = height;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	status = te4_renderer_context_begin_pass(context, &pass, error);
	if (status == TE4_RENDERER_OK) pass_open = TE4_RENDERER_TRUE;

	for (layer_index = 0;
		status == TE4_RENDERER_OK && layer_index < layer_count;
		++layer_index) {
		te4_renderer_vertex_2d vertices[4];
		te4_renderer_draw_desc draw;
		uint32_t vertex;

		const float x0 = quads ? quads[layer_index].x0 : 0.0f;
		const float y0 = quads ? quads[layer_index].y0 : 0.0f;
		const float x1 = quads ? quads[layer_index].x1 : (float)width;
		const float y1 = quads ? quads[layer_index].y1 : (float)height;
		const float cr = quads ? quads[layer_index].color[0] : 1.0f;
		const float cg = quads ? quads[layer_index].color[1] : 1.0f;
		const float cb = quads ? quads[layer_index].color[2] : 1.0f;
		const float ca = quads ? quads[layer_index].color[3] : 1.0f;

		memset(vertices, 0, sizeof(vertices));
		vertices[0].position[0] = x0;
		vertices[0].position[1] = y0;
		vertices[1].position[0] = x0;
		vertices[1].position[1] = y1;
		vertices[2].position[0] = x1;
		vertices[2].position[1] = y1;
		vertices[3].position[0] = x1;
		vertices[3].position[1] = y0;
		vertices[0].uv[0] = layers[layer_index].u0;
		vertices[0].uv[1] = layers[layer_index].v0;
		vertices[1].uv[0] = layers[layer_index].u0;
		vertices[1].uv[1] = layers[layer_index].v1;
		vertices[2].uv[0] = layers[layer_index].u1;
		vertices[2].uv[1] = layers[layer_index].v1;
		vertices[3].uv[0] = layers[layer_index].u1;
		vertices[3].uv[1] = layers[layer_index].v0;
		for (vertex = 0; vertex < 4; ++vertex) {
			vertices[vertex].color[0] = cr;
			vertices[vertex].color[1] = cg;
			vertices[vertex].color[2] = cb;
			vertices[vertex].color[3] = ca;
		}

		memset(&draw, 0, sizeof(draw));
		draw.target = target;
		draw.pipeline = layer_pipelines[layer_index];
		if (!te4_renderer_handle_equal(draw.pipeline, plain_pipeline))
			draw.shader_payload = layers[layer_index].shader_payload;
		draw.vertices = vertices;
		draw.vertex_count = 4;
		draw.indices = indices;
		draw.index_count = 6;
		draw.texture_binding_count =
			!draw.shader_payload ? 1u :
			layers[layer_index].custom_texture_binding_count;
		if (draw.texture_binding_count != 0)
			draw.texture_bindings[0] = layers[layer_index].texture;
		status = te4_renderer_draw_state_2d(width, height, &draw.state);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_context_draw_indexed(context, &draw, error);
	}
	if (pass_open) {
		te4_renderer_status end_status =
			te4_renderer_context_end_pass(context, error);
		if (status == TE4_RENDERER_OK) status = end_status;
	}

	if (status == TE4_RENDERER_OK && pixels) {
		memset(&readback, 0, sizeof(readback));
		readback.texture = texture;
		readback.region.width = width;
		readback.region.height = height;
		readback.region.depth = 1;
		readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		readback.row_pitch = row_pitch;
		readback.slice_pitch = row_pitch * (size_t)height;
		readback.pixels = pixels;
		readback.byte_count = byte_count;
		status = te4_renderer_context_readback_texture(context, &readback,
			error);
	} else if (status == TE4_RENDERER_OK && !owned_frame) {
		/* Do not publish a cached texture while a retryable resize could
		 * still discard its producing pass. No CPU observation is needed. */
		status = te4_renderer_context_flush(context, error);
	}
	if (owned_frame && te4_renderer_context_is_frame_active(context)) {
		te4_renderer_status end_status =
			te4_renderer_context_end_frame(context, error);
		if (status == TE4_RENDERER_OK) status = end_status;
	}
	if (status == TE4_RENDERER_OK && out_texture) {
		*out_texture = texture;
		texture = te4_renderer_null_handle();
	}
	te4_renderer_legacy_map_release_resources(context, owned_pipelines,
		owned_pipeline_count, target, texture);
	free(layer_pipelines);
	free(owned_pipelines);
	return status;
}

te4_renderer_status te4_renderer_legacy_map_layers_to_rgba(
	te4_renderer_context *context,
	uint32_t width,
	uint32_t height,
	const te4_renderer_legacy_map_layer *layers,
	size_t layer_count,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error)
{
	static const te4_renderer_legacy_target_labels labels = {
		"mapObjectsToTexture transient color",
		"mapObjectsToTexture transient target",
		"mapObjectsToTexture alpha composite",
		"mapObjectsToTexture custom alpha composite",
	};

	return te4_renderer_legacy_layers_to_rgba_impl(context, width, height,
		layers, NULL, layer_count, &labels, pixels, row_pitch, byte_count,
		out_texture, error);
}

te4_renderer_status te4_renderer_legacy_texture_outline_to_rgba(
	te4_renderer_context *context,
	uint32_t width,
	uint32_t height,
	const te4_renderer_texture_binding *source,
	float offset_x,
	float offset_y,
	float r,
	float g,
	float b,
	float a,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error)
{
	static const te4_renderer_legacy_target_labels labels = {
		"Texture:makeOutline transient color",
		"Texture:makeOutline transient target",
		"Texture:makeOutline alpha composite",
		"Texture:makeOutline custom alpha composite",
	};
	te4_renderer_legacy_map_layer layers[2];
	te4_renderer_legacy_quad_rect quads[2];
	float width_f;
	float height_f;
	float shadow_x1;
	float shadow_y1;

	if (out_texture) *out_texture = te4_renderer_null_handle();
	/* The shared producer validates both output modes before allocation. */
	if (!context || !source) {
		te4_renderer_legacy_map_error(error,
			"legacy texture outline requires a context and source");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	width_f = (float)width;
	height_f = (float)height;
	shadow_x1 = offset_x + width_f;
	shadow_y1 = offset_y + height_f;
	if (!isfinite(offset_x) || !isfinite(offset_y) ||
		!isfinite(r) || !isfinite(g) || !isfinite(b) || !isfinite(a) ||
		!isfinite(width_f) || !isfinite(height_f) ||
		!isfinite(shadow_x1) || !isfinite(shadow_y1)) {
		te4_renderer_legacy_map_error(error,
			"legacy texture outline requires finite offset and color parameters");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (!te4_renderer_texture_binding_validate(source)) {
		te4_renderer_legacy_map_error(error,
			"legacy texture outline has an invalid source Texture binding");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	memset(layers, 0, sizeof(layers));
	layers[0].texture = *source;
	layers[0].u0 = 0.0f;
	layers[0].v0 = 0.0f;
	layers[0].u1 = 1.0f;
	layers[0].v1 = 1.0f;
	layers[1] = layers[0];

	memset(quads, 0, sizeof(quads));
	quads[0].x0 = offset_x;
	quads[0].y0 = offset_y;
	quads[0].x1 = shadow_x1;
	quads[0].y1 = shadow_y1;
	quads[0].color[0] = r;
	quads[0].color[1] = g;
	quads[0].color[2] = b;
	quads[0].color[3] = a;

	quads[1].x0 = 0.0f;
	quads[1].y0 = 0.0f;
	quads[1].x1 = width_f;
	quads[1].y1 = height_f;
	quads[1].color[0] = 1.0f;
	quads[1].color[1] = 1.0f;
	quads[1].color[2] = 1.0f;
	quads[1].color[3] = 1.0f;

	return te4_renderer_legacy_layers_to_rgba_impl(context, width, height,
		layers, quads, 2u, &labels, pixels, row_pitch, byte_count,
		out_texture, error);
}
