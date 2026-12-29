#ifndef TE4_RENDERER_COMPAT_LEGACY_SURFACE_MIRROR_H
#define TE4_RENDERER_COMPAT_LEGACY_SURFACE_MIRROR_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/texture.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Transitional state for the legacy Lua gl{texture} facade. It is deliberately
 * owned per RendererContext and lives only in the compatibility frontend; the
 * Graphics Core never sees a backend-native texture name or a legacy
 * userdata identity.
 */
typedef struct te4_renderer_legacy_surface_mirror
	te4_renderer_legacy_surface_mirror;

typedef struct te4_renderer_legacy_surface_pixels {
	uint32_t width;
	uint32_t height;
	te4_renderer_pixel_format format;
	size_t row_pitch;
	const void *pixels;
	size_t byte_count;
} te4_renderer_legacy_surface_pixels;

/* The native noise facade historically uploads tightly interpreted RGB8
 * bytes. The compatibility frontend converts that CPU snapshot to the
 * Graphics Core's canonical RGBA8 volume before the producer releases it. */
typedef struct te4_renderer_legacy_rgb8_volume_pixels {
	uint32_t width;
	uint32_t height;
	uint32_t depth;
	size_t row_pitch;
	size_t slice_pitch;
	const void *pixels;
	size_t byte_count;
} te4_renderer_legacy_rgb8_volume_pixels;

typedef struct te4_renderer_legacy_surface_view {
	te4_renderer_texture_view view;
	te4_renderer_sampler_key sampler;
	te4_renderer_texture_dimension dimension;
	uint32_t content_width;
	uint32_t content_height;
	uint32_t content_depth;
	uint32_t allocation_width;
	uint32_t allocation_height;
	uint32_t allocation_depth;
} te4_renderer_legacy_surface_view;

te4_renderer_status te4_renderer_legacy_surface_mirror_create(
	te4_renderer_context *context,
	te4_renderer_legacy_surface_mirror **out_mirror,
	te4_renderer_error *error);
void te4_renderer_legacy_surface_mirror_destroy(
	te4_renderer_legacy_surface_mirror *mirror);

te4_renderer_status te4_renderer_legacy_surface_mirror_create_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *source,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_surface_mirror_create_rgb8_volume(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	const te4_renderer_legacy_rgb8_volume_pixels *source,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error);
/*
 * Transfers one live Texture reference into the compatibility mirror. On
 * success the mirror owns that reference; on failure ownership stays with the
 * caller. The Texture must belong to the mirror's RendererContext.
 */
te4_renderer_status te4_renderer_legacy_surface_mirror_adopt_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_handle texture,
	uint32_t content_width,
	uint32_t content_height,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_surface_mirror_update_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	const te4_renderer_legacy_surface_pixels *source,
	te4_renderer_error *error);
/*
 * Synchronously reads the full allocation of a mirrored legacy Texture.
 * TE4_RENDERER_UNSUPPORTED means the userdata has no companion Texture and
 * the legacy facade may use its unchanged backend-specific fallback.
 */
te4_renderer_status te4_renderer_legacy_surface_mirror_readback_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_pixel_format destination_format,
	size_t row_pitch,
	void *pixels,
	size_t byte_count,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_surface_mirror_remove(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_error *error);

te4_renderer_bool te4_renderer_legacy_surface_mirror_lookup(
	const te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	te4_renderer_legacy_surface_view *out_view);
/*
 * A direct legacy Texture:bind exposes the complete native allocation rather
 * than the content-scaled view used by high-level quad helpers. This query
 * derives that allocation-space identity binding without changing the mirror
 * record or leaking the legacy userdata identity into Graphics Core.
 */
te4_renderer_bool
te4_renderer_legacy_surface_mirror_lookup_allocation_binding(
	const te4_renderer_legacy_surface_mirror *mirror,
	const void *owner_identity,
	uint32_t logical_unit,
	te4_renderer_texture_dimension expected_dimension,
	te4_renderer_texture_binding *out_binding);
size_t te4_renderer_legacy_surface_mirror_count(
	const te4_renderer_legacy_surface_mirror *mirror);

#ifdef __cplusplus
}
#endif

#endif
