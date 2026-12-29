#include "renderer/compat/legacy_texture_draw.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/render_target.h"

static te4_renderer_bool te4_renderer_size_count_overflows(size_t count,
	size_t element_size)
{
	return element_size != 0 && count > SIZE_MAX / element_size;
}

typedef struct te4_renderer_legacy_texture_pipeline_record {
	te4_renderer_target_signature target;
	te4_renderer_blend_mode blend_mode;
	te4_renderer_bool depth_test;
	te4_renderer_handle shader_program;
	te4_renderer_builtin_program builtin_program;
	te4_renderer_handle pipeline;
} te4_renderer_legacy_texture_pipeline_record;

struct te4_renderer_legacy_texture_draw_bridge {
	te4_renderer_context *context;
	te4_renderer_legacy_surface_mirror *surface_mirror;
	te4_renderer_legacy_state_adapter *state_adapter;
	te4_renderer_legacy_shader_companion *shader_companion;
	te4_renderer_legacy_fbo_companion *fbo_companion;
	te4_renderer_handle custom_white_texture;
	te4_renderer_handle default_black_2d_texture;
	te4_renderer_handle default_black_3d_texture;
	te4_renderer_legacy_texture_pipeline_record *pipelines;
	size_t pipeline_count;
	size_t pipeline_capacity;
	te4_renderer_bool ignore_unused_default_texture_units;
	te4_renderer_bool fallback_unbound_auxiliary_textures;
	te4_renderer_bool defer_flush;
	te4_renderer_vertex_2d *scratch_vertices;
	size_t scratch_vertices_capacity;
	uint16_t *scratch_indices;
	size_t scratch_indices_capacity;
	/* Persistent growable scratch for Particle quad expansion (P0-3) */
	float *particle_positions_scratch;
	size_t particle_positions_capacity;
	float *particle_colors_scratch;
	size_t particle_colors_capacity;
	float *particle_uvs_scratch;
	size_t particle_uvs_capacity;
	uint64_t particle_alloc_count;
	/* Persistent growable scratch for textured quad batches (P0-4) */
	float *quad_positions_scratch;
	size_t quad_positions_vertex_capacity;
	uint64_t quad_positions_alloc_count;
	uint16_t *quad_indices_template;
	size_t quad_indices_quad_capacity;
	uint64_t quad_indices_alloc_count;
	uint64_t tb_cache_generation;
	te4_renderer_blend_mode tb_cache_blend_mode;
	te4_renderer_bool tb_cache_require_snapshot_blend;
	te4_renderer_handle tb_cache_target;
	te4_renderer_target_signature tb_cache_target_signature;
	te4_renderer_handle tb_cache_pipeline;
	te4_renderer_draw_state tb_cache_draw_state;
};

static te4_renderer_bool te4_renderer_legacy_texture_ensure_scratch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	size_t vertex_count,
	size_t index_count,
	te4_renderer_vertex_2d **out_vertices,
	uint16_t **out_indices)
{
	if (!bridge || !out_vertices || !out_indices)
		return TE4_RENDERER_FALSE;
	if (te4_renderer_size_count_overflows(vertex_count,
			sizeof(*bridge->scratch_vertices)) ||
		te4_renderer_size_count_overflows(index_count,
			sizeof(*bridge->scratch_indices)))
		return TE4_RENDERER_FALSE;
	if (vertex_count > bridge->scratch_vertices_capacity) {
		size_t capacity = bridge->scratch_vertices_capacity ?
			bridge->scratch_vertices_capacity : 64u;
		te4_renderer_vertex_2d *resized;

		while (capacity < vertex_count) {
			if (capacity > SIZE_MAX / 2u) {
				capacity = vertex_count;
				break;
			}
			capacity *= 2u;
		}
		if (te4_renderer_size_count_overflows(capacity, sizeof(*resized)))
			capacity = vertex_count;
		resized = (te4_renderer_vertex_2d *)realloc(
			bridge->scratch_vertices, capacity * sizeof(*resized));
		if (!resized) return TE4_RENDERER_FALSE;
		bridge->scratch_vertices = resized;
		bridge->scratch_vertices_capacity = capacity;
	}
	if (index_count > bridge->scratch_indices_capacity) {
		size_t capacity = bridge->scratch_indices_capacity ?
			bridge->scratch_indices_capacity : 64u;
		uint16_t *resized;

		while (capacity < index_count) {
			if (capacity > SIZE_MAX / 2u) {
				capacity = index_count;
				break;
			}
			capacity *= 2u;
		}
		if (te4_renderer_size_count_overflows(capacity, sizeof(*resized)))
			capacity = index_count;
		resized = (uint16_t *)realloc(bridge->scratch_indices,
			capacity * sizeof(*resized));
		if (!resized) return TE4_RENDERER_FALSE;
		bridge->scratch_indices = resized;
		bridge->scratch_indices_capacity = capacity;
	}
	*out_vertices = bridge->scratch_vertices;
	*out_indices = bridge->scratch_indices;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_grow_float_scratch(
	float **buffer,
	size_t *capacity,
	size_t required_vertices,
	size_t floats_per_vertex,
	size_t min_vertices,
	te4_renderer_bool *out_reallocated)
{
	size_t target_cap;
	size_t total_floats;
	float *resized;

	if (!buffer || !capacity || floats_per_vertex == 0u)
		return TE4_RENDERER_FALSE;
	if (te4_renderer_size_count_overflows(required_vertices,
			floats_per_vertex) ||
		te4_renderer_size_count_overflows(
			required_vertices * floats_per_vertex, sizeof(float)))
		return TE4_RENDERER_FALSE;
	if (required_vertices <= *capacity)
		return TE4_RENDERER_TRUE;

	target_cap = *capacity ? *capacity : min_vertices;
	while (target_cap < required_vertices) {
		if (target_cap > SIZE_MAX / 2u) {
			target_cap = required_vertices;
			break;
		}
		target_cap *= 2u;
	}
	if (te4_renderer_size_count_overflows(target_cap, floats_per_vertex) ||
		te4_renderer_size_count_overflows(target_cap * floats_per_vertex,
			sizeof(float)))
		target_cap = required_vertices;

	total_floats = target_cap * floats_per_vertex;
	resized = (float *)realloc(*buffer, total_floats * sizeof(float));
	if (!resized) return TE4_RENDERER_FALSE;
	*buffer = resized;
	*capacity = target_cap;
	if (out_reallocated) *out_reallocated = TE4_RENDERER_TRUE;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_ensure_particle_scratch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	size_t vertex_count,
	float **out_positions,
	float **out_colors,
	float **out_uvs)
{
	te4_renderer_bool reallocated = TE4_RENDERER_FALSE;

	if (!bridge || !out_positions || !out_colors || !out_uvs)
		return TE4_RENDERER_FALSE;
	if (!te4_renderer_legacy_grow_float_scratch(
			&bridge->particle_positions_scratch,
			&bridge->particle_positions_capacity,
			vertex_count, 2u, 256u, &reallocated) ||
		!te4_renderer_legacy_grow_float_scratch(
			&bridge->particle_colors_scratch,
			&bridge->particle_colors_capacity,
			vertex_count, 4u, 256u, &reallocated) ||
		!te4_renderer_legacy_grow_float_scratch(
			&bridge->particle_uvs_scratch,
			&bridge->particle_uvs_capacity,
			vertex_count, 2u, 256u, &reallocated))
		return TE4_RENDERER_FALSE;
	if (reallocated)
		++bridge->particle_alloc_count;
	*out_positions = bridge->particle_positions_scratch;
	*out_colors = bridge->particle_colors_scratch;
	*out_uvs = bridge->particle_uvs_scratch;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_ensure_quad_positions_scratch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	size_t vertex_count,
	float **out_positions)
{
	te4_renderer_bool reallocated = TE4_RENDERER_FALSE;

	if (!bridge || !out_positions)
		return TE4_RENDERER_FALSE;
	if (!te4_renderer_legacy_grow_float_scratch(
			&bridge->quad_positions_scratch,
			&bridge->quad_positions_vertex_capacity,
			vertex_count, 2u, 256u, &reallocated))
		return TE4_RENDERER_FALSE;
	if (reallocated)
		++bridge->quad_positions_alloc_count;
	*out_positions = bridge->quad_positions_scratch;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_ensure_quad_indices_template(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	size_t quad_count,
	const uint16_t **out_indices)
{
	const size_t max_u16_quads = ((size_t)UINT16_MAX + 1u) / 4u;

	if (!bridge || !out_indices || quad_count > max_u16_quads)
		return TE4_RENDERER_FALSE;
	if (quad_count > bridge->quad_indices_quad_capacity) {
		size_t old_cap = bridge->quad_indices_quad_capacity;
		size_t target_cap = old_cap ? old_cap : 64u;
		uint16_t *resized;
		size_t quad;

		while (target_cap < quad_count) {
			if (target_cap >= max_u16_quads / 2u) {
				target_cap = max_u16_quads;
				break;
			}
			target_cap *= 2u;
		}
		if (target_cap > max_u16_quads) target_cap = max_u16_quads;
		if (te4_renderer_size_count_overflows(target_cap,
				6u * sizeof(uint16_t)))
			return TE4_RENDERER_FALSE;
		resized = (uint16_t *)realloc(bridge->quad_indices_template,
			target_cap * 6u * sizeof(uint16_t));
		if (!resized) return TE4_RENDERER_FALSE;
		for (quad = old_cap; quad < target_cap; ++quad) {
			uint16_t base = (uint16_t)(quad * 4u);
			size_t idx = quad * 6u;

			resized[idx] = base;
			resized[idx + 1u] = (uint16_t)(base + 1u);
			resized[idx + 2u] = (uint16_t)(base + 2u);
			resized[idx + 3u] = base;
			resized[idx + 4u] = (uint16_t)(base + 2u);
			resized[idx + 5u] = (uint16_t)(base + 3u);
		}
		bridge->quad_indices_template = resized;
		bridge->quad_indices_quad_capacity = target_cap;
		++bridge->quad_indices_alloc_count;
	}
	*out_indices = bridge->quad_indices_template;
	return TE4_RENDERER_TRUE;
}

te4_renderer_bool
te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(
	const te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_legacy_texture_draw_scratch_stats *out_stats)
{
	size_t p_cap;

	if (!bridge || !out_stats)
		return TE4_RENDERER_FALSE;
	p_cap = bridge->particle_positions_capacity;
	if (bridge->particle_colors_capacity < p_cap)
		p_cap = bridge->particle_colors_capacity;
	if (bridge->particle_uvs_capacity < p_cap)
		p_cap = bridge->particle_uvs_capacity;
	out_stats->particle_vertex_capacity = p_cap;
	out_stats->quad_positions_vertex_capacity =
		bridge->quad_positions_vertex_capacity;
	out_stats->quad_indices_quad_capacity = bridge->quad_indices_quad_capacity;
	out_stats->particle_alloc_count = bridge->particle_alloc_count;
	out_stats->quad_positions_alloc_count = bridge->quad_positions_alloc_count;
	out_stats->quad_indices_alloc_count = bridge->quad_indices_alloc_count;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_status te4_renderer_legacy_texture_draw_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy Texture draw failure");
	return status;
}

static te4_renderer_bool te4_renderer_legacy_texture_quad_is_finite(
	const te4_renderer_legacy_quad *quad)
{
	uint32_t vertex;
	uint32_t component;

	if (!quad) return TE4_RENDERER_FALSE;
	for (vertex = 0; vertex < 4; ++vertex) {
		for (component = 0; component < 3; ++component) {
			if (!isfinite(quad->position[vertex][component]))
				return TE4_RENDERER_FALSE;
		}
		for (component = 0; component < 4; ++component) {
			if (!isfinite(quad->color[vertex][component]))
				return TE4_RENDERER_FALSE;
		}
		for (component = 0; component < 2; ++component) {
			if (!isfinite(quad->uv[vertex][component]))
				return TE4_RENDERER_FALSE;
		}
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_texture_binding_equal(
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

static te4_renderer_bool te4_renderer_legacy_apply_scissor_state(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_draw_state *draw_state,
	te4_renderer_bool *out_empty_clip)
{
	if (out_empty_clip) *out_empty_clip = TE4_RENDERER_FALSE;
	if (!snapshot) return TE4_RENDERER_FALSE;
	if (!snapshot->scissor.enabled) {
		if (draw_state) {
			draw_state->scissor_enabled = TE4_RENDERER_FALSE;
			memset(&draw_state->scissor, 0, sizeof(draw_state->scissor));
		}
		return TE4_RENDERER_TRUE;
	}
	if (!snapshot->scissor.target_bound ||
		!snapshot->scissor.has_pixel_rect ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		!te4_renderer_handle_equal(snapshot->scissor.target,
			snapshot->target.target) ||
		snapshot->scissor.target_pixel_extent.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->scissor.target_pixel_extent.height !=
			snapshot->target.pixel_extent.height ||
		snapshot->scissor.target_coordinate_width !=
			snapshot->target.coordinate_width ||
		snapshot->scissor.target_coordinate_height !=
			snapshot->target.coordinate_height)
		return TE4_RENDERER_FALSE;
	if (snapshot->scissor.pixel_rect.width == 0u ||
		snapshot->scissor.pixel_rect.height == 0u) {
		if (out_empty_clip) *out_empty_clip = TE4_RENDERER_TRUE;
		return TE4_RENDERER_TRUE;
	}
	if (draw_state) {
		draw_state->scissor_enabled = TE4_RENDERER_TRUE;
		draw_state->scissor = snapshot->scissor.pixel_rect;
	}
	return TE4_RENDERER_TRUE;
}

void te4_renderer_legacy_log_degraded(const char *cause)
{
	static char seen[64][TE4_RENDERER_ERROR_CAPACITY];
	static size_t count;
	size_t i;

	if (!cause) return;
	for (i = 0; i < count; ++i)
		if (!strncmp(seen[i], cause, sizeof(seen[i]) - 1u)) return;
	if (count == sizeof(seen) / sizeof(seen[0])) return;
	snprintf(seen[count++], sizeof(seen[0]), "%s", cause);
	fprintf(stderr, "[RENDERER][DEGRADED] %s\n", cause);
}

/* The non-GL profile is selected at bridge setup. Native coexistence
 * retains its original fallback and exact native-twin ordering. */
static te4_renderer_bool te4_renderer_legacy_clip_is_empty(
	const te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_state_snapshot *snapshot)
{
	te4_renderer_bool empty;

	return bridge->ignore_unused_default_texture_units &&
		te4_renderer_legacy_apply_scissor_state(snapshot, NULL, &empty) && empty;
}

te4_renderer_bool te4_renderer_legacy_texture_draw_bridge_clip_is_empty(
	const te4_renderer_legacy_texture_draw_bridge *bridge)
{
	te4_renderer_legacy_state_snapshot snapshot;

	return bridge && bridge->ignore_unused_default_texture_units &&
		te4_renderer_context_is_frame_active(bridge->context) &&
		te4_renderer_legacy_state_snapshot_current(bridge->state_adapter,
			&snapshot) == TE4_RENDERER_OK &&
		te4_renderer_legacy_clip_is_empty(bridge, &snapshot);
}

static te4_renderer_bool te4_renderer_legacy_scissor_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot)
{
	te4_renderer_bool empty_clip = TE4_RENDERER_FALSE;

	return te4_renderer_legacy_apply_scissor_state(snapshot, NULL,
		&empty_clip) && !empty_clip;
}

static te4_renderer_bool te4_renderer_legacy_secondary_texture_units_allowed(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_bool ignore_unused_default_units)
{
	uint32_t unit;

	if (ignore_unused_default_units) return TE4_RENDERER_TRUE;
	for (unit = 1u; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
		if (snapshot->texture_units[unit].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND)
			return TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_texture_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot,
	const te4_renderer_texture_binding *binding,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_bool require_snapshot_blend,
	te4_renderer_bool custom_shader_available,
	te4_renderer_bool ignore_unused_default_units)
{
	if (!snapshot || !binding || snapshot->depth_test ||
		blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		blend_mode > TE4_RENDERER_BLEND_REPLACE ||
		(require_snapshot_blend && snapshot->blend_mode != blend_mode))
		return TE4_RENDERER_FALSE;
	if (!te4_renderer_legacy_scissor_is_supported(snapshot) ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		snapshot->target.pixel_extent.width == 0 ||
		snapshot->target.pixel_extent.height == 0 ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.viewport.x != 0 ||
		snapshot->target.viewport.y != 0 ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height ||
		snapshot->texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
		!te4_renderer_legacy_texture_binding_equal(
			&snapshot->texture_units[0].binding, binding))
		return TE4_RENDERER_FALSE;
	if (snapshot->shader.mode ==
		TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM)
		return custom_shader_available;
	if (snapshot->shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT)
		return TE4_RENDERER_FALSE;
	return te4_renderer_legacy_secondary_texture_units_allowed(snapshot,
		ignore_unused_default_units);
}

static te4_renderer_bool te4_renderer_legacy_texture_has_feedback(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle target,
	const te4_renderer_texture_binding *binding)
{
	te4_renderer_render_target_info info;

	if (te4_renderer_handle_is_null(target)) return TE4_RENDERER_FALSE;
	if (te4_renderer_context_render_target_info(bridge->context, target,
		&info) != TE4_RENDERER_OK)
		return TE4_RENDERER_FALSE;
	return te4_renderer_handle_equal(info.attachments.color_texture,
		binding->view.texture);
}

static te4_renderer_bool te4_renderer_legacy_texture_view_is_identity(
	const te4_renderer_texture_view *view)
{
	return view && view->uv_scale[0] == 1.0f &&
		view->uv_scale[1] == 1.0f && view->uv_bias[0] == 0.0f &&
		view->uv_bias[1] == 0.0f;
}

static void te4_renderer_legacy_texture_view_set_identity(
	te4_renderer_texture_view *view)
{
	if (!view) return;
	view->uv_scale[0] = 1.0f;
	view->uv_scale[1] = 1.0f;
	view->uv_bias[0] = 0.0f;
	view->uv_bias[1] = 0.0f;
}

static te4_renderer_bool
te4_renderer_legacy_triangle_batch_geometry_is_valid(
	const te4_renderer_legacy_triangle_batch_desc *desc)
{
	uint32_t index;
	uint32_t vertex;
	uint32_t component;

	if (!desc || !desc->positions || !desc->colors || !desc->uvs ||
		desc->vertex_count == 0 ||
		desc->vertex_count > UINT16_MAX + 1u)
		return TE4_RENDERER_FALSE;
	if (desc->indices) {
		if (desc->index_count == 0 || desc->index_count % 3u != 0)
			return TE4_RENDERER_FALSE;
		for (index = 0; index < desc->index_count; ++index) {
			if (desc->indices[index] >= desc->vertex_count)
				return TE4_RENDERER_FALSE;
		}
	} else if (desc->index_count != 0 || desc->vertex_count % 3u != 0) {
		return TE4_RENDERER_FALSE;
	}
	for (vertex = 0; vertex < desc->vertex_count; ++vertex) {
		for (component = 0; component < 2; ++component) {
			if (!isfinite(desc->positions[vertex * 2u + component]) ||
				!isfinite(desc->uvs[vertex * 2u + component]))
				return TE4_RENDERER_FALSE;
		}
		for (component = 0; component < 4; ++component) {
			if (!isfinite(desc->colors[vertex * 4u + component]))
				return TE4_RENDERER_FALSE;
		}
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool
te4_renderer_legacy_triangle_batch_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_bool require_snapshot_blend,
	te4_renderer_bool custom_shader_available)
{
	if (!snapshot || snapshot->depth_test ||
		!te4_renderer_legacy_scissor_is_supported(snapshot) ||
		blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		blend_mode > TE4_RENDERER_BLEND_REPLACE ||
		(require_snapshot_blend ? snapshot->blend_mode != blend_mode :
			snapshot->blend_mode != TE4_RENDERER_BLEND_NORMAL) ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		snapshot->target.pixel_extent.width == 0 ||
		snapshot->target.pixel_extent.height == 0 ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.viewport.x != 0 ||
		snapshot->target.viewport.y != 0 ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height)
		return TE4_RENDERER_FALSE;
	if (snapshot->shader.mode ==
		TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM)
		return custom_shader_available;
	return snapshot->shader.mode == TE4_RENDERER_LEGACY_SHADER_DEFAULT;
}

static const te4_renderer_texture_binding *
te4_renderer_legacy_triangle_batch_find_binding(
	const te4_renderer_legacy_triangle_batch_desc *desc,
	uint32_t logical_unit)
{
	uint32_t binding;

	if (!desc) return NULL;
	for (binding = 0;
		binding < desc->available_texture_binding_count; ++binding) {
		if (desc->available_texture_bindings[binding].logical_unit ==
			logical_unit)
			return &desc->available_texture_bindings[binding];
	}
	return NULL;
}

static te4_renderer_status
te4_renderer_legacy_triangle_batch_validate_binding(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle target,
	const te4_renderer_texture_binding *binding,
	te4_renderer_texture_dimension expected_dimension)
{
	te4_renderer_texture_desc texture_desc;

	if (!bridge || !binding ||
		!te4_renderer_texture_binding_validate(binding) ||
		(expected_dimension != TE4_RENDERER_TEXTURE_2D &&
		 expected_dimension != TE4_RENDERER_TEXTURE_3D))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!te4_renderer_legacy_texture_view_is_identity(&binding->view) ||
		te4_renderer_legacy_texture_has_feedback(bridge, target, binding))
		return TE4_RENDERER_UNSUPPORTED;
	if (te4_renderer_context_get_texture_desc(bridge->context,
		binding->view.texture, &texture_desc, NULL) != TE4_RENDERER_OK ||
		texture_desc.dimension != expected_dimension ||
		(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
		return TE4_RENDERER_UNSUPPORTED;
	return TE4_RENDERER_OK;
}

static void te4_renderer_legacy_record_fallback_binding(
	te4_renderer_texture_binding out_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	uint32_t *io_binding_count,
	uint32_t logical_unit,
	te4_renderer_texture_dimension dimension,
	te4_renderer_bool out_needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	te4_renderer_texture_dimension out_fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS])
{
	uint32_t idx = *io_binding_count;

	memset(&out_bindings[idx], 0, sizeof(out_bindings[idx]));
	out_bindings[idx].logical_unit = logical_unit;
	out_needs_fallback[idx] = TE4_RENDERER_TRUE;
	out_fallback_dims[idx] = dimension;
	*io_binding_count = idx + 1u;
}

static te4_renderer_status te4_renderer_legacy_prepare_default_black_texture(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_texture_dimension dimension,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error)
{
	te4_renderer_handle *slot;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_error ignored_error;
	uint8_t pixels[4u * 4u * 4u * 4u];
	uint32_t depth;
	uint32_t texel_count;
	uint32_t i;
	const char *debug_name;
	te4_renderer_status status;

	if (!bridge || !out_texture)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (dimension == TE4_RENDERER_TEXTURE_2D) {
		slot = &bridge->default_black_2d_texture;
		depth = 1u;
		debug_name = "legacy-default-black-2d";
	} else if (dimension == TE4_RENDERER_TEXTURE_3D) {
		slot = &bridge->default_black_3d_texture;
		depth = 4u;
		debug_name = "legacy-default-black-3d";
	} else {
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (!te4_renderer_handle_is_null(*slot)) {
		*out_texture = *slot;
		return TE4_RENDERER_OK;
	}

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = dimension;
	texture_desc.width = 4u;
	texture_desc.height = 4u;
	texture_desc.depth = depth;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(bridge->context,
		&texture_desc, debug_name, &texture, error);
	if (status != TE4_RENDERER_OK) return status;

	texel_count = 4u * 4u * depth;
	memset(pixels, 0, sizeof(pixels));
	for (i = 0; i < texel_count; ++i)
		pixels[i * 4u + 3u] = 0xffu;

	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = 4u;
	upload.region.height = 4u;
	upload.region.depth = depth;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 4u * 4u;
	upload.slice_pitch = 4u * 4u * 4u;
	upload.pixels = pixels;
	upload.byte_count = (size_t)upload.slice_pitch * (size_t)depth;
	status = te4_renderer_context_upload_texture(bridge->context, &upload,
		error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_context_destroy_texture(bridge->context, texture,
			&ignored_error);
		return status;
	}
	*slot = texture;
	*out_texture = texture;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_legacy_materialize_fallback_bindings(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_texture_binding bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	uint32_t binding_count,
	const te4_renderer_bool needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	const te4_renderer_texture_dimension fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	te4_renderer_bool *out_materialized_any,
	te4_renderer_error *error)
{
	uint32_t i;

	if (out_materialized_any) *out_materialized_any = TE4_RENDERER_FALSE;
	if (!bridge || !bindings || !needs_fallback || !fallback_dims)
		return TE4_RENDERER_INVALID_ARGUMENT;
	for (i = 0; i < binding_count; ++i) {
		te4_renderer_handle texture = te4_renderer_null_handle();
		te4_renderer_status status;

		if (!needs_fallback[i]) continue;
		status = te4_renderer_legacy_prepare_default_black_texture(bridge,
			fallback_dims[i], &texture, error);
		if (status != TE4_RENDERER_OK) return status;
		bindings[i].view.texture = texture;
		te4_renderer_legacy_texture_view_set_identity(&bindings[i].view);
		bindings[i].sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
		bindings[i].sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
		bindings[i].sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
		bindings[i].sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
		bindings[i].sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
		if (!te4_renderer_texture_binding_validate(&bindings[i]))
			return TE4_RENDERER_INVALID_STATE;
		if (out_materialized_any) *out_materialized_any = TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status
te4_renderer_legacy_triangle_batch_prepare_custom_bindings(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle target,
	const te4_renderer_legacy_triangle_batch_desc *desc,
	const te4_renderer_shader_draw_payload *payload,
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_bool use_resolved_ambient_texture_units,
	const void *deferred_fbo_owner_identity,
	uint32_t deferred_fbo_logical_unit,
	te4_renderer_texture_binding out_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	uint32_t *out_binding_count,
	uint32_t *out_deferred_binding_index,
	te4_renderer_bool out_needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	te4_renderer_texture_dimension out_fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS])
{
	te4_renderer_bool used[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension
		dimensions[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	size_t value_index;
	uint32_t unit;
	uint32_t binding_count = 0;

	if (out_binding_count) *out_binding_count = 0;
	if (out_deferred_binding_index) *out_deferred_binding_index = UINT32_MAX;
	if (out_needs_fallback)
		memset(out_needs_fallback, 0,
			sizeof(te4_renderer_bool) * TE4_RENDERER_MAX_TEXTURE_BINDINGS);
	if (out_fallback_dims)
		memset(out_fallback_dims, 0,
			sizeof(te4_renderer_texture_dimension) *
				TE4_RENDERER_MAX_TEXTURE_BINDINGS);
	if (!bridge || !desc || !payload || !snapshot || !out_bindings ||
		!out_binding_count || !out_deferred_binding_index ||
		!out_needs_fallback || !out_fallback_dims)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(used, 0, sizeof(used));
	memset(dimensions, 0, sizeof(dimensions));
	for (value_index = 0;
		value_index < te4_renderer_shader_draw_payload_value_count(payload);
		++value_index) {
		te4_renderer_shader_draw_value_view value;
		uint32_t element;

		if (te4_renderer_shader_draw_payload_value_at(payload, value_index,
			&value) != TE4_RENDERER_OK)
			return TE4_RENDERER_INVALID_STATE;
		if (!te4_renderer_shader_value_type_is_sampler(value.type))
			continue;
		if ((value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_2D &&
			 value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_3D) ||
			!value.logical_texture_units)
			return TE4_RENDERER_UNSUPPORTED;
		for (element = 0; element < value.array_length; ++element) {
			te4_renderer_texture_dimension dimension =
				value.type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D ?
					TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D;

			unit = value.logical_texture_units[element];
			if (unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
				return TE4_RENDERER_UNSUPPORTED;
			if (used[unit] && dimensions[unit] != dimension)
				return TE4_RENDERER_UNSUPPORTED;
			used[unit] = TE4_RENDERER_TRUE;
			dimensions[unit] = dimension;
		}
	}
	for (unit = 0; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
		const te4_renderer_texture_binding *binding;
		te4_renderer_status status;

		if (!used[unit]) continue;
		binding = te4_renderer_legacy_triangle_batch_find_binding(desc, unit);
		if (binding) {
			status = te4_renderer_legacy_triangle_batch_validate_binding(bridge,
				target, binding, dimensions[unit]);
			if (status != TE4_RENDERER_OK) {
				if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures &&
					snapshot->texture_units[unit].status !=
						TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY) {
					te4_renderer_texture_desc explicit_desc;

					if (te4_renderer_context_get_texture_desc(bridge->context,
							binding->view.texture, &explicit_desc, NULL) ==
								TE4_RENDERER_OK &&
						explicit_desc.dimension != dimensions[unit]) {
						te4_renderer_legacy_record_fallback_binding(out_bindings,
							&binding_count, unit, dimensions[unit],
							out_needs_fallback, out_fallback_dims);
						continue;
					}
				}
				return status;
			}
			out_bindings[binding_count++] = *binding;
			continue;
		}
		/* A declared deferred source owns its logical unit. It must not
		 * silently fall through to a stale ambient binding when its authority
		 * or sampler dimension is unsupported. */
		if (deferred_fbo_owner_identity && unit == deferred_fbo_logical_unit) {
			te4_renderer_legacy_fbo_view fbo_view;
			te4_renderer_texture_desc texture_desc;

			if (!bridge->fbo_companion ||
				dimensions[unit] != TE4_RENDERER_TEXTURE_2D ||
				!te4_renderer_legacy_fbo_companion_lookup(
				bridge->fbo_companion, deferred_fbo_owner_identity,
				&fbo_view) || !fbo_view.authoritative)
				return TE4_RENDERER_UNSUPPORTED;
			fbo_view.color.logical_unit = unit;
			if (!te4_renderer_texture_binding_validate(&fbo_view.color) ||
				te4_renderer_legacy_texture_has_feedback(bridge, target,
					&fbo_view.color) ||
				te4_renderer_context_get_texture_desc(bridge->context,
					fbo_view.color.view.texture, &texture_desc, NULL) !=
						TE4_RENDERER_OK ||
				texture_desc.dimension != TE4_RENDERER_TEXTURE_2D ||
				(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
				return TE4_RENDERER_UNSUPPORTED;
			*out_deferred_binding_index = binding_count;
			out_bindings[binding_count++] = fbo_view.color;
			continue;
		}
		if (snapshot->texture_units[unit].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY)
			return TE4_RENDERER_UNSUPPORTED;
		if (!use_resolved_ambient_texture_units) {
			if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures) {
				if (snapshot->texture_units[unit].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
					te4_renderer_legacy_record_fallback_binding(out_bindings,
						&binding_count, unit, dimensions[unit],
						out_needs_fallback, out_fallback_dims);
					continue;
				}
				if (snapshot->texture_units[unit].status ==
					TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED) {
					te4_renderer_texture_desc ambient_desc;

					if (te4_renderer_context_get_texture_desc(bridge->context,
							snapshot->texture_units[unit].binding.view.texture,
							&ambient_desc, NULL) == TE4_RENDERER_OK &&
						ambient_desc.dimension != dimensions[unit]) {
						te4_renderer_legacy_record_fallback_binding(
							out_bindings, &binding_count, unit,
							dimensions[unit], out_needs_fallback,
							out_fallback_dims);
						continue;
					}
				}
			}
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (snapshot->texture_units[unit].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
			if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures) {
				te4_renderer_legacy_record_fallback_binding(out_bindings,
					&binding_count, unit, dimensions[unit],
					out_needs_fallback, out_fallback_dims);
				continue;
			}
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (snapshot->texture_units[unit].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED)
			return TE4_RENDERER_UNSUPPORTED;
		binding = &snapshot->texture_units[unit].binding;
		if (binding->logical_unit != unit)
			return TE4_RENDERER_INVALID_STATE;
		status = te4_renderer_legacy_triangle_batch_validate_binding(bridge,
			target, binding, dimensions[unit]);
		if (status != TE4_RENDERER_OK) {
			if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures) {
				te4_renderer_texture_desc ambient_desc;

				if (te4_renderer_context_get_texture_desc(bridge->context,
						binding->view.texture, &ambient_desc, NULL) ==
							TE4_RENDERER_OK &&
					ambient_desc.dimension != dimensions[unit]) {
					te4_renderer_legacy_record_fallback_binding(out_bindings,
						&binding_count, unit, dimensions[unit],
						out_needs_fallback, out_fallback_dims);
					continue;
				}
			}
			return status;
		}
		out_bindings[binding_count++] = *binding;
	}
	*out_binding_count = binding_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_status
te4_renderer_legacy_texture_prepare_custom_bindings(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_state_snapshot *snapshot,
	const te4_renderer_shader_draw_payload *payload,
	te4_renderer_bool preserve_owner_view_transform,
	const void *deferred_fbo_owner_identity,
	te4_renderer_texture_binding out_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	uint32_t *out_binding_count,
	te4_renderer_texture_view *out_geometry_view,
	te4_renderer_bool *out_defer_unit0_fbo_alias,
	te4_renderer_bool out_needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	te4_renderer_texture_dimension out_fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS])
{
	te4_renderer_bool used[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension
		dimensions[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_bool geometry_view_required = TE4_RENDERER_FALSE;
	size_t value_index;
	uint32_t unit;
	uint32_t binding_count = 0;

	if (out_binding_count) *out_binding_count = 0;
	if (out_defer_unit0_fbo_alias) *out_defer_unit0_fbo_alias = TE4_RENDERER_FALSE;
	if (out_needs_fallback)
		memset(out_needs_fallback, 0,
			sizeof(te4_renderer_bool) * TE4_RENDERER_MAX_TEXTURE_BINDINGS);
	if (out_fallback_dims)
		memset(out_fallback_dims, 0,
			sizeof(te4_renderer_texture_dimension) *
				TE4_RENDERER_MAX_TEXTURE_BINDINGS);
	if (!bridge || !snapshot || !payload || !out_bindings ||
		!out_binding_count || !out_geometry_view ||
		!out_needs_fallback || !out_fallback_dims)
		return TE4_RENDERER_INVALID_ARGUMENT;
	memset(out_geometry_view, 0, sizeof(*out_geometry_view));
	te4_renderer_legacy_texture_view_set_identity(out_geometry_view);
	memset(used, 0, sizeof(used));
	memset(dimensions, 0, sizeof(dimensions));
	for (value_index = 0;
		value_index < te4_renderer_shader_draw_payload_value_count(payload);
		++value_index) {
		te4_renderer_shader_draw_value_view value;
		uint32_t element;

		if (te4_renderer_shader_draw_payload_value_at(payload, value_index,
			&value) != TE4_RENDERER_OK)
			return TE4_RENDERER_INVALID_STATE;
		if (!te4_renderer_shader_value_type_is_sampler(value.type))
			continue;
		if (value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_2D &&
			value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_3D)
			return TE4_RENDERER_UNSUPPORTED;
		for (element = 0; element < value.array_length; ++element) {
			te4_renderer_texture_dimension dimension =
				value.type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D ?
					TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D;

			unit = value.logical_texture_units[element];
			if (unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
				return TE4_RENDERER_UNSUPPORTED;
			if (used[unit] && dimensions[unit] != dimension)
				return TE4_RENDERER_UNSUPPORTED;
			used[unit] = TE4_RENDERER_TRUE;
			dimensions[unit] = dimension;
		}
	}
	for (unit = 0; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
		te4_renderer_texture_binding binding;
		te4_renderer_texture_desc texture_desc;
		te4_renderer_status desc_status;

		if (!used[unit]) continue;
		if (snapshot->texture_units[unit].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
			if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures) {
				te4_renderer_legacy_record_fallback_binding(out_bindings,
					&binding_count, unit, dimensions[unit],
					out_needs_fallback, out_fallback_dims);
				continue;
			}
			return TE4_RENDERER_UNSUPPORTED;
		}
		if (snapshot->texture_units[unit].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED)
			return TE4_RENDERER_UNSUPPORTED;
		binding = snapshot->texture_units[unit].binding;
		if (unit == 0) {
			if (preserve_owner_view_transform &&
				!te4_renderer_legacy_texture_view_is_identity(
					&binding.view)) {
				*out_geometry_view = binding.view;
				geometry_view_required = TE4_RENDERER_TRUE;
			}
			/*
			 * Surface UVs already address their padded allocation. For a
			 * resolved owner such as an FBO, a non-identity view is lowered
			 * into the shared vertex UVs after the exact sampler set is known.
			 */
			te4_renderer_legacy_texture_view_set_identity(&binding.view);
		}
		desc_status = te4_renderer_context_get_texture_desc(bridge->context,
			binding.view.texture, &texture_desc, NULL);
		if (unit >= 1u && bridge->fallback_unbound_auxiliary_textures &&
			desc_status == TE4_RENDERER_OK &&
			texture_desc.dimension != dimensions[unit]) {
			te4_renderer_legacy_record_fallback_binding(out_bindings,
				&binding_count, unit, dimensions[unit],
				out_needs_fallback, out_fallback_dims);
			continue;
		}
		if (!te4_renderer_texture_binding_validate(&binding) ||
			!te4_renderer_legacy_texture_view_is_identity(&binding.view) ||
			te4_renderer_legacy_texture_has_feedback(bridge,
				snapshot->target.target, &binding))
			return TE4_RENDERER_UNSUPPORTED;
		if (desc_status != TE4_RENDERER_OK ||
			texture_desc.dimension != dimensions[unit] ||
			(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
			return TE4_RENDERER_UNSUPPORTED;
		out_bindings[binding_count++] = binding;
	}
	/*
	 * One vertex UV cannot represent a unit-0 view transform while keeping
	 * additional sampler coordinates unchanged, nor can vertex UV lowering
	 * redirect shaders that derive unit-0 coordinates from legacy
	 * gl_FragCoord. When unit 0 comes from an authoritative FBO companion,
	 * defer to its cached identity-UV sampling alias (materialized right
	 * before draw) so both auxiliary samplers (e.g. main_fbo sampling tex +
	 * noisevol) and gl_FragCoord-derived coordinates sample the expected
	 * legacy bottom-up orientation.
	 */
	{
		te4_renderer_bool uses_legacy_fragcoord =
			snapshot->shader.mode ==
				TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
			te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
				bridge->shader_companion, snapshot->shader.program);

		if (geometry_view_required &&
			(binding_count != 1 || uses_legacy_fragcoord)) {
			te4_renderer_legacy_fbo_view fbo_view;

			if (out_defer_unit0_fbo_alias && deferred_fbo_owner_identity &&
				bridge->fbo_companion &&
				dimensions[0] == TE4_RENDERER_TEXTURE_2D &&
				te4_renderer_legacy_fbo_companion_lookup(bridge->fbo_companion,
					deferred_fbo_owner_identity, &fbo_view) &&
				fbo_view.authoritative &&
				te4_renderer_legacy_texture_binding_equal(
					&snapshot->texture_units[0].binding, &fbo_view.color)) {
				*out_defer_unit0_fbo_alias = TE4_RENDERER_TRUE;
				te4_renderer_legacy_texture_view_set_identity(
					out_geometry_view);
			} else if (binding_count != 1 ||
				out_geometry_view->uv_scale[1] < 0.0f) {
				return TE4_RENDERER_UNSUPPORTED;
			}
		}
	}
	*out_binding_count = binding_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_legacy_texture_target_equal(
	const te4_renderer_target_signature *left,
	const te4_renderer_target_signature *right)
{
	return left && right && left->color_format == right->color_format &&
		left->has_depth == right->has_depth &&
		left->depth_format == right->depth_format &&
		left->sample_count == right->sample_count;
}

static te4_renderer_status te4_renderer_legacy_texture_reserve_pipelines(
	te4_renderer_legacy_texture_draw_bridge *bridge)
{
	te4_renderer_legacy_texture_pipeline_record *pipelines;
	size_t capacity;

	if (bridge->pipeline_count < bridge->pipeline_capacity)
		return TE4_RENDERER_OK;
	capacity = bridge->pipeline_capacity ?
		bridge->pipeline_capacity * 2u : 4u;
	if (capacity < bridge->pipeline_capacity ||
		capacity > SIZE_MAX / sizeof(*pipelines))
		return TE4_RENDERER_OUT_OF_MEMORY;
	pipelines = (te4_renderer_legacy_texture_pipeline_record *)realloc(
		bridge->pipelines, capacity * sizeof(*pipelines));
	if (!pipelines) return TE4_RENDERER_OUT_OF_MEMORY;
	bridge->pipelines = pipelines;
	bridge->pipeline_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_legacy_texture_target_signature(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle target,
	te4_renderer_target_signature *out_signature)
{
	te4_renderer_render_target_info info;
	te4_renderer_status status;

	if (te4_renderer_handle_is_null(target))
		return te4_renderer_context_window_target_signature(bridge->context,
			out_signature);
	status = te4_renderer_context_render_target_info(bridge->context, target,
		&info);
	if (status == TE4_RENDERER_OK) *out_signature = info.signature;
	return status;
}

static te4_renderer_status te4_renderer_legacy_texture_cache_pipeline(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_target_signature signature, te4_renderer_bool window,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_bool depth_test,
	te4_renderer_handle shader_program,
	te4_renderer_builtin_program default_builtin_program,
	te4_renderer_bool optional_custom,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error)
{
	te4_renderer_pipeline_desc pipeline;
	te4_renderer_status status;
	te4_renderer_builtin_program builtin_program;
	size_t index;

	*out_pipeline = te4_renderer_null_handle();
	builtin_program = te4_renderer_handle_is_null(shader_program) ?
		default_builtin_program : TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	if (te4_renderer_handle_is_null(shader_program) &&
		builtin_program != TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		builtin_program != TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D)
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy draw pipeline builtin program is invalid");
	for (index = 0; index < bridge->pipeline_count; ++index) {
		if (bridge->pipelines[index].blend_mode == blend_mode &&
			bridge->pipelines[index].depth_test == depth_test &&
			te4_renderer_handle_equal(
				bridge->pipelines[index].shader_program, shader_program) &&
			bridge->pipelines[index].builtin_program == builtin_program &&
			te4_renderer_legacy_texture_target_equal(
				&bridge->pipelines[index].target, &signature)) {
			*out_pipeline = bridge->pipelines[index].pipeline;
			return TE4_RENDERER_OK;
		}
	}
	status = te4_renderer_legacy_texture_reserve_pipelines(bridge);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_texture_draw_error(error, status,
			"unable to grow the legacy Texture pipeline cache");
	memset(&pipeline, 0, sizeof(pipeline));
	pipeline.shader_program = shader_program;
	pipeline.builtin_program = builtin_program;
	pipeline.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	pipeline.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	pipeline.blend_mode = blend_mode;
	pipeline.depth_test = depth_test;
	pipeline.depth_write = depth_test;
	pipeline.depth_compare = depth_test ?
		TE4_RENDERER_COMPARE_LESS_EQUAL : TE4_RENDERER_COMPARE_ALWAYS;
	pipeline.cull_mode = TE4_RENDERER_CULL_NONE;
	pipeline.target = signature;
	status = (optional_custom ? te4_renderer_optional_custom_pipeline_create :
		te4_renderer_context_create_pipeline)(bridge->context, &pipeline,
		window ?
			(builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D ?
				"legacy-vertex-color-default-window" :
				"legacy-texture-default-window") :
			(builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D ?
				"legacy-vertex-color-default-offscreen" :
				"legacy-texture-default-offscreen"),
		out_pipeline, error);
	if (status != TE4_RENDERER_OK) return status;
	bridge->pipelines[bridge->pipeline_count].target = signature;
	bridge->pipelines[bridge->pipeline_count].blend_mode = blend_mode;
	bridge->pipelines[bridge->pipeline_count].depth_test = depth_test;
	bridge->pipelines[bridge->pipeline_count].shader_program = shader_program;
	bridge->pipelines[bridge->pipeline_count].builtin_program = builtin_program;
	bridge->pipelines[bridge->pipeline_count].pipeline = *out_pipeline;
	++bridge->pipeline_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_legacy_texture_resolve_pipeline(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle target,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_bool depth_test,
	te4_renderer_handle shader_program,
	te4_renderer_builtin_program default_builtin_program,
	te4_renderer_bool optional_custom,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error)
{
	te4_renderer_target_signature signature;
	te4_renderer_status status;

	status = te4_renderer_legacy_texture_target_signature(bridge, target,
		&signature);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_texture_draw_error(error, status,
			"unable to resolve the legacy draw target signature");
	return te4_renderer_legacy_texture_cache_pipeline(bridge, signature,
		te4_renderer_handle_is_null(target), blend_mode, depth_test,
		shader_program, default_builtin_program,
		optional_custom, out_pipeline, error);
}

te4_renderer_status te4_renderer_legacy_texture_draw_bridge_prewarm_shader(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_handle shader_program,
	te4_renderer_error *error)
{
	const te4_renderer_target_signature signature = {
		TE4_RENDERER_FORMAT_RGBA8_UNORM, TE4_RENDERER_FALSE,
		TE4_RENDERER_FORMAT_UNDEFINED, 1u
	};
	te4_renderer_handle pipeline;

	if (error) error->message[0] = '\0';
	if (!bridge || te4_renderer_handle_is_null(shader_program))
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT, "prewarm requires a bridge and program");
	return te4_renderer_legacy_texture_cache_pipeline(bridge, signature,
		TE4_RENDERER_FALSE, TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_FALSE,
		shader_program,
		TE4_RENDERER_BUILTIN_PROGRAM_NONE, TE4_RENDERER_TRUE, &pipeline, error);
}

size_t te4_renderer_legacy_texture_draw_bridge_pipeline_count(
	const te4_renderer_legacy_texture_draw_bridge *bridge)
{
	return bridge ? bridge->pipeline_count : 0;
}

te4_renderer_status te4_renderer_legacy_texture_draw_bridge_create(
	te4_renderer_context *context,
	te4_renderer_legacy_surface_mirror *surface_mirror,
	te4_renderer_legacy_state_adapter *state_adapter,
	te4_renderer_legacy_shader_companion *shader_companion,
	te4_renderer_legacy_fbo_companion *fbo_companion,
	te4_renderer_legacy_texture_draw_bridge **out_bridge,
	te4_renderer_error *error)
{
	te4_renderer_legacy_texture_draw_bridge *bridge;
	te4_renderer_handle pipeline;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (out_bridge) *out_bridge = NULL;
	if (!context || !surface_mirror || !state_adapter || !out_bridge)
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"context, mirror, state adapter, and bridge output are required");
	bridge = (te4_renderer_legacy_texture_draw_bridge *)calloc(1,
		sizeof(*bridge));
	if (!bridge)
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy Texture draw bridge");
	bridge->context = context;
	bridge->surface_mirror = surface_mirror;
	bridge->state_adapter = state_adapter;
	bridge->shader_companion = shader_companion;
	bridge->fbo_companion = fbo_companion;
	status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
		te4_renderer_null_handle(), TE4_RENDERER_BLEND_NORMAL,
		TE4_RENDERER_FALSE, te4_renderer_null_handle(),
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
		TE4_RENDERER_FALSE, &pipeline, error);
	/* Multisample and future window formats stay on the explicit fallback. */
	if (status == TE4_RENDERER_UNSUPPORTED) {
		if (error) error->message[0] = '\0';
		*out_bridge = bridge;
		return TE4_RENDERER_OK;
	}
	if (status != TE4_RENDERER_OK) {
		free(bridge->pipelines);
		free(bridge);
		return status;
	}
	*out_bridge = bridge;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_texture_draw_bridge_destroy(
	te4_renderer_legacy_texture_draw_bridge *bridge)
{
	te4_renderer_error ignored_error;
	size_t index;

	if (!bridge) return;
	if (!te4_renderer_handle_is_null(bridge->custom_white_texture))
		(void)te4_renderer_context_destroy_texture(bridge->context,
			bridge->custom_white_texture, &ignored_error);
	if (!te4_renderer_handle_is_null(bridge->default_black_2d_texture))
		(void)te4_renderer_context_destroy_texture(bridge->context,
			bridge->default_black_2d_texture, &ignored_error);
	if (!te4_renderer_handle_is_null(bridge->default_black_3d_texture))
		(void)te4_renderer_context_destroy_texture(bridge->context,
			bridge->default_black_3d_texture, &ignored_error);
	for (index = 0; index < bridge->pipeline_count; ++index)
		(void)te4_renderer_context_destroy_pipeline(bridge->context,
			bridge->pipelines[index].pipeline, &ignored_error);
	free(bridge->scratch_vertices);
	free(bridge->scratch_indices);
	free(bridge->particle_positions_scratch);
	free(bridge->particle_colors_scratch);
	free(bridge->particle_uvs_scratch);
	free(bridge->quad_positions_scratch);
	free(bridge->quad_indices_template);
	free(bridge->pipelines);
	free(bridge);
}

void te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool ignore)
{
	if (!bridge) return;
	bridge->ignore_unused_default_texture_units =
		ignore ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

void te4_renderer_legacy_texture_draw_bridge_set_fallback_unbound_auxiliary_textures(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool enable)
{
	if (!bridge) return;
	bridge->fallback_unbound_auxiliary_textures =
		enable ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

void te4_renderer_legacy_texture_draw_bridge_set_defer_flush(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_bool defer_flush)
{
	if (!bridge) return;
	bridge->defer_flush =
		defer_flush ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_legacy_texture_maybe_flush(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_error *error)
{
	if (!bridge || bridge->defer_flush) return TE4_RENDERER_OK;
	return te4_renderer_context_flush(bridge->context, error);
}

te4_renderer_status
te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_error ignored_error;
	uint8_t pixels[4u * 4u * 4u];
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge)
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Texture draw bridge is required");
	if (!te4_renderer_handle_is_null(bridge->custom_white_texture))
		return TE4_RENDERER_OK;

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 4u;
	texture_desc.height = 4u;
	texture_desc.depth = 1u;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	status = te4_renderer_context_create_texture(bridge->context,
		&texture_desc, "legacy-private-white", &texture, error);
	if (status != TE4_RENDERER_OK) return status;

	memset(pixels, 0xff, sizeof(pixels));
	memset(&upload, 0, sizeof(upload));
	upload.texture = texture;
	upload.region.width = 4u;
	upload.region.height = 4u;
	upload.region.depth = 1u;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 4u * 4u;
	upload.slice_pitch = sizeof(pixels);
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	status = te4_renderer_context_upload_texture(bridge->context, &upload,
		error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_context_destroy_texture(bridge->context, texture,
			&ignored_error);
		return status;
	}
	bridge->custom_white_texture = texture;
	return TE4_RENDERER_OK;
}

static te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_binding_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_quad *quad,
	const te4_renderer_texture_binding *binding,
	te4_renderer_blend_mode blend_mode,
	te4_renderer_bool require_snapshot_blend,
	te4_renderer_bool preserve_view_transform,
	const void *deferred_fbo_owner_identity,
	te4_renderer_bool preflight_only,
	te4_renderer_bool require_custom_shader,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_quad lowered_quad;
	te4_renderer_triangle_quad triangles;
	te4_renderer_draw_desc draw;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_texture_binding bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_bool needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_view geometry_view;
	te4_renderer_handle shader_program = te4_renderer_null_handle();
	te4_renderer_handle pipeline;
	te4_renderer_status status;
	uint32_t binding_count = 0;
	uint32_t vertex;
	te4_renderer_bool custom_shader;
	te4_renderer_bool defer_unit0_fbo_alias = TE4_RENDERER_FALSE;

	memset(needs_fallback, 0, sizeof(needs_fallback));
	memset(fallback_dims, 0, sizeof(fallback_dims));
	memset(&geometry_view, 0, sizeof(geometry_view));
	te4_renderer_legacy_texture_view_set_identity(&geometry_view);

	if (!te4_renderer_legacy_texture_quad_is_finite(quad) ||
		!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot legacy draw state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (require_custom_shader && snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_DEFAULT)
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (bridge->ignore_unused_default_texture_units && !preflight_only &&
		snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT &&
		(snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM ||
		 !bridge->shader_companion))
		goto plain_quad;
validate_quad:
	custom_shader = snapshot.shader.mode ==
		TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM;
	if (!te4_renderer_legacy_texture_state_is_supported(&snapshot, binding,
		blend_mode, require_snapshot_blend,
		bridge->shader_companion != NULL,
		bridge->ignore_unused_default_texture_units) ||
		te4_renderer_legacy_texture_has_feedback(bridge,
			snapshot.target.target, binding))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (custom_shader) {
		shader_program = snapshot.shader.program;
		status = te4_renderer_legacy_shader_companion_snapshot_active(
			bridge->shader_companion, shader_program, &payload);
		if (status == TE4_RENDERER_UNSUPPORTED ||
			status == TE4_RENDERER_INVALID_ARGUMENT)
			goto plain_quad;
		if (status != TE4_RENDERER_OK) {
			te4_renderer_legacy_texture_draw_error(error, status,
				"unable to snapshot active legacy Shader values");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		status = te4_renderer_legacy_texture_prepare_custom_bindings(bridge,
			&snapshot, payload, preserve_view_transform,
			deferred_fbo_owner_identity, bindings,
			&binding_count, &geometry_view, &defer_unit0_fbo_alias,
			needs_fallback, fallback_dims);
		if (status == TE4_RENDERER_UNSUPPORTED)
			goto plain_quad;
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			te4_renderer_legacy_texture_draw_error(error, status,
				"unable to resolve active Shader texture bindings");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
	} else {
		te4_renderer_texture_desc texture_desc;

		if (te4_renderer_context_get_texture_desc(bridge->context,
			binding->view.texture, &texture_desc, NULL) != TE4_RENDERER_OK ||
			texture_desc.dimension != TE4_RENDERER_TEXTURE_2D ||
			(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		bindings[0] = *binding;
		binding_count = 1;
		if (!preserve_view_transform) {
			/* Legacy Surface methods already express allocation-space UVs. */
			bindings[0].view.uv_scale[0] = 1.0f;
			bindings[0].view.uv_scale[1] = 1.0f;
			bindings[0].view.uv_bias[0] = 0.0f;
			bindings[0].view.uv_bias[1] = 0.0f;
		}
	}
	status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
		snapshot.target.target, blend_mode, TE4_RENDERER_FALSE,
		shader_program, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
		custom_shader && bridge->ignore_unused_default_texture_units,
		&pipeline, error);
	if (status == TE4_RENDERER_UNSUPPORTED ||
		status == TE4_RENDERER_PIPELINE_REJECTED) {
plain_quad:
		/* No alias, placeholder, or draw has been recorded. Restart only
		 * the local validation with the original unlowered UVs. */
		te4_renderer_shader_draw_payload_release(payload);
		if (require_custom_shader) return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
		if (preflight_only || !bridge->ignore_unused_default_texture_units ||
			snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_DEFAULT)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		te4_renderer_legacy_log_degraded("custom quad unavailable: using primary texture");
		payload = NULL;
		shader_program = te4_renderer_null_handle();
		snapshot.shader.mode = TE4_RENDERER_LEGACY_SHADER_DEFAULT;
		defer_unit0_fbo_alias = TE4_RENDERER_FALSE;
		memset(needs_fallback, 0, sizeof(needs_fallback));
		if (error) error->message[0] = '\0';
		goto validate_quad;
	}
	if (status != TE4_RENDERER_OK) {
		te4_renderer_shader_draw_payload_release(payload);
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	lowered_quad = *quad;
	if (custom_shader &&
		!te4_renderer_legacy_texture_view_is_identity(&geometry_view)) {
		for (vertex = 0; vertex < 4; ++vertex) {
			lowered_quad.uv[vertex][0] =
				quad->uv[vertex][0] * geometry_view.uv_scale[0] +
				geometry_view.uv_bias[0];
			lowered_quad.uv[vertex][1] =
				quad->uv[vertex][1] * geometry_view.uv_scale[1] +
				geometry_view.uv_bias[1];
		}
		if (!te4_renderer_legacy_texture_quad_is_finite(&lowered_quad)) {
			te4_renderer_shader_draw_payload_release(payload);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
	}
	te4_renderer_legacy_quad_to_triangles(&lowered_quad, &triangles);
	memset(&draw, 0, sizeof(draw));
	draw.target = snapshot.target.target;
	draw.pipeline = pipeline;
	draw.vertices = triangles.vertices;
	draw.vertex_count = 4;
	draw.indices = triangles.indices;
	draw.index_count = 6;
	draw.shader_payload = payload;
	status = te4_renderer_draw_state_2d_logical(
		snapshot.target.pixel_extent.width,
		snapshot.target.pixel_extent.height,
		snapshot.target.coordinate_width,
		snapshot.target.coordinate_height, &snapshot.model_matrix,
		&draw.state);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_legacy_texture_draw_error(error, status,
			"legacy Texture projection is invalid");
		te4_renderer_shader_draw_payload_release(payload);
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	{
		te4_renderer_bool empty_clip = TE4_RENDERER_FALSE;

		if (!te4_renderer_legacy_apply_scissor_state(&snapshot, &draw.state,
				&empty_clip) || empty_clip) {
			te4_renderer_shader_draw_payload_release(payload);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
	}
	if (preflight_only) {
		te4_renderer_shader_draw_payload_release(payload);
		return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
	}
	if (defer_unit0_fbo_alias) {
		status = te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
			bridge->fbo_companion, deferred_fbo_owner_identity, 0u,
			&bindings[0], error);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"legacy FBO sampling alias materialization failed");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
	}
	{
		te4_renderer_bool materialized_fallback = TE4_RENDERER_FALSE;
		te4_renderer_bool has_irreversible_side_effect = defer_unit0_fbo_alias;

		status = te4_renderer_legacy_materialize_fallback_bindings(bridge,
			bindings, binding_count, needs_fallback, fallback_dims,
			&materialized_fallback, error);
		if (materialized_fallback)
			has_irreversible_side_effect = TE4_RENDERER_TRUE;
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			if (status == TE4_RENDERER_UNSUPPORTED &&
				!has_irreversible_side_effect)
				return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"legacy default black placeholder texture materialization failed");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		draw.texture_binding_count = binding_count;
		memcpy(draw.texture_bindings, bindings,
			binding_count * sizeof(bindings[0]));
		status = te4_renderer_context_draw_indexed(bridge->context, &draw,
			error);
		te4_renderer_shader_draw_payload_release(payload);
		if (status == TE4_RENDERER_UNSUPPORTED)
			return has_irreversible_side_effect
				? TE4_RENDERER_LEGACY_DRAW_FAILED
				: TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (status != TE4_RENDERER_OK)
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	status = te4_renderer_legacy_texture_maybe_flush(bridge, error);
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_quad_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_surface_view surface;
	te4_renderer_texture_binding binding;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Texture bridge and quad descriptor are required");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!desc->owner_identity ||
		!te4_renderer_legacy_texture_quad_is_finite(&desc->quad) ||
		!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (!te4_renderer_legacy_surface_mirror_lookup(bridge->surface_mirror,
		desc->owner_identity, &surface))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	memset(&binding, 0, sizeof(binding));
	binding.logical_unit = 0;
	binding.view = surface.view;
	binding.sampler = surface.sampler;
	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad(
		bridge, &desc->quad, &binding, TE4_RENDERER_BLEND_NORMAL,
		TE4_RENDERER_TRUE, TE4_RENDERER_FALSE, NULL, TE4_RENDERER_FALSE,
		TE4_RENDERER_FALSE, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_desc *desc,
	te4_renderer_error *error)
{
	if (error) error->message[0] = '\0';
	if (!bridge || !desc ||
		!te4_renderer_texture_binding_validate(&desc->binding) ||
		desc->binding.logical_unit != 0 ||
		desc->blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		desc->blend_mode > TE4_RENDERER_BLEND_REPLACE) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolved Texture binding, blend, and quad are required");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad(
		bridge, &desc->quad, &desc->binding, desc->blend_mode,
		TE4_RENDERER_FALSE, TE4_RENDERER_TRUE,
		desc->deferred_fbo_owner_identity, TE4_RENDERER_FALSE,
		desc->require_custom_shader, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_desc *desc,
	te4_renderer_error *error)
{
	if (error) error->message[0] = '\0';
	if (!bridge || !desc ||
		!te4_renderer_texture_binding_validate(&desc->binding) ||
		desc->binding.logical_unit != 0 ||
		desc->blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		desc->blend_mode > TE4_RENDERER_BLEND_REPLACE) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolved Texture binding, blend, and quad are required");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad(
		bridge, &desc->quad, &desc->binding, desc->blend_mode,
		TE4_RENDERER_FALSE, TE4_RENDERER_TRUE,
		desc->deferred_fbo_owner_identity, TE4_RENDERER_TRUE,
		desc->require_custom_shader, error);
}

static te4_renderer_legacy_draw_result te4_renderer_legacy_unsafe_particle_geometry(
	const te4_renderer_legacy_texture_draw_bridge *bridge, const char *reason)
{
	if (te4_renderer_context_is_failed(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (!bridge->ignore_unused_default_texture_units ||
		!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	te4_renderer_legacy_log_degraded(reason);
	return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
}

static te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch_internal(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_triangle_batch_desc *desc,
	te4_renderer_bool particle_batch,
	te4_renderer_bool optional_overlay,
	te4_renderer_bool use_resolved_ambient_texture_units,
	const void *deferred_fbo_owner_identity,
	uint32_t deferred_fbo_logical_unit,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_texture_binding bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_bool needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_vertex_2d *vertices = NULL;
	uint16_t *indices = NULL;
	te4_renderer_draw_desc draw;
	te4_renderer_draw_state draw_state;
	te4_renderer_handle shader_program = te4_renderer_null_handle();
	te4_renderer_handle draw_target = te4_renderer_null_handle();
	te4_renderer_handle pipeline;
	te4_renderer_status status;
	uint64_t state_gen = 0u;
	uint32_t binding_count = 0;
	uint32_t deferred_binding_index = UINT32_MAX;
	uint32_t index_count;
	uint32_t binding;
	uint32_t vertex;
	te4_renderer_bool custom_shader = TE4_RENDERER_FALSE;
	te4_renderer_bool substituted_shader = TE4_RENDERER_FALSE;
	/* Particles supply their own blend mode independently of legacy state. */
	const te4_renderer_bool require_snapshot_blend = !particle_batch;
	te4_renderer_bool tb_cache_hit = TE4_RENDERER_FALSE;
	te4_renderer_bool materialized_fallback = TE4_RENDERER_FALSE;

	memset(needs_fallback, 0, sizeof(needs_fallback));
	memset(fallback_dims, 0, sizeof(fallback_dims));
	if (error) error->message[0] = '\0';
	if (!bridge || !desc ||
		desc->available_texture_binding_count >
			TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		desc->blend_mode < TE4_RENDERER_BLEND_NORMAL ||
		desc->blend_mode > TE4_RENDERER_BLEND_REPLACE) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy triangle batch descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (deferred_fbo_owner_identity &&
		deferred_fbo_logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy triangle batch deferred FBO unit is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	/* Finite particle inputs can overflow during rotation and scaling. */
	if (!te4_renderer_legacy_triangle_batch_geometry_is_valid(desc))
		return particle_batch ? te4_renderer_legacy_unsafe_particle_geometry(
			bridge, "particle skipped: non-finite transformed geometry") :
			TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	index_count = desc->indices ? desc->index_count : desc->vertex_count;
	for (binding = 0;
		binding < desc->available_texture_binding_count; ++binding) {
		uint32_t prior;

		if (!te4_renderer_texture_binding_validate(
			&desc->available_texture_bindings[binding])) {
			(void)te4_renderer_legacy_texture_draw_error(error,
				TE4_RENDERER_INVALID_ARGUMENT,
				"legacy triangle batch contains an invalid binding");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		for (prior = 0; prior < binding; ++prior) {
			if (desc->available_texture_bindings[prior].logical_unit ==
				desc->available_texture_bindings[binding].logical_unit) {
				(void)te4_renderer_legacy_texture_draw_error(error,
					TE4_RENDERER_INVALID_ARGUMENT,
					"legacy triangle batch contains duplicate logical units");
				return TE4_RENDERER_LEGACY_DRAW_FAILED;
			}
		}
		if (deferred_fbo_owner_identity &&
			desc->available_texture_bindings[binding].logical_unit ==
				deferred_fbo_logical_unit) {
			(void)te4_renderer_legacy_texture_draw_error(error,
				TE4_RENDERER_INVALID_ARGUMENT,
				"legacy triangle batch has ambiguous immediate and deferred bindings");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
	}
	state_gen = te4_renderer_legacy_state_draw_generation(
		bridge->state_adapter);
	if (!desc->require_custom_shader && state_gen != 0u &&
		state_gen == bridge->tb_cache_generation &&
		desc->blend_mode == bridge->tb_cache_blend_mode &&
		require_snapshot_blend == bridge->tb_cache_require_snapshot_blend) {
		if (te4_renderer_handle_is_null(bridge->tb_cache_target)) {
			te4_renderer_target_signature current_sig;

			if (te4_renderer_context_window_target_signature(bridge->context,
					&current_sig) == TE4_RENDERER_OK &&
				te4_renderer_legacy_texture_target_equal(&current_sig,
					&bridge->tb_cache_target_signature))
				tb_cache_hit = TE4_RENDERER_TRUE;
		} else {
			tb_cache_hit = TE4_RENDERER_TRUE;
		}
	}
	if (tb_cache_hit) {
		const te4_renderer_texture_binding *unit_zero =
			te4_renderer_legacy_triangle_batch_find_binding(desc, 0);

		draw_target = bridge->tb_cache_target;
		pipeline = bridge->tb_cache_pipeline;
		draw_state = bridge->tb_cache_draw_state;
		if (!unit_zero) status = TE4_RENDERER_UNSUPPORTED;
		else {
			status = te4_renderer_legacy_triangle_batch_validate_binding(
				bridge, draw_target, unit_zero, TE4_RENDERER_TEXTURE_2D);
			if (status == TE4_RENDERER_OK) {
				bindings[0] = *unit_zero;
				binding_count = 1;
			}
		}
	} else {
		status = te4_renderer_legacy_state_snapshot_current(
			bridge->state_adapter, &snapshot);
		if (status != TE4_RENDERER_OK) {
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"unable to snapshot legacy triangle batch state");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
			return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
		if (desc->require_custom_shader &&
			snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM)
			return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
		if (bridge->ignore_unused_default_texture_units &&
			snapshot.shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT &&
			(snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM ||
			 !bridge->shader_companion)) {
			snapshot.shader.mode = TE4_RENDERER_LEGACY_SHADER_DEFAULT;
			substituted_shader = TE4_RENDERER_TRUE;
		}
		custom_shader = snapshot.shader.mode ==
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM;
		if (!te4_renderer_legacy_triangle_batch_state_is_supported(&snapshot,
			desc->blend_mode, require_snapshot_blend,
			bridge->shader_companion != NULL)) {
			if (error && bridge->fallback_unbound_auxiliary_textures)
				snprintf(error->message, sizeof(error->message),
					"state unsupported (shader_mode=%d blend=%d depth=%d target=%d)",
					(int)snapshot.shader.mode, (int)snapshot.blend_mode,
					(int)snapshot.depth_test, (int)snapshot.target.status);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
		draw_target = snapshot.target.target;
		if (custom_shader) {
			shader_program = snapshot.shader.program;
			status = te4_renderer_legacy_shader_companion_snapshot_active(
				bridge->shader_companion, shader_program, &payload);
			if (status == TE4_RENDERER_UNSUPPORTED ||
				status == TE4_RENDERER_INVALID_ARGUMENT) {
				if (bridge->ignore_unused_default_texture_units)
					goto plain_batch;
				if (error && bridge->fallback_unbound_auxiliary_textures)
					snprintf(error->message, sizeof(error->message),
						"active shader payload snapshot %s",
						te4_renderer_status_name(status));
				return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
			}
			if (status != TE4_RENDERER_OK) {
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"unable to snapshot the active Map Shader payload");
				return TE4_RENDERER_LEGACY_DRAW_FAILED;
			}
			status =
				te4_renderer_legacy_triangle_batch_prepare_custom_bindings(
					bridge, draw_target, desc, payload, &snapshot,
					use_resolved_ambient_texture_units,
					deferred_fbo_owner_identity, deferred_fbo_logical_unit,
					bindings, &binding_count, &deferred_binding_index,
					needs_fallback, fallback_dims);
			if (bridge->ignore_unused_default_texture_units &&
				status == TE4_RENDERER_UNSUPPORTED) {
				if (!particle_batch) goto plain_batch;
				te4_renderer_shader_draw_payload_release(payload);
				te4_renderer_legacy_log_degraded("particle skipped: unsafe sampler or feedback");
				return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
			}
			if (particle_batch && bridge->ignore_unused_default_texture_units &&
				status == TE4_RENDERER_OK) {
				for (binding = 0; binding < binding_count; ++binding) {
					if (!needs_fallback[binding]) continue;
					te4_renderer_shader_draw_payload_release(payload);
					te4_renderer_legacy_log_degraded("particle skipped: missing auxiliary texture");
					return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
				}
			}
		} else {
			const te4_renderer_texture_binding *unit_zero =
				te4_renderer_legacy_triangle_batch_find_binding(desc, 0);

			if (!unit_zero) status = TE4_RENDERER_UNSUPPORTED;
			else {
				status = te4_renderer_legacy_triangle_batch_validate_binding(
					bridge, draw_target, unit_zero, TE4_RENDERER_TEXTURE_2D);
				if (status == TE4_RENDERER_OK) {
					bindings[0] = *unit_zero;
					binding_count = 1;
				}
			}
		}
	}
	if (substituted_shader) {
plain_batch: ;
		/* Only an explicit primary texture may stand in for a shader.
		 * Never materialize a deferred sampler or cache substituted state. */
		const te4_renderer_texture_binding *primary =
			te4_renderer_legacy_triangle_batch_find_binding(desc, 0);

		te4_renderer_shader_draw_payload_release(payload);
		if (desc->require_custom_shader) {
			if (error) error->message[0] = '\0';
			return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
		}
		if (optional_overlay) return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		payload = NULL;
		substituted_shader = TE4_RENDERER_TRUE;
		custom_shader = TE4_RENDERER_FALSE;
		shader_program = te4_renderer_null_handle();
		deferred_binding_index = UINT32_MAX;
		memset(needs_fallback, 0, sizeof(needs_fallback));
		if (error) error->message[0] = '\0';
		if (!primary || te4_renderer_handle_equal(primary->view.texture,
				bridge->custom_white_texture) ||
			te4_renderer_legacy_triangle_batch_validate_binding(bridge,
				draw_target, primary, TE4_RENDERER_TEXTURE_2D) != TE4_RENDERER_OK) {
			te4_renderer_legacy_log_degraded("custom overlay skipped: no safe primary texture");
			return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
		}
		te4_renderer_legacy_log_degraded(particle_batch ?
			"custom particle unavailable: using sprite" :
			"custom map shader unavailable: using primary texture");
		bindings[0] = *primary;
		binding_count = 1;
		status = TE4_RENDERER_OK;
	}
	if (status == TE4_RENDERER_UNSUPPORTED) {
		if (error && !error->message[0] &&
			bridge->fallback_unbound_auxiliary_textures)
			snprintf(error->message, sizeof(error->message),
				custom_shader ?
					"custom shader texture bindings unsupported" :
					"unit 0 texture binding missing or unsupported");
		te4_renderer_shader_draw_payload_release(payload);
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}
	if (status != TE4_RENDERER_OK) {
		te4_renderer_shader_draw_payload_release(payload);
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to resolve legacy triangle batch bindings");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!tb_cache_hit) {
		status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
			draw_target, desc->blend_mode, TE4_RENDERER_FALSE,
			shader_program, TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
			custom_shader && bridge->ignore_unused_default_texture_units,
			&pipeline, error);
		if (custom_shader && bridge->ignore_unused_default_texture_units &&
			(status == TE4_RENDERER_PIPELINE_REJECTED ||
			 status == TE4_RENDERER_UNSUPPORTED)) {
			if (particle_batch && (binding_count != 1 ||
					bindings[0].logical_unit != 0)) {
				te4_renderer_shader_draw_payload_release(payload);
				if (error) error->message[0] = '\0';
				te4_renderer_legacy_log_degraded("particle overlay skipped: pipeline unavailable");
				return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
			}
			goto plain_batch;
		}
		if (status == TE4_RENDERER_UNSUPPORTED) {
			if (error && !error->message[0] &&
				bridge->fallback_unbound_auxiliary_textures)
				snprintf(error->message, sizeof(error->message),
					"pipeline resolution unsupported");
			te4_renderer_shader_draw_payload_release(payload);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
	}
	if (te4_renderer_size_count_overflows(desc->vertex_count, sizeof(*vertices)) ||
		te4_renderer_size_count_overflows(index_count, sizeof(*indices))) {
		te4_renderer_shader_draw_payload_release(payload);
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy triangle batch geometry size overflows");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_texture_ensure_scratch(bridge,
			(size_t)desc->vertex_count, (size_t)index_count,
			&vertices, &indices)) {
		te4_renderer_shader_draw_payload_release(payload);
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy triangle batch snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	for (vertex = 0; vertex < desc->vertex_count; ++vertex) {
		vertices[vertex].position[0] = desc->positions[vertex * 2u];
		vertices[vertex].position[1] = desc->positions[vertex * 2u + 1u];
		vertices[vertex].position[2] = 0.0f;
		memcpy(vertices[vertex].color, &desc->colors[vertex * 4u],
			sizeof(vertices[vertex].color));
		memcpy(vertices[vertex].uv, &desc->uvs[vertex * 2u],
			sizeof(vertices[vertex].uv));
	}
	if (desc->indices)
		memcpy(indices, desc->indices,
			(size_t)index_count * sizeof(*indices));
	else {
		for (vertex = 0; vertex < index_count; ++vertex)
			indices[vertex] = (uint16_t)vertex;
	}
	if (!tb_cache_hit) {
		te4_renderer_bool empty_clip = TE4_RENDERER_FALSE;

		status = te4_renderer_draw_state_2d_logical(
			snapshot.target.pixel_extent.width,
			snapshot.target.pixel_extent.height,
			snapshot.target.coordinate_width,
			snapshot.target.coordinate_height, &snapshot.model_matrix,
			&draw_state);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"legacy triangle batch draw state is invalid");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (!te4_renderer_legacy_apply_scissor_state(&snapshot, &draw_state,
				&empty_clip) || empty_clip) {
			if (substituted_shader)
				return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
			if (error && !error->message[0] &&
				bridge->fallback_unbound_auxiliary_textures)
				snprintf(error->message, sizeof(error->message),
					empty_clip ? "scissor clip is empty" :
						"scissor state unsupported");
			te4_renderer_shader_draw_payload_release(payload);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
		if (!custom_shader && !substituted_shader && state_gen != 0u) {
			te4_renderer_bool can_cache = TE4_RENDERER_TRUE;

			if (te4_renderer_handle_is_null(draw_target)) {
				can_cache = te4_renderer_context_window_target_signature(
					bridge->context, &bridge->tb_cache_target_signature) ==
					TE4_RENDERER_OK;
			}
			if (can_cache) {
				bridge->tb_cache_generation = state_gen;
				bridge->tb_cache_blend_mode = desc->blend_mode;
				bridge->tb_cache_require_snapshot_blend =
					require_snapshot_blend;
				bridge->tb_cache_target = draw_target;
				bridge->tb_cache_pipeline = pipeline;
				bridge->tb_cache_draw_state = draw_state;
			}
		}
	}
	if (deferred_binding_index != UINT32_MAX) {
		status =
			te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
				bridge->fbo_companion, deferred_fbo_owner_identity,
				deferred_fbo_logical_unit,
				&bindings[deferred_binding_index], error);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_shader_draw_payload_release(payload);
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"legacy FBO sampling alias materialization failed");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
	}
	status = te4_renderer_legacy_materialize_fallback_bindings(bridge,
		bindings, binding_count, needs_fallback, fallback_dims,
		&materialized_fallback, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_shader_draw_payload_release(payload);
		if (status == TE4_RENDERER_UNSUPPORTED &&
			deferred_binding_index == UINT32_MAX && !materialized_fallback)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (error && !error->message[0])
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"legacy default black placeholder texture materialization failed");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	memset(&draw, 0, sizeof(draw));
	draw.target = draw_target;
	draw.pipeline = pipeline;
	draw.shader_payload = payload;
	draw.vertices = vertices;
	draw.vertex_count = desc->vertex_count;
	draw.indices = indices;
	draw.index_count = index_count;
	draw.state = draw_state;
	draw.texture_binding_count = binding_count;
	memcpy(draw.texture_bindings, bindings,
		binding_count * sizeof(bindings[0]));
	status = te4_renderer_context_draw_indexed(bridge->context, &draw,
		error);
	te4_renderer_shader_draw_payload_release(payload);
	if (status != TE4_RENDERER_OK && tb_cache_hit)
		bridge->tb_cache_generation = 0u;
	if (status == TE4_RENDERER_UNSUPPORTED && substituted_shader) {
		if (error) error->message[0] = '\0';
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	}
	if (status == TE4_RENDERER_UNSUPPORTED)
		return (deferred_binding_index == UINT32_MAX &&
			!materialized_fallback) ?
			TE4_RENDERER_LEGACY_DRAW_FALLBACK :
			TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (status != TE4_RENDERER_OK) {
		if (error && !error->message[0])
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"legacy triangle batch submission failed");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	status = te4_renderer_legacy_texture_maybe_flush(bridge, error);
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_triangle_batch_desc *desc,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch_internal(
		bridge, desc, TE4_RENDERER_FALSE, TE4_RENDERER_FALSE,
		TE4_RENDERER_FALSE, NULL, 0, error);
}

static te4_renderer_bool te4_renderer_legacy_model_matrix_is_finite(
	const te4_renderer_matrix4 *matrix)
{
	uint32_t component;

	if (!matrix) return TE4_RENDERER_FALSE;
	for (component = 0; component < 16u; ++component) {
		if (!isfinite(matrix->elements[component]))
			return TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_binding_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_texture_binding *binding,
	const float *positions,
	const float *colors,
	const float *uvs,
	uint32_t vertex_count,
	te4_renderer_error *error)
{
	te4_renderer_legacy_triangle_batch_desc triangles;
	uint16_t *indices = NULL;
	uint32_t index_count;
	uint32_t triangle;
	te4_renderer_legacy_draw_result result;

	if (!bridge || !binding ||
		!te4_renderer_texture_binding_validate(binding) ||
		binding->logical_unit != 0u || !positions || !colors || !uvs ||
		vertex_count < 3u || vertex_count > UINT16_MAX + 1u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy textured fan binding or geometry is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	index_count = (vertex_count - 2u) * 3u;
	if (te4_renderer_size_count_overflows(index_count, sizeof(*indices))) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy textured fan index count overflows host memory");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	indices = (uint16_t *)malloc((size_t)index_count * sizeof(*indices));
	if (!indices) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy textured fan indices");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	for (triangle = 0; triangle < vertex_count - 2u; ++triangle) {
		indices[triangle * 3u] = 0u;
		indices[triangle * 3u + 1u] = (uint16_t)(triangle + 1u);
		indices[triangle * 3u + 2u] = (uint16_t)(triangle + 2u);
	}

	memset(&triangles, 0, sizeof(triangles));
	triangles.positions = positions;
	triangles.colors = colors;
	triangles.uvs = uvs;
	triangles.vertex_count = vertex_count;
	triangles.indices = indices;
	triangles.index_count = index_count;
	triangles.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	triangles.available_texture_binding_count = 1u;
	triangles.available_texture_bindings[0] = *binding;
	result =
		te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch_internal(
			bridge, &triangles, TE4_RENDERER_FALSE, TE4_RENDERER_TRUE,
			bridge->ignore_unused_default_texture_units, NULL, 0u, error);
	free(indices);
	return result;
}

static te4_renderer_status te4_renderer_legacy_validate_draw_extent(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_error *error)
{
	uint32_t width, height;
	te4_renderer_status status;

	if (te4_renderer_handle_is_null(snapshot->target.target)) {
		status = te4_renderer_context_window_target_extent(bridge->context,
			&width, &height, error);
		if (status != TE4_RENDERER_OK) return status;
	} else {
		te4_renderer_render_target_info info;
		status = te4_renderer_context_render_target_info(bridge->context,
			snapshot->target.target, &info);
		if (status != TE4_RENDERER_OK) return status;
		width = info.extent.width;
		height = info.extent.height;
	}
	return width == snapshot->target.pixel_extent.width &&
		height == snapshot->target.pixel_extent.height ?
		TE4_RENDERER_OK : TE4_RENDERER_UNSUPPORTED;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_fan_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_surface_view surface;
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_texture_binding owner_binding;
	te4_renderer_texture_binding allocation_binding;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->owner_identity || !desc->positions ||
		!desc->colors || !desc->uvs || desc->vertex_count < 3u ||
		desc->vertex_count > UINT16_MAX + 1u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy textured triangle fan descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (!te4_renderer_legacy_surface_mirror_lookup(bridge->surface_mirror,
			desc->owner_identity, &surface) ||
		surface.dimension != TE4_RENDERER_TEXTURE_2D)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	memset(&owner_binding, 0, sizeof(owner_binding));
	owner_binding.logical_unit = 0u;
	owner_binding.view = surface.view;
	owner_binding.sampler = surface.sampler;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot legacy textured fan state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if ((!bridge->ignore_unused_default_texture_units &&
			!te4_renderer_handle_is_null(snapshot.target.target)) ||
		!te4_renderer_legacy_texture_state_is_supported(&snapshot,
			&owner_binding, TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_TRUE,
			bridge->ignore_unused_default_texture_units && bridge->shader_companion,
			bridge->ignore_unused_default_texture_units) ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot.model_matrix))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_validate_draw_extent(bridge, &snapshot, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK) return TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (!te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
			bridge->surface_mirror, desc->owner_identity, 0u,
			TE4_RENDERER_TEXTURE_2D, &allocation_binding))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	return te4_renderer_legacy_texture_draw_bridge_submit_binding_fan(bridge,
		&allocation_binding, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_fan_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc ||
		!te4_renderer_texture_binding_validate(&desc->binding) ||
		desc->binding.logical_unit != 0u || !desc->positions ||
		!desc->colors || !desc->uvs || desc->vertex_count < 3u ||
		desc->vertex_count > UINT16_MAX + 1u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolved Texture binding and fan geometry are required");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_texture_view_is_identity(&desc->binding.view) ||
		!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot resolved legacy textured fan state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if ((!bridge->ignore_unused_default_texture_units &&
			!te4_renderer_handle_is_null(snapshot.target.target)) ||
		!te4_renderer_legacy_texture_state_is_supported(&snapshot,
			&desc->binding, TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_TRUE,
			bridge->ignore_unused_default_texture_units && bridge->shader_companion,
			bridge->ignore_unused_default_texture_units) ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot.model_matrix))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_validate_draw_extent(bridge, &snapshot, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK) return TE4_RENDERER_LEGACY_DRAW_FAILED;

	return te4_renderer_legacy_texture_draw_bridge_submit_binding_fan(bridge,
		&desc->binding, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, error);
}

typedef enum te4_renderer_legacy_vertex_color_topology {
	TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN = 0,
	TE4_RENDERER_LEGACY_VERTEX_COLOR_QUAD_BATCH
} te4_renderer_legacy_vertex_color_topology;

static te4_renderer_bool
te4_renderer_legacy_vertex_color_geometry_is_finite(
	const float *positions,
	const float *colors,
	const float *uvs,
	uint32_t vertex_count,
	float translation_x,
	float translation_y)
{
	uint32_t vertex;
	uint32_t component;

	if (!positions || !colors || !uvs || vertex_count == 0u ||
		vertex_count > UINT16_MAX + 1u || !isfinite(translation_x) ||
		!isfinite(translation_y))
		return TE4_RENDERER_FALSE;
	for (vertex = 0; vertex < vertex_count; ++vertex) {
		for (component = 0; component < 2u; ++component) {
			float translation = component == 0u ?
				translation_x : translation_y;

			if (!isfinite(positions[vertex * 2u + component]) ||
				!isfinite(positions[vertex * 2u + component] + translation) ||
				!isfinite(uvs[vertex * 2u + component]))
				return TE4_RENDERER_FALSE;
		}
		for (component = 0; component < 4u; ++component) {
			if (!isfinite(colors[vertex * 4u + component]))
				return TE4_RENDERER_FALSE;
		}
	}
	return TE4_RENDERER_TRUE;
}

static void te4_renderer_legacy_quad_batch_write_indices(
	uint16_t *indices,
	uint32_t vertex_count)
{
	uint32_t quad;

	if (!indices) return;
	for (quad = 0u; quad < vertex_count / 4u; ++quad) {
		uint16_t base = (uint16_t)(quad * 4u);
		uint32_t index = quad * 6u;

		indices[index] = base;
		indices[index + 1u] = (uint16_t)(base + 1u);
		indices[index + 2u] = (uint16_t)(base + 2u);
		indices[index + 3u] = base;
		indices[index + 4u] = (uint16_t)(base + 2u);
		indices[index + 5u] = (uint16_t)(base + 3u);
	}
}

static te4_renderer_bool
te4_renderer_legacy_vertex_color_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_bool ignore_unused_default_units)
{
	if (!snapshot || snapshot->depth_test ||
		!te4_renderer_legacy_scissor_is_supported(snapshot) ||
		snapshot->blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot->shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		snapshot->target.pixel_extent.width == 0u ||
		snapshot->target.pixel_extent.height == 0u ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.viewport.x != 0u ||
		snapshot->target.viewport.y != 0u ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height ||
		snapshot->texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot->model_matrix))
		return TE4_RENDERER_FALSE;
	return te4_renderer_legacy_secondary_texture_units_allowed(snapshot,
		ignore_unused_default_units);
}

static te4_renderer_bool
te4_renderer_legacy_custom_white_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot)
{
	if (!snapshot || snapshot->depth_test ||
		!te4_renderer_legacy_scissor_is_supported(snapshot) ||
		snapshot->blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		snapshot->shader.mode !=
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM ||
		te4_renderer_handle_is_null(snapshot->shader.program) ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		snapshot->target.pixel_extent.width == 0u ||
		snapshot->target.pixel_extent.height == 0u ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.viewport.x != 0u ||
		snapshot->target.viewport.y != 0u ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height ||
		snapshot->texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot->model_matrix))
		return TE4_RENDERER_FALSE;
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_custom_white_binding(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_texture_binding *out_binding)
{
	if (out_binding) memset(out_binding, 0, sizeof(*out_binding));
	if (!bridge || !out_binding ||
		te4_renderer_handle_is_null(bridge->custom_white_texture))
		return TE4_RENDERER_FALSE;
	out_binding->logical_unit = 0u;
	out_binding->view.texture = bridge->custom_white_texture;
	te4_renderer_legacy_texture_view_set_identity(&out_binding->view);
	out_binding->sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	out_binding->sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	out_binding->sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	out_binding->sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	out_binding->sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	return te4_renderer_texture_binding_validate(out_binding);
}

static te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_geometry(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const float *positions,
	const float *colors,
	const float *uvs,
	uint32_t vertex_count,
	float translation_x,
	float translation_y,
	te4_renderer_legacy_vertex_color_topology topology,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_vertex_2d *vertices = NULL;
	uint16_t *indices = NULL;
	te4_renderer_draw_desc draw;
	te4_renderer_handle pipeline;
	te4_renderer_status status;
	uint32_t index_count;
	uint32_t primitive;
	uint32_t vertex;

	if (error) error->message[0] = '\0';
	if (!bridge || !positions || !colors || !uvs || vertex_count == 0u ||
		vertex_count > UINT16_MAX + 1u ||
		(topology != TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN &&
		 topology != TE4_RENDERER_LEGACY_VERTEX_COLOR_QUAD_BATCH)) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy vertex-color geometry descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_context_is_frame_active(bridge->context) ||
		!te4_renderer_legacy_vertex_color_geometry_is_finite(positions,
			colors, uvs, vertex_count, translation_x, translation_y))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot legacy vertex-color state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	const te4_renderer_bool custom_fan =
		topology == TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN &&
		bridge->ignore_unused_default_texture_units &&
		snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM;
	if (custom_fan ? !te4_renderer_legacy_custom_white_state_is_supported(&snapshot) :
		!te4_renderer_legacy_vertex_color_state_is_supported(&snapshot,
			bridge->ignore_unused_default_texture_units))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_validate_draw_extent(bridge, &snapshot, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK) return TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (custom_fan) {
		te4_renderer_texture_binding binding;
		if (!te4_renderer_legacy_custom_white_binding(bridge, &binding))
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		return te4_renderer_legacy_texture_draw_bridge_submit_binding_fan(
			bridge, &binding, positions, colors, uvs, vertex_count, error);
	}

	index_count = topology == TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN ?
		(vertex_count - 2u) * 3u : (vertex_count / 4u) * 6u;
	if (te4_renderer_size_count_overflows(vertex_count, sizeof(*vertices)) ||
		te4_renderer_size_count_overflows(index_count, sizeof(*indices))) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy vertex-color geometry size overflows host memory");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_texture_ensure_scratch(bridge,
			(size_t)vertex_count, (size_t)index_count,
			&vertices, &indices)) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy vertex-color geometry snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	for (vertex = 0u; vertex < vertex_count; ++vertex) {
		vertices[vertex].position[0] =
			positions[vertex * 2u] + translation_x;
		vertices[vertex].position[1] =
			positions[vertex * 2u + 1u] + translation_y;
		if (!isfinite(vertices[vertex].position[0]) ||
			!isfinite(vertices[vertex].position[1])) {
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
		vertices[vertex].position[2] = 0.0f;
		memcpy(vertices[vertex].color, &colors[vertex * 4u],
			sizeof(vertices[vertex].color));
		memcpy(vertices[vertex].uv, &uvs[vertex * 2u],
			sizeof(vertices[vertex].uv));
	}
	if (topology == TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN) {
		for (primitive = 0u; primitive < vertex_count - 2u; ++primitive) {
			indices[primitive * 3u] = 0u;
			indices[primitive * 3u + 1u] = (uint16_t)(primitive + 1u);
			indices[primitive * 3u + 2u] = (uint16_t)(primitive + 2u);
		}
	} else {
		te4_renderer_legacy_quad_batch_write_indices(indices, vertex_count);
	}

	status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
		snapshot.target.target, TE4_RENDERER_BLEND_NORMAL,
		TE4_RENDERER_FALSE, te4_renderer_null_handle(),
		TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D,
		TE4_RENDERER_FALSE, &pipeline, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	memset(&draw, 0, sizeof(draw));
	draw.target = snapshot.target.target;
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = vertex_count;
	draw.indices = indices;
	draw.index_count = index_count;
	status = te4_renderer_draw_state_2d_logical(
		snapshot.target.pixel_extent.width,
		snapshot.target.pixel_extent.height,
		snapshot.target.coordinate_width,
		snapshot.target.coordinate_height, &snapshot.model_matrix, &draw.state);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"legacy vertex-color draw state is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	{
		te4_renderer_bool empty_clip = TE4_RENDERER_FALSE;

		if (!te4_renderer_legacy_apply_scissor_state(&snapshot, &draw.state,
				&empty_clip) || empty_clip) {
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
	}
	status = te4_renderer_context_draw_indexed(bridge->context, &draw, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK) {
		if (error && !error->message[0])
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"legacy vertex-color submission failed");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	status = te4_renderer_legacy_texture_maybe_flush(bridge, error);
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_vertex_color_fan_desc *desc,
	te4_renderer_error *error)
{
	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->positions || !desc->colors || !desc->uvs ||
		desc->vertex_count < 3u || desc->vertex_count > UINT16_MAX + 1u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy vertex-color triangle fan descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	return te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_geometry(
		bridge, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, 0.0f, 0.0f,
		TE4_RENDERER_LEGACY_VERTEX_COLOR_FAN, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_vertex_color_quad_batch_desc *desc,
	te4_renderer_error *error)
{
	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->positions || !desc->colors || !desc->uvs ||
		desc->vertex_count == 0u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy vertex-color quad batch descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (desc->vertex_count % 4u != 0u ||
		desc->vertex_count > UINT16_MAX + 1u)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	return te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_geometry(
		bridge, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, desc->translation_x, desc->translation_y,
		TE4_RENDERER_LEGACY_VERTEX_COLOR_QUAD_BATCH, error);
}

static te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_binding_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_texture_binding *binding,
	const float *positions,
	const float *colors,
	const float *uvs,
	uint32_t vertex_count,
	float translation_x,
	float translation_y,
	te4_renderer_bool use_resolved_ambient_texture_units,
	te4_renderer_error *error)
{
	te4_renderer_legacy_triangle_batch_desc triangles;
	const float *submit_positions = NULL;
	const uint16_t *indices = NULL;
	uint32_t index_count;
	uint32_t vertex;

	if (!bridge || !binding ||
		!te4_renderer_texture_binding_validate(binding) ||
		binding->logical_unit != 0u || !positions || !colors || !uvs ||
		vertex_count == 0u || vertex_count % 4u != 0u ||
		vertex_count > UINT16_MAX + 1u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy textured quad batch binding or geometry is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_vertex_color_geometry_is_finite(positions,
			colors, uvs, vertex_count, translation_x, translation_y))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	index_count = (vertex_count / 4u) * 6u;
	if (te4_renderer_size_count_overflows(vertex_count, 2u * sizeof(*submit_positions)) ||
		te4_renderer_size_count_overflows(index_count, sizeof(*indices))) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy textured quad batch geometry size overflows host memory");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_ensure_quad_indices_template(
			bridge, (size_t)(vertex_count / 4u), &indices)) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy textured quad batch index template");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (translation_x == 0.0f && translation_y == 0.0f) {
		/* Zero-translation fast path: submit_triangle_batch_internal copies
		 * vertices into bridge->scratch_vertices before returning. */
		submit_positions = positions;
	} else {
		float *translated_positions = NULL;

		if (!te4_renderer_legacy_ensure_quad_positions_scratch(
				bridge, (size_t)vertex_count, &translated_positions)) {
			(void)te4_renderer_legacy_texture_draw_error(error,
				TE4_RENDERER_OUT_OF_MEMORY,
				"unable to allocate legacy textured quad batch position scratch");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		for (vertex = 0u; vertex < vertex_count; ++vertex) {
			translated_positions[vertex * 2u] =
				positions[vertex * 2u] + translation_x;
			translated_positions[vertex * 2u + 1u] =
				positions[vertex * 2u + 1u] + translation_y;
		}
		submit_positions = translated_positions;
	}
	memset(&triangles, 0, sizeof(triangles));
	triangles.positions = submit_positions;
	triangles.colors = colors;
	triangles.uvs = uvs;
	triangles.vertex_count = vertex_count;
	triangles.indices = indices;
	triangles.index_count = index_count;
	triangles.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	triangles.available_texture_binding_count = 1u;
	triangles.available_texture_bindings[0] = *binding;
	return te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch_internal(
		bridge, &triangles, TE4_RENDERER_FALSE,
		te4_renderer_handle_equal(binding->view.texture, bridge->custom_white_texture),
		use_resolved_ambient_texture_units, NULL, 0u, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_custom_white_quad_batch_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_texture_binding binding;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->positions || !desc->colors || !desc->uvs ||
		desc->vertex_count == 0u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy custom-white quad batch descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (desc->vertex_count % 4u != 0u ||
		desc->vertex_count > UINT16_MAX + 1u ||
		!te4_renderer_context_is_frame_active(bridge->context) ||
		!te4_renderer_legacy_vertex_color_geometry_is_finite(desc->positions,
			desc->colors, desc->uvs, desc->vertex_count,
			desc->translation_x, desc->translation_y))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(bridge->state_adapter,
		&snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot custom-white quad batch state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (bridge->ignore_unused_default_texture_units &&
		snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM)
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (!te4_renderer_legacy_custom_white_state_is_supported(&snapshot))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_validate_draw_extent(bridge, &snapshot, error);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK) return TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (!te4_renderer_legacy_custom_white_binding(bridge, &binding))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad_batch(
		bridge, &binding, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, desc->translation_x, desc->translation_y,
		bridge->ignore_unused_default_texture_units, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_texture_quad_batch_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_surface_view surface;
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_texture_binding owner_binding;
	te4_renderer_texture_binding allocation_binding;
	uint32_t window_width = 0u;
	uint32_t window_height = 0u;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->owner_identity || !desc->positions ||
		!desc->colors || !desc->uvs || desc->vertex_count == 0u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy textured quad batch descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (desc->vertex_count % 4u != 0u ||
		desc->vertex_count > UINT16_MAX + 1u ||
		!te4_renderer_context_is_frame_active(bridge->context) ||
		!te4_renderer_legacy_vertex_color_geometry_is_finite(desc->positions,
			desc->colors, desc->uvs, desc->vertex_count,
			desc->translation_x, desc->translation_y))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (!te4_renderer_legacy_surface_mirror_lookup(bridge->surface_mirror,
			desc->owner_identity, &surface) ||
		surface.dimension != TE4_RENDERER_TEXTURE_2D)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	memset(&owner_binding, 0, sizeof(owner_binding));
	owner_binding.logical_unit = 0u;
	owner_binding.view = surface.view;
	owner_binding.sampler = surface.sampler;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot legacy textured quad batch state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (bridge->ignore_unused_default_texture_units &&
		snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM)
		snapshot.shader.mode = TE4_RENDERER_LEGACY_SHADER_DEFAULT;
	if ((!bridge->ignore_unused_default_texture_units &&
		 !te4_renderer_handle_is_null(snapshot.target.target) &&
		 snapshot.shader.mode !=
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM) ||
		!te4_renderer_legacy_texture_state_is_supported(&snapshot,
			&owner_binding, TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_TRUE,
			bridge->shader_companion != NULL,
			bridge->ignore_unused_default_texture_units) ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot.model_matrix))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (te4_renderer_handle_is_null(snapshot.target.target)) {
		status = te4_renderer_context_window_target_extent(bridge->context,
			&window_width, &window_height, error);
		if (status == TE4_RENDERER_UNSUPPORTED)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (status != TE4_RENDERER_OK) {
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"unable to resolve the legacy textured quad batch window extent");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (window_width != snapshot.target.pixel_extent.width ||
			window_height != snapshot.target.pixel_extent.height)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}
	if (!te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
			bridge->surface_mirror, desc->owner_identity, 0u,
			TE4_RENDERER_TEXTURE_2D, &allocation_binding))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad_batch(
		bridge, &allocation_binding, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, desc->translation_x, desc->translation_y,
		desc->use_resolved_ambient_texture_units, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_resolved_texture_quad_batch_desc *desc,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	uint32_t window_width = 0u;
	uint32_t window_height = 0u;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc ||
		!te4_renderer_texture_binding_validate(&desc->binding) ||
		desc->binding.logical_unit != 0u || !desc->positions ||
		!desc->colors || !desc->uvs || desc->vertex_count == 0u) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolved textured quad batch descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (desc->vertex_count % 4u != 0u ||
		desc->vertex_count > UINT16_MAX + 1u ||
		!te4_renderer_legacy_texture_view_is_identity(&desc->binding.view) ||
		!te4_renderer_context_is_frame_active(bridge->context) ||
		!te4_renderer_legacy_vertex_color_geometry_is_finite(desc->positions,
			desc->colors, desc->uvs, desc->vertex_count,
			desc->translation_x, desc->translation_y))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot resolved textured quad batch state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (bridge->ignore_unused_default_texture_units &&
		snapshot.shader.mode == TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM)
		snapshot.shader.mode = TE4_RENDERER_LEGACY_SHADER_DEFAULT;
	if ((!bridge->ignore_unused_default_texture_units &&
		 !te4_renderer_handle_is_null(snapshot.target.target) &&
		 snapshot.shader.mode !=
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM) ||
		!te4_renderer_legacy_texture_state_is_supported(&snapshot,
			&desc->binding, TE4_RENDERER_BLEND_NORMAL, TE4_RENDERER_TRUE,
			bridge->shader_companion != NULL,
			bridge->ignore_unused_default_texture_units) ||
		!te4_renderer_legacy_model_matrix_is_finite(&snapshot.model_matrix))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (te4_renderer_handle_is_null(snapshot.target.target)) {
		status = te4_renderer_context_window_target_extent(bridge->context,
			&window_width, &window_height, error);
		if (status == TE4_RENDERER_UNSUPPORTED)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (status != TE4_RENDERER_OK) {
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"unable to resolve the keep-current quad batch window extent");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (window_width != snapshot.target.pixel_extent.width ||
			window_height != snapshot.target.pixel_extent.height)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}

	return te4_renderer_legacy_texture_draw_bridge_submit_binding_quad_batch(
		bridge, &desc->binding, desc->positions, desc->colors, desc->uvs,
		desc->vertex_count, desc->translation_x, desc->translation_y,
		desc->use_resolved_ambient_texture_units, error);
}

static void te4_renderer_legacy_sphere_write_vertex(
	te4_renderer_legacy_sphere_mesh *mesh,
	uint32_t destination,
	float longitude_sine,
	float longitude_cosine,
	float latitude_radius,
	float latitude_z,
	float latitude_sine,
	float latitude_cosine,
	float u,
	float v)
{
	mesh->positions[destination * 3u] =
		latitude_radius * longitude_sine;
	mesh->positions[destination * 3u + 1u] =
		latitude_radius * longitude_cosine;
	mesh->positions[destination * 3u + 2u] = latitude_z;
	mesh->normals[destination * 3u] = latitude_sine * longitude_sine;
	mesh->normals[destination * 3u + 1u] =
		latitude_sine * longitude_cosine;
	mesh->normals[destination * 3u + 2u] = latitude_cosine;
	mesh->uvs[destination * 2u] = u;
	mesh->uvs[destination * 2u + 1u] = v;
}

te4_renderer_status te4_renderer_legacy_sphere_mesh_build(
	float radius,
	uint32_t slices,
	uint32_t stacks,
	te4_renderer_legacy_sphere_mesh *out_mesh,
	te4_renderer_error *error)
{
	static const double pi = 3.14159265358979323846;
	float *longitude_sine = NULL;
	float *longitude_cosine = NULL;
	float *latitude_radius = NULL;
	float *latitude_z = NULL;
	float *latitude_sine = NULL;
	float *latitude_cosine = NULL;
	size_t cell_count;
	size_t vertex_count;
	size_t longitude_count;
	size_t latitude_count;
	uint32_t destination = 0;
	uint32_t stack;
	uint32_t slice;

	if (error) error->message[0] = '\0';
	if (out_mesh) memset(out_mesh, 0, sizeof(*out_mesh));
	if (!out_mesh || !isfinite(radius) || radius < 0.0f || slices < 2u ||
		stacks < 1u) {
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy sphere radius, slices, stacks, and output are required");
	}
	if ((size_t)slices > SIZE_MAX / (size_t)stacks) {
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy sphere cell count overflows host memory");
	}
	cell_count = (size_t)slices * (size_t)stacks;
	if (cell_count > (size_t)(UINT16_MAX + 1u) / 6u) {
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy sphere expanded geometry exceeds uint16 indices");
	}
	vertex_count = cell_count * 6u;
	longitude_count = (size_t)slices + 1u;
	latitude_count = (size_t)stacks + 1u;
	if (longitude_count > SIZE_MAX / sizeof(*longitude_sine) ||
		latitude_count > SIZE_MAX / sizeof(*latitude_radius) ||
		vertex_count > SIZE_MAX / (3u * sizeof(*out_mesh->positions)) ||
		vertex_count > SIZE_MAX / (2u * sizeof(*out_mesh->uvs))) {
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy sphere geometry allocation size overflows host memory");
	}

	longitude_sine = (float *)malloc(longitude_count * sizeof(*longitude_sine));
	longitude_cosine =
		(float *)malloc(longitude_count * sizeof(*longitude_cosine));
	latitude_radius =
		(float *)malloc(latitude_count * sizeof(*latitude_radius));
	latitude_z = (float *)malloc(latitude_count * sizeof(*latitude_z));
	latitude_sine =
		(float *)malloc(latitude_count * sizeof(*latitude_sine));
	latitude_cosine =
		(float *)malloc(latitude_count * sizeof(*latitude_cosine));
	out_mesh->positions =
		(float *)malloc(vertex_count * 3u * sizeof(*out_mesh->positions));
	out_mesh->normals =
		(float *)malloc(vertex_count * 3u * sizeof(*out_mesh->normals));
	out_mesh->uvs =
		(float *)malloc(vertex_count * 2u * sizeof(*out_mesh->uvs));
	if (!longitude_sine || !longitude_cosine || !latitude_radius ||
		!latitude_z || !latitude_sine || !latitude_cosine ||
		!out_mesh->positions || !out_mesh->normals || !out_mesh->uvs) {
		free(longitude_sine);
		free(longitude_cosine);
		free(latitude_radius);
		free(latitude_z);
		free(latitude_sine);
		free(latitude_cosine);
		te4_renderer_legacy_sphere_mesh_destroy(out_mesh);
		return te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy sphere compatibility mesh");
	}

	for (slice = 0; slice < slices; ++slice) {
		float angle = (float)(2.0 * pi * (double)slice / (double)slices);

		longitude_sine[slice] = (float)sin((double)angle);
		longitude_cosine[slice] = (float)cos((double)angle);
	}
	/* GLU copies the first longitude cache entry at the seam rather than
	 * evaluating sin(2*pi), which keeps seam positions and normals exact. */
	longitude_sine[slices] = longitude_sine[0];
	longitude_cosine[slices] = longitude_cosine[0];
	for (stack = 0; stack <= stacks; ++stack) {
		float angle = (float)(pi * (double)stack / (double)stacks);
		float sine = (float)sin((double)angle);
		float cosine = (float)cos((double)angle);

		latitude_sine[stack] = sine;
		latitude_cosine[stack] = cosine;
		latitude_radius[stack] = (float)((double)radius * (double)sine);
		latitude_z[stack] = (float)((double)radius * (double)cosine);
	}
	/* Match GLU's explicit pole correction for positions. Smooth normals keep
	 * the cached sin/cos values exactly as GLU emits them. */
	latitude_radius[0] = 0.0f;
	latitude_radius[stacks] = 0.0f;

	for (stack = 0; stack < stacks; ++stack) {
		float low_v = 1.0f - (float)stack / (float)stacks;
		float high_v = 1.0f - (float)(stack + 1u) / (float)stacks;

		for (slice = 0; slice < slices; ++slice) {
			uint32_t next_slice = slice + 1u;
			float u = 1.0f - (float)slice / (float)slices;
			float next_u =
				1.0f - (float)next_slice / (float)slices;

			/* GL_QUAD_STRIP receives high_i, low_i, high_next, low_next.
			 * Its polygon order is high_i, low_i, low_next, high_next. */
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[slice], longitude_cosine[slice],
				latitude_radius[stack + 1u], latitude_z[stack + 1u],
				latitude_sine[stack + 1u], latitude_cosine[stack + 1u],
				u, high_v);
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[slice], longitude_cosine[slice],
				latitude_radius[stack], latitude_z[stack],
				latitude_sine[stack], latitude_cosine[stack], u, low_v);
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[next_slice], longitude_cosine[next_slice],
				latitude_radius[stack], latitude_z[stack],
				latitude_sine[stack], latitude_cosine[stack], next_u, low_v);
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[slice], longitude_cosine[slice],
				latitude_radius[stack + 1u], latitude_z[stack + 1u],
				latitude_sine[stack + 1u], latitude_cosine[stack + 1u],
				u, high_v);
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[next_slice], longitude_cosine[next_slice],
				latitude_radius[stack], latitude_z[stack],
				latitude_sine[stack], latitude_cosine[stack], next_u, low_v);
			te4_renderer_legacy_sphere_write_vertex(out_mesh, destination++,
				longitude_sine[next_slice], longitude_cosine[next_slice],
				latitude_radius[stack + 1u], latitude_z[stack + 1u],
				latitude_sine[stack + 1u], latitude_cosine[stack + 1u],
				next_u, high_v);
		}
	}
	out_mesh->vertex_count = (uint32_t)vertex_count;
	free(longitude_sine);
	free(longitude_cosine);
	free(latitude_radius);
	free(latitude_z);
	free(latitude_sine);
	free(latitude_cosine);
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_sphere_mesh_destroy(
	te4_renderer_legacy_sphere_mesh *mesh)
{
	if (!mesh) return;
	free(mesh->positions);
	free(mesh->normals);
	free(mesh->uvs);
	memset(mesh, 0, sizeof(*mesh));
}

static te4_renderer_bool te4_renderer_legacy_sphere_mesh_is_valid(
	const te4_renderer_legacy_sphere_mesh *mesh)
{
	uint32_t vertex;
	uint32_t component;

	if (!mesh || !mesh->positions || !mesh->normals || !mesh->uvs ||
		mesh->vertex_count == 0 || mesh->vertex_count % 3u != 0 ||
		mesh->vertex_count > UINT16_MAX + 1u)
		return TE4_RENDERER_FALSE;
	for (vertex = 0; vertex < mesh->vertex_count; ++vertex) {
		for (component = 0; component < 3u; ++component) {
			if (!isfinite(mesh->positions[vertex * 3u + component]) ||
				!isfinite(mesh->normals[vertex * 3u + component]))
				return TE4_RENDERER_FALSE;
		}
		for (component = 0; component < 2u; ++component) {
			if (!isfinite(mesh->uvs[vertex * 2u + component]))
				return TE4_RENDERER_FALSE;
		}
	}
	return TE4_RENDERER_TRUE;
}

static te4_renderer_bool te4_renderer_legacy_sphere_state_is_supported(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_bool ignore_unused_default_units)
{
	uint32_t component;

	if (!snapshot || !snapshot->depth_test ||
		snapshot->blend_mode != TE4_RENDERER_BLEND_NORMAL ||
		!te4_renderer_legacy_scissor_is_supported(snapshot) ||
		snapshot->shader.mode != TE4_RENDERER_LEGACY_SHADER_DEFAULT ||
		snapshot->target.status != TE4_RENDERER_LEGACY_TARGET_RESOLVED ||
		snapshot->target.pixel_extent.width == 0 ||
		snapshot->target.pixel_extent.height == 0 ||
		!isfinite(snapshot->target.coordinate_width) ||
		!isfinite(snapshot->target.coordinate_height) ||
		snapshot->target.coordinate_width <= 0.0f ||
		snapshot->target.coordinate_height <= 0.0f ||
		snapshot->target.viewport.x != 0 ||
		snapshot->target.viewport.y != 0 ||
		snapshot->target.viewport.width !=
			snapshot->target.pixel_extent.width ||
		snapshot->target.viewport.height !=
			snapshot->target.pixel_extent.height ||
		snapshot->texture_units[0].status !=
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED ||
		!te4_renderer_texture_binding_validate(
			&snapshot->texture_units[0].binding) ||
		snapshot->texture_units[0].binding.logical_unit != 0 ||
		!te4_renderer_legacy_texture_view_is_identity(
			&snapshot->texture_units[0].binding.view))
		return TE4_RENDERER_FALSE;
	for (component = 0; component < 16u; ++component) {
		if (!isfinite(snapshot->model_matrix.elements[component]))
			return TE4_RENDERER_FALSE;
	}
	for (component = 0; component < 4u; ++component) {
		if (!isfinite(snapshot->color[component]))
			return TE4_RENDERER_FALSE;
	}
	return te4_renderer_legacy_secondary_texture_units_allowed(snapshot,
		ignore_unused_default_units);
}

static void te4_renderer_legacy_sphere_matrix_multiply(
	const te4_renderer_matrix4 *left,
	const te4_renderer_matrix4 *right,
	te4_renderer_matrix4 *out_matrix)
{
	te4_renderer_matrix4 result;
	uint32_t column;
	uint32_t row;
	uint32_t component;

	for (column = 0; column < 4u; ++column) {
		for (row = 0; row < 4u; ++row) {
			float value = 0.0f;
			for (component = 0; component < 4u; ++component) {
				value += left->elements[component * 4u + row] *
					right->elements[column * 4u + component];
			}
			result.elements[column * 4u + row] = value;
		}
	}
	*out_matrix = result;
}

static te4_renderer_status te4_renderer_legacy_sphere_draw_state(
	const te4_renderer_legacy_state_snapshot *snapshot,
	te4_renderer_draw_state *out_state)
{
	te4_renderer_matrix4 projection;
	te4_renderer_status status;

	status = te4_renderer_draw_state_2d_logical(
		snapshot->target.pixel_extent.width,
		snapshot->target.pixel_extent.height,
		snapshot->target.coordinate_width,
		snapshot->target.coordinate_height, &snapshot->model_matrix, out_state);
	if (status != TE4_RENDERER_OK) return status;
	te4_renderer_matrix4_identity(&projection);
	projection.elements[0] = 2.0f / snapshot->target.coordinate_width;
	projection.elements[5] = -2.0f / snapshot->target.coordinate_height;
	/* Both window and FBO use ortho near/far -1001/+1001. Only XY scales. */
	projection.elements[10] = -1.0f / 2002.0f;
	projection.elements[12] = -1.0f;
	projection.elements[13] = 1.0f;
	projection.elements[14] = 0.5f;
	te4_renderer_legacy_sphere_matrix_multiply(&projection,
		&snapshot->model_matrix, &out_state->mvp);
	return TE4_RENDERER_OK;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_sphere_mesh *mesh,
	te4_renderer_error *error)
{
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_target_signature signature;
	te4_renderer_texture_desc texture_desc;
	uint32_t window_width = 0;
	uint32_t window_height = 0;
	te4_renderer_vertex_2d *vertices = NULL;
	uint16_t *indices = NULL;
	te4_renderer_draw_desc draw;
	te4_renderer_handle pipeline;
	te4_renderer_status status;
	uint32_t vertex;

	if (error) error->message[0] = '\0';
	if (!bridge || !mesh) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy sphere bridge and mesh are required");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_sphere_mesh_is_valid(mesh) ||
		!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot legacy sphere state");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_legacy_clip_is_empty(bridge, &snapshot))
		return TE4_RENDERER_LEGACY_DRAW_SKIPPED;
	if (!te4_renderer_legacy_sphere_state_is_supported(&snapshot,
		bridge->ignore_unused_default_texture_units))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (te4_renderer_handle_is_null(snapshot.target.target)) {
		status = te4_renderer_context_window_target_extent(bridge->context,
			&window_width, &window_height, error);
		if (status == TE4_RENDERER_UNSUPPORTED)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (status != TE4_RENDERER_OK) {
			if (error && !error->message[0])
				(void)te4_renderer_legacy_texture_draw_error(error, status,
					"unable to resolve the legacy sphere window extent");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (window_width != snapshot.target.pixel_extent.width ||
			window_height != snapshot.target.pixel_extent.height)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		status = te4_renderer_context_window_target_signature(bridge->context,
			&signature);
		if (status == TE4_RENDERER_UNSUPPORTED)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		if (status != TE4_RENDERER_OK) {
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"unable to resolve the legacy sphere window target signature");
			return TE4_RENDERER_LEGACY_DRAW_FAILED;
		}
		if (!signature.has_depth)
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	} else {
		te4_renderer_render_target_info info;

		status = te4_renderer_context_render_target_info(bridge->context,
			snapshot.target.target, &info);
		if (status != TE4_RENDERER_OK ||
			info.extent.width != snapshot.target.pixel_extent.width ||
			info.extent.height != snapshot.target.pixel_extent.height ||
			te4_renderer_handle_equal(info.attachments.color_texture,
				snapshot.texture_units[0].binding.view.texture))
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		signature = info.signature;
	}
	if (signature.sample_count != 1u)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_context_get_texture_desc(bridge->context,
		snapshot.texture_units[0].binding.view.texture, &texture_desc, NULL);
	if (status != TE4_RENDERER_OK ||
		texture_desc.dimension != TE4_RENDERER_TEXTURE_2D ||
		(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

	if (te4_renderer_size_count_overflows(mesh->vertex_count, sizeof(*vertices)) ||
		te4_renderer_size_count_overflows(mesh->vertex_count, sizeof(*indices))) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy sphere draw snapshot size overflows host memory");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	vertices = (te4_renderer_vertex_2d *)malloc(
		(size_t)mesh->vertex_count * sizeof(*vertices));
	indices = (uint16_t *)malloc(
		(size_t)mesh->vertex_count * sizeof(*indices));
	if (!vertices || !indices) {
		free(vertices);
		free(indices);
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate legacy sphere draw snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	for (vertex = 0; vertex < mesh->vertex_count; ++vertex) {
		memcpy(vertices[vertex].position, &mesh->positions[vertex * 3u],
			sizeof(vertices[vertex].position));
		memcpy(vertices[vertex].color, snapshot.color,
			sizeof(vertices[vertex].color));
		memcpy(vertices[vertex].uv, &mesh->uvs[vertex * 2u],
			sizeof(vertices[vertex].uv));
		indices[vertex] = (uint16_t)vertex;
	}
	memset(&draw, 0, sizeof(draw));
	status = te4_renderer_legacy_sphere_draw_state(&snapshot, &draw.state);
	if (status != TE4_RENDERER_OK) {
		free(vertices);
		free(indices);
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"legacy sphere projection is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	{
		te4_renderer_bool empty_clip = TE4_RENDERER_FALSE;

		if (!te4_renderer_legacy_apply_scissor_state(&snapshot, &draw.state,
				&empty_clip) || empty_clip) {
			free(vertices);
			free(indices);
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
		}
	}
	status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
		snapshot.target.target, TE4_RENDERER_BLEND_NORMAL,
		snapshot.depth_test && signature.has_depth, te4_renderer_null_handle(),
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
		TE4_RENDERER_FALSE, &pipeline, error);
	if (status == TE4_RENDERER_UNSUPPORTED) {
		free(vertices);
		free(indices);
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}
	if (status != TE4_RENDERER_OK) {
		free(vertices);
		free(indices);
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	draw.target = snapshot.target.target;
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = mesh->vertex_count;
	draw.indices = indices;
	draw.index_count = mesh->vertex_count;
	draw.texture_binding_count = 1u;
	draw.texture_bindings[0] = snapshot.texture_units[0].binding;
	status = te4_renderer_context_draw_indexed(bridge->context, &draw, error);
	free(vertices);
	free(indices);
	if (status == TE4_RENDERER_UNSUPPORTED)
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	status = te4_renderer_legacy_texture_maybe_flush(bridge, error);
	if (status != TE4_RENDERER_OK)
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_particle_batch_desc *desc,
	te4_renderer_error *error)
{
	static const uint32_t quad_triangle_order[6] = { 0, 1, 2, 0, 2, 3 };
	te4_renderer_legacy_triangle_batch_desc triangles;
	float *positions = NULL;
	float *colors = NULL;
	float *uvs = NULL;
	size_t quad_count;
	uint32_t expanded_vertex_count;
	uint32_t remaining;
	uint32_t destination = 0;
	uint32_t vertex;
	uint32_t component;
	float radians;
	float cosine;
	float sine;

	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->positions || !desc->colors ||
		!desc->integer_uvs || desc->vertex_count == 0 ||
		desc->vertex_count % 4u != 0 ||
		desc->legacy_chunk_vertex_count == 0 ||
		desc->legacy_chunk_vertex_count % 4u != 0 ||
		desc->available_texture_binding_count >
			TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		(desc->deferred_fbo_owner_identity &&
		 desc->deferred_fbo_logical_unit >=
			TE4_RENDERER_MAX_TEXTURE_BINDINGS)) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy Particle quad snapshot is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!isfinite(desc->translation[0]) ||
		!isfinite(desc->translation[1]) ||
		!isfinite(desc->uniform_scale) ||
		!isfinite(desc->rotation_degrees)) {
		if (bridge->ignore_unused_default_texture_units)
			return te4_renderer_legacy_unsafe_particle_geometry(bridge,
				"particle skipped: non-finite transform");
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT, "legacy Particle transform is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	quad_count = (size_t)desc->vertex_count / 4u;
	if (quad_count > ((size_t)UINT16_MAX + 1u) / 6u ||
		quad_count > SIZE_MAX / (6u * 2u * sizeof(*positions)) ||
		quad_count > SIZE_MAX / (6u * 4u * sizeof(*colors)))
		return te4_renderer_legacy_unsafe_particle_geometry(bridge,
			"particle skipped: batch exceeds geometry limits");
	for (vertex = 0; vertex < desc->vertex_count; ++vertex) {
		for (component = 0; component < 2; ++component)
			if (!isfinite(desc->positions[vertex * 2u + component]))
				return te4_renderer_legacy_unsafe_particle_geometry(bridge,
					"particle skipped: non-finite position");
		for (component = 0; component < 4; ++component)
			if (!isfinite(desc->colors[vertex * 4u + component]))
				return te4_renderer_legacy_unsafe_particle_geometry(bridge,
					"particle skipped: non-finite color");
	}
	radians = desc->rotation_degrees *
		0.01745329251994329576923690768489f;
	cosine = cosf(radians);
	sine = sinf(radians);
	expanded_vertex_count = (uint32_t)(quad_count * 6u);
	if (!te4_renderer_legacy_ensure_particle_scratch(
			bridge, (size_t)expanded_vertex_count,
			&positions, &colors, &uvs)) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate immutable Particle geometry snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	remaining = desc->vertex_count;
	while (remaining >= desc->legacy_chunk_vertex_count) {
		uint32_t first = remaining - desc->legacy_chunk_vertex_count;
		uint32_t source;

		for (source = first; source < remaining; source += 4u) {
			uint32_t triangle_vertex;

			for (triangle_vertex = 0; triangle_vertex < 6u;
				++triangle_vertex) {
				uint32_t source_vertex = source +
					quad_triangle_order[triangle_vertex];

				{
					float source_x = desc->positions[source_vertex * 2u];
					float source_y =
						desc->positions[source_vertex * 2u + 1u];

					positions[destination * 2u] = desc->translation[0] +
						desc->uniform_scale *
							(cosine * source_x - sine * source_y);
					positions[destination * 2u + 1u] =
						desc->translation[1] + desc->uniform_scale *
							(sine * source_x + cosine * source_y);
				}
				memcpy(&colors[destination * 4u],
					&desc->colors[source_vertex * 4u],
					4u * sizeof(*colors));
				uvs[destination * 2u] =
					(float)desc->integer_uvs[source_vertex * 2u];
				uvs[destination * 2u + 1u] =
					(float)desc->integer_uvs[source_vertex * 2u + 1u];
				++destination;
			}
		}
		remaining -= desc->legacy_chunk_vertex_count;
	}
	if (remaining != 0) {
		uint32_t source;

		for (source = 0; source < remaining; source += 4u) {
			uint32_t triangle_vertex;

			for (triangle_vertex = 0; triangle_vertex < 6u;
				++triangle_vertex) {
				uint32_t source_vertex = source +
					quad_triangle_order[triangle_vertex];

				{
					float source_x = desc->positions[source_vertex * 2u];
					float source_y =
						desc->positions[source_vertex * 2u + 1u];

					positions[destination * 2u] = desc->translation[0] +
						desc->uniform_scale *
							(cosine * source_x - sine * source_y);
					positions[destination * 2u + 1u] =
						desc->translation[1] + desc->uniform_scale *
							(sine * source_x + cosine * source_y);
				}
				memcpy(&colors[destination * 4u],
					&desc->colors[source_vertex * 4u],
					4u * sizeof(*colors));
				uvs[destination * 2u] =
					(float)desc->integer_uvs[source_vertex * 2u];
				uvs[destination * 2u + 1u] =
					(float)desc->integer_uvs[source_vertex * 2u + 1u];
				++destination;
			}
		}
	}
	if (destination != expanded_vertex_count) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy Particle chunk expansion was incomplete");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	memset(&triangles, 0, sizeof(triangles));
	triangles.positions = positions;
	triangles.colors = colors;
	triangles.uvs = uvs;
	triangles.vertex_count = expanded_vertex_count;
	triangles.blend_mode = desc->blend_mode;
	triangles.available_texture_binding_count =
		desc->available_texture_binding_count;
	memcpy(triangles.available_texture_bindings,
		desc->available_texture_bindings,
		(size_t)desc->available_texture_binding_count *
			sizeof(triangles.available_texture_bindings[0]));
	return te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch_internal(
		bridge, &triangles, TE4_RENDERER_TRUE, TE4_RENDERER_FALSE,
		desc->use_resolved_ambient_texture_units,
		desc->deferred_fbo_owner_identity,
		desc->deferred_fbo_logical_unit, error);
}

typedef struct te4_renderer_legacy_post_effect_prepared_pass {
	te4_renderer_legacy_post_effect_pass_desc pass;
	te4_renderer_handle pipeline;
	te4_renderer_triangle_quad triangles;
	te4_renderer_texture_binding bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_bool needs_fallback[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension fallback_dims[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	uint32_t binding_count;
	te4_renderer_bool uses_source_sampler;
	te4_renderer_bool defer_source_fbo_alias;
	te4_renderer_draw_state draw_state;
} te4_renderer_legacy_post_effect_prepared_pass;

static te4_renderer_bool te4_renderer_legacy_matrix_is_identity(
	const te4_renderer_matrix4 *matrix)
{
	static const float identity[16] = {
		1.0f, 0.0f, 0.0f, 0.0f,
		0.0f, 1.0f, 0.0f, 0.0f,
		0.0f, 0.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f
	};

	return matrix && memcmp(matrix->elements, identity,
		sizeof(identity)) == 0;
}

static te4_renderer_status
te4_renderer_legacy_post_effect_prepare_bindings(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_state_snapshot *snapshot,
	const te4_renderer_legacy_post_effect_pass_desc *pass,
	te4_renderer_bool require_source_authoritative,
	te4_renderer_legacy_post_effect_prepared_pass *prepared)
{
	te4_renderer_bool used[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	te4_renderer_texture_dimension
		dimensions[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	size_t value_index;
	uint32_t unit;
	uint32_t binding_count = 0;

	if (!bridge || !snapshot || !pass || !pass->shader_payload || !prepared)
		return TE4_RENDERER_INVALID_ARGUMENT;
	prepared->binding_count = 0;
	prepared->uses_source_sampler = TE4_RENDERER_FALSE;
	prepared->defer_source_fbo_alias = TE4_RENDERER_FALSE;
	memset(prepared->needs_fallback, 0, sizeof(prepared->needs_fallback));
	memset(prepared->fallback_dims, 0, sizeof(prepared->fallback_dims));
	memset(used, 0, sizeof(used));
	memset(dimensions, 0, sizeof(dimensions));
	for (value_index = 0;
		value_index <
			te4_renderer_shader_draw_payload_value_count(pass->shader_payload);
		++value_index) {
		te4_renderer_shader_draw_value_view value;
		uint32_t element;

		if (te4_renderer_shader_draw_payload_value_at(pass->shader_payload,
			value_index, &value) != TE4_RENDERER_OK)
			return TE4_RENDERER_INVALID_STATE;
		if (!te4_renderer_shader_value_type_is_sampler(value.type))
			continue;
		if ((value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_2D &&
			 value.type != TE4_RENDERER_SHADER_VALUE_SAMPLER_3D) ||
			!value.logical_texture_units ||
			value.logical_texture_unit_count != value.array_length)
			return TE4_RENDERER_UNSUPPORTED;
		for (element = 0; element < value.array_length; ++element) {
			te4_renderer_texture_dimension dim =
				value.type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D ?
					TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D;

			unit = value.logical_texture_units[element];
			if (unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
				return TE4_RENDERER_UNSUPPORTED;
			if (unit == 0 && dim != TE4_RENDERER_TEXTURE_2D)
				return TE4_RENDERER_UNSUPPORTED;
			if (used[unit] && dimensions[unit] != dim)
				return TE4_RENDERER_UNSUPPORTED;
			used[unit] = TE4_RENDERER_TRUE;
			dimensions[unit] = dim;
		}
	}
	for (unit = 0; unit < TE4_RENDERER_MAX_TEXTURE_BINDINGS; ++unit) {
		if (!used[unit]) continue;
		if (unit == 0) {
			prepared->uses_source_sampler = TE4_RENDERER_TRUE;
			prepared->bindings[binding_count++] = pass->source;
		} else {
			te4_renderer_texture_binding aux;
			te4_renderer_texture_desc aux_desc;
			te4_renderer_status desc_status;

			if (snapshot->texture_units[unit].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND) {
				if (bridge->fallback_unbound_auxiliary_textures) {
					te4_renderer_legacy_record_fallback_binding(
						prepared->bindings, &binding_count, unit,
						dimensions[unit], prepared->needs_fallback,
						prepared->fallback_dims);
					continue;
				}
				return TE4_RENDERER_UNSUPPORTED;
			}
			if (snapshot->texture_units[unit].status !=
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED)
				return TE4_RENDERER_UNSUPPORTED;
			aux = snapshot->texture_units[unit].binding;
			desc_status = te4_renderer_context_get_texture_desc(
				bridge->context, aux.view.texture, &aux_desc, NULL);
			if (bridge->fallback_unbound_auxiliary_textures &&
				desc_status == TE4_RENDERER_OK &&
				aux_desc.dimension != dimensions[unit]) {
				te4_renderer_legacy_record_fallback_binding(
					prepared->bindings, &binding_count, unit,
					dimensions[unit], prepared->needs_fallback,
					prepared->fallback_dims);
				continue;
			}
			if (!te4_renderer_texture_binding_validate(&aux) ||
				!te4_renderer_legacy_texture_view_is_identity(&aux.view) ||
				te4_renderer_legacy_texture_has_feedback(bridge,
					pass->target, &aux))
				return TE4_RENDERER_UNSUPPORTED;
			if (desc_status != TE4_RENDERER_OK ||
				aux_desc.dimension != dimensions[unit] ||
				(aux_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
				return TE4_RENDERER_UNSUPPORTED;
			prepared->bindings[binding_count++] = aux;
		}
	}
	{
		te4_renderer_bool uses_legacy_fragcoord =
			te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
				bridge->shader_companion, pass->shader_program);

		if (prepared->uses_source_sampler &&
			(binding_count > 1 || uses_legacy_fragcoord) &&
			!te4_renderer_legacy_texture_view_is_identity(&pass->source.view)) {
			te4_renderer_legacy_fbo_view fbo_view;

			if (!pass->source_fbo_owner_identity || !bridge->fbo_companion ||
				!te4_renderer_legacy_fbo_companion_lookup(bridge->fbo_companion,
					pass->source_fbo_owner_identity, &fbo_view) ||
				(require_source_authoritative && !fbo_view.authoritative) ||
				!te4_renderer_legacy_texture_binding_equal(
					&pass->source, &fbo_view.color))
				return TE4_RENDERER_UNSUPPORTED;
			prepared->defer_source_fbo_alias = TE4_RENDERER_TRUE;
		}
	}
	prepared->binding_count = binding_count;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_legacy_post_effect_target_matches(
	const te4_renderer_legacy_state_snapshot *snapshot,
	const te4_renderer_legacy_post_effect_pass_desc *final_pass)
{
	return snapshot && final_pass &&
		snapshot->target.status == TE4_RENDERER_LEGACY_TARGET_RESOLVED &&
		te4_renderer_handle_equal(snapshot->target.target,
			final_pass->target) &&
		snapshot->target.pixel_extent.width ==
			final_pass->target_extent.width &&
		snapshot->target.pixel_extent.height ==
			final_pass->target_extent.height &&
		snapshot->target.coordinate_width ==
			final_pass->target_coordinate_width &&
		snapshot->target.coordinate_height ==
			final_pass->target_coordinate_height &&
		snapshot->target.viewport.x == 0 &&
		snapshot->target.viewport.y == 0 &&
		snapshot->target.viewport.width ==
			final_pass->target_extent.width &&
		snapshot->target.viewport.height ==
			final_pass->target_extent.height &&
		!snapshot->depth_test && !snapshot->scissor.enabled &&
		te4_renderer_legacy_matrix_is_identity(&snapshot->model_matrix);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_post_effect_chain_desc *desc,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain_counted(
		bridge, desc, NULL, error);
}

te4_renderer_legacy_draw_result
te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain_counted(
	te4_renderer_legacy_texture_draw_bridge *bridge,
	const te4_renderer_legacy_post_effect_chain_desc *desc,
	uint32_t *submitted_count,
	te4_renderer_error *error)
{
	te4_renderer_legacy_post_effect_prepared_pass *prepared = NULL;
	te4_renderer_render_target_info *target_info = NULL;
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_color clear_color = { 0.0f, 0.0f, 0.0f, 1.0f };
	te4_renderer_status status;
	uint32_t pass_index = 0, input;
	te4_renderer_bool optional = bridge && bridge->ignore_unused_default_texture_units;
	te4_renderer_bool command_phase = TE4_RENDERER_FALSE;

	if (submitted_count) *submitted_count = 0;
	if (error) error->message[0] = '\0';
	if (!bridge || !desc || !desc->passes || desc->pass_count == 0) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy post-effect chain descriptor is invalid");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (te4_renderer_context_is_failed(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	if (!te4_renderer_context_is_frame_active(bridge->context))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	status = te4_renderer_legacy_state_snapshot_current(
		bridge->state_adapter, &snapshot);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			"unable to snapshot the legacy post-effect target");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	if (!te4_renderer_legacy_post_effect_target_matches(&snapshot,
		&desc->passes[desc->pass_count - 1u]))
		return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	if (optional && desc->passes[0].source_fbo_owner_identity) {
		te4_renderer_legacy_fbo_view source;
		if (!bridge->fbo_companion ||
			!te4_renderer_legacy_fbo_companion_lookup(bridge->fbo_companion,
				desc->passes[0].source_fbo_owner_identity, &source) ||
			!source.authoritative || !te4_renderer_legacy_texture_binding_equal(
				&desc->passes[0].source, &source.color))
			return TE4_RENDERER_LEGACY_DRAW_FALLBACK;
	}
	if (te4_renderer_size_count_overflows(desc->pass_count, sizeof(*prepared)) ||
		te4_renderer_size_count_overflows(desc->pass_count, sizeof(*target_info))) {
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy post-effect chain is too large to snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}
	prepared = (te4_renderer_legacy_post_effect_prepared_pass *)calloc(
		desc->pass_count, sizeof(*prepared));
	target_info = (te4_renderer_render_target_info *)calloc(desc->pass_count,
		sizeof(*target_info));
	if (!prepared || !target_info) {
		free(prepared);
		free(target_info);
		(void)te4_renderer_legacy_texture_draw_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate the legacy post-effect preflight snapshot");
		return TE4_RENDERER_LEGACY_DRAW_FAILED;
	}

	/* No Renderer command is appended before this complete pass/resource walk. */
	for (input = 0; input < desc->pass_count; ++input) {
		te4_renderer_bool final = input + 1u == desc->pass_count;
		te4_renderer_legacy_post_effect_pass_desc *pass = &prepared[pass_index].pass;
		/* Advance ping-pong slots only for surviving draws. The final
		 * rectangle and target always belong to the original last slot. */
		*pass = desc->passes[final ? input : pass_index];
		pass->source = desc->passes[pass_index].source;
		pass->source_fbo_owner_identity = desc->passes[pass_index].source_fbo_owner_identity;
		pass->shader_program = desc->passes[input].shader_program;
		pass->shader_payload = desc->passes[input].shader_payload;
		te4_renderer_texture_desc texture_desc;
		te4_renderer_legacy_quad lowered_quad;
		uint32_t vertex;

		if (te4_renderer_handle_is_null(pass->target) ||
			pass->target_extent.width == 0 ||
			pass->target_extent.height == 0 ||
			!isfinite(pass->target_coordinate_width) ||
			!isfinite(pass->target_coordinate_height) ||
			pass->target_coordinate_width <= 0.0f ||
			pass->target_coordinate_height <= 0.0f ||
			!te4_renderer_legacy_texture_quad_is_finite(&pass->quad) ||
			!te4_renderer_texture_binding_validate(&pass->source) ||
			pass->source.logical_unit != 0)
			goto fallback;
		status = te4_renderer_context_render_target_info(bridge->context,
			pass->target, &target_info[pass_index]);
		if (status != TE4_RENDERER_OK ||
			target_info[pass_index].extent.width !=
				pass->target_extent.width ||
			target_info[pass_index].extent.height !=
				pass->target_extent.height ||
			target_info[pass_index].signature.has_depth)
			goto fallback;
		if (!final &&
			(te4_renderer_handle_equal(pass->target,
				desc->passes[desc->pass_count - 1u].target) ||
			 (bridge->fbo_companion &&
			  te4_renderer_legacy_fbo_companion_target_is_active(
				bridge->fbo_companion, pass->target))))
			goto fallback;
		if (te4_renderer_handle_equal(pass->source.view.texture,
			target_info[pass_index].attachments.color_texture) ||
			(pass_index != 0 &&
			 !te4_renderer_handle_equal(pass->source.view.texture,
				target_info[pass_index - 1u].attachments.color_texture)))
			goto fallback;
		status = te4_renderer_context_get_texture_desc(bridge->context,
			pass->source.view.texture, &texture_desc, NULL);
		if (status != TE4_RENDERER_OK ||
			texture_desc.dimension != TE4_RENDERER_TEXTURE_2D ||
			(texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0)
			goto fallback;
		status = TE4_RENDERER_UNSUPPORTED;
		if (pass->shader_payload && te4_renderer_legacy_shader_companion_payload_matches(
			bridge->shader_companion, pass->shader_program, pass->shader_payload))
			status = te4_renderer_legacy_post_effect_prepare_bindings(bridge,
				&snapshot, pass, pass_index == 0u, &prepared[pass_index]);
		if (status == TE4_RENDERER_OK)
			status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
				pass->target, TE4_RENDERER_BLEND_REPLACE,
				TE4_RENDERER_FALSE, pass->shader_program,
				TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
				optional, &prepared[pass_index].pipeline, error);
		if (status == TE4_RENDERER_UNSUPPORTED || status == TE4_RENDERER_PIPELINE_REJECTED) {
			if (te4_renderer_context_is_failed(bridge->context)) goto failed;
			if (!optional) goto fallback;
			te4_renderer_legacy_log_degraded(status == TE4_RENDERER_PIPELINE_REJECTED ?
				"pass=posteffects reason=pipeline_rejected action=omit_shader" :
				"pass=posteffects reason=unsupported_shader_or_binding action=omit_shader");
			if (error) error->message[0] = '\0';
			if (!final) continue;
			te4_renderer_legacy_log_degraded("pass=posteffects reason=no_final_shader action=copy_source");
			pass->shader_program = te4_renderer_null_handle();
			pass->shader_payload = NULL;
			prepared[pass_index].binding_count = 1;
			prepared[pass_index].bindings[0] = pass->source;
			prepared[pass_index].uses_source_sampler = TE4_RENDERER_TRUE;
			prepared[pass_index].defer_source_fbo_alias = TE4_RENDERER_FALSE;
			memset(prepared[pass_index].needs_fallback, 0, sizeof(prepared[pass_index].needs_fallback));
			status = te4_renderer_legacy_texture_resolve_pipeline(bridge,
				pass->target, TE4_RENDERER_BLEND_REPLACE,
				TE4_RENDERER_FALSE, pass->shader_program,
				TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D,
				TE4_RENDERER_FALSE, &prepared[pass_index].pipeline, error);
		}
		if (status != TE4_RENDERER_OK) goto failed;
		lowered_quad = pass->quad;
		if (prepared[pass_index].uses_source_sampler &&
			!prepared[pass_index].defer_source_fbo_alias) {
			for (vertex = 0; vertex < 4; ++vertex) {
				lowered_quad.uv[vertex][0] =
					pass->quad.uv[vertex][0] *
						pass->source.view.uv_scale[0] +
					pass->source.view.uv_bias[0];
				lowered_quad.uv[vertex][1] =
					pass->quad.uv[vertex][1] *
						pass->source.view.uv_scale[1] +
					pass->source.view.uv_bias[1];
			}
			if (!te4_renderer_legacy_texture_quad_is_finite(&lowered_quad))
				goto fallback;
			te4_renderer_legacy_texture_view_set_identity(
				&prepared[pass_index].bindings[0].view);
		}
		te4_renderer_legacy_quad_to_triangles(&lowered_quad,
			&prepared[pass_index].triangles);
		status = te4_renderer_draw_state_2d_logical(
			pass->target_extent.width, pass->target_extent.height,
			pass->target_coordinate_width,
			pass->target_coordinate_height, NULL,
			&prepared[pass_index].draw_state);
		if (status != TE4_RENDERER_OK) {
			(void)te4_renderer_legacy_texture_draw_error(error, status,
				"legacy post-effect projection is invalid");
			goto failed;
		}
		++pass_index;
	}

	const uint32_t pass_count = pass_index;
	for (pass_index = 0; pass_index < pass_count; ++pass_index) {
		const te4_renderer_legacy_post_effect_pass_desc *pass = &prepared[pass_index].pass;
		te4_renderer_pass_desc render_pass;
		te4_renderer_draw_desc draw;

		command_phase = TE4_RENDERER_TRUE;
		if (pass_index + 1u == pass_count) {
			status = te4_renderer_context_end_pass(bridge->context, error);
			if (status != TE4_RENDERER_OK) goto failed;
		}
		status = te4_renderer_legacy_materialize_fallback_bindings(bridge,
			prepared[pass_index].bindings, prepared[pass_index].binding_count,
			prepared[pass_index].needs_fallback,
			prepared[pass_index].fallback_dims, NULL, error);
		if (status != TE4_RENDERER_OK) goto failed;
		if (prepared[pass_index].defer_source_fbo_alias) {
			if (pass_index > 0u) {
				status = te4_renderer_legacy_fbo_companion_set_authoritative(
					bridge->fbo_companion, pass->source_fbo_owner_identity,
					TE4_RENDERER_TRUE, error);
				if (status != TE4_RENDERER_OK) goto failed;
			}
			status = te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
				bridge->fbo_companion, pass->source_fbo_owner_identity, 0u,
				&prepared[pass_index].bindings[0], error);
			if (status != TE4_RENDERER_OK) goto failed;
		}
		memset(&render_pass, 0, sizeof(render_pass));
		render_pass.target = pass->target;
		render_pass.extent = pass->target_extent;
		render_pass.color_load = TE4_RENDERER_CLEAR;
		render_pass.color_store = TE4_RENDERER_STORE;
		render_pass.clear_color = clear_color;
		render_pass.depth_load = TE4_RENDERER_DONT_CARE;
		render_pass.depth_store = TE4_RENDERER_DISCARD;
		render_pass.clear_depth = 1.0f;
		status = te4_renderer_context_begin_pass(bridge->context,
			&render_pass, error);
		if (status != TE4_RENDERER_OK) goto failed;

		memset(&draw, 0, sizeof(draw));
		draw.target = pass->target;
		draw.pipeline = prepared[pass_index].pipeline;
		draw.shader_payload = pass->shader_payload;
		draw.vertices = prepared[pass_index].triangles.vertices;
		draw.vertex_count = 4;
		draw.indices = prepared[pass_index].triangles.indices;
		draw.index_count = 6;
		draw.state = prepared[pass_index].draw_state;
		if (prepared[pass_index].binding_count > 0) {
			draw.texture_binding_count = prepared[pass_index].binding_count;
			memcpy(draw.texture_bindings, prepared[pass_index].bindings,
				prepared[pass_index].binding_count *
					sizeof(draw.texture_bindings[0]));
		}
		status = te4_renderer_context_draw_indexed(bridge->context, &draw,
			error);
		if (status != TE4_RENDERER_OK) goto failed;
		if (pass_index + 1u != pass_count) {
			status = te4_renderer_context_end_pass(bridge->context, error);
			if (status != TE4_RENDERER_OK) goto failed;
		}
	}
	status = te4_renderer_legacy_texture_maybe_flush(bridge, error);
	if (status != TE4_RENDERER_OK) goto failed;
	free(target_info);
	free(prepared);
	if (submitted_count) *submitted_count = pass_count;
	return TE4_RENDERER_LEGACY_DRAW_SUBMITTED;

fallback:
	free(target_info);
	free(prepared);
	if (error) error->message[0] = '\0';
	return TE4_RENDERER_LEGACY_DRAW_FALLBACK;

failed:
	free(target_info);
	free(prepared);
	if (error && !error->message[0])
		(void)te4_renderer_legacy_texture_draw_error(error, status,
			command_phase ?
			"legacy post-effect pass submission failed" :
			"legacy post-effect preflight failed");
	return TE4_RENDERER_LEGACY_DRAW_FAILED;
}
