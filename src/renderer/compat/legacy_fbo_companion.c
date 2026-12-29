#include "renderer/compat/legacy_fbo_companion.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct te4_renderer_legacy_fbo_record {
	const void *owner_identity;
	te4_renderer_legacy_fbo_view view;
	te4_renderer_handle sampling_texture;
	te4_renderer_handle sampling_target;
	uint64_t content_generation;
	uint64_t sampling_generation;
} te4_renderer_legacy_fbo_record;

struct te4_renderer_legacy_fbo_companion {
	te4_renderer_context *context;
	te4_renderer_legacy_fbo_record *records;
	size_t count;
	size_t capacity;
	const void **stack;
	size_t stack_count;
	size_t stack_capacity;
	te4_renderer_handle sampling_pipeline;
};

static te4_renderer_status te4_renderer_legacy_fbo_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy FBO companion failure");
	return status;
}

static ptrdiff_t te4_renderer_legacy_fbo_find(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity)
{
	size_t index;

	if (!companion || !owner_identity) return -1;
	for (index = 0; index < companion->count; ++index) {
		if (companion->records[index].owner_identity == owner_identity)
			return (ptrdiff_t)index;
	}
	return -1;
}

static te4_renderer_bool te4_renderer_legacy_fbo_is_on_stack(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity)
{
	size_t index;

	if (!companion || !owner_identity) return TE4_RENDERER_FALSE;
	for (index = 0; index < companion->stack_count; ++index) {
		if (companion->stack[index] == owner_identity)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_legacy_fbo_reserve_records(
	te4_renderer_legacy_fbo_companion *companion)
{
	te4_renderer_legacy_fbo_record *records;
	size_t capacity;

	if (companion->count < companion->capacity) return TE4_RENDERER_OK;
	capacity = companion->capacity ? companion->capacity * 2u : 8u;
	if (capacity < companion->capacity ||
		capacity > SIZE_MAX / sizeof(*records))
		return TE4_RENDERER_OUT_OF_MEMORY;
	records = (te4_renderer_legacy_fbo_record *)realloc(
		companion->records, capacity * sizeof(*records));
	if (!records) return TE4_RENDERER_OUT_OF_MEMORY;
	companion->records = records;
	companion->capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_legacy_fbo_reserve_stack(
	te4_renderer_legacy_fbo_companion *companion)
{
	const void **stack;
	size_t capacity;

	if (companion->stack_count < companion->stack_capacity)
		return TE4_RENDERER_OK;
	capacity = companion->stack_capacity ?
		companion->stack_capacity * 2u : 4u;
	if (capacity < companion->stack_capacity ||
		capacity > SIZE_MAX / sizeof(*stack))
		return TE4_RENDERER_OUT_OF_MEMORY;
	stack = (const void **)realloc(companion->stack,
		capacity * sizeof(*stack));
	if (!stack) return TE4_RENDERER_OUT_OF_MEMORY;
	companion->stack = stack;
	companion->stack_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_legacy_fbo_release_record(
	te4_renderer_legacy_fbo_companion *companion,
	const te4_renderer_legacy_fbo_record *record,
	te4_renderer_error *error)
{
	te4_renderer_status target_status;
	te4_renderer_status texture_status;

	if (!te4_renderer_handle_is_null(record->sampling_target)) {
		target_status = te4_renderer_context_destroy_render_target(
			companion->context, record->sampling_target, error);
		if (target_status != TE4_RENDERER_OK) return target_status;
	}
	if (!te4_renderer_handle_is_null(record->sampling_texture)) {
		texture_status = te4_renderer_context_destroy_texture(
			companion->context, record->sampling_texture, error);
		if (texture_status != TE4_RENDERER_OK) return texture_status;
	}
	target_status = te4_renderer_context_destroy_render_target(
		companion->context, record->view.target, error);
	if (target_status != TE4_RENDERER_OK) return target_status;
	texture_status = te4_renderer_context_destroy_texture(companion->context,
		record->view.color.view.texture, error);
	return texture_status;
}

te4_renderer_status te4_renderer_legacy_fbo_companion_create(
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion **out_companion,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_companion *companion;

	if (error) error->message[0] = '\0';
	if (out_companion) *out_companion = NULL;
	if (!context || !out_companion)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"RendererContext and FBO companion output are required");
	companion = (te4_renderer_legacy_fbo_companion *)calloc(1,
		sizeof(*companion));
	if (!companion)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate the legacy FBO companion");
	companion->context = context;
	*out_companion = companion;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_fbo_companion_destroy(
	te4_renderer_legacy_fbo_companion *companion)
{
	te4_renderer_error ignored;
	size_t index;

	if (!companion) return;
	for (index = 0; index < companion->count; ++index)
		(void)te4_renderer_legacy_fbo_release_record(companion,
			&companion->records[index], &ignored);
	if (!te4_renderer_handle_is_null(companion->sampling_pipeline))
		(void)te4_renderer_context_destroy_pipeline(companion->context,
			companion->sampling_pipeline, &ignored);
	free(companion->stack);
	free(companion->records);
	free(companion);
}

te4_renderer_status te4_renderer_legacy_fbo_companion_add(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	uint32_t width,
	uint32_t height,
	uint32_t attachment_count,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc texture_desc;
	te4_renderer_render_target_desc target_desc;
	te4_renderer_legacy_fbo_record record;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity || width == 0 || height == 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO identity and non-zero extent are required");
	if (attachment_count != 1)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"the first FBO companion profile supports one color attachment");
	if (te4_renderer_legacy_fbo_find(companion, owner_identity) >= 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO userdata already has a companion");
	status = te4_renderer_legacy_fbo_reserve_records(companion);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_fbo_error(error, status,
			"unable to grow legacy FBO companion ownership");

	memset(&record, 0, sizeof(record));
	record.owner_identity = owner_identity;
	record.view.width = width;
	record.view.height = height;
	record.view.color.logical_unit = 0;
	record.view.color.view.uv_scale[0] = 1.0f;
	record.view.color.view.uv_scale[1] = -1.0f;
	record.view.color.view.uv_bias[1] = 1.0f;
	record.view.color.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	record.view.color.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	record.view.color.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	record.view.color.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	record.view.color.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = width;
	texture_desc.height = height;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	status = te4_renderer_context_create_texture(companion->context,
		&texture_desc, "legacy FBO companion color",
		&record.view.color.view.texture, error);
	if (status != TE4_RENDERER_OK) return status;

	memset(&target_desc, 0, sizeof(target_desc));
	target_desc.color_texture = record.view.color.view.texture;
	status = te4_renderer_context_create_render_target(companion->context,
		&target_desc, "legacy FBO companion target", &record.view.target,
		error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error ignored;
		(void)te4_renderer_context_destroy_texture(companion->context,
			record.view.color.view.texture, &ignored);
		return status;
	}
	companion->records[companion->count++] = record;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_fbo_companion_remove(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_error *error)
{
	ptrdiff_t found;
	size_t index;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion and userdata identity are required");
	if (te4_renderer_legacy_fbo_is_on_stack(companion, owner_identity))
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"cannot remove an FBO companion from the active target stack");
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO userdata has no resolved companion");
	index = (size_t)found;
	status = te4_renderer_legacy_fbo_release_record(companion,
		&companion->records[index], error);
	if (status != TE4_RENDERER_OK) return status;
	--companion->count;
	if (index != companion->count)
		companion->records[index] = companion->records[companion->count];
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_legacy_fbo_companion_lookup(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_legacy_fbo_view *out_view)
{
	ptrdiff_t found;

	if (out_view) memset(out_view, 0, sizeof(*out_view));
	if (!companion || !owner_identity || !out_view)
		return TE4_RENDERER_FALSE;
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0) return TE4_RENDERER_FALSE;
	*out_view = companion->records[found].view;
	return TE4_RENDERER_TRUE;
}

te4_renderer_status te4_renderer_legacy_fbo_companion_set_authoritative(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_bool authoritative,
	te4_renderer_error *error)
{
	ptrdiff_t found;
	te4_renderer_legacy_fbo_record *record;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion and userdata identity are required");
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO userdata has no resolved companion");
	record = &companion->records[found];
	record->view.authoritative = authoritative ?
		TE4_RENDERER_TRUE : TE4_RENDERER_FALSE;
	if (authoritative) {
		++record->content_generation;
		if (record->content_generation == 0) {
			record->content_generation = 1;
			record->sampling_generation = 0;
		}
	} else {
		record->sampling_generation = 0;
	}
	return TE4_RENDERER_OK;
}

te4_renderer_bool te4_renderer_legacy_fbo_companion_is_authoritative(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity)
{
	ptrdiff_t found = te4_renderer_legacy_fbo_find(companion,
		owner_identity);

	return found >= 0 ?
		companion->records[found].view.authoritative :
		TE4_RENDERER_FALSE;
}

size_t te4_renderer_legacy_fbo_companion_count(
	const te4_renderer_legacy_fbo_companion *companion)
{
	return companion ? companion->count : 0;
}

static te4_renderer_status te4_renderer_legacy_fbo_sampling_resources(
	te4_renderer_legacy_fbo_companion *companion,
	te4_renderer_legacy_fbo_record *record,
	te4_renderer_error *error)
{
	te4_renderer_texture_desc texture_desc;
	te4_renderer_render_target_desc target_desc;
	te4_renderer_render_target_info target_info;
	te4_renderer_pipeline_desc pipeline_desc;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_status status;

	if (!te4_renderer_handle_is_null(record->sampling_texture) &&
		!te4_renderer_handle_is_null(record->sampling_target))
		return TE4_RENDERER_OK;
	if (!te4_renderer_handle_is_null(record->sampling_texture) ||
		!te4_renderer_handle_is_null(record->sampling_target))
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO sampling alias ownership is incomplete");

	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = record->view.width;
	texture_desc.height = record->view.height;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	status = te4_renderer_context_create_texture(companion->context,
		&texture_desc, "legacy FBO sampling alias", &texture, error);
	if (status != TE4_RENDERER_OK) return status;

	memset(&target_desc, 0, sizeof(target_desc));
	target_desc.color_texture = texture;
	status = te4_renderer_context_create_render_target(companion->context,
		&target_desc, "legacy FBO sampling alias target", &target, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error ignored;
		(void)te4_renderer_context_destroy_texture(companion->context,
			texture, &ignored);
		return status;
	}

	if (te4_renderer_handle_is_null(companion->sampling_pipeline)) {
		status = te4_renderer_context_render_target_info(companion->context,
			target, &target_info);
		if (status == TE4_RENDERER_OK) {
			memset(&pipeline_desc, 0, sizeof(pipeline_desc));
			pipeline_desc.builtin_program =
				TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
			pipeline_desc.vertex_layout =
				TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
			pipeline_desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
			pipeline_desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
			pipeline_desc.depth_compare = TE4_RENDERER_COMPARE_ALWAYS;
			pipeline_desc.cull_mode = TE4_RENDERER_CULL_NONE;
			pipeline_desc.target = target_info.signature;
			status = te4_renderer_context_create_pipeline(companion->context,
				&pipeline_desc, "legacy FBO sampling alias pipeline",
				&companion->sampling_pipeline, error);
		}
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error ignored;
			(void)te4_renderer_context_destroy_render_target(
				companion->context, target, &ignored);
			(void)te4_renderer_context_destroy_texture(companion->context,
				texture, &ignored);
			return status;
		}
	}

	record->sampling_texture = texture;
	record->sampling_target = target;
	return TE4_RENDERER_OK;
}

te4_renderer_status
te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	uint32_t logical_unit,
	te4_renderer_texture_binding *out_binding,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_record *record;
	te4_renderer_legacy_quad quad;
	te4_renderer_triangle_quad triangles;
	te4_renderer_pass_desc pass;
	te4_renderer_draw_desc draw;
	te4_renderer_status status;
	ptrdiff_t found;
	uint32_t vertex;

	if (error) error->message[0] = '\0';
	if (out_binding) memset(out_binding, 0, sizeof(*out_binding));
	if (!companion || !owner_identity || !out_binding ||
		logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion, identity, logical unit, and binding output are required");
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO userdata has no resolved sampling companion");
	record = &companion->records[found];
	if (!record->view.authoritative || record->content_generation == 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO pixels are not authoritative for shader sampling");
	if (!te4_renderer_context_is_frame_active(companion->context))
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO sampling materialization requires an active frame");

	status = te4_renderer_legacy_fbo_sampling_resources(companion, record,
		error);
	if (status != TE4_RENDERER_OK) return status;
	if (record->sampling_generation != record->content_generation) {
		memset(&quad, 0, sizeof(quad));
		quad.position[1][1] = (float)record->view.height;
		quad.position[2][0] = (float)record->view.width;
		quad.position[2][1] = (float)record->view.height;
		quad.position[3][0] = (float)record->view.width;
		quad.uv[1][1] = 1.0f;
		quad.uv[2][0] = 1.0f;
		quad.uv[2][1] = 1.0f;
		quad.uv[3][0] = 1.0f;
		for (vertex = 0; vertex < 4; ++vertex) {
			quad.color[vertex][0] = 1.0f;
			quad.color[vertex][1] = 1.0f;
			quad.color[vertex][2] = 1.0f;
			quad.color[vertex][3] = 1.0f;
		}
		te4_renderer_legacy_quad_to_triangles(&quad, &triangles);

		memset(&pass, 0, sizeof(pass));
		pass.target = record->sampling_target;
		pass.extent.width = record->view.width;
		pass.extent.height = record->view.height;
		pass.color_load = TE4_RENDERER_DONT_CARE;
		pass.color_store = TE4_RENDERER_STORE;
		pass.depth_load = TE4_RENDERER_DONT_CARE;
		pass.depth_store = TE4_RENDERER_DISCARD;
		pass.clear_depth = 1.0f;

		memset(&draw, 0, sizeof(draw));
		draw.target = record->sampling_target;
		draw.pipeline = companion->sampling_pipeline;
		draw.vertices = triangles.vertices;
		draw.vertex_count = 4;
		draw.indices = triangles.indices;
		draw.index_count = 6;
		draw.texture_binding_count = 1;
		draw.texture_bindings[0] = record->view.color;
		status = te4_renderer_draw_state_2d(record->view.width,
			record->view.height, &draw.state);
		if (status != TE4_RENDERER_OK)
			return te4_renderer_legacy_fbo_error(error, status,
				"legacy FBO sampling alias draw state is invalid");

		status = te4_renderer_context_begin_pass(companion->context, &pass,
			error);
		if (status != TE4_RENDERER_OK) return status;
		status = te4_renderer_context_draw_indexed(companion->context, &draw,
			error);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error ignored;
			(void)te4_renderer_context_end_pass(companion->context, &ignored);
			return status;
		}
		status = te4_renderer_context_end_pass(companion->context, error);
		if (status != TE4_RENDERER_OK) return status;
		record->sampling_generation = record->content_generation;
	}

	out_binding->logical_unit = logical_unit;
	out_binding->view.texture = record->sampling_texture;
	out_binding->view.uv_scale[0] = 1.0f;
	out_binding->view.uv_scale[1] = 1.0f;
	out_binding->sampler = record->view.color.sampler;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_fbo_companion_readback_rgba8(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_error *error)
{
	te4_renderer_texture_readback_desc readback;
	const te4_renderer_legacy_fbo_view *view;
	ptrdiff_t found;
	size_t required_row_pitch;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity || !pixels)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion, identity, and readback storage are required");
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0 ||
		!companion->records[found].view.authoritative)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO companion pixels are not authoritative");
	view = &companion->records[found].view;
	required_row_pitch = view->width;
	if (required_row_pitch > SIZE_MAX / 4u)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"legacy FBO readback row size overflows host memory");
	required_row_pitch *= 4u;
	if (row_pitch < required_row_pitch ||
		(size_t)view->height > SIZE_MAX / row_pitch ||
		byte_count < row_pitch * (size_t)view->height)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"legacy FBO readback storage is smaller than its attachment");

	memset(&readback, 0, sizeof(readback));
	readback.texture = view->color.view.texture;
	readback.region.width = view->width;
	readback.region.height = view->height;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = row_pitch;
	readback.slice_pitch = row_pitch * (size_t)view->height;
	readback.pixels = pixels;
	readback.byte_count = byte_count;
	return te4_renderer_context_readback_texture(companion->context,
		&readback, error);
}

te4_renderer_status te4_renderer_legacy_fbo_companion_begin(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	const te4_renderer_color *clear_color,
	te4_renderer_error *error)
{
	ptrdiff_t found;
	te4_renderer_pass_desc pass;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity || !clear_color)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion, identity, and clear color are required");
	found = te4_renderer_legacy_fbo_find(companion, owner_identity);
	if (found < 0)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy FBO userdata has no resolved companion");
	if (te4_renderer_legacy_fbo_is_on_stack(companion, owner_identity))
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO target is already on the companion stack");
	status = te4_renderer_legacy_fbo_reserve_stack(companion);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_fbo_error(error, status,
			"unable to grow the legacy FBO target stack");

	memset(&pass, 0, sizeof(pass));
	pass.target = companion->records[found].view.target;
	pass.extent.width = companion->records[found].view.width;
	pass.extent.height = companion->records[found].view.height;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.clear_color = *clear_color;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	status = te4_renderer_context_begin_pass(companion->context, &pass,
		error);
	if (status != TE4_RENDERER_OK) return status;
	companion->stack[companion->stack_count++] = owner_identity;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_fbo_companion_end(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	const void *expected_parent_identity,
	te4_renderer_error *error)
{
	const void *actual_parent;
	te4_renderer_status status;

	if (error) error->message[0] = '\0';
	if (!companion || !owner_identity)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"FBO companion and identity are required");
	if (companion->stack_count == 0 ||
		companion->stack[companion->stack_count - 1u] != owner_identity)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO end does not match the active companion target");
	actual_parent = companion->stack_count > 1u ?
		companion->stack[companion->stack_count - 2u] : NULL;
	if (actual_parent != expected_parent_identity)
		return te4_renderer_legacy_fbo_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO parent does not match the companion target stack");
	status = te4_renderer_context_end_pass(companion->context, error);
	if (status != TE4_RENDERER_OK) return status;
	--companion->stack_count;
	return TE4_RENDERER_OK;
}

size_t te4_renderer_legacy_fbo_companion_stack_depth(
	const te4_renderer_legacy_fbo_companion *companion)
{
	return companion ? companion->stack_count : 0;
}

te4_renderer_bool te4_renderer_legacy_fbo_companion_target_is_active(
	const te4_renderer_legacy_fbo_companion *companion,
	te4_renderer_handle target)
{
	size_t i;

	if (!companion || te4_renderer_handle_is_null(target))
		return TE4_RENDERER_FALSE;
	for (i = 0; i < companion->stack_count; ++i) {
		ptrdiff_t found = te4_renderer_legacy_fbo_find(companion,
			companion->stack[i]);
		if (found >= 0 && te4_renderer_handle_equal(
				companion->records[found].view.target, target))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}
