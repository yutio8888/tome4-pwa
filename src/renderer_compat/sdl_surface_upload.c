#include "renderer_compat/sdl_surface_upload.h"

#include <limits.h>
#include <stdint.h>
#include <stdio.h>

static te4_renderer_status te4_renderer_compat_surface_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "SDL Surface upload failed");
	return status;
}

static te4_renderer_bool te4_renderer_compat_direct_surface_format(
	const SDL_Surface *surface,
	te4_renderer_pixel_format *out_format)
{
	if (!surface || surface->format == SDL_PIXELFORMAT_UNKNOWN || !out_format)
		return TE4_RENDERER_FALSE;
	if (surface->format == SDL_PIXELFORMAT_RGBA32) {
		*out_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
		return TE4_RENDERER_TRUE;
	}
	if (surface->format == SDL_PIXELFORMAT_BGRA32) {
		*out_format = TE4_RENDERER_PIXEL_BGRA8_UNORM;
		return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

typedef te4_renderer_status (*te4_renderer_compat_surface_consumer)(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *pixels,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error);

static te4_renderer_status te4_renderer_compat_consume_surface(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface *surface,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_compat_surface_consumer consumer,
	te4_renderer_error *error)
{
	SDL_Surface *source = surface;
	SDL_Surface *converted = NULL;
	te4_renderer_legacy_surface_pixels pixels;
	te4_renderer_pixel_format source_format;
	te4_renderer_status status;
	int locked = 0;

	if (error) error->message[0] = '\0';
	if (!mirror || !userdata_identity || !consumer || !surface ||
		surface->format == SDL_PIXELFORMAT_UNKNOWN || surface->w <= 0 || surface->h <= 0)
		return te4_renderer_compat_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"mirror, userdata, and a non-empty SDL Surface are required");
	if (!te4_renderer_compat_direct_surface_format(surface, &source_format)) {
		converted = SDL_ConvertSurface(surface, SDL_PIXELFORMAT_RGBA32);
		if (!converted)
			return te4_renderer_compat_surface_error(error,
				TE4_RENDERER_OUT_OF_MEMORY, SDL_GetError());
		source = converted;
		source_format = TE4_RENDERER_PIXEL_RGBA8_UNORM;
	}
	if (source->pitch <= 0 ||
		(size_t)source->pitch > SIZE_MAX / (size_t)source->h) {
		status = te4_renderer_compat_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"SDL Surface pitch or height overflows an upload snapshot");
		goto cleanup;
	}
	if (SDL_MUSTLOCK(source)) {
		if (!SDL_LockSurface(source)) {
			status = te4_renderer_compat_surface_error(error,
				TE4_RENDERER_INVALID_STATE, SDL_GetError());
			goto cleanup;
		}
		locked = 1;
	}
	if (!source->pixels) {
		status = te4_renderer_compat_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"SDL Surface has no readable pixel storage");
		goto cleanup;
	}
	pixels.width = (uint32_t)source->w;
	pixels.height = (uint32_t)source->h;
	pixels.format = source_format;
	pixels.row_pitch = (size_t)source->pitch;
	pixels.pixels = source->pixels;
	pixels.byte_count = (size_t)source->pitch * (size_t)source->h;
	status = consumer(mirror, userdata_identity, allocation_width,
		allocation_height, &pixels, sampler, error);

cleanup:
	if (locked) SDL_UnlockSurface(source);
	if (converted) SDL_DestroySurface(converted);
	return status;
}

static te4_renderer_status te4_renderer_compat_create_consumer(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *pixels,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_surface_mirror_create_texture(mirror,
		userdata_identity, allocation_width, allocation_height, pixels,
		sampler, error);
}

static te4_renderer_status te4_renderer_compat_update_consumer(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_legacy_surface_pixels *pixels,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	(void)allocation_width;
	(void)allocation_height;
	(void)sampler;
	return te4_renderer_legacy_surface_mirror_update_texture(mirror,
		userdata_identity, pixels, error);
}

te4_renderer_status te4_renderer_compat_create_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface *surface,
	uint32_t allocation_width,
	uint32_t allocation_height,
	const te4_renderer_sampler_key *sampler,
	te4_renderer_error *error)
{
	return te4_renderer_compat_consume_surface(mirror, userdata_identity,
		surface, allocation_width, allocation_height, sampler,
		te4_renderer_compat_create_consumer, error);
}

te4_renderer_status te4_renderer_compat_update_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface *surface,
	te4_renderer_error *error)
{
	return te4_renderer_compat_consume_surface(mirror, userdata_identity,
		surface, 0, 0, NULL, te4_renderer_compat_update_consumer, error);
}

te4_renderer_status te4_renderer_compat_readback_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	SDL_Surface **out_surface,
	te4_renderer_error *error)
{
	te4_renderer_legacy_surface_view view;
	te4_renderer_status status;
	SDL_Surface *surface;
	size_t byte_count;
	int locked = 0;

	if (error) error->message[0] = '\0';
	if (out_surface) *out_surface = NULL;
	if (!mirror || !userdata_identity || !out_surface)
		return te4_renderer_compat_surface_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"mirror, userdata, and Surface output are required");
	if (!te4_renderer_legacy_surface_mirror_lookup(mirror,
			userdata_identity, &view))
		return te4_renderer_compat_surface_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy Texture has no backend-neutral companion");
	if (view.allocation_width > INT_MAX || view.allocation_height > INT_MAX)
		return te4_renderer_compat_surface_error(error,
			TE4_RENDERER_UNSUPPORTED,
			"legacy Texture allocation exceeds SDL Surface limits");

	surface = SDL_CreateSurface(
		(int)view.allocation_width, (int)view.allocation_height,
		SDL_PIXELFORMAT_BGRA32);
	if (!surface)
		return te4_renderer_compat_surface_error(error,
			TE4_RENDERER_OUT_OF_MEMORY, SDL_GetError());
	if (surface->pitch <= 0 ||
		(size_t)surface->pitch > SIZE_MAX / (size_t)surface->h) {
		status = te4_renderer_compat_surface_error(error,
			TE4_RENDERER_INVALID_STATE,
			"SDL readback Surface pitch overflows its allocation");
		goto cleanup;
	}
	if (SDL_MUSTLOCK(surface)) {
		if (!SDL_LockSurface(surface)) {
			status = te4_renderer_compat_surface_error(error,
				TE4_RENDERER_INVALID_STATE, SDL_GetError());
			goto cleanup;
		}
		locked = 1;
	}
	byte_count = (size_t)surface->pitch * (size_t)surface->h;
	status = te4_renderer_legacy_surface_mirror_readback_texture(mirror,
		userdata_identity, TE4_RENDERER_PIXEL_BGRA8_UNORM,
		(size_t)surface->pitch, surface->pixels, byte_count, error);
	if (locked) {
		SDL_UnlockSurface(surface);
		locked = 0;
	}
	if (status != TE4_RENDERER_OK) goto cleanup;
	*out_surface = surface;
	return TE4_RENDERER_OK;

cleanup:
	if (locked) SDL_UnlockSurface(surface);
	SDL_DestroySurface(surface);
	return status;
}

te4_renderer_status te4_renderer_compat_release_surface_texture(
	te4_renderer_legacy_surface_mirror *mirror,
	const void *userdata_identity,
	te4_renderer_error *error)
{
	return te4_renderer_legacy_surface_mirror_remove(mirror,
		userdata_identity, error);
}
