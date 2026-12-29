#ifndef TE4_RENDERER_RENDERER_BACKEND_H
#define TE4_RENDERER_RENDERER_BACKEND_H

#include <stdint.h>

#include "renderer/pipeline.h"
#include "renderer/render_target.h"
#include "renderer/renderer.h"
#include "renderer/renderer_draw.h"
#include "renderer/resource.h"
#include "renderer/shader.h"
#include "renderer/texture.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_RENDERER_BACKEND_ABI_VERSION 12u

typedef struct te4_renderer_backend_frame_desc {
	uint64_t logical_sequence;
	uint64_t submission_serial;
	te4_renderer_bool present;
	te4_renderer_bool observation;
	te4_renderer_window_target_snapshot window_target;
} te4_renderer_backend_frame_desc;

/*
 * Interface for backend implementations and platform bootstrap only.
 * Lua and high-level draw producers include renderer.h, never this header.
 */
typedef struct te4_renderer_backend_vtable {
	uint32_t abi_version;
	const char *name;
	te4_renderer_status (*create)(
		const te4_renderer_context_desc *desc,
		void *user_data,
		void **out_backend_state,
		te4_renderer_error *error);
	void (*destroy)(void *backend_state);
	te4_renderer_status (*window_target_snapshot)(
		void *backend_state,
		te4_renderer_window_target_snapshot *out_snapshot,
		te4_renderer_error *error);
	te4_renderer_status (*query_info)(
		void *backend_state,
		te4_renderer_backend_info *out_info,
		te4_renderer_error *error);
	te4_renderer_status (*begin_frame)(
		void *backend_state,
		const te4_renderer_backend_frame_desc *frame,
		te4_renderer_error *error);
	/* Cancels a begun frame only when Core has executed no backend work. */
	te4_renderer_status (*abort_frame)(
		void *backend_state,
		te4_renderer_error *error);
	/* Transitional ABI slot. Core PassPlanner folds implicit ClearCommand
	 * values into render-pass load actions and does not dispatch this callback. */
	te4_renderer_status (*clear)(
		void *backend_state,
		const te4_renderer_clear_desc *clear,
		te4_renderer_error *error);
	te4_renderer_status (*create_texture)(
		void *backend_state,
		te4_renderer_handle handle,
		const te4_renderer_texture_desc *desc,
		te4_renderer_error *error);
	te4_renderer_status (*upload_texture)(
		void *backend_state,
		const te4_renderer_texture_upload_desc *upload,
		te4_renderer_error *error);
	te4_renderer_status (*readback_texture)(
		void *backend_state,
		const te4_renderer_texture_readback_desc *readback,
		te4_renderer_error *error);
	te4_renderer_status (*readback_window)(
		void *backend_state,
		const te4_renderer_window_readback_desc *readback,
		te4_renderer_error *error);
	te4_renderer_status (*create_render_target)(
		void *backend_state,
		te4_renderer_handle handle,
		const te4_renderer_render_target_info *info,
		te4_renderer_error *error);
	te4_renderer_status (*create_shader_program)(
		void *backend_state,
		te4_renderer_handle handle,
		const te4_renderer_shader_program_artifact *artifact,
		te4_renderer_error *error);
	/* PIPELINE_REJECTED requires a healthy device and a custom program.
	 * Core alone decides whether this particular draw may degrade. */
	te4_renderer_status (*create_pipeline)(
		void *backend_state,
		te4_renderer_handle handle,
		const te4_renderer_pipeline_key *key,
		te4_renderer_error *error);
	void (*destroy_resource)(
		void *backend_state,
		te4_renderer_handle handle,
		te4_renderer_resource_kind kind);
	te4_renderer_status (*draw_indexed)(
		void *backend_state,
		const te4_renderer_draw_desc *draw,
		te4_renderer_error *error);
	te4_renderer_status (*begin_pass)(
		void *backend_state,
		const te4_renderer_pass_desc *pass,
		te4_renderer_error *error);
	te4_renderer_status (*end_pass)(
		void *backend_state,
		te4_renderer_error *error);
	te4_renderer_status (*end_frame)(
		void *backend_state,
		te4_renderer_error *error);
	uint64_t (*completed_serial)(void *backend_state);
	uint32_t (*get_max_texture_size)(void *backend_state);
} te4_renderer_backend_vtable;

typedef struct te4_renderer_backend_desc {
	const te4_renderer_backend_vtable *vtable;
	void *user_data;
} te4_renderer_backend_desc;

te4_renderer_status te4_renderer_context_create_for_backend(
	const te4_renderer_context_desc *desc,
	const te4_renderer_backend_desc *backend,
	te4_renderer_context **out_context,
	te4_renderer_error *error);

void te4_renderer_error_set(te4_renderer_error *error,
	const char *message);

#ifdef __cplusplus
}
#endif

#endif
