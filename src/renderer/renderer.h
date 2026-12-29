#ifndef TE4_RENDERER_RENDERER_H
#define TE4_RENDERER_RENDERER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TE4_RENDERER_ERROR_CAPACITY 256
#define TE4_RENDERER_BACKEND_INFO_CAPACITY 128
#define TE4_RENDERER_FALSE ((te4_renderer_bool)0)
#define TE4_RENDERER_TRUE ((te4_renderer_bool)1)

typedef uint8_t te4_renderer_bool;

/* Public engine handle. Its encoding is private to Renderer Core. */
typedef struct te4_renderer_handle {
	uint64_t opaque;
} te4_renderer_handle;

typedef struct te4_renderer_context te4_renderer_context;

typedef enum te4_renderer_status {
	TE4_RENDERER_OK = 0,
	TE4_RENDERER_INVALID_ARGUMENT,
	TE4_RENDERER_INVALID_HANDLE,
	TE4_RENDERER_INVALID_STATE,
	TE4_RENDERER_OUT_OF_MEMORY,
	TE4_RENDERER_TARGET_CHANGED,
	TE4_RENDERER_BACKEND_FAILURE,
	TE4_RENDERER_UNSUPPORTED,
	TE4_RENDERER_DEVICE_LOST,
	TE4_RENDERER_PIPELINE_REJECTED
} te4_renderer_status;

typedef struct te4_renderer_error {
	char message[TE4_RENDERER_ERROR_CAPACITY];
} te4_renderer_error;

typedef struct te4_renderer_context_desc {
	const char *debug_label;
} te4_renderer_context_desc;

typedef struct te4_renderer_backend_info {
	char api[TE4_RENDERER_BACKEND_INFO_CAPACITY];
	char api_version[TE4_RENDERER_BACKEND_INFO_CAPACITY];
	char vendor[TE4_RENDERER_BACKEND_INFO_CAPACITY];
	char device[TE4_RENDERER_BACKEND_INFO_CAPACITY];
	char driver[TE4_RENDERER_BACKEND_INFO_CAPACITY];
} te4_renderer_backend_info;

typedef struct te4_renderer_frame_desc {
	uint64_t sequence;
	te4_renderer_bool present;
} te4_renderer_frame_desc;

typedef struct te4_renderer_color {
	float r;
	float g;
	float b;
	float a;
} te4_renderer_color;

typedef struct te4_renderer_clear_desc {
	te4_renderer_bool clear_color;
	te4_renderer_color color;
	te4_renderer_bool clear_depth;
	float depth;
} te4_renderer_clear_desc;

const char *te4_renderer_status_name(te4_renderer_status status);

te4_renderer_handle te4_renderer_null_handle(void);
te4_renderer_bool te4_renderer_handle_is_null(te4_renderer_handle handle);
te4_renderer_bool te4_renderer_handle_equal(te4_renderer_handle left,
	te4_renderer_handle right);

struct te4_renderer_pipeline_desc;
/* Only degradable custom draws may consume a pre-draw rejection. */
te4_renderer_status te4_renderer_optional_custom_pipeline_create(
	te4_renderer_context *context,
	const struct te4_renderer_pipeline_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error);
uint64_t te4_renderer_particle_pipeline_suppressions(
	const te4_renderer_context *context);

const char *te4_renderer_context_backend_name(
	const te4_renderer_context *context);
const char *te4_renderer_context_debug_label(
	const te4_renderer_context *context);
te4_renderer_status te4_renderer_context_query_backend_info(
	const te4_renderer_context *context,
	te4_renderer_backend_info *out_info,
	te4_renderer_error *error);
uint32_t te4_renderer_context_max_texture_size(
	const te4_renderer_context *context);
te4_renderer_bool te4_renderer_context_is_frame_active(
	const te4_renderer_context *context);
te4_renderer_bool te4_renderer_context_is_failed(
	const te4_renderer_context *context);

/* Propagate resource/backend faults from compatibility preflight. Returns
 * the input status unchanged. Validation errors leave the context usable. */
te4_renderer_status te4_renderer_context_record_failure(
	te4_renderer_context *context, te4_renderer_status status);

te4_renderer_status te4_renderer_context_begin_frame(
	te4_renderer_context *context,
	const te4_renderer_frame_desc *frame,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_clear(
	te4_renderer_context *context,
	const te4_renderer_clear_desc *clear,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_flush(
	te4_renderer_context *context,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_context_end_frame(
	te4_renderer_context *context,
	te4_renderer_error *error);
void te4_renderer_context_destroy(te4_renderer_context *context);

#ifdef __cplusplus
}
#endif

#endif
