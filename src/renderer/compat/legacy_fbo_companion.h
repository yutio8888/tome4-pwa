#ifndef TE4_RENDERER_COMPAT_LEGACY_FBO_COMPANION_H
#define TE4_RENDERER_COMPAT_LEGACY_FBO_COMPANION_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/render_target.h"

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Per-RendererContext transitional ownership for legacy gl{fbo} userdata.
 * The userdata identity is used only as a compatibility lookup key. Renderer
 * Core receives opaque Texture/RenderTarget handles and never a native FBO.
 * Registration alone does not make the companion's pixels authoritative:
 * the legacy facade may mark the target resolved only when every producer in
 * that use-scope is known to submit Renderer commands.
 */
typedef struct te4_renderer_legacy_fbo_companion
	te4_renderer_legacy_fbo_companion;

typedef struct te4_renderer_legacy_fbo_view {
	te4_renderer_handle target;
	te4_renderer_texture_binding color;
	uint32_t width;
	uint32_t height;
	/* Valid only after a complete, fully resolved compatibility scope. */
	te4_renderer_bool authoritative;
} te4_renderer_legacy_fbo_view;

te4_renderer_status te4_renderer_legacy_fbo_companion_create(
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion **out_companion,
	te4_renderer_error *error);
void te4_renderer_legacy_fbo_companion_destroy(
	te4_renderer_legacy_fbo_companion *companion);

/* The first compatibility profile supports exactly one RGBA8 color target. */
te4_renderer_status te4_renderer_legacy_fbo_companion_add(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	uint32_t width,
	uint32_t height,
	uint32_t attachment_count,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_fbo_companion_remove(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_error *error);

te4_renderer_bool te4_renderer_legacy_fbo_companion_lookup(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_legacy_fbo_view *out_view);
te4_renderer_status te4_renderer_legacy_fbo_companion_set_authoritative(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	te4_renderer_bool authoritative,
	te4_renderer_error *error);
te4_renderer_bool te4_renderer_legacy_fbo_companion_is_authoritative(
	const te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity);
size_t te4_renderer_legacy_fbo_companion_count(
	const te4_renderer_legacy_fbo_companion *companion);

/*
 * Legacy shaders may sample an FBO attachment with arbitrary OpenGL texture
 * coordinates rather than through the engine's canonical TextureView.  An
 * authoritative attachment is therefore materialized, on demand, into a
 * vertically flipped identity-view alias.  The alias is cached for the
 * attachment's current content generation and invalidated whenever authority
 * is cleared or recommitted.  The returned binding is an ordinary opaque
 * TextureBinding; no native FBO or backend texture identity crosses this
 * compatibility boundary.
 *
 * The caller must finish every other FALLBACK preflight before invoking this
 * function: a stale alias may append a small Replace pass to the active frame.
 */
te4_renderer_status
te4_renderer_legacy_fbo_companion_prepare_sampling_binding(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	uint32_t logical_unit,
	te4_renderer_texture_binding *out_binding,
	te4_renderer_error *error);

/*
 * Synchronously reads the complete authoritative color attachment in the
 * engine's top-left RGBA8 row order. A registered but non-authoritative
 * companion returns UNSUPPORTED without submitting a partial observation, so
 * the legacy facade can use its unchanged native shadow as the whole fallback.
 */
te4_renderer_status te4_renderer_legacy_fbo_companion_readback_rgba8(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	void *pixels,
	size_t row_pitch,
	size_t byte_count,
	te4_renderer_error *error);

/*
 * Proven facade subset for later Lua wiring. A child target may be pushed
 * only once. Its matching end must name the actual parent identity, or NULL
 * for a top-level FBO, before Renderer Core mutates the logical pass stack.
 */
te4_renderer_status te4_renderer_legacy_fbo_companion_begin(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	const te4_renderer_color *clear_color,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_fbo_companion_end(
	te4_renderer_legacy_fbo_companion *companion,
	const void *owner_identity,
	const void *expected_parent_identity,
	te4_renderer_error *error);
size_t te4_renderer_legacy_fbo_companion_stack_depth(
	const te4_renderer_legacy_fbo_companion *companion);
te4_renderer_bool te4_renderer_legacy_fbo_companion_target_is_active(
	const te4_renderer_legacy_fbo_companion *companion,
	te4_renderer_handle target);

#ifdef __cplusplus
}
#endif

#endif
