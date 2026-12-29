#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "renderer/command_stream.h"
#include "renderer/pass_planner.h"
#include "renderer/compat/legacy_fbo_companion.h"
#include "renderer/compat/legacy_fbo_scope.h"
#include "renderer/compat/legacy_shader_companion.h"
#include "renderer/compat/legacy_state_adapter.h"
#include "renderer/compat/legacy_map_target.h"
#include "renderer/compat/legacy_surface_mirror.h"
#include "renderer/compat/legacy_texture_draw.h"
#include "renderer/pipeline.h"
#include "renderer/renderer_backend.h"
#include "renderer/renderer_draw.h"
#include "renderer/renderer_internal.h"
#include "renderer/resource.h"
#include "renderer/shader.h"
#include "renderer/shader_manifest.h"
#include "renderer/shader_normalizer.h"

static int failures = 0;

static void check(int condition, const char *description)
{
	if (condition) return;
	fprintf(stderr, "SELFTEST FAIL: %s\n", description);
	++failures;
}

static void selftest_line_column(const char *source, size_t offset,
	uint32_t *out_line, uint32_t *out_column)
{
	size_t index;
	uint32_t line = 1;
	uint32_t column = 1;

	for (index = 0; source && index < offset; ++index) {
		if (source[index] == '\r') {
			if (index + 1u < offset && source[index + 1u] == '\n') ++index;
			++line;
			column = 1;
		} else if (source[index] == '\n') {
			++line;
			column = 1;
		} else {
			++column;
		}
	}
	if (out_line) *out_line = line;
	if (out_column) *out_column = column;
}

typedef struct mock_backend {
	int create_count;
	int destroy_count;
	int begin_count;
	int abort_count;
	int clear_count;
	int create_texture_count;
	int upload_texture_count;
	int readback_texture_count;
	int window_target_extent_count;
	int query_info_count;
	int readback_window_count;
	int create_render_target_count;
	int create_shader_program_count;
	int create_pipeline_count;
	int destroy_resource_count;
	int draw_count;
	int begin_pass_count;
	int end_pass_count;
	int end_count;
	int return_state_on_create_failure;
	uint64_t last_frame_sequence;
	uint64_t last_submission_serial;
	te4_renderer_bool last_frame_present;
	te4_renderer_bool last_frame_observation;
	te4_renderer_status create_status;
	te4_renderer_status target_signature_status;
	te4_renderer_status begin_status;
	te4_renderer_status abort_status;
	te4_renderer_status clear_status;
	te4_renderer_status create_texture_status;
	te4_renderer_status upload_texture_status;
	te4_renderer_status readback_texture_status;
	te4_renderer_status window_target_extent_status;
	te4_renderer_status query_info_status;
	te4_renderer_status readback_window_status;
	te4_renderer_status create_render_target_status;
	te4_renderer_status create_shader_program_status;
	te4_renderer_status create_pipeline_status;
	te4_renderer_status custom_pipeline_status;
	te4_renderer_status draw_status;
	te4_renderer_status begin_pass_status;
	te4_renderer_status end_pass_status;
	te4_renderer_status end_status;
	uint64_t completed_sequence;
	te4_renderer_handle last_pipeline;
	te4_renderer_pipeline_key last_pipeline_key;
	te4_renderer_handle pipeline_handles[8];
	size_t pipeline_handle_count;
	te4_renderer_handle last_shader_program;
	te4_renderer_handle shader_program_handles[8];
	size_t shader_program_handle_count;
	te4_renderer_shader_profile last_shader_program_profile;
	size_t last_shader_program_symbol_count;
	size_t last_shader_vertex_source_size;
	size_t last_shader_fragment_source_size;
	char last_shader_vertex_first_byte;
	char last_shader_fragment_first_byte;
	te4_renderer_handle last_texture;
	te4_renderer_texture_desc last_texture_desc;
	te4_renderer_handle texture_handles[256];
	size_t texture_handle_count;
	uint8_t last_upload_first_byte;
	size_t last_upload_byte_count;
	uint8_t upload_first_bytes[8];
	size_t upload_byte_counts[8];
	size_t upload_row_pitches[8];
	size_t upload_slice_pitches[8];
	uint32_t upload_widths[8];
	uint32_t upload_heights[8];
	uint32_t upload_depths[8];
	uint32_t upload_z_offsets[8];
	uint8_t upload_snapshots[8][64];
	size_t upload_snapshot_sizes[8];
	te4_renderer_handle last_readback_texture;
	te4_renderer_texture_region last_readback_region;
	te4_renderer_pixel_format last_readback_format;
	void *last_readback_pixels;
	size_t last_readback_byte_count;
	uint32_t window_target_width;
	uint32_t window_target_height;
	uint32_t last_window_target_width;
	uint32_t last_window_target_height;
	te4_renderer_target_signature last_window_target_signature;
	uint64_t window_target_generation;
	te4_renderer_window_target_snapshot last_frame_window_target;
	uint32_t last_window_readback_target_width;
	uint32_t last_window_readback_target_height;
	te4_renderer_window_readback_source last_window_readback_source;
	te4_renderer_texture_region last_window_readback_region;
	te4_renderer_pixel_format last_window_readback_format;
	void *last_window_readback_pixels;
	size_t last_window_readback_byte_count;
	te4_renderer_handle last_render_target;
	te4_renderer_render_target_info last_render_target_info;
	te4_renderer_handle render_target_handles[8];
	size_t render_target_handle_count;
	te4_renderer_pass_desc last_pass;
	te4_renderer_pass_desc pass_history[8];
	size_t pass_history_count;
	te4_renderer_bool pass_active;
	te4_renderer_handle last_draw_target;
	te4_renderer_resource_kind destroy_resource_kinds[16];
	char command_order[256];
	size_t command_order_count;
	float last_draw_first_x;
	float last_draw_first_y;
	float last_draw_first_z;
	float last_draw_positions[8][3];
	float last_draw_colors[8][4];
	float last_draw_first_color[4];
	float last_draw_uv[8][2];
	uint32_t last_draw_vertex_count;
	uint32_t last_draw_index_count;
	uint16_t last_draw_last_index;
	uint16_t last_draw_indices[24];
	te4_renderer_draw_state last_draw_state;
	uint32_t last_draw_binding_count;
	te4_renderer_texture_binding last_draw_binding;
	te4_renderer_texture_binding last_draw_bindings[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS];
	uint64_t last_draw_shader_hash;
	uint64_t last_draw_shader_identity;
	float last_draw_shader_first_float;
	te4_renderer_target_signature target_signature;
} mock_backend;

static te4_renderer_status mock_create(
	const te4_renderer_context_desc *desc,
	void *user_data,
	void **out_backend_state,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)user_data;
	++mock->create_count;
	check(desc && desc->debug_label && desc->debug_label[0] != '\0',
		"backend receives a normalized debug label");
	if (mock->create_status != TE4_RENDERER_OK) {
		if (mock->return_state_on_create_failure)
			*out_backend_state = mock;
		te4_renderer_error_set(error, "mock create failure");
		return mock->create_status;
	}
	*out_backend_state = mock;
	return TE4_RENDERER_OK;
}

static void mock_destroy(void *backend_state)
{
	mock_backend *mock = (mock_backend *)backend_state;
	if (mock) ++mock->destroy_count;
}

static te4_renderer_status mock_window_target_snapshot(
	void *backend_state,
	te4_renderer_window_target_snapshot *out_snapshot,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	te4_renderer_target_signature signature = mock->target_signature;
	uint32_t width;
	uint32_t height;

	++mock->window_target_extent_count;
	if (out_snapshot) memset(out_snapshot, 0, sizeof(*out_snapshot));
	if (mock->target_signature_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock target signature failure");
		return mock->target_signature_status;
	}
	if (mock->window_target_extent_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock window extent failure");
		return mock->window_target_extent_status;
	}
	if (!out_snapshot) return TE4_RENDERER_INVALID_ARGUMENT;
	if (signature.color_format == TE4_RENDERER_FORMAT_UNDEFINED) {
		signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		signature.sample_count = 1;
	}
	width = mock->window_target_width ?
		mock->window_target_width : 640u;
	height = mock->window_target_height ?
		mock->window_target_height : 480u;
	if (mock->window_target_generation == 0u ||
		width != mock->last_window_target_width ||
		height != mock->last_window_target_height ||
		signature.color_format !=
			mock->last_window_target_signature.color_format ||
		signature.has_depth !=
			mock->last_window_target_signature.has_depth ||
		signature.depth_format !=
			mock->last_window_target_signature.depth_format ||
		signature.sample_count !=
			mock->last_window_target_signature.sample_count) {
		++mock->window_target_generation;
		mock->last_window_target_width = width;
		mock->last_window_target_height = height;
		mock->last_window_target_signature = signature;
	}
	out_snapshot->extent.width = width;
	out_snapshot->extent.height = height;
	out_snapshot->signature = signature;
	out_snapshot->generation = mock->window_target_generation;
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_query_info(void *backend_state,
	te4_renderer_backend_info *out_info,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->query_info_count;
	if (!out_info) return TE4_RENDERER_INVALID_ARGUMENT;
	if (mock->query_info_status != TE4_RENDERER_OK) {
		memset(out_info, 0xa5, sizeof(*out_info));
		te4_renderer_error_set(error, "mock backend info failure");
		return mock->query_info_status;
	}
	memset(out_info, 0, sizeof(*out_info));
	strcpy(out_info->api, "mock-api");
	strcpy(out_info->api_version, "1.0");
	strcpy(out_info->vendor, "mock-vendor");
	strcpy(out_info->device, "mock-device");
	strcpy(out_info->driver, "mock-driver");
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_begin_frame(
	void *backend_state,
	const te4_renderer_backend_frame_desc *frame,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->begin_count;
	mock->last_frame_sequence = frame->logical_sequence;
	mock->last_submission_serial = frame->submission_serial;
	mock->last_frame_present = frame->present;
	mock->last_frame_observation = frame->observation;
	mock->last_frame_window_target = frame->window_target;
	if (mock->begin_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock begin failure");
	return mock->begin_status;
}

static te4_renderer_status mock_abort_frame(void *backend_state,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->abort_count;
	if (mock->abort_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock abort failure");
	return mock->abort_status;
}

static te4_renderer_status mock_end_frame(void *backend_state,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->end_count;
	if (mock->end_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock end failure");
	} else {
		mock->completed_sequence = mock->last_submission_serial;
	}
	return mock->end_status;
}

static te4_renderer_status mock_clear(void *backend_state,
	const te4_renderer_clear_desc *clear,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->clear_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'C';
	check(clear->clear_color || clear->clear_depth,
		"backend receives a non-empty clear descriptor");
	if (mock->clear_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock clear failure");
	return mock->clear_status;
}

static te4_renderer_status mock_create_pipeline(void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_pipeline_key *key,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->create_pipeline_count;
	mock->last_pipeline = handle;
	if (key && !te4_renderer_handle_is_null(key->shader_program) &&
		mock->custom_pipeline_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock custom pipeline failure");
		return mock->custom_pipeline_status;
	}
	if (mock->create_pipeline_status == TE4_RENDERER_OK &&
		mock->pipeline_handle_count <
		sizeof(mock->pipeline_handles) / sizeof(mock->pipeline_handles[0]))
		mock->pipeline_handles[mock->pipeline_handle_count++] = handle;
	if (key) mock->last_pipeline_key = *key;
	if (mock->create_pipeline_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock pipeline creation failure");
	return mock->create_pipeline_status;
}

static te4_renderer_status mock_create_shader_program(void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_shader_program_artifact *artifact,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	const te4_renderer_shader_stage_artifact *vertex =
		te4_renderer_shader_program_artifact_vertex_stage(artifact);
	const te4_renderer_shader_stage_artifact *fragment =
		te4_renderer_shader_program_artifact_fragment_stage(artifact);

	++mock->create_shader_program_count;
	mock->last_shader_program = handle;
	if (artifact) {
		mock->last_shader_program_profile =
			te4_renderer_shader_program_artifact_profile(artifact);
		mock->last_shader_program_symbol_count =
			te4_renderer_shader_program_artifact_symbol_count(artifact);
	}
	if (vertex) {
		mock->last_shader_vertex_source_size =
			te4_renderer_shader_stage_artifact_source_size(vertex);
		mock->last_shader_vertex_first_byte =
			te4_renderer_shader_stage_artifact_source(vertex)[0];
	}
	if (fragment) {
		mock->last_shader_fragment_source_size =
			te4_renderer_shader_stage_artifact_source_size(fragment);
		mock->last_shader_fragment_first_byte =
			te4_renderer_shader_stage_artifact_source(fragment)[0];
	}
	if (mock->create_shader_program_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"mock ShaderProgram creation failure");
		return mock->create_shader_program_status;
	}
	if (mock->shader_program_handle_count <
		sizeof(mock->shader_program_handles) /
			sizeof(mock->shader_program_handles[0]))
		mock->shader_program_handles[mock->shader_program_handle_count++] =
			handle;
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_create_texture(void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_texture_desc *desc,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->create_texture_count;
	mock->last_texture = handle;
	if (mock->texture_handle_count <
		sizeof(mock->texture_handles) / sizeof(mock->texture_handles[0]))
		mock->texture_handles[mock->texture_handle_count++] = handle;
	if (desc) mock->last_texture_desc = *desc;
	if (mock->create_texture_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock texture creation failure");
	return mock->create_texture_status;
}

static te4_renderer_status mock_upload_texture(void *backend_state,
	const te4_renderer_texture_upload_desc *upload,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	int upload_index = mock->upload_texture_count++;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'U';
	check(upload && upload->pixels && upload->byte_count != 0,
		"backend receives owned texture upload bytes");
	check(upload && te4_renderer_handle_equal(upload->texture,
		mock->last_texture),
		"backend upload receives the created texture identity");
	if (upload && upload->pixels && upload->byte_count != 0) {
		mock->last_upload_first_byte =
			((const uint8_t *)upload->pixels)[0];
		mock->last_upload_byte_count = upload->byte_count;
		if (upload_index >= 0 && upload_index < 8) {
			size_t sample_size = upload->byte_count;
			if (sample_size > sizeof(mock->upload_snapshots[0]))
				sample_size = sizeof(mock->upload_snapshots[0]);
			mock->upload_first_bytes[upload_index] =
				mock->last_upload_first_byte;
			mock->upload_byte_counts[upload_index] = upload->byte_count;
			mock->upload_row_pitches[upload_index] = upload->row_pitch;
			mock->upload_slice_pitches[upload_index] = upload->slice_pitch;
			mock->upload_widths[upload_index] = upload->region.width;
			mock->upload_heights[upload_index] = upload->region.height;
			mock->upload_depths[upload_index] = upload->region.depth;
			mock->upload_z_offsets[upload_index] = upload->region.z;
			memcpy(mock->upload_snapshots[upload_index], upload->pixels,
				sample_size);
			mock->upload_snapshot_sizes[upload_index] = sample_size;
		}
	}
	if (mock->upload_texture_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock texture upload failure");
	return mock->upload_texture_status;
}

static te4_renderer_status mock_readback_texture(void *backend_state,
	const te4_renderer_texture_readback_desc *readback,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	size_t index;

	++mock->readback_texture_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'R';
	check(readback && readback->pixels && readback->byte_count != 0,
		"backend receives command-owned texture readback storage");
	if (readback) {
		mock->last_readback_texture = readback->texture;
		mock->last_readback_region = readback->region;
		mock->last_readback_format = readback->destination_format;
		mock->last_readback_pixels = readback->pixels;
		mock->last_readback_byte_count = readback->byte_count;
	}
	if (mock->readback_texture_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock texture readback failure");
		return mock->readback_texture_status;
	}
	for (index = 0; readback && index < readback->byte_count; ++index)
		((uint8_t *)readback->pixels)[index] =
			(uint8_t)(mock->last_upload_first_byte + index);
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_readback_window(void *backend_state,
	const te4_renderer_window_readback_desc *readback,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	size_t index;

	++mock->readback_window_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'W';
	check(readback && readback->pixels && readback->byte_count != 0,
		"backend receives command-owned window readback storage");
	if (readback) {
		mock->last_window_readback_source = readback->source;
		mock->last_window_readback_target_width = readback->target_width;
		mock->last_window_readback_target_height = readback->target_height;
		mock->last_window_readback_region = readback->region;
		mock->last_window_readback_format = readback->destination_format;
		mock->last_window_readback_pixels = readback->pixels;
		mock->last_window_readback_byte_count = readback->byte_count;
	}
	if (mock->readback_window_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock window readback failure");
		return mock->readback_window_status;
	}
	for (index = 0; readback && index < readback->byte_count; ++index)
		((uint8_t *)readback->pixels)[index] = (uint8_t)(0x80u + index);
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_create_render_target(void *backend_state,
	te4_renderer_handle handle,
	const te4_renderer_render_target_info *info,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;

	++mock->create_render_target_count;
	mock->last_render_target = handle;
	if (mock->render_target_handle_count <
		sizeof(mock->render_target_handles) /
			sizeof(mock->render_target_handles[0]))
		mock->render_target_handles[mock->render_target_handle_count++] = handle;
	if (info) mock->last_render_target_info = *info;
	if (mock->create_render_target_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error,
			"mock RenderTarget creation failure");
	return mock->create_render_target_status;
}

static te4_renderer_status mock_begin_pass(void *backend_state,
	const te4_renderer_pass_desc *pass,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;

	++mock->begin_pass_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'B';
	if (pass) {
		mock->last_pass = *pass;
		if (mock->pass_history_count < sizeof(mock->pass_history) /
			sizeof(mock->pass_history[0]))
			mock->pass_history[mock->pass_history_count++] = *pass;
	}
	if (mock->begin_pass_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock begin-pass failure");
		return mock->begin_pass_status;
	}
	if (mock->pass_active) {
		te4_renderer_error_set(error, "mock pass is already active");
		return TE4_RENDERER_INVALID_STATE;
	}
	mock->pass_active = TE4_RENDERER_TRUE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status mock_end_pass(void *backend_state,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;

	++mock->end_pass_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'E';
	if (mock->end_pass_status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "mock end-pass failure");
		return mock->end_pass_status;
	}
	if (!mock->pass_active) {
		te4_renderer_error_set(error, "mock pass is not active");
		return TE4_RENDERER_INVALID_STATE;
	}
	mock->pass_active = TE4_RENDERER_FALSE;
	return TE4_RENDERER_OK;
}

static void mock_destroy_resource(void *backend_state,
	te4_renderer_handle handle,
	te4_renderer_resource_kind kind)
{
	mock_backend *mock = (mock_backend *)backend_state;
	size_t index;
	te4_renderer_bool known = TE4_RENDERER_FALSE;
	check(kind == TE4_RENDERER_RESOURCE_PIPELINE ||
		kind == TE4_RENDERER_RESOURCE_TEXTURE ||
		kind == TE4_RENDERER_RESOURCE_SHADER_PROGRAM ||
		kind == TE4_RENDERER_RESOURCE_RENDER_TARGET,
		"mock retires only implemented context resource kinds");
	if (kind == TE4_RENDERER_RESOURCE_PIPELINE) {
		for (index = 0; index < mock->pipeline_handle_count; ++index)
			if (te4_renderer_handle_equal(handle,
				mock->pipeline_handles[index])) known = TE4_RENDERER_TRUE;
	} else if (kind == TE4_RENDERER_RESOURCE_TEXTURE) {
		for (index = 0; index < mock->texture_handle_count; ++index)
			if (te4_renderer_handle_equal(handle,
				mock->texture_handles[index])) known = TE4_RENDERER_TRUE;
	} else if (kind == TE4_RENDERER_RESOURCE_SHADER_PROGRAM) {
		for (index = 0; index < mock->shader_program_handle_count; ++index)
			if (te4_renderer_handle_equal(handle,
				mock->shader_program_handles[index]))
				known = TE4_RENDERER_TRUE;
	} else if (kind == TE4_RENDERER_RESOURCE_RENDER_TARGET) {
		for (index = 0; index < mock->render_target_handle_count; ++index)
			if (te4_renderer_handle_equal(handle,
				mock->render_target_handles[index])) known = TE4_RENDERER_TRUE;
	}
	check(known,
		"backend retires the resource identity it created");
	if (mock->destroy_resource_count <
		(int)(sizeof(mock->destroy_resource_kinds) /
			sizeof(mock->destroy_resource_kinds[0])))
		mock->destroy_resource_kinds[mock->destroy_resource_count] = kind;
	++mock->destroy_resource_count;
}

static te4_renderer_status mock_draw_indexed(void *backend_state,
	const te4_renderer_draw_desc *draw,
	te4_renderer_error *error)
{
	mock_backend *mock = (mock_backend *)backend_state;
	++mock->draw_count;
	if (mock->command_order_count < sizeof(mock->command_order))
		mock->command_order[mock->command_order_count++] = 'D';
	check(draw && draw->vertices && draw->indices,
		"backend receives immutable indexed geometry");
	if (draw) {
		size_t index;
		te4_renderer_bool known = TE4_RENDERER_FALSE;
		for (index = 0; index < mock->pipeline_handle_count; ++index)
			if (te4_renderer_handle_equal(draw->pipeline,
				mock->pipeline_handles[index])) known = TE4_RENDERER_TRUE;
		check(known,
			"backend draw receives a created pipeline handle");
		mock->last_draw_target = draw->target;
	}
	if (draw && draw->vertices) {
		uint32_t vertex;

		mock->last_draw_first_x = draw->vertices[0].position[0];
		mock->last_draw_first_y = draw->vertices[0].position[1];
		mock->last_draw_first_z = draw->vertices[0].position[2];
		memcpy(mock->last_draw_first_color, draw->vertices[0].color,
			sizeof(mock->last_draw_first_color));
		mock->last_draw_vertex_count = draw->vertex_count;
		mock->last_draw_index_count = draw->index_count;
		if (draw->indices && draw->index_count != 0) {
			uint32_t index_count = draw->index_count < 24u ?
				draw->index_count : 24u;

			mock->last_draw_last_index =
				draw->indices[draw->index_count - 1u];
			memcpy(mock->last_draw_indices, draw->indices,
				(size_t)index_count * sizeof(draw->indices[0]));
		}
		for (vertex = 0; vertex < draw->vertex_count && vertex < 8;
			++vertex) {
			memcpy(mock->last_draw_positions[vertex],
				draw->vertices[vertex].position,
				sizeof(mock->last_draw_positions[vertex]));
			memcpy(mock->last_draw_colors[vertex],
				draw->vertices[vertex].color,
				sizeof(mock->last_draw_colors[vertex]));
			mock->last_draw_uv[vertex][0] = draw->vertices[vertex].uv[0];
			mock->last_draw_uv[vertex][1] = draw->vertices[vertex].uv[1];
		}
		mock->last_draw_state = draw->state;
		mock->last_draw_binding_count = draw->texture_binding_count;
		if (draw->texture_binding_count != 0) {
			mock->last_draw_binding = draw->texture_bindings[0];
			memcpy(mock->last_draw_bindings, draw->texture_bindings,
				draw->texture_binding_count *
					sizeof(mock->last_draw_bindings[0]));
		}
		mock->last_draw_shader_identity = 0;
		if (draw->shader_payload) {
			te4_renderer_shader_draw_value_view value;
			mock->last_draw_shader_hash =
				te4_renderer_shader_draw_payload_hash(
					draw->shader_payload);
			mock->last_draw_shader_identity =
				te4_renderer_shader_draw_payload_program_identity(
					draw->shader_payload);
			if (te4_renderer_shader_draw_payload_value_at(
				draw->shader_payload, 0, &value) == TE4_RENDERER_OK &&
				value.float_value_count != 0)
				mock->last_draw_shader_first_float =
					value.float_values[0];
		}
	}
	if (mock->draw_status != TE4_RENDERER_OK)
		te4_renderer_error_set(error, "mock draw failure");
	return mock->draw_status;
}

static uint64_t mock_completed_serial(void *backend_state)
{
	mock_backend *mock = (mock_backend *)backend_state;
	return mock->completed_sequence;
}

static te4_renderer_backend_vtable make_vtable(const char *name)
{
	te4_renderer_backend_vtable vtable;
	memset(&vtable, 0, sizeof(vtable));
	vtable.abi_version = TE4_RENDERER_BACKEND_ABI_VERSION;
	vtable.name = name;
	vtable.create = mock_create;
	vtable.destroy = mock_destroy;
	vtable.window_target_snapshot = mock_window_target_snapshot;
	vtable.query_info = mock_query_info;
	vtable.begin_frame = mock_begin_frame;
	vtable.abort_frame = mock_abort_frame;
	vtable.clear = mock_clear;
	vtable.create_texture = mock_create_texture;
	vtable.upload_texture = mock_upload_texture;
	vtable.readback_texture = mock_readback_texture;
	vtable.readback_window = mock_readback_window;
	vtable.create_render_target = mock_create_render_target;
	vtable.create_shader_program = mock_create_shader_program;
	vtable.create_pipeline = mock_create_pipeline;
	vtable.destroy_resource = mock_destroy_resource;
	vtable.draw_indexed = mock_draw_indexed;
	vtable.begin_pass = mock_begin_pass;
	vtable.end_pass = mock_end_pass;
	vtable.end_frame = mock_end_frame;
	vtable.completed_serial = mock_completed_serial;
	return vtable;
}

static void run_handle_checks(void)
{
	te4_renderer_handle null_handle = te4_renderer_null_handle();
	te4_renderer_handle first = te4_renderer_handle_from_parts(7, 1);
	te4_renderer_handle same = te4_renderer_handle_from_parts(7, 1);
	te4_renderer_handle next_generation =
		te4_renderer_handle_from_parts(7, 2);

	check(te4_renderer_handle_is_null(null_handle),
		"all-zero handle is null");
	check(!te4_renderer_handle_is_null(first),
		"valid handle is not null");
	check(te4_renderer_handle_equal(first, same),
		"same slot and generation compare equal");
	check(!te4_renderer_handle_equal(first, next_generation),
		"generation prevents stale handle equality");
	check(te4_renderer_handle_slot(first) == 7,
		"handle slot round-trips");
	check(te4_renderer_handle_generation(next_generation) == 2,
		"handle generation round-trips");
	check(te4_renderer_handle_is_null(
		te4_renderer_handle_from_parts(7, 0)),
		"generation zero is reserved");
}

static void run_legacy_state_adapter_checks(void)
{
	static const char name[] = "legacy-state-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *adapter = NULL;
	te4_renderer_legacy_state_snapshot snapshot;
	te4_renderer_legacy_state_snapshot defaults;
	te4_renderer_texture_binding binding;
	te4_renderer_error error;
	uint32_t index;

	memset(&mock, 0, sizeof(mock));
	memset(&binding, 0, sizeof(binding));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &adapter,
			&error) == TE4_RENDERER_OK,
		"LegacyStateAdapter is owned beside one RendererContext");
	check(te4_renderer_legacy_state_snapshot_current(adapter, &defaults) ==
		TE4_RENDERER_OK && defaults.matrix_stack_depth == 1 &&
		defaults.model_matrix.elements[0] == 1.0f &&
		defaults.model_matrix.elements[5] == 1.0f &&
		defaults.color[0] == 1.0f && defaults.color[3] == 1.0f &&
		!defaults.depth_test && !defaults.scissor.enabled &&
		defaults.blend_mode == TE4_RENDERER_BLEND_NORMAL &&
		defaults.shader.mode == TE4_RENDERER_LEGACY_SHADER_DEFAULT &&
		defaults.target.status == TE4_RENDERER_LEGACY_TARGET_UNSET &&
		defaults.texture_units[1].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND,
		"LegacyStateAdapter starts with documented compatibility defaults");
	check(te4_renderer_legacy_state_set_target(adapter,
		te4_renderer_null_handle(), 800, 600, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_viewport(adapter, 10, 20, 700, 500) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(adapter,
			te4_renderer_handle_from_parts(7, 3)) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(adapter, 0) ==
			TE4_RENDERER_OK,
		"target, viewport, custom shader, and legacy-only bindings are explicit");
	check(te4_renderer_legacy_state_translate(adapter, 10.0f, 20.0f,
		0.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_push_matrix(adapter) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_scale(adapter, 2.0f, 3.0f, 1.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_rotate(adapter, 90.0f, 0.0f, 0.0f,
			1.0f) == TE4_RENDERER_OK,
		"legacy matrix operations preserve OpenGL post-multiply order");
	check(te4_renderer_legacy_state_set_color(adapter, 0.1f, 0.2f,
		0.3f, 0.4f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_depth_test(adapter,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_blend_mode(adapter,
			TE4_RENDERER_BLEND_ADDITIVE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_scissor(adapter,
			TE4_RENDERER_TRUE, 4.0f, 5.0f, 6.0f, 7.0f) ==
			TE4_RENDERER_OK,
		"legacy color, depth, blend, and top-left scissor are explicit state");
	binding.logical_unit = 1;
	binding.view.texture = te4_renderer_handle_from_parts(9, 2);
	binding.view.uv_scale[0] = 0.75f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	binding.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_legacy_state_bind_texture(adapter, &binding) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_state_snapshot_current(adapter, &snapshot) ==
			TE4_RENDERER_OK,
		"logical texture-unit binding participates in the immutable snapshot");
	check(snapshot.matrix_stack_depth == 2 &&
		fabsf(snapshot.model_matrix.elements[0]) < 0.0001f &&
		fabsf(snapshot.model_matrix.elements[1] - 3.0f) < 0.0001f &&
		fabsf(snapshot.model_matrix.elements[4] + 2.0f) < 0.0001f &&
		fabsf(snapshot.model_matrix.elements[5]) < 0.0001f &&
		snapshot.model_matrix.elements[12] == 10.0f &&
		snapshot.model_matrix.elements[13] == 20.0f &&
		snapshot.color[3] == 0.4f && snapshot.depth_test &&
		snapshot.blend_mode == TE4_RENDERER_BLEND_ADDITIVE &&
		snapshot.scissor.enabled && snapshot.scissor.y == 5.0f &&
		snapshot.target.status == TE4_RENDERER_LEGACY_TARGET_RESOLVED &&
		snapshot.target.pixel_extent.width == 800 &&
		snapshot.target.coordinate_width == 400.0f &&
		snapshot.target.viewport.x == 10 &&
		snapshot.shader.mode ==
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
		snapshot.texture_units[0].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY &&
		snapshot.texture_units[1].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
		te4_renderer_handle_equal(
			snapshot.texture_units[1].binding.view.texture,
			binding.view.texture),
		"draw-time snapshot freezes matrix and all resolved compatibility state");
	check(te4_renderer_legacy_state_pop_matrix(adapter) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_color(adapter, 1.0f, 1.0f, 1.0f,
			1.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_shader_legacy_only(adapter) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_target_legacy_only(adapter,
			128, 64, 128.0f, 64.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_clear_texture(adapter,
			binding.view.texture) == TE4_RENDERER_OK &&
		snapshot.matrix_stack_depth == 2 && snapshot.color[3] == 0.4f &&
		snapshot.target.status == TE4_RENDERER_LEGACY_TARGET_RESOLVED &&
		snapshot.shader.mode ==
			TE4_RENDERER_LEGACY_SHADER_RESOLVED_CUSTOM &&
		snapshot.texture_units[1].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED,
		"later mutable state changes do not alter an earlier snapshot");
	check(te4_renderer_legacy_state_snapshot_current(adapter, &defaults) ==
		TE4_RENDERER_OK &&
		defaults.target.status == TE4_RENDERER_LEGACY_TARGET_LEGACY_ONLY &&
		defaults.target.pixel_extent.width == 128 &&
		defaults.shader.mode ==
			TE4_RENDERER_LEGACY_SHADER_LEGACY_ONLY_CUSTOM &&
		defaults.texture_units[1].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND,
		"legacy-only state blocks unsafe backend-neutral draw resolution");
	check(te4_renderer_legacy_state_pop_matrix(adapter) ==
		TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_state_rotate(adapter, 10.0f, 0.0f, 0.0f,
			0.0f) == TE4_RENDERER_INVALID_ARGUMENT,
		"adapter rejects matrix underflow and undefined rotation axes");
	for (index = 1; index < TE4_RENDERER_LEGACY_MATRIX_STACK_DEPTH; ++index)
		check(te4_renderer_legacy_state_push_matrix(adapter) ==
			TE4_RENDERER_OK, "legacy matrix stack accepts its specified depth");
	check(te4_renderer_legacy_state_push_matrix(adapter) ==
		TE4_RENDERER_INVALID_STATE,
		"legacy matrix stack overflow is diagnosed instead of corrupting state");
	te4_renderer_legacy_state_adapter_reset(adapter);
	check(te4_renderer_legacy_state_snapshot_current(adapter, &defaults) ==
		TE4_RENDERER_OK && defaults.matrix_stack_depth == 1 &&
		defaults.target.status == TE4_RENDERER_LEGACY_TARGET_UNSET &&
		defaults.shader.mode == TE4_RENDERER_LEGACY_SHADER_DEFAULT &&
		defaults.texture_units[0].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND &&
		defaults.texture_units[1].status ==
			TE4_RENDERER_LEGACY_TEXTURE_UNIT_UNBOUND,
		"state reset clears stack and logical resource bindings");
	te4_renderer_legacy_state_adapter_destroy(adapter);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"LegacyStateAdapter does not own or double-destroy its context");
}

static void run_legacy_fbo_companion_checks(void)
{
	static const char name[] = "legacy-fbo-companion-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_fbo_companion *companion = NULL;
	te4_renderer_legacy_fbo_view view_a;
	te4_renderer_legacy_fbo_view view_b;
	te4_renderer_frame_desc frame = { 41, TE4_RENDERER_FALSE };
	te4_renderer_color clear_a = { 0.25f, 0.0f, 0.0f, 1.0f };
	te4_renderer_color clear_b = { 0.0f, 0.0f, 0.75f, 1.0f };
	te4_renderer_error error;
	uint8_t readback_pixels[8u * 6u * 4u];
	int owner_a = 0;
	int owner_b = 0;
	int owner_mrt = 0;

	memset(&mock, 0, sizeof(mock));
	memset(&view_a, 0, sizeof(view_a));
	memset(&view_b, 0, sizeof(view_b));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &companion,
			&error) == TE4_RENDERER_OK,
		"legacy FBO companion is owned beside one RendererContext");
	check(te4_renderer_legacy_fbo_companion_add(companion, &owner_mrt,
		8, 6, 2, &error) == TE4_RENDERER_UNSUPPORTED &&
		te4_renderer_legacy_fbo_companion_count(companion) == 0,
		"first FBO companion profile rejects MRT without partial resources");
	check(te4_renderer_legacy_fbo_companion_add(companion, &owner_a,
		8, 6, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(companion, &owner_b,
		8, 6, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(companion, &owner_a,
		8, 6, 1, &error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_count(companion) == 2 &&
		mock.create_texture_count == 2 &&
		mock.create_render_target_count == 2,
		"single-color userdata receive unique opaque Texture/RenderTarget companions");
	check(te4_renderer_legacy_fbo_companion_lookup(companion, &owner_a,
			&view_a) &&
		te4_renderer_legacy_fbo_companion_lookup(companion, &owner_b,
			&view_b) &&
		view_a.width == 8 && view_a.height == 6 &&
		!te4_renderer_handle_equal(view_a.target, view_b.target) &&
		!te4_renderer_handle_equal(view_a.color.view.texture,
			view_b.color.view.texture) &&
		view_a.color.logical_unit == 0 &&
		view_a.color.view.uv_scale[0] == 1.0f &&
		view_a.color.view.uv_scale[1] == -1.0f &&
		view_a.color.view.uv_bias[1] == 1.0f &&
		view_a.color.sampler.min_filter == TE4_RENDERER_FILTER_LINEAR &&
		view_a.color.sampler.address_u == TE4_RENDERER_ADDRESS_REPEAT,
		"companion lookup exposes only opaque handles and legacy FBO sampling transform");
	memset(readback_pixels, 0xa5, sizeof(readback_pixels));
	check(te4_renderer_legacy_fbo_companion_readback_rgba8(companion,
			&owner_a, readback_pixels, 8u * 4u,
			sizeof(readback_pixels), &error) == TE4_RENDERER_UNSUPPORTED &&
		mock.readback_texture_count == 0,
		"non-authoritative FBO readback falls back before submitting an observation");
	check(te4_renderer_legacy_fbo_companion_set_authoritative(companion,
			&owner_a, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_readback_rgba8(companion,
			&owner_a, readback_pixels, 8u * 4u,
			sizeof(readback_pixels), &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_set_authoritative(companion,
			&owner_a, TE4_RENDERER_FALSE, &error) == TE4_RENDERER_OK &&
		mock.readback_texture_count == 1 &&
		te4_renderer_handle_equal(mock.last_readback_texture,
			view_a.color.view.texture) &&
		mock.last_readback_region.width == 8 &&
		mock.last_readback_region.height == 6 &&
		mock.last_readback_format == TE4_RENDERER_PIXEL_RGBA8_UNORM &&
		readback_pixels[0] == 0 &&
		readback_pixels[sizeof(readback_pixels) - 1u] == 191 &&
		mock.command_order_count == 1 && mock.command_order[0] == 'R',
		"authoritative FBO readback uses one synchronous RGBA8 observation of its color attachment");
	mock.command_order_count = 0;

	check(te4_renderer_legacy_fbo_companion_begin(companion, &owner_a,
		&clear_a, &error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_stack_depth(companion) == 0 &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"FBO facade cannot open a pass outside an active frame");
	check(te4_renderer_legacy_fbo_companion_begin(companion, &owner_a,
			&clear_a, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_begin(companion, &owner_a,
			&clear_a, &error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_begin(companion, &owner_b,
			&clear_b, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_stack_depth(companion) == 2,
		"resolved FBO facade pushes one distinct child target at a time");
	check(te4_renderer_legacy_fbo_companion_end(companion, &owner_b, NULL,
			&error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_remove(companion, &owner_a,
			&error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_stack_depth(companion) == 2,
		"mismatched parent and active-target removal fail before stack mutation");
	check(te4_renderer_legacy_fbo_companion_end(companion, &owner_b,
			&owner_a, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_end(companion, &owner_a,
			&owner_b, &error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_legacy_fbo_companion_end(companion, &owner_a, NULL,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_stack_depth(companion) == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"child end names its actual parent and top-level end restores the window");
	check(mock.command_order_count == 4 &&
		memcmp(mock.command_order, "BEBE", 4) == 0 &&
		mock.pass_history_count == 2 &&
		te4_renderer_handle_equal(mock.pass_history[0].target,
			view_a.target) &&
		te4_renderer_handle_equal(mock.pass_history[1].target,
			view_b.target) &&
		mock.pass_history[0].color_load == TE4_RENDERER_CLEAR &&
		mock.pass_history[0].clear_color.r == 0.25f &&
		mock.pass_history[1].color_load == TE4_RENDERER_CLEAR &&
		mock.pass_history[1].clear_color.b == 0.75f,
		"FBO facade executes both clears and elides the empty parent restore");

	check(te4_renderer_legacy_fbo_companion_remove(companion, &owner_a,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_remove(companion, &owner_b,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_count(companion) == 0 &&
		mock.destroy_resource_count == 0,
		"producer release is deferred while recorded pass commands retain resources");
	frame.sequence = 42;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK && mock.destroy_resource_count == 2 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 4,
		"completion retires both companion targets and attachments exactly once");
	te4_renderer_legacy_fbo_companion_destroy(companion);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 4,
		"empty FBO companion teardown neither owns nor double-destroys its context");
}

static void run_legacy_fbo_scope_resolver_checks(void)
{
	static const char name[] = "legacy-fbo-scope-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_fbo_companion *companion = NULL;
	te4_renderer_legacy_fbo_scope_resolver *scope = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_legacy_fbo_scope_result result;
	te4_renderer_legacy_fbo_view fbo_view;
	te4_renderer_legacy_surface_view source_view;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_texture_quad_desc quad;
	te4_renderer_texture_binding binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_frame_desc frame = { 51, TE4_RENDERER_FALSE };
	te4_renderer_color clear = { 0.1f, 0.2f, 0.3f, 1.0f };
	te4_renderer_error error;
	uint8_t pixels[4] = { 255, 255, 255, 255 };
	int fbo_owner = 0;
	int texture_owner = 0;
	uint32_t vertex;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&quad, 0, sizeof(quad));
	memset(&binding, 0, sizeof(binding));
	memset(&sampler, 0, sizeof(sampler));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	source.width = 1;
	source.height = 1;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_resolver_create(context, companion,
			&scope, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, companion, &bridge, &error) == TE4_RENDERER_OK,
		"FBO scope fixture owns resolver and producer adapters beside one context");
	check(te4_renderer_legacy_fbo_companion_add(companion, &fbo_owner,
		4, 4, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror,
			&texture_owner, 1, 1, &source, &sampler, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_lookup(companion, &fbo_owner,
			&fbo_view) && !fbo_view.authoritative &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &texture_owner,
			&source_view),
		"scope fixture creates non-authoritative target and mirrored source");
	check(te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
		&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_LEGACY_ONLY &&
		te4_renderer_legacy_fbo_scope_depth(scope) == 1 &&
		te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && !result.authoritative &&
		strstr(result.first_unsupported, "outside an active") != NULL,
		"scope outside a frame remains a diagnosed all-native transaction");

	binding.logical_unit = 0;
	binding.view = source_view.view;
	binding.sampler = source_view.sampler;
	quad.owner_identity = &texture_owner;
	quad.quad.position[0][0] = 0.0f;
	quad.quad.position[0][1] = 0.0f;
	quad.quad.position[1][0] = 0.0f;
	quad.quad.position[1][1] = 4.0f;
	quad.quad.position[2][0] = 4.0f;
	quad.quad.position[2][1] = 4.0f;
	quad.quad.position[3][0] = 4.0f;
	quad.quad.position[3][1] = 0.0f;
	quad.quad.uv[1][1] = 1.0f;
	quad.quad.uv[2][0] = 1.0f;
	quad.quad.uv[2][1] = 1.0f;
	quad.quad.uv[3][0] = 1.0f;
	for (vertex = 0; vertex < 4; ++vertex) {
		quad.quad.color[vertex][0] = 1.0f;
		quad.quad.color[vertex][1] = 1.0f;
		quad.quad.color[vertex][2] = 1.0f;
		quad.quad.color[vertex][3] = 1.0f;
	}
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_current_view(scope, &fbo_view) &&
		te4_renderer_legacy_state_set_target(state, fbo_view.target, 4, 4,
			4.0f, 4.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge, &quad,
			&error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(scope, 2u) ==
			TE4_RENDERER_OK,
		"candidate scope reserves two native chunks for one atomic Renderer draw");
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && result.authoritative &&
		result.mirrored_draw_count == 1 && result.native_draw_count == 2 &&
		result.unsupported_event_count == 0 &&
		te4_renderer_legacy_fbo_companion_lookup(companion, &fbo_owner,
			&fbo_view) && fbo_view.authoritative &&
		mock.create_pipeline_count == 2 && mock.draw_count == 1 &&
		te4_renderer_handle_equal(mock.last_draw_target, fbo_view.target) &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "UBDE", 4) == 0,
		"a fully consumed multi-twin sequence commits whole-scope authority");

	check(te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(scope, 2u) ==
			TE4_RENDERER_OK,
		"a new candidate reserves a complete two-twin sequence");
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && !result.authoritative &&
		result.mirrored_draw_count == 1 && result.native_draw_count == 1 &&
		result.unsupported_event_count == 1 &&
		strstr(result.first_unsupported, "no matching") != NULL &&
		mock.command_order_count == 6 &&
		memcmp(mock.command_order, "UBDEBE", 6) == 0,
		"an incomplete multi-twin sequence cannot promote partial pixels");

	check(te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(scope, 2u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw(scope) ==
			TE4_RENDERER_UNSUPPORTED,
		"a second resolved draw cannot interrupt a reserved native twin sequence");
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && !result.authoritative &&
		result.mirrored_draw_count == 1 && result.native_draw_count == 2 &&
		result.unsupported_event_count == 1 &&
		strstr(result.first_unsupported, "interrupted") != NULL &&
		mock.command_order_count == 8 &&
		memcmp(mock.command_order, "UBDEBEBE", 8) == 0,
		"an overlapping reservation poisons the whole scope even when the first sequence finishes");

	check(te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE,
		"a new scope invalidates prior authority and starts a fresh transaction");
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && !result.authoritative &&
		result.mirrored_draw_count == 0 && result.native_draw_count == 1 &&
		result.unsupported_event_count == 1 &&
		strstr(result.first_unsupported, "not mirrored") != NULL &&
		!te4_renderer_legacy_fbo_companion_is_authoritative(companion,
			&fbo_owner) && mock.command_order_count == 10 &&
		memcmp(mock.command_order, "UBDEBEBEBE", 10) == 0,
		"one unmatched native producer poisons the whole scope without partial promotion");

	check(te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_begin(scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_LEGACY_ONLY,
		"recursive entry of one FBO stays native-only beneath its outer candidate");
	te4_renderer_legacy_fbo_scope_note_native_draw(scope);
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, &fbo_owner,
			&result, &error) == TE4_RENDERER_OK && !result.authoritative &&
		strstr(result.first_unsupported, "recursively re-enters") != NULL,
		"recursive inner scope remains a diagnosed native transaction");
	check(te4_renderer_legacy_fbo_scope_end(scope, &fbo_owner, NULL, &result,
			&error) == TE4_RENDERER_OK && !result.authoritative &&
		result.unsupported_event_count == 1 &&
		strstr(result.first_unsupported, "recursive native scope") != NULL &&
		!te4_renderer_legacy_fbo_companion_is_authoritative(companion,
			&fbo_owner) && mock.command_order_count == 12 &&
		memcmp(mock.command_order, "UBDEBEBEBEBE", 12) == 0,
		"recursive native writes poison the outer candidate before partial promotion");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"scope resolver leaves the logical pass stack balanced at frame end");

	check(te4_renderer_legacy_surface_mirror_remove(mirror, &texture_owner,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_remove(companion, &fbo_owner,
			&error) == TE4_RENDERER_OK,
		"scope fixture releases source and target ownership after transactions");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_legacy_fbo_scope_resolver_destroy(scope);
	te4_renderer_legacy_fbo_companion_destroy(companion);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"FBO scope resolver owns no backend or RendererContext lifetime");
}

static void run_legacy_surface_mirror_checks(void)
{
	static const char name[] = "surface-mirror-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_surface_view view;
	te4_renderer_texture_binding allocation_binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_frame_desc frame = { 35, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint8_t pixels[32];
	int owner = 0;
	uint32_t index;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&allocation_binding, 0, sizeof(allocation_binding));
	memset(&sampler, 0, sizeof(sampler));
	memset(pixels, 0xee, sizeof(pixels));
	for (index = 0; index < 12; ++index) {
		pixels[index] = (uint8_t)(51u + index);
		pixels[16u + index] = (uint8_t)(81u + index);
	}
	source.width = 3;
	source.height = 2;
	source.format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	source.row_pitch = 16;
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;

	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK,
		"legacy Surface fixture creates context-owned compatibility state");
	source.row_pitch = SIZE_MAX;
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
		4, 2, &source, &sampler, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		mock.create_texture_count == 0,
		"legacy Surface mirror rejects overflowing source pitch");
	source.row_pitch = 16;
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
		2, 2, &source, &sampler, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		mock.create_texture_count == 0,
		"legacy Surface mirror rejects content outside its POT allocation");
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
		4, 2, &source, &sampler, &error) == TE4_RENDERER_OK &&
		mock.create_texture_count == 1 &&
		mock.upload_texture_count == 0 &&
		mock.last_texture_desc.width == 4 &&
		mock.last_texture_desc.height == 2 &&
		(mock.last_texture_desc.usage &
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC) != 0,
		"legacy Surface creates one POT readback-capable Texture and stages upload while idle");
	check(te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &view) &&
		view.content_width == 3 && view.content_height == 2 &&
		view.allocation_width == 4 && view.allocation_height == 2 &&
		view.view.uv_scale[0] == 0.75f &&
		view.view.uv_scale[1] == 1.0f &&
		view.sampler.mag_filter == TE4_RENDERER_FILTER_NEAREST,
		"mirror preserves content extent, POT allocation, UV scale, and sampler state");
	check(te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 1, TE4_RENDERER_TEXTURE_2D, &allocation_binding) &&
		allocation_binding.logical_unit == 1 &&
		te4_renderer_handle_equal(allocation_binding.view.texture,
			view.view.texture) &&
		allocation_binding.view.uv_scale[0] == 1.0f &&
		allocation_binding.view.uv_scale[1] == 1.0f &&
		allocation_binding.view.uv_bias[0] == 0.0f &&
		allocation_binding.view.uv_bias[1] == 0.0f &&
		memcmp(&allocation_binding.sampler, &view.sampler,
			sizeof(allocation_binding.sampler)) == 0,
		"direct legacy bind derives an identity allocation view without changing the content view");
	memset(&view, 0, sizeof(view));
	check(te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &view) &&
		view.view.uv_scale[0] == 0.75f &&
		view.view.uv_scale[1] == 1.0f,
		"allocation binding lookup leaves the stored content view unchanged");
	check(!te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 1, TE4_RENDERER_TEXTURE_3D, &allocation_binding) &&
		te4_renderer_handle_is_null(allocation_binding.view.texture),
		"allocation binding lookup rejects a 2D/3D mismatch without publishing a partial binding");
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
		4, 2, &source, &sampler, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"one legacy userdata cannot acquire two companion Textures");

	pixels[0] = 68;
	check(te4_renderer_legacy_surface_mirror_update_texture(mirror, &owner,
		&source, &error) == TE4_RENDERER_OK,
		"legacy Surface update joins the same ordered pending stream");
	pixels[0] = 99;
	check(te4_renderer_legacy_surface_mirror_remove(mirror, &owner,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_count(mirror) == 0 &&
		mock.destroy_resource_count == 0,
		"Lua-style close releases ownership while pending uploads retain the Texture");
	check(te4_renderer_legacy_surface_mirror_remove(mirror, &owner,
		&error) == TE4_RENDERER_OK,
		"repeated legacy Texture release is idempotent");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.upload_texture_count == 0 &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK,
		"next frame adopts pending Surface snapshots before executing them");
	check(mock.upload_texture_count == 2 &&
		memcmp(mock.command_order, "UU", 2) == 0 &&
		mock.upload_first_bytes[0] == 51 &&
		mock.upload_first_bytes[1] == 68 &&
		mock.upload_byte_counts[0] == 32 &&
		mock.upload_byte_counts[1] == 28 &&
		mock.upload_row_pitches[0] == 16 &&
		mock.upload_widths[0] == 4 && mock.upload_heights[0] == 2,
		"backend observes immutable initial/update bytes in API order");
	check(mock.upload_snapshot_sizes[0] == 32 &&
		mock.upload_snapshots[0][12] == 0 &&
		mock.upload_snapshots[0][15] == 0 &&
		mock.upload_snapshots[0][16] == 81 &&
		mock.upload_snapshots[0][28] == 0,
		"initial POT upload zeroes padding while preserving padded source rows");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"legacy Surface upload frame completes");
	frame.sequence = 36;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 1 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"released companion retires exactly after submitted snapshots complete");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"mirror and context teardown do not double-destroy the Texture");
}

static void run_legacy_rgb8_volume_mirror_checks(void)
{
	static const char name[] = "rgb8-volume-mirror-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_rgb8_volume_pixels source;
	te4_renderer_legacy_surface_pixels invalid_surface_update;
	te4_renderer_legacy_surface_view view;
	te4_renderer_sampler_key sampler;
	te4_renderer_frame_desc frame = { 37, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint8_t pixels[34];
	uint8_t readback[32];
	int owner = 0;
	uint32_t slice;
	uint32_t row;
	uint32_t column;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&sampler, 0, sizeof(sampler));
	memset(pixels, 0xee, sizeof(pixels));
	for (slice = 0; slice < 2; ++slice) {
		for (row = 0; row < 2; ++row) {
			for (column = 0; column < 2; ++column) {
				uint8_t *pixel = pixels + (size_t)slice * 20u +
					(size_t)row * 8u + (size_t)column * 3u;
				pixel[0] = (uint8_t)(10u + slice * 50u);
				pixel[1] = (uint8_t)(20u + row * 50u);
				pixel[2] = (uint8_t)(30u + column * 50u);
			}
		}
	}
	source.width = 2;
	source.height = 2;
	source.depth = 2;
	source.row_pitch = 8;
	source.slice_pitch = 20;
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_rgb8_volume(mirror,
			&owner, &source, &sampler, &error) == TE4_RENDERER_OK,
		"legacy noise mirror converts one RGB8 CPU volume into an opaque Texture");
	check(mock.create_texture_count == 1 &&
		mock.last_texture_desc.dimension == TE4_RENDERER_TEXTURE_3D &&
		mock.last_texture_desc.width == 2 &&
		mock.last_texture_desc.height == 2 &&
		mock.last_texture_desc.depth == 2 &&
		mock.upload_texture_count == 0 &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &view) &&
		view.dimension == TE4_RENDERER_TEXTURE_3D &&
		view.content_depth == 2 && view.allocation_depth == 2 &&
		view.view.uv_scale[0] == 1.0f &&
		view.view.uv_scale[1] == 1.0f,
		"volume companion preserves dimension, extent, identity view, and staged ownership");
	memset(&invalid_surface_update, 0, sizeof(invalid_surface_update));
	invalid_surface_update.width = 2;
	invalid_surface_update.height = 2;
	invalid_surface_update.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	invalid_surface_update.row_pitch = 8;
	invalid_surface_update.pixels = readback;
	invalid_surface_update.byte_count = sizeof(readback);
	check(te4_renderer_legacy_surface_mirror_update_texture(mirror, &owner,
			&invalid_surface_update, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"2D Surface update cannot reinterpret a volume companion");
	check(te4_renderer_legacy_surface_mirror_readback_texture(mirror,
			&owner, TE4_RENDERER_PIXEL_RGBA8_UNORM, 8, readback,
			sizeof(readback), &error) == TE4_RENDERER_UNSUPPORTED,
		"2D legacy Surface readback remains explicitly separate from volume observation");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.upload_texture_count == 1 &&
		mock.upload_row_pitches[0] == 8 &&
		mock.upload_slice_pitches[0] == 16 &&
		mock.upload_depths[0] == 2 &&
		mock.upload_byte_counts[0] == 32 &&
		mock.upload_snapshots[0][0] == 10 &&
		mock.upload_snapshots[0][1] == 20 &&
		mock.upload_snapshots[0][2] == 30 &&
		mock.upload_snapshots[0][3] == 255 &&
		mock.upload_snapshots[0][16] == 60 &&
		mock.upload_snapshots[0][19] == 255,
		"backend receives a tight immutable RGBA8 volume with opaque alpha and preserved slices");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_remove(mirror, &owner,
			&error) == TE4_RENDERER_OK,
		"volume companion releases its owner after the upload is submitted");
	frame.sequence = 38;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 1,
		"volume Texture retires once after command completion");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_context_destroy(context);
}

static void run_legacy_surface_adopt_checks(void)
{
	static const char name[] = "surface-adopt-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_texture_desc desc;
	te4_renderer_texture_desc queried;
	te4_renderer_legacy_surface_view view;
	te4_renderer_sampler_key sampler;
	te4_renderer_handle adopted = te4_renderer_null_handle();
	te4_renderer_handle unsupported = te4_renderer_null_handle();
	te4_renderer_error error;
	int owner = 0;
	int unsupported_owner = 0;

	memset(&mock, 0, sizeof(mock));
	memset(&desc, 0, sizeof(desc));
	memset(&sampler, 0, sizeof(sampler));
	desc.dimension = TE4_RENDERER_TEXTURE_2D;
	desc.width = 4;
	desc.height = 2;
	desc.depth = 1;
	desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &desc,
			"adopted-map-result", &adopted, &error) == TE4_RENDERER_OK,
		"Surface adoption fixture creates one caller-owned compatible Texture");
	desc.usage = TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	check(te4_renderer_context_create_texture(context, &desc,
		"unsupported-adoption", &unsupported, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_adopt_texture(mirror,
			&unsupported_owner, unsupported, 3, 2, &sampler, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_context_get_texture_desc(context, unsupported,
			&queried, &error) == TE4_RENDERER_OK,
		"failed adoption leaves an unsupported Texture owned by its caller");
	check(te4_renderer_legacy_surface_mirror_adopt_texture(mirror, &owner,
		adopted, 3, 2, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &view) &&
		te4_renderer_handle_equal(view.view.texture, adopted) &&
		view.content_width == 3 && view.allocation_width == 4 &&
		view.view.uv_scale[0] == 0.75f &&
		mock.create_texture_count == 2 && mock.upload_texture_count == 0,
		"adoption transfers the existing handle without creating or uploading a duplicate Texture");
	check(te4_renderer_legacy_surface_mirror_adopt_texture(mirror, &owner,
		unsupported, 3, 2, &sampler, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"adoption rejects a second companion before taking its ownership");
	check(te4_renderer_legacy_surface_mirror_remove(mirror, &owner, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_get_texture_desc(context, adopted, &queried,
			&error) == TE4_RENDERER_INVALID_HANDLE &&
		te4_renderer_context_destroy_texture(context, unsupported, &error) ==
			TE4_RENDERER_OK,
		"mirror removal releases only the successfully adopted Texture");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 2,
		"adopted and caller-retained Textures each retire exactly once");
}

static void run_legacy_surface_readback_checks(void)
{
	static const char name[] = "surface-readback-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_sampler_key sampler;
	te4_renderer_error error;
	uint8_t source_pixels[8] = { 31, 32, 33, 255, 41, 42, 43, 255 };
	uint8_t destination[8];
	int owner = 0;
	int unknown_owner = 0;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&sampler, 0, sizeof(sampler));
	memset(destination, 0xa5, sizeof(destination));
	source.width = 2;
	source.height = 1;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(source_pixels);
	source.pixels = source_pixels;
	source.byte_count = sizeof(source_pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
			2, 1, &source, &sampler, &error) == TE4_RENDERER_OK,
		"Surface readback fixture creates one mirrored companion Texture");
	check(te4_renderer_legacy_surface_mirror_readback_texture(mirror,
		&unknown_owner, TE4_RENDERER_PIXEL_BGRA8_UNORM, 8, destination,
		sizeof(destination), &error) == TE4_RENDERER_UNSUPPORTED &&
		mock.begin_count == 0,
		"unmirrored legacy Texture explicitly selects unchanged fallback");
	check(te4_renderer_legacy_surface_mirror_readback_texture(mirror, &owner,
		TE4_RENDERER_PIXEL_BGRA8_UNORM, 7, destination,
		sizeof(destination), &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		mock.begin_count == 0,
		"Surface mirror rejects undersized readback row storage");
	check(te4_renderer_legacy_surface_mirror_readback_texture(mirror, &owner,
		TE4_RENDERER_PIXEL_BGRA8_UNORM, 8, destination,
		sizeof(destination), &error) == TE4_RENDERER_OK &&
		mock.begin_count == 1 && mock.end_count == 1 &&
		mock.command_order_count == 2 &&
		memcmp(mock.command_order, "UR", 2) == 0 &&
		destination[0] == 31 && destination[7] == 38,
		"Surface mirror readback observes its staged upload synchronously");
	check(te4_renderer_legacy_surface_mirror_remove(mirror, &owner, &error) ==
		TE4_RENDERER_OK,
		"Surface readback fixture releases its companion Texture");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"Surface readback companion retires exactly once");
}

static void run_legacy_texture_draw_bridge_checks(void)
{
	static const char name[] = "legacy-texture-draw-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_surface_view surface;
	te4_renderer_legacy_texture_quad_desc quad;
	te4_renderer_legacy_resolved_texture_quad_desc resolved_quad;
	te4_renderer_texture_binding binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_frame_desc frame = { 61, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint8_t pixels[4] = { 17, 34, 51, 255 };
	int owner = 0;
	int unknown_owner = 0;
	uint32_t vertex;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&sampler, 0, sizeof(sampler));
	memset(&quad, 0, sizeof(quad));
	memset(&resolved_quad, 0, sizeof(resolved_quad));
	memset(&binding, 0, sizeof(binding));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	source.width = 1;
	source.height = 1;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		mock.create_pipeline_count == 1 &&
		mock.last_pipeline_key.target.has_depth &&
		mock.last_pipeline_key.target.depth_format ==
			TE4_RENDERER_FORMAT_DEPTH24_UNORM &&
		!mock.last_pipeline_key.effective_depth_test,
		"bridge Pipeline keeps target depth signature while draw depth stays disabled");
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
		2, 2, &source, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &surface),
		"legacy Texture bridge fixture creates a mirrored POT allocation");
	binding.logical_unit = 0;
	binding.view = surface.view;
	binding.sampler = surface.sampler;
	check(te4_renderer_legacy_state_set_target(state,
		te4_renderer_null_handle(), 800, 600, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 10.0f, 20.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"bridge input resolves target, texture unit, and model state");
	quad.owner_identity = &owner;
	quad.quad.position[0][0] = 2.0f;
	quad.quad.position[0][1] = 3.0f;
	quad.quad.position[1][0] = 2.0f;
	quad.quad.position[1][1] = 7.0f;
	quad.quad.position[2][0] = 8.0f;
	quad.quad.position[2][1] = 7.0f;
	quad.quad.position[3][0] = 8.0f;
	quad.quad.position[3][1] = 3.0f;
	quad.quad.uv[1][1] = 0.5f;
	quad.quad.uv[2][0] = 0.5f;
	quad.quad.uv[2][1] = 0.5f;
	quad.quad.uv[3][0] = 0.5f;
	for (vertex = 0; vertex < 4; ++vertex) {
		quad.quad.color[vertex][0] = 0.25f;
		quad.quad.color[vertex][1] = 0.5f;
		quad.quad.color[vertex][2] = 0.75f;
		quad.quad.color[vertex][3] = 1.0f;
	}
	check(te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
		&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"legacy Texture draw outside a frame remains on the old path");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.upload_texture_count == 1 && mock.draw_count == 1 &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "UBDE", 4) == 0,
		"bridge prefix-submits pending upload before the migrated draw");
	check(mock.last_draw_state.target_extent.width == 800 &&
		mock.last_draw_state.target_extent.height == 600 &&
		mock.last_draw_state.viewport.width == 800 &&
		mock.last_draw_state.viewport.height == 600 &&
		fabsf(mock.last_draw_state.mvp.elements[0] - 0.005f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[5] +
			(2.0f / 300.0f)) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.95f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] -
			(1.0f - 40.0f / 300.0f)) < 0.00001f,
		"bridge separates pixel viewport from zoomed logical projection");
	check(mock.last_draw_binding_count == 1 &&
		mock.last_draw_binding.logical_unit == 0 &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.sampler.mag_filter ==
			TE4_RENDERER_FILTER_NEAREST,
		"raw Texture UVs stay in allocation space while sampler state is frozen");

	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
		0.0f, 0.0f, 0.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			410.0f, 10.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			-20.0f, 10.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 1 &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"empty or out-of-bounds scissor state falls back without queuing a command");
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom legacy Shader state remains on the legacy draw path");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1) ==
			TE4_RENDERER_OK,
		"unresolved secondary texture units prevent unsafe migration");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
		800, 600, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800, 600, 400.0f, 300.0f) ==
			TE4_RENDERER_OK,
		"legacy-only target state prevents accidental window submission");
	quad.owner_identity = &unknown_owner;
	check(te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
		&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 1,
		"non-mirrored Texture producers remain explicit fallback cases");
	quad.owner_identity = &owner;
	resolved_quad.binding = binding;
	resolved_quad.binding.view.uv_scale[0] = 1.0f;
	resolved_quad.binding.view.uv_scale[1] = -1.0f;
	resolved_quad.binding.view.uv_bias[0] = 0.0f;
	resolved_quad.binding.view.uv_bias[1] = 1.0f;
	resolved_quad.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	resolved_quad.quad = quad.quad;
	check(te4_renderer_legacy_state_bind_texture(state,
			&resolved_quad.binding) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
			bridge, &resolved_quad, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 1 && mock.create_pipeline_count == 2 &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "UBDE", 4) == 0,
		"resolved-quad preflight resolves its Pipeline without appending or flushing a draw");
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&resolved_quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.create_pipeline_count == 2 &&
		mock.last_pipeline_key.blend_mode == TE4_RENDERER_BLEND_REPLACE &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == -1.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 1.0f &&
		mock.command_order_count == 7 &&
		memcmp(mock.command_order, "UBDEBDE", 7) == 0,
		"resolved attachment draw preserves its TextureView and draw-local Replace blend");
	resolved_quad.binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	check(te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
			bridge, &resolved_quad, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&resolved_quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 2 && mock.create_pipeline_count == 2,
		"same-Texture resolved preflight and draw fall back without a command when its immutable sampler snapshot differs");
	check(te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 3 && mock.create_pipeline_count == 2 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u,
		"scissored quad submits with top-left pixel-space scissor scaled from logical coordinates");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			-1.2f, 2.3f, 5.4f, 3.5f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 4 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 5u &&
		mock.last_draw_state.scissor.width == 8u &&
		mock.last_draw_state.scissor.height == 7u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			395.2f, 298.4f, 20.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 5 &&
		mock.last_draw_state.scissor.x == 790u &&
		mock.last_draw_state.scissor.y == 597u &&
		mock.last_draw_state.scissor.width == 10u &&
		mock.last_draw_state.scissor.height == 3u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored quad rounds and clamps HiDPI coordinates matching gl_scissor");
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800, 600, 800.0f, 600.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_scissor_precise(state, TE4_RENDERER_TRUE,
			0.1, 0.0, 1.4, 4.0) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 6 &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 2u &&
		mock.last_draw_state.scissor.height == 4u &&
		te4_renderer_legacy_state_set_scissor_precise(state, TE4_RENDERER_TRUE,
			10.4999999, 0.0, 4.0, 4.0) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 7 &&
		mock.last_draw_state.scissor.x == 10u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 4u &&
		mock.last_draw_state.scissor.height == 4u,
		"precise scissor preserves double-precision endpoint rounding matching gl_scissor");
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800, 600, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 7 &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 400, 300, 800.0f, 600.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 7 &&
		te4_renderer_legacy_state_mark_target_legacy_only(state,
			800, 600, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_scissor_precise(state, TE4_RENDERER_TRUE,
			0.0, 0.0, 10.0, 10.0) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800, 600, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 7 &&
		te4_renderer_legacy_state_set_scissor_precise(state, TE4_RENDERER_TRUE,
			0.0, 0.0, 10.0, 10.0) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 8 &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissor falls back across target/extent/legacy-only transitions until re-set");
	{
		te4_renderer_texture_binding secondary_binding = binding;
		te4_renderer_legacy_state_snapshot post_snapshot;
		secondary_binding.logical_unit = 1u;
		check(te4_renderer_legacy_state_bind_texture(state,
				&secondary_binding) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
				&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == 8,
			"default bridge rejects default-shader quad when secondary unit is resolved");
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_TRUE);
		check(te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
				&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == 9 &&
			te4_renderer_legacy_state_snapshot_current(state,
				&post_snapshot) == TE4_RENDERER_OK &&
			post_snapshot.texture_units[1].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
			te4_renderer_legacy_state_mark_texture_unit_legacy_only(state,
				1u) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
				&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == 10 &&
			te4_renderer_legacy_state_snapshot_current(state,
				&post_snapshot) == TE4_RENDERER_OK &&
			post_snapshot.texture_units[1].status ==
				TE4_RENDERER_LEGACY_TEXTURE_UNIT_LEGACY_ONLY,
			"ignore_unused_default_texture_units submits default-shader draws without clearing unit 1");
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_FALSE);
		check(te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
				&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == 10 &&
			te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
				TE4_RENDERER_OK,
			"disabling ignore_unused_default_texture_units restores conservative rejection");
	}
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"completed frames reject late compatibility draws without mutation");

	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	frame.sequence = 62;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 3 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"submitted draw retains Texture and Pipeline through completion only");
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 3,
		"legacy Texture bridge teardown owns no context or mirrored Texture");
}

static void run_legacy_highlight_hex_fan_checks(void)
{
	static const char name[] = "legacy-highlight-hex-fan-mock";
	static const uint16_t expected_indices[18] = {
		0, 1, 2, 0, 2, 3, 0, 3, 4,
		0, 4, 5, 0, 5, 6, 0, 6, 7
	};
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_surface_view surface;
	te4_renderer_texture_binding binding;
	te4_renderer_texture_binding allocation_binding;
	te4_renderer_texture_binding wrong_binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_legacy_texture_fan_desc fan;
	te4_renderer_legacy_resolved_texture_fan_desc resolved_fan;
	te4_renderer_frame_desc frame = { 63, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint8_t pixels[4] = { 17, 34, 51, 255 };
	float positions[16] = {
		16.0f, 10.0f,
		12.0f, 0.0f,
		8.0f, 10.0f,
		12.0f, 20.0f,
		20.0f, 20.0f,
		24.0f, 10.0f,
		20.0f, 0.0f,
		12.0f, 0.0f
	};
	float colors[32] = {
		0.90f, 0.90f, 0.90f, 1.0f,
		0.90f, 0.90f, 0.90f, 1.0f,
		1.00f, 1.00f, 1.00f, 1.0f,
		1.00f, 1.00f, 1.00f, 1.0f,
		0.90f, 0.90f, 0.90f, 1.0f,
		0.80f, 0.80f, 0.80f, 1.0f,
		0.80f, 0.80f, 0.80f, 1.0f,
		0.90f, 0.90f, 0.90f, 1.0f
	};
	float uvs[16] = {
		0.0f, 0.0f,
		0.0f, 1.0f,
		1.0f, 1.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f
	};
	int owner = 0;
	int unknown_owner = 0;
	uint32_t vertex;
	size_t commands_before;
	int draws_before;
	int pipelines_before;
	te4_renderer_bool geometry_exact = TE4_RENDERER_TRUE;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&binding, 0, sizeof(binding));
	memset(&allocation_binding, 0, sizeof(allocation_binding));
	memset(&sampler, 0, sizeof(sampler));
	memset(&fan, 0, sizeof(fan));
	memset(&resolved_fan, 0, sizeof(resolved_fan));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	source.width = 1u;
	source.height = 1u;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
			2u, 2u, &source, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &surface) &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 0u, TE4_RENDERER_TEXTURE_2D, &allocation_binding),
		"highlight-hex fan fixture creates its window bridge and padded ordinary Texture");
	binding.logical_unit = 0u;
	binding.view = surface.view;
	binding.sampler = surface.sampler;
	check(surface.view.uv_scale[0] == 0.5f &&
		surface.view.uv_scale[1] == 0.5f &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 3.0f, 4.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"highlight-hex fan fixture records the exact owner content view and model state");
	fan.owner_identity = &owner;
	fan.positions = positions;
	fan.colors = colors;
	fan.uvs = uvs;
	fan.vertex_count = 8u;
	resolved_fan.binding = allocation_binding;
	resolved_fan.positions = positions;
	resolved_fan.colors = colors;
	resolved_fan.uvs = uvs;
	resolved_fan.vertex_count = 8u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"owner and resolved highlight fans remain native outside an active Renderer frame");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.upload_texture_count == 1 && mock.draw_count == 1 &&
		mock.command_order_count == 4u &&
		memcmp(mock.command_order, "UBDE", 4u) == 0,
		"highlight-hex fan prefix-submits one ordinary Texture and one indexed draw");
	for (vertex = 0; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] != positions[vertex * 2u] ||
			mock.last_draw_positions[vertex][1] != positions[vertex * 2u + 1u] ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 18u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u,
		"highlight-hex fan preserves all eight legacy vertices and expands to the exact six-triangle index order");
	check(mock.last_draw_binding_count == 1u &&
		mock.last_draw_binding.logical_unit == 0u &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.985f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] -
			(1.0f - 8.0f / 300.0f)) < 0.00001f,
		"highlight-hex fan uses allocation-space UVs while retaining the owner-exact content binding guard and model transform");
	check(te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK,
		"resolved fan fixture installs the exact allocation-space current binding");
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.command_order_count == 7u &&
		mock.create_pipeline_count == 1 &&
		memcmp(mock.command_order, "UBDEBDE", 7u) == 0 &&
		mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 18u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture),
		"resolved identity current binding reuses the exact indexed fan and ordinary Texture Pipeline");
	geometry_exact = TE4_RENDERER_TRUE;
	for (vertex = 0; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] != positions[vertex * 2u] ||
			mock.last_draw_positions[vertex][1] != positions[vertex * 2u + 1u] ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f,
		"resolved identity fan independently preserves every position, color, UV, and allocation-space view");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	wrong_binding = allocation_binding;
	wrong_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	resolved_fan.binding = wrong_binding;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"resolved fan rejects a descriptor that no longer equals the current sampler snapshot");
	resolved_fan.binding = allocation_binding;
	resolved_fan.binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"resolved fan rejects a non-identity current TextureView before command mutation");
	resolved_fan.binding = allocation_binding;
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested resolved current fan remains a complete native fallback");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored resolved current fan submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only resolved current fan Shader remains native");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary Texture state stays outside the resolved current fan profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only target keeps the resolved current fan native");
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite resolved current fan geometry falls back before submission");
	positions[0] = 16.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_fan(
			bridge, &resolved_fan, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale drawable extent keeps the resolved current fan native");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported resolved current fan profile preserves draw, command, and Pipeline cursors");
	check(te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK,
		"resolved fan checks restore the owner content binding for highlight negatives");

	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	wrong_binding = binding;
	wrong_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	check(te4_renderer_legacy_state_bind_texture(state, &wrong_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK,
		"highlight-hex fan rejects a same-Texture but different sampler snapshot");
	fan.owner_identity = &unknown_owner;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"highlight-hex fan rejects an unmirrored owner before state or geometry submission");
	fan.owner_identity = &owner;
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested highlight-hex remains a complete native fan fallback");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored highlight-hex submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only highlight Shader remains on the native fan path");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary highlight Texture state stays outside the first fan profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only highlight target remains native");
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite highlight geometry falls back before Pipeline or command mutation");
	positions[0] = 16.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_fan(bridge,
			&fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale highlight drawable extent falls back before indexed geometry is recorded");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported highlight fan profile preserves draw, command, and Pipeline cursors");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"highlight-hex fan fixture completes its Renderer frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_vertex_color_fan_checks(void)
{
	static const char name[] = "legacy-vertex-color-fan-mock";
	static const uint16_t expected_indices[18] = {
		0, 1, 2, 0, 2, 3, 0, 3, 4,
		0, 4, 5, 0, 5, 6, 0, 6, 7
	};
	static const uint16_t expected_max_indices[24] = {
		0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 5,
		0, 5, 6, 0, 6, 7, 0, 7, 8, 0, 8, 9
	};
	static const float quad_positions[8] = {
		60.0f, 70.0f, 60.0f, 94.0f, 92.0f, 94.0f, 92.0f, 70.0f
	};
	static const float quad_colors[16] = {
		0.25f, 0.50f, 0.75f, 0.625f,
		0.25f, 0.50f, 0.75f, 0.625f,
		0.25f, 0.50f, 0.75f, 0.625f,
		0.25f, 0.50f, 0.75f, 0.625f
	};
	static const float quad_uvs[8] = {
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f
	};
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_vertex_color_fan_desc fan;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_binding prior_binding;
	te4_renderer_handle prior_texture = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 64, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	float positions[20] = {
		30.0f, 30.0f,
		30.0f, 20.0f,
		10.0f, 20.0f,
		10.0f, 30.0f,
		10.0f, 40.0f,
		30.0f, 40.0f,
		50.0f, 40.0f,
		50.0f, 33.8268356f,
		50.0f, 20.0f,
		30.0f, 20.0f
	};
	float colors[40];
	float uvs[20] = {
		0.0f, 0.0f,
		0.0f, 1.0f,
		1.0f, 1.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f,
		1.0f, 0.0f
	};
	uint32_t vertex;
	size_t commands_before;
	int draws_before;
	int pipelines_before;
	int pipelines_after_representative;
	te4_renderer_bool geometry_exact = TE4_RENDERER_TRUE;

	memset(&mock, 0, sizeof(mock));
	memset(&fan, 0, sizeof(fan));
	memset(&texture_desc, 0, sizeof(texture_desc));
	memset(&prior_binding, 0, sizeof(prior_binding));
	for (vertex = 0u; vertex < 10u; ++vertex) {
		colors[vertex * 4u] = 0.25f;
		colors[vertex * 4u + 1u] = 0.50f;
		colors[vertex * 4u + 2u] = 0.75f;
		colors[vertex * 4u + 3u] = 0.625f;
	}
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 1u;
	texture_desc.height = 1u;
	texture_desc.depth = 1u;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"prior resolved fan Texture", &prior_texture, &error) ==
				TE4_RENDERER_OK,
		"vertex-color fan fixture creates its bridge and prior resolved Texture");
	prior_binding.logical_unit = 0u;
	prior_binding.view.texture = prior_texture;
	prior_binding.view.uv_scale[0] = 1.0f;
	prior_binding.view.uv_scale[1] = 1.0f;
	prior_binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	prior_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	prior_binding.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	prior_binding.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	prior_binding.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &prior_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 2.0f, 3.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"private white binding replaces the prior resolved unit-zero state before fan submission");
	fan.positions = positions;
	fan.colors = colors;
	fan.uvs = uvs;
	fan.vertex_count = 8u;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"vertex-color fan remains native outside an active Renderer frame");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 1 && mock.command_order_count == 3u &&
		memcmp(mock.command_order, "BDE", 3u) == 0,
		"private-white fan prefix-submits one zero-texture vertex-color draw");
	for (vertex = 0u; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] != positions[vertex * 2u] ||
			mock.last_draw_positions[vertex][1] != positions[vertex * 2u + 1u] ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 18u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u,
		"vertex-color fan preserves the legacy boundary snapshot and exact indexed topology");
	check(mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		mock.last_draw_binding_count == 0u &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.99f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] - 0.98f) < 0.00001f,
		"private-white fan uses the vertex-color Pipeline, no Texture binding, and the exact model projection");
	pipelines_after_representative = mock.create_pipeline_count;
	/* The production boundary generator can submit every drawn fan size from
	 * three through ten vertices. Freeze both endpoints in addition to the
	 * representative 112.5-degree shape above. */
	fan.vertex_count = 3u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.command_order_count == 6u &&
		mock.last_draw_vertex_count == 3u &&
		mock.last_draw_index_count == 3u &&
		memcmp(mock.last_draw_indices, expected_indices,
			3u * sizeof(expected_indices[0])) == 0 &&
		mock.last_draw_last_index == 2u &&
		mock.last_draw_binding_count == 0u,
		"minimum drawable vertex-color fan lowers to exactly one triangle");
	fan.vertex_count = 10u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"maximum production vertex-color fan submits successfully");
	check(mock.draw_count == 3 && mock.command_order_count == 9u &&
		memcmp(mock.command_order, "BDEBDEBDE", 9u) == 0,
		"minimum, representative, and maximum fan sizes preserve draw ordering");
	check(mock.last_draw_vertex_count == 10u &&
		mock.last_draw_index_count == 24u &&
		memcmp(mock.last_draw_indices, expected_max_indices,
			sizeof(expected_max_indices)) == 0 &&
		mock.last_draw_last_index == 9u &&
		mock.last_draw_binding_count == 0u,
		"maximum production vertex-color fan preserves all eight boundary triangles");
	check(mock.create_pipeline_count == pipelines_after_representative,
		"all production vertex-color fan sizes reuse one Pipeline");
	/* gl_draw_quad supplies the same compatibility entry with four ordered
	 * corners; freeze its exact GL_QUADS-to-triangles decomposition. */
	fan.positions = quad_positions;
	fan.colors = quad_colors;
	fan.uvs = quad_uvs;
	fan.vertex_count = 4u;
	geometry_exact = TE4_RENDERER_TRUE;
	check(te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"private-white drawQuad geometry submits through the vertex-color bridge");
	for (vertex = 0u; vertex < 4u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] != quad_positions[vertex * 2u] ||
			mock.last_draw_positions[vertex][1] != quad_positions[vertex * 2u + 1u] ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &quad_colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &quad_uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.draw_count == 4 &&
		mock.command_order_count == 12u &&
		memcmp(mock.command_order, "BDEBDEBDEBDE", 12u) == 0 &&
		mock.last_draw_vertex_count == 4u &&
		mock.last_draw_index_count == 6u &&
		memcmp(mock.last_draw_indices, expected_indices,
			6u * sizeof(expected_indices[0])) == 0 &&
		mock.last_draw_last_index == 3u &&
		mock.last_draw_binding_count == 0u &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.99f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] - 0.98f) < 0.00001f &&
		mock.create_pipeline_count == pipelines_after_representative,
		"drawQuad preserves four attributes, exact 0-1-2/0-2-3 indices, model projection, zero binding, and Pipeline reuse");
	fan.positions = positions;
	fan.colors = colors;
	fan.uvs = uvs;
	fan.vertex_count = 8u;

	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_state_clear_texture_unit(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"unbound unit zero cannot impersonate the private native white Texture");
	check(te4_renderer_legacy_state_bind_texture(state, &prior_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK,
		"a prior resolved or explicit Texture is not consumed by the private-white fan profile");
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested drawQuadPart remains a complete native fallback");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored drawQuadPart submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only drawQuadPart Shader remains native");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary Texture state stays outside the first drawQuadPart profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only drawQuadPart target remains native");
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite drawQuadPart geometry falls back before Pipeline or command mutation");
	positions[0] = 30.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
			bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale drawQuadPart drawable extent falls back before geometry is recorded");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported vertex-color fan profile preserves draw, command, and Pipeline cursors");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"vertex-color fan fixture completes its Renderer frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_vertex_color_quad_batch_checks(void)
{
	static const char name[] = "legacy-vertex-color-quad-batch-mock";
	static const uint16_t expected_indices[12] = {
		0, 1, 2, 0, 2, 3,
		4, 5, 6, 4, 6, 7
	};
	float positions[16] = {
		0.0f, 0.0f, 0.0f, 16.0f, 16.0f, 16.0f, 16.0f, 0.0f,
		20.0f, 2.0f, 20.0f, 18.0f, 36.0f, 18.0f, 36.0f, 2.0f
	};
	float colors[32] = {
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f
	};
	float uvs[16] = {
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f
	};
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_vertex_color_quad_batch_desc batch;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_binding resolved_binding;
	te4_renderer_handle resolved_texture = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 65, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint32_t vertex;
	size_t commands_before;
	int draws_before;
	int pipelines_before;
	te4_renderer_bool geometry_exact = TE4_RENDERER_TRUE;

	memset(&mock, 0, sizeof(mock));
	memset(&batch, 0, sizeof(batch));
	memset(&texture_desc, 0, sizeof(texture_desc));
	memset(&resolved_binding, 0, sizeof(resolved_binding));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 1u;
	texture_desc.height = 1u;
	texture_desc.depth = 1u;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"resolved VO negative Texture", &resolved_texture, &error) ==
				TE4_RENDERER_OK,
		"vertex-color quad batch fixture creates its compatibility bridge and negative Texture");
	resolved_binding.logical_unit = 0u;
	resolved_binding.view.texture = resolved_texture;
	resolved_binding.view.uv_scale[0] = 1.0f;
	resolved_binding.view.uv_scale[1] = 1.0f;
	resolved_binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	resolved_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	resolved_binding.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	resolved_binding.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	resolved_binding.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 2.0f, 3.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"quad batch fixture establishes the private-white default-window profile");
	batch.positions = positions;
	batch.colors = colors;
	batch.uvs = uvs;
	batch.vertex_count = 8u;
	batch.translation_x = 13.0f;
	batch.translation_y = 17.0f;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"vertex-color quad batch remains native outside an active Renderer frame");
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 1 && mock.command_order_count == 3u &&
		memcmp(mock.command_order, "BDE", 3u) == 0,
		"two private-white VO quads prefix-submit as one aggregate vertex-color draw");
	for (vertex = 0u; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] !=
				positions[vertex * 2u] + batch.translation_x ||
			mock.last_draw_positions[vertex][1] !=
				positions[vertex * 2u + 1u] + batch.translation_y ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 12u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u,
		"quad batch bakes translation and preserves both quads' exact attributes and independent indices");
	check(mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		mock.last_draw_binding_count == 0u &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.99f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] - 0.98f) < 0.00001f &&
		mock.create_pipeline_count == pipelines_before + 1,
		"quad batch uses one cached zero-binding Pipeline while preserving the adapter model projection");

	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	batch.vertex_count = 6u;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"an incomplete VO quad remains a native GL_QUADS fallback");
	batch.vertex_count = UINT16_MAX + 2u;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"a VO batch beyond the 16-bit portable index range remains native");
	batch.vertex_count = 8u;
	check(te4_renderer_legacy_state_clear_texture_unit(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &resolved_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK,
		"unbound and resolved unit zero cannot impersonate the private native white VO binding");
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only VO Shader remains native");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary Texture state remains outside the first VO profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only VO target remains native");
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested VO remains native");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored VO submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	positions[0] = NAN;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite VO geometry falls back before Pipeline or command mutation");
	positions[0] = 0.0f;
	batch.translation_x = NAN;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite VO translation remains native");
	positions[0] = FLT_MAX;
	batch.translation_x = FLT_MAX;
	check(
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"finite VO inputs whose translated position overflows remain native before Pipeline creation");
	positions[0] = 0.0f;
	batch.translation_x = 13.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale VO drawable extent falls back before geometry is recorded");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported VO quad-batch profile preserves draw, command, and Pipeline cursors");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"vertex-color quad batch fixture completes its Renderer frame");
	check(te4_renderer_context_destroy_texture(context, resolved_texture,
			&error) == TE4_RENDERER_OK,
		"vertex-color quad batch fixture releases its resolved negative Texture");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_custom_white_quad_batch_checks(void)
{
	static const char name[] = "legacy-custom-white-quad-batch-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex; uniform float intensity; "
		"uniform float fade; uniform float tick; "
		"void main() { vec2 pos = gl_TexCoord[0].xy; "
		"vec4 c = texture2D(tex, pos); float v = pos.x; "
		"v = min(clamp(v * 2.0, 0.0, 1.0), "
		"clamp((1.0 - v) * 2.0, 0.0, 1.0)); "
		"c.a *= v * v * intensity; if (intensity < 1.0) c.a *= v; "
		"c *= gl_Color; if (fade > 0.0) c.a *= fade; "
		"gl_FragColor = c; }";
	static const char plain_fragment_source[] =
		"void main() { gl_FragColor = gl_Color; }";
	static const char volume_fragment_source[] =
		"uniform sampler3D tex; void main() { "
		"gl_FragColor = texture3D(tex, vec3(gl_TexCoord[0].xy, 0.5)); }";
	static const uint16_t expected_indices[12] = {
		0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7
	};
	float positions[16] = {
		0.0f, 0.0f, 0.0f, 16.0f, 16.0f, 16.0f, 16.0f, 0.0f,
		20.0f, 2.0f, 20.0f, 18.0f, 36.0f, 18.0f, 36.0f, 2.0f
	};
	float colors[32] = {
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f
	};
	float uvs[16] = {
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f
	};
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_shader_companion *shader_companion = NULL;
	te4_renderer_legacy_fbo_companion *fbo_companion = NULL;
	te4_renderer_legacy_fbo_scope_resolver *fbo_scope = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_shader_program *shader = NULL;
	te4_renderer_legacy_shader_program *plain_shader = NULL;
	te4_renderer_legacy_shader_program *volume_shader = NULL;
	te4_renderer_legacy_shader_program_desc shader_desc;
	te4_renderer_legacy_shader_program_desc plain_shader_desc;
	te4_renderer_legacy_shader_program_desc volume_shader_desc;
	te4_renderer_shader_symbol_desc symbols[4];
	te4_renderer_shader_symbol_desc volume_symbol;
	te4_renderer_legacy_custom_white_quad_batch_desc batch;
	te4_renderer_legacy_texture_quad_batch_desc explicit_batch;
	te4_renderer_legacy_resolved_texture_quad_batch_desc current_batch;
	te4_renderer_legacy_surface_pixels texture_source;
	te4_renderer_legacy_surface_view texture_surface;
	te4_renderer_texture_binding owner_binding;
	te4_renderer_texture_binding allocation_binding;
	te4_renderer_texture_binding ambient_binding;
	te4_renderer_texture_binding wrong_binding;
	te4_renderer_sampler_key texture_sampler;
	te4_renderer_frame_desc frame = { 68u, TE4_RENDERER_FALSE };
	te4_renderer_color clear = { 0.0f, 0.0f, 0.0f, 0.0f };
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_legacy_fbo_scope_result fbo_result;
	te4_renderer_legacy_fbo_view fbo_view;
	te4_renderer_handle shader_handle = te4_renderer_null_handle();
	te4_renderer_handle white_shader_handle = te4_renderer_null_handle();
	te4_renderer_handle white_texture = te4_renderer_null_handle();
	te4_renderer_error error;
	uint32_t unit_zero = 0u;
	uint32_t unit_one = 1u;
	float intensity = 0.75f;
	float fade = 0.5f;
	float tick = 12.0f;
	uint8_t texture_pixels[4] = { 17u, 34u, 51u, 255u };
	uint32_t vertex;
	int fbo_owner = 0;
	int texture_owner = 0;
	int unknown_texture_owner = 0;
	int explicit_fbo_owner = 0;
	int current_fbo_owner = 0;
	size_t command_count_before;
	int draw_count_before;
	int pipeline_count_before;
	int texture_count_before;
	te4_renderer_bool geometry_exact = TE4_RENDERER_TRUE;
	te4_renderer_bool upload_is_white = TE4_RENDERER_TRUE;

	memset(&mock, 0, sizeof(mock));
	memset(&shader_desc, 0, sizeof(shader_desc));
	memset(&plain_shader_desc, 0, sizeof(plain_shader_desc));
	memset(&volume_shader_desc, 0, sizeof(volume_shader_desc));
	memset(symbols, 0, sizeof(symbols));
	memset(&volume_symbol, 0, sizeof(volume_symbol));
	memset(&batch, 0, sizeof(batch));
	memset(&explicit_batch, 0, sizeof(explicit_batch));
	memset(&current_batch, 0, sizeof(current_batch));
	memset(&texture_source, 0, sizeof(texture_source));
	memset(&texture_surface, 0, sizeof(texture_surface));
	memset(&owner_binding, 0, sizeof(owner_binding));
	memset(&allocation_binding, 0, sizeof(allocation_binding));
	memset(&ambient_binding, 0, sizeof(ambient_binding));
	memset(&wrong_binding, 0, sizeof(wrong_binding));
	memset(&texture_sampler, 0, sizeof(texture_sampler));
	memset(&fbo_view, 0, sizeof(fbo_view));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	symbols[0].name = "intensity";
	symbols[0].type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	symbols[0].array_length = 1u;
	symbols[0].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[1] = symbols[0];
	symbols[1].name = "fade";
	symbols[2] = symbols[0];
	symbols[2].name = "tick";
	symbols[3] = symbols[0];
	symbols[3].name = "tex";
	symbols[3].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	shader_desc.debug_label = "legacy-gesture-white-shader";
	shader_desc.fragment_source_name = "main_fbo/gestures.frag";
	shader_desc.fragment_source = fragment_source;
	shader_desc.fragment_source_size = strlen(fragment_source);
	shader_desc.symbols = symbols;
	shader_desc.symbol_count = 4u;
	plain_shader_desc.debug_label = "legacy-private-white-plain-shader";
	plain_shader_desc.fragment_source_name =
		"legacy-private-white-plain.frag";
	plain_shader_desc.fragment_source = plain_fragment_source;
	plain_shader_desc.fragment_source_size = strlen(plain_fragment_source);
	volume_symbol.name = "tex";
	volume_symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
	volume_symbol.array_length = 1u;
	volume_symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	volume_shader_desc.debug_label = "legacy-private-white-volume-shader";
	volume_shader_desc.fragment_source_name =
		"legacy-private-white-volume.frag";
	volume_shader_desc.fragment_source = volume_fragment_source;
	volume_shader_desc.fragment_source_size = strlen(volume_fragment_source);
	volume_shader_desc.symbols = &volume_symbol;
	volume_shader_desc.symbol_count = 1u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context, &shader_companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &fbo_companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_resolver_create(context, fbo_companion,
			&fbo_scope, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror, state,
			shader_companion, fbo_companion, &bridge, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&shader_desc, &shader) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&plain_shader_desc,
			&plain_shader) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&volume_shader_desc,
			&volume_shader) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "intensity",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &intensity, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "fade",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &fade, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tick",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0u, 1u, &tick, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit_zero, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(volume_shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_3D, 0u, 1u, &unit_zero, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_target(state, te4_renderer_null_handle(),
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 2.0f, 3.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"custom-white VO fixture creates the gesture-like Shader and compatibility owners");
	white_shader_handle = shader_handle;
	batch.positions = positions;
	batch.colors = colors;
	batch.uvs = uvs;
	batch.vertex_count = 8u;
	batch.translation_x = 13.0f;
	batch.translation_y = 17.0f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.create_texture_count == 0 && mock.upload_texture_count == 0,
		"custom-white VO stays native outside a Renderer frame before its companion Texture is prepared");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.command_order_count == 0u && mock.draw_count == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"an active custom-white draw without prepared portable white state falls back without commands");
	frame.sequence = 69u;
	{
		te4_renderer_handle failed_white_texture;
		te4_renderer_texture_desc queried_desc;

		check(te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				NULL, &error) == TE4_RENDERER_INVALID_ARGUMENT,
			"private-white preparation rejects a NULL bridge");
		mock.create_texture_status = TE4_RENDERER_BACKEND_FAILURE;
		check(te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				bridge, &error) == TE4_RENDERER_BACKEND_FAILURE &&
			strcmp(error.message, "mock texture creation failure") == 0 &&
			mock.create_texture_count == 1 &&
			mock.upload_texture_count == 0 &&
			mock.destroy_resource_count == 0,
			"private-white preparation propagates texture creation failure without uploading or leaking");
		failed_white_texture = mock.last_texture;
		check(te4_renderer_context_get_texture_desc(context,
				failed_white_texture, &queried_desc, &error) ==
				TE4_RENDERER_INVALID_HANDLE,
			"failed private-white texture creation leaves no live texture slot");
		mock.create_texture_status = TE4_RENDERER_OK;
		check(te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				bridge, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
				bridge, &error) == TE4_RENDERER_OK &&
			mock.create_texture_count == 2 &&
			mock.upload_texture_count == 0 &&
			te4_renderer_handle_slot(mock.last_texture) ==
				te4_renderer_handle_slot(failed_white_texture) &&
			te4_renderer_handle_generation(mock.last_texture) ==
				te4_renderer_handle_generation(failed_white_texture) + 1u &&
			mock.last_texture_desc.dimension == TE4_RENDERER_TEXTURE_2D &&
			mock.last_texture_desc.width == 4u &&
			mock.last_texture_desc.height == 4u &&
			mock.last_texture_desc.depth == 1u &&
			mock.last_texture_desc.format == TE4_RENDERER_FORMAT_RGBA8_UNORM &&
			(mock.last_texture_desc.usage &
				TE4_RENDERER_TEXTURE_USAGE_SAMPLED) != 0 &&
			(mock.last_texture_desc.usage &
				TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST) != 0,
			"private-white preparation recovers cleanly after failure and stays idempotent");
	}
	white_texture = mock.last_texture;

	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK,
		"custom-white VO fixture starts its Renderer frame");
	pipeline_count_before = mock.create_pipeline_count;
	texture_count_before = mock.create_texture_count;
	command_count_before = mock.command_order_count;
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit_one, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit_zero, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK,
		"custom-white VO rejects a Shader sampler outside logical unit zero");
	check(te4_renderer_legacy_shader_companion_select(shader_companion,
			volume_shader, &shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_handle_equal(shader_handle, white_shader_handle) &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK,
		"custom-white VO rejects sampler3D before Pipeline or draw mutation");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state, 800u, 600u,
			400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state, te4_renderer_null_handle(),
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK,
		"custom-white VO rejects a legacy-only target while retaining resolved candidate support");
	check(te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_TRUE) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state, TE4_RENDERER_FALSE) ==
			TE4_RENDERER_OK,
		"custom-white VO rejects depth-tested state");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 0.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"custom-white VO rejects empty scissored state before materialization");
	check(te4_renderer_legacy_state_set_blend_mode(state,
			TE4_RENDERER_BLEND_ADDITIVE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_blend_mode(state,
			TE4_RENDERER_BLEND_NORMAL) == TE4_RENDERER_OK,
		"custom-white VO rejects non-Normal ambient blend");
	check(te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			white_shader_handle) == TE4_RENDERER_OK,
		"default and legacy-only Shader state cannot enter the custom-white path");
	check(te4_renderer_legacy_state_clear_texture_unit(state, 0u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK,
		"custom-white VO requires the producer's explicit private native bind observation");
	batch.vertex_count = 6u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"an incomplete custom-white quad remains native");
	batch.vertex_count = UINT16_MAX + 2u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"an oversized custom-white batch remains native outside the portable index limit");
	batch.vertex_count = 8u;
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite custom-white attributes fall back atomically");
	positions[0] = 0.0f;
	batch.translation_x = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite custom-white translation falls back atomically");
	batch.translation_x = 13.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"custom-white VO rejects a stale drawable extent");
	check(mock.create_texture_count == texture_count_before &&
		mock.upload_texture_count == 0 &&
		mock.create_pipeline_count == pipeline_count_before &&
		mock.command_order_count == command_count_before &&
		mock.draw_count == 0,
		"every pre-materialization custom-white profile miss preserves resource, Pipeline, command, and draw cursors");

	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.create_texture_count == texture_count_before &&
		mock.upload_texture_count == 1 && mock.draw_count == 1 &&
		mock.create_pipeline_count == pipeline_count_before + 1 &&
		mock.command_order_count == command_count_before + 4u &&
		memcmp(&mock.command_order[command_count_before], "UBDE", 4u) == 0,
		"first gesture-like VO executes its prepared white Upload then submits one aggregate custom Draw");
	for (vertex = 0u; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] !=
				positions[vertex * 2u] + batch.translation_x ||
			mock.last_draw_positions[vertex][1] !=
				positions[vertex * 2u + 1u] + batch.translation_y ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	for (vertex = 0u; vertex < mock.upload_snapshot_sizes[0]; ++vertex) {
		if (mock.upload_snapshots[0][vertex] != 0xffu)
			upload_is_white = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 12u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u,
		"custom-white VO preserves translated attributes and exact independent quad indices");
	check(mock.last_texture_desc.dimension == TE4_RENDERER_TEXTURE_2D &&
		mock.last_texture_desc.width == 4u &&
		mock.last_texture_desc.height == 4u &&
		mock.last_texture_desc.depth == 1u &&
		mock.last_texture_desc.format == TE4_RENDERER_FORMAT_RGBA8_UNORM &&
		(mock.last_texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) != 0 &&
		(mock.last_texture_desc.usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST) != 0 &&
		mock.upload_byte_counts[0] == 64u &&
		mock.upload_row_pitches[0] == 16u &&
		mock.upload_slice_pitches[0] == 64u &&
		mock.upload_widths[0] == 4u && mock.upload_heights[0] == 4u &&
		mock.upload_snapshot_sizes[0] == 64u && upload_is_white,
		"custom-white companion is an immutable 4x4 opaque RGBA8 upload");
	check(mock.last_draw_binding_count == 1u &&
		mock.last_draw_binding.logical_unit == 0u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			white_texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_binding.sampler.min_filter == TE4_RENDERER_FILTER_LINEAR &&
		mock.last_draw_binding.sampler.mag_filter == TE4_RENDERER_FILTER_LINEAR &&
		mock.last_draw_binding.sampler.address_u == TE4_RENDERER_ADDRESS_REPEAT &&
		mock.last_draw_binding.sampler.address_v == TE4_RENDERER_ADDRESS_REPEAT &&
		mock.last_draw_binding.sampler.address_w == TE4_RENDERER_ADDRESS_REPEAT,
		"custom-white Draw carries one identity unit-zero binding with the native white sampler contract");
	check(mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_NONE &&
		te4_renderer_handle_equal(mock.last_pipeline_key.shader_program,
			shader_handle) &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(
				te4_renderer_legacy_shader_program_artifact(shader)) &&
		mock.last_draw_shader_first_float == intensity &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.99f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] - 0.98f) < 0.00001f,
		"custom-white Draw uses the exact immutable Shader payload and adapter model projection");
	check(te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.create_texture_count == texture_count_before &&
		mock.upload_texture_count == 1 && mock.draw_count == 2 &&
		mock.create_pipeline_count == pipeline_count_before + 1 &&
		mock.command_order_count == command_count_before + 7u &&
		memcmp(&mock.command_order[command_count_before], "UBDEBDE", 7u) == 0,
		"later custom-white VO batches reuse the same Texture and custom Pipeline");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 3 &&
		mock.create_pipeline_count == pipeline_count_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored custom-white VO submits with scaled top-left scissor");

	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_shader_companion_select(shader_companion,
			plain_shader, &shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draw_count_before + 1 &&
		mock.create_pipeline_count == pipeline_count_before + 1 &&
		mock.command_order_count == command_count_before + 3u &&
		memcmp(&mock.command_order[command_count_before], "BDE", 3u) == 0 &&
		mock.last_draw_binding_count == 0u &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(
				te4_renderer_legacy_shader_program_artifact(plain_shader)),
		"a custom-white producer whose Shader declares no sampler submits the exact zero-binding payload");
	{
		const uint16_t fan_indices[] = { 0,1,2, 0,2,3, 0,3,4 };
		te4_renderer_legacy_vertex_color_fan_desc fan = { positions, colors, uvs, 5u };
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_TRUE);
		check(te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
				bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.last_draw_binding_count == 0u && mock.last_draw_index_count == 9u &&
			!memcmp(mock.last_draw_indices, fan_indices, sizeof(fan_indices)) &&
			!memcmp(mock.last_draw_uv[4], uvs + 8, 2 * sizeof(float)) &&
			!memcmp(mock.last_draw_colors[4], colors + 16, 4 * sizeof(float)),
			"portable custom-white fan keeps the center, UVs and colors without samplers");
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_FALSE);
	}
	check(te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_handle_equal(shader_handle, white_shader_handle) &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK,
		"custom-white fixture restores its gesture-like Shader before candidate-FBO coverage");

	texture_source.width = 1u;
	texture_source.height = 1u;
	texture_source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	texture_source.row_pitch = sizeof(texture_pixels);
	texture_source.pixels = texture_pixels;
	texture_source.byte_count = sizeof(texture_pixels);
	texture_sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	texture_sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	texture_sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	texture_sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	texture_sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_legacy_surface_mirror_create_texture(mirror,
			&texture_owner, 2u, 2u, &texture_source, &texture_sampler,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &texture_owner,
			&texture_surface) &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&texture_owner, 0u, TE4_RENDERER_TEXTURE_2D,
			&allocation_binding) &&
		texture_surface.view.uv_scale[0] == 0.5f &&
		texture_surface.view.uv_scale[1] == 0.5f,
		"custom-Texture VO fixture creates a padded ordinary mirrored Texture");
	owner_binding.logical_unit = 0u;
	owner_binding.view = texture_surface.view;
	owner_binding.sampler = texture_surface.sampler;
	explicit_batch.owner_identity = &texture_owner;
	explicit_batch.positions = positions;
	explicit_batch.colors = colors;
	explicit_batch.uvs = uvs;
	explicit_batch.vertex_count = 8u;
	explicit_batch.translation_x = 13.0f;
	explicit_batch.translation_y = 17.0f;
	current_batch.binding = allocation_binding;
	current_batch.positions = positions;
	current_batch.colors = colors;
	current_batch.uvs = uvs;
	current_batch.vertex_count = 8u;
	current_batch.translation_x = 13.0f;
	current_batch.translation_y = 17.0f;
	ambient_binding = allocation_binding;
	ambient_binding.logical_unit = 1u;
	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draw_count_before + 1 &&
		mock.create_pipeline_count == pipeline_count_before &&
		mock.command_order_count == command_count_before + 4u &&
		memcmp(&mock.command_order[command_count_before], "UBDE", 4u) == 0 &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_binding.sampler.mag_filter ==
			TE4_RENDERER_FILTER_NEAREST &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(
				te4_renderer_legacy_shader_program_artifact(shader)),
		"explicit custom-Texture VO flushes its upload and samples the full native allocation through the active Shader");
	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	check(te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draw_count_before + 1 &&
		mock.command_order_count == command_count_before + 3u &&
		memcmp(&mock.command_order[command_count_before], "BDE", 3u) == 0 &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f,
		"exact keep-current custom-Texture VO reuses the same allocation binding and custom Pipeline");

	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	explicit_batch.owner_identity = &unknown_texture_owner;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"unmirrored explicit custom-Texture VO falls back atomically");
	explicit_batch.owner_identity = &texture_owner;
	wrong_binding = owner_binding;
	wrong_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	check(te4_renderer_legacy_state_bind_texture(state, &wrong_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"explicit custom-Texture VO rejects a mismatched owner sampler snapshot");
	current_batch.binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_state_bind_texture(state, &current_batch.binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"keep-current custom-Texture VO rejects a nonidentity binding");
	current_batch.binding = allocation_binding;
	check(mock.command_order_count == command_count_before &&
		mock.draw_count == draw_count_before &&
		mock.create_pipeline_count == pipeline_count_before,
		"owner, sampler, and primary-view custom-Texture misses preserve every cursor");

	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit_one, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &ambient_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK,
		"custom-Texture VO fixture prepares one resolved ambient unit");
	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.command_order_count == command_count_before &&
		mock.draw_count == draw_count_before &&
		mock.create_pipeline_count == pipeline_count_before,
		"custom-Texture VO rejects ambient snapshot reuse without producer-side native provenance");
	explicit_batch.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	current_batch.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	check(te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.last_draw_binding_count == 1u &&
		mock.last_draw_binding.logical_unit == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			ambient_binding.view.texture) &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.last_draw_binding_count == 1u &&
		mock.last_draw_binding.logical_unit == 1u,
		"explicit and keep-current custom-Texture VO resolve payload-used identity ambient units from the same snapshot");

	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"custom-Texture VO rejects a payload-used legacy-only ambient unit");
	wrong_binding = ambient_binding;
	wrong_binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_state_bind_texture(state, &wrong_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"custom-Texture VO rejects a payload-used nonidentity ambient view");
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0u, 1u, &unit_zero, 1u) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, shader,
			&shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_handle_equal(shader_handle, white_shader_handle) &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		mock.command_order_count == command_count_before &&
		mock.draw_count == draw_count_before &&
		mock.create_pipeline_count == pipeline_count_before,
		"all unsupported ambient custom-Texture variants preserve command, draw, and Pipeline cursors");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0u) ==
			TE4_RENDERER_OK,
		"custom-white candidate fixture restores its private native unit-zero observation");

	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	pipeline_count_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_fbo_companion_add(fbo_companion, &fbo_owner,
			64u, 32u, 1u, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_begin(fbo_scope, &fbo_owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_current_view(fbo_scope, &fbo_view) &&
		te4_renderer_legacy_state_set_target(state, fbo_view.target, 64u, 32u,
			64.0f, 32.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(fbo_scope, 1u) ==
			TE4_RENDERER_OK,
		"custom-white VO submits to an accepted resolved candidate target and reserves its native twin");
	te4_renderer_legacy_fbo_scope_note_native_draw(fbo_scope);
	check(te4_renderer_legacy_fbo_scope_end(fbo_scope, &fbo_owner, NULL,
			&fbo_result, &error) == TE4_RENDERER_OK &&
		fbo_result.authoritative && fbo_result.mirrored_draw_count == 1u &&
		fbo_result.native_draw_count == 1u &&
		fbo_result.unsupported_event_count == 0u &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &fbo_owner,
			&fbo_view) && fbo_view.authoritative &&
		mock.draw_count == draw_count_before + 1 &&
		mock.create_pipeline_count == pipeline_count_before + 1 &&
		te4_renderer_handle_equal(mock.last_draw_target, fbo_view.target) &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			white_texture) &&
		mock.command_order_count == command_count_before + 3u &&
		memcmp(&mock.command_order[command_count_before], "BDE", 3u) == 0,
		"one Renderer custom-white draw plus one native twin commits whole-scope candidate authority");

	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK,
		"explicit custom-Texture candidate fixture restores window ownership and its exact content binding");
	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	check(te4_renderer_legacy_fbo_companion_add(fbo_companion,
			&explicit_fbo_owner, 64u, 32u, 1u, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_begin(fbo_scope, &explicit_fbo_owner,
			&clear, &disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_current_view(fbo_scope, &fbo_view) &&
		te4_renderer_legacy_state_set_target(state, fbo_view.target, 64u, 32u,
			64.0f, 32.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &explicit_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(fbo_scope, 1u) ==
			TE4_RENDERER_OK,
		"explicit custom-Texture VO submits one complete resolved candidate draw");
	te4_renderer_legacy_fbo_scope_note_native_draw(fbo_scope);
	check(te4_renderer_legacy_fbo_scope_end(fbo_scope, &explicit_fbo_owner,
			NULL, &fbo_result, &error) == TE4_RENDERER_OK &&
		fbo_result.authoritative && fbo_result.mirrored_draw_count == 1u &&
		fbo_result.native_draw_count == 1u &&
		fbo_result.unsupported_event_count == 0u &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
			&explicit_fbo_owner, &fbo_view) && fbo_view.authoritative &&
		mock.draw_count == draw_count_before + 1 &&
		mock.command_order_count == command_count_before + 3u &&
		memcmp(&mock.command_order[command_count_before], "BDE", 3u) == 0 &&
		te4_renderer_handle_equal(mock.last_draw_target, fbo_view.target) &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture),
		"explicit custom-Texture candidate pairs its native twin and commits whole-scope authority");

	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK,
		"keep-current custom-Texture candidate fixture restores its exact identity binding");
	command_count_before = mock.command_order_count;
	draw_count_before = mock.draw_count;
	check(te4_renderer_legacy_fbo_companion_add(fbo_companion,
			&current_fbo_owner, 64u, 32u, 1u, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_begin(fbo_scope, &current_fbo_owner,
			&clear, &disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_fbo_scope_current_view(fbo_scope, &fbo_view) &&
		te4_renderer_legacy_state_set_target(state, fbo_view.target, 64u, 32u,
			64.0f, 32.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &current_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(fbo_scope, 1u) ==
			TE4_RENDERER_OK,
		"exact keep-current custom-Texture VO submits one complete resolved candidate draw");
	te4_renderer_legacy_fbo_scope_note_native_draw(fbo_scope);
	check(te4_renderer_legacy_fbo_scope_end(fbo_scope, &current_fbo_owner, NULL,
			&fbo_result, &error) == TE4_RENDERER_OK &&
		fbo_result.authoritative && fbo_result.mirrored_draw_count == 1u &&
		fbo_result.native_draw_count == 1u &&
		fbo_result.unsupported_event_count == 0u &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion,
			&current_fbo_owner, &fbo_view) && fbo_view.authoritative &&
		mock.draw_count == draw_count_before + 1 &&
		mock.command_order_count == command_count_before + 3u &&
		memcmp(&mock.command_order[command_count_before], "BDE", 3u) == 0 &&
		te4_renderer_handle_equal(mock.last_draw_target, fbo_view.target) &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture),
		"keep-current custom-Texture candidate pairs its native twin and commits whole-scope authority");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"custom-white VO fixture completes its Renderer frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_fbo_scope_resolver_destroy(fbo_scope);
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	te4_renderer_legacy_shader_companion_destroy(shader_companion);
	te4_renderer_legacy_shader_program_release(shader);
	te4_renderer_legacy_shader_program_release(plain_shader);
	te4_renderer_legacy_shader_program_release(volume_shader);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_texture_quad_batch_checks(void)
{
	static const char name[] = "legacy-texture-quad-batch-mock";
	static const uint16_t expected_indices[12] = {
		0, 1, 2, 0, 2, 3,
		4, 5, 6, 4, 6, 7
	};
	float positions[16] = {
		0.0f, 0.0f, 0.0f, 16.0f, 16.0f, 16.0f, 16.0f, 0.0f,
		20.0f, 2.0f, 20.0f, 18.0f, 36.0f, 18.0f, 36.0f, 2.0f
	};
	float colors[32] = {
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		1.0f, 0.0f, 0.0f, 1.0f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f,
		0.0f, 1.0f, 0.0f, 0.5f
	};
	float uvs[16] = {
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f,
		0.0f, 0.0f, 0.0f, 1.0f, 1.0f, 1.0f, 1.0f, 0.0f
	};
	uint8_t pixels[4] = { 17u, 34u, 51u, 255u };
	int owner = 0;
	int unknown_owner = 0;
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_surface_view surface;
	te4_renderer_texture_binding owner_binding;
	te4_renderer_texture_binding allocation_binding;
	te4_renderer_texture_binding wrong_binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_legacy_texture_quad_batch_desc batch;
	te4_renderer_legacy_resolved_texture_quad_batch_desc resolved_batch;
	te4_renderer_frame_desc frame = { 66, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint32_t vertex;
	size_t commands_before;
	int draws_before;
	int pipelines_before;
	te4_renderer_bool geometry_exact = TE4_RENDERER_TRUE;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&surface, 0, sizeof(surface));
	memset(&owner_binding, 0, sizeof(owner_binding));
	memset(&allocation_binding, 0, sizeof(allocation_binding));
	memset(&sampler, 0, sizeof(sampler));
	memset(&batch, 0, sizeof(batch));
	memset(&resolved_batch, 0, sizeof(resolved_batch));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	source.width = 1u;
	source.height = 1u;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
			2u, 2u, &source, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &surface) &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 0u, TE4_RENDERER_TEXTURE_2D, &allocation_binding),
		"textured VO fixture creates its bridge and padded mirrored Texture");
	owner_binding.logical_unit = 0u;
	owner_binding.view = surface.view;
	owner_binding.sampler = surface.sampler;
	check(surface.view.uv_scale[0] == 0.5f &&
		surface.view.uv_scale[1] == 0.5f &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 2.0f, 3.0f, 0.0f) ==
			TE4_RENDERER_OK,
		"textured VO fixture records the exact owner content view and model state");
	batch.owner_identity = &owner;
	batch.positions = positions;
	batch.colors = colors;
	batch.uvs = uvs;
	batch.vertex_count = 8u;
	batch.translation_x = 13.0f;
	batch.translation_y = 17.0f;
	resolved_batch.binding = allocation_binding;
	resolved_batch.positions = positions;
	resolved_batch.colors = colors;
	resolved_batch.uvs = uvs;
	resolved_batch.vertex_count = 8u;
	resolved_batch.translation_x = 13.0f;
	resolved_batch.translation_y = 17.0f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"explicit and keep-current VO batches remain native outside an active frame");
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.upload_texture_count == 1 && mock.draw_count == 1 &&
		mock.command_order_count == 4u &&
		memcmp(mock.command_order, "UBDE", 4u) == 0,
		"two explicit-Texture VO quads prefix-submit one upload and one aggregate draw");
	for (vertex = 0u; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] !=
				positions[vertex * 2u] + batch.translation_x ||
			mock.last_draw_positions[vertex][1] !=
				positions[vertex * 2u + 1u] + batch.translation_y ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 12u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u,
		"textured VO batch bakes translation and preserves exact quad attributes and indices");
	check(mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D &&
		mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			surface.view.texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_binding.sampler.mag_filter ==
			TE4_RENDERER_FILTER_NEAREST &&
		fabsf(mock.last_draw_state.mvp.elements[12] + 0.99f) < 0.00001f &&
		fabsf(mock.last_draw_state.mvp.elements[13] - 0.98f) < 0.00001f &&
		mock.create_pipeline_count == pipelines_before,
		"textured VO batch lowers the owner content view to one allocation-space binding and reuses the textured Pipeline");

	geometry_exact = TE4_RENDERER_TRUE;
	check(te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.command_order_count == 7u &&
		memcmp(mock.command_order, "UBDEBDE", 7u) == 0,
		"keep-current VO batch submits one aggregate Draw from its exact resolved binding");
	for (vertex = 0u; vertex < 8u; ++vertex) {
		if (mock.last_draw_positions[vertex][0] !=
				positions[vertex * 2u] + resolved_batch.translation_x ||
			mock.last_draw_positions[vertex][1] !=
				positions[vertex * 2u + 1u] + resolved_batch.translation_y ||
			mock.last_draw_positions[vertex][2] != 0.0f ||
			memcmp(mock.last_draw_colors[vertex], &colors[vertex * 4u],
				4u * sizeof(float)) != 0 ||
			memcmp(mock.last_draw_uv[vertex], &uvs[vertex * 2u],
				2u * sizeof(float)) != 0)
			geometry_exact = TE4_RENDERER_FALSE;
	}
	check(geometry_exact && mock.last_draw_vertex_count == 8u &&
		mock.last_draw_index_count == 12u &&
		memcmp(mock.last_draw_indices, expected_indices,
			sizeof(expected_indices)) == 0 &&
		mock.last_draw_last_index == 7u && mock.last_draw_binding_count == 1u &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			allocation_binding.view.texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_binding.sampler.min_filter ==
			allocation_binding.sampler.min_filter &&
		mock.last_draw_binding.sampler.mag_filter ==
			allocation_binding.sampler.mag_filter &&
		mock.create_pipeline_count == pipelines_before,
		"keep-current VO batch preserves exact geometry, binding, indices, and Pipeline reuse");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	wrong_binding = allocation_binding;
	wrong_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	check(te4_renderer_legacy_state_bind_texture(state, &wrong_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &allocation_binding) ==
			TE4_RENDERER_OK,
		"keep-current VO rejects an adapter binding that differs from the proven snapshot");
	resolved_batch.binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"keep-current VO rejects a non-identity current view");
	resolved_batch.binding = allocation_binding;
	resolved_batch.vertex_count = 6u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"incomplete keep-current VO geometry remains native");
	resolved_batch.vertex_count = UINT16_MAX + 2u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"over-limit keep-current VO geometry remains native");
	resolved_batch.vertex_count = 8u;
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only keep-current VO Shader remains native");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary Texture state remains outside keep-current VO profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only keep-current VO target remains native");
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested keep-current VO remains native");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored keep-current VO submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite keep-current VO geometry remains native");
	positions[0] = 0.0f;
	resolved_batch.translation_x = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite keep-current VO translation remains native");
	resolved_batch.translation_x = 13.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &resolved_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale keep-current VO drawable extent remains native");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported keep-current VO profile preserves draw, command, and Pipeline cursors");
	check(te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK,
		"textured VO fixture restores its explicit owner binding");

	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	batch.owner_identity = &unknown_owner;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"unmirrored VO Texture owner falls back before submission");
	batch.owner_identity = &owner;
	wrong_binding = owner_binding;
	wrong_binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	check(te4_renderer_legacy_state_bind_texture(state, &wrong_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &owner_binding) ==
			TE4_RENDERER_OK,
		"same Texture with a different sampler cannot impersonate the explicit VO owner");
	batch.vertex_count = 6u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"incomplete explicit-Texture VO quad remains native");
	batch.vertex_count = UINT16_MAX + 2u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"over-limit explicit-Texture VO batch remains native");
	batch.vertex_count = 8u;
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only explicit-Texture VO Shader remains native");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary Texture state remains outside explicit VO profile");
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"candidate or legacy-only explicit VO target remains native");
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK,
		"depth-tested explicit VO remains native");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored explicit VO submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	positions[0] = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite explicit VO geometry remains native");
	positions[0] = 0.0f;
	batch.translation_x = NAN;
	check(te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"non-finite explicit VO translation remains native");
	batch.translation_x = 13.0f;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_texture_quad_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale explicit VO drawable extent remains native");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported explicit-Texture VO profile preserves draw, command, and Pipeline cursors");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"textured VO fixture completes its Renderer frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_sphere_target_fallback_check(
	te4_renderer_bool has_depth,
	uint32_t sample_count,
	const char *message)
{
	static const char name[] = "legacy-sphere-target-fallback-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_sphere_mesh mesh;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_binding binding;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 612, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	int pipelines_before;

	memset(&mock, 0, sizeof(mock));
	memset(&mesh, 0, sizeof(mesh));
	memset(&texture_desc, 0, sizeof(texture_desc));
	memset(&binding, 0, sizeof(binding));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = has_depth;
	mock.target_signature.depth_format = has_depth ?
		TE4_RENDERER_FORMAT_DEPTH24_UNORM :
		TE4_RENDERER_FORMAT_UNDEFINED;
	mock.target_signature.sample_count = sample_count;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 1u;
	texture_desc.height = 1u;
	texture_desc.depth = 1u;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"legacy-sphere-target-negative", &texture, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_sphere_mesh_build(1.0f, 4u, 2u, &mesh,
			&error) == TE4_RENDERER_OK,
		"legacy sphere target fallback fixture creates backend-neutral resources");
	binding.logical_unit = 0u;
	binding.view.texture = texture;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	binding.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	binding.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	binding.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"legacy sphere target fallback fixture enters a valid draw state");
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0 && mock.command_order_count == 0u &&
		mock.create_pipeline_count == pipelines_before,
		message);
	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"legacy sphere target fallback fixture completes its empty frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
			TE4_RENDERER_OK,
		"legacy sphere target fallback fixture releases its Texture");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_sphere_mesh_checks(void)
{
	static const char name[] = "legacy-sphere-mesh-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_sphere_mesh mesh;
	te4_renderer_texture_binding binding;
	te4_renderer_texture_binding nonidentity_binding;
	te4_renderer_texture_binding volume_binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_texture_desc volume_desc;
	te4_renderer_handle volume = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 611, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint8_t pixels[4] = { 17, 34, 51, 255 };
	int owner = 0;
	uint32_t vertex;
	size_t commands_before;
	int draws_before;
	int pipelines_before;
	te4_renderer_bool normals_are_unit = TE4_RENDERER_TRUE;

	memset(&mesh, 0xa5, sizeof(mesh));
	check(te4_renderer_legacy_sphere_mesh_build(2.0f, 4u, 2u, &mesh,
			&error) == TE4_RENDERER_OK && mesh.vertex_count == 48u &&
		mesh.positions && mesh.normals && mesh.uvs,
		"legacy sphere builder expands every textured GLU quad-strip cell into two triangles");
	for (vertex = 0; vertex < mesh.vertex_count; ++vertex) {
		float nx = mesh.normals[vertex * 3u];
		float ny = mesh.normals[vertex * 3u + 1u];
		float nz = mesh.normals[vertex * 3u + 2u];
		float length = sqrtf(nx * nx + ny * ny + nz * nz);

		if (!isfinite(length) || fabsf(length - 1.0f) > 0.00001f)
			normals_are_unit = TE4_RENDERER_FALSE;
	}
	check(normals_are_unit &&
		fabsf(mesh.positions[0] - 0.0f) < 0.00001f &&
		fabsf(mesh.positions[1] - 2.0f) < 0.00001f &&
		fabsf(mesh.positions[2]) < 0.00001f &&
		mesh.positions[3] == 0.0f && mesh.positions[4] == 0.0f &&
		fabsf(mesh.positions[5] - 2.0f) < 0.00001f &&
		mesh.positions[6] == 0.0f && mesh.positions[7] == 0.0f &&
		fabsf(mesh.positions[8] - 2.0f) < 0.00001f &&
		mesh.uvs[0] == 1.0f && mesh.uvs[1] == 0.5f &&
		mesh.uvs[2] == 1.0f && mesh.uvs[3] == 1.0f &&
		mesh.uvs[4] == 0.75f && mesh.uvs[5] == 1.0f,
		"legacy sphere builder preserves the north-pole degeneracy, high/low order, UV direction, and smooth normals");
	check(fabsf(mesh.positions[15] - 2.0f) < 0.00001f &&
		fabsf(mesh.positions[16]) < 0.00001f &&
		fabsf(mesh.positions[17]) < 0.00001f &&
		mesh.uvs[10] == 0.75f && mesh.uvs[11] == 0.5f &&
		fabsf(mesh.positions[24u * 3u]) < 0.00001f &&
		mesh.positions[24u * 3u + 1u] == 0.0f &&
		fabsf(mesh.positions[24u * 3u + 2u] + 2.0f) < 0.00001f &&
		fabsf(mesh.positions[23u * 3u] - mesh.positions[0]) < 0.00001f &&
		fabsf(mesh.positions[23u * 3u + 1u] - mesh.positions[1]) <
			0.00001f && mesh.uvs[23u * 2u] == 0.0f,
		"legacy sphere builder preserves cardinal longitude, south pole, and exact copied seam position with distinct UV");
	te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	check(!mesh.positions && !mesh.normals && !mesh.uvs &&
		mesh.vertex_count == 0,
		"legacy sphere mesh destruction clears every owned CPU array");
	check(te4_renderer_legacy_sphere_mesh_build(-1.0f, 4u, 2u, &mesh,
			&error) == TE4_RENDERER_INVALID_ARGUMENT && !mesh.positions &&
		te4_renderer_legacy_sphere_mesh_build(NAN, 4u, 2u, &mesh,
			&error) == TE4_RENDERER_INVALID_ARGUMENT && !mesh.positions &&
		te4_renderer_legacy_sphere_mesh_build(1.0f, 1u, 2u, &mesh,
			&error) == TE4_RENDERER_INVALID_ARGUMENT && !mesh.positions &&
		te4_renderer_legacy_sphere_mesh_build(1.0f, 4u, 0u, &mesh,
			&error) == TE4_RENDERER_INVALID_ARGUMENT && !mesh.positions &&
		te4_renderer_legacy_sphere_mesh_build(1.0f, 128u, 128u, &mesh,
			&error) == TE4_RENDERER_INVALID_ARGUMENT && !mesh.positions,
		"legacy sphere builder rejects invalid GLU inputs and uint16 overflow without publishing partial arrays");
	check(te4_renderer_legacy_sphere_mesh_build(2.0f, 4u, 2u, &mesh,
			&error) == TE4_RENDERER_OK,
		"legacy sphere draw fixture rebuilds its immutable CPU mesh");

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&binding, 0, sizeof(binding));
	memset(&sampler, 0, sizeof(sampler));
	memset(&volume_desc, 0, sizeof(volume_desc));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 800u;
	mock.window_target_height = 600u;
	source.width = 1u;
	source.height = 1u;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	volume_desc.dimension = TE4_RENDERER_TEXTURE_3D;
	volume_desc.width = 1u;
	volume_desc.height = 1u;
	volume_desc.depth = 1u;
	volume_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	volume_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &volume_desc,
			"legacy-sphere-volume-negative", &volume, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
			1u, 1u, &source, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 0u, TE4_RENDERER_TEXTURE_2D, &binding),
		"legacy sphere fixture creates its state adapter, identity 2D source, bridge, and 3D negative resource");
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_color(state, 0.25f, 0.5f, 0.75f,
			0.8f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_translate(state, 10.0f, 20.0f, 30.0f) ==
			TE4_RENDERER_OK,
		"legacy sphere fixture records the resolved window, texture, depth, color, and 3D model translation");
	check(te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 0,
		"legacy sphere remains on GLU before an active Renderer frame");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.upload_texture_count == 1 && mock.draw_count == 1 &&
		mock.create_pipeline_count == 2 && mock.command_order_count == 4u &&
		memcmp(mock.command_order, "UBDE", 4u) == 0,
		"legacy sphere prefix-submits its pending ordinary Texture and one depth-enabled indexed draw");
	check(mock.last_pipeline_key.requested_depth_test &&
		mock.last_pipeline_key.requested_depth_write &&
		mock.last_pipeline_key.requested_depth_compare ==
			TE4_RENDERER_COMPARE_LESS_EQUAL &&
		mock.last_pipeline_key.effective_depth_test &&
		mock.last_pipeline_key.effective_depth_write &&
		mock.last_pipeline_key.effective_depth_compare ==
			TE4_RENDERER_COMPARE_LESS_EQUAL &&
		mock.last_pipeline_key.cull_mode == TE4_RENDERER_CULL_NONE,
		"legacy sphere uses a distinct depth-test/write LEQUAL no-cull Pipeline key");
	check(mock.last_draw_vertex_count == 48u &&
		mock.last_draw_index_count == 48u &&
		mock.last_draw_last_index == 47u &&
		fabsf(mock.last_draw_positions[0][0]) < 0.00001f &&
		fabsf(mock.last_draw_positions[0][1] - 2.0f) < 0.00001f &&
		fabsf(mock.last_draw_positions[0][2]) < 0.00001f &&
		mock.last_draw_positions[1][0] == 0.0f &&
		mock.last_draw_positions[1][1] == 0.0f &&
		fabsf(mock.last_draw_positions[1][2] - 2.0f) < 0.00001f &&
		mock.last_draw_uv[0][0] == 1.0f &&
		mock.last_draw_uv[0][1] == 0.5f &&
		mock.last_draw_uv[1][0] == 1.0f &&
		mock.last_draw_uv[1][1] == 1.0f &&
		mock.last_draw_uv[2][0] == 0.75f &&
		mock.last_draw_uv[2][1] == 1.0f,
		"legacy sphere DrawCommand retains full 3D positions, sequential indices, and GLU UV topology");
	check(mock.last_draw_first_color[0] == 0.25f &&
		mock.last_draw_first_color[1] == 0.5f &&
		mock.last_draw_first_color[2] == 0.75f &&
		mock.last_draw_first_color[3] == 0.8f &&
		mock.last_draw_binding_count == 1u &&
		mock.last_draw_binding.logical_unit == 0u &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		fabsf(mock.last_draw_state.mvp.elements[10] +
			1.0f / 2002.0f) < 0.0000001f &&
		fabsf(mock.last_draw_state.mvp.elements[14] -
			(0.5f - 30.0f / 2002.0f)) < 0.000001f,
		"legacy sphere snapshots current color/identity binding and maps old glOrtho depth into canonical zero-to-one");

	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_FALSE) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_depth_test(state,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK,
		"depth-disabled sphere keeps the complete native GLU path");
	check(te4_renderer_legacy_state_mark_shader_legacy_only(state) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_shader_program(state,
			te4_renderer_null_handle()) == TE4_RENDERER_OK,
		"custom or legacy-only sphere Shader remains on GLU until normals enter a portable layout");
	check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 10.0f, 10.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_state.scissor_enabled == TE4_RENDERER_TRUE &&
		mock.last_draw_state.scissor.x == 0u &&
		mock.last_draw_state.scissor.y == 0u &&
		mock.last_draw_state.scissor.width == 20u &&
		mock.last_draw_state.scissor.height == 20u &&
		te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
			0.0f, 0.0f, 0.0f, 0.0f) == TE4_RENDERER_OK,
		"scissored sphere submits with scaled top-left scissor");
	draws_before = mock.draw_count;
	commands_before = mock.command_order_count;
	check(te4_renderer_legacy_state_mark_target_legacy_only(state,
			800u, 600u, 400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
			TE4_RENDERER_OK,
		"legacy-only or candidate sphere target remains on whole-scope GLU authority");
	check(te4_renderer_legacy_state_set_target(state, volume, 800u, 600u,
			400.0f, 300.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
			TE4_RENDERER_OK,
		"a texture handle cannot serve as a sphere render target");
	nonidentity_binding = binding;
	nonidentity_binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_state_bind_texture(state,
			&nonidentity_binding) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK,
		"non-identity sphere TextureView remains on native GLU");
	volume_binding = binding;
	volume_binding.view.texture = volume;
	check(te4_renderer_legacy_state_bind_texture(state, &volume_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) ==
			TE4_RENDERER_OK,
		"sphere sampler3D metadata cannot enter the built-in sampled-2D Pipeline");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_clear_texture_unit(state, 1u) ==
			TE4_RENDERER_OK,
		"secondary sphere texture state remains a zero-command fallback");
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 801u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_sphere_mesh(bridge,
			&mesh, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 800u, 600u, 400.0f, 300.0f) ==
				TE4_RENDERER_OK,
		"stale sphere window extent falls back before recording geometry");
	check(mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		mock.create_pipeline_count == pipelines_before,
		"every unsupported sphere profile preserves the draw, command, and Pipeline cursors");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"legacy sphere fixture completes its Renderer frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_sphere_mesh_destroy(&mesh);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	check(te4_renderer_context_destroy_texture(context, volume, &error) ==
		TE4_RENDERER_OK,
		"legacy sphere fixture releases its 3D negative resource");
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);

	run_legacy_sphere_target_fallback_check(TE4_RENDERER_FALSE, 1u,
		"depthless window cannot silently lower a depth-tested GLU sphere");
	run_legacy_sphere_target_fallback_check(TE4_RENDERER_TRUE, 2u,
		"multisample sphere window remains outside the first compatibility profile");
}

static void run_legacy_triangle_batch_bridge_checks(void)
{
	static const char name[] = "legacy-triangle-batch-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex; uniform sampler2D mask; "
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * "
		"texture2D(mask, gl_TexCoord[0].xy); }";
	static const char mixed_fragment_source[] =
		"uniform sampler2D tex; uniform sampler3D volume; "
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * "
		"texture3D(volume, vec3(gl_TexCoord[0].xy, 0.5)); }";
	static const float positions[12] = {
		1.0f, 2.0f, 5.0f, 2.0f, 5.0f, 6.0f,
		1.0f, 2.0f, 5.0f, 6.0f, 1.0f, 6.0f
	};
	static const float colors[24] = {
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
	};
	static const float uvs[12] = {
		0, 0, 1, 0, 1, 1, 0, 0, 1, 1, 0, 1
	};
	static const float particle_positions[16] = {
		1, 1, 3, 1, 3, 3, 1, 3,
		9, 1, 11, 1, 11, 3, 9, 3
	};
	static const float particle_colors[32] = {
		1, 1, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1,
		1, 1, 1, 1, 1, 1, 1, 1
	};
	static const int16_t particle_uvs[16] = {
		0, 0, 1, 0, 1, 1, 0, 1,
		0, 1, 1, 1, 1, 0, 0, 0
	};
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_shader_companion *shader_companion = NULL;
	te4_renderer_legacy_fbo_companion *fbo_companion = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_shader_program *shader = NULL;
	te4_renderer_legacy_shader_program *mixed_shader = NULL;
	te4_renderer_legacy_shader_program_desc shader_desc;
	te4_renderer_legacy_shader_program_desc mixed_shader_desc;
	te4_renderer_shader_symbol_desc sampler_symbols[2];
	te4_renderer_shader_symbol_desc mixed_sampler_symbols[2];
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_desc volume_desc;
	te4_renderer_legacy_triangle_batch_desc batch;
	te4_renderer_legacy_particle_batch_desc particle_batch;
	te4_renderer_texture_binding ambient_volume_binding;
	te4_renderer_legacy_fbo_view fbo_view;
	te4_renderer_frame_desc frame = { 64, TE4_RENDERER_FALSE };
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle mask_texture = te4_renderer_null_handle();
	te4_renderer_handle volume_texture = te4_renderer_null_handle();
	te4_renderer_handle shader_handle = te4_renderer_null_handle();
	te4_renderer_handle mixed_shader_handle = te4_renderer_null_handle();
	te4_renderer_handle sampling_alias = te4_renderer_null_handle();
	te4_renderer_error error;
	uint32_t sampler_units[2] = { 0, 1 };
	int fbo_owner = 0;
	static const te4_renderer_blend_mode particle_blends[4] = {
		TE4_RENDERER_BLEND_NORMAL,
		TE4_RENDERER_BLEND_SHINY,
		TE4_RENDERER_BLEND_ADDITIVE,
		TE4_RENDERER_BLEND_MIXED
	};
	float *max_positions = NULL;
	float *max_colors = NULL;
	float *max_uvs = NULL;
	uint32_t max_vertex;
	uint32_t blend_index;
	int draws_before;
	int pipelines_before;
	size_t commands_before;

	memset(&mock, 0, sizeof(mock));
	memset(&shader_desc, 0, sizeof(shader_desc));
	memset(&mixed_shader_desc, 0, sizeof(mixed_shader_desc));
	memset(sampler_symbols, 0, sizeof(sampler_symbols));
	memset(mixed_sampler_symbols, 0, sizeof(mixed_sampler_symbols));
	memset(&texture_desc, 0, sizeof(texture_desc));
	memset(&volume_desc, 0, sizeof(volume_desc));
	memset(&batch, 0, sizeof(batch));
	memset(&particle_batch, 0, sizeof(particle_batch));
	memset(&ambient_volume_binding, 0, sizeof(ambient_volume_binding));
	memset(&fbo_view, 0, sizeof(fbo_view));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 64u;
	mock.window_target_height = 64u;
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 2;
	texture_desc.height = 2;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	volume_desc = texture_desc;
	volume_desc.dimension = TE4_RENDERER_TEXTURE_3D;
	volume_desc.depth = 2;
	sampler_symbols[0].name = "tex";
	sampler_symbols[0].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	sampler_symbols[0].array_length = 1;
	sampler_symbols[0].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	sampler_symbols[1] = sampler_symbols[0];
	sampler_symbols[1].name = "mask";
	shader_desc.debug_label = "legacy-triangle-batch-shader";
	shader_desc.fragment_source_name = "legacy-triangle-batch.frag";
	shader_desc.fragment_source = fragment_source;
	shader_desc.fragment_source_size = strlen(fragment_source);
	shader_desc.symbols = sampler_symbols;
	shader_desc.symbol_count = 2;
	mixed_sampler_symbols[0] = sampler_symbols[0];
	mixed_sampler_symbols[1] = sampler_symbols[1];
	mixed_sampler_symbols[1].name = "volume";
	mixed_sampler_symbols[1].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
	mixed_shader_desc = shader_desc;
	mixed_shader_desc.debug_label = "legacy-triangle-batch-mixed-shader";
	mixed_shader_desc.fragment_source_name =
		"legacy-triangle-batch-mixed.frag";
	mixed_shader_desc.fragment_source = mixed_fragment_source;
	mixed_shader_desc.fragment_source_size = strlen(mixed_fragment_source);
	mixed_shader_desc.symbols = mixed_sampler_symbols;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context,
			&shader_companion, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &fbo_companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, shader_companion, fbo_companion, &bridge, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &fbo_owner,
			2, 2, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
			&fbo_owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &fbo_owner,
			&fbo_view) &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"legacy-triangle-batch-texture", &texture, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"legacy-triangle-batch-mask", &mask_texture, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &volume_desc,
			"legacy-triangle-batch-volume", &volume_texture, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&shader_desc, &shader) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&mixed_shader_desc,
			&mixed_shader) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&sampler_units[0], 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "mask",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&sampler_units[1], 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(mixed_shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&sampler_units[0], 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(mixed_shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "volume",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_3D, 0, 1,
			&sampler_units[1], 1) == TE4_RENDERER_OK,
		"triangle batch fixture creates backend-neutral resources");
	batch.positions = positions;
	batch.colors = colors;
	batch.uvs = uvs;
	batch.vertex_count = 6;
	batch.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	batch.available_texture_binding_count = 1;
	batch.available_texture_bindings[0].logical_unit = 0;
	batch.available_texture_bindings[0].view.texture = texture;
	batch.available_texture_bindings[0].view.uv_scale[0] = 1.0f;
	batch.available_texture_bindings[0].view.uv_scale[1] = 1.0f;
	batch.available_texture_bindings[0].sampler.min_filter =
		TE4_RENDERER_FILTER_NEAREST;
	batch.available_texture_bindings[0].sampler.mag_filter =
		TE4_RENDERER_FILTER_NEAREST;
	batch.available_texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	batch.available_texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	batch.available_texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 64, 64, 64.0f, 64.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"expanded legacy triangles prefix-submit as one Renderer batch");
	check(mock.draw_count == 1 && mock.last_draw_vertex_count == 6 &&
		mock.last_draw_index_count == 6 && mock.last_draw_last_index == 5 &&
		mock.last_draw_first_x == 1.0f &&
		mock.last_draw_binding_count == 1 &&
		mock.command_order_count == 3 &&
		memcmp(mock.command_order, "BDE", 3) == 0,
		"batch bridge preserves expanded geometry and immutable unit-zero binding");
	max_positions = (float *)calloc(30000u * 2u, sizeof(*max_positions));
	max_colors = (float *)calloc(30000u * 4u, sizeof(*max_colors));
	max_uvs = (float *)calloc(30000u * 2u, sizeof(*max_uvs));
	for (max_vertex = 0; max_vertex < 30000u && max_colors;
		++max_vertex)
		max_colors[max_vertex * 4u + 3u] = 1.0f;
	batch.positions = max_positions;
	batch.colors = max_colors;
	batch.uvs = max_uvs;
	batch.vertex_count = 30000;
	check(max_positions && max_colors && max_uvs &&
		te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.last_draw_vertex_count == 30000 &&
		mock.last_draw_index_count == 30000 &&
		mock.last_draw_last_index == 29999,
		"bridge accepts the production 5000-quad Map batch as one indexed draw");
	free(max_positions);
	free(max_colors);
	free(max_uvs);
	batch.positions = positions;
	batch.colors = colors;
	batch.uvs = uvs;
	batch.vertex_count = 6;
	if (mock.command_order_count < sizeof(mock.command_order))
		mock.command_order[mock.command_order_count++] = 'K';
	batch.available_texture_binding_count = 2;
	batch.available_texture_bindings[1] =
		batch.available_texture_bindings[0];
	batch.available_texture_bindings[1].logical_unit = 1;
	batch.available_texture_bindings[1].view.texture = mask_texture;
	check(te4_renderer_legacy_shader_companion_select(shader_companion,
			shader, &shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"triangle batch consumes the exact active custom Shader payload");
	check(mock.draw_count == 3 && mock.create_pipeline_count == 2 &&
		mock.last_draw_binding_count == 2 &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(
				te4_renderer_legacy_shader_program_artifact(shader)) &&
		mock.command_order_count == 10 &&
		memcmp(mock.command_order, "BDEBDEKBDE", 10) == 0,
		"callback marker remains between a two-unit custom Map batch and its prefix");
	batch.available_texture_binding_count = 1;
	check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 3,
		"missing secondary custom sampler binding falls back before appending a draw");
	particle_batch.positions = particle_positions;
	particle_batch.colors = particle_colors;
	particle_batch.integer_uvs = particle_uvs;
	particle_batch.vertex_count = 8;
	particle_batch.legacy_chunk_vertex_count = 4;
	particle_batch.translation[0] = 10.0f;
	particle_batch.translation[1] = 20.0f;
	particle_batch.uniform_scale = 2.0f;
	particle_batch.rotation_degrees = 90.0f;
	particle_batch.available_texture_binding_count = 2;
	particle_batch.available_texture_bindings[0] =
		batch.available_texture_bindings[0];
	particle_batch.available_texture_bindings[1] =
		batch.available_texture_bindings[1];
	for (blend_index = 0; blend_index < 4u; ++blend_index) {
		particle_batch.blend_mode = particle_blends[blend_index];
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.last_pipeline_key.blend_mode == particle_blends[blend_index],
			"legacy Particle snapshot selects each historical draw-local blend");
	}
	check(mock.draw_count == 7 && mock.last_draw_vertex_count == 12 &&
		mock.last_draw_index_count == 12 &&
		mock.last_draw_last_index == 11 &&
		fabsf(mock.last_draw_first_x - 8.0f) < 0.0001f &&
		fabsf(mock.last_draw_first_y - 38.0f) < 0.0001f &&
		mock.last_draw_uv[0][0] == 0.0f &&
		mock.last_draw_uv[0][1] == 1.0f &&
		mock.last_pipeline_key.blend_mode == TE4_RENDERER_BLEND_MIXED &&
		mock.last_draw_binding_count == 2 &&
		mock.command_order_count == 22 &&
		memcmp(mock.command_order,
			"BDEBDEKBDEBDEBDEBDEBDE", 22) == 0,
		"Particle snapshot converts integer UVs, applies local transform, expands quads, and preserves reverse chunk order");
	particle_batch.available_texture_binding_count = 1;
	particle_batch.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK && mock.draw_count == 7,
		"Particle with an opted-in but unbound custom secondary sampler falls back atomically");
	check(te4_renderer_legacy_state_bind_texture(state,
			&batch.available_texture_bindings[1]) == TE4_RENDERER_OK,
		"Particle ambient fixture records a resolved identity sampler2D unit");
	{
		te4_renderer_legacy_particle_batch_desc rejected = particle_batch;
		te4_renderer_legacy_state_snapshot after;
		te4_renderer_texture_binding ambient = batch.available_texture_bindings[1];
		uint64_t generation;

		/* Keep unit zero distinct from the sprite. Unit one has a resolved
		 * ambient mask even though the particle requests the main FBO. */
		ambient.logical_unit = 0;
		check(te4_renderer_legacy_state_bind_texture(state, &ambient) ==
			TE4_RENDERER_OK, "particle fixture seeds ambient unit zero");
		generation = te4_renderer_legacy_state_draw_generation(state);
		rejected.blend_mode = TE4_RENDERER_BLEND_REPLACE;
		rejected.deferred_fbo_owner_identity = &fbo_owner;
		rejected.deferred_fbo_logical_unit = 1;
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_TRUE);
		mock.create_pipeline_status = TE4_RENDERER_PIPELINE_REJECTED;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &rejected, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			te4_renderer_legacy_state_draw_generation(state) == generation &&
			te4_renderer_legacy_state_snapshot_current(state, &after) ==
				TE4_RENDERER_OK &&
			after.texture_units[0].status == TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
			after.texture_units[1].status == TE4_RENDERER_LEGACY_TEXTURE_UNIT_RESOLVED &&
			te4_renderer_handle_equal(after.texture_units[0].binding.view.texture,
				mask_texture) &&
			te4_renderer_handle_equal(after.texture_units[1].binding.view.texture,
				mask_texture) && mock.draw_count == 7,
			"skipping a two-sampler particle preserves both ambient texture units");
		mock.create_pipeline_status = TE4_RENDERER_OK;
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_FALSE);
	}
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.command_order_count == commands_before + 3u &&
		memcmp(&mock.command_order[commands_before], "BDE", 3u) == 0 &&
		mock.last_draw_binding_count == 2 &&
		mock.last_draw_bindings[1].logical_unit == 1 &&
		te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture, mask_texture),
		"draw after a skipped particle resolves the ambient sampler2D mask");
	particle_batch.available_texture_binding_count = 2;
	check(te4_renderer_legacy_state_set_blend_mode(state,
			TE4_RENDERER_BLEND_SHINY) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_FALLBACK && mock.draw_count == 8 &&
		te4_renderer_legacy_state_set_blend_mode(state,
			TE4_RENDERER_BLEND_NORMAL) == TE4_RENDERER_OK,
		"Particle keeps a non-normal ambient blend on the complete native fallback");
	particle_batch.available_texture_binding_count = 1;
	particle_batch.deferred_fbo_owner_identity = &fbo_owner;
	particle_batch.deferred_fbo_logical_unit = 1;
	particle_batch.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	particle_batch.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	check(te4_renderer_legacy_state_bind_texture(state,
			&batch.available_texture_bindings[1]) == TE4_RENDERER_OK,
		"main-FBO fixture records an ordinary ambient unit-one binding for precedence checks");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "mask",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&sampler_units[0], 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.create_pipeline_count == pipelines_before &&
		mock.command_order_count == commands_before + 3u &&
		memcmp(&mock.command_order[commands_before], "BDE", 3u) == 0 &&
		mock.last_draw_binding_count == 1 &&
		mock.last_draw_bindings[0].logical_unit == 0,
		"a custom Particle that does not reference the deferred unit ignores the main FBO without materializing an alias");
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "mask",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&sampler_units[1], 1) == TE4_RENDERER_OK,
		"main-FBO fixture restores its unit-one custom sampler");
	particle_batch.available_texture_binding_count = 2;
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FAILED &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"ambiguous immediate and deferred main-FBO bindings fail before any Renderer command");
	particle_batch.available_texture_binding_count = 1;
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 2 &&
		mock.create_pipeline_count == pipelines_before + 1 &&
		mock.command_order_count == commands_before + 6u &&
		memcmp(&mock.command_order[commands_before], "BDEBDE", 6) == 0 &&
		mock.last_draw_binding_count == 2 &&
		mock.last_draw_bindings[1].logical_unit == 1 &&
		mock.last_draw_bindings[1].view.uv_scale[0] == 1.0f &&
		mock.last_draw_bindings[1].view.uv_scale[1] == 1.0f &&
		mock.last_draw_bindings[1].view.uv_bias[0] == 0.0f &&
		mock.last_draw_bindings[1].view.uv_bias[1] == 0.0f &&
		!te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture, mask_texture) &&
		!te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture,
			fbo_view.color.view.texture),
		"main-FBO Particle materializes one flipped source pass before its identity unit-one draw");
	sampling_alias = mock.last_draw_bindings[1].view.texture;
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
			TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.create_pipeline_count == pipelines_before &&
		mock.command_order_count == commands_before + 3u &&
		memcmp(&mock.command_order[commands_before], "BDE", 3u) == 0 &&
		te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture, sampling_alias),
		"a second main-FBO Particle reuses the same-generation sampling alias without another pass");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
			&fbo_owner, TE4_RENDERER_FALSE, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"non-authoritative main-FBO sampling falls back before alias or Particle commands");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	pipelines_before = mock.create_pipeline_count;
	check(te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
			&fbo_owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 2 &&
		mock.create_pipeline_count == pipelines_before &&
		mock.command_order_count == commands_before + 6u &&
		memcmp(&mock.command_order[commands_before], "BDEBDE", 6) == 0 &&
		te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture, sampling_alias),
		"recommitting FBO authority invalidates content but reuses alias resources for one fresh materialization");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_state_set_target(state, fbo_view.target, 2, 2,
			2.0f, 2.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 64, 64, 64.0f, 64.0f) ==
				TE4_RENDERER_OK,
		"main-FBO feedback against the current target is rejected before cached alias use");
	{
		te4_renderer_legacy_resolved_texture_quad_desc fbo_quad;

		memset(&fbo_quad, 0, sizeof(fbo_quad));
		fbo_quad.binding = fbo_view.color;
		fbo_quad.blend_mode = TE4_RENDERER_BLEND_REPLACE;
		fbo_quad.quad.position[1][1] = 2.0f;
		fbo_quad.quad.position[2][0] = 2.0f;
		fbo_quad.quad.position[2][1] = 2.0f;
		fbo_quad.quad.position[3][0] = 2.0f;
		fbo_quad.quad.uv[0][1] = 1.0f;
		fbo_quad.quad.uv[1][1] = 0.0f;
		fbo_quad.quad.uv[2][0] = 1.0f;
		fbo_quad.quad.uv[2][1] = 0.0f;
		fbo_quad.quad.uv[3][0] = 1.0f;
		fbo_quad.quad.uv[3][1] = 1.0f;
		check(te4_renderer_legacy_state_bind_texture(state,
				&fbo_view.color) == TE4_RENDERER_OK,
			"multi-sampler resolved FBO quad binds unit zero to FBO companion");
		draws_before = mock.draw_count;
		commands_before = mock.command_order_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &fbo_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before &&
			mock.command_order_count == commands_before,
			"multi-sampler resolved FBO quad without deferred owner stays on fallback");
		fbo_quad.deferred_fbo_owner_identity = &fbo_owner;
		check(te4_renderer_legacy_fbo_companion_set_authoritative(
				fbo_companion, &fbo_owner, TE4_RENDERER_TRUE, &error) ==
					TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
				bridge, &fbo_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before &&
			mock.command_order_count == commands_before,
			"preflight accepts deferred unit-zero FBO alias without materializing commands");
		check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &fbo_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 2 &&
			mock.command_order_count == commands_before + 6u &&
			memcmp(&mock.command_order[commands_before], "BDEBDE", 6) == 0 &&
			mock.last_draw_binding_count == 2 &&
			mock.last_draw_bindings[0].logical_unit == 0 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[0].view.texture, sampling_alias) &&
			mock.last_draw_bindings[0].view.uv_scale[0] == 1.0f &&
			mock.last_draw_bindings[0].view.uv_scale[1] == 1.0f &&
			mock.last_draw_bindings[0].view.uv_bias[0] == 0.0f &&
			mock.last_draw_bindings[0].view.uv_bias[1] == 0.0f &&
			mock.last_draw_bindings[1].logical_unit == 1 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[1].view.texture, mask_texture) &&
			mock.last_draw_uv[0][1] == 1.0f &&
			mock.last_draw_uv[1][1] == 0.0f,
			"multi-sampler resolved FBO quad materializes unit-zero alias and keeps shared UVs unflipped");
		draws_before = mock.draw_count;
		commands_before = mock.command_order_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &fbo_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			mock.command_order_count == commands_before + 3u &&
			memcmp(&mock.command_order[commands_before], "BDE", 3u) == 0 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[0].view.texture, sampling_alias),
			"second multi-sampler resolved FBO quad reuses cached alias without extra pass");
		{
			te4_renderer_legacy_resolved_texture_quad_desc sub_quad = fbo_quad;
			sub_quad.binding.view.uv_scale[0] = 0.5f;
			draws_before = mock.draw_count;
			commands_before = mock.command_order_count;
			check(te4_renderer_legacy_state_bind_texture(state,
					&sub_quad.binding) == TE4_RENDERER_OK &&
				te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
					bridge, &sub_quad, &error) ==
						TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
				mock.draw_count == draws_before &&
				mock.command_order_count == commands_before,
				"multi-sampler resolved FBO quad with custom TextureView sub-rect stays on fallback");
			check(te4_renderer_legacy_state_bind_texture(state,
					&fbo_view.color) == TE4_RENDERER_OK,
				"sub-rect fallback fixture restores unit zero to fbo_view.color");
		}
	}
	particle_batch.deferred_fbo_owner_identity = NULL;
	particle_batch.deferred_fbo_logical_unit = 0;
	particle_batch.available_texture_binding_count = 1;
	batch.available_texture_binding_count = 2;
	batch.available_texture_bindings[1].view.texture = volume_texture;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_shader_companion_select(shader_companion,
			mixed_shader, &mixed_shader_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state,
			mixed_shader_handle) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			mock.last_draw_binding_count == 2,
		"triangle batch bridge resolves mixed sampler2D and sampler3D resources by logical dimension");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"sampler3D Particle rejects the resolved ambient 2D unit before appending any command");
	check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1) ==
			TE4_RENDERER_OK,
		"Particle ambient fixture can mark the secondary unit legacy-only");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"legacy-only ambient Particle unit falls back before appending any command");
	ambient_volume_binding = batch.available_texture_bindings[0];
	ambient_volume_binding.view.texture = mask_texture;
	check(te4_renderer_legacy_state_bind_texture(state,
			&ambient_volume_binding) == TE4_RENDERER_OK,
		"Particle ambient fixture records a competing resolved unit-zero binding");
	ambient_volume_binding = batch.available_texture_bindings[1];
	check(te4_renderer_legacy_state_bind_texture(state,
			&ambient_volume_binding) == TE4_RENDERER_OK,
		"Particle ambient fixture records a resolved identity sampler3D unit");
	particle_batch.use_resolved_ambient_texture_units = TE4_RENDERER_FALSE;
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"Particle descriptors must explicitly opt in before ambient logical units are inherited");
	particle_batch.use_resolved_ambient_texture_units = TE4_RENDERER_TRUE;
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.command_order_count == commands_before + 3u &&
		memcmp(&mock.command_order[commands_before], "BDE", 3u) == 0 &&
		mock.last_draw_binding_count == 2 &&
		mock.last_draw_bindings[0].logical_unit == 0 &&
		te4_renderer_handle_equal(
			mock.last_draw_bindings[0].view.texture, texture) &&
		mock.last_draw_bindings[1].logical_unit == 1 &&
		te4_renderer_handle_equal(
			mock.last_draw_bindings[1].view.texture, volume_texture),
		"opted-in Particle resolves the payload-used identity sampler3D ambient unit");
	ambient_volume_binding.view.uv_scale[0] = 0.5f;
	check(te4_renderer_legacy_state_bind_texture(state,
			&ambient_volume_binding) == TE4_RENDERER_OK,
		"Particle ambient fixture records a non-identity view without changing its opaque Texture");
	commands_before = mock.command_order_count;
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) ==
				TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == draws_before &&
		mock.command_order_count == commands_before,
		"non-identity ambient Particle binding falls back before appending any command");
	ambient_volume_binding.view.uv_scale[0] = 1.0f;
	check(te4_renderer_legacy_state_bind_texture(state,
			&ambient_volume_binding) == TE4_RENDERER_OK,
		"Particle ambient fixture restores the resolved identity volume binding");
	draws_before = mock.draw_count;
	batch.available_texture_bindings[1].view.texture = mask_texture;
	check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before,
		"sampler3D with a 2D secondary binding falls back before appending a Map batch");

	/*
	 * Non-GL fallback for unbound / dimension-mismatched auxiliary sampler
	 * units (unit >= 1): matches OpenGL's per-target default (0,0,0,1) texture
	 * semantics so legacy entities omitting _3DNoise (e.g. The Shade with
	 * unique_glow) render cleanly without poisoning the active FBO companion.
	 */
	{
		te4_renderer_texture_binding unit0_resolved_binding;
		te4_renderer_texture_binding unit1_2d_binding;
		te4_renderer_legacy_resolved_texture_quad_desc resolved_quad;
		te4_renderer_texture_desc fallback_desc;
		te4_renderer_handle fallback_3d_handle;
		te4_renderer_handle fallback_2d_handle;
		int create_tex_before;

		te4_renderer_legacy_texture_draw_bridge_set_fallback_unbound_auxiliary_textures(
			bridge, TE4_RENDERER_TRUE);

		/* 1. Map triangle batch (mixed_shader: sampler2D unit 0 + sampler3D unit 1)
		 * with unit 1 missing in desc and UNBOUND in ambient state. */
		check(te4_renderer_legacy_state_clear_texture_unit(state, 1) ==
				TE4_RENDERER_OK,
			"auxiliary fallback clears ambient unit 1 before Map batch test");
		batch.available_texture_binding_count = 1;
		create_tex_before = mock.create_texture_count;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &batch, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			mock.create_texture_count == create_tex_before + 1 &&
			mock.last_draw_binding_count == 2 &&
			mock.last_draw_bindings[0].logical_unit == 0 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[0].view.texture, texture) &&
			mock.last_draw_bindings[1].logical_unit == 1 &&
			!te4_renderer_handle_is_null(
				mock.last_draw_bindings[1].view.texture),
			"auxiliary fallback lazily binds a 3D placeholder for unbound sampler3D in Map batch");
		fallback_3d_handle = mock.last_draw_bindings[1].view.texture;
		check(te4_renderer_context_get_texture_desc(context,
				fallback_3d_handle, &fallback_desc, NULL) == TE4_RENDERER_OK &&
			fallback_desc.dimension == TE4_RENDERER_TEXTURE_3D &&
			fallback_desc.width == 4u && fallback_desc.height == 4u &&
			fallback_desc.depth == 4u &&
			fallback_desc.format == TE4_RENDERER_FORMAT_RGBA8_UNORM,
			"lazily created 3D placeholder has 4x4x4 RGBA8_UNORM descriptor");

		/* 2. Stale 2D texture on ambient unit 1 (dimension mismatch) reuses the
		 * cached 3D placeholder without creating a second texture. */
		unit1_2d_binding = batch.available_texture_bindings[0];
		unit1_2d_binding.logical_unit = 1;
		unit1_2d_binding.view.texture = mask_texture;
		check(te4_renderer_legacy_state_bind_texture(state,
				&unit1_2d_binding) == TE4_RENDERER_OK,
			"auxiliary fallback binds stale 2D texture on ambient unit 1");
		create_tex_before = mock.create_texture_count;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &batch, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			mock.create_texture_count == create_tex_before &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[1].view.texture, fallback_3d_handle),
			"Map batch with stale ambient 2D unit 1 reuses cached 3D placeholder");

		/* 2b. Batch 57 #1-M1: matching-dimension 3D texture on ambient unit 1
		 * with use_resolved_ambient_texture_units == FALSE must NOT be silently
		 * overwritten with black placeholder; it must return FALLBACK. */
		{
			te4_renderer_texture_binding unit1_3d_binding =
				batch.available_texture_bindings[0];
			unit1_3d_binding.logical_unit = 1;
			unit1_3d_binding.view.texture = volume_texture;
			check(te4_renderer_legacy_state_bind_texture(state,
					&unit1_3d_binding) == TE4_RENDERER_OK,
				"Batch 57 #1-M1 binds matching 3D texture on ambient unit 1");
			draws_before = mock.draw_count;
			check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
					bridge, &batch, &error) ==
						TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
				mock.draw_count == draws_before,
				"Batch 57 #1-M1: Map batch with matching ambient 3D unit 1 falls back instead of substituting black placeholder");
			check(te4_renderer_legacy_state_bind_texture(state,
					&unit1_2d_binding) == TE4_RENDERER_OK,
				"Batch 57 #1-M1 restores stale 2D ambient unit 1 for subsequent particle test");
		}

		/* 3. Opted-in Particle batch with stale 2D texture on ambient unit 1
		 * also substitutes the cached 3D placeholder. */
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &particle_batch, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[1].view.texture, fallback_3d_handle),
			"opted-in Particle batch substitutes 3D placeholder on ambient 2D dimension mismatch");

		/* 4. Resolved quad preflight does not append commands; submit binds 3D
		 * placeholder cleanly. */
		unit0_resolved_binding = batch.available_texture_bindings[0];
		check(te4_renderer_legacy_state_bind_texture(state,
				&unit0_resolved_binding) == TE4_RENDERER_OK,
			"auxiliary fallback binds resolved unit 0 for quad test");
		memset(&resolved_quad, 0, sizeof(resolved_quad));
		resolved_quad.binding = unit0_resolved_binding;
		resolved_quad.blend_mode = TE4_RENDERER_BLEND_NORMAL;
		resolved_quad.quad.position[0][0] = 0.0f;
		resolved_quad.quad.position[0][1] = 0.0f;
		resolved_quad.quad.position[1][0] = 8.0f;
		resolved_quad.quad.position[1][1] = 0.0f;
		resolved_quad.quad.position[2][0] = 8.0f;
		resolved_quad.quad.position[2][1] = 8.0f;
		resolved_quad.quad.position[3][0] = 0.0f;
		resolved_quad.quad.position[3][1] = 8.0f;
		resolved_quad.quad.uv[1][0] = 1.0f;
		resolved_quad.quad.uv[2][0] = 1.0f;
		resolved_quad.quad.uv[2][1] = 1.0f;
		resolved_quad.quad.uv[3][1] = 1.0f;
		{
			uint32_t v;
			for (v = 0; v < 4u; ++v) {
				resolved_quad.quad.color[v][0] = 1.0f;
				resolved_quad.quad.color[v][1] = 1.0f;
				resolved_quad.quad.color[v][2] = 1.0f;
				resolved_quad.quad.color[v][3] = 1.0f;
			}
		}
		commands_before = mock.command_order_count;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_preflight_resolved_quad(
				bridge, &resolved_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before &&
			mock.command_order_count == commands_before,
			"resolved quad preflight accepts auxiliary fallback without appending commands");
		check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(
				bridge, &resolved_quad, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			te4_renderer_handle_equal(
				mock.last_draw_bindings[1].view.texture, fallback_3d_handle),
			"resolved quad submit binds cached 3D placeholder on unit 1");

		/* 5. Guard invariants: unit 0 missing, LEGACY_ONLY unit 1, and
		 * non-authoritative deferred FBO unit 1 must STILL fall back. */
		batch.available_texture_binding_count = 0;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before,
			"missing unit 0 still falls back even with auxiliary fallback enabled");
		batch.available_texture_binding_count = 1;
		check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 1) ==
				TE4_RENDERER_OK,
			"auxiliary fallback marks unit 1 LEGACY_ONLY");
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before,
			"LEGACY_ONLY unit 1 still falls back even with auxiliary fallback enabled");

		/* 6. 2D auxiliary shader (sampler2D unit 0 + sampler2D unit 1):
		 * unbound unit 1 lazily creates 4x4x1 2D placeholder; non-authoritative
		 * deferred FBO on unit 1 still falls back. */
		check(te4_renderer_legacy_state_clear_texture_unit(state, 1) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_select(shader_companion,
				shader, &shader_handle, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
				TE4_RENDERER_OK,
			"auxiliary fallback selects 2D+2D custom shader with unbound unit 1");
		create_tex_before = mock.create_texture_count;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &batch, &error) ==
					TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws_before + 1 &&
			mock.create_texture_count == create_tex_before + 1 &&
			mock.last_draw_binding_count == 2 &&
			mock.last_draw_bindings[1].logical_unit == 1,
			"auxiliary fallback lazily creates 2D placeholder for unbound sampler2D unit 1");
		fallback_2d_handle = mock.last_draw_bindings[1].view.texture;
		check(te4_renderer_context_get_texture_desc(context,
				fallback_2d_handle, &fallback_desc, NULL) == TE4_RENDERER_OK &&
			fallback_desc.dimension == TE4_RENDERER_TEXTURE_2D &&
			fallback_desc.width == 4u && fallback_desc.height == 4u &&
			fallback_desc.depth == 1u &&
			fallback_desc.format == TE4_RENDERER_FORMAT_RGBA8_UNORM,
			"lazily created 2D placeholder has 4x4x1 RGBA8_UNORM descriptor");

		check(te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
				&fbo_owner, TE4_RENDERER_FALSE, &error) == TE4_RENDERER_OK,
			"auxiliary fallback marks existing deferred FBO non-authoritative");
		particle_batch.deferred_fbo_owner_identity = &fbo_owner;
		particle_batch.deferred_fbo_logical_unit = 1;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &particle_batch, &error) ==
					TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before,
			"non-authoritative deferred FBO unit 1 still falls back even with auxiliary fallback enabled");
		particle_batch.deferred_fbo_owner_identity = NULL;

		te4_renderer_legacy_texture_draw_bridge_set_fallback_unbound_auxiliary_textures(
			bridge, TE4_RENDERER_FALSE);
	}
	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"triangle batch fixture completes its frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	te4_renderer_legacy_shader_companion_destroy(shader_companion);
	te4_renderer_legacy_shader_program_release(shader);
	te4_renderer_legacy_shader_program_release(mixed_shader);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, mask_texture, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, volume_texture, &error) ==
		TE4_RENDERER_OK,
		"triangle batch fixture releases both 2D resources and its sampled volume");
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_post_effect_chain_checks(void)
{
	static const char name[] = "legacy-post-effect-chain-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex; "
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_shader_companion *shader_companion = NULL;
	te4_renderer_legacy_fbo_companion *fbo_companion = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_shader_program *shader = NULL;
	te4_renderer_legacy_shader_draw_scope *shader_scope = NULL;
	te4_renderer_shader_draw_payload *invalid_payload = NULL;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_legacy_shader_program_desc shader_desc;
	te4_renderer_shader_symbol_desc sampler_symbol;
	te4_renderer_legacy_fbo_view source_view;
	te4_renderer_legacy_fbo_view scratch_view;
	te4_renderer_legacy_fbo_view final_view;
	te4_renderer_legacy_post_effect_pass_desc passes[2];
	te4_renderer_legacy_post_effect_chain_desc chain;
	te4_renderer_frame_desc frame = { 65, TE4_RENDERER_FALSE };
	te4_renderer_color clear = { 0.0f, 0.0f, 0.0f, 0.0f };
	te4_renderer_handle shader_handle = te4_renderer_null_handle();
	te4_renderer_error error;
	uint32_t source_owner = 0;
	uint32_t scratch_owner = 0;
	uint32_t final_owner = 0;
	uint32_t unit_zero = 0;
	uint32_t unit_one = 1;
	uint32_t pass_index;
	uint32_t vertex;

	memset(&mock, 0, sizeof(mock));
	memset(&shader_desc, 0, sizeof(shader_desc));
	memset(&sampler_symbol, 0, sizeof(sampler_symbol));
	memset(&source_view, 0, sizeof(source_view));
	memset(&scratch_view, 0, sizeof(scratch_view));
	memset(&final_view, 0, sizeof(final_view));
	memset(passes, 0, sizeof(passes));
	memset(&chain, 0, sizeof(chain));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	sampler_symbol.name = "tex";
	sampler_symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	sampler_symbol.array_length = 1;
	sampler_symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	shader_desc.debug_label = "legacy-post-effect-shader";
	shader_desc.fragment_source_name = "legacy-post-effect.frag";
	shader_desc.fragment_source = fragment_source;
	shader_desc.fragment_source_size = strlen(fragment_source);
	shader_desc.symbols = &sampler_symbol;
	shader_desc.symbol_count = 1;

	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context,
			&shader_companion, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &fbo_companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror, state,
			shader_companion, fbo_companion, &bridge, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &source_owner,
			2, 2, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &scratch_owner,
			2, 2, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &final_owner,
			2, 2, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
			&source_owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &source_owner,
			&source_view) &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &scratch_owner,
			&scratch_view) &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &final_owner,
			&final_view) &&
		te4_renderer_legacy_shader_program_create(&shader_desc, &shader) ==
			TE4_RENDERER_OK,
		"post-effect fixture creates three single-attachment targets and one custom Shader");

	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit_one, 1) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_begin_draw_scope(shader_companion,
			shader, NULL, 0, &shader_scope, &shader_handle, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_snapshot_active(shader_companion,
			shader_handle, &invalid_payload) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_end_draw_scope(shader_companion,
			shader_scope) == TE4_RENDERER_OK,
		"post-effect fixture snapshots an unsupported unit-one payload");
	shader_scope = NULL;
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit_zero, 1) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_begin_draw_scope(shader_companion,
			shader, NULL, 0, &shader_scope, &shader_handle, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_snapshot_active(shader_companion,
			shader_handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_end_draw_scope(shader_companion,
			shader_scope) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_payload_matches(shader_companion,
			shader_handle, payload),
		"retained post payload remains tied to the exact materialized Shader after its scope closes");
	shader_scope = NULL;

	for (pass_index = 0; pass_index < 2; ++pass_index) {
		passes[pass_index].target = pass_index == 0 ?
			scratch_view.target : final_view.target;
		passes[pass_index].target_extent.width = 2;
		passes[pass_index].target_extent.height = 2;
		passes[pass_index].target_coordinate_width = 2.0f;
		passes[pass_index].target_coordinate_height = 2.0f;
		passes[pass_index].source = pass_index == 0 ?
			source_view.color : scratch_view.color;
		passes[pass_index].source.logical_unit = 0;
		passes[pass_index].shader_program = shader_handle;
		passes[pass_index].shader_payload = invalid_payload;
		passes[pass_index].quad.position[1][1] = 2.0f;
		passes[pass_index].quad.position[2][0] = 2.0f;
		passes[pass_index].quad.position[2][1] = 2.0f;
		passes[pass_index].quad.position[3][0] = 2.0f;
		passes[pass_index].quad.uv[0][1] = 1.0f;
		passes[pass_index].quad.uv[2][0] = 1.0f;
		passes[pass_index].quad.uv[3][0] = 1.0f;
		passes[pass_index].quad.uv[3][1] = 1.0f;
		for (vertex = 0; vertex < 4; ++vertex) {
			passes[pass_index].quad.color[vertex][0] = 1.0f;
			passes[pass_index].quad.color[vertex][1] = 1.0f;
			passes[pass_index].quad.color[vertex][2] = 1.0f;
			passes[pass_index].quad.color[vertex][3] = 1.0f;
		}
	}
	chain.passes = passes;
	chain.pass_count = 2;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_begin(fbo_companion, &final_owner,
			&clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_target(state, final_view.target, 2, 2,
			2.0f, 2.0f) == TE4_RENDERER_OK,
		"post-effect fixture opens the caller-owned final pass");
	check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
			bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.command_order_count == 0 && mock.draw_count == 0,
		"unit-one post payload falls back before the pending outer pass or any draw executes");
	passes[0].shader_payload = payload;
	passes[1].shader_payload = payload;
	check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
			bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == 2 && mock.command_order_count == 8 &&
		memcmp(mock.command_order, "BEBDEBDE", 8) == 0,
		"two-pass post chain suspends, clears, stores, and restarts the final target in exact order");
	check(mock.pass_history_count == 3 &&
		te4_renderer_handle_equal(mock.pass_history[0].target,
			final_view.target) &&
		mock.pass_history[0].color_load == TE4_RENDERER_CLEAR &&
		te4_renderer_handle_equal(mock.pass_history[1].target,
			scratch_view.target) &&
		mock.pass_history[1].color_load == TE4_RENDERER_CLEAR &&
		te4_renderer_handle_equal(mock.pass_history[2].target,
			final_view.target) &&
		mock.pass_history[2].color_load == TE4_RENDERER_CLEAR,
		"post chain exposes ordinary nested pass descriptors without a Core special case");
	check(te4_renderer_handle_equal(mock.last_draw_target, final_view.target) &&
		mock.last_draw_binding_count == 1 &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			scratch_view.color.view.texture) &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_uv[0][0] == 0.0f &&
		mock.last_draw_uv[0][1] == 0.0f &&
		mock.last_draw_uv[1][0] == 0.0f &&
		mock.last_draw_uv[1][1] == 1.0f &&
		mock.last_draw_uv[2][0] == 1.0f &&
		mock.last_draw_uv[2][1] == 1.0f &&
		mock.last_draw_uv[3][0] == 1.0f &&
		mock.last_draw_uv[3][1] == 0.0f,
		"post compatibility lowering bakes the source flip into UVs and gives Core an identity binding");
	check(te4_renderer_legacy_fbo_companion_end(fbo_companion, &final_owner,
			NULL, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.command_order_count == 8 &&
		memcmp(mock.command_order, "BEBDEBDE", 8) == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"closing the caller scope consumes the empty resume without another backend pass");
	{
		static const char multi_frag[] =
			"uniform sampler2D tex; uniform sampler2D noisevol; "
			"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * "
			"texture2D(noisevol, gl_TexCoord[0].xy); }";
		te4_renderer_shader_symbol_desc multi_syms[2];
		te4_renderer_legacy_shader_program_desc multi_desc;
		te4_renderer_legacy_shader_program *multi_shader = NULL;
		te4_renderer_legacy_shader_draw_scope *multi_scope = NULL;
		te4_renderer_shader_draw_payload *multi_payload = NULL;
		te4_renderer_handle multi_handle = te4_renderer_null_handle();
		te4_renderer_texture_desc aux_desc;
		te4_renderer_handle aux_tex = te4_renderer_null_handle();
		te4_renderer_texture_binding aux_binding;
		te4_renderer_frame_desc frame2 = { 66, TE4_RENDERER_FALSE };
		int draws_before;

		memset(multi_syms, 0, sizeof(multi_syms));
		memset(&multi_desc, 0, sizeof(multi_desc));
		memset(&aux_desc, 0, sizeof(aux_desc));
		memset(&aux_binding, 0, sizeof(aux_binding));
		multi_syms[0] = sampler_symbol;
		multi_syms[1] = sampler_symbol;
		multi_syms[1].name = "noisevol";
		multi_desc.debug_label = "legacy-post-multi-shader";
		multi_desc.fragment_source_name = "legacy-post-multi.frag";
		multi_desc.fragment_source = multi_frag;
		multi_desc.fragment_source_size = strlen(multi_frag);
		multi_desc.symbols = multi_syms;
		multi_desc.symbol_count = 2;
		aux_desc.dimension = TE4_RENDERER_TEXTURE_2D;
		aux_desc.width = 4;
		aux_desc.height = 4;
		aux_desc.depth = 1;
		aux_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
		aux_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
		check(te4_renderer_context_create_texture(context, &aux_desc,
				"post-aux-noise", &aux_tex, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_create(&multi_desc,
				&multi_shader) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_set_texture_unit_range(
				multi_shader, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
				TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit_zero, 1) ==
					TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_set_texture_unit_range(
				multi_shader, TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT,
				"noisevol", TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
				&unit_one, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_begin_draw_scope(
				shader_companion, multi_shader, NULL, 0, &multi_scope,
				&multi_handle, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_snapshot_active(
				shader_companion, multi_handle, &multi_payload) ==
					TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_end_draw_scope(
				shader_companion, multi_scope) == TE4_RENDERER_OK,
			"multi-sampler post-effect fixture creates tex+noisevol shader and aux texture");
		aux_binding.logical_unit = 1;
		aux_binding.view.texture = aux_tex;
		aux_binding.view.uv_scale[0] = 1.0f;
		aux_binding.view.uv_scale[1] = 1.0f;
		aux_binding.sampler = source_view.color.sampler;
		check(te4_renderer_context_begin_frame(context, &frame2, &error) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
				&source_owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_fbo_companion_begin(fbo_companion, &final_owner,
				&clear, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_set_target(state, final_view.target, 2, 2,
				2.0f, 2.0f) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_bind_texture(state, &aux_binding) ==
				TE4_RENDERER_OK,
			"multi-sampler post-effect fixture opens frame and binds unit-one aux texture");
		passes[0].shader_program = multi_handle;
		passes[0].shader_payload = multi_payload;
		passes[0].source_fbo_owner_identity = NULL;
		passes[1].shader_program = multi_handle;
		passes[1].shader_payload = multi_payload;
		passes[1].source_fbo_owner_identity = NULL;
		draws_before = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
				bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock.draw_count == draws_before,
			"multi-sampler post-effect chain without source_fbo_owner_identity falls back");
		passes[0].source_fbo_owner_identity = &source_owner;
		passes[1].source_fbo_owner_identity = &scratch_owner;
		{
			te4_renderer_texture_binding expected_alias;
			te4_renderer_legacy_post_effect_pass_desc passes3[3];
			te4_renderer_legacy_post_effect_chain_desc chain3;
			int alias_draws_before;
			size_t commands_before;

			check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
					bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
				mock.draw_count == draws_before + 4 &&
				mock.last_draw_binding_count == 2 &&
				mock.last_draw_bindings[0].logical_unit == 0 &&
				!te4_renderer_handle_equal(
					mock.last_draw_bindings[0].view.texture,
					scratch_view.color.view.texture) &&
				mock.last_draw_bindings[0].view.uv_scale[0] == 1.0f &&
				mock.last_draw_bindings[0].view.uv_scale[1] == 1.0f &&
				mock.last_draw_bindings[0].view.uv_bias[0] == 0.0f &&
				mock.last_draw_bindings[0].view.uv_bias[1] == 0.0f &&
				mock.last_draw_bindings[1].logical_unit == 1 &&
				te4_renderer_handle_equal(
					mock.last_draw_bindings[1].view.texture, aux_tex) &&
				mock.last_draw_uv[0][1] == 1.0f &&
				mock.last_draw_uv[1][1] == 0.0f,
				"two-pass multi-sampler post-effect chain materializes fresh aliases for source and scratch and preserves unflipped shared UVs");
			alias_draws_before = mock.draw_count;
			check(te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
					fbo_companion, &scratch_owner, 0, &expected_alias, &error) ==
						TE4_RENDERER_OK &&
				mock.draw_count == alias_draws_before &&
				te4_renderer_handle_equal(
					mock.last_draw_bindings[0].view.texture,
					expected_alias.view.texture),
				"two-pass multi-sampler post-effect final unit zero matches scratch sampling alias (N75)");

			/* Three-pass ping-pong (source -> scratch -> source -> final):
			 * pass 2 must refresh source's alias after pass 1 overwrites source (N74). */
			passes3[0] = passes[0];
			passes3[1] = passes[1];
			passes3[1].target = source_view.target;
			passes3[1].target_extent.width = source_view.width;
			passes3[1].target_extent.height = source_view.height;
			passes3[1].target_coordinate_width = (float)source_view.width;
			passes3[1].target_coordinate_height = (float)source_view.height;
			passes3[2] = passes[0];
			passes3[2].target = final_view.target;
			passes3[2].target_extent.width = final_view.width;
			passes3[2].target_extent.height = final_view.height;
			passes3[2].target_coordinate_width = (float)final_view.width;
			passes3[2].target_coordinate_height = (float)final_view.height;
			chain3.passes = passes3;
			chain3.pass_count = 3;
			draws_before = mock.draw_count;
			check(te4_renderer_legacy_fbo_companion_set_authoritative(
					fbo_companion, &source_owner, TE4_RENDERER_TRUE, &error) ==
						TE4_RENDERER_OK &&
				te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
					bridge, &chain3, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
				mock.draw_count == draws_before + 6 &&
				mock.last_draw_binding_count == 2 &&
				mock.last_draw_bindings[0].view.uv_scale[0] == 1.0f &&
				mock.last_draw_bindings[0].view.uv_scale[1] == 1.0f &&
				mock.last_draw_bindings[0].view.uv_bias[0] == 0.0f &&
				mock.last_draw_bindings[0].view.uv_bias[1] == 0.0f,
				"three-pass ping-pong refreshes source alias instead of reusing stale generation (N74)");
			alias_draws_before = mock.draw_count;
			check(te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
					fbo_companion, &source_owner, 0, &expected_alias, &error) ==
						TE4_RENDERER_OK &&
				mock.draw_count == alias_draws_before &&
				te4_renderer_handle_equal(
					mock.last_draw_bindings[0].view.texture,
					expected_alias.view.texture),
				"three-pass ping-pong final unit zero matches refreshed source sampling alias");

			/* M1 / N76: suspended parent scratch target on companion stack must FALLBACK
			 * with zero extra draws or commands compared to an empty nested scratch -> final
			 * pass measured after end_frame() (ruling out queued-but-unflushed commands). */
			{
				te4_renderer_frame_desc frame3 = { 67, TE4_RENDERER_FALSE };
				int empty_draws;
				size_t empty_commands;
				int fb_draws;
				size_t fb_commands;

				check(te4_renderer_legacy_fbo_companion_end(fbo_companion,
						&final_owner, NULL, &error) == TE4_RENDERER_OK &&
					te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
					te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
					"N76 fixture closes prior frame before baseline nested pass");
				draws_before = mock.draw_count;
				commands_before = mock.command_order_count;
				check(te4_renderer_context_begin_frame(context, &frame3, &error) ==
						TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_begin(fbo_companion,
						&scratch_owner, &clear, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_begin(fbo_companion,
						&final_owner, &clear, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_end(fbo_companion,
						&final_owner, &scratch_owner, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_end(fbo_companion,
						&scratch_owner, NULL, &error) == TE4_RENDERER_OK &&
					te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
					"N76 empty nested scratch -> final baseline frame succeeds");
				empty_draws = mock.draw_count - draws_before;
				empty_commands = mock.command_order_count - commands_before;

				frame3 = (te4_renderer_frame_desc){ 68, TE4_RENDERER_FALSE };
				draws_before = mock.draw_count;
				commands_before = mock.command_order_count;
				check(te4_renderer_context_begin_frame(context, &frame3, &error) ==
						TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_begin(fbo_companion,
						&scratch_owner, &clear, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_begin(fbo_companion,
						&final_owner, &clear, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_state_set_target(state, final_view.target,
						2, 2, 2.0f, 2.0f) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_set_authoritative(
						fbo_companion, &source_owner, TE4_RENDERER_TRUE, &error) ==
							TE4_RENDERER_OK &&
					te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
						bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
					te4_renderer_legacy_fbo_companion_end(fbo_companion,
						&final_owner, &scratch_owner, &error) == TE4_RENDERER_OK &&
					te4_renderer_legacy_fbo_companion_end(fbo_companion,
						&scratch_owner, NULL, &error) == TE4_RENDERER_OK &&
					te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
					"M1 fixture runs nested scratch -> final fallback frame cleanly");
				fb_draws = mock.draw_count - draws_before;
				fb_commands = mock.command_order_count - commands_before;
				check(fb_draws == empty_draws && fb_commands == empty_commands,
					"nested scratch -> final fallback emits zero extra draws or queued commands after end_frame (M1/N76)");
			}
		}
		te4_renderer_shader_draw_payload_release(multi_payload);
		te4_renderer_legacy_shader_program_release(multi_shader);
		(void)te4_renderer_context_destroy_texture(context, aux_tex, &error);
	}

	{
		te4_renderer_legacy_post_effect_pass_desc steps[3] = {
			passes[0], passes[1], passes[0]
		};
		te4_renderer_legacy_post_effect_chain_desc plan = {steps, 3};
		int draws = mock.draw_count;

		steps[1].target = source_view.target;
		steps[2].target = final_view.target;
		for (unsigned i = 0; i < 3; ++i) {
			steps[i].shader_program = shader_handle;
			steps[i].shader_payload = i == 1 ? invalid_payload : payload;
		}
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_TRUE);
		frame = (te4_renderer_frame_desc){ 69, TE4_RENDERER_FALSE };
		check(te4_renderer_context_begin_frame(context, &frame, &error) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_state_clear_texture_unit(state, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_fbo_companion_set_authoritative(fbo_companion,
				&source_owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_fbo_companion_begin(fbo_companion, &final_owner,
				&clear, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_set_target(state, final_view.target,
				2, 2, 2, 2) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
				bridge, &plan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws + 2 && mock.last_draw_shader_identity &&
			te4_renderer_handle_equal(mock.last_draw_target, final_view.target) &&
			te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
				scratch_view.color.view.texture),
			"missing middle effect routes first result from scratch to final exactly once");
		steps[0].shader_payload = steps[2].shader_payload = invalid_payload;
		draws = mock.draw_count;
		check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
				bridge, &plan, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock.draw_count == draws + 1 && !mock.last_draw_shader_identity &&
			te4_renderer_handle_equal(mock.last_draw_target, final_view.target) &&
			te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
				source_view.color.view.texture),
			"three unsupported effects copy the authoritative map once to the final target");
		check(te4_renderer_legacy_fbo_companion_end(fbo_companion, &final_owner,
				NULL, &error) == TE4_RENDERER_OK &&
			te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
			"degraded post chain closes its outer pass");
	}

	te4_renderer_shader_draw_payload_release(payload);
	te4_renderer_shader_draw_payload_release(invalid_payload);
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	te4_renderer_legacy_shader_companion_destroy(shader_companion);
	te4_renderer_legacy_shader_program_release(shader);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static void run_legacy_custom_texture_view_lowering_checks(void)
{
	static const char name[] = "legacy-custom-view-lowering-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex[2]; "
		"void main() { gl_FragColor = texture2D(tex[0], gl_TexCoord[0].xy); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_shader_companion *shader_companion = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_shader_program *shader = NULL;
	te4_renderer_legacy_shader_program_desc shader_desc;
	te4_renderer_shader_symbol_desc sampler_symbol;
	te4_renderer_legacy_resolved_texture_quad_desc quad;
	te4_renderer_texture_desc texture_desc;
	te4_renderer_texture_binding second_binding;
	te4_renderer_frame_desc frame = { 63, TE4_RENDERER_FALSE };
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle shader_handle = te4_renderer_null_handle();
	te4_renderer_error error;
	uint32_t shared_units[2] = { 0, 0 };
	uint32_t second_unit = 1;
	uint32_t vertex;

	memset(&mock, 0, sizeof(mock));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 64u;
	mock.window_target_height = 64u;
	memset(&texture_desc, 0, sizeof(texture_desc));
	texture_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	texture_desc.width = 2;
	texture_desc.height = 2;
	texture_desc.depth = 1;
	texture_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	texture_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	memset(&sampler_symbol, 0, sizeof(sampler_symbol));
	sampler_symbol.name = "tex";
	sampler_symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	sampler_symbol.array_length = 2;
	sampler_symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&shader_desc, 0, sizeof(shader_desc));
	shader_desc.debug_label = "legacy-custom-view-lowering";
	shader_desc.fragment_source_name = "legacy-custom-view-lowering.frag";
	shader_desc.fragment_source = fragment_source;
	shader_desc.fragment_source_size = strlen(fragment_source);
	shader_desc.symbols = &sampler_symbol;
	shader_desc.symbol_count = 1;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context,
			&shader_companion, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, shader_companion, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"legacy-custom-view-texture", &texture, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&shader_desc, &shader) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 2,
			shared_units, 2) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion,
			shader, &shader_handle, &error) == TE4_RENDERER_OK,
		"custom TextureView fixture creates one resolved Shader and Texture");
	memset(&quad, 0, sizeof(quad));
	quad.binding.logical_unit = 0;
	quad.binding.view.texture = texture;
	quad.binding.view.uv_scale[0] = 1.0f;
	quad.binding.view.uv_scale[1] = -1.0f;
	quad.binding.view.uv_bias[1] = 1.0f;
	quad.binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	quad.binding.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	quad.binding.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	quad.binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	quad.binding.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	quad.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	quad.quad.position[0][0] = 0.0f;
	quad.quad.position[0][1] = 0.0f;
	quad.quad.position[1][0] = 0.0f;
	quad.quad.position[1][1] = 2.0f;
	quad.quad.position[2][0] = 2.0f;
	quad.quad.position[2][1] = 2.0f;
	quad.quad.position[3][0] = 2.0f;
	quad.quad.position[3][1] = 0.0f;
	quad.quad.uv[0][0] = 0.0f;
	quad.quad.uv[0][1] = 1.0f;
	quad.quad.uv[1][0] = 0.0f;
	quad.quad.uv[1][1] = 0.0f;
	quad.quad.uv[2][0] = 1.0f;
	quad.quad.uv[2][1] = 0.0f;
	quad.quad.uv[3][0] = 1.0f;
	quad.quad.uv[3][1] = 1.0f;
	for (vertex = 0; vertex < 4; ++vertex) {
		quad.quad.color[vertex][0] = 1.0f;
		quad.quad.color[vertex][1] = 1.0f;
		quad.quad.color[vertex][2] = 1.0f;
		quad.quad.color[vertex][3] = 1.0f;
	}
	check(te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 64, 64, 64.0f, 64.0f) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &quad.binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, shader_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"custom FBO-style draw lowers one safe TextureView through the compatibility frontend");
	check(mock.draw_count == 1 && mock.last_draw_binding_count == 1 &&
		mock.last_draw_binding.view.uv_scale[0] == 1.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		mock.last_draw_binding.view.uv_bias[0] == 0.0f &&
		mock.last_draw_binding.view.uv_bias[1] == 0.0f &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(
				te4_renderer_legacy_shader_program_artifact(shader)),
		"Renderer Core receives an identity binding and the exact custom Shader payload");
	check(mock.last_draw_uv[0][0] == 0.0f &&
		mock.last_draw_uv[0][1] == 0.0f &&
		mock.last_draw_uv[1][0] == 0.0f &&
		mock.last_draw_uv[1][1] == 1.0f &&
		mock.last_draw_uv[2][0] == 1.0f &&
		mock.last_draw_uv[2][1] == 1.0f &&
		mock.last_draw_uv[3][0] == 1.0f &&
		mock.last_draw_uv[3][1] == 0.0f,
		"compatibility lowering bakes the vertical FBO view into immutable vertex UVs");
	second_binding = quad.binding;
	second_binding.logical_unit = 1;
	second_binding.view.uv_scale[0] = 1.0f;
	second_binding.view.uv_scale[1] = 1.0f;
	second_binding.view.uv_bias[0] = 0.0f;
	second_binding.view.uv_bias[1] = 0.0f;
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 1, 1,
			&second_unit, 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &second_binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&quad, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
		mock.draw_count == 1,
		"a shared UV cannot hide different multi-sampler views and stays on native fallback");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"custom TextureView lowering fixture completes its frame");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_shader_companion_destroy(shader_companion);
	te4_renderer_legacy_shader_program_release(shader);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_OK,
		"custom TextureView fixture releases its sampled Texture owner");
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

static te4_renderer_pipeline_desc make_vertex_color_pipeline(
	te4_renderer_bool has_depth,
	te4_renderer_bool depth_test)
{
	te4_renderer_pipeline_desc desc;

	memset(&desc, 0, sizeof(desc));
	desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	desc.vertex_layout =
		TE4_RENDERER_VERTEX_LAYOUT_POSITION3_COLOR4_UV2;
	desc.topology = TE4_RENDERER_TOPOLOGY_TRIANGLE_LIST;
	desc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	desc.depth_test = depth_test;
	desc.depth_write = depth_test;
	desc.depth_compare = depth_test ? TE4_RENDERER_COMPARE_LESS_EQUAL :
		TE4_RENDERER_COMPARE_ALWAYS;
	desc.cull_mode = TE4_RENDERER_CULL_NONE;
	desc.target.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	desc.target.has_depth = has_depth;
	desc.target.depth_format = has_depth ?
		TE4_RENDERER_FORMAT_DEPTH24_UNORM :
		TE4_RENDERER_FORMAT_UNDEFINED;
	desc.target.sample_count = 1;
	return desc;
}

static void run_pipeline_key_checks(void)
{
	te4_renderer_pipeline_desc desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_TRUE);
	te4_renderer_pipeline_key depthless;
	te4_renderer_pipeline_key duplicate;
	te4_renderer_pipeline_key depth_target;
	uint64_t depthless_hash;

	check(te4_renderer_pipeline_key_build(&desc, &depthless) ==
		TE4_RENDERER_OK,
		"pipeline key accepts the first vertex-color profile");
	check(depthless.requested_depth_test &&
		!depthless.effective_depth_test &&
		!depthless.effective_depth_write &&
		depthless.effective_depth_compare == TE4_RENDERER_COMPARE_ALWAYS,
		"depthless target resolves requested depth to effective disabled");
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_OK &&
		te4_renderer_pipeline_key_equal(&depthless, &duplicate),
		"equivalent descriptors produce equal immutable keys");
	depthless_hash = te4_renderer_pipeline_key_hash(&depthless);
	check(depthless_hash != 0 &&
		depthless_hash == te4_renderer_pipeline_key_hash(&duplicate),
		"equivalent pipeline keys have a deterministic hash");

	desc.target.has_depth = TE4_RENDERER_TRUE;
	desc.target.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	check(te4_renderer_pipeline_key_build(&desc, &depth_target) ==
		TE4_RENDERER_OK && depth_target.effective_depth_test &&
		depth_target.effective_depth_write &&
		!te4_renderer_pipeline_key_equal(&depthless, &depth_target) &&
		depthless_hash != te4_renderer_pipeline_key_hash(&depth_target),
		"target depth presence participates in PipelineKey resolution");

	desc.target.has_depth = TE4_RENDERER_FALSE;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"depthless target rejects a stray native-style depth format");
	desc = make_vertex_color_pipeline(TE4_RENDERER_FALSE,
		TE4_RENDERER_FALSE);
	desc.target.sample_count = 4;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_UNSUPPORTED &&
		te4_renderer_target_signature_validate(&desc.target),
		"valid but unsupported sample count is distinct from malformed state");
	desc = make_vertex_color_pipeline(TE4_RENDERER_FALSE,
		TE4_RENDERER_FALSE);
	check(te4_renderer_pipeline_key_build(&desc, &depth_target) ==
		TE4_RENDERER_OK,
		"vertex-color baseline key remains valid without depth");
	desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_OK &&
		duplicate.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D &&
		!te4_renderer_pipeline_key_equal(&depth_target, &duplicate) &&
		te4_renderer_pipeline_key_hash(&depth_target) !=
			te4_renderer_pipeline_key_hash(&duplicate),
		"textured-color artifact identity participates in PipelineKey");
	desc = make_vertex_color_pipeline(TE4_RENDERER_FALSE,
		TE4_RENDERER_FALSE);
	desc.shader_program.opaque = UINT64_C(0x100000001);
	desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_OK &&
		duplicate.shader_program.opaque == desc.shader_program.opaque &&
		duplicate.builtin_program == TE4_RENDERER_BUILTIN_PROGRAM_NONE &&
		!te4_renderer_pipeline_key_equal(&depth_target, &duplicate) &&
		te4_renderer_pipeline_key_hash(&depth_target) !=
			te4_renderer_pipeline_key_hash(&duplicate),
		"custom ShaderProgram handle is an immutable PipelineKey identity");
	desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"PipelineKey rejects simultaneous custom and builtin programs");
	desc.shader_program = te4_renderer_null_handle();
	desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	check(te4_renderer_pipeline_key_build(&desc, &duplicate) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"PipelineKey rejects a descriptor with no program identity");
}

static te4_renderer_texture_desc make_sampled_texture_desc(void)
{
	te4_renderer_texture_desc desc;

	memset(&desc, 0, sizeof(desc));
	desc.dimension = TE4_RENDERER_TEXTURE_2D;
	desc.width = 2;
	desc.height = 2;
	desc.depth = 1;
	desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC |
		TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
	return desc;
}

static void run_texture_validation_checks(void)
{
	te4_renderer_texture_desc texture = make_sampled_texture_desc();
	uint8_t pixels[64];
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_texture_binding binding;
	size_t required = 0;

	memset(pixels, 0, sizeof(pixels));
	memset(&upload, 0, sizeof(upload));
	memset(&readback, 0, sizeof(readback));
	memset(&window_readback, 0, sizeof(window_readback));
	upload.texture.opaque = 1;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 24;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	check(te4_renderer_texture_desc_validate(&texture) == TE4_RENDERER_OK,
		"first sampled RGBA8 TextureDesc is supported");
	check(te4_renderer_texture_upload_validate(&texture, &upload,
		&required) == TE4_RENDERER_OK && required == 20,
		"upload validates padded row pitch and reports exact observed bytes");
	upload.row_pitch = 7;
	check(te4_renderer_texture_upload_validate(&texture, &upload,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"upload rejects row pitch smaller than one pixel row");
	upload.row_pitch = 12;
	texture.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_texture_upload_validate(&texture, &upload,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"upload requires transfer-destination texture usage");
	texture = make_sampled_texture_desc();
	readback.texture.opaque = 1;
	readback.region.x = 1;
	readback.region.width = 1;
	readback.region.height = 2;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 8;
	readback.slice_pitch = 16;
	readback.pixels = pixels;
	readback.byte_count = sizeof(pixels);
	check(te4_renderer_texture_readback_validate(&texture, &readback,
		&required) == TE4_RENDERER_OK && required == 12,
		"readback validates subregions and padded destination pitch");
	readback.byte_count = 11;
	check(te4_renderer_texture_readback_validate(&texture, &readback,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"readback rejects a destination smaller than its observed bytes");
	readback.byte_count = sizeof(pixels);
	texture.usage &= ~TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
	check(te4_renderer_texture_readback_validate(&texture, &readback,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"readback requires transfer-source texture intent");
	texture = make_sampled_texture_desc();
	texture.dimension = TE4_RENDERER_TEXTURE_3D;
	texture.depth = 3;
	check(te4_renderer_texture_desc_validate(&texture) == TE4_RENDERER_OK,
		"sampled/transfer RGBA8 volume is a supported Texture descriptor");
	upload.region.z = 1;
	upload.region.depth = 2;
	upload.row_pitch = 12;
	upload.slice_pitch = 28;
	upload.byte_count = 48;
	check(te4_renderer_texture_upload_validate(&texture, &upload,
		&required) == TE4_RENDERER_OK && required == 48,
		"3D upload validates padded rows and slices with an exact byte span");
	readback.region.x = 0;
	readback.region.z = 1;
	readback.region.width = 2;
	readback.region.depth = 2;
	readback.row_pitch = 12;
	readback.slice_pitch = 28;
	readback.byte_count = 48;
	check(te4_renderer_texture_readback_validate(&texture, &readback,
		&required) == TE4_RENDERER_OK && required == 48,
		"3D readback validates padded destination slice pitch");
	texture.usage |= TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;
	check(te4_renderer_texture_desc_validate(&texture) ==
		TE4_RENDERER_UNSUPPORTED,
		"3D Texture cannot leak into the two-dimensional RenderTarget profile");
	{
		static const te4_renderer_format depth_formats[] = {
			TE4_RENDERER_FORMAT_DEPTH16_UNORM,
			TE4_RENDERER_FORMAT_DEPTH24_UNORM,
			TE4_RENDERER_FORMAT_DEPTH32_FLOAT
		};
		size_t format_index;
		for (format_index = 0; format_index < 3; ++format_index) {
			te4_renderer_texture_desc depth_desc;
			memset(&depth_desc, 0, sizeof(depth_desc));
			depth_desc.dimension = TE4_RENDERER_TEXTURE_2D;
			depth_desc.width = 4;
			depth_desc.height = 4;
			depth_desc.depth = 1;
			depth_desc.format = depth_formats[format_index];
			depth_desc.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
			check(te4_renderer_texture_desc_validate(&depth_desc) ==
				TE4_RENDERER_OK,
				"2D depth-only Texture descriptor is supported");
		}
		texture = make_sampled_texture_desc();
		texture.format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"depth Texture cannot combine DEPTH_TARGET with COLOR_TARGET");
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"depth Texture cannot combine DEPTH_TARGET with SAMPLED");
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"depth Texture cannot combine DEPTH_TARGET with TRANSFER_SRC");
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET |
			TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"depth Texture cannot combine DEPTH_TARGET with TRANSFER_DST");
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
		texture.depth = 2;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"2D depth Texture requires depth == 1");
		texture.dimension = TE4_RENDERER_TEXTURE_3D;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"3D depth Texture is unsupported");
		texture = make_sampled_texture_desc();
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
		check(te4_renderer_texture_desc_validate(&texture) ==
			TE4_RENDERER_UNSUPPORTED,
			"RGBA8 Texture cannot use DEPTH_TARGET");
		texture.format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
		texture.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
		upload.region.z = 0;
		upload.region.depth = 1;
		check(te4_renderer_texture_upload_validate(&texture, &upload,
			&required) == TE4_RENDERER_INVALID_ARGUMENT,
			"depth Texture upload is rejected");
		readback.region.z = 0;
		readback.region.depth = 1;
		check(te4_renderer_texture_readback_validate(&texture, &readback,
			&required) == TE4_RENDERER_INVALID_ARGUMENT,
			"depth Texture readback is rejected");
	}

	window_readback.target_width = 6;
	window_readback.target_height = 5;
	window_readback.region.x = 1;
	window_readback.region.y = 2;
	window_readback.region.width = 2;
	window_readback.region.height = 2;
	window_readback.region.depth = 1;
	window_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	window_readback.row_pitch = 12;
	window_readback.pixels = pixels;
	window_readback.byte_count = sizeof(pixels);
	check(te4_renderer_window_readback_validate(&window_readback,
		&required) == TE4_RENDERER_OK && required == 20,
		"window readback validates top-left subregions and padded rows");
	window_readback.source =
		(te4_renderer_window_readback_source)(
			TE4_RENDERER_WINDOW_READBACK_PRESENTED + 1);
	check(te4_renderer_window_readback_validate(&window_readback,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"window readback rejects an unknown source semantic");
	window_readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	window_readback.region.y = 4;
	check(te4_renderer_window_readback_validate(&window_readback,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"window readback rejects a region outside its extent snapshot");
	window_readback.region.y = 2;
	window_readback.row_pitch = 7;
	check(te4_renderer_window_readback_validate(&window_readback,
		&required) == TE4_RENDERER_INVALID_ARGUMENT,
		"window readback rejects a row pitch smaller than RGBA8 pixels");

	memset(&binding, 0, sizeof(binding));
	binding.view.texture.opaque = 1;
	binding.view.uv_scale[0] = 1.0f;
	binding.view.uv_scale[1] = 1.0f;
	binding.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	binding.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	binding.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	binding.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	binding.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_texture_binding_validate(&binding),
		"logical TextureView and sampler snapshot is backend-neutral");
	binding.logical_unit = TE4_RENDERER_MAX_TEXTURE_BINDINGS;
	check(!te4_renderer_texture_binding_validate(&binding),
		"binding rejects logical units outside the frozen first profile");
}

typedef struct retire_log {
	size_t count;
	te4_renderer_handle handles[4];
	te4_renderer_resource_kind kinds[4];
	char labels[4][32];
} retire_log;

static void record_retirement(te4_renderer_handle handle,
	te4_renderer_resource_kind kind, const char *debug_label,
	void *user_data)
{
	retire_log *log = (retire_log *)user_data;
	size_t index = log->count++;

	check(index < 4, "retirement callback stays within fixture capacity");
	if (index >= 4) return;
	log->handles[index] = handle;
	log->kinds[index] = kind;
	snprintf(log->labels[index], sizeof(log->labels[index]), "%s",
		debug_label ? debug_label : "");
}

static void run_readback_command_checks(void)
{
	static const char expected_trace[] =
		"0 readback-texture texture=0000000100000001 "
		"region=0,0,0:2x2x1 format=1 row=12 slice=24 bytes=20\n";
	static const char expected_window_trace[] =
		"0 readback-window source=1 target=6x5 region=1,2:2x2 "
		"format=2 row=12 bytes=20\n";
	retire_log log;
	te4_renderer_resource_table *table = NULL;
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_texture_readback_desc readback;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_handle texture = te4_renderer_null_handle();
	const te4_renderer_command *command;
	uint8_t destination[24];
	char trace[256];
	size_t required;
	size_t command_index = SIZE_MAX;

	memset(&log, 0, sizeof(log));
	memset(&readback, 0, sizeof(readback));
	memset(&window_readback, 0, sizeof(window_readback));
	memset(destination, 0xa5, sizeof(destination));
	check(te4_renderer_resource_table_create(record_retirement, &log,
		&table) == TE4_RENDERER_OK &&
		te4_renderer_resource_create_with_metadata(table,
			TE4_RENDERER_RESOURCE_TEXTURE, "readback-texture", &desc,
			sizeof(desc), &texture) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_bind_resources(stream, table) ==
			TE4_RENDERER_OK,
		"readback fixture creates a retained Texture command stream");
	readback.texture = texture;
	readback.region.width = 2;
	readback.region.height = 2;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 12;
	readback.slice_pitch = 24;
	readback.pixels = destination;
	readback.byte_count = sizeof(destination);
	check(te4_renderer_texture_readback_validate(&desc, &readback,
		&required) == TE4_RENDERER_OK && required == 20 &&
		te4_renderer_command_stream_append_readback_texture(stream,
			&readback, required, &command_index) == TE4_RENDERER_OK &&
		command_index == 0,
		"readback command allocates its result snapshot at call position");
	command = te4_renderer_command_stream_at(stream, command_index);
	check(command &&
		command->type == TE4_RENDERER_COMMAND_READBACK_TEXTURE &&
		command->payload.readback_texture.pixels != destination &&
		command->payload.readback_texture.pixels[0] == 0 &&
		destination[0] == 0xa5,
		"queued readback never exposes caller-owned mutable storage");
	if (command)
		command->payload.readback_texture.pixels[0] = 73;
	check(destination[0] == 0xa5,
		"backend result staging remains isolated until the sync copy");
	te4_renderer_command_stream_trace(stream, trace, sizeof(trace));
	check(strcmp(trace, expected_trace) == 0,
		"readback trace records ordering metadata but not result bytes");
	check(te4_renderer_resource_ref_count(table, texture) == 2 &&
		te4_renderer_resource_release(table, texture, 6) == TE4_RENDERER_OK,
		"readback command retains Texture after producer release");
	te4_renderer_command_stream_reset(stream, 7);
	check(!te4_renderer_resource_is_live(table, texture) &&
		te4_renderer_resource_collect(table, 6) == 0 &&
		te4_renderer_resource_collect(table, 7) == 1 && log.count == 1,
		"readback Texture retires only after observation completion");
	window_readback.target_width = 6;
	window_readback.target_height = 5;
	window_readback.source = TE4_RENDERER_WINDOW_READBACK_PRESENTED;
	window_readback.region.x = 1;
	window_readback.region.y = 2;
	window_readback.region.width = 2;
	window_readback.region.height = 2;
	window_readback.region.depth = 1;
	window_readback.destination_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	window_readback.row_pitch = 12;
	window_readback.pixels = destination;
	window_readback.byte_count = sizeof(destination);
	command_index = SIZE_MAX;
	check(te4_renderer_window_readback_validate(&window_readback,
		&required) == TE4_RENDERER_OK && required == 20 &&
		te4_renderer_command_stream_append_readback_window(stream,
			&window_readback, required, &command_index) == TE4_RENDERER_OK &&
		command_index == 0,
		"window readback command snapshots its extent and staging storage");
	command = te4_renderer_command_stream_at(stream, command_index);
	check(command && command->type == TE4_RENDERER_COMMAND_READBACK_WINDOW &&
		command->payload.readback_window.source ==
			TE4_RENDERER_WINDOW_READBACK_PRESENTED &&
		command->payload.readback_window.target_width == 6 &&
		command->payload.readback_window.target_height == 5 &&
		command->payload.readback_window.pixels != destination &&
		command->payload.readback_window.pixels[0] == 0,
		"window command owns bytes and an immutable target extent snapshot");
	te4_renderer_command_stream_trace(stream, trace, sizeof(trace));
	check(strcmp(trace, expected_window_trace) == 0,
		"window readback trace records ordering and normalized coordinates");
	te4_renderer_command_stream_reset(stream, 7);
	te4_renderer_command_stream_destroy(stream, 7);
	te4_renderer_resource_table_destroy(table);
}


static void run_command_stream_checks(void)
{
	static const char expected_trace[] =
		"0 clear color=1:00000000,00000000,00000000,3f800000 "
		"depth=1:3f800000\n";
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_TRUE,
		1.0f
	};
	const te4_renderer_command *command;
	char trace[256];
	char short_trace[8];
	size_t trace_length;

	check(te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK,
		"command stream is created");
	check(te4_renderer_command_stream_append_clear(stream, &clear) ==
		TE4_RENDERER_OK,
		"clear command is appended");
	clear.color.a = 0.0f;
	command = te4_renderer_command_stream_at(stream, 0);
	check(command && command->payload.clear.color.a == 1.0f,
		"command stream snapshots mutable input");
	trace_length = te4_renderer_command_stream_trace(stream, trace,
		sizeof(trace));
	check(strcmp(trace, expected_trace) == 0,
		"command trace is deterministic");
	check(trace_length == strlen(expected_trace),
		"command trace reports full required length");
	check(te4_renderer_command_stream_trace(stream, short_trace,
		sizeof(short_trace)) == trace_length &&
		short_trace[sizeof(short_trace) - 1] == '\0',
		"truncated trace stays terminated and reports required length");
	te4_renderer_command_stream_reset(stream, 0);
	check(te4_renderer_command_stream_count(stream) == 0,
		"command stream reset removes prior commands");
	clear.color.a = 1.0f;
	check(te4_renderer_command_stream_append_clear(stream, &clear) ==
		TE4_RENDERER_OK &&
		te4_renderer_command_stream_at(stream, 0)->sequence == 0,
		"command sequence restarts with each frame stream");
	te4_renderer_command_stream_destroy(stream, 0);
}

static void run_pass_planner_checks(void)
{
	retire_log log;
	te4_renderer_resource_table *table = NULL;
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_pass_plan *plan = NULL;
	te4_renderer_texture_desc texture_desc = make_sampled_texture_desc();
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_window_readback_desc window_readback;
	te4_renderer_clear_desc clear;
	te4_renderer_draw_desc draw;
	te4_renderer_vertex_2d vertex;
	te4_renderer_window_target_snapshot window_target;
	const te4_renderer_planned_segment *segment;
	uint16_t draw_index = 0u;
	uint8_t pixels[16];
	char trace[8];
	size_t readback_index = SIZE_MAX;

	memset(&log, 0, sizeof(log));
	memset(&upload, 0, sizeof(upload));
	memset(&readback, 0, sizeof(readback));
	memset(&window_readback, 0, sizeof(window_readback));
	memset(&clear, 0, sizeof(clear));
	memset(&draw, 0, sizeof(draw));
	memset(&vertex, 0, sizeof(vertex));
	memset(&window_target, 0, sizeof(window_target));
	memset(pixels, 0x5a, sizeof(pixels));
	window_target.extent.width = 8u;
	window_target.extent.height = 6u;
	window_target.signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	window_target.signature.sample_count = 1u;
	window_target.generation = 1u;
	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.r = 0.25f;
	clear.color.a = 1.0f;

	check(te4_renderer_resource_table_create(record_retirement, &log,
			&table) == TE4_RENDERER_OK &&
		te4_renderer_resource_create_with_metadata(table,
			TE4_RENDERER_RESOURCE_TEXTURE, "planner-texture", &texture_desc,
			sizeof(texture_desc), &texture) == TE4_RENDERER_OK &&
		te4_renderer_resource_create(table, TE4_RENDERER_RESOURCE_PIPELINE,
			"planner-pipeline", &pipeline) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_bind_resources(stream, table) ==
			TE4_RENDERER_OK &&
		te4_renderer_pass_plan_create(&plan) == TE4_RENDERER_OK,
		"PassPlanner fixture creates one retained immutable CommandStream");

	draw.pipeline = pipeline;
	draw.vertices = &vertex;
	draw.vertex_count = 1u;
	draw.indices = &draw_index;
	draw.index_count = 1u;
	check(te4_renderer_draw_state_2d(8u, 6u, &draw.state) ==
		TE4_RENDERER_OK,
		"PassPlanner fixture freezes one 8x6 window DrawCommand state");
	upload.texture = texture;
	upload.region.width = 2u;
	upload.region.height = 2u;
	upload.region.depth = 1u;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 8u;
	upload.slice_pitch = sizeof(pixels);
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	readback.texture = texture;
	readback.region.width = 2u;
	readback.region.height = 2u;
	readback.region.depth = 1u;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 8u;
	readback.slice_pitch = sizeof(pixels);
	readback.pixels = pixels;
	readback.byte_count = sizeof(pixels);

	check(te4_renderer_command_stream_append_clear(stream, &clear) ==
			TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
			TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_upload_texture(stream, &upload,
			sizeof(pixels)) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
			TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_readback_texture(stream, &readback,
			sizeof(pixels), &readback_index) == TE4_RENDERER_OK &&
		readback_index == 4u &&
		te4_renderer_pass_plan_compile(plan, stream, 0u,
			&window_target) == TE4_RENDERER_OK &&
		te4_renderer_pass_plan_trace(plan, trace, sizeof(trace)) == 4u &&
		strcmp(trace, "RCRO") == 0,
		"PassPlanner deterministically splits window render/copy/render/readback segments");
	segment = te4_renderer_pass_plan_at(plan, 0u);
	check(segment && segment->type == TE4_RENDERER_PLANNED_RENDER &&
		segment->synthesized_window_pass && segment->source_begin == 0u &&
		segment->source_end == 2u && segment->command_begin == 1u &&
		segment->command_end == 2u &&
		segment->render_pass.color_load == TE4_RENDERER_CLEAR &&
		segment->render_pass.extent.width == 8u &&
		segment->render_pass.extent.height == 6u &&
		segment->render_pass.clear_color.r == 0.25f,
		"implicit Clear is folded into the first immutable window pass load action");
	segment = te4_renderer_pass_plan_at(plan, 2u);
	check(segment && segment->type == TE4_RENDERER_PLANNED_RENDER &&
		segment->source_begin == 3u && segment->source_end == 4u &&
		segment->command_begin == 3u && segment->command_end == 4u &&
		segment->render_pass.color_load == TE4_RENDERER_LOAD,
		"window rendering after copy resumes in a distinct LOAD segment");

	te4_renderer_command_stream_reset(stream, 1u);
	window_target.extent.width = 9u;
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
			TE4_RENDERER_OK &&
		te4_renderer_pass_plan_compile(plan, stream, 0u, &window_target) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_pass_plan_count(plan) == 0u,
		"PassPlanner rejects a window DrawCommand outside the frozen target extent");
	te4_renderer_command_stream_reset(stream, 1u);
	window_target.extent.width = 8u;
	window_readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	window_readback.target_width = 9u;
	window_readback.target_height = 6u;
	window_readback.region.width = 2u;
	window_readback.region.height = 2u;
	window_readback.region.depth = 1u;
	window_readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	window_readback.row_pitch = 8u;
	window_readback.pixels = pixels;
	window_readback.byte_count = sizeof(pixels);
	check(te4_renderer_command_stream_append_readback_window(stream,
			&window_readback, sizeof(pixels), &readback_index) ==
			TE4_RENDERER_OK &&
		te4_renderer_pass_plan_compile(plan, stream, 0u, &window_target) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_pass_plan_count(plan) == 0u,
		"PassPlanner rejects a WindowReadbackCommand outside the frozen target extent");

	te4_renderer_command_stream_reset(stream, 1u);
	check(te4_renderer_command_stream_append_end_pass(stream,
			te4_renderer_null_handle()) == TE4_RENDERER_OK &&
		te4_renderer_pass_plan_compile(plan, stream, 0u,
			&window_target) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_pass_plan_count(plan) == 0u,
		"PassPlanner rejects a stray EndPass atomically before execution");
	te4_renderer_command_stream_reset(stream, 1u);
	window_target.extent.width = 13u;
	window_target.extent.height = 9u;
	check(te4_renderer_command_stream_append_clear(stream, &clear) ==
			TE4_RENDERER_OK &&
		te4_renderer_pass_plan_compile(plan, stream, 0u,
			&window_target) == TE4_RENDERER_OK &&
		te4_renderer_pass_plan_count(plan) == 1u &&
		te4_renderer_pass_plan_at(plan, 0u)->render_pass.extent.width == 13u &&
		te4_renderer_pass_plan_at(plan, 0u)->render_pass.extent.height == 9u,
		"clear-only window segments use the frame-frozen fallback extent");
	check(te4_renderer_pass_plan_compile(plan, stream, 2u,
			&window_target) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_pass_plan_count(plan) == 0u,
		"PassPlanner clears a reusable plan before rejecting an invalid source range");

	te4_renderer_pass_plan_destroy(plan);
	te4_renderer_command_stream_destroy(stream, 1u);
	te4_renderer_resource_table_destroy(table);
}

static void run_geometry_draw_checks(void)
{
	static const uint16_t expected_indices[6] = { 0, 1, 2, 0, 2, 3 };
	static const char expected_trace[] =
		"0 draw-indexed target=0000000000000000 "
		"pipeline=0000000000000000 vertices=4:dbd469cbd7fe4fb5 "
		"indices=6:39ccf7d8033c06e7 state=64x64:c6d636d26fc43878 "
		"bindings=0:cbf29ce484222325 shader=0000000000000000\n";
	te4_renderer_legacy_quad source;
	te4_renderer_triangle_quad triangle;
	te4_renderer_draw_desc draw;
	te4_renderer_command_stream *stream = NULL;
	const te4_renderer_command *command;
	char trace[256];
	uint32_t vertex;

	memset(&source, 0, sizeof(source));
	memset(&draw, 0, sizeof(draw));
	source.position[0][0] = 10.0f;
	source.position[0][1] = 20.0f;
	source.position[1][0] = 10.0f;
	source.position[1][1] = 40.0f;
	source.position[2][0] = 30.0f;
	source.position[2][1] = 40.0f;
	source.position[3][0] = 30.0f;
	source.position[3][1] = 20.0f;
	source.uv[1][1] = 1.0f;
	source.uv[2][0] = 1.0f;
	source.uv[2][1] = 1.0f;
	source.uv[3][0] = 1.0f;
	for (vertex = 0; vertex < 4; ++vertex) {
		source.color[vertex][0] = 1.0f;
		source.color[vertex][1] = 1.0f;
		source.color[vertex][2] = 1.0f;
		source.color[vertex][3] = 1.0f;
	}

	te4_renderer_legacy_quad_to_triangles(&source, &triangle);
	check(memcmp(triangle.indices, expected_indices,
		sizeof(expected_indices)) == 0,
		"legacy quad lowers to stable triangle-list indices");
	check(triangle.vertices[0].position[0] == 10.0f &&
		triangle.vertices[2].position[1] == 40.0f &&
		triangle.vertices[3].uv[0] == 1.0f,
		"quad lowering preserves position, color, and UV semantics");

	draw.vertices = triangle.vertices;
	draw.vertex_count = 4;
	draw.indices = triangle.indices;
	draw.index_count = 6;
	draw.target = te4_renderer_null_handle();
	draw.pipeline = te4_renderer_null_handle();
	check(te4_renderer_draw_state_2d(64, 64, &draw.state) ==
		TE4_RENDERER_OK,
		"2D draw state supplies deterministic viewport and projection");
	check(te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
			TE4_RENDERER_OK,
		"indexed quad draw is snapshotted into CommandStream");
	triangle.vertices[0].position[0] = -1.0f;
	draw.state.mvp.elements[12] = 99.0f;
	command = te4_renderer_command_stream_at(stream, 0);
	check(command && command->type == TE4_RENDERER_COMMAND_DRAW_INDEXED &&
		command->payload.draw.vertices[0].position[0] == 10.0f &&
		command->payload.draw.state.mvp.elements[12] == -1.0f,
		"DrawCommand owns geometry and fixed state snapshots");
	te4_renderer_command_stream_trace(stream, trace, sizeof(trace));
	check(strcmp(trace, expected_trace) == 0,
		"indexed draw trace freezes canonical geometry hashes");
	triangle.indices[5] = 4;
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
		TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_command_stream_count(stream) == 1,
		"out-of-range index is rejected without partial append");
	te4_renderer_command_stream_destroy(stream, 0);
}

static void run_texture_command_checks(void)
{
	static const char expected_trace[] =
		"0 upload-texture texture=0000000100000001 "
		"region=0,0,0:2x2x1 format=2 row=12 slice=24 "
		"bytes=20:cc927f6ee23a0f61\n";
	retire_log log;
	te4_renderer_resource_table *table = NULL;
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle texture = te4_renderer_null_handle();
	const te4_renderer_texture_desc *stored_desc;
	const te4_renderer_command *command;
	uint8_t pixels[24];
	char trace[256];
	size_t metadata_size;
	size_t required;
	uint32_t index;

	memset(&log, 0, sizeof(log));
	memset(&upload, 0, sizeof(upload));
	for (index = 0; index < sizeof(pixels); ++index)
		pixels[index] = (uint8_t)index;
	check(te4_renderer_resource_table_create(record_retirement, &log,
		&table) == TE4_RENDERER_OK &&
		te4_renderer_resource_create_with_metadata(table,
			TE4_RENDERER_RESOURCE_TEXTURE, "upload-texture", &desc,
			sizeof(desc), &texture) == TE4_RENDERER_OK,
		"upload fixture creates a texture resource with core metadata");
	desc.width = 99;
	stored_desc = (const te4_renderer_texture_desc *)
		te4_renderer_resource_metadata(table, texture, &metadata_size);
	check(stored_desc && metadata_size == sizeof(*stored_desc) &&
		stored_desc->width == 2,
		"resource table owns an immutable descriptor copy");
	check(te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_bind_resources(stream, table) ==
			TE4_RENDERER_OK,
		"upload fixture binds resource ownership to CommandStream");
	upload.texture = texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 24;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	desc = make_sampled_texture_desc();
	check(te4_renderer_texture_upload_validate(&desc, &upload,
		&required) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_append_upload_texture(stream, &upload,
			required) == TE4_RENDERER_OK,
		"upload command snapshots the exact source byte range");
	pixels[0] = 255;
	command = te4_renderer_command_stream_at(stream, 0);
	check(command &&
		command->type == TE4_RENDERER_COMMAND_UPLOAD_TEXTURE &&
		command->payload.upload_texture.pixels[0] == 0 &&
		command->payload.upload_texture.byte_count == 20,
		"queued upload is independent from modified producer memory");
	te4_renderer_command_stream_trace(stream, trace, sizeof(trace));
	check(strcmp(trace, expected_trace) == 0,
		"texture upload trace includes immutable bytes and pitch");
	check(te4_renderer_resource_ref_count(table, texture) == 2 &&
		te4_renderer_resource_release(table, texture, 4) == TE4_RENDERER_OK,
		"upload command retains texture after producer release");
	te4_renderer_command_stream_reset(stream, 5);
	check(!te4_renderer_resource_is_live(table, texture) &&
		te4_renderer_resource_collect(table, 4) == 0 &&
		te4_renderer_resource_collect(table, 5) == 1 && log.count == 1,
		"upload texture retires only after submission completion");
	te4_renderer_command_stream_destroy(stream, 5);
	te4_renderer_resource_table_destroy(table);
}

static void run_draw_resource_reference_checks(void)
{
	retire_log log;
	te4_renderer_resource_table *table = NULL;
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_vertex_2d vertex;
	uint16_t index = 0;
	te4_renderer_draw_desc draw;

	memset(&log, 0, sizeof(log));
	memset(&vertex, 0, sizeof(vertex));
	memset(&draw, 0, sizeof(draw));
	check(te4_renderer_resource_table_create(record_retirement, &log,
		&table) == TE4_RENDERER_OK &&
		te4_renderer_resource_create(table,
			TE4_RENDERER_RESOURCE_RENDER_TARGET, "draw-target",
			&target) == TE4_RENDERER_OK &&
		te4_renderer_resource_create(table,
			TE4_RENDERER_RESOURCE_PIPELINE, "draw-pipeline",
			&pipeline) == TE4_RENDERER_OK &&
		te4_renderer_resource_create(table,
			TE4_RENDERER_RESOURCE_TEXTURE, "draw-texture",
			&texture) == TE4_RENDERER_OK,
		"draw reference fixture creates resources");
	check(te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK &&
		te4_renderer_command_stream_bind_resources(stream, table) ==
			TE4_RENDERER_OK,
		"CommandStream binds a non-owning resource table");
	draw.target = target;
	draw.pipeline = pipeline;
	draw.vertices = &vertex;
	draw.vertex_count = 1;
	draw.indices = &index;
	draw.index_count = 1;
	check(te4_renderer_draw_state_2d(1, 1, &draw.state) ==
		TE4_RENDERER_OK,
		"resource-reference draw has a valid immutable draw state");
	draw.texture_binding_count = 1;
	draw.texture_bindings[0].view.texture = texture;
	draw.texture_bindings[0].view.uv_scale[0] = 1.0f;
	draw.texture_bindings[0].view.uv_scale[1] = 1.0f;
	draw.texture_bindings[0].sampler.min_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.mag_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_REPEAT;
	draw.texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_REPEAT;
	draw.texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
		TE4_RENDERER_OK,
		"DrawCommand retains target and pipeline");
	check(te4_renderer_resource_ref_count(table, target) == 2 &&
		te4_renderer_resource_ref_count(table, pipeline) == 2 &&
		te4_renderer_resource_ref_count(table, texture) == 2,
		"queued command contributes one strong reference per draw resource");
	check(te4_renderer_resource_release_owner(table, target, 3) ==
		TE4_RENDERER_OK &&
		te4_renderer_resource_release_owner(table, pipeline, 3) ==
			TE4_RENDERER_OK &&
		te4_renderer_resource_release_owner(table, texture, 3) ==
			TE4_RENDERER_OK,
		"producer can release resources immediately after append");
	check(te4_renderer_resource_is_live(table, target) &&
		te4_renderer_resource_is_live(table, pipeline) &&
		te4_renderer_resource_is_live(table, texture),
		"queued command keeps released producer resources live");
	te4_renderer_command_stream_reset(stream, 7);
	check(!te4_renderer_resource_is_live(table, target) &&
		!te4_renderer_resource_is_live(table, pipeline) &&
		!te4_renderer_resource_is_live(table, texture) &&
		te4_renderer_resource_pending_count(table) == 3,
		"stream reset releases strong refs into deferred retirement");
	check(te4_renderer_resource_collect(table, 6) == 0 && log.count == 0,
		"draw resources wait for submission completion serial");
	check(te4_renderer_resource_collect(table, 7) == 3 && log.count == 3,
		"draw resources retire after completion");
	check(log.kinds[0] == TE4_RENDERER_RESOURCE_RENDER_TARGET &&
		log.kinds[1] == TE4_RENDERER_RESOURCE_PIPELINE &&
		log.kinds[2] == TE4_RENDERER_RESOURCE_TEXTURE,
		"draw retirement preserves target, pipeline, and texture kinds");
	te4_renderer_command_stream_destroy(stream, 7);
	te4_renderer_resource_table_destroy(table);
}

static void run_resource_lifetime_checks(void)
{
	char texture_label[] = "map-atlas";
	retire_log log;
	te4_renderer_resource_table *table = NULL;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle replacement = te4_renderer_null_handle();
	te4_renderer_handle live_sampler = te4_renderer_null_handle();
	uint32_t original_slot;
	uint32_t original_generation;

	memset(&log, 0, sizeof(log));
	check(te4_renderer_resource_table_create(record_retirement, &log,
		&table) == TE4_RENDERER_OK,
		"resource table is created");
	check(te4_renderer_resource_create(table, TE4_RENDERER_RESOURCE_TEXTURE,
		texture_label, &texture) == TE4_RENDERER_OK,
		"resource allocation returns a live handle");
	texture_label[0] = 'X';
	check(strcmp(te4_renderer_resource_debug_label(table, texture),
		"map-atlas") == 0,
		"resource table owns its debug label");
	check(te4_renderer_resource_ref_count(table, texture) == 1,
		"new resource starts with one caller reference");
	check(te4_renderer_resource_retain(table, texture) == TE4_RENDERER_OK &&
		te4_renderer_resource_ref_count(table, texture) == 2,
		"resource retain adds a strong reference");
	check(te4_renderer_resource_release_owner(table, texture, 5) ==
		TE4_RENDERER_OK &&
		te4_renderer_resource_ref_count(table, texture) == 1 &&
		te4_renderer_resource_is_live(table, texture) &&
		te4_renderer_resource_kind_of(table, texture) == 0,
		"owner release leaves an internal retained resource live but invalidates public use");
	check(te4_renderer_resource_release_owner(table, texture, 5) ==
		TE4_RENDERER_INVALID_HANDLE &&
		te4_renderer_resource_ref_count(table, texture) == 1,
		"owner reference cannot be consumed twice while internal refs remain");
	check(te4_renderer_resource_release(table, texture, 5) ==
		TE4_RENDERER_OK &&
		!te4_renderer_resource_is_live(table, texture),
		"last internal release retires the logical resource immediately");
	check(te4_renderer_resource_pending_count(table) == 1 && log.count == 0,
		"backend retirement waits for completion");
	check(te4_renderer_resource_retain(table, texture) ==
		TE4_RENDERER_INVALID_HANDLE,
		"retired handle cannot be resurrected");
	check(te4_renderer_resource_collect(table, 4) == 0 && log.count == 0,
		"collection before completion keeps resource pending");
	original_slot = te4_renderer_handle_slot(texture);
	original_generation = te4_renderer_handle_generation(texture);
	check(te4_renderer_resource_collect(table, 5) == 1 && log.count == 1,
		"collection at completion retires backend resource");
	check(te4_renderer_handle_equal(log.handles[0], texture) &&
		log.kinds[0] == TE4_RENDERER_RESOURCE_TEXTURE &&
		strcmp(log.labels[0], "map-atlas") == 0,
		"retirement callback receives stable identity and label");
	check(te4_renderer_resource_pending_count(table) == 0,
		"collected resource leaves no pending retirement");

	check(te4_renderer_resource_create(table, TE4_RENDERER_RESOURCE_BUFFER,
		NULL, &replacement) == TE4_RENDERER_OK,
		"collected slot can be reused");
	check(te4_renderer_handle_slot(replacement) == original_slot &&
		te4_renderer_handle_generation(replacement) ==
			original_generation + 1,
		"slot reuse increments generation");
	check(!te4_renderer_handle_equal(texture, replacement) &&
		te4_renderer_resource_retain(table, texture) ==
			TE4_RENDERER_INVALID_HANDLE,
		"stale handle cannot alias replacement resource");
	check(strcmp(te4_renderer_resource_debug_label(table, replacement),
		"resource") == 0,
		"missing label receives deterministic default");
	check(te4_renderer_resource_release_owner(table, replacement, 9) ==
		TE4_RENDERER_OK,
		"replacement enters deferred retirement");
	check(te4_renderer_resource_create(table, TE4_RENDERER_RESOURCE_SAMPLER,
		"live-sampler", &live_sampler) == TE4_RENDERER_OK,
		"table can hold another live resource");
	te4_renderer_resource_table_destroy(table);
	check(log.count == 3,
		"forced table shutdown retires pending and live resources once");
	check(log.kinds[1] == TE4_RENDERER_RESOURCE_BUFFER &&
		log.kinds[2] == TE4_RENDERER_RESOURCE_SAMPLER,
		"forced shutdown preserves resource kinds");
}

static void run_frame_prefix_checks(void)
{
	static const uint16_t indices[3] = { 0, 1, 2 };
	static const char name[] = "frame-prefix-mock";
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE, {0, 0, 0, 1}, TE4_RENDERER_TRUE, 1.0f
	};
	te4_renderer_handle offscreen = te4_renderer_null_handle();
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_pipeline_desc pipeline_desc = make_vertex_color_pipeline(
		TE4_RENDERER_TRUE, TE4_RENDERER_FALSE);
	te4_renderer_frame_desc frame = { 70, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	mock.target_signature = pipeline_desc.target;
	mock.window_target_width = 16u;
	mock.window_target_height = 16u;
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	vertices[0].position[0] = 2.0f;
	vertices[1].position[0] = 8.0f;
	vertices[2].position[1] = 8.0f;
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(16, 16, &draw.state) ==
		TE4_RENDERER_OK,
		"context draw fixture creates a complete 2D state snapshot");
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"draw fixture creates a RendererContext");
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"solid-quad", &pipeline, &error) == TE4_RENDERER_OK &&
		mock.create_pipeline_count == 1 &&
		!te4_renderer_handle_is_null(pipeline),
		"logical pipeline creation allocates one opaque backend resource");
	draw.pipeline = pipeline;
	check(te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) == TE4_RENDERER_OK &&
		mock.begin_pass_count == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.pass_history_count == 1 && mock.command_order_count == 3 &&
		memcmp(mock.command_order, "BDE", 3) == 0 &&
		mock.last_pass.color_load == TE4_RENDERER_CLEAR &&
		mock.last_pass.depth_load == TE4_RENDERER_CLEAR,
		"deferred color and depth clear share one window pass with the first draw");

	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.pass_history_count == 2 && mock.last_pass.color_load == TE4_RENDERER_CLEAR &&
		te4_renderer_context_draw_indexed(context, &draw, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.pass_history_count == 3 && mock.last_pass.color_load == TE4_RENDERER_LOAD &&
		mock.last_pass.depth_load == TE4_RENDERER_LOAD,
		"explicit native prefix flush executes clear before a separate LOAD draw");

	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, NULL, 0,
			NULL, 0, 0, &offscreen, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, offscreen, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.pass_history_count == 6 && mock.readback_texture_count == 0 &&
		te4_renderer_handle_is_null(mock.pass_history[3].target) &&
		mock.pass_history[3].color_load == TE4_RENDERER_CLEAR &&
		!te4_renderer_handle_is_null(mock.pass_history[4].target) &&
		mock.pass_history[4].color_load == TE4_RENDERER_CLEAR &&
		te4_renderer_handle_is_null(mock.pass_history[5].target) &&
		mock.pass_history[5].color_load == TE4_RENDERER_LOAD,
		"offscreen work separates the window clear from the subsequent LOAD draw");

	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.pass_history_count == 7 && mock.last_pass.color_load == TE4_RENDERER_CLEAR &&
		mock.draw_count == 3 && mock.end_count == 4,
		"clear-only non-present frame still executes its window pass");
	check(te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
		TE4_RENDERER_OK, "prefix checks release the window pipeline");
	te4_renderer_context_destroy(context);
}

static void run_context_draw_checks(void)
{
	static const uint16_t indices[3] = { 0, 1, 2 };
	static const char name[] = "draw-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_pipeline_desc pipeline_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_TRUE);
	te4_renderer_frame_desc frame = { 70, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 16u;
	mock.window_target_height = 16u;
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	vertices[0].position[0] = 2.0f;
	vertices[1].position[0] = 8.0f;
	vertices[2].position[1] = 8.0f;
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(16, 16, &draw.state) ==
		TE4_RENDERER_OK,
		"context draw fixture creates a complete 2D state snapshot");
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"draw fixture creates a RendererContext");
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"solid-quad", &pipeline, &error) == TE4_RENDERER_OK &&
		mock.create_pipeline_count == 1 &&
		!te4_renderer_handle_is_null(pipeline),
		"logical pipeline creation allocates one opaque backend resource");
	check(mock.last_pipeline_key.requested_depth_test &&
		!mock.last_pipeline_key.effective_depth_test,
		"backend receives target-aware effective depth state");
	draw.pipeline = pipeline;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"context rejects draw commands outside a frame");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK,
		"active frame accepts an indexed draw with a live pipeline");
	vertices[0].position[0] = 99.0f;
	draw.state.mvp.elements[12] = 77.0f;
	check(te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"queued draw retains a pipeline after producer release");
	check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.draw_count == 1 && mock.last_draw_first_x == 2.0f &&
		mock.last_draw_state.mvp.elements[12] == -1.0f,
		"backend executes the immutable geometry and draw-state snapshot");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"submitted command keeps resources until its stream is reset");
	frame.sequence = 71;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 1,
		"next frame reset retires pipeline after backend completion");
	check(te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
		TE4_RENDERER_INVALID_HANDLE,
		"retired pipeline generation cannot be released twice");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"draw fixture closes the retirement frame");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"context shutdown does not double-destroy collected resources");
}

static void run_context_render_target_checks(void)
{
	static const uint16_t indices[3] = { 0, 1, 2 };
	static const char name[] = "render-target-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc texture_desc = make_sampled_texture_desc();
	te4_renderer_render_target_desc target_desc;
	te4_renderer_render_target_info target_info;
	te4_renderer_pipeline_desc window_pipeline_desc =
		make_vertex_color_pipeline(TE4_RENDERER_TRUE,
			TE4_RENDERER_FALSE);
	te4_renderer_pipeline_desc target_pipeline_desc =
		make_vertex_color_pipeline(TE4_RENDERER_FALSE,
			TE4_RENDERER_FALSE);
	te4_renderer_pass_desc pass;
	te4_renderer_clear_desc clear;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_frame_desc frame = { 90, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_handle window_pipeline = te4_renderer_null_handle();
	te4_renderer_handle target_pipeline = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t destination[48];

	memset(&mock, 0, sizeof(mock));
	memset(&target_desc, 0, sizeof(target_desc));
	memset(&target_info, 0, sizeof(target_info));
	memset(&pass, 0, sizeof(pass));
	memset(&clear, 0, sizeof(clear));
	memset(&readback, 0, sizeof(readback));
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	memset(destination, 0xee, sizeof(destination));
	mock.target_signature = window_pipeline_desc.target;
	texture_desc.width = 4;
	texture_desc.height = 3;
	texture_desc.usage |= TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;

	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"offscreen-color", &texture, &error) == TE4_RENDERER_OK,
		"RenderTarget fixture creates one color-target Texture");
	target_desc.color_texture = texture;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"offscreen-target", &target, &error) == TE4_RENDERER_OK &&
		mock.create_render_target_count == 1 &&
		te4_renderer_context_render_target_info(context, target,
			&target_info) == TE4_RENDERER_OK &&
		target_info.extent.width == 4 && target_info.extent.height == 3 &&
		!target_info.signature.has_depth &&
		te4_renderer_handle_equal(target_info.attachments.color_texture,
			texture),
		"RenderTarget resolves immutable extent, signature, and attachment ownership");
	check(te4_renderer_context_create_pipeline(context,
		&window_pipeline_desc, "window-signature", &window_pipeline,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context,
			&target_pipeline_desc, "target-signature", &target_pipeline,
			&error) == TE4_RENDERER_OK,
		"fixture creates distinct window and depthless target pipelines");

	vertices[0].position[0] = 0.0f;
	vertices[0].position[1] = 0.0f;
	vertices[1].position[0] = 4.0f;
	vertices[1].position[1] = 0.0f;
	vertices[2].position[0] = 0.0f;
	vertices[2].position[1] = 3.0f;
	draw.target = target;
	draw.pipeline = target_pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(4, 3, &draw.state) ==
		TE4_RENDERER_OK,
		"RenderTarget fixture creates top-left draw state for its extent");
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"non-window draws cannot escape an explicit render pass");

	pass.target = target;
	pass.extent.width = 4;
	pass.extent.height = 3;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.clear_color.r = 0.25f;
	pass.clear_color.g = 0.5f;
	pass.clear_color.b = 0.75f;
	pass.clear_color.a = 1.0f;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"begin_pass requires a frame");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK,
		"RenderTarget fixture begins a non-present frame");
	pass.depth_load = TE4_RENDERER_CLEAR;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"depthless RenderTarget rejects depth load/store emulation");
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_OK,
		"valid color-only pass records without immediate backend work");
	pass.clear_color.r = 1.0f;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"Renderer Core rejects nested passes");

	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.a = 1.0f;
	readback.texture = texture;
	readback.region.width = 4;
	readback.region.height = 3;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 16;
	readback.slice_pitch = sizeof(destination);
	readback.pixels = destination;
	readback.byte_count = sizeof(destination);
	check(te4_renderer_context_clear(context, &clear, &error) ==
		TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_end_frame(context, &error) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_destroy_render_target(context, target, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"active pass blocks implicit clear, frame end, and target destruction");

	draw.target = te4_renderer_null_handle();
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"draw target must equal the active pass target");
	draw.target = target;
	draw.pipeline = window_pipeline;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"Pipeline target signature must equal the pass signature");
	draw.pipeline = target_pipeline;
	draw.state.target_extent.width = 3;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"draw extent must equal the pass extent");
	check(te4_renderer_draw_state_2d(4, 3, &draw.state) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK,
		"matching immutable draw records between begin/end pass commands");
	vertices[0].position[0] = 99.0f;
	check(te4_renderer_context_end_pass(context, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"end_pass cannot close a pass twice");
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_OK &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "BDER", 4) == 0 &&
		mock.begin_pass_count == 1 && mock.end_pass_count == 1 &&
		mock.last_pass.clear_color.r == 0.25f &&
		mock.last_draw_first_x == 0.0f &&
		te4_renderer_handle_equal(mock.last_draw_target, target) &&
		destination[0] == 0 && destination[47] == 47,
		"readback is an after-pass barrier over immutable B-D-E-R order");

	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_render_target(context, target, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, window_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, target_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 1 &&
		mock.destroy_resource_kinds[0] == TE4_RENDERER_RESOURCE_PIPELINE,
		"submitted pass references retain target, attachment, and used pipeline");
	frame.sequence = 91;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 3 &&
		mock.destroy_resource_kinds[1] ==
			TE4_RENDERER_RESOURCE_RENDER_TARGET &&
		mock.destroy_resource_kinds[2] == TE4_RENDERER_RESOURCE_PIPELINE,
		"stream reset retires RenderTarget before releasing its attachment");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 4 &&
		mock.destroy_resource_kinds[3] == TE4_RENDERER_RESOURCE_TEXTURE,
		"attachment Texture retires only after its owning RenderTarget");
	check(te4_renderer_context_destroy_render_target(context, target,
		&error) == TE4_RENDERER_INVALID_HANDLE,
		"retired RenderTarget generation cannot be destroyed twice");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 4,
		"RenderTarget context teardown performs no duplicate retirement");
}

static void run_context_depth_render_target_checks(void)
{
	static const char name[] = "depth-render-target-mock";
	static const uint16_t indices[3] = { 0, 1, 2 };
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc color_desc = make_sampled_texture_desc();
	te4_renderer_texture_desc depth_desc;
	te4_renderer_texture_desc bad_depth_desc;
	te4_renderer_render_target_desc target_desc;
	te4_renderer_render_target_info target_info;
	te4_renderer_pipeline_desc depthless_pipe_desc =
		make_vertex_color_pipeline(TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_pipeline_desc depth_pipe_desc =
		make_vertex_color_pipeline(TE4_RENDERER_TRUE, TE4_RENDERER_TRUE);
	te4_renderer_pass_desc pass;
	te4_renderer_frame_desc frame = { 100, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle color_tex = te4_renderer_null_handle();
	te4_renderer_handle color_tex2 = te4_renderer_null_handle();
	te4_renderer_handle depth_tex = te4_renderer_null_handle();
	te4_renderer_handle bad_depth_tex = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_handle depthless_pipe = te4_renderer_null_handle();
	te4_renderer_handle depth_pipe = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[64];

	memset(&mock, 0, sizeof(mock));
	memset(&depth_desc, 0, sizeof(depth_desc));
	memset(&target_desc, 0, sizeof(target_desc));
	memset(&target_info, 0, sizeof(target_info));
	memset(&pass, 0, sizeof(pass));
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	memset(&upload, 0, sizeof(upload));
	memset(pixels, 0, sizeof(pixels));

	color_desc.width = 4;
	color_desc.height = 4;
	color_desc.usage = TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET |
		TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	depth_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	depth_desc.width = 4;
	depth_desc.height = 4;
	depth_desc.depth = 1;
	depth_desc.format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	depth_desc.usage = TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET;
	bad_depth_desc = depth_desc;
	bad_depth_desc.width = 2;

	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &color_desc,
			"depth-rt-color", &color_tex, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &color_desc,
			"depth-rt-color2", &color_tex2, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &depth_desc,
			"depth-rt-depth", &depth_tex, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &bad_depth_desc,
			"depth-rt-depth-small", &bad_depth_tex, &error) == TE4_RENDERER_OK,
		"depth RenderTarget fixture creates color and depth Textures");

	upload.texture = depth_tex;
	upload.region.width = 4;
	upload.region.height = 4;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 16;
	upload.slice_pitch = 64;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"context rejects uploading bytes to a depth-target Texture");

	target_desc.color_texture = color_tex;
	target_desc.depth_texture = color_tex;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"same-tex", &target, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"RenderTarget rejects using the same Texture as color and depth");
	target_desc.depth_texture = color_tex2;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"color-as-depth", &target, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"RenderTarget rejects a color Texture as its depth attachment");
	target_desc.color_texture = depth_tex;
	target_desc.depth_texture = te4_renderer_null_handle();
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"depth-as-color", &target, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"RenderTarget rejects a depth Texture as its color attachment");
	target_desc.color_texture = color_tex;
	target_desc.depth_texture = bad_depth_tex;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"size-mismatch", &target, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"RenderTarget rejects mismatched depth attachment dimensions");

	mock.create_render_target_status = TE4_RENDERER_BACKEND_FAILURE;
	target_desc.depth_texture = depth_tex;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"backend-fail", &target, &error) == TE4_RENDERER_BACKEND_FAILURE &&
		te4_renderer_handle_is_null(target),
		"RenderTarget backend failure leaves output handle null");
	mock.create_render_target_status = TE4_RENDERER_OK;

	check(te4_renderer_context_create_render_target(context, &target_desc,
		"depth-rt", &target, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_render_target_info(context, target,
			&target_info) == TE4_RENDERER_OK &&
		target_info.signature.has_depth == TE4_RENDERER_TRUE &&
		target_info.signature.depth_format ==
			TE4_RENDERER_FORMAT_DEPTH24_UNORM &&
		te4_renderer_handle_equal(target_info.attachments.depth_texture,
			depth_tex),
		"depth RenderTarget records matching depth attachment and signature");

	check(te4_renderer_context_create_pipeline(context, &depthless_pipe_desc,
		"depthless", &depthless_pipe, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context, &depth_pipe_desc,
			"depth-pipe", &depth_pipe, &error) == TE4_RENDERER_OK,
		"depth RenderTarget fixture creates depthless and depth pipelines");

	vertices[1].position[0] = 4.0f;
	vertices[2].position[1] = 4.0f;
	draw.target = target;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(4, 4, &draw.state) == TE4_RENDERER_OK,
		"depth RenderTarget fixture creates 2D draw state");

	pass.target = target;
	pass.extent.width = 4;
	pass.extent.height = 4;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.depth_load = TE4_RENDERER_CLEAR;
	pass.depth_store = TE4_RENDERER_STORE;
	pass.clear_depth = 1.0f;

	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &pass, &error) ==
			TE4_RENDERER_OK,
		"depth RenderTarget accepts CLEAR/STORE depth pass actions");
	draw.pipeline = depthless_pipe;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"depth RenderTarget rejects a depthless pipeline");
	draw.pipeline = depth_pipe;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK,
		"depth RenderTarget accepts a matching depth pipeline draw");

	pass.color_load = TE4_RENDERER_LOAD;
	pass.depth_load = TE4_RENDERER_LOAD;
	pass.depth_store = TE4_RENDERER_DISCARD;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"depth RenderTarget accepts LOAD/DISCARD depth pass actions");

	check(te4_renderer_context_destroy_texture(context, depth_tex, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, color_tex, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, color_tex2, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, bad_depth_tex, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, depthless_pipe, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, depth_pipe, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_render_target(context, target, &error) ==
			TE4_RENDERER_OK,
		"depth RenderTarget and attachments destroy cleanly");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 7,
		"depth RenderTarget teardown retires all 7 resources with no leaks");
}

static void init_map_layers(te4_renderer_legacy_map_layer layers[2],
	te4_renderer_handle source_a, te4_renderer_handle source_b)
{
	uint32_t index;

	for (index = 0; index < 2; ++index) {
		layers[index].texture.logical_unit = 0;
		layers[index].texture.view.texture = index == 0 ? source_a : source_b;
		layers[index].texture.view.uv_scale[0] = 1.0f;
		layers[index].texture.view.uv_scale[1] = 1.0f;
		layers[index].texture.sampler.min_filter =
			TE4_RENDERER_FILTER_LINEAR;
		layers[index].texture.sampler.mag_filter =
			TE4_RENDERER_FILTER_LINEAR;
		layers[index].texture.sampler.address_u =
			TE4_RENDERER_ADDRESS_REPEAT;
		layers[index].texture.sampler.address_v =
			TE4_RENDERER_ADDRESS_REPEAT;
		layers[index].texture.sampler.address_w =
			TE4_RENDERER_ADDRESS_REPEAT;
		layers[index].u1 = 1.0f;
		layers[index].v1 = 1.0f;
	}
	layers[1].u0 = 0.25f;
	layers[1].v0 = 0.5f;
}

static void run_producer_resize_checks(int outline, int request_pixels)
{
	mock_backend mock = {0};
	te4_renderer_backend_vtable vtable = make_vtable("producer-resize");
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_fbo_companion *companion = NULL;
	te4_renderer_legacy_fbo_view view = {0};
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_handle source = te4_renderer_null_handle();
	te4_renderer_legacy_map_layer layers[2] = {0};
	te4_renderer_frame_desc frame = { 1, TE4_RENDERER_FALSE };
	te4_renderer_clear_desc clear = { TE4_RENDERER_TRUE, {0, 0, 0, 1},
		TE4_RENDERER_FALSE, 1 };
	te4_renderer_pass_desc parent = {0};
	te4_renderer_error error;
	uint8_t storage[48];
	void *pixels = request_pixels ? storage : NULL;
	int owner = 0;
	int attempt;

	mock.window_target_width = 8;
	mock.window_target_height = 6;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &desc, "source", &source,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(companion, &owner, 4, 3, 1,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_lookup(companion, &owner, &view),
		"resize fixture creates a source and a parent color target");
	parent.target = view.target;
	parent.extent.width = 4;
	parent.extent.height = 3;
	parent.color_load = TE4_RENDERER_CLEAR;
	parent.color_store = TE4_RENDERER_STORE;
	parent.depth_load = TE4_RENDERER_DONT_CARE;
	parent.depth_store = TE4_RENDERER_DISCARD;
	parent.clear_depth = 1;

	/* First abort before any work, retry unchanged, then resize after a
	 * committed window prefix. The last case must fail closed. */
	for (attempt = 0; attempt < 3; ++attempt, ++frame.sequence) {
		te4_renderer_handle output = source;
		te4_renderer_handle sampled = te4_renderer_null_handle();
		te4_renderer_status status;

		init_map_layers(layers, source, source);
		memset(storage, 0xa5, sizeof(storage));
		check(te4_renderer_context_begin_frame(context, &frame, &error) ==
				TE4_RENDERER_OK &&
			te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
			mock.abort_count == (attempt != 0), "queue the frame prefix");
		if (attempt == 2) {
			te4_renderer_texture_binding alias;
			/* Sampling generations become visible before the alias draw.
			 * No retry may reuse such a generation after a resize. */
			check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
				te4_renderer_legacy_fbo_companion_set_authoritative(companion,
					&owner, TE4_RENDERER_TRUE, &error) == TE4_RENDERER_OK &&
				te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
					companion, &owner, 0, &alias, &error) == TE4_RENDERER_OK &&
				!te4_renderer_handle_is_null(alias.view.texture) &&
				mock.draw_count == 3 && mock.begin_pass_count == 5,
				"window prefix executes before publication of a queued sampling alias");
		}
		check(te4_renderer_context_begin_pass(context, &parent, &error) ==
			TE4_RENDERER_OK, "producer starts inside a parent pass");
		if (attempt != 1) ++mock.window_target_width;
		status = outline ?
			te4_renderer_legacy_texture_outline_to_rgba(context, 4, 3,
				&layers[0].texture, 1, 1, 0, 0, 0, 1, pixels, 16,
				sizeof(storage), &output, &error) :
			te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 2,
				pixels, 16, sizeof(storage), &output, &error);
		if (attempt != 1) {
			check(status == TE4_RENDERER_TARGET_CHANGED &&
				te4_renderer_handle_is_null(output) && storage[0] == 0xa5 &&
				mock.abort_count == 1 && !te4_renderer_context_is_frame_active(context) &&
				!!te4_renderer_context_is_failed(context) == (attempt == 2) &&
				mock.end_count == (attempt == 2) &&
				mock.draw_count == (attempt == 2 ? 3 : 0) &&
				mock.readback_texture_count == (attempt == 2 ? request_pixels : 0),
				"resize never publishes a texture or pixels and only aborts before work");
			continue;
		}
		check(status == TE4_RENDERER_OK && !te4_renderer_handle_is_null(output) &&
			mock.draw_count == 2 && mock.readback_texture_count == request_pixels &&
			(!request_pixels || (storage[0] == 0 && storage[47] == 47)) &&
			mock.begin_pass_count == 3 && mock.end_pass_count == 3 &&
			mock.end_count == 0 && te4_renderer_context_is_frame_active(context),
			"retry executes window, parent and producer before transferring output");
		layers[0].texture.view.texture = output;
		check(te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 1,
				NULL, 0, 0, &sampled, &error) == TE4_RENDERER_OK &&
			mock.draw_count == 3 && mock.readback_texture_count == request_pixels &&
			mock.last_draw_binding_count == 1 &&
			te4_renderer_handle_equal(mock.last_draw_binding.view.texture, output) &&
			te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK &&
			te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
			mock.end_count == 1 && mock.begin_pass_count == 4 && mock.end_pass_count == 4 &&
			te4_renderer_context_destroy_texture(context, output, &error) ==
				TE4_RENDERER_OK &&
			te4_renderer_context_destroy_texture(context, sampled, &error) ==
				TE4_RENDERER_OK,
			"retry output feeds a second draw and the restored parent closes once");
	}
	te4_renderer_legacy_fbo_companion_destroy(companion);
	check(te4_renderer_context_destroy_texture(context, source, &error) ==
		TE4_RENDERER_OK, "release resize fixture source");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 18,
		"resize teardown retires source, parent, sampling alias and four producer resource sets");
}

static void run_texture_only_checks(void)
{
	static const char name[] = "legacy-map-target-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc source_desc = make_sampled_texture_desc();
	te4_renderer_legacy_map_layer layers[2];
	te4_renderer_frame_desc frame = { 1, TE4_RENDERER_FALSE };
	te4_renderer_handle source_a = te4_renderer_null_handle();
	te4_renderer_handle source_b = te4_renderer_null_handle();
	te4_renderer_handle result_texture = te4_renderer_null_handle();
	te4_renderer_handle outline = te4_renderer_null_handle();
	te4_renderer_texture_readback_desc readback = {0};
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[48];

	memset(&mock, 0, sizeof(mock));
	memset(layers, 0, sizeof(layers));
	memset(pixels, 0xa5, sizeof(pixels));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"map-layer-a", &source_a, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"map-layer-b", &source_b, &error) == TE4_RENDERER_OK,
		"legacy map producer fixture creates two resolved source Textures");
	init_map_layers(layers, source_a, source_b);
	check(te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 2,
			NULL, 0, 0, NULL, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_legacy_texture_outline_to_rgba(context, 4, 3,
			&layers[0].texture, 1, 1, 0, 0, 0, 1, NULL, 0, 0, NULL,
			&error) == TE4_RENDERER_INVALID_ARGUMENT,
		"both producers require at least one output");
	result_texture = source_a;
	check(te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 2,
			pixels, 15, sizeof(pixels), &result_texture, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_handle_is_null(result_texture) &&
		te4_renderer_legacy_texture_outline_to_rgba(context, 4, 3,
			&layers[0].texture, 1, 1, 0, 0, 0, 1, pixels, 16, 47, &outline,
			&error) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 2,
			pixels, SIZE_MAX, SIZE_MAX, NULL, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		mock.begin_count == 0 && mock.create_texture_count == 2,
		"texture output never relaxes pixel pitch, capacity or overflow checks");
	check(te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, layers, 2,
			NULL, 0, 0, &result_texture, &error) == TE4_RENDERER_OK &&
		!te4_renderer_handle_is_null(result_texture) &&
		mock.begin_count == 1 && mock.end_count == 1 &&
		mock.readback_texture_count == 0 && mock.draw_count == 2 &&
		!te4_renderer_context_is_frame_active(context),
		"idle texture-only map submits its own frame without observation");
	layers[0].texture.view.texture = result_texture;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.draw_count == 2 && mock.readback_texture_count == 0 &&
		te4_renderer_legacy_texture_outline_to_rgba(context, 4, 3,
			&layers[0].texture, 1, 1, 0, 0, 0, 1, NULL, 0, 0, &outline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, result_texture,
			&error) == TE4_RENDERER_OK &&
		mock.draw_count == 4 && mock.readback_texture_count == 0 &&
		mock.end_count == 1 && te4_renderer_context_is_frame_active(context),
		"outline executes both draws before handoff without ending the frame");
	readback.texture = outline;
	readback.region.width = 4;
	readback.region.height = 3;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 16;
	readback.slice_pitch = readback.byte_count = sizeof(pixels);
	readback.pixels = pixels;
	check(te4_renderer_context_readback_texture(context, &readback, &error) ==
			TE4_RENDERER_OK && mock.readback_texture_count == 1 &&
		mock.command_order_count == 9 &&
		memcmp(mock.command_order, "BDDEBDDER", 9) == 0 &&
		pixels[0] == 0 && pixels[47] == 47 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"later pixel request observes the outline once without replaying its draws");
	check(te4_renderer_context_destroy_texture(context, outline, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, source_a, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, source_b, &error) ==
			TE4_RENDERER_OK, "texture-only callers release owned textures");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 8,
		"two targets, two pipelines and four textures retire exactly once");

	memset(&mock, 0, sizeof(mock));
	context = NULL;
	mock.begin_pass_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_map_layers_to_rgba(context, 4, 3, NULL, 0,
			NULL, 0, 0, &result_texture, &error) == TE4_RENDERER_BACKEND_FAILURE &&
		te4_renderer_handle_is_null(result_texture) &&
		te4_renderer_context_is_failed(context) && mock.end_count == 0 &&
		mock.readback_texture_count == 0,
		"failed idle submission transfers no destination and never presents");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 2,
		"failed clear-only producer retires its target and texture");
}

static void run_legacy_map_target_checks(void)
{
	static const char name[] = "legacy-map-target-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc source_desc = make_sampled_texture_desc();
	te4_renderer_legacy_map_layer layers[2];
	te4_renderer_frame_desc frame = { 1, TE4_RENDERER_FALSE };
	te4_renderer_handle source_a = te4_renderer_null_handle();
	te4_renderer_handle source_b = te4_renderer_null_handle();
	te4_renderer_handle result_texture = te4_renderer_null_handle();
	te4_renderer_texture_desc result_desc;
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[48];

	memset(&mock, 0, sizeof(mock));
	memset(layers, 0, sizeof(layers));
	memset(pixels, 0xa5, sizeof(pixels));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"map-layer-a", &source_a, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"map-layer-b", &source_b, &error) == TE4_RENDERER_OK,
		"legacy map producer fixture creates two resolved source Textures");
	init_map_layers(layers, source_a, source_b);
	check(te4_renderer_legacy_map_layers_to_rgba(context, 4, 3,
		layers, 2, pixels, 16, sizeof(pixels), &result_texture, &error) ==
			TE4_RENDERER_OK &&
		!te4_renderer_context_is_frame_active(context),
		"legacy map producer owns a non-present frame while called idle");
	check(mock.begin_count == 1 && mock.end_count == 1 &&
		mock.create_texture_count == 3 &&
		mock.create_render_target_count == 1 &&
		mock.create_pipeline_count == 1 && mock.draw_count == 2 &&
		mock.begin_pass_count == 1 && mock.end_pass_count == 1 &&
		mock.readback_texture_count == 1 &&
		mock.command_order_count == 5 &&
		memcmp(mock.command_order, "BDDER", 5) == 0,
		"legacy map producer executes transparent pass, ordered layers, and readback");
	check(mock.last_pipeline_key.blend_mode == TE4_RENDERER_BLEND_NORMAL &&
		!mock.last_pipeline_key.target.has_depth &&
		mock.last_pass.color_load == TE4_RENDERER_CLEAR &&
		mock.last_pass.clear_color.a == 0.0f &&
		pixels[0] == 0 && pixels[47] == 47,
		"legacy map target uses normal alpha, no depth, transparent clear, and caller storage");
	check(!te4_renderer_handle_is_null(result_texture) &&
		te4_renderer_context_get_texture_desc(context, result_texture,
			&result_desc, &error) == TE4_RENDERER_OK &&
		(result_desc.usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) != 0 &&
		(result_desc.usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC) != 0 &&
		(result_desc.usage & TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST) != 0,
		"legacy map producer can transfer its sampled readback-capable destination Texture");
	check(te4_renderer_context_destroy_texture(context, result_texture,
		&error) == TE4_RENDERER_OK,
		"caller releases the transferred map destination exactly once");

	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"a completion frame retires transient map resources in dependency order");
	check(te4_renderer_context_destroy_texture(context, source_a, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, source_b, &error) ==
			TE4_RENDERER_OK && mock.destroy_resource_count == 5,
		"map producer releases one target, pipeline, transient texture, and both sources exactly once");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 5,
		"legacy map producer leaves no backend resource at context teardown");
}

static void run_legacy_map_custom_shader_checks(void)
{
	static const char name[] = "legacy-map-custom-shader-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex; "
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_shader_companion *companion = NULL;
	te4_renderer_legacy_shader_program *shader = NULL;
	te4_renderer_legacy_shader_draw_scope *scope = NULL;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_legacy_shader_program_desc shader_desc;
	te4_renderer_shader_symbol_desc sampler_symbol;
	te4_renderer_texture_desc source_desc = make_sampled_texture_desc();
	te4_renderer_legacy_map_layer layer;
	te4_renderer_handle source = te4_renderer_null_handle();
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle result = te4_renderer_null_handle();
	te4_renderer_error error;
	uint8_t pixels[16];
	uint32_t logical_unit = 0;
	int draw_count;
	int create_texture_count;

	memset(&mock, 0, sizeof(mock));
	memset(&sampler_symbol, 0, sizeof(sampler_symbol));
	sampler_symbol.name = "tex";
	sampler_symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	sampler_symbol.array_length = 1;
	sampler_symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&shader_desc, 0, sizeof(shader_desc));
	shader_desc.debug_label = "legacy-map-custom";
	shader_desc.fragment_source_name = "legacy-map-custom.frag";
	shader_desc.fragment_source = fragment_source;
	shader_desc.fragment_source_size = strlen(fragment_source);
	shader_desc.symbols = &sampler_symbol;
	shader_desc.symbol_count = 1;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context, &companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"map-custom-source", &source, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_create(&shader_desc, &shader) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(shader,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1,
			&logical_unit, 1) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_begin_draw_scope(companion,
			shader, NULL, 0, &scope, &program, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_snapshot_active(companion,
			program, &payload) == TE4_RENDERER_OK,
		"custom map fixture resolves one draw-local Shader payload");
	memset(&layer, 0, sizeof(layer));
	layer.texture.logical_unit = 0;
	layer.texture.view.texture = source;
	layer.texture.view.uv_scale[0] = 1.0f;
	layer.texture.view.uv_scale[1] = 1.0f;
	layer.texture.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	layer.texture.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	layer.texture.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	layer.texture.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	layer.texture.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	layer.shader_program = program;
	layer.shader_payload = payload;
	layer.custom_texture_binding_count = 1;
	layer.u1 = 1.0f;
	layer.v1 = 1.0f;
	memset(pixels, 0xa5, sizeof(pixels));
	check(te4_renderer_legacy_map_layers_to_rgba(context, 2, 2, &layer, 1,
		pixels, 8, sizeof(pixels), &result, &error) == TE4_RENDERER_OK &&
		!te4_renderer_context_is_frame_active(context),
		"custom map layer executes through the synchronous Renderer helper");
	check(mock.create_shader_program_count == 1 &&
		mock.create_pipeline_count == 1 && mock.draw_count == 1 &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "BDER", 4) == 0 &&
		te4_renderer_handle_equal(mock.last_pipeline_key.shader_program,
			program) &&
		mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_NONE &&
		mock.last_draw_shader_hash ==
			te4_renderer_shader_draw_payload_hash(payload) &&
		mock.last_draw_binding_count == 1 &&
		mock.last_draw_binding.logical_unit == 0,
		"custom map draw uses the exact program, payload, binding, and B-D-E-R order");
	draw_count = mock.draw_count;
	create_texture_count = mock.create_texture_count;
	layer.custom_texture_binding_count = 2;
	check(te4_renderer_legacy_map_layers_to_rgba(context, 2, 2, &layer, 1,
		pixels, 8, sizeof(pixels), NULL, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		mock.draw_count == draw_count &&
		mock.create_texture_count == create_texture_count,
		"invalid custom map binding shape is rejected before resources or commands");
	layer.custom_texture_binding_count = 1;
	layer.optional_custom_shader = TE4_RENDERER_TRUE;
	mock.custom_pipeline_status = TE4_RENDERER_PIPELINE_REJECTED;
	check(te4_renderer_legacy_map_layers_to_rgba(context, 2, 2, &layer, 1,
		pixels, 8, sizeof(pixels), NULL, &error) == TE4_RENDERER_OK &&
		mock.draw_count == draw_count + 1 && !mock.last_draw_shader_identity &&
		mock.last_draw_binding_count == 1 &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture, source) &&
		!te4_renderer_context_is_failed(context),
		"mapObjectsToTexture substitutes the original sprite after optional shader rejection");
	check(te4_renderer_context_destroy_texture(context, result, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, source, &error) ==
			TE4_RENDERER_OK,
		"custom map fixture releases destination and source Texture owners");
	te4_renderer_shader_draw_payload_release(payload);
	check(te4_renderer_legacy_shader_companion_end_draw_scope(companion,
		scope) == TE4_RENDERER_OK,
		"custom map fixture closes its draw-local Shader scope");
	te4_renderer_legacy_shader_companion_destroy(companion);
	te4_renderer_legacy_shader_program_release(shader);
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"custom map Shader helper leaves no live backend context");
}

static void run_legacy_map_parent_restore_checks(void)
{
	static const char name[] = "legacy-map-parent-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc source_desc = make_sampled_texture_desc();
	te4_renderer_texture_desc parent_color_desc =
		make_sampled_texture_desc();
	te4_renderer_render_target_desc parent_target_desc;
	te4_renderer_legacy_map_layer layer;
	te4_renderer_pass_desc parent_pass;
	te4_renderer_frame_desc frame = { 12, TE4_RENDERER_FALSE };
	te4_renderer_handle source = te4_renderer_null_handle();
	te4_renderer_handle parent_color = te4_renderer_null_handle();
	te4_renderer_handle parent_target = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[16];

	memset(&mock, 0, sizeof(mock));
	memset(&parent_target_desc, 0, sizeof(parent_target_desc));
	memset(&layer, 0, sizeof(layer));
	memset(&parent_pass, 0, sizeof(parent_pass));
	memset(pixels, 0xa5, sizeof(pixels));
	parent_color_desc.usage |= TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &source_desc,
			"nested-map-source", &source, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &parent_color_desc,
			"nested-map-parent-color", &parent_color, &error) ==
				TE4_RENDERER_OK,
		"nested map fixture creates source and parent color Textures");
	parent_target_desc.color_texture = parent_color;
	check(te4_renderer_context_create_render_target(context,
		&parent_target_desc, "nested-map-parent", &parent_target, &error) ==
			TE4_RENDERER_OK,
		"nested map fixture creates its parent RenderTarget");
	layer.texture.logical_unit = 0;
	layer.texture.view.texture = source;
	layer.texture.view.uv_scale[0] = 1.0f;
	layer.texture.view.uv_scale[1] = 1.0f;
	layer.texture.sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	layer.texture.sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	layer.texture.sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	layer.texture.sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	layer.texture.sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	layer.u1 = 1.0f;
	layer.v1 = 1.0f;
	parent_pass.target = parent_target;
	parent_pass.extent.width = parent_color_desc.width;
	parent_pass.extent.height = parent_color_desc.height;
	parent_pass.color_load = TE4_RENDERER_CLEAR;
	parent_pass.color_store = TE4_RENDERER_STORE;
	parent_pass.clear_color.a = 1.0f;
	parent_pass.depth_load = TE4_RENDERER_DONT_CARE;
	parent_pass.depth_store = TE4_RENDERER_DISCARD;
	parent_pass.clear_depth = 1.0f;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &parent_pass, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_map_layers_to_rgba(context, 2, 2, &layer, 1,
			pixels, 8, sizeof(pixels), NULL, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_is_frame_active(context) &&
		te4_renderer_context_destroy_render_target(context, parent_target,
			&error) == TE4_RENDERER_INVALID_STATE,
		"transient map pass restores its active parent with LOAD");
	check(mock.command_order_count == 6 &&
		memcmp(mock.command_order, "BEBDER", 6) == 0 &&
		mock.begin_pass_count == 2 && mock.end_pass_count == 2 &&
		mock.draw_count == 1 && mock.readback_texture_count == 1 &&
		mock.last_pass.color_load == TE4_RENDERER_CLEAR &&
		pixels[0] == 0 && pixels[15] == 15,
		"nested target switch executes parent-end/child/readback order");
	check(te4_renderer_context_end_pass(context, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.command_order_count == 6 &&
		memcmp(mock.command_order, "BEBDER", 6) == 0 &&
		mock.begin_pass_count == 2 && mock.end_pass_count == 2,
		"caller closes the restored parent exactly once after the map helper");
	check(te4_renderer_context_destroy_render_target(context, parent_target,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, parent_color, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, source, &error) ==
			TE4_RENDERER_OK,
		"nested map fixture releases its caller-owned resources");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 6,
		"nested map target and parent resources retire exactly once");
}

static void run_context_texture_checks(void)
{
	static const char name[] = "texture-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_frame_desc frame = { 80, TE4_RENDERER_FALSE };
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[24];

	memset(&mock, 0, sizeof(mock));
	memset(&upload, 0, sizeof(upload));
	memset(pixels, 0, sizeof(pixels));
	pixels[0] = 17;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &desc,
			"context-texture", &texture, &error) == TE4_RENDERER_OK &&
		mock.create_texture_count == 1 &&
		mock.last_texture_desc.width == 2,
		"context creates one backend texture behind an opaque handle");
	upload.texture = texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 24;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK && mock.upload_texture_count == 0,
		"idle texture upload is staged without touching the backend");
	pixels[0] = 99;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.upload_texture_count == 0,
		"next frame adopts the pending upload without executing it early");
	pixels[0] = 33;
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK,
		"active frame accepts a second padded BGRA texture upload");
	pixels[0] = 77;
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"pending and active uploads keep texture alive after producer release");
	check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.upload_texture_count == 2 &&
		mock.upload_first_bytes[0] == 17 &&
		mock.upload_first_bytes[1] == 33 &&
		mock.upload_byte_counts[0] == 20 &&
		mock.last_upload_byte_count == 20,
		"backend observes idle and active call-time snapshots in order");
	check(mock.command_order_count == 2 &&
		memcmp(mock.command_order, "UU", 2) == 0,
		"pending upload precedes commands recorded in the active frame");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"submitted upload retains texture until stream reset");
	frame.sequence = 81;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 1,
		"completed upload texture retires at the next frame boundary");
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_INVALID_HANDLE,
		"retired texture generation cannot be released twice");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"texture fixture closes its retirement frame");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"context texture cleanup is exact and non-duplicated");
}

static void run_context_render_target_sampling_checks(void)
{
	static const uint16_t indices[3] = { 0, 1, 2 };
	static const char name[] = "render-target-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_texture_desc color_desc = make_sampled_texture_desc();
	te4_renderer_texture_desc sample_desc = make_sampled_texture_desc();
	te4_renderer_render_target_desc target_desc;
	te4_renderer_render_target_info target_info;
	te4_renderer_pipeline_desc pipeline_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_handle color = te4_renderer_null_handle();
	te4_renderer_handle sample = te4_renderer_null_handle();
	te4_renderer_handle target = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 90, TE4_RENDERER_FALSE };
	te4_renderer_pass_desc pass;
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_clear_desc clear;
	te4_renderer_error error;
	uint8_t upload_pixels[16];
	uint8_t readback_pixels[48];

	memset(&mock, 0, sizeof(mock));
	memset(&target_desc, 0, sizeof(target_desc));
	memset(&target_info, 0, sizeof(target_info));
	memset(&pass, 0, sizeof(pass));
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	memset(&upload, 0, sizeof(upload));
	memset(&readback, 0, sizeof(readback));
	memset(&clear, 0, sizeof(clear));
	memset(upload_pixels, 0x37, sizeof(upload_pixels));
	memset(readback_pixels, 0xa5, sizeof(readback_pixels));

	color_desc.width = 4;
	color_desc.height = 3;
	color_desc.usage |= TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;
	pipeline_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &color_desc,
			"offscreen-color", &color, &error) == TE4_RENDERER_OK,
		"RenderTarget fixture creates a color-target Texture");
	target_desc.color_texture = color;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"offscreen-target", &target, &error) == TE4_RENDERER_OK &&
		mock.create_render_target_count == 1 &&
		te4_renderer_context_render_target_info(context, target,
			&target_info) == TE4_RENDERER_OK &&
		target_info.extent.width == 4 && target_info.extent.height == 3 &&
		te4_renderer_handle_equal(target_info.attachments.color_texture,
			color) && !target_info.signature.has_depth,
		"opaque RenderTarget freezes attachment, extent, and target signature");
	check(te4_renderer_context_create_texture(context, &sample_desc,
		"offscreen-sample", &sample, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context, &pipeline_desc,
			"offscreen-textured", &pipeline, &error) == TE4_RENDERER_OK,
		"RenderTarget fixture creates independent sampled input and pipeline");

	pass.target = target;
	pass.extent.width = 4;
	pass.extent.height = 3;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.clear_color.r = 0.25f;
	pass.clear_color.g = 0.5f;
	pass.clear_color.b = 0.75f;
	pass.clear_color.a = 1.0f;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	vertices[0].position[0] = 0.0f;
	vertices[0].position[1] = 0.0f;
	vertices[1].position[0] = 4.0f;
	vertices[1].position[1] = 0.0f;
	vertices[2].position[0] = 0.0f;
	vertices[2].position[1] = 3.0f;
	draw.target = target;
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	draw.texture_binding_count = 1;
	draw.texture_bindings[0].logical_unit = 0;
	draw.texture_bindings[0].view.texture = color;
	draw.texture_bindings[0].view.uv_scale[0] = 1.0f;
	draw.texture_bindings[0].view.uv_scale[1] = 1.0f;
	draw.texture_bindings[0].sampler.min_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.mag_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_draw_state_2d(4, 3, &draw.state) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &pass, &error) ==
			TE4_RENDERER_OK,
		"explicit offscreen pass begins inside one active frame");
	pass.clear_color.r = 1.0f;
	check(te4_renderer_context_begin_pass(context, &pass, &error) ==
		TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_flush(context, &error) ==
			TE4_RENDERER_OK &&
		mock.begin_pass_count == 1 && mock.end_pass_count == 1 &&
		mock.command_order_count == 2 &&
		memcmp(mock.command_order, "BE", 2) == 0,
		"flush splits an active logical pass and leaves a LOAD resume pending");

	upload.texture = sample;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 8;
	upload.slice_pitch = 16;
	upload.pixels = upload_pixels;
	upload.byte_count = sizeof(upload_pixels);
	readback.texture = color;
	readback.region.width = 4;
	readback.region.height = 3;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 16;
	readback.slice_pitch = 48;
	readback.pixels = readback_pixels;
	readback.byte_count = sizeof(readback_pixels);
	clear.clear_color = TE4_RENDERER_TRUE;
	clear.color.a = 1.0f;
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_readback_texture(context, &readback, &error) ==
			TE4_RENDERER_OK && readback_pixels[0] == 0x37 &&
		mock.upload_texture_count == 1 &&
		mock.readback_texture_count == 1 &&
		mock.begin_pass_count == 1 && mock.end_pass_count == 1 &&
		mock.command_order_count == 4 &&
		memcmp(mock.command_order, "BEUR", 4) == 0 &&
		te4_renderer_context_clear(context, &clear, &error) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_destroy_render_target(context, target, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"upload/readback split with STORE/LOAD while legacy clear and active-target destruction remain rejected");

	draw.target = te4_renderer_null_handle();
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"draw target must match the active pass");
	draw.target = target;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"draw cannot sample its active color attachment");
	draw.texture_bindings[0].view.texture = sample;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"complete pass records one valid draw and must close exactly once");

	check(te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_render_target(context, target, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, color, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, sample, &error) ==
			TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"queued pass commands retain target, attachments, pipeline, and sampled Texture");
	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.begin_pass_count == 2 && mock.draw_count == 1 &&
		mock.end_pass_count == 2 && mock.command_order_count == 7 &&
		memcmp(mock.command_order, "BEURBDE", 7) == 0 &&
		mock.last_pass.color_load == TE4_RENDERER_LOAD &&
		mock.last_pass.color_store == TE4_RENDERER_STORE &&
		mock.last_pass.clear_color.r == 0.25f &&
		te4_renderer_handle_equal(mock.last_draw_target, target),
		"backend executes exact split/copy/LOAD-resume order without replay");
	frame.sequence = 91;
	pass.color_load = TE4_RENDERER_LOAD;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 3 &&
		te4_renderer_context_begin_pass(context, &pass, &error) ==
			TE4_RENDERER_INVALID_HANDLE && mock.begin_pass_count == 2,
		"empty LOAD still rejects a retired target generation");
	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 4,
		"pass resources and retained attachment retire only after completion");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 4,
		"RenderTarget context teardown does not double-destroy backend resources");
}

static void run_context_nested_render_target_checks(void)
{
	static const uint16_t indices[3] = { 0, 1, 2 };
	static const char name[] = "nested-render-target-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_texture_desc color_desc = make_sampled_texture_desc();
	te4_renderer_render_target_desc target_desc;
	te4_renderer_pipeline_desc color_pipeline_desc =
		make_vertex_color_pipeline(TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_pipeline_desc textured_pipeline_desc = color_pipeline_desc;
	te4_renderer_handle color_a = te4_renderer_null_handle();
	te4_renderer_handle color_b = te4_renderer_null_handle();
	te4_renderer_handle target_a = te4_renderer_null_handle();
	te4_renderer_handle target_b = te4_renderer_null_handle();
	te4_renderer_handle color_pipeline = te4_renderer_null_handle();
	te4_renderer_handle textured_pipeline = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 92, TE4_RENDERER_FALSE };
	te4_renderer_pass_desc parent_pass;
	te4_renderer_pass_desc child_pass;
	te4_renderer_vertex_2d vertices[3];
	te4_renderer_draw_desc draw;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	memset(&target_desc, 0, sizeof(target_desc));
	memset(&parent_pass, 0, sizeof(parent_pass));
	memset(&child_pass, 0, sizeof(child_pass));
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	color_desc.width = 4;
	color_desc.height = 3;
	color_desc.usage |= TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET;
	textured_pipeline_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;

	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &color_desc,
			"nested-color-a", &color_a, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &color_desc,
			"nested-color-b", &color_b, &error) == TE4_RENDERER_OK,
		"nested pass fixture creates two sampled color attachments");
	target_desc.color_texture = color_a;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"nested-target-a", &target_a, &error) == TE4_RENDERER_OK,
		"nested pass fixture creates parent RenderTarget");
	target_desc.color_texture = color_b;
	check(te4_renderer_context_create_render_target(context, &target_desc,
		"nested-target-b", &target_b, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context, &color_pipeline_desc,
			"nested-color-pipeline", &color_pipeline, &error) ==
				TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context,
			&textured_pipeline_desc, "nested-textured-pipeline",
			&textured_pipeline, &error) == TE4_RENDERER_OK,
		"nested pass fixture creates child target and matching pipelines");

	parent_pass.target = target_a;
	parent_pass.extent.width = 4;
	parent_pass.extent.height = 3;
	parent_pass.color_load = TE4_RENDERER_CLEAR;
	parent_pass.color_store = TE4_RENDERER_STORE;
	parent_pass.clear_color.a = 1.0f;
	parent_pass.depth_load = TE4_RENDERER_DONT_CARE;
	parent_pass.depth_store = TE4_RENDERER_DISCARD;
	parent_pass.clear_depth = 1.0f;
	child_pass = parent_pass;
	child_pass.target = target_b;
	child_pass.clear_color.b = 1.0f;
	vertices[0].position[0] = 0.0f;
	vertices[0].position[1] = 0.0f;
	vertices[1].position[0] = 4.0f;
	vertices[1].position[1] = 0.0f;
	vertices[2].position[0] = 0.0f;
	vertices[2].position[1] = 3.0f;
	draw.target = target_a;
	draw.pipeline = color_pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(4, 3, &draw.state) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &parent_pass, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &child_pass, &error) ==
			TE4_RENDERER_OK,
		"switching targets suspends the parent logical pass");

	check(te4_renderer_context_begin_pass(context, &parent_pass, &error) ==
			TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_destroy_render_target(context, target_a,
			&error) == TE4_RENDERER_INVALID_STATE &&
		te4_renderer_context_end_frame(context, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"a suspended ancestor cannot be pushed, destroyed, or abandoned");

	draw.target = target_b;
	draw.pipeline = textured_pipeline;
	draw.texture_binding_count = 1;
	draw.texture_bindings[0].logical_unit = 0;
	draw.texture_bindings[0].view.texture = color_a;
	draw.texture_bindings[0].view.uv_scale[0] = 1.0f;
	draw.texture_bindings[0].view.uv_scale[1] = 1.0f;
	draw.texture_bindings[0].sampler.min_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.mag_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK,
		"child pass samples the stored parent attachment and restores its parent");

	draw.target = target_a;
	draw.texture_bindings[0].view.texture = color_b;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"resumed parent samples the completed child and closes the stack");
	check(mock.command_order_count == 9 &&
		memcmp(mock.command_order, "BDEBDEBDE", 9) == 0 &&
		mock.begin_pass_count == 3 && mock.end_pass_count == 3 &&
		mock.draw_count == 3 && mock.pass_history_count == 3 &&
		te4_renderer_handle_equal(mock.pass_history[0].target, target_a) &&
		te4_renderer_handle_equal(mock.pass_history[1].target, target_b) &&
		te4_renderer_handle_equal(mock.pass_history[2].target, target_a) &&
		mock.pass_history[0].color_load == TE4_RENDERER_CLEAR &&
		mock.pass_history[1].color_load == TE4_RENDERER_CLEAR &&
		mock.pass_history[2].color_load == TE4_RENDERER_LOAD &&
		mock.pass_history[2].color_store == TE4_RENDERER_STORE,
		"backend observes parent STORE, child pass, and parent LOAD in exact order");

	check(te4_renderer_context_destroy_pipeline(context, color_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, textured_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_render_target(context, target_a,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_render_target(context, target_b,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, color_a, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, color_b, &error) ==
			TE4_RENDERER_OK && mock.destroy_resource_count == 0,
		"submitted nested commands retain both targets and all dependencies");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 6,
		"nested pass teardown retires two targets, textures, and pipelines once");
}

static void run_context_readback_checks(void)
{
	static const char name[] = "readback-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_frame_desc frame = { 1, TE4_RENDERER_FALSE };
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[24];
	uint8_t destination[24];

	memset(&mock, 0, sizeof(mock));
	memset(&upload, 0, sizeof(upload));
	memset(&readback, 0, sizeof(readback));
	memset(pixels, 0, sizeof(pixels));
	pixels[0] = 23;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &desc,
			"readback-texture", &texture, &error) == TE4_RENDERER_OK,
		"readback fixture creates a transfer-capable Texture");
	upload.texture = texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 24;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	readback.texture = texture;
	readback.region.width = 2;
	readback.region.height = 2;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	readback.row_pitch = 12;
	readback.slice_pitch = 24;
	readback.pixels = destination;
	readback.byte_count = sizeof(destination);
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK,
		"idle readback fixture stages an earlier upload");
	pixels[0] = 99;
	memset(destination, 0xee, sizeof(destination));
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_OK,
		"idle readback completes through a synchronous observation transaction");
	check(mock.begin_count == 1 && mock.end_count == 1 &&
		mock.upload_texture_count == 1 && mock.readback_texture_count == 1 &&
		mock.last_frame_sequence == 0 && mock.last_submission_serial == 1 &&
		!mock.last_frame_present && mock.last_frame_observation,
		"idle observation has its own non-present submission serial");
	check(mock.command_order_count == 2 &&
		memcmp(mock.command_order, "UR", 2) == 0 &&
		mock.last_upload_first_byte == 23,
		"idle observation executes prior upload before readback");
	check(mock.last_readback_pixels != destination &&
		mock.last_readback_byte_count == 20 &&
		destination[0] == 23 && destination[19] == 42 &&
		destination[20] == 0xee,
		"sync copy exposes only command-owned observed bytes to the caller");
	check(!te4_renderer_context_is_frame_active(context),
		"idle observation returns the context to idle");

	mock.command_order_count = 0;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.last_frame_sequence == 1 &&
		mock.last_submission_serial == 2 && !mock.last_frame_observation,
		"normal logical frame numbering is independent from observation serials");
	pixels[0] = 61;
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK,
		"active readback fixture queues an upload before its barrier");
	pixels[0] = 88;
	memset(destination, 0xdd, sizeof(destination));
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_context_is_frame_active(context),
		"active readback prefix-submits without ending the logical frame");
	check(mock.command_order_count == 2 &&
		memcmp(mock.command_order, "UR", 2) == 0 &&
		destination[0] == 61 && destination[19] == 80,
		"active observation sees its exact upload/readback command prefix");
	pixels[0] = 91;
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, texture, &error) ==
			TE4_RENDERER_OK,
		"recording continues after the barrier while commands retain Texture");
	pixels[0] = 0;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.command_order_count == 3 &&
		memcmp(mock.command_order, "URU", 3) == 0 &&
		mock.upload_first_bytes[2] == 91 && mock.destroy_resource_count == 0,
		"post-barrier commands execute later without replaying the prefix");
	frame.sequence = 2;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.last_submission_serial == 3 &&
		mock.destroy_resource_count == 1,
		"completed observation references retire on the next stream reset");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"readback fixture closes its retirement frame");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"readback context cleanup is exact and non-duplicated");
}

static void run_context_readback_failure_checks(void)
{
	static const char name[] = "readback-failing-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_texture_desc desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_texture_readback_desc readback;
	te4_renderer_frame_desc frame = { 7, TE4_RENDERER_FALSE };
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_context *context = NULL;
	te4_renderer_error error;
	uint8_t pixels[16];
	uint8_t destination[16];

	memset(&mock, 0, sizeof(mock));
	memset(&upload, 0, sizeof(upload));
	memset(&readback, 0, sizeof(readback));
	memset(pixels, 0, sizeof(pixels));
	pixels[0] = 44;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &desc,
			"readback-failure", &texture, &error) == TE4_RENDERER_OK,
		"readback failure fixture creates a context and Texture");
	upload.texture = texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 1;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 8;
	upload.slice_pitch = sizeof(pixels);
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	readback.texture = texture;
	readback.region.width = 2;
	readback.region.height = 2;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	readback.row_pitch = 8;
	readback.slice_pitch = sizeof(destination);
	readback.pixels = destination;
	readback.byte_count = sizeof(destination);
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK,
		"readback failure fixture stages a pending upload");
	mock.begin_status = TE4_RENDERER_BACKEND_FAILURE;
	memset(destination, 0xcc, sizeof(destination));
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_BACKEND_FAILURE &&
		mock.upload_texture_count == 0 && mock.readback_texture_count == 0 &&
		destination[0] == 0xcc &&
		!te4_renderer_context_is_frame_active(context),
		"observation begin failure preserves pending work and caller bytes");
	mock.begin_status = TE4_RENDERER_OK;
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_OK && mock.upload_texture_count == 1 &&
		mock.readback_texture_count == 1 && mock.end_count == 1 &&
		destination[0] == 44,
		"retry executes the preserved pending upload exactly once");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK,
		"readback command failure fixture starts a normal frame");
	mock.readback_texture_status = TE4_RENDERER_BACKEND_FAILURE;
	memset(destination, 0xbb, sizeof(destination));
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_BACKEND_FAILURE &&
		strcmp(error.message, "mock texture readback failure") == 0 &&
		destination[0] == 0xbb,
		"backend readback failure is terminal and never copies partial output");
	check(te4_renderer_context_readback_texture(context, &readback,
		&error) == TE4_RENDERER_INVALID_STATE &&
		mock.readback_texture_count == 2,
		"terminal context rejects later observations without backend calls");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"failed readback context retires its Texture exactly once");
}

static void run_context_window_readback_checks(void)
{
	static const char name[] = "window-readback-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_window_readback_desc readback;
	te4_renderer_frame_desc frame = { 3, TE4_RENDERER_TRUE };
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.1f, 0.2f, 0.3f, 1.0f },
		TE4_RENDERER_FALSE,
		1.0f
	};
	te4_renderer_pass_desc pass;
	te4_renderer_error error;
	uint8_t destination[24];
	uint32_t width = 0;
	uint32_t height = 0;
	int snapshots_before;

	memset(&mock, 0, sizeof(mock));
	memset(&readback, 0, sizeof(readback));
	memset(&pass, 0, sizeof(pass));
	mock.window_target_width = 6;
	mock.window_target_height = 5;
	readback.target_width = 6;
	readback.target_height = 5;
	readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	readback.region.x = 1;
	readback.region.y = 2;
	readback.region.width = 2;
	readback.region.height = 2;
	readback.region.depth = 1;
	readback.destination_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
	readback.row_pitch = 12;
	readback.pixels = destination;
	readback.byte_count = sizeof(destination);
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_window_target_extent(context, &width, &height,
			&error) == TE4_RENDERER_OK && width == 6 && height == 5,
		"window readback fixture observes the backend drawable extent");

	snapshots_before = mock.window_target_extent_count;
	readback.region.x = 5;
	check(te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_INVALID_ARGUMENT &&
		mock.window_target_extent_count == snapshots_before &&
		mock.readback_window_count == 0,
		"invalid window regions fail before a window-target snapshot or backend observation");
	readback.region.x = 1;
	readback.target_width = 7;
	check(te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_INVALID_STATE &&
		mock.window_target_extent_count == snapshots_before + 1 &&
		mock.readback_window_count == 0,
		"stale target extents consume one atomic snapshot before rejecting the readback");
	readback.target_width = 6;

	memset(destination, 0xee, sizeof(destination));
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_is_frame_active(context),
		"active window readback prefix-submits without presenting or ending frame");
	check(mock.command_order_count == 3 &&
		memcmp(mock.command_order, "BEW", 3) == 0 &&
		mock.readback_window_count == 1 && mock.end_count == 0 &&
		mock.last_window_readback_source ==
			TE4_RENDERER_WINDOW_READBACK_CURRENT &&
		mock.last_window_readback_pixels != destination &&
		mock.last_window_readback_target_width == 6 &&
		mock.last_window_readback_target_height == 5 &&
		mock.last_window_readback_region.y == 2 &&
		mock.last_window_readback_format == TE4_RENDERER_PIXEL_BGRA8_UNORM &&
		mock.last_window_readback_byte_count == 20 &&
		destination[0] == 0x80 && destination[19] == 0x93 &&
		destination[20] == 0xee,
		"active window observation preserves ordering and caller isolation");
	check(te4_renderer_context_end_frame(context, &error) ==
			TE4_RENDERER_OK && mock.end_count == 1,
		"normal frame presents only when its producer explicitly ends it");

	frame.sequence = 4;
	frame.present = TE4_RENDERER_FALSE;
	readback.source = TE4_RENDERER_WINDOW_READBACK_PRESENTED;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"presented-readback negative fixture freezes its frame snapshot");
	snapshots_before = mock.window_target_extent_count;
	check(te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_UNSUPPORTED &&
		mock.readback_window_count == 1 &&
		mock.window_target_extent_count == snapshots_before &&
		te4_renderer_context_is_frame_active(context),
		"presented window readback is rejected before another snapshot or command in an active frame");
	check(te4_renderer_context_end_frame(context, &error) ==
			TE4_RENDERER_OK && mock.end_count == 2,
		"active presented rejection leaves its frame valid and closable");

	mock.command_order_count = 0;
	memset(destination, 0xdd, sizeof(destination));
	check(te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_OK && !te4_renderer_context_is_frame_active(context) &&
		mock.begin_count == 3 && mock.end_count == 3 &&
		!mock.last_frame_present && mock.last_frame_observation &&
		mock.command_order_count == 1 && mock.command_order[0] == 'W' &&
		mock.last_window_readback_source ==
			TE4_RENDERER_WINDOW_READBACK_PRESENTED &&
		destination[0] == 0x80 && destination[19] == 0x93 &&
		destination[20] == 0xdd,
		"idle presented readback uses one non-present observation transaction");

	readback.source = TE4_RENDERER_WINDOW_READBACK_CURRENT;
	pass.target = te4_renderer_null_handle();
	pass.extent.width = 6;
	pass.extent.height = 5;
	pass.color_load = TE4_RENDERER_CLEAR;
	pass.color_store = TE4_RENDERER_STORE;
	pass.clear_color.a = 1.0f;
	pass.depth_load = TE4_RENDERER_DONT_CARE;
	pass.depth_store = TE4_RENDERER_DISCARD;
	pass.clear_depth = 1.0f;
	frame.sequence = 5;
	frame.present = TE4_RENDERER_FALSE;
	mock.command_order_count = 0;
	mock.pass_history_count = 0;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_pass(context, &pass, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_OK &&
		mock.command_order_count == 3 &&
		memcmp(mock.command_order, "BEW", 3) == 0 &&
		mock.pass_history_count == 1 &&
		mock.pass_history[0].color_load == TE4_RENDERER_CLEAR,
		"window observation suspends an explicit pass before backend readback");
	check(te4_renderer_context_end_pass(context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.command_order_count == 5 &&
		memcmp(mock.command_order, "BEWBE", 5) == 0 &&
		mock.pass_history_count == 2 &&
		mock.pass_history[1].color_load == TE4_RENDERER_LOAD &&
		mock.pass_history[1].color_store == TE4_RENDERER_STORE,
		"window observation resumes the same pass with LOAD and preserves STORE");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"successful window readback context tears down exactly once");

	memset(&mock, 0, sizeof(mock));
	context = NULL;
	mock.window_target_width = 6;
	mock.window_target_height = 5;
	mock.readback_window_status = TE4_RENDERER_BACKEND_FAILURE;
	memset(destination, 0xcc, sizeof(destination));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_BACKEND_FAILURE &&
		strcmp(error.message, "mock window readback failure") == 0 &&
		mock.readback_window_count == 1 && mock.end_count == 0 &&
		destination[0] == 0xcc,
		"backend window failure is terminal and never copies partial output");
	check(te4_renderer_context_readback_window(context, &readback, &error) ==
			TE4_RENDERER_INVALID_STATE && mock.readback_window_count == 1,
		"terminal context rejects later window observations without backend calls");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"failed window readback context tears down exactly once");
}

static void run_window_target_snapshot_checks(void)
{
	static const char name[] = "window-target-snapshot-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_frame_desc frame = { 701u, TE4_RENDERER_FALSE };
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_FALSE,
		1.0f
	};
	te4_renderer_texture_desc texture_desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_error error;
	uint8_t pixels[16];
	uint64_t first_generation;
	uint64_t second_generation;
	uint32_t observed_width;
	uint32_t observed_height;
	int snapshots_before;

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 8u;
	mock.window_target_height = 6u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		mock.window_target_generation == 1u &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.last_frame_window_target.extent.width == 8u &&
		mock.last_frame_window_target.extent.height == 6u &&
		mock.last_frame_window_target.signature.color_format ==
			TE4_RENDERER_FORMAT_RGBA8_UNORM &&
		mock.last_frame_window_target.signature.sample_count == 1u &&
		mock.last_frame_window_target.generation == 1u,
		"begin_frame lends one valid atomic WindowTargetSnapshot to the backend");
	first_generation = mock.last_frame_window_target.generation;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"the first frozen window-target frame completes normally");
	mock.window_target_width = 9u;
	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.last_frame_window_target.extent.width == 9u &&
		mock.last_frame_window_target.generation > first_generation,
		"an observed resize advances the window-target generation");
	second_generation = mock.last_frame_window_target.generation;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"the resized window-target frame completes normally");
	mock.window_target_width = 8u;
	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.last_frame_window_target.extent.width == 8u &&
		mock.last_frame_window_target.generation > second_generation,
		"an observed A-to-B-to-A extent transition cannot reuse generation A");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"the A-to-B-to-A window-target fixture closes its final frame");
	te4_renderer_context_destroy(context);

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 8u;
	mock.window_target_height = 6u;
	context = NULL;
	texture = te4_renderer_null_handle();
	memset(&upload, 0, sizeof(upload));
	memset(pixels, 0, sizeof(pixels));
	pixels[0] = 41u;
	upload.region.width = texture_desc.width;
	upload.region.height = texture_desc.height;
	upload.region.depth = 1u;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = texture_desc.width * 4u;
	upload.slice_pitch = sizeof(pixels);
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	frame.sequence = 711u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"retryable-window-upload", &texture, &error) == TE4_RENDERER_OK,
		"retryable target-change fixture creates one ordinary Texture");
	upload.texture = texture;
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK,
		"retryable target-change fixture snapshots an upload and a window clear");
	pixels[0] = 99u;
	mock.window_target_width = 9u;
	snapshots_before = mock.window_target_extent_count;
	check(te4_renderer_context_window_target_extent(context,
			&observed_width, &observed_height, &error) == TE4_RENDERER_OK &&
		observed_width == 8u && observed_height == 6u &&
		mock.window_target_extent_count == snapshots_before,
		"active callers observe the frozen extent and cannot switch a compatibility producer to the new target");
	check(te4_renderer_context_flush(context, &error) ==
			TE4_RENDERER_TARGET_CHANGED &&
		!te4_renderer_context_is_frame_active(context) &&
		!te4_renderer_context_is_failed(context) &&
		mock.abort_count == 1 && mock.upload_texture_count == 0 &&
		mock.begin_pass_count == 0 && mock.end_count == 0 &&
		te4_renderer_context_debug_executed_command_count(context) == 0u,
		"a pre-submit target change aborts to idle without backend command work");
	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.last_frame_window_target.extent.width == 9u &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.upload_texture_count == 1 && mock.last_upload_first_byte == 41u &&
		mock.command_order_count == 3u &&
		memcmp(mock.command_order, "UBE", 3u) == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"retry replays the preserved immutable upload exactly once before the new clear");
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
			TE4_RENDERER_OK,
		"retryable target-change fixture releases its Texture owner");
	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 1,
		"the next frame retires the upload reference preserved across retry");
	te4_renderer_context_destroy(context);

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 8u;
	mock.window_target_height = 6u;
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.sample_count = 1u;
	context = NULL;
	frame.sequence = 721u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"signature-change fixture freezes its initial target signature");
	first_generation = mock.last_frame_window_target.generation;
	mock.target_signature.sample_count = 2u;
	check(te4_renderer_context_clear(context, &clear, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) ==
			TE4_RENDERER_TARGET_CHANGED &&
		mock.abort_count == 1 && !te4_renderer_context_is_failed(context),
		"a pre-submit signature change follows the same retryable abort path");
	++frame.sequence;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		mock.last_frame_window_target.signature.sample_count == 2u &&
		mock.last_frame_window_target.generation > first_generation &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"retry freezes the new signature under a strictly newer generation");
	te4_renderer_context_destroy(context);

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 8u;
	mock.window_target_height = 6u;
	context = NULL;
	frame.sequence = 731u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_clear(context, &clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.begin_pass_count == 1 && mock.end_pass_count == 1,
		"terminal target-change fixture executes one complete window prefix");
	mock.window_target_width = 9u;
	check(te4_renderer_context_clear(context, &clear, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_flush(context, &error) ==
			TE4_RENDERER_TARGET_CHANGED &&
		te4_renderer_context_is_failed(context) && mock.abort_count == 0 &&
		mock.begin_pass_count == 1 && mock.end_count == 0 &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_INVALID_STATE,
		"a target change after backend work is terminal and never invokes abort or present");
	te4_renderer_context_destroy(context);

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 8u;
	mock.window_target_height = 6u;
	mock.abort_status = TE4_RENDERER_BACKEND_FAILURE;
	context = NULL;
	frame.sequence = 741u;
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"abort-failure fixture begins an otherwise empty frame");
	mock.window_target_width = 9u;
	check(te4_renderer_context_flush(context, &error) ==
			TE4_RENDERER_BACKEND_FAILURE &&
		te4_renderer_context_is_failed(context) && mock.abort_count == 1 &&
		strcmp(error.message, "mock abort failure") == 0,
		"backend abort failure makes a pre-submit target change terminal");
	te4_renderer_context_destroy(context);
}

static void run_context_lifecycle_checks(void)
{
	char backend_name[] = "mock";
	char debug_label[] = "primary-window";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(backend_name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context_desc desc = { debug_label };
	te4_renderer_frame_desc frame = { 42, TE4_RENDERER_TRUE };
	te4_renderer_clear_desc clear = {
		TE4_RENDERER_TRUE,
		{ 0.0f, 0.0f, 0.0f, 1.0f },
		TE4_RENDERER_TRUE,
		1.0f
	};
	te4_renderer_context *context = NULL;
	te4_renderer_backend_info backend_info;
	te4_renderer_target_signature target_signature;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	check(te4_renderer_context_create_for_backend(&desc, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"valid backend creates a RendererContext");
	check(context != NULL && mock.create_count == 1,
		"backend create is called exactly once");
	backend_name[0] = 'X';
	debug_label[0] = 'X';
	check(strcmp(te4_renderer_context_backend_name(context), "mock") == 0,
		"RendererContext owns the backend name");
	check(strcmp(te4_renderer_context_debug_label(context),
		"primary-window") == 0,
		"RendererContext owns the debug label");
	memset(&backend_info, 0xa5, sizeof(backend_info));
	check(te4_renderer_context_query_backend_info(context, &backend_info,
		&error) == TE4_RENDERER_OK &&
		strcmp(backend_info.api, "mock-api") == 0 &&
		strcmp(backend_info.api_version, "1.0") == 0 &&
		strcmp(backend_info.vendor, "mock-vendor") == 0 &&
		strcmp(backend_info.device, "mock-device") == 0 &&
		strcmp(backend_info.driver, "mock-driver") == 0,
		"RendererContext exposes backend-neutral capture diagnostics");
	check(mock.query_info_count == 1,
		"backend info query executes exactly once");
	mock.query_info_status = TE4_RENDERER_BACKEND_FAILURE;
	memset(&backend_info, 0xa5, sizeof(backend_info));
	check(te4_renderer_context_query_backend_info(context, &backend_info,
		&error) == TE4_RENDERER_BACKEND_FAILURE &&
		backend_info.api[0] == '\0' && backend_info.device[0] == '\0' &&
		strstr(error.message, "mock backend info failure") != NULL,
		"failed backend info query clears partial native metadata");
	mock.query_info_status = TE4_RENDERER_OK;
	check(te4_renderer_context_window_target_signature(context,
		&target_signature) == TE4_RENDERER_OK &&
		target_signature.color_format == TE4_RENDERER_FORMAT_RGBA8_UNORM &&
		target_signature.has_depth &&
		target_signature.depth_format == TE4_RENDERER_FORMAT_DEPTH24_UNORM &&
		target_signature.sample_count == 1,
		"RendererContext exposes the backend-neutral window target signature");

	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"end_frame rejects an idle context");
	check(mock.end_count == 0,
		"invalid lifecycle does not reach the backend");
	check(te4_renderer_context_clear(context, &clear, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"clear rejects an idle context");
	check(mock.clear_count == 0,
		"invalid clear does not reach the backend");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK,
		"begin_frame reaches the backend");
	check(te4_renderer_context_is_frame_active(context),
		"successful begin_frame marks the frame active");
	check(mock.begin_count == 1 && mock.last_frame_sequence == 42,
		"backend receives frame sequence");
	check(te4_renderer_context_clear(context, &clear, &error) ==
		TE4_RENDERER_OK,
		"clear is accepted inside an active frame");
	check(mock.clear_count == 0,
		"clear remains queued before an explicit flush");
	check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK,
		"explicit compatibility flush executes queued commands");
	check(mock.clear_count == 0 && mock.begin_pass_count == 1 &&
		mock.end_pass_count == 1 && mock.command_order_count == 2 &&
		memcmp(mock.command_order, "BE", 2) == 0 &&
		mock.last_pass.color_load == TE4_RENDERER_CLEAR,
		"PassPlanner folds the queued clear into one window render pass");
	check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.clear_count == 0 && mock.begin_pass_count == 1 &&
		mock.end_pass_count == 1,
		"repeated flush does not execute commands twice");
	check(te4_renderer_context_clear(context, &clear, &error) ==
		TE4_RENDERER_OK && mock.clear_count == 0 &&
		mock.begin_pass_count == 1,
		"later commands remain queued until the next flush");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"nested begin_frame is rejected");
	check(mock.begin_count == 1,
		"nested begin_frame does not reach the backend");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK,
		"end_frame closes an active frame");
	check(mock.clear_count == 0 && mock.begin_pass_count == 2 &&
		mock.end_pass_count == 2 && mock.command_order_count == 4 &&
		memcmp(mock.command_order, "BEBE", 4) == 0,
		"end_frame plans a second clear-only window segment after prefix flush");
	check(!te4_renderer_context_is_frame_active(context),
		"successful end_frame returns to idle");

	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1,
		"context destruction destroys backend state exactly once");
}

static void run_failure_checks(void)
{
	static const char name[] = "failing-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = (te4_renderer_context *)1;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	mock.create_status = TE4_RENDERER_BACKEND_FAILURE;
	mock.return_state_on_create_failure = 1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_BACKEND_FAILURE,
		"backend creation failure is returned");
	check(context == NULL, "failed creation never exposes a partial context");
	check(mock.destroy_count == 1,
		"partial backend state is cleaned after creation failure");
	check(strcmp(error.message, "mock create failure") == 0,
		"backend creation diagnostic is preserved");

	memset(&mock, 0, sizeof(mock));
	mock.target_signature_status = TE4_RENDERER_BACKEND_FAILURE;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_BACKEND_FAILURE &&
		context == NULL && mock.destroy_count == 1 &&
		strcmp(error.message, "mock target signature failure") == 0,
		"window target discovery failure cleans the partial backend context");

	memset(&mock, 0, sizeof(mock));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.sample_count = 0;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_BACKEND_FAILURE &&
		context == NULL && mock.destroy_count == 1,
		"malformed backend window target signatures are rejected centrally");

	memset(&mock, 0, sizeof(mock));
	vtable.readback_texture = NULL;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		context == NULL && mock.create_count == 0,
		"backend without synchronous readback support is rejected by the ABI");
	vtable.readback_texture = mock_readback_texture;
	vtable.window_target_snapshot = NULL;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		context == NULL && mock.create_count == 0,
		"backend without atomic window target snapshots is rejected by the ABI");
	vtable.window_target_snapshot = mock_window_target_snapshot;
	vtable.abort_frame = NULL;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		context == NULL && mock.create_count == 0,
		"backend without an unsubmitted-frame abort path is rejected by the ABI");
	vtable.abort_frame = mock_abort_frame;
	vtable.readback_window = NULL;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		context == NULL && mock.create_count == 0,
		"backend without synchronous window readback is rejected by the ABI");
	vtable.readback_window = mock_readback_window;
	vtable.create_shader_program = NULL;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		context == NULL && mock.create_count == 0,
		"backend without ShaderProgram materialization is rejected by the ABI");
	vtable.create_shader_program = mock_create_shader_program;

	memset(&mock, 0, sizeof(mock));
	vtable.abi_version = TE4_RENDERER_BACKEND_ABI_VERSION + 1;
	context = (te4_renderer_context *)1;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_INVALID_ARGUMENT,
		"backend ABI mismatch is rejected");
	check(context == NULL && mock.create_count == 0,
		"invalid backend is rejected before allocation or callback");
}

static void run_pipeline_failure_checks(void)
{
	static const char name[] = "pipeline-failing-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_pipeline_desc desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_context *context = NULL;
	te4_renderer_handle pipeline = { 1 };
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"pipeline failure fixture creates a context");
	mock.create_pipeline_status = TE4_RENDERER_UNSUPPORTED;
	check(te4_renderer_context_create_pipeline(context, &desc,
		"failed-pipeline", &pipeline, &error) ==
			TE4_RENDERER_BACKEND_FAILURE &&
		te4_renderer_context_is_failed(context) &&
		te4_renderer_handle_is_null(pipeline) &&
		strcmp(error.message, "mock pipeline creation failure") == 0,
		"unsupported built-in pipeline fails the context without publishing a handle");
	mock.create_pipeline_status = TE4_RENDERER_OK;
	check(te4_renderer_context_create_pipeline(context, &desc,
		"retry-pipeline", &pipeline, &error) == TE4_RENDERER_INVALID_STATE &&
		mock.create_pipeline_count == 1,
		"terminal context never retries a failed built-in pipeline");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 0 && mock.destroy_count == 1,
		"unpublished built-in pipeline is cancelled without retirement callback");

	memset(&mock, 0, sizeof(mock));
	context = NULL;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"texture failure fixture creates a context");
	{
		te4_renderer_texture_desc texture_desc =
			make_sampled_texture_desc();
		te4_renderer_handle texture = { 1 };
		te4_renderer_handle failed_texture;

		mock.create_texture_status = TE4_RENDERER_BACKEND_FAILURE;
		check(te4_renderer_context_create_texture(context, &texture_desc,
			"failed-texture", &texture, &error) ==
				TE4_RENDERER_BACKEND_FAILURE &&
			te4_renderer_handle_is_null(texture) &&
			strcmp(error.message, "mock texture creation failure") == 0,
			"backend texture failure returns no partial handle");
		failed_texture = mock.last_texture;
		check(mock.destroy_resource_count == 0,
			"failed texture allocation cancels only its unpublished slot");
		mock.create_texture_status = TE4_RENDERER_OK;
		check(te4_renderer_context_create_texture(context, &texture_desc,
			"retry-texture", &texture, &error) == TE4_RENDERER_OK &&
			te4_renderer_handle_slot(texture) ==
				te4_renderer_handle_slot(failed_texture) &&
			te4_renderer_handle_generation(texture) ==
				te4_renderer_handle_generation(failed_texture) + 1,
			"texture retry reuses cancelled slot with a new generation");
	}
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 1 && mock.destroy_count == 1,
		"successful texture retry is retired exactly once at shutdown");
}

static void run_frame_failure_checks(void)
{
	static const char name[] = "frame-failing-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_frame_desc frame = { 9, TE4_RENDERER_TRUE };
	te4_renderer_context *context = NULL;
	te4_renderer_error error;

	memset(&mock, 0, sizeof(mock));
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"frame failure fixture creates a context");
	{
		te4_renderer_texture_desc texture_desc =
			make_sampled_texture_desc();
		te4_renderer_handle texture = te4_renderer_null_handle();
		te4_renderer_texture_upload_desc upload;
		uint8_t pixels[16];

		memset(&upload, 0, sizeof(upload));
		memset(pixels, 0, sizeof(pixels));
		pixels[0] = 41;
		check(te4_renderer_context_create_texture(context, &texture_desc,
			"begin-retry-upload", &texture, &error) == TE4_RENDERER_OK,
			"begin failure fixture creates a pending texture");
		upload.texture = texture;
		upload.region.width = 2;
		upload.region.height = 2;
		upload.region.depth = 1;
		upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		upload.row_pitch = 8;
		upload.slice_pitch = sizeof(pixels);
		upload.pixels = pixels;
		upload.byte_count = sizeof(pixels);
		check(te4_renderer_context_upload_texture(context, &upload, &error) ==
			TE4_RENDERER_OK &&
			te4_renderer_context_destroy_texture(context, texture, &error) ==
				TE4_RENDERER_OK,
			"idle upload retains its texture across producer release");
		pixels[0] = 99;
	}
	mock.begin_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_BACKEND_FAILURE,
		"begin_frame failure is returned");
	check(!te4_renderer_context_is_frame_active(context),
		"failed begin_frame leaves the context idle");
	check(mock.upload_texture_count == 0 && mock.destroy_resource_count == 0,
		"failed begin does not execute or retire its pending upload");
	mock.begin_status = TE4_RENDERER_OK;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK,
		"an idle context can retry after begin_frame failure");
	check(te4_renderer_context_flush(context, &error) == TE4_RENDERER_OK &&
		mock.upload_texture_count == 1 &&
		mock.last_upload_first_byte == 41,
		"begin retry executes the preserved call-time upload exactly once");
	mock.end_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_BACKEND_FAILURE,
		"end_frame failure is returned");
	check(strcmp(error.message, "mock end failure") == 0,
		"end_frame diagnostic is preserved");
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_INVALID_STATE,
		"end_frame failure makes the context terminal");
	check(mock.begin_count == 2,
		"terminal context does not call the backend again");
	te4_renderer_context_destroy(context);
	check(mock.destroy_count == 1 && mock.destroy_resource_count == 1,
		"terminal context retires the preserved upload resource exactly once");

	memset(&mock, 0, sizeof(mock));
	context = NULL;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"command failure fixture starts a frame");
	{
		te4_renderer_clear_desc clear = {
			TE4_RENDERER_TRUE,
			{ 0.0f, 0.0f, 0.0f, 1.0f },
			TE4_RENDERER_FALSE,
			1.0f
		};
		check(te4_renderer_context_clear(context, &clear, &error) ==
			TE4_RENDERER_OK,
			"command failure fixture queues clear");
	}
	mock.begin_pass_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_BACKEND_FAILURE,
		"end_frame reports queued command execution failure");
	check(strcmp(error.message, "mock begin-pass failure") == 0,
		"queued command backend diagnostic is preserved");
	check(mock.end_count == 0,
		"failed queued command prevents present");
	te4_renderer_context_destroy(context);

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 1u;
	mock.window_target_height = 1u;
	context = NULL;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"draw failure fixture creates a context");
	{
		te4_renderer_pipeline_desc pipeline_desc =
			make_vertex_color_pipeline(TE4_RENDERER_FALSE,
				TE4_RENDERER_FALSE);
		te4_renderer_handle pipeline = te4_renderer_null_handle();
		te4_renderer_vertex_2d vertex;
		uint16_t index = 0;
		te4_renderer_draw_desc draw;

		memset(&vertex, 0, sizeof(vertex));
		memset(&draw, 0, sizeof(draw));
		check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
			"draw-failure", &pipeline, &error) == TE4_RENDERER_OK &&
			te4_renderer_context_begin_frame(context, &frame, &error) ==
				TE4_RENDERER_OK,
			"draw failure fixture creates a pipeline and starts a frame");
		draw.pipeline = pipeline;
		draw.vertices = &vertex;
		draw.vertex_count = 1;
		draw.indices = &index;
		draw.index_count = 1;
		check(te4_renderer_draw_state_2d(1, 1, &draw.state) ==
			TE4_RENDERER_OK &&
			te4_renderer_context_draw_indexed(context, &draw, &error) ==
				TE4_RENDERER_OK,
			"draw failure fixture queues a valid draw snapshot");
		check(te4_renderer_context_destroy_pipeline(context, pipeline,
			&error) == TE4_RENDERER_OK,
			"draw failure fixture releases the producer pipeline reference");
	}
	mock.draw_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_BACKEND_FAILURE &&
		strcmp(error.message, "mock draw failure") == 0,
		"draw backend failure is preserved by command execution");
	check(mock.draw_count == 1 && mock.end_count == 0,
		"failed draw makes the context terminal before present");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 1,
		"terminal context still retires the draw pipeline exactly once");

	memset(&mock, 0, sizeof(mock));
	context = NULL;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&context, &error) == TE4_RENDERER_OK,
		"upload failure fixture creates a context");
	{
		te4_renderer_texture_desc texture_desc =
			make_sampled_texture_desc();
		te4_renderer_handle texture = te4_renderer_null_handle();
		te4_renderer_texture_upload_desc upload;
		uint8_t pixels[16];

		memset(&upload, 0, sizeof(upload));
		memset(pixels, 0, sizeof(pixels));
		check(te4_renderer_context_create_texture(context, &texture_desc,
			"upload-failure", &texture, &error) == TE4_RENDERER_OK &&
			te4_renderer_context_begin_frame(context, &frame, &error) ==
				TE4_RENDERER_OK,
			"upload failure fixture creates a texture and starts a frame");
		upload.texture = texture;
		upload.region.width = 2;
		upload.region.height = 2;
		upload.region.depth = 1;
		upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		upload.row_pitch = 8;
		upload.slice_pitch = sizeof(pixels);
		upload.pixels = pixels;
		upload.byte_count = sizeof(pixels);
		check(te4_renderer_context_upload_texture(context, &upload,
			&error) == TE4_RENDERER_OK &&
			te4_renderer_context_destroy_texture(context, texture,
				&error) == TE4_RENDERER_OK,
			"upload failure fixture queues bytes and releases producer ref");
	}
	mock.upload_texture_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_BACKEND_FAILURE &&
		strcmp(error.message, "mock texture upload failure") == 0,
		"upload backend failure is preserved by command execution");
	check(mock.upload_texture_count == 1 && mock.end_count == 0,
		"failed upload makes context terminal before present");
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 1,
		"terminal context retires failed-upload texture exactly once");
}

static void run_shader_manifest_checks(void)
{
	static const char vertex_source[] =
		"#version 120\n"
		"uniform mat4 shared;\n"
		"uniform highp vec4 vertexTint;\n"
		"void main() { gl_Position = shared * gl_Vertex; }\n";
	static const char fragment_source[] =
		"#version 120\n"
		"/* uniform int fake; */\n"
		"#ifdef GL_ES\n"
		"precision mediump float;\n"
		"#endif\n"
		"layout(location = 0) uniform sampler2D tex, mask[2];\n"
		"uniform mat4 shared;\n"
		"uniform float weights[4];\n"
		"void main() { gl_FragColor = texture2D(tex, vec2(0.0)); }\n";
	static const char mismatched_vertex[] =
		"uniform float shared; void main() { gl_Position = gl_Vertex; }";
	static const char mismatched_fragment[] =
		"uniform vec2 shared; void main() { gl_FragColor = vec4(1.0); }";
	static const char array_shape_vertex[] =
		"uniform float shape[1]; void main() { gl_Position = gl_Vertex; }";
	static const char array_shape_fragment[] =
		"uniform float shape; void main() { gl_FragColor = vec4(shape); }";
	static const char conditional_uniform[] =
		"#if FEATURE\n"
		"uniform float maybe;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char conditional_macro_uniform[] =
		"#define LOCAL_COUNT (BASE_COUNT + 1)\n"
		"#if defined(FEATURE) && FEATURE >= 2\n"
		"uniform vec2 selected[LOCAL_COUNT];\n"
		"#elif FEATURE == 1\n"
		"uniform float oldFeature;\n"
		"#else\n"
		"uniform vec4 noFeature;\n"
		"#endif\n"
		"#undef LOCAL_COUNT\n"
		"#if !defined(LOCAL_COUNT) && ((8 >> 1) == 4)\n"
		"uniform float afterUndef;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char initialized_uniform[] =
		"uniform float seeded = 1.0;\n"
		"void main() { gl_FragColor = vec4(seeded); }\n";
	static const char macro_uniform[] =
		"#define COUNT 4\n"
		"uniform float values[COUNT];\n"
		"void main() { gl_FragColor = vec4(values[0]); }\n";
	static const char function_macro[] =
		"uniform float visible;\n"
		"#define APPLY(x) (x)\n"
		"void main() { gl_FragColor = vec4(APPLY(visible)); }\n";
	static const char function_macro_conditional[] =
		"#define APPLY(x) (x)\n"
		"#if APPLY(1)\n"
		"uniform float hidden;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char function_macro_array[] =
		"#define COUNT(x) (x)\n"
		"uniform float values[COUNT(2)];\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char function_macro_global[] =
		"#define APPLY(x) x\n"
		"APPLY(uniform float hidden;)\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char function_macro_trailing_parameter[] =
		"#define APPLY(x,) (x)\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char function_macro_duplicate_parameter[] =
		"#define APPLY(x,x) (x)\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char continued_object_macro[] =
		"#define COUNT 2 \\\n"
		"  + 2\n"
		"uniform float values[COUNT];\n"
		"void main() { gl_FragColor = vec4(values[0]); }\n";
	static const char leading_continued_object_macro[] =
		"#define COUNT \\\n"
		"  4\n"
		"uniform float values[COUNT];\n"
		"void main() { gl_FragColor = vec4(values[0]); }\n";
	static const char reserved_defined_macro[] =
		"#define defined 1\n"
		"uniform float visible;\n"
		"void main() { gl_FragColor = vec4(visible); }\n";
	static const char macro_generated_defined[] =
		"#define FEATURE_TEST defined(FEATURE)\n"
		"#if FEATURE_TEST\n"
		"uniform float selected;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char inactive_unsupported_preprocessor[] =
		"#if 0\n"
		"#include \"not-read.glsl\"\n"
		"#define APPLY(x) uniform float hidden;\n"
		"#ifdef __VERSION__\n"
		"uniform float implementationHidden;\n"
		"#endif\n"
		"APPLY(0)\n"
		"#endif\n"
		"uniform float visible;\n"
		"void main() { gl_FragColor = vec4(visible); }\n";
	static const char numeric_preprocessor[] =
		"#\n"
		"#define OCTAL_COUNT 010L\n"
		"#if OCTAL_COUNT == 8\n"
		"uniform float octalValues[OCTAL_COUNT];\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char expression_operators[] =
		"#if (!(0 && (1 / 0)) && (1 || (1 / 0)) && "
		"((3 * 5) % 7 == 1) && "
		"((8 / 2) == 4) && ((10 - 3 + 1) == 8) && "
		"((1 << 3) == 8) && ((8 >> 2) == 2) && (-1 < 0) && "
		"(+2 <= 2) && (3 > 2) && (3 >= 3) && ((7 & 3) == 3) && "
		"(((1 | 2) ^ 1) == 2) && ((~0 & 1) == 1))\n"
		"uniform float expressionOperators[4];\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char division_by_zero[] =
		"#if 1 / 0\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char invalid_shift[] =
		"#if 1 << 64\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char malformed_directive_name[] =
		"#if0\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char expression_expansion_limit[] =
		"#define E0 1\n"
		"#define E1 (E0 + E0)\n"
		"#define E2 (E1 + E1)\n"
		"#define E3 (E2 + E2)\n"
		"#define E4 (E3 + E3)\n"
		"#define E5 (E4 + E4)\n"
		"#define E6 (E5 + E5)\n"
		"#define E7 (E6 + E6)\n"
		"#define E8 (E7 + E7)\n"
		"#define E9 (E8 + E8)\n"
		"#define E10 (E9 + E9)\n"
		"#define E11 (E10 + E10)\n"
		"#define E12 (E11 + E11)\n"
		"#define E13 (E12 + E12)\n"
		"#define E14 (E13 + E13)\n"
		"#define E15 (E14 + E14)\n"
		"#define E16 (E15 + E15)\n"
		"#if E16\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char incompatible_macro_redefinition[] =
		"#define COUNT 2\n"
		"#define COUNT 3\n"
		"uniform float values[COUNT];\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char reserved_macro[] =
		"#define _tome_feature 1\n"
		"uniform float visible;\n"
		"void main() { gl_FragColor = vec4(visible); }\n";
	static const char active_include[] =
		"#include \"not-read.glsl\"\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char active_error[] =
		"#error incompatible profile\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char invalid_octal[] =
		"#if 09\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char invalid_integer_suffix[] =
		"#if 1U\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char integer_overflow[] =
		"#if 9223372036854775807 + 1\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char ternary_preprocessor[] =
		"#if 1 ? 1 : 0\n"
		"uniform float impossible;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char implementation_macro[] =
		"#if __VERSION__ >= 120\n"
		"uniform float versionSelected;\n"
		"#endif\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char continued_shader_token[] =
		"uni\\\n"
		"form float hidden;\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char unsafe_macro[] =
		"#define DECL uniform float hidden;\n"
		"DECL\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char invalid_macro_array[] =
		"#define COUNT 2.5\n"
		"uniform float values[COUNT];\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char recursive_macro_array[] =
		"#define FIRST SECOND\n"
		"#define SECOND FIRST\n"
		"uniform float values[FIRST];\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char layout_overflow[] =
		"uniform float values[70000];\n"
		"void main() { gl_FragColor = vec4(values[0]); }\n";
	static const char sampler_element_overflow[] =
		"uniform sampler2D textures[300000];\n"
		"void main() { gl_FragColor = texture2D(textures[0], vec2(0.0)); }\n";
	static const char std140_fragment[] =
		"uniform float aScalar;\n"
		"uniform vec2 bVec2;\n"
		"uniform vec3 cVec3;\n"
		"uniform float dScalarAfterVec3;\n"
		"uniform vec4 eVec4;\n"
		"uniform mat3 fMat3;\n"
		"uniform mat4 gMat4;\n"
		"uniform float hFloatArray[3];\n"
		"uniform vec2 iVec2Array[2];\n"
		"uniform vec3 jVec3Array[2];\n"
		"uniform mat3 kMat3Array[2];\n"
		"uniform vec4 lVec4Array[1];\n"
		"uniform sampler2D zSampler;\n"
		"void main() { gl_FragColor = vec4(1.0); }\n";
	static const char offset_vertex[] =
		"uniform float aVertexOnly;\n"
		"uniform vec4 sharedOffset;\n"
		"void main() { gl_Position = gl_Vertex; }\n";
	static const char offset_fragment[] =
		"uniform vec4 sharedOffset;\n"
		"uniform float zFragmentOnly;\n"
		"void main() { gl_FragColor = sharedOffset; }\n";
	static const char unsupported_uniform[] =
		"uniform int count;\n"
		"void main() { gl_FragColor = vec4(float(count)); }\n";
	static const char reserved_uniform[] =
		"uniform float _tome_private;\n"
		"void main() { gl_FragColor = vec4(_tome_private); }\n";
	te4_renderer_shader_manifest_source_desc sources[2];
	te4_renderer_shader_manifest_source_desc reversed_sources[2];
	te4_renderer_shader_manifest_source_desc swapped_sources[2];
	te4_renderer_shader_manifest_desc manifest_desc;
	te4_renderer_shader_manifest_define_desc defines[2];
	te4_renderer_shader_manifest_define_desc reversed_defines[2];
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_manifest *reversed_manifest = NULL;
	te4_renderer_shader_manifest *invalid_manifest = NULL;
	te4_renderer_shader_manifest_diagnostic diagnostic;
	const te4_renderer_shader_manifest_uniform_info *uniform;
	const te4_renderer_shader_manifest_define_info *define;
	te4_renderer_shader_manifest_uniform_target_info target;
	te4_renderer_shader_manifest_uniform_target_info other_target;
	te4_renderer_shader_manifest_uniform_block_info block;
	te4_renderer_shader_source_location location;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_stage_artifact *other_fragment = NULL;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *program = NULL;
	te4_renderer_shader_program_artifact *invalid_program = NULL;
	size_t shared_index = SIZE_MAX;
	uint64_t abi_hash = 0;
	uint64_t preprocessor_hash = 0;

	memset(sources, 0, sizeof(sources));
	sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sources[0].source_name = "manifest.vert";
	sources[0].source = vertex_source;
	sources[0].source_size = sizeof(vertex_source) - 1u;
	sources[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[1].source_name = "manifest.frag";
	sources[1].source = fragment_source;
	sources[1].source_size = sizeof(fragment_source) - 1u;
	memset(&manifest_desc, 0, sizeof(manifest_desc));
	manifest_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	manifest_desc.sources = sources;
	manifest_desc.source_count = 2;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_manifest_version(manifest) ==
			TE4_RENDERER_SHADER_ABI_MANIFEST_VERSION &&
		te4_renderer_shader_manifest_target_abi_version(manifest) ==
			TE4_RENDERER_SHADER_TARGET_ABI_VERSION &&
		te4_renderer_shader_manifest_preprocessor_hash(manifest) != 0 &&
		te4_renderer_shader_manifest_define_count(manifest) == 0 &&
		te4_renderer_shader_manifest_uniform_count(manifest) == 5,
		"manifest v2 parses global uniforms and publishes deterministic preprocessing and target ABI versions");
	uniform = te4_renderer_shader_manifest_uniform_at(manifest, 0);
	check(uniform && strcmp(uniform->name, "mask") == 0 &&
		uniform->type == TE4_RENDERER_SHADER_VALUE_SAMPLER_2D &&
		uniform->array_length == 2 &&
		uniform->is_array == TE4_RENDERER_TRUE &&
		uniform->stages == TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT,
		"manifest canonicalizes multi-declarator sampler arrays by logical name");
	check(te4_renderer_shader_manifest_find_uniform(manifest, "tex",
			&shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(manifest,
			shared_index)) != NULL &&
		uniform->array_length == 1 &&
		uniform->is_array == TE4_RENDERER_FALSE,
		"manifest preserves scalar versus explicit array declaration shape");
	check(te4_renderer_shader_manifest_find_uniform(manifest, "shared",
			&shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(manifest,
			shared_index)) != NULL &&
		uniform->type == TE4_RENDERER_SHADER_VALUE_MAT4 &&
		uniform->stages == (TE4_RENDERER_SHADER_STAGE_MASK_VERTEX |
			TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT) &&
		te4_renderer_shader_manifest_uniform_location(manifest, shared_index,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &location) &&
		location.line == 2 && location.column == 14,
		"manifest merges compatible cross-stage uniforms and retains original source locations");
	check(te4_renderer_shader_manifest_uniform_target(manifest, shared_index,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &target) &&
		target.uniform_slot == TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT &&
		target.offset == 0 && target.size == 64 &&
		target.base_alignment == 16 && target.array_stride == 0 &&
		target.matrix_stride == 16 &&
		te4_renderer_shader_manifest_uniform_target(manifest, shared_index,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &other_target) &&
		other_target.offset == 0 && other_target.size == 64,
		"cross-stage mat4 owns one exact slot-zero std140 target per declaring stage");
	check(te4_renderer_shader_manifest_uniform_block(manifest,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &block) &&
		block.uniform_slot == TE4_RENDERER_SHADER_LEGACY_UNIFORM_SLOT &&
		block.base_alignment == 16 && block.size == 80 &&
		te4_renderer_shader_manifest_uniform_block(manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &block) &&
		block.size == 128,
		"each stage has an independently rounded slot-zero std140 block");
	check(te4_renderer_shader_manifest_find_uniform(manifest, "weights",
			&shared_index) &&
		te4_renderer_shader_manifest_uniform_target(manifest, shared_index,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 64 && target.size == 64 &&
		target.array_stride == 16 && target.matrix_stride == 0,
		"float arrays use std140 16-byte element stride");
	check(te4_renderer_shader_manifest_find_uniform(manifest, "tex",
			&shared_index) &&
		!te4_renderer_shader_manifest_uniform_target(manifest, shared_index,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target),
		"samplers remain logical resources and do not consume value-uniform block bytes");
	abi_hash = te4_renderer_shader_manifest_abi_hash(manifest);
	reversed_sources[0] = sources[1];
	reversed_sources[1] = sources[0];
	manifest_desc.sources = reversed_sources;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&reversed_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_abi_hash(reversed_manifest) == abi_hash,
		"manifest ABI hash is deterministic across stage input order");
	te4_renderer_shader_manifest_destroy(reversed_manifest);
	reversed_manifest = NULL;

	memset(defines, 0, sizeof(defines));
	defines[0].name = "FEATURE";
	defines[0].replacement = "2";
	defines[1].name = "BASE_COUNT";
	defines[1].replacement = "3";
	reversed_defines[0] = defines[1];
	reversed_defines[1] = defines[0];
	sources[1].source_name = "conditional-macro.frag";
	sources[1].source = conditional_macro_uniform;
	sources[1].source_size = sizeof(conditional_macro_uniform) - 1u;
	manifest_desc.sources = sources;
	manifest_desc.defines = defines;
	manifest_desc.define_count = 2;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&reversed_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_define_count(reversed_manifest) == 2 &&
		(define = te4_renderer_shader_manifest_define_at(reversed_manifest,
			0)) != NULL && strcmp(define->name, "BASE_COUNT") == 0 &&
		strcmp(define->replacement, "3") == 0 &&
		te4_renderer_shader_manifest_uniform_count(reversed_manifest) == 4 &&
		te4_renderer_shader_manifest_find_uniform(reversed_manifest,
			"selected", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(reversed_manifest,
			shared_index)) != NULL && uniform->is_array &&
		uniform->array_length == 4 &&
		te4_renderer_shader_manifest_uniform_target(reversed_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 16 && target.size == 64 &&
		target.array_stride == 16 &&
		te4_renderer_shader_manifest_find_uniform(reversed_manifest,
			"afterUndef", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(reversed_manifest,
			"oldFeature", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(reversed_manifest,
			"noFeature", NULL),
		"preprocessor evaluates nested branches, defined/undef, integer object macros, and macro array lengths");
	abi_hash = te4_renderer_shader_manifest_abi_hash(reversed_manifest);
	preprocessor_hash = te4_renderer_shader_manifest_preprocessor_hash(
		reversed_manifest);
	manifest_desc.defines = reversed_defines;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_abi_hash(invalid_manifest) == abi_hash &&
		te4_renderer_shader_manifest_preprocessor_hash(invalid_manifest) ==
			te4_renderer_shader_manifest_preprocessor_hash(reversed_manifest),
		"external define order does not change preprocessing or target ABI identity");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	defines[0].replacement = "3";
	manifest_desc.defines = defines;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_preprocessor_hash(invalid_manifest) !=
			preprocessor_hash &&
		te4_renderer_shader_manifest_abi_hash(invalid_manifest) != abi_hash &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"selected", NULL),
		"preprocessor configuration remains part of ABI identity even when it selects the same declarations");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	defines[0].replacement = "2";
	te4_renderer_shader_manifest_destroy(reversed_manifest);
	reversed_manifest = NULL;
	defines[0].replacement = "1";
	manifest_desc.defines = defines;
	manifest_desc.define_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"oldFeature", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"selected", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"noFeature", NULL),
		"#elif selects exactly one declaration branch");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	manifest_desc.defines = NULL;
	manifest_desc.define_count = 0;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"noFeature", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"selected", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"oldFeature", NULL),
		"#else supplies the deterministic no-define declaration branch");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1] = reversed_sources[0];
	manifest_desc.sources = sources;

	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = sources[0].source_name;
	stage_desc.source = sources[0].source;
	stage_desc.source_size = sources[0].source_size;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex) ==
		TE4_RENDERER_OK, "manifest fixture creates its vertex artifact");
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = sources[1].source_name;
	stage_desc.source = sources[1].source;
	stage_desc.source_size = sources[1].source_size;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &fragment) ==
		TE4_RENDERER_OK, "manifest fixture creates its fragment artifact");
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "source-manifest-program";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.manifest = manifest;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
			&program) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_program_artifact_manifest(program) == manifest &&
		te4_renderer_shader_manifest_ref_count(manifest) == 2 &&
		te4_renderer_shader_program_artifact_symbol_count(program) == 5 &&
		te4_renderer_shader_program_artifact_find_symbol(program, "mask",
			&shared_index) &&
		te4_renderer_shader_program_artifact_symbol_at(program,
			shared_index)->is_array == TE4_RENDERER_TRUE,
		"ProgramArtifact retains and deep-indexes the exact source-derived ABI manifest");
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;
	check(program && te4_renderer_shader_program_artifact_manifest(program) &&
		te4_renderer_shader_manifest_ref_count(
			te4_renderer_shader_program_artifact_manifest(program)) == 1 &&
		te4_renderer_shader_program_artifact_find_symbol(program, "weights",
			NULL),
		"ProgramArtifact owns manifest and logical symbols after the parser caller releases its reference");
	stage_desc.source = initialized_uniform;
	stage_desc.source_size = sizeof(initialized_uniform) - 1u;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc,
			&other_fragment) == TE4_RENDERER_OK,
		"manifest provenance fixture creates a different fragment artifact");
	program_desc.fragment_stage = other_fragment;
	program_desc.manifest = (te4_renderer_shader_manifest *)
		te4_renderer_shader_program_artifact_manifest(program);
	check(te4_renderer_shader_program_artifact_create(&program_desc,
			&invalid_program) == TE4_RENDERER_INVALID_ARGUMENT &&
		!invalid_program,
		"ProgramArtifact rejects a manifest paired with unrelated stage source");
	te4_renderer_shader_stage_artifact_release(other_fragment);
	other_fragment = NULL;
	stage_desc.source_name = "renamed.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = sizeof(fragment_source) - 1u;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc,
			&other_fragment) == TE4_RENDERER_OK,
		"manifest provenance fixture creates a renamed fragment artifact");
	program_desc.fragment_stage = other_fragment;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
			&invalid_program) == TE4_RENDERER_INVALID_ARGUMENT &&
		!invalid_program,
		"ProgramArtifact rejects matching bytes from an unrelated source name");
	te4_renderer_shader_stage_artifact_release(other_fragment);
	other_fragment = NULL;
	te4_renderer_shader_program_artifact_release(program);
	program = NULL;
	te4_renderer_shader_stage_artifact_release(fragment);
	fragment = NULL;
	te4_renderer_shader_stage_artifact_release(vertex);
	vertex = NULL;

	sources[0].source = mismatched_vertex;
	sources[0].source_size = sizeof(mismatched_vertex) - 1u;
	sources[1].source = mismatched_fragment;
	sources[1].source_size = sizeof(mismatched_fragment) - 1u;
	manifest_desc.sources = sources;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_CROSS_STAGE_MISMATCH,
		"manifest rejects cross-stage uniform ABI mismatches without partial output");
	sources[0].source_name = "array-shape.vert";
	sources[0].source = array_shape_vertex;
	sources[0].source_size = sizeof(array_shape_vertex) - 1u;
	sources[1].source_name = "array-shape.frag";
	sources[1].source = array_shape_fragment;
	sources[1].source_size = sizeof(array_shape_fragment) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_CROSS_STAGE_MISMATCH,
		"manifest does not collapse a one-element array into a scalar ABI");
	sources[0] = reversed_sources[1];
	sources[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[1].source_name = "conditional.frag";
	sources[1].source = conditional_uniform;
	sources[1].source_size = sizeof(conditional_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"maybe", NULL),
		"undefined identifiers evaluate to zero and remove inactive uniform declarations");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "initializer.frag";
	sources[1].source = initialized_uniform;
	sources[1].source_size = sizeof(initialized_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_INITIALIZER,
		"uniform initializers are rejected rather than silently losing default values");
	sources[1].source_name = "macro.frag";
	sources[1].source = macro_uniform;
	sources[1].source_size = sizeof(macro_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"values", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(invalid_manifest,
			shared_index)) != NULL && uniform->array_length == 4 &&
		uniform->is_array &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 0 && target.size == 64 && target.array_stride == 16,
		"object-like integer macros participate in uniform array shape and std140 layout");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;

	sources[1].source_name = "std140.frag";
	sources[1].source = std140_fragment;
	sources[1].source_size = sizeof(std140_fragment) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_uniform_block(invalid_manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &block) && block.size == 384 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest, "cVec3",
			&shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 16 && target.size == 12 &&
		target.base_alignment == 16 && target.array_stride == 0 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"dScalarAfterVec3", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 28 && target.size == 4 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest, "fMat3",
			&shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 48 && target.size == 48 &&
		target.matrix_stride == 16 && target.array_stride == 0 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"hFloatArray", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 160 && target.size == 48 &&
		target.array_stride == 16 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"kMat3Array", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 272 && target.size == 96 &&
		target.array_stride == 48 && target.matrix_stride == 16 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"lVec4Array", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target) &&
		target.offset == 368 && target.size == 16 &&
		target.array_stride == 16 &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"zSampler", &shared_index) &&
		!te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &target),
		"std140 layout freezes scalar/vector packing, matrix stride, arrays, explicit array-one, and sampler exclusion");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;

	sources[0].source_name = "offset.vert";
	sources[0].source = offset_vertex;
	sources[0].source_size = sizeof(offset_vertex) - 1u;
	sources[1].source_name = "offset.frag";
	sources[1].source = offset_fragment;
	sources[1].source_size = sizeof(offset_fragment) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"sharedOffset", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_VERTEX, &target) &&
		te4_renderer_shader_manifest_uniform_target(invalid_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &other_target) &&
		target.offset == 16 && other_target.offset == 0 &&
		te4_renderer_shader_manifest_uniform_block(invalid_manifest,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &block) && block.size == 32 &&
		te4_renderer_shader_manifest_uniform_block(invalid_manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &block) && block.size == 32,
		"one logical cross-stage uniform may have different deterministic offsets in independent stage blocks");
	abi_hash = te4_renderer_shader_manifest_abi_hash(invalid_manifest);
	swapped_sources[0] = sources[1];
	swapped_sources[1] = sources[0];
	manifest_desc.sources = swapped_sources;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&reversed_manifest, &diagnostic) == TE4_RENDERER_OK &&
		te4_renderer_shader_manifest_abi_hash(reversed_manifest) == abi_hash &&
		te4_renderer_shader_manifest_find_uniform(reversed_manifest,
			"sharedOffset", &shared_index) &&
		te4_renderer_shader_manifest_uniform_target(reversed_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_VERTEX, &target) &&
		te4_renderer_shader_manifest_uniform_target(reversed_manifest,
			shared_index, TE4_RENDERER_SHADER_STAGE_FRAGMENT, &other_target) &&
		target.offset == 16 && other_target.offset == 0,
		"canonical name-order targets are invariant to stage descriptor order");
	te4_renderer_shader_manifest_destroy(reversed_manifest);
	reversed_manifest = NULL;
	manifest_desc.sources = sources;
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[0] = reversed_sources[1];

	sources[1].source_name = "inactive-preprocessor.frag";
	sources[1].source = inactive_unsupported_preprocessor;
	sources[1].source_size =
		sizeof(inactive_unsupported_preprocessor) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"visible", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"hidden", NULL) &&
		!te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"implementationHidden", NULL),
		"inactive branches ignore unsupported include/function macros and cannot leak declarations");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "numeric-preprocessor.frag";
	sources[1].source = numeric_preprocessor;
	sources[1].source_size = sizeof(numeric_preprocessor) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"octalValues", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(invalid_manifest,
			shared_index)) != NULL && uniform->array_length == 8,
		"null directives and valid octal integer suffixes are deterministic");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "expression-operators.frag";
	sources[1].source = expression_operators;
	sources[1].source_size = sizeof(expression_operators) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"expressionOperators", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(invalid_manifest,
			shared_index)) != NULL && uniform->array_length == 4,
		"integer preprocessing freezes GLSL operator precedence, signed comparisons, and logical short-circuiting");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "division-by-zero.frag";
	sources[1].source = division_by_zero;
	sources[1].source_size = sizeof(division_by_zero) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"an evaluated division by zero rejects the whole manifest");
	sources[1].source_name = "invalid-shift.frag";
	sources[1].source = invalid_shift;
	sources[1].source_size = sizeof(invalid_shift) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"a shift outside the fixed 64-bit expression width rejects the whole manifest");
	sources[1].source_name = "malformed-directive.frag";
	sources[1].source = malformed_directive_name;
	sources[1].source_size = sizeof(malformed_directive_name) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"preprocessor directive names consume their complete identifier instead of accepting an #if prefix");
	sources[1].source_name = "expression-expansion-limit.frag";
	sources[1].source = expression_expansion_limit;
	sources[1].source_size = sizeof(expression_expansion_limit) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
		"repeated object-macro expansion is bounded by a shared expression step budget");
	sources[1].source_name = "macro-redefinition.frag";
	sources[1].source = incompatible_macro_redefinition;
	sources[1].source_size = sizeof(incompatible_macro_redefinition) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR &&
		diagnostic.location.line == 2,
		"incompatible object-macro redefinition is a whole-program gate");
	sources[1].source_name = "reserved-macro.frag";
	sources[1].source = reserved_macro;
	sources[1].source_size = sizeof(reserved_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER,
		"source macros cannot enter the reserved _tome_ namespace");
	sources[1].source_name = "active-include.frag";
	sources[1].source = active_include;
	sources[1].source_size = sizeof(active_include) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"active includes remain an explicit R12c normalizer gate");
	sources[1].source_name = "active-error.frag";
	sources[1].source = active_error;
	sources[1].source_size = sizeof(active_error) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"an active #error deterministically rejects the compatibility profile");
	sources[1].source_name = "invalid-octal.frag";
	sources[1].source = invalid_octal;
	sources[1].source_size = sizeof(invalid_octal) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"invalid octal digits cannot silently select a declaration branch");
	sources[1].source_name = "invalid-suffix.frag";
	sources[1].source = invalid_integer_suffix;
	sources[1].source_size = sizeof(invalid_integer_suffix) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"unsigned integer semantics remain outside the deterministic signed profile");
	sources[1].source_name = "integer-overflow.frag";
	sources[1].source = integer_overflow;
	sources[1].source_size = sizeof(integer_overflow) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"signed preprocessing overflow is rejected instead of wrapping");
	sources[1].source_name = "ternary-preprocessor.frag";
	sources[1].source = ternary_preprocessor;
	sources[1].source_size = sizeof(ternary_preprocessor) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"operators outside the GLSL preprocessor grammar are rejected");
	sources[1].source_name = "implementation-macro.frag";
	sources[1].source = implementation_macro;
	sources[1].source_size = sizeof(implementation_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"host/compiler-provided macros wait for normalized preprocessing");
	sources[1].source_name = "continued-token.frag";
	sources[1].source = continued_shader_token;
	sources[1].source_size = sizeof(continued_shader_token) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"continued shader tokens cannot hide a generated uniform declaration");
	defines[0].name = "_tome_external";
	defines[0].replacement = "1";
	manifest_desc.defines = defines;
	manifest_desc.define_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_INVALID_ARGUMENT &&
		!invalid_manifest,
		"external defines cannot enter the reserved _tome_ namespace");
	defines[0].name = "defined";
	defines[0].replacement = "1";
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_INVALID_ARGUMENT &&
		!invalid_manifest,
		"external defines cannot replace the preprocessor defined operator");
	manifest_desc.defines = NULL;
	manifest_desc.define_count = 0;
	sources[1].source_name = "function-macro.frag";
	sources[1].source = function_macro;
	sources[1].source_size = sizeof(function_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"visible", NULL),
		"safe function-like macros preserve the source-derived declaration ABI");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "continued-object-macro.frag";
	sources[1].source = continued_object_macro;
	sources[1].source_size = sizeof(continued_object_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"values", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(invalid_manifest,
			shared_index)) != NULL && uniform->array_length == 4,
		"continued object-like macros retain deterministic integer array shape");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "leading-continued-object-macro.frag";
	sources[1].source = leading_continued_object_macro;
	sources[1].source_size = sizeof(leading_continued_object_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_OK &&
		invalid_manifest &&
		te4_renderer_shader_manifest_find_uniform(invalid_manifest,
			"values", &shared_index) &&
		(uniform = te4_renderer_shader_manifest_uniform_at(invalid_manifest,
			shared_index)) != NULL && uniform->array_length == 4,
		"a continuation immediately after an object macro name is normalized as preprocessing trivia");
	te4_renderer_shader_manifest_destroy(invalid_manifest);
	invalid_manifest = NULL;
	sources[1].source_name = "function-macro-conditional.frag";
	sources[1].source = function_macro_conditional;
	sources[1].source_size = sizeof(function_macro_conditional) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"function-like macros cannot select manifest preprocessing branches");
	sources[1].source_name = "function-macro-array.frag";
	sources[1].source = function_macro_array;
	sources[1].source_size = sizeof(function_macro_array) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
		"function-like macros cannot define manifest array lengths");
	sources[1].source_name = "function-macro-global.frag";
	sources[1].source = function_macro_global;
	sources[1].source_size = sizeof(function_macro_global) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"function-like macros cannot synthesize declarations at global scope");
	sources[1].source_name = "function-macro-trailing-parameter.frag";
	sources[1].source = function_macro_trailing_parameter;
	sources[1].source_size = sizeof(function_macro_trailing_parameter) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"malformed trailing function-macro parameters fail closed");
	sources[1].source_name = "function-macro-duplicate-parameter.frag";
	sources[1].source = function_macro_duplicate_parameter;
	sources[1].source_size = sizeof(function_macro_duplicate_parameter) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"duplicate function-macro parameter names fail closed");
	sources[1].source_name = "reserved-defined-macro.frag";
	sources[1].source = reserved_defined_macro;
	sources[1].source_size = sizeof(reserved_defined_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"the preprocessor defined operator cannot be redefined by source");
	sources[1].source_name = "macro-generated-defined.frag";
	sources[1].source = macro_generated_defined;
	sources[1].source_size = sizeof(macro_generated_defined) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"object macros cannot generate the defined operator with undefined host semantics");
	sources[1].source_name = "unsafe-macro.frag";
	sources[1].source = unsafe_macro;
	sources[1].source_size = sizeof(unsafe_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_PREPROCESSOR,
		"macro-generated declarations are rejected instead of publishing a partial ABI");
	sources[1].source_name = "invalid-macro-array.frag";
	sources[1].source = invalid_macro_array;
	sources[1].source_size = sizeof(invalid_macro_array) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
		"non-integer macro array expressions fail with no partial manifest");
	sources[1].source_name = "recursive-macro-array.frag";
	sources[1].source = recursive_macro_array;
	sources[1].source_size = sizeof(recursive_macro_array) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_INVALID_ARRAY_LENGTH,
		"recursive object macros fail deterministically instead of exhausting the parser stack");
	sources[1].source_name = "layout-overflow.frag";
	sources[1].source = layout_overflow;
	sources[1].source_size = sizeof(layout_overflow) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT &&
		strcmp(diagnostic.source_name, "layout-overflow.frag") == 0,
		"oversized std140 blocks fail before a target ABI is published");
	sources[1].source_name = "sampler-element-overflow.frag";
	sources[1].source = sampler_element_overflow;
	sources[1].source_size = sizeof(sampler_element_overflow) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESOURCE_LIMIT,
		"sampler arrays are bounded even though they do not consume std140 bytes");
	sources[1].source_name = "unsupported.frag";
	sources[1].source = unsupported_uniform;
	sources[1].source_size = sizeof(unsupported_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_UNSUPPORTED_TYPE &&
		diagnostic.location.line == 1 &&
		strcmp(diagnostic.source_name, "unsupported.frag") == 0,
		"unsupported uniform types return an original-source diagnostic and no ABI");
	sources[1].source_name = "reserved.frag";
	sources[1].source = reserved_uniform;
	sources[1].source_size = sizeof(reserved_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc,
			&invalid_manifest, &diagnostic) == TE4_RENDERER_UNSUPPORTED &&
		!invalid_manifest && diagnostic.code ==
			TE4_RENDERER_SHADER_MANIFEST_DIAGNOSTIC_RESERVED_IDENTIFIER &&
		diagnostic.location.line == 1 &&
		strcmp(diagnostic.source_name, "reserved.frag") == 0,
		"manifest protects the internal _tome_ namespace with source diagnostics");
}

static void run_shader_normalizer_checks(void)
{
	char fragment_source[] =
		"#define LOCAL_SCALE 2\n"
		"#if FEATURE\n"
		"uniform float enabled;\n"
		"#endif\n"
		"uniform vec3 color;\n"
		"uniform float alpha;\n"
		"uniform sampler2D zetaTex;\n"
		"uniform sampler2D alphaTex;\n"
		"void main(void)\n"
		"{\n"
		"\tgl_FragColor = texture2D(zetaTex, gl_TexCoord[0].xy) * gl_Color;\n"
		"\tgl_FragColor.rgb *= color * (alpha + enabled / LOCAL_SCALE);\n"
		"}\n";
	static const char interface_vertex[] =
		"attribute vec2 pulseInput;\n"
		"varying vec2 pulse;\n"
		"uniform float shared;\n"
		"void main(void) {\n"
		"  pulse = pulseInput;\n"
		"  gl_TexCoord[0] = gl_MultiTexCoord0;\n"
		"  gl_FrontColor = gl_Color;\n"
		"  gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
		"}\n";
	static const char interface_fragment[] =
		"varying vec2 pulse;\n"
		"uniform float shared;\n"
		"void main(void) { gl_FragColor = vec4(pulse, shared, 1.0); }\n";
	static const char inactive_reserved[] =
		"#if 0\n"
		"#extension GL_ARB_bindless_texture : enable\n"
		"vec4 _tome_hidden;\n"
		"void hidden(void) { vec4 x = gl_FragCoord; }\n"
		"#endif\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char safe_continued_macro[] =
		"#define APPLY(x) \\\n"
		"  ((x) * 2.0)\n"
		"uniform float value;\n"
		"void main(void) { gl_FragColor = vec4(APPLY(value)); }\n";
	static const char modern_reserved_identifiers[] =
		"uniform float shared;\n"
		"void main(void) {\n"
		"  vec4 sample = vec4(shared);\n"
		"  gl_FragColor = sample;\n"
		"}\n";
	static const char legacy_length_member[] =
		"struct Arc { float length; };\n"
		"void main(void) {\n"
		"  Arc arc;\n"
		"  arc.length = 1.0;\n"
		"  gl_FragColor = vec4(length(vec2(arc.length)));\n"
		"}\n";
	static const char clip_position_vec3_translation[] =
		"void main(void) {\n"
		"  gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex + "
			"vec3(10.0, 10.0, 0.0);\n"
		"}\n";
	static const char reserved_identifier_macro[] =
		"#define sample 1.0\n"
		"void main(void) { gl_FragColor = vec4(sample); }\n";
	static const char layout_qualified_uniform[] =
		"layout(location = 7) uniform float value;\n"
		"void main(void) { gl_FragColor = vec4(value); }\n";
	static const char sensitive_continued_macro[] =
		"#define SAMPLE(tex, uv) \\\n"
		"  texture2D(tex, uv)\n"
		"uniform sampler2D tex;\n"
		"void main(void) { gl_FragColor = SAMPLE(tex, vec2(0.0)); }\n";
	static const char fragcoord_source[] =
		"uniform float phase;\n"
		"void main(void) { gl_FragColor = vec4(gl_FragCoord.xy, phase, 1.0); }\n";
	static const char fragcoord_redeclaration_source[] =
		"layout(origin_upper_left, pixel_center_integer) in vec4 gl_FragCoord;\n"
		"void main(void) { gl_FragColor = gl_FragCoord; }\n";
	static const char vertex_fragcoord_source[] =
		"void main(void) { gl_Position = gl_FragCoord; }\n";
	static const char gpu_shader4_source[] =
		"#extension /* legacy */ GL_EXT_gpu_shader4 /* separator */ : /* behavior */ enable // core in 450\n"
		"uniform float value;\n"
		"void main(void) {\n"
		"  int bits = ((1 << 2) ^ 3) & 7;\n"
		"  gl_FragColor = vec4(float(bits) + value);\n"
		"}\n";
	static const char extension_source[] =
		"#extension GL_EXT_gpu_shader4 : require\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char extension_warn_source[] =
		"#extension GL_EXT_gpu_shader4 : warn\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char extension_disable_source[] =
		"#extension GL_EXT_gpu_shader4 : disable\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char unknown_extension_source[] =
		"#extension GL_ARB_bindless_texture : enable\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char malformed_extension_source[] =
		"#extension GL_EXT_gpu_shader4 enable\n"
		"void main(void) { gl_FragColor = vec4(1.0); }\n";
	static const char fragment_varying_only[] =
		"varying vec2 orphan;\n"
		"void main(void) { gl_FragColor = vec4(orphan, 0.0, 1.0); }\n";
	static const char sampler_array_source[] =
		"uniform sampler2D tex[2];\n"
		"uniform sampler3D volume;\n"
		"void main(void) {\n"
		"  vec4 first = texture2D(tex[0u], vec2(0.0));\n"
		"  vec4 second = texture2D(tex[0x1], vec2(1.0));\n"
		"  vec4 octal = texture2D(tex[01], vec2(0.5));\n"
		"  gl_FragColor = first + second + octal + texture3D(volume, vec3(0.5));\n"
		"}\n";
	static const char sampler_array_dynamic_index[] =
		"uniform sampler2D tex[2];\n"
		"void main(void) { gl_FragColor = texture2D(tex[int(1.0)], vec2(0.0)); }\n";
	static const char sampler_array_out_of_range[] =
		"uniform sampler2D tex[2];\n"
		"void main(void) { gl_FragColor = texture2D(tex[2], vec2(0.0)); }\n";
	static const char sampler_array_resource_limit[] =
		"uniform sampler2D tex[4097];\n"
		"void main(void) { gl_FragColor = texture2D(tex[0], vec2(0.0)); }\n";
	static const char sampler_array_macro_alias[] =
		"#define ARRAY_ALIAS tex\n"
		"uniform sampler2D tex[2];\n"
		"void main(void) { gl_FragColor = texture2D(ARRAY_ALIAS[0], vec2(0.0)); }\n";
	static const char reserved_body_source[] =
		"vec4 _tome_collision;\n"
		"void main(void) { gl_FragColor = _tome_collision; }\n";
	te4_renderer_shader_manifest_source_desc sources[2];
	te4_renderer_shader_manifest_define_desc defines[1];
	te4_renderer_shader_manifest_desc manifest_desc;
	te4_renderer_shader_manifest *manifest = NULL;
	te4_renderer_shader_manifest *other_manifest = NULL;
	te4_renderer_shader_normalized_program *program = NULL;
	te4_renderer_shader_normalized_program *other_program = NULL;
	te4_renderer_shader_stage_artifact *vertex_artifact = NULL;
	te4_renderer_shader_stage_artifact *fragment_artifact = NULL;
	te4_renderer_shader_program_artifact *program_artifact = NULL;
	te4_renderer_shader_program_artifact *invalid_program_artifact = NULL;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_manifest_diagnostic manifest_diagnostic;
	te4_renderer_shader_normalizer_diagnostic diagnostic;
	te4_renderer_shader_normalized_stage_info vertex_stage;
	te4_renderer_shader_normalized_stage_info fragment_stage;
	te4_renderer_shader_sampler_target_info sampler_target;
	te4_renderer_shader_interface_target_info interface_target;
	const te4_renderer_shader_builtin_target_info *builtin;
	te4_renderer_shader_mapped_location mapped;
	size_t mapped_offset;
	size_t original_offset;
	uint32_t mapped_line;
	uint32_t mapped_column;
	uint64_t normalized_hash;

	memset(sources, 0, sizeof(sources));
	memset(&manifest_desc, 0, sizeof(manifest_desc));
	defines[0].name = "FEATURE";
	defines[0].replacement = "1";
	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "normalizer.frag";
	sources[0].source = fragment_source;
	sources[0].source_size = sizeof(fragment_source) - 1u;
	manifest_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	manifest_desc.sources = sources;
	manifest_desc.source_count = 1;
	manifest_desc.defines = defines;
	manifest_desc.define_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest,
		"normalizer fixture first builds the exact manifest v2 declaration ABI");
	check(te4_renderer_shader_manifest_stage_byte_is_active(manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT,
			(size_t)(strstr(fragment_source, "enabled") - fragment_source)) &&
		!te4_renderer_shader_manifest_stage_byte_is_active(manifest,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, sizeof(fragment_source)),
		"manifest exposes only its derived active-token view within source bounds");
	check(te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_version(program) ==
			TE4_RENDERER_SHADER_NORMALIZER_VERSION &&
		te4_renderer_shader_normalized_program_binding_layout_version(program) ==
			TE4_RENDERER_SHADER_BINDING_LAYOUT_VERSION &&
		te4_renderer_shader_normalized_program_coordinate_version(program) ==
			TE4_RENDERER_SHADER_COORDINATE_SEMANTICS_VERSION &&
		te4_renderer_shader_normalized_program_hash(program) != 0,
		"legacy-glsl-v1 produces a versioned immutable executable-source artifact");
	check(te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &vertex_stage) &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		vertex_stage.synthesized && !fragment_stage.synthesized &&
		vertex_stage.uniform_slot == 0 &&
		vertex_stage.uniform_block_size == 64 &&
		fragment_stage.uniform_slot == 0 &&
		fragment_stage.uniform_block_size == 32,
		"fragment-only legacy input gains a default vertex and independent complete slot-zero ABIs");
	check(strstr(vertex_stage.source,
			"layout(offset = 0) mat4 _tome_ModelViewProjectionMatrix") &&
		strstr(vertex_stage.source,
			"gl_Position = _tome_ModelViewProjectionMatrix * _tome_vertexPosition") &&
		strstr(fragment_stage.source,
			"layout(offset = 0) float alpha;") &&
		strstr(fragment_stage.source,
			"layout(offset = 16) vec3 color;") &&
		strstr(fragment_stage.source,
			"layout(offset = 28) float enabled;") &&
		strstr(fragment_stage.source,
			"#define FEATURE 1") &&
		strstr(fragment_stage.source,
			"_tome_fragColor = vec4(0.0, 0.0, 0.0, 1.0);") &&
		!strstr(fragment_stage.source, "texture2D("),
		"normalizer emits manifest-matched offsets, external defines, deterministic output init and token-aware texture lowering");
	check(te4_renderer_shader_normalized_program_interface_target_count(
			program) == 8 &&
		te4_renderer_shader_normalized_program_find_interface_target(program,
			"_tome_vertexPosition", TE4_RENDERER_SHADER_STAGE_VERTEX,
			TE4_RENDERER_SHADER_INTERFACE_INPUT, &interface_target) &&
		interface_target.type == TE4_RENDERER_SHADER_VALUE_VEC4 &&
		interface_target.location == 0 && interface_target.generated &&
		te4_renderer_shader_normalized_program_find_interface_target(program,
			"_tome_fragColor", TE4_RENDERER_SHADER_STAGE_FRAGMENT,
			TE4_RENDERER_SHADER_INTERFACE_OUTPUT, &interface_target) &&
		interface_target.type == TE4_RENDERER_SHADER_VALUE_VEC4 &&
		interface_target.location == 0 && interface_target.generated,
		"fragment-only normalization publishes the complete generated stage-interface ABI");
	check(te4_renderer_shader_normalized_program_sampler_target_count(program) ==
			2 &&
		te4_renderer_shader_normalized_program_find_sampler_target(program,
			"alphaTex", TE4_RENDERER_SHADER_STAGE_FRAGMENT,
			&sampler_target) && sampler_target.resource_index == 0 &&
		sampler_target.spirv_set == 2 && sampler_target.spirv_binding == 0 &&
		te4_renderer_shader_normalized_program_find_sampler_target(program,
			"zetaTex", TE4_RENDERER_SHADER_STAGE_FRAGMENT,
			&sampler_target) && sampler_target.resource_index == 1 &&
		sampler_target.spirv_binding == 1 &&
		strstr(fragment_stage.source,
			"layout(set = 2, binding = 0) uniform sampler2D alphaTex;") &&
		strstr(fragment_stage.source,
			"layout(set = 2, binding = 1) uniform sampler2D zetaTex;"),
		"samplers receive dense per-stage resource indices in canonical logical-name order");
	builtin = te4_renderer_shader_normalized_program_builtin_target_at(program,
		0);
	check(te4_renderer_shader_normalized_program_builtin_target_count(program) ==
			1 && builtin && builtin->kind ==
			TE4_RENDERER_SHADER_BUILTIN_MODEL_VIEW_PROJECTION &&
		builtin->stage == TE4_RENDERER_SHADER_STAGE_VERTEX &&
		builtin->uniform_slot == 0 && builtin->offset == 0 &&
		builtin->size == 64 && builtin->matrix_stride == 16,
		"generated MVP remains backend-neutral metadata in the same vertex slot-zero block");
	check(te4_renderer_shader_normalized_program_source_map_count(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT) > 3 &&
		te4_renderer_shader_normalized_program_map_location(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, 1, 1, &mapped) &&
		mapped.generated && strcmp(mapped.source_name, "<tome-generated>") == 0,
		"source map explicitly identifies generated compatibility prelude lines");
	{
		const char *mapped_text = strstr(fragment_stage.source,
			"\t_tome_fragColor = texture");
		const char *original_text = strstr(fragment_source, "gl_FragColor");
		mapped_offset = mapped_text ?
			(size_t)(mapped_text + 1 - fragment_stage.source) : 0;
		original_offset = original_text ?
			(size_t)(original_text - fragment_source) : 0;
		selftest_line_column(fragment_stage.source, mapped_offset,
			&mapped_line, &mapped_column);
		check(mapped_text && original_text &&
			te4_renderer_shader_normalized_program_map_location(program,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, mapped_line, mapped_column,
				&mapped) && !mapped.generated &&
			strcmp(mapped.source_name, "normalizer.frag") == 0 &&
			mapped.original_location.byte_offset == original_offset &&
			mapped.original_location.line == 11,
			"rewritten-token diagnostics map back to the original addon byte and line");
	}
	normalized_hash = te4_renderer_shader_normalized_program_hash(program);
	fragment_source[0] = 'X';
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;
	check(te4_renderer_shader_normalized_program_manifest(program) &&
		te4_renderer_shader_normalized_program_hash(program) == normalized_hash &&
		strstr(fragment_stage.source, "#define LOCAL_SCALE 2"),
		"normalized artifact retains the immutable manifest/source graph after producers mutate and release inputs");
	check(te4_renderer_shader_normalized_program_retain(program) ==
			TE4_RENDERER_OK &&
		te4_renderer_shader_normalized_program_ref_count(program) == 2,
		"normalized program uses explicit CPU artifact ownership");
	te4_renderer_shader_normalized_program_release(program);
	te4_renderer_shader_normalized_program_release(program);
	program = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sources[0].source_name = "interface.vert";
	sources[0].source = interface_vertex;
	sources[0].source_size = sizeof(interface_vertex) - 1u;
	sources[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[1].source_name = "interface.frag";
	sources[1].source = interface_fragment;
	sources[1].source_size = sizeof(interface_fragment) - 1u;
	manifest_desc.sources = sources;
	manifest_desc.source_count = 2;
	manifest_desc.defines = NULL;
	manifest_desc.define_count = 0;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &vertex_stage) &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage),
		"custom vertex/fragment legacy program normalizes as one interface-checked unit");
	check(!vertex_stage.synthesized && !fragment_stage.synthesized &&
		vertex_stage.uniform_block_size == 80 &&
		fragment_stage.uniform_block_size == 16 &&
		strstr(vertex_stage.source,
			"layout(location = 4) in vec2 pulseInput;") &&
		strstr(vertex_stage.source,
			"layout(location = 2) out vec2 pulse;") &&
		strstr(fragment_stage.source,
			"layout(location = 2) in vec2 pulse;") &&
		strstr(vertex_stage.source,
			"layout(offset = 16) mat4 _tome_ModelViewProjectionMatrix;") &&
		strstr(vertex_stage.source,
			"layout(offset = 0) float _tome_legacy_shared;") &&
		strstr(fragment_stage.source,
			"layout(offset = 0) float _tome_legacy_shared;") &&
		strstr(fragment_stage.source,
			"vec4(pulse, _tome_legacy_shared, 1.0)") &&
		strstr(vertex_stage.source, "_tome_color = _tome_vertexColor") &&
		strstr(vertex_stage.source, "_tome_texCoord0 = _tome_vertexTexCoord0"),
		"attribute/varying locations, cross-stage blocks and fixed vertex builtins use deterministic namespaces");
	check(te4_renderer_shader_normalized_program_interface_target_count(
			program) == 11 &&
		te4_renderer_shader_normalized_program_find_interface_target(program,
			"pulseInput", TE4_RENDERER_SHADER_STAGE_VERTEX,
			TE4_RENDERER_SHADER_INTERFACE_INPUT, &interface_target) &&
		interface_target.type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		interface_target.location == 4 && !interface_target.generated &&
		te4_renderer_shader_normalized_program_find_interface_target(program,
			"pulse", TE4_RENDERER_SHADER_STAGE_VERTEX,
			TE4_RENDERER_SHADER_INTERFACE_OUTPUT, &interface_target) &&
		interface_target.type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		interface_target.location == 2 && !interface_target.generated &&
		te4_renderer_shader_normalized_program_find_interface_target(program,
			"pulse", TE4_RENDERER_SHADER_STAGE_FRAGMENT,
			TE4_RENDERER_SHADER_INTERFACE_INPUT, &interface_target) &&
		interface_target.type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		interface_target.location == 2 && !interface_target.generated,
		"normalized artifact exposes deterministic custom attribute and cross-stage varying targets without reparsing GLSL");
	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "interface.vert";
	stage_desc.source = interface_vertex;
	stage_desc.source_size = sizeof(interface_vertex) - 1u;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc,
			&vertex_artifact) == TE4_RENDERER_OK && vertex_artifact,
		"normalized ownership fixture creates the matching vertex source artifact");
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "interface.frag";
	stage_desc.source = interface_fragment;
	stage_desc.source_size = sizeof(interface_fragment) - 1u;
	check(te4_renderer_shader_stage_artifact_create(&stage_desc,
			&fragment_artifact) == TE4_RENDERER_OK && fragment_artifact,
		"normalized ownership fixture creates the matching fragment source artifact");
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "normalized-interface";
	program_desc.vertex_stage = vertex_artifact;
	program_desc.fragment_stage = fragment_artifact;
	program_desc.manifest = manifest;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &other_manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && other_manifest &&
		te4_renderer_shader_normalize_program(other_manifest, &other_program,
			&diagnostic) == TE4_RENDERER_OK && other_program,
		"normalized provenance fixture creates an equal-content but independently owned manifest graph");
	program_desc.normalized_program = other_program;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
			&invalid_program_artifact) == TE4_RENDERER_INVALID_ARGUMENT &&
		!invalid_program_artifact,
		"ProgramArtifact rejects a normalized program derived from a different manifest object even when source bytes match");
	te4_renderer_shader_normalized_program_destroy(other_program);
	other_program = NULL;
	te4_renderer_shader_manifest_destroy(other_manifest);
	other_manifest = NULL;
	program_desc.normalized_program = program;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
			&program_artifact) == TE4_RENDERER_OK && program_artifact &&
		te4_renderer_shader_program_artifact_normalized_program(
			program_artifact) == program &&
		te4_renderer_shader_normalized_program_ref_count(program) == 2,
		"ShaderProgramArtifact retains the exact normalized executable-source artifact");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;
	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "sampler-array.frag";
	sources[0].source = sampler_array_source;
	sources[0].source_size = sizeof(sampler_array_source) - 1u;
	manifest_desc.source_count = 1;
	defines[0].name = "ARRAY_ALIAS";
	defines[0].replacement = "tex";
	manifest_desc.defines = defines;
	manifest_desc.define_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &other_manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && other_manifest &&
		te4_renderer_shader_normalize_program(other_manifest, &other_program,
			&diagnostic) == TE4_RENDERER_UNSUPPORTED && !other_program &&
		diagnostic.code ==
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
		"external preprocessing defines cannot alias a sampler array around portable element lowering");
	te4_renderer_shader_manifest_destroy(other_manifest);
	other_manifest = NULL;
	manifest_desc.defines = NULL;
	manifest_desc.define_count = 0;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_version(program) == 5u &&
		te4_renderer_shader_normalized_program_binding_layout_version(program) ==
			2u &&
		te4_renderer_shader_normalized_program_sampler_target_count(program) ==
			3u &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage),
		"normalizer v5 publishes one dense physical resource per statically indexed sampler-array element");
	check(program && fragment_stage.source &&
		strstr(fragment_stage.source,
			"layout(set = 2, binding = 0) uniform sampler2D _tome_sampler_0;") &&
		strstr(fragment_stage.source,
			"layout(set = 2, binding = 1) uniform sampler2D _tome_sampler_1;") &&
		strstr(fragment_stage.source,
			"layout(set = 2, binding = 2) uniform sampler3D volume;") &&
		strstr(fragment_stage.source, "texture(_tome_sampler_0, vec2(0.0))") &&
		strstr(fragment_stage.source, "texture(_tome_sampler_1, vec2(1.0))") &&
		strstr(fragment_stage.source, "texture(_tome_sampler_1, vec2(0.5))") &&
		!strstr(fragment_stage.source, "tex["),
		"sampler-array lowering replaces direct literal element uses and emits standalone portable declarations");
	check(program &&
		te4_renderer_shader_normalized_program_find_sampler_target(program,
			"tex", TE4_RENDERER_SHADER_STAGE_FRAGMENT, &sampler_target) &&
		sampler_target.element_index == 0u && sampler_target.array_length == 2u &&
		sampler_target.is_array &&
		sampler_target.resource_index == 0u && sampler_target.spirv_set == 2u &&
		sampler_target.spirv_binding == 0u &&
		strcmp(sampler_target.physical_name, "_tome_sampler_0") == 0 &&
		te4_renderer_shader_normalized_program_find_sampler_element_target(
			program, "tex", TE4_RENDERER_SHADER_STAGE_FRAGMENT, 1u,
			&sampler_target) && sampler_target.element_index == 1u &&
		sampler_target.is_array && sampler_target.array_length == 2u &&
		sampler_target.resource_index == 1u &&
		strcmp(sampler_target.physical_name, "_tome_sampler_1") == 0,
		"logical sampler-array elements map deterministically to exact dense physical slots");
	{
		const char *mapped_call = program && fragment_stage.source ?
			strstr(fragment_stage.source, "texture(_tome_sampler_1") : NULL;
		const char *mapped_text = mapped_call ?
			mapped_call + strlen("texture(") : NULL;
		const char *original_text = strstr(sampler_array_source, "tex[0x1]");
		mapped_offset = mapped_text ?
			(size_t)(mapped_text - fragment_stage.source) : 0;
		original_offset = original_text ?
			(size_t)(original_text - sampler_array_source) : 0;
		mapped_line = 0;
		mapped_column = 0;
		if (mapped_text)
			selftest_line_column(fragment_stage.source, mapped_offset,
				&mapped_line, &mapped_column);
		check(mapped_text && original_text &&
			te4_renderer_shader_normalized_program_map_location(program,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, mapped_line, mapped_column,
				&mapped) && !mapped.generated &&
			strcmp(mapped.source_name, "sampler-array.frag") == 0 &&
			mapped.original_location.byte_offset == original_offset &&
			mapped.original_location.line == 5u,
			"sampler-array physical-name diagnostics map to the original literal element expression");
	}
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "modern-reserved-identifiers.frag";
	sources[0].source = modern_reserved_identifiers;
	sources[0].source_size = sizeof(modern_reserved_identifiers) - 1u;
	manifest_desc.source_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		strstr(fragment_stage.source,
			"layout(offset = 0) float _tome_legacy_shared;") &&
		strstr(fragment_stage.source,
			"vec4 _tome_legacy_sample = vec4(_tome_legacy_shared);") &&
		strstr(fragment_stage.source,
			"_tome_fragColor = _tome_legacy_sample;"),
		"normalizer v3 maps declared legacy identifiers that became modern GLSL keywords to stable physical names");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].source_name = "legacy-length-member.frag";
	sources[0].source = legacy_length_member;
	sources[0].source_size = sizeof(legacy_length_member) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		strstr(fragment_stage.source,
			"float _tome_legacy_member_length;") &&
		strstr(fragment_stage.source,
			"arc._tome_legacy_member_length = 1.0") &&
		strstr(fragment_stage.source,
			"length(vec2(arc._tome_legacy_member_length))"),
		"normalizer v3 lowers legacy struct members named length without rewriting the builtin length function");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sources[0].source_name = "clip-position-vec3-translation.vert";
	sources[0].source = clip_position_vec3_translation;
	sources[0].source_size = sizeof(clip_position_vec3_translation) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_VERTEX, &vertex_stage) &&
		strstr(vertex_stage.source,
			"_tome_ModelViewProjectionMatrix * _tome_vertexPosition + vec4(10.0, 10.0, 0.0, 0.0)"),
		"normalizer v3 makes the tracked legacy vec3 clip-position translation an explicit zero-W vec4");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;
	check(program_artifact &&
		te4_renderer_shader_program_artifact_normalized_program(
			program_artifact) &&
		te4_renderer_shader_normalized_program_manifest(
			te4_renderer_shader_program_artifact_normalized_program(
				program_artifact)),
		"ProgramArtifact keeps the normalized source map and manifest graph alive after producer release");
	te4_renderer_shader_program_artifact_release(program_artifact);
	program_artifact = NULL;
	te4_renderer_shader_stage_artifact_release(fragment_artifact);
	fragment_artifact = NULL;
	te4_renderer_shader_stage_artifact_release(vertex_artifact);
	vertex_artifact = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "inactive.frag";
	sources[0].source = inactive_reserved;
	sources[0].source_size = sizeof(inactive_reserved) - 1u;
	manifest_desc.source_count = 1;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program,
		"normalizer consumes the manifest preprocessing decision and ignores inactive extension/reserved/FragCoord tokens");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].source_name = "safe-macro.frag";
	sources[0].source = safe_continued_macro;
	sources[0].source_size = sizeof(safe_continued_macro) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		strstr(fragment_stage.source, "#define APPLY(x) \\\n") &&
		strstr(fragment_stage.source, "vec4(APPLY(value))") &&
		!strstr(fragment_stage.source, "gl_FragColor"),
		"safe continued function macros survive executable normalization while surrounding legacy builtins are rewritten");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "gpu-shader4.frag";
	sources[0].source = gpu_shader4_source;
	sources[0].source_size = sizeof(gpu_shader4_source) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		!strstr(fragment_stage.source, "#extension") &&
		strstr(fragment_stage.source, "((1 << 2) ^ 3) & 7"),
		"normalizer v3 consumes only the legacy gpu_shader4 enable directive while preserving its now-core integer syntax");
	{
		const char *mapped_text = strstr(fragment_stage.source,
			"_tome_fragColor = vec4(float(bits)");
		const char *original_text = strstr(gpu_shader4_source, "gl_FragColor");
		mapped_offset = mapped_text ?
			(size_t)(mapped_text - fragment_stage.source) : 0;
		original_offset = original_text ?
			(size_t)(original_text - gpu_shader4_source) : 0;
		selftest_line_column(fragment_stage.source, mapped_offset,
			&mapped_line, &mapped_column);
		check(mapped_text && original_text &&
			te4_renderer_shader_normalized_program_map_location(program,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, mapped_line, mapped_column,
				&mapped) && !mapped.generated &&
			strcmp(mapped.source_name, "gpu-shader4.frag") == 0 &&
			mapped.original_location.byte_offset == original_offset &&
			mapped.original_location.line == 5,
			"blanking the supported extension preserves exact later original-source diagnostics");
	}
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].source_name = "layout-qualified.frag";
	sources[0].source = layout_qualified_uniform;
	sources[0].source_size = sizeof(layout_qualified_uniform) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage) &&
		!strstr(fragment_stage.source, "layout(location = 7)") &&
		strstr(fragment_stage.source, "layout(offset = 0) float value;"),
		"legacy layout qualifiers are blanked with loose uniforms before the canonical block is emitted");
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	sources[0].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	sources[0].source_name = "fragcoord.frag";
	sources[0].source = fragcoord_source;
	sources[0].source_size = sizeof(fragcoord_source) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && manifest &&
		te4_renderer_shader_manifest_uniform_count(manifest) == 1 &&
		te4_renderer_shader_normalize_program(manifest, &program,
			&diagnostic) == TE4_RENDERER_OK && program &&
		te4_renderer_shader_normalized_program_coordinate_version(program) ==
			TE4_RENDERER_SHADER_COORDINATE_SEMANTICS_VERSION &&
		te4_renderer_shader_normalized_program_stage(program,
			TE4_RENDERER_SHADER_STAGE_FRAGMENT, &fragment_stage),
		"normalizer v4 admits active fragment gl_FragCoord without exposing its generated extent as a logical uniform");
	builtin = te4_renderer_shader_normalized_program_builtin_target_at(program,
		1);
	check(te4_renderer_shader_normalized_program_builtin_target_count(program) ==
			2 && builtin &&
		builtin->kind ==
			TE4_RENDERER_SHADER_BUILTIN_RENDER_TARGET_PIXEL_EXTENT &&
		builtin->stage == TE4_RENDERER_SHADER_STAGE_FRAGMENT &&
		builtin->uniform_slot == 0 && builtin->offset == 16 &&
		builtin->size == 8 && builtin->base_alignment == 8 &&
		builtin->matrix_stride == 0 &&
		fragment_stage.uniform_block_size == 32 &&
		strstr(fragment_stage.source,
			"layout(offset = 0) float phase;") &&
		strstr(fragment_stage.source,
			"layout(offset = 16) vec2 _tome_RenderTargetPixelExtent;") &&
		strstr(fragment_stage.source,
			"vec4 _tome_LegacyFragCoord;") &&
		strstr(fragment_stage.source,
			"_tome_RenderTargetPixelExtent.y - gl_FragCoord.y") &&
		strstr(fragment_stage.source,
			"vec4(_tome_LegacyFragCoord.xy, phase, 1.0)"),
		"legacy FragCoord appends a private target-pixel extent after the logical fragment block and preserves X/Z/W while flipping only Y");
	{
		const char *mapped_text = strstr(fragment_stage.source,
			"_tome_LegacyFragCoord.xy");
		const char *original_text = strstr(fragcoord_source, "gl_FragCoord");
		mapped_offset = mapped_text ?
			(size_t)(mapped_text - fragment_stage.source) : 0;
		original_offset = original_text ?
			(size_t)(original_text - fragcoord_source) : 0;
		selftest_line_column(fragment_stage.source, mapped_offset,
			&mapped_line, &mapped_column);
		check(mapped_text && original_text &&
			te4_renderer_shader_normalized_program_map_location(program,
				TE4_RENDERER_SHADER_STAGE_FRAGMENT, mapped_line, mapped_column,
				&mapped) && !mapped.generated &&
			strcmp(mapped.source_name, "fragcoord.frag") == 0 &&
			mapped.original_location.byte_offset == original_offset &&
			mapped.original_location.line == 2,
			"legacy FragCoord token lowering maps diagnostics to the exact original addon byte");
	}
	te4_renderer_shader_normalized_program_destroy(program);
	program = NULL;
	te4_renderer_shader_manifest_destroy(manifest);
	manifest = NULL;

	#define CHECK_NORMALIZER_GATE(source_value, source_label, expected_code, description) \
	do { \
		sources[0].source_name = (source_label); \
		sources[0].source = (source_value); \
		sources[0].source_size = sizeof(source_value) - 1u; \
		check(te4_renderer_shader_manifest_create(&manifest_desc, &other_manifest, \
				&manifest_diagnostic) == TE4_RENDERER_OK && other_manifest && \
			te4_renderer_shader_normalize_program(other_manifest, &other_program, \
				&diagnostic) == TE4_RENDERER_UNSUPPORTED && !other_program && \
			diagnostic.code == (expected_code) && \
			strcmp(diagnostic.source_name, (source_label)) == 0, (description)); \
		te4_renderer_shader_manifest_destroy(other_manifest); \
		other_manifest = NULL; \
	} while (0)
	CHECK_NORMALIZER_GATE(fragcoord_redeclaration_source,
		"fragcoord-redeclaration.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_COORDINATE_GATE,
		"explicit FragCoord origin/pixel-center redeclarations remain a fail-closed coordinate gate");
	CHECK_NORMALIZER_GATE(extension_source, "extension.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
		"non-enable gpu_shader4 behaviors remain explicit profile gates");
	CHECK_NORMALIZER_GATE(extension_warn_source, "extension-warn.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
		"gpu_shader4 warn behavior remains an explicit profile gate");
	CHECK_NORMALIZER_GATE(extension_disable_source, "extension-disable.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
		"gpu_shader4 disable behavior remains an explicit profile gate");
	CHECK_NORMALIZER_GATE(unknown_extension_source, "unknown-extension.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
		"arbitrary OpenGL extensions remain fail-closed profile gates");
	CHECK_NORMALIZER_GATE(malformed_extension_source, "malformed-extension.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_EXTENSION,
		"malformed gpu_shader4 directives remain fail-closed profile gates");
	CHECK_NORMALIZER_GATE(sensitive_continued_macro, "sensitive-macro.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
		"continued macros that produce legacy builtin tokens fail before an executable artifact is published");
	CHECK_NORMALIZER_GATE(reserved_identifier_macro, "reserved-identifier-macro.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_DIRECTIVE,
		"macros containing identifiers reserved by the modern compiler target fail closed instead of bypassing physical-name lowering");
	CHECK_NORMALIZER_GATE(fragment_varying_only, "orphan.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_INTERFACE_MISMATCH,
		"fragment-only custom varyings are rejected instead of guessed by the default vertex");
	CHECK_NORMALIZER_GATE(sampler_array_dynamic_index,
		"sampler-array-dynamic.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
		"sampler arrays with expression indices remain fail closed instead of guessing physical slots");
	CHECK_NORMALIZER_GATE(sampler_array_out_of_range,
		"sampler-array-out-of-range.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
		"out-of-range sampler-array element references fail before publishing a partial artifact");
	CHECK_NORMALIZER_GATE(sampler_array_resource_limit,
		"sampler-array-resource-limit.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESOURCE_LIMIT,
		"sampler-array physical resources remain bounded before target allocation");
	CHECK_NORMALIZER_GATE(sampler_array_macro_alias,
		"sampler-array-macro-alias.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_SAMPLER_ARRAY,
		"source macros cannot hide the logical sampler array from portable slot assignment");
	CHECK_NORMALIZER_GATE(reserved_body_source, "reserved-body.frag",
		TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_RESERVED_IDENTIFIER,
		"the generated _tome_ namespace is protected across the complete active token stream");
#undef CHECK_NORMALIZER_GATE
	sources[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	sources[0].source_name = "vertex-fragcoord.vert";
	sources[0].source = vertex_fragcoord_source;
	sources[0].source_size = sizeof(vertex_fragcoord_source) - 1u;
	check(te4_renderer_shader_manifest_create(&manifest_desc, &other_manifest,
			&manifest_diagnostic) == TE4_RENDERER_OK && other_manifest &&
		te4_renderer_shader_normalize_program(other_manifest, &other_program,
			&diagnostic) == TE4_RENDERER_UNSUPPORTED && !other_program &&
		diagnostic.code ==
			TE4_RENDERER_SHADER_NORMALIZER_DIAGNOSTIC_UNSUPPORTED_BUILTIN,
		"gl_FragCoord in a vertex source fails before publishing a partial artifact");
	te4_renderer_shader_manifest_destroy(other_manifest);
	other_manifest = NULL;
}

static void run_shader_object_model_checks(void)
{
	char vertex_name[] = "addon.vert";
	char fragment_name[] = "addon.frag";
	char vertex_source[] = "void main() { gl_Position = gl_Vertex; }";
	char fragment_source[] =
		"void main() { gl_FragColor = vec4(1.0); }";
	char embedded_nul[] = { 'x', '\0', 'y' };
	char program_label[] = "legacy-addon";
	char time_name[] = "time";
	char weights_name[] = "weights";
	char texture_name[] = "tex";
	te4_renderer_shader_stage_desc vertex_desc;
	te4_renderer_shader_stage_desc fragment_desc;
	te4_renderer_shader_stage_desc invalid_stage_desc;
	te4_renderer_shader_symbol_desc symbols[3];
	te4_renderer_shader_symbol_desc duplicate_symbols[2];
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_desc invalid_program_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_stage_artifact *v2_fragment = NULL;
	te4_renderer_shader_stage_artifact *invalid_stage = NULL;
	te4_renderer_shader_program_artifact *program = NULL;
	te4_renderer_shader_program_artifact *invalid_program = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_instance *clone = NULL;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_shader_draw_payload *zero_payload = NULL;
	te4_renderer_shader_draw_payload *invalid_payload = NULL;
	te4_renderer_shader_value_view value;
	te4_renderer_shader_draw_value_view draw_value;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_override overrides[3];
	const te4_renderer_shader_symbol_info *symbol;
	size_t time_index = SIZE_MAX;
	size_t weights_index = SIZE_MAX;
	size_t texture_index = SIZE_MAX;
	float time_value = 3.5f;
	float weights_first[2] = { 1.0f, 2.0f };
	float weights_reset_second[2] = { 9.0f, 10.0f };
	float weights_changed[2] = { 5.0f, 6.0f };
	float weights_override[2] = { 4.0f, 8.0f };
	float weights_override_last[2] = { 6.0f, 12.0f };
	uint32_t texture_unit = 7;
	uint32_t texture_override = 2;
	uint64_t payload_hash;

	memset(&vertex_desc, 0, sizeof(vertex_desc));
	vertex_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	vertex_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	vertex_desc.source_name = vertex_name;
	vertex_desc.source = vertex_source;
	vertex_desc.source_size = strlen(vertex_source);
	fragment_desc = vertex_desc;
	fragment_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	fragment_desc.source_name = fragment_name;
	fragment_desc.source = fragment_source;
	fragment_desc.source_size = strlen(fragment_source);

	invalid_stage_desc = vertex_desc;
	invalid_stage_desc.source = embedded_nul;
	invalid_stage_desc.source_size = sizeof(embedded_nul);
	check(te4_renderer_shader_stage_artifact_create(&invalid_stage_desc,
		&invalid_stage) == TE4_RENDERER_INVALID_ARGUMENT && !invalid_stage,
		"ShaderStageArtifact rejects embedded NUL source bytes");
	invalid_stage_desc = vertex_desc;
	invalid_stage_desc.stage = 0;
	check(te4_renderer_shader_stage_artifact_create(&invalid_stage_desc,
		&invalid_stage) == TE4_RENDERER_INVALID_ARGUMENT && !invalid_stage,
		"ShaderStageArtifact rejects an unknown stage");
	check(te4_renderer_shader_stage_artifact_create(&vertex_desc, &vertex) ==
		TE4_RENDERER_OK &&
		te4_renderer_shader_stage_artifact_create(&fragment_desc,
			&fragment) == TE4_RENDERER_OK,
		"ShaderStageArtifact snapshots vertex and fragment sources");
	vertex_name[0] = 'X';
	vertex_source[0] = 'X';
	check(strcmp(te4_renderer_shader_stage_artifact_source_name(vertex),
		"addon.vert") == 0 &&
		strcmp(te4_renderer_shader_stage_artifact_source(vertex),
			"void main() { gl_Position = gl_Vertex; }") == 0 &&
		te4_renderer_shader_stage_artifact_source_size(vertex) ==
			strlen("void main() { gl_Position = gl_Vertex; }") &&
		te4_renderer_shader_stage_artifact_ref_count(vertex) == 1,
		"ShaderStageArtifact owns immutable source identity and bytes");
	check(te4_renderer_shader_stage_mask_for(
		TE4_RENDERER_SHADER_STAGE_VERTEX) ==
		TE4_RENDERER_SHADER_STAGE_MASK_VERTEX &&
		te4_renderer_shader_value_component_count(
			TE4_RENDERER_SHADER_VALUE_MAT4) == 16 &&
		te4_renderer_shader_value_type_is_sampler(
			TE4_RENDERER_SHADER_VALUE_SAMPLER_3D),
		"Shader object model exposes backend-neutral stage and value traits");

	memset(symbols, 0, sizeof(symbols));
	symbols[0].name = time_name;
	symbols[0].type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	symbols[0].array_length = 1;
	symbols[0].stages = TE4_RENDERER_SHADER_STAGE_MASK_VERTEX |
		TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[1].name = weights_name;
	symbols[1].type = TE4_RENDERER_SHADER_VALUE_VEC2;
	symbols[1].array_length = 2;
	symbols[1].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[2].name = texture_name;
	symbols[2].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	symbols[2].array_length = 2;
	symbols[2].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = program_label;
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.symbols = symbols;
	program_desc.symbol_count = 3;

	invalid_program_desc = program_desc;
	invalid_program_desc.vertex_stage = NULL;
	check(te4_renderer_shader_program_artifact_create(
		&invalid_program_desc, &invalid_program) ==
		TE4_RENDERER_INVALID_ARGUMENT && !invalid_program,
		"complete ShaderProgramArtifact rejects a missing vertex stage");
	fragment_desc.profile = TE4_RENDERER_SHADER_PROFILE_TOME_SHADER_V2;
	check(te4_renderer_shader_stage_artifact_create(&fragment_desc,
		&v2_fragment) == TE4_RENDERER_OK,
		"mismatched-profile fixture creates its isolated fragment stage");
	invalid_program_desc = program_desc;
	invalid_program_desc.fragment_stage = v2_fragment;
	check(te4_renderer_shader_program_artifact_create(
		&invalid_program_desc, &invalid_program) ==
		TE4_RENDERER_INVALID_ARGUMENT && !invalid_program,
		"ShaderProgramArtifact rejects cross-profile stage linking");
	te4_renderer_shader_stage_artifact_release(v2_fragment);
	v2_fragment = NULL;
	duplicate_symbols[0] = symbols[0];
	duplicate_symbols[1] = symbols[1];
	duplicate_symbols[1].name = symbols[0].name;
	invalid_program_desc = program_desc;
	invalid_program_desc.symbols = duplicate_symbols;
	invalid_program_desc.symbol_count = 2;
	check(te4_renderer_shader_program_artifact_create(
		&invalid_program_desc, &invalid_program) ==
		TE4_RENDERER_INVALID_ARGUMENT && !invalid_program,
		"ShaderProgramArtifact rejects duplicate logical symbol names");
	duplicate_symbols[0] = symbols[0];
	duplicate_symbols[0].stages = 1u << 9;
	invalid_program_desc.symbols = duplicate_symbols;
	invalid_program_desc.symbol_count = 1;
	check(te4_renderer_shader_program_artifact_create(
		&invalid_program_desc, &invalid_program) ==
		TE4_RENDERER_INVALID_ARGUMENT && !invalid_program,
		"ShaderProgramArtifact rejects backend or unknown stage bits");

	check(te4_renderer_shader_program_artifact_create(&program_desc,
		&program) == TE4_RENDERER_OK &&
		te4_renderer_shader_stage_artifact_ref_count(vertex) == 2 &&
		te4_renderer_shader_stage_artifact_ref_count(fragment) == 2,
		"ShaderProgramArtifact strongly retains both immutable stages");
	program_label[0] = 'X';
	time_name[0] = 'X';
	check(strcmp(te4_renderer_shader_program_artifact_debug_label(program),
		"legacy-addon") == 0 &&
		te4_renderer_shader_program_artifact_profile(program) ==
			TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1 &&
		te4_renderer_shader_program_artifact_symbol_count(program) == 3 &&
		te4_renderer_shader_program_artifact_find_symbol(program, "time",
			&time_index) && time_index == 0 &&
		te4_renderer_shader_program_artifact_find_symbol(program, "weights",
			&weights_index) && weights_index == 1 &&
		te4_renderer_shader_program_artifact_find_symbol(program, "tex",
			&texture_index) && texture_index == 2,
		"ShaderProgramArtifact deep-copies label and logical declaration names");
	symbol = te4_renderer_shader_program_artifact_symbol_at(program,
		weights_index);
	check(symbol && symbol->type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		symbol->array_length == 2 &&
		symbol->stages == TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT &&
		!te4_renderer_shader_program_artifact_find_symbol(program,
			"missing", NULL),
		"ShaderProgramArtifact exposes stable typed symbol metadata");

	te4_renderer_shader_stage_artifact_release(vertex);
	te4_renderer_shader_stage_artifact_release(fragment);
	vertex = NULL;
	fragment = NULL;
	check(te4_renderer_shader_stage_artifact_ref_count(
		te4_renderer_shader_program_artifact_vertex_stage(program)) == 1 &&
		te4_renderer_shader_stage_artifact_ref_count(
		te4_renderer_shader_program_artifact_fragment_stage(program)) == 1,
		"program artifact owns stages after producer references are released");
	check(te4_renderer_shader_instance_create(program, &instance) ==
		TE4_RENDERER_OK &&
		te4_renderer_shader_program_artifact_ref_count(program) == 2,
		"ShaderInstance strongly retains its immutable program artifact");
	check(te4_renderer_shader_instance_value(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, &value) ==
		TE4_RENDERER_OK && !value.present &&
		value.type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		value.array_length == 2,
		"new ShaderInstance begins with absent mutable overlays");
	check(te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, time_index, 0, 1,
		&time_value, 1) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, 0, 1,
		weights_first, 2) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, weights_index, 1, 1,
		weights_reset_second, 2) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_texture_unit_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, texture_index, 1, 1,
		&texture_unit, 1) == TE4_RENDERER_OK,
		"ShaderInstance records typed current and reset ranges by symbol index");
	check(te4_renderer_shader_instance_value(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, &value) ==
		TE4_RENDERER_OK && value.present &&
		value.element_present_count == 2 &&
		value.element_present[0] && !value.element_present[1] &&
		value.float_value_count == 4 && value.float_values[0] == 1.0f &&
		value.float_values[1] == 2.0f,
		"current array overlay preserves per-element presence");
	check(te4_renderer_shader_instance_value(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, weights_index, &value) ==
		TE4_RENDERER_OK && value.present &&
		!value.element_present[0] && value.element_present[1] &&
		value.float_values[2] == 9.0f && value.float_values[3] == 10.0f,
		"reset overlay does not implicitly overwrite untouched array elements");
	check(te4_renderer_shader_instance_value(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, texture_index, &value) ==
		TE4_RENDERER_OK && value.present &&
		!value.element_present[0] && value.element_present[1] &&
		value.logical_texture_unit_count == 2 &&
		value.logical_texture_units[1] == 7,
		"sampler overlay stores logical texture units without backend slots");
	check(te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, texture_index, 0, 1,
		weights_first, 2) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_shader_instance_set_texture_unit_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, 0, 1,
		&texture_unit, 1) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, 2, 1,
		weights_first, 2) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, 0, 1,
		weights_first, 1) == TE4_RENDERER_INVALID_ARGUMENT,
		"ShaderInstance rejects type, range and payload-shape mismatches");

	check(te4_renderer_shader_instance_clone(instance, &clone) ==
		TE4_RENDERER_OK &&
		te4_renderer_shader_instance_program(clone) == program &&
		te4_renderer_shader_program_artifact_ref_count(program) == 3,
		"ShaderInstance clone shares only the immutable program artifact");
	check(te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, 0, 1,
		weights_changed, 2) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_clear_layer(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET) == TE4_RENDERER_OK,
		"original instance remains independently mutable after clone");
	check(te4_renderer_shader_instance_value(clone,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, weights_index, &value) ==
		TE4_RENDERER_OK && value.float_values[0] == 1.0f &&
		value.float_values[1] == 2.0f &&
		te4_renderer_shader_instance_value(clone,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET, weights_index, &value) ==
			TE4_RENDERER_OK && value.present &&
		value.element_present[1] && value.float_values[2] == 9.0f,
		"clone deep-copies current values, reset values and presence masks");
	check(te4_renderer_shader_instance_value(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_RESET, weights_index, &value) ==
		TE4_RENDERER_OK && !value.present,
		"clearing original reset layer does not clear clone reset state");

	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = clone;
	check(te4_renderer_shader_draw_payload_create(&payload_desc,
		&zero_payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(zero_payload,
			weights_index, &draw_value) == TE4_RENDERER_OK &&
		draw_value.float_values[2] == 0.0f &&
		draw_value.float_values[3] == 0.0f &&
		te4_renderer_shader_draw_payload_value_at(zero_payload,
			texture_index, &draw_value) == TE4_RENDERER_OK &&
		draw_value.logical_texture_units[0] == 0,
		"absent current values resolve from deterministic zero initialization");
	te4_renderer_shader_draw_payload_release(zero_payload);
	zero_payload = NULL;
	memset(overrides, 0, sizeof(overrides));
	overrides[0].symbol_index = weights_index;
	overrides[0].element_count = 1;
	overrides[0].float_values = weights_override;
	overrides[0].float_value_count = 2;
	overrides[1].symbol_index = weights_index;
	overrides[1].element_count = 1;
	overrides[1].float_values = weights_override_last;
	overrides[1].float_value_count = 2;
	overrides[2].symbol_index = texture_index;
	overrides[2].element_count = 1;
	overrides[2].logical_texture_units = &texture_override;
	overrides[2].logical_texture_unit_count = 1;
	payload_desc.apply_reset_layer = TE4_RENDERER_TRUE;
	payload_desc.overrides = overrides;
	payload_desc.override_count = 3;
	check(te4_renderer_shader_draw_payload_create(&payload_desc, &payload) ==
		TE4_RENDERER_OK && payload &&
		te4_renderer_shader_draw_payload_ref_count(payload) == 1 &&
		te4_renderer_shader_draw_payload_program_identity(payload) ==
			te4_renderer_shader_program_artifact_identity(program) &&
		te4_renderer_shader_draw_payload_value_count(payload) == 3,
		"ShaderDrawPayload snapshots one fully resolved program-shaped value set");
	check(te4_renderer_shader_draw_payload_value_at(payload, weights_index,
		&draw_value) == TE4_RENDERER_OK &&
		draw_value.type == TE4_RENDERER_SHADER_VALUE_VEC2 &&
		draw_value.array_length == 2 && draw_value.float_value_count == 4 &&
		draw_value.float_values[0] == 6.0f &&
		draw_value.float_values[1] == 12.0f &&
		draw_value.float_values[2] == 9.0f &&
		draw_value.float_values[3] == 10.0f,
		"payload precedence is zero then current then reset then ordered draw override");
	check(te4_renderer_shader_draw_payload_value_at(payload, texture_index,
		&draw_value) == TE4_RENDERER_OK &&
		draw_value.logical_texture_unit_count == 2 &&
		draw_value.logical_texture_units[0] == 2 &&
		draw_value.logical_texture_units[1] == 7,
		"payload resolves sampler arrays to logical units without backend slots");
	payload_hash = te4_renderer_shader_draw_payload_hash(payload);
	weights_override[0] = 99.0f;
	weights_override_last[0] = 98.0f;
	texture_override = 3;
	check(payload_hash != 0 &&
		te4_renderer_shader_draw_payload_hash(payload) == payload_hash &&
		te4_renderer_shader_draw_payload_value_at(payload, weights_index,
			&draw_value) == TE4_RENDERER_OK &&
		draw_value.float_values[0] == 6.0f,
		"ShaderDrawPayload owns immutable override bytes and a deterministic hash");
	overrides[0].float_values = NULL;
	overrides[0].float_value_count = 0;
	overrides[0].logical_texture_units = &texture_override;
	overrides[0].logical_texture_unit_count = 1;
	payload_desc.override_count = 1;
	check(te4_renderer_shader_draw_payload_create(&payload_desc,
		&invalid_payload) == TE4_RENDERER_INVALID_ARGUMENT && !invalid_payload,
		"ShaderDrawPayload rejects override families that mismatch the symbol type");

	te4_renderer_shader_program_artifact_release(program);
	check(te4_renderer_shader_program_artifact_ref_count(
		te4_renderer_shader_instance_program(clone)) == 2,
		"instances keep program artifact alive after producer release");
	program = NULL;
	te4_renderer_shader_instance_destroy(instance);
	instance = NULL;
	check(strcmp(te4_renderer_shader_program_artifact_debug_label(
		te4_renderer_shader_instance_program(clone)), "legacy-addon") == 0 &&
		strcmp(te4_renderer_shader_stage_artifact_source_name(
			te4_renderer_shader_program_artifact_fragment_stage(
				te4_renderer_shader_instance_program(clone))),
			"addon.frag") == 0,
		"clone retains the full immutable program and stage graph");
	te4_renderer_shader_instance_destroy(clone);
	clone = NULL;
	check(te4_renderer_shader_draw_payload_value_at(payload, time_index,
		&draw_value) == TE4_RENDERER_OK &&
		draw_value.float_values[0] == 3.5f &&
		te4_renderer_shader_draw_payload_hash(payload) == payload_hash,
		"ShaderDrawPayload survives destruction of its instance and artifact graph");
	te4_renderer_shader_draw_payload_release(payload);
}

static void run_context_shader_program_checks(void)
{
	static const char name[] = "shader-program-mock";
	static const char vertex_source[] =
		"void main() { gl_Position = gl_Vertex; }";
	static const char fragment_source[] =
		"uniform float time; void main() { gl_FragColor = vec4(time); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_symbol_desc symbol;
	te4_renderer_shader_program_desc artifact_desc;
	te4_renderer_shader_program_artifact *artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_pipeline_desc pipeline_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle failed_program = te4_renderer_null_handle();
	te4_renderer_handle replacement = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_handle rejected_pipeline = te4_renderer_null_handle();
	te4_renderer_handle shutdown_pipeline = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 501, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertex_data;
	uint16_t index_data = 0;
	te4_renderer_draw_desc draw;
	te4_renderer_error error;
	float time_value = 0.25f;
	uint64_t payload_hash = 0;

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 1u;
	mock.window_target_height = 1u;
	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "materialize.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = strlen(vertex_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex) ==
		TE4_RENDERER_OK,
		"ShaderProgram materialization fixture creates its vertex artifact");
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "materialize.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = strlen(fragment_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &fragment) ==
		TE4_RENDERER_OK,
		"ShaderProgram materialization fixture creates its fragment artifact");
	memset(&symbol, 0, sizeof(symbol));
	symbol.name = "time";
	symbol.type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	symbol.array_length = 1;
	symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&artifact_desc, 0, sizeof(artifact_desc));
	artifact_desc.debug_label = "materialize-program";
	artifact_desc.vertex_stage = vertex;
	artifact_desc.fragment_stage = fragment;
	artifact_desc.symbols = &symbol;
	artifact_desc.symbol_count = 1;
	check(te4_renderer_shader_program_artifact_create(&artifact_desc,
		&artifact) == TE4_RENDERER_OK,
		"ShaderProgram materialization fixture links its immutable artifact");
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
		&error) == TE4_RENDERER_OK,
		"ShaderProgram materialization fixture creates a RendererContext");
	check(te4_renderer_context_create_shader_program(NULL, artifact,
		"invalid", &program, &error) == TE4_RENDERER_INVALID_ARGUMENT &&
		te4_renderer_handle_is_null(program) &&
		mock.create_shader_program_count == 0,
		"ShaderProgram materialization rejects a missing context before backend work");
	check(te4_renderer_context_create_shader_program(context, artifact,
		"materialized", &program, &error) == TE4_RENDERER_OK &&
		!te4_renderer_handle_is_null(program) &&
		mock.create_shader_program_count == 1 &&
		te4_renderer_handle_equal(mock.last_shader_program, program) &&
		mock.last_shader_program_profile ==
			TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1 &&
		mock.last_shader_program_symbol_count == 1 &&
		mock.last_shader_vertex_source_size == strlen(vertex_source) &&
		mock.last_shader_fragment_source_size == strlen(fragment_source) &&
		mock.last_shader_vertex_first_byte == 'v' &&
		mock.last_shader_fragment_first_byte == 'u',
		"backend synchronously receives the complete borrowed immutable artifact");

	pipeline_desc.shader_program = program;
	pipeline_desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"custom-before-payload", &pipeline, &error) ==
		TE4_RENDERER_OK && !te4_renderer_handle_is_null(pipeline) &&
		mock.create_pipeline_count == 1 &&
		te4_renderer_handle_equal(mock.last_pipeline_key.shader_program,
			program) &&
		mock.last_pipeline_key.builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_NONE,
		"custom Pipeline records a materialized ShaderProgram dependency");
	memset(&vertex_data, 0, sizeof(vertex_data));
	memset(&draw, 0, sizeof(draw));
	draw.pipeline = pipeline;
	draw.vertices = &vertex_data;
	draw.vertex_count = 1;
	draw.indices = &index_data;
	draw.index_count = 1;
	check(te4_renderer_draw_state_2d(1, 1, &draw.state) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_UNSUPPORTED &&
		mock.draw_count == 0 &&
		te4_renderer_context_debug_executed_command_count(context) == 0 &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"custom Pipeline remains non-drawable until immutable parameters exist");
	memset(&payload_desc, 0, sizeof(payload_desc));
	check(te4_renderer_shader_instance_create(artifact, &instance) ==
		TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_float_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&time_value, 1) == TE4_RENDERER_OK,
		"custom draw fixture creates one mutable logical ShaderInstance");
	payload_desc.instance = instance;
	check(te4_renderer_shader_draw_payload_create(&payload_desc, &payload) ==
		TE4_RENDERER_OK,
		"custom draw fixture resolves an immutable ShaderDrawPayload");
	payload_hash = te4_renderer_shader_draw_payload_hash(payload);
	draw.shader_payload = payload;
	frame.sequence = 510;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_draw_indexed(context, &draw, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_ref_count(payload) == 2,
		"custom Pipeline records a draw and command-retains its immutable payload");
	time_value = 0.75f;
	check(te4_renderer_shader_instance_set_float_range(instance,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
		&time_value, 1) == TE4_RENDERER_OK,
		"post-submit ShaderInstance mutation remains legal");
	te4_renderer_shader_instance_destroy(instance);
	instance = NULL;
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.draw_count == 1 &&
		mock.last_draw_shader_hash == payload_hash &&
		mock.last_draw_shader_first_float == 0.25f &&
		mock.last_draw_shader_identity ==
			te4_renderer_shader_program_artifact_identity(artifact),
		"backend consumes the command-owned payload snapshot after producer teardown");
	frame.sequence = 511;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"a following frame retires custom draw command references before dependency checks");
	draw.shader_payload = NULL;

	mock.create_shader_program_status = TE4_RENDERER_UNSUPPORTED;
	failed_program.opaque = UINT64_MAX;
	check(te4_renderer_context_create_shader_program(context, artifact,
		"failed-materialization", &failed_program, &error) ==
		TE4_RENDERER_UNSUPPORTED &&
		te4_renderer_handle_is_null(failed_program) &&
		mock.create_shader_program_count == 2 &&
		mock.destroy_resource_count == 0 &&
		strcmp(error.message, "mock ShaderProgram creation failure") == 0,
		"unsupported materialization cancels the unpublished handle without retirement");
	mock.create_shader_program_status = TE4_RENDERER_OK;
	check(te4_renderer_context_destroy_shader_program(context, program,
		&error) == TE4_RENDERER_OK &&
		mock.destroy_resource_count == 0,
		"Pipeline strong reference keeps ShaderProgram alive after producer release");
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"released-program-must-not-resurrect", &rejected_pipeline, &error) ==
			TE4_RENDERER_INVALID_HANDLE &&
		te4_renderer_handle_is_null(rejected_pipeline) &&
		mock.create_pipeline_count == 1,
		"released ShaderProgram handle cannot create new public work while a Pipeline retains it");
	check(te4_renderer_context_destroy_shader_program(context, program,
		&error) == TE4_RENDERER_INVALID_HANDLE &&
		mock.destroy_resource_count == 0,
		"owner-release gate rejects a second destroy without consuming Pipeline ref");
	check(te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 1 &&
		mock.destroy_resource_kinds[0] == TE4_RENDERER_RESOURCE_PIPELINE,
		"Pipeline retires before releasing its ShaderProgram dependency");
	pipeline = te4_renderer_null_handle();
	frame.sequence = 502;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK && mock.destroy_resource_count == 2 &&
		mock.destroy_resource_kinds[1] ==
			TE4_RENDERER_RESOURCE_SHADER_PROGRAM &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"next completion collection retires ShaderProgram after its Pipeline");
	check(te4_renderer_context_create_shader_program(context, artifact,
		"replacement-materialization", &replacement, &error) ==
		TE4_RENDERER_OK &&
		!te4_renderer_handle_is_null(replacement) &&
		!te4_renderer_handle_equal(replacement, program) &&
		te4_renderer_handle_slot(replacement) ==
			te4_renderer_handle_slot(program) &&
		te4_renderer_handle_generation(replacement) !=
			te4_renderer_handle_generation(program),
		"ShaderProgram slot reuse advances generation after retirement");
	pipeline_desc.shader_program = replacement;
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"shutdown-program-dependency", &shutdown_pipeline, &error) ==
			TE4_RENDERER_OK,
		"shutdown fixture creates a live Pipeline dependency graph");

	te4_renderer_shader_program_artifact_release(artifact);
	te4_renderer_shader_stage_artifact_release(vertex);
	te4_renderer_shader_stage_artifact_release(fragment);
	artifact = NULL;
	vertex = NULL;
	fragment = NULL;
	te4_renderer_context_destroy(context);
	check(mock.destroy_resource_count == 4 &&
		mock.destroy_resource_kinds[2] ==
			TE4_RENDERER_RESOURCE_PIPELINE &&
		mock.destroy_resource_kinds[3] ==
			TE4_RENDERER_RESOURCE_SHADER_PROGRAM &&
		mock.destroy_count == 1,
		"context shutdown retires Pipeline before its live ShaderProgram dependency");
}

static void run_shader_scope_failure_checks(
	const te4_renderer_legacy_shader_program_desc *desc)
{
	static const struct {
		te4_renderer_status backend;
		te4_renderer_shader_allocation_fault fault;
	} outcomes[] = {
		{ TE4_RENDERER_OUT_OF_MEMORY, TE4_SHADER_FAULT_NONE },
		{ TE4_RENDERER_DEVICE_LOST, TE4_SHADER_FAULT_NONE },
		{ TE4_RENDERER_BACKEND_FAILURE, TE4_SHADER_FAULT_NONE },
		{ TE4_RENDERER_OK, TE4_SHADER_FAULT_SCOPE },
		{ TE4_RENDERER_OK, TE4_SHADER_FAULT_PAYLOAD }
	};
	for (size_t i = 0; i < sizeof(outcomes) / sizeof(outcomes[0]); ++i) {
		mock_backend mock = {0};
		te4_renderer_backend_vtable vtable = make_vtable("shader-scope-failure");
		te4_renderer_backend_desc backend = { &vtable, &mock };
		te4_renderer_context *context = NULL;
		te4_renderer_legacy_shader_companion *companion = NULL;
		te4_renderer_legacy_shader_program *program = NULL;
		te4_renderer_legacy_shader_draw_scope *scope = NULL;
		te4_renderer_handle handle = te4_renderer_null_handle();
		te4_renderer_frame_desc frame = { 513, TE4_RENDERER_FALSE };
		te4_renderer_error error;
		te4_renderer_status expected = outcomes[i].backend == TE4_RENDERER_OK ?
			TE4_RENDERER_OUT_OF_MEMORY : outcomes[i].backend;

		check(te4_renderer_context_create_for_backend(NULL, &backend,
				&context, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_create(context, &companion,
				&error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_create(desc, &program) == TE4_RENDERER_OK &&
			te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK,
			"shader scope fault fixture opens a fresh frame");
		mock.create_shader_program_status = outcomes[i].backend;
		te4_renderer_legacy_shader_companion_debug_fail_allocation(companion,
			outcomes[i].fault);
		check(te4_renderer_legacy_shader_companion_begin_draw_scope(companion,
				program, NULL, 0, &scope, &handle, &error) == expected &&
			!scope && te4_renderer_handle_is_null(handle) &&
			!te4_renderer_legacy_shader_companion_has_draw_scope(companion) &&
			te4_renderer_context_is_failed(context) &&
			!te4_renderer_context_is_frame_active(context) &&
			te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_INVALID_STATE &&
			mock.create_shader_program_count == (outcomes[i].fault != TE4_SHADER_FAULT_SCOPE) &&
			mock.create_pipeline_count == 0 && mock.draw_count == 0,
			"fatal shader creation or scope allocation never publishes a scope or fallback draw");
		if (outcomes[i].backend != TE4_RENDERER_OK)
			check(te4_renderer_legacy_shader_program_materialize(companion, program,
					&handle, &error) == expected && te4_renderer_handle_is_null(handle) &&
				mock.create_shader_program_count == 1,
				"materialization retains fatal status without retrying the backend");
		te4_renderer_legacy_shader_program_release(program);
		te4_renderer_legacy_shader_companion_destroy(companion);
		te4_renderer_context_destroy(context);
	}
}

static void run_legacy_shader_companion_checks(void)
{
	static const char name[] = "legacy-shader-companion-mock";
	static const char fragment_source[] =
		"uniform sampler2D tex; uniform float time; uniform vec4 tint; "
		"void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy) * tint * time; }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_context *replacement_context = NULL;
	te4_renderer_legacy_shader_companion *companion = NULL;
	te4_renderer_legacy_shader_companion *replacement_companion = NULL;
	te4_renderer_legacy_shader_program *program = NULL;
	te4_renderer_legacy_shader_program *clone = NULL;
	te4_renderer_legacy_shader_draw_scope *outer_scope = NULL;
	te4_renderer_legacy_shader_draw_scope *nested_scope = NULL;
	te4_renderer_legacy_shader_program_desc desc;
	te4_renderer_shader_symbol_desc symbols[3];
	te4_renderer_shader_draw_override draw_override;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_shader_draw_value_view value;
	const te4_renderer_shader_program_artifact *artifact;
	const te4_renderer_shader_stage_artifact *vertex;
	te4_renderer_handle handle = te4_renderer_null_handle();
	te4_renderer_error error;
	float time_current = 0.25f;
	float time_reset = 0.75f;
	float time_original_mutation = 0.5f;
	float time_draw_override = 0.9f;
	float tint[4] = { 1.0f, 0.5f, 0.25f, 1.0f };
	uint32_t logical_unit = 2;
	size_t time_index = SIZE_MAX;
	size_t texture_index = SIZE_MAX;

	memset(&mock, 0, sizeof(mock));
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
		&error) == TE4_RENDERER_OK,
		"legacy Shader companion fixture creates a RendererContext");
	check(te4_renderer_legacy_shader_companion_create(context, &companion,
		&error) == TE4_RENDERER_OK,
		"legacy Shader companion is owned by one RendererContext");
	memset(symbols, 0, sizeof(symbols));
	symbols[0].name = "tex";
	symbols[0].type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	symbols[0].array_length = 1;
	symbols[0].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[1].name = "time";
	symbols[1].type = TE4_RENDERER_SHADER_VALUE_FLOAT;
	symbols[1].array_length = 1;
	symbols[1].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	symbols[2].name = "tint";
	symbols[2].type = TE4_RENDERER_SHADER_VALUE_VEC4;
	symbols[2].array_length = 1;
	symbols[2].stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&desc, 0, sizeof(desc));
	desc.debug_label = "legacy-fragment-only";
	desc.fragment_source_name = "legacy-fragment-only.frag";
	desc.fragment_source = fragment_source;
	desc.fragment_source_size = strlen(fragment_source);
	desc.symbols = symbols;
	desc.symbol_count = 3;
	check(te4_renderer_legacy_shader_program_create(&desc, &program) ==
		TE4_RENDERER_OK,
		"fragment-only Lua program creates a CPU companion graph");
	artifact = te4_renderer_legacy_shader_program_artifact(program);
	vertex = te4_renderer_shader_program_artifact_vertex_stage(artifact);
	check(artifact && vertex && strstr(
		te4_renderer_shader_stage_artifact_source(vertex),
		"gl_FrontColor = gl_Color") != NULL,
		"fragment-only companion injects the versioned fixed-function vertex stage");
	check(te4_renderer_legacy_shader_program_set_texture_unit_range(program,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
		TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &logical_unit, 1) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(program,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "time",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0, 1, &time_current, 1) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(program,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET, "time",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0, 1, &time_reset, 1) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(program,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tint",
			TE4_RENDERER_SHADER_VALUE_VEC4, 0, 1, tint, 4) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(program,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "optimizedOut",
			TE4_RENDERER_SHADER_VALUE_FLOAT, 0, 1, &time_current, 1) ==
			TE4_RENDERER_OK,
		"logical-name current/reset/sampler setters mirror values and preserve unknown-name no-op");
	check(te4_renderer_legacy_shader_program_clone(program, &clone) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_artifact(clone) == artifact,
		"Lua Shader clone shares immutable artifact and creates a distinct instance");
	check(te4_renderer_legacy_shader_program_set_float_range(program,
		TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "time",
		TE4_RENDERER_SHADER_VALUE_FLOAT, 0, 1, &time_original_mutation, 1) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_clear_layer(program,
			TE4_RENDERER_SHADER_VALUE_LAYER_RESET) == TE4_RENDERER_OK,
		"mutating the parent after clone does not mutate the clone layers");
	check(te4_renderer_legacy_shader_companion_select(companion, clone,
		&handle, &error) == TE4_RENDERER_OK &&
		!te4_renderer_handle_is_null(handle) &&
		mock.create_shader_program_count == 1,
		"persistent selection materializes one opaque per-context ShaderProgram");
	check(te4_renderer_legacy_shader_companion_snapshot_selected(companion,
		handle, TE4_RENDERER_FALSE, NULL, 0, &payload) == TE4_RENDERER_OK,
		"persistent selection produces a command-safe current-layer payload");
	check(te4_renderer_shader_program_artifact_find_symbol(artifact, "time",
		&time_index) &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_current &&
		te4_renderer_shader_program_artifact_find_symbol(artifact, "tex",
			&texture_index) &&
		te4_renderer_shader_draw_payload_value_at(payload, texture_index,
			&value) == TE4_RENDERER_OK &&
		value.logical_texture_units[0] == logical_unit,
		"selected clone snapshot preserves clone current values and logical sampler unit");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_legacy_shader_companion_snapshot_selected(companion,
		handle, TE4_RENDERER_TRUE, NULL, 0, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_reset,
		"draw-local reset precedence remains isolated in the cloned ShaderInstance");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(
		te4_renderer_legacy_shader_companion_begin_current_only_draw_scope(
			companion, clone, &outer_scope, &handle, &error) ==
			TE4_RENDERER_OK && outer_scope &&
		te4_renderer_legacy_shader_companion_snapshot_active(companion,
			handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_current,
		"current-only draw scope preserves Map default Shader values without applying reset");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_legacy_shader_companion_end_draw_scope(companion,
		outer_scope) == TE4_RENDERER_OK,
		"current-only Map default Shader scope restores the previous selection");
	outer_scope = NULL;
	memset(&draw_override, 0, sizeof(draw_override));
	draw_override.symbol_index = time_index;
	draw_override.element_count = 1;
	draw_override.float_values = &time_draw_override;
	draw_override.float_value_count = 1;
	check(te4_renderer_legacy_shader_companion_begin_draw_scope(companion,
		clone, &draw_override, 1, &outer_scope, &handle, &error) ==
		TE4_RENDERER_OK && outer_scope &&
		te4_renderer_legacy_shader_companion_has_draw_scope(companion),
		"draw-local Shader scope snapshots reset plus ordered builtins without changing persistent selection");
	check(te4_renderer_legacy_shader_companion_snapshot_active(companion,
		handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_draw_override,
		"active draw-local payload applies the final ordered override after reset");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_legacy_shader_companion_begin_draw_scope(companion,
		program, NULL, 0, &nested_scope, &handle, &error) ==
		TE4_RENDERER_OK && nested_scope &&
		te4_renderer_legacy_shader_companion_end_draw_scope(companion,
			outer_scope) == TE4_RENDERER_INVALID_STATE,
		"nested draw-local scopes enforce strict LIFO restoration");
	check(te4_renderer_legacy_shader_companion_snapshot_active(companion,
		handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_original_mutation,
		"innermost draw-local scope replaces the outer payload");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_legacy_shader_companion_end_draw_scope(companion,
		nested_scope) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_snapshot_active(companion,
			handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_draw_override,
		"ending the nested scope restores the outer immutable payload");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	check(te4_renderer_legacy_shader_companion_end_draw_scope(companion,
		outer_scope) == TE4_RENDERER_OK &&
		!te4_renderer_legacy_shader_companion_has_draw_scope(companion) &&
		te4_renderer_legacy_shader_companion_snapshot_active(companion,
			handle, &payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_current,
		"ending the outer scope restores persistent current-only selection");
	outer_scope = NULL;
	nested_scope = NULL;
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	te4_renderer_legacy_shader_program_release(clone);
	clone = NULL;
	check(te4_renderer_legacy_shader_companion_snapshot_selected(companion,
		handle, TE4_RENDERER_FALSE, NULL, 0, &payload) == TE4_RENDERER_OK,
		"persistent selection retains its instance after Lua userdata release");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	te4_renderer_legacy_shader_companion_clear_selection(companion);
	check(te4_renderer_legacy_shader_companion_snapshot_selected(companion,
		handle, TE4_RENDERER_FALSE, NULL, 0, &payload) ==
		TE4_RENDERER_UNSUPPORTED && !payload,
		"clearing manual Shader selection restores an explicit no-custom state");
	check(te4_renderer_legacy_shader_companion_begin_draw_scope(companion,
		program, NULL, 0, &outer_scope, &handle, &error) ==
		TE4_RENDERER_OK && outer_scope,
		"context teardown fixture leaves one draw-local scope intentionally active");
	te4_renderer_legacy_shader_companion_destroy(companion);
	companion = NULL;
	outer_scope = NULL;
	check(mock.destroy_resource_count == 1 &&
		mock.destroy_resource_kinds[0] ==
			TE4_RENDERER_RESOURCE_SHADER_PROGRAM,
		"context companion owns materialized program through Lua GC and retires it once");
	te4_renderer_context_destroy(context);
	context = NULL;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
		&replacement_context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(replacement_context,
			&replacement_companion, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(replacement_companion,
			program, &handle, &error) == TE4_RENDERER_OK &&
		mock.create_shader_program_count == 2,
		"surviving Lua program rematerializes its immutable artifact after context recreation");
	check(te4_renderer_legacy_shader_companion_snapshot_selected(
		replacement_companion, handle, TE4_RENDERER_FALSE, NULL, 0,
		&payload) == TE4_RENDERER_OK &&
		te4_renderer_shader_draw_payload_value_at(payload, time_index,
			&value) == TE4_RENDERER_OK &&
		value.float_values[0] == time_original_mutation,
		"context recreation preserves CPU-side logical instance values without retaining the old handle");
	te4_renderer_shader_draw_payload_release(payload);
	payload = NULL;
	te4_renderer_legacy_shader_companion_destroy(replacement_companion);
	replacement_companion = NULL;
	check(mock.destroy_resource_count == 2 &&
		mock.destroy_resource_kinds[1] ==
			TE4_RENDERER_RESOURCE_SHADER_PROGRAM,
		"replacement context retires its independently materialized program once");
	te4_renderer_legacy_shader_program_release(program);
	program = NULL;
	te4_renderer_context_destroy(replacement_context);
	run_shader_scope_failure_checks(&desc);
}

static void run_context_shader_draw_contract_checks(void)
{
	static const char name[] = "shader-draw-contract-mock";
	static const char vertex_source[] =
		"void main() { gl_Position = gl_Vertex; gl_TexCoord[0] = gl_MultiTexCoord0; }";
	static const char fragment_source[] =
		"uniform sampler2D tex; void main() { gl_FragColor = texture2D(tex, gl_TexCoord[0].xy); }";
	static const char other_fragment_source[] =
		"uniform sampler2D tex; void main() { gl_FragColor = vec4(0.5) * texture2D(tex, gl_TexCoord[0].xy); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_stage_artifact *other_fragment = NULL;
	te4_renderer_shader_symbol_desc sampler_symbol;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *artifact = NULL;
	te4_renderer_shader_program_artifact *other_artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_instance *other_instance = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_shader_draw_payload *other_payload = NULL;
	te4_renderer_pipeline_desc pipeline_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_texture_desc texture_desc = make_sampled_texture_desc();
	te4_renderer_texture_desc volume_desc = make_sampled_texture_desc();
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle pipeline = te4_renderer_null_handle();
	te4_renderer_handle texture = te4_renderer_null_handle();
	te4_renderer_handle volume = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 601, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	uint16_t indices[3] = { 0, 1, 2 };
	te4_renderer_draw_desc draw;
	te4_renderer_error error;
	uint32_t logical_unit = 0;

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = texture_desc.width;
	mock.window_target_height = texture_desc.height;
	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "contract.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = strlen(vertex_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex) ==
		TE4_RENDERER_OK, "shader draw contract creates its vertex artifact");
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "contract.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = strlen(fragment_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &fragment) ==
		TE4_RENDERER_OK, "shader draw contract creates its fragment artifact");
	stage_desc.source_name = "contract-other.frag";
	stage_desc.source = other_fragment_source;
	stage_desc.source_size = strlen(other_fragment_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc,
		&other_fragment) == TE4_RENDERER_OK,
		"shader draw contract creates a distinct fragment identity");
	memset(&sampler_symbol, 0, sizeof(sampler_symbol));
	sampler_symbol.name = "tex";
	sampler_symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_2D;
	sampler_symbol.array_length = 1;
	sampler_symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "contract-program";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.symbols = &sampler_symbol;
	program_desc.symbol_count = 1;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
		&artifact) == TE4_RENDERER_OK,
		"shader draw contract creates its primary program artifact");
	program_desc.debug_label = "contract-other-program";
	program_desc.fragment_stage = other_fragment;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
		&other_artifact) == TE4_RENDERER_OK &&
		te4_renderer_shader_program_artifact_identity(artifact) !=
			te4_renderer_shader_program_artifact_identity(other_artifact),
		"shader program identity changes with immutable source bytes");
	check(te4_renderer_shader_instance_create(artifact, &instance) ==
		TE4_RENDERER_OK &&
		te4_renderer_shader_instance_create(other_artifact,
			&other_instance) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_texture_unit_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&logical_unit, 1) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_texture_unit_range(other_instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&logical_unit, 1) == TE4_RENDERER_OK,
		"shader draw contract records backend-neutral sampler unit zero");
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = instance;
	check(te4_renderer_shader_draw_payload_create(&payload_desc, &payload) ==
		TE4_RENDERER_OK, "shader draw contract resolves its primary payload");
	payload_desc.instance = other_instance;
	check(te4_renderer_shader_draw_payload_create(&payload_desc,
		&other_payload) == TE4_RENDERER_OK,
		"shader draw contract resolves a mismatched payload fixture");
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_shader_program(context, artifact,
			"contract-materialized", &program, &error) == TE4_RENDERER_OK,
		"shader draw contract materializes only the primary artifact");
	pipeline_desc.shader_program = program;
	pipeline_desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	check(te4_renderer_context_create_pipeline(context, &pipeline_desc,
		"contract-pipeline", &pipeline, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &texture_desc,
			"contract-texture", &texture, &error) == TE4_RENDERER_OK,
		"shader draw contract creates its custom Pipeline and sampled Texture");
	volume_desc.dimension = TE4_RENDERER_TEXTURE_3D;
	volume_desc.depth = 2;
	check(te4_renderer_context_create_texture(context, &volume_desc,
		"contract-volume", &volume, &error) == TE4_RENDERER_OK,
		"shader draw contract creates a distinct sampled 3D Texture");
	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	draw.pipeline = pipeline;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	check(te4_renderer_draw_state_2d(texture_desc.width,
		texture_desc.height, &draw.state) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"shader draw contract begins one validation frame");
	draw.shader_payload = other_payload;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"custom draw rejects a payload from a different program identity");
	draw.shader_payload = payload;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"custom draw requires the exact distinct sampler binding set");
	draw.texture_binding_count = 1;
	draw.texture_bindings[0].logical_unit = 0;
	draw.texture_bindings[0].view.texture = texture;
	draw.texture_bindings[0].view.uv_scale[0] = 0.5f;
	draw.texture_bindings[0].view.uv_scale[1] = 1.0f;
	draw.texture_bindings[0].sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_UNSUPPORTED,
		"Renderer Core rejects a non-identity custom TextureView that bypasses wrapper lowering");
	draw.texture_bindings[0].view.uv_scale[0] = 1.0f;
	draw.texture_bindings[0].view.texture = volume;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"sampler2D rejects a 3D Texture before a DrawCommand is appended");
	draw.texture_bindings[0].view.texture = texture;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_OK,
		"matching custom payload and exact logical sampler binding record a draw");
	draw.texture_binding_count = 2;
	draw.texture_bindings[1] = draw.texture_bindings[0];
	draw.texture_bindings[1].logical_unit = 1;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"custom draw rejects an extra undeclared logical texture binding");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.draw_count == 1 &&
		mock.last_draw_binding_count == 1 &&
		mock.last_draw_shader_hash ==
			te4_renderer_shader_draw_payload_hash(payload),
		"backend receives exactly the validated custom payload and binding snapshot");
	frame.sequence = 602;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"shader draw contract releases command-owned references deterministically");
	check(te4_renderer_context_destroy_texture(context, texture, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, volume, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, pipeline, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_destroy_shader_program(context, program,
			&error) == TE4_RENDERER_OK,
		"shader draw contract releases Texture, Pipeline, and program owners");
	te4_renderer_context_destroy(context);
	te4_renderer_shader_draw_payload_release(other_payload);
	te4_renderer_shader_draw_payload_release(payload);
	te4_renderer_shader_instance_destroy(other_instance);
	te4_renderer_shader_instance_destroy(instance);
	te4_renderer_shader_program_artifact_release(other_artifact);
	te4_renderer_shader_program_artifact_release(artifact);
	te4_renderer_shader_stage_artifact_release(other_fragment);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
}

static void run_context_shader_3d_resource_contract_checks(void)
{
	static const char name[] = "shader-3d-resource-mock";
	static const char vertex_source[] =
		"void main() { gl_Position = gl_Vertex; gl_TexCoord[0] = gl_MultiTexCoord0; }";
	static const char fragment_source[] =
		"uniform sampler3D volume; void main() { gl_FragColor = texture3D(volume, vec3(gl_TexCoord[0].xy, 0.75)); }";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_shader_stage_desc stage_desc;
	te4_renderer_shader_stage_artifact *vertex = NULL;
	te4_renderer_shader_stage_artifact *fragment = NULL;
	te4_renderer_shader_symbol_desc symbol;
	te4_renderer_shader_program_desc program_desc;
	te4_renderer_shader_program_artifact *artifact = NULL;
	te4_renderer_shader_instance *instance = NULL;
	te4_renderer_shader_draw_payload_desc payload_desc;
	te4_renderer_shader_draw_payload *payload = NULL;
	te4_renderer_pipeline_desc custom_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_pipeline_desc builtin_desc = make_vertex_color_pipeline(
		TE4_RENDERER_FALSE, TE4_RENDERER_FALSE);
	te4_renderer_texture_desc flat_desc = make_sampled_texture_desc();
	te4_renderer_texture_desc volume_desc = make_sampled_texture_desc();
	te4_renderer_texture_upload_desc upload;
	te4_renderer_handle program = te4_renderer_null_handle();
	te4_renderer_handle custom_pipeline = te4_renderer_null_handle();
	te4_renderer_handle builtin_pipeline = te4_renderer_null_handle();
	te4_renderer_handle flat_texture = te4_renderer_null_handle();
	te4_renderer_handle volume_texture = te4_renderer_null_handle();
	te4_renderer_frame_desc frame = { 610, TE4_RENDERER_FALSE };
	te4_renderer_vertex_2d vertices[3];
	uint16_t indices[3] = { 0, 1, 2 };
	te4_renderer_draw_desc draw;
	te4_renderer_error error;
	uint8_t pixels[48];
	uint32_t logical_unit = 0;
	uint32_t slice;
	uint32_t row;
	uint32_t column;

	memset(&mock, 0, sizeof(mock));
	mock.window_target_width = 2u;
	mock.window_target_height = 2u;
	memset(&stage_desc, 0, sizeof(stage_desc));
	stage_desc.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	stage_desc.source_name = "volume-contract.vert";
	stage_desc.source = vertex_source;
	stage_desc.source_size = strlen(vertex_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &vertex) ==
		TE4_RENDERER_OK,
		"3D resource contract creates its vertex artifact");
	stage_desc.stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	stage_desc.source_name = "volume-contract.frag";
	stage_desc.source = fragment_source;
	stage_desc.source_size = strlen(fragment_source);
	check(te4_renderer_shader_stage_artifact_create(&stage_desc, &fragment) ==
		TE4_RENDERER_OK,
		"3D resource contract creates its sampler3D fragment artifact");
	memset(&symbol, 0, sizeof(symbol));
	symbol.name = "volume";
	symbol.type = TE4_RENDERER_SHADER_VALUE_SAMPLER_3D;
	symbol.array_length = 1;
	symbol.stages = TE4_RENDERER_SHADER_STAGE_MASK_FRAGMENT;
	memset(&program_desc, 0, sizeof(program_desc));
	program_desc.debug_label = "volume-contract";
	program_desc.vertex_stage = vertex;
	program_desc.fragment_stage = fragment;
	program_desc.symbols = &symbol;
	program_desc.symbol_count = 1;
	check(te4_renderer_shader_program_artifact_create(&program_desc,
		&artifact) == TE4_RENDERER_OK &&
		te4_renderer_shader_instance_create(artifact, &instance) ==
			TE4_RENDERER_OK &&
		te4_renderer_shader_instance_set_texture_unit_range(instance,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, 0, 0, 1,
			&logical_unit, 1) == TE4_RENDERER_OK,
		"3D resource contract records one backend-neutral sampler unit");
	memset(&payload_desc, 0, sizeof(payload_desc));
	payload_desc.instance = instance;
	check(te4_renderer_shader_draw_payload_create(&payload_desc, &payload) ==
		TE4_RENDERER_OK,
		"3D resource contract resolves an immutable sampler3D payload");
	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
		&error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_shader_program(context, artifact,
			"volume-program", &program, &error) == TE4_RENDERER_OK,
		"3D resource contract materializes its opaque ShaderProgram");
	custom_desc.shader_program = program;
	custom_desc.builtin_program = TE4_RENDERER_BUILTIN_PROGRAM_NONE;
	builtin_desc.builtin_program =
		TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D;
	check(te4_renderer_context_create_pipeline(context, &custom_desc,
			"volume-custom", &custom_pipeline, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_create_pipeline(context, &builtin_desc,
			"volume-builtin-negative", &builtin_pipeline, &error) ==
			TE4_RENDERER_OK,
		"3D resource contract creates custom and builtin-negative Pipelines");
	volume_desc.dimension = TE4_RENDERER_TEXTURE_3D;
	volume_desc.depth = 2;
	check(te4_renderer_context_create_texture(context, &flat_desc,
			"volume-flat-negative", &flat_texture, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_context_create_texture(context, &volume_desc,
			"volume-texture", &volume_texture, &error) == TE4_RENDERER_OK &&
		mock.last_texture_desc.dimension == TE4_RENDERER_TEXTURE_3D &&
		mock.last_texture_desc.depth == 2,
		"3D resource contract creates an opaque volume without backend identity leakage");

	memset(pixels, 0xee, sizeof(pixels));
	for (slice = 0; slice < 2; ++slice) {
		for (row = 0; row < 2; ++row) {
			for (column = 0; column < 2; ++column) {
				uint8_t *pixel = pixels + (size_t)slice * 28u +
					(size_t)row * 12u + (size_t)column * 4u;
				pixel[0] = (uint8_t)(10u + slice * 40u);
				pixel[1] = (uint8_t)(20u + row * 40u);
				pixel[2] = (uint8_t)(30u + column * 40u);
				pixel[3] = 255;
			}
		}
	}
	memset(&upload, 0, sizeof(upload));
	upload.texture = volume_texture;
	upload.region.width = 2;
	upload.region.height = 2;
	upload.region.depth = 2;
	upload.source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	upload.row_pitch = 12;
	upload.slice_pitch = 28;
	upload.pixels = pixels;
	upload.byte_count = sizeof(pixels);
	check(te4_renderer_context_upload_texture(context, &upload, &error) ==
		TE4_RENDERER_OK && mock.upload_texture_count == 0,
		"3D upload is command-snapshotted before the next frame");
	pixels[0] = 0xff;

	memset(vertices, 0, sizeof(vertices));
	memset(&draw, 0, sizeof(draw));
	draw.pipeline = custom_pipeline;
	draw.shader_payload = payload;
	draw.vertices = vertices;
	draw.vertex_count = 3;
	draw.indices = indices;
	draw.index_count = 3;
	draw.texture_binding_count = 1;
	draw.texture_bindings[0].logical_unit = 0;
	draw.texture_bindings[0].view.texture = flat_texture;
	draw.texture_bindings[0].view.uv_scale[0] = 1.0f;
	draw.texture_bindings[0].view.uv_scale[1] = 1.0f;
	draw.texture_bindings[0].sampler.min_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.mag_filter =
		TE4_RENDERER_FILTER_NEAREST;
	draw.texture_bindings[0].sampler.address_u =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_v =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	draw.texture_bindings[0].sampler.address_w =
		TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_draw_state_2d(2, 2, &draw.state) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK,
		"3D resource contract begins its validation frame");
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"sampler3D rejects a 2D Texture before command append");
	draw.texture_bindings[0].view.texture = volume_texture;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_OK,
		"sampler3D accepts the exact opaque 3D binding");
	draw.pipeline = builtin_pipeline;
	draw.shader_payload = NULL;
	check(te4_renderer_context_draw_indexed(context, &draw, &error) ==
		TE4_RENDERER_INVALID_ARGUMENT,
		"builtin textured 2D Pipeline rejects a 3D Texture before command append");
	check(te4_renderer_context_end_frame(context, &error) ==
		TE4_RENDERER_OK && mock.upload_texture_count == 1 &&
		mock.draw_count == 1 && mock.command_order_count == 4 &&
		memcmp(mock.command_order, "UBDE", 4) == 0 &&
		mock.upload_byte_counts[0] == 48 &&
		mock.upload_row_pitches[0] == 12 &&
		mock.upload_slice_pitches[0] == 28 &&
		mock.upload_depths[0] == 2 && mock.upload_z_offsets[0] == 0 &&
		mock.upload_snapshots[0][0] == 10 &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			volume_texture),
		"backend receives one immutable padded volume upload before one validated draw");
	frame.sequence = 611;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
		TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"3D resource command references retire on the next frame");
	check(te4_renderer_context_destroy_texture(context, flat_texture,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_texture(context, volume_texture,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, builtin_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_pipeline(context, custom_pipeline,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_context_destroy_shader_program(context, program,
			&error) == TE4_RENDERER_OK,
		"3D resource contract releases both dimensions and Shader dependencies");
	te4_renderer_context_destroy(context);
	te4_renderer_shader_draw_payload_release(payload);
	te4_renderer_shader_instance_destroy(instance);
	te4_renderer_shader_program_artifact_release(artifact);
	te4_renderer_shader_stage_artifact_release(fragment);
	te4_renderer_shader_stage_artifact_release(vertex);
}

static void run_legacy_surface_mirror_hash_checks(void)
{
	static const char name[] = "legacy-surface-mirror-hash-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_sampler_key sampler;
	te4_renderer_legacy_surface_view view;
	te4_renderer_error error;
	uint8_t pixels[4] = { 255, 255, 255, 255 };
	int owners[128];
	uint64_t handles[128];
	size_t i;
	int ok = 1;

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&sampler, 0, sizeof(sampler));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 64u;
	mock.window_target_height = 64u;
	source.width = 1;
	source.height = 1;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK,
		"surface mirror hash churn fixture created");
	for (i = 0u; i < 128u && ok; ++i) {
		if (te4_renderer_legacy_surface_mirror_create_texture(mirror,
				&owners[i], 1, 1, &source, &sampler, &error) != TE4_RENDERER_OK ||
			!te4_renderer_legacy_surface_mirror_lookup(mirror, &owners[i], &view))
			ok = 0;
		else
			handles[i] = (uint64_t)view.view.texture.opaque;
	}
	check(ok && te4_renderer_legacy_surface_mirror_count(mirror) == 128u,
		"surface mirror stores and looks up 128 textures across resizes");
	for (i = 0u; i < 128u && ok; i += 2u) {
		if (te4_renderer_legacy_surface_mirror_remove(mirror, &owners[i],
				&error) != TE4_RENDERER_OK)
			ok = 0;
	}
	for (i = 0u; i < 128u && ok; ++i) {
		te4_renderer_bool found = te4_renderer_legacy_surface_mirror_lookup(
			mirror, &owners[i], &view);
		if ((i & 1u) == 0u) {
			if (found) ok = 0;
		} else if (!found || (uint64_t)view.view.texture.opaque != handles[i]) {
			ok = 0;
		}
	}
	check(ok && te4_renderer_legacy_surface_mirror_count(mirror) == 64u,
		"surface mirror swap-remove + backward-shift delete keeps 64 odd entries exact");
	for (i = 0u; i < 128u && ok; i += 2u) {
		if (te4_renderer_legacy_surface_mirror_create_texture(mirror,
				&owners[i], 1, 1, &source, &sampler, &error) != TE4_RENDERER_OK)
			ok = 0;
	}
	check(ok && te4_renderer_legacy_surface_mirror_count(mirror) == 128u,
		"surface mirror reinserts all 64 deleted entries cleanly");
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_context_destroy(context);
}

static void run_command_stream_arena_and_state_gen_checks(void)
{
	te4_renderer_command_stream *stream = NULL;
	te4_renderer_vertex_2d verts[4];
	uint16_t indices[6] = { 0, 1, 2, 0, 2, 3 };
	te4_renderer_draw_desc draw;
	const te4_renderer_vertex_2d *first_verts = NULL;
	const uint16_t *first_indices = NULL;
	const te4_renderer_command *cmd0;
	const te4_renderer_command *cmd_last;
	size_t i;
	static const char name[] = "state-gen-mock";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *adapter = NULL;
	te4_renderer_legacy_state_snapshot snap;
	te4_renderer_legacy_shader_mode mode;
	te4_renderer_handle prog;
	te4_renderer_texture_binding tbind;
	te4_renderer_error error;
	uint64_t g0, g1, g2;

	memset(verts, 0, sizeof(verts));
	verts[0].position[0] = 1.25f;
	verts[3].uv[1] = 0.75f;
	memset(&draw, 0, sizeof(draw));
	draw.vertices = verts;
	draw.vertex_count = 4u;
	draw.indices = indices;
	draw.index_count = 6u;
	check(te4_renderer_draw_state_2d_logical(64u, 64u, 64.0f, 64.0f, NULL,
		&draw.state) == TE4_RENDERER_OK,
		"arena test draw state initialized");
	check(te4_renderer_command_stream_create(&stream) == TE4_RENDERER_OK,
		"arena test command stream created");
	/* Append enough draws to span multiple 64 KiB geometry chunks. */
	for (i = 0u; i < 600u; ++i) {
		verts[0].position[1] = (float)i;
		if (te4_renderer_command_stream_append_draw_indexed(stream, &draw) !=
			TE4_RENDERER_OK)
			break;
		if (i == 0u) {
			cmd0 = te4_renderer_command_stream_at(stream, 0u);
			first_verts = cmd0->payload.draw.vertices;
			first_indices = cmd0->payload.draw.indices;
		}
	}
	check(i == 600u && te4_renderer_command_stream_count(stream) == 600u,
		"command stream arena appends 600 draws across chunks");
	cmd0 = te4_renderer_command_stream_at(stream, 0u);
	cmd_last = te4_renderer_command_stream_at(stream, 599u);
	if (cmd0 && cmd_last && cmd0->payload.draw.vertices &&
		cmd0->payload.draw.indices && cmd_last->payload.draw.vertices) {
		check(cmd0->payload.draw.vertices == first_verts &&
			cmd0->payload.draw.indices == first_indices &&
			cmd0->payload.draw.vertices[0].position[1] == 0.0f &&
			cmd_last->payload.draw.vertices[0].position[1] == 599.0f,
			"command stream arena keeps pointers and data stable after growth");
	} else {
		check(0, "command stream arena commands 0 and 599 are non-null");
	}
	/* Failed append (non-null target with no resource table) rolls back cleanly. */
	draw.target.opaque = 42u;
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
		TE4_RENDERER_INVALID_STATE &&
		te4_renderer_command_stream_count(stream) == 600u,
		"command stream arena rolls back failed draw append");
	te4_renderer_command_stream_reset(stream, 0u);
	/* Failed first append on reset stream leaves head chunk reusable. */
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
		TE4_RENDERER_INVALID_STATE,
		"command stream arena rejects invalid append after reset");
	draw.target = te4_renderer_null_handle();
	verts[0].position[1] = 777.0f;
	check(te4_renderer_command_stream_append_draw_indexed(stream, &draw) ==
		TE4_RENDERER_OK,
		"command stream arena accepts valid append after failed reset append");
	cmd0 = te4_renderer_command_stream_at(stream, 0u);
	check(cmd0 && cmd0->payload.draw.vertices == first_verts &&
		cmd0->payload.draw.vertices[0].position[1] == 777.0f,
		"command stream arena reuses head chunk after reset");
	/* Cross-chunk failed append rollback: fill head 64 KiB chunk (409 * 160 B =
	 * 65440 B), trigger a failed append whose vertices spill into chunk 2, then
	 * confirm the subsequent valid append reuses the exact start of chunk 2. */
	{
		te4_renderer_command_stream *cstream = NULL;
		const te4_renderer_vertex_2d *chunk2_ptr = NULL;
		size_t k;
		check(te4_renderer_command_stream_create(&cstream) == TE4_RENDERER_OK,
			"cross-chunk rollback stream created");
		if (cstream) {
			draw.target = te4_renderer_null_handle();
			for (k = 0u; k < 409u; ++k) {
				if (te4_renderer_command_stream_append_draw_indexed(cstream,
						&draw) != TE4_RENDERER_OK)
					break;
			}
			check(k == 409u, "filled 409 draws into 64 KiB head chunk");
			/* Record where the 410th draw (chunk 2) starts. */
			check(te4_renderer_command_stream_append_draw_indexed(cstream,
					&draw) == TE4_RENDERER_OK,
				"410th draw allocates chunk 2");
			cmd_last = te4_renderer_command_stream_at(cstream, 409u);
			chunk2_ptr = cmd_last ? cmd_last->payload.draw.vertices : NULL;
			te4_renderer_command_stream_reset(cstream, 0u);
			for (k = 0u; k < 409u; ++k) {
				if (te4_renderer_command_stream_append_draw_indexed(cstream,
						&draw) != TE4_RENDERER_OK)
					break;
			}
			/* Fail at 410th draw (spills into chunk 2 then fails retain). */
			draw.target.opaque = 77u;
			check(te4_renderer_command_stream_append_draw_indexed(cstream,
					&draw) == TE4_RENDERER_INVALID_STATE &&
				te4_renderer_command_stream_count(cstream) == 409u,
				"cross-chunk failed append rolls back count");
			draw.target = te4_renderer_null_handle();
			verts[0].position[1] = 888.0f;
			check(te4_renderer_command_stream_append_draw_indexed(cstream,
					&draw) == TE4_RENDERER_OK,
				"valid draw after cross-chunk rollback succeeds");
			cmd_last = te4_renderer_command_stream_at(cstream, 409u);
			check(cmd_last && chunk2_ptr &&
				cmd_last->payload.draw.vertices == chunk2_ptr &&
				cmd_last->payload.draw.vertices[0].position[1] == 888.0f,
				"cross-chunk rollback reuses exact start of chunk 2");
			te4_renderer_command_stream_destroy(cstream, 0u);
		}
	}
	/* Oversized (> 8 MiB) chunk is released on reset and stream stays reusable. */
	{
		const uint32_t big_count = 4u * 1024u * 1024u + 6u;
		uint16_t *big_idx = (uint16_t *)calloc(big_count, sizeof(uint16_t));
		te4_renderer_command_stream *bstream = NULL;
		check(big_idx != NULL &&
			te4_renderer_command_stream_create(&bstream) == TE4_RENDERER_OK,
			"oversized arena chunk fixture created");
		if (big_idx && bstream) {
			te4_renderer_draw_desc bdraw = draw;
			const te4_renderer_vertex_2d *bhead = NULL;
			bdraw.target = te4_renderer_null_handle();
			bdraw.indices = big_idx;
			bdraw.index_count = big_count;
			check(te4_renderer_command_stream_append_draw_indexed(bstream,
					&bdraw) == TE4_RENDERER_OK,
				"oversized > 8 MiB draw appends cleanly");
			cmd0 = te4_renderer_command_stream_at(bstream, 0u);
			bhead = cmd0 ? cmd0->payload.draw.vertices : NULL;
			te4_renderer_command_stream_reset(bstream, 0u);
			draw.target = te4_renderer_null_handle();
			verts[0].position[1] = 999.0f;
			check(te4_renderer_command_stream_append_draw_indexed(bstream,
					&draw) == TE4_RENDERER_OK,
				"small draw succeeds after resetting oversized > 8 MiB chunk");
			cmd0 = te4_renderer_command_stream_at(bstream, 0u);
			check(cmd0 && bhead &&
				cmd0->payload.draw.vertices == bhead &&
				cmd0->payload.draw.vertices[0].position[1] == 999.0f,
				"head chunk remains valid after oversized tail chunk is freed");
		}
		te4_renderer_command_stream_destroy(bstream, 0u);
		free(big_idx);
	}
	te4_renderer_command_stream_destroy(stream, 0u);

	/* Legacy state adapter draw_state_generation and get_shader. */
	memset(&mock, 0, sizeof(mock));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 64u;
	mock.window_target_height = 64u;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &adapter,
			&error) == TE4_RENDERER_OK,
		"state generation test fixture created");
	g0 = te4_renderer_legacy_state_draw_generation(adapter);
	check(g0 != 0u && te4_renderer_legacy_state_draw_generation(NULL) == 0u,
		"draw_state_generation is non-zero after create and 0 for NULL");
	memset(&tbind, 0, sizeof(tbind));
	tbind.view.texture.opaque = 99u;
	tbind.view.uv_scale[0] = 1.0f;
	tbind.view.uv_scale[1] = 1.0f;
	tbind.sampler.min_filter = TE4_RENDERER_FILTER_NEAREST;
	tbind.sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	tbind.sampler.address_u = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	tbind.sampler.address_v = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	tbind.sampler.address_w = TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE;
	check(te4_renderer_legacy_state_bind_texture(adapter, &tbind) ==
		TE4_RENDERER_OK &&
		te4_renderer_legacy_state_mark_texture_unit_legacy_only(adapter, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_clear_texture_unit(adapter, 1u) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_clear_texture(adapter, tbind.view.texture) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_state_draw_generation(adapter) == g0,
		"texture-unit mutators do not bump draw_state_generation");
	check(te4_renderer_legacy_state_translate(adapter, 1.0f, 2.0f, 0.0f) ==
		TE4_RENDERER_OK,
		"translate succeeds");
	g1 = te4_renderer_legacy_state_draw_generation(adapter);
	check(g1 != 0u && g1 != g0, "translate bumps draw_state_generation");
	{
		uint64_t gp = g1;
		uint64_t gn;
		check(te4_renderer_legacy_state_scale(adapter, 2.0f, 2.0f, 1.0f) ==
			TE4_RENDERER_OK, "scale succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "scale bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_rotate(adapter, 45.0f, 0.0f, 0.0f,
			1.0f) == TE4_RENDERER_OK, "rotate succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "rotate bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_push_matrix(adapter) ==
			TE4_RENDERER_OK, "push_matrix succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "push_matrix bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_load_identity(adapter) ==
			TE4_RENDERER_OK, "load_identity succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "load_identity bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_pop_matrix(adapter) ==
			TE4_RENDERER_OK, "pop_matrix succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "pop_matrix bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_color(adapter, 0.5f, 0.25f, 0.75f,
			1.0f) == TE4_RENDERER_OK, "set_color succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_color bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_depth_test(adapter,
			TE4_RENDERER_TRUE) == TE4_RENDERER_OK, "set_depth_test succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_depth_test bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_blend_mode(adapter,
			TE4_RENDERER_BLEND_ADDITIVE) == TE4_RENDERER_OK,
			"set_blend_mode succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_blend_mode bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_target(adapter,
			te4_renderer_null_handle(), 64u, 64u, 64.0f, 64.0f) ==
			TE4_RENDERER_OK, "set_target succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_target bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_viewport(adapter, 0u, 0u, 32u,
			32u) == TE4_RENDERER_OK, "set_viewport succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_viewport bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_set_scissor(adapter, TE4_RENDERER_TRUE,
			0.0f, 0.0f, 16.0f, 16.0f) == TE4_RENDERER_OK, "set_scissor succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "set_scissor bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_mark_shader_legacy_only(adapter) ==
			TE4_RENDERER_OK, "mark_shader_legacy_only succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp,
			"mark_shader_legacy_only bumps draw_state_generation");
		gp = gn;
		check(te4_renderer_legacy_state_mark_target_legacy_only(adapter, 64u,
			64u, 64.0f, 64.0f) == TE4_RENDERER_OK,
			"mark_target_legacy_only succeeds");
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp,
			"mark_target_legacy_only bumps draw_state_generation");
		gp = gn;
		te4_renderer_legacy_state_adapter_reset(adapter);
		gn = te4_renderer_legacy_state_draw_generation(adapter);
		check(gn != 0u && gn != gp, "reset bumps draw_state_generation");
		g1 = gn;
	}
	prog.opaque = 123u;
	check(te4_renderer_legacy_state_set_shader_program(adapter, prog) ==
		TE4_RENDERER_OK,
		"set_shader_program succeeds");
	g2 = te4_renderer_legacy_state_draw_generation(adapter);
	check(g2 != g1 &&
		te4_renderer_legacy_state_get_shader(adapter, &mode, &prog) &&
		te4_renderer_legacy_state_snapshot_current(adapter, &snap) ==
			TE4_RENDERER_OK &&
		mode == snap.shader.mode &&
		te4_renderer_handle_equal(prog, snap.shader.program),
		"get_shader matches snapshot_current and bumps draw_state_generation");
	te4_renderer_legacy_state_adapter_destroy(adapter);
	te4_renderer_context_destroy(context);
}

static void run_legacy_zero_alloc_scratch_reuse_checks(void)
{
	static const char name[] = "legacy-zero-alloc-scratch-mock";
	enum { BIG_QUADS = 80, BIG_VERTS = BIG_QUADS * 4 };
	float positions[BIG_VERTS * 2];
	float colors[BIG_VERTS * 4];
	float uvs[BIG_VERTS * 2];
	int16_t int_uvs[BIG_VERTS * 2];
	uint8_t pixels[4] = { 255u, 255u, 255u, 255u };
	int owner = 0;
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_legacy_surface_pixels source;
	te4_renderer_legacy_surface_view surface;
	te4_renderer_texture_binding binding;
	te4_renderer_sampler_key sampler;
	te4_renderer_legacy_resolved_texture_quad_batch_desc quad_batch;
	te4_renderer_legacy_particle_batch_desc particle_batch;
	te4_renderer_legacy_texture_draw_scratch_stats stats;
	te4_renderer_frame_desc frame = { 901, TE4_RENDERER_FALSE };
	te4_renderer_error error;
	uint32_t i;

	for (i = 0; i < BIG_VERTS; ++i) {
		positions[i * 2u] = (float)(i % 16u);
		positions[i * 2u + 1u] = (float)(i / 16u);
		colors[i * 4u + 0u] = 1.0f;
		colors[i * 4u + 1u] = 0.5f;
		colors[i * 4u + 2u] = 0.25f;
		colors[i * 4u + 3u] = 1.0f;
		uvs[i * 2u] = (float)(i & 1u);
		uvs[i * 2u + 1u] = (float)((i >> 1u) & 1u);
		int_uvs[i * 2u] = (int16_t)(i & 1u);
		int_uvs[i * 2u + 1u] = (int16_t)((i >> 1u) & 1u);
	}

	memset(&mock, 0, sizeof(mock));
	memset(&source, 0, sizeof(source));
	memset(&surface, 0, sizeof(surface));
	memset(&binding, 0, sizeof(binding));
	memset(&sampler, 0, sizeof(sampler));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1u;
	mock.window_target_width = 320u;
	mock.window_target_height = 240u;
	source.width = 1u;
	source.height = 1u;
	source.format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	source.row_pitch = sizeof(pixels);
	source.pixels = pixels;
	source.byte_count = sizeof(pixels);
	sampler.min_filter = TE4_RENDERER_FILTER_LINEAR;
	sampler.mag_filter = TE4_RENDERER_FILTER_NEAREST;
	sampler.address_u = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_v = TE4_RENDERER_ADDRESS_REPEAT;
	sampler.address_w = TE4_RENDERER_ADDRESS_REPEAT;
	check(te4_renderer_context_create_for_backend(NULL, &backend,
			&context, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror,
			state, NULL, NULL, &bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create_texture(mirror, &owner,
			1u, 1u, &source, &sampler, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_lookup(mirror, &owner, &surface) &&
		te4_renderer_legacy_surface_mirror_lookup_allocation_binding(mirror,
			&owner, 0u, TE4_RENDERER_TEXTURE_2D, &binding),
		"zero-alloc scratch test creates context, state, mirror, bridge, and fixture texture");

	check(te4_renderer_context_begin_frame(context, &frame, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_target(state,
			te4_renderer_null_handle(), 320u, 240u, 320.0f, 240.0f) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_blend_mode(state, TE4_RENDERER_BLEND_NORMAL) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_bind_texture(state, &binding) == TE4_RENDERER_OK,
		"zero-alloc scratch test begins frame and binds texture");

	/* 1. Zero-translation quad batch: allocates index template once, ZERO position scratch alloc */
	memset(&quad_batch, 0, sizeof(quad_batch));
	quad_batch.binding = binding;
	quad_batch.positions = positions;
	quad_batch.colors = colors;
	quad_batch.uvs = uvs;
	quad_batch.vertex_count = 16u; /* 4 quads */
	quad_batch.translation_x = 0.0f;
	quad_batch.translation_y = 0.0f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &quad_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"zero-translation quad batch #1 submits");
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &quad_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"zero-translation quad batch #2 submits");
	check(te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(bridge, &stats) &&
		stats.quad_positions_alloc_count == 0u &&
		stats.quad_indices_alloc_count == 1u &&
		stats.quad_indices_quad_capacity >= 4u,
		"zero-translation quad batches skip position scratch allocation and reuse index template");

	/* 2. Translated quad batches: reuse position scratch & index template across calls, grow on larger batch */
	quad_batch.translation_x = 12.0f;
	quad_batch.translation_y = 34.0f;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &quad_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"translated quad batch #1 submits");
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &quad_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"translated quad batch #2 submits");
	check(te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(bridge, &stats) &&
		stats.quad_positions_alloc_count == 1u &&
		stats.quad_indices_alloc_count == 1u &&
		fabsf(mock.last_draw_first_x - 12.0f) < 0.0001f &&
		fabsf(mock.last_draw_first_y - 34.0f) < 0.0001f,
		"repeated translated quad batches reuse scratch with zero extra allocations");

	quad_batch.vertex_count = BIG_VERTS; /* 80 quads > initial 64-quad template & 256-vert scratch */
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_texture_quad_batch(
			bridge, &quad_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"grown translated quad batch submits");
	check(te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(bridge, &stats) &&
		stats.quad_positions_alloc_count == 2u &&
		stats.quad_indices_alloc_count == 2u &&
		stats.quad_positions_vertex_capacity >= BIG_VERTS &&
		stats.quad_indices_quad_capacity >= BIG_QUADS,
		"larger translated quad batch grows position scratch and index template cleanly");

	/* 3. Particle batches: reuse particle scratch across repeated batches, grow cleanly on larger batch */
	memset(&particle_batch, 0, sizeof(particle_batch));
	particle_batch.positions = positions;
	particle_batch.colors = colors;
	particle_batch.integer_uvs = int_uvs;
	particle_batch.vertex_count = 16u; /* 4 quads -> 24 expanded vertices */
	particle_batch.legacy_chunk_vertex_count = 8u;
	particle_batch.translation[0] = 5.0f;
	particle_batch.translation[1] = 7.0f;
	particle_batch.uniform_scale = 1.0f;
	particle_batch.rotation_degrees = 0.0f;
	particle_batch.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	particle_batch.available_texture_binding_count = 1u;
	particle_batch.available_texture_bindings[0] = binding;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"particle batch #1 submits");
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"particle batch #2 submits");
	check(te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(bridge, &stats) &&
		stats.particle_alloc_count == 1u &&
		stats.particle_vertex_capacity >= 24u,
		"repeated particle batches reuse persistent scratch with zero extra allocations");

	particle_batch.vertex_count = BIG_VERTS; /* 80 quads -> 480 expanded vertices > 256 initial */
	particle_batch.legacy_chunk_vertex_count = 64u;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"grown particle batch submits");
	check(te4_renderer_legacy_texture_draw_bridge_get_scratch_stats(bridge, &stats) &&
		stats.particle_alloc_count == 2u &&
		stats.particle_vertex_capacity >= BIG_QUADS * 6u,
		"larger particle batch grows persistent scratch cleanly");

	check(te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"zero-alloc scratch test ends frame cleanly");

	/* Reuse the same particle pipeline. A failure during synchronous
	 * command execution must still make the context terminal. */
	++frame.sequence;
	mock.end_pass_status = TE4_RENDERER_BACKEND_FAILURE;
	check(te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &particle_batch, &error) == TE4_RENDERER_LEGACY_DRAW_FAILED &&
		strcmp(error.message, "mock end-pass failure") == 0 &&
		!te4_renderer_context_is_frame_active(context),
		"particle flush failure remains fatal after draw submission");
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

/* Render the source consumed by both the post-effect and toScreen below.
 * Only the backend is mocked. Exercise real shader ownership, pipeline keys,
 * particle expansion and the scope resolver's normal authority decision. */
static void run_particle_pipeline_rejection_checks(mock_backend *mock,
	te4_renderer_context *context, te4_renderer_legacy_state_adapter *state,
	te4_renderer_legacy_texture_draw_bridge *bridge,
	te4_renderer_legacy_shader_companion *shaders,
	const te4_renderer_legacy_shader_program_desc *program_desc,
	te4_renderer_legacy_fbo_companion *fbos, const void *owner,
	te4_renderer_handle target, te4_renderer_texture_binding binding,
	te4_renderer_status fatal)
{
	static const float positions[] = { 0,0, 0,1, 1,1, 1,0 };
	static const float colors[] = { 1,1,1,1, 1,1,1,1, 1,1,1,1, 1,1,1,1 };
	static const int16_t uvs[] = { 0,0, 0,1, 1,1, 1,0 };
	te4_renderer_legacy_fbo_scope_resolver *resolver = NULL;
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_legacy_fbo_scope_result result;
	te4_renderer_legacy_particle_batch_desc batch = {0};
	te4_renderer_color clear = { 0, 0, 0, 1 };
	te4_renderer_error error;
	te4_renderer_handle previous = te4_renderer_null_handle();
	int draws = mock->draw_count;

	te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
		bridge, TE4_RENDERER_TRUE);
	batch.positions = positions;
	batch.colors = colors;
	batch.integer_uvs = uvs;
	batch.vertex_count = batch.legacy_chunk_vertex_count = 4;
	batch.uniform_scale = 1;
	batch.blend_mode = TE4_RENDERER_BLEND_NORMAL;
	binding.view.uv_scale[1] = 1;
	binding.view.uv_bias[1] = 0;
	batch.available_texture_binding_count = 1;
	batch.available_texture_bindings[0] = binding;
	batch.available_texture_bindings[1] = binding;
	batch.available_texture_bindings[1].logical_unit = 1;

	check(te4_renderer_legacy_fbo_scope_resolver_create(context, fbos,
			&resolver, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_scope_begin(resolver, owner, &clear,
			&disposition, &error) == TE4_RENDERER_OK &&
		disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE &&
		te4_renderer_legacy_state_set_target(state, target, 4, 4, 4, 4) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock->draw_count == draws + 1,
		"map candidate receives content before optional particle rejection");

	if (fatal == TE4_RENDERER_OK) {
		te4_renderer_legacy_shader_program *lava = NULL;
		te4_renderer_handle handle = te4_renderer_null_handle();
		te4_renderer_legacy_triangle_batch_desc tile = {0};
		te4_renderer_legacy_particle_batch_desc distortion = batch;
		uint32_t unit = 0;
		uint64_t generation;
		int creates = mock->create_pipeline_count;

		tile.positions = positions;
		tile.colors = colors;
		tile.uvs = positions;
		tile.vertex_count = 3;
		tile.blend_mode = batch.blend_mode;
		tile.available_texture_binding_count = 1;
		tile.available_texture_bindings[0] = binding;
		draws = mock->draw_count;
		check(te4_renderer_legacy_shader_program_create(program_desc, &lava) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_set_texture_unit_range(lava,
				TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
				TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_select(shaders, lava,
				&handle, &error) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_set_shader_program(state, handle) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
				0, 0, 2, 3) == TE4_RENDERER_OK, "lava shader selects the tile texture");
		mock->custom_pipeline_status = TE4_RENDERER_PIPELINE_REJECTED;
		for (int i = 1; i <= 2; ++i)
			check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
					bridge, &tile, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
				mock->create_pipeline_count == creates + 1 &&
				mock->draw_count == draws + i && !mock->last_draw_shader_identity &&
				mock->last_draw_state.scissor.width == 2 &&
				mock->last_draw_state.scissor.height == 3 &&
				mock->last_draw_uv[2][0] == 1 && mock->last_draw_positions[1][1] == 1 &&
				te4_renderer_handle_equal(mock->last_draw_binding.view.texture,
					binding.view.texture), "rejected lava pipeline caches and retains static terrain");
		tile.require_custom_shader = TE4_RENDERER_TRUE;
		check(te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &tile, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			mock->draw_count == draws + 2,
			"same rejected pipeline skips an overlay mask without drawing a sprite");
		tile.require_custom_shader = TE4_RENDERER_FALSE;
		te4_renderer_legacy_custom_white_quad_batch_desc white = {
			positions, colors, positions, 4, 0, 0
		};
		te4_renderer_legacy_vertex_color_fan_desc fan = {positions, colors, positions, 4};
		draws = mock->draw_count;
		check(te4_renderer_legacy_state_mark_texture_unit_legacy_only(state, 0) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_custom_white_quad_batch(
				bridge, &white, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			te4_renderer_legacy_texture_draw_bridge_submit_vertex_color_fan(
				bridge, &fan, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock->draw_count == draws && te4_renderer_legacy_fbo_scope_accepts_resolved_draw(resolver),
			"rejected custom quad and fan never substitute solid white inside a candidate");
		mock->custom_pipeline_status = TE4_RENDERER_OK;
		draws = mock->draw_count;
		check(te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_TRUE,
				5, 5, 1, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &tile, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			mock->draw_count == draws &&
			te4_renderer_legacy_state_set_scissor(state, TE4_RENDERER_FALSE,
				0, 0, 0, 0) == TE4_RENDERER_OK,
			"empty scissor clips terrain and particles without draws");

		unit = 1;
		check(te4_renderer_legacy_shader_program_set_texture_unit_range(lava,
				TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
				TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_bind_texture(state, &binding) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_bind_texture(state,
				&batch.available_texture_bindings[1]) == TE4_RENDERER_OK,
			"distortion requests an auxiliary sampler with both ambient units bound");
		generation = te4_renderer_legacy_state_draw_generation(state);
		for (int non_gl = 0; non_gl <= 1; ++non_gl) {
			/* One quad beyond the expanded uint16 triangle index limit. */
			enum { count = ((UINT16_MAX + 1u) / 6u + 1u) * 4u };
			static float large_positions[count * 2], large_colors[count * 4];
			static int16_t large_uvs[count * 2];
			float bad_positions[8] = { NAN };
			float bad_colors[16] = { INFINITY };
			te4_renderer_legacy_particle_batch_desc invalid = batch;
			te4_renderer_legacy_draw_result expected = non_gl ?
				TE4_RENDERER_LEGACY_DRAW_SKIPPED : TE4_RENDERER_LEGACY_DRAW_FALLBACK;
			te4_renderer_legacy_state_snapshot after;

			te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
				bridge, non_gl ? TE4_RENDERER_TRUE : TE4_RENDERER_FALSE);
			invalid.positions = large_positions;
			invalid.colors = large_colors;
			invalid.integer_uvs = large_uvs;
			invalid.vertex_count = count;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &invalid, &error) == expected,
				"oversized particle batch skips only without a native fallback");
			invalid = batch;
			invalid.positions = bad_positions;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &invalid, &error) == expected,
				"nonfinite particle coordinates use the backend-specific no-draw path");
			invalid = batch;
			invalid.rotation_degrees = NAN;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &invalid, &error) == (non_gl ?
						TE4_RENDERER_LEGACY_DRAW_SKIPPED : TE4_RENDERER_LEGACY_DRAW_FAILED),
				"nonfinite transform skips on non-GL and retains native argument validation");
			invalid = batch;
			invalid.uniform_scale = FLT_MAX;
			invalid.translation[0] = FLT_MAX;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &invalid, &error) == expected,
				"finite particle inputs yielding nonfinite coordinates never reach the renderer");
			invalid = batch;
			invalid.colors = bad_colors;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &invalid, &error) == expected &&
				mock->draw_count == draws &&
				te4_renderer_legacy_state_draw_generation(state) == generation &&
				te4_renderer_legacy_state_snapshot_current(state, &after) == TE4_RENDERER_OK &&
				te4_renderer_handle_equal(after.texture_units[0].binding.view.texture,
					binding.view.texture) &&
				te4_renderer_handle_equal(after.texture_units[1].binding.view.texture,
					binding.view.texture) &&
				te4_renderer_legacy_fbo_scope_accepts_resolved_draw(resolver),
				"bad particle geometry and colors leave both units and the map candidate intact");
		}
		distortion.deferred_fbo_owner_identity = owner;
		distortion.deferred_fbo_logical_unit = 1;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &distortion, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			mock->draw_count == draws &&
			te4_renderer_legacy_state_draw_generation(state) == generation &&
			te4_renderer_legacy_fbo_scope_accepts_resolved_draw(resolver),
			"feedback and missing auxiliary bindings preserve both ambient units and map scope");
		check(te4_renderer_legacy_state_clear_texture_unit(state, 1) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_clear_texture_unit(state, 0) == TE4_RENDERER_OK &&
			te4_renderer_legacy_state_mark_shader_legacy_only(state) == TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_triangle_batch(
				bridge, &tile, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock->draw_count == draws + 1 && !mock->last_draw_shader_identity &&
			te4_renderer_handle_equal(mock->last_draw_binding.view.texture,
				binding.view.texture), "unsupported entity shader retains its sprite");
		te4_renderer_legacy_shader_companion_clear_selection(shaders);
		te4_renderer_legacy_shader_program_release(lava);
	}

	for (unsigned generation = 0; generation < 2; ++generation) {
		te4_renderer_legacy_shader_program *program = NULL;
		te4_renderer_handle handle = te4_renderer_null_handle();
		uint32_t unit = 1;
		int creates = mock->create_pipeline_count;
		uint64_t hits = te4_renderer_particle_pipeline_suppressions(context);

		check(te4_renderer_legacy_shader_program_create(program_desc, &program) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_program_set_texture_unit_range(program,
				TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
				TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit, 1) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_shader_companion_select(shaders, program,
				&handle, &error) == TE4_RENDERER_OK &&
			!te4_renderer_handle_equal(previous, handle) &&
			te4_renderer_legacy_state_set_shader_program(state, handle) ==
				TE4_RENDERER_OK,
			"fresh particle shader generation binds an auxiliary sampler");
		previous = handle;
		batch.available_texture_binding_count = 2;
		draws = mock->draw_count;
		if (fatal != TE4_RENDERER_OK && fatal != TE4_RENDERER_PIPELINE_REJECTED) {
			mock->create_pipeline_status = fatal;
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FAILED &&
				mock->create_pipeline_count == creates + 1 &&
				mock->draw_count == draws && error.message[0],
				"fatal particle pipeline failure propagates before submission");
			goto failed;
		}
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_FALSE);
		mock->create_pipeline_status = TE4_RENDERER_UNSUPPORTED;
		++creates;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK &&
			mock->create_pipeline_count == creates && mock->draw_count == draws,
			"unsupported particle pipeline preserves native coexistence fallback");
		te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
			bridge, TE4_RENDERER_TRUE);
		mock->create_pipeline_status = TE4_RENDERER_PIPELINE_REJECTED;
		/* Compare first-draw rejection with a rejection cached during load. */
		if (generation) {
			check(te4_renderer_legacy_texture_draw_bridge_prewarm_shader(
					bridge, handle, &error) == TE4_RENDERER_PIPELINE_REJECTED &&
				!te4_renderer_context_is_failed(context) &&
				mock->create_pipeline_count == creates + 1,
				"optional offscreen prewarm rejection keeps the context usable");
			++hits;
		}
		for (unsigned attempt = 0; attempt < 3; ++attempt)
			check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
				mock->create_pipeline_count == creates + 1 &&
				te4_renderer_particle_pipeline_suppressions(context) == hits + attempt &&
				mock->draw_count == draws &&
				te4_renderer_context_is_frame_active(context) &&
				te4_renderer_legacy_fbo_scope_accepts_resolved_draw(resolver),
				"rejected auxiliary particle skips once per request and compiles once per generation");

		++creates;
		batch.blend_mode = TE4_RENDERER_BLEND_SHINY;
		check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SKIPPED &&
			mock->create_pipeline_count == creates + 1,
			"different blend state has its own particle rejection key");
		++creates;
		batch.blend_mode = TE4_RENDERER_BLEND_NORMAL;
		if (fatal == TE4_RENDERER_PIPELINE_REJECTED) {
			te4_renderer_legacy_shader_companion_clear_selection(shaders);
			batch.blend_mode = TE4_RENDERER_BLEND_SHINY;
			batch.available_texture_binding_count = 1;
			check(te4_renderer_legacy_state_set_shader_program(state,
					te4_renderer_null_handle()) == TE4_RENDERER_OK &&
				te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
					bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_FAILED &&
				mock->create_pipeline_count == creates + 1 && mock->draw_count == draws,
				"built-in pipeline rejection remains terminal even on a degradable path");
			goto failed;
		}
		/* Payload changes do not change the pipeline key. A unit-zero
		 * texture now permits the already prepared built-in pipeline. */
		unit = 0;
		batch.available_texture_binding_count = 1;
		check(te4_renderer_legacy_shader_program_set_texture_unit_range(program,
				TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
				TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit, 1) ==
				TE4_RENDERER_OK &&
			te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
				bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
			mock->create_pipeline_count == creates &&
			te4_renderer_particle_pipeline_suppressions(context) == hits + 3 &&
			mock->draw_count == draws + 1 && !mock->last_draw_shader_identity &&
			mock->last_draw_binding_count == 1 &&
			te4_renderer_handle_equal(mock->last_draw_binding.view.texture,
				binding.view.texture),
			"cached rejection allows safe textured substitution without custom payload");
		mock->create_pipeline_status = TE4_RENDERER_OK;
		te4_renderer_legacy_shader_companion_clear_selection(shaders);
		check(te4_renderer_legacy_state_set_shader_program(state,
				te4_renderer_null_handle()) == TE4_RENDERER_OK,
			"particle selection clears after rejection");
		te4_renderer_legacy_shader_program_release(program);
		continue;

failed:
		te4_renderer_legacy_shader_companion_clear_selection(shaders);
		te4_renderer_legacy_shader_program_release(program);
		te4_renderer_legacy_fbo_scope_resolver_destroy(resolver);
		return;
	}
	draws = mock->draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_particle_batch(
			bridge, &batch, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock->draw_count == draws + 1 &&
		te4_renderer_legacy_fbo_scope_end(resolver, owner, NULL, &result, &error) ==
			TE4_RENDERER_OK && result.authoritative &&
		!result.unsupported_event_count && !result.native_draw_count &&
		te4_renderer_legacy_fbo_companion_is_authoritative(fbos, owner),
		"subsequent content succeeds and scope commits authoritative map without native twins");
	te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
		bridge, TE4_RENDERER_FALSE);
	te4_renderer_legacy_fbo_scope_resolver_destroy(resolver);
}

static void run_legacy_fragcoord_fbo_alias_checks(te4_renderer_status fatal)
{
	static const char name[] = "legacy-fragcoord-fbo-alias-mock";
	static const char vert_src[] =
		"#version 120\n"
		"void main() {\n"
		"    gl_TexCoord[0] = gl_MultiTexCoord0;\n"
		"    gl_FrontColor = gl_Color;\n"
		"    gl_Position = gl_ModelViewProjectionMatrix * gl_Vertex;\n"
		"}\n";
	static const char tc_frag_src[] =
		"#version 120\n"
		"uniform sampler2D tex;\n"
		"void main() {\n"
		"    gl_FragColor = texture2D(tex, gl_TexCoord[0].xy);\n"
		"}\n";
	static const char fc_frag_src[] =
		"#version 120\n"
		"uniform sampler2D tex;\n"
		"uniform vec2 texSize;\n"
		"void main() {\n"
		"    gl_FragColor = texture2D(tex, gl_FragCoord.xy / texSize);\n"
		"}\n";
	mock_backend mock;
	te4_renderer_backend_vtable vtable = make_vtable(name);
	te4_renderer_backend_desc backend = { &vtable, &mock };
	te4_renderer_context *context = NULL;
	te4_renderer_legacy_state_adapter *state = NULL;
	te4_renderer_legacy_surface_mirror *mirror = NULL;
	te4_renderer_legacy_shader_companion *shader_companion = NULL;
	te4_renderer_legacy_fbo_companion *fbo_companion = NULL;
	te4_renderer_legacy_texture_draw_bridge *bridge = NULL;
	te4_renderer_shader_manifest *tc_manifest = NULL;
	te4_renderer_shader_normalized_program *tc_norm = NULL;
	te4_renderer_shader_manifest *fc_manifest = NULL;
	te4_renderer_shader_normalized_program *fc_norm = NULL;
	te4_renderer_legacy_shader_program *tc_prog = NULL;
	te4_renderer_legacy_shader_program *fc_prog = NULL;
	te4_renderer_legacy_shader_draw_scope *scope = NULL;
	te4_renderer_shader_draw_payload *fc_pay = NULL;
	te4_renderer_handle tc_handle = te4_renderer_null_handle();
	te4_renderer_handle fc_handle = te4_renderer_null_handle();
	te4_renderer_handle scope_handle = te4_renderer_null_handle();
	te4_renderer_handle subrect_tex = te4_renderer_null_handle();
	te4_renderer_legacy_fbo_view src_view, final_view;
	te4_renderer_legacy_post_effect_pass_desc pass;
	te4_renderer_legacy_post_effect_chain_desc chain;
	te4_renderer_legacy_resolved_texture_quad_desc rdesc;
	te4_renderer_texture_desc tex_desc;
	te4_renderer_frame_desc frame = { 92, TE4_RENDERER_FALSE };
	te4_renderer_color clear = { 0.0f, 0.0f, 0.0f, 1.0f };
	te4_renderer_error error;
	te4_renderer_shader_manifest_source_desc ms[2];
	te4_renderer_shader_manifest_desc md;
	te4_renderer_shader_manifest_diagnostic mdiag;
	te4_renderer_shader_normalizer_diagnostic ndiag;
	te4_renderer_legacy_shader_program_desc pd, particle_program;
	uint32_t src_owner = 1, final_owner = 2;
	uint32_t unit0 = 0;
	float tex_size[2] = { 4.0f, 4.0f };
	int draws_before = 0;

	memset(&mock, 0, sizeof(mock));
	mock.target_signature.color_format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	mock.target_signature.has_depth = TE4_RENDERER_TRUE;
	mock.target_signature.depth_format = TE4_RENDERER_FORMAT_DEPTH24_UNORM;
	mock.target_signature.sample_count = 1;
	mock.window_target_width = 64u;
	mock.window_target_height = 64u;

	check(te4_renderer_context_create_for_backend(NULL, &backend, &context,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_adapter_create(context, &state, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_surface_mirror_create(context, &mirror, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_create(context,
			&shader_companion, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_create(context, &fbo_companion,
			&error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_create(context, mirror, state,
			shader_companion, fbo_companion, &bridge, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &src_owner,
			4, 4, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_add(fbo_companion, &final_owner,
			4, 4, 1, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &src_owner,
			&src_view) &&
		te4_renderer_legacy_fbo_companion_lookup(fbo_companion, &final_owner,
			&final_view),
		"fragcoord alias fixture initializes context, bridge, and FBO companions");

	/* Build normalized gl_TexCoord and gl_FragCoord legacy programs. */
	memset(ms, 0, sizeof(ms));
	ms[0].stage = TE4_RENDERER_SHADER_STAGE_VERTEX;
	ms[0].source_name = "tc.vert"; ms[0].source = vert_src;
	ms[0].source_size = strlen(vert_src);
	ms[1].stage = TE4_RENDERER_SHADER_STAGE_FRAGMENT;
	ms[1].source_name = "tc.frag"; ms[1].source = tc_frag_src;
	ms[1].source_size = strlen(tc_frag_src);
	memset(&md, 0, sizeof(md));
	md.profile = TE4_RENDERER_SHADER_PROFILE_LEGACY_GLSL_V1;
	md.sources = ms; md.source_count = 2;
	memset(&mdiag, 0, sizeof(mdiag));
	memset(&ndiag, 0, sizeof(ndiag));
	memset(&pd, 0, sizeof(pd));
	check(te4_renderer_shader_manifest_create(&md, &tc_manifest, &mdiag) ==
			TE4_RENDERER_OK &&
		te4_renderer_shader_normalize_program(tc_manifest, &tc_norm, &ndiag) ==
			TE4_RENDERER_OK,
		"gl_TexCoord shader normalizes cleanly");
	pd.debug_label = "tc-prog";
	pd.vertex_source_name = "tc.vert"; pd.vertex_source = vert_src;
	pd.vertex_source_size = strlen(vert_src);
	pd.fragment_source_name = "tc.frag"; pd.fragment_source = tc_frag_src;
	pd.fragment_source_size = strlen(tc_frag_src);
	pd.manifest = tc_manifest; pd.normalized_program = tc_norm;
	check(te4_renderer_legacy_shader_program_create(&pd, &tc_prog) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_materialize(shader_companion,
			tc_prog, &tc_handle, &error) == TE4_RENDERER_OK,
		"gl_TexCoord shader materializes");

	particle_program = pd;
	ms[1].source_name = "fc.frag"; ms[1].source = fc_frag_src;
	ms[1].source_size = strlen(fc_frag_src);
	memset(&mdiag, 0, sizeof(mdiag));
	memset(&ndiag, 0, sizeof(ndiag));
	check(te4_renderer_shader_manifest_create(&md, &fc_manifest, &mdiag) ==
			TE4_RENDERER_OK &&
		te4_renderer_shader_normalize_program(fc_manifest, &fc_norm, &ndiag) ==
			TE4_RENDERER_OK,
		"gl_FragCoord shader normalizes cleanly");
	pd.debug_label = "fc-prog";
	pd.fragment_source_name = "fc.frag"; pd.fragment_source = fc_frag_src;
	pd.fragment_source_size = strlen(fc_frag_src);
	pd.manifest = fc_manifest; pd.normalized_program = fc_norm;
	check(te4_renderer_legacy_shader_program_create(&pd, &fc_prog) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_texture_unit_range(fc_prog,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "tex",
			TE4_RENDERER_SHADER_VALUE_SAMPLER_2D, 0, 1, &unit0, 1) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_set_float_range(fc_prog,
			TE4_RENDERER_SHADER_VALUE_LAYER_CURRENT, "texSize",
			TE4_RENDERER_SHADER_VALUE_VEC2, 0, 1, tex_size, 2) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_program_materialize(shader_companion,
			fc_prog, &fc_handle, &error) == TE4_RENDERER_OK,
		"gl_FragCoord shader materializes");

	/* Query helper classification checks. */
	check(!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
			NULL, fc_handle) &&
		!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
			shader_companion, te4_renderer_null_handle()) &&
		!te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
			shader_companion, tc_handle) &&
		te4_renderer_legacy_shader_companion_program_uses_legacy_fragcoord(
			shader_companion, fc_handle),
		"program_uses_legacy_fragcoord distinguishes gl_FragCoord vs gl_TexCoord");

	check(te4_renderer_legacy_shader_companion_begin_draw_scope(
			shader_companion, fc_prog, NULL, 0, &scope, &scope_handle, &error) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_snapshot_active(shader_companion,
			scope_handle, &fc_pay) == TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_end_draw_scope(shader_companion,
			scope) == TE4_RENDERER_OK,
		"gl_FragCoord post-effect payload snapshot succeeds");
	scope = NULL;

	/* Post-effect single-sampler gl_FragCoord must materialize FBO sampling
	 * alias (1 alias draw + 1 post-effect draw = 2 draws) and preserve raw
	 * legacy quad UVs instead of flipping them. */
	memset(&pass, 0, sizeof(pass));
	pass.target = final_view.target;
	pass.target_extent.width = 4; pass.target_extent.height = 4;
	pass.target_coordinate_width = 4.0f; pass.target_coordinate_height = 4.0f;
	pass.source = src_view.color;
	pass.source.logical_unit = 0;
	pass.source_fbo_owner_identity = &src_owner;
	pass.shader_program = fc_handle;
	pass.shader_payload = fc_pay;
	pass.quad.position[1][1] = 4.0f;
	pass.quad.position[2][0] = 4.0f; pass.quad.position[2][1] = 4.0f;
	pass.quad.position[3][0] = 4.0f;
	pass.quad.uv[0][1] = 1.0f;
	pass.quad.uv[2][0] = 1.0f;
	pass.quad.uv[3][0] = 1.0f; pass.quad.uv[3][1] = 1.0f;
	for (uint32_t v = 0; v < 4; ++v) {
		pass.quad.color[v][0] = 1.0f; pass.quad.color[v][1] = 1.0f;
		pass.quad.color[v][2] = 1.0f; pass.quad.color[v][3] = 1.0f;
	}
	chain.passes = &pass;
	chain.pass_count = 1;

	check(te4_renderer_legacy_texture_draw_bridge_prepare_private_white(
			bridge, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_begin_frame(context, &frame, &error) ==
			TE4_RENDERER_OK, "map source frame begins");
	run_particle_pipeline_rejection_checks(&mock, context, state, bridge,
		shader_companion, &particle_program, fbo_companion, &src_owner,
		src_view.target, final_view.color, fatal);
	if (fatal != TE4_RENDERER_OK) {
		te4_renderer_draw_desc draw = {0};
		te4_renderer_pass_desc next_pass = {0};

		check(te4_renderer_context_is_failed(context) &&
			!te4_renderer_context_is_frame_active(context) &&
			te4_renderer_context_draw_indexed(context, &draw, &error) ==
				TE4_RENDERER_INVALID_STATE &&
			te4_renderer_context_end_pass(context, &error) ==
				TE4_RENDERER_INVALID_STATE &&
			te4_renderer_context_begin_pass(context, &next_pass, &error) ==
				TE4_RENDERER_INVALID_STATE &&
			te4_renderer_context_begin_frame(context, &frame, &error) ==
				TE4_RENDERER_INVALID_STATE,
			"fatal pipeline creation leaves the context terminal for draws, passes and frames");
		goto cleanup;
	}
	check(te4_renderer_legacy_fbo_companion_begin(fbo_companion, &final_owner,
			&clear, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_target(state, final_view.target,
			4, 4, 4.0f, 4.0f) == TE4_RENDERER_OK,
		"post-effect gl_FragCoord frame begins");
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_post_effect_chain(
			bridge, &chain, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED,
		"single-sampler gl_FragCoord post-effect submits cleanly");
	check(mock.draw_count == draws_before + 2 &&
		mock.last_draw_uv[0][1] == 1.0f &&
		mock.last_draw_uv[1][1] == 0.0f &&
		mock.last_draw_binding.view.uv_scale[1] == 1.0f &&
		!te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			src_view.color.view.texture),
		"single-sampler gl_FragCoord post-effect uses FBO sampling alias and preserves raw legacy UVs");

	/* Direct submit_resolved_quad (fbo:toScreen) with gl_FragCoord:
	 * 1) with deferred_fbo_owner_identity -> uses sampling alias (already cached!)
	 * 2) without deferred_fbo_owner_identity on flipped FBO view -> FALLBACK
	 * 3) without deferred_fbo_owner_identity on non-flipped sub-rect -> lowers UV */
	memset(&rdesc, 0, sizeof(rdesc));
	rdesc.binding = src_view.color;
	rdesc.blend_mode = TE4_RENDERER_BLEND_REPLACE;
	rdesc.deferred_fbo_owner_identity = &src_owner;
	rdesc.quad = pass.quad;
	check(te4_renderer_legacy_state_bind_texture(state, &src_view.color) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, fc_prog,
			&scope_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, scope_handle) ==
			TE4_RENDERER_OK,
		"direct fbo:toScreen gl_FragCoord state binds");
	draws_before = mock.draw_count;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&rdesc, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 &&
		mock.last_draw_uv[0][1] == 1.0f &&
		!te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			src_view.color.view.texture),
		"direct fbo:toScreen gl_FragCoord reuses cached FBO sampling alias without flipping UVs");

	rdesc.deferred_fbo_owner_identity = NULL;
	check(te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&rdesc, &error) == TE4_RENDERER_LEGACY_DRAW_FALLBACK,
		"flipped FBO view with gl_FragCoord and no FBO owner identity falls back instead of flipping upside down");

	memset(&tex_desc, 0, sizeof(tex_desc));
	tex_desc.dimension = TE4_RENDERER_TEXTURE_2D;
	tex_desc.width = 4; tex_desc.height = 4; tex_desc.depth = 1;
	tex_desc.format = TE4_RENDERER_FORMAT_RGBA8_UNORM;
	tex_desc.usage = TE4_RENDERER_TEXTURE_USAGE_SAMPLED;
	check(te4_renderer_context_create_texture(context, &tex_desc,
			"subrect-tex", &subrect_tex, &error) == TE4_RENDERER_OK,
		"non-flipped subrect texture created");
	rdesc.binding.view.texture = subrect_tex;
	rdesc.binding.view.uv_scale[0] = 0.5f; rdesc.binding.view.uv_scale[1] = 0.5f;
	rdesc.binding.view.uv_bias[0] = 0.25f; rdesc.binding.view.uv_bias[1] = 0.25f;
	check(te4_renderer_legacy_state_bind_texture(state, &rdesc.binding) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&rdesc, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.last_draw_uv[0][1] == 0.75f &&
		mock.last_draw_uv[1][1] == 0.25f,
		"non-flipped sub-rect texture with gl_FragCoord still lowers positive UV scale cleanly");

	te4_renderer_legacy_texture_draw_bridge_set_ignore_unused_default_texture_units(
		bridge, TE4_RENDERER_TRUE);
	mock.custom_pipeline_status = TE4_RENDERER_PIPELINE_REJECTED;
	draws_before = mock.draw_count;
	rdesc.binding = src_view.color;
	rdesc.deferred_fbo_owner_identity = &src_owner;
	check(te4_renderer_legacy_state_bind_texture(state, &src_view.color) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_shader_companion_select(shader_companion, tc_prog,
			&scope_handle, &error) == TE4_RENDERER_OK &&
		te4_renderer_legacy_state_set_shader_program(state, scope_handle) ==
			TE4_RENDERER_OK &&
		te4_renderer_legacy_texture_draw_bridge_submit_resolved_quad(bridge,
			&rdesc, &error) == TE4_RENDERER_LEGACY_DRAW_SUBMITTED &&
		mock.draw_count == draws_before + 1 && !mock.last_draw_shader_identity &&
		te4_renderer_handle_equal(mock.last_draw_binding.view.texture,
			src_view.color.view.texture) &&
		te4_renderer_legacy_fbo_companion_is_authoritative(fbo_companion, &src_owner),
		"rejected full-screen composite draws the authoritative map and HUD once");
	mock.custom_pipeline_status = TE4_RENDERER_OK;
	te4_renderer_legacy_shader_companion_clear_selection(shader_companion);
	check(te4_renderer_legacy_fbo_companion_end(fbo_companion, &final_owner,
			NULL, &error) == TE4_RENDERER_OK &&
		te4_renderer_context_end_frame(context, &error) == TE4_RENDERER_OK,
		"fragcoord alias fixture closes cleanly");

cleanup:
	te4_renderer_shader_draw_payload_release(fc_pay);
	te4_renderer_legacy_texture_draw_bridge_destroy(bridge);
	te4_renderer_legacy_fbo_companion_destroy(fbo_companion);
	te4_renderer_legacy_shader_companion_destroy(shader_companion);
	te4_renderer_legacy_shader_program_release(fc_prog);
	te4_renderer_legacy_shader_program_release(tc_prog);
	te4_renderer_shader_normalized_program_release(fc_norm);
	te4_renderer_shader_manifest_release(fc_manifest);
	te4_renderer_shader_normalized_program_release(tc_norm);
	te4_renderer_shader_manifest_release(tc_manifest);
	(void)te4_renderer_context_destroy_texture(context, subrect_tex, &error);
	te4_renderer_legacy_surface_mirror_destroy(mirror);
	te4_renderer_legacy_state_adapter_destroy(state);
	te4_renderer_context_destroy(context);
}

int main(void)
{
	run_handle_checks();
	run_shader_manifest_checks();
	run_shader_normalizer_checks();
	run_shader_object_model_checks();
	run_context_shader_program_checks();
	run_context_shader_draw_contract_checks();
	run_context_shader_3d_resource_contract_checks();
	run_legacy_shader_companion_checks();
	run_legacy_state_adapter_checks();
	run_legacy_fbo_companion_checks();
	run_legacy_fbo_scope_resolver_checks();
	run_legacy_surface_mirror_checks();
	run_legacy_rgb8_volume_mirror_checks();
	run_legacy_surface_adopt_checks();
	run_legacy_surface_readback_checks();
	run_legacy_texture_draw_bridge_checks();
	run_legacy_highlight_hex_fan_checks();
	run_legacy_vertex_color_fan_checks();
	run_legacy_vertex_color_quad_batch_checks();
	run_legacy_custom_white_quad_batch_checks();
	run_legacy_texture_quad_batch_checks();
	run_legacy_sphere_mesh_checks();
	run_legacy_triangle_batch_bridge_checks();
	run_legacy_post_effect_chain_checks();
	/* Each fatal pipeline outcome needs its own fresh renderer. */
	run_legacy_fragcoord_fbo_alias_checks(TE4_RENDERER_OUT_OF_MEMORY);
	run_legacy_fragcoord_fbo_alias_checks(TE4_RENDERER_BACKEND_FAILURE);
	run_legacy_fragcoord_fbo_alias_checks(TE4_RENDERER_DEVICE_LOST);
	run_legacy_fragcoord_fbo_alias_checks(TE4_RENDERER_PIPELINE_REJECTED);
	run_legacy_fragcoord_fbo_alias_checks(TE4_RENDERER_OK);
	run_legacy_custom_texture_view_lowering_checks();
	run_legacy_zero_alloc_scratch_reuse_checks();
	run_pipeline_key_checks();
	run_texture_validation_checks();
	run_readback_command_checks();
	run_command_stream_checks();
	run_pass_planner_checks();
	run_geometry_draw_checks();
	run_resource_lifetime_checks();
	run_texture_command_checks();
	run_draw_resource_reference_checks();
	run_context_draw_checks();
	run_frame_prefix_checks();
	run_context_render_target_checks();
	run_context_depth_render_target_checks();
	run_legacy_map_target_checks();
	run_texture_only_checks();
	run_producer_resize_checks(0, 0);
	run_producer_resize_checks(1, 0);
	run_producer_resize_checks(0, 1);
	run_producer_resize_checks(1, 1);
	run_legacy_map_custom_shader_checks();
	run_legacy_map_parent_restore_checks();
	run_context_texture_checks();
	run_context_render_target_sampling_checks();
	run_context_nested_render_target_checks();
	run_context_readback_checks();
	run_context_readback_failure_checks();
	run_context_window_readback_checks();
	run_window_target_snapshot_checks();
	run_context_lifecycle_checks();
	run_failure_checks();
	run_pipeline_failure_checks();
	run_legacy_surface_mirror_hash_checks();
	run_command_stream_arena_and_state_gen_checks();
	run_frame_failure_checks();
	if (failures) {
		fprintf(stderr, "%d renderer selftest failure(s)\n", failures);
		return 1;
	}
	printf("renderer context selftest: ok\n");
	return 0;
}
