#ifndef TE4_RENDERER_RESOURCE_H
#define TE4_RENDERER_RESOURCE_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/renderer.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_resource_kind {
	TE4_RENDERER_RESOURCE_TEXTURE = 1,
	TE4_RENDERER_RESOURCE_BUFFER,
	TE4_RENDERER_RESOURCE_SAMPLER,
	TE4_RENDERER_RESOURCE_SHADER_PROGRAM,
	TE4_RENDERER_RESOURCE_PIPELINE,
	TE4_RENDERER_RESOURCE_RENDER_TARGET
} te4_renderer_resource_kind;

typedef struct te4_renderer_resource_table te4_renderer_resource_table;

typedef void (*te4_renderer_resource_retire_fn)(
	te4_renderer_handle handle,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	void *user_data);

te4_renderer_status te4_renderer_resource_table_create(
	te4_renderer_resource_retire_fn retire,
	void *user_data,
	te4_renderer_resource_table **out_table);

/* Caller must make the backend idle before forcing table destruction. */
void te4_renderer_resource_table_destroy(
	te4_renderer_resource_table *table);

te4_renderer_status te4_renderer_resource_create(
	te4_renderer_resource_table *table,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	te4_renderer_handle *out_handle);
te4_renderer_status te4_renderer_resource_create_with_metadata(
	te4_renderer_resource_table *table,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	const void *metadata,
	size_t metadata_size,
	te4_renderer_handle *out_handle);
/* Aborts a newly allocated, unpublished resource without backend retirement. */
te4_renderer_status te4_renderer_resource_cancel_create(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle);
te4_renderer_status te4_renderer_resource_retain(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle);
/* Consumes the single producer/owner reference created with the handle. */
te4_renderer_status te4_renderer_resource_release_owner(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	uint64_t retire_after_completion);
/* Internal dependency/command release; does not track producer ownership. */
te4_renderer_status te4_renderer_resource_release(
	te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	uint64_t retire_after_completion);

size_t te4_renderer_resource_collect(
	te4_renderer_resource_table *table,
	uint64_t completed_serial);
size_t te4_renderer_resource_pending_count(
	const te4_renderer_resource_table *table);
te4_renderer_bool te4_renderer_resource_is_live(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle);
/* Returns zero once the producer reference is consumed, even while internal
 * references keep the resource alive for already-recorded work/dependencies. */
te4_renderer_resource_kind te4_renderer_resource_kind_of(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle);
uint32_t te4_renderer_resource_ref_count(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle);
const char *te4_renderer_resource_debug_label(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle);
const void *te4_renderer_resource_metadata(
	const te4_renderer_resource_table *table,
	te4_renderer_handle handle,
	size_t *out_size);

#ifdef __cplusplus
}
#endif

#endif
