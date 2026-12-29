#ifndef TE4_RENDERER_RENDERER_DRAW_H
#define TE4_RENDERER_RENDERER_DRAW_H

#include <stdint.h>

#include "renderer/geometry.h"
#include "renderer/pipeline.h"
#include "renderer/renderer.h"
#include "renderer/shader.h"
#include "renderer/texture.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_extent_2d {
	uint32_t width;
	uint32_t height;
} te4_renderer_extent_2d;

/*
 * One atomic view of the backend-neutral window color target. A logical
 * frame freezes this value; generation changes whenever extent or signature
 * changes, even if a later target returns to the same dimensions.
 */
typedef struct te4_renderer_window_target_snapshot {
	te4_renderer_extent_2d extent;
	te4_renderer_target_signature signature;
	uint64_t generation;
} te4_renderer_window_target_snapshot;

typedef struct te4_renderer_rect_2d {
	uint32_t x;
	uint32_t y;
	uint32_t width;
	uint32_t height;
} te4_renderer_rect_2d;

typedef struct te4_renderer_matrix4 {
	/* Column-major, mapping object coordinates to canonical clip space. */
	float elements[16];
} te4_renderer_matrix4;

typedef struct te4_renderer_draw_state {
	te4_renderer_extent_2d target_extent;
	te4_renderer_rect_2d viewport;
	float min_depth;
	float max_depth;
	te4_renderer_bool scissor_enabled;
	te4_renderer_rect_2d scissor;
	te4_renderer_matrix4 mvp;
} te4_renderer_draw_state;

typedef struct te4_renderer_draw_desc {
	te4_renderer_handle target;
	te4_renderer_handle pipeline;
	te4_renderer_shader_draw_payload *shader_payload;
	const te4_renderer_vertex_2d *vertices;
	uint32_t vertex_count;
	const uint16_t *indices;
	uint32_t index_count;
	te4_renderer_draw_state state;
	uint32_t texture_binding_count;
	te4_renderer_texture_binding
		texture_bindings[TE4_RENDERER_MAX_TEXTURE_BINDINGS];
} te4_renderer_draw_desc;

void te4_renderer_matrix4_identity(te4_renderer_matrix4 *matrix);
te4_renderer_status te4_renderer_draw_state_2d(
	uint32_t target_width,
	uint32_t target_height,
	te4_renderer_draw_state *out_state);
/*
 * Builds a full-target viewport while projecting an independent engine-logical
 * extent. This is the compatibility form needed when screen_zoom makes Lua
 * coordinates differ from drawable pixels. The optional model matrix is
 * snapshotted into the resulting object-to-canonical MVP.
 */
te4_renderer_status te4_renderer_draw_state_2d_logical(
	uint32_t target_width,
	uint32_t target_height,
	float logical_width,
	float logical_height,
	const te4_renderer_matrix4 *model_matrix,
	te4_renderer_draw_state *out_state);

te4_renderer_status te4_renderer_context_create_pipeline(
	te4_renderer_context *context,
	const te4_renderer_pipeline_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_destroy_pipeline(
	te4_renderer_context *context,
	te4_renderer_handle pipeline,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_draw_indexed(
	te4_renderer_context *context,
	const te4_renderer_draw_desc *draw,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
