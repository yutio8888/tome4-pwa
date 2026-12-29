#ifndef TE4_RENDERER_COMPAT_LEGACY_FBO_SCOPE_H
#define TE4_RENDERER_COMPAT_LEGACY_FBO_SCOPE_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/compat/legacy_fbo_companion.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct te4_renderer_legacy_fbo_scope_resolver
	te4_renderer_legacy_fbo_scope_resolver;

typedef enum te4_renderer_legacy_fbo_scope_disposition {
	TE4_RENDERER_LEGACY_FBO_SCOPE_LEGACY_ONLY = 0,
	/*
	 * Renderer commands may be mirrored, but native OpenGL remains the
	 * authoritative fallback until end_scope proves full producer coverage.
	 */
	TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE
} te4_renderer_legacy_fbo_scope_disposition;

typedef struct te4_renderer_legacy_fbo_scope_result {
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_bool authoritative;
	uint32_t mirrored_draw_count;
	uint32_t native_draw_count;
	uint32_t unsupported_event_count;
	char first_unsupported[128];
} te4_renderer_legacy_fbo_scope_result;

/*
 * Compatibility-only transaction tracker. It never exposes a native FBO to
 * Renderer Core. Generic Lua scopes are dual-recorded conservatively: a
 * resolved producer announces one matching native fallback draw, and the
 * centralized legacy draw hook consumes that announcement. Any unmatched
 * native draw (or explicit unsupported event) permanently poisons the current
 * scope, so a partial companion can never become authoritative.
 */
te4_renderer_status te4_renderer_legacy_fbo_scope_resolver_create(
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion *companion,
	te4_renderer_legacy_fbo_scope_resolver **out_resolver,
	te4_renderer_error *error);
void te4_renderer_legacy_fbo_scope_resolver_destroy(
	te4_renderer_legacy_fbo_scope_resolver *resolver);

te4_renderer_status te4_renderer_legacy_fbo_scope_begin(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity,
	const te4_renderer_color *clear_color,
	te4_renderer_legacy_fbo_scope_disposition *out_disposition,
	te4_renderer_error *error);
te4_renderer_status te4_renderer_legacy_fbo_scope_end(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity,
	const void *expected_parent_identity,
	te4_renderer_legacy_fbo_scope_result *out_result,
	te4_renderer_error *error);

/* Announces a mirrored draw immediately before its unchanged native twin. */
te4_renderer_status te4_renderer_legacy_fbo_scope_note_resolved_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver);
/*
 * Some legacy producers split one atomically preflighted Renderer draw into a
 * contiguous sequence of native fallback draws. Reserve that exact sequence
 * before its first native draw; mirrored_draw_count still counts the single
 * Renderer draw, while native_draw_count records every consumed twin.
 */
te4_renderer_status te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	uint32_t native_twin_count);
/* Called once for every legacy native draw while an FBO scope may be active. */
void te4_renderer_legacy_fbo_scope_note_native_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver);
/* Only for optional, unsubmitted draws when native fallback is unavailable. */
void te4_renderer_legacy_fbo_scope_skip_optional_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const char *reason);

void te4_renderer_legacy_fbo_scope_mark_unsupported(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const char *reason);

te4_renderer_bool te4_renderer_legacy_fbo_scope_accepts_resolved_draw(
	const te4_renderer_legacy_fbo_scope_resolver *resolver);
te4_renderer_bool te4_renderer_legacy_fbo_scope_current_view(
	const te4_renderer_legacy_fbo_scope_resolver *resolver,
	te4_renderer_legacy_fbo_view *out_view);
const void *te4_renderer_legacy_fbo_scope_current_owner(
	const te4_renderer_legacy_fbo_scope_resolver *resolver);
const void *te4_renderer_legacy_fbo_scope_parent_owner(
	const te4_renderer_legacy_fbo_scope_resolver *resolver);
size_t te4_renderer_legacy_fbo_scope_depth(
	const te4_renderer_legacy_fbo_scope_resolver *resolver);

#ifdef __cplusplus
}
#endif

#endif
