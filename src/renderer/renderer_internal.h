#ifndef TE4_RENDERER_RENDERER_INTERNAL_H
#define TE4_RENDERER_RENDERER_INTERNAL_H

#include <stddef.h>
#include <stdint.h>

#include "renderer/renderer.h"

/* Renderer Core helpers; public callers must treat handle.opaque as opaque. */
te4_renderer_handle te4_renderer_handle_from_parts(uint32_t slot,
	uint32_t generation);
uint32_t te4_renderer_handle_slot(te4_renderer_handle handle);
uint32_t te4_renderer_handle_generation(te4_renderer_handle handle);

/* Test/diagnostic visibility only; compatibility producers must not branch on it. */
size_t te4_renderer_context_debug_executed_command_count(
	const te4_renderer_context *context);

#endif
