#include "renderer/compat/legacy_fbo_scope.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct te4_renderer_legacy_fbo_scope_frame {
	const void *owner_identity;
	te4_renderer_legacy_fbo_scope_disposition disposition;
	te4_renderer_bool unsupported;
	uint32_t pending_native_twins;
	uint32_t mirrored_draw_count;
	uint32_t native_draw_count;
	uint32_t unsupported_event_count;
	char first_unsupported[128];
} te4_renderer_legacy_fbo_scope_frame;

struct te4_renderer_legacy_fbo_scope_resolver {
	te4_renderer_context *context;
	te4_renderer_legacy_fbo_companion *companion;
	te4_renderer_legacy_fbo_scope_frame *stack;
	size_t stack_count;
	size_t stack_capacity;
	unsigned skipped_draw_warnings;
};

static te4_renderer_status te4_renderer_legacy_fbo_scope_error(
	te4_renderer_error *error,
	te4_renderer_status status,
	const char *message)
{
	if (error)
		snprintf(error->message, sizeof(error->message), "%s",
			message ? message : "legacy FBO scope resolver failure");
	return status;
}

static te4_renderer_status te4_renderer_legacy_fbo_scope_reserve(
	te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	te4_renderer_legacy_fbo_scope_frame *stack;
	size_t capacity;

	if (resolver->stack_count < resolver->stack_capacity)
		return TE4_RENDERER_OK;
	capacity = resolver->stack_capacity ?
		resolver->stack_capacity * 2u : 4u;
	if (capacity < resolver->stack_capacity ||
		capacity > SIZE_MAX / sizeof(*stack))
		return TE4_RENDERER_OUT_OF_MEMORY;
	stack = (te4_renderer_legacy_fbo_scope_frame *)realloc(
		resolver->stack, capacity * sizeof(*stack));
	if (!stack) return TE4_RENDERER_OUT_OF_MEMORY;
	resolver->stack = stack;
	resolver->stack_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_legacy_fbo_scope_frame *
te4_renderer_legacy_fbo_scope_top(
	te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	return resolver && resolver->stack_count ?
		&resolver->stack[resolver->stack_count - 1u] : NULL;
}

static const te4_renderer_legacy_fbo_scope_frame *
te4_renderer_legacy_fbo_scope_top_const(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	return resolver && resolver->stack_count ?
		&resolver->stack[resolver->stack_count - 1u] : NULL;
}

static void te4_renderer_legacy_fbo_scope_poison(
	te4_renderer_legacy_fbo_scope_frame *frame,
	const char *reason)
{
	if (!frame) return;
	frame->unsupported = TE4_RENDERER_TRUE;
	if (frame->unsupported_event_count != UINT32_MAX)
		++frame->unsupported_event_count;
	if (frame->first_unsupported[0] == '\0')
		snprintf(frame->first_unsupported,
			sizeof(frame->first_unsupported), "%s",
			reason && reason[0] ? reason : "unsupported legacy FBO producer");
}

static te4_renderer_bool te4_renderer_legacy_fbo_scope_identity_active(
	const te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity)
{
	size_t index;

	for (index = 0; resolver && index < resolver->stack_count; ++index) {
		if (resolver->stack[index].owner_identity == owner_identity)
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static void te4_renderer_legacy_fbo_scope_poison_active_identity(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity,
	const char *reason)
{
	size_t index;

	for (index = 0; resolver && index < resolver->stack_count; ++index) {
		if (resolver->stack[index].owner_identity == owner_identity)
			te4_renderer_legacy_fbo_scope_poison(&resolver->stack[index],
				reason);
	}
}

static const void *te4_renderer_legacy_fbo_scope_candidate_parent(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	size_t index;

	if (!resolver) return NULL;
	index = resolver->stack_count;
	while (index != 0) {
		--index;
		if (resolver->stack[index].disposition ==
			TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE)
			return resolver->stack[index].owner_identity;
	}
	return NULL;
}

te4_renderer_status te4_renderer_legacy_fbo_scope_resolver_create(
	te4_renderer_context *context,
	te4_renderer_legacy_fbo_companion *companion,
	te4_renderer_legacy_fbo_scope_resolver **out_resolver,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_scope_resolver *resolver;

	if (error) error->message[0] = '\0';
	if (out_resolver) *out_resolver = NULL;
	if (!context || !companion || !out_resolver)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"context, FBO companion, and resolver output are required");
	resolver = (te4_renderer_legacy_fbo_scope_resolver *)calloc(1,
		sizeof(*resolver));
	if (!resolver)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_OUT_OF_MEMORY,
			"unable to allocate the legacy FBO scope resolver");
	resolver->context = context;
	resolver->companion = companion;
	*out_resolver = resolver;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_fbo_scope_resolver_destroy(
	te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	if (!resolver) return;
	free(resolver->stack);
	free(resolver);
}

te4_renderer_status te4_renderer_legacy_fbo_scope_begin(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity,
	const te4_renderer_color *clear_color,
	te4_renderer_legacy_fbo_scope_disposition *out_disposition,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_scope_frame frame;
	te4_renderer_legacy_fbo_view view;
	te4_renderer_status status;
	te4_renderer_bool can_candidate;
	te4_renderer_bool has_companion;
	te4_renderer_bool identity_active;

	if (error) error->message[0] = '\0';
	if (out_disposition)
		*out_disposition = TE4_RENDERER_LEGACY_FBO_SCOPE_LEGACY_ONLY;
	if (!resolver || !owner_identity || !clear_color || !out_disposition)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolver, FBO identity, clear color, and output are required");
	status = te4_renderer_legacy_fbo_scope_reserve(resolver);
	if (status != TE4_RENDERER_OK)
		return te4_renderer_legacy_fbo_scope_error(error, status,
			"unable to grow the legacy FBO scope stack");

	memset(&frame, 0, sizeof(frame));
	frame.owner_identity = owner_identity;
	frame.disposition = TE4_RENDERER_LEGACY_FBO_SCOPE_LEGACY_ONLY;
	has_companion = te4_renderer_legacy_fbo_companion_lookup(
		resolver->companion, owner_identity, &view);
	identity_active = te4_renderer_legacy_fbo_scope_identity_active(resolver,
		owner_identity);
	if (identity_active)
		te4_renderer_legacy_fbo_scope_poison_active_identity(resolver,
			owner_identity,
			"recursive native scope writes the same FBO target");
	can_candidate = te4_renderer_context_is_frame_active(resolver->context) &&
		has_companion && !identity_active;
	if (has_companion)
		(void)te4_renderer_legacy_fbo_companion_set_authoritative(
			resolver->companion, owner_identity, TE4_RENDERER_FALSE, NULL);
	if (can_candidate) {
		status = te4_renderer_legacy_fbo_companion_begin(
			resolver->companion, owner_identity, clear_color, error);
		if (status == TE4_RENDERER_OK) {
			frame.disposition =
				TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE;
		} else if (status == TE4_RENDERER_UNSUPPORTED ||
			status == TE4_RENDERER_INVALID_STATE ||
			status == TE4_RENDERER_INVALID_HANDLE) {
			if (error) error->message[0] = '\0';
			te4_renderer_legacy_fbo_scope_poison(&frame,
				"companion target could not enter the current pass stack");
		} else {
			return status;
		}
	} else {
		te4_renderer_legacy_fbo_scope_poison(&frame,
			te4_renderer_context_is_frame_active(resolver->context) ?
			"FBO has no eligible companion or recursively re-enters a target" :
			"FBO scope began outside an active Renderer frame");
	}
	resolver->stack[resolver->stack_count++] = frame;
	*out_disposition = frame.disposition;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_fbo_scope_end(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const void *owner_identity,
	const void *expected_parent_identity,
	te4_renderer_legacy_fbo_scope_result *out_result,
	te4_renderer_error *error)
{
	te4_renderer_legacy_fbo_scope_frame *frame;
	const void *actual_parent;
	const void *candidate_parent;
	te4_renderer_status status;
	te4_renderer_bool authoritative;

	if (error) error->message[0] = '\0';
	if (out_result) memset(out_result, 0, sizeof(*out_result));
	if (!resolver || !owner_identity || !out_result)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_INVALID_ARGUMENT,
			"resolver, FBO identity, and scope result are required");
	frame = te4_renderer_legacy_fbo_scope_top(resolver);
	if (!frame || frame->owner_identity != owner_identity)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO scope end does not match the active scope");
	actual_parent = resolver->stack_count > 1u ?
		resolver->stack[resolver->stack_count - 2u].owner_identity : NULL;
	if (actual_parent != expected_parent_identity)
		return te4_renderer_legacy_fbo_scope_error(error,
			TE4_RENDERER_INVALID_STATE,
			"legacy FBO scope parent does not match the caller restore target");
	if (frame->pending_native_twins != 0)
		te4_renderer_legacy_fbo_scope_poison(frame,
			"a mirrored draw had no matching native fallback draw");

	if (frame->disposition == TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE) {
		/* Exclude the current frame while locating the companion-stack parent. */
		--resolver->stack_count;
		candidate_parent =
			te4_renderer_legacy_fbo_scope_candidate_parent(resolver);
		++resolver->stack_count;
		status = te4_renderer_legacy_fbo_companion_end(
			resolver->companion, owner_identity, candidate_parent, error);
		if (status != TE4_RENDERER_OK) return status;
		status = te4_renderer_context_flush(resolver->context, error);
		if (status != TE4_RENDERER_OK) return status;
	}
	authoritative = frame->disposition ==
		TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE && !frame->unsupported;
	status = te4_renderer_legacy_fbo_companion_set_authoritative(
		resolver->companion, owner_identity, authoritative, error);
	if (status != TE4_RENDERER_OK && status != TE4_RENDERER_UNSUPPORTED)
		return status;

	out_result->disposition = frame->disposition;
	out_result->authoritative = authoritative;
	out_result->mirrored_draw_count = frame->mirrored_draw_count;
	out_result->native_draw_count = frame->native_draw_count;
	out_result->unsupported_event_count = frame->unsupported_event_count;
	memcpy(out_result->first_unsupported, frame->first_unsupported,
		sizeof(out_result->first_unsupported));
	--resolver->stack_count;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_legacy_fbo_scope_note_resolved_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	return te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(
		resolver, 1u);
}

te4_renderer_status te4_renderer_legacy_fbo_scope_note_resolved_draw_twins(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	uint32_t native_twin_count)
{
	te4_renderer_legacy_fbo_scope_frame *frame =
		te4_renderer_legacy_fbo_scope_top(resolver);

	if (native_twin_count == 0u) return TE4_RENDERER_INVALID_ARGUMENT;
	if (!frame || frame->disposition !=
		TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE || frame->unsupported)
		return TE4_RENDERER_INVALID_STATE;
	if (frame->pending_native_twins != 0u) {
		te4_renderer_legacy_fbo_scope_poison(frame,
			"a resolved draw interrupted an unfinished native twin sequence");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (native_twin_count > UINT32_MAX - frame->pending_native_twins ||
		frame->mirrored_draw_count == UINT32_MAX) {
		te4_renderer_legacy_fbo_scope_poison(frame,
			"legacy FBO scope draw counters overflowed");
		return TE4_RENDERER_UNSUPPORTED;
	}
	frame->pending_native_twins += native_twin_count;
	++frame->mirrored_draw_count;
	return TE4_RENDERER_OK;
}

void te4_renderer_legacy_fbo_scope_note_native_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	te4_renderer_legacy_fbo_scope_frame *frame =
		te4_renderer_legacy_fbo_scope_top(resolver);

	if (!frame) return;
	if (frame->native_draw_count != UINT32_MAX)
		++frame->native_draw_count;
	else
		te4_renderer_legacy_fbo_scope_poison(frame,
			"legacy FBO native draw counter overflowed");
	if (frame->pending_native_twins != 0) {
		--frame->pending_native_twins;
		return;
	}
	te4_renderer_legacy_fbo_scope_poison(frame,
		"native draw was not mirrored by a resolved Renderer command");
}

void te4_renderer_legacy_fbo_scope_skip_optional_draw(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const char *reason)
{
	if (!te4_renderer_legacy_fbo_scope_top(resolver)) return;
	/* Bound repeated diagnostics for decorations drawn every frame. */
	if (resolver->skipped_draw_warnings >= 8u) return;
	++resolver->skipped_draw_warnings;
	fprintf(stderr, "[RENDERER][FBO] warning: skipped optional draw: %s%s\n",
		reason ? reason : "unsupported state",
		resolver->skipped_draw_warnings == 8u ? " (further warnings suppressed)" : "");
}

void te4_renderer_legacy_fbo_scope_mark_unsupported(
	te4_renderer_legacy_fbo_scope_resolver *resolver,
	const char *reason)
{
	te4_renderer_legacy_fbo_scope_poison(
		te4_renderer_legacy_fbo_scope_top(resolver), reason);
}

te4_renderer_bool te4_renderer_legacy_fbo_scope_accepts_resolved_draw(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	const te4_renderer_legacy_fbo_scope_frame *frame =
		te4_renderer_legacy_fbo_scope_top_const(resolver);

	return frame && frame->disposition ==
		TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE && !frame->unsupported;
}

te4_renderer_bool te4_renderer_legacy_fbo_scope_current_view(
	const te4_renderer_legacy_fbo_scope_resolver *resolver,
	te4_renderer_legacy_fbo_view *out_view)
{
	const te4_renderer_legacy_fbo_scope_frame *frame =
		te4_renderer_legacy_fbo_scope_top_const(resolver);

	if (out_view) memset(out_view, 0, sizeof(*out_view));
	if (!frame || !out_view || frame->disposition !=
		TE4_RENDERER_LEGACY_FBO_SCOPE_CANDIDATE)
		return TE4_RENDERER_FALSE;
	return te4_renderer_legacy_fbo_companion_lookup(resolver->companion,
		frame->owner_identity, out_view);
}

const void *te4_renderer_legacy_fbo_scope_current_owner(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	const te4_renderer_legacy_fbo_scope_frame *frame =
		te4_renderer_legacy_fbo_scope_top_const(resolver);

	return frame ? frame->owner_identity : NULL;
}

const void *te4_renderer_legacy_fbo_scope_parent_owner(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	if (!resolver || resolver->stack_count < 2u) return NULL;
	return resolver->stack[resolver->stack_count - 2u].owner_identity;
}

size_t te4_renderer_legacy_fbo_scope_depth(
	const te4_renderer_legacy_fbo_scope_resolver *resolver)
{
	return resolver ? resolver->stack_count : 0;
}
