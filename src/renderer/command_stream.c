#include "renderer/command_stream.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TE4_RENDERER_GEOMETRY_ARENA_ALIGN 8u
#define TE4_RENDERER_GEOMETRY_ARENA_INITIAL_BYTES (64u * 1024u)
#define TE4_RENDERER_GEOMETRY_ARENA_MAX_RETAIN_BYTES (8u * 1024u * 1024u)

_Static_assert(TE4_RENDERER_GEOMETRY_ARENA_ALIGN >=
		_Alignof(te4_renderer_vertex_2d),
	"geometry arena alignment must satisfy te4_renderer_vertex_2d");
_Static_assert(TE4_RENDERER_GEOMETRY_ARENA_ALIGN >= _Alignof(uint16_t),
	"geometry arena alignment must satisfy uint16_t");

typedef struct te4_renderer_geometry_chunk {
	struct te4_renderer_geometry_chunk *next;
	size_t capacity;
	size_t used;
	uint8_t *data;
} te4_renderer_geometry_chunk;

struct te4_renderer_command_stream {
	te4_renderer_command *commands;
	size_t count;
	size_t capacity;
	uint64_t next_sequence;
	te4_renderer_resource_table *resources;
	te4_renderer_geometry_chunk *geometry_head;
	te4_renderer_geometry_chunk *geometry_current;
};

_Static_assert(sizeof(float) == sizeof(uint32_t),
	"renderer command trace requires 32-bit float storage");

static te4_renderer_status te4_renderer_command_stream_reserve(
	te4_renderer_command_stream *stream,
	size_t required)
{
	te4_renderer_command *commands;
	size_t capacity;

	if (required <= stream->capacity) return TE4_RENDERER_OK;
	capacity = stream->capacity ? stream->capacity : 8;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2;
	}
	if (capacity > SIZE_MAX / sizeof(*commands))
		return TE4_RENDERER_OUT_OF_MEMORY;
	commands = (te4_renderer_command *)realloc(stream->commands,
		capacity * sizeof(*commands));
	if (!commands) return TE4_RENDERER_OUT_OF_MEMORY;
	stream->commands = commands;
	stream->capacity = capacity;
	return TE4_RENDERER_OK;
}

static void *te4_renderer_geometry_chunk_try_alloc(
	te4_renderer_geometry_chunk *chunk,
	size_t byte_count)
{
	const size_t mask = TE4_RENDERER_GEOMETRY_ARENA_ALIGN - 1u;
	size_t aligned;

	if (!chunk || chunk->used > SIZE_MAX - mask) return NULL;
	aligned = (chunk->used + mask) & ~mask;
	if (aligned > chunk->capacity || byte_count > chunk->capacity - aligned)
		return NULL;
	chunk->used = aligned + byte_count;
	return chunk->data + aligned;
}

static void *te4_renderer_command_stream_arena_alloc(
	te4_renderer_command_stream *stream,
	size_t byte_count)
{
	te4_renderer_geometry_chunk *chunk;
	te4_renderer_geometry_chunk *prev = NULL;
	te4_renderer_geometry_chunk *created;
	size_t capacity;
	void *ptr;

	if (!stream || byte_count == 0u) return NULL;
	chunk = stream->geometry_current ?
		stream->geometry_current : stream->geometry_head;
	while (chunk) {
		ptr = te4_renderer_geometry_chunk_try_alloc(chunk, byte_count);
		if (ptr) {
			stream->geometry_current = chunk;
			return ptr;
		}
		prev = chunk;
		chunk = chunk->next;
	}
	capacity = TE4_RENDERER_GEOMETRY_ARENA_INITIAL_BYTES;
	if (prev && prev->capacity >= capacity) {
		capacity = prev->capacity <= SIZE_MAX / 2u ?
			prev->capacity * 2u : prev->capacity;
	}
	if (capacity < byte_count) capacity = byte_count;
	created = (te4_renderer_geometry_chunk *)malloc(sizeof(*created));
	if (!created) return NULL;
	created->data = (uint8_t *)malloc(capacity);
	if (!created->data) {
		free(created);
		return NULL;
	}
	created->next = NULL;
	created->capacity = capacity;
	created->used = byte_count;
	if (prev) prev->next = created;
	else stream->geometry_head = created;
	stream->geometry_current = created;
	return created->data;
}

static void te4_renderer_command_stream_arena_rollback(
	te4_renderer_command_stream *stream,
	te4_renderer_geometry_chunk *saved_chunk,
	size_t saved_used)
{
	te4_renderer_geometry_chunk *chunk;

	if (!stream) return;
	if (saved_chunk) {
		saved_chunk->used = saved_used;
		chunk = saved_chunk->next;
	} else {
		chunk = stream->geometry_head;
	}
	while (chunk) {
		chunk->used = 0u;
		chunk = chunk->next;
	}
	stream->geometry_current = saved_chunk ?
		saved_chunk : stream->geometry_head;
}

static void te4_renderer_command_stream_arena_reset(
	te4_renderer_command_stream *stream)
{
	te4_renderer_geometry_chunk *chunk;
	te4_renderer_geometry_chunk *prev = NULL;
	size_t retained = 0u;

	if (!stream) return;
	chunk = stream->geometry_head;
	while (chunk) {
		te4_renderer_geometry_chunk *next = chunk->next;
		if (chunk->capacity > TE4_RENDERER_GEOMETRY_ARENA_MAX_RETAIN_BYTES ||
			retained > TE4_RENDERER_GEOMETRY_ARENA_MAX_RETAIN_BYTES -
				chunk->capacity) {
			if (prev) prev->next = next;
			else stream->geometry_head = next;
			free(chunk->data);
			free(chunk);
		} else {
			chunk->used = 0u;
			retained += chunk->capacity;
			prev = chunk;
		}
		chunk = next;
	}
	stream->geometry_current = stream->geometry_head;
}

static void te4_renderer_command_stream_arena_destroy(
	te4_renderer_command_stream *stream)
{
	te4_renderer_geometry_chunk *chunk;

	if (!stream) return;
	chunk = stream->geometry_head;
	while (chunk) {
		te4_renderer_geometry_chunk *next = chunk->next;
		free(chunk->data);
		free(chunk);
		chunk = next;
	}
	stream->geometry_head = NULL;
	stream->geometry_current = NULL;
}

static te4_renderer_bool te4_renderer_rect_fits_extent(
	const te4_renderer_rect_2d *rect,
	const te4_renderer_extent_2d *extent)
{
	return rect->width > 0 && rect->height > 0 &&
		rect->x <= extent->width && rect->y <= extent->height &&
		rect->width <= extent->width - rect->x &&
		rect->height <= extent->height - rect->y;
}

static te4_renderer_bool te4_renderer_draw_state_is_valid(
	const te4_renderer_draw_state *state)
{
	uint32_t component;

	if (!state || state->target_extent.width == 0 ||
		state->target_extent.height == 0 ||
		!te4_renderer_rect_fits_extent(&state->viewport,
			&state->target_extent) ||
		!isfinite(state->min_depth) || !isfinite(state->max_depth) ||
		state->min_depth < 0.0f || state->max_depth > 1.0f ||
		state->min_depth > state->max_depth ||
		(state->scissor_enabled &&
			!te4_renderer_rect_fits_extent(&state->scissor,
				&state->target_extent)))
		return TE4_RENDERER_FALSE;
	for (component = 0; component < 16; ++component) {
		if (!isfinite(state->mvp.elements[component]))
			return TE4_RENDERER_FALSE;
	}
	return TE4_RENDERER_TRUE;
}

static void te4_renderer_command_release_handle(
	te4_renderer_command_stream *stream,
	te4_renderer_handle handle,
	uint64_t retire_after_completion)
{
	if (!stream->resources || te4_renderer_handle_is_null(handle)) return;
	(void)te4_renderer_resource_release(stream->resources, handle,
		retire_after_completion);
}

static void te4_renderer_command_destroy(
	te4_renderer_command_stream *stream,
	te4_renderer_command *command,
	uint64_t retire_after_completion)
{
	uint32_t binding;

	if (!command) return;
	if (command->type == TE4_RENDERER_COMMAND_UPLOAD_TEXTURE) {
		te4_renderer_command_release_handle(stream,
			command->payload.upload_texture.texture,
			retire_after_completion);
		free(command->payload.upload_texture.pixels);
	} else if (command->type == TE4_RENDERER_COMMAND_READBACK_TEXTURE) {
		te4_renderer_command_release_handle(stream,
			command->payload.readback_texture.texture,
			retire_after_completion);
		free(command->payload.readback_texture.pixels);
	} else if (command->type == TE4_RENDERER_COMMAND_READBACK_WINDOW) {
		free(command->payload.readback_window.pixels);
	} else if (command->type == TE4_RENDERER_COMMAND_BEGIN_PASS) {
		te4_renderer_command_release_handle(stream,
			command->payload.begin_pass.target,
			retire_after_completion);
	} else if (command->type == TE4_RENDERER_COMMAND_END_PASS) {
		te4_renderer_command_release_handle(stream,
			command->payload.end_pass_target,
			retire_after_completion);
	} else if (command->type == TE4_RENDERER_COMMAND_DRAW_INDEXED) {
		te4_renderer_command_release_handle(stream,
			command->payload.draw.target, retire_after_completion);
		te4_renderer_command_release_handle(stream,
			command->payload.draw.pipeline, retire_after_completion);
		te4_renderer_shader_draw_payload_release(
			command->payload.draw.shader_payload);
		for (binding = 0;
			binding < command->payload.draw.texture_binding_count;
			++binding)
			te4_renderer_command_release_handle(stream,
				command->payload.draw.texture_bindings[binding].view.texture,
				retire_after_completion);
		/* vertices and indices live in stream's non-moving geometry arena. */
	}
}

static void te4_renderer_command_stream_clear_commands(
	te4_renderer_command_stream *stream,
	uint64_t retire_after_completion)
{
	size_t index;

	for (index = 0; index < stream->count; ++index)
		te4_renderer_command_destroy(stream, &stream->commands[index],
			retire_after_completion);
	stream->count = 0;
	stream->next_sequence = 0;
	te4_renderer_command_stream_arena_reset(stream);
}

te4_renderer_status te4_renderer_command_stream_create(
	te4_renderer_command_stream **out_stream)
{
	te4_renderer_command_stream *stream;

	if (!out_stream) return TE4_RENDERER_INVALID_ARGUMENT;
	*out_stream = NULL;
	stream = (te4_renderer_command_stream *)calloc(1, sizeof(*stream));
	if (!stream) return TE4_RENDERER_OUT_OF_MEMORY;
	*out_stream = stream;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_readback_texture(
	te4_renderer_command_stream *stream,
	const te4_renderer_texture_readback_desc *readback,
	size_t required_bytes,
	size_t *out_command_index)
{
	te4_renderer_texture_readback_command *snapshot;
	te4_renderer_command *command;
	te4_renderer_status status;
	uint8_t *pixels;

	if (out_command_index) *out_command_index = SIZE_MAX;
	if (!stream || !readback || !readback->pixels ||
		!out_command_index || required_bytes == 0 ||
		required_bytes > readback->byte_count ||
		te4_renderer_handle_is_null(readback->texture))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!stream->resources) return TE4_RENDERER_INVALID_STATE;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	pixels = (uint8_t *)calloc(1, required_bytes);
	if (!pixels) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_resource_retain(stream->resources,
		readback->texture);
	if (status != TE4_RENDERER_OK) {
		free(pixels);
		return status;
	}

	*out_command_index = stream->count;
	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_READBACK_TEXTURE;
	snapshot = &command->payload.readback_texture;
	snapshot->texture = readback->texture;
	snapshot->region = readback->region;
	snapshot->destination_format = readback->destination_format;
	snapshot->row_pitch = readback->row_pitch;
	snapshot->slice_pitch = readback->slice_pitch;
	snapshot->pixels = pixels;
	snapshot->byte_count = required_bytes;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_readback_window(
	te4_renderer_command_stream *stream,
	const te4_renderer_window_readback_desc *readback,
	size_t required_bytes,
	size_t *out_command_index)
{
	te4_renderer_window_readback_command *snapshot;
	te4_renderer_command *command;
	te4_renderer_status status;
	uint8_t *pixels;

	if (out_command_index) *out_command_index = SIZE_MAX;
	if (!stream || !readback || !readback->pixels || !out_command_index ||
		required_bytes == 0 || required_bytes > readback->byte_count)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	pixels = (uint8_t *)calloc(1, required_bytes);
	if (!pixels) return TE4_RENDERER_OUT_OF_MEMORY;

	*out_command_index = stream->count;
	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_READBACK_WINDOW;
	snapshot = &command->payload.readback_window;
	snapshot->source = readback->source;
	snapshot->target_width = readback->target_width;
	snapshot->target_height = readback->target_height;
	snapshot->region = readback->region;
	snapshot->destination_format = readback->destination_format;
	snapshot->row_pitch = readback->row_pitch;
	snapshot->pixels = pixels;
	snapshot->byte_count = required_bytes;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_pass_desc_is_valid(
	const te4_renderer_pass_desc *pass)
{
	return pass && pass->extent.width > 0 && pass->extent.height > 0 &&
		pass->color_load >= TE4_RENDERER_LOAD &&
		pass->color_load <= TE4_RENDERER_DONT_CARE &&
		pass->color_store >= TE4_RENDERER_STORE &&
		pass->color_store <= TE4_RENDERER_DISCARD &&
		pass->depth_load >= TE4_RENDERER_LOAD &&
		pass->depth_load <= TE4_RENDERER_DONT_CARE &&
		pass->depth_store >= TE4_RENDERER_STORE &&
		pass->depth_store <= TE4_RENDERER_DISCARD &&
		isfinite(pass->clear_color.r) && isfinite(pass->clear_color.g) &&
		isfinite(pass->clear_color.b) && isfinite(pass->clear_color.a) &&
		isfinite(pass->clear_depth) && pass->clear_depth >= 0.0f &&
		pass->clear_depth <= 1.0f;
}

te4_renderer_status te4_renderer_command_stream_append_begin_pass(
	te4_renderer_command_stream *stream,
	const te4_renderer_pass_desc *pass)
{
	te4_renderer_command *command;
	te4_renderer_status status;

	if (!stream || !te4_renderer_pass_desc_is_valid(pass))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	if (!te4_renderer_handle_is_null(pass->target)) {
		if (!stream->resources) return TE4_RENDERER_INVALID_STATE;
		status = te4_renderer_resource_retain(stream->resources,
			pass->target);
		if (status != TE4_RENDERER_OK) return status;
	}
	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_BEGIN_PASS;
	command->payload.begin_pass = *pass;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_end_pass(
	te4_renderer_command_stream *stream,
	te4_renderer_handle target)
{
	te4_renderer_command *command;
	te4_renderer_status status;

	if (!stream) return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	if (!te4_renderer_handle_is_null(target)) {
		if (!stream->resources) return TE4_RENDERER_INVALID_STATE;
		status = te4_renderer_resource_retain(stream->resources, target);
		if (status != TE4_RENDERER_OK) return status;
	}
	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_END_PASS;
	command->payload.end_pass_target = target;
	return TE4_RENDERER_OK;
}

void te4_renderer_command_stream_destroy(
	te4_renderer_command_stream *stream,
	uint64_t retire_after_completion)
{
	if (!stream) return;
	te4_renderer_command_stream_clear_commands(stream,
		retire_after_completion);
	te4_renderer_command_stream_arena_destroy(stream);
	free(stream->commands);
	free(stream);
}

void te4_renderer_command_stream_reset(
	te4_renderer_command_stream *stream,
	uint64_t retire_after_completion)
{
	if (!stream) return;
	te4_renderer_command_stream_clear_commands(stream,
		retire_after_completion);
}

te4_renderer_status te4_renderer_command_stream_bind_resources(
	te4_renderer_command_stream *stream,
	te4_renderer_resource_table *resources)
{
	if (!stream) return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count != 0) return TE4_RENDERER_INVALID_STATE;
	stream->resources = resources;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_clear(
	te4_renderer_command_stream *stream,
	const te4_renderer_clear_desc *clear)
{
	te4_renderer_command *command;
	te4_renderer_status status;

	if (!stream || !clear) return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_CLEAR;
	command->payload.clear = *clear;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_upload_texture(
	te4_renderer_command_stream *stream,
	const te4_renderer_texture_upload_desc *upload,
	size_t required_bytes)
{
	te4_renderer_texture_upload_command *snapshot;
	te4_renderer_command *command;
	te4_renderer_status status;
	uint8_t *pixels;

	if (!stream || !upload || !upload->pixels || required_bytes == 0 ||
		required_bytes > upload->byte_count ||
		te4_renderer_handle_is_null(upload->texture))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (!stream->resources) return TE4_RENDERER_INVALID_STATE;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	pixels = (uint8_t *)malloc(required_bytes);
	if (!pixels) return TE4_RENDERER_OUT_OF_MEMORY;
	memcpy(pixels, upload->pixels, required_bytes);
	status = te4_renderer_resource_retain(stream->resources,
		upload->texture);
	if (status != TE4_RENDERER_OK) {
		free(pixels);
		return status;
	}

	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_UPLOAD_TEXTURE;
	snapshot = &command->payload.upload_texture;
	snapshot->texture = upload->texture;
	snapshot->region = upload->region;
	snapshot->source_format = upload->source_format;
	snapshot->row_pitch = upload->row_pitch;
	snapshot->slice_pitch = upload->slice_pitch;
	snapshot->pixels = pixels;
	snapshot->byte_count = required_bytes;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_command_stream_append_draw_indexed(
	te4_renderer_command_stream *stream,
	const te4_renderer_draw_desc *draw)
{
	te4_renderer_vertex_2d *vertices;
	uint16_t *indices;
	te4_renderer_command *command;
	te4_renderer_status status;
	uint32_t index;
	uint32_t binding;
	uint32_t prior_binding;
	uint32_t retained_binding_count = 0;
	te4_renderer_bool target_retained = TE4_RENDERER_FALSE;
	te4_renderer_bool pipeline_retained = TE4_RENDERER_FALSE;
	te4_renderer_bool shader_payload_retained = TE4_RENDERER_FALSE;
	te4_renderer_geometry_chunk *saved_chunk = NULL;
	size_t saved_used = 0u;

	if (!stream || !draw || !draw->vertices || !draw->indices ||
		draw->vertex_count == 0 || draw->index_count == 0 ||
		draw->vertex_count > UINT16_MAX + 1u ||
		draw->texture_binding_count > TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
		!te4_renderer_draw_state_is_valid(&draw->state))
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (stream->count == SIZE_MAX) return TE4_RENDERER_OUT_OF_MEMORY;
#if SIZE_MAX <= UINT32_MAX
	if ((size_t)draw->vertex_count > SIZE_MAX / sizeof(*vertices) ||
		(size_t)draw->index_count > SIZE_MAX / sizeof(*indices))
		return TE4_RENDERER_OUT_OF_MEMORY;
#endif
	for (index = 0; index < draw->index_count; ++index) {
		if (draw->indices[index] >= draw->vertex_count)
			return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (binding = 0; binding < draw->texture_binding_count; ++binding) {
		if (!te4_renderer_texture_binding_validate(
			&draw->texture_bindings[binding]))
			return TE4_RENDERER_INVALID_ARGUMENT;
		for (prior_binding = 0; prior_binding < binding; ++prior_binding) {
			if (draw->texture_bindings[prior_binding].logical_unit ==
				draw->texture_bindings[binding].logical_unit)
				return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	status = te4_renderer_command_stream_reserve(stream, stream->count + 1);
	if (status != TE4_RENDERER_OK) return status;
	saved_chunk = stream->geometry_current;
	saved_used = saved_chunk ? saved_chunk->used : 0u;
	vertices = (te4_renderer_vertex_2d *)
		te4_renderer_command_stream_arena_alloc(stream,
			(size_t)draw->vertex_count * sizeof(*vertices));
	if (!vertices) return TE4_RENDERER_OUT_OF_MEMORY;
	indices = (uint16_t *)te4_renderer_command_stream_arena_alloc(stream,
		(size_t)draw->index_count * sizeof(*indices));
	if (!indices) {
		te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
			saved_used);
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	memcpy(vertices, draw->vertices,
		(size_t)draw->vertex_count * sizeof(*vertices));
	memcpy(indices, draw->indices,
		(size_t)draw->index_count * sizeof(*indices));
	if (!te4_renderer_handle_is_null(draw->target)) {
		if (!stream->resources) {
			te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
				saved_used);
			return TE4_RENDERER_INVALID_STATE;
		}
		status = te4_renderer_resource_retain(stream->resources,
			draw->target);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
				saved_used);
			return status;
		}
		target_retained = TE4_RENDERER_TRUE;
	}
	if (!te4_renderer_handle_is_null(draw->pipeline)) {
		if (!stream->resources) {
			te4_renderer_command_release_handle(stream, draw->target, 0);
			te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
				saved_used);
			return TE4_RENDERER_INVALID_STATE;
		}
		status = te4_renderer_resource_retain(stream->resources,
			draw->pipeline);
		if (status != TE4_RENDERER_OK) {
			if (target_retained)
				te4_renderer_command_release_handle(stream,
					draw->target, 0);
			te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
				saved_used);
			return status;
		}
		pipeline_retained = TE4_RENDERER_TRUE;
	}
	for (binding = 0; binding < draw->texture_binding_count; ++binding) {
		if (!stream->resources) {
			status = TE4_RENDERER_INVALID_STATE;
			break;
		}
		status = te4_renderer_resource_retain(stream->resources,
			draw->texture_bindings[binding].view.texture);
		if (status != TE4_RENDERER_OK) break;
		++retained_binding_count;
	}
	if (retained_binding_count != draw->texture_binding_count) {
		while (retained_binding_count != 0) {
			--retained_binding_count;
			te4_renderer_command_release_handle(stream,
				draw->texture_bindings[retained_binding_count].view.texture,
				0);
		}
		if (pipeline_retained)
			te4_renderer_command_release_handle(stream, draw->pipeline, 0);
		if (target_retained)
			te4_renderer_command_release_handle(stream, draw->target, 0);
		te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
			saved_used);
		return status;
	}
	if (draw->shader_payload) {
		status = te4_renderer_shader_draw_payload_retain(
			draw->shader_payload);
		if (status != TE4_RENDERER_OK) {
			while (retained_binding_count != 0) {
				--retained_binding_count;
				te4_renderer_command_release_handle(stream,
					draw->texture_bindings[retained_binding_count]
						.view.texture, 0);
			}
			if (pipeline_retained)
				te4_renderer_command_release_handle(stream,
					draw->pipeline, 0);
			if (target_retained)
				te4_renderer_command_release_handle(stream,
					draw->target, 0);
			te4_renderer_command_stream_arena_rollback(stream, saved_chunk,
				saved_used);
			return status;
		}
		shader_payload_retained = TE4_RENDERER_TRUE;
	}

	command = &stream->commands[stream->count++];
	memset(command, 0, sizeof(*command));
	command->sequence = stream->next_sequence++;
	command->type = TE4_RENDERER_COMMAND_DRAW_INDEXED;
	command->payload.draw.target = draw->target;
	command->payload.draw.pipeline = draw->pipeline;
	command->payload.draw.shader_payload = shader_payload_retained
		? draw->shader_payload : NULL;
	command->payload.draw.vertices = vertices;
	command->payload.draw.vertex_count = draw->vertex_count;
	command->payload.draw.indices = indices;
	command->payload.draw.index_count = draw->index_count;
	command->payload.draw.state = draw->state;
	command->payload.draw.texture_binding_count =
		draw->texture_binding_count;
	memcpy(command->payload.draw.texture_bindings,
		draw->texture_bindings,
		draw->texture_binding_count * sizeof(draw->texture_bindings[0]));
	return TE4_RENDERER_OK;
}

size_t te4_renderer_command_stream_count(
	const te4_renderer_command_stream *stream)
{
	return stream ? stream->count : 0;
}

const te4_renderer_command *te4_renderer_command_stream_at(
	const te4_renderer_command_stream *stream,
	size_t index)
{
	if (!stream || index >= stream->count) return NULL;
	return &stream->commands[index];
}

static uint32_t te4_renderer_float_bits(float value)
{
	uint32_t bits;
	memcpy(&bits, &value, sizeof(bits));
	return bits;
}

static uint64_t te4_renderer_hash_byte(uint64_t hash, uint8_t value)
{
	return (hash ^ value) * UINT64_C(1099511628211);
}

static uint64_t te4_renderer_hash_u32(uint64_t hash, uint32_t value)
{
	uint32_t shift;
	for (shift = 0; shift < 32; shift += 8)
		hash = te4_renderer_hash_byte(hash,
			(uint8_t)((value >> shift) & 0xffu));
	return hash;
}

static uint64_t te4_renderer_hash_u64(uint64_t hash, uint64_t value)
{
	uint32_t shift;
	for (shift = 0; shift < 64; shift += 8)
		hash = te4_renderer_hash_byte(hash,
			(uint8_t)((value >> shift) & UINT64_C(0xff)));
	return hash;
}

static uint64_t te4_renderer_texture_upload_hash(
	const te4_renderer_texture_upload_command *upload)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	size_t index;

	for (index = 0; index < upload->byte_count; ++index)
		hash = te4_renderer_hash_byte(hash, upload->pixels[index]);
	return hash;
}

static uint64_t te4_renderer_draw_vertex_hash(
	const te4_renderer_draw_command *draw)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	uint32_t vertex_index;
	uint32_t component;

	for (vertex_index = 0; vertex_index < draw->vertex_count;
		++vertex_index) {
		const te4_renderer_vertex_2d *vertex =
			&draw->vertices[vertex_index];
		for (component = 0; component < 3; ++component)
			hash = te4_renderer_hash_u32(hash,
				te4_renderer_float_bits(vertex->position[component]));
		for (component = 0; component < 4; ++component)
			hash = te4_renderer_hash_u32(hash,
				te4_renderer_float_bits(vertex->color[component]));
		for (component = 0; component < 2; ++component)
			hash = te4_renderer_hash_u32(hash,
				te4_renderer_float_bits(vertex->uv[component]));
	}
	return hash;
}

static uint64_t te4_renderer_draw_index_hash(
	const te4_renderer_draw_command *draw)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	uint32_t index;

	for (index = 0; index < draw->index_count; ++index) {
		hash = te4_renderer_hash_byte(hash,
			(uint8_t)(draw->indices[index] & 0xffu));
		hash = te4_renderer_hash_byte(hash,
			(uint8_t)(draw->indices[index] >> 8));
	}
	return hash;
}

static uint64_t te4_renderer_draw_state_hash(
	const te4_renderer_draw_command *draw)
{
	const te4_renderer_draw_state *state = &draw->state;
	uint64_t hash = UINT64_C(14695981039346656037);
	uint32_t component;

	hash = te4_renderer_hash_u32(hash, state->target_extent.width);
	hash = te4_renderer_hash_u32(hash, state->target_extent.height);
	hash = te4_renderer_hash_u32(hash, state->viewport.x);
	hash = te4_renderer_hash_u32(hash, state->viewport.y);
	hash = te4_renderer_hash_u32(hash, state->viewport.width);
	hash = te4_renderer_hash_u32(hash, state->viewport.height);
	hash = te4_renderer_hash_u32(hash,
		te4_renderer_float_bits(state->min_depth));
	hash = te4_renderer_hash_u32(hash,
		te4_renderer_float_bits(state->max_depth));
	hash = te4_renderer_hash_u32(hash, state->scissor_enabled);
	hash = te4_renderer_hash_u32(hash, state->scissor.x);
	hash = te4_renderer_hash_u32(hash, state->scissor.y);
	hash = te4_renderer_hash_u32(hash, state->scissor.width);
	hash = te4_renderer_hash_u32(hash, state->scissor.height);
	for (component = 0; component < 16; ++component)
		hash = te4_renderer_hash_u32(hash,
			te4_renderer_float_bits(state->mvp.elements[component]));
	return hash;
}

static uint64_t te4_renderer_draw_binding_hash(
	const te4_renderer_draw_command *draw)
{
	uint64_t hash = UINT64_C(14695981039346656037);
	uint32_t binding_index;
	uint32_t component;

	for (binding_index = 0;
		binding_index < draw->texture_binding_count; ++binding_index) {
		const te4_renderer_texture_binding *binding =
			&draw->texture_bindings[binding_index];
		hash = te4_renderer_hash_u32(hash, binding->logical_unit);
		hash = te4_renderer_hash_u64(hash,
			binding->view.texture.opaque);
		for (component = 0; component < 2; ++component)
			hash = te4_renderer_hash_u32(hash,
				te4_renderer_float_bits(
					binding->view.uv_scale[component]));
		for (component = 0; component < 2; ++component)
			hash = te4_renderer_hash_u32(hash,
				te4_renderer_float_bits(
					binding->view.uv_bias[component]));
		hash = te4_renderer_hash_u32(hash, binding->sampler.min_filter);
		hash = te4_renderer_hash_u32(hash, binding->sampler.mag_filter);
		hash = te4_renderer_hash_u32(hash, binding->sampler.address_u);
		hash = te4_renderer_hash_u32(hash, binding->sampler.address_v);
		hash = te4_renderer_hash_u32(hash, binding->sampler.address_w);
	}
	return hash;
}

static void te4_renderer_trace_append(char *buffer, size_t capacity,
	size_t offset, const char *text, size_t text_length)
{
	size_t available;
	size_t copied;

	if (!buffer || capacity == 0 || offset >= capacity - 1) return;
	available = capacity - 1 - offset;
	copied = text_length < available ? text_length : available;
	memcpy(buffer + offset, text, copied);
	buffer[offset + copied] = '\0';
}

size_t te4_renderer_command_stream_trace(
	const te4_renderer_command_stream *stream,
	char *buffer,
	size_t buffer_capacity)
{
	char line[384];
	size_t required = 0;
	size_t index;

	if (buffer && buffer_capacity) buffer[0] = '\0';
	if (!stream) return 0;
	for (index = 0; index < stream->count; ++index) {
		const te4_renderer_command *command = &stream->commands[index];
		int length;

		if (command->type == TE4_RENDERER_COMMAND_CLEAR) {
			const te4_renderer_clear_desc *clear =
				&command->payload.clear;
			length = snprintf(line, sizeof(line),
				"%llu clear color=%u:%08x,%08x,%08x,%08x "
				"depth=%u:%08x\n",
				(unsigned long long)command->sequence,
				(unsigned int)clear->clear_color,
				te4_renderer_float_bits(clear->color.r),
				te4_renderer_float_bits(clear->color.g),
				te4_renderer_float_bits(clear->color.b),
				te4_renderer_float_bits(clear->color.a),
				(unsigned int)clear->clear_depth,
				te4_renderer_float_bits(clear->depth));
		} else if (command->type == TE4_RENDERER_COMMAND_UPLOAD_TEXTURE) {
			const te4_renderer_texture_upload_command *upload =
				&command->payload.upload_texture;
			length = snprintf(line, sizeof(line),
				"%llu upload-texture texture=%016llx "
				"region=%u,%u,%u:%ux%ux%u format=%u "
				"row=%zu slice=%zu bytes=%zu:%016llx\n",
				(unsigned long long)command->sequence,
				(unsigned long long)upload->texture.opaque,
				(unsigned int)upload->region.x,
				(unsigned int)upload->region.y,
				(unsigned int)upload->region.z,
				(unsigned int)upload->region.width,
				(unsigned int)upload->region.height,
				(unsigned int)upload->region.depth,
				(unsigned int)upload->source_format,
				upload->row_pitch, upload->slice_pitch,
				upload->byte_count,
				(unsigned long long)te4_renderer_texture_upload_hash(upload));
		} else if (command->type ==
			TE4_RENDERER_COMMAND_READBACK_TEXTURE) {
			const te4_renderer_texture_readback_command *readback =
				&command->payload.readback_texture;
			length = snprintf(line, sizeof(line),
				"%llu readback-texture texture=%016llx "
				"region=%u,%u,%u:%ux%ux%u format=%u "
				"row=%zu slice=%zu bytes=%zu\n",
				(unsigned long long)command->sequence,
				(unsigned long long)readback->texture.opaque,
				(unsigned int)readback->region.x,
				(unsigned int)readback->region.y,
				(unsigned int)readback->region.z,
				(unsigned int)readback->region.width,
				(unsigned int)readback->region.height,
				(unsigned int)readback->region.depth,
				(unsigned int)readback->destination_format,
					readback->row_pitch, readback->slice_pitch,
					readback->byte_count);
		} else if (command->type ==
			TE4_RENDERER_COMMAND_READBACK_WINDOW) {
			const te4_renderer_window_readback_command *readback =
				&command->payload.readback_window;
			length = snprintf(line, sizeof(line),
				"%llu readback-window source=%u target=%ux%u "
				"region=%u,%u:%ux%u format=%u row=%zu bytes=%zu\n",
				(unsigned long long)command->sequence,
				(unsigned int)readback->source,
				(unsigned int)readback->target_width,
				(unsigned int)readback->target_height,
				(unsigned int)readback->region.x,
				(unsigned int)readback->region.y,
				(unsigned int)readback->region.width,
				(unsigned int)readback->region.height,
				(unsigned int)readback->destination_format,
				readback->row_pitch, readback->byte_count);
		} else if (command->type == TE4_RENDERER_COMMAND_BEGIN_PASS) {
			const te4_renderer_pass_desc *pass =
				&command->payload.begin_pass;
			length = snprintf(line, sizeof(line),
				"%llu begin-pass target=%016llx extent=%ux%u "
				"color=%u/%u:%08x,%08x,%08x,%08x "
				"depth=%u/%u:%08x\n",
				(unsigned long long)command->sequence,
				(unsigned long long)pass->target.opaque,
				(unsigned int)pass->extent.width,
				(unsigned int)pass->extent.height,
				(unsigned int)pass->color_load,
				(unsigned int)pass->color_store,
				te4_renderer_float_bits(pass->clear_color.r),
				te4_renderer_float_bits(pass->clear_color.g),
				te4_renderer_float_bits(pass->clear_color.b),
				te4_renderer_float_bits(pass->clear_color.a),
				(unsigned int)pass->depth_load,
				(unsigned int)pass->depth_store,
				te4_renderer_float_bits(pass->clear_depth));
		} else if (command->type == TE4_RENDERER_COMMAND_END_PASS) {
			length = snprintf(line, sizeof(line),
				"%llu end-pass target=%016llx\n",
				(unsigned long long)command->sequence,
				(unsigned long long)
					command->payload.end_pass_target.opaque);
		} else if (command->type == TE4_RENDERER_COMMAND_DRAW_INDEXED) {
			const te4_renderer_draw_command *draw = &command->payload.draw;
			length = snprintf(line, sizeof(line),
				"%llu draw-indexed target=%016llx pipeline=%016llx "
				"vertices=%u:%016llx "
				"indices=%u:%016llx state=%ux%u:%016llx "
				"bindings=%u:%016llx shader=%016llx\n",
				(unsigned long long)command->sequence,
				(unsigned long long)draw->target.opaque,
				(unsigned long long)draw->pipeline.opaque,
				(unsigned int)draw->vertex_count,
				(unsigned long long)te4_renderer_draw_vertex_hash(draw),
				(unsigned int)draw->index_count,
				(unsigned long long)te4_renderer_draw_index_hash(draw),
				(unsigned int)draw->state.target_extent.width,
				(unsigned int)draw->state.target_extent.height,
				(unsigned long long)te4_renderer_draw_state_hash(draw),
				(unsigned int)draw->texture_binding_count,
				(unsigned long long)te4_renderer_draw_binding_hash(draw),
				(unsigned long long)
					te4_renderer_shader_draw_payload_hash(
						draw->shader_payload));
		} else {
			length = snprintf(line, sizeof(line), "%llu unknown=%u\n",
				(unsigned long long)command->sequence,
				(unsigned int)command->type);
		}
		if (length < 0) continue;
		te4_renderer_trace_append(buffer, buffer_capacity, required,
			line, (size_t)length < sizeof(line)
				? (size_t)length : sizeof(line) - 1);
		required += (size_t)length;
	}
	return required;
}
