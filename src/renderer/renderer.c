#include "renderer/renderer_backend.h"
#include "renderer/command_stream.h"
#include "renderer/pass_planner.h"
#include "renderer/renderer_internal.h"
#include "renderer/renderer_draw.h"
#include "renderer/resource.h"
#include "renderer/shader.h"

#include <stdbool.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef enum te4_renderer_context_state {
	TE4_RENDERER_CONTEXT_IDLE = 0,
	TE4_RENDERER_CONTEXT_FRAME_ACTIVE,
	TE4_RENDERER_CONTEXT_FAILED
} te4_renderer_context_state;

typedef struct te4_renderer_context_render_target {
	te4_renderer_handle target;
	te4_renderer_handle color_texture;
	te4_renderer_handle depth_texture;
} te4_renderer_context_render_target;

typedef struct te4_renderer_context_pipeline_dependency {
	te4_renderer_handle pipeline;
	te4_renderer_handle shader_program;
} te4_renderer_context_pipeline_dependency;

typedef struct te4_renderer_context_shader_program_metadata {
	uint64_t artifact_identity;
	size_t symbol_count;
} te4_renderer_context_shader_program_metadata;

typedef struct te4_renderer_context_suspended_pass {
	te4_renderer_pass_desc resume;
	te4_renderer_target_signature signature;
} te4_renderer_context_suspended_pass;

#define TE4_CUSTOM_REJECTION_CAPACITY 64u

struct te4_renderer_context {
	/* One context owns exactly one device generation. Entries are weak
	 * keys, never references to the rejected program or its payload. */
	te4_renderer_pipeline_key rejected_custom[TE4_CUSTOM_REJECTION_CAPACITY];
	size_t next_rejection;
	size_t rejection_logs;
	uint64_t custom_suppressions;
	te4_renderer_backend_vtable backend;
	void *backend_state;
	char *backend_name;
	char *debug_label;
	te4_renderer_context_state state;
	te4_renderer_command_stream *commands;
	te4_renderer_command_stream *pending_commands;
	te4_renderer_pass_plan *pass_plan;
	te4_renderer_resource_table *resources;
	te4_renderer_context_render_target *render_targets;
	size_t render_target_count;
	size_t render_target_capacity;
	te4_renderer_context_pipeline_dependency *pipeline_dependencies;
	size_t pipeline_dependency_count;
	size_t pipeline_dependency_capacity;
	te4_renderer_context_suspended_pass *suspended_passes;
	size_t suspended_pass_count;
	size_t suspended_pass_capacity;
	size_t command_cursor;
	te4_renderer_window_target_snapshot active_window_target;
	te4_renderer_bool frame_backend_work_started;
	te4_renderer_bool pass_active;
	te4_renderer_handle active_pass_target;
	te4_renderer_extent_2d active_pass_extent;
	te4_renderer_target_signature active_pass_signature;
	te4_renderer_pass_desc active_pass_desc;
	uint64_t next_submission_serial;
	uint64_t active_submission_serial;
	uint64_t last_submission_serial;
};

static te4_renderer_status te4_renderer_context_execute_commands(
	te4_renderer_context *context,
	te4_renderer_error *error);
static void te4_renderer_context_clear_active_pass(
	te4_renderer_context *context);

static void te4_renderer_error_clear(te4_renderer_error *error)
{
	if (error) error->message[0] = '\0';
}

void te4_renderer_error_set(te4_renderer_error *error,
	const char *message)
{
	if (!error) return;
	snprintf(error->message, sizeof(error->message), "%s",
		message ? message : "");
}

static void te4_renderer_error_set_if_empty(te4_renderer_error *error,
	const char *message)
{
	if (error && error->message[0] == '\0')
		te4_renderer_error_set(error, message);
}

static char *te4_renderer_copy_string(const char *source)
{
	size_t length;
	char *copy;

	if (!source) return NULL;
	length = strlen(source);
	copy = (char *)malloc(length + 1);
	if (!copy) return NULL;
	memcpy(copy, source, length + 1);
	return copy;
}

static te4_renderer_status te4_renderer_context_copy_pending_commands(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	size_t index;

	for (index = 0;
		index < te4_renderer_command_stream_count(context->pending_commands);
		++index) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(context->pending_commands, index);
		const te4_renderer_texture_upload_command *snapshot;
		te4_renderer_texture_upload_desc upload;
		te4_renderer_status status;

		if (!command || command->type != TE4_RENDERER_COMMAND_UPLOAD_TEXTURE) {
			te4_renderer_error_set(error,
				"pending command stream contains a non-upload command");
			return TE4_RENDERER_INVALID_STATE;
		}
		snapshot = &command->payload.upload_texture;
		memset(&upload, 0, sizeof(upload));
		upload.texture = snapshot->texture;
		upload.region = snapshot->region;
		upload.source_format = snapshot->source_format;
		upload.row_pitch = snapshot->row_pitch;
		upload.slice_pitch = snapshot->slice_pitch;
		upload.pixels = snapshot->pixels;
		upload.byte_count = snapshot->byte_count;
		status = te4_renderer_command_stream_append_upload_texture(
			context->commands, &upload, snapshot->byte_count);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to move pending texture upload into the frame");
			return status;
		}
	}
	return TE4_RENDERER_OK;
}

static bool te4_renderer_backend_is_valid(
	const te4_renderer_backend_desc *backend)
{
	const te4_renderer_backend_vtable *vtable;

	if (!backend || !backend->vtable) return false;
	vtable = backend->vtable;
	return vtable->abi_version == TE4_RENDERER_BACKEND_ABI_VERSION &&
		vtable->name && vtable->name[0] != '\0' &&
		vtable->create && vtable->destroy &&
		vtable->window_target_snapshot &&
		vtable->query_info &&
		vtable->begin_frame && vtable->abort_frame && vtable->clear &&
		vtable->create_texture && vtable->upload_texture &&
		vtable->readback_texture && vtable->readback_window &&
		vtable->create_render_target &&
		vtable->create_shader_program &&
		vtable->create_pipeline && vtable->destroy_resource &&
		vtable->draw_indexed && vtable->begin_pass && vtable->end_pass &&
		vtable->end_frame &&
		vtable->completed_serial;
}

static ptrdiff_t te4_renderer_context_find_render_target(
	const te4_renderer_context *context,
	te4_renderer_handle target)
{
	size_t index;

	if (!context || te4_renderer_handle_is_null(target)) return -1;
	for (index = 0; index < context->render_target_count; ++index) {
		if (te4_renderer_handle_equal(
			context->render_targets[index].target, target))
			return (ptrdiff_t)index;
	}
	return -1;
}

static te4_renderer_status te4_renderer_context_reserve_render_targets(
	te4_renderer_context *context)
{
	te4_renderer_context_render_target *records;
	size_t capacity;

	if (context->render_target_count < context->render_target_capacity)
		return TE4_RENDERER_OK;
	capacity = context->render_target_capacity ?
		context->render_target_capacity * 2u : 8u;
	if (capacity < context->render_target_capacity ||
		capacity > SIZE_MAX / sizeof(*records))
		return TE4_RENDERER_OUT_OF_MEMORY;
	records = (te4_renderer_context_render_target *)realloc(
		context->render_targets, capacity * sizeof(*records));
	if (!records) return TE4_RENDERER_OUT_OF_MEMORY;
	context->render_targets = records;
	context->render_target_capacity = capacity;
	return TE4_RENDERER_OK;
}

static ptrdiff_t te4_renderer_context_find_pipeline_dependency(
	const te4_renderer_context *context,
	te4_renderer_handle pipeline)
{
	size_t index;

	if (!context || te4_renderer_handle_is_null(pipeline)) return -1;
	for (index = 0; index < context->pipeline_dependency_count; ++index) {
		if (te4_renderer_handle_equal(
			context->pipeline_dependencies[index].pipeline, pipeline))
			return (ptrdiff_t)index;
	}
	return -1;
}

static te4_renderer_status
te4_renderer_context_reserve_pipeline_dependencies(
	te4_renderer_context *context)
{
	te4_renderer_context_pipeline_dependency *dependencies;
	size_t capacity;

	if (context->pipeline_dependency_count <
		context->pipeline_dependency_capacity)
		return TE4_RENDERER_OK;
	capacity = context->pipeline_dependency_capacity ?
		context->pipeline_dependency_capacity * 2u : 8u;
	if (capacity < context->pipeline_dependency_capacity ||
		capacity > SIZE_MAX / sizeof(*dependencies))
		return TE4_RENDERER_OUT_OF_MEMORY;
	dependencies = (te4_renderer_context_pipeline_dependency *)realloc(
		context->pipeline_dependencies, capacity * sizeof(*dependencies));
	if (!dependencies) return TE4_RENDERER_OUT_OF_MEMORY;
	context->pipeline_dependencies = dependencies;
	context->pipeline_dependency_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_reserve_suspended_passes(
	te4_renderer_context *context)
{
	te4_renderer_context_suspended_pass *passes;
	size_t capacity;

	if (context->suspended_pass_count < context->suspended_pass_capacity)
		return TE4_RENDERER_OK;
	capacity = context->suspended_pass_capacity ?
		context->suspended_pass_capacity * 2u : 4u;
	if (capacity < context->suspended_pass_capacity ||
		capacity > SIZE_MAX / sizeof(*passes))
		return TE4_RENDERER_OUT_OF_MEMORY;
	passes = (te4_renderer_context_suspended_pass *)realloc(
		context->suspended_passes, capacity * sizeof(*passes));
	if (!passes) return TE4_RENDERER_OUT_OF_MEMORY;
	context->suspended_passes = passes;
	context->suspended_pass_capacity = capacity;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_context_target_is_suspended(
	const te4_renderer_context *context,
	te4_renderer_handle target)
{
	size_t index;

	if (!context) return TE4_RENDERER_FALSE;
	for (index = 0; index < context->suspended_pass_count; ++index) {
		if (te4_renderer_handle_equal(
			context->suspended_passes[index].resume.target, target))
			return TE4_RENDERER_TRUE;
	}
	return TE4_RENDERER_FALSE;
}

static te4_renderer_status te4_renderer_context_next_submission_serial(
	te4_renderer_context *context,
	uint64_t *out_serial,
	te4_renderer_error *error)
{
	if (!context || !out_serial) return TE4_RENDERER_INVALID_ARGUMENT;
	if (context->next_submission_serial == UINT64_MAX) {
		te4_renderer_error_set(error,
			"RendererContext submission serial space is exhausted");
		return TE4_RENDERER_UNSUPPORTED;
	}
	*out_serial = ++context->next_submission_serial;
	return TE4_RENDERER_OK;
}

static te4_renderer_bool te4_renderer_target_signature_equal(
	const te4_renderer_target_signature *left,
	const te4_renderer_target_signature *right)
{
	return left && right &&
		left->color_format == right->color_format &&
		left->has_depth == right->has_depth &&
		left->depth_format == right->depth_format &&
		left->sample_count == right->sample_count;
}

static te4_renderer_bool te4_renderer_window_target_snapshot_validate(
	const te4_renderer_window_target_snapshot *snapshot)
{
	return snapshot && snapshot->generation != 0u &&
		snapshot->extent.width != 0u && snapshot->extent.height != 0u &&
		te4_renderer_target_signature_validate(&snapshot->signature);
}

static te4_renderer_bool te4_renderer_window_target_snapshot_equal(
	const te4_renderer_window_target_snapshot *left,
	const te4_renderer_window_target_snapshot *right)
{
	return te4_renderer_window_target_snapshot_validate(left) &&
		te4_renderer_window_target_snapshot_validate(right) &&
		left->generation == right->generation &&
		left->extent.width == right->extent.width &&
		left->extent.height == right->extent.height &&
		te4_renderer_target_signature_equal(&left->signature,
			&right->signature);
}

static te4_renderer_status te4_renderer_context_query_window_target(
	const te4_renderer_context *context,
	te4_renderer_window_target_snapshot *out_snapshot,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	if (out_snapshot) memset(out_snapshot, 0, sizeof(*out_snapshot));
	if (!context || !out_snapshot) {
		te4_renderer_error_set(error,
			"context and window target snapshot output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	status = context->backend.window_target_snapshot(context->backend_state,
		out_snapshot, error);
	if (status != TE4_RENDERER_OK) return status;
	if (!te4_renderer_window_target_snapshot_validate(out_snapshot)) {
		memset(out_snapshot, 0, sizeof(*out_snapshot));
		te4_renderer_error_set(error,
			"renderer backend returned an invalid window target snapshot");
		return TE4_RENDERER_BACKEND_FAILURE;
	}
	return TE4_RENDERER_OK;
}

static void te4_renderer_context_clear_active_window_target(
	te4_renderer_context *context)
{
	if (!context) return;
	memset(&context->active_window_target, 0,
		sizeof(context->active_window_target));
	context->frame_backend_work_started = TE4_RENDERER_FALSE;
}

static te4_renderer_status
te4_renderer_context_preserve_unsubmitted_uploads(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	size_t index;

	for (index = context->command_cursor;
		index < te4_renderer_command_stream_count(context->commands);
		++index) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(context->commands, index);
		const te4_renderer_texture_upload_command *snapshot;
		te4_renderer_texture_upload_desc upload;
		te4_renderer_status status;

		if (!command || command->type != TE4_RENDERER_COMMAND_UPLOAD_TEXTURE)
			continue;
		snapshot = &command->payload.upload_texture;
		memset(&upload, 0, sizeof(upload));
		upload.texture = snapshot->texture;
		upload.region = snapshot->region;
		upload.source_format = snapshot->source_format;
		upload.row_pitch = snapshot->row_pitch;
		upload.slice_pitch = snapshot->slice_pitch;
		upload.pixels = snapshot->pixels;
		upload.byte_count = snapshot->byte_count;
		status = te4_renderer_command_stream_append_upload_texture(
			context->pending_commands, &upload, snapshot->byte_count);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to preserve an unsubmitted Texture upload for retry");
			return status;
		}
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_target_changed(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	if (!context || context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE)
		return TE4_RENDERER_INVALID_STATE;
	if (context->frame_backend_work_started) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set(error,
			"window target changed after frame submission began");
		return TE4_RENDERER_TARGET_CHANGED;
	}
	status = context->backend.abort_frame(context->backend_state, error);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set_if_empty(error,
			"renderer backend could not abort the unsubmitted frame");
		return status;
	}
	status = te4_renderer_context_preserve_unsubmitted_uploads(context,
		error);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		return status;
	}
	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0u;
	context->suspended_pass_count = 0u;
	te4_renderer_context_clear_active_pass(context);
	te4_renderer_context_clear_active_window_target(context);
	context->state = TE4_RENDERER_CONTEXT_IDLE;
	te4_renderer_error_set(error,
		"window target changed before submission; frame can be retried");
	return TE4_RENDERER_TARGET_CHANGED;
}

static void te4_renderer_context_clear_active_pass(
	te4_renderer_context *context)
{
	if (!context) return;
	context->pass_active = TE4_RENDERER_FALSE;
	context->active_pass_target = te4_renderer_null_handle();
	memset(&context->active_pass_extent, 0,
		sizeof(context->active_pass_extent));
	memset(&context->active_pass_signature, 0,
		sizeof(context->active_pass_signature));
	memset(&context->active_pass_desc, 0,
		sizeof(context->active_pass_desc));
}

static void te4_renderer_context_set_active_pass(
	te4_renderer_context *context,
	const te4_renderer_pass_desc *pass,
	const te4_renderer_target_signature *signature)
{
	context->pass_active = TE4_RENDERER_TRUE;
	context->active_pass_target = pass->target;
	context->active_pass_extent = pass->extent;
	context->active_pass_signature = *signature;
	context->active_pass_desc = *pass;
}

static te4_renderer_pass_desc te4_renderer_context_resume_pass_desc(
	const te4_renderer_context *context)
{
	te4_renderer_pass_desc resume = context->active_pass_desc;

	resume.color_load = TE4_RENDERER_LOAD;
	resume.color_store = TE4_RENDERER_STORE;
	if (context->active_pass_signature.has_depth) {
		resume.depth_load = TE4_RENDERER_LOAD;
		resume.depth_store = TE4_RENDERER_STORE;
	} else {
		resume.depth_load = TE4_RENDERER_DONT_CARE;
		resume.depth_store = TE4_RENDERER_DISCARD;
	}
	return resume;
}

static te4_renderer_status te4_renderer_context_suspend_active_pass(
	te4_renderer_context *context,
	te4_renderer_context_suspended_pass *out_suspended,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	if (!context || !out_suspended || !context->pass_active) {
		te4_renderer_error_set(error,
			"an active render pass is required for pass suspension");
		return TE4_RENDERER_INVALID_STATE;
	}
	out_suspended->resume = te4_renderer_context_resume_pass_desc(context);
	out_suspended->signature = context->active_pass_signature;
	status = te4_renderer_command_stream_append_end_pass(context->commands,
		context->active_pass_target);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to append the pass-split end command");
		return status;
	}
	/* The logical pass resumes below; the native segment must close first. */
	te4_renderer_context_clear_active_pass(context);
	status = te4_renderer_context_execute_commands(context, error);
	if (status != TE4_RENDERER_OK)
		te4_renderer_error_set_if_empty(error,
			"unable to submit the pass prefix before a barrier");
	return status;
}

static te4_renderer_status te4_renderer_context_resume_active_pass(
	te4_renderer_context *context,
	const te4_renderer_context_suspended_pass *suspended,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	if (!context || !suspended || context->pass_active ||
		context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"pass resume requires an active frame with no open segment");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_command_stream_append_begin_pass(
		context->commands, &suspended->resume);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_context_clear_active_pass(context);
		te4_renderer_error_set(error,
			"unable to append the LOAD pass used after a barrier");
		return status;
	}
	te4_renderer_context_set_active_pass(context, &suspended->resume,
		&suspended->signature);
	return TE4_RENDERER_OK;
}

static void te4_renderer_context_retire_resource(
	te4_renderer_handle handle,
	te4_renderer_resource_kind kind,
	const char *debug_label,
	void *user_data)
{
	te4_renderer_context *context = (te4_renderer_context *)user_data;
	ptrdiff_t found;
	(void)debug_label;
	context->backend.destroy_resource(context->backend_state, handle, kind);
	if (kind == TE4_RENDERER_RESOURCE_PIPELINE) {
		found = te4_renderer_context_find_pipeline_dependency(context,
			handle);
		if (found >= 0) {
			te4_renderer_context_pipeline_dependency dependency =
				context->pipeline_dependencies[found];
			size_t index = (size_t)found;

			--context->pipeline_dependency_count;
			if (index != context->pipeline_dependency_count)
				context->pipeline_dependencies[index] =
					context->pipeline_dependencies[
						context->pipeline_dependency_count];
			(void)te4_renderer_resource_release(context->resources,
				dependency.shader_program,
				context->last_submission_serial);
		}
		return;
	}
	if (kind != TE4_RENDERER_RESOURCE_RENDER_TARGET) return;
	found = te4_renderer_context_find_render_target(context, handle);
	if (found >= 0) {
		te4_renderer_context_render_target record =
			context->render_targets[found];
		size_t index = (size_t)found;

		--context->render_target_count;
		if (index != context->render_target_count)
			context->render_targets[index] =
				context->render_targets[context->render_target_count];
		(void)te4_renderer_resource_release(context->resources,
			record.color_texture, context->last_submission_serial);
		if (!te4_renderer_handle_is_null(record.depth_texture))
			(void)te4_renderer_resource_release(context->resources,
				record.depth_texture, context->last_submission_serial);
	}
}

const char *te4_renderer_status_name(te4_renderer_status status)
{
	switch (status) {
	case TE4_RENDERER_OK: return "ok";
	case TE4_RENDERER_INVALID_ARGUMENT: return "invalid argument";
	case TE4_RENDERER_INVALID_HANDLE: return "invalid handle";
	case TE4_RENDERER_INVALID_STATE: return "invalid state";
	case TE4_RENDERER_OUT_OF_MEMORY: return "out of memory";
	case TE4_RENDERER_TARGET_CHANGED: return "window target changed";
	case TE4_RENDERER_BACKEND_FAILURE: return "backend failure";
	case TE4_RENDERER_UNSUPPORTED: return "unsupported";
	case TE4_RENDERER_DEVICE_LOST: return "device lost";
	case TE4_RENDERER_PIPELINE_REJECTED: return "pipeline rejected";
	default: return "unknown renderer status";
	}
}

te4_renderer_handle te4_renderer_null_handle(void)
{
	te4_renderer_handle handle = { 0 };
	return handle;
}

te4_renderer_bool te4_renderer_handle_is_null(te4_renderer_handle handle)
{
	return handle.opaque == 0;
}

te4_renderer_bool te4_renderer_handle_equal(te4_renderer_handle left,
	te4_renderer_handle right)
{
	return left.opaque == right.opaque;
}

te4_renderer_handle te4_renderer_handle_from_parts(uint32_t slot,
	uint32_t generation)
{
	te4_renderer_handle handle = { 0 };

	/* Low zero is reserved so the all-zero value remains the null handle. */
	if (slot == UINT32_MAX || generation == 0) return handle;
	handle.opaque = ((uint64_t)generation << 32) | ((uint64_t)slot + 1u);
	return handle;
}

uint32_t te4_renderer_handle_slot(te4_renderer_handle handle)
{
	uint32_t encoded_slot;

	if (te4_renderer_handle_is_null(handle)) return UINT32_MAX;
	encoded_slot = (uint32_t)(handle.opaque & UINT32_MAX);
	return encoded_slot == 0 ? UINT32_MAX : encoded_slot - 1u;
}

uint32_t te4_renderer_handle_generation(te4_renderer_handle handle)
{
	if (te4_renderer_handle_is_null(handle)) return 0;
	return (uint32_t)(handle.opaque >> 32);
}

te4_renderer_status te4_renderer_context_create_for_backend(
	const te4_renderer_context_desc *desc,
	const te4_renderer_backend_desc *backend,
	te4_renderer_context **out_context,
	te4_renderer_error *error)
{
	static const char default_label[] = "renderer";
	te4_renderer_context_desc normalized_desc;
	te4_renderer_context *context;
	te4_renderer_window_target_snapshot initial_window_target;
	te4_renderer_status status;
	const char *debug_label;

	te4_renderer_error_clear(error);
	if (!out_context) {
		te4_renderer_error_set(error, "out_context is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	*out_context = NULL;
	if (!te4_renderer_backend_is_valid(backend)) {
		te4_renderer_error_set(error,
			"backend ABI, name, or required callback is invalid");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}

	debug_label = desc && desc->debug_label && desc->debug_label[0] != '\0'
		? desc->debug_label : default_label;
	context = (te4_renderer_context *)calloc(1, sizeof(*context));
	if (!context) {
		te4_renderer_error_set(error, "unable to allocate RendererContext");
		return TE4_RENDERER_OUT_OF_MEMORY;
	}
	context->backend = *backend->vtable;
	status = te4_renderer_command_stream_create(&context->commands);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate RendererContext command stream");
		free(context);
		return status;
	}
	status = te4_renderer_command_stream_create(&context->pending_commands);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate RendererContext pending command stream");
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return status;
	}
	context->backend_name = te4_renderer_copy_string(backend->vtable->name);
	context->debug_label = te4_renderer_copy_string(debug_label);
	if (!context->backend_name || !context->debug_label) {
		te4_renderer_error_set(error,
			"unable to copy RendererContext labels");
		free(context->backend_name);
		free(context->debug_label);
		te4_renderer_command_stream_destroy(context->pending_commands, 0);
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return TE4_RENDERER_OUT_OF_MEMORY;
	}

	normalized_desc.debug_label = context->debug_label;
	status = context->backend.create(&normalized_desc, backend->user_data,
		&context->backend_state, error);
	if (status != TE4_RENDERER_OK) {
		if (context->backend_state)
			context->backend.destroy(context->backend_state);
		te4_renderer_error_set_if_empty(error,
			"renderer backend creation failed");
		free(context->backend_name);
		free(context->debug_label);
		te4_renderer_command_stream_destroy(context->pending_commands, 0);
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return status;
	}
	status = te4_renderer_context_query_window_target(context,
		&initial_window_target, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set_if_empty(error,
			"renderer backend window target query failed");
		context->backend.destroy(context->backend_state);
		free(context->backend_name);
		free(context->debug_label);
		te4_renderer_command_stream_destroy(context->pending_commands, 0);
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return status;
	}
	status = te4_renderer_resource_table_create(
		te4_renderer_context_retire_resource, context, &context->resources);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_command_stream_bind_resources(
			context->commands, context->resources);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_command_stream_bind_resources(
			context->pending_commands, context->resources);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to initialize RendererContext resource ownership");
		te4_renderer_resource_table_destroy(context->resources);
		context->backend.destroy(context->backend_state);
		free(context->backend_name);
		free(context->debug_label);
		te4_renderer_command_stream_destroy(context->pending_commands, 0);
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return status;
	}
	status = te4_renderer_pass_plan_create(&context->pass_plan);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate RendererContext pass plan");
		te4_renderer_resource_table_destroy(context->resources);
		context->backend.destroy(context->backend_state);
		free(context->backend_name);
		free(context->debug_label);
		te4_renderer_command_stream_destroy(context->pending_commands, 0);
		te4_renderer_command_stream_destroy(context->commands, 0);
		free(context);
		return status;
	}

	context->state = TE4_RENDERER_CONTEXT_IDLE;
	*out_context = context;
	return TE4_RENDERER_OK;
}

const char *te4_renderer_context_backend_name(
	const te4_renderer_context *context)
{
	return context ? context->backend_name : NULL;
}

const char *te4_renderer_context_debug_label(
	const te4_renderer_context *context)
{
	return context ? context->debug_label : NULL;
}

te4_renderer_status te4_renderer_context_query_backend_info(
	const te4_renderer_context *context,
	te4_renderer_backend_info *out_info,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (out_info) memset(out_info, 0, sizeof(*out_info));
	if (!context || !out_info) {
		te4_renderer_error_set(error,
			"RendererContext and backend info output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	status = context->backend.query_info(context->backend_state, out_info,
		error);
	if (status != TE4_RENDERER_OK) {
		memset(out_info, 0, sizeof(*out_info));
		te4_renderer_error_set_if_empty(error,
			"renderer backend info query failed");
		return status;
	}
	out_info->api[TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u] = '\0';
	out_info->api_version[TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u] = '\0';
	out_info->vendor[TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u] = '\0';
	out_info->device[TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u] = '\0';
	out_info->driver[TE4_RENDERER_BACKEND_INFO_CAPACITY - 1u] = '\0';
	return TE4_RENDERER_OK;
}

uint32_t te4_renderer_context_max_texture_size(
	const te4_renderer_context *context)
{
	if (!context || !context->backend.get_max_texture_size) return 0u;
	return context->backend.get_max_texture_size(context->backend_state);
}

te4_renderer_bool te4_renderer_context_is_frame_active(
	const te4_renderer_context *context)
{
	return context && context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE;
}

te4_renderer_bool te4_renderer_context_is_failed(
	const te4_renderer_context *context)
{
	return context && context->state == TE4_RENDERER_CONTEXT_FAILED;
}

size_t te4_renderer_context_debug_executed_command_count(
	const te4_renderer_context *context)
{
	return context ? context->command_cursor : 0;
}

te4_renderer_status te4_renderer_context_window_target_signature(
	const te4_renderer_context *context,
	te4_renderer_target_signature *out_signature)
{
	te4_renderer_window_target_snapshot snapshot;
	te4_renderer_error ignored;
	te4_renderer_status status;

	if (out_signature) memset(out_signature, 0, sizeof(*out_signature));
	if (!context || !out_signature)
		return TE4_RENDERER_INVALID_ARGUMENT;
	if (context->state == TE4_RENDERER_CONTEXT_FAILED)
		return TE4_RENDERER_INVALID_STATE;
	if (context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		*out_signature = context->active_window_target.signature;
		return TE4_RENDERER_OK;
	}
	memset(&ignored, 0, sizeof(ignored));
	status = te4_renderer_context_query_window_target(context, &snapshot,
		&ignored);
	if (status != TE4_RENDERER_OK) return status;
	*out_signature = snapshot.signature;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_window_target_extent(
	const te4_renderer_context *context,
	uint32_t *out_width,
	uint32_t *out_height,
	te4_renderer_error *error)
{
	te4_renderer_window_target_snapshot snapshot;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (out_width) *out_width = 0;
	if (out_height) *out_height = 0;
	if (!context || !out_width || !out_height) {
		te4_renderer_error_set(error,
			"context and window target extent outputs are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot query a failed RendererContext window extent");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		*out_width = context->active_window_target.extent.width;
		*out_height = context->active_window_target.extent.height;
		return TE4_RENDERER_OK;
	}
	status = te4_renderer_context_query_window_target(context, &snapshot,
		error);
	if (status != TE4_RENDERER_OK) return status;
	*out_width = snapshot.extent.width;
	*out_height = snapshot.extent.height;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_begin_frame(
	te4_renderer_context *context,
	const te4_renderer_frame_desc *frame,
	te4_renderer_error *error)
{
	te4_renderer_backend_frame_desc backend_frame;
	te4_renderer_status status;
	te4_renderer_window_target_snapshot window_target;
	uint64_t submission_serial;

	te4_renderer_error_clear(error);
	if (!context || !frame) {
		te4_renderer_error_set(error, "context and frame are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_IDLE) {
		te4_renderer_error_set(error,
			"begin_frame requires an idle RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}

	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0;
	te4_renderer_context_clear_active_window_target(context);
	status = te4_renderer_context_copy_pending_commands(context, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	status = te4_renderer_context_query_window_target(context,
		&window_target, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	status = te4_renderer_context_next_submission_serial(context,
		&submission_serial, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	memset(&backend_frame, 0, sizeof(backend_frame));
	backend_frame.logical_sequence = frame->sequence;
	backend_frame.submission_serial = submission_serial;
	backend_frame.present = frame->present;
	backend_frame.window_target = window_target;
	status = context->backend.begin_frame(context->backend_state,
		&backend_frame, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		te4_renderer_error_set_if_empty(error,
			"renderer backend begin_frame failed");
		return status;
	}
	te4_renderer_command_stream_reset(context->pending_commands,
		context->last_submission_serial);
	context->active_submission_serial = submission_serial;
	context->active_window_target = window_target;
	context->suspended_pass_count = 0;
	te4_renderer_context_clear_active_pass(context);
	context->state = TE4_RENDERER_CONTEXT_FRAME_ACTIVE;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_create_pipeline_internal(
	te4_renderer_bool optional_custom,
	te4_renderer_context *context,
	const te4_renderer_pipeline_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error)
{
	te4_renderer_pipeline_key key;
	te4_renderer_status status;
	te4_renderer_bool shader_program_retained = TE4_RENDERER_FALSE;

	te4_renderer_error_clear(error);
	if (out_pipeline) *out_pipeline = te4_renderer_null_handle();
	if (!context || !desc || !out_pipeline) {
		te4_renderer_error_set(error,
			"context, pipeline descriptor, and output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot create a pipeline on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_pipeline_key_build(desc, &key);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"pipeline descriptor is outside the supported Graphics profile");
		return status;
	}
	if (!te4_renderer_handle_is_null(key.shader_program)) {
		if (te4_renderer_resource_kind_of(context->resources,
			key.shader_program) != TE4_RENDERER_RESOURCE_SHADER_PROGRAM) {
			te4_renderer_error_set(error,
				"pipeline ShaderProgram is stale or has the wrong resource kind");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		if (optional_custom) {
			for (size_t i = 0; i < TE4_CUSTOM_REJECTION_CAPACITY; ++i) {
				if (te4_renderer_pipeline_key_equal(&context->rejected_custom[i], &key)) {
					++context->custom_suppressions;
					te4_renderer_error_set(error, "cached custom pipeline rejection");
					return TE4_RENDERER_PIPELINE_REJECTED;
				}
			}
		}
		status = te4_renderer_context_reserve_pipeline_dependencies(context);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to allocate a Pipeline ShaderProgram dependency");
			if (status == TE4_RENDERER_OUT_OF_MEMORY)
				context->state = TE4_RENDERER_CONTEXT_FAILED;
			return status;
		}
		status = te4_renderer_resource_retain(context->resources,
			key.shader_program);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to retain the Pipeline ShaderProgram");
			return status;
		}
		shader_program_retained = TE4_RENDERER_TRUE;
	}
	status = te4_renderer_resource_create_with_metadata(context->resources,
		TE4_RENDERER_RESOURCE_PIPELINE, debug_label, &key, sizeof(key),
		out_pipeline);
	if (status != TE4_RENDERER_OK) {
		if (shader_program_retained)
			(void)te4_renderer_resource_release(context->resources,
				key.shader_program, context->last_submission_serial);
		te4_renderer_error_set(error,
			"unable to allocate an opaque pipeline handle");
		if (status == TE4_RENDERER_OUT_OF_MEMORY)
			context->state = TE4_RENDERER_CONTEXT_FAILED;
		return status;
	}
	status = context->backend.create_pipeline(context->backend_state,
		*out_pipeline, &key, error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_resource_cancel_create(context->resources,
			*out_pipeline);
		if (shader_program_retained)
			(void)te4_renderer_resource_release(context->resources,
				key.shader_program, context->last_submission_serial);
		*out_pipeline = te4_renderer_null_handle();
		te4_renderer_error_set_if_empty(error,
			"renderer backend pipeline creation failed");
		if ((!shader_program_retained && status != TE4_RENDERER_DEVICE_LOST &&
			status != TE4_RENDERER_OUT_OF_MEMORY) ||
			(status == TE4_RENDERER_PIPELINE_REJECTED && !optional_custom))
			status = TE4_RENDERER_BACKEND_FAILURE;
		if (status == TE4_RENDERER_DEVICE_LOST ||
			status == TE4_RENDERER_OUT_OF_MEMORY ||
			status == TE4_RENDERER_BACKEND_FAILURE) {
			context->state = TE4_RENDERER_CONTEXT_FAILED;
		} else if (status == TE4_RENDERER_PIPELINE_REJECTED) {
			context->rejected_custom[context->next_rejection] = key;
			context->next_rejection = (context->next_rejection + 1u) %
				TE4_CUSTOM_REJECTION_CAPACITY;
			/* Cache eviction or program retirement must not reset the budget. */
			if (context->rejection_logs < TE4_CUSTOM_REJECTION_CAPACITY) {
				++context->rejection_logs;
				fprintf(stderr, "[RENDERER][DEGRADED] Custom program %llu pipeline rejected: %s\n",
					(unsigned long long)key.shader_program.opaque,
					error ? error->message : "no diagnostic");
			}
		}
		return status;
	}
	if (shader_program_retained) {
		te4_renderer_context_pipeline_dependency *dependency =
			&context->pipeline_dependencies[
				context->pipeline_dependency_count++];
		dependency->pipeline = *out_pipeline;
		dependency->shader_program = key.shader_program;
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_create_pipeline(
	te4_renderer_context *context,
	const te4_renderer_pipeline_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error)
{
	return te4_renderer_create_pipeline_internal(TE4_RENDERER_FALSE, context,
		desc, debug_label, out_pipeline, error);
}

te4_renderer_status te4_renderer_optional_custom_pipeline_create(
	te4_renderer_context *context,
	const te4_renderer_pipeline_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_pipeline,
	te4_renderer_error *error)
{
	return te4_renderer_create_pipeline_internal(TE4_RENDERER_TRUE, context,
		desc, debug_label, out_pipeline, error);
}

uint64_t te4_renderer_particle_pipeline_suppressions(
	const te4_renderer_context *context)
{
	return context ? context->custom_suppressions : 0;
}

te4_renderer_status te4_renderer_context_record_failure(
	te4_renderer_context *context, te4_renderer_status status)
{
	if (context && (status == TE4_RENDERER_OUT_OF_MEMORY ||
		status == TE4_RENDERER_DEVICE_LOST || status == TE4_RENDERER_BACKEND_FAILURE))
		context->state = TE4_RENDERER_CONTEXT_FAILED;
	return status;
}

te4_renderer_status te4_renderer_context_create_shader_program(
	te4_renderer_context *context,
	const te4_renderer_shader_program_artifact *artifact,
	const char *debug_label,
	te4_renderer_handle *out_program,
	te4_renderer_error *error)
{
	te4_renderer_context_shader_program_metadata metadata;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (out_program) *out_program = te4_renderer_null_handle();
	if (!context || !artifact || !out_program) {
		te4_renderer_error_set(error,
			"context, ShaderProgramArtifact, and output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot create a ShaderProgram on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (!te4_renderer_shader_program_artifact_vertex_stage(artifact) ||
		!te4_renderer_shader_program_artifact_fragment_stage(artifact) ||
		!te4_renderer_shader_profile_is_valid(
			te4_renderer_shader_program_artifact_profile(artifact))) {
		te4_renderer_error_set(error,
			"ShaderProgramArtifact is incomplete or invalid");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	metadata.artifact_identity =
		te4_renderer_shader_program_artifact_identity(artifact);
	metadata.symbol_count =
		te4_renderer_shader_program_artifact_symbol_count(artifact);
	if (metadata.artifact_identity == 0) {
		te4_renderer_error_set(error,
			"ShaderProgramArtifact has no stable identity");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	status = te4_renderer_resource_create_with_metadata(context->resources,
		TE4_RENDERER_RESOURCE_SHADER_PROGRAM, debug_label, &metadata,
		sizeof(metadata), out_program);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate an opaque ShaderProgram handle");
		return te4_renderer_context_record_failure(context, status);
	}
	status = context->backend.create_shader_program(context->backend_state,
		*out_program, artifact, error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_resource_cancel_create(context->resources,
			*out_program);
		*out_program = te4_renderer_null_handle();
		te4_renderer_error_set_if_empty(error,
			"renderer backend ShaderProgram creation failed");
		return te4_renderer_context_record_failure(context, status);
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_validate_custom_shader_draw(
	const te4_renderer_context *context,
	const te4_renderer_pipeline_key *pipeline_key,
	const te4_renderer_draw_desc *draw,
	te4_renderer_texture_dimension expected_dimensions[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS],
	te4_renderer_error *error)
{
	const te4_renderer_context_shader_program_metadata *program_metadata;
	size_t program_metadata_size;
	size_t value_index;
	uint32_t expected_binding_count = 0;
	uint32_t binding;

	if (!draw->shader_payload) {
		te4_renderer_error_set(error,
			"custom ShaderProgram draw requires an immutable ShaderDrawPayload");
		return TE4_RENDERER_UNSUPPORTED;
	}
	program_metadata =
		(const te4_renderer_context_shader_program_metadata *)
		te4_renderer_resource_metadata(context->resources,
			pipeline_key->shader_program, &program_metadata_size);
	if (!program_metadata ||
		program_metadata_size != sizeof(*program_metadata)) {
		te4_renderer_error_set(error,
			"custom ShaderProgram is missing immutable artifact metadata");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_shader_draw_payload_program_identity(
			draw->shader_payload) != program_metadata->artifact_identity ||
		te4_renderer_shader_draw_payload_value_count(draw->shader_payload) !=
			program_metadata->symbol_count) {
		te4_renderer_error_set(error,
			"ShaderDrawPayload does not match the Pipeline ShaderProgram");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (value_index = 0;
		value_index < program_metadata->symbol_count; ++value_index) {
		te4_renderer_shader_draw_value_view value;
		uint32_t element;
		te4_renderer_texture_dimension dimension;

		if (te4_renderer_shader_draw_payload_value_at(draw->shader_payload,
			value_index, &value) != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"ShaderDrawPayload contains an invalid logical value");
			return TE4_RENDERER_INVALID_STATE;
		}
		if (!te4_renderer_shader_value_type_is_sampler(value.type))
			continue;
		dimension = value.type == TE4_RENDERER_SHADER_VALUE_SAMPLER_3D ?
			TE4_RENDERER_TEXTURE_3D : TE4_RENDERER_TEXTURE_2D;
		for (element = 0; element < value.array_length; ++element) {
			uint32_t logical_unit =
				value.logical_texture_units[element];
			if (logical_unit >= TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
				te4_renderer_error_set(error,
					"custom ShaderDrawPayload uses an unsupported logical texture unit");
				return TE4_RENDERER_INVALID_ARGUMENT;
			}
			if (expected_dimensions[logical_unit] == 0) {
				expected_dimensions[logical_unit] = dimension;
				++expected_binding_count;
			} else if (expected_dimensions[logical_unit] != dimension) {
				te4_renderer_error_set(error,
					"one logical texture unit has incompatible sampler dimensions");
				return TE4_RENDERER_INVALID_ARGUMENT;
			}
		}
	}
	if (draw->texture_binding_count != expected_binding_count) {
		te4_renderer_error_set(error,
			"custom draw bindings do not exactly match ShaderDrawPayload samplers");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (binding = 0; binding < draw->texture_binding_count; ++binding) {
		const te4_renderer_texture_binding *texture_binding =
			&draw->texture_bindings[binding];
		if (texture_binding->logical_unit >=
				TE4_RENDERER_MAX_TEXTURE_BINDINGS ||
			expected_dimensions[texture_binding->logical_unit] == 0) {
			te4_renderer_error_set(error,
				"custom draw contains an undeclared logical texture binding");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (texture_binding->view.uv_scale[0] != 1.0f ||
			texture_binding->view.uv_scale[1] != 1.0f ||
			texture_binding->view.uv_bias[0] != 0.0f ||
			texture_binding->view.uv_bias[1] != 0.0f) {
			te4_renderer_error_set(error,
				"custom legacy shader draws require wrapper-normalized identity TextureViews");
			return TE4_RENDERER_UNSUPPORTED;
		}
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_create_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_texture,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (out_texture) *out_texture = te4_renderer_null_handle();
	if (!context || !desc || !out_texture) {
		te4_renderer_error_set(error,
			"context, texture descriptor, and output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot create a texture on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_texture_desc_validate(desc);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"texture descriptor is outside the supported Graphics profile");
		return status;
	}
	status = te4_renderer_resource_create_with_metadata(context->resources,
		TE4_RENDERER_RESOURCE_TEXTURE, debug_label, desc, sizeof(*desc),
		out_texture);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to allocate an opaque texture handle");
		return status;
	}
	status = context->backend.create_texture(context->backend_state,
		*out_texture, desc, error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_resource_cancel_create(context->resources,
			*out_texture);
		*out_texture = te4_renderer_null_handle();
		te4_renderer_error_set_if_empty(error,
			"renderer backend texture creation failed");
		return status;
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_get_texture_desc(
	const te4_renderer_context *context,
	te4_renderer_handle texture,
	te4_renderer_texture_desc *out_desc,
	te4_renderer_error *error)
{
	const te4_renderer_texture_desc *desc;
	size_t metadata_size;

	te4_renderer_error_clear(error);
	if (out_desc) memset(out_desc, 0, sizeof(*out_desc));
	if (!context || te4_renderer_handle_is_null(texture) || !out_desc) {
		te4_renderer_error_set(error,
			"context, a live texture, and descriptor output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_resource_kind_of(context->resources, texture) !=
		TE4_RENDERER_RESOURCE_TEXTURE) {
		te4_renderer_error_set(error,
			"texture handle is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	desc = (const te4_renderer_texture_desc *)
		te4_renderer_resource_metadata(context->resources, texture,
			&metadata_size);
	if (!desc || metadata_size != sizeof(*desc)) {
		te4_renderer_error_set(error,
			"texture resource is missing its immutable descriptor");
		return TE4_RENDERER_INVALID_STATE;
	}
	*out_desc = *desc;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_destroy_texture(
	te4_renderer_context *context,
	te4_renderer_handle texture,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || te4_renderer_handle_is_null(texture)) {
		te4_renderer_error_set(error,
			"context and a non-null texture are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_resource_kind_of(context->resources, texture) !=
		TE4_RENDERER_RESOURCE_TEXTURE) {
		te4_renderer_error_set(error,
			"texture handle is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_resource_release_owner(context->resources, texture,
		context->last_submission_serial);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "unable to release texture");
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_upload_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_upload_desc *upload,
	te4_renderer_error *error)
{
	const te4_renderer_texture_desc *texture_desc;
	size_t metadata_size;
	size_t required_bytes;
	te4_renderer_command_stream *destination;
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_bool resume_needed;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !upload) {
		te4_renderer_error_set(error, "context and upload are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot upload a texture on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_resource_kind_of(context->resources,
		upload->texture) != TE4_RENDERER_RESOURCE_TEXTURE) {
		te4_renderer_error_set(error,
			"upload texture is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	texture_desc = (const te4_renderer_texture_desc *)
		te4_renderer_resource_metadata(context->resources,
			upload->texture, &metadata_size);
	if (!texture_desc || metadata_size != sizeof(*texture_desc)) {
		te4_renderer_error_set(error,
			"texture resource is missing its immutable descriptor");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_texture_upload_validate(texture_desc, upload,
		&required_bytes);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"texture upload region, pitch, format, or usage is invalid");
		return status;
	}
	resume_needed = context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE &&
		context->pass_active;
	if (resume_needed) {
		status = te4_renderer_context_suspend_active_pass(context, &suspended,
			error);
		if (status != TE4_RENDERER_OK) return status;
	}
	destination = context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE ?
		context->commands : context->pending_commands;
	status = te4_renderer_command_stream_append_upload_texture(
		destination, upload, required_bytes);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE ?
				"unable to snapshot texture upload bytes" :
				"unable to stage texture upload for the next frame");
		if (resume_needed) {
			te4_renderer_status resume_status =
				te4_renderer_context_resume_active_pass(context, &suspended,
					error);
			if (resume_status != TE4_RENDERER_OK) return resume_status;
		}
		return status;
	}
	if (resume_needed)
		return te4_renderer_context_resume_active_pass(context, &suspended,
			error);
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_copy_readback_result(
	const te4_renderer_context *context,
	size_t command_index,
	const te4_renderer_texture_readback_desc *destination,
	size_t required_bytes,
	te4_renderer_error *error)
{
	const te4_renderer_command *command =
		te4_renderer_command_stream_at(context->commands, command_index);

	if (!command || command->type != TE4_RENDERER_COMMAND_READBACK_TEXTURE ||
		!command->payload.readback_texture.pixels ||
		command->payload.readback_texture.byte_count != required_bytes) {
		te4_renderer_error_set(error,
			"texture readback result snapshot is unavailable");
		return TE4_RENDERER_INVALID_STATE;
	}
	memcpy(destination->pixels,
		command->payload.readback_texture.pixels, required_bytes);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_readback_texture(
	te4_renderer_context *context,
	const te4_renderer_texture_readback_desc *readback,
	te4_renderer_error *error)
{
	const te4_renderer_texture_desc *texture_desc;
	te4_renderer_backend_frame_desc backend_frame;
	te4_renderer_window_target_snapshot window_target;
	size_t metadata_size;
	size_t required_bytes;
	size_t command_index;
	uint64_t submission_serial;
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_bool resume_needed;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !readback) {
		te4_renderer_error_set(error,
			"context and texture readback are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot read back a texture on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_resource_kind_of(context->resources,
		readback->texture) != TE4_RENDERER_RESOURCE_TEXTURE) {
		te4_renderer_error_set(error,
			"readback texture is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	texture_desc = (const te4_renderer_texture_desc *)
		te4_renderer_resource_metadata(context->resources,
			readback->texture, &metadata_size);
	if (!texture_desc || metadata_size != sizeof(*texture_desc)) {
		te4_renderer_error_set(error,
			"texture resource is missing its immutable descriptor");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_texture_readback_validate(texture_desc,
		readback, &required_bytes);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"texture readback region, pitch, format, or usage is invalid");
		return status;
	}
	resume_needed = context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE &&
		context->pass_active;
	if (resume_needed) {
		status = te4_renderer_context_suspend_active_pass(context, &suspended,
			error);
		if (status != TE4_RENDERER_OK) return status;
	}

	if (context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		status = te4_renderer_command_stream_append_readback_texture(
			context->commands, readback, required_bytes, &command_index);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to allocate an immutable texture readback command");
			if (resume_needed) {
				te4_renderer_status resume_status =
					te4_renderer_context_resume_active_pass(context,
						&suspended, error);
				if (resume_status != TE4_RENDERER_OK)
					return resume_status;
			}
			return status;
		}
		status = te4_renderer_context_execute_commands(context, error);
		if (status != TE4_RENDERER_OK) return status;
		if (resume_needed) {
			status = te4_renderer_context_resume_active_pass(context,
				&suspended, error);
			if (status != TE4_RENDERER_OK) return status;
		}
		return te4_renderer_context_copy_readback_result(context,
			command_index, readback, required_bytes, error);
	}

	/* Idle synchronous observations are real, non-present submissions. */
	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0;
	status = te4_renderer_context_copy_pending_commands(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_command_stream_append_readback_texture(
			context->commands, readback, required_bytes, &command_index);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		te4_renderer_error_set_if_empty(error,
			"unable to prepare an idle texture observation");
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	status = te4_renderer_context_query_window_target(context,
		&window_target, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	status = te4_renderer_context_next_submission_serial(context,
		&submission_serial, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	memset(&backend_frame, 0, sizeof(backend_frame));
	backend_frame.submission_serial = submission_serial;
	backend_frame.observation = TE4_RENDERER_TRUE;
	backend_frame.window_target = window_target;
	status = context->backend.begin_frame(context->backend_state,
		&backend_frame, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		te4_renderer_error_set_if_empty(error,
			"renderer backend observation begin failed");
		return status;
	}
	te4_renderer_command_stream_reset(context->pending_commands,
		context->last_submission_serial);
	context->active_submission_serial = submission_serial;
	context->active_window_target = window_target;
	context->frame_backend_work_started = TE4_RENDERER_FALSE;
	te4_renderer_context_clear_active_pass(context);
	context->state = TE4_RENDERER_CONTEXT_FRAME_ACTIVE;
	status = te4_renderer_context_flush(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_copy_readback_result(context,
			command_index, readback, required_bytes, error);
	if (status != TE4_RENDERER_OK) return status;

	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0;
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_copy_window_readback_result(
	const te4_renderer_context *context,
	size_t command_index,
	const te4_renderer_window_readback_desc *destination,
	size_t required_bytes,
	te4_renderer_error *error)
{
	const te4_renderer_command *command =
		te4_renderer_command_stream_at(context->commands, command_index);

	if (!command || command->type != TE4_RENDERER_COMMAND_READBACK_WINDOW ||
		!command->payload.readback_window.pixels ||
		command->payload.readback_window.byte_count != required_bytes) {
		te4_renderer_error_set(error,
			"window readback result snapshot is unavailable");
		return TE4_RENDERER_INVALID_STATE;
	}
	memcpy(destination->pixels,
		command->payload.readback_window.pixels, required_bytes);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_readback_window(
	te4_renderer_context *context,
	const te4_renderer_window_readback_desc *readback,
	te4_renderer_error *error)
{
	te4_renderer_backend_frame_desc backend_frame;
	te4_renderer_window_target_snapshot window_target;
	uint32_t current_width;
	uint32_t current_height;
	size_t required_bytes;
	size_t command_index;
	uint64_t submission_serial;
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_bool resume_needed;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !readback) {
		te4_renderer_error_set(error,
			"context and window readback are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot read back a window on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_window_readback_validate(readback,
		&required_bytes);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"window readback region, pitch, format, or extent is invalid");
		return status;
	}
	if (readback->source == TE4_RENDERER_WINDOW_READBACK_PRESENTED &&
		context->state != TE4_RENDERER_CONTEXT_IDLE) {
		te4_renderer_error_set(error,
			"presented window readback requires an idle RendererContext");
		return TE4_RENDERER_UNSUPPORTED;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		window_target = context->active_window_target;
	} else {
		status = te4_renderer_context_query_window_target(context,
			&window_target, error);
		if (status != TE4_RENDERER_OK) return status;
	}
	current_width = window_target.extent.width;
	current_height = window_target.extent.height;
	if (readback->target_width != current_width ||
		readback->target_height != current_height) {
		te4_renderer_error_set(error,
			"window target resized before its readback command was submitted");
		return TE4_RENDERER_INVALID_STATE;
	}

	resume_needed = context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE &&
		context->pass_active;
	if (resume_needed) {
		status = te4_renderer_context_suspend_active_pass(context, &suspended,
			error);
		if (status != TE4_RENDERER_OK) return status;
	}

	if (context->state == TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		status = te4_renderer_command_stream_append_readback_window(
			context->commands, readback, required_bytes, &command_index);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to allocate an immutable window readback command");
			if (resume_needed) {
				te4_renderer_status resume_status =
					te4_renderer_context_resume_active_pass(context,
						&suspended, error);
				if (resume_status != TE4_RENDERER_OK)
					return resume_status;
			}
			return status;
		}
		status = te4_renderer_context_execute_commands(context, error);
		if (status != TE4_RENDERER_OK) return status;
		if (resume_needed) {
			status = te4_renderer_context_resume_active_pass(context,
				&suspended, error);
			if (status != TE4_RENDERER_OK) return status;
		}
		return te4_renderer_context_copy_window_readback_result(context,
			command_index, readback, required_bytes, error);
	}

	/* Idle window observations preserve the current backbuffer and never present. */
	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0;
	status = te4_renderer_context_copy_pending_commands(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_command_stream_append_readback_window(
			context->commands, readback, required_bytes, &command_index);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		te4_renderer_error_set_if_empty(error,
			"unable to prepare an idle window observation");
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	status = te4_renderer_context_next_submission_serial(context,
		&submission_serial, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		return status;
	}
	memset(&backend_frame, 0, sizeof(backend_frame));
	backend_frame.submission_serial = submission_serial;
	backend_frame.observation = TE4_RENDERER_TRUE;
	backend_frame.window_target = window_target;
	status = context->backend.begin_frame(context->backend_state,
		&backend_frame, error);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_command_stream_reset(context->commands,
			context->last_submission_serial);
		te4_renderer_error_set_if_empty(error,
			"renderer backend window observation begin failed");
		return status;
	}
	te4_renderer_command_stream_reset(context->pending_commands,
		context->last_submission_serial);
	context->active_submission_serial = submission_serial;
	context->active_window_target = window_target;
	context->frame_backend_work_started = TE4_RENDERER_FALSE;
	te4_renderer_context_clear_active_pass(context);
	context->state = TE4_RENDERER_CONTEXT_FRAME_ACTIVE;
	status = te4_renderer_context_flush(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_end_frame(context, error);
	if (status == TE4_RENDERER_OK)
		status = te4_renderer_context_copy_window_readback_result(context,
			command_index, readback, required_bytes, error);
	if (status != TE4_RENDERER_OK) return status;

	te4_renderer_command_stream_reset(context->commands,
		context->last_submission_serial);
	context->command_cursor = 0;
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_create_render_target(
	te4_renderer_context *context,
	const te4_renderer_render_target_desc *desc,
	const char *debug_label,
	te4_renderer_handle *out_target,
	te4_renderer_error *error)
{
	const te4_renderer_texture_desc *color_desc;
	const te4_renderer_texture_desc *depth_desc = NULL;
	te4_renderer_render_target_info info;
	te4_renderer_bool has_depth;
	size_t metadata_size;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (out_target) *out_target = te4_renderer_null_handle();
	if (!context || !desc || !out_target ||
		te4_renderer_handle_is_null(desc->color_texture)) {
		te4_renderer_error_set(error,
			"context, color attachment, and target output are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state == TE4_RENDERER_CONTEXT_FAILED) {
		te4_renderer_error_set(error,
			"cannot create a RenderTarget on a failed RendererContext");
		return TE4_RENDERER_INVALID_STATE;
	}
	has_depth = !te4_renderer_handle_is_null(desc->depth_texture);
	if (has_depth && te4_renderer_handle_equal(desc->color_texture,
		desc->depth_texture)) {
		te4_renderer_error_set(error,
			"RenderTarget color and depth attachments must be distinct");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_resource_kind_of(context->resources,
		desc->color_texture) != TE4_RENDERER_RESOURCE_TEXTURE) {
		te4_renderer_error_set(error,
			"RenderTarget color attachment is stale or has the wrong kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	color_desc = (const te4_renderer_texture_desc *)
		te4_renderer_resource_metadata(context->resources,
			desc->color_texture, &metadata_size);
	if (!color_desc || metadata_size != sizeof(*color_desc)) {
		te4_renderer_error_set(error,
			"RenderTarget color attachment is missing its descriptor");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (color_desc->dimension != TE4_RENDERER_TEXTURE_2D ||
		color_desc->depth != 1 ||
		color_desc->format != TE4_RENDERER_FORMAT_RGBA8_UNORM ||
		(color_desc->usage & TE4_RENDERER_TEXTURE_USAGE_COLOR_TARGET) == 0) {
		te4_renderer_error_set(error,
			"RenderTarget requires a 2D RGBA8 color-target Texture");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (has_depth) {
		if (te4_renderer_resource_kind_of(context->resources,
			desc->depth_texture) != TE4_RENDERER_RESOURCE_TEXTURE) {
			te4_renderer_error_set(error,
				"RenderTarget depth attachment is stale or has the wrong kind");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		depth_desc = (const te4_renderer_texture_desc *)
			te4_renderer_resource_metadata(context->resources,
				desc->depth_texture, &metadata_size);
		if (!depth_desc || metadata_size != sizeof(*depth_desc)) {
			te4_renderer_error_set(error,
				"RenderTarget depth attachment is missing its descriptor");
			return TE4_RENDERER_INVALID_STATE;
		}
		if (depth_desc->dimension != TE4_RENDERER_TEXTURE_2D ||
			depth_desc->depth != 1 ||
			!te4_renderer_format_is_depth(depth_desc->format) ||
			depth_desc->usage != TE4_RENDERER_TEXTURE_USAGE_DEPTH_TARGET) {
			te4_renderer_error_set(error,
				"RenderTarget depth attachment requires a 2D depth-target Texture");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (depth_desc->width != color_desc->width ||
			depth_desc->height != color_desc->height) {
			te4_renderer_error_set(error,
				"RenderTarget depth attachment extent must match color attachment");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	status = te4_renderer_context_reserve_render_targets(context);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to grow RendererContext RenderTarget ownership");
		return status;
	}
	status = te4_renderer_resource_retain(context->resources,
		desc->color_texture);
	if (status != TE4_RENDERER_OK) return status;
	if (has_depth) {
		status = te4_renderer_resource_retain(context->resources,
			desc->depth_texture);
		if (status != TE4_RENDERER_OK) {
			(void)te4_renderer_resource_release(context->resources,
				desc->color_texture, context->last_submission_serial);
			return status;
		}
	}

	memset(&info, 0, sizeof(info));
	info.attachments = *desc;
	info.extent.width = color_desc->width;
	info.extent.height = color_desc->height;
	info.signature.color_format = color_desc->format;
	info.signature.has_depth = has_depth;
	info.signature.depth_format = has_depth ?
		depth_desc->format : TE4_RENDERER_FORMAT_UNDEFINED;
	info.signature.sample_count = 1;
	status = te4_renderer_resource_create_with_metadata(context->resources,
		TE4_RENDERER_RESOURCE_RENDER_TARGET, debug_label, &info,
		sizeof(info), out_target);
	if (status != TE4_RENDERER_OK) {
		if (has_depth)
			(void)te4_renderer_resource_release(context->resources,
				desc->depth_texture, context->last_submission_serial);
		(void)te4_renderer_resource_release(context->resources,
			desc->color_texture, context->last_submission_serial);
		te4_renderer_error_set(error,
			"unable to allocate an opaque RenderTarget handle");
		return status;
	}
	status = context->backend.create_render_target(context->backend_state,
		*out_target, &info, error);
	if (status != TE4_RENDERER_OK) {
		(void)te4_renderer_resource_cancel_create(context->resources,
			*out_target);
		if (has_depth)
			(void)te4_renderer_resource_release(context->resources,
				desc->depth_texture, context->last_submission_serial);
		(void)te4_renderer_resource_release(context->resources,
			desc->color_texture, context->last_submission_serial);
		*out_target = te4_renderer_null_handle();
		te4_renderer_error_set_if_empty(error,
			"renderer backend RenderTarget creation failed");
		return status;
	}
	context->render_targets[context->render_target_count].target =
		*out_target;
	context->render_targets[context->render_target_count].color_texture =
		desc->color_texture;
	context->render_targets[context->render_target_count].depth_texture =
		desc->depth_texture;
	++context->render_target_count;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_destroy_render_target(
	te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || te4_renderer_handle_is_null(target)) {
		te4_renderer_error_set(error,
			"context and a non-null RenderTarget are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if ((context->pass_active &&
		te4_renderer_handle_equal(context->active_pass_target, target)) ||
		te4_renderer_context_target_is_suspended(context, target)) {
		te4_renderer_error_set(error,
			"cannot destroy a RenderTarget on the logical pass stack");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_resource_kind_of(context->resources, target) !=
		TE4_RENDERER_RESOURCE_RENDER_TARGET) {
		te4_renderer_error_set(error,
			"RenderTarget handle is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_resource_release_owner(context->resources, target,
		context->last_submission_serial);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "unable to release RenderTarget");
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_render_target_info(
	const te4_renderer_context *context,
	te4_renderer_handle target,
	te4_renderer_render_target_info *out_info)
{
	const te4_renderer_render_target_info *info;
	size_t metadata_size;

	if (out_info) memset(out_info, 0, sizeof(*out_info));
	if (!context || !out_info) return TE4_RENDERER_INVALID_ARGUMENT;
	if (te4_renderer_resource_kind_of(context->resources, target) !=
		TE4_RENDERER_RESOURCE_RENDER_TARGET)
		return TE4_RENDERER_INVALID_HANDLE;
	info = (const te4_renderer_render_target_info *)
		te4_renderer_resource_metadata(context->resources, target,
			&metadata_size);
	if (!info || metadata_size != sizeof(*info))
		return TE4_RENDERER_INVALID_STATE;
	*out_info = *info;
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_begin_pass(
	te4_renderer_context *context,
	const te4_renderer_pass_desc *pass,
	te4_renderer_error *error)
{
	te4_renderer_render_target_info info;
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_pass_desc normalized_pass;
	te4_renderer_target_signature signature;
	te4_renderer_bool nesting;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !pass) {
		te4_renderer_error_set(error, "context and pass are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"begin_pass requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	nesting = context->pass_active;
	if (nesting && (te4_renderer_handle_equal(pass->target,
		context->active_pass_target) ||
		te4_renderer_context_target_is_suspended(context, pass->target))) {
		te4_renderer_error_set(error,
			"a nested logical pass target is already on the pass stack");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (te4_renderer_handle_is_null(pass->target)) {
		if (pass->extent.width != context->active_window_target.extent.width ||
			pass->extent.height != context->active_window_target.extent.height) {
			te4_renderer_error_set(error,
				"window pass extent does not match the frame snapshot");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		signature = context->active_window_target.signature;
	} else {
		status = te4_renderer_context_render_target_info(context,
			pass->target, &info);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"pass target is stale or has invalid metadata");
			return status;
		}
		if (pass->extent.width != info.extent.width ||
			pass->extent.height != info.extent.height) {
			te4_renderer_error_set(error,
				"pass extent does not match its RenderTarget");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		signature = info.signature;
	}
	if (pass->extent.width == 0 || pass->extent.height == 0 ||
		pass->color_load < TE4_RENDERER_LOAD ||
		pass->color_load > TE4_RENDERER_DONT_CARE ||
		pass->color_store < TE4_RENDERER_STORE ||
		pass->color_store > TE4_RENDERER_DISCARD ||
		pass->depth_load < TE4_RENDERER_LOAD ||
		pass->depth_load > TE4_RENDERER_DONT_CARE ||
		pass->depth_store < TE4_RENDERER_STORE ||
		pass->depth_store > TE4_RENDERER_DISCARD ||
		(!signature.has_depth &&
			(pass->depth_load != TE4_RENDERER_DONT_CARE ||
				pass->depth_store != TE4_RENDERER_DISCARD))) {
		te4_renderer_error_set(error,
			"pass extent or depth actions do not match the target");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	normalized_pass = *pass;
	/*
	 * STORE is the conservative segment policy. PassPlanner may split this
	 * logical pass around copy/readback barriers and resume it with LOAD;
	 * a final DISCARD request remains an optimization hint until the planner
	 * can prove that a segment is terminal. Keep the requested color
	 * store until the empty-pass check at execution.
	 */
	if (signature.has_depth)
		normalized_pass.depth_store = TE4_RENDERER_STORE;
	if (nesting) {
		status = te4_renderer_context_reserve_suspended_passes(context);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to grow the logical render-pass stack");
			return status;
		}
		suspended.resume = te4_renderer_context_resume_pass_desc(context);
		suspended.signature = context->active_pass_signature;
		status = te4_renderer_command_stream_append_end_pass(
			context->commands, context->active_pass_target);
		if (status != TE4_RENDERER_OK) {
			te4_renderer_error_set(error,
				"unable to end the parent pass before a target switch");
			return status;
		}
	}
	status = te4_renderer_command_stream_append_begin_pass(
		context->commands, &normalized_pass);
	if (status != TE4_RENDERER_OK) {
		if (nesting) {
			context->state = TE4_RENDERER_CONTEXT_FAILED;
			te4_renderer_context_clear_active_pass(context);
		}
		te4_renderer_error_set(error,
			"unable to append an immutable begin-pass command");
		return status;
	}
	if (nesting)
		context->suspended_passes[context->suspended_pass_count++] =
			suspended;
	te4_renderer_context_set_active_pass(context, &normalized_pass,
		&signature);
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_end_pass(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_bool has_parent;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context) {
		te4_renderer_error_set(error, "context is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE ||
		!context->pass_active) {
		te4_renderer_error_set(error,
			"end_pass requires an active explicit pass");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_command_stream_append_end_pass(context->commands,
		context->active_pass_target);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"unable to append an immutable end-pass command");
		return status;
	}
	has_parent = context->suspended_pass_count != 0;
	if (has_parent)
		suspended = context->suspended_passes[
			context->suspended_pass_count - 1u];
	te4_renderer_context_clear_active_pass(context);
	if (has_parent) {
		status = te4_renderer_context_resume_active_pass(context, &suspended,
			error);
		if (status != TE4_RENDERER_OK) return status;
		--context->suspended_pass_count;
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_destroy_pipeline(
	te4_renderer_context *context,
	te4_renderer_handle pipeline,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || te4_renderer_handle_is_null(pipeline)) {
		te4_renderer_error_set(error,
			"context and a non-null pipeline are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_resource_kind_of(context->resources, pipeline) !=
		TE4_RENDERER_RESOURCE_PIPELINE) {
		te4_renderer_error_set(error,
			"pipeline handle is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_resource_release_owner(context->resources, pipeline,
		context->last_submission_serial);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "unable to release pipeline");
		return status;
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_destroy_shader_program(
	te4_renderer_context *context,
	te4_renderer_handle program,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || te4_renderer_handle_is_null(program)) {
		te4_renderer_error_set(error,
			"context and a non-null ShaderProgram are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (te4_renderer_resource_kind_of(context->resources, program) !=
		TE4_RENDERER_RESOURCE_SHADER_PROGRAM) {
		te4_renderer_error_set(error,
			"ShaderProgram handle is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	status = te4_renderer_resource_release_owner(context->resources, program,
		context->last_submission_serial);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error, "unable to release ShaderProgram");
		return status;
	}
	for (size_t i = 0; i < TE4_CUSTOM_REJECTION_CAPACITY; ++i) {
		te4_renderer_pipeline_key *key = &context->rejected_custom[i];
		if (te4_renderer_handle_equal(key->shader_program, program))
			memset(key, 0, sizeof(*key));
	}
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_draw_indexed(
	te4_renderer_context *context,
	const te4_renderer_draw_desc *draw,
	te4_renderer_error *error)
{
	const te4_renderer_pipeline_key *pipeline_key;
	te4_renderer_render_target_info target_info;
	const te4_renderer_target_signature *target_signature;
	te4_renderer_bool has_target_info = TE4_RENDERER_FALSE;
	te4_renderer_bool custom_shader;
	te4_renderer_texture_dimension expected_dimensions[
		TE4_RENDERER_MAX_TEXTURE_BINDINGS] = { 0 };
	size_t pipeline_metadata_size;
	uint32_t binding;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !draw) {
		te4_renderer_error_set(error, "context and draw are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"draw_indexed requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (draw->texture_binding_count > TE4_RENDERER_MAX_TEXTURE_BINDINGS) {
		te4_renderer_error_set(error,
			"draw exceeds the supported logical texture binding count");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (binding = 0; binding < draw->texture_binding_count; ++binding) {
		uint32_t prior_binding;
		if (!te4_renderer_texture_binding_validate(
			&draw->texture_bindings[binding])) {
			te4_renderer_error_set(error,
				"draw contains an invalid logical TextureBinding");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		for (prior_binding = 0; prior_binding < binding; ++prior_binding) {
			if (draw->texture_bindings[prior_binding].logical_unit !=
				draw->texture_bindings[binding].logical_unit)
				continue;
			te4_renderer_error_set(error,
				"draw contains duplicate logical texture units");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	if (te4_renderer_resource_kind_of(context->resources, draw->pipeline) !=
		TE4_RENDERER_RESOURCE_PIPELINE) {
		te4_renderer_error_set(error,
			"draw pipeline is stale or has the wrong resource kind");
		return TE4_RENDERER_INVALID_HANDLE;
	}
	pipeline_key = (const te4_renderer_pipeline_key *)
		te4_renderer_resource_metadata(context->resources, draw->pipeline,
			&pipeline_metadata_size);
	if (!pipeline_key || pipeline_metadata_size != sizeof(*pipeline_key)) {
		te4_renderer_error_set(error,
			"draw pipeline is missing its immutable PipelineKey");
		return TE4_RENDERER_INVALID_STATE;
	}
	custom_shader = !te4_renderer_handle_is_null(
		pipeline_key->shader_program);
	if (custom_shader) {
		status = te4_renderer_context_validate_custom_shader_draw(context,
			pipeline_key, draw, expected_dimensions, error);
		if (status != TE4_RENDERER_OK) return status;
	} else if (draw->shader_payload) {
		te4_renderer_error_set(error,
			"builtin Pipeline draw must not carry a custom ShaderDrawPayload");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->pass_active) {
		if (!te4_renderer_handle_equal(draw->target,
			context->active_pass_target)) {
			te4_renderer_error_set(error,
				"draw target does not match the active render pass");
			return TE4_RENDERER_INVALID_STATE;
		}
		if (draw->state.target_extent.width !=
				context->active_pass_extent.width ||
			draw->state.target_extent.height !=
				context->active_pass_extent.height) {
			te4_renderer_error_set(error,
				"draw extent does not match the active render pass");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (!te4_renderer_handle_is_null(draw->target)) {
			if (te4_renderer_context_render_target_info(context,
				draw->target, &target_info) != TE4_RENDERER_OK) {
				te4_renderer_error_set(error,
					"active draw target is missing its immutable descriptor");
				return TE4_RENDERER_INVALID_STATE;
			}
			has_target_info = TE4_RENDERER_TRUE;
		}
		target_signature = &context->active_pass_signature;
	} else {
		if (!te4_renderer_handle_is_null(draw->target)) {
			te4_renderer_error_set(error,
				"a RenderTarget draw requires an explicit render pass");
			return TE4_RENDERER_INVALID_STATE;
		}
		if (draw->state.target_extent.width !=
				context->active_window_target.extent.width ||
			draw->state.target_extent.height !=
				context->active_window_target.extent.height) {
			te4_renderer_error_set(error,
				"window draw extent does not match the frame snapshot");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		target_signature = &context->active_window_target.signature;
	}
	if (!te4_renderer_target_signature_equal(&pipeline_key->target,
		target_signature)) {
		te4_renderer_error_set(error,
			"draw pipeline target signature does not match its render pass");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if ((pipeline_key->builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_VERTEX_COLOR_2D &&
		draw->texture_binding_count != 0) ||
		(pipeline_key->builtin_program ==
			TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D &&
		(draw->texture_binding_count != 1 ||
			draw->texture_bindings[0].logical_unit != 0))) {
		te4_renderer_error_set(error,
			"draw texture bindings do not match the pipeline program");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	for (binding = 0; binding < draw->texture_binding_count; ++binding) {
		const te4_renderer_texture_desc *texture_desc;
		size_t texture_metadata_size;
		te4_renderer_handle texture =
			draw->texture_bindings[binding].view.texture;
		if (has_target_info &&
			(te4_renderer_handle_equal(texture,
				target_info.attachments.color_texture) ||
			 (!te4_renderer_handle_is_null(
				target_info.attachments.depth_texture) &&
			  te4_renderer_handle_equal(texture,
				target_info.attachments.depth_texture)))) {
			te4_renderer_error_set(error,
				"draw cannot sample an attachment of its active pass");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (te4_renderer_resource_kind_of(context->resources, texture) !=
			TE4_RENDERER_RESOURCE_TEXTURE) {
			te4_renderer_error_set(error,
				"draw texture binding is stale or has the wrong kind");
			return TE4_RENDERER_INVALID_HANDLE;
		}
		texture_desc = (const te4_renderer_texture_desc *)
			te4_renderer_resource_metadata(context->resources, texture,
				&texture_metadata_size);
		if (!texture_desc ||
			texture_metadata_size != sizeof(*texture_desc) ||
			(texture_desc->usage & TE4_RENDERER_TEXTURE_USAGE_SAMPLED) == 0) {
			te4_renderer_error_set(error,
				"draw texture was not created for sampled usage");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (custom_shader && texture_desc->dimension !=
			expected_dimensions[draw->texture_bindings[binding].logical_unit]) {
			te4_renderer_error_set(error,
				"custom draw texture dimension does not match its sampler");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
		if (!custom_shader && pipeline_key->builtin_program ==
				TE4_RENDERER_BUILTIN_PROGRAM_TEXTURED_COLOR_2D &&
			texture_desc->dimension != TE4_RENDERER_TEXTURE_2D) {
			te4_renderer_error_set(error,
				"builtin textured draw requires a two-dimensional Texture");
			return TE4_RENDERER_INVALID_ARGUMENT;
		}
	}
	status = te4_renderer_command_stream_append_draw_indexed(
		context->commands, draw);
	if (status != TE4_RENDERER_OK) {
		te4_renderer_error_set(error,
			"draw geometry or immutable draw state is invalid");
		return status;
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_clear(
	te4_renderer_context *context,
	const te4_renderer_clear_desc *clear,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context || !clear) {
		te4_renderer_error_set(error, "context and clear are required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (!clear->clear_color && !clear->clear_depth) {
		te4_renderer_error_set(error,
			"clear must select a color or depth attachment");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (clear->clear_depth && (clear->depth < 0.0f || clear->depth > 1.0f)) {
		te4_renderer_error_set(error,
			"clear depth must be between zero and one");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"clear requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (context->pass_active) {
		te4_renderer_error_set(error,
			"clear is implicit-window compatibility syntax and cannot run inside an explicit pass");
		return TE4_RENDERER_INVALID_STATE;
	}

	status = te4_renderer_command_stream_append_clear(context->commands, clear);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set(error,
			"unable to append clear command");
		return status;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_execute_primitive(
	te4_renderer_context *context,
	const te4_renderer_command *command,
	te4_renderer_error *error)
{
	switch (command->type) {
	case TE4_RENDERER_COMMAND_UPLOAD_TEXTURE: {
		const te4_renderer_texture_upload_command *snapshot =
			&command->payload.upload_texture;
		te4_renderer_texture_upload_desc upload = {
			.texture = snapshot->texture,
			.region = snapshot->region,
			.source_format = snapshot->source_format,
			.row_pitch = snapshot->row_pitch,
			.slice_pitch = snapshot->slice_pitch,
			.pixels = snapshot->pixels,
			.byte_count = snapshot->byte_count,
		};
		return context->backend.upload_texture(context->backend_state,
			&upload, error);
	}
	case TE4_RENDERER_COMMAND_READBACK_TEXTURE: {
		const te4_renderer_texture_readback_command *snapshot =
			&command->payload.readback_texture;
		te4_renderer_texture_readback_desc readback = {
			.texture = snapshot->texture,
			.region = snapshot->region,
			.destination_format = snapshot->destination_format,
			.row_pitch = snapshot->row_pitch,
			.slice_pitch = snapshot->slice_pitch,
			.pixels = snapshot->pixels,
			.byte_count = snapshot->byte_count,
		};
		return context->backend.readback_texture(context->backend_state,
			&readback, error);
	}
	case TE4_RENDERER_COMMAND_READBACK_WINDOW: {
		const te4_renderer_window_readback_command *snapshot =
			&command->payload.readback_window;
		te4_renderer_window_readback_desc readback = {
			.source = snapshot->source,
			.target_width = snapshot->target_width,
			.target_height = snapshot->target_height,
			.region = snapshot->region,
			.destination_format = snapshot->destination_format,
			.row_pitch = snapshot->row_pitch,
			.pixels = snapshot->pixels,
			.byte_count = snapshot->byte_count,
		};
		return context->backend.readback_window(context->backend_state,
			&readback, error);
	}
	case TE4_RENDERER_COMMAND_DRAW_INDEXED: {
		const te4_renderer_draw_command *snapshot = &command->payload.draw;
		te4_renderer_draw_desc draw;

		memset(&draw, 0, sizeof(draw));
		draw.target = snapshot->target;
		draw.pipeline = snapshot->pipeline;
		draw.shader_payload = snapshot->shader_payload;
		draw.vertices = snapshot->vertices;
		draw.vertex_count = snapshot->vertex_count;
		draw.indices = snapshot->indices;
		draw.index_count = snapshot->index_count;
		draw.state = snapshot->state;
		draw.texture_binding_count = snapshot->texture_binding_count;
		memcpy(draw.texture_bindings, snapshot->texture_bindings,
			snapshot->texture_binding_count *
				sizeof(snapshot->texture_bindings[0]));
		return context->backend.draw_indexed(context->backend_state,
			&draw, error);
	}
	default:
		te4_renderer_error_set(error,
			"planned segment contains an invalid primitive command");
		return TE4_RENDERER_INVALID_STATE;
	}
}

static te4_renderer_status te4_renderer_context_execute_render_segment(
	te4_renderer_context *context,
	const te4_renderer_planned_segment *segment,
	te4_renderer_error *error)
{
	const te4_renderer_command *source_begin =
		te4_renderer_command_stream_at(context->commands,
			segment->source_begin);
	size_t index;
	te4_renderer_status status;
	te4_renderer_pass_desc pass = segment->render_pass;

	/* Core forces depth STORE for every depth-bearing pass, including
	 * resumes. Only color-only targets retain DONT_CARE/DISCARD. */
	if (segment->command_begin == segment->command_end &&
		!te4_renderer_handle_is_null(pass.target) &&
		pass.color_load == TE4_RENDERER_LOAD &&
		pass.color_store == TE4_RENDERER_STORE &&
		pass.depth_load == TE4_RENDERER_DONT_CARE &&
		pass.depth_store == TE4_RENDERER_DISCARD)
		goto consumed;

	/* Preserve contents across potential splits even for DISCARD hints. */
	pass.color_store = TE4_RENDERER_STORE;
	status = context->backend.begin_pass(context->backend_state, &pass, error);
	if (status != TE4_RENDERER_OK) return status;

	if (source_begin &&
		source_begin->type == TE4_RENDERER_COMMAND_BEGIN_PASS) {
		context->command_cursor = segment->command_begin;
	} else if (segment->command_begin > segment->source_begin) {
		/* Leading implicit Clear commands execute as pass load actions. */
		context->command_cursor = segment->command_begin;
	}
	if (context->command_cursor > segment->source_begin)
		context->last_submission_serial = context->active_submission_serial;

	for (index = segment->command_begin; index < segment->command_end;
		++index) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(context->commands, index);

		if (!command || command->type != TE4_RENDERER_COMMAND_DRAW_INDEXED) {
			te4_renderer_error_set(error,
				"planned render segment contains a non-draw command");
			return TE4_RENDERER_INVALID_STATE;
		}
		status = te4_renderer_context_execute_primitive(context, command,
			error);
		if (status != TE4_RENDERER_OK) return status;
		context->command_cursor = index + 1u;
		context->last_submission_serial = context->active_submission_serial;
	}

	status = context->backend.end_pass(context->backend_state, error);
	if (status != TE4_RENDERER_OK) return status;
consumed:
	context->command_cursor = segment->source_end;
	if (segment->source_end > segment->source_begin)
		context->last_submission_serial = context->active_submission_serial;
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_execute_linear_segment(
	te4_renderer_context *context,
	const te4_renderer_planned_segment *segment,
	te4_renderer_error *error)
{
	size_t index;

	for (index = segment->command_begin; index < segment->command_end;
		++index) {
		const te4_renderer_command *command =
			te4_renderer_command_stream_at(context->commands, index);
		te4_renderer_status status;

		if (!command) {
			te4_renderer_error_set(error,
				"planned command range is invalid");
			return TE4_RENDERER_INVALID_STATE;
		}
		status = te4_renderer_context_execute_primitive(context, command,
			error);
		if (status != TE4_RENDERER_OK) return status;
		context->command_cursor = index + 1u;
		context->last_submission_serial = context->active_submission_serial;
	}
	return TE4_RENDERER_OK;
}

static te4_renderer_status te4_renderer_context_execute_commands(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	te4_renderer_window_target_snapshot current_window_target;
	size_t segment_index;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context) {
		te4_renderer_error_set(error, "context is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"flush requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_context_query_window_target(context,
		&current_window_target, error);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set_if_empty(error,
			"unable to validate the frame window target snapshot");
		return status;
	}
	if (!te4_renderer_window_target_snapshot_equal(
		&current_window_target, &context->active_window_target))
		return te4_renderer_context_target_changed(context, error);

	/* Compile the entire unsubmitted prefix before invoking any backend. */
	status = te4_renderer_pass_plan_compile(context->pass_plan,
		context->commands, context->command_cursor,
		&context->active_window_target);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set_if_empty(error,
			"PassPlanner rejected the pending command stream");
		return status;
	}

	for (segment_index = 0u;
		segment_index < te4_renderer_pass_plan_count(context->pass_plan);
		++segment_index) {
		const te4_renderer_planned_segment *segment =
			te4_renderer_pass_plan_at(context->pass_plan, segment_index);

		status = te4_renderer_context_query_window_target(context,
			&current_window_target, error);
		if (status != TE4_RENDERER_OK) {
			context->state = TE4_RENDERER_CONTEXT_FAILED;
			return status;
		}
		if (!te4_renderer_window_target_snapshot_equal(
			&current_window_target, &context->active_window_target))
			return te4_renderer_context_target_changed(context, error);
		context->frame_backend_work_started = TE4_RENDERER_TRUE;

		if (!segment || segment->source_begin != context->command_cursor) {
			status = TE4_RENDERER_INVALID_STATE;
			te4_renderer_error_set(error,
				"PassPlanner produced a non-contiguous execution plan");
		} else if (segment->type == TE4_RENDERER_PLANNED_RENDER) {
			status = te4_renderer_context_execute_render_segment(context,
				segment, error);
		} else {
			status = te4_renderer_context_execute_linear_segment(context,
				segment, error);
		}
		if (status != TE4_RENDERER_OK) {
			context->state = TE4_RENDERER_CONTEXT_FAILED;
			te4_renderer_error_set_if_empty(error,
				"renderer backend planned-segment execution failed");
			return status;
		}
	}
	return TE4_RENDERER_OK;
}

te4_renderer_status te4_renderer_context_flush(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	te4_renderer_context_suspended_pass suspended;
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context) {
		te4_renderer_error_set(error, "context is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"flush requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (!context->pass_active)
		return te4_renderer_context_execute_commands(context, error);

	status = te4_renderer_context_suspend_active_pass(context, &suspended,
		error);
	if (status != TE4_RENDERER_OK) return status;
	return te4_renderer_context_resume_active_pass(context, &suspended,
		error);
}

te4_renderer_status te4_renderer_context_end_frame(
	te4_renderer_context *context,
	te4_renderer_error *error)
{
	te4_renderer_status status;

	te4_renderer_error_clear(error);
	if (!context) {
		te4_renderer_error_set(error, "context is required");
		return TE4_RENDERER_INVALID_ARGUMENT;
	}
	if (context->state != TE4_RENDERER_CONTEXT_FRAME_ACTIVE) {
		te4_renderer_error_set(error,
			"end_frame requires an active RendererContext frame");
		return TE4_RENDERER_INVALID_STATE;
	}
	if (context->pass_active || context->suspended_pass_count != 0) {
		te4_renderer_error_set(error,
			"end_frame requires the logical render-pass stack to close");
		return TE4_RENDERER_INVALID_STATE;
	}
	status = te4_renderer_context_flush(context, error);
	if (status != TE4_RENDERER_OK) return status;

	status = context->backend.end_frame(context->backend_state, error);
	if (status != TE4_RENDERER_OK) {
		context->state = TE4_RENDERER_CONTEXT_FAILED;
		te4_renderer_error_set_if_empty(error,
			"renderer backend end_frame failed");
		return status;
	}
	context->state = TE4_RENDERER_CONTEXT_IDLE;
	te4_renderer_context_clear_active_window_target(context);
	te4_renderer_context_clear_active_pass(context);
	(void)te4_renderer_resource_collect(context->resources,
		context->backend.completed_serial(context->backend_state));
	return TE4_RENDERER_OK;
}

void te4_renderer_context_destroy(te4_renderer_context *context)
{
	if (!context) return;
	te4_renderer_pass_plan_destroy(context->pass_plan);
	te4_renderer_command_stream_destroy(context->commands,
		context->last_submission_serial);
	te4_renderer_command_stream_destroy(context->pending_commands,
		context->last_submission_serial);
	te4_renderer_resource_table_destroy(context->resources);
	context->backend.destroy(context->backend_state);
	free(context->render_targets);
	free(context->pipeline_dependencies);
	free(context->suspended_passes);
	free(context->backend_name);
	free(context->debug_label);
	free(context);
}
