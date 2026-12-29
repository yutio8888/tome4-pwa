#ifndef TE4_RENDERER_TEXTURE_H
#define TE4_RENDERER_TEXTURE_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/pipeline.h"
#include "renderer/renderer.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_RENDERER_MAX_TEXTURE_BINDINGS 4u

typedef enum te4_renderer_texture_dimension {
	TE4_RENDERER_TEXTURE_2D = 1,
	TE4_RENDERER_TEXTURE_3D
} te4_renderer_texture_dimension;

typedef enum te4_renderer_texture_usage {
	TE4_RENDERER_TEXTURE_USAGE_SAMPLED = 1u << 0,
	TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET = 1u << 1,
	TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET = 1u << 2,
	TE4_RENDERER_TEXTURE_USAGE_TRANSFER_SRC = 1u << 3,
	TE4_RENDERER_TEXTURE_USAGE_TRANSFER_DST = 1u << 4
} te4_renderer_texture_usage;

typedef enum te4_renderer_pixel_format {
	TE4_RENDERER_PIXEL_RGBA8_UNORM = 1,
	TE4_RENDERER_PIXEL_BGRA8_UNORM
} te4_renderer_pixel_format;

typedef enum te4_renderer_filter {
	TE4_RENDERER_FILTER_NEAREST = 1,
	TE4_RENDERER_FILTER_LINEAR
} te4_renderer_filter;

typedef enum te4_renderer_address_mode {
	TE4_RENDERER_ADDRESS_REPEAT = 1,
	TE4_RENDERER_ADDRESS_CLAMP_TO_EDGE
} te4_renderer_address_mode;

typedef struct te4_renderer_texture_desc {
	te4_renderer_texture_dimension dimension;
	uint32_t width;
	uint32_t height;
	uint32_t depth;
	te4_renderer_format format;
	uint32_t usage;
} te4_renderer_texture_desc;

typedef struct te4_renderer_texture_region {
	uint32_t x;
	uint32_t y;
	uint32_t z;
	uint32_t width;
	uint32_t height;
	uint32_t depth;
} te4_renderer_texture_region;

typedef struct te4_renderer_texture_upload_desc {
	te4_renderer_handle texture;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format source_format;
	size_t row_pitch;
	size_t slice_pitch;
	const void *pixels;
	size_t byte_count;
} te4_renderer_texture_upload_desc;

typedef struct te4_renderer_texture_readback_desc {
	te4_renderer_handle texture;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format destination_format;
	size_t row_pitch;
	size_t slice_pitch;
	void *pixels;
	size_t byte_count;
} te4_renderer_texture_readback_desc;

typedef enum te4_renderer_window_readback_source {
	/* The logical window color target used by the current Renderer frame. */
	TE4_RENDERER_WINDOW_READBACK_CURRENT = 0,
	/* The last image completed by a presenting Renderer frame. */
	TE4_RENDERER_WINDOW_READBACK_PRESENTED
} te4_renderer_window_readback_source;

/*
 * Synchronous observation of either the current logical window color target
 * or the last presented image. The region is expressed in top-left target
 * pixels and the returned rows are top-down. target_width/height and source
 * are part of the immutable command snapshot so a resize or later state
 * change cannot silently reinterpret the requested rectangle.
 */
typedef struct te4_renderer_window_readback_desc {
	te4_renderer_window_readback_source source;
	uint32_t target_width;
	uint32_t target_height;
	te4_renderer_texture_region region;
	te4_renderer_pixel_format destination_format;
	size_t row_pitch;
	void *pixels;
	size_t byte_count;
} te4_renderer_window_readback_desc;

typedef struct te4_renderer_sampler_key {
	te4_renderer_filter min_filter;
	te4_renderer_filter mag_filter;
	te4_renderer_address_mode address_u;
	te4_renderer_address_mode address_v;
	te4_renderer_address_mode address_w;
} te4_renderer_sampler_key;

typedef struct te4_renderer_texture_view {
	te4_renderer_handle texture;
	float uv_scale[2];
	float uv_bias[2];
} te4_renderer_texture_view;

typedef struct te4_renderer_texture_binding {
	uint32_t logical_unit;
	te4_renderer_texture_view view;
	te4_renderer_sampler_key sampler;
} te4_renderer_texture_binding;

te4_renderer_status te4_renderer_texture_desc_validate(
	const te4_renderer_texture_desc *desc);
te4_renderer_status te4_renderer_texture_upload_validate(
	const te4_renderer_texture_desc *texture,
	const te4_renderer_texture_upload_desc *upload,
	size_t *out_required_bytes);
te4_renderer_status te4_renderer_texture_readback_validate(
	const te4_renderer_texture_desc *texture,
	const te4_renderer_texture_readback_desc *readback,
	size_t *out_required_bytes);
te4_renderer_status te4_renderer_window_readback_validate(
	const te4_renderer_window_readback_desc *readback,
	size_t *out_required_bytes);
te4_renderer_bool te4_renderer_texture_binding_validate(
	const te4_renderer_texture_binding *binding);

te4_renderer_status te4_renderer_context_create_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error);
/* Returns the immutable backend-neutral descriptor for a live Texture. */
te4_renderer_status te4_renderer_context_get_texture_desc(
	const te4_renderer_context *context,
	te4_renderer_handle texture,
	te4_renderer_texture_desc *out_desc,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_destroy_texture(
	te4_renderer_context *context,
	te4_renderer_handle texture,
	te4_renderer_error *error);
/*
 * Upload bytes are copied at the call site. During an active frame the
 * command keeps its exact position; while idle it is staged before the next
 * frame's commands. The producer may modify or release its source afterwards.
 */
te4_renderer_status te4_renderer_context_upload_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_upload_desc *upload,
	te4_renderer_error *error);
/*
 * Synchronously observes every command recorded before this call. The
 * destination is caller-owned, but a command-owned staging snapshot prevents
 * backend execution from retaining or mutating that pointer after return.
 * An idle context uses an internal non-present observation transaction.
 */
te4_renderer_status te4_renderer_context_readback_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_readback_desc *readback,
	te4_renderer_error *error);
/*
 * Returns the current backend window color-target pixel extent while idle,
 * or the frame-frozen extent while a frame is active.
 */
te4_renderer_status te4_renderer_context_window_target_extent(
	const te4_renderer_context *context,
	uint32_t *out_width,
	uint32_t *out_height,
	te4_renderer_error *error);
/*
 * Synchronously observes all commands before this call without presenting.
 * The destination is caller-owned; command-owned staging is copied only after
 * successful backend completion. An idle context uses an observation frame.
 * PRESENTED is an idle-only source; CURRENT retains the active-frame prefix
 * observation behavior.
 */
te4_renderer_status te4_renderer_context_readback_window(
	te4_renderer_context *context,
	const te4_renderer_window_readback_desc *readback,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
