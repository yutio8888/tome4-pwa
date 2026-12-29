#ifndef TE4_RENDERER_RENDER_TARGET_H
#define TE4_RENDERER_RENDER_TARGET_H

#include "renderer/renderer_draw.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_load_op {
	TE4_RENDERER_LOAD = 1,
	TE4_RENDERER_CLEAR,
	TE4_RENDERER_DONT_CARE
} te4_renderer_load_op;

typedef enum te4_renderer_store_op {
	TE4_RENDERER_STORE = 1,
	TE4_RENDERER_DISCARD
} te4_renderer_store_op;

typedef struct te4_renderer_render_target_desc {
	te4_renderer_handle color_texture;
	te4_renderer_handle depth_texture;
} te4_renderer_render_target_desc;

/* Immutable descriptor resolved by Renderer Core for backend creation. */
typedef struct te4_renderer_render_target_info {
	te4_renderer_render_target_desc attachments;
	te4_renderer_extent_2d extent;
	te4_renderer_target_signature signature;
} te4_renderer_render_target_info;

typedef struct te4_renderer_pass_desc {
	/* Null selects the window target; non-null selects a RenderTarget. */
	te4_renderer_handle target;
	te4_renderer_extent_2d extent;
	te4_renderer_load_op color_load;
	te4_renderer_store_op color_store;
	te4_renderer_color clear_color;
	te4_renderer_load_op depth_load;
	te4_renderer_store_op depth_store;
	float clear_depth;
} te4_renderer_pass_desc;

te4_renderer_status te4_renderer_context_create_render_target(
	te4_renderer_context *context,
	const te4_renderer_render_target_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_target,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_destroy_render_target(
	te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_render_target_info(
	const te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_render_target_info *out_info);

/*
 * Beginning a different target while a logical pass is active suspends the
 * parent with STORE. Ending the child resumes that parent with LOAD. A target
 * already present anywhere on the logical pass stack cannot be pushed again.
 */
te4_renderer_status te4_renderer_context_begin_pass(
	te4_renderer_context *context,
	const te4_renderer_pass_desc *pass,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_end_pass(
	te4_renderer_context *context,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
