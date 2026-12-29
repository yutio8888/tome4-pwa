#ifndef TE4_RENDERER_COMPAT_LEGACY_MAP_TARGET_H
#define TE4_RENDERER_COMPAT_LEGACY_MAP_TARGET_H

#include <stddef.h>

#include "renderer/renderer_draw.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_legacy_map_layer {
	te4_renderer_texture_binding texture;
	/* Null selects the built-in textured-color program. A custom layer borrows
	 * its immutable payload for this synchronous helper call; queued commands
	 * retain their own reference. custom_texture_binding_count is 0 or 1. */
	te4_renderer_handle shader_program;
	te4_renderer_shader_draw_payload *shader_payload;
	uint32_t custom_texture_binding_count;
	float u0;
	float v0;
	float u1;
	float v1;
	/* Non-GL map sprites with an independently validated 2D texture. */
	te4_renderer_bool optional_custom_shader;
} te4_renderer_legacy_map_layer;

/*
 * Narrow compatibility producer for mapObjectsToTexture. Every input layer
 * covers the full target and is composited in array order with normal alpha.
 * Layers may select the built-in textured program or a fully resolved custom
 * program/payload snapshot; custom bindings must already match the payload.
 * Request at least one output. Non-NULL pixels request synchronous top-left
 * RGBA8 in caller storage. Otherwise pitches are ignored and the producing
 * pass executes before texture handoff without a GPU readback. When
 * out_texture is non-NULL, success also transfers the live sampled destination
 * Texture reference to the caller; otherwise the helper releases it.
 */
te4_renderer_status te4_renderer_legacy_map_layers_to_rgba(
	te4_renderer_context *context,
	uint32_t width,
	uint32_t height,
	const te4_renderer_legacy_map_layer *layers,
	size_t layer_count,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error);

/*
 * Narrow compatibility producer for Texture:makeOutline. Clears a transient
 * width x height RGBA8 target to transparent (0, 0, 0, 0), draws the tinted
 * shadow quad of source at (offset_x, offset_y), then draws source un-tinted
 * at (0, 0), both using normal alpha blending and the built-in textured
 * program. Output storage and out_texture ownership match
 * te4_renderer_legacy_map_layers_to_rgba.
 */
te4_renderer_status te4_renderer_legacy_texture_outline_to_rgba(
	te4_renderer_context *context,
	uint32_t width,
	uint32_t height,
	const te4_renderer_texture_binding *source,
	float offset_x,
	float offset_y,
	float r,
	float g,
	float b,
	float a,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error);

#ifdef __cplusplus
}
#endif

#endif
