#ifndef TE4_RENDERER_PASS_PLANNER_H
#define TE4_RENDERER_PASS_PLANNER_H

#include <stddef.h>

#include "renderer/command_stream.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum te4_renderer_planned_segment_type {
	TE4_RENDERER_PLANNED_RENDER = 1,
	TE4_RENDERER_PLANNED_COPY,
	TE4_RENDERER_PLANNED_READBACK
} te4_renderer_planned_segment_type;

/*
 * A plan borrows one immutable CommandStream. All ranges are half-open command
 * indices in that source stream. Render commands exclude the source
 * BeginPass/EndPass pair and any implicit window Clear commands folded into
 * the planned pass load operations.
 */
typedef struct te4_renderer_planned_segment {
	te4_renderer_planned_segment_type type;
	size_t source_begin;
	size_t source_end;
	size_t command_begin;
	size_t command_end;
	te4_renderer_bool synthesized_window_pass;
	te4_renderer_pass_desc render_pass;
} te4_renderer_planned_segment;

typedef struct te4_renderer_pass_plan te4_renderer_pass_plan;

te4_renderer_status te4_renderer_pass_plan_create(
	te4_renderer_pass_plan **out_plan);
void te4_renderer_pass_plan_destroy(te4_renderer_pass_plan *plan);
void te4_renderer_pass_plan_reset(te4_renderer_pass_plan *plan);

/*
 * Compiles source[first_command..count) without copying command payloads.
 * Every null-target pass, DrawCommand and WindowReadbackCommand must match the
 * one frame-frozen window_target snapshot.
 */
te4_renderer_status te4_renderer_pass_plan_compile(
	te4_renderer_pass_plan *plan,
	const te4_renderer_command_stream *source,
	size_t first_command,
	const te4_renderer_window_target_snapshot *window_target);

size_t te4_renderer_pass_plan_count(const te4_renderer_pass_plan *plan);
const te4_renderer_planned_segment *te4_renderer_pass_plan_at(
	const te4_renderer_pass_plan *plan,
	size_t index);

/* Returns the full trace length excluding the terminating null byte. */
size_t te4_renderer_pass_plan_trace(const te4_renderer_pass_plan *plan,
	char *buffer,
	size_t buffer_capacity);

#ifdef __cplusplus
}
#endif

#endif
