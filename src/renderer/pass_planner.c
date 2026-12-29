#include "renderer/pass_planner.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct te4_renderer_pass_plan {
	te4_renderer_planned_segment *segments;
	size_t count;
	size_t capacity;
};

static te4_renderer_status te4_renderer_pass_plan_reserve(
	te4_renderer_pass_plan *plan,
	size_t required)
{
	te4_renderer_planned_segment *segments;
	size_t capacity;

	if (required <= plan->capacity) return TE4_RENDERER_OK;
	capacity = plan->capacity ? plan->capacity : 8u;
	while (capacity < required) {
		if (capacity > SIZE_MAX / 2u)
			return TE4_RENDERER_OUT_OF_MEMORY;
		capacity *= 2u;
	}
	if (capacity > SIZE_MAX / sizeof(*segments))
		return TE4_RENDERER_OUT_OF_MEMORY;
	segments = (te4_renderer_planned_segment *)realloc(plan->segments,
		capacity * sizeof(*segments));
	if (!segments) return TE4_RENDERER_OUT_OF_MEMORY;
	plan->segments = segments;
	plan->capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_pass_plan_append(
	te4_renderer_pass_plan *plan,
	const te4_renderer_planned_segment *segment)
{
	te4_renderer_status status = te4_renderer_pass_plan_reserve(plan,
		plan->count + 1u);

	if (status != TE4_RENDERER_OK) return status;
	plan->segments[plan->count++] = *segment;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_extent_equal(
	te4_renderer_extent_2d left,
	te4_renderer_extent_2d right)
{
	return left.width == right.width && left.height == right.height;
}

static te4_renderer_bool te4_renderer_window_target_snapshot_validate(
	const te4_renderer_window_target_snapshot *snapshot)
{
	return snapshot && snapshot->generation != 0u &&
		snapshot->extent.width != 0u && snapshot->extent.height != 0u &&
		te4_renderer_target_signature_validate(&snapshot->signature);
}

static te4_renderer_status te4_renderer_pass_plan_explicit_render(
	te4_renderer_pass_plan *plan,
	const te4_renderer_command_stream *source,
	size_t *cursor,
	const te4_renderer_window_target_snapshot *window_target)
{
	const te4_renderer_command *begin = te4_renderer_command_stream_at(source,
		*cursor);
	te4_renderer_planned_segment segment;
	size_t index = *cursor + 1u;
	size_t count = te4_renderer_command_stream_count(source);
	te4_renderer_status status;

	if (!begin || begin->type != TE4_RENDERER_COMMAND_BEGIN_PASS)
		return TE4_RENDERER_INVALID_STATE;
	if (te4_renderer_handle_is_null(begin->payload.begin_pass.target) &&
		!te4_renderer_extent_equal(begin->payload.begin_pass.extent,
			window_target->extent))
		return TE4_RENDERER_INVALID_STATE;
	while (index < count) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(source, index);

		if (!command) return TE4_RENDERER_INVALID_STATE;
		if (command->type == TE4_RENDERER_COMMAND_END_PASS) {
			if (!te4_renderer_handle_equal(
				command->payload.end_pass_target,
				begin->payload.begin_pass.target))
				return TE4_RENDERER_INVALID_STATE;
			break;
		}
		if (command->type != TE4_RENDERER_COMMAND_DRAW_INDEXED ||
			!te4_renderer_handle_equal(command->payload.draw.target,
				begin->payload.begin_pass.target) ||
			!te4_renderer_extent_equal(
				command->payload.draw.state.target_extent,
				begin->payload.begin_pass.extent))
			return TE4_RENDERER_INVALID_STATE;
		++index;
	}
	if (index == count) return TE4_RENDERER_INVALID_STATE;

	memset(&segment, 0, sizeof(segment));
	segment.type = TE4_RENDERER_PLANNED_RENDER;
	segment.source_begin = *cursor;
	segment.source_end = index + 1u;
	segment.command_begin = *cursor + 1u;
	segment.command_end = index;
	segment.render_pass = begin->payload.begin_pass;
	status = te4_renderer_pass_plan_append(plan, &segment);
	if (status != TE4_RENDERER_OK) return status;
	*cursor = segment.source_end;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_pass_plan_window_render(
	te4_renderer_pass_plan *plan,
	const te4_renderer_command_stream *source,
	size_t *cursor,
	const te4_renderer_window_target_snapshot *window_target)
{
	te4_renderer_planned_segment segment;
	te4_renderer_extent_2d extent = { 0u, 0u };
	size_t index = *cursor;
	size_t count = te4_renderer_command_stream_count(source);
	te4_renderer_status status;

	memset(&segment, 0, sizeof(segment));
	segment.type = TE4_RENDERER_PLANNED_RENDER;
	segment.source_begin = index;
	segment.synthesized_window_pass = TE4_RENDERER_TRUE;
	segment.render_pass.target = te4_renderer_null_handle();
	segment.render_pass.color_load = TE4_RENDERER_LOAD;
	segment.render_pass.color_store = TE4_RENDERER_STORE;
	segment.render_pass.depth_load = window_target->signature.has_depth ?
		TE4_RENDERER_LOAD : TE4_RENDERER_DONT_CARE;
	segment.render_pass.depth_store = window_target->signature.has_depth ?
		TE4_RENDERER_STORE : TE4_RENDERER_DISCARD;
	segment.render_pass.clear_depth = 1.0f;

	while (index < count) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(source, index);
		const te4_renderer_clear_desc *clear;

		if (!command || command->type != TE4_RENDERER_COMMAND_CLEAR)
			break;
		clear = &command->payload.clear;
		if (clear->clear_color) {
			segment.render_pass.color_load = TE4_RENDERER_CLEAR;
			segment.render_pass.clear_color = clear->color;
		}
		if (clear->clear_depth && window_target->signature.has_depth) {
			segment.render_pass.depth_load = TE4_RENDERER_CLEAR;
			segment.render_pass.clear_depth = clear->depth;
		}
		++index;
	}
	segment.command_begin = index;
	while (index < count) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(source, index);
		te4_renderer_extent_2d draw_extent;

		if (!command || command->type != TE4_RENDERER_COMMAND_DRAW_INDEXED)
			break;
		if (!te4_renderer_handle_is_null(command->payload.draw.target))
			return TE4_RENDERER_INVALID_STATE;
		draw_extent = command->payload.draw.state.target_extent;
		if (draw_extent.width == 0u || draw_extent.height == 0u)
			return TE4_RENDERER_INVALID_STATE;
		if (!te4_renderer_extent_equal(draw_extent,
			window_target->extent))
			return TE4_RENDERER_INVALID_STATE;
		if (extent.width == 0u) {
			extent = draw_extent;
		} else if (!te4_renderer_extent_equal(extent, draw_extent)) {
			return TE4_RENDERER_INVALID_STATE;
		}
		++index;
	}
	segment.command_end = index;
	segment.source_end = index;
	if (extent.width == 0u) extent = window_target->extent;
	if (extent.width == 0u || extent.height == 0u ||
		segment.source_end == segment.source_begin)
		return TE4_RENDERER_INVALID_STATE;
	segment.render_pass.extent = extent;
	status = te4_renderer_pass_plan_append(plan, &segment);
	if (status != TE4_RENDERER_OK) return status;
	*cursor = segment.source_end;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_pass_plan_linear_segment(
	te4_renderer_pass_plan *plan,
	const te4_renderer_command_stream *source,
	size_t *cursor,
	te4_renderer_planned_segment_type type,
	const te4_renderer_window_target_snapshot *window_target)
{
	te4_renderer_planned_segment segment;
	size_t index = *cursor;
	size_t count = te4_renderer_command_stream_count(source);
	te4_renderer_status status;

	while (index < count) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(source, index);
		te4_renderer_bool matches = TE4_RENDERER_FALSE;

		if (!command) return TE4_RENDERER_INVALID_STATE;
		if (type == TE4_RENDERER_PLANNED_COPY)
			matches = command->type == TE4_RENDERER_COMMAND_UPLOAD_TEXTURE;
		else
			matches = command->type == TE4_RENDERER_COMMAND_READBACK_TEXTURE ||
				command->type == TE4_RENDERER_COMMAND_READBACK_WINDOW;
		if (!matches) break;
		if (command->type == TE4_RENDERER_COMMAND_READBACK_WINDOW &&
			(command->payload.readback_window.target_width !=
				window_target->extent.width ||
			 command->payload.readback_window.target_height !=
				window_target->extent.height))
			return TE4_RENDERER_INVALID_STATE;
		++index;
	}
	if (index == *cursor) return TE4_RENDERER_INVALID_STATE;
	memset(&segment, 0, sizeof(segment));
	segment.type = type;
	segment.source_begin = *cursor;
	segment.source_end = index;
	segment.command_begin = *cursor;
	segment.command_end = index;
	status = te4_renderer_pass_plan_append(plan, &segment);
	if (status != TE4_RENDERER_OK) return status;
	*cursor = index;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_pass_plan_create(
	te4_renderer_pass_plan **out_plan)
{
	if (!out_plan) return TE4_RENDERER_INVALID_ARGUMENT;
	*out_plan = (te4_renderer_pass_plan *)calloc(1, sizeof(**out_plan));
	return *out_plan ? TE4_RENDERER_OK : TE4_RENDERER_OUT_OF_MEMORY;
}

void te4_renderer_pass_plan_destroy(te4_renderer_pass_plan *plan)
{
	if (!plan) return;
	free(plan->segments);
	free(plan);
}

void te4_renderer_pass_plan_reset(te4_renderer_pass_plan *plan)
{
	if (plan) plan->count = 0u;
}

te4_renderer_status te4_renderer_pass_plan_compile(
	te4_renderer_pass_plan *plan,
	const te4_renderer_command_stream *source,
	size_t first_command,
	const te4_renderer_window_target_snapshot *window_target)
{
	size_t cursor;
	size_t count;

	if (!plan) return TE4_RENDERER_INVALID_ARGUMENT;
	plan->count = 0u;
	if (!source ||
		!te4_renderer_window_target_snapshot_validate(window_target))
		return TE4_RENDERER_INVALID_ARGUMENT;
	count = te4_renderer_command_stream_count(source);
	if (first_command > count) return TE4_RENDERER_INVALID_ARGUMENT;
	cursor = first_command;
	while (cursor < count) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(source, cursor);
		te4_renderer_status status;

		if (!command) return TE4_RENDERER_INVALID_STATE;
		switch (command->type) {
		case TE4_RENDERER_COMMAND_CLEAR:
		case TE4_RENDERER_COMMAND_DRAW_INDEXED:
			status = te4_renderer_pass_plan_window_render(plan, source,
				&cursor, window_target);
			break;
		case TE4_RENDERER_COMMAND_BEGIN_PASS:
			status = te4_renderer_pass_plan_explicit_render(plan, source,
				&cursor, window_target);
			break;
		case TE4_RENDERER_COMMAND_UPLOAD_TEXTURE:
			status = te4_renderer_pass_plan_linear_segment(plan, source,
				&cursor, TE4_RENDERER_PLANNED_COPY, window_target);
			break;
		case TE4_RENDERER_COMMAND_READBACK_TEXTURE:
		case TE4_RENDERER_COMMAND_READBACK_WINDOW:
			status = te4_renderer_pass_plan_linear_segment(plan, source,
				&cursor, TE4_RENDERER_PLANNED_READBACK, window_target);
			break;
		case TE4_RENDERER_COMMAND_END_PASS:
		default:
			status = TE4_RENDERER_INVALID_STATE;
			break;
		}
		if (status != TE4_RENDERER_OK) {
			plan->count = 0u;
			return status;
		}
	}
	return TE4_RENDERER_OK;
}

size_t te4_renderer_pass_plan_count(const te4_renderer_pass_plan *plan)
{
	return plan ? plan->count : 0u;
}

const te4_renderer_planned_segment *te4_renderer_pass_plan_at(
	const te4_renderer_pass_plan *plan,
	size_t index)
{
	if (!plan || index >= plan->count) return NULL;
	return &plan->segments[index];
}

size_t te4_renderer_pass_plan_trace(const te4_renderer_pass_plan *plan,
	char *buffer,
	size_t buffer_capacity)
{
	size_t index;

	if (buffer && buffer_capacity) buffer[0] = '\0';
	if (!plan) return 0u;
	for (index = 0u; index < plan->count; ++index) {
		char marker = plan->segments[index].type ==
			TE4_RENDERER_PLANNED_RENDER ? 'R' :
			(plan->segments[index].type == TE4_RENDERER_PLANNED_COPY ?
				'C' : 'O');

		if (buffer && index + 1u < buffer_capacity)
			buffer[index] = marker;
	}
	if (buffer && buffer_capacity) {
		size_t terminator = plan->count < buffer_capacity ?
			plan->count : buffer_capacity - 1u;
		buffer[terminator] = '\0';
	}
	return plan->count;
}
