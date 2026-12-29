#ifndef TE4_RENDERER_SDL_COMPAT_SURFACE_UPLOAD_H
#define TE4_RENDERER_SDL_COMPAT_SURFACE_UPLOAD_H

#include "tSDL.h"

#include "renderer/compat/legacy_surface_mirror.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * SDL2-only compatibility facade. Common RGBA32/BGRA32 surfaces retain their
 * row pitch; other formats are converted to canonical RGBA32 before the
 * mirror snapshots them into a backend-neutral UploadCommand.
 */
te4_renderer_status te4_renderer_compat_create_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface *surface,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_compat_update_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface *surface,
	te4_renderer_error *error);
/*
 * Returns an owning BGRA32 SDL Surface for mirrored Texture userdata.
 * TE4_RENDERER_UNSUPPORTED is the explicit signal to keep the legacy path.
 */
te4_renderer_status te4_renderer_compat_readback_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface **out_surface,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_compat_release_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
