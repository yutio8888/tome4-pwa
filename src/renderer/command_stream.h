#ifndef TE4_RENDERER_COMMAND_STREAM_H
#define TE4_RENDERER_COMMAND_STREAM_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/renderer.h"
#include "renderer/renderer_draw.h"
#include "renderer/render_target.h"
#include "renderer/resource.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_command_type {
	TE4_RENDERER_COMMAND_CLEAR = 1,
	TE4_RENDERER_COMMAND_UPLOAD_TEXTURE,
	TE4_RENDERER_COMMAND_READBACK_TEXTURE,
	TE4_RENDERER_COMMAND_READBACK_WINDOW,
	TE4_RENDERER_COMMAND_BEGIN_PASS,
	TE4_RENDERER_COMMAND_END_PASS,
	TE4_RENDERER_COMMAND_DRAW_INDEXED
} te4_renderer_command_type;

typedef struct te4_renderer_texture_upload_command {
	te4_renderer_handle texture;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format source_format;
	size_t row_pitch;
	size_t slice_pitch;
	uint8_t *pixels;
	size_t byte_count;
} te4_renderer_texture_upload_command;

typedef struct te4_renderer_texture_readback_command {
	te4_renderer_handle texture;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format destination_format;
	size_t row_pitch;
	size_t slice_pitch;
	uint8_t *pixels;
	size_t byte_count;
} te4_renderer_texture_readback_command;

typedef struct te4_renderer_window_readback_command {
	te4_renderer_window_readback_source source;
	uint32_t target_width;
	uint32_t target_height;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format destination_format;
	size_t row_pitch;
	uint8_t *pixels;
	size_t byte_count;
} te4_renderer_window_readback_command;

typedef struct te4_renderer_draw_command {
	te4_renderer_handle target;
	te4_renderer_handle pipeline;
	te4_renderer_shader_draw_payload *shader_payload;
	te4_renderer_vertex_2d *vertices;
	uint32_t vertex_count;
	uint16_t *indices;
	uint32_t index_count;
	te4_renderer_draw_state state;
	uint32_t texture_binding_count;
	te4_renderer_texture_binding
		texture_bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
} te4_renderer_draw_command;

typedef struct te4_renderer_command {
	uint64_t sequence;
	te4_renderer_command_type type;
	union {
		te4_renderer_clear_desc clear;
		te4_renderer_texture_upload_command upload_texture;
		te4_renderer_texture_readback_command readback_texture;
		te4_renderer_window_readback_command readback_window;
		te4_renderer_pass_desc begin_pass;
		te4_renderer_handle end_pass_target;
		te4_renderer_draw_command draw;
	} payload;
} te4_renderer_command;

typedef struct te4_renderer_command_stream te4_renderer_command_stream;

te4_renderer_status te4_renderer_command_stream_create(
	te4_renderer_command_stream **out_stream);
void te4_renderer_command_stream_destroy(
	te4_renderer_command_stream *stream,
	uint64_t retire_after_completion);
void te4_renderer_command_stream_reset(
	te4_renderer_command_stream *stream,
	uint64_t retire_after_completion);
/* Bound table is not owned and must outlive every queued command. */
te4_renderer_status te4_renderer_command_stream_bind_resources(
	te4_renderer_command_stream *stream,
	te4_renderer_resource_table *resources);

te4_renderer_status te4_renderer_command_stream_append_clear(
	te4_renderer_command_stream *stream,
	const te4_renderer_clear_desc *clear);
te4_renderer_status te4_renderer_command_stream_append_upload_texture(
	te4_renderer_command_stream *stream,
	const te4_renderer_texture_upload_desc *upload,
	size_t required_bytes);
te4_renderer_status te4_renderer_command_stream_append_readback_texture(
	te4_renderer_command_stream *stream,
	const te4_renderer_texture_readback_desc *readback,
	size_t required_bytes,
	size_t *out_command_index);
te4_renderer_status te4_renderer_command_stream_append_readback_window(
	te4_renderer_command_stream *stream,
	const te4_renderer_window_readback_desc *readback,
	size_t required_bytes,
	size_t *out_command_index);
te4_renderer_status te4_renderer_command_stream_append_begin_pass(
	te4_renderer_command_stream *stream,
	const te4_renderer_pass_desc *pass);
te4_renderer_status te4_renderer_command_stream_append_end_pass(
	te4_renderer_command_stream *stream,
	te4_renderer_handle target);
te4_renderer_status te4_renderer_command_stream_append_draw_indexed(
	te4_renderer_command_stream *stream,
	const te4_renderer_draw_desc *draw);
size_t te4_renderer_command_stream_count(
	const te4_renderer_command_stream *stream);
const te4_renderer_command *te4_renderer_command_stream_at(
	const te4_renderer_command_stream *stream,
	size_t index);

/* Returns the full trace length excluding the terminating null byte. */
size_t te4_renderer_command_stream_trace(
	const te4_renderer_command_stream *stream,
	char *buffer,
	size_t buffer_capacity);

#ifdef __cplusplus
}
#endif

#endif
